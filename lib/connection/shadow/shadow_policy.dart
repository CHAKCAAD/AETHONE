/// Shadow Mode — adaptive scheduling and the read-only Auto advisory
/// (docs/shadow-mode.md §8 and §9). Pure logic: no timers, no sockets.
library;

import 'dart:math' as math;

import 'shadow_capability.dart';
import 'shadow_history.dart';
import 'shadow_insight.dart';
import 'shadow_model.dart';
import 'shadow_scorer.dart';

/// The user's activity level (how often Shadow may probe).
enum ShadowActivity { low, balanced, high }

/// What the device lets Shadow do right now.
class ShadowEnvironment {
  const ShadowEnvironment({
    required this.networkKey,
    this.metered = false,
    this.batterySaver = false,
    this.powerKnown = true,
    this.foreground = true,
  });

  final String networkKey;
  final bool metered;
  final bool batterySaver;
  final bool powerKnown;
  final bool foreground;
}

/// Why Shadow is not probing (shown in the UI).
enum ShadowPause {
  none,
  disabled,
  notConnected,
  recovering,
  batterySaver,
  offline,
}

class ShadowPlan {
  const ShadowPlan({
    required this.pause,
    required this.interval,
    required this.extraDestinations,
    required this.includeLegs,
    required this.includeWire,
    required this.degraded,
  });

  final ShadowPause pause;
  final Duration interval;

  /// Connectivity checks per round beside the trace (0 = trace only).
  final int extraDestinations;
  final bool includeLegs;
  final bool includeWire;
  final bool degraded;

  bool get runs => pause == ShadowPause.none;
}

abstract final class ShadowScheduler {
  static Duration stableInterval(ShadowActivity a) => switch (a) {
        ShadowActivity.low => const Duration(minutes: 20),
        ShadowActivity.balanced => const Duration(minutes: 10),
        ShadowActivity.high => const Duration(minutes: 5),
      };

  static Duration degradedInterval(ShadowActivity a) => switch (a) {
        ShadowActivity.low => const Duration(minutes: 5),
        ShadowActivity.balanced => const Duration(minutes: 2),
        ShadowActivity.high => const Duration(seconds: 60),
      };

  /// Never closer than this, whatever the inputs.
  static const Duration floor = Duration(seconds: 45);

  /// Never sparser than this while running.
  static const Duration ceiling = Duration(minutes: 60);

  /// The plan for the next round.
  static ShadowPlan plan({
    required bool enabled,
    required ShadowSessionSnapshot session,
    required ShadowEnvironment env,
    required ShadowActivity activity,
    required bool degraded,
    int consecutiveOfflineRounds = 0,
  }) {
    ShadowPause pause = ShadowPause.none;
    if (!enabled) {
      pause = ShadowPause.disabled;
    } else if (!session.connected) {
      pause = ShadowPause.notConnected;
    } else if (session.recovering) {
      pause = ShadowPause.recovering;
    } else if (env.batterySaver) {
      pause = ShadowPause.batterySaver;
    }
    var interval =
        degraded ? degradedInterval(activity) : stableInterval(activity);
    if (env.metered) interval *= 2;
    if (!env.foreground) interval *= 3; // Android background / hidden window
    if (!env.powerKnown) interval = interval * 3 ~/ 2;
    if (consecutiveOfflineRounds > 0) {
      // Exponential back-off while the network itself looks down.
      // The round still runs (it is how recovery is noticed), just sparser.
      interval *= math.pow(2, math.min(consecutiveOfflineRounds, 4)).toInt();
    }
    if (interval < floor) interval = floor;
    if (interval > ceiling) interval = ceiling;
    return ShadowPlan(
      pause: pause,
      interval: interval,
      extraDestinations: env.metered ? 1 : 2,
      includeLegs: !env.metered,
      includeWire: !env.metered,
      degraded: degraded,
    );
  }

  /// v4 (docs §17.4) — how often the separate probe engine may run (one
  /// protocol per run, rotating). Much sparser than rounds: a run is a
  /// full tunnel bring-up (~tens of KB, one process, up to ~1 min).
  static Duration probeEngineInterval(ShadowActivity a) => switch (a) {
        ShadowActivity.low => const Duration(minutes: 45),
        ShadowActivity.balanced => const Duration(minutes: 20),
        ShadowActivity.high => const Duration(minutes: 10),
      };

  /// v4 — the resource policy of the probe engine: never on a metered
  /// network, in battery saver, with unknown power state, or in the
  /// background (it starts a whole engine; a round's tiny probes do not).
  static bool probeEngineAllowed(ShadowEnvironment env) =>
      !env.metered && !env.batterySaver && env.powerKnown && env.foreground;

  /// ±10 % jitter so rounds never form a fixed, fingerprintable rhythm.
  static Duration jittered(Duration d, math.Random rnd) {
    final f = 0.9 + rnd.nextDouble() * 0.2;
    return Duration(milliseconds: (d.inMilliseconds * f).round());
  }
}

/// One route's line in the advisory.
class ShadowAdvisoryEntry {
  const ShadowAdvisoryEntry({
    required this.target,
    required this.score,
    required this.status,
    required this.anomaly,
    this.trend = TrendResult.unknown,
    this.diagnosis = ShadowDiagnosis.unknown,
  });
  final ShadowTarget target;
  final ShadowScore? score;
  final ShadowRouteStatus status;
  final RouteAnomaly anomaly;

  /// v2 — degradation trend over the last 90 min.
  final TrendResult trend;

  /// v2 — where recent trouble comes from.
  final ShadowDiagnosis diagnosis;
}

class ShadowRecommendation {
  const ShadowRecommendation({
    required this.routeKey,
    required this.margin,
    required this.confidence,
    required this.sinceMs,
  });
  final String routeKey;

  /// Quality points the alternative leads the active route by.
  final double margin;
  final double confidence;
  final int sinceMs;
}

/// The READ-ONLY feed Auto (IAPE/AHRE) may consult. Shadow observes and
/// recommends; it never connects, switches or writes Auto's stores.
class ShadowAdvisory {
  const ShadowAdvisory({
    required this.atMs,
    required this.networkKey,
    required this.sessionStamp,
    required this.entries,
    this.recommendation,
    this.paired = const {},
  });
  final int atMs;
  final String networkKey;
  final String sessionStamp;
  final List<ShadowAdvisoryEntry> entries;
  final ShadowRecommendation? recommendation;

  /// v2 — same-round comparison of each alternative with the active route.
  final Map<String, PairedComparison> paired;

  ShadowAdvisoryEntry? get active {
    for (final e in entries) {
      if (e.target.isActive) return e;
    }
    return null;
  }

  static const empty = ShadowAdvisory(
      atMs: 0, networkKey: '', sessionStamp: '', entries: []);
}

/// Hysteresis for recommendations (docs §9): a recommendation exists only
/// when an independently measured alternative beats the active route by a
/// clear margin, with high confidence on BOTH sides, on fresh data, for
/// long enough, outside a cooldown, and without a privacy downgrade.
class ShadowRecommender {
  ShadowRecommender({
    this.margin = 15,
    this.minConfidence = 0.6,
    this.minRounds = 3,
    this.minStable = const Duration(minutes: 10),
    this.cooldown = const Duration(minutes: 30),
    this.maxPerHour = 2,
  });

  final double margin;
  final double minConfidence;
  final int minRounds;
  final Duration minStable;
  final Duration cooldown;
  final int maxPerHour;

  String? _leader;
  int _leaderRounds = 0;
  int? _leaderSince;
  ShadowRecommendation? _current;
  final List<int> _issued = <int>[];
  int? _lastIssued;

  void reset() {
    _leader = null;
    _leaderRounds = 0;
    _leaderSince = null;
    _current = null;
  }

  /// Anonymity rank: a recommendation never lowers it (AHRE Policy Gate
  /// rule «privacy never drops»).
  static int privacyRank(ShadowFamily? f) => f == ShadowFamily.tor ? 2 : 1;

  /// [paired] (v2): when given, an alternative must ALSO be clearly better
  /// in the same-round comparison ([PairedComparison.altClearlyBetter]) —
  /// separately-averaged scores can differ just because the two routes
  /// were measured at different moments. Absent (null) = v1 behaviour.
  ShadowRecommendation? evaluate(
    List<ShadowAdvisoryEntry> entries, {
    required int nowMs,
    Map<String, PairedComparison>? paired,
  }) {
    ShadowAdvisoryEntry? active;
    for (final e in entries) {
      if (e.target.isActive) active = e;
    }
    bool usable(ShadowAdvisoryEntry e) =>
        e.status == ShadowRouteStatus.measured &&
        e.score?.quality != null &&
        e.score!.confidence >= minConfidence;
    if (active == null || !usable(active)) {
      reset();
      return null;
    }
    final aq = active.score!.quality!;
    ShadowAdvisoryEntry? best;
    for (final e in entries) {
      if (e.target.isActive) continue;
      if (e.target.category != ShadowCategory.independent) continue;
      // v4 (docs §17.8): a probe-engine row is a FRESH tunnel on its own
      // identity, measured every ~20 min — not like-for-like with the live
      // session. It informs; it never drives a «switch» recommendation.
      if (e.target.viaProbeEngine) continue;
      if (!usable(e)) continue;
      if (privacyRank(e.target.family) < privacyRank(active.target.family)) {
        continue;
      }
      if (e.anomaly.persistence == AnomalyPersistence.persistent) continue;
      final q = e.score!.quality!;
      final lead = q - aq;
      if (lead < margin) continue;
      if ((e.score!.successLower ?? 0) < (active.score!.successLower ?? 0)) {
        continue;
      }
      if (paired != null &&
          !(paired[e.target.route.key]?.altClearlyBetter ?? false)) {
        continue;
      }
      if (best == null || q > best.score!.quality!) best = e;
    }
    if (best == null) {
      reset();
      return null;
    }
    final key = best.target.route.key;
    if (_leader != key) {
      _leader = key;
      _leaderRounds = 1;
      _leaderSince = nowMs;
      _current = null;
    } else {
      _leaderRounds++;
    }
    final stableLongEnough = _leaderRounds >= minRounds &&
        nowMs - _leaderSince! >= minStable.inMilliseconds;
    if (!stableLongEnough) return _current;
    if (_current != null && _current!.routeKey == key) return _current;
    // cooldown + rate limit on NEW recommendations
    _issued.removeWhere((t) => nowMs - t > const Duration(hours: 1).inMilliseconds);
    if (_lastIssued != null && nowMs - _lastIssued! < cooldown.inMilliseconds) {
      return null;
    }
    if (_issued.length >= maxPerHour) return null;
    _issued.add(nowMs);
    _lastIssued = nowMs;
    _current = ShadowRecommendation(
      routeKey: key,
      margin: best.score!.quality! - aq,
      confidence: math.min(best.score!.confidence, active.score!.confidence),
      sinceMs: _leaderSince!,
    );
    return _current;
  }
}
