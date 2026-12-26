// S3.12 item 1 (revised) — the Limits («محدودیت‌ها») tab is Windows-only
// removed: Windows (whose limits UI never shipped) shows usage only — no tab
// switch, no Limits view, no limits wording in the hub subtitle — while
// Android keeps the Usage/Limits tab switch, the Data Manager limits view,
// the phone card's «set plan / limits» button and the per-app limit row.
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/datamanager/dm_client.dart';
import 'package:aethone/datamanager/dm_strings.dart';
import 'package:aethone/features/analytics/traffic_analytics_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'data_manager_test.dart' as base;

void main() {
  const locales = ['fa', 'en', 'ru', 'zh', 'tk'];

  Future<void> pumpHub(WidgetTester t, String locale) async {
    t.view.physicalSize = const Size(402, 2600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    base.installMock(t);
    await t.pumpWidget(base.booth(
      TrafficAnalyticsPage(
        store: ConnectionStore(engine: base.Engine0()),
        dmClient: DmClient(),
        catalog: base.Catalog0(),
      ),
      locale,
    ));
    await base.settle(t);
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  for (final locale in const ['fa', 'en']) {
    testWidgets('Windows hub ($locale): usage only, no Limits tab', (t) async {
      await pumpHub(t, locale);
      final s = DmStrings.forCode(locale);
      expect(find.byKey(const ValueKey('segment-pill-hub-tab')), findsNothing);
      expect(find.text(s.g('tabLimits')), findsNothing);
      expect(find.byKey(const ValueKey('hub-limits')), findsNothing);
      expect(find.byKey(const ValueKey('hub-win-quotas')), findsNothing);
      expect(find.byKey(const ValueKey('open-limits')), findsNothing);
      expect(find.text(s.g('manageLimits')), findsNothing);
      await unmount(t);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('Android hub ($locale): the Limits tab is there and opens the limits view', (t) async {
      await pumpHub(t, locale);
      final s = DmStrings.forCode(locale);
      expect(find.byKey(const ValueKey('segment-pill-hub-tab')), findsOneWidget);
      expect(find.text(s.g('tabUsage')), findsOneWidget);
      expect(find.text(s.g('tabLimits')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-device')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-limits')), findsNothing);
      await t.tap(find.text(s.g('tabLimits')));
      await base.settle(t);
      expect(find.byKey(const ValueKey('hub-limits')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-win-quotas')), findsNothing);
      await unmount(t);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  test('hub subtitle: Android names limits, the Windows wording does not', () {
    final limits = RegExp(r'limit|محدودیت|лимит|限额|çäk|alert|هشدار|уведомлен|提醒|duýduryş', caseSensitive: false);
    for (final l in locales) {
      final s = DmStrings.forCode(l);
      expect(s.g('hubSubtitle'), matches(limits), reason: l);
      expect(s.g('hubSubtitleDesktop').trim(), isNotEmpty, reason: l);
      expect(s.g('hubSubtitleDesktop'), isNot(matches(limits)), reason: l);
    }
  });

  testWidgets('Android app detail: the «data limit for this app» row is there', (t) async {
    t.view.physicalSize = const Size(402, 2600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    base.installMock(t);
    await t.pumpWidget(base.booth(
      TrafficAppDetailPage(store: ConnectionStore(engine: base.Engine0()), app: 'org.telegram.messenger'),
      'en',
    ));
    await base.settle(t);
    final row = find.byKey(const ValueKey('nav-traffic-app-limit'), skipOffstage: false);
    expect(row, findsOneWidget);
    expect(find.text('Data limit for this app', skipOffstage: false), findsOneWidget);
    await unmount(t);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Windows app detail: no «data limit for this app» row', (t) async {
    t.view.physicalSize = const Size(402, 2600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    base.installMock(t);
    await t.pumpWidget(base.booth(
      TrafficAppDetailPage(store: ConnectionStore(engine: base.Engine0()), app: 'org.telegram.messenger'),
      'en',
    ));
    await base.settle(t);
    expect(find.byKey(const ValueKey('nav-traffic-app-limit')), findsNothing);
    expect(find.text('Data limit for this app', skipOffstage: false), findsNothing);
    await unmount(t);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
