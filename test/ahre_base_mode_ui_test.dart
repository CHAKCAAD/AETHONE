// Connection-model redesign — the combined-mode BASE selector (Auto /
// Manual) on the Tor, Psiphon and Lantern settings pages: hidden without
// the orchestrator (no cosmetic option), writes only its own family's
// LegMode, keeps the manual leg, all five locales render.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/ahre/ahre_coordinator.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/lantern_platform.dart';
import 'package:aethone/features/settings/lantern_page.dart';
import 'package:aethone/features/settings/psiphon_page.dart';
import 'package:aethone/features/settings/tor_page.dart';
import 'package:aethone/l10n/app_strings.dart';

Widget _booth(Widget child, String locale) => MaterialApp(
  locale: Locale(locale),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    // The app's Turkmen seam (lib/app.dart): tk borrows the English
    // framework strings, so the Pro section's text fields build in tk too.
    _TkMaterial(),
  ],
  home: child,
);

class _TkMaterial extends LocalizationsDelegate<MaterialLocalizations> {
  const _TkMaterial();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'tk';
  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      GlobalMaterialLocalizations.delegate.load(const Locale('en'));
  @override
  bool shouldReload(_TkMaterial old) => false;
}

Future<void> _surface(WidgetTester t) async {
  t.view.physicalSize = const Size(402 * 3, 874 * 3);
  t.view.devicePixelRatio = 3.0;
  addTearDown(t.view.reset);
}

ConnectionStore _store() => ConnectionStore(engine: EngineNotWiredAdapter());

void main() {
  setUp(() => LanternPlatform.debugHybridSupported = true);
  tearDown(() {
    LanternPlatform.debugHybridSupported = null;
    AhreFlags.orchestrator = false;
  });

  testWidgets('flag off: no Auto on the Tor page (no backend, no option)', (
    t,
  ) async {
    await _surface(t);
    final store = _store();
    await t.pumpWidget(_booth(TorSettingsPage(store: store), 'en'));
    await t.pumpAndSettle();
    final s = AppStrings.forLocale('en');
    expect(find.text(s.ahreBaseAuto), findsNothing);
    expect(find.text(s.aetherLegName(AetherLegProtocol.gool)), findsWidgets);
  });

  for (final locale in ['fa', 'en', 'ru', 'zh', 'tk']) {
    testWidgets('flag on ($locale): Tor base Auto ⇄ Manual, only torLegMode '
        'changes, the manual leg is kept', (t) async {
      AhreFlags.orchestrator = true;
      await _surface(t);
      final store = _store()
        ..updateCore((c) => c.torLegProtocol = AetherLegProtocol.gool);
      await t.pumpWidget(_booth(TorSettingsPage(store: store), locale));
      await t.pumpAndSettle();
      final s = AppStrings.forLocale(locale);
      // Default (fresh install): Auto, the manual leg pills hidden.
      expect(store.coreSettings.torLegMode, LegMode.auto);
      expect(find.text(s.ahreBaseAutoDesc), findsOneWidget);
      expect(find.text(s.aetherLegName(AetherLegProtocol.mim)), findsNothing);
      final manual = find.byKey(
        ValueKey('pill-tor-base-mode-${s.ahreBaseManual}'),
      );
      await t.ensureVisible(manual);
      await t.pumpAndSettle();
      await t.tap(manual);
      await t.pumpAndSettle();
      expect(store.coreSettings.torLegMode, LegMode.manual);
      expect(store.coreSettings.legModeExplicit, contains('tor'));
      expect(store.coreSettings.psiphonLegMode, LegMode.auto);
      expect(store.coreSettings.lanternLegMode, LegMode.auto);
      expect(store.coreSettings.torLegProtocol, AetherLegProtocol.gool);
      final auto = find.byKey(ValueKey('pill-tor-base-mode-${s.ahreBaseAuto}'));
      await t.ensureVisible(auto);
      await t.tap(auto);
      await t.pumpAndSettle();
      expect(store.coreSettings.torLegMode, LegMode.auto);
      expect(store.coreSettings.torLegProtocol, AetherLegProtocol.gool,
          reason: 'the manual leg is kept for switching back');
      final e = t.takeException();
      if (!(locale == 'tk' &&
          e is String &&
          e.contains('not supported by all of its localization'))) {
        expect(e, isNull);
      }
    });
  }

  testWidgets('flag on: Psiphon and Lantern pages write their own LegMode', (
    t,
  ) async {
    AhreFlags.orchestrator = true;
    await _surface(t);
    final s = AppStrings.forLocale('en');
    var store = _store();
    await t.pumpWidget(_booth(PsiphonSettingsPage(store: store), 'en'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text(s.ahreBaseManual));
    await t.tap(find.text(s.ahreBaseManual));
    await t.pumpAndSettle();
    expect(store.coreSettings.psiphonLegMode, LegMode.manual);
    expect(store.coreSettings.torLegMode, LegMode.auto);

    store = _store();
    await t.pumpWidget(_booth(LanternSettingsPage(store: store), 'en'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text(s.ahreBaseManual));
    await t.tap(find.text(s.ahreBaseManual));
    await t.pumpAndSettle();
    expect(store.coreSettings.lanternLegMode, LegMode.manual);
    expect(store.coreSettings.psiphonLegMode, LegMode.auto);
  });
}
