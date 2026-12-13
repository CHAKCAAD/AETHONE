/// IAPE — Intelligent Adaptive Protocol Engine: the data model.
///
/// Pure Dart (no Flutter import) so the whole learning/scoring core runs
/// under plain `dart test` and on every platform the same way.
///
/// What is stored is CONNECTION QUALITY ONLY (docs/iape.md §Privacy): no
/// traffic content, no hostnames, no URLs, no credentials, no app names,
/// no raw SSID/BSSID/IP — a network is known only by an opaque salted
/// hash the platform computes (see NetworkContext).
library;

import 'dart:math' as math;

/// The wire class a candidate rides — used to infer UDP/TCP restrictions
/// of a network from real outcomes (never from a synthetic test).
enum WireClass { udp, tcp }

/// One auto-selectable candidate, as the engine knows it. [key] is the
/// stable persistence id (never renamed — a rename orphans history).
class IapeCandidate {
  const IapeCandidate(this.key, this.wire, {this.energyPrior = 0.4});

  final String key;
  final WireClass wire;

  /// A RELATIVE CPU/energy prior in 0..1 (higher = costlier), used only
  /// until this device has measured the candidate's own CPU cost. It is a
  /// weighting prior from the protocols' structure (single WireGuard hop
  /// is cheapest; nested hops and the Lantern sidecar cost more), never
  /// shown to the user as a measurement.
  final double energyPrior;

  @override
  String toString() => key;
}

/// Exponential time decay: a sample [age] old keeps `0.5^(age/halfLife)`
/// of its weight. Recent performance dominates; old data fades but never
/// flips sign.
double decayFactor(Duration age, Duration halfLife) {
  if (age.isNegative || age == Duration.zero) return 1.0;
  return math.pow(0.5, age.inMilliseconds / halfLife.inMilliseconds)
      .toDouble();
}

/// Per (network context × candidate) learned statistics.
///
/// Counts are DECAYED sums (see [decayTo]); latencies/throughputs are
/// EWMAs fed only by real measurements. A null EWMA means "never
/// measured here" — the scorer treats it as neutral, never as bad.
class ProtocolStats {
  ProtocolStats();

  // ---- decayed counters (as of [updatedAt]) ----
  double successes = 0;
  double failures = 0;
  double drops = 0; // unexpected session losses / health failures
  double connectedHours = 0;

  // ---- EWMAs (null = never measured) ----
  double? connectMs; // walk start → end-to-end probe OK
  double? connectDevMs; // mean absolute deviation of connectMs
  double? firstByteMs; // the probe's own round trip (first real traffic)
  double? pingMs; // in-tunnel trace RTT (connect probe + steady ticks)
  double? downKbps; // session PEAK observed download rate (real traffic)
  double? upKbps; // session PEAK observed upload rate
  double? sessionMin; // session length
  double? recoveryMs; // time from a drop to the session back up
  double? cpuMsPerMin; // app-process CPU per connected minute (measured)

  // ---- plain counters / stamps ----
  int consecutiveFailures = 0;
  int breakerLevel = 0;
  int? breakerOpenUntil; // epoch ms
  int? lastSuccessAt;
  int? lastAttemptAt;
  int updatedAt = 0; // epoch ms the decayed counters are valid at
  int samples = 0; // raw (undecayed) number of attempts ever recorded

  /// Effective evidence weight (decayed attempts).
  double get evidence => successes + failures;

  /// Brings the decayed counters to [nowMs] (idempotent for equal times).
  void decayTo(int nowMs, Duration halfLife) {
    if (updatedAt == 0) {
      updatedAt = nowMs;
      return;
    }
    final age = Duration(milliseconds: nowMs - updatedAt);
    if (age <= Duration.zero) return;
    final f = decayFactor(age, halfLife);
    successes *= f;
    failures *= f;
    drops *= f;
    connectedHours *= f;
    updatedAt = nowMs;
  }

  static double ewma(double? prev, double sample, double alpha) =>
      prev == null ? sample : alpha * sample + (1 - alpha) * prev;

  bool breakerOpen(int nowMs) =>
      breakerOpenUntil != null && nowMs < breakerOpenUntil!;

  Map<String, dynamic> toJson() => {
        's': _r(successes),
        'f': _r(failures),
        'd': _r(drops),
        'h': _r(connectedHours),
        if (connectMs != null) 'cm': _r(connectMs!),
        if (connectDevMs != null) 'cd': _r(connectDevMs!),
        if (firstByteMs != null) 'fb': _r(firstByteMs!),
        if (pingMs != null) 'p': _r(pingMs!),
        if (downKbps != null) 'dk': _r(downKbps!),
        if (upKbps != null) 'uk': _r(upKbps!),
        if (sessionMin != null) 'sm': _r(sessionMin!),
        if (recoveryMs != null) 'rm': _r(recoveryMs!),
        if (cpuMsPerMin != null) 'cpu': _r(cpuMsPerMin!),
        'cf': consecutiveFailures,
        'bl': breakerLevel,
        if (breakerOpenUntil != null) 'bo': breakerOpenUntil,
        if (lastSuccessAt != null) 'ls': lastSuccessAt,
        if (lastAttemptAt != null) 'la': lastAttemptAt,
        'u': updatedAt,
        'n': samples,
      };

  /// Defensive parse: every field is range-checked; a corrupt field is
  /// dropped (null/0), never trusted. Returns null when nothing usable.
  static ProtocolStats? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final m = raw.cast<String, dynamic>();
    double? d(String k, {double max = 1e9}) {
      final v = m[k];
      if (v is! num) return null;
      final x = v.toDouble();
      if (x.isNaN || x.isInfinite || x < 0 || x > max) return null;
      return x;
    }

    int? i(String k) {
      final v = m[k];
      if (v is! int || v < 0) return null;
      return v;
    }

    final s = ProtocolStats()
      ..successes = d('s', max: 1e6) ?? 0
      ..failures = d('f', max: 1e6) ?? 0
      ..drops = d('d', max: 1e6) ?? 0
      ..connectedHours = d('h', max: 1e6) ?? 0
      ..connectMs = d('cm', max: 600000)
      ..connectDevMs = d('cd', max: 600000)
      ..firstByteMs = d('fb', max: 120000)
      ..pingMs = d('p', max: 120000)
      ..downKbps = d('dk', max: 1e7)
      ..upKbps = d('uk', max: 1e7)
      ..sessionMin = d('sm', max: 1e6)
      ..recoveryMs = d('rm', max: 3600000)
      ..cpuMsPerMin = d('cpu', max: 60000)
      ..consecutiveFailures = math.min(i('cf') ?? 0, 1000)
      ..breakerLevel = math.min(i('bl') ?? 0, 16)
      ..breakerOpenUntil = i('bo')
      ..lastSuccessAt = i('ls')
      ..lastAttemptAt = i('la')
      ..updatedAt = i('u') ?? 0
      ..samples = i('n') ?? 0;
    if (s.samples == 0 && s.evidence == 0 && s.connectedHours == 0) {
      return null;
    }
    return s;
  }

  static double _r(double x) => (x * 100).roundToDouble() / 100;
}

/// Per-network inferences learned from real outcomes.
class ContextStats {
  ContextStats();

  final Map<String, ProtocolStats> protocols = {};

  /// Decayed success/failure tallies per wire class — the UDP/TCP
  /// restriction detector reads these.
  double udpOk = 0, udpFail = 0, tcpOk = 0, tcpFail = 0;
  int lastSeenAt = 0;
  int updatedAt = 0;

  void decayTo(int nowMs, Duration halfLife) {
    if (updatedAt != 0 && nowMs > updatedAt) {
      final f = decayFactor(Duration(milliseconds: nowMs - updatedAt), halfLife);
      udpOk *= f;
      udpFail *= f;
      tcpOk *= f;
      tcpFail *= f;
    }
    updatedAt = nowMs;
  }

  /// True when the evidence says UDP is blocked/throttled HERE while TCP
  /// works: ≥3 decayed UDP failures, no UDP success worth the name, and
  /// at least one TCP success.
  bool get udpRestricted => udpFail >= 3 && udpOk < 0.5 && tcpOk >= 1;

  /// The mirror case (rare: networks that only pass QUIC/UDP well).
  bool get tcpRestricted => tcpFail >= 3 && tcpOk < 0.5 && udpOk >= 1;

  Map<String, dynamic> toJson() => {
        'p': {for (final e in protocols.entries) e.key: e.value.toJson()},
        'uo': ProtocolStats._r(udpOk),
        'uf': ProtocolStats._r(udpFail),
        'to': ProtocolStats._r(tcpOk),
        'tf': ProtocolStats._r(tcpFail),
        'seen': lastSeenAt,
        'u': updatedAt,
      };

  static ContextStats? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final m = raw.cast<String, dynamic>();
    final c = ContextStats();
    final p = m['p'];
    if (p is Map) {
      for (final e in p.entries) {
        final k = e.key;
        if (k is! String || k.isEmpty || k.length > 32) continue;
        final s = ProtocolStats.fromJson(e.value);
        if (s != null) c.protocols[k] = s;
      }
    }
    double n(String k) {
      final v = m[k];
      if (v is! num) return 0;
      final x = v.toDouble();
      return (x.isNaN || x < 0 || x > 1e6) ? 0 : x;
    }

    c
      ..udpOk = n('uo')
      ..udpFail = n('uf')
      ..tcpOk = n('to')
      ..tcpFail = n('tf')
      ..lastSeenAt = m['seen'] is int ? m['seen'] as int : 0
      ..updatedAt = m['u'] is int ? m['u'] as int : 0;
    return c;
  }
}
