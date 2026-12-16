/// v1.2 — the Lantern settings page's hybrid sections (brief §3, §5; test
/// items 6, 7, 8, 12): the three modes with their real hop order and base,
/// the family base picker writing ONLY CoreSettings.lanternLegProtocol,
/// the honest «WARP over Lantern» remap of WireGuard / GOOL Classic, a tap
/// on a mode selecting that exact protocol, every locale × light/dark × a
/// small phone and the reference phone rendering without a layout error.
library;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/lantern_platform.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/lantern_page.dart';
import 'package:aethone/l10n/app_strings.dart';

Widget _booth(Widget child, String locale) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

Future<void> _surface(WidgetTester t, Size logical) async {
  t.view.physicalSize = logical * 3;
  t.view.devicePixelRatio = 3.0;
  addTearDown(t.view.reset);
}

ConnectionStore _store() => ConnectionStore(engine: EngineNotWiredAdapter());

AppStrings _strings(WidgetTester t) =>
    AppStrings.of(t.element(find.byType(LanternSettingsPage)));

void main() {
  setUp(() => LanternPlatform.debugHybridSupported = true);
  tearDown(() => LanternPlatform.debugHybridSupported = null);

  group('render matrix (all locales × light/dark × small/reference)', () {
    for (final locale in ['fa', 'en', 'ru', 'zh', 'tk']) {
      for (final light in [false, true]) {
        for (final size in const [Size(320, 568), Size(402, 874)]) {
          testWidgets(
              '$locale ${light ? 'light' : 'dark'} ${size.width.toInt()}w',
              (t) async {
            AethThemeSync.palette = light ? AethPal.light : AethPal.night;
            AethThemeSync.light = light;
            addTearDown(() {
              AethThemeSync.palette = AethPal.night;
              AethThemeSync.light = false;
            });
            await _surface(t, size);
            final store = _store();
            await t.pumpWidget(_booth(LanternSettingsPage(store: store), locale));
            await t.pumpAndSettle();
            final s = _strings(t);
            expect(find.text(s.secLanternModes), findsOneWidget);
            for (final id in LanternSettingsPage.modes) {
              final row = find.byKey(ValueKey('nav-lantern-mode-${id.name}'));
              await t.ensureVisible(row);
              await t.pumpAndSettle();
              expect(row, findsOneWidget);
            }
            final leg = find.text(s.secLanternLeg);
            await t.ensureVisible(leg);
            expect(leg, findsOneWidget);
            final scope = find.text(s.secLanternScope);
            await t.ensureVisible(scope);
            await t.pumpAndSettle();
            expect(scope, findsOneWidget);
            // tk: flutter_localizations ships no Turkmen, so the framework
            // logs its delegate warning (the app resolves tk itself); any
            // other exception — an overflow included — fails.
            final e = t.takeException();
            if (!(locale == 'tk' &&
                e is String &&
                e.contains('not supported by all of its localization'))) {
              expect(e, isNull);
            }
          });
        }
      }
    }
  });

  testWidgets('the base picker writes ONLY lanternLegProtocol (item 6, 7)',
      (t) async {
    await _surface(t, const Size(402, 874));
    final store = _store();
    final psiphonBefore = store.coreSettings.psiphonLegProtocol;
    final torBefore = store.coreSettings.torLegProtocol;
    expect(store.coreSettings.lanternLegProtocol, AetherLegProtocol.masque);
    await t.pumpWidget(_booth(LanternSettingsPage(store: store), 'en'));
    await t.pumpAndSettle();
    final s = _strings(t);
    final wg = find.text(s.aetherLegName(AetherLegProtocol.wireguard));
    await t.ensureVisible(wg.first);
    await t.pumpAndSettle();
    await t.tap(wg.first);
    await t.pumpAndSettle();
    expect(store.coreSettings.lanternLegProtocol, AetherLegProtocol.wireguard);
    expect(store.coreSettings.psiphonLegProtocol, psiphonBefore);
    expect(store.coreSettings.torLegProtocol, torBefore);
    // WireGuard needs UDP: the page says WARP over Lantern runs MASQUE.
    expect(find.text(s.lanternLegReverseMapped), findsOneWidget);
    expect(find.text(s.lanternLegReverseH2), findsNothing);

    final mim = find.text(s.aetherLegName(AetherLegProtocol.mim));
    await t.ensureVisible(mim.first);
    await t.tap(mim.first);
    await t.pumpAndSettle();
    expect(store.coreSettings.lanternLegProtocol, AetherLegProtocol.mim);
    expect(find.text(s.lanternLegReverseMapped), findsNothing);
  });

  testWidgets('the mode rows show the REAL base per direction', (t) async {
    await _surface(t, const Size(402, 874));
    final store = _store()
      ..updateCore((c) => c.lanternLegProtocol = AetherLegProtocol.goolClassic);
    await t.pumpWidget(_booth(LanternSettingsPage(store: store), 'en'));
    await t.pumpAndSettle();
    final s = _strings(t);
    String descOf(ProtocolId id) {
      final row = find.byKey(ValueKey('nav-lantern-mode-${id.name}'));
      final texts = t
          .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
          .map((w) => w.data ?? '')
          .join('\n');
      return texts;
    }

    final low = descOf(ProtocolId.lanternChain);
    final wol = descOf(ProtocolId.lanternReverse);
    expect(low, contains('WARP → Lantern'));
    expect(low, contains(s.aetherLegName(AetherLegProtocol.goolClassic)));
    expect(wol, contains('Lantern → WARP'));
    expect(wol, contains('${s.aetherLegName(AetherLegProtocol.masque)} · HTTP/2'));
    expect(wol, isNot(contains(s.aetherLegName(AetherLegProtocol.goolClassic))));
    // Standalone Lantern carries no Aether base line.
    expect(descOf(ProtocolId.lantern), isNot(contains(s.lanternModeBaseIs)));
  });

  testWidgets('a tap on a mode selects exactly that protocol (item 8, 12)',
      (t) async {
    await _surface(t, const Size(402, 874));
    final store = _store();
    await t.pumpWidget(_booth(LanternSettingsPage(store: store), 'fa'));
    await t.pumpAndSettle();
    final s = _strings(t);
    for (final id in [
      ProtocolId.lanternReverse,
      ProtocolId.lanternChain,
      ProtocolId.lantern,
    ]) {
      final row = find.byKey(ValueKey('nav-lantern-mode-${id.name}'));
      await t.ensureVisible(row);
      await t.tap(row);
      await t.pumpAndSettle();
      expect(store.selectedProtocol, id);
      // the selected row is marked «in use», only that one
      expect(
        find.descendant(of: row, matching: find.text(s.lanternModeInUse)),
        findsOneWidget,
      );
      expect(find.text(s.lanternModeInUse), findsOneWidget);
    }
  });

  testWidgets('no hybrid build (Windows/Linux): the honest platform note',
      (t) async {
    LanternPlatform.debugHybridSupported = false;
    await _surface(t, const Size(402, 874));
    await t.pumpWidget(_booth(LanternSettingsPage(store: _store()), 'en'));
    await t.pumpAndSettle();
    expect(find.text(_strings(t).lanternHybridPlatformNote), findsOneWidget);
  });

  test('effectiveBaseLabel / reverseRemaps follow the engine mapping', () {
    final en = AppStrings.forLocale('en');
    for (final leg in AetherLegProtocol.values) {
      final remap = leg == AetherLegProtocol.wireguard ||
          leg == AetherLegProtocol.goolClassic;
      expect(LanternSettingsPage.reverseRemaps(leg), remap, reason: '$leg');
      expect(
        LanternSettingsPage.effectiveBaseLabel(en, leg, ProtocolId.lanternChain),
        en.aetherLegName(leg),
        reason: 'Lantern over WARP runs the pick verbatim',
      );
    }
    expect(
      LanternSettingsPage.effectiveBaseLabel(
          en, AetherLegProtocol.wireguard, ProtocolId.lanternReverse),
      '${en.aetherLegName(AetherLegProtocol.masque)} · HTTP/2',
    );
    expect(
      LanternSettingsPage.effectiveBaseLabel(
          en, AetherLegProtocol.gool, ProtocolId.lanternReverse),
      en.aetherLegName(AetherLegProtocol.gool),
    );
  });
}
