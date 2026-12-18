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

/// The Aether protocol of the WARP leg (the «base» of a combined mode, or
/// the WARP tile itself for a WARP-alone route). Mirrors the core's own
/// `--protocol` values (cli.rs): MASQUE, WireGuard, gool (WARP-in-WARP over
/// MASQUE), gool classic (WARP-in-WARP over WireGuard, UDP) and mim
/// (MASQUE-in-MASQUE). [isUdp] legs need UDP to Cloudflare and can never be
/// dialled through a TCP-only carrier (lib.rs `needs_udp_to_warp`).
enum WarpLeg {
  masque,
  wireguard,
  gool,
  goolClassic,
  mim;

  /// WireGuard-carried legs (the `WarpTransport.wireguard` transport).
  bool get isUdp => this == wireguard || this == goolClassic;

  static WarpLeg? fromName(String? n) {
    for (final l in values) {
      if (l.name == n) return l;
    }
    return null;
  }

  /// The ProtocolId tile that runs this leg as WARP alone (and the value
  /// the engine adapter's leg seam speaks).
  ProtocolId get tile => switch (this) {
    WarpLeg.masque => ProtocolId.masque,
    WarpLeg.wireguard => ProtocolId.wireguard,
    WarpLeg.gool => ProtocolId.gool,
    WarpLeg.goolClassic => ProtocolId.goolClassic,
    WarpLeg.mim => ProtocolId.mim,
  };

  static WarpLeg? ofTile(ProtocolId t) => switch (t) {
    ProtocolId.masque => WarpLeg.masque,
    ProtocolId.wireguard => WarpLeg.wireguard,
    ProtocolId.gool => WarpLeg.gool,
    ProtocolId.goolClassic => WarpLeg.goolClassic,
    ProtocolId.mim => WarpLeg.mim,
    _ => null,
  };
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
    WarpLeg? leg,
    // A named parameter cannot be private; the getter below derives the
    // default leg, so the stored field stays nullable.
    // ignore: prefer_initializing_formals
  }) : _leg = leg;

  final RouteFamily family;
  final RouteShape shape;
  final WarpTransport transport;
  final WarpLeg? _leg;

  /// The WARP leg's Aether protocol; null for routes with no WARP hop.
  /// Defaults from the transport (MASQUE for H3/H2, WireGuard for the UDP
  /// transport) so every pre-leg call site keeps its meaning.
  WarpLeg? get leg {
    if (transport == WarpTransport.none) return null;
    return _leg ??
        (transport == WarpTransport.wireguard
            ? WarpLeg.wireguard
            : WarpLeg.masque);
  }

  /// True when the leg is not the transport's default one (gool, gool
  /// classic, mim): those carry their leg in the key.
  bool get _legInKey {
    final l = leg;
    return l == WarpLeg.gool || l == WarpLeg.goolClassic || l == WarpLeg.mim;
  }

  /// True for a combined mode (a family with a WARP hop).
  bool get isHybrid => family != RouteFamily.warp && hasWarp;

  /// The tile that really runs this route (what the engine is started on).
  final ProtocolId protocol;

  /// Stable persistence key, e.g. `r1:tor:chain:h3`, `r1:warp:alone:wireguard`.
  /// A gool / gool-classic / mim leg adds a fifth part
  /// (`r1:tor:chain:h3:gool`): the four-part keys of the MASQUE and
  /// WireGuard legs are unchanged, so learned history survives.
  String get key {
    final k = 'r1:${family.name}:${shape.name}:${transport.name}';
    return _legInKey ? '$k:${leg!.name}' : k;
  }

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
    if ((p.length != 4 && p.length != 5) || p[0] != 'r1') return null;
    final f = RouteFamily.fromName(p[1]);
    final s = RouteShape.fromName(p[2]);
    final t = WarpTransport.fromName(p[3]);
    if (f == null || s == null || t == null) return null;
    WarpLeg? leg;
    if (p.length == 5) {
      leg = WarpLeg.fromName(p[4]);
      // Only the non-default legs are spelled out; anything else is not a
      // key this build writes.
      if (leg == null || leg == WarpLeg.masque || leg == WarpLeg.wireguard) {
        return null;
      }
    }
    final tile = tileOf != null
        ? tileOf(f, s, t)
        : RouteTiles.tileOf(f, s, t, leg: leg);
    final c = RouteCandidate(
      family: f,
      shape: s,
      transport: t,
      protocol: tile,
      leg: leg,
    );
    return c.isWellFormed && c.key == key ? c : null;
  }

  /// Structural validity: WARP routes are always `alone` with a WARP
  /// transport; non-WARP `alone` routes carry no WARP transport; chain and
  /// reverse always carry one.
  ///
  /// Leg rules (what the core really runs): a UDP leg (WireGuard, gool
  /// classic) rides the WireGuard transport and a MASQUE-carried leg
  /// (MASQUE, gool, mim) rides H3/H2. A REVERSE route («WARP over X») is
  /// dialled through X's TCP: the core refuses the UDP legs there and
  /// forces HTTP/2 itself (lib.rs L203-218, L229-243, `needs_udp_to_warp`),
  /// so the only well-formed reverse routes are H2 with a MASQUE-carried
  /// leg — an «H3 reverse» route would be a label for something that never
  /// runs.
  bool get isWellFormed {
    if (family == RouteFamily.warp) {
      if (shape != RouteShape.alone || transport == WarpTransport.none) {
        return false;
      }
    } else if (shape == RouteShape.alone) {
      return transport == WarpTransport.none && _leg == null;
    } else if (transport == WarpTransport.none) {
      return false;
    }
    final l = leg!;
    if (l.isUdp != (transport == WarpTransport.wireguard)) return false;
    if (shape == RouteShape.reverse) {
      return transport == WarpTransport.h2 && !l.isUdp;
    }
    return true;
  }

  /// The same route on another leg (a combined mode's base, or a WARP
  /// tile): transport follows the leg (UDP legs → WireGuard; MASQUE-carried
  /// legs keep this route's H3/H2, or [masque] when it had none).
  RouteCandidate withLeg(WarpLeg l, {WarpTransport masque = WarpTransport.h3}) {
    final t = l.isUdp
        ? WarpTransport.wireguard
        : (transport == WarpTransport.h2 || transport == WarpTransport.h3
              ? transport
              : masque);
    return RouteCandidate(
      family: family,
      shape: shape,
      transport: t,
      protocol: RouteTiles.tileOf(family, shape, t, leg: l),
      leg: l,
    );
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
  static ProtocolId tileOf(
    RouteFamily f,
    RouteShape s,
    WarpTransport t, {
    WarpLeg? leg,
  }) => switch ((f, s)) {
    (RouteFamily.warp, _) =>
      (leg ??
              (t == WarpTransport.wireguard
                  ? WarpLeg.wireguard
                  : WarpLeg.masque))
          .tile,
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

  /// The family a combined tile's base leg setting belongs to (tor /
  /// psiphon / lantern), null for every tile that has no selectable base.
  static RouteFamily? legFamilyOf(ProtocolId tile) => switch (tile) {
    ProtocolId.torChain || ProtocolId.torReverse => RouteFamily.tor,
    ProtocolId.psiphonChain || ProtocolId.psiphonReverse => RouteFamily.psiphon,
    ProtocolId.lanternChain || ProtocolId.lanternReverse => RouteFamily.lantern,
    _ => null,
  };

  /// The leg a combined tile REALLY runs for the user's pick [l]: a reverse
  /// is dialled through a TCP-only carrier, so the UDP legs run as MASQUE
  /// there (AetherArguments.protocolArgs / lanternEffectiveLeg — the same
  /// mapping, one rule).
  static WarpLeg effectiveLeg(ProtocolId tile, WarpLeg l) {
    final reverse =
        tile == ProtocolId.torReverse ||
        tile == ProtocolId.psiphonReverse ||
        tile == ProtocolId.lanternReverse;
    return reverse && l.isUdp ? WarpLeg.masque : l;
  }

  /// The route a session on [tile] counts as. [h2] is the user's MASQUE
  /// transport switch; [leg] the combined mode's base leg (the family's
  /// setting; MASQUE when absent). Returns null only for AUTO itself.
  static RouteCandidate? routeOf(
    ProtocolId tile, {
    required bool h2,
    WarpLeg? leg,
  }) {
    final m = h2 ? WarpTransport.h2 : WarpTransport.h3;
    RouteCandidate alone(RouteFamily f) => RouteCandidate(
      family: f,
      shape: RouteShape.alone,
      transport: WarpTransport.none,
      protocol: tile,
    );
    RouteCandidate hybrid(RouteFamily f, RouteShape s) {
      final l = effectiveLeg(tile, leg ?? WarpLeg.masque);
      final t = l.isUdp
          ? WarpTransport.wireguard
          : (s == RouteShape.reverse ? WarpTransport.h2 : m);
      return RouteCandidate(
        family: f,
        shape: s,
        transport: t,
        protocol: tile,
        leg: l,
      );
    }

    final warpLeg = WarpLeg.ofTile(tile);
    if (warpLeg != null) {
      return RouteCandidate(
        family: RouteFamily.warp,
        shape: RouteShape.alone,
        transport: warpLeg.isUdp ? WarpTransport.wireguard : m,
        protocol: tile,
        leg: warpLeg,
      );
    }
    return switch (tile) {
      ProtocolId.torOnly => alone(RouteFamily.tor),
      ProtocolId.torChain => hybrid(RouteFamily.tor, RouteShape.chain),
      ProtocolId.torReverse => hybrid(RouteFamily.tor, RouteShape.reverse),
      ProtocolId.psiphonOnly => alone(RouteFamily.psiphon),
      ProtocolId.psiphonChain => hybrid(RouteFamily.psiphon, RouteShape.chain),
      ProtocolId.psiphonReverse => hybrid(
        RouteFamily.psiphon,
        RouteShape.reverse,
      ),
      ProtocolId.lantern => alone(RouteFamily.lantern),
      ProtocolId.lanternChain => hybrid(RouteFamily.lantern, RouteShape.chain),
      ProtocolId.lanternReverse => hybrid(
        RouteFamily.lantern,
        RouteShape.reverse,
      ),
      _ => null,
    };
  }
}
