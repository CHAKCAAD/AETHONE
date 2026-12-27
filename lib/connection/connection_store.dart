/// ConnectionStore — the UI-facing orchestrator (ChangeNotifier).
///
/// Implements prompt §8 rules:
///  * ONE transition in flight; multi-tap on the connect button is harmless;
///  * engine events drive the machine; illegal transitions are surfaced as
///    failures instead of silently swallowed;
///  * health-probe failure ⇒ `reconnecting`;
///  * appearance settings (home look, animation style) live here too until
///    the settings model step (M3) adds persistence.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../core/app_assets.dart';
import '../core/accent.dart';
import '../core/app_theme.dart';
import '../core/design_tokens.dart' show AethShape;
import '../core/motion.dart';
import 'connection_details.dart';
import 'connection_state.dart';
import 'core_log.dart';
import 'core_pro_settings.dart' show Nat64ProMode;
import 'core_settings.dart';
import 'lantern_platform.dart';
import 'session_clock.dart';
import 'egress_locations.dart';
import 'engine.dart';
import 'app_tunnel.dart';
import 'hybrid_routing.dart';
import 'platform_engine_adapter.dart';
import 'smart_scorecard.dart';
import 'ahre/ahre_coordinator.dart';
import 'ahre/route_policy.dart';
import 'transport_modes.dart';
import 'protection_channel.dart';

/// The two selectable home-screen looks (owner: identical logic, different
/// layout — report §11.2).
/// 2026-12-21 — [psiphon] is «نمای ۳ (سایفون)» (persisted as `psiphon`).
enum HomeLook { one, two, psiphon }

/// Owner round 25 (item 7) — the protocol picker's layout: [tiles] is the
/// standing 2-column compact tile grid (default); [gallery] the
/// alternative 3-column gallery of large square tiles.
///
/// Round 26 — [button]: no sheet at all; every tap on the home protocol
/// card advances to the NEXT protocol of [protocolCycleOrder] (wrapping
/// back to the first after the last) through the same
/// [ConnectionStore.selectProtocol] path the sheet commits through.
enum ProtocolPickerStyle {
  tiles,
  gallery,
  button;

  /// Strict decode — unknown / corrupt values give the safe default.
  static ProtocolPickerStyle fromName(Object? name) => switch (name) {
    'gallery' => gallery,
    'button' => button,
    _ => tiles,
  };
}

/// Round 26 — the order the «Button» picker style cycles through: the
/// sheet's own reading order (the gallery rows: Auto · WireGuard · Masque
/// · MIM · G Classic · Gool · Tor · TOW · WOT · Psiphon · POW · WOP ·
/// Lantern).
const List<ProtocolId> protocolCycleOrder = [
  ProtocolId.auto,
  ProtocolId.wireguard,
  ProtocolId.masque,
  ProtocolId.mim,
  ProtocolId.goolClassic,
  ProtocolId.gool,
  ProtocolId.torOnly,
  ProtocolId.torChain,
  ProtocolId.torReverse,
  ProtocolId.psiphonOnly,
  ProtocolId.psiphonChain,
  ProtocolId.psiphonReverse,
  ProtocolId.lantern,
  ProtocolId.lanternChain,
  ProtocolId.lanternReverse,
];

/// The protocol after [current] in [protocolCycleOrder] (wraps; a
/// protocol outside the order restarts at the first).
ProtocolId nextProtocolInCycle(ProtocolId current) {
  // Audit D8 — a tile this build cannot run is skipped (Android: none).
  final order = protocolCycleOrder.where(LanternPlatform.runs).toList();
  final i = order.indexOf(current);
  return order[(i + 1) % order.length];
}

/// UI polish 12-11 — the home ping readout's lifecycle (owner: «پینگی که
/// بلافاصله بعد از اتصال نشون داده میشه همیشه بالاست … فقط یک بار پینگ
/// گرفته بشه و بعد فقط با لمس کاربر به‌روز بشه»).
enum PingReadout {
  /// No session — nothing to show (the header reads «آفلاین»).
  idle,

  /// The session just landed: the tunnel is settling and the one
  /// automatic sample has not been taken yet (the UI shows a skeleton).
  warming,

  /// A user-requested refresh is in flight (the last value, if any,
  /// stays on screen under a loading pulse).
  measuring,

  /// [ConnectionStore.pingMs] holds a real, measured value.
  ready,

  /// The sample could not be taken; tapping retries.
  unavailable,
}

class ConnectionStore extends ChangeNotifier
    implements EngineConfigSource, AhreSettingsSource {
  /// v4.32 — [scorecard] defaults ONCE (the redirecting constructor) so the
  /// store and its platform adapter always share the SAME live instance —
  /// the async disk restore later merges into it in place.
  ConnectionStore({
    EngineAdapter? engine,
    SmartScorecard? scorecard,
    DateTime Function()? clock,
  }) : this._with(engine, scorecard ?? SmartScorecard(), clock);

  ConnectionStore._with(
    EngineAdapter? engine,
    SmartScorecard scorecard,
    DateTime Function()? clock,
  ) : smartScorecard = scorecard,
      sessionClock = ConnectionSessionClock(now: clock),
      _engine = engine ?? _defaultEngine(scorecard) {
    // The platform adapter reads the user's live configuration through this
    // read-only view (M2 seam — see [EngineConfigSource]).
    _engine.bind(this);
    _subscription = _engine.events.listen(_onEvent);
  }

  /// v4.32 — the SMART scorecard the adapter orders its candidates by
  /// (ENGINE TRUTH, not a user preference: restored from its own prefs
  /// key before the first frame via [SmartScorecard.loadFrom] — the
  /// in-place merge keeps this instance the live one the adapter holds).
  final SmartScorecard smartScorecard;

  /// The live connection SESSION clock (Home Look 2's in-button duration):
  /// fed by every committed state-machine edge in [_apply] / [_fail].
  final ConnectionSessionClock sessionClock;

  /// When the current session reached `connected` (kept through a
  /// temporary reconnect); null when there is no live session.
  DateTime? get sessionStartedAt => sessionClock.start;

  /// Engine selection order (M2):
  ///  1. PREVIEW_MODE (debug CI builds only) → the honest simulator;
  ///  2. Android → the REAL platform adapter (embedded Aether via FFI +
  ///     zeptun via the VpnService JNI bridge);
  ///  3. v4.36 (desktop round): a REAL Linux or Windows APP engages the SAME
  ///     adapter — its runner implements the identical `aethone/engine`
  ///     channel surface in C++ and marks the process with the
  ///     AETHONE_DESKTOP_ENGINE=1 environment flag (set before the engine
  ///     starts). The flag keeps the TEST hosts (which run on Linux too but
  ///     never set it) on the old honest engineNotWired path, so the v4.26
  ///     resume-window suite keeps its exact semantics. The Android branch
  ///     is byte-identical to before;
  ///  4. everything else (other desktops, tests, web) → fails honestly with
  ///     `engineNotWired` instead of ever pretending to be connected.
  static bool get _desktopAppEngaged =>
      (Platform.isLinux || Platform.isWindows) &&
      Platform.environment['AETHONE_DESKTOP_ENGINE'] == '1';

  static EngineAdapter _defaultEngine(SmartScorecard scorecard) {
    if (PreviewEngineAdapter.allowed) return PreviewEngineAdapter();
    if (!kIsWeb && (Platform.isAndroid || _desktopAppEngaged)) {
      return PlatformEngineAdapter(scorecard: scorecard);
    }
    return EngineNotWiredAdapter();
  }

  final EngineAdapter _engine;
  late final StreamSubscription<EngineEvent> _subscription;

  final VpnStateMachine _machine = VpnStateMachine();

  /// Single-flight guard (prompt §8: only one transition in flight).
  bool _operationInFlight = false;

  /// v4.19 (#3) — re-entrancy guard of the CANCELLING disconnect: a tap on
  /// the connect button while the engine walk is in flight must reach the
  /// engine even though [_operationInFlight] is held by that walk.
  bool _cancelling = false;

  /// v4.19 (#3) — a cancel was executed and no new connect has started
  /// since: progress emissions from the aborted walk (already in flight
  /// when the cancel landed) are dropped, even after the machine reached
  /// `disconnected` — a cancelled session must never end in a fake
  /// `failed(illegalTransition)`. Cleared by the next user connect.
  bool _cancelledWalk = false;

  /// The states a tap-to-cancel may interrupt (the engine walk in flight).
  static const Set<VpnState> _cancelableStates = {
    VpnState.starting,
    VpnState.waitingForPermissions,
    VpnState.connecting,
  };

  // ---- state surface consumed by the UI ----
  VpnState get state => _machine.current;

  /// Shadow Mode — the adapter, so the app can bind the read-only session
  /// view (PlatformEngineAdapter.shadowSnapshot). Never used to drive it.
  EngineAdapter get engineAdapter => _engine;

  bool get isConnected => state == VpnState.connected;

  /// v5.3 (the owner: «انیمیشن حاله سبز در حالت اتصال رو کلا حذف کن و فقط
  /// پترن ها باشن») — the connected-state drift is RETIRED (the round-18
  /// every-page rule with it): the canvases drift ONLY while the ENGINE
  /// WALK is in flight (the scan feel of the connecting states); the
  /// moment the tunnel is REALLY up the patterns go STILL — the green
  /// state shows nothing but the static artwork.
  bool get patternsAlive =>
      state == VpnState.starting ||
      state == VpnState.connecting ||
      state == VpnState.reconnecting;

  String? lastErrorCode;
  String? lastErrorMessage;

  int? pingMs; // null ⇒ not measured; NEVER fabricated

  /// UI polish 12-11 — where the ping readout stands (see [PingReadout]).
  /// The readout is measured ONCE per landed session, [pingWarmup] after
  /// the tunnel is up (the first samples through a fresh tunnel always
  /// read high), and afterwards only on [refreshPing] — never polled.
  PingReadout pingReadout = PingReadout.idle;

  /// The settle time between the session landing and its one automatic
  /// ping sample. Mutable for tests only.
  @visibleForTesting
  static Duration pingWarmup = const Duration(seconds: 4);

  /// How long a refresh waits for an adapter WITHOUT an on-demand probe
  /// (preview / scripted engines report pings through their stats) before
  /// it gives up and restores the previous readout.
  static const Duration _pingFallbackWait = Duration(seconds: 8);

  Timer? _pingTimer;
  int _pingSeq = 0;

  /// True when the readout may be refreshed by a tap right now.
  bool get canRefreshPing =>
      state == VpnState.connected &&
      pingReadout != PingReadout.warming &&
      pingReadout != PingReadout.measuring;

  /// The user tapped the ping readout: take ONE fresh sample.
  void refreshPing() {
    if (!canRefreshPing) return;
    pingReadout = PingReadout.measuring;
    notifyListeners();
    if (_engine case final EnginePingProbe probe) {
      unawaited(_runPingProbe(probe));
    } else {
      // The next stats report carries the sample; give up after a while.
      _pingTimer?.cancel();
      final seq = ++_pingSeq;
      _pingTimer = Timer(_pingFallbackWait, () {
        if (seq != _pingSeq || pingReadout != PingReadout.measuring) return;
        pingReadout =
            pingMs != null ? PingReadout.ready : PingReadout.unavailable;
        notifyListeners();
      });
    }
  }

  /// The session just landed: schedule its one automatic sample.
  void _startPingSession() {
    _pingTimer?.cancel();
    _pingSeq++;
    pingMs = null;
    pingReadout = PingReadout.warming;
    if (_engine case final EnginePingProbe probe) {
      final seq = _pingSeq;
      _pingTimer = Timer(pingWarmup, () {
        if (seq != _pingSeq) return;
        unawaited(_runPingProbe(probe));
      });
    }
    // Adapters without a probe: the first stats ping after the landing
    // fills the readout (see the EngineStatsUpdated mapping).
  }

  /// The session left `connected`: drop any pending sample.
  void _stopPingSession({required bool clear}) {
    _pingTimer?.cancel();
    _pingTimer = null;
    _pingSeq++;
    if (clear) pingMs = null;
    pingReadout = PingReadout.idle;
  }

  Future<void> _runPingProbe(EnginePingProbe probe) async {
    final seq = ++_pingSeq;
    final value = await probe.measurePing();
    if (seq != _pingSeq || state != VpnState.connected) return;
    if (value != null) pingMs = value;
    pingReadout = pingMs != null ? PingReadout.ready : PingReadout.unavailable;
    notifyListeners();
  }
  int downBytes = 0;
  int upBytes = 0;
  String? exitCountryCode; // null ⇒ unknown; no flag shown

  /// Home Look 2 map — the live session's exit coordinates from a REAL
  /// source (Cloudflare data centre, see [ExitLocation]); null ⇒ none
  /// reported. Kept through `reconnecting` (the map shows it as the LAST
  /// exit), cleared with every other session field on disconnected /
  /// connecting. Never persisted.
  ExitLocation? exitLocation;

  /// Connection details — the live session's entry hops (gateway IP, port,
  /// SNI, carrier) and exit, read once after Connected. Null until they
  /// arrive; cleared with every other session field on disconnected /
  /// connecting. Never persisted.
  ConnectionDetails? connectionDetails;

  /// Bumped each time a session's details arrive, so the home screen can
  /// show them once per connect (the «show on connect» setting).
  int connectionDetailsSerial = 0;

  /// 2026-12-22 (owner) — the details panel never waits forever: when no
  /// details arrive within [detailsFallbackWait] of landing (an adapter
  /// that never harvests, a lost event), the store fills the exit part
  /// from what it really measured (country, ping) and says the entry is
  /// unknown. Never fabricated: only the store's own measured fields.
  Timer? _detailsFallbackTimer;

  @visibleForTesting
  static Duration detailsFallbackWait = const Duration(seconds: 10);

  void _armDetailsFallback() {
    _detailsFallbackTimer?.cancel();
    _detailsFallbackTimer = Timer(detailsFallbackWait, () {
      if (_machine.current != VpnState.connected ||
          connectionDetails != null) {
        return;
      }
      connectionDetails = const ConnectionDetails(
        hops: <ConnectionHop>[],
        source: null,
      ).withExit(exitCountryCode: exitCountryCode, pingMs: pingMs);
      notifyListeners();
    });
  }

  /// v1.0.2 — set once the Lantern sidecar reported the country of the
  /// server it holds; later GeoIP stats then no longer override it.
  bool _lanternExitPinned = false;

  /// v4.32 — the protocol the SMART walk actually CONNECTED with (null =
  /// not a live SMART session). The bottom panel shows it in place of the
  /// generic AUTO while connected; cleared on every disconnect/failed
  /// transition alongside the other session data.
  ProtocolId? smartResolvedProtocol;

  /// AHRE — the base (WARP leg) the live combined-mode session really runs
  /// (null = not reported / not a combined session). Cleared with
  /// [smartResolvedProtocol].
  ProtocolId? smartResolvedLeg;

  /// v4.32 — the in-flight SMART candidate (attempt i of n), surfaced by
  /// the connecting status card as the explicit fallback chain (spec
  /// §7.2). Null when the walk is not in a SMART attempt. v4.34 adds
  /// [measuring] — true while the tour measures a CONNECTED candidate's
  /// quality (the card says «سنجش کیفیت …» instead of the attempt count).
  ({ProtocolId candidate, int attempt, int total, bool measuring})?
  smartAttempt;

  /// v4.32 — the protocol the bottom panel shows: the SMART-resolved
  /// protocol while a SMART session is live, else the committed tile.
  ProtocolId get smartDisplayProtocol =>
      smartResolvedProtocol ?? sessionProtocol ?? effectiveProtocol;

  /// Audit D4 — the tile the RUNNING session was started with (null = no
  /// session). The engine freezes the protocol, base, transport and scope
  /// choices at Connect; a change made while a session runs applies on the
  /// next Connect, so the label keeps naming what really runs.
  ProtocolId? sessionProtocol;
  String? _sessionChoices;

  /// The connection choices the engine freezes per session, as one value.
  String _choicesKey() {
    final c = coreSettings;
    return [
      selectedProtocol.name,
      connectionMode.name,
      c.h2Transport,
      c.torLegProtocol.name,
      c.psiphonLegProtocol.name,
      c.lanternLegProtocol.name,
      c.torLegMode.name,
      c.psiphonLegMode.name,
      c.lanternLegMode.name,
      ahreAutoScope.name,
      ahreAllowTransportSwitch,
    ].join('|');
  }

  /// Audit D4 — true while a session runs with choices the user has since
  /// changed (protocol, base, H2/H3, scope, tunnel/proxy): the home screen
  /// says the change applies on the next connection and offers Reconnect.
  bool get hasPendingSessionChange =>
      _sessionChoices != null && _sessionChoices != _choicesKey();

  /// Audit D4 — the explicit «apply now»: a user-ordered disconnect +
  /// connect with the new choices (never automatic: a silent reconnect
  /// would drop traffic and could switch Tor ⇄ WARP behind the user).
  Future<void> reconnectWithNewChoices() async {
    if (!hasPendingSessionChange) return;
    await disconnect();
    if (state == VpnState.disconnected) await connect();
  }

  // ---- user preferences (settings main page, step 2) ----
  // These are USER-CHOSEN values rendered by the settings status cards
  // («هر سه کارت وضعیت به دادهٔ واقعی نگاشت شدند» — phase-1 report D2).
  // M2 feeds them to the cores; the engine never writes them.

  /// Protocol selection mode — AUTO (default) or SMART
  /// (SMART_AUTO_SPEC.md: the app-layer selector landed in v4.32 — the
  /// adapter runs the scorecard-ordered candidate chain while the
  /// committed tile is AUTO; a manual tile is never rewritten, §7.6).
  @override
  bool protocolModeSmart = false;

  /// Routing-rules country: 'ir' (default, design shows «Iran»), 'tm',
  /// 'ru', 'cn' or null = None (phase-1 report: IR/TM/RU/CN + None).
  @override
  String? routingRegion = 'ir';

  /// Kill switch preference — ON by default (design shows «ON»).
  /// Security Phase 1: ENFORCED on Android by the VPN service (tunneled
  /// apps stay blocked when the tunnel drops unexpectedly, while AETHONE
  /// runs); not enforced on desktop yet (the settings caption says so).
  bool killSwitch = true;

  /// v4.41 (owner round 17, item 4) — per-app tunneling (Android, tunnel
  /// mode): all = every app rides the TUN (the standing behavior), allow
  /// = ONLY the selected apps, disallow = everything EXCEPT the selected
  /// apps. Applied by AethoneVpnService's Builder through
  /// VpnService.Builder.addAllowedApplication / addDisallowedApplication.
  @override
  AppTunnelMode appTunnelMode = AppTunnelMode.all;

  /// The selected packages ([AppTunnelMode.allow] / [AppTunnelMode.disallow]).
  @override
  Set<String> appTunnelApps = <String>{};

  /// AHRE (M4) — how far Auto may move from the user's manual tile.
  /// Fixed (default) = the manual walk exactly as before.
  @override
  AutoScope ahreAutoScope = AutoScope.fixed;

  /// Smart Auto — permission to change MASQUE HTTP/2 ⇄ HTTP/3 (IAPE's
  /// AUTO ladder and AHRE's Policy Gate both honor it). Default ON (owner
  /// decision 2026-12-19); only a value the user explicitly set
  /// ([ahreTransportSwitchExplicit]) is restored as saved.
  @override
  bool ahreAllowTransportSwitch = true;

  /// Whether [ahreAllowTransportSwitch] is the user's own choice.
  bool ahreTransportSwitchExplicit = false;

  /// Core-log capture (owner decision 2026-12-19): default OFF. The native
  /// reader keeps draining the core output either way; ON writes the
  /// bounded, redacted capture (CoreLogPolicy). Never touches the session.
  bool coreLogCapture = false;

  /// The platform half of the switch (replaceable in tests).
  static CoreLogReader coreLogBridge = CoreLogReader();

  void setCoreLogCapture(bool v) {
    if (coreLogCapture == v) return;
    coreLogCapture = v;
    unawaited(coreLogBridge.setCapture(v));
    notifyListeners();
  }

  void setAhreAutoScope(AutoScope v) {
    if (ahreAutoScope == v) return;
    ahreAutoScope = v;
    notifyListeners();
  }

  void setAhreAllowTransportSwitch(bool v) {
    ahreTransportSwitchExplicit = true;
    if (ahreAllowTransportSwitch == v) return;
    ahreAllowTransportSwitch = v;
    notifyListeners();
  }

  /// Settings setters (notify; the settings page + status cards rebuild).
  void setProtocolModeSmart(bool smart) {
    if (protocolModeSmart == smart) return;
    protocolModeSmart = smart;
    notifyListeners();
  }

  void setRoutingRegion(String? code) {
    if (routingRegion == code) return;
    routingRegion = code;
    notifyListeners();
    // r32 (item 13) — a Windows tunnel re-publishes its PAC / bypass list
    // at once (no-op elsewhere and while not connected).
    final engine = _engine;
    if (engine is PlatformEngineAdapter &&
        _machine.current == VpnState.connected) {
      unawaited(engine.applyDirectRoutesLive());
    }
  }

  void setKillSwitch(bool on) {
    if (killSwitch == on) return;
    killSwitch = on;
    notifyListeners();
    // Security Phase 1 (B): the Android VPN service enforces it.
    // Phase 1.1 (CRITICAL #2): native is the single source of truth — the
    // value it reports back after the (synchronous) write is adopted, so
    // the switch can never show a value native does not enforce.
    unawaited(_syncKillSwitch(on));
  }

  Future<void> _syncKillSwitch(bool on) async {
    final st = await ProtectionChannel.setConfig(killSwitch: on);
    if (st == null) return; // no native layer (desktop / tests)
    if (killSwitch == on && st.killSwitch != on) applyNativeKillSwitch(st.killSwitch);
  }

  /// Adopts the kill-switch value native holds (startup reconciliation /
  /// a refused write) WITHOUT writing it back.
  void applyNativeKillSwitch(bool v) {
    if (killSwitch == v) return;
    killSwitch = v;
    notifyListeners();
  }

  /// v4.41 — per-app tunneling setters (the routing page's section).
  void setAppTunnelMode(AppTunnelMode mode) {
    if (appTunnelMode == mode) return;
    appTunnelMode = mode;
    notifyListeners();
  }

  void toggleAppTunnelApp(String packageName, {required bool selected}) {
    final next = {...appTunnelApps};
    if (selected == next.contains(packageName)) return;
    selected ? next.add(packageName) : next.remove(packageName);
    appTunnelApps = next;
    notifyListeners();
  }

  /// v1.1.0 — hybrid per-tunnel routing: the user's rules PER hybrid
  /// protocol (profile = ProtocolId.name). Profiles never share rules:
  /// switching protocol switches rule sets, and a single-tunnel protocol
  /// has none (the section is hidden there).
  Map<String, List<HybridRule>> hybridRules = <String, List<HybridRule>>{};

  /// The native engine's last applied state (HybridRouter.status): rule
  /// counts, rejected rules, per-route flow counters. null = not routed.
  Map<String, Object?>? hybridStatus;

  /// The last live-apply error (null = applied or not connected).
  String? hybridApplyError;

  @override
  List<HybridRule> hybridRulesFor(ProtocolId profile) =>
      List.unmodifiable(hybridRules[profile.name] ?? const <HybridRule>[]);

  /// Replaces one profile's rules (add / edit / delete / enable all land
  /// here) and, when that profile's tunnel is live, pushes them to the
  /// engine at once — new flows follow the new rules without a reconnect.
  Future<void> setHybridRules(ProtocolId profile, List<HybridRule> rules) async {
    if (!HybridRouting.isHybrid(profile)) return;
    hybridRules = {...hybridRules, profile.name: List.of(rules)};
    notifyListeners();
    await pushHybridRules();
  }

  /// True when a hybrid tunnel of [profile] is up right now (the rules
  /// apply live instead of at the next connect).
  ///
  /// Windows parity — the System Proxy mode routes through the same native
  /// engine (the front), so its rules apply live too.
  bool hybridLive(ProtocolId profile) =>
      _machine.current == VpnState.connected &&
      (connectionMode == ConnectionMode.tunnel ||
          (Platform.isWindows && coreSettings.systemProxy)) &&
      effectiveProtocol == profile;

  Future<void> pushHybridRules() async {
    final engine = _engine;
    final profile = effectiveProtocol;
    if (engine is! PlatformEngineAdapter || !hybridLive(profile)) {
      hybridApplyError = null;
      return;
    }
    final r = await engine.applyHybridRouting(profile, hybridRulesFor(profile));
    hybridStatus = r;
    hybridApplyError = r == null
        ? 'unavailable'
        : (r['ok'] == false ? (r['error'] as String? ?? 'failed') : null);
    notifyListeners();
  }

  Future<void> refreshHybridStatus() async {
    final engine = _engine;
    if (engine is! PlatformEngineAdapter) return;
    hybridStatus = await engine.hybridRoutingStatus();
    notifyListeners();
  }

  /// The location the USER picked on the flag wheel (v4.11, defect #8).
  /// The engine-reported [exitCountryCode] stays the only "connected to X"
  /// truth; this is the selector state the core consumes (M2).
  @override
  String? selectedCountryCode;

  /// v4.21 — per-family location picks (owner device-test round 3: «اپ
  /// باید انتخاب لوکیشن سایفون و تور رو یادش بمونه» + «برای سایفون و تور
  /// به انتخاب خودکار هم باید بزاریم … از قبل خودشون دارن»):
  /// 'auto' = the core's own choice (the built-in capability the owner
  /// named — no flag passed), else an ISO-3166 alpha-2 lowercase pick.
  /// Remembered per family and persisted.
  @override
  String psiphonLocation = LocationWheelPolicy.autoCode;

  @override
  String torLocation = LocationWheelPolicy.autoCode;

  /// Lantern — 'auto' (Radiance's fastest server) or a country from
  /// Lantern's live server list. Persisted like the other family picks.
  @override
  String lanternLocation = LocationWheelPolicy.autoCode;

  /// Lantern — the countries Lantern's server list offered on the last
  /// Lantern connect (disk-cached by [EgressLocations]); null until one.
  List<String>? liveLanternCountries;

  /// Swaps in a sanitized Lantern country set and caches it.
  void applyLanternCountries(List<String> codes) {
    final clean = EgressLocations.sanitizeCodes(codes);
    if (clean == null) return;
    if (listEquals(clean, liveLanternCountries)) return;
    liveLanternCountries = clean;
    unawaited(EgressLocations.saveLanternCountries(clean));
    notifyListeners();
  }

  /// Lantern settings page / wheel setter. A LIVE Lantern session switches
  /// servers at once (the sidecar's `/select`); otherwise it applies on
  /// the next connect.
  void setLanternLocation(String code) {
    final pick = LocationWheelPolicy.autoCode == code ||
            (code.length == 2 && code == code.toLowerCase())
        ? code
        : LocationWheelPolicy.autoCode;
    if (lanternLocation == pick) return;
    lanternLocation = pick;
    notifyListeners();
    final engine = _engine;
    if (engine is PlatformEngineAdapter &&
        _machine.current == VpnState.connected &&
        // v1.2.1 — only where Lantern is the EXIT (Lantern, Lantern over
        // WARP). Under «WARP over Lantern» a live server switch would cut
        // the WARP carrier mid-session, so the pick applies on the next
        // connect there.
        effectiveProtocol.isLanternExit) {
      unawaited(engine.applyLanternLocation(pick));
    }
  }

  /// v4.28 — the LIVE psiphon egress set: the network's own
  /// `AvailableEgressRegions` report harvested from the core log after a
  /// psiphon-family connect (owner round 5: «لوکیشن های واقعی، نه فیک»).
  /// null until the first report arrives — the wheel falls back to the
  /// standing seed. NOT a user choice: engine truth, never persisted as a
  /// preference (it is cached by [EgressLocations] instead).
  List<String>? livePsiphonRegions;

  /// v4.28 — the LIVE Tor exit-country set (Onionoo — running exit relays
  /// per country). null until the first fetch/cache-load; the wheel falls
  /// back to the bundled snapshot.
  List<String>? liveTorExitCountries;

  /// v4.28 — consumes the adapter's [EngineEgressRegions] event (or the
  /// app-start Onionoo refresh): swaps in a sanitized live set and saves
  /// the cache. A no-change swap does not wake the listeners.
  void applyPsiphonEgressRegions(List<String> regions) {
    final clean = EgressLocations.sanitizeCodes(regions);
    if (clean == null) return; // garbage is not a live set — keep the seed
    if (listEquals(clean, livePsiphonRegions)) return;
    livePsiphonRegions = clean;
    notifyListeners();
  }

  /// v4.28 — the Tor exit-country counterpart of the above.
  void applyTorExitCountries(List<String> codes) {
    final clean = EgressLocations.sanitizeCodes(codes);
    if (clean == null) return;
    if (listEquals(clean, liveTorExitCountries)) return;
    liveTorExitCountries = clean;
    notifyListeners();
  }

  /// v4.22 — direct setters for the SETTINGS pages (the Psiphon/Tor pages
  /// write their own family field regardless of the currently selected
  /// protocol; [selectLocation] stays the home-wheel path).
  void setPsiphonLocation(String code) {
    final pick = LocationWheelPolicy.autoCode == code ||
            (code.length == 2 && code == code.toLowerCase())
        ? code
        : LocationWheelPolicy.autoCode;
    if (psiphonLocation == pick) return;
    psiphonLocation = pick;
    notifyListeners();
  }

  void setTorLocation(String code) {
    final pick = LocationWheelPolicy.autoCode == code ||
            (code.length == 2 && code == code.toLowerCase())
        ? code
        : LocationWheelPolicy.autoCode;
    if (torLocation == pick) return;
    torLocation = pick;
    notifyListeners();
  }

  /// v4.21 — ONE commit path for every wheel settle/tap: routes the pick
  /// into the current family's field (psiphon / tor), or the plain wheel
  /// pick for non-family protocols. Never fires while a transition is in
  /// flight (the selector is locked then anyway).
  void selectLocation(String code) {
    if (_operationInFlight) return;
    final effective = effectiveProtocol;
    // Aether 2.5.0 — MASQUE H3 «handshake via» country / gool NAT64 exit:
    // the home wheel writes the core setting the Core page edits.
    if (effective == ProtocolId.gool) {
      setNat64ExitCode(code);
      return;
    }
    if (usesHandshakeWheel(effective)) {
      if (masqueWheelLock != MasqueWheelLock.none) return;
      setHandshakeViaCountry(code);
      return;
    }
    if (effective.isPsiphon) {
      if (psiphonLocation == code) return;
      psiphonLocation = code;
      notifyListeners();
    } else if (effective.isTor) {
      if (torLocation == code) return;
      torLocation = code;
      notifyListeners();
    } else if (effective.usesLanternLocation) {
      setLanternLocation(code);
    } else {
      selectCountry(code);
    }
  }

  /// The pick the wheel should ANCHOR on for the current protocol (the
  /// family pick, or the plain selection for non-family protocols — the
  /// plain family's band is a post-connect display, so its cold anchor is
  /// the classic ایران default, never the AUTO sentinel).
  String get wheelAnchorCode {
    final effective = effectiveProtocol;
    if (effective == ProtocolId.gool) return nat64WheelCode(coreSettings.nat64Exit);
    if (usesHandshakeWheel(effective) &&
        masqueWheelLock == MasqueWheelLock.none) {
      return coreSettings.handshakeViaCountry.toLowerCase();
    }
    if (effective.isPsiphon) return psiphonLocation;
    if (effective.isTor) return torLocation;
    if (effective.usesLanternLocation) return lanternLocation;
    return selectedCountryCode ?? 'ir';
  }

  /// v4.21 — the wheel policy follows the EFFECTIVE mode: the psiphon and
  /// tor families are real selectors (owner: «در حالت تور انتخاب لوکیشن
  /// باید فعال باشه»), everything else keeps the plain display band
  /// (v4.15 #3 hide rule).
  bool get wheelSelectable => switch (effectiveProtocol) {
        ProtocolId.gool => true,
        ProtocolId.masque ||
        ProtocolId.mim => masqueWheelLock == MasqueWheelLock.none,
        final id => LocationWheelPolicy.selectable(id),
      };

  /// Owner round (2026-12-14): MIM runs the same HTTP/3 MASQUE hop, and the
  /// core honours `--handshake-via` there too (see
  /// [AetherArguments.handshakeViaValue]), so its home wheel follows
  /// MASQUE's rule exactly: selectable only with HTTP/2 OFF and «handshake
  /// via» = country; locked with HTTP/2 on, «via» off, or a custom proxy.
  static bool usesHandshakeWheel(ProtocolId id) =>
      id == ProtocolId.masque || id == ProtocolId.mim;

  /// Aether 2.5.0 — why the home wheel is locked for MASQUE: the wheel
  /// picks the `--handshake-via` region, which the core honours only on
  /// HTTP/3 (handoff.rs NeedsHttp3) and only in the «country» mode.
  MasqueWheelLock get masqueWheelLock {
    final c = coreSettings;
    if (c.h2Transport) return MasqueWheelLock.needsHttp3;
    if (c.handshakeViaMode != HandshakeViaMode.country) {
      return MasqueWheelLock.needsCountryMode;
    }
    // Owner round (2026-12-27): IPv6-only drops `--handshake-via`
    // ([AetherArguments.handshakeViaValue]; core handoff.rs Ipv6Only), so
    // the exit stays on the direct line — lock the wheel instead of showing
    // a country that is never applied.
    if (c.ipVersion == IpVersion.v6) return MasqueWheelLock.needsIpv4;
    return MasqueWheelLock.none;
  }

  /// The «handshake via» country set — the Psiphon egress regions (live
  /// report, else the seed), with the current pick kept in front when it
  /// is a valid code outside that set. Shared by the Core page wheel and
  /// the home wheel so both always offer the same flags.
  List<String> get handshakeCountryCodes {
    final regions = livePsiphonRegions ?? psiphonEgressRegions;
    final picked = coreSettings.handshakeViaCountry.toLowerCase();
    return [
      if (!regions.contains(picked) &&
          EgressLocations.sanitizeCodes([picked]) != null)
        picked,
      ...regions,
    ];
  }

  /// Writes the «handshake via» region (lowercase alpha-2) — from the home
  /// wheel or the Core page.
  void setHandshakeViaCountry(String code) {
    final c = code.trim().toLowerCase();
    if (c.length != 2 || c == LocationWheelPolicy.autoCode) return;
    if (coreSettings.handshakeViaCountry == c) return;
    updateCore((s) => s.handshakeViaCountry = c);
  }

  /// Writes gool's NAT64 exit from a wheel code ('auto' | nl | gb | fi | us).
  void setNat64ExitCode(String code) {
    final next = nat64ExitFromCode(code);
    if (next == null) return;
    // Pro mode — a pick on the wheel (home or simple view) is the user
    // taking the NAT64 choice back: the Pro override returns to «follow».
    final overridden = coreSettings.pro.nat64Mode != Nat64ProMode.follow;
    if (coreSettings.nat64Exit == next && !overridden) return;
    updateCore((s) {
      s.nat64Exit = next;
      s.pro.nat64Mode = Nat64ProMode.follow;
    });
  }

  /// The allowed wheel entries for the current protocol — family modes
  /// carry the AUTO entry first; null = the whole flag manifest (plain
  /// modes, post-connect display).
  ///
  /// v4.28 — the family sets are the LIVE truth when one exists: the
  /// psiphon set the core itself reported ([livePsiphonRegions]) and the
  /// Tor exit countries from Onionoo ([liveTorExitCountries]); the
  /// policy falls back to the standing seeds (psiphonEgressRegions /
  /// torExitCountrySnapshot) when no live set has arrived yet.
  List<String>? get wheelAllowedCodes {
    final effective = effectiveProtocol;
    if (effective == ProtocolId.gool) return nat64WheelCodes;
    if (usesHandshakeWheel(effective) &&
        masqueWheelLock == MasqueWheelLock.none) {
      return handshakeCountryCodes;
    }
    return _familyAllowedCodes;
  }

  List<String>? get _familyAllowedCodes =>
      LocationWheelPolicy.allowedCodes(
        effectiveProtocol,
        psiphonRegions: livePsiphonRegions,
        torExits: liveTorExitCountries,
        lanternCountries: liveLanternCountries,
      );

  /// v4.21 — true when the wheel runs on the FULL manifest with the AUTO
  /// entry prepended (the tor family + the reverse modes).
  bool get wheelAutoEntry =>
      LocationWheelPolicy.autoEntry(effectiveProtocol);

  /// Wheel selection commit for the PLAIN family (flag snap / tap).
  /// Ignored while an operation is in flight so the selector can never
  /// fight a running transition. Family modes commit through
  /// [selectLocation] instead.
  void selectCountry(String code) {
    if (_operationInFlight) return;
    if (selectedCountryCode == code) return;
    selectedCountryCode = code;
    notifyListeners();
  }

  /// v1.0.1 — the app's DEFAULT protocol is MASQUE (owner decree:
  /// «پروتکل دیفالت اپ رو ماسک قرار بده»). The v4.19 cold default was
  /// WireGuard; the fresh install and the factory reset now both land on
  /// MASQUE — Aether's own default protocol.
  ///
  /// v4.21 — SINGLE KNOB again (owner: the v4.20 chain/leg split was not
  /// good UX — «لطفا به حالت قبل برشگردون»): the field holds the committed
  /// mode directly — a plain tile OR a family member.
  @override
  ProtocolId selectedProtocol = ProtocolId.masque;

  /// The mode the engine runs and the UI shows — with the single-knob
  /// revert this is simply the committed selection.
  ProtocolId get effectiveProtocol => selectedProtocol;

  /// v4.16 — protocol selection with notify (the sheet binds here; tapping
  /// a tile commits the protocol and auto-pops back to the home).
  void selectProtocol(ProtocolId id) {
    if (selectedProtocol == id) return;
    selectedProtocol = id;
    notifyListeners();
  }

  /// Test seam: forces the «this is the Windows host» answer.
  @visibleForTesting
  static bool? debugWindowsHost;

  static bool get _windowsHost =>
      debugWindowsHost ?? (!kIsWeb && Platform.isWindows);

  /// True when the picked mode is the Windows System Proxy mode (Proxy +
  /// the system-proxy switch — the switch only exists on Windows).
  bool get systemProxyModeActive =>
      _windowsHost &&
      connectionMode == ConnectionMode.proxy &&
      coreSettings.systemProxy;

  /// r33 (owner, item 5) — the local proxy address the CURRENT session
  /// serves (set by the engine once the port is fixed — 127.0.0.1:1819,
  /// 1820 for Tor over WARP, …); null when no session holds one.
  ProxyEndpoint? proxyEndpoint;

  /// The «127.0.0.1:port» the home screen shows under the connect button:
  /// only in PROXY mode, only while connecting/connected with a known port.
  ///
  /// S3.10 (item 1) — NOT in the Windows SYSTEM PROXY mode: there the OS
  /// proxy itself points at the routing front (the user configures
  /// nothing by hand), so the core's raw address/port is not shown on the
  /// home screen. The plain Proxy mode keeps it (the user copies it into
  /// an app's settings).
  String? get visibleProxyAddress {
    final ep = proxyEndpoint;
    if (ep == null || connectionMode != ConnectionMode.proxy) return null;
    if (systemProxyModeActive) return null;
    final st = state;
    if (st != VpnState.connected &&
        st != VpnState.connecting &&
        st != VpnState.reconnecting) {
      return null;
    }
    return '${ep.host}:${ep.port}';
  }

  /// v4.16 — «حالت اتصال» (تونل/پروکسی); the engine consumes it (M2 — see
  /// [ConnectionMode]). r33 (owner): the factory default is the VPN
  /// TUNNEL — the same pick the fresh-install restore always seeded, now
  /// also the store's own value so no failed/partial restore can ever
  /// surface proxy as a «default».
  @override
  ConnectionMode connectionMode = ConnectionMode.tunnel;

  void setConnectionMode(ConnectionMode mode) {
    if (connectionMode == mode) return;
    connectionMode = mode;
    notifyListeners();
  }

  /// v4.16 — «سرعت اسکن» 1..5 (the sheet frame ships the widest pill = 5
  /// selected). The engine consumes it (M2 — scan profile).
  ///
  /// v4.44 (the owner's round 7, the WireGuard report) — the DEFAULT is
  /// now 4 = «balanced», the pinned core's OWN non-interactive default
  /// (select_scan_mode_str, lib.rs: the answer to the prompt the CLI
  /// would give) — the posture the same core connects with in the other
  /// app the owner compared against. The old default 5 (turbo) scans the
  /// THINNEST (40 samples/CIDR, 1 port wave, first-success exit on WG)
  /// and on a filtered network can find no endpoint where balanced
  /// (120 samples, 3 waves) does. A persisted pick is untouched — only
  /// fresh installs and resetToDefaults land here.
  ///
  /// v1.0.2 (owner: «حالت دیفالتش رو بزار روی توربو») — the default is
  /// TURBO (5) again, now that the scan profile has its own control on
  /// the Aether core page; the persisted key moved (SettingsKeys) so every
  /// install starts this release on turbo once.
  @override
  int scanSpeed = 5;

  void setScanSpeed(int level) {
    final clamped = level.clamp(1, 5);
    if (scanSpeed == clamped) return;
    scanSpeed = clamped;
    notifyListeners();
  }

  HomeLook _homeLook = HomeLook.one;

  /// The home look; look 3 also rounds the shape language ([AethShape]).
  HomeLook get homeLook => _homeLook;
  set homeLook(HomeLook look) {
    _homeLook = look;
    AethShape.rounder = look == HomeLook.psiphon;
  }
  /// Round 27 — the fresh-install (and corrupt-value) default is Dynamic
  /// (پویا); a saved pick is restored untouched.
  MotionStyle animationStyle = MotionStyle.dynamic;

  /// Round 25 (item 7) — Appearance → protocol picker style.
  ProtocolPickerStyle protocolPickerStyle = ProtocolPickerStyle.tiles;

  void setProtocolPickerStyle(ProtocolPickerStyle style) {
    if (protocolPickerStyle == style) return;
    protocolPickerStyle = style;
    notifyListeners();
  }

  /// v4.25 — the master animation kill-switch (appearance page: «خاموش
  /// کردن همهٔ انیمیشن‌ها»). When false, EVERY animated surface renders
  /// without non-essential motion: [effectiveMotionStyle] clamps to
  /// [MotionStyle.off] regardless of the picked style (the pick itself
  /// stays remembered — flipping the switch back restores it).
  bool animationsEnabled = true;

  void setAnimationsEnabled(bool on) {
    if (animationsEnabled == on) return;
    animationsEnabled = on;
    notifyListeners();
  }

  /// Connection details — open the details sheet by itself each time a
  /// connection is made (default OFF: the sheet is always one tap away on
  /// the location header).
  bool showConnectionDetailsOnConnect = false;

  void setShowConnectionDetailsOnConnect(bool on) {
    if (showConnectionDetailsOnConnect == on) return;
    showConnectionDetailsOnConnect = on;
    notifyListeners();
  }

  // ---- v4.22 settings sub-pages ----

  /// The fine-grained Aether core layer (fragment / TLS / transport /
  /// engine / family expert knobs) — owned here, mutated through
  /// [updateCore], consumed by the platform adapter, persisted as one
  /// JSON blob by the persistence layer.
  @override
  CoreSettings coreSettings = CoreSettings();

  /// The single commit path for every sub-page mutation (notify + the
  /// debounced save); changes apply from the NEXT connect.
  void updateCore(void Function(CoreSettings) mutate) {
    mutate(coreSettings);
    notifyListeners();
  }

  /// Interface-language override: null = follow the system (default),
  /// else 'fa' | 'en' | 'ru' | 'zh' | 'tk' — validated, anything else keeps
  /// the previous value. v4.23: 'tk' joins (the onboarding wizard ships a
  /// Turkmenistan tile); the SHELL maps it onto the English Material
  /// locale — AppStrings carries the tk→en fallback (documented gap until
  /// native Turkmen review + flutter_localizations coverage).
  ///
  /// r33 (owner): the factory value is Persian ('fa') — the fresh-install
  /// restore always seeded it; the store now starts there too, so the
  /// applied locale and the onboarding's language pick can never disagree
  /// (a failed restore used to leave null → the English system locale
  /// while the picker showed Iran). null stays a valid user pick
  /// («system»).
  String? appLocale = 'fa';

  static const Set<String> supportedLocaleCodes = {'fa', 'en', 'ru', 'zh', 'tk'};

  void setAppLocale(String? code) {
    final pick = (code == null || supportedLocaleCodes.contains(code))
        ? code
        : appLocale;
    if (appLocale == pick) return;
    appLocale = pick;
    notifyListeners();
  }

  // Round 26 — the «background patterns» and «home map approximate
  // location» settings are GONE (owner: not useful). Their behaviour is
  // fixed at the former defaults: the side patterns always render on Look
  // 1 (and the speed test), and the Look 2 map always shows the
  // approximate IP-location pin while disconnected.

  /// Round 26 — the «Button» picker style: advance to the next protocol
  /// of [protocolCycleOrder]. Rides [selectProtocol] — the SAME commit
  /// path the sheet uses, so a switch while connected behaves identically.
  ProtocolId cycleProtocol() {
    final next = nextProtocolInCycle(selectedProtocol);
    selectProtocol(next);
    return next;
  }

  // ---- v4.34 LIGHT MODE (owner round 10) · v4.40 the AUTO pick (round 15) ----

  /// The app theme — LIGHT by default (v6.1, owner: «اپ باید به صورت
  /// دیفالت روی حالت لایت مود باشه»; every build before v6.1 shipped
  /// night). The top-bar sun/moon tile flips it and the shell cross-fades
  /// the whole palette (see AethoneApp).
  ///
  /// v4.40 — this is the RESOLVED mode; the PERSISTED preference is
  /// [themePick] (night / light / auto). While the pick is AUTO the store
  /// keeps re-resolving this field by the local clock (06:00–18:00 light —
  /// see [resolveAutoTheme]); a fixed pick writes its own mode here.
  AethThemeMode themeMode = AethThemeMode.light;

  /// The persisted appearance pick (owner round 15: «حالت خودکار … از ساعت
  /// 6 صبح تا 6 عصر لایت، از 6 عصر تا 6 صبح نایت»). AUTO delegates the
  /// mode to the clock; the other two pin it. v6.1 — the factory pick is
  /// LIGHT (the owner's default-mode decree); an existing install's saved
  /// pick always wins on restore.
  AethThemePick themePick = AethThemePick.light;

  void setThemeMode(AethThemeMode mode) {
    if (themeMode == mode) return;
    themeMode = mode;
    notifyListeners();
  }

  /// Commits the appearance pick: a FIXED pick resolves [themeMode] right
  /// away; AUTO re-resolves by the clock now AND at every boundary (the
  /// shell owns the re-check timer). Notifies exactly ONCE per change —
  /// [setThemeMode] is not used internally for exactly that reason.
  void setThemePick(AethThemePick pick) {
    if (themePick == pick) return;
    themePick = pick;
    final AethThemeMode target = switch (pick) {
      AethThemePick.night => AethThemeMode.night,
      AethThemePick.light => AethThemeMode.light,
      AethThemePick.auto => resolveAutoTheme(DateTime.now()),
    };
    themeMode = target; // set directly — ONE notification, below
    notifyListeners();
  }

  /// v4.40 — the AUTO schedule tick (the shell calls it every minute while
  /// the pick is AUTO): moves [themeMode] when the 06:00/18:00 boundary
  /// crosses. Returns true when the mode changed (the shell re-tweens).
  bool applyAutoThemeSchedule(DateTime localNow) {
    if (themePick != AethThemePick.auto) return false;
    final target = resolveAutoTheme(localNow);
    if (themeMode == target) return false;
    themeMode = target;
    notifyListeners();
    return true;
  }

  /// The top-bar tile: flips to the OPPOSITE of the currently-resolved
  /// mode (the tile shows the sun/moon of what IS, so the tap lands on
  /// what the user sees); an AUTO pick exits to that fixed opposite.
  void toggleThemeMode() => setThemePick(themeMode == AethThemeMode.night
      ? AethThemePick.light
      : AethThemePick.night);

  // ---- the dynamic accent (blue-identity redesign) ----

  /// The brand accent pick (Settings → Appearance → Accent color). Blue on a
  /// fresh install; persisted by [SettingsPersistence] and restored before
  /// the first frame. Purely presentational: changing it never touches the
  /// connection state machine or the engine.
  AethAccent accent = AethAccent.brandDefault;

  void setAccent(AethAccent next) {
    if (accent == next) return;
    accent = next;
    notifyListeners();
  }

  // ---- v4.40 — the desktop close behavior (owner round 15) ----

  /// What the window's close button does (desktop only): ASK every time
  /// (the owner's ask-dialog — the default), or a REMEMBERED direct action
  /// («انتخابش دفعه بعد هم اعمال بشه مستقیم»). The dialog's checkbox
  /// writes the remembered pick here.
  CloseBehavior closeBehavior = CloseBehavior.ask;

  void setCloseBehavior(CloseBehavior behavior) {
    if (closeBehavior == behavior) return;
    closeBehavior = behavior;
    notifyListeners();
  }

  /// v4.40 — «بازنشانی تنظیمات» (general settings): every USER preference
  /// returns to its factory value; the debounced save persists them all on
  /// the next tick. The wizard flag STAYS completed (a reset must never
  /// force a user back through onboarding), and the engine truth caches
  /// (SMART scorecard, live egress sets) are ENGINE data, not settings —
  /// they survive untouched.
  void resetToDefaults() {
    // r33 — the factory language / mode follow the fresh-install defaults.
    appLocale = 'fa';
    homeLook = HomeLook.one;
    protocolPickerStyle = ProtocolPickerStyle.tiles;
    animationStyle = MotionStyle.dynamic;
    animationsEnabled = true;
    showConnectionDetailsOnConnect = false;
    themePick = AethThemePick.light;
    themeMode = AethThemeMode.light;
    accent = AethAccent.brandDefault;
    closeBehavior = CloseBehavior.ask;
    scanSpeed = 5;
    selectedProtocol = ProtocolId.auto;

    // IAPE — a reset keeps the intelligent Auto (the fresh-install default).
    protocolModeSmart = true;
    connectionMode = ConnectionMode.tunnel;
    selectedCountryCode = null;
    coreSettings = CoreSettings();
    ahreAllowTransportSwitch = true;
    ahreTransportSwitchExplicit = false;
    notifyListeners();
  }

  // ---- v4.23 onboarding («صفحه شروع», re-cut v6 as «صفحه ورود») ----

  /// True once the first-run login has been completed — the shell shows
  /// [LoginFlow] until then, and the flag persists so the login runs
  /// exactly once per install.
  bool onboardingComplete = false;

  /// Commits the wizard: flips [onboardingComplete] (the debounced save
  /// writes it) and notifies so the shell can hand over to the home.
  void completeOnboarding() {
    if (onboardingComplete) return;
    onboardingComplete = true;
    notifyListeners();
  }

  /// Effective style after the master kill-switch and the OS
  /// reduce-motion clamp (in that order — a disabled app never animates,
  /// whatever the accessibility setting says).
  MotionStyle effectiveMotionStyle(BuildContext context) {
    if (!animationsEnabled) return MotionStyle.off;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return reduce ? clampForReduceMotion(animationStyle) : animationStyle;
  }

  // ---- actions ----

  /// Connect. Multi-tap safe: while an operation is in flight, subsequent
  /// taps are ignored (they do NOT queue a second transition).
  /// Retry from `failed`/`reconnecting` enters `connecting` directly
  /// (prompt §8: «از Failed یا Reconnecting هنگام تلاش مجدد به Connecting برو»).
  Future<void> connect() async {
    if (_operationInFlight) return;
    if (state == VpnState.connected ||
        state == VpnState.connecting ||
        state == VpnState.starting ||
        state == VpnState.waitingForPermissions ||
        state == VpnState.disconnecting) {
      return;
    }
    // A fresh user intent supersedes any cancelled-walk residue.
    _cancelledWalk = false;
    _operationInFlight = true;
    sessionProtocol = selectedProtocol;
    _sessionChoices = _choicesKey();
    notifyListeners();
    try {
      switch (state) {
        case VpnState.failed:
        case VpnState.reconnecting:
          _apply(VpnState.connecting);
        default:
          _apply(VpnState.starting);
      }
      await _engine.connect();
    } catch (e) {
      _fail(errorCode: 'engineException', message: e.toString());
    } finally {
      _operationInFlight = false;
      notifyListeners();
    }
  }

  /// Disconnect — or, while the engine walk (starting/…/connecting) is in
  /// flight, CANCEL the pending connection (owner device test #3: «حین
  /// اتصال کاربر باید بتونه اتصال رو کنسل کنه»). The state machine allows
  /// every walk state → disconnecting, and the platform adapter aborts its
  /// walk at the next checkpoint; the cancel owns the terminal state.
  Future<void> disconnect() async {
    if (_cancelling) return;
    final current = state;
    if (current == VpnState.disconnected || current == VpnState.disconnecting) {
      return;
    }
    final isCancel = _cancelableStates.contains(current);
    // A cancel interrupts the in-flight walk ON PURPOSE; a plain disconnect
    // (from connected/failed/reconnecting) still honors the single-flight
    // guard so it can never race a connect that is not running.
    if (!isCancel && _operationInFlight) return;
    _cancelling = isCancel;
    if (isCancel) _cancelledWalk = true;
    _operationInFlight = true;
    notifyListeners();
    try {
      _apply(VpnState.disconnecting);
      await _engine.disconnect();
    } catch (e) {
      _fail(errorCode: 'engineException', message: e.toString());
    } finally {
      _operationInFlight = false;
      _cancelling = false;
      notifyListeners();
    }
  }

  /// Retry from Failed/Reconnecting → Connecting (prompt §8).
  Future<void> retry() async {
    if (state == VpnState.failed || state == VpnState.reconnecting) {
      await connect();
    }
  }

  void setHomeLook(HomeLook look) {
    if (homeLook == look) return;
    homeLook = look;
    notifyListeners();
  }

  void setMotionStyle(MotionStyle style) {
    if (animationStyle == style) return;
    animationStyle = style;
    notifyListeners();
  }

  // ---- engine event mapping ----

  void _onEvent(EngineEvent event) {
    // r33 — a log line changes no store field: notifying for it rebuilt
    // every store listener (the whole home screen, the tray sync) once per
    // core/tor line — dozens of times a second during a Tor bootstrap.
    if (event is EngineLogLine) return;
    switch (event) {
      case EngineStateChanged(
        state: final eventState,
        errorCode: final errorCode,
        message: final message,
      ):
        // v4.19 (#3) — a cancelled walk's stale emission must never fight
        // the cancel: between the adapter's _disconnecting checkpoint and
        // its emission there is an unavoidable event-loop window, and the
        // emission may even land AFTER the machine already reached
        // `disconnected`. While disconnecting — or after a cancel until a
        // fresh connect starts — progress emissions from the aborted walk
        // are dropped; the cancel owns the terminal state (otherwise the
        // late `connected` would land as an illegalTransition failure).
        final cancelResidue = _cancelledWalk &&
            (_machine.current == VpnState.disconnecting ||
                _machine.current == VpnState.disconnected);
        if ((cancelResidue || _machine.current == VpnState.disconnecting) &&
            (eventState == VpnState.connected ||
                eventState == VpnState.connecting ||
                eventState == VpnState.starting ||
                eventState == VpnState.waitingForPermissions)) {
          break;
        }
        if (eventState == VpnState.failed) {
          _fail(errorCode: errorCode, message: message);
        } else {
          _apply(eventState);
        }
      case EngineHealthProbeFailed():
        if (state == VpnState.connected) {
          _apply(VpnState.reconnecting);
        }
      case EngineEndpointChanged(:final endpoint):
        // r33 (owner, item 5) — the live session's local proxy address
        // (proxy mode): the home screen shows / copies it.
        proxyEndpoint = endpoint;
      case EngineStatsUpdated(
        :final pingMs,
        :final downBytes,
        :final upBytes,
        :final exitCountryCode,
      ):
        // UI polish 12-11 — the stats tick no longer drives the readout:
        // an adapter with an on-demand probe owns it entirely (its
        // connect-time sample is the warm-up reading the owner saw as
        // «always high»); a probe-less adapter (preview / scripted)
        // fills it with the FIRST sample after the landing, or the first
        // one after a tap — and the value then stays put.
        if (pingMs != null &&
            _engine is! EnginePingProbe &&
            state == VpnState.connected &&
            (pingReadout == PingReadout.warming ||
                pingReadout == PingReadout.measuring)) {
          _pingTimer?.cancel();
          _pingTimer = null;
          this.pingMs = pingMs;
          pingReadout = PingReadout.ready;
        }
        this.downBytes = downBytes;
        this.upBytes = upBytes;
        // v4.31 — null means "no DISPLAYABLE exit this report": the
        // adapter strips GeoIP pseudo-countries (loc=T1, the Tor network —
        // no flag, no name) to null. Keep the last real exit (e.g. the
        // post-connect Onionoo resolution) instead of erasing it; every
        // new session clears the field on the connecting transition
        // anyway.
        // v1.0.2 — a Lantern session shows the country of the server the
        // sidecar actually holds (resolved from its own /servers), never a
        // GeoIP guess of the exit address that can lag a server switch.
        if (exitCountryCode != null && !_lanternExitPinned) {
          this.exitCountryCode = exitCountryCode;
        }
      case EngineEgressRegions(:final regions):
        applyPsiphonEgressRegions(regions);
      case EngineLanternServers(:final countries):
        applyLanternCountries(countries);
      case EngineExitLocationResolved(:final location):
        // Same lifetime as the stats' exit country: applied while a walk
        // or session is live; a late event after the session ended is
        // dropped (never parks a stale point on the disconnected map).
        if (_machine.current != VpnState.disconnected &&
            _machine.current != VpnState.failed &&
            _machine.current != VpnState.disconnecting) {
          exitLocation = location;
        }
      case EngineConnectionDetails(:final details, :final announce):
        // Same lifetime as the other post-connect resolutions: a late
        // harvest from a superseded walk never parks stale details.
        // 2026-12-22 — a quiet re-send (adopted session, transient
        // recovery) fills the panel without re-opening it.
        if (_machine.current == VpnState.connected) {
          _detailsFallbackTimer?.cancel();
          connectionDetails = details;
          if (announce) connectionDetailsSerial++;
        }
      case EngineExitCountryResolved(:final code):
        // v4.31 — the REAL country behind a Tor exit (the trace only says
        // T1): apply it while — and only while — a session is actually
        // connected; a late resolution from a superseded walk must never
        // park a stale flag on the disconnected home screen.
        if (_machine.current == VpnState.connected) {
          exitCountryCode = code;
          if (effectiveProtocol.isLanternExit) _lanternExitPinned = true;
        }
      case EngineSmartAttempt(
          :final candidate,
          :final attempt,
          :final total,
          :final measuring,
        ):
        // v4.32 — the explicit, observable SMART chain (spec §7.2): the
        // connecting card shows which candidate is being tried; v4.34 —
        // or that its quality is being measured.
        smartAttempt = (
          candidate: candidate,
          attempt: attempt,
          total: total,
          measuring: measuring,
        );
      case EngineSmartResolved(:final protocol, :final leg, :final tile):
        // v4.32 — a candidate's walk reached Connected: the session runs
        // THIS protocol (the status card shows it instead of the generic
        // AUTO). Applies only while connected — a late event from a
        // superseded walk never parks a stale resolution.
        if (_machine.current == VpnState.connected) {
          smartResolvedProtocol = protocol;
          smartResolvedLeg = leg;
          smartAttempt = null;
          if (tile != null) sessionProtocol ??= tile;
        }
      case EngineLogLine():
        break; // handled above (no state — no notify)
    }
    notifyListeners();
  }

  void _apply(VpnState next) {
    // Dedupe: adapters may re-report the state the store already entered.
    if (next == _machine.current) return;
    if (!VpnStateMachine.isValidTransition(_machine.current, next)) {
      // An illegal jump is a bug in the adapter: fail loudly, never fake.
      _fail(
        errorCode: 'illegalTransition',
        message: '${_machine.current} → $next refused by the state machine',
      );
      return;
    }
    if (next == VpnState.disconnected || next == VpnState.disconnecting) {
      proxyEndpoint = null; // the session's listener is going away
    }
    if (next == VpnState.disconnected || next == VpnState.connecting) {
      // Leaving/never-reaching connected ⇒ no stale ping/exit data.
      pingMs = null;
      exitCountryCode = null;
      exitLocation = null;
      connectionDetails = null;
      _lanternExitPinned = false;
      downBytes = 0;
      upBytes = 0;
      // v4.32 — the SMART session residue clears with everything else.
      smartResolvedProtocol = null;
      smartResolvedLeg = null;
      if (next == VpnState.disconnected) {
        smartAttempt = null;
        sessionProtocol = null;
        _sessionChoices = null;
      }
    }
    final from = _machine.current;
    _machine.transition(next);
    sessionClock.onTransition(from, next);
    if (next == VpnState.connected) {
      _startPingSession();
      // The real adapter only (preview / scripted engines in tests and
      // the UI preview report their own details or none on purpose).
      if (connectionDetails == null && _engine is PlatformEngineAdapter) {
        _armDetailsFallback();
      }
    } else if (from == VpnState.connected) {
      _detailsFallbackTimer?.cancel();
      // reconnecting keeps the last value on record (the header hides it
      // anyway); every other exit already cleared it above.
      _stopPingSession(clear: next != VpnState.reconnecting);
    } else if (pingReadout != PingReadout.idle) {
      _stopPingSession(clear: true);
    }
    if (next == VpnState.connected) {
      // Owner v4.12: a SMALL haptic pulse the moment the connection really
      // lands (state-machine-verified, never on a fake/optimistic path).
      // v1.0.2 — the same owner-approved pulse, now through the shared
      // [AethHaptics] vocabulary (commit = mediumImpact, unchanged bytes).
      AethHaptics.commit();
    }
  }

  void _fail({String? errorCode, String? message}) {
    lastErrorCode = errorCode;
    lastErrorMessage = message;
    proxyEndpoint = null;
    // A failed session has no exit anymore (the map never shows a stale
    // point once the tunnel is gone).
    exitLocation = null;
    _stopPingSession(clear: true);
    // v1.0.2 — the failure's own heavy word, fired ON THE EDGE (the store
    // is a state edge, never an animation callback — the hard rule).
    AethHaptics.failure();
    // any → failed is always legal (prompt §8).
    final from = _machine.current;
    _machine.transition(VpnState.failed);
    sessionClock.onTransition(from, VpnState.failed);
  }

  @override
  void dispose() {
    _subscription.cancel();
    _pingTimer?.cancel();
    _detailsFallbackTimer?.cancel();
    super.dispose();
  }
}
