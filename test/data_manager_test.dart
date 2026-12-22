import 'dart:convert';

import 'package:aethone/app.dart';
import 'package:aethone/connection/app_catalog.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/datamanager/dm_client.dart';
import 'package:aethone/datamanager/dm_models.dart';
import 'package:aethone/datamanager/dm_strings.dart';
import 'package:aethone/features/datamanager/data_manager_page.dart';
import 'package:aethone/features/datamanager/dm_widgets.dart';
import 'package:flutter/cupertino.dart' show CupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// Smart Data Manager — models, insights, localisation completeness and
/// the screens (every app language × Dark/Light) against a MOCK channel.
/// The fixture numbers below are test data only; lib/ ships none.

class Engine0 extends EngineAdapter {
  @override
  Stream<EngineEvent> get events => const Stream.empty();
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

class Catalog0 implements AppCatalogChannel {
  @override
  Future<List<InstalledApp>> installedApps() async => const [
    InstalledApp(packageName: 'org.telegram.messenger', label: 'Telegram'),
    InstalledApp(packageName: 'com.google.android.youtube', label: 'YouTube'),
    InstalledApp(packageName: 'com.whatsapp', label: 'WhatsApp'),
  ];
  @override
  Future<Map<String, Uint8List>> appIcons(List<String> packages, int sizePx) async => const {};
}

const _now = 1765700000000; // fixed fixture clock

Map<String, Object?> _rule(String id, String app, int limit, {String period = 'DAILY', String net = 'MOBILE', String action = 'BLOCK'}) => {
  'id': id,
  'app': app,
  'limit': limit,
  'period': period,
  'net': net,
  'action': action,
  'enabled': true,
  'startDay': 1,
  'weekStart': 7,
  'customFrom': 0,
  'customTo': 0,
  'thresholds': [50, 75, 90, 100],
  'pausedUntil': 0,
};

Map<String, Object?> _status(Map<String, Object?> rule, int used, String state, {String? note, bool blocking = false}) {
  final limit = rule['limit']! as int;
  return {
    'rule': rule,
    'windowStart': _now - 3600000 * 10,
    'windowEnd': _now + 3600000 * 14,
    'used': used,
    'up': used ~/ 5,
    'down': used - used ~/ 5,
    'source': 'netstats',
    'effLimit': limit,
    'extra': 0,
    'percent': used * 100 / limit,
    'state': state,
    'note': note,
    'releasedUntil': null,
    'forecast': used * 2,
    'depletionAt': null,
    'blocking': blocking,
    'blockable': note == null,
    'capReason': note,
    'uid': 10123,
  };
}

Map<String, Object?> stateFixture({bool access = true, bool restricted = false, bool notifications = true}) => {
  'now': _now,
  'reason': 'ui',
  'usageAccess': access,
  'usageRestricted': restricted,
  'notifications': notifications,
  'sdk': 34,
  'degraded': null,
  'profile': {'id': 'balanced', 'reason': 'manual', 'scalePct': 100, 'enforce': true},
  'tunnel': {'up': true, 'routed': true, 'appMode': 'all', 'armed': true, 'net': 'MOBILE', 'refusedFlows': 12, 'abortedFlows': 3},
  'rules': [
    _status(_rule('r1', 'org.telegram.messenger', 200 * kMB), 210 * kMB, 'BLOCKED', blocking: true),
    _status(
      _rule('r2', 'com.google.android.youtube', kGB, period: 'MONTHLY', net: 'ANY'),
      950 * kMB,
      'NEAR',
      note: 'app-outside-tunnel',
    ),
    _status(_rule('r3', 'com.whatsapp', 500 * kMB, action: 'NOTIFY'), 40 * kMB, 'OK'),
  ],
  'budgets': [
    _status({..._rule('budget:MOBILE', '*', 10 * kGB, period: 'BILLING', action: 'NOTIFY')}, 6 * kGB, 'WARN'),
  ],
  'budgetConfig': [
    {
      'net': 'MOBILE',
      'limit': 10 * kGB,
      'startDay': 5,
      'enabled': true,
      'thresholds': [50, 75, 90, 100],
    },
  ],
  'saver': {'manual': 'balanced', 'economyScalePct': 80, 'autoEconomy': true, 'autoEconomyPct': 90, 'autoEconomyNet': 'MOBILE', 'customs': [], 'schedules': []},
  'exempt': ['com.whatsapp'],
  'grants': [],
  'perf': {'evalMs': 14, 'evals': 3},
};

Map<String, dynamic> stateFixtureJson() => jsonDecode(jsonEncode(stateFixture())) as Map<String, dynamic>;

Map<String, Object?> overviewFixture() {
  final days = [
    for (var i = 0; i < 31; i++)
      {
        't': _now - (30 - i) * 86400000,
        'mobileUp': 20 * kMB,
        'mobileDown': (100 + (i % 7) * 30) * kMB,
        'wifiUp': 30 * kMB,
        'wifiDown': (i == 27 ? 3000 : 300) * kMB,
      },
  ];
  return {
    'usageAccess': true,
    'days': days,
    'monthStart': _now - 13 * 86400000,
    'apps': [
      {'app': 'org.telegram.messenger', 'mobileUp': 40 * kMB, 'mobileDown': 900 * kMB, 'wifiUp': 10 * kMB, 'wifiDown': 400 * kMB, 'roam': 0},
      {'app': 'com.google.android.youtube', 'mobileUp': 5 * kMB, 'mobileDown': 600 * kMB, 'wifiUp': 5 * kMB, 'wifiDown': 2000 * kMB, 'roam': 0},
      {'app': '~tethering', 'mobileUp': 1 * kMB, 'mobileDown': 50 * kMB, 'wifiUp': 0, 'wifiDown': 0, 'roam': 0},
    ],
    'prevApps': [
      {'app': 'org.telegram.messenger', 'mobileUp': 40 * kMB, 'mobileDown': 1200 * kMB, 'wifiUp': 10 * kMB, 'wifiDown': 400 * kMB, 'roam': 0},
    ],
  };
}

final calls = <MethodCall>[];

void installMock(WidgetTester t, {bool access = true, bool restricted = false, bool notifications = true}) {
  calls.clear();
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('aethone/engine'), (call) async {
    calls.add(call);
    switch (call.method) {
      case 'dmState':
      case 'dmUpsertRule':
      case 'dmDeleteRule':
      case 'dmSetRuleEnabled':
      case 'dmPauseRule':
      case 'dmGrant':
      case 'dmSetSaver':
      case 'dmSetBudget':
      case 'dmSetExempt':
        return jsonEncode(stateFixture(access: access, restricted: restricted, notifications: notifications));
      case 'dmOverview':
        return jsonEncode(access ? overviewFixture() : {'usageAccess': false});
      case 'dmHistory':
        return jsonEncode([
          {'t': _now - 60000, 'kind': 'blocked', 'rule': 'r1', 'app': 'org.telegram.messenger', 'detail': null},
          {'t': _now - 120000, 'kind': 'alert', 'rule': 'r1', 'app': 'org.telegram.messenger', 'detail': '90'},
        ]);
      case 'dmAppSeries':
        return jsonEncode({
          'source': 'netstats',
          'series': [
            for (var i = 0; i < 7; i++)
              {'t': _now - (6 - i) * 86400000, 'mobileUp': 5 * kMB, 'mobileDown': 50 * kMB, 'wifiUp': 2 * kMB, 'wifiDown': 80 * kMB, 'roam': 0},
          ],
          'sharedUid': [],
        });
      case 'dmSetStrings':
        return '{}';
      case 'trafficLabels':
        return {'org.telegram.messenger': 'Telegram', 'com.google.android.youtube': 'YouTube', 'com.whatsapp': 'WhatsApp'};
      default:
        return null;
    }
  });
}

Widget booth(Widget child, String locale) => MaterialApp(
  locale: Locale(locale),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    _TkFallback<MaterialLocalizations>(GlobalMaterialLocalizations.delegate),
    _TkFallback<WidgetsLocalizations>(GlobalWidgetsLocalizations.delegate),
    _TkFallback<CupertinoLocalizations>(GlobalCupertinoLocalizations.delegate),
  ],
  home: child,
);

/// The app's Turkmen seam (lib/app.dart keeps its own private copy): tk
/// gets the English framework strings; DmStrings still resolves tk.
class _TkFallback<T> extends LocalizationsDelegate<T> {
  const _TkFallback(this.en);
  final LocalizationsDelegate<T> en;
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'tk';
  @override
  Future<T> load(Locale locale) => en.load(const Locale('en'));
  @override
  bool shouldReload(covariant LocalizationsDelegate<T> old) => false;
}

void noError(WidgetTester t) {
  final e = t.takeException();
  expect(e, isNull, reason: '$e');
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('models', () {
    test('byte basis is binary and exact', () {
      expect(bytesOf(1, 'MB'), 1048576);
      expect(bytesOf(1, 'GB'), 1073741824);
      expect(bytesOf(1.5, 'GB'), 1610612736);
      expect(bytesOf(0.25, 'GB'), 268435456);
      expect(bytesOf(-1, 'MB'), -1);
      expect(bytesOf(1, 'XB'), -1);
      expect(unitValueOf(1610612736), (1.5, 'GB'));
      expect(unitValueOf(500 * kMB), (500.0, 'MB'));
    });

    test('rule json round trip matches the native keys', () {
      const r = DmRule(app: 'a', limitBytes: 5, period: DmPeriod.billing, net: DmNet.roaming, action: DmAction.guide, startDay: 31);
      final j = r.toJson();
      expect(j['period'], 'BILLING');
      expect(j['net'], 'ROAMING');
      expect(j['action'], 'GUIDE');
      final back = DmRule.fromJson(jsonDecode(jsonEncode(j)) as Map<String, dynamic>);
      expect(back.startDay, 31);
      expect(back.net, DmNet.roaming);
      expect(back.problem(), isNull);
      expect(r.copyWith(limitBytes: 0).problem(), 'limit');
      expect(r.copyWith(startDay: 32).problem(), 'startDay');
    });

    test('a network value this build does not know is never widened to any', () {
      for (final raw in ['SATELLITE', '', null, 7]) {
        final r = DmRule.fromJson({'id': 'x', 'app': 'a', 'limit': 5, 'period': 'DAILY', 'net': raw});
        expect(r.net, DmNet.unknown, reason: '$raw');
        expect(r.net == DmNet.any, isFalse);
        expect(r.problem(), 'net');
      }
      // the Windows contract values round-trip
      for (final n in [DmNet.ethernet, DmNet.cellular]) {
        final j = DmRule(app: 'a', limitBytes: 5, net: n).toJson();
        expect(DmRule.fromJson(jsonDecode(jsonEncode(j)) as Map<String, dynamic>).net, n);
      }
      // the Android editor never offers Windows values
      expect(kDmAndroidNets, [DmNet.any, DmNet.mobile, DmNet.wifi, DmNet.roaming]);
      // a budget on an unknown network is dropped, not shown as mobile
      final fx = stateFixture();
      fx['budgetConfig'] = [
        {'net': 'SATELLITE', 'limit': 9, 'startDay': 1},
        {'net': 'MOBILE', 'limit': 8, 'startDay': 1},
      ];
      final st = DmState.fromJson(jsonDecode(jsonEncode(fx)) as Map<String, dynamic>);
      expect(st.budgetConfig.map((b) => b.net), [DmNet.mobile]);
    });

    test('state parses the native document', () {
      final st = DmState.fromJson(jsonDecode(jsonEncode(stateFixture())) as Map<String, dynamic>);
      expect(st.rules, hasLength(3));
      expect(st.rules.first.blocking, isTrue);
      expect(st.rules[1].note, 'app-outside-tunnel');
      expect(st.budgetOf(DmNet.mobile)!.remaining, 4 * kGB);
      expect(st.rulesOf('com.whatsapp').single.state, 'OK');
      expect(st.refusedFlows, 12);
      expect(st.saver.autoEconomy, isTrue);
    });
  });

  group('insights', () {
    test('daily average skips the running day', () {
      expect(DmInsights.dailyAverage([10, 20, 999]), 15);
      expect(DmInsights.dailyAverage([5]), isNull);
    });

    test('spike detection needs history, size and a real jump', () {
      final flat = List<int>.filled(10, 100 * kMB);
      expect(DmInsights.spikes([...flat, 400 * kMB]), [10]);
      expect(DmInsights.spikes([...flat, 150 * kMB]), isEmpty);
      expect(DmInsights.spikes([1, 1, 1, 1, 1, 40 * kMB]), isEmpty); // < 50 MB floor
      expect(DmInsights.spikes([100, 100, 100, 9999999999]), isEmpty); // < 5 prior days
    });

    test('period estimate is linear and safe at the start', () {
      expect(DmInsights.periodEstimate(used: 50, start: 0, end: 200 * 3600000, now: 100 * 3600000), 100);
      // 1 minute in: elapsed floored to 1 h
      expect(DmInsights.periodEstimate(used: 10, start: 0, end: 3 * 3600000, now: 60000), 40); // not 1 800
      expect(DmInsights.periodEstimate(used: 70, start: 0, end: 10, now: 20), 70);
    });

    test('change vs previous period', () {
      expect(DmInsights.changePct(80, 100), -20);
      expect(DmInsights.changePct(150, 100), 50);
      expect(DmInsights.changePct(10, 0), isNull);
    });

    test('suggested quotas round up with headroom', () {
      final days = [100 * kMB, 120 * kMB, 80 * kMB, 110 * kMB, 90 * kMB];
      expect(DmInsights.suggestQuota(days, DmPeriod.daily), 250 * kMB); // p90 120 MB * 1.2 = 144 -> 250
      expect(DmInsights.suggestQuota(days, DmPeriod.monthly), 4 * kGB); // 100 MB*30*1.2 = 3600 MB > 3.5 GB -> 4 GB
      expect(DmInsights.suggestQuota([1, 2], DmPeriod.daily), isNull);
      expect(DmInsights.niceCeil(1), 10 * kMB);
      expect(DmInsights.niceCeil(kGB + 1), kGB + kGB ~/ 2);
    });

    test('near-limit and top consumers', () {
      final st = DmState.fromJson(jsonDecode(jsonEncode(stateFixture())) as Map<String, dynamic>);
      expect(DmInsights.nearLimit(st.rules).map((s) => s.rule.id), ['r1', 'r2']);
      final ov = DmOverview.fromJson(jsonDecode(jsonEncode(overviewFixture())) as Map<String, dynamic>);
      expect(DmInsights.top(ov.apps, DmNet.mobile).first.app, 'org.telegram.messenger');
      expect(DmInsights.top(ov.apps, DmNet.wifi).first.app, 'com.google.android.youtube');
      expect(DmInsights.top(ov.apps, DmNet.any).any((a) => a.app.startsWith('~')), isFalse);
    });
  });

  group('strings', () {
    final en = DmStrings.table['en']!;
    Set<String> ph(String s) => RegExp(r'\{(\w+)\}').allMatches(s).map((m) => m[1]!).toSet();
    for (final code in ['fa', 'ru', 'zh', 'tk']) {
      test('$code has every key with the same placeholders', () {
        final t = DmStrings.table[code]!;
        expect(en.keys.toSet().difference(t.keys.toSet()), isEmpty, reason: 'missing in $code');
        expect(t.keys.toSet().difference(en.keys.toSet()), isEmpty, reason: 'extra in $code');
        for (final k in en.keys) {
          expect(ph(t[k]!), ph(en[k]!), reason: '$code.$k placeholders');
          expect(t[k]!.trim(), isNotEmpty, reason: '$code.$k empty');
        }
      });
    }
    test('every app locale resolves to its own table', () {
      for (final l in AethoneApp.supportedLocales) {
        expect(DmStrings.table.containsKey(l.languageCode), isTrue, reason: l.toString());
      }
    });
    test('every capability reason and state the native side emits has a text', () {
      const reasons = [
        'vpn-off',
        'unrouted-start',
        'app-outside-tunnel',
        'own-app',
        'system-uid',
        'system-app',
        'critical-app',
        'shared-uid-critical',
        'exempt',
        'store-degraded',
        'android-too-old',
        'not-installed',
        'profile-unlimited',
        'usage-unreliable',
        'network-unknown',
        'other-network',
        // phase 2
        'shared-uid',
      ];
      for (final u in ['no-usage-access', 'analytics-off', 'netstats-error', 'tunnel-error', 'not-installed', 'unmeasured']) {
        expect(en.containsKey('um_$u'), isTrue, reason: u);
      }
      for (final r in reasons) {
        expect(en.containsKey('cap_$r'), isTrue, reason: r);
      }
      for (final s in ['OK', 'WARN', 'NEAR', 'OVER', 'BLOCKED', 'RELEASED', 'PAUSED', 'DISABLED', 'EXPIRED', 'UNMEASURED']) {
        expect(en.containsKey('st$s'), isTrue, reason: s);
      }
    });
  });

  group('screens', () {
    for (final locale in ['fa', 'en', 'ru', 'zh', 'tk']) {
      for (final light in [false, true]) {
        testWidgets('limits view + app details render: $locale ${light ? 'light' : 'dark'}', (t) async {
          t.view.physicalSize = const Size(402, 2600);
          t.view.devicePixelRatio = 1.0;
          addTearDown(t.view.reset);
          AethThemeSync.palette = light ? AethPal.light : AethPal.night;
          AethThemeSync.light = light;
          addTearDown(() {
            AethThemeSync.palette = AethPal.night;
            AethThemeSync.light = false;
          });
          installMock(t);
          final store = ConnectionStore(engine: Engine0());
          await t.pumpWidget(booth(DataManagerPage(store: store, client: DmClient(), catalog: Catalog0()), locale));
          await settle(t);
          final s = DmStrings.forCode(locale);
          expect(find.text(s.g('title')), findsWidgets);
          noError(t);
          // RTL for Persian, LTR otherwise (content blocks)
          final dir = Directionality.of(t.element(find.text(s.g('appLimits')).first));
          expect(dir, locale == 'fa' ? TextDirection.rtl : TextDirection.ltr);
          // the live network, the mobile plan and the limited apps
          expect(find.text(s.f('netNow', {'net': s.g('mobile')})), findsOneWidget);
          expect(find.text(s.g('mobilePlan')), findsWidgets);
          expect(find.byKey(const ValueKey('dm-app-org.telegram.messenger')), findsOneWidget);
          // Usage Access granted: no optional card
          expect(find.byKey(const ValueKey('action-dm-usage-access')), findsNothing);
          noError(t);
          // App details
          await t.tap(find.byKey(const ValueKey('dm-app-org.telegram.messenger')));
          await settle(t);
          await settle(t);
          expect(find.text(s.g('stBLOCKED')), findsWidgets);
          expect(find.text(s.f('ev_alert', {'d': '90'})), findsOneWidget);
          expect(find.widgetWithText(DmChip, s.g('stBLOCKED')), findsOneWidget);
          noError(t);
        });
      }
    }

    testWidgets('without Usage Access the page still works and offers it as optional', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      installMock(t, access: false);
      await t.pumpWidget(
        booth(
          DataManagerPage(
            store: ConnectionStore(engine: Engine0()),
            client: DmClient(),
            catalog: Catalog0(),
          ),
          'en',
        ),
      );
      await settle(t);
      final s = DmStrings.forCode('en');
      expect(find.text(s.g('usageAccessTitle')), findsOneWidget);
      expect(find.text(s.g('accessOptional')), findsOneWidget);
      expect(find.text(s.g('mobilePlan')), findsWidgets);
      await t.ensureVisible(find.byKey(const ValueKey('action-dm-usage-access')));
      await t.tap(find.byKey(const ValueKey('action-dm-usage-access')));
      await t.pump();
      expect(calls.any((c) => c.method == 'dmOpenUsageAccess'), isTrue);
    });

    testWidgets('Android 13 restricted settings: the card walks to App info', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      installMock(t, access: false, restricted: true);
      await t.pumpWidget(booth(DataManagerPage(store: ConnectionStore(engine: Engine0()), client: DmClient(), catalog: Catalog0()), 'en'));
      await settle(t);
      final s = DmStrings.forCode('en');
      expect(find.text(s.g('restrictedSteps')), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('action-dm-usage-access')));
      await t.tap(find.byKey(const ValueKey('action-dm-usage-access')));
      await t.pump();
      expect(calls.any((c) => c.method == 'dmOpenAppInfo'), isTrue);
      expect(calls.any((c) => c.method == 'dmOpenUsageAccess'), isFalse);
    });

    testWidgets('muted alerts are reported with a way to turn them on', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      installMock(t, notifications: false);
      await t.pumpWidget(booth(DataManagerPage(store: ConnectionStore(engine: Engine0()), client: DmClient(), catalog: Catalog0()), 'en'));
      await settle(t);
      final s = DmStrings.forCode('en');
      expect(find.text(s.g('notifOffTitle')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('action-dm-notifications')));
      await t.pump();
      expect(calls.any((c) => c.method == 'dmOpenNotifications'), isTrue);
    });

    // YouTube's only limit is MONTHLY/ANY, so a DAILY/MOBILE one is a new slot.
    testWidgets('add a limit: pick an app, the short form, saved with two alerts', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      installMock(t);
      await t.pumpWidget(booth(DataManagerPage(store: ConnectionStore(engine: Engine0()), client: DmClient(), catalog: Catalog0()), 'en'));
      await settle(t);
      await t.ensureVisible(find.byKey(const ValueKey('action-dm-add-app-limit')));
      await t.tap(find.byKey(const ValueKey('action-dm-add-app-limit')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('dm-pick-com.google.android.youtube')));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('dm-amount')), '300');
      await t.pump();
      await t.ensureVisible(find.byKey(const ValueKey('action-dm-rule-save')));
      await t.tap(find.byKey(const ValueKey('action-dm-rule-save')));
      await settle(t);
      final call = calls.lastWhere((c) => c.method == 'dmUpsertRule');
      final rule = jsonDecode((call.arguments as Map)['rule'] as String) as Map<String, dynamic>;
      expect(rule['app'], 'com.google.android.youtube');
      expect(rule['limit'], 300 * kMB);
      expect(rule['period'], 'DAILY');
      expect(rule['net'], 'MOBILE');
      expect(rule['action'], 'NOTIFY');
      expect(rule['thresholds'], [80, 100]);
    });

    // Owner round 2: one limit per app × period × network. WhatsApp already
    // has a DAILY/MOBILE limit (r3), so the short form's default is refused
    // in place and nothing reaches the native side.
    testWidgets('a second limit on the same slot is refused, nothing is sent', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      installMock(t);
      await t.pumpWidget(booth(DataManagerPage(store: ConnectionStore(engine: Engine0()), client: DmClient(), catalog: Catalog0()), 'en'));
      await settle(t);
      await t.ensureVisible(find.byKey(const ValueKey('action-dm-add-app-limit')));
      await t.tap(find.byKey(const ValueKey('action-dm-add-app-limit')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('dm-pick-com.whatsapp')));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('dm-amount')), '300');
      await t.pump();
      await t.ensureVisible(find.byKey(const ValueKey('action-dm-rule-save')));
      await t.tap(find.byKey(const ValueKey('action-dm-rule-save')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      // the editor stays open (not popped) and the native side heard nothing
      expect(find.byKey(const ValueKey('action-dm-rule-save')), findsOneWidget);
      expect(calls.where((c) => c.method == 'dmUpsertRule'), isEmpty);
      await settle(t);
    });

    testWidgets('adding a limit sends exact bytes to the native side', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      installMock(t);
      final store = ConnectionStore(engine: Engine0());
      final st = DmState.fromJson(jsonDecode(jsonEncode(stateFixture())) as Map<String, dynamic>);
      await t.pumpWidget(booth(DmAppDetailPage(store: store, app: 'com.whatsapp', client: DmClient(), initial: st, onChanged: (_) {}), 'en'));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('action-dm-add-rule')));
      await settle(t);
      await t.enterText(find.byKey(const ValueKey('dm-amount')), '1.5');
      await t.tap(find.byKey(const ValueKey('pill-dm-unit-GB')));
      await t.pump();
      await t.tap(find.text(DmStrings.forCode('en').g('periodMonthly')));
      await t.pump();
      await t.tap(find.text(DmStrings.forCode('en').g('actBlock')));
      await t.pump();
      await t.ensureVisible(find.byKey(const ValueKey('action-dm-rule-save')));
      await t.tap(find.byKey(const ValueKey('action-dm-rule-save')));
      await settle(t);
      final call = calls.lastWhere((c) => c.method == 'dmUpsertRule');
      final rule = jsonDecode((call.arguments as Map)['rule'] as String) as Map<String, dynamic>;
      expect(rule['limit'], 1610612736);
      expect(rule['period'], 'MONTHLY');
      expect(rule['action'], 'BLOCK');
      expect(rule['app'], 'com.whatsapp');
      expect(rule['net'], 'MOBILE');
    });

    testWidgets('temporary release and extra volume reach the native side', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      installMock(t);
      final st = DmState.fromJson(jsonDecode(jsonEncode(stateFixture())) as Map<String, dynamic>);
      await t.pumpWidget(
        booth(
          DmAppDetailPage(
            store: ConnectionStore(engine: Engine0()),
            app: 'org.telegram.messenger',
            client: DmClient(),
            initial: st,
            onChanged: (_) {},
          ),
          'en',
        ),
      );
      await settle(t);
      await t.ensureVisible(find.byKey(const ValueKey('dm-rel15-r1')));
      await t.tap(find.byKey(const ValueKey('dm-rel15-r1')));
      await settle(t);
      final g = calls.lastWhere((c) => c.method == 'dmGrant').arguments as Map;
      expect(g['kind'], 'release-15m');
      expect(g['id'], 'r1');
      await t.ensureVisible(find.byKey(const ValueKey('dm-x50-r1')));
      await t.tap(find.byKey(const ValueKey('dm-x50-r1')));
      await settle(t);
      final x = calls.lastWhere((c) => c.method == 'dmGrant').arguments as Map;
      expect(x['kind'], 'extra');
      expect(x['bytes'], 50 * kMB);
    });

    testWidgets('the capability limitation is shown instead of a false block', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      installMock(t);
      final st = DmState.fromJson(jsonDecode(jsonEncode(stateFixture())) as Map<String, dynamic>);
      await t.pumpWidget(
        booth(
          DmAppDetailPage(
            store: ConnectionStore(engine: Engine0()),
            app: 'com.google.android.youtube',
            client: DmClient(),
            initial: st,
            onChanged: (_) {},
          ),
          'en',
        ),
      );
      await settle(t);
      final s = DmStrings.forCode('en');
      expect(find.text(s.g('cap_app-outside-tunnel')), findsOneWidget);
      expect(find.widgetWithText(DmChip, s.g('stBLOCKED')), findsNothing);
      expect(find.widgetWithText(DmChip, s.g('stNEAR')), findsOneWidget);
    });
  });
}
