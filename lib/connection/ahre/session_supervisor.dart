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
library;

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
  const SupervisorEvent(this.kind, this.atMs, {this.route});
  final SupervisorEventKind kind;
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
  }) : _failover = List.of(failoverRoutes);

  final SupervisorTuning tuning;

  /// Routes the Policy Gate admitted for this session, in scorer order
  /// (empty under Fixed scope).
  final List<RouteCandidate> _failover;

  SupervisorState state = SupervisorState.idle;
  RouteCandidate? route;
  int _connectedAt = 0;
  int _strikes = 0;
  int _retries = 0;
  final List<int> _switches = [];
  final Map<String, int> _leftAt = {};

  bool get wantsTimers =>
      state != SupervisorState.idle && state != SupervisorState.stopped;

  List<SupervisorAction> on(SupervisorEvent e) {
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
        return _recover(e.atMs);

      case SupervisorEventKind.coreDied:
      case SupervisorEventKind.tunDown:
        if (state == SupervisorState.idle ||
            state == SupervisorState.waitingNetwork) {
          return const [];
        }
        return _recover(e.atMs);

      case SupervisorEventKind.networkLost:
        if (state == SupervisorState.idle) return const [];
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
        state = SupervisorState.recovering;
        return [
          const SupervisorAction(SupervisorActionKind.holdFailClosed),
          const SupervisorAction(SupervisorActionKind.retrySame),
        ];

      case SupervisorEventKind.recoveryFailed:
        if (state != SupervisorState.recovering) return const [];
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
    final next = _nextFailover(now);
    if (next != null) {
      _switches.add(now);
      _retries = 0;
      if (route != null) _leftAt[route!.key] = now;
      route = next;
      _connectedAt = 0;
      return [
        hold,
        SupervisorAction(SupervisorActionKind.failover, route: next),
      ];
    }
    state = SupervisorState.failedClosed;
    return const [hold, SupervisorAction(SupervisorActionKind.giveUp)];
  }

  RouteCandidate? _nextFailover(int now) {
    _switches.removeWhere((t) => now - t > tuning.switchWindow.inMilliseconds);
    if (_switches.length >= tuning.maxSwitches) return null;
    // Minimum dwell: a route that just came up is retried, not abandoned
    // — unless it never worked (connectedAt 0).
    if (_connectedAt > 0 &&
        now - _connectedAt < tuning.minDwell.inMilliseconds &&
        _switches.isNotEmpty) {
      return null;
    }
    for (final r in _failover) {
      if (r == route) continue;
      final left = _leftAt[r.key];
      if (left != null && now - left < tuning.returnCooldown.inMilliseconds) {
        continue;
      }
      return r;
    }
    return null;
  }

  /// Bounded, monotone total wait of the same-route retries (for docs and
  /// tests: recovery never spins).
  Duration get retryBudget =>
      tuning.retryBackoff.fold(Duration.zero, (a, b) => a + b);

  int get switchesInWindow => _switches.length;
}
