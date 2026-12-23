/// AHRE — Coordinator (M3): the single entry point the engine adapter
/// calls. Owns the AHRE singletons (store v2, scorer, journal, network
/// intelligence) and turns the user's settings into a [RouteIntent].
///
/// Everything here is OFF unless [AhreFlags.orchestrator] is on. With the
/// flag off the adapter never calls [walk], so manual connect, base AUTO
/// (IAPE's MASQUE/WireGuard/gool/mim/Lantern ladder) and every existing
/// lifecycle path behave exactly as on the base branch.
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_assets.dart';
import '../iape/iape_store.dart';
import 'connection_orchestrator.dart';
import 'diagnostics_journal.dart';
import 'network_intelligence.dart';
import 'preflight.dart';
import 'route_catalog.dart';
import 'route_model.dart';
import 'ahre_build_config.dart';
import 'route_policy.dart';
import 'route_scorer.dart';
import 'route_store.dart';

/// Feature flags. Compile-time defaults from [AhreBuildConfig] — all ON in
/// release (production, owner decision 2026-12-21; kill switch
/// `AHRE_PRODUCTION=false`), opt-in in a Build B, off in the test binary.
abstract final class AhreFlags {
  /// M3: family AUTO walks through the orchestrator.
  static bool orchestrator = AhreBuildConfig.orchestrator;

  /// M5: Session Supervisor drives recovery/failover.
  static bool supervisor = AhreBuildConfig.supervisor;

  /// M6: reuse the live TUN for same-target recovery.
  static bool tunReuse = AhreBuildConfig.tunReuse;

  /// M7: zeptun native retarget / make-before-break. Device gate only.
  static bool nativeRetarget = AhreBuildConfig.nativeRetarget;

  /// M8: bounded preflight before a cold walk.
  static bool preflight = AhreBuildConfig.preflight;

  static Map<String, bool> snapshot() => {
    'orchestrator': orchestrator,
    'supervisor': supervisor,
    'tunReuse': tunReuse,
    'nativeRetarget': nativeRetarget,
    'preflight': preflight,
    'production': AhreBuildConfig.production,
    'testBuild': AhreBuildConfig.testBuild,
  };
}

/// The user's AHRE settings, as the engine adapter reads them from its
/// config source (ConnectionStore implements it; test fakes need not).
abstract interface class AhreSettingsSource {
  AutoScope get ahreAutoScope;
  bool get ahreAllowTransportSwitch;
}

/// The user's base (WARP leg) choice for one combined-mode family: Auto, or
/// a manual leg. Explicit — never a null standing in for Auto.
class BaseChoice {
  const BaseChoice.manual(WarpLeg this.leg) : auto = false;
  const BaseChoice.auto({this.leg}) : auto = true;

  final bool auto;

  /// The manual leg (also kept while Auto is on, so switching back to
  /// Manual restores it).
  final WarpLeg? leg;
}

class PrefsRouteKv implements IapeKv {
  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(RouteStore.prefsKey);
  @override
  Future<void> write(String value) async =>
      (await SharedPreferences.getInstance()).setString(
        RouteStore.prefsKey,
        value,
      );
  @override
  Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(RouteStore.prefsKey);
}

class AhreCoordinator {
  AhreCoordinator({
    required this.catalog,
    required IapeKv kv,
    int Function()? clock,
  }) : store = RouteStore(kv),
       _clock = clock {
    scorer = RouteScorer(store);
    intelligence = NetworkIntelligence(store);
    orchestrator = ConnectionOrchestrator(
      catalog: catalog,
      scorer: scorer,
      journal: journal,
      clock: clock,
    );
  }

  static AhreCoordinator? _instance;
  static AhreCoordinator get instance => _instance ??= AhreCoordinator(
    catalog: RouteCatalog.forPlatform(PlatformCaps.current()),
    kv: PrefsRouteKv(),
  );

  /// docs/shadow-mode.md §17.9 — the app's way out writes the AHRE route
  /// store when it changed since the last walk (it was written only at the
  /// end of a walk, so learning recorded during a session could be lost to
  /// a kill). Never creates the coordinator; never throws.
  static Future<void> flushIfLoaded() async {
    final i = _instance;
    if (i == null || !i.store.dirty) return;
    try {
      await i.store.flush();
    } catch (_) {}
  }

  final RouteCatalog catalog;
  final RouteStore store;
  final DiagnosticsJournal journal = DiagnosticsJournal();
  late final RouteScorer scorer;
  late final NetworkIntelligence intelligence;
  late final ConnectionOrchestrator orchestrator;

  /// M8: the socket prober a preflight uses (tests inject a fake).
  PreflightProber prober = SocketPreflightProber();
  final int Function()? _clock;
  bool _loaded = false;

  Future<void> load({IapeStore? v1}) async {
    if (_loaded) return;
    _loaded = true;
    await store.load(v1: v1);
  }

  /// The route the user's tile + MASQUE switch + base leg denote; null for
  /// the AUTO tile (IAPE owns it — docs/connection-model.md).
  static RouteCandidate? anchorOf(
    ProtocolId tile, {
    required bool h2,
    WarpLeg? leg,
  }) => tile == ProtocolId.auto
      ? null
      : RouteTiles.routeOf(tile, h2: h2, leg: leg);

  /// Whether a connect should go through AHRE at all: the orchestrator flag
  /// AND an explicit permission to move — a non-Fixed scope (route AUTO),
  /// or a combined tile whose base is Auto ([baseAuto]).
  static bool handles(
    ProtocolId tile,
    AutoScope scope, {
    bool baseAuto = false,
  }) {
    if (!AhreFlags.orchestrator) return false;
    if (anchorOf(tile, h2: false) == null) return false;
    if (scope != AutoScope.fixed) return true;
    return baseAuto && RouteTiles.legFamilyOf(tile) != null;
  }

  RouteIntent intent({
    required RouteCandidate anchor,
    required AutoScope scope,
    required bool h2,
    Set<RouteFamily>? enabledFamilies,
    bool allowTransportSwitch = false,
    PowerState power = const PowerState(),
    bool metered = false,
    Map<RouteFamily, BaseChoice> bases = const {},
  }) {
    final legs = <RouteFamily, WarpLeg>{};
    final auto = <RouteFamily>{};
    for (final e in bases.entries) {
      if (e.value.leg != null) legs[e.key] = e.value.leg!;
      if (e.value.auto) auto.add(e.key);
    }
    final anchorFamilyAuto = anchor.isHybrid && auto.contains(anchor.family);
    return RouteIntent(
      anchor: anchor,
      scope: scope,
      enabledFamilies: enabledFamilies ?? RouteFamily.values.toSet(),
      allowTransportSwitch: allowTransportSwitch,
      masqueTransport: h2 ? WarpTransport.h2 : WarpTransport.h3,
      batterySaver: power.batterySaver,
      metered: metered,
      legs: legs,
      baseAuto: auto,
      preferAnchor: !anchorFamilyAuto,
    );
  }

  Future<WalkResult> walk({
    required RouteIntent intent,
    required NetworkContext context,
    required PowerState power,
    required AttemptRunner run,
    required bool Function() cancelled,
    Duration? manualDeadline,
    NetworkGate? awaitNetwork,
    bool Function()? networkUsable,
    Duration Function(RouteCandidate route)? windowFor,
    RouteEvidenceSource? shadow,
  }) async {
    await load();
    final profile = intelligence.profile(
      context,
      power,
      manualDeadline: manualDeadline,
    );
    final res = await orchestrator.walk(
      intent: intent,
      profile: profile,
      run: run,
      cancelled: cancelled,
      awaitNetwork: awaitNetwork,
      // M8: no prober = no preflight (the flag is the only switch).
      preflight: AhreFlags.preflight ? prober : null,
      networkUsable: networkUsable,
      windowFor: windowFor,
      shadow: shadow,
    );
    if (store.dirty) {
      store.prune();
      await store.flush();
    }
    return res;
  }

  int now() => (_clock ?? () => DateTime.now().millisecondsSinceEpoch)();
}
