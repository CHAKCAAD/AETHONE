/// Shadow Mode — scoring and confidence (docs/shadow-mode.md §6).
///
/// The algorithm, and why:
///
///  * TIME DECAY. Every valid sample weighs w = 0.5^(age / halfLife)
///    (half-life 30 min); samples older than 24 h are ignored. A network's
///    character drifts over minutes to hours (filtering waves, congestion),
///    so an exponential forgetting factor keeps the score about NOW while
///    still pooling enough samples. Weighted counts n_eff = Σw replace raw
///    counts everywhere, so 10 old samples are honestly "fewer" than 10
///    fresh ones.
///
///  * SUCCESS = Wilson lower bound on the decayed counts. Success rates
///    from small samples lie (1/1 = 100 %). Wilson's score interval is
///    well-behaved at small n and near 0/1 (unlike the normal
///    approximation) and needs no prior tuning (unlike a Beta prior whose
///    strength is arbitrary). Ranking by the LOWER bound means a route
///    must earn its rate with evidence. The point estimate is shown; the
///    bound is what is compared.
///
///  * LATENCY = EWMA (α = 0.25) of time-to-first-byte, in time order, plus
///    the median of the recent window (robust against one slow sample).
///    JITTER = EWMA (α = 1/8) of |Lᵢ − Lᵢ₋₁| — the RFC 3550 interarrival
///    jitter estimator shape, applied to successive probe latencies.
///
///  * LOSS is NOT reported: these are TCP exchanges, retransmissions hide
///    packet loss from user space, so any "loss %" would be invented. The
///    honest substitute is the recent failure rate.
///
///  * CONFIDENCE = (1 − e^(−n_eff/6)) × freshness × coverage, where
///    freshness = 0.5^(age_of_newest / 15 min) and coverage = distinct
///    destinations with valid samples / 3 (capped at 1). Missing data
///    lowers confidence; it never lowers the score itself.
///
///  * UNMEASURED ≠ ZERO. Below [ShadowScorer.minConfidence] (or with no
///    experience samples) the score is null → the UI says «unknown».
///
///  * Only VALID samples of the CURRENT network are scored, and failures
///    whose class does not count against the route (destination outage,
///    offline network, cancelled) are excluded from the success rate.
library;

import 'dart:math' as math;

import 'shadow_model.dart';

class ShadowScore {
  const ShadowScore({
    required this.routeKey,
    required this.samples,
    required this.nEff,
    this.successRate,
    this.successLower,
    this.reachability,
    this.latencyEwmaMs,
    this.latencyMedianMs,
    this.jitterMs,
    this.stability,
    this.recentFailureRate,
    required this.freshness,
    required this.coverage,
    required this.confidence,
    this.quality,
    this.newestAtMs,
    this.dominantFailure = FailureClass.none,
  });

  final String routeKey;

  /// Valid scored samples (raw count).
  final int samples;

  /// Decayed effective sample count of the experience metric.
  final double nEff;
  final double? successRate;
  final double? successLower;
  final double? reachability;
  final double? latencyEwmaMs;
  final double? latencyMedianMs;
  final double? jitterMs;

  /// 1 − min(1, jitter / latency): how steady the latency is. Null without
  /// two latency samples.
  final double? stability;

  /// Unweighted failure share of the last [ShadowScorer.recentWindow].
  final double? recentFailureRate;
  final double freshness;
  final double coverage;
  final double confidence;

  /// 0..100, null = unknown (not enough fresh valid evidence).
  final double? quality;
  final int? newestAtMs;

  /// The most frequent route-counting failure class in the recent window.
  final FailureClass dominantFailure;

  bool get known => quality != null;

  /// Packet loss is not measurable with these probes — always null; kept
  /// as a field so no caller can mistake "absent" for "0 %".
  double? get lossRate => null;
}

class ShadowScorer {
  const ShadowScorer({
    this.halfLife = const Duration(minutes: 30),
    this.maxAge = const Duration(hours: 24),
    this.freshHalfLife = const Duration(minutes: 15),
    this.staleAfter = const Duration(minutes: 45),
  });

  final Duration halfLife;
  final Duration maxAge;
  final Duration freshHalfLife;
  final Duration staleAfter;

  static const double minConfidence = 0.45;
  static const Duration recentWindow = Duration(minutes: 15);
  static const double z = 1.96;

  /// Wilson score lower bound for [s] successes of [n] (real-valued).
  static double wilsonLower(double s, double n) {
    if (n <= 0) return 0;
    final p = s / n;
    const z2 = z * z;
    final denom = 1 + z2 / n;
    final centre = p + z2 / (2 * n);
    final margin = z * math.sqrt((p * (1 - p) + z2 / (4 * n)) / n);
    return math.max(0.0, (centre - margin) / denom);
  }

  /// v3 (docs §15.3): samples stamped more than this AFTER «now» come from
  /// a wall clock that has since jumped back (NTP fix, manual change). v2
  /// treated them as the freshest evidence there is — a NEGATIVE age passed
  /// every «≤ max age» gate and pushed freshness above 1 (confidence
  /// inflation) for as long as the jump. They are excluded everywhere.
  static const Duration futureSkew = Duration(minutes: 2);

  /// True when [atMs] is inside [window] of [nowMs] and not from the future.
  static bool withinAge(int nowMs, int atMs, Duration window) =>
      atMs - nowMs <= futureSkew.inMilliseconds &&
      nowMs - atMs <= window.inMilliseconds;

  double weight(int ageMs) {
    if (ageMs < 0) ageMs = 0;
    return math.pow(0.5, ageMs / halfLife.inMilliseconds).toDouble();
  }

  bool isStale(ShadowScore s, int nowMs) =>
      s.newestAtMs == null || nowMs - s.newestAtMs! > staleAfter.inMilliseconds;

  ShadowScore score(
    String routeKey,
    Iterable<ShadowSample> all, {
    required int nowMs,
    required String networkKey,
    double confidenceFactor = 1.0,
  }) {
    final samples = all
        .where((x) =>
            x.routeKey == routeKey &&
            x.networkKey == networkKey &&
            x.validity.isValid &&
            withinAge(nowMs, x.atMs, maxAge) &&
            x.failure != FailureClass.cancelled)
        .toList()
      ..sort((a, b) => a.atMs.compareTo(b.atMs));

    double sOk = 0, sN = 0, rOk = 0, rN = 0;
    final lat = <ShadowSample>[];
    final dest = <String>{};
    int? newest;
    var recentN = 0, recentFail = 0;
    final failCounts = <FailureClass, int>{};
    for (final x in samples) {
      final w = weight(nowMs - x.atMs);
      newest = newest == null ? x.atMs : math.max(newest, x.atMs);
      switch (x.kind) {
        case MeasurementKind.experience:
        case MeasurementKind.wireReachability:
          if (!x.ok && !x.failure.countsAgainstRoute) break;
          sN += w;
          if (x.ok) sOk += w;
          dest.add(x.destinationId);
          if (nowMs - x.atMs <= recentWindow.inMilliseconds) {
            recentN++;
            if (!x.ok) {
              recentFail++;
              failCounts[x.failure] = (failCounts[x.failure] ?? 0) + 1;
            }
          }
        case MeasurementKind.proxyReachability:
          rN += w;
          if (x.ok) rOk += w;
        case MeasurementKind.pathQuality:
          if (x.ok && x.latencyMs != null) lat.add(x);
        case MeasurementKind.engineHealth:
        case MeasurementKind.destinationConnect:
        // v4: a tunnel that came up is handshake-level only — never an
        // end-to-end success (a bring-up that FAILED is filed as a failed
        // experience sample by the hub, so it does count against the route).
        case MeasurementKind.tunnelEstablishment:
          break; // diagnostics; the experience metric carries the verdict
      }
    }

    double? ewma, jitter, median;
    if (lat.isNotEmpty) {
      ewma = lat.first.latencyMs!.toDouble();
      double? j;
      for (var i = 1; i < lat.length; i++) {
        final l = lat[i].latencyMs!.toDouble();
        ewma = ewma! + 0.25 * (l - ewma);
        final d = (l - lat[i - 1].latencyMs!).abs().toDouble();
        j = j == null ? d : j + (d - j) / 8;
      }
      jitter = j;
      final recent = lat.reversed.take(9).map((e) => e.latencyMs!).toList()
        ..sort();
      median = recent[recent.length ~/ 2].toDouble();
    }
    final double? stability = (jitter != null && ewma != null && ewma > 0)
        ? 1.0 - math.min(1.0, jitter / ewma)
        : null;

    final freshness = newest == null
        ? 0.0
        : math
            .pow(0.5, math.max(0, nowMs - newest) / freshHalfLife.inMilliseconds)
            .toDouble();
    final coverage = math.min(1.0, dest.length / 3);
    // v2: × the route's calibration factor (≤ 1; ShadowCalibration).
    final confidence = (1 - math.exp(-sN / 6)) *
        freshness *
        math.max(coverage, 1 / 3) *
        confidenceFactor.clamp(0.0, 1.0);

    final rate = sN > 0 ? sOk / sN : null;
    final lower = sN > 0 ? wilsonLower(sOk, sN) : null;
    double? quality;
    if (lower != null && confidence >= minConfidence) {
      // Latency term: 1 at 0 ms, 0.5 at 400 ms, smoothly toward 0.
      final double latTerm = ewma == null
          ? 0.5 // unmeasured latency: neutral, never "fast"
          : 1 / (1 + math.pow(ewma / 400, 1.5).toDouble());
      final steady = stability == null ? 0.9 : 0.85 + 0.15 * stability;
      quality = 100 * (0.6 * lower + 0.4 * latTerm) * steady;
    }
    var dominant = FailureClass.none;
    var best = 0;
    failCounts.forEach((k, v) {
      if (v > best) {
        best = v;
        dominant = k;
      }
    });
    return ShadowScore(
      routeKey: routeKey,
      samples: samples.length,
      nEff: sN,
      successRate: rate,
      successLower: lower,
      reachability: rN > 0 ? rOk / rN : null,
      latencyEwmaMs: ewma,
      latencyMedianMs: median,
      jitterMs: jitter,
      stability: stability,
      recentFailureRate: recentN == 0 ? null : recentFail / recentN,
      freshness: freshness,
      coverage: coverage,
      confidence: confidence,
      quality: quality,
      newestAtMs: newest,
      dominantFailure: dominant,
    );
  }
}
