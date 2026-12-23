/// IAPE — IntelligentProtocolEngine: scoring, selection, learning and the
/// failover policy. Pure Dart; the platform adapter only feeds it real
/// measurements and executes its plans (docs/iape.md).
///
/// Shape of a decision:
///  1. Look up the stats of every candidate in the CURRENT network,
///     blended with the coarse class bucket (wifi/cellular × IP family)
///     and the global bucket when the network itself has little evidence
///     (hierarchical back-off — a new café Wi-Fi borrows what Wi-Fi in
///     general taught us, never starts from zero).
///  2. Score each candidate with a multi-criteria utility (success
///     probability, stability, connect speed, latency, throughput,
///     energy) whose weights follow the user's policy, plus a small
///     UCB exploration bonus for little-known candidates (multi-armed
///     bandit: unknown ≠ bad).
///  3. Circuit breaker: a candidate failing repeatedly here is moved to
///     the back for an exponentially growing cool-down (half-open after).
///  4. UDP/TCP restriction inferred from real outcomes demotes the
///     affected wire class for candidates with no own evidence here.
///  5. Each plan entry carries an ADAPTIVE timeout from its own connect
///     time history (mean + 4·MAD + margin, clamped) — a fast protocol
///     that suddenly stalls is abandoned in seconds, a slow-but-reliable
///     one (Lantern) keeps the time it really needs.
library;

import 'dart:math' as math;

import 'iape_model.dart';
import 'iape_store.dart';

/// The user-facing selection policy (settings › Auto). Balanced default.
enum AutoPolicy { balanced, fastest, stable, battery }

/// Why the engine picked what it picked — rendered by the UI as a
/// sentence. Never a fabricated claim: each code maps to the evidence
/// that produced it.
enum IapeReason {
  /// No history anywhere yet: the default exploration ladder.
  coldStart,

  /// Best measured history on THIS network.
  bestHere,

  /// Little evidence here; the pick leans on this connection type's
  /// history (Wi-Fi/mobile) elsewhere.
  bestSimilar,

  /// Chosen after the previous protocol failed/dropped (failover).
  failover,

  /// UDP looks restricted here — a TCP-carried candidate was preferred.
  udpRestricted,

  /// Same, mirrored.
  tcpRestricted,

  /// A little-known candidate tried on purpose (exploration).
  exploring,
}

/// Shadow Mode v2 (docs/shadow-mode.md §14.6) — WEAK external evidence for
/// ONE plan. IAPE does not depend on Shadow: any source implementing this
/// may be passed. An observation is a success share [p] worth [weight]
/// pseudo-attempts; it is folded into the success posterior next to the
/// prior (strength 2) and the real attempts (weight 1 each), capped at
/// [maxWeight] — real experience always dominates. Never persisted.
abstract interface class IapeExternalEvidence {
  /// The network the evidence was measured on (IAPE's context key).
  String get networkKey;

  /// The observation for [c], or null.
  ({double p, double weight})? observe(IapeCandidate c);

  /// A fresh verdict that the NETWORK (not a protocol) failed: switching
  /// protocols cannot help, so a degraded session retries the same one.
  bool get networkWide;
}

class IapeWeights {
  const IapeWeights({
    required this.success,
    required this.stability,
    required this.connect,
    required this.latency,
    required this.throughput,
    required this.energy,
    required this.explore,
  });

  final double success, stability, connect, latency, throughput, energy;

  /// UCB exploration strength.
  final double explore;

  static IapeWeights of(AutoPolicy p) => switch (p) {
        AutoPolicy.balanced => const IapeWeights(
            success: .32, stability: .22, connect: .14, latency: .12,
            throughput: .12, energy: .08, explore: .06),
        AutoPolicy.fastest => const IapeWeights(
            success: .24, stability: .10, connect: .26, latency: .22,
            throughput: .14, energy: .04, explore: .07),
        AutoPolicy.stable => const IapeWeights(
            success: .38, stability: .36, connect: .08, latency: .07,
            throughput: .06, energy: .05, explore: .04),
        AutoPolicy.battery => const IapeWeights(
            success: .30, stability: .20, connect: .10, latency: .05,
            throughput: .05, energy: .30, explore: .03),
      };
}

/// One scored candidate (also the info card's per-protocol row).
class IapeScore {
  IapeScore({
    required this.candidate,
    required this.utility,
    required this.successP,
    required this.confidence,
    required this.breakerOpen,
    required this.demotedByWire,
    required this.localEvidence,
  });

  final IapeCandidate candidate;
  final double utility;
  final double successP;

  /// 0..1 — how much the engine trusts this row's numbers.
  final double confidence;
  final bool breakerOpen;
  final bool demotedByWire;

  /// Decayed attempts recorded on THIS network.
  final double localEvidence;
}

class IapePlanEntry {
  const IapePlanEntry(this.candidate, this.timeout, this.score);
  final IapeCandidate candidate;
  final Duration timeout;
  final IapeScore score;
}

class IapePlan {
  const IapePlan(this.entries, this.reason, this.context, this.decisionTime,
      {this.budget = const Duration(seconds: 240)});
  final List<IapePlanEntry> entries;

  /// Overall connection budget for the whole walk: an attempt's window is
  /// clamped to what is left, and the walk stops when less than the next
  /// candidate's floor remains.
  final Duration budget;
  final IapeReason reason;
  final NetworkContext context;

  /// Pure CPU time the decision took (NOT the tunnel's connect time).
  final Duration decisionTime;
}

/// The failover policy's verdict when a live session degrades.
enum FailoverAction {
  /// Transient — keep the session; the probe recovered in the grace.
  hold,

  /// Reconnect the SAME candidate (one retry, it is still the best).
  retrySame,

  /// Switch to the next-best candidate.
  switchNext,

  /// Too many switches lately (flapping guard): stop and fail honestly.
  giveUp,
}

class IapeTuning {
  const IapeTuning({
    this.halfLife = const Duration(days: 3),
    this.breakerThreshold = 3,
    this.breakerBase = const Duration(minutes: 5),
    this.breakerMax = const Duration(hours: 6),
    this.minStable = const Duration(seconds: 90),
    this.switchWindow = const Duration(minutes: 10),
    this.maxSwitchesInWindow = 3,
    this.hysteresis = 0.12,
    this.overallBudget = const Duration(seconds: 240),
    this.slowFloor = const Duration(seconds: 30),
    this.goodSuccessP = 0.7,
  });

  /// Whole-walk budget (IapePlan.budget).
  final Duration overallBudget;

  /// A candidate whose family floor is at least this (Lantern's 30–120 s
  /// cold start) is "slow": it is deferred behind faster candidates that
  /// have good history here.
  final Duration slowFloor;

  /// "Good history": local evidence ≥ 2 (one success is not proof) and P(success) ≥ this.
  final double goodSuccessP;

  final Duration halfLife;
  final int breakerThreshold;
  final Duration breakerBase, breakerMax;

  /// A session must have been up this long before a failure counts as a
  /// "stable session lost" (retry same) rather than "never held"
  /// (switch).
  final Duration minStable;
  final Duration switchWindow;
  final int maxSwitchesInWindow;

  /// The utility margin an alternative needs over the current candidate
  /// before a degradation moves away from it (anti-flapping).
  final double hysteresis;
}

/// Timeout budget per candidate family.
class IapeTimeouts {
  const IapeTimeouts({
    this.floor = const Duration(seconds: 10),
    this.ceiling = const Duration(seconds: 25),
    this.unknown = const Duration(seconds: 25),
  });
  final Duration floor, ceiling, unknown;
}

typedef IapeClock = DateTime Function();

class IntelligentProtocolEngine {
  IntelligentProtocolEngine({
    required this.store,
    required this.candidates,
    this.tuning = const IapeTuning(),
    Map<String, IapeTimeouts>? timeouts,
    IapeClock? clock,
  })  : _timeouts = timeouts ?? const {},
        _now = clock ?? DateTime.now;

  final IapeStore store;

  /// The exploration order (the cold-start ladder) — also the tie-break.
  List<IapeCandidate> candidates;
  final IapeTuning tuning;
  final Map<String, IapeTimeouts> _timeouts;
  final IapeClock _now;

  AutoPolicy policy = AutoPolicy.balanced;

  final List<int> _recentSwitches = [];

  /// docs §16 — `AETHONE_AHRE_HARDENING` (default on); off = v3 exactly.
  static const bool _hardening =
      bool.fromEnvironment('AETHONE_AHRE_HARDENING', defaultValue: true);

  int get _nowMs => _now().millisecondsSinceEpoch;

  IapeCandidate? candidateByKey(String key) {
    for (final c in candidates) {
      if (c.key == key) return c;
    }
    return null;
  }

  // ---------------------------------------------------------------- scoring

  ProtocolStats? _stats(String ctxKey, String cand) {
    final c = store.contexts[ctxKey];
    if (c == null) return null;
    final s = c.protocols[cand];
    s?.decayTo(_nowMs, tuning.halfLife);
    return s;
  }

  /// Blends the network's own stats with its class and global buckets by
  /// evidence (a weight w = n/(n+3) for the more specific level).
  _View _view(NetworkContext ctx, IapeCandidate cand) {
    final local = _stats(ctx.key, cand.key);
    final cls = ctx.key == ctx.classKey ? null : _stats(ctx.classKey, cand.key);
    final glob = _stats(IapeStore.globalKey, cand.key);
    return _View(local, cls, glob);
  }

  /// Cap on the pseudo-attempts one external observation may add.
  static const double maxExternalWeight = 0.5;

  IapeScore score(NetworkContext ctx, IapeCandidate cand,
      {double totalN = 0, IapeExternalEvidence? external}) {
    final v = _view(ctx, cand);
    final w = IapeWeights.of(policy);
    final nowMs = _nowMs;

    // Success probability: Beta posterior, prior from the broader levels.
    final priorP = v.broaderSuccessP() ?? 0.6;
    const priorStrength = 2.0;
    final ls = v.local?.successes ?? 0, lf = v.local?.failures ?? 0;
    // Shadow v2: a weak observation of THIS network only.
    final ext = external != null && external.networkKey == ctx.key
        ? external.observe(cand)
        : null;
    final xw = ext == null
        ? 0.0
        : ext.weight.clamp(0.0, maxExternalWeight).toDouble();
    final xp = ext == null ? 0.0 : ext.p.clamp(0.0, 1.0).toDouble();
    final successP = (ls + priorStrength * priorP + xw * xp) /
        (ls + lf + priorStrength + xw);

    double? pick(double? Function(ProtocolStats s) f) => v.blend(f);

    // Stability: drops per connected hour → 0..1 (neutral 0.6 unknown).
    final hours = v.sum((s) => s.connectedHours);
    final drops = v.sum((s) => s.drops);
    final stability = hours < 0.05 ? 0.6 : 1 / (1 + drops / math.max(hours, 0.1));

    final connectMs = pick((s) => s.connectMs);
    final connect = connectMs == null
        ? 0.5
        : (1 - ((connectMs - 2000) / 58000)).clamp(0.0, 1.0);
    final ping = pick((s) => s.pingMs);
    final latency = ping == null ? 0.5 : 1 / (1 + ping / 250);
    final down = pick((s) => s.downKbps);
    final up = pick((s) => s.upKbps);
    double tp(double kbps) =>
        (math.log(1 + kbps) / math.log(1 + 50000)).clamp(0.0, 1.0);
    final throughput = down == null
        ? 0.5
        : (up == null ? tp(down) : 0.75 * tp(down) + 0.25 * tp(up));
    final cpu = pick((s) => s.cpuMsPerMin);
    final energyCost = cpu == null ? cand.energyPrior : cpu / (cpu + 1500);
    final energy = 1 - energyCost;

    var utility = w.success * successP +
        w.stability * stability +
        w.connect * connect +
        w.latency * latency +
        w.throughput * throughput +
        w.energy * energy;
    // A candidate that rarely connects is worth little whatever its speed.
    utility *= math.sqrt(successP);

    // Exploration bonus (UCB1-shaped) on the LOCAL evidence.
    final n = ls + lf;
    utility += w.explore * math.sqrt(math.log(totalN + 2) / (n + 1));

    // UDP/TCP restriction inferred here demotes the affected class for a
    // candidate that has no success of its own on this network.
    final ctxStats = store.contexts[ctx.key];
    var demoted = false;
    if (ctxStats != null && ls < 0.5) {
      if ((cand.wire == WireClass.udp && ctxStats.udpRestricted) ||
          (cand.wire == WireClass.tcp && ctxStats.tcpRestricted)) {
        utility *= 0.35;
        demoted = true;
      }
    }

    final breaker = v.local?.breakerOpen(nowMs) ?? false;
    final confidence = (n / (n + 4)).clamp(0.0, 1.0) * 0.7 +
        ((v.sum((s) => s.evidence)) / (v.sum((s) => s.evidence) + 8)) * 0.3;

    return IapeScore(
      candidate: cand,
      utility: utility,
      successP: successP,
      confidence: confidence,
      breakerOpen: breaker,
      demotedByWire: demoted,
      localEvidence: n,
    );
  }

  /// The ordered plan for a connect on [ctx]. [demote] puts one
  /// candidate (the one that just failed/dropped) right behind the best
  /// alternative.
  /// [external] (Shadow v2): weak evidence for this plan only. It never
  /// changes the COLD-START ladder (no history anywhere): with every other
  /// candidate neutral, any nudge would reorder the whole ladder by its
  /// energy priors instead of by evidence.
  IapePlan plan(NetworkContext ctx,
      {List<IapeCandidate>? only,
      String? demote,
      IapeExternalEvidence? external}) {
    final sw = Stopwatch()..start();
    final pool = only ?? candidates;
    final ctxStats = store.contexts[ctx.key];
    final totalN = ctxStats == null
        ? 0.0
        : ctxStats.protocols.values.fold<double>(0, (a, s) => a + s.evidence);
    final scored = [
      for (final c in pool)
        score(ctx, c, totalN: totalN, external: external),
    ];
    final anyHistory = scored.any((s) =>
        _view(ctx, s.candidate).sum((x) => x.evidence) > 0);

    int order(IapeCandidate c) => candidates.indexOf(c);
    scored.sort((a, b) {
      // Open breakers always go last (but stay in the plan: if every
      // candidate is cooling down, the least-bad one still gets tried).
      if (a.breakerOpen != b.breakerOpen) return a.breakerOpen ? 1 : -1;
      if (!anyHistory) return order(a.candidate) - order(b.candidate);
      final d = b.utility - a.utility;
      if (d.abs() > 1e-9) return d > 0 ? 1 : -1;
      return order(a.candidate) - order(b.candidate);
    });

    if (demote != null) {
      // Failover: the candidate that just failed goes right behind the
      // best alternative (the retry-same vs switch decision — with its
      // hysteresis — was already taken by [onDegraded]).
      final i = scored.indexWhere((s) => s.candidate.key == demote);
      if (i >= 0 && scored.length > 1) {
        final cur = scored.removeAt(i);
        scored.insert(1, cur);
      }
    }

    final top = scored.first;
    IapeReason reason;
    if (demote != null) {
      reason = IapeReason.failover;
    } else if (!anyHistory) {
      reason = IapeReason.coldStart;
    } else if (top.localEvidence < 0.2 &&
        scored.skip(1).any((s) => s.demotedByWire)) {
      reason = (ctxStats?.udpRestricted ?? false)
          ? IapeReason.udpRestricted
          : IapeReason.tcpRestricted;
    } else if (top.localEvidence >= 0.2) {
      reason = IapeReason.bestHere;
    } else if (_view(ctx, top.candidate).sum((x) => x.evidence) > 0) {
      reason = IapeReason.bestSimilar;
    } else {
      reason = IapeReason.exploring;
    }

    final entries = _scheduleSlow(ctx, [
      for (final s in scored)
        IapePlanEntry(s.candidate, timeoutFor(ctx, s.candidate), s),
    ]);
    sw.stop();
    return IapePlan(entries, reason, ctx, sw.elapsed,
        budget: tuning.overallBudget);
  }

  bool _isSlow(IapeCandidate c) =>
      (_timeouts[c.key] ?? const IapeTimeouts()).floor >= tuning.slowFloor;

  bool _viable(IapeScore s) => !s.breakerOpen && !s.demotedByWire;

  bool _good(IapeScore s) =>
      _viable(s) && s.localEvidence >= 2 && s.successP >= tuning.goodSuccessP;

  /// Lantern scheduling (phase 2): a slow candidate keeps its history rank
  /// unless a FASTER candidate with good local history sits behind it —
  /// then it moves behind every such candidate. When it is the only
  /// viable candidate left it gets its family ceiling (the full cold
  /// start), not its learned window.
  List<IapePlanEntry> _scheduleSlow(
      NetworkContext ctx, List<IapePlanEntry> entries) {
    final out = [...entries];
    for (final slow in entries.where((e) => _isSlow(e.candidate))) {
      final i = out.indexOf(slow);
      var lastGood = -1;
      for (var j = i + 1; j < out.length; j++) {
        if (!_isSlow(out[j].candidate) && _good(out[j].score)) lastGood = j;
      }
      if (lastGood > i) {
        out
          ..removeAt(i)
          ..insert(lastGood, slow);
      }
    }
    final viable = out.where((e) => _viable(e.score)).toList();
    if (viable.length == 1 && _isSlow(viable.single.candidate)) {
      final e = viable.single;
      final t = _timeouts[e.candidate.key] ?? const IapeTimeouts();
      out[out.indexOf(e)] = IapePlanEntry(e.candidate, t.ceiling, e.score);
    }
    return out;
  }

  /// Adaptive per-candidate window: mean + 4·MAD + 3 s of its OWN connect
  /// history (here, else similar networks), clamped to its family budget.
  Duration timeoutFor(NetworkContext ctx, IapeCandidate cand) {
    final t = _timeouts[cand.key] ?? const IapeTimeouts();
    final v = _view(ctx, cand);
    final mean = v.blend((s) => s.connectMs);
    final dev = v.blend((s) => s.connectDevMs);
    if (mean == null || v.sum((s) => s.successes) < 1.5) return t.unknown;
    final ms = mean + 4 * (dev ?? mean * 0.3) + 3000;
    final clamped = ms.clamp(
      t.floor.inMilliseconds.toDouble(),
      t.ceiling.inMilliseconds.toDouble(),
    );
    return Duration(milliseconds: clamped.round());
  }

  // --------------------------------------------------------------- learning

  void _each(NetworkContext ctx, void Function(ContextStats c, bool local) f) {
    final keys = <String>{ctx.key, ctx.classKey, IapeStore.globalKey};
    for (final k in keys) {
      final c = store.bucket(k)..decayTo(_nowMs, tuning.halfLife);
      if (k == ctx.key) c.lastSeenAt = _nowMs;
      f(c, k == ctx.key);
    }
  }

  ProtocolStats _ps(ContextStats c, String key) =>
      (c.protocols[key] ??= ProtocolStats())..decayTo(_nowMs, tuning.halfLife);

  /// One connect attempt's outcome (manual or Auto, every candidate).
  /// [connectMs] = walk start → end-to-end probe passed; [probeMs] = the
  /// probe's own round trip.
  void recordAttempt(
    NetworkContext ctx,
    IapeCandidate cand, {
    required bool ok,
    int? connectMs,
    int? probeMs,
    bool userCancelled = false,
  }) {
    if (userCancelled) return; // a cancel says nothing about the protocol
    final now = _nowMs;
    _each(ctx, (c, local) {
      final s = _ps(c, cand.key)
        ..samples += 1
        ..lastAttemptAt = now;
      if (ok) {
        s.successes += 1;
        s.consecutiveFailures = 0;
        s.breakerLevel = 0;
        s.breakerOpenUntil = null;
        s.lastSuccessAt = now;
        if (connectMs != null && connectMs > 0) {
          final prev = s.connectMs;
          s.connectMs = ProtocolStats.ewma(prev, connectMs.toDouble(), 0.3);
          if (prev != null) {
            s.connectDevMs = ProtocolStats.ewma(
                s.connectDevMs, (connectMs - prev).abs().toDouble(), 0.3);
          }
        }
        if (probeMs != null && probeMs > 0) {
          s.firstByteMs = ProtocolStats.ewma(s.firstByteMs, probeMs.toDouble(), 0.3);
          s.pingMs = ProtocolStats.ewma(s.pingMs, probeMs.toDouble(), 0.2);
        }
        if (cand.wire == WireClass.udp) {
          c.udpOk += 1;
        } else {
          c.tcpOk += 1;
        }
      } else {
        s.failures += 1;
        s.consecutiveFailures += 1;
        if (local && s.consecutiveFailures >= tuning.breakerThreshold) {
          s.breakerLevel = math.min(s.breakerLevel + 1, 10);
          final ms = math.min(
            tuning.breakerBase.inMilliseconds * math.pow(2, s.breakerLevel - 1),
            tuning.breakerMax.inMilliseconds.toDouble(),
          );
          s.breakerOpenUntil = now + ms.round();
        }
        if (cand.wire == WireClass.udp) {
          c.udpFail += 1;
        } else {
          c.tcpFail += 1;
        }
      }
    });
    store
      ..lastLearnedAt = now
      ..dirty = true;
  }

  /// A finished session's real measurements (all optional — only what
  /// was actually observed is passed).
  ///
  /// Phase 1.2 × IAPE finalization (decision 3) — [endedByRevoke]: a
  /// session that ended because Android took the VPN away (another VPN,
  /// Settings › Disconnect, consent gone) is NOT a learning sample at all:
  /// none of its length, drops, ping, throughput, CPU or recovery time
  /// reaches the store (ranking, success-p, breaker, scorecard and every
  /// adaptive weight read only the store). Its measurements belong to the
  /// diagnostics ([IapeDiagnostics.revokedSession]). The adapter never
  /// passes such a session here; this guard keeps the boundary in the
  /// engine itself too.
  void recordSession(
    NetworkContext ctx,
    IapeCandidate cand, {
    required Duration connected,
    int drops = 0,
    double? avgPingMs,
    double? peakDownKbps,
    double? peakUpKbps,
    double? cpuMsPerMin,
    int? recoveryMs,
    bool endedByRevoke = false,
  }) {
    if (endedByRevoke) return; // decision 3: diagnostics only, no learning
    if (connected < const Duration(seconds: 5) && drops == 0) return;
    final now = _nowMs;
    _each(ctx, (c, _) {
      final s = _ps(c, cand.key);
      s.connectedHours += connected.inMilliseconds / 3600000;
      s.drops += drops;
      s.sessionMin = ProtocolStats.ewma(
          s.sessionMin, connected.inMilliseconds / 60000, 0.3);
      if (avgPingMs != null && avgPingMs > 0) {
        s.pingMs = ProtocolStats.ewma(s.pingMs, avgPingMs, 0.3);
      }
      // Throughput only from sessions that actually moved data.
      if (peakDownKbps != null && peakDownKbps >= 8) {
        s.downKbps = ProtocolStats.ewma(s.downKbps, peakDownKbps, 0.3);
      }
      if (peakUpKbps != null && peakUpKbps >= 8) {
        s.upKbps = ProtocolStats.ewma(s.upKbps, peakUpKbps, 0.3);
      }
      if (cpuMsPerMin != null && connected >= const Duration(minutes: 2)) {
        s.cpuMsPerMin = ProtocolStats.ewma(s.cpuMsPerMin, cpuMsPerMin, 0.3);
      }
      if (recoveryMs != null && recoveryMs > 0) {
        s.recoveryMs = ProtocolStats.ewma(s.recoveryMs, recoveryMs.toDouble(), 0.3);
      }
    });
    store
      ..lastLearnedAt = now
      ..dirty = true;
  }

  /// Book-keeping of an Auto decision for the info card.
  void recordAutoOutcome(IapeCandidate? winner, IapeReason reason,
      {required bool firstTry}) {
    store.autoDecisions += 1;
    if (winner != null) {
      store.autoSuccesses += 1;
      if (firstTry) store.autoFirstTryWins += 1;
      store.lastAutoPick = winner.key;
    }
    store.lastAutoReason = reason.name;
    store.dirty = true;
  }

  // --------------------------------------------------------------- failover

  /// The policy when a live Auto session degrades past the transient
  /// grace. [uptime] = how long it had been connected.
  ///
  /// [external] (Shadow v2): a fresh NETWORK-WIDE verdict on this network
  /// turns a would-be switch into a retry of the same candidate — another
  /// protocol cannot fix the network, and a needless switch costs the user
  /// their working choice. It never ADDS an action: the switch budget and
  /// give-up rule apply first, and the walk still falls through to the
  /// other candidates if the retry fails.
  FailoverAction onDegraded(NetworkContext ctx, IapeCandidate current,
      {required Duration uptime, IapeExternalEvidence? external}) {
    final now = _nowMs;
    // docs §16 (B11): a wall clock set back left every stamp «in the
    // future», so the budget stayed spent for the size of the jump (hours).
    // A stamp more than 2 s ahead is clamped to now: the budget is still
    // spent right after the jump (never loosened) and frees one window
    // later. Same kill switch as the AHRE hardening.
    if (_hardening) {
      for (var i = 0; i < _recentSwitches.length; i++) {
        if (_recentSwitches[i] - now > 2000) _recentSwitches[i] = now;
      }
    }
    _recentSwitches.removeWhere(
        (t) => now - t > tuning.switchWindow.inMilliseconds);
    if (_recentSwitches.length >= tuning.maxSwitchesInWindow) {
      return FailoverAction.giveUp;
    }
    _recentSwitches.add(now);
    if (external != null &&
        external.networkKey == ctx.key &&
        external.networkWide) {
      return FailoverAction.retrySame;
    }
    // A session that held a while and is still the clear best gets one
    // reconnect on the same candidate before anything moves.
    if (uptime >= tuning.minStable) {
      final p = plan(ctx);
      final cur = p.entries.indexWhere((e) => e.candidate.key == current.key);
      if (cur == 0 ||
          (cur > 0 &&
              p.entries[cur].score.utility + tuning.hysteresis >=
                  p.entries.first.score.utility)) {
        return FailoverAction.retrySame;
      }
    }
    return FailoverAction.switchNext;
  }

  // ------------------------------------------------------------ diagnostics

  /// The best candidate with real local evidence on [ctx] (info card).
  IapeScore? bestHere(NetworkContext ctx) {
    final p = plan(ctx);
    for (final e in p.entries) {
      if (e.score.localEvidence >= 0.2 && !e.score.breakerOpen) return e.score;
    }
    return null;
  }

  /// How many candidates have trustworthy history anywhere.
  int candidatesWithHistory() {
    final g = store.contexts[IapeStore.globalKey];
    if (g == null) return 0;
    return candidates
        .where((c) => (g.protocols[c.key]?.successes ?? 0) >= 1)
        .length;
  }
}

class _View {
  _View(this.local, this.cls, this.glob);
  final ProtocolStats? local, cls, glob;

  /// The value at the most specific level that has any evidence.
  double sum(double Function(ProtocolStats s) f) {
    for (final s in [local, cls, glob]) {
      if (s != null && (s.evidence > 0 || s.connectedHours > 0)) return f(s);
    }
    return 0;
  }

  /// Most-specific-first blend of an EWMA: local weight n/(n+3).
  double? blend(double? Function(ProtocolStats s) f) {
    final l = local == null ? null : f(local!);
    final b = _broader(f);
    if (l == null) return b;
    if (b == null) return l;
    final n = local!.evidence;
    final w = n / (n + 3);
    return w * l + (1 - w) * b;
  }

  double? _broader(double? Function(ProtocolStats s) f) {
    final c = cls == null ? null : f(cls!);
    final g = glob == null ? null : f(glob!);
    if (c == null) return g;
    if (g == null) return c;
    final n = cls!.evidence;
    final w = n / (n + 3);
    return w * c + (1 - w) * g;
  }

  double? broaderSuccessP() {
    ProtocolStats? s = cls != null && cls!.evidence >= 1 ? cls : glob;
    if (s == null || s.evidence < 0.5) return null;
    return (s.successes + 1) / (s.evidence + 2);
  }
}
