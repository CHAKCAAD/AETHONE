// Revoke lifecycle cleanup (2026-12-16) — Dart side of the two Redmi
// findings on build 666b606f:
//  * issue 1 (S6b): after `tunnel down (revoked)` the adapter's terminal
//    cleanup stops the service once more (native logged `user-stop`). Here:
//    the session's diagnostics keep `endedBy = revoked`, duplicate / late
//    callbacks run no second cleanup, a genuine manual disconnect stays a
//    user stop, and a late event of an OLD session never touches a newer
//    one. (The native single-end rule is pinned by SessionEndLatchTest /
//    RevokeLifecycleRobolectricTest.)
//  * issue 2 (S4→S5): the revoke notification of an earlier session is
//    cleared once a NEW session really connects — never on a connect
//    request, a failed attempt, or for the session that was itself revoked.
//
// The adapter runs for real against [AndroidVpnModel]; the notice's
// platform side runs on its own mock channel, and its native gate
// (`clearStaleRevokeNotice`: cancel only while a new session owns the VPN)
// is modelled from the model's ownership state.

import 'dart:async';

import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/revoke_notice.dart';
import 'package:aethone/connection/smart_scorecard.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/android_vpn_model.dart';
import 'support/test_ports.dart';

/// This file's walks run off their own port offset (no other file binds it).
/// Drawn per test process (test/support/test_ports.dart): fixed offsets
/// collided across files running in parallel.
late final int _offset;
int get _port => 1819 + _offset;

const MethodChannel _noticeChannel = MethodChannel('test/revoke_lifecycle');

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

/// The notice's platform side: `showRevokeNotice` answers [showAnswer];
/// `clearStaleRevokeNotice` mirrors RevokeNotice.clearStale's native gate
/// (cancel only while AETHONE's session owns the VPN) unless [clearAnswer]
/// forces an answer.
class _NoticePlatform {
  _NoticePlatform(this.vpn, {this.showAnswer = 'posted'}) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_noticeChannel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'showRevokeNotice':
              if (showAnswer == 'posted') posted = true;
              return showAnswer;
            case 'clearStaleRevokeNotice':
              final owns = vpn.oursActive && vpn.owner == AndroidVpnModel.me;
              final answer = clearAnswer ?? (owns ? 'cleared' : 'kept');
              if (answer == 'cleared') posted = false;
              return answer;
          }
          return null;
        });
  }
  final AndroidVpnModel vpn;
  String showAnswer;
  String? clearAnswer;

  /// Whether a revoke notification (id 3) is on the shade.
  bool posted = false;
  final List<String> calls = [];
  int get shown => calls.where((c) => c == 'showRevokeNotice').length;
  int get clears => calls.where((c) => c == 'clearStaleRevokeNotice').length;
}

class _Rig {
  _Rig({
    required List<String> outcomes,
    bool auto = true,
    String showAnswer = 'posted',
  }) : core = ScriptedCore(_port, outcomes) {
    vpn.install();
    platform = _NoticePlatform(vpn, showAnswer: showAnswer);
    notice = RevokeNotice(
      channel: _noticeChannel,
      foreground: () => foreground,
      strings: () => AppStrings.forLocale('fa'),
      showInApp: (t, b) => inApp.add((t, b)),
    );
    adapter = PlatformEngineAdapter(
      coreFactory: () => core,
      iape: hub,
      scorecard: card,
      portOffset: _offset,
      statsInterval: const Duration(hours: 1),
      revokeNotice: notice,
    );
    adapter.events.listen(events.add);
    adapter.bind(
      _Config(
        selectedProtocol: auto ? ProtocolId.auto : ProtocolId.masque,
        protocolModeSmart: auto,
      ),
    );
  }

  final AndroidVpnModel vpn = AndroidVpnModel();
  final ScriptedCore core;
  late final _NoticePlatform platform;
  final IapeHub hub = IapeHub.memory();
  final SmartScorecard card = SmartScorecard();
  late final RevokeNotice notice;
  late final PlatformEngineAdapter adapter;
  bool foreground = false;
  final List<(String, String)> inApp = [];
  final List<EngineEvent> events = [];

  List<EngineStateChanged> get states =>
      events.whereType<EngineStateChanged>().toList();
  List<EngineStateChanged> get failures =>
      states.where((s) => s.state == VpnState.failed).toList();
  VpnState? get last => states.isEmpty ? null : states.last.state;

  Future<void> settle([int ms = 300]) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    await pumpEventQueue();
  }

  Future<void> until(bool Function() cond, {int maxMs = 30000}) async {
    final sw = Stopwatch()..start();
    while (!cond()) {
      if (sw.elapsedMilliseconds > maxMs) {
        fail(
          'condition not reached in $maxMs ms; states='
          '${states.map((s) => '${s.state.name}:${s.errorCode}').toList()}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> connected() async {
    await adapter.connect();
    await until(() => last == VpnState.connected);
  }

  /// Another VPN takes over the connected session; waits for the terminal
  /// revoke state and its cleanup.
  Future<void> takenOver({int failuresBefore = 0}) async {
    vpn.otherVpnTakesOver();
    await until(() => failures.length > failuresBefore);
    await settle(1200);
  }

  Future<void> dispose() async {
    await adapter.disconnect();
    await core.dispose();
  }
}

void main() {
  setUpAll(() async {
    _offset = await reservePortOffset();
  });
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel(engineChannelName), null);
    m.setMockMethodCallHandler(_noticeChannel, null);
  });

  group('issue 1 — the session ends once, as revoked (Dart)', () {
    test('A1. a revoke ends the session revoked: endedBy=revoked, ONE '
        'cleanup stop, no re-prepare', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.connected();
        final stopsBefore = r.vpn.stopReasons.length;
        final prepares = r.vpn.prepareCalls;
        await r.takenOver();
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.hub.diagnostics.current!.endedBy, 'revoked');
        expect(r.vpn.stopReasons.sublist(stopsBefore), [
          'user',
        ], reason: 'one full cleanup stop (no hold: another VPN owns it)');
        expect(r.vpn.prepareCalls, prepares, reason: 'no re-prepare');
        expect(r.vpn.takeoversByUs, 0);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('A2. duplicate revoke / down callbacks → no second cleanup, one '
        'failure, endedBy stays revoked', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.connected();
        final s = r.vpn.nativeSession;
        final stopsBefore = r.vpn.stopReasons.length;
        final cancelsBefore = r.core.cancelled.length;
        r.vpn.otherVpnTakesOver();
        r.vpn
          ..emitLater({
            'event': 'revoked',
            'session': s,
            'revocations': r.vpn.revocations,
          })
          ..emitLater({'event': 'down', 'reason': 'revoked', 'session': s})
          ..emitLater({
            'event': 'revoked',
            'session': s,
            'revocations': r.vpn.revocations,
          })
          ..emitLater({'event': 'down', 'reason': 'destroy', 'session': s});
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.failures.length, 1);
        expect(r.vpn.stopReasons.sublist(stopsBefore), [
          'user',
        ], reason: 'the cleanup stop ran once');
        expect(
          r.core.cancelled.length - cancelsBefore,
          1,
          reason: 'the core was cancelled once',
        );
        expect(r.hub.diagnostics.current!.endedBy, 'revoked');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('A3. revoke, then the service cleanup events (down user-stop / '
        'destroy) → endedBy revoked kept, no tunnelDown failure', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.connected();
        final s = r.vpn.nativeSession;
        await r.takenOver();
        await emitToDart({
          'event': 'down',
          'reason': 'user-stop',
          'session': s,
        });
        await emitToDart({'event': 'down', 'reason': 'destroy', 'session': s});
        await r.settle(800);
        expect(r.failures.length, 1);
        expect(
          r.failures.single.errorCode,
          'tunnelRevoked',
          reason: 'never re-labelled as a tunnel drop',
        );
        expect(r.hub.diagnostics.current!.endedBy, 'revoked');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('A4. revoke, then a late user Disconnect → endedBy not overwritten, '
        'no revoke notice for the disconnect', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.connected();
        await r.takenOver();
        final shown = r.platform.shown;
        final rec = r.hub.diagnostics.current!;
        await r.adapter.disconnect();
        await r.adapter.disconnect();
        await r.settle(500);
        expect(rec.endedBy, 'revoked');
        expect(rec.revokeReason, 'revoked');
        expect(r.platform.shown, shown, reason: 'a disconnect posts nothing');
        expect(r.vpn.prepareCalls, greaterThanOrEqualTo(0));
        expect(r.vpn.takeoversByUs, 0, reason: 'no retake');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('A5. a normal manual disconnect is a user stop: no revoke, no '
        'notice, no endedBy', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.connected();
        final stopsBefore = r.vpn.stopReasons.length;
        await r.adapter.disconnect();
        await r.settle(500);
        expect(r.vpn.stopReasons.sublist(stopsBefore), ['user']);
        expect(r.last, VpnState.disconnected);
        expect(r.failures, isEmpty);
        expect(r.hub.diagnostics.current?.endedBy, isNull);
        expect(r.platform.shown, 0);
        expect(r.inApp, isEmpty);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('A6. repeated manual disconnect is idempotent', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.connected();
        await Future.wait([
          r.adapter.disconnect(),
          r.adapter.disconnect(),
          r.adapter.disconnect(),
        ]);
        await r.adapter.disconnect();
        await r.settle(500);
        expect(r.last, VpnState.disconnected);
        expect(r.failures, isEmpty);
        expect(r.platform.shown, 0);
        expect(r.vpn.oursActive, isFalse);
        expect(r.vpn.stopReasons.every((s) => s == 'user'), isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('A7. a late revoke / down of an OLD session never touches the new '
        'session (no stop, no failure, no notice, no clear)', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.connected();
        final oldSession = r.vpn.nativeSession;
        await r.takenOver();
        final oldRevocations = r.vpn.revocations;
        await r.connected(); // the user's explicit new Connect
        final stopsBefore = r.vpn.stopReasons.length;
        final shown = r.platform.shown;
        final clears = r.platform.clears;
        await emitToDart({
          'event': 'revoked',
          'session': oldSession,
          'revocations': oldRevocations,
        });
        await emitToDart({
          'event': 'down',
          'reason': 'revoked',
          'session': oldSession,
        });
        await emitToDart({
          'event': 'down',
          'reason': 'destroy',
          'session': oldSession,
        });
        await r.settle(1000);
        expect(r.last, VpnState.connected);
        expect(r.failures.length, 1, reason: 'only the old session failed');
        expect(r.vpn.stopReasons.length, stopsBefore, reason: 'no stop');
        expect(r.vpn.oursActive, isTrue);
        expect(r.platform.shown, shown);
        expect(r.platform.clears, clears);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('issue 2 — the stale revoke notice after a new session', () {
    test(
      'B1. a second VPN takes over in the background → ONE notice',
      () async {
        final r = _Rig(outcomes: ['ok']);
        try {
          await r.connected();
          await r.takenOver();
          expect(r.platform.shown, 1);
          expect(r.platform.posted, isTrue);
          expect(r.platform.clears, 0, reason: 'nothing cleared on a revoke');
        } finally {
          await r.dispose();
        }
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );

    test(
      'B2. a reconnect that has only STARTED keeps the old notice',
      () async {
        final r = _Rig(outcomes: ['ok', 'hang']);
        try {
          await r.connected();
          await r.takenOver();
          unawaited(r.adapter.connect()); // the walk sits in its probe
          await r.until(
            () => r.last == VpnState.connecting || r.last == VpnState.starting,
          );
          await r.settle(800);
          expect(r.last, isNot(VpnState.connected));
          expect(
            r.platform.clears,
            0,
            reason: 'Starting / Connecting never clear the notice',
          );
          expect(r.platform.posted, isTrue);
        } finally {
          await r.dispose();
        }
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );

    test('B3. a reconnect that FAILS keeps the old notice (predictable), and '
        'a later successful session still clears it', () async {
      // Manual pick: the native start failure fails the attempt for real
      final r = _Rig(outcomes: ['ok', 'ok', 'ok'], auto: false);
      try {
        await r.connected();
        await r.takenOver();
        // a Manual reconnect whose tunnel start fails natively → failed
        r.vpn.failNextStart = 'start-threw:boom';
        await r.adapter.connect();
        await r.until(() => r.failures.length >= 2, maxMs: 40000);
        await r.settle(500);
        expect(r.platform.clears, 0, reason: 'a failed attempt clears nothing');
        expect(r.platform.posted, isTrue);
        expect(r.platform.shown, 1, reason: 'a failure is not a revoke');
        final n = r.notice.clearOutcomes.length;
        await r.connected();
        await r.until(() => r.notice.clearOutcomes.length > n);
        expect(r.notice.clearOutcomes.last, StaleNoticeOutcome.cleared);
        expect(r.platform.posted, isFalse);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('B4. a reconnect that SUCCEEDS clears the old notice once', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.connected();
        await r.takenOver();
        expect(r.platform.posted, isTrue);
        expect(r.notice.clearOutcomes, [
          StaleNoticeOutcome.nothingPending,
        ], reason: 'the first session had nothing to clear');
        await r.connected();
        await r.until(() => r.notice.clearOutcomes.length > 1);
        await r.settle(300);
        expect(r.platform.clears, 1);
        expect(r.notice.clearOutcomes, [
          StaleNoticeOutcome.nothingPending,
          StaleNoticeOutcome.cleared,
        ]);
        expect(r.platform.posted, isFalse);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('B5. the NEW session revoked → its own new notice is kept', () async {
      final r = _Rig(outcomes: ['ok', 'ok']);
      try {
        await r.connected();
        await r.takenOver();
        await r.connected();
        await r.until(() => r.notice.clearOutcomes.length > 1);
        expect(r.notice.clearOutcomes.last, StaleNoticeOutcome.cleared);
        await r.takenOver(failuresBefore: 1);
        expect(r.platform.shown, 2);
        expect(r.platform.posted, isTrue, reason: 'the new notice stays');
        final clears = r.platform.clears;
        // a late transient "connected" of the revoked session clears nothing
        expect(
          await r.notice.clearStale(Object()),
          isNot(StaleNoticeOutcome.cleared),
        );
        await r.settle(300);
        expect(r.platform.posted, isTrue);
        expect(
          r.platform.clears,
          clears + 1,
          reason: 'asked, but the native gate refused (no owner)',
        );
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test(
      'B6. a manual disconnect creates no revoke notice and clears none',
      () async {
        final r = _Rig(outcomes: ['ok']);
        try {
          await r.connected();
          await r.adapter.disconnect();
          await r.settle(500);
          expect(r.platform.shown, 0);
          expect(r.platform.clears, 0);
        } finally {
          await r.dispose();
        }
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );

    test('B7. notifications off: connect, revoke, reconnect and cleanup run '
        'without error and without any clear call', () async {
      final r = _Rig(outcomes: ['ok', 'ok'], showAnswer: 'notifications-off');
      try {
        await r.connected();
        await r.takenOver();
        expect(r.notice.outcomes, [RevokeNoticeOutcome.notificationsOff]);
        await r.connected();
        await r.settle(500);
        expect(r.last, VpnState.connected);
        expect(r.platform.clears, 0, reason: 'nothing was posted');
        expect(
          r.notice.clearOutcomes,
          everyElement(StaleNoticeOutcome.nothingPending),
        );
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('issue 2 — RevokeNotice.clearStale unit', () {
    test('C1. nothing posted → no platform call', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_noticeChannel, (c) async {
            calls.add(c.method);
            return 'cleared';
          });
      final n = RevokeNotice(
        channel: _noticeChannel,
        foreground: () => false,
        strings: () => AppStrings.forLocale('en'),
      );
      expect(await n.clearStale(Object()), StaleNoticeOutcome.nothingPending);
      expect(calls, isEmpty);
    });

    test('C2. the session whose notice was posted never clears it; a newer '
        'one does; a failing platform is swallowed', () async {
      var answer = 'cleared';
      var throws = false;
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_noticeChannel, (c) async {
            calls.add(c.method);
            if (throws) throw PlatformException(code: 'boom');
            return c.method == 'showRevokeNotice' ? 'posted' : answer;
          });
      final n = RevokeNotice(
        channel: _noticeChannel,
        foreground: () => false,
        strings: () => AppStrings.forLocale('en'),
      );
      final old = Object();
      expect(await n.notify(old), RevokeNoticeOutcome.posted);
      expect(await n.clearStale(old), StaleNoticeOutcome.ownSession);
      expect(calls, ['showRevokeNotice']);
      throws = true;
      expect(await n.clearStale(Object()), StaleNoticeOutcome.failed);
      throws = false;
      answer = 'kept';
      expect(await n.clearStale(Object()), StaleNoticeOutcome.kept);
      answer = 'cleared';
      expect(await n.clearStale(Object()), StaleNoticeOutcome.cleared);
      expect(
        await n.clearStale(Object()),
        StaleNoticeOutcome.nothingPending,
        reason: 'cleared once',
      );
    });

    test('C3. an in-app (foreground) notice leaves nothing to clear', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_noticeChannel, (c) async {
            calls.add(c.method);
            return 'cleared';
          });
      final n = RevokeNotice(
        channel: _noticeChannel,
        foreground: () => true,
        strings: () => AppStrings.forLocale('en'),
        showInApp: (_, _) {},
      );
      expect(await n.notify(Object()), RevokeNoticeOutcome.inApp);
      expect(await n.clearStale(Object()), StaleNoticeOutcome.nothingPending);
      expect(calls, isEmpty);
    });
  });
}
