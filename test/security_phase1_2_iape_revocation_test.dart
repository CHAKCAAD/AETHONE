// Security Phase 1.2 × IAPE — revocation-aware Auto recovery.
//
// Every test runs the REAL PlatformEngineAdapter walk (Auto/IAPE or
// manual, tunnel mode) against [AndroidVpnModel], which models who OWNS
// the VPN on the device (prepare() = takeover for a pre-consented app;
// establish() only for the owner; another VPN / Settings revoking us). The
// assertions are about that ownership — "the other app still owns the VPN,
// AETHONE never took it back" — and about what IAPE learned, not about the
// adapter's internal flags.
//
// Scenario numbers follow the brief (PHASE1_2_IAPE_BRIEF.md §tests).
import 'dart:async';
import 'dart:io';

import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/network_recovery.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/smart_scorecard.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/android_vpn_model.dart';
import 'support/test_ports.dart';

/// This file's walks run off the pinned port map (no other file binds it).
/// Drawn per test process (test/support/test_ports.dart): fixed offsets
/// collided across files running in parallel.
late final int _offset;
int get _port => 1819 + _offset; // every plain-WARP Auto candidate

class _Config implements EngineConfigSource {
  _Config({required this.selectedProtocol, required this.protocolModeSmart});
  @override
  final ProtocolId selectedProtocol;
  @override
  final bool protocolModeSmart;
  @override
  ConnectionMode get connectionMode => ConnectionMode.tunnel;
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
  // Written for a user on HTTP/3 (the walk order follows the user's
  // transport); S3.11 made HTTP/2 the DEFAULT, so HTTP/3 is pinned as the
  // user's explicit choice — the revocation rules under test are the same.
  final CoreSettings coreSettings = CoreSettings(h2Transport: false);
  @override
  String? get routingRegion => null;
  @override
  AppTunnelMode get appTunnelMode => AppTunnelMode.all;
  @override
  Set<String> get appTunnelApps => const <String>{};
  @override
  List<HybridRule> hybridRulesFor(ProtocolId profile) => const [];
}

/// What IAPE / the scorecard learned (attempts, failures, breakers,
/// stability samples, Auto decisions) — must not move on a revoke.
/// The candidates IAPE holds any attempt for.
Set<String> _learnedKeys(IapeHub hub) => {
      for (final c in hub.engine.store.contexts.values)
        for (final p in c.protocols.entries)
          if (p.value.samples > 0) p.key,
    };

Map<String, Object?> _learned(IapeHub hub, SmartScorecard card) {
  var samples = 0, breaker = 0;
  double failures = 0, successes = 0;
  final sessionMin = <String, double?>{};
  for (final c in hub.engine.store.contexts.entries) {
    for (final p in c.value.protocols.entries) {
      samples += p.value.samples;
      failures += p.value.failures;
      successes += p.value.successes;
      breaker += p.value.breakerLevel;
      sessionMin['${c.key}/${p.key}'] = p.value.sessionMin;
    }
  }
  var cardAttempts = 0;
  for (final id in ProtocolId.values) {
    cardAttempts += card.scoreOf(id).attempts;
  }
  return {
    'samples': samples,
    'failures': failures.toStringAsFixed(3),
    'successes': successes.toStringAsFixed(3),
    'breaker': breaker,
    'autoDecisions': hub.engine.store.autoDecisions,
    'card': cardAttempts,
    'sessionMin': sessionMin.toString(),
  };
}

class _Rig {
  _Rig({
    required List<String> outcomes,
    bool auto = true,
    ProtocolId manual = ProtocolId.masque,
  }) : core = ScriptedCore(_port, outcomes) {
    vpn.install();
    adapter = PlatformEngineAdapter(
      coreFactory: () => core,
      iape: hub,
      scorecard: card,
      portOffset: _offset,
      statsInterval: const Duration(hours: 1),
    );
    adapter.events.listen(events.add);
    adapter.bind(_Config(
      selectedProtocol: auto ? ProtocolId.auto : manual,
      protocolModeSmart: auto,
    ));
  }

  final AndroidVpnModel vpn = AndroidVpnModel();
  final ScriptedCore core;
  final IapeHub hub = IapeHub.memory();
  final SmartScorecard card = SmartScorecard();
  late final PlatformEngineAdapter adapter;
  final List<EngineEvent> events = [];

  List<EngineStateChanged> get states =>
      events.whereType<EngineStateChanged>().toList();
  List<EngineStateChanged> get failures =>
      states.where((s) => s.state == VpnState.failed).toList();
  int get attempts => events.whereType<EngineSmartAttempt>().length;
  VpnState? get last => states.isEmpty ? null : states.last.state;

  Future<void> settle([int ms = 300]) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    await pumpEventQueue();
  }

  /// Waits (bounded) until [cond] holds.
  Future<void> until(bool Function() cond, {int maxMs = 30000}) async {
    final sw = Stopwatch()..start();
    while (!cond()) {
      if (sw.elapsedMilliseconds > maxMs) {
        fail('condition not reached in $maxMs ms; states=${states.map((s) => '${s.state.name}:${s.errorCode}').toList()}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> dispose() async {
    await adapter.disconnect();
    await core.dispose();
  }
}

/// The ownership invariant after "the user chose another VPN".
void _expectOtherAppKeepsTheVpn(_Rig r, {required int preparesBefore}) {
  expect(r.vpn.owner, AndroidVpnModel.other,
      reason: 'the app the user chose still owns the VPN');
  expect(r.vpn.takeoversByUs, 0, reason: 'AETHONE never took the VPN back');
  expect(r.vpn.oursActive, isFalse);
  expect(r.vpn.prepareCalls, preparesBefore,
      reason: 'no prepare() at all after the revoke');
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

  group('Phase 1.2 × IAPE — revoke ends the Auto walk (no takeover, no learning)', () {
    test('1. the user picks another VPN while a candidate waits for its '
        'tunnel to come up (before our first establish: Android sends us no '
        'revoke) — the start does not prepare() it back', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        r.vpn.upDelay = const Duration(milliseconds: 1500); // slow service
        final before = _learned(r.hub, r.card);
        final done = r.adapter.connect();
        await r.until(() => r.vpn.startRequests == 1);
        final prepares = r.vpn.prepareCalls;
        r.vpn.otherVpnTakesOver();
        expect(r.vpn.revocations, 0, reason: 'nothing of ours was up');
        await done;
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.failures.single.errorCode, 'vpnConsentLost');
        expect(r.attempts, 1, reason: 'no next candidate');
        _expectOtherAppKeepsTheVpn(r, preparesBefore: prepares);
        expect(_learned(r.hub, r.card), before, reason: 'nothing learned');
        final diag = r.hub.diagnostics.current!;
        expect(diag.attempts.single.failCode, 'revoked');
        expect(diag.endedBy, 'revoked');
        expect(diag.success, isNull, reason: 'kept out of the benchmark');
        expect(r.vpn.stopReasons.last, 'user', reason: 'full stop, no hold');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('1b. revoke while a candidate waits for its tunnel (a hold of ours '
        'is up, so the revoke reaches us)', () async {
      final r = _Rig(outcomes: ['dead', 'ok']);
      try {
        var prepares = -1;
        r.vpn.upDelay = const Duration(milliseconds: 1200);
        r.vpn.onStart = (session) {
          if (session == 2) {
            prepares = r.vpn.prepareCalls;
            Timer(const Duration(milliseconds: 200), r.vpn.otherVpnTakesOver);
          }
        };
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1800);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.attempts, 2);
        expect(r.core.starts, 1, reason: 'candidate 2 never reached its core');
        _expectOtherAppKeepsTheVpn(r, preparesBefore: prepares);
        expect(r.hub.diagnostics.current!.attempts.last.failCode, 'revoked');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('2. revoke between two candidates (the hold TUN is revoked)', () async {
      final r = _Rig(outcomes: ['dead', 'ok']);
      try {
        var prepares = -1;
        r.vpn.onStop = (reason) {
          // candidate 1 failed; its cleanup keeps a hold (reconnect) —
          // the user picks another VPN right now
          if (reason == 'reconnect' && prepares < 0 && r.vpn.holdUp) {
            prepares = r.vpn.prepareCalls;
            r.vpn.otherVpnTakesOver();
          }
        };
        final done = r.adapter.connect();
        await done;
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(prepares, greaterThan(0), reason: 'the hold was revoked');
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.attempts, 1, reason: 'candidate 2 never ran');
        expect(r.core.starts, 1);
        _expectOtherAppKeepsTheVpn(r, preparesBefore: prepares);
        // candidate 1's own failure was real (before the revoke) — learned;
        // nothing after the revoke (no 2nd candidate, no exhaustion record)
        expect(_learnedKeys(r.hub), {'masque-h3'});
        expect(r.hub.engine.store.autoDecisions, 0);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('3. revoke while the walk waits behind a captive portal: it ends at '
        'once, and signing in to the portal later does not resume it', () async {
      final r = _Rig(outcomes: ['dead', 'ok']);
      try {
        var prepares = -1;
        r.vpn.onStop = (reason) {
          if (reason == 'reconnect' && prepares < 0) {
            r.adapter.networkPolicy.onEvent(NetChange.captive,
                present: true, captive: true);
            prepares = r.vpn.prepareCalls;
          }
        };
        final sw = Stopwatch()..start();
        final done = r.adapter.connect();
        await r.until(() => prepares >= 0);
        await r.settle(600); // parked in the (120 s) network wait
        expect(r.failures, isEmpty);
        r.vpn.otherVpnTakesOver();
        await done;
        await r.until(() => r.failures.isNotEmpty, maxMs: 8000);
        expect(sw.elapsed, lessThan(const Duration(seconds: 30)),
            reason: 'not the 120 s wait');
        r.adapter.networkPolicy.onEvent(NetChange.validated,
            present: true, captive: false, validated: true);
        await r.settle(1500);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.core.starts, 1);
        _expectOtherAppKeepsTheVpn(r, preparesBefore: prepares);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('4. revoke during the IAPE network recovery of a connected session: '
        'no failover walk when the network returns', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        final starts = r.core.starts;
        r.adapter.networkPolicy.onEvent(NetChange.lost,
            present: false, captive: false);
        r.adapter.debugHealthFailed(); // recovery parks in the network wait
        await r.settle(400);
        final prepares = r.vpn.prepareCalls;
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        r.adapter.networkPolicy.onEvent(NetChange.available,
            present: true, captive: false, validated: true);
        await r.settle(3000);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.core.starts, starts, reason: 'no failover walk');
        expect(r.vpn.startRequests, 1);
        _expectOtherAppKeepsTheVpn(r, preparesBefore: prepares);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('5a. consent withdrawn in Settings between candidates: the next '
        'candidate neither prepares nor opens the consent dialog', () async {
      final r = _Rig(outcomes: ['dead', 'ok']);
      try {
        var prepares = -1;
        r.vpn.onStop = (reason) {
          if (reason == 'reconnect' && prepares < 0 && r.vpn.holdUp) {
            prepares = r.vpn.prepareCalls;
            r.vpn.consentWithdrawn();
          }
        };
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1000);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.vpn.prepareCalls, prepares);
        expect(r.states.where((s) => s.state == VpnState.waitingForPermissions),
            isEmpty, reason: 'no consent dialog behind the user\'s back');
        expect(r.vpn.owner, AndroidVpnModel.legacy);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    // Finalization decision 1 (PHASE1_2_IAPE_FINALIZATION_BRIEF.md §2): a
    // revoke while OUR consent dialog is up ends the intent AT ONCE; the
    // dialog is dismissed natively and its later answer — grant or denial —
    // can never revive the cancelled walk.
    test('5b. [F2] revoke while OUR consent dialog is up, then a grant (a tap '
        'that raced the dismissal): the walk stays ended — no start, no core', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogDelay = const Duration(seconds: 30); // the user is slow
        final before = _learned(r.hub, r.card);
        final done = r.adapter.connect();
        await r.until(() => r.states.any((s) => s.state == VpnState.waitingForPermissions));
        // an old hold of ours is still up while the dialog shows
        r.vpn
          ..owner = AndroidVpnModel.me
          ..holdUp = true;
        r.vpn.otherVpnTakesOver(); // revokes that hold → event to Dart
        await done;
        await r.until(() => r.failures.isNotEmpty, maxMs: 5000);
        expect(r.failures.single.errorCode, 'tunnelRevoked',
            reason: 'terminal at the revoke, not after the dialog');
        expect(r.vpn.consentDismissals, 1, reason: 'the dialog was dismissed');
        r.vpn.answerDialogNow(true); // a late grant arrives anyway
        await r.settle(1500);
        expect(r.failures.length, 1);
        expect(r.last, VpnState.failed);
        expect(r.vpn.startRequests, 0, reason: 'the grant revived nothing');
        expect(r.core.starts, 0);
        expect(r.vpn.takeoversByUs, 0, reason: 'no prepare() takeover by AETHONE');
        expect(r.vpn.oursActive, isFalse);
        expect(r.adapter.debugIntent!.revoked, isTrue);
        expect(_learned(r.hub, r.card), before, reason: 'nothing learned');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('5c. [F3] revoke while our consent dialog is up, then the user '
        'declines: the revoke already ended it — still the revoke\'s state', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogDelay = const Duration(seconds: 30);
        final done = r.adapter.connect();
        await r.until(() => r.states.any((s) => s.state == VpnState.waitingForPermissions));
        r.vpn
          ..owner = AndroidVpnModel.me
          ..holdUp = true;
        r.vpn.otherVpnTakesOver();
        await done;
        await r.until(() => r.failures.isNotEmpty, maxMs: 5000);
        r.vpn.answerDialogNow(false);
        await r.settle(1000);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.vpn.startRequests, 0);
        expect(r.core.starts, 0);
        expect(r.vpn.owner, AndroidVpnModel.other);
        expect(r.adapter.debugIntent!.revoked, isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('5d. [F1/F4] the grant reaches Dart BEFORE the revoke event (the '
        'event is in transit): the count it carries ends the walk', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogDelay = const Duration(seconds: 30);
        final done = r.adapter.connect();
        await r.until(() => r.states.any((s) => s.state == VpnState.waitingForPermissions));
        r.vpn
          ..owner = AndroidVpnModel.me
          ..holdUp = true
          ..holdRevokeEvents = true; // the revoke event is stuck
        r.vpn.otherVpnTakesOver();
        r.vpn.answerDialogNow(true); // grant with revocations = 1 > token 0
        await done;
        await r.until(() => r.failures.isNotEmpty, maxMs: 5000);
        r.vpn.releaseHeldEvents();
        await r.settle(1500);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.vpn.startRequests, 0);
        expect(r.core.starts, 0);
        expect(r.vpn.takeoversByUs, 0);
        expect(r.adapter.debugIntent!.revoked, isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('5e. a plain consent DENIAL (no revoke) is vpnPermissionDenied — never '
        'confused with a revoke', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogAnswer = false;
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(500);
        expect(r.failures.single.errorCode, 'vpnPermissionDenied');
        expect(r.vpn.revocations, 0);
        expect(r.vpn.consentDismissals, 0);
        expect(r.adapter.debugIntent!.revoked, isFalse,
            reason: 'a denial is not a loss of ownership');
        expect(r.hub.diagnostics.current?.endedBy, isNot('revoked'));
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('5f. [F5] after a revoke during the consent dialog, a NEW Connect is '
        'a new intent: it asks again and connects', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogDelay = const Duration(seconds: 30);
        final done = r.adapter.connect();
        await r.until(() => r.states.any((s) => s.state == VpnState.waitingForPermissions));
        r.vpn
          ..owner = AndroidVpnModel.me
          ..holdUp = true;
        r.vpn.otherVpnTakesOver();
        await done;
        await r.until(() => r.failures.isNotEmpty, maxMs: 5000);
        await r.settle(500);
        r.vpn.dialogDelay = const Duration(milliseconds: 200); // grants
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        expect(r.vpn.owner, AndroidVpnModel.me, reason: 'by the user\'s own consent');
        expect(r.vpn.takeoversByUs, 0, reason: 'the dialog consented, not a silent prepare()');
        expect(r.vpn.oursActive, isTrue);
        expect(r.adapter.debugIntent!.revoked, isFalse);
        expect(r.adapter.debugIntent!.token, r.vpn.revocations);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('5g. [F12] duplicate / contradicting consent callbacks after a revoke '
        'during the dialog change nothing', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogDelay = const Duration(seconds: 30);
        final done = r.adapter.connect();
        await r.until(() => r.states.any((s) => s.state == VpnState.waitingForPermissions));
        r.vpn
          ..owner = AndroidVpnModel.me
          ..holdUp = true;
        r.vpn.otherVpnTakesOver();
        await done;
        await r.until(() => r.failures.isNotEmpty, maxMs: 5000);
        for (final g in [true, true, false, true]) {
          await emitToDart({'event': 'permission', 'granted': g,
              'revocations': r.vpn.revocations});
        }
        await emitToDart({'event': 'revoked', 'session': r.vpn.nativeSession,
            'revocations': r.vpn.revocations});
        await r.settle(1200);
        expect(r.failures.length, 1);
        expect(r.last, VpnState.failed);
        expect(r.vpn.startRequests, 0);
        expect(r.core.starts, 0);
        expect(r.vpn.takeoversByUs, 0);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('5h. [F9/F13] revoke while the walk waits for a LOST network (the '
        'network-changed retry): no retry, no prepare() when it returns', () async {
      final r = _Rig(outcomes: ['dead', 'ok']);
      try {
        var prepares = -1;
        r.vpn.onStop = (reason) {
          if (reason == 'reconnect' && prepares < 0) {
            r.adapter.networkPolicy.onEvent(NetChange.lost,
                present: false, captive: false);
            prepares = r.vpn.prepareCalls;
          }
        };
        final done = r.adapter.connect();
        await r.until(() => prepares >= 0);
        await r.settle(600);
        expect(r.failures, isEmpty, reason: 'parked in the network wait');
        r.vpn.otherVpnTakesOver();
        await done;
        await r.until(() => r.failures.isNotEmpty, maxMs: 8000);
        r.adapter.networkPolicy.onEvent(NetChange.available,
            present: true, captive: false, validated: true);
        await r.settle(2000);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.core.starts, 1);
        _expectOtherAppKeepsTheVpn(r, preparesBefore: prepares);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('6. revoke after the engine came up, during the end-to-end probe', () async {
      final r = _Rig(outcomes: ['hang', 'ok']);
      try {
        final before = _learned(r.hub, r.card);
        final done = r.adapter.connect();
        await r.until(() => r.vpn.sessionUp && r.core.starts == 1);
        await r.settle(500); // 'up' delivered, the probe is parked
        final prepares = r.vpn.prepareCalls;
        r.vpn.otherVpnTakesOver();
        await done;
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.attempts, 1);
        expect(r.core.starts, 1);
        _expectOtherAppKeepsTheVpn(r, preparesBefore: prepares);
        expect(_learned(r.hub, r.card), before);
        expect(r.hub.diagnostics.current!.attempts.single.failCode, 'revoked');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('7. several revoked + down events for one session → ONE terminal '
        'failure, never a later tunnelDown', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        final s = r.vpn.nativeSession;
        r.vpn.otherVpnTakesOver();
        r.vpn
          ..emitLater({'event': 'revoked', 'session': s, 'revocations': r.vpn.revocations})
          ..emitLater({'event': 'down', 'reason': 'revoked', 'session': s})
          ..emitLater({'event': 'down', 'reason': 'destroy', 'session': s});
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.failures.length, 1);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.last, VpnState.failed);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('8. a late callback of the revoked session cannot touch the new one', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        final oldSession = r.vpn.nativeSession;
        r.vpn.holdRevokeEvents = true;
        r.vpn.otherVpnTakesOver(); // native counted it, Dart has not heard
        final staleRevoke = r.vpn.heldEvents.single;
        r.vpn.holdRevokeEvents = false;
        r.vpn.heldEvents.clear();
        await emitToDart(staleRevoke); // delivered: the walk ends
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(800);
        // the user connects again (explicit) and gets the VPN
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        final failuresBefore = r.failures.length;
        // ... then the OLD session's late callbacks arrive
        await emitToDart(staleRevoke);
        await emitToDart({'event': 'down', 'reason': 'destroy', 'session': oldSession});
        await emitToDart({'event': 'down', 'reason': 'revoked', 'session': oldSession});
        await r.settle(1000);
        expect(r.failures.length, failuresBefore);
        expect(r.last, VpnState.connected);
        expect(r.vpn.oursActive, isTrue);
        expect(r.adapter.debugIntent!.revoked, isFalse);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('9. the user picks another VPN and the revoke EVENT is late: the '
        'native intent gate still refuses the next candidate (no takeover)', () async {
      final r = _Rig(outcomes: ['dead', 'ok', 'ok']);
      try {
        var prepares = -1;
        r.vpn.onStop = (reason) {
          if (reason == 'reconnect' && prepares < 0 && r.vpn.holdUp) {
            prepares = r.vpn.prepareCalls;
            r.vpn.holdRevokeEvents = true; // the event is stuck in transit
            r.vpn.otherVpnTakesOver();
          }
        };
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        r.vpn.releaseHeldEvents(); // ... and arrives after all
        await r.settle(1500);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.core.starts, 1);
        expect(r.vpn.startRequests, 1);
        _expectOtherAppKeepsTheVpn(r, preparesBefore: prepares);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('10. disconnect in Android Settings while connected (Auto): terminal, '
        'no failover, session length not learned', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        await r.settle(5200); // a session longer than the 5 s record floor
        final sessionMinBefore = _learned(r.hub, r.card)['sessionMin'];
        final starts = r.core.starts;
        r.vpn.settingsDisconnect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.core.starts, starts);
        expect(r.vpn.owner, AndroidVpnModel.legacy);
        expect(r.vpn.oursActive, isFalse);
        expect(_learned(r.hub, r.card)['sessionMin'], sessionMinBefore,
            reason: 'a user-cut session is no stability sample');
        expect(r.hub.diagnostics.current!.success, isTrue,
            reason: 'the walk itself had succeeded before the revoke');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('Phase 1.2 × IAPE — explicit user actions keep working', () {
    test('11. after a revoke, an explicit Connect takes the VPN (the user\'s '
        'choice) and its own Auto steps work normally', () async {
      final r = _Rig(outcomes: ['ok', 'dead', 'ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(500);
        expect(r.vpn.takeoversByUs, 0);
        // explicit reconnect: candidate 1 dies, candidate 2 (an automatic
        // step of THIS new intent) connects — no revoke since, allowed
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        expect(r.vpn.takeoversByUs, 1, reason: 'exactly the explicit one');
        expect(r.vpn.owner, AndroidVpnModel.me);
        expect(r.vpn.oursActive, isTrue);
        expect(r.adapter.debugIntent!.revoked, isFalse);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('12. Manual Connect after an earlier revoke connects and is learned', () async {
      final r = _Rig(outcomes: ['ok', 'ok'], auto: false);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(500);
        final samples = _learned(r.hub, r.card)['samples'] as int;
        final successes = _learned(r.hub, r.card)['successes'];
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        expect(r.vpn.owner, AndroidVpnModel.me);
        expect(r.vpn.takeoversByUs, 1);
        expect(_learned(r.hub, r.card)['samples'], greaterThan(samples),
            reason: 'a normal manual session is still learned');
        expect(_learned(r.hub, r.card)['successes'], isNot(successes));
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('12b. a revoked MANUAL walk is not learned as a protocol failure', () async {
      final r = _Rig(outcomes: ['hang'], auto: false);
      try {
        final before = _learned(r.hub, r.card);
        final done = r.adapter.connect();
        await r.until(() => r.vpn.sessionUp);
        await r.settle(400);
        r.vpn.otherVpnTakesOver();
        await done;
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(800);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(_learned(r.hub, r.card), before);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('12c. a manual start that fails while a revoke lands during its '
        'cleanup reports ONE terminal state (the revoke), not two', () async {
      final r = _Rig(outcomes: ['ok'], auto: false);
      try {
        // an earlier hold of ours is up; the new start throws natively
        r.vpn
          ..owner = AndroidVpnModel.me
          ..holdUp = true
          ..failNextStart = 'start-threw:IllegalStateException'
          ..fastRevokeEvents = true;
        var fired = false;
        r.vpn.onStop = (reason) {
          if (reason == 'reconnect' && r.vpn.startRequests == 1 && !fired) {
            fired = true;
            r.vpn.otherVpnTakesOver(); // revokes the hold mid-cleanup
          }
        };
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(fired, isTrue);
        expect(r.failures.map((f) => f.errorCode).toList(), ['tunnelRevoked']);
        expect(r.vpn.owner, AndroidVpnModel.other);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('13. a user cancel (no revoke) ends the walk without touching '
        'ownership, and the next Connect works', () async {
      final r = _Rig(outcomes: ['hang', 'ok']);
      try {
        final before = _learned(r.hub, r.card);
        final done = r.adapter.connect();
        await r.until(() => r.vpn.sessionUp);
        await r.adapter.disconnect();
        await done;
        await r.settle(500);
        expect(r.failures, isEmpty);
        expect(r.last, VpnState.disconnected);
        expect(r.vpn.revocations, 0);
        expect(r.vpn.owner, AndroidVpnModel.me, reason: 'still prepared for us');
        expect(r.adapter.debugIntent, isNull);
        expect(_learned(r.hub, r.card), before, reason: 'a cancel teaches nothing');
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        expect(r.vpn.takeoversByUs, 0);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('14. a network change WITHOUT a revoke: the interrupted candidate is '
        'retried (not learned) and the walk connects', () async {
      final r = _Rig(outcomes: ['dead', 'ok']);
      try {
        r.core.onStart = (n) {
          if (n == 1) {
            r.adapter.networkPolicy.onEvent(NetChange.lost,
                present: false, captive: false);
            Timer(const Duration(milliseconds: 80), () {
              r.adapter.networkPolicy.onEvent(NetChange.available,
                  present: true, captive: false, validated: true);
            });
          }
        };
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        final attempts = r.hub.diagnostics.current!.attempts;
        expect(attempts.first.failCode, 'networkChanged');
        expect(attempts[1].candidate, attempts.first.candidate);
        expect(r.failures, isEmpty);
        expect(r.vpn.owner, AndroidVpnModel.me);
        expect(r.vpn.takeoversByUs, 0);
        expect(_learned(r.hub, r.card)['failures'], '0.000',
            reason: 'the network-change failure is not learned');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('Phase 1.2 × IAPE — lifecycle edges and concurrency', () {
    test('15a. revoke while the native start is in flight (STARTING): the '
        'start is refused by the intent gate, one terminal failure', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        // a previous session of this intent is held between candidates:
        // make candidate 1 the one whose service is still starting
        r.vpn.upDelay = const Duration(milliseconds: 800);
        r.vpn.onStart = (session) {
          if (session == 1) {
            // our earlier hold (from before) exists → the takeover revokes it
            r.vpn
              ..owner = AndroidVpnModel.me
              ..holdUp = true;
            Timer(const Duration(milliseconds: 100), r.vpn.otherVpnTakesOver);
          }
        };
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.vpn.takeoversByUs, 0,
            reason: 'the in-flight start did not prepare()');
        expect(r.vpn.owner, AndroidVpnModel.other);
        expect(r.core.starts, lessThanOrEqualTo(1));
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('15b. revoke while the user is disconnecting (STOPPING): the '
        'disconnect owns the end state', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        r.vpn.onStop = (reason) {
          if (reason == 'user') {
            // the takeover lands mid-stop; its event follows
            r.vpn
              ..owner = AndroidVpnModel.me
              ..sessionUp = true;
            r.vpn.otherVpnTakesOver();
          }
        };
        await r.adapter.disconnect();
        await r.settle(1000);
        expect(r.failures, isEmpty);
        expect(r.last, VpnState.disconnected);
        expect(r.vpn.owner, AndroidVpnModel.other);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('16a. connect → disconnect → connect in a burst, then a revoke of '
        'the first session: the newest session survives', () async {
      final r = _Rig(outcomes: ['ok', 'ok', 'ok']);
      try {
        final c1 = r.adapter.connect();
        final d1 = r.adapter.disconnect();
        final c2 = r.adapter.connect();
        await Future.wait([c1, d1, c2]);
        await r.until(() => r.last == VpnState.connected);
        // a stale revoke of an older intent (count before the new token)
        await emitToDart({'event': 'revoked', 'session': 1, 'revocations': 0});
        await r.settle(800);
        expect(r.last, VpnState.connected);
        expect(r.vpn.oursActive, isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('16b. Connect pressed while the revoke teardown is still running: '
        'it waits, then connects; the old teardown never stops the new session', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        // the revoke's full stop is slow (a slow engine stop / onDestroy)
        r.vpn.stopDelay['user'] = const Duration(milliseconds: 900);
        r.vpn.otherVpnTakesOver();
        // react to the revoke event the moment it lands
        await r.until(() => r.vpn.sentToDart.any((e) => e['event'] == 'revoked'));
        await pumpEventQueue();
        expect(r.vpn.stopReasons.last, 'user', reason: 'the teardown is in flight');
        final reconnect = r.adapter.connect();
        await reconnect;
        await r.until(() => r.last == VpnState.connected);
        await r.settle(1000);
        expect(r.last, VpnState.connected);
        expect(r.vpn.oursActive, isTrue, reason: 'the new session is up');
        expect(r.vpn.owner, AndroidVpnModel.me);
        expect(r.vpn.takeoversByUs, 1, reason: 'the explicit reconnect only');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('16c. Reconnect (disconnect + connect) right after a revoke: one '
        'clean session, no leftover failure', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        await r.adapter.disconnect();
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        await r.settle(800);
        expect(r.last, VpnState.connected);
        expect(r.failures.length, 1);
        expect(r.vpn.oursActive, isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  // Finalization §5 — a tunnel that goes down while CONNECTED without Dart
  // asking (notification Disconnect fallback, system destroy, failed engine
  // stop). Not a revocation: no ownership state, normal learning. Before,
  // only `_jobId` was dropped and the core kept running.
  group('§5 — tunnel lost while connected: the core never outlives it', () {
    Future<bool> portOpen() async {
      try {
        final s = await Socket.connect(InternetAddress.loopbackIPv4, _port,
            timeout: const Duration(milliseconds: 300));
        s.destroy();
        return true;
      } catch (_) {
        return false;
      }
    }

    test('C1. down(destroy) of the live session: tunnelDown at once, the core '
        'job is cancelled and its listener closed, full failure stop', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        expect(await portOpen(), isTrue, reason: 'the core serves');
        final prepares = r.vpn.prepareCalls;
        final starts = r.core.starts;
        r.vpn.sessionUp = false; // the service is gone
        await emitToDart({'event': 'down', 'reason': 'destroy',
            'session': r.vpn.nativeSession});
        await r.until(() => r.failures.isNotEmpty);
        expect(r.failures.single.errorCode, 'tunnelDown');
        await r.until(() => r.core.cancelled.isNotEmpty, maxMs: 3000);
        await r.settle(500);
        expect(r.core.cancelled.length, 1, reason: 'the core job was cancelled');
        expect(await portOpen(), isFalse, reason: 'no SOCKS listener left');
        expect(r.vpn.stopReasons.last, 'failure');
        expect(r.adapter.debugIntent!.revoked, isFalse, reason: 'not a revoke');
        // nothing automatic restarts it
        r.adapter.networkPolicy.onEvent(NetChange.available,
            present: true, captive: false, validated: true);
        await r.settle(2500);
        expect(r.core.starts, starts);
        expect(r.vpn.prepareCalls, prepares);
        expect(r.vpn.startRequests, 1);
        expect(r.failures.length, 1);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('C2. a recovery in flight when the tunnel is lost never fails over', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        final starts = r.core.starts;
        r.adapter.networkPolicy.onEvent(NetChange.lost,
            present: false, captive: false);
        r.adapter.debugHealthFailed(); // parks in the network wait
        await r.settle(300);
        await emitToDart({'event': 'down', 'reason': 'destroy',
            'session': r.vpn.nativeSession});
        await r.until(() => r.failures.isNotEmpty);
        r.adapter.networkPolicy.onEvent(NetChange.available,
            present: true, captive: false, validated: true);
        // longer than the recovery's own probe schedule (4 s + 10 s waits):
        // a still-open IAPE session would probe, fail and fail over here
        await r.settle(16000);
        expect(r.core.starts, starts, reason: 'no failover walk on the dead session');
        expect(r.vpn.startRequests, 1);
        expect(r.core.cancelled.length, 1);
        expect(r.failures.single.errorCode, 'tunnelDown');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('C3. Connect right after: the old core is gone BEFORE the new one '
        'starts (never two cores), one live session', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        var cancelledAtSecondStart = -1;
        r.core.onStart = (n) {
          if (n == 2) cancelledAtSecondStart = r.core.cancelled.length;
        };
        r.vpn.stopDelay['failure'] = const Duration(milliseconds: 600);
        final startsAtFailureStop = <int>[];
        r.vpn.onStop = (reason) {
          if (reason == 'failure') startsAtFailureStop.add(r.vpn.startRequests);
        };
        await emitToDart({'event': 'down', 'reason': 'destroy',
            'session': r.vpn.nativeSession});
        await r.until(() => r.failures.isNotEmpty);
        await r.adapter.connect(); // pressed while the cleanup still runs
        await r.until(() => r.last == VpnState.connected);
        await r.settle(800);
        expect(startsAtFailureStop, [1],
            reason: 'the old cleanup\'s service stop finished before the new '
                'session\'s start — it can never stop the new service');
        expect(r.last, VpnState.connected);
        expect(cancelledAtSecondStart, 1,
            reason: 'the first core was cancelled before the second started');
        expect(r.core.starts, 2);
        expect(r.vpn.oursActive, isTrue);
        expect(await portOpen(), isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('C4. the user disconnects after the loss (late notification answer): '
        'clean disconnected, no second failure', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        await emitToDart({'event': 'down', 'reason': 'destroy',
            'session': r.vpn.nativeSession});
        await r.adapter.disconnect();
        await r.settle(800);
        expect(r.failures.length, 1);
        expect(r.last, VpnState.disconnected);
        expect(r.core.cancelled.length, 1);
        expect(await portOpen(), isFalse);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('IAPE diagnostics / learning model', () {
    test('a revoked session is set apart from the benchmark', () {
      final hub = IapeHub.memory();
      final d = hub.diagnostics;
      d.begin(auto: true, networkClass: 'wifi/v4');
      d.attemptStart('masque-h3');
      d.revoked('revoked');
      d.finish(success: false); // a later finish cannot turn it into a failure
      expect(d.current!.endedBy, 'revoked');
      expect(d.current!.success, isNull);
      expect(d.current!.attempts.single.failCode, 'revoked');
      expect(d.summary().sessions, 0);
      expect(d.revocations, 1);
      expect(d.report(), contains('ended by VPN revocation (not counted): 1'));
    });

    // Finalization decision 3: the session still ENDS 'revoked' (with its
    // reason and time) — before, endedBy stayed null after a success; the
    // connect's own success keeps counting for the connect benchmark.
    test('a success that is revoked later keeps its success and ends revoked', () {
      final d = IapeHub.memory().diagnostics;
      d.begin(auto: true, networkClass: 'wifi/v4');
      d.attemptStart('wireguard');
      d.attemptEnd(ok: true);
      d.finish(success: true);
      d.revoked('revoked');
      expect(d.current!.success, isTrue);
      expect(d.current!.endedBy, 'revoked');
      expect(d.current!.revokeReason, 'revoked');
      expect(d.current!.revokedAtMs, isNotNull);
      expect(d.summary().successRate, 1.0);
      expect(d.revocations, 0, reason: 'its connect counted');
      expect(d.revokedAfterConnect, 1);
      d.revoked('revoked'); // a duplicate revoke changes nothing
      expect(d.current!.events.where((e) => e.startsWith('vpn revoked')).length, 1);
    });

    test('L9. [adapter] a connected Auto session revoked by Android teaches '
        'IAPE nothing; what it measured is kept in the diagnostics', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        await r.settle(5200); // longer than the 5 s session floor
        final store = r.hub.engine.store.encode();
        final card = r.card.encode();
        r.adapter.debugHealthFailed(); // a drop the session measured
        await r.settle(100);
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.hub.engine.store.encode(), store,
            reason: 'no session sample of any kind reached the store');
        expect(r.card.encode(), card);
        final rec = r.hub.diagnostics.current!;
        expect(rec.endedBy, 'revoked');
        expect(rec.success, isTrue);
        final m = rec.revokedSession!;
        expect(m.candidate, 'masque-h3');
        expect(m.connectedMs, greaterThanOrEqualTo(5000));
        expect(m.drops, 1, reason: 'the drop is kept as diagnostics, not learned');
        expect(m.ownership, 'lost');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('L10. [adapter] a connected MANUAL session revoked by Android: nothing '
        'learned, a diagnostics record of its own', () async {
      final r = _Rig(outcomes: ['ok'], auto: false);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        await r.settle(5200);
        final store = r.hub.engine.store.encode();
        r.vpn.settingsDisconnect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.hub.engine.store.encode(), store);
        final rec = r.hub.diagnostics.current!;
        expect(rec.auto, isFalse);
        expect(rec.endedBy, 'revoked');
        expect(rec.revokedSession!.candidate, 'masque-h3');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    // Decision 2 (2026-12-15): a success recorded BEFORE a later revoke
    // stays learned (never rolled back); the revoked session itself adds
    // no learning effect — its measurements live only in Diagnostics.
    test('D2. [adapter] candidate 1 succeeds and its success is learned; a '
        'later revoke keeps that success and adds no learning effect', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        await r.settle(5200); // past the 5 s session floor
        final learned = _learned(r.hub, r.card);
        expect(double.parse(learned['successes']! as String), greaterThan(0),
            reason: 'candidate 1\'s success is recorded before the revoke');
        final winner = _learnedKeys(r.hub);
        expect(winner, contains('masque-h3'));
        final store = r.hub.engine.store.encode();
        final card = r.card.encode();
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(_learned(r.hub, r.card), learned,
            reason: 'the earlier success is kept, nothing added or removed');
        expect(r.hub.engine.store.encode(), store,
            reason: 'no rollback and no new sample from the revoked session');
        expect(r.card.encode(), card);
        expect(_learnedKeys(r.hub), winner);
        final rec = r.hub.diagnostics.current!;
        expect(rec.success, isTrue, reason: 'the connect stays a success');
        expect(rec.endedBy, 'revoked');
        expect(rec.revokedSession, isNotNull,
            reason: 'the revoked session\'s numbers stay in Diagnostics');
        expect(r.hub.diagnostics.summary().successRate, 1.0);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    // Decision 3 (2026-12-15): once the revoke is final the intent is
    // terminal; a late OK/grant revives nothing (no prepare / startVpn /
    // establish / retry), the old token is never re-minted, an OS-side
    // ownership move is only recorded in Diagnostics (no retake), and the
    // next manual Connect is an independent intent. Real HyperOS/Redmi
    // behaviour: NOT TESTED on a device.
    test('D3. [adapter] a late grant after the revoke: terminal intent, no '
        'prepare/start/retry, token unchanged, ownership move only in '
        'Diagnostics; the next manual Connect is independent', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogDelay = const Duration(seconds: 30);
        final done = r.adapter.connect();
        await r.until(() => r.states.any((s) => s.state == VpnState.waitingForPermissions));
        r.vpn
          ..owner = AndroidVpnModel.me
          ..holdUp = true;
        r.vpn.otherVpnTakesOver();
        await done;
        await r.until(() => r.failures.isNotEmpty, maxMs: 5000);
        final intent = r.adapter.debugIntent!;
        expect(intent.revoked, isTrue);
        final prepares = r.vpn.prepareCalls;
        final before = _learned(r.hub, r.card);
        // the user's OK lands after the revoke (raced the dismissal); on
        // this model Android moves the VPN to AETHONE at that tap
        r.vpn.answerDialogNow(true);
        await r.settle(2500); // no retry / backoff may fire either
        expect(r.vpn.owner, AndroidVpnModel.me,
            reason: 'the modelled OS moved ownership at the tap');
        expect(r.vpn.oursActive, isFalse, reason: 'AETHONE created no tunnel');
        expect(r.vpn.prepareCalls, prepares, reason: 'no prepare()');
        expect(r.vpn.startRequests, 0, reason: 'no startVpn / establish()');
        expect(r.vpn.takeoversByUs, 0, reason: 'no automatic retake');
        expect(r.core.starts, 0);
        expect(r.failures.length, 1);
        expect(r.last, VpnState.failed);
        final after = r.adapter.debugIntent!;
        expect(after.revoked, isTrue, reason: 'the intent stays terminal');
        expect(after.token, intent.token, reason: 'the token is never re-minted');
        final rec = r.hub.diagnostics.current!;
        expect(rec.endedBy, 'revoked');
        expect(rec.lateGrantAfterRevoke, isTrue);
        expect(rec.toJson()['lateGrantAfterRevoke'], isTrue);
        expect(rec.events.where((e) => e.startsWith('late consent grant')).length, 1);
        expect(_learned(r.hub, r.card), before, reason: 'nothing learned');
        // the next MANUAL Connect: a new, independent intent
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        final next = r.adapter.debugIntent!;
        expect(next.revoked, isFalse);
        expect(next.token, isNot(intent.token), reason: 'a fresh token');
        expect(r.vpn.oursActive, isTrue);
        expect(r.failures.length, 1);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('D3b. lateGrantAfterRevoke is a no-op for a session that was not '
        'revoked, and recorded once', () {
      final d = IapeHub.memory().diagnostics;
      d.begin(auto: true, networkClass: 'wifi/v4');
      d.lateGrantAfterRevoke();
      expect(d.current!.lateGrantAfterRevoke, isFalse);
      d.revoked('revoked');
      d.lateGrantAfterRevoke();
      d.lateGrantAfterRevoke();
      expect(d.current!.lateGrantAfterRevoke, isTrue);
      expect(d.current!.events.where((e) => e.startsWith('late consent')).length, 1);
    });

    test('L11. [adapter] a normal (user-ended) session is still learned', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.connected);
        await r.settle(5200);
        final store = r.hub.engine.store.encode();
        await r.adapter.disconnect();
        await r.settle(500);
        expect(r.hub.engine.store.encode(), isNot(store),
            reason: 'the user-ended session is a learning sample');
        expect(r.hub.diagnostics.current!.endedBy, isNull);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });
}
