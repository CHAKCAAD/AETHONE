// Telegram Proxy (Windows) — the settings sub-page and its category row:
// secret hidden by default, link building + copy, the state chip, confirm
// before regenerating, port validation, the data-limit section (the SDM
// limit flow for the proxy's app id), the blocked state, the log viewer,
// live events, tolerance of a runner without the methods, and the row being
// Windows-only (Android untouched).
import 'dart:convert';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/telegram_proxy_client.dart';
import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/settings/telegram_proxy_page.dart';
import 'package:aethone/l10n/app_strings.dart';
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
}) =>
    {
      'enabled': enabled,
      'state': state,
      'port': 1443,
      'link': '',
      'linkHttps': '',
      'pid': 77,
      'lastError': lastError,
      'lastLine': 'ws pool ready',
      'upstream': upstream,
      'client': client,
      'statsUp': 3 * _mb,
      'statsDown': 9 * _mb,
      'restarts': 2,
      'ifIndex': 12,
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late Map<String, Object?> status;
  late Map<String, dynamic> sdm;
  late bool tgpMethods;
  String? clipboard;

  setUp(() {
    calls.clear();
    status = _status();
    sdm = _sdmState();
    tgpMethods = true;
    clipboard = null;
    messenger.setMockMethodCallHandler(_ch, (c) async {
      calls.add(c);
      if (c.method.startsWith('tgProxy') && !tgpMethods) throw MissingPluginException();
      switch (c.method) {
        case 'tgProxyStatus':
        case 'tgProxyRestart':
          return status;
        case 'tgProxySetEnabled':
          status = {...status, 'enabled': (c.arguments as Map)['enabled'], 'state': 'off'};
          return status;
        case 'tgProxyConfig':
          return status;
        case 'tgProxySecret':
          return {'secret': _secret};
        case 'tgProxyOpenTelegram':
          return {'ok': true};
        case 'tgProxyReadLog':
          return {'lines': ['line one', 'line two']};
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
        ],
        home: home,
      );

  Future<void> pumpPage(WidgetTester t, {String locale = 'en'}) async {
    t.view.physicalSize = const Size(402, 9000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(
      TelegramProxySettingsPage(
        store: ConnectionStore(engine: _Engine()),
        client: TelegramProxyClient(channel: _ch, supportedOverride: true),
        sdm: SdmWinClient(channel: _ch, supportedOverride: true),
        pollEvery: null,
      ),
      locale: locale,
    ));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  String text(WidgetTester t, String key) {
    final w = t.widget(find.byKey(ValueKey(key)));
    return w is SelectableText ? w.data! : (w as Text).data!;
  }

  testWidgets('the secret is hidden by default and fetched only on «Show»', (t) async {
    await pumpPage(t);
    expect(text(t, 'tgp-secret-text'), isNot(contains(_secret)));
    expect(text(t, 'tgp-link-text'), isNot(contains(_secret)));
    expect(calls.where((c) => c.method == 'tgProxySecret'), isEmpty);
    expect(find.text('The secret is hidden. Keep it private.'), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('tgp-secret-toggle')));
    expect(text(t, 'tgp-secret-text'), _secret);
    expect(calls.where((c) => c.method == 'tgProxySecret').length, 1);
    await tap(t, find.byKey(const ValueKey('tgp-secret-toggle')));
    expect(text(t, 'tgp-secret-text'), isNot(contains(_secret)));
  });

  testWidgets('copy link builds the tg:// link with the dd secret; copy secret copies it', (t) async {
    await pumpPage(t);
    await tap(t, find.byKey(const ValueKey('nav-tgp-copy-link')));
    expect(clipboard, 'tg://proxy?server=127.0.0.1&port=1443&secret=dd$_secret');
    expect(find.text('Link copied'), findsOneWidget);
    // the secret is still not shown on screen
    expect(text(t, 'tgp-secret-text'), isNot(contains(_secret)));
    await t.pump(const Duration(seconds: 5));
    await tap(t, find.byKey(const ValueKey('tgp-secret-copy')));
    expect(clipboard, _secret);
  });

  testWidgets('the address and diagnostics come from the status', (t) async {
    await pumpPage(t);
    expect(text(t, 'tgp-address'), '127.0.0.1:1443');
    expect(find.textContaining('3.0 MB'), findsWidgets);
    expect(find.textContaining('9.0 MB'), findsWidgets);
    expect(find.text('Restarts: 2'), findsOneWidget);
    expect(find.textContaining('ws pool ready'), findsOneWidget);
  });

  group('state chip', () {
    Future<String> chipText(WidgetTester t, Map<String, Object?> s) async {
      status = s;
      await pumpPage(t);
      final chip = find.byKey(const ValueKey('tgp-chip'));
      return t.widget<Text>(find.descendant(of: chip, matching: find.byType(Text))).data!;
    }

    testWidgets('proxy running (waiting for Telegram)', (t) async {
      expect(await chipText(t, _status()), 'Proxy running — waiting for Telegram');
    });
    testWidgets('Telegram connected', (t) async {
      expect(await chipText(t, _status(client: 'connected')), 'Telegram connected');
    });
    testWidgets('upstream failing', (t) async {
      expect(await chipText(t, _status(client: 'connected', upstream: 'failing')),
          'Proxy running — Telegram servers unreachable');
    });
    testWidgets('blocked by data limit (no restart offered)', (t) async {
      expect(await chipText(t, _status(state: 'blocked', quotaBlocked: true)), 'Stopped by data limit');
      expect(find.byKey(const ValueKey('action-tgp-restart')), findsNothing);
    });
    testWidgets('port conflict says what to do', (t) async {
      expect(await chipText(t, _status(state: 'port-conflict', lastError: 'bind failed')), 'Port in use');
      expect(find.textContaining('Another program uses this port'), findsWidgets);
      expect(find.text('Last error: bind failed'), findsOneWidget);
    });

    test('every chip has its own words (en, fa, ru, zh, tk)', () {
      for (final l in ['en', 'fa', 'ru', 'zh', 'tk']) {
        final s = AppStrings.forLocale(l);
        final labels = {for (final c in TgProxyChip.values) tgProxyChipLook(s, c).label};
        expect(labels.length, TgProxyChip.values.length, reason: l);
      }
    });
  });

  testWidgets('a crash loop says how to recover', (t) async {
    status = {..._status(state: 'crashed'), 'crashLoop': true};
    await pumpPage(t);
    expect(find.textContaining('Automatic retries stopped'), findsOneWidget);
  });

  testWidgets('a live onTgProxyState event updates the chip', (t) async {
    await pumpPage(t);
    TelegramProxyClient.deliverPlatformEvent(_status(client: 'connected'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    final chip = find.byKey(const ValueKey('tgp-chip'));
    expect(find.descendant(of: chip, matching: find.text('Telegram connected')), findsOneWidget);
  });

  testWidgets('enable switch / restart send their calls', (t) async {
    await pumpPage(t);
    await tap(t, find.byKey(const ValueKey('action-tgp-restart')));
    expect(calls.where((c) => c.method == 'tgProxyRestart').length, 1);
    await tap(t, find.byKey(const ValueKey('toggle-tgp-enable')));
    final c = calls.where((c) => c.method == 'tgProxySetEnabled').single;
    expect(c.arguments, {'enabled': false});
  });

  testWidgets('regenerating the secret asks first', (t) async {
    await pumpPage(t);
    await tap(t, find.byKey(const ValueKey('nav-tgp-regenerate')));
    expect(find.text('Generate a new secret?'), findsOneWidget);
    await tap(t, find.text('Cancel'));
    expect(calls.where((c) => c.method == 'tgProxyConfig'), isEmpty);
    await tap(t, find.byKey(const ValueKey('nav-tgp-regenerate')));
    await tap(t, find.byKey(const ValueKey('tgp-regenerate-confirm')));
    final c = calls.where((c) => c.method == 'tgProxyConfig').single;
    expect(c.arguments, {'regenerateSecret': true});
  });

  testWidgets('a fixed port is validated before it is sent', (t) async {
    await pumpPage(t);
    await tap(t, find.byKey(const ValueKey('pill-tgp-port-mode-Fixed')));
    final field = find.byKey(const ValueKey('field-tgp-port'));
    await t.enterText(field, '70000');
    await tap(t, find.byKey(const ValueKey('action-tgp-port-apply')));
    expect(find.byKey(const ValueKey('tgp-port-invalid')), findsOneWidget);
    expect(calls.where((c) => c.method == 'tgProxyConfig'), isEmpty);
    await t.enterText(field, '2000');
    await tap(t, find.byKey(const ValueKey('action-tgp-port-apply')));
    expect(calls.where((c) => c.method == 'tgProxyConfig').single.arguments, {'port': 2000});
    // back to automatic: port 0 at once
    await tap(t, find.byKey(const ValueKey('pill-tgp-port-mode-Automatic')));
    expect(calls.where((c) => c.method == 'tgProxyConfig').last.arguments, {'port': 0});
  });

  testWidgets('data limit: usage, then the SDM limit dialog for the proxy app id', (t) async {
    await pumpPage(t);
    final limit = find.byKey(const ValueKey('tgp-limit'));
    expect(find.descendant(of: limit, matching: find.text('Used today: 5.0 MB')), findsOneWidget);
    expect(find.descendant(of: limit, matching: find.text('No limit set')), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('action-tgp-limit-edit')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('limit-app-label')), findsOneWidget);
    await t.tap(find.text('Notify'));
    await t.pumpAndSettle();
    await t.tap(find.text('Block').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Save'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    final up = calls.where((c) => c.method == 'sdmUpsertRule').single;
    expect((up.arguments as Map)['app'], _tgp);
    expect((up.arguments as Map)['action'], 'BLOCK');
    // the progress of the new rule + the threshold warning
    expect(find.byKey(const ValueKey('tgp-limit-progress-tg1')), findsOneWidget);
    expect(find.text('Reached 80% of the limit'), findsOneWidget);
  });

  testWidgets('blocked by its limit: says so and offers a release', (t) async {
    status = _status(state: 'blocked', quotaBlocked: true);
    sdm = _sdmState(rules: [_rule(used: 120 * _mb)], blocked: true);
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-limit-blocked')), findsOneWidget);
    await tap(t, find.text('+1 h'));
    expect(calls.where((c) => c.method == 'sdmGrant').single.arguments, {'id': 'tg1', 'kind': 'release-1h', 'bytes': 0});
  });

  testWidgets('the log viewer reads the redacted log', (t) async {
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-log-box')), findsNothing);
    await tap(t, find.byKey(const ValueKey('action-tgp-log')));
    expect(calls.where((c) => c.method == 'tgProxyReadLog').single.arguments, {'maxLines': 200});
    expect(find.text('line one\nline two'), findsOneWidget);
  });

  testWidgets('a runner without the methods: «not available», no crash', (t) async {
    tgpMethods = false;
    await pumpPage(t);
    expect(find.byKey(const ValueKey('tgp-unavailable')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final l in ['fa', 'ru', 'zh', 'tk']) {
    testWidgets('renders in $l without a layout error', (t) async {
      await pumpPage(t, locale: l);
      expect(find.byKey(const ValueKey('tgp-chip')), findsOneWidget);
      expect(find.text(AppStrings.forLocale(l).tgpSecLimit), findsOneWidget);
      // tk: flutter_localizations ships no Turkmen, so the framework logs
      // its delegate warning (the app resolves tk itself); any other
      // exception — an overflow included — fails.
      final e = t.takeException();
      if (!(l == 'tk' && e is String && e.contains('not supported by all of its localization'))) {
        expect(e, isNull);
      }
    });
  }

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
}
