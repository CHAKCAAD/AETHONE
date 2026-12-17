/// AHRE — Route Catalog (M1): every route the build can dial on THIS
/// platform, generated from one table instead of hand-kept lists.
///
/// The catalog is the universe; [RoutePolicy] (route_policy.dart) decides
/// which of it a given connect may use. A route the platform cannot run is
/// never in the catalog — it is not «excluded», it does not exist here.
library;

import 'dart:io' show Platform;

import '../lantern_platform.dart';

import 'route_model.dart';

/// What the running build/platform can do. Read once per walk by the app
/// side (Platform checks, LanternPlatform.supported, …) and passed in, so
/// the catalog stays pure and testable.
class PlatformCaps {
  const PlatformCaps({
    required this.os,
    this.tor = true,
    this.psiphon = true,
    this.lantern = false,
    this.lanternHybrid = false,
    this.wireguard = true,
  });

  /// 'android' | 'linux' | 'windows' | 'macos' | 'ios' | 'other'.
  final String os;
  final bool tor;
  final bool psiphon;
  final bool lantern;

  /// The two Lantern ⇄ WARP hybrids need BOTH the sidecar and the
  /// in-process Aether core at once.
  final bool lanternHybrid;
  final bool wireguard;

  static const android = PlatformCaps(
    os: 'android',
    lantern: true,
    lanternHybrid: true,
  );

  /// The running platform, with Lantern support from the existing
  /// [LanternPlatform] gate (no second source of truth).
  static PlatformCaps current() => PlatformCaps(
    os: Platform.operatingSystem,
    lantern: LanternPlatform.supported,
    lanternHybrid: LanternPlatform.hybridSupported,
  );
}

class RouteCatalog {
  RouteCatalog._(this.routes);

  /// Builds the catalog for [caps]. Order is the stable cold-start order
  /// (single-core before two-core, WARP before the families, chain before
  /// reverse) — the scorer reorders it from evidence; this order only
  /// breaks exact ties.
  factory RouteCatalog.forPlatform(PlatformCaps caps) {
    final out = <RouteCandidate>[];
    void add(RouteFamily f, RouteShape s, WarpTransport t) {
      final c = RouteCandidate(
        family: f,
        shape: s,
        transport: t,
        protocol: RouteTiles.tileOf(f, s, t),
      );
      if (c.isWellFormed) out.add(c);
    }

    // WARP alone.
    add(RouteFamily.warp, RouteShape.alone, WarpTransport.h3);
    add(RouteFamily.warp, RouteShape.alone, WarpTransport.h2);
    if (caps.wireguard) {
      add(RouteFamily.warp, RouteShape.alone, WarpTransport.wireguard);
    }
    // Families. Chains/reverses ride MASQUE (H3 or H2); the WireGuard
    // transport is not a hybrid leg in AETHONE.
    const masque = [WarpTransport.h3, WarpTransport.h2];
    if (caps.psiphon) {
      add(RouteFamily.psiphon, RouteShape.alone, WarpTransport.none);
      for (final t in masque) {
        add(RouteFamily.psiphon, RouteShape.chain, t);
      }
      for (final t in masque) {
        add(RouteFamily.psiphon, RouteShape.reverse, t);
      }
    }
    if (caps.tor) {
      add(RouteFamily.tor, RouteShape.alone, WarpTransport.none);
      for (final t in masque) {
        add(RouteFamily.tor, RouteShape.chain, t);
      }
      for (final t in masque) {
        add(RouteFamily.tor, RouteShape.reverse, t);
      }
    }
    if (caps.lantern) {
      add(RouteFamily.lantern, RouteShape.alone, WarpTransport.none);
      if (caps.lanternHybrid) {
        for (final t in masque) {
          add(RouteFamily.lantern, RouteShape.chain, t);
        }
        // WOL dials the WARP leg as MASQUE over HTTP/2 through Lantern.
        add(RouteFamily.lantern, RouteShape.reverse, WarpTransport.h2);
      }
    }
    return RouteCatalog._(List.unmodifiable(out));
  }

  final List<RouteCandidate> routes;

  RouteCandidate? byKey(String key) {
    for (final r in routes) {
      if (r.key == key) return r;
    }
    return null;
  }

  bool contains(RouteCandidate r) => routes.any((x) => x.key == r.key);

  Iterable<RouteCandidate> ofFamily(RouteFamily f) =>
      routes.where((r) => r.family == f);
}
