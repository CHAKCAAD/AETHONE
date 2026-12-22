/// Shadow Mode — the capability map (docs/shadow-mode.md §3), as code.
///
/// Given the live session (what really runs, on which loopback ports, in
/// which connection mode, on which platform) it answers, per route:
/// can Shadow probe it through its OWN real engine path right now
/// (category 1), only health-check its outer wire (2), or not at all (3),
/// and why. Pure function: no sockets, no platform calls.
///
/// The audit findings it encodes (all verified at the pinned sources):
///  * the Aether core runs IN-PROCESS and its CLI parser and reverse modes
///    write process-global `AETHER_*` variables at run time
///    (native/aether/aether/src/lib.rs `std::env::set_var` on
///    AETHER_UPSTREAM / AETHER_TOR / AETHER_PSIPHON / AETHER_MASQUE_HTTP2),
///    and the adapter sweeps the whole inventory before every start
///    (aether_env.dart). A second concurrent core would rewrite the
///    ACTIVE core's environment → a shadow WARP/Tor/Psiphon engine cannot
///    be started without risking the user's connection;
///  * the Lantern sidecar is a single-instance native object
///    (LanternSidecar.kt `object`, one `process`), fixed port 1822;
///  * a COMPOSITE session already runs a second engine whose listener is
///    reachable on loopback: «X over WARP» dials X through the core's main
///    listener 1819 (lib.rs `held` = the socks listener; tor/psiphon
///    `run_chain(through=held)`) so 1819 is the plain WARP leg; «Lantern
///    over WARP» likewise; «WARP over Lantern» keeps the sidecar's 1822 —
///    the plain Lantern leg. Those legs are probed through their own real
///    listener: category 1, at zero extra engine cost;
///  * the reverse modes' carrier (Tor/Psiphon under WARP) listens on a
///    port the core does not report → not addressable;
///  * Android: the app uid is ALWAYS outside its own VpnService
///    (AppScopePlanner: self in every disallow list, never in an allow
///    list), so the app's own direct sockets leave on the physical
///    network; Windows: zeptun's auto_route TUN catches aethone.exe's own
///    sockets (strict-route WFP only PERMITS them), so a direct-wire probe
///    in tunnel mode would ride the active route → invalid there.
library;

import '../../core/app_assets.dart' show ProtocolId;
import '../connection_state.dart' show ConnectionMode;
import 'shadow_model.dart';
import 'shadow_probe.dart' show TraceExpectation;

/// The read-only view of the live session the adapter exposes
/// (PlatformEngineAdapter.shadowSnapshot). [stamp] changes whenever the
/// session that owns the listeners changes — a probe whose stamp moved is
/// invalid ([InvalidReason.sessionChanged]).
class ShadowSessionSnapshot {
  const ShadowSessionSnapshot({
    required this.connected,
    required this.modeId,
    required this.activePort,
    required this.portOffset,
    required this.connectionMode,
    required this.generation,
    required this.tunnelSession,
    this.windows = false,
    this.android = false,
    this.recovering = false,
  });

  /// True only while the adapter's last emitted state is Connected.
  final bool connected;

  /// The resolved mode that really runs (composite id, e.g. torChain).
  final ProtocolId? modeId;
  final int activePort;
  final int portOffset;
  final ConnectionMode connectionMode;
  final int generation;
  final int tunnelSession;
  final bool windows;
  final bool android;

  /// A recovery/failover/protection hold is in progress.
  final bool recovering;

  String get stamp =>
      '$generation/$tunnelSession/${modeId?.name}/$activePort/${connectionMode.name}';

  static const ShadowSessionSnapshot idle = ShadowSessionSnapshot(
    connected: false,
    modeId: null,
    activePort: 0,
    portOffset: 0,
    connectionMode: ConnectionMode.proxy,
    generation: 0,
    tunnelSession: 0,
  );
}

/// The families the alternatives panel lists.
enum ShadowFamily { warp, tor, psiphon, lantern }

ShadowFamily familyOf(ProtocolId p) => switch (p) {
      ProtocolId.torChain || ProtocolId.torOnly || ProtocolId.torReverse =>
        ShadowFamily.tor,
      ProtocolId.psiphonChain ||
      ProtocolId.psiphonOnly ||
      ProtocolId.psiphonReverse =>
        ShadowFamily.psiphon,
      ProtocolId.lantern ||
      ProtocolId.lanternChain ||
      ProtocolId.lanternReverse =>
        ShadowFamily.lantern,
      _ => ShadowFamily.warp,
    };

/// What the EXIT of a mode is (for trace attestation).
TraceExpectation exitExpectation(ProtocolId p) => switch (p) {
      // WARP exits: plain legs and every «WARP over X».
      ProtocolId.masque ||
      ProtocolId.wireguard ||
      ProtocolId.gool ||
      ProtocolId.goolClassic ||
      ProtocolId.mim ||
      ProtocolId.torReverse ||
      ProtocolId.psiphonReverse ||
      ProtocolId.lanternReverse =>
        TraceExpectation.warp,
      ProtocolId.torChain || ProtocolId.torOnly => TraceExpectation.tor,
      _ => TraceExpectation.none,
    };

enum ShadowProbeMethod { socks, wire, none }

/// One row of the capability map for the current session.
class ShadowTarget {
  const ShadowTarget({
    required this.route,
    required this.category,
    required this.method,
    this.port,
    this.expectation = TraceExpectation.none,
    this.limit = ShadowLimit.none,
    this.family,
    this.isActive = false,
    this.sharesActiveEngine = false,
  });

  final ShadowRouteId route;
  final ShadowCategory category;
  final ShadowProbeMethod method;

  /// The loopback listener (socks method only).
  final int? port;
  final TraceExpectation expectation;
  final ShadowLimit limit;
  final ShadowFamily? family;

  /// The user's active route itself.
  final bool isActive;

  /// The leg runs inside the active session's engine set (its quality is
  /// measured under the active traffic's contention; noted in the UI).
  final bool sharesActiveEngine;

  bool get probeable => method != ShadowProbeMethod.none;
}

abstract final class ShadowCapability {
  /// The fixed listener map (transport_modes.dart, evidence-locked).
  static const int warpPort = 1819;
  static const int lanternPort = 1822;

  static bool _isWarpLeg(ProtocolId p) =>
      p == ProtocolId.masque ||
      p == ProtocolId.wireguard ||
      p == ProtocolId.gool ||
      p == ProtocolId.goolClassic ||
      p == ProtocolId.mim;

  /// The direct-wire health check is valid only where the app's own
  /// sockets provably leave on the physical network.
  static bool wirePathProven(ShadowSessionSnapshot s) {
    if (s.android) return true; // app uid outside its own VpnService
    // Desktop: only proxy mode (no TUN default route).
    return s.connectionMode == ConnectionMode.proxy;
  }

  static List<ShadowTarget> map(ShadowSessionSnapshot s) {
    final mode = s.modeId;
    if (!s.connected || mode == null) {
      return [
        for (final f in ShadowFamily.values)
          ShadowTarget(
            route: ShadowRouteId('family:${f.name}',
                protocol: _familyTile(f)),
            category: ShadowCategory.notEvaluable,
            method: ShadowProbeMethod.none,
            limit: ShadowLimit.notConnected,
            family: f,
          ),
      ];
    }
    final out = <ShadowTarget>[];
    final activeFamily = familyOf(mode);

    // (1) the active route itself, through its own listener.
    out.add(ShadowTarget(
      route: ShadowRouteId('active:${mode.name}', protocol: mode),
      category: ShadowCategory.independent,
      method: ShadowProbeMethod.socks,
      port: s.activePort,
      expectation: exitExpectation(mode),
      family: activeFamily,
      isActive: true,
    ));

    // (1) component legs of a composite session.
    final covered = <ShadowFamily>{};
    if (_isWarpLeg(mode)) covered.add(ShadowFamily.warp);
    if (mode == ProtocolId.torOnly) covered.add(ShadowFamily.tor);
    if (mode == ProtocolId.psiphonOnly) covered.add(ShadowFamily.psiphon);
    if (mode == ProtocolId.lantern) covered.add(ShadowFamily.lantern);
    if (mode == ProtocolId.torChain ||
        mode == ProtocolId.psiphonChain ||
        mode == ProtocolId.lanternChain) {
      out.add(ShadowTarget(
        route: ShadowRouteId('leg:warp',
            protocol: ProtocolId.masque, component: mode),
        category: ShadowCategory.independent,
        method: ShadowProbeMethod.socks,
        port: warpPort + s.portOffset,
        expectation: TraceExpectation.warp,
        family: ShadowFamily.warp,
        sharesActiveEngine: true,
      ));
      covered.add(ShadowFamily.warp);
    }
    if (mode == ProtocolId.lanternReverse) {
      out.add(ShadowTarget(
        route: ShadowRouteId('leg:lantern',
            protocol: ProtocolId.lantern, component: mode),
        category: ShadowCategory.independent,
        method: ShadowProbeMethod.socks,
        port: lanternPort + s.portOffset,
        family: ShadowFamily.lantern,
        sharesActiveEngine: true,
      ));
      covered.add(ShadowFamily.lantern);
    }

    // (2) WARP outer-wire health check — when WARP alone is not already
    // measured end to end.
    if (!covered.contains(ShadowFamily.warp)) {
      final proven = wirePathProven(s);
      out.add(ShadowTarget(
        route: const ShadowRouteId('wire:warp', protocol: ProtocolId.masque),
        category: proven
            ? ShadowCategory.healthCheckOnly
            : ShadowCategory.notEvaluable,
        method: proven ? ShadowProbeMethod.wire : ShadowProbeMethod.none,
        limit: proven ? ShadowLimit.none : ShadowLimit.platformPath,
        family: ShadowFamily.warp,
      ));
      covered.add(ShadowFamily.warp);
    }

    // (3) every other family: not evaluable now, with the reason.
    for (final f in ShadowFamily.values) {
      if (covered.contains(f)) continue;
      out.add(ShadowTarget(
        route: ShadowRouteId('family:${f.name}', protocol: _familyTile(f)),
        category: ShadowCategory.notEvaluable,
        method: ShadowProbeMethod.none,
        limit: switch (f) {
          ShadowFamily.lantern => ShadowLimit.singleInstanceSidecar,
          ShadowFamily.tor || ShadowFamily.psiphon =>
            ShadowLimit.sharedInProcessCore,
          ShadowFamily.warp => ShadowLimit.sharedInProcessCore,
        },
        family: f,
      ));
    }
    return out;
  }

  static ProtocolId _familyTile(ShadowFamily f) => switch (f) {
        ShadowFamily.warp => ProtocolId.masque,
        ShadowFamily.tor => ProtocolId.torOnly,
        ShadowFamily.psiphon => ProtocolId.psiphonOnly,
        ShadowFamily.lantern => ProtocolId.lantern,
      };
}
