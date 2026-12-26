/// Shadow Mode v2 — per-network memory (docs/shadow-mode.md §14.5).
///
/// The 24-hour sample history answers «how is it NOW»; this answers «how
/// has it usually been on THIS network». Per (network × route) it keeps a
/// handful of DECAYED aggregates (half-life 3 days), updated once per valid
/// round — never raw samples:
///
///   n (decayed rounds), ok (decayed pass share × n), a latency EWMA of
///   round medians, first/last seen.
///
/// Privacy: the network key is IAPE's opaque id (first 16 hex of
/// SHA-256(per-install random salt ‖ gateway/DNS material) — no SSID or
/// BSSID is ever read) or the coarse class (`c:wifi:v4`). Nothing else
/// about the network is stored. Bounded: ≤ [maxNetworks] networks (least
/// recently seen dropped first) × ≤ [maxRoutes] routes, entries unseen for
/// [ttl] dropped. Cleared with the history.
///
/// Used for DISPLAY and context only («usually works here»). It is NOT fed
/// to Auto: IAPE/AHRE keep their own long-term per-network learning from
/// real sessions, and a second long-term copy would double count.
library;

import 'dart:math' as math;

class RouteMemory {
  RouteMemory({
    this.n = 0,
    this.ok = 0,
    this.latencyMs,
    required this.firstAtMs,
    required this.lastAtMs,
  });

  double n;
  double ok;
  double? latencyMs;
  int firstAtMs;
  int lastAtMs;

  double? get successRate => n <= 0 ? null : ok / n;

  List<Object?> toJson() => [
        double.parse(n.toStringAsFixed(3)),
        double.parse(ok.toStringAsFixed(3)),
        latencyMs?.round(),
        firstAtMs ~/ 1000,
        lastAtMs ~/ 1000,
      ];

  static RouteMemory? fromJson(Object? raw) {
    if (raw is! List || raw.length < 5) return null;
    try {
      return RouteMemory(
        n: (raw[0] as num).toDouble(),
        ok: (raw[1] as num).toDouble(),
        latencyMs: (raw[2] as num?)?.toDouble(),
        firstAtMs: (raw[3] as num).toInt() * 1000,
        lastAtMs: (raw[4] as num).toInt() * 1000,
      );
    } catch (_) {
      return null;
    }
  }
}

class ShadowNetworkMemory {
  static const int maxNetworks = 24;
  static const int maxRoutes = 12;
  static const Duration halfLife = Duration(days: 3);
  static const Duration ttl = Duration(days: 21);

  /// network key → route key → memory.
  final Map<String, Map<String, RouteMemory>> _nets = {};

  bool get isEmpty => _nets.isEmpty;
  int get networks => _nets.length;

  RouteMemory? of(String networkKey, String routeKey) =>
      _nets[networkKey]?[routeKey];

  Map<String, RouteMemory> routesOf(String networkKey) =>
      Map.unmodifiable(_nets[networkKey] ?? const {});

  double _decay(int fromMs, int toMs) => toMs <= fromMs
      ? 1.0
      : math.pow(0.5, (toMs - fromMs) / halfLife.inMilliseconds).toDouble();

  /// One valid round of [routeKey] on [networkKey]: [okShare] = the pass
  /// share of its experience probes, [latencyMs] = the round's median
  /// response time (null when none).
  void observe(
    String networkKey,
    String routeKey, {
    required double okShare,
    int? latencyMs,
    required int nowMs,
  }) {
    if (networkKey.isEmpty) return;
    final routes = _nets.putIfAbsent(networkKey, () => {});
    final m = routes[routeKey] ??
        (routes[routeKey] = RouteMemory(firstAtMs: nowMs, lastAtMs: nowMs));
    final d = _decay(m.lastAtMs, nowMs);
    m
      ..n = m.n * d + 1
      ..ok = m.ok * d + okShare.clamp(0.0, 1.0)
      ..lastAtMs = nowMs;
    if (latencyMs != null) {
      m.latencyMs = m.latencyMs == null
          ? latencyMs.toDouble()
          : m.latencyMs! + 0.2 * (latencyMs - m.latencyMs!);
    }
    _prune(nowMs);
  }

  void clear() => _nets.clear();

  void _prune(int nowMs) {
    for (final routes in _nets.values) {
      routes.removeWhere((_, m) => nowMs - m.lastAtMs > ttl.inMilliseconds);
      if (routes.length > maxRoutes) {
        final keys = routes.keys.toList()
          ..sort((a, b) => routes[a]!.lastAtMs.compareTo(routes[b]!.lastAtMs));
        for (final k in keys.take(routes.length - maxRoutes)) {
          routes.remove(k);
        }
      }
    }
    _nets.removeWhere((_, r) => r.isEmpty);
    if (_nets.length > maxNetworks) {
      int last(String k) =>
          _nets[k]!.values.map((m) => m.lastAtMs).fold(0, math.max);
      final keys = _nets.keys.toList()..sort((a, b) => last(a).compareTo(last(b)));
      for (final k in keys.take(_nets.length - maxNetworks)) {
        _nets.remove(k);
      }
    }
  }

  Map<String, Object?> toJson() => {
        for (final e in _nets.entries)
          e.key: {for (final r in e.value.entries) r.key: r.value.toJson()},
      };

  void loadJson(Object? raw, {required int nowMs}) {
    _nets.clear();
    if (raw is! Map) return;
    for (final e in raw.entries) {
      final k = e.key;
      final v = e.value;
      if (k is! String || v is! Map) continue;
      final routes = <String, RouteMemory>{};
      for (final r in v.entries) {
        final m = RouteMemory.fromJson(r.value);
        if (r.key is String && m != null) routes[r.key as String] = m;
      }
      if (routes.isNotEmpty) _nets[k] = routes;
    }
    _prune(nowMs);
  }
}
