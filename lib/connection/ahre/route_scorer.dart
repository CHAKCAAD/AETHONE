/// AHRE — Route Scorer (M2): stage-factorized Bayesian route learning.
///
/// Each route's chance of a working data path is the PRODUCT of per-stage
/// pass probabilities (core → bootstrap → socks → tun → dataPath). Every
/// stage probability is a Beta posterior whose prior is the posterior of
/// the next-coarser level, so a little-known route borrows from what is
/// known about its shape and its family, and a new network borrows from
/// its class (wifi/cellular × IP family) and from the device globally:
///
///     family → family:shape → route        (stat-key hierarchy)
///     global → network class → network     (context hierarchy)
///
/// Candidates are ordered by P(success) / E[time of the attempt], which is
/// the order that minimises the expected time to the first working route
/// in a sequential walk. A stage that keeps failing trips a per-stage
/// circuit breaker with an exponential cooldown; a broken route is moved
/// to the END of the order, never removed (the Policy Gate alone decides
/// what may run).
///
/// Pure Dart; deterministic unless an explicit [math.Random] is given for
/// exploration (off by default).
library;

import 'dart:math' as math;

import 'preflight.dart' show WireEvidence;
import 'route_model.dart';
import 'route_store.dart';

/// Opaque context keys, coarse to fine. [network] may equal [cls] when
/// the platform could not identify the network.
class ScoreContext {
  const ScoreContext({required this.network, required this.cls});

  static const String global = '*';

  final String network;
  final String cls;

  List<String> get chain => [
    global,
    if (cls != global) cls,
    if (network != cls && network != global) network,
  ];
}

/// Shadow Mode v2 (docs/shadow-mode.md §14.6) — WEAK external evidence for
/// ONE walk. AHRE does not depend on Shadow: any source implementing this
/// may be passed. A route observation is an end-to-end success share [p]
/// worth [weight] pseudo-attempts (capped at [RouteScorer.maxExternalWeight]
/// = 0.5, against the posterior's prior strength 2 and one real attempt =
/// 1), applied to the route's BOOTSTRAP stage like the preflight's
/// [WireEvidence]. Only for the walk's own network; never persisted.
abstract interface class RouteEvidenceSource {
  String get networkKey;
  ({double p, double weight})? observeRoute(RouteCandidate r);

  /// Per-wire WARP-edge evidence (used when the walk ran no preflight).
  WireEvidence? get wire;
}

class RouteScore {
  const RouteScore({
    required this.route,
    required this.pSuccess,
    required this.expectedMs,
    required this.stageP,
    required this.evidence,
    required this.breakerOpenUntil,
  });

  final RouteCandidate route;

  /// Posterior mean probability of a proven data path.
  final double pSuccess;

  /// Expected wall time of one attempt, success or failure.
  final double expectedMs;
  final Map<RouteStage, double> stageP;

  /// Decayed attempts observed for this route in the finest context.
  final double evidence;

  /// Epoch ms until which a stage breaker is open; null = closed.
  final int? breakerOpenUntil;

  double get ratio => pSuccess / math.max(1.0, expectedMs);
  bool breakerOpen(int nowMs) =>
      breakerOpenUntil != null && nowMs < breakerOpenUntil!;
}

class ScorerTuning {
  const ScorerTuning({
    this.halfLife = const Duration(days: 7),
    this.priorStrength = 2.0,
    this.breakerTripLevel = 2,
    this.breakerBase = const Duration(minutes: 2),
    this.breakerCap = const Duration(minutes: 30),
    this.anchorHysteresis = 1.5,
  });

  final Duration halfLife;

  /// Pseudo-attempts the parent level contributes as a prior.
  final double priorStrength;

  /// Consecutive failures before the failing stage's breaker opens.
  final int breakerTripLevel;
  final Duration breakerBase;
  final Duration breakerCap;

  /// The user's anchor keeps first place unless another route's ratio is
  /// this many times better (anti-oscillation: a marginal difference never
  /// reorders away from what the user chose).
  final double anchorHysteresis;
}

class RouteScorer {
  RouteScorer(this.store, {this.tuning = const ScorerTuning()});

  final RouteStore store;
  final ScorerTuning tuning;

  /// Per-stage time budget for a FAILED stage (what a failure costs).
  static const Map<RouteStage, int> stageTimeoutMs = {
    RouteStage.core: 4000,
    RouteStage.bootstrap: 20000,
    RouteStage.socks: 4000,
    RouteStage.tun: 4000,
    RouteStage.dataPath: 8000,
  };

  /// Typical PASS times before anything is measured, per family. A prior
  /// for ordering only; never shown to the user as a measurement.
  static int defaultStageMs(RouteFamily f, RouteStage s) {
    if (s == RouteStage.bootstrap) {
      return switch (f) {
        RouteFamily.tor => 12000,
        RouteFamily.psiphon => 7000,
        RouteFamily.lantern => 6000,
        RouteFamily.warp => 2500,
      };
    }
    return switch (s) {
      RouteStage.core => 400,
      RouteStage.socks => 300,
      RouteStage.tun => 500,
      RouteStage.dataPath => 1500,
      RouteStage.bootstrap => 0,
    };
  }

  /// Global uninformed prior mean per stage (a stage usually passes once
  /// the previous one did; bootstrap and data path are where blocks bite).
  static double basePrior(RouteStage s) => switch (s) {
    RouteStage.core => 0.97,
    RouteStage.bootstrap => 0.7,
    RouteStage.socks => 0.97,
    RouteStage.tun => 0.97,
    RouteStage.dataPath => 0.85,
  };

  List<String> _statKeys(RouteCandidate r) => [
    RouteStore.priorKey(r.family),
    RouteStore.priorKey(r.family, r.shape),
    r.key,
  ];

  /// Posterior mean of one stage through both hierarchies, counting every
  /// recorded event EXACTLY ONCE.
  ///
  /// [record] writes one attempt into every level (global/class/network ×
  /// family/shape/route), so a coarser level CONTAINS its finer levels.
  /// Chaining the raw counts counted each event up to nine times and made
  /// the posterior overconfident. Each level now contributes only its
  /// EXCLUSIVE evidence (its counts minus the next finer level on this
  /// route's path), weighted by its relevance (≤ 1), and its posterior
  /// mean becomes the next level's prior with a fixed strength
  /// (empirical-Bayes shrinkage):
  ///
  ///   base → family@global ∖ shape@global → shape@global ∖ route@global
  ///        → route@global ∖ route@class → route@class ∖ route@network
  ///        → route@network
  ///
  /// All levels are decayed to the same instant first, so the
  /// subtraction is exact (clamped at 0 against rounding).
  double _stageP(ScoreContext ctx, RouteCandidate r, RouteStage s, int nowMs) {
    ({double p, double f}) counts(String c, String k) {
      final rs = store.peek(c, k);
      if (rs == null) return (p: 0, f: 0);
      rs.decayTo(nowMs, tuning.halfLife);
      final st = rs.stages[s];
      if (st == null) return (p: 0, f: 0);
      return (p: st.passed, f: st.failed);
    }

    const g = ScoreContext.global;
    final keys = _statKeys(r); // family, shape, route
    final chain = ctx.chain; // global, [class], [network]
    final path = <({double p, double f})>[
      counts(g, keys[0]),
      counts(g, keys[1]),
      for (final c in chain) counts(c, keys[2]),
    ];
    // Relevance of each level's exclusive evidence to THIS route here:
    // siblings and other networks inform, but less than the route's own
    // history on this network (weight 1). Weights ≤ 1, each event once.
    final w = <double>[
      0.25, // other shapes of the family
      0.5, // other routes of the shape
      if (chain.length == 1) 1.0 else 0.5, // this route, other classes
      if (chain.length == 3) 0.75 else if (chain.length == 2) 1.0, // class
      if (chain.length == 3) 1.0, // this network
    ];
    var mean = basePrior(s);
    for (var i = 0; i < path.length; i++) {
      final cur = path[i];
      final next = i + 1 < path.length ? path[i + 1] : (p: 0.0, f: 0.0);
      final p = w[i] * math.max(0.0, cur.p - next.p);
      final f = w[i] * math.max(0.0, cur.f - next.f);
      if (p + f <= 1e-9) continue;
      final a = tuning.priorStrength * mean + p;
      final b = tuning.priorStrength * (1 - mean) + f;
      mean = a / (a + b);
    }
    return mean.clamp(0.001, 0.999);
  }

  double _stageMs(ScoreContext ctx, RouteCandidate r, RouteStage s) {
    for (final c in ctx.chain.reversed) {
      final m = store.peek(c, r.key)?.stages[s]?.ms;
      if (m != null) return m;
    }
    return defaultStageMs(r.family, s).toDouble();
  }

  /// [weak] (M8 preflight, this walk only): one observation of weight
  /// [WireEvidence.weight] on the bootstrap stage of the routes it informs,
  /// against the posterior's prior strength (a preflight runs only on a
  /// cold network, where that is the posterior's whole strength).
  static const double maxExternalWeight = 0.5;

  RouteScore score(
    ScoreContext ctx,
    RouteCandidate r,
    int nowMs, {
    WireEvidence? weak,
    RouteEvidenceSource? extra,
  }) {
    final ps = <RouteStage, double>{};
    var reach = 1.0;
    var p = 1.0;
    var et = 0.0;
    final obs = weak?.observationFor(r);
    final x = extra != null && extra.networkKey == ctx.network
        ? extra.observeRoute(r)
        : null;
    for (final s in RouteStage.values) {
      var ps1 = _stageP(ctx, r, s, nowMs);
      if (obs != null && s == RouteStage.bootstrap) {
        const w = WireEvidence.weight;
        final k = tuning.priorStrength;
        ps1 = ((k * ps1 + w * obs) / (k + w)).clamp(0.001, 0.999);
      }
      if (x != null && s == RouteStage.bootstrap) {
        final w = x.weight.clamp(0.0, maxExternalWeight);
        final k = tuning.priorStrength;
        ps1 = ((k * ps1 + w * x.p.clamp(0.0, 1.0)) / (k + w))
            .clamp(0.001, 0.999);
      }
      ps[s] = ps1;
      final passMs = _stageMs(ctx, r, s);
      final failMs = stageTimeoutMs[s]!.toDouble();
      et += reach * (ps1 * passMs + (1 - ps1) * failMs);
      reach *= ps1;
      p *= ps1;
    }
    final own = store.peek(ctx.network, r.key);
    int? open;
    if (own != null) {
      for (final u in own.breakerUntil.values) {
        if (u > nowMs && (open == null || u > open)) open = u;
      }
    }
    return RouteScore(
      route: r,
      pSuccess: p,
      expectedMs: et,
      stageP: ps,
      evidence: own?.stages[RouteStage.core]?.reached ?? 0,
      breakerOpenUntil: open,
    );
  }

  /// Orders [allowed] (already filtered by the Policy Gate; never adds a
  /// route). [anchor], when present in [allowed], keeps first place under
  /// hysteresis. Open breakers go last, ordered by when they reopen.
  List<RouteScore> order(
    ScoreContext ctx,
    List<RouteCandidate> allowed,
    int nowMs, {
    RouteCandidate? anchor,
    math.Random? explore,
    WireEvidence? weak,
    RouteEvidenceSource? extra,
  }) {
    final scores = [
      for (final r in allowed) score(ctx, r, nowMs, weak: weak, extra: extra),
    ];
    double key(RouteScore s) {
      if (explore == null) return s.ratio;
      // Thompson-style jitter on P only, bounded so exploration never
      // promotes a route by more than 2x.
      final j = 0.5 + explore.nextDouble();
      return s.ratio * j;
    }

    final keyed = {for (final s in scores) s: key(s)};
    final open = scores.where((s) => s.breakerOpen(nowMs)).toList()
      ..sort((a, b) => a.breakerOpenUntil!.compareTo(b.breakerOpenUntil!));
    final closed = scores.where((s) => !s.breakerOpen(nowMs)).toList()
      ..sort((a, b) {
        final c = keyed[b]!.compareTo(keyed[a]!);
        return c != 0 ? c : a.route.key.compareTo(b.route.key);
      });
    if (anchor != null) {
      final i = closed.indexWhere((s) => s.route == anchor);
      // The route the user asked for is ATTEMPTED before anything else
      // while it has no attempt of its own here: another route's success
      // or a family/shape prior orders the fallbacks but never stands in
      // for an attempt of it. Only a measurement of its OWN wire (this
      // walk's preflight judged that wire blocked) or its own record may
      // let another route lead (the latter under hysteresis).
      final ownWireBlocked = weak?.observationFor(anchor) == 0.0;
      if (i > 0 &&
          ((!ownWireBlocked && !attemptedHere(ctx, anchor)) ||
              keyed[closed.first]! <
                  keyed[closed[i]]! * tuning.anchorHysteresis)) {
        closed.insert(0, closed.removeAt(i));
      }
    }
    return [...closed, ...open];
  }

  /// Whether [r] itself has a recorded attempt in [ctx]'s chain (its own
  /// route key; priors and sibling routes do not count).
  bool attemptedHere(ScoreContext ctx, RouteCandidate r) {
    for (final c in ctx.chain) {
      final own = store.peek(c, r.key);
      if (own != null && own.samples > 0) return true;
    }
    return false;
  }

  /// Records one finished attempt. [failedAt] null = data path proven.
  /// [stageMs] holds the measured PASS durations of stages that passed.
  void record(
    ScoreContext ctx,
    RouteCandidate r,
    int nowMs, {
    RouteStage? failedAt,
    Map<RouteStage, int> stageMs = const {},
  }) {
    for (final c in ctx.chain) {
      for (final k in _statKeys(r)) {
        final rs = store.stats(c, k)..decayTo(nowMs, tuning.halfLife);
        _apply(rs, failedAt, k == r.key ? stageMs : const {});
        rs.samples++;
      }
    }
    final own = store.stats(ctx.network, r.key);
    if (failedAt == null) {
      own
        ..breakerLevel = 0
        ..breakerUntil.clear();
    } else {
      own.breakerLevel = math.min(own.breakerLevel + 1, 16);
      if (own.breakerLevel >= tuning.breakerTripLevel) {
        final exp = own.breakerLevel - tuning.breakerTripLevel;
        final ms = math.min(
          tuning.breakerBase.inMilliseconds * math.pow(2, exp).toInt(),
          tuning.breakerCap.inMilliseconds,
        );
        own.breakerUntil[failedAt] = nowMs + ms;
      }
    }
    store.dirty = true;
  }

  static void _apply(
    RouteStats rs,
    RouteStage? failedAt,
    Map<RouteStage, int> stageMs,
  ) {
    for (final s in RouteStage.values) {
      final st = rs.stage(s);
      st.reached += 1;
      if (failedAt == s) break;
      st.passed += 1;
      final m = stageMs[s];
      if (m != null && m >= 0 && m <= 600000) {
        st.ms = st.ms == null ? m.toDouble() : 0.3 * m + 0.7 * st.ms!;
      }
    }
  }
}
