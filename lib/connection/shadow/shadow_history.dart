/// Shadow Mode — local, bounded, clearable history (docs/shadow-mode.md §7)
/// plus the round-level failure analysis and the anomaly tracker.
///
/// Storage rules:
///  * on-device only (its own shared_preferences key, never part of the
///    settings snapshot/backup, never sent anywhere);
///  * bounded: at most [ShadowHistory.maxSamples] samples in total and
///    [ShadowHistory.maxPerRoute] per route; anything older than
///    [ShadowHistory.ttl] is dropped on every write;
///  * holds catalog destination ids and IAPE's hashed network key only —
///    no address, no domain the user visited, no content;
///  * [ShadowHistory.clear] wipes memory and disk at once.
library;

import 'dart:convert';

import 'shadow_model.dart';

/// Storage seam (prefs in the app, memory in tests).
abstract interface class ShadowKv {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class MemoryShadowKv implements ShadowKv {
  String? value;
  int writes = 0;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async {
    value = v;
    writes++;
  }

  @override
  Future<void> clear() async => value = null;
}

class ShadowHistory {
  ShadowHistory(this._kv);

  final ShadowKv _kv;
  final List<ShadowSample> _samples = <ShadowSample>[];

  static const int maxSamples = 1500;
  static const int maxPerRoute = 400;
  static const Duration ttl = Duration(hours: 24);
  static const int schema = 1;

  List<ShadowSample> get samples => List.unmodifiable(_samples);
  int get length => _samples.length;

  Future<void> load({required int nowMs}) async {
    _samples.clear();
    final raw = await _kv.read();
    if (raw == null) return;
    try {
      final doc = jsonDecode(raw);
      if (doc is! Map || doc['v'] != schema) return;
      final list = doc['s'];
      if (list is! List) return;
      for (final e in list) {
        final s = ShadowSample.fromJson(e);
        if (s != null) _samples.add(s);
      }
    } catch (_) {
      _samples.clear(); // corrupt → start empty, never guess
    }
    _prune(nowMs);
  }

  void addAll(Iterable<ShadowSample> fresh, {required int nowMs}) {
    _samples.addAll(fresh.where((s) => s.failure != FailureClass.cancelled));
    _prune(nowMs);
  }

  Future<void> persist() async => _kv.write(jsonEncode({
        'v': schema,
        's': [for (final s in _samples) s.toJson()],
      }));

  Future<void> clear() async {
    _samples.clear();
    await _kv.clear();
  }

  void _prune(int nowMs) {
    _samples.removeWhere((s) => nowMs - s.atMs > ttl.inMilliseconds);
    _samples.sort((a, b) => a.atMs.compareTo(b.atMs));
    final perRoute = <String, int>{};
    for (var i = _samples.length - 1; i >= 0; i--) {
      final k = _samples[i].routeKey;
      final n = (perRoute[k] ?? 0) + 1;
      perRoute[k] = n;
      if (n > maxPerRoute) _samples.removeAt(i);
    }
    if (_samples.length > maxSamples) {
      _samples.removeRange(0, _samples.length - maxSamples);
    }
  }
}

/// Round-level analysis: turns per-destination failures into the right
/// class once the whole round is known (docs §5.4).
abstract final class ShadowRoundAnalysis {
  /// [round] holds every sample one route produced in one round.
  static List<ShadowSample> classifyRoute(List<ShadowSample> round) {
    final exp = round.where((s) => s.kind == MeasurementKind.experience);
    final engineOk = round.any((s) =>
        s.kind == MeasurementKind.engineHealth && s.ok);
    final anyOk = exp.any((s) => s.ok);
    final connects =
        round.where((s) => s.kind == MeasurementKind.destinationConnect);
    final allHostUnreachable = connects.isNotEmpty &&
        connects.every((s) => !s.ok && s.failure == FailureClass.hostUnreachable);

    return [
      for (final s in round)
        if (s.ok || s.failure == FailureClass.cancelled)
          s
        else if (engineOk && allHostUnreachable &&
            s.failure == FailureClass.hostUnreachable)
          // The engine answers, but no name resolves through it.
          s.copyWith(failure: FailureClass.dnsFailure)
        else if (anyOk &&
            s.kind != MeasurementKind.proxyReachability &&
            s.kind != MeasurementKind.engineHealth &&
            (s.failure == FailureClass.hostUnreachable ||
                s.failure == FailureClass.destinationRefused ||
                s.failure == FailureClass.badResponse ||
                s.failure == FailureClass.timeout))
          // Other destinations passed on the same route, same round.
          s.copyWith(failure: FailureClass.destinationOutage)
        else
          s,
    ];
  }

  /// Network-level rule: when EVERY probed route failed every destination
  /// in the same round (and the direct wire check, if any, was
  /// inconclusive or failed too), the likelier cause is the device's
  /// network, not any one protocol: the failures are re-filed as
  /// [FailureClass.networkOffline] (not counted against any route).
  static List<ShadowSample> classifyNetwork(List<ShadowSample> round) {
    final byRoute = <String, List<ShadowSample>>{};
    for (final s in round) {
      byRoute.putIfAbsent(s.routeKey, () => []).add(s);
    }
    if (byRoute.length < 2) return round;
    final allDown = byRoute.values.every((l) => l
        .where((s) =>
            s.kind == MeasurementKind.experience ||
            s.kind == MeasurementKind.wireReachability)
        .every((s) => !s.ok));
    final engineAnswered = round.any((s) =>
        s.kind == MeasurementKind.engineHealth && s.ok);
    if (!allDown || !engineAnswered) return round;
    return [
      for (final s in round)
        if (!s.ok &&
            s.kind != MeasurementKind.proxyReachability &&
            s.kind != MeasurementKind.engineHealth &&
            s.failure != FailureClass.cancelled)
          s.copyWith(failure: FailureClass.networkOffline)
        else
          s,
    ];
  }
}

enum AnomalyKind { none, successDrop, latencySpike }

enum AnomalyPersistence { none, transient, persistent }

class RouteAnomaly {
  const RouteAnomaly(this.kind, this.persistence, {this.sinceMs});
  final AnomalyKind kind;
  final AnomalyPersistence persistence;
  final int? sinceMs;
  static const none = RouteAnomaly(AnomalyKind.none, AnomalyPersistence.none);
}

/// Drop / spike detection against the route's own baseline, with a
/// transient-vs-persistent state machine (a transient blip never reaches
/// Auto; a persistent one is reported).
class ShadowAnomalyTracker {
  ShadowAnomalyTracker({
    this.shortWindow = const Duration(minutes: 10),
    this.baselineWindow = const Duration(hours: 6),
    this.persistentRounds = 3,
    this.persistentAfter = const Duration(minutes: 10),
  });

  final Duration shortWindow;
  final Duration baselineWindow;
  final int persistentRounds;
  final Duration persistentAfter;

  final Map<String, int> _streak = {};
  final Map<String, int> _since = {};
  final Map<String, AnomalyKind> _lastKind = {};

  void reset() {
    _streak.clear();
    _since.clear();
    _lastKind.clear();
  }

  /// Raw detection (pure): is the short window anomalous vs. the baseline?
  AnomalyKind detect(String routeKey, List<ShadowSample> all,
      {required int nowMs, required String networkKey}) {
    final mine = all.where((s) =>
        s.routeKey == routeKey &&
        s.networkKey == networkKey &&
        s.validity.isValid);
    final shortStart = nowMs - shortWindow.inMilliseconds;
    final baseStart = nowMs - baselineWindow.inMilliseconds;
    final shortExp = <bool>[];
    final baseExp = <bool>[];
    final shortLat = <int>[];
    final baseLat = <int>[];
    for (final s in mine) {
      final isShort = s.atMs >= shortStart;
      final isBase = !isShort && s.atMs >= baseStart;
      if (s.kind == MeasurementKind.experience &&
          (s.ok || s.failure.countsAgainstRoute)) {
        if (isShort) shortExp.add(s.ok);
        if (isBase) baseExp.add(s.ok);
      } else if (s.kind == MeasurementKind.pathQuality &&
          s.ok &&
          s.latencyMs != null) {
        if (isShort) shortLat.add(s.latencyMs!);
        if (isBase) baseLat.add(s.latencyMs!);
      }
    }
    double rate(List<bool> l) => l.where((b) => b).length / l.length;
    if (shortExp.length >= 3 && baseExp.length >= 5) {
      final b = rate(baseExp), sh = rate(shortExp);
      if (b >= 0.8 && sh <= b - 0.3) return AnomalyKind.successDrop;
    }
    int med(List<int> l) => (l.toList()..sort())[l.length ~/ 2];
    if (shortLat.length >= 3 && baseLat.length >= 5) {
      final b = med(baseLat), sh = med(shortLat);
      if (sh > 2 * b && sh - b >= 150) return AnomalyKind.latencySpike;
    }
    return AnomalyKind.none;
  }

  /// Feeds one round's detection; returns the classified anomaly.
  RouteAnomaly observe(String routeKey, AnomalyKind k, {required int nowMs}) {
    if (k == AnomalyKind.none) {
      _streak.remove(routeKey);
      _since.remove(routeKey);
      _lastKind.remove(routeKey);
      return RouteAnomaly.none;
    }
    final n = (_streak[routeKey] ?? 0) + 1;
    _streak[routeKey] = n;
    _since.putIfAbsent(routeKey, () => nowMs);
    _lastKind[routeKey] = k;
    final since = _since[routeKey]!;
    final persistent = n >= persistentRounds ||
        nowMs - since >= persistentAfter.inMilliseconds;
    return RouteAnomaly(
      k,
      persistent ? AnomalyPersistence.persistent : AnomalyPersistence.transient,
      sinceMs: since,
    );
  }
}
