// IAPE — the Auto settings page, the connection-page entry row and the
// strings in every language. Only real counters are shown: an empty
// history shows the honest empty note, never a number.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/features/settings/auto_engine_page.dart';
import 'package:aethone/features/settings/connection_page.dart';
import 'package:aethone/l10n/app_strings.dart';

Widget _booth(Widget child, {String locale = 'fa'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

Future<void> _surface(WidgetTester tester) async {
  tester.view.physicalSize = const Size(402 * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

ConnectionStore _store() => ConnectionStore(engine: EngineNotWiredAdapter());

void main() {
  test('every IAPE string resolves in every locale', () {
    for (final code in ['fa', 'en', 'ru', 'zh', 'tk']) {
      final t = AppStrings.forLocale(code);
      final all = [
        t.autoEngineTitle, t.autoEngineSub, t.secAutoPolicy,
        t.policyBalanced, t.policyFastest, t.policyStable, t.policyBattery,
        t.policyBalancedDesc, t.policyFastestDesc, t.policyStableDesc,
        t.policyBatteryDesc, t.secAutoInfo, t.autoInfoLastPick,
        t.autoInfoSuccesses, t.autoInfoRate, t.autoInfoBestHere,
        t.autoInfoLastLearned, t.autoInfoKnown, t.autoInfoNone,
        t.autoInfoEmpty, t.autoClear, t.autoClearDone, t.autoPrivacyNote,
        t.autoAgoNow, t.autoAgoMin(3), t.autoAgoHour(2), t.autoAgoDay(1),
        t.autoOfTotal(1, 2),
        for (final r in IapeReason.values) t.autoReason(r.name, 'X'),
      ];
      for (final v in all) {
        expect(v.trim(), isNotEmpty, reason: code);
      }
      for (final r in IapeReason.values) {
        expect(t.autoReason(r.name, 'WG'), contains('WG'), reason: '$code ${r.name}');
      }
    }
  });

  testWidgets('connection page carries the Auto entry row', (tester) async {
    await _surface(tester);
    await tester.pumpWidget(_booth(ConnectionSettingsPage(store: _store())));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-auto-engine')), findsOneWidget);
    // The removed v4.40 SMART pills stay removed.
    expect(find.text('اسمارت'), findsNothing);
  });

  testWidgets('empty history: honest empty note, no numbers', (tester) async {
    await _surface(tester);
    final hub = IapeHub.memory();
    await tester.pumpWidget(
      _booth(AutoEngineSettingsPage(store: _store(), hub: hub)),
    );
    await tester.pumpAndSettle();
    final t = AppStrings.forLocale('fa');
    expect(find.text(t.autoInfoEmpty), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-auto-info-successes')), findsNothing);
    expect(hub.policy, AutoPolicy.balanced);
  });

  testWidgets('policy pick commits; learned rows show counted values; clear '
      'wipes them', (tester) async {
    await _surface(tester);
    final hub = IapeHub.memory();
    hub.engine.candidates = IapeCandidates.ladder(h2First: false, lanternOk: true);
    const ctx = NetworkContext.unknown;
    hub.lastContext = ctx;
    hub.engine
      ..recordAttempt(ctx, IapeCandidates.wireguard, ok: true, connectMs: 3000)
      ..recordAutoOutcome(IapeCandidates.wireguard, IapeReason.bestHere,
          firstTry: true);
    await tester.pumpWidget(
      _booth(AutoEngineSettingsPage(store: _store(), hub: hub)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-auto-info-successes')), findsOneWidget);
    expect(find.text('1 از 1'), findsWidgets);
    expect(find.text('100%'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('auto-policy-stable')));
    await tester.pumpAndSettle();
    expect(hub.policy, AutoPolicy.stable);

    await tester.ensureVisible(find.byKey(const ValueKey('action-auto-clear')));
    await tester.tap(find.byKey(const ValueKey('action-auto-clear')));
    await tester.pumpAndSettle();
    expect(hub.store.autoDecisions, 0);
    expect(hub.store.contexts, isEmpty);
    expect(find.text(AppStrings.forLocale('fa').autoInfoEmpty), findsOneWidget);
  });
}
