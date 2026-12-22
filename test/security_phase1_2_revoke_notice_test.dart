// Phase 1.2 × IAPE — decision 4 (2026-12-15): the user notice after a
// VPN revoke. One notice per session; in-app in the foreground, an Android
// notification in the background; nothing for duplicate callbacks, stale
// sessions or a manual disconnect; no permission request at revoke time;
// the security cleanup and the core stop are never disturbed; the notice
// never reconnects anything.
//
// The adapter tests run the REAL PlatformEngineAdapter against
// [AndroidVpnModel] (the same device model as the revocation suite); the
// notice's platform side runs on its own mock channel so every call it
// makes is visible.

import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/desktop_window.dart' show appNavigatorKey;
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/revoke_notice.dart';
import 'package:aethone/connection/smart_scorecard.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/android_vpn_model.dart';
import 'support/test_ports.dart';

/// This file's walks run off the pinned port map (no other file binds it).
/// Drawn per test process (test/support/test_ports.dart): fixed offsets
/// collided across files running in parallel.
late final int _offset;
int get _port => 1819 + _offset;

const MethodChannel _noticeChannel = MethodChannel('test/revoke_notice');

const String _faTitle = 'اتصال VPN متوقف شد';
const String _faBody =
    'مالکیت اتصال VPN تغییر کرده است. برای اتصال مجدد، ایتن را باز کنید و دوباره دکمهٔ اتصال را بزنید.';

const String _faChannelName = 'هشدارهای اتصال VPN';
const String _faChannelDescription =
    'یک بار نمایش داده می‌شود وقتی اندروید VPN ایتن را متوقف کند (برنامهٔ VPN دیگر یا تنظیمات). جدا از اعلان تونل در حال اجرا.';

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

/// The notice's platform side: records every call, answers [answer].
class _NoticePlatform {
  _NoticePlatform({this.answer = 'posted', this.throws = false}) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_noticeChannel, (call) async {
      calls.add(call);
      if (throws) throw PlatformException(code: 'boom');
      return answer;
    });
  }
  String answer;
  bool throws;
  final List<MethodCall> calls = [];
  List<MethodCall> get shown =>
      calls.where((c) => c.method == 'showRevokeNotice').toList();
}

class _Rig {
  _Rig({
    required List<String> outcomes,
    bool auto = true,
    this.foreground = true,
    String answer = 'posted',
    bool throws = false,
  })  : core = ScriptedCore(_port, outcomes),
        platform = _NoticePlatform(answer: answer, throws: throws) {
    vpn.install();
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
    adapter.bind(_Config(
      selectedProtocol: auto ? ProtocolId.auto : ProtocolId.masque,
      protocolModeSmart: auto,
    ));
  }

  final AndroidVpnModel vpn = AndroidVpnModel();
  final ScriptedCore core;
  final _NoticePlatform platform;
  final IapeHub hub = IapeHub.memory();
  final SmartScorecard card = SmartScorecard();
  late final RevokeNotice notice;
  late final PlatformEngineAdapter adapter;
  bool foreground;
  final List<(String, String)> inApp = [];
  final List<EngineEvent> events = [];

  List<EngineStateChanged> get states =>
      events.whereType<EngineStateChanged>().toList();
  List<EngineStateChanged> get failures =>
      states.where((s) => s.state == VpnState.failed).toList();
  VpnState? get last => states.isEmpty ? null : states.last.state;

  /// Every user-visible notice so far (in-app + posted notifications).
  int get notices => inApp.length + platform.shown.length;

  Future<void> settle([int ms = 300]) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    await pumpEventQueue();
  }

  Future<void> until(bool Function() cond, {int maxMs = 30000}) async {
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

  /// The security cleanup ran to the end: terminal revoke state, the core
  /// cancelled, AETHONE holds nothing, nothing re-prepared since [prepares].
  void expectCleanupDone({required int prepares, required int startsBefore}) {
    expect(failures.last.errorCode, 'tunnelRevoked');
    expect(last, VpnState.failed);
    expect(core.cancelled, isNotEmpty, reason: 'the core was stopped');
    expect(vpn.oursActive, isFalse);
    expect(vpn.takeoversByUs, 0, reason: 'no retake');
    expect(vpn.prepareCalls, prepares, reason: 'no prepare() after the revoke');
    expect(vpn.startRequests, startsBefore, reason: 'no startVpn after it');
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

  group('decision 4 — the revoke notice (adapter, real walk)', () {
    test('N1. foreground: a revoke of the connected session shows ONE in-app '
        'message (fa text) and no system notification', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.connected();
        final prepares = r.vpn.prepareCalls;
        final starts = r.vpn.startRequests;
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1200);
        expect(r.inApp, [(_faTitle, _faBody)]);
        expect(r.platform.calls, isEmpty, reason: 'no Android notification');
        expect(r.notice.outcomes, [RevokeNoticeOutcome.inApp]);
        r.expectCleanupDone(prepares: prepares, startsBefore: starts);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('N2. background: ONE Android notification with the localized text; '
        'no in-app message; the notice never reconnects', () async {
      final r = _Rig(outcomes: ['ok', 'ok'], foreground: false);
      try {
        await r.connected();
        final prepares = r.vpn.prepareCalls;
        final starts = r.vpn.startRequests;
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.platform.shown.length, 1);
        expect(r.platform.shown.single.arguments, {
          'title': _faTitle,
          'body': _faBody,
          // decision 3 (v2): the revoke channel's localized name/description
          'channelName': _faChannelName,
          'channelDescription': _faChannelDescription,
        });
        expect(r.inApp, isEmpty);
        expect(r.notice.outcomes, [RevokeNoticeOutcome.posted]);
        r.expectCleanupDone(prepares: prepares, startsBefore: starts);
        expect(r.core.starts, 1, reason: 'no automatic connect after it');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('N3. background without notification permission: nothing shown, '
        'nothing requested, the cleanup and the core stop complete', () async {
      final r = _Rig(
          outcomes: ['ok'], foreground: false, answer: 'notifications-off');
      try {
        await r.connected();
        final prepares = r.vpn.prepareCalls;
        final starts = r.vpn.startRequests;
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.platform.calls.map((c) => c.method).toList(),
            ['showRevokeNotice'],
            reason: 'one attempt, never a permission request');
        expect(r.vpn.calls.where((m) => m.toLowerCase().contains('permission')),
            isEmpty, reason: 'no notification-permission request on the engine channel');
        expect(r.notice.outcomes, [RevokeNoticeOutcome.notificationsOff]);
        expect(r.inApp, isEmpty);
        r.expectCleanupDone(prepares: prepares, startsBefore: starts);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('N3b. a failing notification platform never disturbs the cleanup',
        () async {
      final r = _Rig(outcomes: ['ok'], foreground: false, throws: true);
      try {
        await r.connected();
        final prepares = r.vpn.prepareCalls;
        final starts = r.vpn.startRequests;
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.notice.outcomes, [RevokeNoticeOutcome.failed]);
        r.expectCleanupDone(prepares: prepares, startsBefore: starts);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('N4. repeated revoke / down callbacks of one session → ONE notice; '
        'the next session\'s own revoke gets its own single notice', () async {
      final r = _Rig(outcomes: ['ok', 'ok'], foreground: false);
      try {
        await r.connected();
        final s = r.vpn.nativeSession;
        r.vpn.otherVpnTakesOver();
        r.vpn
          ..emitLater({'event': 'revoked', 'session': s, 'revocations': r.vpn.revocations})
          ..emitLater({'event': 'down', 'reason': 'revoked', 'session': s})
          ..emitLater({'event': 'revoked', 'session': s, 'revocations': r.vpn.revocations})
          ..emitLater({'event': 'down', 'reason': 'destroy', 'session': s});
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.failures.length, 1);
        expect(r.notices, 1, reason: 'one notice per session');
        // an explicit new Connect (the user's choice) → a new session
        await r.connected();
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.length == 2);
        await r.settle(1200);
        expect(r.notices, 2, reason: 'exactly one for the second session');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('N5. a normal (manual) disconnect shows no revoke notice — not even '
        'when a late revoke / down of that session arrives after it', () async {
      final r = _Rig(outcomes: ['ok'], foreground: false);
      try {
        await r.connected();
        final s = r.vpn.nativeSession;
        await r.adapter.disconnect();
        await r.settle(500);
        await emitToDart(
            {'event': 'revoked', 'session': s, 'revocations': r.vpn.revocations + 1});
        await emitToDart({'event': 'down', 'reason': 'revoked', 'session': s});
        await r.settle(800);
        expect(r.notices, 0);
        expect(r.notice.outcomes, isEmpty);
        expect(r.failures, isEmpty);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('N5b. foreground manual disconnect: no in-app revoke message either',
        () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.connected();
        await r.adapter.disconnect();
        await r.settle(800);
        expect(r.inApp, isEmpty);
        expect(r.platform.calls, isEmpty);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('N6. a stale revoke of an OLD session after a new Connect shows no '
        'notice for the live session', () async {
      final r = _Rig(outcomes: ['ok', 'ok'], foreground: false);
      try {
        await r.connected();
        r.vpn.holdRevokeEvents = true;
        r.vpn.otherVpnTakesOver();
        final staleRevoke = r.vpn.heldEvents.single;
        r.vpn
          ..holdRevokeEvents = false
          ..heldEvents.clear();
        await emitToDart(staleRevoke);
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(800);
        expect(r.notices, 1);
        await r.connected();
        await emitToDart(staleRevoke); // late duplicate of the old session
        await r.settle(1000);
        expect(r.last, VpnState.connected);
        expect(r.notices, 1, reason: 'the stale event produced nothing');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  // Decision 4 (v2, 2026-12-15) — WHEN a notice is due: only when Android
  // took the VPN from a live session / walk of the current intent. Never
  // for a first-dialog Deny/Cancel, a user disconnect, or another failure
  // that merely looks alike (same state `failed`, a similar kind).
  group('decision 4 (v2) — the notice matrix', () {
    test('M1. Deny on the FIRST consent dialog (background, Auto): '
        'vpnPermissionDenied, no notice', () async {
      final r = _Rig(outcomes: ['ok'], foreground: false);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogAnswer = false;
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(800);
        expect(r.failures.single.errorCode, 'vpnPermissionDenied');
        expect(r.notices, 0);
        expect(r.notice.outcomes, isEmpty);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('M2. Cancel on the FIRST consent dialog (foreground, Manual): no '
        'in-app message, no notification', () async {
      final r = _Rig(outcomes: ['ok'], auto: false);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogAnswer = null; // the user has not answered yet
        final done = r.adapter.connect();
        await r.until(() => r.vpn.dialogOpen);
        r.vpn.answerDialogNow(false); // Cancel = RESULT_CANCELED
        await done;
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(800);
        expect(r.failures.single.errorCode, 'vpnPermissionDenied');
        expect(r.inApp, isEmpty);
        expect(r.platform.calls, isEmpty);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('M3. the user presses Disconnect while the FIRST consent dialog is '
        'up: no notice', () async {
      final r = _Rig(outcomes: ['ok'], foreground: false);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogAnswer = null;
        final done = r.adapter.connect();
        await r.until(() => r.vpn.dialogOpen);
        await r.adapter.disconnect();
        await done;
        await r.settle(800);
        expect(r.notices, 0);
        expect(r.notice.outcomes, isEmpty);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('M4. VPN disconnected from Android Settings during an active '
        'connection (background): ONE notification, tunnelRevoked', () async {
      final r = _Rig(outcomes: ['ok'], foreground: false);
      try {
        await r.connected();
        final prepares = r.vpn.prepareCalls;
        final starts = r.vpn.startRequests;
        r.vpn.settingsDisconnect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1200);
        expect(r.platform.shown.length, 1);
        expect(r.notice.outcomes, [RevokeNoticeOutcome.posted]);
        r.expectCleanupDone(prepares: prepares, startsBefore: starts);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('M5. consent withdrawn in Settings during an active connection '
        '(foreground): ONE in-app message', () async {
      final r = _Rig(outcomes: ['ok']);
      try {
        await r.connected();
        r.vpn.consentWithdrawn();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1200);
        expect(r.inApp, [(_faTitle, _faBody)]);
        expect(r.platform.calls, isEmpty);
        expect(r.failures.single.errorCode, isNot('vpnPermissionDenied'));
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('M6. another VPN takes over while the Auto walk waits for its '
        'tunnel (active connect, never connected): ONE notice, '
        'vpnConsentLost (not vpnPermissionDenied)', () async {
      final r = _Rig(outcomes: ['ok', 'ok'], foreground: false);
      try {
        r.vpn.upDelay = const Duration(milliseconds: 1500);
        final done = r.adapter.connect();
        await r.until(() => r.vpn.startRequests == 1);
        r.vpn.otherVpnTakesOver();
        await done;
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1500);
        expect(r.failures.single.errorCode, 'vpnConsentLost');
        expect(r.states.where((s) => s.state == VpnState.connected), isEmpty);
        expect(r.notices, 1);
        expect(r.notice.outcomes, [RevokeNoticeOutcome.posted]);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('M7. revoke between two candidates of the Auto walk (consent '
        'withdrawn): ONE notice', () async {
      final r = _Rig(outcomes: ['dead', 'ok'], foreground: false);
      try {
        var hit = false;
        r.vpn.onStop = (reason) {
          if (reason == 'reconnect' && !hit && r.vpn.holdUp) {
            hit = true;
            r.vpn.consentWithdrawn();
          }
        };
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(1200);
        expect(hit, isTrue, reason: 'the revoke landed mid-walk');
        expect(r.failures.single.errorCode, 'tunnelRevoked');
        expect(r.notices, 1);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('M8. a native start failure (not ownership) in a Manual connect: '
        'failed, but no revoke notice', () async {
      final r = _Rig(outcomes: ['ok'], auto: false, foreground: false);
      try {
        r.vpn.failNextStart = 'start-threw:boom';
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(800);
        expect(r.failures.last.errorCode, isNot('tunnelRevoked'));
        expect(r.failures.last.errorCode, isNot('vpnConsentLost'));
        expect(r.notices, 0);
        expect(r.notice.outcomes, isEmpty);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('M9. the tunnel service dies (down destroy) while connected: '
        'tunnelDown, but no revoke notice', () async {
      final r = _Rig(outcomes: ['ok', 'ok'], foreground: false);
      try {
        await r.connected();
        r.vpn.sessionUp = false;
        await emitToDart({'event': 'down', 'reason': 'destroy',
            'session': r.vpn.nativeSession});
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(800);
        expect(r.failures.first.errorCode, 'tunnelDown');
        expect(r.notices, 0);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('M10. Deny on the first dialog, then a later connected session is '
        'revoked: exactly ONE notice (for the revoke only)', () async {
      final r = _Rig(outcomes: ['ok', 'ok'], foreground: false);
      try {
        r.vpn
          ..consented.remove(AndroidVpnModel.me)
          ..dialogAnswer = false;
        await r.adapter.connect();
        await r.until(() => r.failures.isNotEmpty);
        await r.settle(500);
        expect(r.notices, 0);
        r.vpn.dialogAnswer = true;
        await r.connected();
        r.vpn.otherVpnTakesOver();
        await r.until(() => r.failures.length == 2);
        await r.settle(1200);
        expect(r.failures.map((f) => f.errorCode).toList(),
            ['vpnPermissionDenied', 'tunnelRevoked']);
        expect(r.notices, 1);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('decision 4 — RevokeNotice unit', () {
    test('U1. one notice per session key (identity); a new key notifies again',
        () async {
      final calls = <String>[];
      final n = RevokeNotice(
        foreground: () => true,
        strings: () => AppStrings.forLocale('en'),
        showInApp: (t, _) => calls.add(t),
      );
      final a = Object(), b = Object();
      expect(await n.notify(a), RevokeNoticeOutcome.inApp);
      expect(await n.notify(a), RevokeNoticeOutcome.duplicate);
      expect(await n.notify(b), RevokeNoticeOutcome.inApp);
      expect(calls, ['VPN connection stopped', 'VPN connection stopped']);
    });

    test('U2. a missing native half (MissingPlugin) is swallowed', () async {
      final n = RevokeNotice(
        channel: const MethodChannel('test/revoke_notice_unbound'),
        foreground: () => false,
        strings: () => AppStrings.forLocale('en'),
      );
      expect(await n.notify(Object()), RevokeNoticeOutcome.failed);
    });

    test('U3. all five locales carry their own non-empty title and body', () {
      final seen = <String>{};
      for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final t = AppStrings.forLocale(l);
        expect(t.revokeNoticeTitle, isNotEmpty, reason: l);
        expect(t.revokeNoticeBody, isNotEmpty, reason: l);
        seen.add(t.revokeNoticeTitle);
      }
      expect(seen.length, 5, reason: 'no locale falls back to another');
      expect(AppStrings.forLocale('fa').revokeNoticeTitle, _faTitle);
      expect(AppStrings.forLocale('fa').revokeNoticeBody, _faBody);
    });

    test('U5. decision 3 (v2): the revoke channel name/description exist in '
        'all five locales, each its own (fa exact)', () {
      final names = <String>{};
      for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final t = AppStrings.forLocale(l);
        expect(t.revokeChannelName, isNotEmpty, reason: l);
        expect(t.revokeChannelDescription, isNotEmpty, reason: l);
        expect(t.revokeChannelName, isNot(t.revokeNoticeTitle), reason: l);
        names.add(t.revokeChannelName);
      }
      expect(names.length, 5, reason: 'no locale falls back to another');
      expect(AppStrings.forLocale('fa').revokeChannelName, _faChannelName);
    });

    test('U6. decision 3 (v2): the background notice hands the channel its '
        'localized name; the call carries no permission request', () async {
      final p = _NoticePlatform();
      final n = RevokeNotice(
        channel: _noticeChannel,
        foreground: () => false,
        strings: () => AppStrings.forLocale('en'),
      );
      expect(await n.notify(Object()), RevokeNoticeOutcome.posted);
      expect(p.calls.map((c) => c.method).toList(), ['showRevokeNotice']);
      final args = p.calls.single.arguments as Map;
      expect(args['channelName'], 'VPN connection alerts');
      expect(args['channelDescription'], isNotEmpty);
      expect(args.keys.toSet(),
          {'title', 'body', 'channelName', 'channelDescription'});
    });

    testWidgets('U4. foreground default surface: a SnackBar on the root '
        'ScaffoldMessenger (the app\'s navigator key)', (tester) async {
      await tester.pumpWidget(MaterialApp(
        navigatorKey: appNavigatorKey,
        home: const Scaffold(body: SizedBox()),
      ));
      final n = RevokeNotice(
        foreground: () => true,
        strings: () => AppStrings.forLocale('fa'),
      );
      await tester.runAsync(() => n.notify(Object()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining(_faTitle), findsOneWidget);
      expect(find.textContaining(_faBody), findsOneWidget);
      expect(n.lastInApp.value, (_faTitle, _faBody));
    });
  });
}
