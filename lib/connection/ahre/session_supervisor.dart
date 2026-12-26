/// AHRE — Session Supervisor (M5): the post-connect state machine.
///
/// A PURE decision function: events in, [SupervisorAction]s out. It owns
/// no timer, socket or tunnel. The adapter executes the actions with the
/// machinery that already exists — the native Protection Hold / Kill
/// Switch for fail-closed (the ONLY authority for FAILED_CLOSED), the
/// single-flight recovery, the Network Sensor for network events, and
/// [ConnectionOrchestrator]/`_connectInner` for any new attempt.
///
/// Rules:
///  * Health needs [SupervisorTuning.failStrikes] consecutive failures
///    before the session is considered degraded, then a GRACE period in
///    which one healthy tick restores it (hysteresis) — no recovery for a
///    single lost probe.
///  * Every recovery first asks for the protection hold: traffic stays
///    inside the tunnel / blocked, never on the physical path.
///  * Recovery retries the SAME route first (bounded, backed off); only
///    then fails over, and only to a route the Policy Gate admitted for
///    this session (never under Fixed scope).
///  * Anti-oscillation: at most [SupervisorTuning.maxSwitches] route
///    changes per window, a minimum dwell on a route before it may be
///    left, and a route just left is not returned to inside its cooldown.
///  * Network lost: no attempts at all (they would only fail); the hold
///    stays; recovery resumes on the sensor's «usable again».
///  * Revoked / user stop: terminal, no retries, nothing scheduled.
///  * Idle and Stopped want no timers ([wantsTimers] false).
///  * Failover intelligence ([intel], docs §15, kill switch
///    [FailoverIntelFlags.enabled]): the failover target is ranked by
///    [FailoverRanker] — shared-dependency attribution, a short quarantine
///    of routes whose real dial failed, bounded use of fresh Shadow
///    evidence of THIS network (never after a network change in the
///    session), no protocol switch on a network-wide verdict (bounded extra
///    same-route retries instead). Same-route retries are kept for every
///    route (the simulator showed that skipping them loses recovery in an
///    outage the OS cannot see, docs §15.5). Every failover writes an
///    auditable [FailoverDecision].
library;

import 'failover_intel.dart';
import 'route_model.dart';

enum SupervisorState {
  idle,
  connected,
  degraded,
  recovering,
  waitingNetwork,
  failedClosed,
  stopped,
}

enum SupervisorEventKind {
  connected,
  healthOk,
  healthFail,
  coreDied,
  tunDown,
  graceExpired,
  networkLost,
  networkUsable,
  networkSwitched,
  recoveryOk,
  recoveryFailed,
  revoked,
  userStop,
}

class SupervisorEvent {
  const SupervisorEvent(this.kind, this.atMs,
      {this.route, this.inconclusive = false});
  final SupervisorEventKind kind;
  final bool inconclusive;
  final int atMs;

  /// For [SupervisorEventKind.connected] / [recoveryOk]: the live route.
  final RouteCandidate? route;
}

enum SupervisorActionKind {
  none,

  /// Schedule a single [graceExpired] event after [delay].
  startGrace,
  cancelGrace,

  /// Ask the native Protection Hold to keep the device fail-closed.
  holdFailClosed,

  /// Re-dial the same route after [delay] (single-flight in the adapter).
  retrySame,

  /// Dial [route] (already admitted by the gate) after [delay].
  failover,

  /// Give up: stay fail-closed under the hold; surface to the user.
  giveUp,

  /// Release everything (user stop / revoke). No timers remain.
  release,
}

class SupervisorAction {
  const SupervisorAction(this.kind, {this.delay = Duration.zero, this.route});
  final SupervisorActionKind kind;
  final Duration delay;
  final RouteCandidate? route;

  @override
  String toString() =>
      '${kind.name}${route == null ? '' : '(${route!.key})'}'
      '${delay == Duration.zero ? '' : '+${delay.inMilliseconds}ms'}';
}

class SupervisorTuning {
  const SupervisorTuning({
    this.failStrikes = 2,
    this.grace = const Duration(seconds: 10),
    this.retryBackoff = const [Duration(seconds: 2), Duration(seconds: 5)],
    this.maxSwitches = 2,
    this.switchWindow = const Duration(minutes: 10),
    this.minDwell = const Duration(seconds: 60),
    this.returnCooldown = const Duration(minutes: 5),
  });

  final int failStrikes;
  final Duration grace;

  /// Same-route retries, in order; its length is the retry budget.
  final List<Duration> retryBackoff;
  final int maxSwitches;
  final Duration switchWindow;
  final Duration minDwell;
  final Duration returnCooldown;
}

class SessionSupervisor {
  SessionSupervisor({
    this.tuning = const SupervisorTuning(),
    List<RouteCandidate> failoverRoutes = const [],
    this.intel = false,
    this.hardening = true,
    this.failoverTuning = const FailoverTuning(),
    this.evidence,
    this.pinnedKey,
  }) : _failover = List.of(failoverRoutes);

  final SupervisorTuning tuning;

  /// Failover intelligence on (the adapter passes
  /// [FailoverIntelFlags.enabled]); off = the v2 rule exactly.
  final bool intel;

  /// docs §16 hardening (kill switch [FailoverIntelFlags.hardening]); only
  /// meaningful with [intel] on. Off = the v3 supervisor exactly.
  final bool hardening;
  bool get _h => intel && hardening;
  final FailoverTuning failoverTuning;

  /// Fresh evidence for the session's network, read at decision time. The
  /// supervisor stops asking after a network change in the session.
  final FailoverEvidenceSource? Function()? evidence;

  /// The user's own pick (the anchor) — never demoted on Shadow evidence.
  final String? pinnedKey;

  /// Bounded audit trail of failover decisions (newest last, ≤ 16).
  final List<FailoverDecision> decisions = [];
  static const int maxDecisions = 16;

  final Map<String, int> _realFailureAt = {};
  /// Real failures (route, time) for correlation — only those inside
  /// [FailoverTuning.correlationWindow] count: two routes on one WARP leg
  /// that failed hours apart are not a shared-dependency outage.
  final List<({RouteCandidate route, int at})> _failedInSession = [];
  bool _evidenceBlocked = false;
  int _wideHolds = 0;

  FailoverEvidenceSource? _evidenceNow() {
    if (!evidenceAllowed) return null;
    try {
      return evidence!();
    } catch (_) {
      return null; // evidence is a bonus: never fail recovery over it
    }
  }

  void _record(FailoverDecision d) {
    decisions.add(d);
    if (decisions.length > maxDecisions) decisions.removeAt(0);
  }

  void _noteRealFailure(RouteCandidate? r, int now, {bool quarantine = true}) {
    if (!intel || r == null) return;
    if (quarantine) _realFailureAt[r.key] = now;
    _failedInSession.add((route: r, at: now));
    if (_failedInSession.length > 8) _failedInSession.removeAt(0);
  }

  void _forgetNetworkFacts() {
    // Failures and evidence belong to the network they were seen on.
    _evidenceBlocked = true;
    _realFailureAt.clear();
    _failedInSession.clear();
    _wideHolds = 0;
  }

  /// Routes the Policy Gate admitted for this session, in scorer order
  /// (empty under Fixed scope).
  final List<RouteCandidate> _failover;

  SupervisorState state = SupervisorState.idle;
  RouteCandidate? route;
  /// When the live route came up (null = it has not worked yet).
  int? _connectedAt;
  int _strikes = 0;
  int _retries = 0;
  final List<int> _switches = [];
  final Map<String, int> _leftAt = {};

  /// docs §16 (B1) — the adapter reports the device network it reads
  /// before each decision (the supervisor gets no network events in the
  /// AHRE recovery loop). Another network than the session's: Shadow
  /// evidence is never read again in this session and the old network's
  /// failures are forgotten. Null (unreadable): evidence is suppressed until
  /// a readable key matches again; learned facts are kept.
  void observeNetwork(String? key) {
    if (!intel) return;
    if (key == null) {
      _netUncertain = true;
      return;
    }
    _netUncertain = false;
    final was = _sessionNet;
    _sessionNet = key;
    if (was != null && was != key) _forgetNetworkFacts();
  }

  String? _sessionNet;
  bool _netUncertain = false;

  /// Whether a decision now may read Shadow evidence.
  bool get evidenceAllowed =>
      intel && !_evidenceBlocked && !_netUncertain && evidence != null;

  /// docs §16 (B2): the minimum-dwell wait was used for this connection.
  bool _dwellWaited = false;

  /// Age helpers: hardening on = clock-jump safe ([FailoverClock]); off = v3.
  bool _within(int now, int at, Duration d) => _h
      ? FailoverClock.within(now, at, d.inMilliseconds)
      : now - at < d.inMilliseconds;

  bool get wantsTimers =>
      state != SupervisorState.idle && state != SupervisorState.stopped;

  /// docs §16 (B3): the newest event stamp seen (wall clock).
  int? _lastStamp;

  /// docs §16 (B3) — a BACKWARD wall-clock jump is detected as an event
  /// stamped earlier than the newest one seen (beyond [FailoverClock.skewMs])
  /// and every stored stamp is shifted back by the jump, so the ages of
  /// switches, cooldowns, quarantines and correlations are preserved (the
  /// jump counts as no time passing). The simulator showed that merely
  /// expiring the future-dated stamps lost the anti-oscillation memory
  /// (H7: 4 switches, 2 oscillations). A forward jump cannot be told from
  /// real elapsed time; it can only make restrictions lapse early, still
  /// bounded by the switch budget.
  void _clockGuard(int at) {
    final last = _lastStamp;
    if (last != null && last - at > FailoverClock.skewMs) {
      final d = last - at;
      for (var i = 0; i < _switches.length; i++) {
        _switches[i] -= d;
      }
      _leftAt.updateAll((_, v) => v - d);
      _realFailureAt.updateAll((_, v) => v - d);
      for (var i = 0; i < _failedInSession.length; i++) {
        final f = _failedInSession[i];
        _failedInSession[i] = (route: f.route, at: f.at - d);
      }
      if (_connectedAt != null) _connectedAt = _connectedAt! - d;
    }
    if (last == null || at > last || last - at > FailoverClock.skewMs) {
      _lastStamp = at;
    }
  }

  List<SupervisorAction> on(SupervisorEvent e) {
    if (_h) _clockGuard(e.atMs);
    if (state == SupervisorState.stopped &&
        e.kind != SupervisorEventKind.connected) {
      return const [];
    }
    switch (e.kind) {
      case SupervisorEventKind.userStop:
      case SupervisorEventKind.revoked:
        state = SupervisorState.stopped;
        return const [SupervisorAction(SupervisorActionKind.release)];

      case SupervisorEventKind.connected:
      case SupervisorEventKind.recoveryOk:
        if (e.route != null && route != null && e.route != route) {
          _leftAt[route!.key] = e.atMs;
        }
        route = e.route ?? route;
        state = SupervisorState.connected;
        _connectedAt = e.atMs;
        _strikes = 0;
        _retries = 0;
        _wideHolds = 0;
        _dwellWaited = false;
        if (route != null) _realFailureAt.remove(route!.key);
        return const [SupervisorAction(SupervisorActionKind.cancelGrace)];

      case SupervisorEventKind.healthOk:
        if (state == SupervisorState.degraded) {
          state = SupervisorState.connected;
          _strikes = 0;
          return const [SupervisorAction(SupervisorActionKind.cancelGrace)];
        }
        if (state == SupervisorState.connected) _strikes = 0;
        return const [];

      case SupervisorEventKind.healthFail:
        if (state != SupervisorState.connected) return const [];
        _strikes++;
        if (_strikes < tuning.failStrikes) return const [];
        state = SupervisorState.degraded;
        return [
          SupervisorAction(
            SupervisorActionKind.startGrace,
            delay: tuning.grace,
          ),
        ];

      case SupervisorEventKind.graceExpired:
        if (state != SupervisorState.degraded) return const [];
        // The live route failed for real (it had worked: no quarantine —
        // the return cooldown covers it — but it counts for correlation).
        _noteRealFailure(route, e.atMs, quarantine: false);
        return _recover(e.atMs);

      case SupervisorEventKind.coreDied:
      case SupervisorEventKind.tunDown:
        if (state == SupervisorState.idle ||
            state == SupervisorState.waitingNetwork) {
          return const [];
        }
        if (state == SupervisorState.connected ||
            state == SupervisorState.degraded) {
          _noteRealFailure(route, e.atMs, quarantine: false);
        }
        return _recover(e.atMs);

      case SupervisorEventKind.networkLost:
        if (state == SupervisorState.idle) return const [];
        _forgetNetworkFacts();
        state = SupervisorState.waitingNetwork;
        return const [
          SupervisorAction(SupervisorActionKind.cancelGrace),
          SupervisorAction(SupervisorActionKind.holdFailClosed),
        ];

      case SupervisorEventKind.networkUsable:
      case SupervisorEventKind.networkSwitched:
        if (state == SupervisorState.idle) return const [];
        if (state == SupervisorState.connected &&
            e.kind == SupervisorEventKind.networkUsable) {
          return const [];
        }
        // A new network is a new situation: the retry budget restarts.
        _retries = 0;
        if (e.kind == SupervisorEventKind.networkSwitched) _forgetNetworkFacts();
        state = SupervisorState.recovering;
        return [
          const SupervisorAction(SupervisorActionKind.holdFailClosed),
          const SupervisorAction(SupervisorActionKind.retrySame),
        ];

      case SupervisorEventKind.recoveryFailed:
        if (state != SupervisorState.recovering) return const [];
        // docs §16 (B9): a dial that failed while the network itself was
        // disrupted / unusable says nothing about the route (unknown stays
        // unknown): it costs the retry budget but is neither a quarantine
        // nor a correlated failure.
        if (!(_h && e.inconclusive)) _noteRealFailure(route, e.atMs);
        return _recover(e.atMs);
    }
  }

  List<SupervisorAction> _recover(int now) {
    state = SupervisorState.recovering;
    const hold = SupervisorAction(SupervisorActionKind.holdFailClosed);
    if (_retries < tuning.retryBackoff.length) {
      final d = tuning.retryBackoff[_retries++];
      return [hold, SupervisorAction(SupervisorActionKind.retrySame, delay: d)];
    }
    final ev = _evidenceNow();
    if (ev != null &&
        ev.networkWide &&
        _wideHolds < failoverTuning.wideHoldRetries) {
      // The network is down: a protocol switch cannot help and would cost
      // the user their working choice. Bounded extra same-route dials.
      _wideHolds++;
      _record(
        FailoverDecision(
          atMs: now,
          failedKey: route?.key,
          attribution: FailureAttribution.network,
          baseOrder: const [],
          finalOrder: const [],
          notes: const {},
          chosenKey: route?.key,
          evidenceUsed: true,
          intel: true,
        ),
      );
      return [
        hold,
        SupervisorAction(
          SupervisorActionKind.retrySame,
          delay: failoverTuning.wideHoldDelay,
        ),
      ];
    }
    // docs §16 (B2): the minimum dwell used to end here in a give-up — a
    // fresh failover target that died inside its first minute stopped the
    // whole session although the switch budget allowed another route. Now
    // (intel on) the rest of the dwell is waited out ONCE per connection
    // with a same-route dial, then the normal rule decides.
    if (_h && !_dwellWaited) {
      final left = _dwellLeft(now);
      if (left != null) {
        _dwellWaited = true;
        return [
          hold,
          SupervisorAction(
            SupervisorActionKind.retrySame,
            delay: Duration(milliseconds: left),
          ),
        ];
      }
    }
    final next = _nextFailover(now, ev);
    if (next != null) {
      _switches.add(now);
      _retries = 0;
      if (route != null) _leftAt[route!.key] = now;
      route = next;
      _connectedAt = null;
      return [
        hold,
        SupervisorAction(SupervisorActionKind.failover, route: next),
      ];
    }
    state = SupervisorState.failedClosed;
    return const [hold, SupervisorAction(SupervisorActionKind.giveUp)];
  }

  void _pruneSwitches(int now) => _switches.removeWhere(
      (t) => _h
          ? !FailoverClock.within(
              now, t, tuning.switchWindow.inMilliseconds + 1)
          : now - t > tuning.switchWindow.inMilliseconds);

  bool _dwellBlocks(int now) =>
      _connectedAt != null &&
      _within(now, _connectedAt!, tuning.minDwell) &&
      _switches.isNotEmpty;

  /// Milliseconds of dwell left when ONLY the dwell stands between this
  /// recovery and a failover (switch budget left), else null.
  int? _dwellLeft(int now) {
    _pruneSwitches(now);
    if (_switches.length >= tuning.maxSwitches) return null;
    if (!_dwellBlocks(now)) return null;
    final left = tuning.minDwell.inMilliseconds -
        FailoverClock.ageMs(now, _connectedAt!)!;
    return left > 0 ? left : null;
  }

  RouteCandidate? _nextFailover(int now, [FailoverEvidenceSource? ev]) {
    _pruneSwitches(now);
    if (_switches.length >= tuning.maxSwitches) return null;
    // Minimum dwell: a route that just came up is retried, not abandoned
    // — unless it never worked (connectedAt 0).
    if (_dwellBlocks(now)) return null;
    final ranked = FailoverRanker.rank(
      base: _failover,
      failed: route,
      nowMs: now,
      evidence: ev,
      pinnedKey: pinnedKey,
      realFailureAt: _realFailureAt,
      failedInSession: [
        for (final f in _failedInSession)
          if (_within(now, f.at,
              failoverTuning.correlationWindow + const Duration(milliseconds: 1)))
            f.route,
      ],
      tuning: failoverTuning,
      intel: intel,
      hardening: hardening,
    );
    RouteCandidate? chosen;
    for (final r in ranked.order) {
      if (r == route) continue;
      final left = _leftAt[r.key];
      if (left != null && _within(now, left, tuning.returnCooldown)) {
        continue;
      }
      chosen = r;
      break;
    }
    _record(ranked.decision.withChosen(chosen?.key));
    return chosen;
  }

  /// The newest decision's attribution (UI / diagnostics), null if none.
  FailoverDecision? get lastDecision =>
      decisions.isEmpty ? null : decisions.last;

  /// Bounded, monotone total wait of the same-route retries (for docs and
  /// tests: recovery never spins).
  Duration get retryBudget =>
      tuning.retryBackoff.fold(Duration.zero, (a, b) => a + b);

  int get switchesInWindow => _switches.length;
}
