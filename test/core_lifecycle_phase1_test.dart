// Core Lifecycle Phase 1 — session ownership, idempotent teardown, resource
// cleanup and recovery of the engine / service lifecycle
// (docs/security/CORE_LIFECYCLE_PHASE1.md). Drives the REAL
// PlatformEngineAdapter against the Android VPN model (which mirrors the
// native StopGate rule) and a scripted in-process core whose SOCKS listener
// lives exactly as long as its job.
//
// What this suite cannot show (device: NOT TESTED): a real TUN, a real
// zeptun/JNI engine thread, the Lantern sidecar process, Android's own
// service scheduling and packet-level leak behavior.
import 'dart:io';

import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/smart_scorecard.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/android_vpn_model.dart';
import 'support/test_ports.dart';

/// Drawn per test process (test/support/test_ports.dart): fixed offsets
/// collided across files running in parallel.
late final int _offset;
int get _port => 1819 + _offset;

class _Config implements EngineConfigSource {
  _Config({this.mode = ConnectionMode.tunnel});
  final ConnectionMode mode;
  @override
  ProtocolId get selectedProtocol => ProtocolId.masque;
  @override
  bool get protocolModeSmart => false;
  @override
  ConnectionMode get connectionMode => mode;
  @override
  String? get selectedCountryCode => null;
  @override
  String get psiphonLocation => 'auto';
  @override
  String get torLocation => 'auto';
  @override
  String get lanternLocation => 'auto';
  @override
  int get scanSpeed => 5;
  @override
  final CoreSettings coreSettings = CoreSettings();
  @override
  String? get routingRegion => null;
  @override
  AppTunnelMode get appTunnelMode => AppTunnelMode.all;
  @override
  Set<String> get appTunnelApps => const <String>{};
  @override
  List<HybridRule> hybridRulesFor(ProtocolId profile) => const [];
}

class _Rig {
  _Rig({List<String> outcomes = const ['ok', 'ok', 'ok'], ConnectionMode mode = ConnectionMode.tunnel})
      : core = ScriptedCore(_port, outcomes) {
    vpn.install();
    adapter = PlatformEngineAdapter(
      coreFactory: () => core,
      iape: IapeHub.memory(),
      scorecard: SmartScorecard(),
      portOffset: _offset,
      statsInterval: const Duration(hours: 1),
    );
    adapter.events.listen(events.add);
    adapter.bind(_Config(mode: mode));
  }

  final AndroidVpnModel vpn = AndroidVpnModel();
  final ScriptedCore core;
  late final PlatformEngineAdapter adapter;
  final List<EngineEvent> events = [];

  List<EngineStateChanged> get states =>
      events.whereType<EngineStateChanged>().toList();
  List<EngineStateChanged> get failures =>
      states.where((s) => s.state == VpnState.failed).toList();
  VpnState? get last => states.isEmpty ? null : states.last.state;
  List<String> get log => adapter.debugLifecycleLog;

  Future<void> settle([int ms = 300]) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    await pumpEventQueue();
  }

  Future<void> until(bool Function() cond, {int maxMs = 20000}) async {
    final sw = Stopwatch()..start();
    while (!cond()) {
      if (sw.elapsedMilliseconds > maxMs) {
        fail('condition not reached in $maxMs ms; states='
            '${states.map((s) => '${s.state.name}:${s.errorCode}').toList()}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> connected() async {
    await adapter.connect();
    await until(() => last == VpnState.connected);
  }

  Future<void> dispose() async {
    await adapter.disconnect();
    await core.dispose();
  }
}

Future<bool> _portOpen() async {
  try {
    final s = await Socket.connect(InternetAddress.loopbackIPv4, _port,
        timeout: const Duration(milliseconds: 300));
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

void main() {
  setUpAll(() async {
    _offset = await reservePortOffset();
  });
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(engineChannelName), null);
  });

  group('Recovery — engine death runs the ONE terminal teardown', () {
    test('R1. engine dies while connected: one failed, job cancelled AND '
        'freed, listener closed, failure stop of THIS session, durable job '
        'and sidecar released, no restart', () async {
      final r = _Rig();
      try {
        await r.connected();
        final session = r.adapter.debugTunnelSession;
        expect(await _portOpen(), isTrue);
        r.core.kill();
        await r.adapter.debugTick();
        await r.settle(400);
        expect(r.failures.single.errorCode, 'engineClosed');
        expect(r.core.cancelled.length, 1, reason: 'jobCancel on the dead job');
        expect(r.core.freed.length, 1, reason: 'the registry entry is freed');
        expect(await _portOpen(), isFalse);
        expect(r.vpn.stopReasons.last, 'failure');
        expect(r.vpn.stopSessions.last, session,
            reason: 'the stop names the session it ends');
        expect(r.vpn.calls, contains('clearCoreJob'));
        // the sidecar stop step ran (lanternStop reaches the channel only on
        // Android or with an active sidecar; the step itself is in the
        // cleanup result below)
        expect(r.vpn.startRequests, 1, reason: 'nothing restarts it');
        expect(r.log.any((l) => l.contains('event=terminal source=engine-died')),
            isTrue);
        expect(r.log.any((l) => l.contains('source=engine-died') && l.contains('cleanup=ok')),
            isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('R2. the job POLL throws while the job may still run: the job is '
        'cancelled and freed (before: orphaned with its listener bound)', () async {
      final r = _Rig();
      try {
        await r.connected();
        expect(await _portOpen(), isTrue);
        r.core.pollThrows = true;
        await r.adapter.debugTick();
        await r.settle(400);
        expect(r.failures.single.errorCode, 'enginePollFailed');
        expect(r.core.cancelled.length, 1);
        expect(r.core.freed.length, 1,
            reason: 'a throwing poll during the grace never skips the free');
        expect(await _portOpen(), isFalse, reason: 'no orphaned listener');
      } finally {
        r.core.pollThrows = false;
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('R3. proxy mode: the core-hold is released, no stopVpn, listener '
        'closed, job freed', () async {
      final r = _Rig(mode: ConnectionMode.proxy);
      try {
        await r.connected();
        r.core.kill();
        await r.adapter.debugTick();
        await r.settle(400);
        expect(r.failures.single.errorCode, 'engineClosed');
        expect(r.vpn.calls, contains('stopCoreHold'));
        expect(r.vpn.stopReasons, isEmpty, reason: 'no tunnel in proxy mode');
        expect(r.core.freed.length, 1);
        expect(await _portOpen(), isFalse);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('R4. engine dies during startup: one honest failure, no listener '
        'left, the walk never reports connected', () async {
      final r = _Rig(outcomes: ['dead']);
      try {
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(400);
        expect(r.failures.length, 1);
        expect(r.states.where((s) => s.state == VpnState.connected), isEmpty);
        expect(await _portOpen(), isFalse);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('R5. Connect pressed while the death cleanup still runs: the old '
        'core is gone before the new one starts, the old stop never hits the '
        'new session', () async {
      final r = _Rig();
      try {
        await r.connected();
        final s1 = r.adapter.debugTunnelSession;
        r.vpn.stopDelay['failure'] = const Duration(milliseconds: 600);
        var cancelledAtSecondStart = -1;
        r.core.onStart = (n) {
          if (n == 2) cancelledAtSecondStart = r.core.cancelled.length;
        };
        r.core.kill();
        final tick = r.adapter.debugTick(); // cleanup in flight
        await r.settle(50);
        await r.adapter.connect();
        await tick;
        await r.until(() => r.last == VpnState.connected);
        await r.settle(400);
        expect(cancelledAtSecondStart, 1);
        expect(r.vpn.stopSessions, contains(s1));
        expect(r.vpn.staleStops, isEmpty);
        expect(r.adapter.debugTunnelSession, greaterThan(s1));
        expect(r.vpn.oursActive, isTrue);
        expect(await _portOpen(), isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('Session identity — nothing of session N may end session N+1', () {
    test('S1. an old engine-death report arrives after reconnect: ignored as '
        'stale (no stop, no cancel, no failure of the new session)', () async {
      final r = _Rig();
      try {
        await r.connected();
        final oldGen = r.adapter.debugWalkGeneration;
        await r.adapter.disconnect();
        await r.connected();
        final stops = r.vpn.stopReasons.length;
        final cancels = r.core.cancelled.length;
        await r.adapter.debugEngineDied('engineClosed', gen: oldGen);
        await r.settle(300);
        expect(r.last, VpnState.connected);
        expect(r.failures, isEmpty);
        expect(r.vpn.stopReasons.length, stops);
        expect(r.core.cancelled.length, cancels);
        expect(await _portOpen(), isTrue);
        expect(r.log.any((l) => l.contains('event=engine-died') && l.contains('ignored=stale')),
            isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('S2. an old down / revoke of session N after session N+1 connected: '
        'the new session stays up, no stop', () async {
      final r = _Rig();
      try {
        await r.connected();
        final s1 = r.adapter.debugTunnelSession;
        await r.adapter.disconnect();
        await r.connected();
        final stops = r.vpn.stopReasons.length;
        await emitToDart({'event': 'down', 'reason': 'destroy', 'session': s1});
        await emitToDart({'event': 'revoked', 'session': s1,
            'revocations': r.vpn.revocations});
        await r.settle(400);
        expect(r.last, VpnState.connected);
        expect(r.failures, isEmpty);
        expect(r.vpn.stopReasons.length, stops);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('S3. every stop names the session it ends; stamps are monotonic '
        'across reconnects', () async {
      final r = _Rig();
      try {
        await r.connected();
        final s1 = r.adapter.debugTunnelSession;
        await r.adapter.disconnect();
        expect(r.vpn.stopSessions.last, s1);
        await r.connected();
        final s2 = r.adapter.debugTunnelSession;
        expect(s2, greaterThan(s1));
        await r.adapter.disconnect();
        expect(r.vpn.stopSessions.last, s2);
        expect(r.vpn.staleStops, isEmpty);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('S4. duplicate death reports of one session: one teardown, one '
        'failure', () async {
      final r = _Rig();
      try {
        await r.connected();
        final gen = r.adapter.debugWalkGeneration;
        r.core.kill();
        await Future.wait([
          r.adapter.debugEngineDied('engineClosed', gen: gen),
          r.adapter.debugEngineDied('engineClosed', gen: gen),
          r.adapter.debugTick(),
        ]);
        await r.settle(400);
        expect(r.failures.length, 1);
        expect(r.core.cancelled.length, 1);
        expect(r.core.freed.length, 1);
        expect(r.vpn.stopReasons.where((x) => x == 'failure').length, 1);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('Concurrency — one authoritative terminal outcome', () {
    test('C1. engine death and user disconnect at once: disconnected wins, '
        'no failed after it, one cancel/free, full user stop last', () async {
      final r = _Rig();
      try {
        await r.connected();
        r.vpn.stopDelay['failure'] = const Duration(milliseconds: 300);
        r.core.kill();
        final tick = r.adapter.debugTick();
        final disc = r.adapter.disconnect();
        await Future.wait([tick, disc]);
        await r.settle(600);
        expect(r.last, VpnState.disconnected);
        final iDisc = r.states.lastIndexWhere((s) => s.state == VpnState.disconnected);
        expect(r.states.skip(iDisc + 1), isEmpty, reason: 'nothing after the user end');
        expect(r.failures, isEmpty,
            reason: 'the user disconnect superseded the death report');
        expect(r.core.cancelled.length, 1);
        expect(r.core.freed.length, 1);
        expect(r.vpn.stopReasons, contains('user'));
        expect(await _portOpen(), isFalse);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('C2. repeated disconnects racing a death report: one cancel, '
        'disconnected', () async {
      final r = _Rig();
      try {
        await r.connected();
        r.core.kill();
        await Future.wait([
          r.adapter.disconnect(),
          r.adapter.debugTick(),
          r.adapter.disconnect(),
          r.adapter.disconnect(),
        ]);
        await r.settle(400);
        expect(r.last, VpnState.disconnected);
        expect(r.failures, isEmpty);
        expect(r.core.cancelled.length, 1);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('C3. stop requested while startup fails: one terminal state, no '
        'listener, no tunnel', () async {
      final r = _Rig(outcomes: ['hang']);
      try {
        final walk = r.adapter.connect();
        await r.until(() => r.core.starts == 1);
        r.vpn.failNextStart = null;
        r.core.kill(); // the core dies mid-startup…
        await r.adapter.disconnect(); // …while the user cancels
        await walk;
        await r.settle(500);
        expect(r.last, VpnState.disconnected);
        expect(r.failures, isEmpty);
        expect(r.vpn.oursActive, isFalse);
        expect(await _portOpen(), isFalse);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('Resource cleanup — a failing release never skips the others', () {
    test('K1. jobFree throws: the cleanup still clears the durable job and '
        'stops the sidecar, and reports a partial result', () async {
      final r = _Rig();
      try {
        await r.connected();
        r.core.freeThrows = true;
        final before = r.vpn.calls.length;
        await r.adapter.disconnect();
        await r.settle(100);
        final after = r.vpn.calls.sublist(before);
        expect(after, contains('clearCoreJob'),
            reason: 'the durable job step after the failing free still ran');
        expect(r.last, VpnState.disconnected);
        expect(r.log.any((l) => l.contains('cleanup=partial(job-free)')), isTrue);
      } finally {
        r.core.freeThrows = false;
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('K2. the ticker is cancelled by the terminal teardown: no later '
        'tick touches the dead session', () async {
      final r = _Rig();
      try {
        await r.connected();
        r.core.kill();
        await r.adapter.debugTick();
        await r.settle(200);
        final failures = r.failures.length;
        await r.adapter.debugTick(); // a late tick of the dead session
        await r.settle(200);
        expect(r.failures.length, failures);
        expect(r.core.cancelled.length, 1);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('Security — protection is never opened by a lifecycle event', () {
    test('P1. engine death: the FAILURE stop (kill-switch hold decision) '
        'precedes the terminal-failure notice and the failed state', () async {
      final r = _Rig();
      try {
        await r.connected();
        var failuresAtStop = -1;
        r.vpn.onStop = (reason) => failuresAtStop = r.failures.length;
        r.core.kill();
        await r.adapter.debugTick();
        await r.settle(400);
        expect(failuresAtStop, 0,
            reason: 'the service stop (hold decision) runs before the failed '
                'state and its terminal-failure notice (_emitFail)');
        expect(r.failures.length, 1);
        expect(r.vpn.stopReasons.last, 'failure',
            reason: 'never a USER stop on a failure: the kill switch decides');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('P2. a stale death report can never stop a newer session (no '
        'stop of any kind reaches native)', () async {
      final r = _Rig();
      try {
        await r.connected();
        final oldGen = r.adapter.debugWalkGeneration;
        await r.adapter.disconnect();
        await r.connected();
        final stops = List.of(r.vpn.stopReasons);
        await r.adapter.debugEngineDied('engineStopped', gen: oldGen);
        await r.settle(300);
        expect(r.vpn.stopReasons, stops);
        expect(r.vpn.oursActive, isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('P3. ownership lost, then the core dies: no prepare, no start, one '
        'failure (the revoke owns it)', () async {
      final r = _Rig();
      try {
        await r.connected();
        final prepares = r.vpn.prepareCalls;
        final starts = r.vpn.startRequests;
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        r.core.kill();
        await r.adapter.debugTick();
        await r.settle(500);
        expect(r.failures.length, 1);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.vpn.prepareCalls, prepares);
        expect(r.vpn.startRequests, starts);
        expect(r.vpn.takeoversByUs, 0);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('Process recreation — the native session floor', () {
    test('X1. a recreated isolate stamps its next start above the native '
        'floor (before: refused as a straggler after the adopted session was '
        'stopped)', () async {
      final r = _Rig();
      try {
        r.vpn.status = <String, Object?>{
          'running': false,
          'port': null,
          'sessionFloor': 7,
        };
        await r.adapter.debugResync();
        await r.connected();
        expect(r.adapter.debugTunnelSession, 8);
        expect(r.vpn.noted, 8);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('X2. an older native half (no floor) keeps the old numbering', () async {
      final r = _Rig();
      try {
        await r.adapter.debugResync();
        await r.connected();
        expect(r.adapter.debugTunnelSession, 1);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });
}
