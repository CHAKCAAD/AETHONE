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
import '../iape/iape_model.dart' show IapeCandidate;
import '../iape/iape_hub.dart' show IapeCandidates;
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
    this.legId,
    this.h2 = false,
    this.netKnown = false,
    this.netValidated = false,
    this.netUsable = true,
    this.netEpoch = 0,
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

  /// v2 — the WARP leg a combined session REALLY runs (wireguard / masque /
  /// gool / goolClassic / mim tile), null for a plain mode. Lets Shadow file
  /// the leg's evidence under the exact route Auto knows (IAPE candidate /
  /// AHRE route), instead of a generic «WARP».
  final ProtocolId? legId;

  /// v2 — the MASQUE transport the session runs (HTTP/2 when true).
  final bool h2;

  /// v2 — the adapter's network sensor (Android: ConnectivityManager on the
  /// UNDERLYING network, no address read). [netKnown] false = no event yet
  /// (desktop): the control is unavailable, never assumed.
  final bool netKnown;

  /// The OS validated the underlying network (its own connectivity check
  /// passed) — the network-vs-route control (docs §14.4).
  final bool netValidated;

  /// Present and not behind a captive portal.
  final bool netUsable;

  /// The sensor's disruption counter (lost / switched / captive). A round
  /// that spans a change of it ran across a network change → invalid.
  final int netEpoch;

  String get stamp =>
      '$generation/$tunnelSession/${modeId?.name}/$activePort/${connectionMode.name}';

  /// The IAPE candidate the WARP leg counts as (null for a plain mode).
  IapeCandidate? get legCandidate =>
      legId == null ? null : IapeCandidates.ofTile(legId!, h2: h2);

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

/// v4 — [engine]: brought up in the separate-process probe engine
/// (probe_engine.dart) and measured end to end through its own listener.
enum ShadowProbeMethod { socks, wire, engine, none }

/// v4 (docs §17.4) — whether the separate probe engine may run now, and if
/// not, why (one reason for the whole WARP-alternatives block).
class ProbeAvailability {
  const ProbeAvailability.available() : limit = ShadowLimit.none;
  const ProbeAvailability.unavailable(this.limit);

  final ShadowLimit limit;
  bool get available => limit == ShadowLimit.none;

  static const ProbeAvailability off =
      ProbeAvailability.unavailable(ShadowLimit.needsIsolatedEngine);
}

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
    this.dependsOn = const {},
    this.tile,
    this.h2 = false,
    this.supplement = false,
  });

  /// v2 — a wire check beside an already measured WARP route: data for
  /// Auto's per-wire evidence, not a row of its own in the alternatives.
  final bool supplement;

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

  /// v2 — the families whose servers this route's path traverses (its
  /// FAILURE DOMAIN). Two routes are independent evidence about the device
  /// network only when these sets are disjoint: «Tor over WARP» and its own
  /// WARP leg both fail when WARP fails — that is a WARP fault, not «the
  /// network is down» (the v1 round analysis treated them as independent).
  final Set<ShadowFamily> dependsOn;

  /// v2 — the plain route this target is evidence for (a leg's own tile),
  /// used to map evidence to Auto's identities. Null for the active route
  /// and family placeholders.
  final ProtocolId? tile;

  /// MASQUE transport of [tile] (HTTP/2 when true).
  final bool h2;

  bool get probeable => method != ShadowProbeMethod.none;

  /// v4 — measured in the separate probe engine (own process, own WARP
  /// identity): end-to-end, but not the connection the user runs.
  bool get viaProbeEngine => method == ShadowProbeMethod.engine;

  /// v4 (docs §17.5) — the best level this row's method can reach. Rows of
  /// different levels are never compared as equals.
  MeasurementLevel get ceiling => switch (method) {
        ShadowProbeMethod.socks || ShadowProbeMethod.engine =>
          MeasurementLevel.endToEnd,
        ShadowProbeMethod.wire => MeasurementLevel.edgeReachable,
        ShadowProbeMethod.none => MeasurementLevel.notEvaluable,
      };

  /// Disjoint failure domains (see [dependsOn]).
  bool independentOf(ShadowTarget o) =>
      dependsOn.isNotEmpty &&
      o.dependsOn.isNotEmpty &&
      dependsOn.intersection(o.dependsOn).isEmpty;
}

/// The failure domain of a resolved mode (docs §14.4).
Set<ShadowFamily> domainOf(ProtocolId p) => switch (p) {
      ProtocolId.torChain || ProtocolId.torReverse => const {
          ShadowFamily.tor,
          ShadowFamily.warp,
        },
      ProtocolId.psiphonChain || ProtocolId.psiphonReverse => const {
          ShadowFamily.psiphon,
          ShadowFamily.warp,
        },
      ProtocolId.lanternChain || ProtocolId.lanternReverse => const {
          ShadowFamily.lantern,
          ShadowFamily.warp,
        },
      ProtocolId.torOnly => const {ShadowFamily.tor},
      ProtocolId.psiphonOnly => const {ShadowFamily.psiphon},
      ProtocolId.lantern => const {ShadowFamily.lantern},
      _ => const {ShadowFamily.warp},
    };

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

  /// v4 — the probe engine's path is proven only where the app's (and its
  /// child's) direct sockets leave on the physical network: Android always
  /// (uid outside its own VpnService), Windows only in proxy mode (no TUN;
  /// in tunnel mode zeptun's TUN catches every process and the runner's
  /// bypass relay is TCP-only, so UDP WARP legs cannot be pinned).
  static bool probePathProven(ShadowSessionSnapshot s) => wirePathProven(s);

  /// v4 — the WARP-family rows the probe engine measures beside [s]: every
  /// probe tile except the one the session already measures end to end
  /// (the active route itself, or a composite's WARP leg).
  static List<({ProtocolId tile, bool h2})> probeTiles(ShadowSessionSnapshot s) {
    final out = <({ProtocolId tile, bool h2})>[];
    const tiles = [
      (tile: ProtocolId.masque, h2: false),
      (tile: ProtocolId.masque, h2: true),
      (tile: ProtocolId.wireguard, h2: false),
      (tile: ProtocolId.gool, h2: false),
      (tile: ProtocolId.goolClassic, h2: false),
      (tile: ProtocolId.mim, h2: false),
    ];
    bool same(ProtocolId? p, bool h2, ({ProtocolId tile, bool h2}) t) =>
        p == t.tile && (t.tile != ProtocolId.masque || h2 == t.h2);
    for (final t in tiles) {
      if (same(s.modeId, s.h2, t)) continue;
      if (same(s.legId, s.h2, t)) continue;
      out.add(t);
    }
    return out;
  }

  /// v4 — the probe-engine row key of a tile (stable, persisted).
  static String probeKey(ProtocolId tile, bool h2) =>
      'probe:warp:${tile.name}${tile == ProtocolId.masque ? (h2 ? '-h2' : '-h3') : ''}';

  static List<ShadowTarget> map(ShadowSessionSnapshot s,
      {ProbeAvailability probe = ProbeAvailability.off}) {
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
      dependsOn: domainOf(mode),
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
      // v2: the leg is filed under the EXACT route it is (e.g.
      // `leg:warp:wireguard`), so Auto can use it as evidence for that
      // route; `leg:warp` only when the adapter did not say which leg.
      final cand = s.legCandidate;
      out.add(ShadowTarget(
        route: ShadowRouteId(
            cand == null ? 'leg:warp' : 'leg:warp:${cand.key}',
            protocol: s.legId ?? ProtocolId.masque,
            component: mode),
        category: ShadowCategory.independent,
        method: ShadowProbeMethod.socks,
        port: warpPort + s.portOffset,
        expectation: TraceExpectation.warp,
        family: ShadowFamily.warp,
        sharesActiveEngine: true,
        dependsOn: const {ShadowFamily.warp},
        tile: s.legId,
        h2: s.h2,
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
        dependsOn: const {ShadowFamily.lantern},
        tile: ProtocolId.lantern,
      ));
      covered.add(ShadowFamily.lantern);
    }

    // (2) WARP outer-wire health check (TCP 443 + QUIC VN to a WARP edge).
    // v1: only when WARP alone was not already measured end to end. v2:
    // ALSO beside a WARP session wherever the path is proven — it is the
    // only per-WIRE evidence (UDP vs TCP) Auto can get without a second
    // engine, and it discloses nothing new (the device already talks to
    // WARP). Beside a measured WARP route it is a SUPPLEMENT
    // ([ShadowTarget.sharesActiveEngine] false, category 2, never compared
    // with a category-1 route) and runs on a sparser rhythm (hub).
    final proven = wirePathProven(s);
    if (!covered.contains(ShadowFamily.warp)) {
      out.add(ShadowTarget(
        route: const ShadowRouteId('wire:warp', protocol: ProtocolId.masque),
        category: proven
            ? ShadowCategory.healthCheckOnly
            : ShadowCategory.notEvaluable,
        method: proven ? ShadowProbeMethod.wire : ShadowProbeMethod.none,
        limit: proven ? ShadowLimit.none : ShadowLimit.platformPath,
        family: ShadowFamily.warp,
        dependsOn: const {ShadowFamily.warp},
      ));
      covered.add(ShadowFamily.warp);
    } else if (proven) {
      out.add(const ShadowTarget(
        route: ShadowRouteId('wire:warp', protocol: ProtocolId.masque),
        category: ShadowCategory.healthCheckOnly,
        method: ShadowProbeMethod.wire,
        family: ShadowFamily.warp,
        dependsOn: {ShadowFamily.warp},
        supplement: true,
      ));
    }

    // (4, v4) the separate-process probe engine: every other WARP-family
    // protocol, end to end, in its own process (docs §17). One row per
    // protocol when it may run; one «why not» row otherwise.
    final pathOk = probePathProven(s);
    final avail = !pathOk
        ? const ProbeAvailability.unavailable(ShadowLimit.platformPath)
        : probe;
    if (avail.available) {
      for (final t in probeTiles(s)) {
        out.add(ShadowTarget(
          route: ShadowRouteId(probeKey(t.tile, t.h2), protocol: t.tile),
          category: ShadowCategory.independent,
          method: ShadowProbeMethod.engine,
          expectation: TraceExpectation.warp,
          family: ShadowFamily.warp,
          dependsOn: const {ShadowFamily.warp},
          tile: t.tile,
          h2: t.h2,
        ));
      }
    } else {
      out.add(ShadowTarget(
        route: const ShadowRouteId('probe:warp', protocol: ProtocolId.masque),
        category: ShadowCategory.notEvaluable,
        method: ShadowProbeMethod.none,
        limit: avail.limit,
        family: ShadowFamily.warp,
        dependsOn: const {ShadowFamily.warp},
      ));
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
          // v4 (docs §17.6): measurable only in an isolated engine AND
          // only after an informed opt-in (default off, not built yet).
          ShadowFamily.tor || ShadowFamily.psiphon =>
            ShadowLimit.explicitOptInRequired,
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
