// S3.13 item 4 — the Telegram Proxy's «Data usage» and the Windows Data
// Manager read the proxy's usage through ONE reader (TgpUsageReader: the
// SDM overview entry of the proxy's identity, "kind":"telegram-proxy" /
// sdmTgProxyAppId), so both show the same figure for the same period; the
// Data Manager shows the proxy as an identifiable row (name, glyph, badge)
// that opens the proxy page, and the proxy page opens the Data Manager on
// that row. Usage only: no limit UI anywhere. Android: no row.
import 'dart:convert';

import 'package:aethone/analytics/traffic_strings.dart';
import 'package:aethone/app.dart';
import 'package:aethone/connection/auto_start_controller.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/telegram_proxy_client.dart';
import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:aethone/datamanager/tgp_usage.dart';
import 'package:aethone/features/analytics/traffic_analytics_page.dart';
import 'package:aethone/features/settings/telegram_proxy_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _ch = MethodChannel('aethone/engine');
const _tgp = 'c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe';
const _mb = 1024 * 1024;

class _Engine extends EngineNotWiredAdapter {}

class _Auto implements AutoStartBackend {
  @override
  Future<bool> status() async => false;
  @override
  Future<void> write(bool v) async {}
}

Map<String, Object?> _status() => {
      'enabled': true,
      'state': 'running',
      'port': 1443,
      'configPort': 1443,
      'pid': 7,
      'lastError': '',
      'lastLine': '',
      'upstream': 'ok',
      'client': 'idle',
      'statsUp': 0,
      'statsDown': 0,
      'restarts': 0,
      'quotaBlocked': false,
      'appId': _tgp,
      'version': '1.12.0+aethone.1',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  // period → (up, down, quality); null = no proxy entry
  late Map<String, (int, int, String)?> usage;
  late bool sdmReady;
  late bool withAppId;

  setUp(() {
    calls.clear();
    usage = {'day': (1 * _mb, 4 * _mb, 'exact'), 'month': (10 * _mb, 40 * _mb, 'exact')};
    sdmReady = true;
    withAppId = true;
    messenger.setMockMethodCallHandler(_ch, (c) async {
      calls.add(c);
      switch (c.method) {
        case 'tgProxyStatus':
          return _status();
        case 'sdmTgProxyAppId':
          return withAppId ? jsonEncode({'appId': _tgp}) : jsonEncode({'error': 'not-running'});
        case 'sdmQuotaState':
          return jsonEncode({
            'ready': sdmReady,
            'generation': 1,
            'path': 'off',
            'dataState': 'ok',
            'switches': {'enforce': false},
            'rules': const [],
            'apps': const [],
            'grants': const [],
            'exempt': const [],
            'scope': const [],
            'engine': const {},
          });
        case 'sdmOverview':
          final period = (c.arguments as Map)['period'] as String;
          final u = usage[period];
          return jsonEncode({
            'overview': {
              'total': {'quality': 'exact', 'total': 100 * _mb},
              'apps': [
                {'app': 'c:\\other\\app.exe', 'usage': {'quality': 'exact', 'up': 9, 'down': 9, 'total': 18}},
                if (u != null)
                  {
                    'app': _tgp,
                    'kind': 'telegram-proxy',
                    'usage': {'quality': u.$3, 'up': u.$1, 'down': u.$2, 'total': u.$1 + u.$2},
                  },
              ],
            },
          });
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_ch, null));

  void winTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, body, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  final sdm = SdmWinClient(channel: _ch, supportedOverride: true);
  final tgc = TelegramProxyClient(channel: _ch, supportedOverride: true);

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

  TelegramProxySettingsPage proxyPage() => TelegramProxySettingsPage(
        store: ConnectionStore(engine: _Engine()),
        client: tgc,
        sdm: sdm,
        autoStart: AutoStartController(backend: _Auto(), supportedOverride: true),
        portBusy: (_) async => false,
        pollEvery: null,
      );

  TrafficAnalyticsPage dmPage({bool focus = false}) => TrafficAnalyticsPage(
        store: ConnectionStore(engine: _Engine()),
        focusTelegramProxy: focus,
        sdm: sdm,
        tgpClient: tgc,
      );

  Future<void> settle(WidgetTester t, [int n = 30]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> surface(WidgetTester t, {double h = 4000}) async {
    t.view.physicalSize = Size(402, h);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  String text(WidgetTester t, String key) => (t.widget(find.byKey(ValueKey(key))) as Text).data!;

  final en = AppStrings.forLocale('en');

  group('TgpUsageReader (the one reader)', () {
    test('matches the proxy by its SDM id; figures pass through', () async {
      final u = await TgpUsageReader.read(sdm, period: TgpUsagePeriod.day, appId: _tgp);
      expect(u.ready, isTrue);
      expect(u.has, isTrue);
      expect(u.up, 1 * _mb);
      expect(u.down, 4 * _mb);
      expect(u.total, 5 * _mb);
      expect(tgpUsageFigure(u), '5.0 MB');
      expect(calls.where((c) => c.method == 'sdmOverview').single.arguments, containsPair('period', 'day'));
    });

    test('no id given: the kind tag finds it; month reads the month', () async {
      final u = await TgpUsageReader.read(sdm, period: TgpUsagePeriod.month);
      expect(u.appId, _tgp);
      expect(tgpUsageFigure(u), '50.0 MB');
    });

    test('at-least is kept; a measured period without the proxy is 0; no service is «—»', () async {
      usage['day'] = (1 * _mb, 1 * _mb, 'at-least');
      expect(tgpUsageFigure(await TgpUsageReader.read(sdm, period: TgpUsagePeriod.day, appId: _tgp)), '≥ 2.0 MB');
      usage['day'] = null;
      expect(tgpUsageFigure(await TgpUsageReader.read(sdm, period: TgpUsagePeriod.day, appId: _tgp)), '0 B');
      sdmReady = false;
      final off = await TgpUsageReader.read(sdm, period: TgpUsagePeriod.day, appId: _tgp);
      expect(off.ready, isFalse);
      expect(tgpUsageFigure(off), '—');
      final none = await TgpUsageReader.read(SdmWinClient(channel: _ch, supportedOverride: false), period: TgpUsagePeriod.day);
      expect(none.ready, isFalse);
    });
  });

  for (final locale in ['en', 'fa']) {
    winTest('$locale: the proxy page and the Data Manager row show the SAME figure (today)', (t) async {
        await surface(t);
      await t.pumpWidget(app(proxyPage(), locale: locale));
      await settle(t);
      final onPage = text(t, 'tgp-used-today');
      await unmount(t);

      await t.pumpWidget(app(dmPage(), locale: locale));
      await settle(t);
      expect(find.byKey(const ValueKey('dm-tgp-row')), findsOneWidget);
      expect(text(t, 'dm-tgp-total'), onPage);
      expect(onPage, '5.0 MB');
      // identifiable: name + glyph + badge
      final s = AppStrings.forLocale(locale);
      expect(text(t, 'dm-tgp-name'), s.tgpTitle);
      expect(find.byKey(const ValueKey('dm-tgp-badge')), findsOneWidget);
      expect(find.text(s.tgpDmBadge), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('dm-tgp-icon')), matching: find.byIcon(Icons.send_rounded)), findsOneWidget);
      // usage only — no limit wording, no rule call
      expect(
        find.descendant(
            of: find.byKey(const ValueKey('dm-tgp-row')),
            matching: find.textContaining(RegExp(r'limit|محدودیت', caseSensitive: false))),
        findsNothing,
      );
      expect(calls.where((c) => c.method == 'sdmUpsertRule' || c.method == 'sdmGrant'), isEmpty);
      expect(t.takeException(), isNull);
      await unmount(t);
    });
  }

  winTest('«This month» in the Data Manager reads the SDM month (and says so)', (t) async {
    await surface(t);
    await t.pumpWidget(app(dmPage()));
    await settle(t);
    expect(text(t, 'dm-tgp-total'), '5.0 MB');
    final chip = find.byKey(const ValueKey('traffic-range-thisMonth'));
    await t.dragUntilVisible(chip, find.byKey(const ValueKey('traffic-range-today')), const Offset(-80, 0));
    await t.pump();
    await t.tap(chip);
    await settle(t);
    expect(text(t, 'dm-tgp-total'), '50.0 MB');
    expect(calls.where((c) => c.method == 'sdmOverview').map((c) => (c.arguments as Map)['period']), contains('month'));
    expect(text(t, 'dm-tgp-detail'), startsWith(TrafficStrings.forCode('en').rangeThisMonth));
    await unmount(t);
  });

  winTest('the Data Manager row opens the proxy page', (t) async {
    await surface(t);
    await t.pumpWidget(app(dmPage()));
    await settle(t);
    await t.ensureVisible(find.byKey(const ValueKey('dm-tgp-row')));
    await t.tap(find.byKey(const ValueKey('dm-tgp-row')));
    await settle(t, 40);
    expect(find.byType(TelegramProxySettingsPage), findsOneWidget);
    expect(text(t, 'tgp-used-today'), '5.0 MB');
    await unmount(t);
  });

  winTest('the proxy page opens the Data Manager on the proxy row; its tap goes back', (t) async {
    await surface(t, h: 874);
    await t.pumpWidget(app(proxyPage()));
    await settle(t);
    final link = find.byKey(const ValueKey('nav-tgp-open-dm'));
    await t.ensureVisible(link);
    await settle(t, 6);
    await t.tap(link);
    await settle(t, 50);
    final dm = t.widget<TrafficAnalyticsPage>(find.byType(TrafficAnalyticsPage));
    expect(dm.focusTelegramProxy, isTrue);
    expect(find.byKey(const ValueKey('dm-tgp-focus')), findsOneWidget);
    // scrolled to: the row is on screen in the 874 px window
    final r = t.getRect(find.byKey(const ValueKey('dm-tgp-row')));
    expect(r.top, greaterThanOrEqualTo(0));
    expect(r.bottom, lessThanOrEqualTo(874));
    expect(text(t, 'dm-tgp-total'), '5.0 MB');
    await t.tap(find.byKey(const ValueKey('dm-tgp-row')));
    await settle(t, 40);
    expect(find.byType(TrafficAnalyticsPage), findsNothing);
    expect(find.byType(TelegramProxySettingsPage), findsOneWidget);
    expect(t.takeException(), isNull);
    await unmount(t);
  });

  winTest('meter not running: the row says so, the figure is «—»', (t) async {
    sdmReady = false;
    await surface(t);
    await t.pumpWidget(app(dmPage()));
    await settle(t);
    expect(text(t, 'dm-tgp-total'), '—');
    expect(text(t, 'dm-tgp-detail'), en.tgpUsageUnavailable);
    await unmount(t);
  });

  testWidgets('Android: no Telegram Proxy row (Android untouched)', variant: TargetPlatformVariant.only(TargetPlatform.android), (t) async {
    await surface(t);
    await t.pumpWidget(app(TrafficAnalyticsPage(store: ConnectionStore(engine: _Engine()))));
    await settle(t);
    expect(find.byKey(const ValueKey('dm-tgp-row')), findsNothing);
    expect(calls.where((c) => c.method.startsWith('sdm')), isEmpty);
    await unmount(t);
  });

  test('the new wording exists in fa, ru, zh and tk', () {
    for (final l in ['fa', 'ru', 'zh', 'tk']) {
      final s = AppStrings.forLocale(l);
      for (final (a, b) in [
        (s.tgpDmBadge, en.tgpDmBadge),
        (s.tgpDmRowDesc, en.tgpDmRowDesc),
        (s.tgpOpenDataManagerDesc, en.tgpOpenDataManagerDesc),
      ]) {
        expect(a, isNot(b), reason: l);
        expect(a, isNot(startsWith('tgp')), reason: l);
      }
    }
  });
}
