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

  /// A combined mode's base leg is the user's manual pick: only that leg.
  legLocked,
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
    this.legs = const {},
    this.baseAuto = const {},
    this.preferAnchor = true,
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

  /// The MANUAL base (WARP leg) pick of each combined-mode family: only
  /// that leg (after the reverse TCP-only mapping) may run for the
  /// family's combined routes. A family with no entry is MASQUE — the
  /// conservative default: nothing here is ever Auto by omission.
  final Map<RouteFamily, WarpLeg> legs;

  /// The families whose combined-mode base the user set to Auto: AHRE may
  /// run any admitted leg for them (an explicit state, never inferred).
  final Set<RouteFamily> baseAuto;

  /// False when the anchor is only the structure's representative (a
  /// combined mode whose base is Auto): the scorer then ranks every
  /// admitted leg on evidence alone, with no first-place bias for the
  /// user's last manual leg.
  final bool preferAnchor;

  /// True when [f]'s combined routes may run any leg (base = Auto).
  bool legAuto(RouteFamily f) => baseAuto.contains(f);

  /// The manual leg of [f] (MASQUE when none was given).
  WarpLeg manualLeg(RouteFamily f) => legs[f] ?? WarpLeg.masque;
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
      // Base Auto keeps the STRUCTURE (family + direction) the user picked
      // and frees only the combined mode's WARP leg: under Fixed scope the
      // only other routes are the same family + shape on another leg.
      final sameStructure = r.family == a.family && r.shape == a.shape;
      switch (intent.scope) {
        case AutoScope.fixed:
          if (!(sameStructure && r.isHybrid && intent.legAuto(r.family))) {
            return ExclusionReason.scope;
          }
        case AutoScope.shape:
          if (r.family != a.family) return ExclusionReason.scope;
        case AutoScope.compatible:
          if (r.privacy != a.privacy) return ExclusionReason.scope;
        case AutoScope.extended:
          break;
      }
      if (r.isHybrid && !intent.legAuto(r.family)) {
        final want = RouteTiles.effectiveLeg(
          r.protocol,
          intent.manualLeg(r.family),
        );
        if (r.leg != want) return ExclusionReason.legLocked;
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

  /// The user's MASQUE transport is held:
  ///  * a REVERSE route is H2 by construction (the core forces it) — never
  ///    subject to the lock;
  ///  * a combined route's MASQUE-carried leg must ride the user's switch
  ///    (H3/H2); a UDP leg there is a LEG choice (governed by the base
  ///    setting), not a transport switch;
  ///  * WARP alone keeps the anchor's own transport class: a WireGuard
  ///    user keeps WireGuard-carried legs, a MASQUE user keeps their H3/H2.
  static bool _transportConflict(
    RouteCandidate anchor,
    RouteCandidate r,
    WarpTransport masque,
  ) {
    if (!r.hasWarp) return false;
    if (r.shape == RouteShape.reverse) return false;
    if (r.family == RouteFamily.warp) {
      final at = anchor.family == RouteFamily.warp ? anchor.transport : masque;
      return r.transport != at;
    }
    if (r.transport == WarpTransport.wireguard) return false;
    return r.transport != masque;
  }
}
