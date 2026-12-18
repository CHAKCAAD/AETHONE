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
    void add(RouteFamily f, RouteShape s, WarpTransport t, [WarpLeg? leg]) {
      final c = RouteCandidate(
        family: f,
        shape: s,
        transport: t,
        protocol: RouteTiles.tileOf(f, s, t, leg: leg),
        leg: leg,
      );
      if (c.isWellFormed) out.add(c);
    }

    // The WARP legs, MASQUE first (the core default), then the rest in the
    // protocol sheet's order. MASQUE-carried legs come in H3 and H2; the
    // UDP legs ride WireGuard. A leg the platform cannot run is absent.
    void legs(RouteFamily f, RouteShape s) {
      if (s == RouteShape.reverse) {
        // «WARP over X»: TCP-only carrier, HTTP/2 forced by the core.
        for (final l in const [WarpLeg.masque, WarpLeg.gool, WarpLeg.mim]) {
          add(f, s, WarpTransport.h2, l);
        }
        return;
      }
      add(f, s, WarpTransport.h3, WarpLeg.masque);
      add(f, s, WarpTransport.h2, WarpLeg.masque);
      if (caps.wireguard) add(f, s, WarpTransport.wireguard, WarpLeg.wireguard);
      for (final l in const [WarpLeg.gool, WarpLeg.mim]) {
        add(f, s, WarpTransport.h3, l);
        add(f, s, WarpTransport.h2, l);
      }
      if (caps.wireguard) {
        add(f, s, WarpTransport.wireguard, WarpLeg.goolClassic);
      }
    }

    // WARP alone.
    legs(RouteFamily.warp, RouteShape.alone);
    if (caps.psiphon) {
      add(RouteFamily.psiphon, RouteShape.alone, WarpTransport.none);
      legs(RouteFamily.psiphon, RouteShape.chain);
      legs(RouteFamily.psiphon, RouteShape.reverse);
    }
    if (caps.tor) {
      add(RouteFamily.tor, RouteShape.alone, WarpTransport.none);
      legs(RouteFamily.tor, RouteShape.chain);
      legs(RouteFamily.tor, RouteShape.reverse);
    }
    if (caps.lantern) {
      add(RouteFamily.lantern, RouteShape.alone, WarpTransport.none);
      if (caps.lanternHybrid) {
        legs(RouteFamily.lantern, RouteShape.chain);
        legs(RouteFamily.lantern, RouteShape.reverse);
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
