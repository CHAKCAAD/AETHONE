/// AHRE — Failover Intelligence (docs/shadow-mode.md §15).
///
/// A PURE ranking function the [SessionSupervisor] consults when it is about
/// to fail over. It never adds a route (only the Policy Gate's admitted set,
/// in the scorer's order, is ever ranked), never removes one (a demoted
/// route stays dialable, just later), and never touches timers or sockets.
///
/// What it may do, and only this (each rule is covered by
/// test/ahre_failover_intel_test.dart and measured by the deterministic
/// simulator in test/support/failover_sim.dart):
///  1. ATTRIBUTE the failure: network-wide / shared dependency (a WARP leg) /
///     the route itself / unknown. Unknown stays unknown.
///  2. DEMOTE (stable, to the back of the list):
///     * routes that share the failed dependency when it is attributed;
///     * routes with a fresh, gated Shadow observation that says «fails on
///       this network» (p ≤ [FailoverTuning.badP]);
///     * routes that failed a REAL dial in this session within
///       [FailoverTuning.quarantine] (short «proven-bad» quarantine).
///     The user's pinned route is never demoted on Shadow evidence.
///  3. PROMOTE by at most [FailoverTuning.maxPromote] position a route with
///     fresh Shadow evidence of success (p ≥ [FailoverTuning.goodP]) past a
///     neighbour that has no such evidence. An unproven route is never
///     promoted; ties keep the scorer's (deterministic) order.
///
/// Shadow evidence enters only through [FailoverEvidenceSource] (loose
/// coupling: AHRE never imports Shadow), only for the session's own network,
/// and never after a network change inside the session (the supervisor
/// stops asking). Real dial results always outrank Shadow's observations.
library;

import 'route_model.dart';
import 'route_scorer.dart' show RouteEvidenceSource;

/// The failover seam. Implemented by Shadow's auto-feed evidence.
abstract interface class FailoverEvidenceSource implements RouteEvidenceSource {
  /// The gated observation of the route with persistence key [routeKey]
  /// (also routes that are not candidates, e.g. a plain WARP leg).
  ({double p, double weight})? observeRouteKey(String routeKey);

  /// A fresh verdict that the NETWORK itself is down (no protocol helps).
  bool get networkWide;
}

/// Kill switch: `--dart-define=AETHONE_AHRE_FAILOVER_INTEL=false` restores
/// the v2 supervisor exactly (first admitted route not in cooldown).
abstract final class FailoverIntelFlags {
  static const bool enabled = bool.fromEnvironment(
    'AETHONE_AHRE_FAILOVER_INTEL',
    defaultValue: true,
  );

  /// docs §16 — the hardening round's behaviour changes (dwell wait,
  /// clock-jump-safe ages, inconclusive dials, pin protection from
  /// Shadow-only attribution). `--dart-define=AETHONE_AHRE_HARDENING=false`
  /// restores the v3 behaviour exactly. Only acts with [enabled] on.
  static const bool hardening = bool.fromEnvironment(
    'AETHONE_AHRE_HARDENING',
    defaultValue: true,
  );
}

/// docs §16 (B3) — elapsed time on a WALL clock that can jump. Events are
/// stamped with `DateTime.now()`; a backward jump (manual time change, NTP
/// correction) used to make every stored stamp «in the future», so a
/// negative age kept switch budgets, cooldowns and quarantines in force
/// until the clock caught up (hours). Now a stamp more than [skewMs] in the
/// future is treated as EXPIRED (age unknown → the restriction lapses; the
/// switch budget still bounds what may follow), and a small skew between
/// two clock reads counts as «just now».
abstract final class FailoverClock {
  static const int skewMs = 2000;

  /// Age of [atMs] at [nowMs], or null when [atMs] lies beyond the skew in
  /// the future (the clock went back: the age is unknown).
  static int? ageMs(int nowMs, int atMs) {
    final d = nowMs - atMs;
    if (d >= 0) return d;
    return -d <= skewMs ? 0 : null;
  }

  /// True when [atMs] happened less than [windowMs] ago (false when its age
  /// is unknown).
  static bool within(int nowMs, int atMs, int windowMs) {
    final a = ageMs(nowMs, atMs);
    return a != null && a < windowMs;
  }
}

/// docs §16 (B3, root cause) — the stamps the adapter gives the supervisor.
/// A plain wall clock jumps; a plain monotonic clock (Dart's [Stopwatch])
/// stops while the device sleeps, which would make pre-sleep switches look
/// recent after a doze. This clock never goes back and advances by the
/// LARGER of the two between readings: a backward wall jump advances by the
/// monotonic delta only; sleep (wall moves, monotonic does not) advances by
/// the wall delta. A forward wall jump still advances (it cannot be told
/// from sleep) — restrictions may lapse early, bounded by the switch budget.
class MonotoneClock {
  MonotoneClock({int Function()? wall, int Function()? mono})
      : _wall = wall ?? (() => DateTime.now().millisecondsSinceEpoch),
        _mono = mono ?? _defaultMono();

  static int Function() _defaultMono() {
    final sw = Stopwatch()..start();
    return () => sw.elapsedMilliseconds;
  }

  final int Function() _wall;
  final int Function() _mono;
  int? _last, _lastWall, _lastMono;

  int now() {
    final w = _wall(), m = _mono();
    final last = _last;
    if (last == null) {
      _last = w;
    } else {
      final dw = w - _lastWall!;
      final dm = m - _lastMono!;
      _last = last + (dw > dm ? dw : (dm > 0 ? dm : 0));
    }
    _lastWall = w;
    _lastMono = m;
    return _last!;
  }
}

enum FailureAttribution {
  /// Not enough evidence to say — the ranking stays the scorer's.
  unknown,

  /// The route's own protocol/server failed (its shared legs are healthy).
  route,

  /// A dependency the route shares with others (the WARP leg) failed.
  sharedDependency,

  /// The device network is down: no protocol switch can help.
  network,
}

class FailoverTuning {
  const FailoverTuning({
    this.badP = 0.2,
    this.goodP = 0.8,
    this.minWeight = 0.2,
    this.maxPromote = 1,
    this.quarantine = const Duration(minutes: 3),
    this.wideHoldRetries = 3,
    this.wideHoldDelay = const Duration(seconds: 10),
    this.correlationWindow = const Duration(minutes: 10),
    this.failureMemory = const Duration(minutes: 15),
  });

  /// A Shadow observation at or below this success share is «fails here».
  final double badP;

  /// At or above: «works here».
  final double goodP;

  /// Observations lighter than this (pseudo-attempts) are ignored. Shadow's
  /// own gates give ≥ 0.5 × 0.45 = 0.225; this is a second floor.
  final double minWeight;
  final int maxPromote;
  final Duration quarantine;

  /// Network-wide verdict: re-dial the SAME route this many extra times
  /// (spaced by [wideHoldDelay]) instead of switching; then the normal rule.
  final int wideHoldRetries;
  final Duration wideHoldDelay;

  /// Two real failures on one WARP leg count as correlated only when both
  /// happened inside this window.
  final Duration correlationWindow;

  /// docs §16 (I2): after its quarantine, a route whose REAL dial failed in
  /// this session (and has not worked since) is still dialled after the
  /// routes with no such failure, for this long. Soft: it stays ahead of
  /// quarantined / Shadow-bad routes and is never removed.
  final Duration failureMemory;
}

/// One auditable failover decision. Privacy: route keys and coarse reasons
/// only (no host, address, SSID, bridge or network id). Bounded in memory.
class FailoverDecision {
  const FailoverDecision({
    required this.atMs,
    required this.failedKey,
    required this.attribution,
    required this.baseOrder,
    required this.finalOrder,
    required this.notes,
    required this.chosenKey,
    required this.evidenceUsed,
    required this.intel,
  });

  final int atMs;
  final String? failedKey;
  final FailureAttribution attribution;
  final List<String> baseOrder;
  final List<String> finalOrder;

  /// route key → short reason codes (`shadowBad`, `sharedDependency`,
  /// `quarantined`, `failedEarlier`, `shadowGood`, `pinned`, `cooldown`).
  final Map<String, List<String>> notes;
  final String? chosenKey;
  final bool evidenceUsed;
  final bool intel;

  FailoverDecision withChosen(String? key) => FailoverDecision(
    atMs: atMs,
    failedKey: failedKey,
    attribution: attribution,
    baseOrder: baseOrder,
    finalOrder: finalOrder,
    notes: notes,
    chosenKey: key,
    evidenceUsed: evidenceUsed,
    intel: intel,
  );

  bool get reordered => baseOrder.join(',') != finalOrder.join(',');

  Map<String, Object?> toJson() => {
    'at': atMs,
    'failed': failedKey,
    'attribution': attribution.name,
    'base': baseOrder,
    'final': finalOrder,
    'notes': notes,
    'chosen': chosenKey,
    'evidence': evidenceUsed,
    'intel': intel,
  };

  @override
  String toString() =>
      'failover(${attribution.name} failed=$failedKey chosen=$chosenKey'
      '${reordered ? ' reordered' : ''}${evidenceUsed ? ' +shadow' : ''})';
}

abstract final class FailoverRanker {
  /// The shared-dependency key of a route: its OUTER WARP leg (same
  /// transport and leg) — plain WARP and «X over WARP» (chain), whose first
  /// hop on the physical network is that WARP edge. Null for a route with
  /// no WARP hop AND for «WARP over X» (reverse): there WARP rides inside X,
  /// so a WARP edge the local network blocks says nothing about it.
  static String? warpDependency(RouteCandidate r) {
    if (!r.hasWarp || r.shape == RouteShape.reverse) return null;
    return 'warp:${r.transport.name}:${r.leg!.name}';
  }

  /// The persistence key of the plain WARP route on [r]'s WARP leg — what
  /// Shadow measures as «the WARP leg on this network».
  static String? plainWarpKey(RouteCandidate r) {
    if (warpDependency(r) == null) return null;
    return RouteCandidate(
      family: RouteFamily.warp,
      shape: RouteShape.alone,
      transport: r.transport,
      protocol: r.protocol,
      leg: r.leg,
    ).key;
  }

  static ({double p, double weight})? _obs(
    FailoverEvidenceSource? e,
    String key,
    FailoverTuning t,
  ) {
    final o = e?.observeRouteKey(key);
    if (o == null || o.weight < t.minWeight) return null;
    return o;
  }

  /// Who failed? [failedInSession]: routes whose real dial failed in this
  /// session (newest last).
  static FailureAttribution attribute({
    required RouteCandidate? failed,
    required FailoverEvidenceSource? evidence,
    List<RouteCandidate> failedInSession = const [],
    FailoverTuning tuning = const FailoverTuning(),
  }) =>
      _attribute(failed, evidence, failedInSession, tuning).a;

  static ({FailureAttribution a, bool fromShadow}) _attribute(
    RouteCandidate? failed,
    FailoverEvidenceSource? evidence,
    List<RouteCandidate> failedInSession,
    FailoverTuning tuning,
  ) {
    if (evidence != null && evidence.networkWide) {
      return (a: FailureAttribution.network, fromShadow: true);
    }
    const unknown = (a: FailureAttribution.unknown, fromShadow: false);
    if (failed == null) return unknown;
    final dep = warpDependency(failed);
    // No shared leg in AETHONE's catalogue: the family's own servers — a
    // single failure cannot tell the route from the network. Unknown.
    if (dep == null) return unknown;
    // A plain WARP route that failed for real IS its dependency failing.
    if (failed.family == RouteFamily.warp) {
      return (a: FailureAttribution.sharedDependency, fromShadow: false);
    }
    // Two DIFFERENT routes on the same WARP leg failed for real: correlated.
    final sameDep = {
      for (final r in failedInSession)
        if (warpDependency(r) == dep) r.key,
    };
    if (sameDep.length >= 2) {
      return (a: FailureAttribution.sharedDependency, fromShadow: false);
    }
    final leg = _obs(evidence, plainWarpKey(failed)!, tuning);
    if (leg != null) {
      if (leg.p <= tuning.badP) {
        return (a: FailureAttribution.sharedDependency, fromShadow: true);
      }
      if (leg.p >= tuning.goodP) {
        return (a: FailureAttribution.route, fromShadow: true);
      }
    }
    return unknown;
  }

  /// Ranks the failover candidates. [base] is the scorer's order (the
  /// supervisor's admitted list); the result is a permutation of [base]
  /// minus [failed].
  static ({List<RouteCandidate> order, FailoverDecision decision}) rank({
    required List<RouteCandidate> base,
    required RouteCandidate? failed,
    required int nowMs,
    FailoverEvidenceSource? evidence,
    String? pinnedKey,
    Map<String, int> realFailureAt = const {},
    List<RouteCandidate> failedInSession = const [],
    FailoverTuning tuning = const FailoverTuning(),
    bool intel = true,
    bool hardening = true,
  }) {
    final cands = [
      for (final r in base)
        if (failed == null || r.key != failed.key) r,
    ];
    final notes = <String, List<String>>{};
    void note(RouteCandidate r, String n) =>
        (notes[r.key] ??= <String>[]).add(n);
    if (!intel) {
      return (
        order: cands,
        decision: FailoverDecision(
          atMs: nowMs,
          failedKey: failed?.key,
          attribution: FailureAttribution.unknown,
          baseOrder: [for (final r in cands) r.key],
          finalOrder: [for (final r in cands) r.key],
          notes: const {},
          chosenKey: null,
          evidenceUsed: false,
          intel: false,
        ),
      );
    }
    final att = _attribute(failed, evidence, failedInSession, tuning);
    final attribution = att.a;
    final deadDep = attribution == FailureAttribution.sharedDependency
        ? warpDependency(failed!)
        : null;
    var evidenceUsed = false;
    final demoted = <RouteCandidate>{};
    final soft = <RouteCandidate>{};
    final good = <RouteCandidate>{};
    for (final r in cands) {
      final pinned = r.key == pinnedKey;
      if (pinned) note(r, 'pinned');
      final failedAt = realFailureAt[r.key];
      if (failedAt != null &&
          (hardening
              ? FailoverClock.within(
                  nowMs, failedAt, tuning.quarantine.inMilliseconds)
              : nowMs - failedAt < tuning.quarantine.inMilliseconds)) {
        demoted.add(r);
        note(r, 'quarantined');
        continue;
      }
      final softFail = hardening &&
          failedAt != null &&
          FailoverClock.within(
              nowMs, failedAt, tuning.failureMemory.inMilliseconds);
      // docs §16 (B7): a shared-dependency verdict that rests on Shadow
      // alone is Shadow evidence — it must not demote the user's pin (real
      // correlated failures still do: real > Shadow).
      if (deadDep != null &&
          warpDependency(r) == deadDep &&
          !(hardening && pinned && att.fromShadow)) {
        demoted.add(r);
        note(r, 'sharedDependency');
        continue;
      }
      final o = _obs(evidence, r.key, tuning);
      if (o != null && o.p <= tuning.badP && !pinned) {
        demoted.add(r);
        evidenceUsed = true;
        note(r, 'shadowBad');
      } else if (softFail) {
        // Real failure outranks Shadow's «works»: never promoted.
        soft.add(r);
        note(r, 'failedEarlier');
      } else if (o != null && o.p >= tuning.goodP) {
        good.add(r);
        note(r, 'shadowGood');
      }
    }
    if (att.fromShadow) evidenceUsed = true;
    final head = [
      for (final r in cands)
        if (!demoted.contains(r) && !soft.contains(r)) r,
    ];
    final mid = [
      for (final r in cands)
        if (soft.contains(r)) r,
    ];
    final tail = [
      for (final r in cands)
        if (demoted.contains(r)) r,
    ];
    // Bounded promotion: one pass, each «good» route may pass at most
    // [maxPromote] neighbours that have no good evidence and are not pinned.
    if (tuning.maxPromote > 0 && good.isNotEmpty) {
      final moved = <String>{};
      for (var i = 1; i < head.length; i++) {
        final r = head[i];
        if (!good.contains(r) || moved.contains(r.key)) continue;
        var j = i;
        var steps = 0;
        while (j > 0 &&
            steps < tuning.maxPromote &&
            !good.contains(head[j - 1]) &&
            head[j - 1].key != pinnedKey) {
          head[j] = head[j - 1];
          head[j - 1] = r;
          j--;
          steps++;
        }
        if (steps > 0) {
          evidenceUsed = true;
          moved.add(r.key);
        }
      }
    }
    final order = [...head, ...mid, ...tail];
    return (
      order: order,
      decision: FailoverDecision(
        atMs: nowMs,
        failedKey: failed?.key,
        attribution: attribution,
        baseOrder: [for (final r in cands) r.key],
        finalOrder: [for (final r in order) r.key],
        notes: notes,
        chosenKey: null,
        evidenceUsed: evidenceUsed,
        intel: true,
      ),
    );
  }
}

/// docs §16 (UI) — the ONE plain-language reason shown for the newest
/// automatic switch («why Auto chose this fallback»). Derived from a
/// decision record (route keys + reason codes); shows no route, host,
/// network or number. Precedence follows what actually decided.
enum FailoverWhy {
  /// The network itself was down: the route was kept and retried.
  networkDown,

  /// A part several routes share (the WARP connection) failed: the routes
  /// depending on it were tried last.
  sharedPart,

  /// Background checks had recently seen the chosen route work here (a
  /// hint, not a guarantee).
  shadowSawWorking,

  /// A route that had just failed for real was tried later.
  avoidedRecentFailure,

  /// The next allowed route in the usual order.
  usualOrder,

  /// No other allowed route was available.
  noAlternative;

  static FailoverWhy? of(Map<String, Object?>? d) {
    if (d == null) return null;
    final att = d['attribution'];
    final chosen = d['chosen'];
    if (att == FailureAttribution.network.name) return networkDown;
    if (chosen is! String) return noAlternative;
    if (att == FailureAttribution.sharedDependency.name) return sharedPart;
    final notes = d['notes'];
    List<Object?> notesOf(String k) =>
        notes is Map && notes[k] is List ? notes[k] as List : const [];
    if (d['evidence'] == true && notesOf(chosen).contains('shadowGood')) {
      return shadowSawWorking;
    }
    if (notes is Map &&
        notes.values.any((v) =>
            v is List &&
            (v.contains('quarantined') || v.contains('failedEarlier')))) {
      return avoidedRecentFailure;
    }
    return usualOrder;
  }
}
