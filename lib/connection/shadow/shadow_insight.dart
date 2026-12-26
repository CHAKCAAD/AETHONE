/// Shadow Mode v2 — turning measurements into knowledge
/// (docs/shadow-mode.md §14.5). Pure functions over the sample history: no
/// sockets, no timers, no platform calls.
///
///  * [ShadowTrendAnalyzer] — is the route degrading, improving, steady or
///    volatile? Theil–Sen slope of the response time over the last 90 min
///    (robust: one slow probe cannot fake a trend; breakdown point 29 %)
///    plus a consistency gate (share of concordant pairs) and a first-half
///    vs second-half success comparison. Needs ≥ 6 rounds over ≥ 20 min,
///    else «unknown» — a trend is never inferred from two points.
///  * [ShadowDiagnoser] — where the fault is: the ROUTE (its engine / its
///    servers), the device NETWORK, one test DESTINATION, DNS through the
///    route, or the MEASUREMENT itself (recent results invalid). Read from
///    the failure classes the round analysis already assigned.
///  * [ShadowPairing] — SAME-CONDITIONS comparison: two routes probed in the
///    same round share the moment's network load and link state, so their
///    per-round DIFFERENCE cancels that shared noise (a paired design). The
///    recommender requires paired evidence on top of the score margin.
///  * [ShadowCalibration] — confidence learning: how well each route's score
///    predicted its NEXT round. Excess Brier score over the irreducible
///    p(1−p) lowers that route's confidence; a route whose behaviour keeps
///    surprising the model is not trusted as much as its sample count says.
///  * [ShadowSummaryBuilder] — the answers the page gives in plain words.
library;

import 'dart:math' as math;

import 'shadow_model.dart';
import 'shadow_scorer.dart';

enum ShadowTrend { unknown, steady, improving, degrading, volatile }

class TrendResult {
  const TrendResult(
    this.trend, {
    this.slopeMsPer10Min,
    this.points = 0,
    this.spanMinutes = 0,
    this.medianMs,
  });
  final ShadowTrend trend;
  final double? slopeMsPer10Min;
  final int points;
  final int spanMinutes;
  final double? medianMs;

  static const unknown = TrendResult(ShadowTrend.unknown);
}

/// One route's per-round aggregate (rounds of Shadow's own probes; the
/// adapter's passive traces carry no round and form 2-minute buckets).
class RoundPoint {
  const RoundPoint(this.atMs, this.ok, this.latencyMs);
  final int atMs;

  /// Share of route-counting experience probes that passed (0..1), null
  /// when the round had none.
  final double? ok;
  final int? latencyMs;
}

abstract final class ShadowRounds {
  /// Valid samples of [routeKey] on [networkKey] since [sinceMs], grouped
  /// per round (or per 2-minute bucket when a sample has no round).
  static List<RoundPoint> of(
    String routeKey,
    Iterable<ShadowSample> all, {
    required String networkKey,
    required int sinceMs,
  }) {
    final groups = <String, List<ShadowSample>>{};
    for (final s in all) {
      if (s.routeKey != routeKey ||
          s.networkKey != networkKey ||
          !s.validity.isValid ||
          s.atMs < sinceMs) {
        continue;
      }
      final g = s.round != null ? 'r${s.round}' : 'b${s.atMs ~/ 120000}';
      groups.putIfAbsent(g, () => []).add(s);
    }
    final out = <RoundPoint>[];
    for (final l in groups.values) {
      var n = 0, ok = 0;
      final lat = <int>[];
      var at = 0;
      for (final s in l) {
        at = math.max(at, s.atMs);
        if (s.kind == MeasurementKind.experience &&
            (s.ok || s.failure.countsAgainstRoute)) {
          n++;
          if (s.ok) ok++;
        } else if (s.kind == MeasurementKind.pathQuality &&
            s.ok &&
            s.latencyMs != null) {
          lat.add(s.latencyMs!);
        }
      }
      if (n == 0 && lat.isEmpty) continue;
      lat.sort();
      out.add(RoundPoint(
        at,
        n == 0 ? null : ok / n,
        lat.isEmpty ? null : lat[lat.length ~/ 2],
      ));
    }
    out.sort((a, b) => a.atMs.compareTo(b.atMs));
    return out;
  }
}

abstract final class ShadowTrendAnalyzer {
  static const Duration window = Duration(minutes: 90);
  static const int minPoints = 6;
  static const Duration minSpan = Duration(minutes: 20);

  /// Theil–Sen estimator: the median of all pairwise slopes.
  static ({double slope, double concordance})? theilSen(
      List<(double, double)> pts) {
    if (pts.length < 2) return null;
    final slopes = <double>[];
    var pos = 0, neg = 0;
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final dx = pts[j].$1 - pts[i].$1;
        if (dx == 0) continue;
        final m = (pts[j].$2 - pts[i].$2) / dx;
        slopes.add(m);
        if (m > 0) pos++;
        if (m < 0) neg++;
      }
    }
    if (slopes.isEmpty) return null;
    slopes.sort();
    final mid = slopes.length ~/ 2;
    final med = slopes.length.isOdd
        ? slopes[mid]
        : (slopes[mid - 1] + slopes[mid]) / 2;
    final total = pos + neg;
    final conc = total == 0 ? 0.0 : (med >= 0 ? pos : neg) / total;
    return (slope: med, concordance: conc);
  }

  static TrendResult analyze(
    String routeKey,
    Iterable<ShadowSample> all, {
    required int nowMs,
    required String networkKey,
  }) {
    final pts = ShadowRounds.of(routeKey, all,
        networkKey: networkKey, sinceMs: nowMs - window.inMilliseconds);
    if (pts.length < minPoints) return TrendResult.unknown;
    final span = pts.last.atMs - pts.first.atMs;
    if (span < minSpan.inMilliseconds) return TrendResult.unknown;
    final spanMin = span ~/ 60000;

    // Success: first half vs second half (each ≥ 3 rounds with a verdict).
    final okPts = pts.where((p) => p.ok != null).toList();
    if (okPts.length >= 6) {
      final h = okPts.length ~/ 2;
      double mean(Iterable<RoundPoint> l) =>
          l.map((p) => p.ok!).reduce((a, b) => a + b) / l.length;
      final before = mean(okPts.take(h));
      final after = mean(okPts.skip(h));
      if (before - after >= 0.25) {
        return TrendResult(ShadowTrend.degrading,
            points: pts.length, spanMinutes: spanMin);
      }
    }

    final lat = [
      for (final p in pts)
        if (p.latencyMs != null)
          ((p.atMs - pts.first.atMs) / 600000.0, p.latencyMs!.toDouble()),
    ];
    if (lat.length < minPoints) {
      return TrendResult(ShadowTrend.unknown,
          points: pts.length, spanMinutes: spanMin);
    }
    final sorted = lat.map((e) => e.$2).toList()..sort();
    final median = sorted[sorted.length ~/ 2];
    final mad = (sorted.map((v) => (v - median).abs()).toList()..sort())[
        sorted.length ~/ 2];
    final ts = theilSen(lat)!;
    final spanUnits = span / 600000.0;
    final rise = ts.slope * spanUnits; // ms over the whole window
    TrendResult r(ShadowTrend t) => TrendResult(t,
        slopeMsPer10Min: ts.slope,
        points: pts.length,
        spanMinutes: spanMin,
        medianMs: median);
    if (ts.concordance >= 0.7 && ts.slope >= 10 && rise >= 0.3 * median) {
      return r(ShadowTrend.degrading);
    }
    if (ts.concordance >= 0.7 && ts.slope <= -10 && -rise >= 0.3 * median) {
      return r(ShadowTrend.improving);
    }
    if (median > 0 && mad / median >= 0.5) return r(ShadowTrend.volatile);
    return r(ShadowTrend.steady);
  }
}

/// Where a route's recent trouble comes from.
enum ShadowFault {
  /// Recent valid probes pass.
  none,

  /// The route itself (its engine, protocol or servers).
  route,

  /// The device's network (OS says no usable network / every independent
  /// route failed together).
  network,

  /// Only some test destinations failed; the route carried the others.
  destination,

  /// The engine answers but names do not resolve through it.
  dns,

  /// Most recent results were INVALID (session/network changed, attestation
  /// mismatch) — the measurement, not the route, is in question.
  measurement,

  /// Not enough recent data.
  unknown,
}

class ShadowDiagnosis {
  const ShadowDiagnosis(this.fault, {this.rounds = 0});
  final ShadowFault fault;
  final int rounds;
  static const unknown = ShadowDiagnosis(ShadowFault.unknown);
}

abstract final class ShadowDiagnoser {
  static const Duration window = Duration(minutes: 20);

  static ShadowDiagnosis diagnose(
    String routeKey,
    Iterable<ShadowSample> all, {
    required int nowMs,
    required String networkKey,
  }) {
    final since = nowMs - window.inMilliseconds;
    final recent = all
        .where((s) =>
            s.routeKey == routeKey &&
            s.networkKey == networkKey &&
            s.atMs >= since &&
            (s.kind == MeasurementKind.experience ||
                s.kind == MeasurementKind.wireReachability))
        .toList();
    if (recent.isEmpty) return ShadowDiagnosis.unknown;
    final invalid = recent.where((s) => !s.validity.isValid).length;
    final valid = recent.where((s) => s.validity.isValid).toList();
    final rounds = {for (final s in valid) s.round ?? s.atMs ~/ 120000}.length;
    if (valid.isEmpty || invalid * 2 > recent.length) {
      return ShadowDiagnosis(ShadowFault.measurement, rounds: rounds);
    }
    // The LATEST few valid results decide (most recent 6).
    valid.sort((a, b) => b.atMs.compareTo(a.atMs));
    final last = valid.take(6).toList();
    final fails = last.where((s) => !s.ok).toList();
    if (fails.isEmpty) return ShadowDiagnosis(ShadowFault.none, rounds: rounds);
    int count(FailureClass c) => fails.where((s) => s.failure == c).length;
    final routeFails = fails.where((s) => s.failure.countsAgainstRoute).length;
    if (count(FailureClass.networkOffline) * 2 >= fails.length) {
      return ShadowDiagnosis(ShadowFault.network, rounds: rounds);
    }
    if (count(FailureClass.dnsFailure) * 2 >= fails.length) {
      return ShadowDiagnosis(ShadowFault.dns, rounds: rounds);
    }
    if (routeFails * 2 >= last.length) {
      return ShadowDiagnosis(ShadowFault.route, rounds: rounds);
    }
    if (count(FailureClass.destinationOutage) +
            count(FailureClass.destinationRefused) >
        0) {
      return ShadowDiagnosis(ShadowFault.destination, rounds: rounds);
    }
    // A minority of route failures among passes: still mostly healthy.
    return ShadowDiagnosis(ShadowFault.none, rounds: rounds);
  }
}

/// A same-round comparison of an alternative against the active route.
class PairedComparison {
  const PairedComparison({
    required this.pairs,
    required this.latencyPairs,
    this.medianDeltaMs,
    required this.altFasterShare,
    required this.altOnlyOk,
    required this.activeOnlyOk,
  });

  /// Rounds in which both routes have a success verdict.
  final int pairs;

  /// Rounds in which both have a response time.
  final int latencyPairs;

  /// Median of (alternative − active) response time; negative = faster.
  final double? medianDeltaMs;

  /// Share of latency pairs in which the alternative was faster.
  final double altFasterShare;

  /// Rounds the alternative passed while the active route failed, and the
  /// reverse.
  final int altOnlyOk;
  final int activeOnlyOk;

  /// The alternative is better under the SAME conditions: a consistent
  /// speed lead (≥ 75 % of ≥ 4 latency pairs and ≥ 20 ms median), or it kept
  /// working when the active route did not (≥ 2 such rounds, never the
  /// reverse).
  bool get altClearlyBetter =>
      (latencyPairs >= minPairs &&
          altFasterShare >= 0.75 &&
          (medianDeltaMs ?? 0) <= -20) ||
      (pairs >= minPairs && altOnlyOk >= 2 && activeOnlyOk == 0);

  static const int minPairs = 4;
}

abstract final class ShadowPairing {
  static const Duration window = Duration(hours: 3);

  static PairedComparison compare(
    String activeKey,
    String altKey,
    Iterable<ShadowSample> all, {
    required int nowMs,
    required String networkKey,
  }) {
    final since = nowMs - window.inMilliseconds;
    // Only Shadow's own rounds pair (passive traces have no round).
    Map<int, RoundPoint> byRound(String key) {
      final out = <int, RoundPoint>{};
      final per = <int, List<ShadowSample>>{};
      for (final s in all) {
        if (s.routeKey != key ||
            s.round == null ||
            s.networkKey != networkKey ||
            !s.validity.isValid ||
            s.atMs < since) {
          continue;
        }
        per.putIfAbsent(s.round!, () => []).add(s);
      }
      per.forEach((r, l) {
        final pts = ShadowRounds.of(key, l, networkKey: networkKey, sinceMs: 0);
        if (pts.isNotEmpty) out[r] = pts.first;
      });
      return out;
    }

    final a = byRound(activeKey);
    final b = byRound(altKey);
    var pairs = 0, latPairs = 0, faster = 0, altOnly = 0, activeOnly = 0;
    final deltas = <int>[];
    for (final r in a.keys) {
      final x = a[r]!, y = b[r];
      if (y == null) continue;
      if (x.ok != null && y.ok != null) {
        pairs++;
        final xa = x.ok! >= 0.5, ya = y.ok! >= 0.5;
        if (ya && !xa) altOnly++;
        if (xa && !ya) activeOnly++;
      }
      if (x.latencyMs != null && y.latencyMs != null) {
        latPairs++;
        final d = y.latencyMs! - x.latencyMs!;
        deltas.add(d);
        if (d < 0) faster++;
      }
    }
    deltas.sort();
    return PairedComparison(
      pairs: pairs,
      latencyPairs: latPairs,
      medianDeltaMs:
          deltas.isEmpty ? null : deltas[deltas.length ~/ 2].toDouble(),
      altFasterShare: latPairs == 0 ? 0 : faster / latPairs,
      altOnlyOk: altOnly,
      activeOnlyOk: activeOnly,
    );
  }
}

/// Confidence learning (docs §14.5): per route, how well the success
/// estimate before a round predicted that round. In memory only.
class ShadowCalibration {
  ShadowCalibration({this.window = 30});
  final int window;
  final Map<String, List<(double, double)>> _obs = {};

  void reset() => _obs.clear();

  /// [predicted] = the route's success estimate before the round,
  /// [observed] = the round's pass share.
  void observe(String routeKey, double predicted, double observed) {
    final l = _obs.putIfAbsent(routeKey, () => []);
    l.add((predicted.clamp(0.0, 1.0), observed.clamp(0.0, 1.0)));
    if (l.length > window) l.removeAt(0);
  }

  int count(String routeKey) => _obs[routeKey]?.length ?? 0;

  bool get isEmpty => _obs.isEmpty;

  /// docs §17.9 — persisted beside the history (v1–v3 kept it in memory
  /// only, so every restart forgot what the Brier check had learned and
  /// confidence snapped back to its uncalibrated value). Compact: per route
  /// the last [window] (predicted, observed) pairs at 3 decimals; at most
  /// [maxRoutes] routes. Route keys only — no network or endpoint data.
  static const int maxRoutes = 64;

  Map<String, Object?> toJson() {
    double r(double v) => (v * 1000).roundToDouble() / 1000;
    final out = <String, Object?>{};
    for (final e in _obs.entries.take(maxRoutes)) {
      out[e.key] = [
        for (final (p, o) in e.value) [r(p), r(o)],
      ];
    }
    return out;
  }

  /// Restores [toJson]'s document; malformed entries are dropped one by
  /// one, values are clamped, the window is re-applied (never guessed).
  void loadJson(Object? doc) {
    _obs.clear();
    if (doc is! Map) return;
    for (final e in doc.entries) {
      final k = e.key, v = e.value;
      if (k is! String || v is! List) continue;
      final l = <(double, double)>[];
      for (final pair in v) {
        if (pair is List && pair.length == 2 && pair[0] is num && pair[1] is num) {
          final p = (pair[0] as num).toDouble(), o = (pair[1] as num).toDouble();
          if (p.isNaN || o.isNaN) continue;
          l.add((p.clamp(0.0, 1.0), o.clamp(0.0, 1.0)));
        }
      }
      if (l.isEmpty) continue;
      _obs[k] = l.length > window ? l.sublist(l.length - window) : l;
      if (_obs.length >= maxRoutes) break;
    }
  }

  /// Excess Brier score: mean (p−o)² minus the irreducible mean p(1−p).
  double? excess(String routeKey) {
    final l = _obs[routeKey];
    if (l == null || l.isEmpty) return null;
    var brier = 0.0, irreducible = 0.0;
    for (final (p, o) in l) {
      brier += (p - o) * (p - o);
      irreducible += p * (1 - p);
    }
    return (brier - irreducible) / l.length;
  }

  /// Multiplier on the route's confidence: 1 until 10 predictions exist,
  /// then 1 − 2·excess, floored at 0.6 (it can lower trust, never raise it
  /// above what the sample count earns).
  double factor(String routeKey) {
    if (count(routeKey) < 10) return 1.0;
    final e = excess(routeKey) ?? 0;
    return (1 - 2 * math.max(0.0, e)).clamp(0.6, 1.0).toDouble();
  }
}

/// «Is my connection stable?»
enum StabilityVerdict { unknown, stable, mostlyStable, unstable, failing }

/// How sure Shadow is, in words.
enum ConfidenceBand { low, medium, high }

ConfidenceBand bandOf(double c) => c >= 0.7
    ? ConfidenceBand.high
    : c >= ShadowScorer.minConfidence
        ? ConfidenceBand.medium
        : ConfidenceBand.low;

abstract final class ShadowSummaryBuilder {
  static StabilityVerdict verdict(
    ShadowScore? s, {
    ShadowTrend trend = ShadowTrend.unknown,
    bool persistentAnomaly = false,
  }) {
    if (s == null || !s.known) return StabilityVerdict.unknown;
    final r = s.recentFailureRate;
    if (r != null && r >= 0.5) return StabilityVerdict.failing;
    final rate = s.successRate ?? 0;
    if (rate < 0.9 || (s.stability ?? 1) < 0.5 || persistentAnomaly) {
      return StabilityVerdict.unstable;
    }
    if (rate < 0.98 ||
        trend == ShadowTrend.degrading ||
        trend == ShadowTrend.volatile) {
      return StabilityVerdict.mostlyStable;
    }
    return StabilityVerdict.stable;
  }
}

/// v2 — phase timing through a SOCKS route (docs §14.3). Through SOCKS the
/// ENGINE resolves the name and dials the destination, so DNS and TCP are
/// one remote phase («setup» = CONNECT → reply); «response» = request →
/// first byte. No TLS phase is measured (plain-HTTP endpoints; a TLS
/// handshake inside the tunnel is end-to-end encrypted and adds ≈ one RTT
/// that the response time already carries).
abstract final class ShadowPhases {
  static const Duration window = Duration(minutes: 60);

  static ({int? setupMs, int? responseMs}) medians(
    String routeKey,
    Iterable<ShadowSample> all, {
    required int nowMs,
    required String networkKey,
  }) {
    final setup = <int>[], resp = <int>[];
    for (final s in all) {
      if (s.routeKey != routeKey ||
          s.networkKey != networkKey ||
          !s.validity.isValid ||
          !s.ok ||
          s.latencyMs == null ||
          nowMs - s.atMs > window.inMilliseconds) {
        continue;
      }
      if (s.kind == MeasurementKind.destinationConnect) setup.add(s.latencyMs!);
      if (s.kind == MeasurementKind.pathQuality) resp.add(s.latencyMs!);
    }
    int? med(List<int> l) => l.isEmpty ? null : (l..sort())[l.length ~/ 2];
    return (setupMs: med(setup), responseMs: med(resp));
  }
}
