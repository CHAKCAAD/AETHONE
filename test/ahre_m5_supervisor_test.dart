// AHRE M5 — Session Supervisor state machine (pure; no timers).
import 'dart:math';

import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/session_supervisor.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

RouteCandidate route(ProtocolId t) => RouteTiles.routeOf(t, h2: false)!;

typedef K = SupervisorEventKind;
typedef A = SupervisorActionKind;

void main() {
  final tor = route(ProtocolId.torOnly);
  final torChain = route(ProtocolId.torChain);
  final torRev = route(ProtocolId.torReverse);
  var t = 0;
  SupervisorEvent ev(K k, {RouteCandidate? r, int dt = 1000}) =>
      SupervisorEvent(k, t += dt, route: r);
  List<A> kinds(List<SupervisorAction> a) => [for (final x in a) x.kind];

  SessionSupervisor up({List<RouteCandidate> fo = const []}) {
    final s = SessionSupervisor(failoverRoutes: fo);
    s.on(ev(K.connected, r: tor));
    return s;
  }

  test('idle wants no timers and ignores everything but connect', () {
    final s = SessionSupervisor();
    expect(s.wantsTimers, isFalse);
    for (final k in K.values) {
      if (k == K.connected ||
          k == K.recoveryOk ||
          k == K.userStop ||
          k == K.revoked) {
        continue;
      }
      expect(s.on(ev(k)), isEmpty, reason: '$k');
      expect(s.wantsTimers, isFalse, reason: '$k');
    }
  });

  test('one lost probe does nothing; two start grace; healthOk restores', () {
    final s = up();
    expect(s.on(ev(K.healthFail)), isEmpty);
    expect(kinds(s.on(ev(K.healthFail))), [A.startGrace]);
    expect(s.state, SupervisorState.degraded);
    expect(kinds(s.on(ev(K.healthOk))), [A.cancelGrace]);
    expect(s.state, SupervisorState.connected);
  });

  test('every recovery action is preceded by the protection hold', () {
    final s = up(fo: [tor, torChain]);
    s.on(ev(K.healthFail));
    s.on(ev(K.healthFail));
    final a = s.on(ev(K.graceExpired));
    expect(a.first.kind, A.holdFailClosed);
    expect(a[1].kind, A.retrySame);
  });

  test('same route retried with backoff before any failover', () {
    final s = up(fo: [tor, torChain]);
    final a1 = s.on(ev(K.coreDied));
    expect(kinds(a1), [A.holdFailClosed, A.retrySame]);
    expect(a1[1].delay, const Duration(seconds: 2));
    final a2 = s.on(ev(K.recoveryFailed));
    expect(a2[1].delay, const Duration(seconds: 5));
    final a3 = s.on(ev(K.recoveryFailed));
    expect(kinds(a3), [A.holdFailClosed, A.failover]);
    expect(a3[1].route, torChain);
  });

  test('Fixed scope (no failover routes): retries then fail closed', () {
    final s = up();
    s.on(ev(K.tunDown));
    s.on(ev(K.recoveryFailed));
    final a = s.on(ev(K.recoveryFailed));
    expect(kinds(a), [A.holdFailClosed, A.giveUp]);
    expect(s.state, SupervisorState.failedClosed);
  });

  test('network lost: hold, no attempts; usable again: retry', () {
    final s = up(fo: [tor, torChain]);
    expect(kinds(s.on(ev(K.networkLost))), [A.cancelGrace, A.holdFailClosed]);
    expect(s.on(ev(K.coreDied)), isEmpty, reason: 'no attempt offline');
    expect(s.on(ev(K.healthFail)), isEmpty);
    expect(kinds(s.on(ev(K.networkUsable))), [A.holdFailClosed, A.retrySame]);
  });

  test('revoke / user stop are terminal and leave no timers', () {
    for (final k in [K.revoked, K.userStop]) {
      final s = up(fo: [tor, torChain]);
      expect(kinds(s.on(ev(k))), [A.release]);
      expect(s.wantsTimers, isFalse);
      for (final x in K.values.where((x) => x != K.connected)) {
        expect(s.on(ev(x)), isEmpty, reason: '$k then $x');
      }
    }
  });

  test('anti-oscillation: no return to a route inside its cooldown', () {
    final s = up(fo: [tor, torChain]);
    s.on(ev(K.coreDied));
    s.on(ev(K.recoveryFailed));
    final f = s.on(ev(K.recoveryFailed));
    expect(f[1].route, torChain);
    s.on(ev(K.recoveryOk, r: torChain, dt: 120000));
    s.on(ev(K.coreDied, dt: 70000));
    s.on(ev(K.recoveryFailed));
    final g = s.on(ev(K.recoveryFailed));
    // tor was left < 5 min ago: not offered; nothing else → fail closed.
    expect(kinds(g), [A.holdFailClosed, A.giveUp]);
  });

  test('switch budget per window is enforced', () {
    final s = SessionSupervisor(
      tuning: const SupervisorTuning(
        retryBackoff: [],
        returnCooldown: Duration.zero,
        minDwell: Duration.zero,
      ),
      failoverRoutes: [tor, torChain, torRev],
    );
    s.on(ev(K.connected, r: tor));
    var switches = 0;
    for (var i = 0; i < 10; i++) {
      final a = s.on(ev(K.coreDied));
      if (a.any((x) => x.kind == A.failover)) {
        switches++;
        s.on(ev(K.recoveryOk, r: a.last.route));
      }
    }
    expect(switches, 2);
  });

  test('property: random event storms keep the invariants', () {
    final rng = Random(5);
    for (var k = 0; k < 500; k++) {
      final s = SessionSupervisor(failoverRoutes: [tor, torChain, torRev]);
      final allowed = {tor, torChain, torRev};
      var lastSwitches = <int>[];
      for (var i = 0; i < 60; i++) {
        final kind = K.values[rng.nextInt(K.values.length)];
        final r = [tor, torChain, torRev][rng.nextInt(3)];
        final acts = s.on(ev(kind, r: r, dt: rng.nextInt(90000)));
        // Any dial is preceded by a hold in the same batch.
        final dial = acts.indexWhere(
          (a) => a.kind == A.retrySame || a.kind == A.failover,
        );
        if (dial >= 0) {
          expect(
            acts.take(dial).any((a) => a.kind == A.holdFailClosed),
            isTrue,
          );
        }
        for (final a in acts.where((a) => a.kind == A.failover)) {
          expect(allowed.contains(a.route), isTrue);
          lastSwitches.add(t);
        }
        lastSwitches = lastSwitches.where((x) => t - x <= 600000).toList();
        expect(lastSwitches.length, lessThanOrEqualTo(2));
        if (s.state == SupervisorState.stopped ||
            s.state == SupervisorState.idle) {
          expect(s.wantsTimers, isFalse);
        }
      }
    }
  });
}
