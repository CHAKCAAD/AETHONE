/// AHRE — Adaptive Hybrid Routing Engine: the route data model (M1).
///
/// ONE data model for every route AETHONE can dial: a [RouteCandidate] is a
/// family (WARP, Tor, Psiphon, Lantern), a shape (alone, chained over WARP,
/// or reversed under WARP), the WARP transport it rides (MASQUE HTTP/3,
/// HTTP/2, plain WireGuard, or none) and the ProtocolId tile that really
/// runs it. Nothing here dials, probes, or persists — this file is pure
/// Dart so the whole model runs under plain `dart test` on every platform.
///
/// Stable identity: [RouteCandidate.key] is the persistence id. It is never
/// renamed (a rename orphans learned history); new routes get new keys.
///
/// IPv6: AHRE distinguishes THREE things that are easy to conflate
/// (docs/ahre.md §IPv6):
///  1. the TUN CAPTURES IPv6 (TunPlan's Ipv6Policy.CAPTURE),
///  2. IPv6 is BLOCKED for apps under the VPN (TunPlan's BLOCK, or the
///     fail-closed rebuild after a failed IPv6 configuration),
///  3. IPv6 really PASSES end to end through the core and the exit.
/// (1) never implies (3). [Ipv6Path] carries the honest state of a route.
library;

import '../../core/app_assets.dart';

/// The core family whose servers a route reaches the Internet through
/// (or, for a chain, whose hop is part of the path).
enum RouteFamily {
  warp,
  tor,
  psiphon,
  lantern;

  static RouteFamily? fromName(String? n) {
    for (final f in values) {
      if (f.name == n) return f;
    }
    return null;
  }
}

/// How the family is combined with WARP.
///  * [alone]   — the family by itself (Tor only, Psiphon only, Lantern,
///                or a WARP protocol when [RouteCandidate.family] is warp);
///  * [chain]   — «X over WARP»  (the ProtocolId …Chain tiles);
///  * [reverse] — «WARP over X»  (the ProtocolId …Reverse tiles).
enum RouteShape {
  alone,
  chain,
  reverse;

  static RouteShape? fromName(String? n) {
    for (final s in values) {
      if (s.name == n) return s;
    }
    return null;
  }
}

/// The WARP leg's transport. [none] for routes with no WARP hop.
enum WarpTransport {
  h3,
  h2,
  wireguard,
  none;

  static WarpTransport? fromName(String? n) {
    for (final t in values) {
      if (t.name == n) return t;
    }
    return null;
  }
}

/// The wire class the FIRST hop rides on the physical network — what a
/// UDP- or TCP-restricted network sees.
enum RouteWire { udp, tcp }

/// The stages a connect walk passes through, in order. A failure is
/// attributed to the FIRST stage that did not pass (stage-factorized
/// learning: «Tor never bootstrapped here» is different evidence from
/// «the TUN came up but no byte crossed it»).
enum RouteStage {
  /// The process / core started (in-process Aether job, Lantern sidecar,
  /// Tor or Psiphon in-process core).
  core,

  /// The core reached its network (WARP handshake, Tor bootstrap 100 %,
  /// Psiphon tunnel established, Lantern config fetched + server dialled).
  bootstrap,

  /// The local SOCKS listener accepted and relayed a CONNECT.
  socks,

  /// The TUN is established and zeptun forwards to the route's port.
  tun,

  /// A real end-to-end probe crossed the whole path (the ONLY stage after
  /// which AETHONE may say «Connected»).
  dataPath;

  static RouteStage? fromName(String? n) {
    for (final s in values) {
      if (s.name == n) return s;
    }
    return null;
  }
}

/// The honest end-to-end IPv6 state of a route on the current session.
enum Ipv6Path {
  /// Not measured: the default. Never treated as support.
  unknown,

  /// The TUN captures IPv6 but the core/exit cannot carry it: IPv6 is
  /// swallowed inside the tunnel (no leak, no service).
  capturedNoEgress,

  /// IPv6 is blocked for tunneled apps (unconfigured family / fail-closed).
  blocked,

  /// IPv6 proven to pass through the core and out of the exit.
  endToEnd,
}

/// The privacy class of a route's EXIT — the property the user chose when
/// they picked a family, and that AHRE must never silently trade away.
enum PrivacyClass {
  /// Onion routing: the exit never learns the device's address.
  anonymity,

  /// Censorship circumvention networks (Psiphon, Lantern).
  circumvention,

  /// Cloudflare WARP alone.
  warp,
}

/// One dialable route.
class RouteCandidate {
  const RouteCandidate({
    required this.family,
    required this.shape,
    required this.transport,
    required this.protocol,
  });

  final RouteFamily family;
  final RouteShape shape;
  final WarpTransport transport;

  /// The tile that really runs this route (what the engine is started on).
  final ProtocolId protocol;

  /// Stable persistence key, e.g. `r1:tor:chain:h3`, `r1:warp:alone:wireguard`.
  String get key => 'r1:${family.name}:${shape.name}:${transport.name}';

  /// True when the path contains a WARP hop.
  bool get hasWarp => transport != WarpTransport.none;

  /// Number of separate cores the route needs at once (Lantern hybrids run
  /// the in-process Aether core AND the Lantern sidecar).
  int get cores => (family == RouteFamily.lantern && hasWarp) ? 2 : 1;

  /// The family whose server is the EXIT the Internet sees.
  ///  * alone   → the family itself;
  ///  * chain   → «X over WARP»: X is the exit;
  ///  * reverse → «WARP over X»: WARP is the exit.
  RouteFamily get exitFamily =>
      shape == RouteShape.reverse ? RouteFamily.warp : family;

  /// The privacy class of the path. Tor anywhere in the path keeps the
  /// anonymity class only when Tor is the exit or WARP rides inside it
  /// (WARP over Tor: Cloudflare sees a Tor exit, never the device). A
  /// reverse route is classed by its OUTER hop's family for circumvention
  /// too: the physical network only ever sees the family's servers.
  PrivacyClass get privacy => switch (family) {
    RouteFamily.tor => PrivacyClass.anonymity,
    RouteFamily.psiphon || RouteFamily.lantern => PrivacyClass.circumvention,
    RouteFamily.warp => PrivacyClass.warp,
  };

  /// The wire class the first hop puts on the physical network.
  ///  * chain («X over WARP»): the WARP leg is outermost → its transport;
  ///  * alone/reverse: the family's own servers are dialled first — Tor,
  ///    Psiphon and Lantern are TCP-carried in AETHONE's builds.
  RouteWire get wire {
    final warpOuter = family == RouteFamily.warp || shape == RouteShape.chain;
    if (warpOuter) {
      return switch (transport) {
        WarpTransport.h2 => RouteWire.tcp,
        WarpTransport.h3 || WarpTransport.wireguard => RouteWire.udp,
        WarpTransport.none => RouteWire.tcp,
      };
    }
    return RouteWire.tcp;
  }

  /// Parses a [key]; null for anything malformed or unknown (a corrupt or
  /// future key is dropped, never trusted).
  static RouteCandidate? fromKey(
    String? key,
    ProtocolId Function(RouteFamily, RouteShape, WarpTransport)? tileOf,
  ) {
    if (key == null) return null;
    final p = key.split(':');
    if (p.length != 4 || p[0] != 'r1') return null;
    final f = RouteFamily.fromName(p[1]);
    final s = RouteShape.fromName(p[2]);
    final t = WarpTransport.fromName(p[3]);
    if (f == null || s == null || t == null) return null;
    final tile = (tileOf ?? RouteTiles.tileOf)(f, s, t);
    final c = RouteCandidate(family: f, shape: s, transport: t, protocol: tile);
    return c.isWellFormed ? c : null;
  }

  /// Structural validity: WARP routes are always `alone` with a WARP
  /// transport; non-WARP `alone` routes carry no WARP transport; chain and
  /// reverse always carry one.
  bool get isWellFormed {
    if (family == RouteFamily.warp) {
      return shape == RouteShape.alone && transport != WarpTransport.none;
    }
    if (shape == RouteShape.alone) return transport == WarpTransport.none;
    return transport != WarpTransport.none;
  }

  @override
  bool operator ==(Object other) =>
      other is RouteCandidate && other.key == key && other.protocol == protocol;

  @override
  int get hashCode => Object.hash(key, protocol);

  @override
  String toString() => key;
}

/// The RouteCandidate ⇄ ProtocolId tile mapping.
abstract final class RouteTiles {
  static ProtocolId tileOf(RouteFamily f, RouteShape s, WarpTransport t) =>
      switch ((f, s)) {
        (RouteFamily.warp, _) =>
          t == WarpTransport.wireguard
              ? ProtocolId.wireguard
              : ProtocolId.masque,
        (RouteFamily.tor, RouteShape.alone) => ProtocolId.torOnly,
        (RouteFamily.tor, RouteShape.chain) => ProtocolId.torChain,
        (RouteFamily.tor, RouteShape.reverse) => ProtocolId.torReverse,
        (RouteFamily.psiphon, RouteShape.alone) => ProtocolId.psiphonOnly,
        (RouteFamily.psiphon, RouteShape.chain) => ProtocolId.psiphonChain,
        (RouteFamily.psiphon, RouteShape.reverse) => ProtocolId.psiphonReverse,
        (RouteFamily.lantern, RouteShape.alone) => ProtocolId.lantern,
        (RouteFamily.lantern, RouteShape.chain) => ProtocolId.lanternChain,
        (RouteFamily.lantern, RouteShape.reverse) => ProtocolId.lanternReverse,
      };

  /// The route a session on [tile] counts as. [h2] is the user's MASQUE
  /// transport switch. Returns null for tiles that are not a single route
  /// (AUTO itself, and the gool/mim/gool-classic WARP variants, which stay
  /// IAPE protocol candidates rather than AHRE routes in M1).
  static RouteCandidate? routeOf(ProtocolId tile, {required bool h2}) {
    final t = h2 ? WarpTransport.h2 : WarpTransport.h3;
    RouteCandidate r(RouteFamily f, RouteShape s, WarpTransport w) =>
        RouteCandidate(family: f, shape: s, transport: w, protocol: tile);
    return switch (tile) {
      ProtocolId.masque => r(RouteFamily.warp, RouteShape.alone, t),
      ProtocolId.wireguard => r(
        RouteFamily.warp,
        RouteShape.alone,
        WarpTransport.wireguard,
      ),
      ProtocolId.torOnly => r(
        RouteFamily.tor,
        RouteShape.alone,
        WarpTransport.none,
      ),
      ProtocolId.torChain => r(RouteFamily.tor, RouteShape.chain, t),
      ProtocolId.torReverse => r(RouteFamily.tor, RouteShape.reverse, t),
      ProtocolId.psiphonOnly => r(
        RouteFamily.psiphon,
        RouteShape.alone,
        WarpTransport.none,
      ),
      ProtocolId.psiphonChain => r(RouteFamily.psiphon, RouteShape.chain, t),
      ProtocolId.psiphonReverse => r(
        RouteFamily.psiphon,
        RouteShape.reverse,
        t,
      ),
      ProtocolId.lantern => r(
        RouteFamily.lantern,
        RouteShape.alone,
        WarpTransport.none,
      ),
      // Lantern hybrids: WOL forces MASQUE over HTTP/2 through the sidecar
      // (lantern-hybrid.md); LOW follows the user's switch.
      ProtocolId.lanternChain => r(RouteFamily.lantern, RouteShape.chain, t),
      ProtocolId.lanternReverse => r(
        RouteFamily.lantern,
        RouteShape.reverse,
        WarpTransport.h2,
      ),
      ProtocolId.auto ||
      ProtocolId.gool ||
      ProtocolId.goolClassic ||
      ProtocolId.mim => null,
    };
  }
}
