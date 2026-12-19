// AHRE M4 — Auto scope settings: strings in all five locales, RTL,
// persistence round-trip, the section hidden while the flag is off.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/ahre/ahre_coordinator.dart';
import 'package:aethone/connection/ahre/route_policy.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/features/settings/auto_engine_page.dart';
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
  tearDown(() => AhreFlags.orchestrator = false);

  test('every AHRE string resolves, non-empty, distinct per locale', () {
    for (final code in ['fa', 'en', 'ru', 'zh', 'tk']) {
      final t = AppStrings.forLocale(code);
      final all = [
        t.ahreSecScope,
        t.ahreScopeFixed,
        t.ahreScopeShape,
        t.ahreScopeCompatible,
        t.ahreScopeExtended,
        t.ahreScopeFixedDesc,
        t.ahreScopeShapeDesc,
        t.ahreScopeCompatibleDesc,
        t.ahreScopeExtendedDesc,
        t.ahreTransportSwitch,
        t.ahreTransportSwitchDesc,
        t.ahrePrivacyGuard,
        t.ahreBaseMode,
        t.ahreBaseAuto,
        t.ahreBaseManual,
        t.ahreBaseAutoDesc,
        t.ahreScopeAutoTileNote,
        t.coreLogCapture,
        t.coreLogCaptureDesc,
        t.coreLogCaptureOff,
        t.connPendingNext,
        t.connReconnectNow,
        t.capLanternUnavailable,
        t.capLanternHybridUnavailable,
        t.upstreamGapLantern,
        t.upstreamGapRelay,
        t.upstreamGapTorSocks,
        t.handshakeViaNotInMode,
      ];
      expect(all.length, ahreStringKeys.length);
      for (final v in all) {
        expect(v.trim(), isNotEmpty, reason: code);
      }
      expect(all.toSet().length, all.length, reason: '$code duplicates');
    }
    // Locales are really translated (not English copies).
    final en = AppStrings.forLocale('en').ahreScopeShapeDesc;
    for (final code in ['fa', 'ru', 'zh', 'tk']) {
      expect(AppStrings.forLocale(code).ahreScopeShapeDesc, isNot(en));
    }
  });

  testWidgets('flag off: the scope section is not shown', (tester) async {
    await _surface(tester);
    await tester.pumpWidget(
      _booth(AutoEngineSettingsPage(store: _store(), hub: IapeHub.memory())),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ahre-scope-fixed')), findsNothing);
    expect(
      find.byKey(const ValueKey('toggle-ahre-transport-switch')),
      findsNothing,
    );
  });

  for (final code in ['fa', 'en', 'ru', 'zh', 'tk']) {
    testWidgets('flag on ($code): pick scope + transport switch, RTL for fa', (
      tester,
    ) async {
      AhreFlags.orchestrator = true;
      await _surface(tester);
      final store = _store();
      await tester.pumpWidget(
        _booth(
          AutoEngineSettingsPage(store: store, hub: IapeHub.memory()),
          locale: code,
        ),
      );
      await tester.pumpAndSettle();
      final t = AppStrings.forLocale(code);
      final seg = find.byKey(const ValueKey('ahre-scope-fixed'));
      expect(seg, findsOneWidget);
      expect(
        Directionality.of(tester.element(seg)),
        code == 'fa' ? TextDirection.rtl : TextDirection.ltr,
      );
      expect(find.text(t.ahreScopeFixedDesc), findsOneWidget);
      expect(store.ahreAutoScope, AutoScope.fixed);

      await tester.ensureVisible(
        find.byKey(const ValueKey('ahre-scope-extended')),
      );
      await tester.tap(find.byKey(const ValueKey('ahre-scope-extended')));
      await tester.pumpAndSettle();
      expect(store.ahreAutoScope, AutoScope.extended);
      expect(find.text(t.ahreScopeExtendedDesc), findsOneWidget);

      final tg = find.byKey(const ValueKey('toggle-ahre-transport-switch'));
      await tester.ensureVisible(tg);
      expect(store.ahreAllowTransportSwitch, isTrue, reason: 'default on');
      await tester.tap(tg);
      await tester.pumpAndSettle();
      expect(store.ahreAllowTransportSwitch, isFalse);
      expect(store.ahreTransportSwitchExplicit, isTrue);
      // The bare test booth has no Material delegate for tk (the app ships
      // its own fallback); that warning is the only exception tolerated.
      final e = tester.takeException();
      expect(
        e == null || '$e'.contains('is not supported by all of its'),
        isTrue,
        reason: '$e',
      );
    });
  }

  test('persistence: round-trip, defaults, corrupt value → Fixed', () async {
    SharedPreferences.setMockInitialValues({});
    final a = _store()..ahreAutoScope = AutoScope.compatible;
    a.setAhreAllowTransportSwitch(false); // the user's explicit choice
    await SettingsPersistence().save(a);
    final b = _store();
    await SettingsPersistence().restore(b);
    expect(b.ahreAutoScope, AutoScope.compatible);
    expect(b.ahreAllowTransportSwitch, isFalse, reason: 'explicit, kept');
    expect(b.ahreTransportSwitchExplicit, isTrue);

    SharedPreferences.setMockInitialValues({});
    final c = _store();
    await SettingsPersistence().restore(c);
    expect(c.ahreAutoScope, AutoScope.fixed);
    expect(c.ahreAllowTransportSwitch, isTrue, reason: 'default on');

    // An install whose earlier saves wrote the old implicit `false` (no
    // explicit marker) migrates to the new default.
    SharedPreferences.setMockInitialValues({
      SettingsKeys.ahreTransportSwitch: false,
    });
    final m = _store();
    await SettingsPersistence().restore(m);
    expect(m.ahreAllowTransportSwitch, isTrue);
    expect(m.ahreTransportSwitchExplicit, isFalse);

    SharedPreferences.setMockInitialValues({
      SettingsKeys.ahreScope: 'everything',
    });
    final d = _store();
    await SettingsPersistence().restore(d);
    expect(d.ahreAutoScope, AutoScope.fixed);
  });

  test('ConnectionStore is the adapter\'s AhreSettingsSource', () {
    final s = _store();
    expect(s, isA<AhreSettingsSource>());
  });
}
