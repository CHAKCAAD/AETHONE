/// Settings experience redesign: the accent picker, the reusable selection
/// controls (pills, segmented, choice cards, switch), RTL/LTR, all five
/// languages without overflow, motion-setting respect.
library;

import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/settings/accent_picker.dart';
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/general_page.dart';
import 'package:aethone/features/settings/preview_picker.dart';
import 'package:aethone/features/settings/settings_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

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

Widget _booth(Widget child, {String locale = 'fa', MotionStyle? motion}) =>
    MaterialApp(
      locale: locale == 'zh' ? const Locale('zh', 'CN') : Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // tk has no Material table; the app maps it to en's — mirror that.
      localeResolutionCallback: (l, s) =>
          l?.languageCode == 'tk' ? const Locale('en') : null,
      home: motion == null ? child : MotionScope(style: motion, child: child),
    );

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(402 * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

ConnectionStore _store() => ConnectionStore(engine: _Engine());

void main() {
  setUp(() {
    AethThemeSync.palette = AethPal.night;
    AethThemeSync.accent = AccentTones.blue;
  });

  group('accent picker', () {
    testWidgets('shows 8 presets + custom; Blue selected by default; tapping '
        'a swatch applies it; reset returns to Blue', (tester) async {
      await _phone(tester);
      final store = _store();
      await tester.pumpWidget(
        _booth(
          Scaffold(
            body: AnimatedBuilder(
              animation: store,
              builder: (_, _) =>
                  SingleChildScrollView(child: AccentPicker(store: store)),
            ),
          ),
          locale: 'en',
        ),
      );
      await tester.pumpAndSettle();
      for (final p in AccentPreset.values) {
        expect(find.byKey(ValueKey('accent-swatch-${p.name}')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('accent-custom')), findsOneWidget);
      // selected name + HEX
      expect(find.text('Blue'), findsWidgets);
      expect(find.text('#2563EB'), findsOneWidget);
      // the selected swatch is announced as selected (not color-only)
      final blueSem = tester.getSemantics(
        find.byKey(const ValueKey('accent-swatch-blue')),
      );
      expect(blueSem.flagsCollection.isSelected, Tristate.isTrue);
      final roseSem = tester.getSemantics(
        find.byKey(const ValueKey('accent-swatch-rose')),
      );
      expect(roseSem.flagsCollection.isSelected, isNot(Tristate.isTrue));

      await tester.tap(find.byKey(const ValueKey('accent-swatch-rose')));
      await tester.pumpAndSettle();
      expect(store.accent, const AethAccent.preset(AccentPreset.rose));
      expect(find.text('#E11D48'), findsOneWidget);

      // Round 27 — the reset-to-default button is gone (owner); picking
      // Blue again is the way back.
      expect(find.byKey(const ValueKey('accent-reset')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('accent-swatch-blue')));
      await tester.pumpAndSettle();
      expect(store.accent, AethAccent.brandDefault);
    });

    testWidgets('custom sheet: invalid HEX disables Apply, valid HEX applies', (
      tester,
    ) async {
      await _phone(tester);
      final store = _store();
      await tester.pumpWidget(
        _booth(
          Scaffold(
            body: AnimatedBuilder(
              animation: store,
              builder: (_, _) => AccentPicker(store: store),
            ),
          ),
          locale: 'en',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('accent-custom')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('accent-hex-field'));
      expect(field, findsOneWidget);

      await tester.enterText(field, '#12');
      await tester.pump();
      expect(find.text('Enter a 6-digit HEX color'), findsOneWidget);
      final apply = tester.widget<FilledButton>(
        find.byKey(const ValueKey('accent-apply')),
      );
      expect(apply.onPressed, isNull);

      await tester.enterText(field, '#0EA5A4');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('accent-apply')));
      await tester.pumpAndSettle();
      expect(store.accent.isCustom, isTrue);
      // the HSL round-trip may move the last bit; the hue family holds.
      final seed = store.accent.customSeed!;
      expect(
        HSLColor.fromColor(seed).hue,
        closeTo(HSLColor.fromColor(const Color(0xFF0EA5A4)).hue, 1.5),
      );
    });
  });

  group('reusable controls', () {
    testWidgets('pills: a short exclusive set IS the segmented track '
        '(round 27)', (tester) async {
      await _phone(tester);
      var picked = 'a';
      await tester.pumpWidget(
        _booth(
          Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SettingPills<String>(
                keyId: 't',
                options: const [('a', 'Alpha'), ('b', 'Beta')],
                selected: picked,
                onSelect: (v) => setState(() => picked = v),
              ),
            ),
          ),
          locale: 'en',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SettingSegmented<String>), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pill-t-Beta')));
      await tester.pumpAndSettle();
      expect(picked, 'b');
    });

    testWidgets('pills: selected has check + selected semantics; tap selects', (
      tester,
    ) async {
      await _phone(tester);
      var picked = 'a';
      await tester.pumpWidget(
        _booth(
          Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SettingPills<String>(
                keyId: 't',
                // Five options — the wrap (a long set keeps its chips).
                options: const [
                  ('a', 'Alpha'),
                  ('b', 'Beta'),
                  ('c', 'Gamma'),
                  ('d', 'Delta'),
                  ('e', 'Epsilon'),
                ],
                selected: picked,
                onSelect: (v) => setState(() => picked = v),
              ),
            ),
          ),
          locale: 'en',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('pill-t-Alpha')))
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('pill-t-Beta')))
            .flagsCollection
            .isSelected,
        isNot(Tristate.isTrue),
      );
      await tester.tap(find.byKey(const ValueKey('pill-t-Beta')));
      await tester.pumpAndSettle();
      expect(picked, 'b');
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('pill-t-Beta')))
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
    });

    testWidgets('segmented: the thumb slides to the pick, RTL mirrors it', (
      tester,
    ) async {
      await _phone(tester);
      for (final locale in ['en', 'fa']) {
        var picked = 0;
        await tester.pumpWidget(
          _booth(
            Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => SettingSegmented<int>(
                  keyId: 'seg',
                  options: const [(0, 'One'), (1, 'Two'), (2, 'Three')],
                  selected: picked,
                  onSelect: (v) => setState(() => picked = v),
                ),
              ),
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        final thumb = find.byType(AnimatedPositioned);
        final x0 = tester.getTopLeft(thumb).dx;
        await tester.tap(find.byKey(const ValueKey('pill-seg-Three')));
        await tester.pumpAndSettle();
        expect(picked, 2);
        final x2 = tester.getTopLeft(thumb).dx;
        if (locale == 'en') {
          expect(x2, greaterThan(x0)); // LTR: moves right
        } else {
          expect(x2, lessThan(x0)); // RTL: moves left
        }
      }
    });

    testWidgets('choice cards: selected badge + semantics', (tester) async {
      await _phone(tester);
      var v = 1;
      await tester.pumpWidget(
        _booth(
          Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SettingChoiceCards<int>(
                keyId: 'cc',
                options: const [
                  ChoiceOption(value: 1, label: 'One', description: 'first'),
                  ChoiceOption(value: 2, label: 'Two', description: 'second'),
                ],
                selected: v,
                onSelect: (n) => setState(() => v = n),
              ),
            ),
          ),
          locale: 'en',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('pill-cc-One')))
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('pill-cc-Two')));
      await tester.pumpAndSettle();
      expect(v, 2);
    });

    testWidgets('controls respect the motion kill-switch (zero durations)', (
      tester,
    ) async {
      await _phone(tester);
      await tester.pumpWidget(
        _booth(
          Scaffold(
            body: SettingPills<int>(
              options: const [(0, 'A'), (1, 'B'), (2, 'C'), (3, 'D'), (4, 'E')],
              selected: 0,
              onSelect: (_) {},
            ),
          ),
          motion: MotionStyle.off,
          locale: 'en',
        ),
      );
      final ac = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer).first,
      );
      expect(ac.duration, Duration.zero);

      await tester.pumpWidget(
        _booth(
          Scaffold(
            body: SettingPills<int>(
              options: const [(0, 'A'), (1, 'B'), (2, 'C'), (3, 'D'), (4, 'E')],
              selected: 0,
              onSelect: (_) {},
            ),
          ),
          motion: MotionStyle.smooth,
          locale: 'en',
        ),
      );
      final ac2 = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer).first,
      );
      expect(ac2.duration, greaterThan(Duration.zero));
    });
  });

  group('appearance page', () {
    for (final locale in ['fa', 'en', 'ru', 'zh', 'tk']) {
      testWidgets('renders without overflow in $locale (light + night)', (
        tester,
      ) async {
        await _phone(tester);
        for (final light in [false, true]) {
          AethThemeSync.palette = light ? AethPal.light : AethPal.night;
          AethThemeSync.light = light;
          final store = _store();
          await tester.pumpWidget(
            _booth(AppearanceSettingsPage(store: store), locale: locale),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(AccentPicker), findsOneWidget);
          // Round 26 — the owner-design preview pickers.
          expect(find.byType(SettingPreviewPicker<HomeLook>), findsOneWidget);
          expect(
            find.byType(SettingPreviewPicker<AethThemePick>),
            findsOneWidget,
          );
          expect(
            find.byType(SettingPreviewPicker<ProtocolPickerStyle>),
            findsOneWidget,
          );
        }
        AethThemeSync.palette = AethPal.night;
        AethThemeSync.light = false;
      });
    }

    testWidgets('the general page still works with the redesigned controls', (
      tester,
    ) async {
      await _phone(tester);
      final store = _store();
      await tester.pumpWidget(_booth(GeneralSettingsPage(store: store)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('theme cards drive the pick', (tester) async {
      await _phone(tester);
      final store = _store();
      await tester.pumpWidget(
        _booth(
          AnimatedBuilder(
            animation: store,
            builder: (_, _) => AppearanceSettingsPage(store: store),
          ),
          locale: 'en',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pill-theme-pick-Night')));
      await tester.pumpAndSettle();
      expect(store.themePick, AethThemePick.night);
      await tester.tap(find.byKey(const ValueKey('pill-theme-pick-Auto')));
      await tester.pumpAndSettle();
      expect(store.themePick, AethThemePick.auto);
    });
  });
}
