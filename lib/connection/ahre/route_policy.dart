/// AHRE — Policy Gate (M1). Runs BEFORE any scoring: the scorer only ever
/// sees routes the user's privacy choice allows (privacy before selection).
///
/// Anti-steering: an on-path adversary can make routes FAIL, never make
/// them succeed. If failures alone could move the user to a weaker route,
/// the adversary could steer the device onto the route it can watch. So:
///  * the gate never admits a route of a lower [PrivacyClass] rank than
///    the user's own pick, whatever the evidence says;
///  * the user's MASQUE transport (H2/H3) is held unless they allowed AHRE
///    to change it;
///  * the walk has a hard attempt cap ([RoutePolicy.maxAttempts]).
library;

import 'route_catalog.dart';
import 'route_model.dart';

/// How far AUTO may move from the user's own pick.
enum AutoScope {
  /// Only the user's route (retries, never another route).
  fixed,

  /// AUTO Shape: the user's FAMILY, any shape (alone / chain / reverse).
  shape,

  /// Compatible routes: any family of the SAME privacy class.
  compatible,

  /// Extended AUTO: any family the user enabled, never a lower privacy
  /// class than the user's pick.
  extended;

  static AutoScope fromName(String? n) =>
      values.firstWhere((v) => v.name == n, orElse: () => fixed);
}

/// Why a catalog route is not in this walk — logged in the diagnostics
/// journal (M2) and shown in the professional view.
enum ExclusionReason {
  scope,
  privacyDowngrade,
  familyDisabled,
  transportLocked,
  batterySaver,
  notInCatalog,
}

/// The user's choices the gate enforces. Built from settings by the app
/// side; nothing here reads settings itself.
class RouteIntent {
  const RouteIntent({
    required this.anchor,
    this.scope = AutoScope.fixed,
    this.enabledFamilies = const {
      RouteFamily.warp,
      RouteFamily.tor,
      RouteFamily.psiphon,
      RouteFamily.lantern,
    },
    this.allowTransportSwitch = false,
    this.masqueTransport = WarpTransport.h3,
    this.batterySaver = false,
    this.metered = false,
  });

  /// The route the user picked (their manual tile + transport switch).
  final RouteCandidate anchor;
  final AutoScope scope;
  final Set<RouteFamily> enabledFamilies;

  /// True only when the user explicitly allowed AHRE to change MASQUE
  /// H2/H3. Default false: the user's transport is preserved.
  final bool allowTransportSwitch;

  /// The user's MASQUE switch (h3 or h2) — the lock applied to every
  /// MASQUE leg, including routes whose anchor has no WARP leg.
  final WarpTransport masqueTransport;
  final bool batterySaver;

  /// Recorded for the scorer / preflight budget (M8); the gate itself does
  /// not drop routes for a metered network.
  final bool metered;
}

class RouteDecision {
  const RouteDecision(this.allowed, this.excluded);

  /// Admitted routes, the anchor first when admitted, then catalog order.
  final List<RouteCandidate> allowed;
  final Map<String, ExclusionReason> excluded;
}

abstract final class RoutePolicy {
  /// Hard cap on distinct routes one AUTO walk may try.
  static const maxAttempts = 3;

  static int rank(PrivacyClass c) => switch (c) {
    PrivacyClass.anonymity => 2,
    PrivacyClass.circumvention => 1,
    PrivacyClass.warp => 0,
  };

  static RouteDecision evaluate(RouteCatalog catalog, RouteIntent intent) {
    final allowed = <RouteCandidate>[];
    final excluded = <String, ExclusionReason>{};
    final a = intent.anchor;

    ExclusionReason? why(RouteCandidate r) {
      if (r.key == a.key) return null; // the user's own pick is always allowed
      if (!intent.enabledFamilies.contains(r.family)) {
        return ExclusionReason.familyDisabled;
      }
      if (rank(r.privacy) < rank(a.privacy)) {
        return ExclusionReason.privacyDowngrade;
      }
      switch (intent.scope) {
        case AutoScope.fixed:
          return ExclusionReason.scope;
        case AutoScope.shape:
          if (r.family != a.family) return ExclusionReason.scope;
        case AutoScope.compatible:
          if (r.privacy != a.privacy) return ExclusionReason.scope;
        case AutoScope.extended:
          break;
      }
      if (!intent.allowTransportSwitch &&
          _transportConflict(a, r, intent.masqueTransport)) {
        return ExclusionReason.transportLocked;
      }
      if (intent.batterySaver && r.cores > 1) {
        return ExclusionReason.batterySaver;
      }
      return null;
    }

    if (catalog.contains(a)) {
      allowed.add(catalog.byKey(a.key)!);
    } else {
      excluded[a.key] = ExclusionReason.notInCatalog;
    }
    for (final r in catalog.routes) {
      if (r.key == a.key) continue;
      final w = why(r);
      if (w == null) {
        allowed.add(r);
      } else {
        excluded[r.key] = w;
      }
    }
    return RouteDecision(
      List.unmodifiable(allowed),
      Map.unmodifiable(excluded),
    );
  }

  /// The user's MASQUE transport is held: a route whose WARP leg is MASQUE
  /// must use the anchor's MASQUE transport. Routes with no WARP leg and
  /// WOL (whose transport is fixed to H2 by construction) are not subject
  /// to the lock; a WireGuard anchor locks WARP-alone routes to WireGuard.
  static bool _transportConflict(
    RouteCandidate anchor,
    RouteCandidate r,
    WarpTransport masque,
  ) {
    if (!r.hasWarp) return false;
    if (r.family == RouteFamily.lantern && r.shape == RouteShape.reverse) {
      return false;
    }
    final at = anchor.transport == WarpTransport.none
        ? masque
        : anchor.transport;
    if (at == WarpTransport.wireguard) {
      // Hybrids ride MASQUE only: a WireGuard user keeps WireGuard for
      // WARP-alone, and hybrids are judged on their own MASQUE leg.
      return r.family == RouteFamily.warp &&
          r.transport != WarpTransport.wireguard;
    }
    if (r.transport == WarpTransport.wireguard) return true;
    return r.transport != at;
  }
}
