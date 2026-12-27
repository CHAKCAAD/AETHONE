// Telegram Proxy (Windows) — the redesigned settings sub-page:
//  * the hero: one state per runner state (words, tone, glyph, sentence)
//    with ONE primary action and the single master switch;
//  * «Connect Telegram»: open / copy link / the 1-2-3 manual values, the
//    dd-secret masked until «Show» and fetched only then;
//  * the port: 1443 by default, the «Change port» dialog (1024–65535, a
//    busy-port hint, «Reset to 1443», Esc), reset from the page;
//  * the data usage (the SDM limit flow for the proxy's app id, the paused
//    state and its release), the Data Manager link;
//  * «Advanced» (folded): recovery + retry countdown, restart, regenerate
//    (confirmed), diagnostics, the log viewer (filter, empty states, copy);
//  * the loading skeleton, the load error + retry, a runner without the
//    methods, live events, desktop shortcuts and keyboard activation;
//  * RTL (fa), semantics, 48 dp targets, and a render matrix of the five
//    languages × light / dark × 320 / 402 / 1280 / 1920 px;
//  * the category row being Windows-only (Android untouched).
import 'dart:async';
import 'dart:convert';

import 'package:aethone/app.dart';
import 'package:aethone/connection/auto_start_controller.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/telegram_proxy_client.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/desktop_frame.dart';
import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:aethone/features/settings/settings_controls.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/settings/subpage_frame.dart';
import 'package:aethone/features/settings/telegram_proxy_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/cupertino.dart' show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _ch = MethodChannel('aethone/engine');
const _secret = '00112233445566778899aabbccddeeff';
const _tgp = 'c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe';
const _mb = 1024 * 1024;

Map<String, Object?> _status({
  bool enabled = true,
  String state = 'running',
  String upstream = 'ok',
  String client = 'idle',
  bool quotaBlocked = false,
  String lastError = '',
  int port = 1443,
  int? configPort = 1443,
  int up = 0,
  int down = 0,
  int pid = 77,
  int ifIndex = 12,
}) =>
    {
      'enabled': enabled,
      'state': state,
      'port': port,
      'configPort': ?configPort,
      'link': '',
      'linkHttps': '',
      'pid': pid,
      'lastError': lastError,
      'lastLine': 'ws pool ready',
      'upstream': upstream,
      'client': client,
      'statsUp': up,
      'statsDown': down,
      'restarts': 2,
      'ifIndex': ifIndex,
      'quotaBlocked': quotaBlocked,
      'appId': _tgp,
      'version': '1.12.0+aethone.1',
    };

Map<String, dynamic> _sdmState({List<Map<String, dynamic>> rules = const [], bool blocked = false}) => {
      'ready': true,
      'generation': 1,
      'path': 'off',
      'dataState': 'ok',
      'switches': {'enforce': true},
      'rules': rules,
      'apps': [
        {'app': _tgp, 'kind': 'telegram-proxy', 'block': blocked, 'wouldBlock': false, 'reasons': <String>[]},
      ],
      'grants': const [],
      'exempt': const [],
      'scope': [if (rules.isNotEmpty) _tgp],
      'engine': const {},
    };

Map<String, dynamic> _rule({int used = 90 * _mb}) => {
      'id': 'tg1',
      'app': _tgp,
      'limit': 100 * _mb,
      'period': 'DAILY',
      'net': 'ANY',
      'cost': 'ANY',
      'action': 'BLOCK',
      'enabled': true,
      'thresholds': [80, 100],
      'status': {'state': 'NEAR', 'used': used, 'quality': 'exact', 'effLimit': 100 * _mb},
    };

class _Engine extends EngineNotWiredAdapter {}

/// The app's tk seam (lib/app.dart): flutter_localizations ships no
/// Turkmen, so tk gets the default Material / Cupertino / Widgets texts.
class _TkMaterial extends LocalizationsDelegate<MaterialLocalizations> {
  const _TkMaterial();
  @override
  bool isSupported(Locale l) => l.languageCode == 'tk';
  @override
  Future<MaterialLocalizations> load(Locale l) => DefaultMaterialLocalizations.load(l);
  @override
  bool shouldReload(_TkMaterial old) => false;
}

class _TkCupertino extends LocalizationsDelegate<CupertinoLocalizations> {
  const _TkCupertino();
  @override
  bool isSupported(Locale l) => l.languageCode == 'tk';
  @override
  Future<CupertinoLocalizations> load(Locale l) => DefaultCupertinoLocalizations.load(l);
  @override
  bool shouldReload(_TkCupertino old) => false;
}

class _TkWidgets extends LocalizationsDelegate<WidgetsLocalizations> {
  const _TkWidgets();
  @override
  bool isSupported(Locale l) => l.languageCode == 'tk';
  @override
  Future<WidgetsLocalizations> load(Locale l) => DefaultWidgetsLocalizations.load(l);
  @override
  bool shouldReload(_TkWidgets old) => false;
}

/// The OS login entry, in memory.
class _FakeAutoStart implements AutoStartBackend {
  bool enabled = false;
  bool fail = false;
  Completer<void>? gate;
  final writes = <bool>[];

  @override
  Future<bool> status() async => enabled;

  @override
  Future<void> write(bool v) async {
    writes.add(v);
    if (gate != null) await gate!.future;
    if (fail) throw PlatformException(code: 'denied', message: 'registry write refused');
    enabled = v;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late Map<String, Object?> status;
  late Map<String, dynamic> sdm;
  late bool tgpMethods;
  late List<String> logLines;
  Completer<void>? statusGate;
  String? clipboard;

  setUp(() {
    calls.clear();
    status = _status();
    sdm = _sdmState();
    tgpMethods = true;
    logLines = ['line one', 'ERROR upstream handshake failed', 'line three'];
    statusGate = null;
    clipboard = null;
    messenger.setMockMethodCallHandler(_ch, (c) async {
      calls.add(c);
      if (c.method.startsWith('tgProxy') && !tgpMethods) throw MissingPluginException();
      switch (c.method) {
        case 'tgProxyStatus':
          if (statusGate != null) await statusGate!.future;
          return status;
        case 'tgProxyRestart':
          return status;
        case 'tgProxySetEnabled':
          final on = (c.arguments as Map)['enabled'] == true;
          status = {...status, 'enabled': on, 'state': on ? 'starting' : 'off'};
          return status;
        case 'tgProxyConfig':
          final p = (c.arguments as Map)['port'];
          if (p is int) status = {...status, 'configPort': p, 'port': p};
          return status;
        case 'tgProxySecret':
          return {'secret': _secret};
        case 'tgProxyOpenTelegram':
          return {'ok': true};
        case 'tgProxyReadLog':
          return {'lines': logLines};
        case 'sdmTgProxyAppId':
          return jsonEncode({'appId': _tgp});
        case 'sdmQuotaState':
          return jsonEncode(sdm);
        case 'sdmOverview':
          return jsonEncode({
            'overview': {
              'total': {'quality': 'exact', 'total': 10 * _mb},
              'apps': [
                {'app': _tgp, 'kind': 'telegram-proxy', 'usage': {'quality': 'exact', 'up': _mb, 'down': 4 * _mb, 'total': 5 * _mb}},
              ],
            },
          });
        case 'sdmUpsertRule':
          sdm = _sdmState(rules: [_rule()]);
          return jsonEncode(sdm);
        case 'sdmSetScope':
        case 'sdmGrant':
          return jsonEncode(sdm);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') clipboard = (c.arguments as Map)['text'] as String?;
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_ch, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Widget app(Widget home, {String locale = 'en'}) => MaterialApp(
        locale: Locale(locale),
        supportedLocales: AethoneApp.supportedLocales,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          _TkMaterial(),
          _TkWidgets(),
          _TkCupertino(),
        ],
        home: home,
      );

  Future<void> settle(WidgetTester t, [int n = 20]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  TelegramProxySettingsPage page({
    AutoStartController? auto,
    Future<bool> Function(int)? busy,
    DateTime Function()? clock,
  }) =>
      TelegramProxySettingsPage(
        store: ConnectionStore(engine: _Engine()),
        client: TelegramProxyClient(channel: _ch, supportedOverride: true),
        sdm: SdmWinClient(channel: _ch, supportedOverride: true),
        autoStart: auto ?? AutoStartController(backend: _FakeAutoStart(), supportedOverride: true),
        portBusy: busy ?? (_) async => false,
        clock: clock,
        pollEvery: null,
      );

  Future<void> pumpPage(
    WidgetTester t, {
    String locale = 'en',
    double width = 402,
    AutoStartController? auto,
    Future<bool> Function(int)? busy,
    DateTime Function()? clock,
  }) async {
    t.view.physicalSize = Size(width, 9000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    // a fresh page per pump (a re-pump with a new status starts over)
    await t.pumpWidget(app(KeyedSubtree(key: UniqueKey(), child: page(auto: auto, busy: busy, clock: clock)), locale: locale));
    await settle(t);
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t, 10);
  }

  String text(WidgetTester t, String key) {
    final w = t.widget(find.byKey(ValueKey<String>(key)));
    return w is SelectableText ? w.data! : (w as Text).data!;
  }

  Future<void> openAdvanced(WidgetTester t) async {
    await tap(t, find.byKey(const ValueKey('tgp-advanced-toggle')));
    await settle(t);
  }

  final en = AppStrings.forLocale('en');

  // ---- connect Telegram ------------------------------------------------------

  testWidgets('the secret is masked by default and fetched only on «Show»', (t) async {
    await pumpPage(t);
    expect(text(t, 'tgp-secret-text'), isNot(contains(_secret)));
    expect(text(t, 'tgp-secret-text'), startsWith('dd••'));
    expect(text(t, 'tgp-link-text'), isNot(contains(_secret)));
    expect(calls.where((c) => c.method == 'tgProxySecret'), isEmpty);
    expect(find.byKey(const ValueKey('tgp-secret-hidden')), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('tgp-secret-toggle')));
    expect(text(t, 'tgp-secret-text'), 'dd$_secret');
    expect(calls.where((c) => c.method == 'tgProxySecret').length, 1);
    await tap(t, find.byKey(const ValueKey('tgp-secret-toggle')));
    expect(text(t, 'tgp-secret-text'), isNot(contains(_secret)));
  });

  testWidgets('copy link builds the tg:// link; copy secret copies the dd-secret; server / port copy', (t) async {
    await pumpPage(t);
    await tap(t, find.byKey(const ValueKey('tgp-copy-link')));
    expect(clipboard, 'tg://proxy?server=127.0.0.1&port=1443&secret=dd$_secret');
    expect(find.text('Link copied'), findsOneWidget);
    // the secret is still not shown on screen
    expect(text(t, 'tgp-secret-text'), isNot(contains(_secret)));
    await t.pump(const Duration(seconds: 5));
    await tap(t, find.byKey(const ValueKey('tgp-secret-copy')));
    expect(clipboard, 'dd$_secret');
    await tap(t, find.byKey(const ValueKey('tgp-copy-server')));
    expect(clipboard, '127.0.0.1');
    await tap(t, find.byKey(const ValueKey('tgp-copy-port')));
    expect(clipboard, '1443');
  });

  testWidgets('«Open in Telegram» calls the runner; off says to turn it on first', (t) async {
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-connect-off')), findsNothing);
    await tap(t, find.byKey(const ValueKey('tgp-open-telegram')));
    expect(calls.where((c) => c.method == 'tgProxyOpenTelegram').length, 1);
    status = _status(enabled: false, state: 'off');
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-connect-off')), findsOneWidget);
  });

  testWidgets('the manual steps show the three numbered steps with 127.0.0.1 and the port', (t) async {
    await pumpPage(t);
    expect(find.text(en.tgpStep1), findsOneWidget);
    expect(find.text(en.tgpStep2), findsOneWidget);
    expect(find.text(en.tgpStep3), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('tgp-val-server')), matching: find.text('127.0.0.1')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('tgp-val-port')), matching: find.text('1443')), findsOneWidget);
  });

  // ---- hero: the state matrix -------------------------------------------------

  group('hero state matrix', () {
    // state map → (headline, primary action label or null, master switch)
    final cases = <String, (Map<String, Object?>, String, String?, bool)>{
      'off': (_status(enabled: false, state: 'off'), en.tgpChipOff, en.tgpActTurnOn, false),
      'starting': (_status(state: 'starting'), en.tgpChipStarting, null, true),
      'running, waiting for Telegram': (_status(), en.tgpChipRunning, en.tgpOpenTelegram, true),
      // one snapshot proves no traffic: Telegram attached = checking, a
      // failing flag just seen = checking (never «connected» / «unreachable»)
      'Telegram attached, nothing proven yet': (_status(client: 'connected', down: 9 * _mb), en.tgpChipChecking, null, true),
      'upstream just started failing': (_status(client: 'connected', upstream: 'failing'), en.tgpChipChecking, null, true),
      'native degraded, just seen': (_status(state: 'degraded'), en.tgpChipChecking, null, true),
      'used earlier in this run, quiet now': (_status(down: 9 * _mb), en.tgpChipQuiet, null, true),
      // no data-limit UI on Windows (S3.12): the state is named, no action, no explanation
      'blocked by the data limit': (_status(state: 'blocked', quotaBlocked: true), en.tgpChipBlocked, null, true),
      'port conflict': (_status(state: 'port-conflict', lastError: 'bind failed'), en.tgpChipPortConflict, en.tgpActChangePort, true),
      'crashed': (_status(state: 'crashed'), en.tgpChipCrashed, en.tgpActRestart, true),
      'missing binary': (_status(state: 'missing-binary'), en.tgpChipMissing, en.tgpActViewLog, true),
      'unknown': (_status(state: 'weird-new-state'), en.tgpChipUnknown, en.tgpActRefresh, true),
    };
    cases.forEach((name, c) {
      testWidgets(name, (t) async {
        status = c.$1;
        await pumpPage(t);
        expect(text(t, 'tgp-chip'), c.$2);
        expect(find.byKey(const ValueKey('tgp-hero-desc')),
            text(t, 'tgp-chip') == en.tgpChipBlocked ? findsNothing : findsOneWidget);
        final primary = find.byKey(const ValueKey('tgp-primary'));
        if (c.$3 == null) {
          expect(primary, findsNothing);
        } else {
          expect(find.descendant(of: primary, matching: find.text(c.$3!)), findsOneWidget);
        }
        expect(find.byKey(const ValueKey('toggle-tgp-enable')), c.$4 ? findsOneWidget : findsNothing);
        // ONE enable control: never a second switch on the page
        expect(find.byType(AethSwitch), findsNWidgets((c.$4 ? 1 : 0) + 1 /* startup */));
        expect(t.takeException(), isNull);
      });
    });

    test('every chip has its own words (en, fa, ru, zh, tk)', () {
      for (final l in ['en', 'fa', 'ru', 'zh', 'tk']) {
        final s = AppStrings.forLocale(l);
        final labels = {for (final c in TgProxyChip.values) tgProxyChipLook(s, c).label};
        expect(labels.length, TgProxyChip.values.length, reason: l);
      }
    });

    test('the primary action rule: one per state, none while it resolves itself', () {
      final want = {
        TgProxyChip.off: TgpHeroAction.turnOn,
        TgProxyChip.starting: null,
        TgProxyChip.checking: null,
        TgProxyChip.reconnecting: null,
        TgProxyChip.proxyRunning: TgpHeroAction.openTelegram,
        TgProxyChip.quiet: null,
        TgProxyChip.telegramConnected: null,
        TgProxyChip.degraded: TgpHeroAction.restart,
        TgProxyChip.upstreamFailing: TgpHeroAction.restart,
        TgProxyChip.blockedByLimit: null,
        TgProxyChip.portConflict: TgpHeroAction.changePort,
        TgProxyChip.crashed: TgpHeroAction.restart,
        TgProxyChip.missingBinary: TgpHeroAction.viewLog,
        TgProxyChip.unknown: TgpHeroAction.refresh,
      };
      expect(want.keys.toSet(), TgProxyChip.values.toSet());
      want.forEach((c, a) => expect(tgpHeroActionFor(c), a, reason: '$c'));
    });
  });

  testWidgets('off: the primary «Turn on» enables; on: the master switch disables', (t) async {
    status = _status(enabled: false, state: 'off');
    await pumpPage(t);
    await tap(t, find.byKey(const ValueKey('tgp-primary')));
    expect(calls.where((c) => c.method == 'tgProxySetEnabled').single.arguments, {'enabled': true});
    // the runner answered «starting»: the switch is there now
    expect(text(t, 'tgp-chip'), en.tgpChipStarting);
    await tap(t, find.byKey(const ValueKey('toggle-tgp-enable')));
    expect(calls.where((c) => c.method == 'tgProxySetEnabled').last.arguments, {'enabled': false});
    expect(text(t, 'tgp-chip'), en.tgpChipOff);
  });

  testWidgets('the address shows while the proxy is up', (t) async {
    await pumpPage(t);
    expect(text(t, 'tgp-address'), '127.0.0.1:1443');
  });

  testWidgets('crashed: «Restart» restarts; port conflict: «Change port» opens the dialog', (t) async {
    status = _status(state: 'crashed');
    await pumpPage(t);
    await tap(t, find.byKey(const ValueKey('tgp-primary')));
    expect(calls.where((c) => c.method == 'tgProxyRestart').length, 1);

    status = _status(state: 'port-conflict', lastError: 'bind failed');
    await pumpPage(t);
    expect(find.text('Last error: bind failed'), findsOneWidget);
    expect(text(t, 'tgp-hero-desc'), contains('1443'));
    await tap(t, find.byKey(const ValueKey('tgp-primary')));
    expect(find.byKey(const ValueKey('tgp-port-dialog')), findsOneWidget);
  });

  testWidgets('missing binary: «View log» opens Advanced and reads the log', (t) async {
    status = _status(state: 'missing-binary');
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-advanced')), findsNothing);
    await tap(t, find.byKey(const ValueKey('tgp-primary')));
    await settle(t);
    expect(find.byKey(const ValueKey('tgp-advanced')), findsOneWidget);
    expect(calls.where((c) => c.method == 'tgProxyReadLog').length, 1);
  });

  testWidgets('a crash loop says how to recover; the retry countdown ticks', (t) async {
    final now = DateTime(2026, 12, 26, 10);
    var clock = now;
    status = {..._status(state: 'crashed'), 'crashLoop': true, 'retryAt': now.add(const Duration(seconds: 75)).millisecondsSinceEpoch};
    await pumpPage(t, clock: () => clock);
    expect(text(t, 'tgp-hero-desc'), en.tgpCrashLoop);
    expect(text(t, 'tgp-hero-retry'), en.tgpRetryIn('1:15'));
    clock = now.add(const Duration(seconds: 10));
    await t.pump(const Duration(seconds: 1));
    expect(text(t, 'tgp-hero-retry'), en.tgpRetryIn('1:05'));
    await openAdvanced(t);
    expect(find.descendant(of: find.byKey(const ValueKey('tgp-recovery')), matching: find.text(en.tgpCrashLoop)), findsOneWidget);
    expect(find.byKey(const ValueKey('tgp-retry-countdown')), findsOneWidget);
    // the countdown stops once the time is reached
    clock = now.add(const Duration(seconds: 80));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('tgp-hero-retry')), findsNothing);
  });

  test('countdown text', () {
    expect(tgpCountdown(const Duration(seconds: 5)), '0:05');
    expect(tgpCountdown(const Duration(minutes: 2, seconds: 30)), '2:30');
    expect(tgpCountdown(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    expect(tgpCountdown(const Duration(seconds: -3)), '0:00');
  });

  testWidgets('a live onTgProxyState event moves the hero', (t) async {
    await pumpPage(t);
    TelegramProxyClient.deliverPlatformEvent(_status(state: 'crashed'));
    await settle(t, 6);
    expect(text(t, 'tgp-chip'), en.tgpChipCrashed);
    expect(find.descendant(of: find.byKey(const ValueKey('tgp-primary')), matching: find.text(en.tgpActRestart)), findsOneWidget);
  });

  // ---- hero: states derived from traffic (events + stats over time) -------------

  group('hero from traffic', () {
    final t0 = DateTime(2026, 12, 26, 12);
    late DateTime clock;

    /// One launcher status at [sec] seconds (an onTgProxyState event).
    Future<void> at(WidgetTester t, num sec, Map<String, Object?> m) async {
      clock = t0.add(Duration(milliseconds: (sec * 1000).round()));
      status = m;
      TelegramProxyClient.deliverPlatformEvent(m);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }

    Future<void> start(WidgetTester t, Map<String, Object?> first, {String locale = 'en', double width = 402}) async {
      clock = t0;
      status = first;
      await pumpPage(t, clock: () => clock, locale: locale, width: width);
    }

    String chip(WidgetTester t) => text(t, 'tgp-chip');
    Finder primaryText(String s) => find.descendant(of: find.byKey(const ValueKey('tgp-primary')), matching: find.text(s));

    testWidgets('working: bytes from Telegram = connected with a live rate; flapping client events never move it', (t) async {
      await start(t, _status(client: 'connected'));
      expect(chip(t), en.tgpChipChecking);
      await at(t, 10, _status(client: 'connected', down: 500 * 1024, up: 50 * 1024));
      expect(chip(t), en.tgpChipConnected);
      expect(find.byKey(const ValueKey('tgp-primary')), findsNothing);
      expect(text(t, 'tgp-hero-rate'), contains('50.0 KB'));
      expect(text(t, 'tgp-hero-rate'), contains('5.0 KB'));
      expect(text(t, 'tgp-hero-updated'), en.tgpUpdatedNow);
      // Telegram Desktop's short-lived connections: idle / connected every second
      final seen = <String>{};
      // (the counters move on the launcher's 10-s stats tick only)
      var down = 500 * 1024;
      for (var sec = 11; sec <= 30; sec++) {
        if (sec % 10 == 0) down += 300 * 1024;
        await at(t, sec, _status(client: sec.isEven ? 'connected' : 'idle', down: down, up: 50 * 1024));
        seen.add(chip(t));
      }
      expect(seen, {en.tgpChipConnected});
      // 26 s without a byte (Telegram idle on its connection): quiet
      await at(t, 56, _status(client: 'connected', down: down, up: 50 * 1024));
      expect(chip(t), en.tgpChipQuiet);
      expect(find.byKey(const ValueKey('tgp-hero-rate')), findsNothing);
    });

    testWidgets('servers unreachable: flapping clients, zero bytes → checking, then unreachable with a network hint and Restart', (t) async {
      await start(t, _status(client: 'connected'));
      final seen = <String>[];
      for (var sec = 1; sec <= 25; sec++) {
        await at(t, sec, _status(client: sec.isEven ? 'connected' : 'idle'));
        if (seen.isEmpty || seen.last != chip(t)) seen.add(chip(t));
      }
      expect(seen, [en.tgpChipChecking, en.tgpChipUpstream]);
      expect(text(t, 'tgp-hero-desc'), en.tgpDescUpstream);
      expect(en.tgpDescUpstream, contains('check your network'));
      await tap(t, find.byKey(const ValueKey('tgp-primary')));
      expect(calls.where((c) => c.method == 'tgProxyRestart').length, 1);
    });

    testWidgets('the upstream flag failing for long: unreachable; bytes again: back to working', (t) async {
      await start(t, _status(upstream: 'failing'));
      expect(chip(t), en.tgpChipChecking);
      await at(t, 13, _status(upstream: 'failing'));
      expect(chip(t), en.tgpChipUpstream);
      expect(primaryText(en.tgpActRestart), findsOneWidget);
      await at(t, 20, _status(down: 4096));
      expect(chip(t), en.tgpChipDegraded);
      await at(t, 30, _status(down: 9000));
      expect(chip(t), en.tgpChipConnected);
    });

    testWidgets('degraded: traffic while some DCs fail — one Restart action', (t) async {
      await start(t, _status());
      await at(t, 10, _status(down: 70000, upstream: 'failing'));
      expect(chip(t), en.tgpChipDegraded);
      expect(text(t, 'tgp-hero-desc'), en.tgpDescDegraded);
      expect(primaryText(en.tgpActRestart), findsOneWidget);
    });

    testWidgets('a VPN switch: reconnecting (no action, «Checking…»), never unreachable; then working', (t) async {
      await start(t, _status());
      await at(t, 10, _status(down: 70000));
      expect(chip(t), en.tgpChipConnected);
      for (var sec = 11; sec <= 24; sec++) {
        await at(t, sec, _status(down: 70000, ifIndex: 31, upstream: sec < 20 ? 'failing' : 'ok', client: sec.isEven ? 'connected' : 'idle'));
        expect(chip(t), en.tgpChipReconnecting, reason: '$sec s');
      }
      expect(find.byKey(const ValueKey('tgp-primary')), findsNothing);
      expect(text(t, 'tgp-hero-updated'), en.tgpCheckingNow);
      expect(find.byKey(const ValueKey('tgp-hero-spinner')), findsOneWidget);
      await at(t, 30, _status(down: 99000, ifIndex: 31));
      expect(chip(t), en.tgpChipDegraded);
      await at(t, 40, _status(down: 140000, ifIndex: 31));
      expect(chip(t), en.tgpChipConnected);
    });

    testWidgets('the live region announces state changes only, not every client flip', (t) async {
      final h = t.ensureSemantics();
      await start(t, _status());
      await at(t, 10, _status(down: 70000));
      final labels = <String>{};
      for (var sec = 11; sec <= 20; sec++) {
        await at(t, sec, _status(down: 70000 + sec * 1000, client: sec.isEven ? 'connected' : 'idle'));
        final node = t.getSemantics(find.bySemanticsLabel(RegExp('^Telegram Proxy: ')));
        expect(node.flagsCollection.isLiveRegion, isTrue);
        labels.add(node.label);
      }
      expect(labels, {'Telegram Proxy: ${en.tgpChipConnected}'});
      // the rate and «updated» lines are not part of the announcement
      expect(labels.single.contains('KB'), isFalse);
      h.dispose();
    });

    for (final l in ['en', 'fa', 'ru', 'zh', 'tk']) {
      testWidgets('$l · 320 px: working / unreachable / reconnecting / degraded fit', (t) async {
        await start(t, _status(), locale: l, width: 320);
        await at(t, 10, _status(down: 7 * _mb, up: _mb, upstream: 'failing'));
        await at(t, 11, _status(down: 7 * _mb + 1, up: _mb));
        expect(t.takeException(), isNull);
        await at(t, 12, _status(down: 7 * _mb + 1, up: _mb, ifIndex: 40));
        expect(t.takeException(), isNull);
        for (var sec = 40; sec <= 70; sec++) {
          await at(t, sec, _status(down: 7 * _mb + 1, up: _mb, ifIndex: 40, upstream: 'failing'));
        }
        expect(text(t, 'tgp-chip'), AppStrings.forLocale(l).tgpChipUpstream);
        expect(t.takeException(), isNull);
      });
    }
  });

  testWidgets('the poll skips its tick while another page covers this one', (t) async {
    t.view.physicalSize = const Size(402, 4000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      locale: const Locale('en'),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: TelegramProxySettingsPage(
        store: ConnectionStore(engine: _Engine()),
        client: TelegramProxyClient(channel: _ch, supportedOverride: true),
        sdm: SdmWinClient(channel: _ch, supportedOverride: true),
        autoStart: AutoStartController(backend: _FakeAutoStart(), supportedOverride: true),
        portBusy: (_) async => false,
        pollEvery: const Duration(seconds: 1),
      ),
    ));
    await settle(t);
    int polls() => calls.where((c) => c.method == 'tgProxyStatus').length;
    await t.pump(const Duration(seconds: 3));
    final visible = polls();
    expect(visible, greaterThanOrEqualTo(3));
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('other'))));
    await t.pumpAndSettle();
    final covered = polls();
    await t.pump(const Duration(seconds: 5));
    expect(polls(), covered);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
    expect(polls(), greaterThan(covered));
    await t.pumpWidget(const SizedBox());
  });

  // ---- loading / errors -------------------------------------------------------

  testWidgets('the skeleton shows until the first status answers', (t) async {
    statusGate = Completer<void>();
    t.view.physicalSize = const Size(402, 4000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(page()));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('tgp-skeleton')), findsOneWidget);
    expect(find.byKey(const ValueKey('tgp-hero')), findsNothing);
    statusGate!.complete();
    await settle(t);
    expect(find.byKey(const ValueKey('tgp-skeleton')), findsNothing);
    expect(find.byKey(const ValueKey('tgp-hero')), findsOneWidget);
  });

  testWidgets('a failed first read offers «Try again», which recovers', (t) async {
    var fail = true;
    messenger.setMockMethodCallHandler(_ch, (c) async {
      calls.add(c);
      if (c.method == 'tgProxyStatus') {
        if (fail) throw PlatformException(code: 'boom');
        return status;
      }
      return null;
    });
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-load-error')), findsOneWidget);
    fail = false;
    await tap(t, find.byKey(const ValueKey('tgp-retry')));
    await settle(t);
    expect(find.byKey(const ValueKey('tgp-hero')), findsOneWidget);
  });

  testWidgets('a runner without the methods: «not available», no crash', (t) async {
    tgpMethods = false;
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-unavailable')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a refused change says so and re-reads the status', (t) async {
    messenger.setMockMethodCallHandler(_ch, (c) async {
      calls.add(c);
      if (c.method == 'tgProxyStatus') return status;
      if (c.method == 'tgProxyRestart') return {...status, 'error': 'busy'};
      return null;
    });
    await pumpPage(t);
    await openAdvanced(t);
    final before = calls.where((c) => c.method == 'tgProxyStatus').length;
    await tap(t, find.byKey(const ValueKey('nav-tgp-restart')));
    expect(find.textContaining('(busy)'), findsOneWidget);
    expect(calls.where((c) => c.method == 'tgProxyStatus').length, greaterThan(before));
  });

  // ---- port ---------------------------------------------------------------------

  testWidgets('the port shows 1443 (default) and no reset', (t) async {
    await pumpPage(t);
    expect(text(t, 'tgp-port-value'), '1443');
    expect(text(t, 'tgp-port-desc'), en.tgpPortDefault);
    expect(find.byKey(const ValueKey('tgp-port-reset')), findsNothing);
  });

  testWidgets('a status without configPort still shows 1443; a legacy automatic port says so', (t) async {
    status = _status(configPort: null, port: 0, enabled: false, state: 'off');
    await pumpPage(t);
    expect(text(t, 'tgp-port-value'), '1443');
    status = _status(configPort: 0, port: 51234);
    await pumpPage(t);
    expect(text(t, 'tgp-port-value'), '51234');
    expect(text(t, 'tgp-port-desc'), en.tgpPortAutoNow(1443));
  });

  testWidgets('the port dialog checks 1024–65535 before anything is sent', (t) async {
    await pumpPage(t);
    await tap(t, find.byKey(const ValueKey('tgp-port-change')));
    final field = find.byKey(const ValueKey('tgp-port-field'));
    expect(find.byKey(const ValueKey('tgp-port-dialog')), findsOneWidget);
    // prefilled with the current port
    expect(t.widget<TextField>(field).controller!.text, '1443');
    for (final bad in ['80', '1023', '70000', '0']) {
      await t.enterText(field, bad);
      await settle(t, 4);
      expect(find.byKey(const ValueKey('tgp-port-invalid')), findsOneWidget, reason: bad);
      await t.tap(find.byKey(const ValueKey('tgp-port-save')));
      await settle(t, 4);
      expect(find.byKey(const ValueKey('tgp-port-dialog')), findsOneWidget, reason: bad);
    }
    // letters never get in
    await t.enterText(field, '20a0');
    expect(t.widget<TextField>(field).controller!.text, '200');
    expect(calls.where((c) => c.method == 'tgProxyConfig'), isEmpty);
    await t.enterText(field, '2000');
    await settle(t, 10);
    expect(find.byKey(const ValueKey('tgp-port-free')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('tgp-port-save')));
    await settle(t);
    expect(calls.where((c) => c.method == 'tgProxyConfig').single.arguments, {'port': 2000});
    expect(text(t, 'tgp-port-value'), '2000');
    expect(text(t, 'tgp-port-desc'), en.tgpPortCustom(1443));
    expect(find.text(en.tgpPortSaved), findsOneWidget);
  });

  testWidgets('the dialog hints a busy port, Enter saves, Esc cancels', (t) async {
    await pumpPage(t, busy: (p) async => p == 8080);
    await tap(t, find.byKey(const ValueKey('tgp-port-change')));
    final field = find.byKey(const ValueKey('tgp-port-field'));
    await t.enterText(field, '8080');
    await settle(t, 10);
    expect(find.byKey(const ValueKey('tgp-port-busy')), findsOneWidget);
    // the hint never blocks: the user may still save
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(calls.where((c) => c.method == 'tgProxyConfig').single.arguments, {'port': 8080});
    await tap(t, find.byKey(const ValueKey('tgp-port-change')));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(find.byKey(const ValueKey('tgp-port-dialog')), findsNothing);
    expect(calls.where((c) => c.method == 'tgProxyConfig').length, 1);
  });

  testWidgets('the proxy\'s own port is never called busy', (t) async {
    var probed = <int>[];
    await pumpPage(t, busy: (p) async {
      probed.add(p);
      return true;
    });
    await tap(t, find.byKey(const ValueKey('tgp-port-change')));
    await t.enterText(find.byKey(const ValueKey('tgp-port-field')), '1443');
    await settle(t, 10);
    expect(probed, isEmpty);
    expect(find.byKey(const ValueKey('tgp-port-busy')), findsNothing);
  });

  testWidgets('«Reset to 1443»: in the dialog and from the page', (t) async {
    status = _status(configPort: 2000, port: 2000);
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-port-reset')), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('tgp-port-change')));
    await tap(t, find.byKey(const ValueKey('tgp-port-reset-dialog')));
    expect(t.widget<TextField>(find.byKey(const ValueKey('tgp-port-field'))).controller!.text, '1443');
    await tap(t, find.byKey(const ValueKey('tgp-port-cancel')));
    expect(calls.where((c) => c.method == 'tgProxyConfig'), isEmpty);
    await tap(t, find.byKey(const ValueKey('tgp-port-reset')));
    expect(calls.where((c) => c.method == 'tgProxyConfig').single.arguments, {'port': 1443});
    expect(text(t, 'tgp-port-value'), '1443');
    expect(find.byKey(const ValueKey('tgp-port-reset')), findsNothing);
  });

  test('user port input: 1024–65535 digits only', () {
    expect(TgProxyPortInput.defaultPort, 1443);
    expect(TgProxyPortInput.parseUser('1443'), 1443);
    expect(TgProxyPortInput.parseUser('1024'), 1024);
    expect(TgProxyPortInput.parseUser('65535'), 65535);
    for (final bad in ['', '1023', '80', '65536', '12a', ' ', '-1']) {
      expect(TgProxyPortInput.parseUser(bad), isNull, reason: bad);
    }
    expect(TgProxyStatus(_status(configPort: null, port: 0)).displayPort, 1443);
    expect(TgProxyStatus(_status(configPort: 0, port: 5000)).displayPort, 5000);
    expect(TgProxyStatus(_status(configPort: 2000, port: 0)).displayPort, 2000);
  });

  // ---- data usage -----------------------------------------------------------------

  testWidgets('data: a plain usage counter, no limit card or controls', (t) async {
    await pumpPage(t);
    expect(text(t, 'tgp-used-today'), '5.0 MB');
    expect(find.byKey(const ValueKey('tgp-usage')), findsOneWidget);
    for (final k in ['tgp-limit', 'tgp-no-limit', 'tgp-limit-edit', 'tgp-limit-blocked', 'tgp-release-1h', 'tgp-release-day']) {
      expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
    }
    expect(find.textContaining(RegExp('limit', caseSensitive: false)), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('paused by a data limit: named, nothing to set or release', (t) async {
    status = _status(state: 'blocked', quotaBlocked: true);
    sdm = _sdmState(rules: [_rule(used: 120 * _mb)], blocked: true);
    await pumpPage(t);
    expect(text(t, 'tgp-chip'), en.tgpChipBlocked);
    expect(find.byKey(const ValueKey('tgp-primary')), findsNothing);
    expect(find.byKey(const ValueKey('tgp-limit-blocked')), findsNothing);
    expect(find.byKey(const ValueKey('tgp-release-1h')), findsNothing);
    expect(find.byKey(const ValueKey('tgp-limit-edit')), findsNothing);
    expect(calls.where((c) => c.method == 'sdmGrant' || c.method == 'sdmUpsertRule'), isEmpty);
    // no restart while paused by the limit
    await openAdvanced(t);
    expect(find.byKey(const ValueKey('nav-tgp-restart')), findsNothing);
  });

  testWidgets('the Data Manager is one tap away', (t) async {
    await pumpPage(t);
    expect(find.byKey(const ValueKey('nav-tgp-open-dm')), findsOneWidget);
  });

  // ---- advanced ---------------------------------------------------------------------

  testWidgets('Advanced is folded; it opens with diagnostics, restart and the log', (t) async {
    status = _status(up: 3 * _mb, down: 9 * _mb);
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-advanced')), findsNothing);
    expect(calls.where((c) => c.method == 'tgProxyReadLog'), isEmpty);
    await openAdvanced(t);
    expect(find.byKey(const ValueKey('tgp-advanced')), findsOneWidget);
    expect(find.textContaining('3.0 MB'), findsWidgets);
    expect(find.textContaining('9.0 MB'), findsWidgets);
    expect(find.text('Restarts: 2'), findsOneWidget);
    expect(find.text('ws pool ready'), findsOneWidget);
    expect(calls.where((c) => c.method == 'tgProxyReadLog').single.arguments, {'maxLines': 200});
    await tap(t, find.byKey(const ValueKey('nav-tgp-restart')));
    expect(calls.where((c) => c.method == 'tgProxyRestart').length, 1);
    // folds again
    await openAdvanced(t);
    expect(find.byKey(const ValueKey('tgp-advanced')), findsNothing);
  });

  testWidgets('regenerating the secret asks first (Telegram must re-add it)', (t) async {
    await pumpPage(t);
    await openAdvanced(t);
    await tap(t, find.byKey(const ValueKey('nav-tgp-regenerate')));
    expect(find.text('Generate a new secret?'), findsOneWidget);
    expect(find.text(en.tgpRegenerateBody), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('tgp-regenerate-cancel')));
    expect(calls.where((c) => c.method == 'tgProxyConfig'), isEmpty);
    await tap(t, find.byKey(const ValueKey('nav-tgp-regenerate')));
    await tap(t, find.byKey(const ValueKey('tgp-regenerate-confirm')));
    expect(calls.where((c) => c.method == 'tgProxyConfig').single.arguments, {'regenerateSecret': true});
  });

  testWidgets('the log viewer: monospace lines, the errors filter, copy', (t) async {
    await pumpPage(t);
    await openAdvanced(t);
    final log = t.widget<SelectableText>(find.byKey(const ValueKey('tgp-log-text')));
    expect(log.textSpan!.toPlainText(), 'line one\nERROR upstream handshake failed\nline three');
    expect(log.style!.fontFamily, 'monospace');
    await tap(t, find.byKey(const ValueKey('pill-tgp-log-filter-Errors')));
    expect(t.widget<SelectableText>(find.byKey(const ValueKey('tgp-log-text'))).textSpan!.toPlainText(),
        'ERROR upstream handshake failed');
    await tap(t, find.byKey(const ValueKey('tgp-log-copy')));
    expect(clipboard, 'ERROR upstream handshake failed');
    // no error lines at all → its own empty state
    logLines = ['all good'];
    await tap(t, find.byKey(const ValueKey('tgp-log-refresh')));
    expect(find.byKey(const ValueKey('tgp-log-no-errors')), findsOneWidget);
    expect(find.byKey(const ValueKey('tgp-log-copy')), findsNothing);
  });

  testWidgets('an empty log says so', (t) async {
    logLines = [];
    await pumpPage(t);
    await openAdvanced(t);
    expect(find.byKey(const ValueKey('tgp-log-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('tgp-log-text')), findsNothing);
  });

  test('error lines', () {
    expect(tgpIsErrorLine('ERROR x'), isTrue);
    expect(tgpIsErrorLine('handshake failed'), isTrue);
    expect(tgpIsErrorLine('Traceback (most recent call last)'), isTrue);
    expect(tgpIsErrorLine('ws pool ready'), isFalse);
  });

  // ---- keyboard ------------------------------------------------------------------

  testWidgets('desktop shortcuts: F5 refreshes, Ctrl+L copies the link', (t) async {
    await pumpPage(t);
    final before = calls.where((c) => c.method == 'tgProxyStatus').length;
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    await settle(t, 6);
    expect(calls.where((c) => c.method == 'tgProxyStatus').length, before + 1);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyL);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(t, 6);
    expect(clipboard, 'tg://proxy?server=127.0.0.1&port=1443&secret=dd$_secret');
  });

  testWidgets('the buttons are reachable by keyboard: focus + Enter activates', (t) async {
    status = _status(enabled: false, state: 'off');
    await pumpPage(t);
    final node = Focus.of(t.element(find.byKey(const ValueKey('tgp-primary'))));
    node.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t, 6);
    expect(calls.where((c) => c.method == 'tgProxySetEnabled').single.arguments, {'enabled': true});
  });

  // ---- accessibility --------------------------------------------------------------

  testWidgets('semantics: the hero is a live region; switches and buttons are labelled; 48 dp targets', (t) async {
    final h = t.ensureSemantics();
    await pumpPage(t);
    expect(find.bySemanticsLabel(RegExp('^Telegram Proxy: Proxy running')), findsOneWidget);
    final hero = t.getSemantics(find.bySemanticsLabel(RegExp('^Telegram Proxy: Proxy running')));
    expect(hero.flagsCollection.isLiveRegion, isTrue);
    expect(find.bySemanticsLabel(en.tgpOpenTelegram), findsWidgets);
    expect(find.byTooltip(en.tgpCopySecret), findsOneWidget);
    expect(find.byTooltip(en.tgpShowSecret), findsOneWidget);
    for (final k in ['tgp-primary', 'tgp-open-telegram', 'tgp-copy-link', 'tgp-port-change', 'tgp-secret-copy', 'tgp-secret-toggle']) {
      final size = t.getSize(find.byKey(ValueKey(k)));
      expect(size.height, greaterThanOrEqualTo(48), reason: k);
    }
    await expectLater(t, meetsGuideline(androidTapTargetGuideline));
    h.dispose();
  });

  testWidgets('RTL (fa): content flows right-to-left; LTR values stay LTR', (t) async {
    await pumpPage(t, locale: 'fa');
    final fa = AppStrings.forLocale('fa');
    expect(text(t, 'tgp-chip'), fa.tgpChipRunning);
    final headline = find.byKey(const ValueKey('tgp-chip'));
    expect(Directionality.of(t.element(headline)), TextDirection.rtl);
    // the tone disc sits at the visual right of the headline in RTL
    final disc = find.descendant(of: find.byKey(const ValueKey('tgp-hero')), matching: find.byIcon(Icons.send_rounded)).first;
    expect(t.getCenter(disc).dx, greaterThan(t.getCenter(headline).dx));
    expect(Directionality.of(t.element(find.byKey(const ValueKey('tgp-port-value')))), TextDirection.ltr);
    expect(Directionality.of(t.element(find.byKey(const ValueKey('tgp-secret-text')))), TextDirection.ltr);
    // the steps count in Persian digits
    expect(find.text('۱'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('the redesign\'s wording exists in fa, ru, zh and tk (no English fallback)', () {
    List<String> words(AppStrings s) => [
          s.tgpDescOff, s.tgpDescWaiting, s.tgpDescConnected, s.tgpDescPortConflict(1443),
          s.tgpActTurnOn, s.tgpActChangePort, s.tgpActViewLog, s.tgpRetryIn('0:10'),
          s.tgpConnectLead, s.tgpStep1, s.tgpStep2, s.tgpStep3, s.tgpPortDialogTitle, s.tgpPortDialogBody,
          s.tgpPortBusy(1443), s.tgpPortReset(1443), s.tgpSecStartup, s.tgpAutoStartHint, s.tgpOpenDataManager,
          s.tgpSecAdvanced, s.tgpAutoRecoveryOn, s.tgpLogErrors, s.tgpLogNoErrors, s.tgpOpenSettings,
          s.tgpSecUsage, s.tgpUsageUnavailable,
        ];
    final enW = words(en);
    for (final l in ['fa', 'ru', 'zh', 'tk']) {
      final w = words(AppStrings.forLocale(l));
      for (var i = 0; i < w.length; i++) {
        expect(w[i], isNot(enW[i]), reason: '$l #$i');
        expect(w[i], isNot(startsWith('tgp')), reason: '$l #$i');
      }
    }
  });

  // ---- render matrix: languages × themes × widths --------------------------------

  group('render matrix', () {
    for (final light in [false, true]) {
      for (final l in ['en', 'fa', 'ru', 'zh', 'tk']) {
        for (final w in [320.0, 402.0, 1280.0, 1920.0]) {
          testWidgets('$l · ${light ? 'light' : 'dark'} · ${w.toInt()} px: no overflow', (t) async {
            final pal = AethThemeSync.palette;
            final wasLight = AethThemeSync.light;
            AethThemeSync.palette = light ? AethPal.light : AethPal.night;
            AethThemeSync.light = light;
            addTearDown(() {
              AethThemeSync.palette = pal;
              AethThemeSync.light = wasLight;
            });
            status = {
              ..._status(state: 'port-conflict', lastError: 'bind failed: address already in use (10048)'),
              'retryAt': DateTime.now().add(const Duration(minutes: 3)).millisecondsSinceEpoch,
            };
            sdm = _sdmState(rules: [_rule(used: 120 * _mb)], blocked: true);
            await pumpPage(t, locale: l, width: w);
            await openAdvanced(t);
            expect(find.byKey(const ValueKey('tgp-hero')), findsOneWidget);
            expect(find.byKey(const ValueKey('tgp-advanced')), findsOneWidget);
            // the port dialog too
            await tap(t, find.byKey(const ValueKey('tgp-port-change')));
            expect(find.byKey(const ValueKey('tgp-port-dialog')), findsOneWidget);
            // tk: flutter_localizations ships no Turkmen, so the framework
            // logs its delegate warning (the app resolves tk itself); any
            // other exception — an overflow included — fails.
            final e = t.takeException();
            if (!(l == 'tk' && e is String && e.contains('not supported by all of its localization'))) {
              expect(e, isNull);
            }
          });
        }
      }
    }
  });

  // ---- the settings category row ------------------------------------------------------

  group('settings category row', () {
    Future<void> pumpSettings(WidgetTester t) async {
      t.view.physicalSize = const Size(402, 1600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(SettingsScreen(store: ConnectionStore(engine: _Engine()))));
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('Windows: the row is there (not a protocol tile)', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await pumpSettings(t);
        expect(find.byKey(const ValueKey('settings-cat-tgproxy')), findsOneWidget);
        expect(find.byKey(const ValueKey('settings-proto-tgproxy')), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Android: no row (behavior untouched)', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await pumpSettings(t);
        expect(find.byKey(const ValueKey('settings-cat-tgproxy')), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  // ---- S3.13 item 3 — the desktop layout ------------------------------------------

  group('S3.13 desktop layout', () {
    testWidgets('port + startup share ONE «Settings» section, between connect and usage', (t) async {
      await pumpPage(t);
      final settings = find.byKey(const ValueKey('tgp-settings'));
      expect(settings, findsOneWidget);
      for (final k in ['tgp-port-card', 'tgp-startup', 'tgp-port-change', 'toggle-tgp-auto-start']) {
        expect(find.descendant(of: settings, matching: find.byKey(ValueKey(k))), findsOneWidget, reason: k);
      }
      expect(find.widgetWithText(SubSectionHeading, en.tgpSecSettings), findsOneWidget);
      // the old per-topic headings are row labels now, not sections
      expect(find.widgetWithText(SubSectionHeading, en.tgpSecPort), findsNothing);
      expect(find.widgetWithText(SubSectionHeading, en.tgpSecStartup), findsNothing);
      expect(find.descendant(of: settings, matching: find.text(en.tgpSecPort)), findsOneWidget);
      expect(find.descendant(of: settings, matching: find.text(en.tgpSecStartup)), findsOneWidget);
      // one card for the section
      expect(find.descendant(of: settings, matching: find.byType(SubSectionCard)), findsOneWidget);
      final y = t.getRect(settings).top;
      expect(y, greaterThan(t.getRect(find.byKey(const ValueKey('tgp-connect'))).bottom));
      expect(y, lessThan(t.getRect(find.byKey(const ValueKey('tgp-usage'))).top));
      expect(t.takeException(), isNull);
    });

    test('«Settings» heading is translated in fa, ru, zh and tk', () {
      for (final l in ['fa', 'ru', 'zh', 'tk']) {
        final w = AppStrings.forLocale(l).tgpSecSettings;
        expect(w, isNot(en.tgpSecSettings), reason: l);
        expect(w, isNot(startsWith('tgp')), reason: l);
      }
    });

    for (final (w, h) in [(1280.0, 800.0), (1920.0, 1080.0)]) {
      for (final l in ['fa', 'en']) {
        for (final light in [false, true]) {
          final tag = '${w.toInt()}x${h.toInt()} $l ${light ? 'light' : 'dark'}';
          for (final framed in [true, false]) {
            testWidgets('$tag ${framed ? 'framed (Windows runner)' : 'unframed host'}: a centred design-width column, no overflow',
                (t) async {
              final pal = AethThemeSync.palette;
              final wasLight = AethThemeSync.light;
              AethThemeSync.palette = light ? AethPal.light : AethPal.night;
              AethThemeSync.light = light;
              debugDefaultTargetPlatformOverride = TargetPlatform.windows;
              DesktopFrame.debugForceDesktopRunner = framed;
              addTearDown(() {
                AethThemeSync.palette = pal;
                AethThemeSync.light = wasLight;
                DesktopFrame.debugForceDesktopRunner = null;
              });
              t.view.physicalSize = Size(w, h);
              t.view.devicePixelRatio = 1.0;
              addTearDown(t.view.reset);
              try {
                await t.pumpWidget(MaterialApp(
                  locale: Locale(l),
                  supportedLocales: AethoneApp.supportedLocales,
                  localizationsDelegates: const [
                    GlobalMaterialLocalizations.delegate,
                    GlobalWidgetsLocalizations.delegate,
                    GlobalCupertinoLocalizations.delegate,
                  ],
                  builder: framed ? (context, child) => DesktopFrame(child: child ?? const SizedBox()) : null,
                  home: page(),
                ));
                await settle(t, 30);
                final hero = t.getRect(find.byKey(const ValueKey('tgp-hero')));
                // the page content never spans the wide window: it stays in
                // a design-aspect column, centred
                final column = DesktopFrame.fitBox(Size(w, framed ? h - 32 : h)).width;
                expect(hero.width, lessThan(column), reason: tag);
                expect((hero.center.dx - w / 2).abs(), lessThan(2), reason: tag);
                // framed: the runner's frame already sized the page; the
                // page adds no second column
                expect(find.byKey(const ValueKey('tgp-desktop-column')), framed ? findsNothing : findsOneWidget);
                for (final k in ['tgp-settings', 'tgp-usage', 'tgp-advanced-toggle']) {
                  final f = find.byKey(ValueKey(k));
                  await t.ensureVisible(f);
                  await settle(t, 6);
                  final r = t.getRect(f);
                  expect(r.left, greaterThanOrEqualTo(hero.left - 1), reason: '$tag $k');
                  expect(r.right, lessThanOrEqualTo(hero.right + 1), reason: '$tag $k');
                }
                expect(t.takeException(), isNull);
                await t.pumpWidget(const SizedBox());
              } finally {
                debugDefaultTargetPlatformOverride = null;
              }
            });
          }
        }
      }
    }
  });
}
