/// IAPE — the app-side hub: the one engine instance, its shared_preferences
/// backend, the ProtocolId ↔ candidate mapping, the platform network
/// context read, and a [ChangeNotifier] for the settings card.
///
/// Engine truth, like the v4.32 scorecard: its own prefs keys, never part
/// of the SettingsPersistence snapshot (a settings restore must not
/// overwrite what the device measured).
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_assets.dart';
import '../lantern_platform.dart';
import 'iape_diagnostics.dart';
import 'iape_engine.dart';
import 'iape_model.dart';
import 'iape_store.dart';
import 'network_identity.dart';

export 'iape_engine.dart';
export 'network_identity.dart';
export 'iape_model.dart';
export 'iape_store.dart';

/// docs §17 — one Windows identity read → the [NetworkContext] the app uses
/// (and the [NetworkTrust] gate's record). Pure apart from the [trust]
/// record; the test harness drives it directly.
NetworkContext networkContextFromWindows(
  NetworkIdentityTracker tracker,
  WinNetRead read,
  int nowMs, {
  NetworkTrust? trust,
}) {
  final st = tracker.observe(read, nowMs);
  final ctx = NetworkContext(
    transport: read.transport,
    id: st.id,
    ipv4: read.ipv4 || !read.ipv6,
    ipv6: read.ipv6,
    metered: read.metered,
    tier: st.quality,
    settled: st.settled,
    epoch: st.epoch,
    reason: st.reason,
  );
  (trust ?? NetworkTrust.instance).record(ctx.key, st);
  return ctx;
}

/// docs §17.6 — the per-install network-id salt: random, kept in the
/// app's settings store, rotatable (rotation = every old id unmatchable).
/// Native never persists it.
class NetIdSaltStore {
  static const prefsKey = 'aethone.netid.salt';
  String? _salt;

  Future<String> read() async {
    final cached = _salt;
    if (NetIdSalt.valid(cached)) return cached!;
    final p = await SharedPreferences.getInstance();
    var s = p.getString(prefsKey);
    if (!NetIdSalt.valid(s)) {
      s = NetIdSalt.generate();
      await p.setString(prefsKey, s);
    }
    return _salt = s!;
  }

  Future<void> rotate() async {
    _salt = null;
    final p = await SharedPreferences.getInstance();
    await p.setString(prefsKey, NetIdSalt.generate());
  }
}

class PrefsIapeKv implements IapeKv {
  static const key = 'aethone.iape.store.v1';
  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(key);
  @override
  Future<void> write(String value) async =>
      (await SharedPreferences.getInstance()).setString(key, value);
  @override
  Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(key);
}

/// The auto-selectable set, in the cold-start exploration order (the
/// v4.34 ladder — MASQUE first in both transports — then Lantern last:
/// the slowest to start but the most resilient under heavy filtering).
/// Tor/Psiphon stay MODES the user picks (SMART_AUTO_SPEC §6.7); their
/// manual sessions are still recorded for the info card.
abstract final class IapeCandidates {
  static const masqueH3 = IapeCandidate('masque-h3', WireClass.udp, energyPrior: .35);
  static const masqueH2 = IapeCandidate('masque-h2', WireClass.tcp, energyPrior: .40);
  static const wireguard = IapeCandidate('wireguard', WireClass.udp, energyPrior: .20);
  // Audit D7 — gool/mim ride a MASQUE hop, so their evidence is kept per
  // transport (one key per H3/H2): a user who flips H2/H3 is ranked on the
  // transport that will really run. The old transport-less `gool`/`mim`
  // records are split once on load (IapeStore.splitLegacyTransportKeys).
  static const gool = IapeCandidate('gool-h3', WireClass.udp, energyPrior: .50);
  static const mim = IapeCandidate('mim-h3', WireClass.udp, energyPrior: .50);
  static const goolClassic = IapeCandidate('gool-classic', WireClass.udp, energyPrior: .45);
  static const lantern = IapeCandidate('lantern', WireClass.tcp, energyPrior: .55);

  /// Standalone Psiphon (owner decision 2026-12-19): an AUTO candidate in
  /// its own identity (`--psiphon-only`, never a hybrid). Same key as a
  /// manual Psiphon session, so the user's own Psiphon history counts.
  static const psiphon = IapeCandidate('psiphonOnly', WireClass.tcp, energyPrior: .60);

  /// gool/mim ride a MASQUE hop: their wire class follows the HTTP/2 switch.
  static IapeCandidate goolOn(bool h2) => h2
      ? const IapeCandidate('gool-h2', WireClass.tcp, energyPrior: .50)
      : gool;
  static IapeCandidate mimOn(bool h2) => h2
      ? const IapeCandidate('mim-h2', WireClass.tcp, energyPrior: .50)
      : mim;

  /// [allowTransportSwitch] (Smart Auto «allow HTTP/2 ⇄ HTTP/3», default
  /// on): off keeps only the user's own MASQUE transport ([h2First]);
  /// gool/mim always ride it.
  static List<IapeCandidate> ladder({
    required bool h2First,
    bool? lanternOk,
    bool allowTransportSwitch = true,
    bool psiphonOk = true,
  }) => [
        if (h2First) masqueH2 else masqueH3,
        if (allowTransportSwitch) (h2First ? masqueH3 : masqueH2),
        wireguard,
        goolOn(h2First),
        mimOn(h2First),
        goolClassic,
        if (psiphonOk) psiphon,
        if (lanternOk ?? LanternPlatform.supported) lantern,
      ];

  /// The tile a candidate runs as, plus its HTTP/2 transport for MASQUE.
  static ({ProtocolId tile, bool? h2}) tileOf(IapeCandidate c) =>
      switch (c.key) {
        'masque-h3' => (tile: ProtocolId.masque, h2: false),
        'masque-h2' => (tile: ProtocolId.masque, h2: true),
        'wireguard' => (tile: ProtocolId.wireguard, h2: null),
        'gool-h3' => (tile: ProtocolId.gool, h2: false),
        'gool-h2' => (tile: ProtocolId.gool, h2: true),
        'mim-h3' => (tile: ProtocolId.mim, h2: false),
        'mim-h2' => (tile: ProtocolId.mim, h2: true),
        'gool' => (tile: ProtocolId.gool, h2: null),
        'mim' => (tile: ProtocolId.mim, h2: null),
        'gool-classic' => (tile: ProtocolId.goolClassic, h2: null),
        'lantern' => (tile: ProtocolId.lantern, h2: null),
        'psiphonOnly' => (tile: ProtocolId.psiphonOnly, h2: null),
        _ => (tile: ProtocolId.masque, h2: null),
      };

  /// The candidate a session on [tile] counts as (manual connects too).
  /// Family modes record under their own key (stats only, never Auto).
  static IapeCandidate? ofTile(ProtocolId tile, {required bool h2}) =>
      switch (tile) {
        ProtocolId.masque || ProtocolId.auto => h2 ? masqueH2 : masqueH3,
        ProtocolId.wireguard => wireguard,
        ProtocolId.gool => goolOn(h2),
        ProtocolId.mim => mimOn(h2),
        ProtocolId.goolClassic => goolClassic,
        ProtocolId.lantern => lantern,
        ProtocolId.psiphonOnly => psiphon,
        ProtocolId.psiphonChain ||
        ProtocolId.psiphonReverse =>
          IapeCandidate(tile.name, WireClass.tcp, energyPrior: .6),
        ProtocolId.torOnly || ProtocolId.torChain || ProtocolId.torReverse =>
          IapeCandidate(tile.name, WireClass.tcp, energyPrior: .7),
        // v1.2 — the Lantern hybrids record under their own key (stats
        // only, never an Auto candidate: two cores, two bootstraps).
        ProtocolId.lanternChain || ProtocolId.lanternReverse =>
          IapeCandidate(tile.name, WireClass.tcp, energyPrior: .6),
      };
}

class IapeHub extends ChangeNotifier {
  /// Phase 2 — bounded in-memory diagnostics ring (docs/iape.md §10).
  final IapeDiagnostics diagnostics = IapeDiagnostics();

  IapeHub._(IapeKv kv) : store = IapeStore(kv) {
    engine = IntelligentProtocolEngine(
      store: store,
      candidates: IapeCandidates.ladder(h2First: false, lanternOk: true),
      timeouts: const {
        // Lantern fetches its config first: its cold start is honestly
        // slow, so it keeps a long window until it has history.
        'lantern': IapeTimeouts(
          floor: Duration(seconds: 30),
          ceiling: Duration(seconds: 120),
          unknown: Duration(seconds: 120),
        ),
        // Psiphon bootstraps its tunnel-core (server list, handshake):
        // like Lantern, a long cold window until it has history.
        'psiphonOnly': IapeTimeouts(
          floor: Duration(seconds: 30),
          ceiling: Duration(seconds: 120),
          unknown: Duration(seconds: 120),
        ),
      },
    );
  }

  static final IapeHub instance = IapeHub._(PrefsIapeKv());

  /// A private, in-memory hub (tests; never touches shared_preferences).
  @visibleForTesting
  factory IapeHub.memory() => IapeHub._(MemoryIapeKv())
    .._loaded = true
    .._platformReads = false;

  /// False in [IapeHub.memory]: the platform channel is not consulted.
  bool _platformReads = true;

  static const _policyKey = 'aethone.iape.policy';
  static const MethodChannel _channel = MethodChannel('aethone/engine');

  final IapeStore store;
  late final IntelligentProtocolEngine engine;
  bool _loaded = false;
  Timer? _flushDebounce;

  /// The live Auto status the home status card reads (null = no Auto
  /// walk/session right now).
  IapeReason? liveReason;
  IapeCandidate? livePick;
  NetworkContext lastContext = NetworkContext.unknown;

  AutoPolicy get policy => engine.policy;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    await store.load();
    try {
      final p = (await SharedPreferences.getInstance()).getString(_policyKey);
      engine.policy = AutoPolicy.values.firstWhere(
        (v) => v.name == p,
        orElse: () => AutoPolicy.balanced,
      );
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setPolicy(AutoPolicy p) async {
    if (engine.policy == p) return;
    engine.policy = p;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString(_policyKey, p.name);
    } catch (_) {}
  }

  /// Wipes everything learned (settings › Auto › clear history).
  ///
  /// docs §17.6: the network-id salt is rotated with it — learning that
  /// is gone must not be re-linkable to the networks it was about.
  Future<void> clearHistory() async {
    await store.reset();
    if (_platformReads && _windowsReader) {
      try {
        await _salt.rotate();
      } catch (_) {}
      identity.reset();
      NetworkTrust.instance.record('c:unknown', NetIdState.unknown);
    }
    liveReason = null;
    livePick = null;
    notifyListeners();
  }

  /// Reads the network the device is on (the UNDERLYING network, not our
  /// own VPN). Android only; elsewhere the coarse unknown bucket. Never
  /// throws, never blocks a connect for long.
  ///
  /// docs §17 — Windows: the native reader reports salted facts about the
  /// physical uplink (never the TUN); [identity] turns them into a tiered
  /// key and records it for the [NetworkTrust] gate. A failed/slow read is
  /// recorded as unknown, so a stale strong record can never keep the gate
  /// open.
  Future<NetworkContext> readContext() async {
    if (!_platformReads) return lastContext = NetworkContext.unknown;
    try {
      final args = _windowsReader ? {'salt': await _salt.read()} : null;
      final m = await _channel
          .invokeMethod<Map<Object?, Object?>>('networkContext', args)
          .timeout(const Duration(milliseconds: 800));
      if (WinNetRead.isWindowsShape(m)) {
        lastContext = networkContextFromWindows(
          identity,
          WinNetRead.fromPlatform(m!),
          _mono.elapsedMilliseconds,
        );
      } else {
        lastContext = NetworkContext.fromPlatform(m);
      }
    } catch (_) {
      lastContext = NetworkContext.unknown;
      if (_windowsReader) {
        NetworkTrust.instance.record('c:unknown', NetIdState.unknown);
      }
    }
    return lastContext;
  }

  /// docs §17 — the Windows identity tracker (one per process).
  final NetworkIdentityTracker identity = NetworkIdentityTracker();
  final NetIdSaltStore _salt = NetIdSaltStore();
  final Stopwatch _mono = Stopwatch()..start();
  static bool get _windowsReader {
    try {
      return Platform.isWindows;
    } catch (_) {
      return false;
    }
  }

  /// AHRE M8: battery saver + charging, read once per walk and only while
  /// AhreFlags.preflight is on. null = unreadable (the preflight then does
  /// not run).
  Future<({bool saver, bool charging})?> readPower() async {
    if (!_platformReads) return null;
    try {
      final m = await _channel
          .invokeMethod<Map<Object?, Object?>>('powerState')
          .timeout(const Duration(milliseconds: 500));
      final saver = m?['saver'];
      if (saver is! bool) return null;
      return (saver: saver, charging: m?['charging'] == true);
    } catch (_) {
      return null;
    }
  }

  /// The app process's CPU time in ms (Android `Process.getElapsedCpuTime`;
  /// the in-process Aether core included, the Lantern sidecar NOT).
  Future<int?> processCpuMs() async {
    if (!_platformReads) return null;
    try {
      return await _channel.invokeMethod<int>('processCpuMs');
    } catch (_) {
      return null;
    }
  }

  /// Batched persistence: mark dirty, write once after a quiet period
  /// (and immediately at session boundaries via [flushNow]).
  void touch() {
    notifyListeners();
    _flushDebounce?.cancel();
    _flushDebounce = Timer(const Duration(seconds: 3), () {
      unawaited(store.flush());
    });
  }

  Future<void> flushNow() async {
    _flushDebounce?.cancel();
    await store.flush();
    notifyListeners();
  }
}
