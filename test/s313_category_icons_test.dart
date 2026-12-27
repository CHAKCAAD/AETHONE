/// S3.13 item 2 — Settings → Categories: every row's icon disc is the user's accent
/// (light + dark, every preset + a pale custom HEX) and the glyph is
/// WHITE; a too-light accent darkens the DISC, never the glyph.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/settings/subpage_frame.dart';

class _Engine implements EngineAdapter {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast();
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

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

Future<void> _surface(WidgetTester tester, {double h = 874}) async {
  tester.view.physicalSize = Size(402 * 3, h * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

void main() {
  tearDown(() {
    AethThemeSync.palette = AethPal.night;
    AethThemeSync.accent = AccentTones.blue;
  });

  group('item 2 — category icons: white glyph on an accent disc', () {
    test('discUnderWhite keeps white readable (≥ 3:1) for every accent', () {
      const white = Color(0xFFFFFFFF);
      final accents = <AethAccent>[
        for (final p in AccentPreset.values) AethAccent.preset(p),
        // pale / very light custom seeds
        const AethAccent.custom(Color(0xFFFFFF00)),
        const AethAccent.custom(Color(0xFFF5F5F5)),
        const AethAccent.custom(Color(0xFF7FFFD4)),
        const AethAccent.custom(Color(0xFFFFD1DC)),
      ];
      for (final a in accents) {
        for (final light in [false, true]) {
          final pal = AethPal.build(light: light, tones: a.tones);
          final disc = AccentTones.discUnderWhite(pal.accent, pal.accentDeep);
          expect(
            AccentTones.contrastRatio(white, disc),
            greaterThanOrEqualTo(3.0),
            reason: '$a light=$light',
          );
          // A preset that already reads keeps its exact accent.
          if (AccentTones.contrastRatio(white, pal.accent) >= 3.0) {
            expect(disc, pal.accent.withValues(alpha: 1), reason: '$a');
          }
        }
      }
      // Every preset reads as-is: the disc IS the accent.
      for (final p in AccentPreset.values) {
        final t = AccentTones.forPreset(p);
        expect(AccentTones.discUnderWhite(t.primary, t.deep), t.primary,
            reason: '$p');
      }
    });

    for (final light in [false, true]) {
      for (final accent in [
        AethAccent.brandDefault,
        const AethAccent.preset(AccentPreset.orange),
        const AethAccent.custom(Color(0xFFFFFF00)),
      ]) {
        testWidgets('Settings categories — ${light ? 'light' : 'dark'} $accent',
            (tester) async {
          await _surface(tester, h: 1600);
          final store = ConnectionStore(engine: _Engine())..setAccent(accent);
          AethThemeSync.palette =
              AethPal.build(light: light, tones: accent.tones);
          await tester.pumpWidget(_booth(SettingsScreen(store: store)));
          await tester.pumpAndSettle();

          final expected = AccentTones.discUnderWhite(
            AethThemeSync.palette.accent,
            AethThemeSync.palette.accentDeep,
          );
          var rows = 0;
          for (final id in [
            'settings-cat-connection',
            'settings-cat-routing',
            'settings-cat-look',
            'settings-cat-general',
            'settings-cat-updates',
          ]) {
            final disc = find.byKey(ValueKey('$id-disc'), skipOffstage: false);
            expect(disc, findsOneWidget, reason: id);
            final box = tester.widget<SettingsIconBox>(disc);
            expect(box.color, expected, reason: id);
            expect(box.glyphColor, Colors.white, reason: id);
            // and the painted container/svg really use them
            final deco = tester
                .widget<Container>(find.descendant(
                    of: disc, matching: find.byType(Container)).first)
                .decoration! as BoxDecoration;
            expect(deco.color, expected);
            final svg = tester.widget<SvgPicture>(find.descendant(
                of: disc, matching: find.byType(SvgPicture)));
            expect(svg.colorFilter,
                const ColorFilter.mode(Colors.white, BlendMode.srcIn));
            rows++;
          }
          expect(rows, 5);
          expect(
            AccentTones.contrastRatio(Colors.white, expected),
            greaterThanOrEqualTo(3.0),
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
