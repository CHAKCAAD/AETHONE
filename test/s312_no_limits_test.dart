// S3.12 item 1 — the Limits («محدودیت‌ها») tab is gone from the Traffic
// Analytics hub: no tab switch, no Limits view, no «set plan / manage
// limits» button on the phone card, no per-app «data limit» row, and the
// card no longer reads the mobile plan (a persisted plan is ignored).
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/datamanager/dm_client.dart';
import 'package:aethone/datamanager/dm_strings.dart';
import 'package:aethone/features/analytics/traffic_analytics_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'data_manager_test.dart' as base;

void main() {
  for (final locale in const ['fa', 'en']) {
    testWidgets('hub ($locale): usage only, no Limits anywhere', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      base.installMock(t);
      final s = DmStrings.forCode(locale);
      // The removed wording, as it read before S3.12 (the keys are gone).
      final gone = locale == 'fa'
          ? const ['محدودیت‌ها', 'محدودیت‌ها و هشدارها', 'ثبت بسته من', 'بسته اینترنت همراه']
          : const ['Limits', 'Limits and alerts', 'Set my plan', 'Mobile data plan'];
      await t.pumpWidget(base.booth(
        TrafficAnalyticsPage(
          store: ConnectionStore(engine: base.Engine0()),
          dmClient: DmClient(),
          catalog: base.Catalog0(),
        ),
        locale,
      ));
      await base.settle(t);
      // the phone card is still there (Android)
      expect(find.byKey(const ValueKey('hub-device')), findsOneWidget);
      expect(find.text(s.g('devicePhone')), findsOneWidget);
      // …but no Limits tab, view, button or plan read
      for (final x in gone) {
        expect(find.textContaining(x), findsNothing, reason: x);
      }
      expect(find.byKey(const ValueKey('segment-pill-hub-tab')), findsNothing);
      expect(find.byKey(const ValueKey('hub-limits')), findsNothing);
      expect(find.byKey(const ValueKey('hub-win-quotas')), findsNothing);
      expect(find.byKey(const ValueKey('open-limits')), findsNothing);
      expect(base.calls.where((c) => c.method.startsWith('dmSet')).map((c) => c.method),
          isNot(contains('dmSetBudget')));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('app detail: no «data limit for this app» row', (t) async {
    t.view.physicalSize = const Size(402, 2600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    base.installMock(t);
    await t.pumpWidget(base.booth(
      TrafficAppDetailPage(store: ConnectionStore(engine: base.Engine0()), app: 'org.telegram.messenger'),
      'en',
    ));
    await base.settle(t);
    expect(find.byKey(const ValueKey('traffic-app-limit')), findsNothing);
    expect(find.text('Data limit for this app'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
