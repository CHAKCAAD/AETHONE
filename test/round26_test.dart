/// Round 26 — the owner's picker designs, the «Button» protocol picker,
/// the Appearance page order, the retired options, the rewritten motion
/// personalities and the settings container transform.
library;

import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/core/app_assets.dart' show ProtocolId;
import 'package:aethone/core/app_theme.dart' show AethThemePick;
import 'package:aethone/core/container_transform.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/widgets/bottom_panel.dart';
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/preview_picker.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Engine extends EngineAdapter {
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

void _phone(WidgetTester t, {double h = 874}) {
  t.view.physicalSize = Size(402, h);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ProtocolPickerStyle.button — persistence', () {
    test('safe default unchanged; button round-trips; corrupt ⇒ tiles',
        () async {
      final a = ConnectionStore(engine: _Engine());
      expect(a.protocolPickerStyle, ProtocolPickerStyle.tiles);
      a.setProtocolPickerStyle(ProtocolPickerStyle.button);
      await SettingsPersistence().save(a);
      final b = ConnectionStore(engine: _Engine());
      await SettingsPersistence().restore(b);
      expect(b.protocolPickerStyle, ProtocolPickerStyle.button);
      expect(ProtocolPickerStyle.fromName('button'), ProtocolPickerStyle.button);
      for (final bad in [null, '', 'Button', 'buttons', 3, true]) {
        expect(ProtocolPickerStyle.fromName(bad), ProtocolPickerStyle.tiles,
            reason: '$bad');
      }
      expect(ProtocolPickerStyle.values.length, 3);
    });
  });

  group('protocol cycle order', () {
    test('covers every protocol once and wraps to the first', () {
      expect(protocolCycleOrder.toSet(), ProtocolId.values.toSet());
      expect(protocolCycleOrder.length, ProtocolId.values.length);
      for (var i = 0; i < protocolCycleOrder.length; i++) {
        expect(
          nextProtocolInCycle(protocolCycleOrder[i]),
          protocolCycleOrder[(i + 1) % protocolCycleOrder.length],
        );
      }
      expect(nextProtocolInCycle(ProtocolId.lantern), ProtocolId.auto);
    });

    test('cycleProtocol commits through selectProtocol (notifies once)', () {
      final store = ConnectionStore(engine: _Engine())
        ..selectProtocol(ProtocolId.masque);
      var notes = 0;
      store.addListener(() => notes++);
      expect(store.cycleProtocol(), ProtocolId.mim);
      expect(store.selectedProtocol, ProtocolId.mim);
      expect(notes, 1);
    });
  });

  group('home — Button mode', () {
    Future<ConnectionStore> mount(WidgetTester t, {bool motionOff = false}) async {
      _phone(t);
      final store = ConnectionStore(engine: _Engine())
        ..setProtocolPickerStyle(ProtocolPickerStyle.button)
        ..selectProtocol(ProtocolId.auto);
      if (motionOff) store.setAnimationsEnabled(false);
      await t.pumpWidget(_booth(HomeScreen(store: store)));
      await t.pumpAndSettle();
      return store;
    }

    testWidgets('each tap advances to the next protocol (wraps), no sheet',
        (t) async {
      final store = await mount(t);
      final card = find.byKey(const ValueKey('home-protocol-card'));
      expect(card, findsOneWidget);
      for (var i = 1; i <= protocolCycleOrder.length; i++) {
        await t.tap(card);
        await t.pump();
        expect(
          store.selectedProtocol,
          protocolCycleOrder[i % protocolCycleOrder.length],
        );
        await t.pumpAndSettle();
      }
      expect(store.selectedProtocol, ProtocolId.auto, reason: 'wrapped');
      expect(find.byKey(const ValueKey('proto-sheet-panel')), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('the swap animates with the flag pop + HyperText decode',
        (t) async {
      final store = await mount(t);
      await t.tap(find.byKey(const ValueKey('home-protocol-card')));
      await t.pump();
      await t.pump(Duration(
        milliseconds: (store.animationStyle.recipe.circleSelectMs * 0.4)
            .round(),
      ));
      final swap = find.byType(ProtocolSwapGlyph);
      expect(swap, findsOneWidget);
      final scales = t
          .widgetList<Transform>(
            find.descendant(of: swap, matching: find.byType(Transform)),
          )
          .map((w) => w.transform.getMaxScaleOnAxis())
          .toList();
      expect(scales.any((v) => v > 1.01), isTrue,
          reason: 'the arrival pop is live mid-swap: $scales');
      expect(find.byKey(const ValueKey('home-protocol-label')), findsOneWidget);
      await t.pumpAndSettle();
      final settled = t
          .widgetList<Transform>(
            find.descendant(of: swap, matching: find.byType(Transform)),
          )
          .map((w) => w.transform.getMaxScaleOnAxis());
      expect(settled.every((v) => (v - 1).abs() < 1e-6), isTrue);
    });

    testWidgets('animations off ⇒ the swap lands instantly', (t) async {
      final store = await mount(t, motionOff: true);
      await t.tap(find.byKey(const ValueKey('home-protocol-card')));
      await t.pump();
      expect(store.selectedProtocol, ProtocolId.wireguard);
      final swap = find.byType(ProtocolSwapGlyph);
      final scales = t
          .widgetList<Transform>(
            find.descendant(of: swap, matching: find.byType(Transform)),
          )
          .map((w) => w.transform.getMaxScaleOnAxis());
      expect(scales.every((v) => (v - 1).abs() < 1e-6), isTrue);
      // HyperText under OFF lands the new name instantly.
      final name = AppStrings.forLocale('fa').protocolName(
        store.smartDisplayProtocol,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-protocol-label')),
          matching: find.text(name),
        ),
        findsOneWidget,
      );
    });

    testWidgets('semantics: current protocol + "tap switches to next"',
        (t) async {
      final handle = t.ensureSemantics();
      final store = await mount(t);
      final strings = AppStrings.forLocale('fa');
      final name = strings.protocolName(store.smartDisplayProtocol);
      final node = t.getSemantics(
        find.byKey(const ValueKey('home-protocol-cycle-semantics')),
      );
      expect(
        node,
        isSemantics(
          label: strings.protocolCurrent(name),
          hint: strings.protocolCycleHint,
          isButton: true,
          isLiveRegion: true,
        ),
      );
      handle.dispose();
    });

    testWidgets('tiles style still opens the sheet', (t) async {
      _phone(t);
      final store = ConnectionStore(engine: _Engine());
      await t.pumpWidget(_booth(HomeScreen(store: store)));
      await t.pumpAndSettle();
      final before = store.selectedProtocol;
      await t.tap(find.byKey(const ValueKey('home-protocol-card')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('proto-sheet-panel')), findsOneWidget);
      expect(store.selectedProtocol, before);
    });
  });

  group('Appearance page', () {
    for (final locale in ['fa', 'en']) {
      testWidgets('exact section order + retired options gone ($locale)',
          (t) async {
        _phone(t, h: 2600);
        final store = ConnectionStore(engine: _Engine());
        await t.pumpWidget(
          _booth(AppearanceSettingsPage(store: store), locale: locale),
        );
        await t.pumpAndSettle();
        final s = AppStrings.forLocale(locale);
        final order = [
          s.secThemeMode,
          s.secAppLanguage,
          s.secHomeLook,
          s.secProtocolPicker,
          s.secAccent,
          s.secMotion,
        ];
        final ys = [
          for (final title in order) t.getTopLeft(find.text(title).first).dy,
        ];
        for (var i = 1; i < ys.length; i++) {
          expect(ys[i], greaterThan(ys[i - 1]), reason: order[i]);
        }
        expect(find.byKey(const ValueKey('toggle-show-patterns')), findsNothing);
        expect(find.byKey(const ValueKey('toggle-home-map-device')),
            findsNothing);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('three owner-design pickers; selection = the Animation '
        "section's pill treatment", (t) async {
      _phone(t, h: 2600);
      final store = ConnectionStore(engine: _Engine());
      await t.pumpWidget(_booth(AppearanceSettingsPage(store: store)));
      await t.pumpAndSettle();
      for (final id in ['theme-pick', 'home-look', 'protocol-picker-style']) {
        expect(find.byKey(ValueKey('preview-picker-$id')), findsOneWidget);
      }
      final motionPill = t.widget<DecoratedBox>(
        find.byKey(const ValueKey('segment-pill-motion')),
      );
      for (final id in ['theme-pick', 'home-look', 'protocol-picker-style']) {
        final pill = t.widget<DecoratedBox>(
          find.byKey(ValueKey('segment-pill-$id')),
        );
        final a = pill.decoration as BoxDecoration;
        final b = motionPill.decoration as BoxDecoration;
        expect(a.gradient, b.gradient, reason: id);
        expect(a.boxShadow, b.boxShadow, reason: id);
      }
      expect(find.byType(ProtocolStylePreview), findsNWidgets(3));
      expect(find.byType(ThemeModePreview), findsNWidgets(3));
      expect(find.byType(HomeLookStylePreview), findsNWidgets(2));
    });

    testWidgets('Button option selects (label tap and preview tap)', (t) async {
      _phone(t, h: 2600);
      final store = ConnectionStore(engine: _Engine());
      await t.pumpWidget(_booth(AppearanceSettingsPage(store: store)));
      await t.pumpAndSettle();
      final s = AppStrings.forLocale('fa');
      await t.tap(find.byKey(
        ValueKey('pill-protocol-picker-style-${s.protoStyleButton}'),
      ));
      await t.pumpAndSettle();
      expect(store.protocolPickerStyle, ProtocolPickerStyle.button);
      await t.tap(find.byKey(
        ValueKey('preview-protocol-picker-style-${s.protoStyleGallery}'),
      ));
      await t.pumpAndSettle();
      expect(store.protocolPickerStyle, ProtocolPickerStyle.gallery);
      await t.tap(find.byKey(
        ValueKey('pill-theme-pick-${s.themePickNight}'),
      ));
      await t.pumpAndSettle();
      expect(store.themePick, AethThemePick.night);
      expect(t.takeException(), isNull);
    });

    testWidgets('RTL: the first option sits at the visual right (fa), left '
        '(en)', (t) async {
      for (final (locale, rtl) in [('fa', true), ('en', false)]) {
        _phone(t, h: 2600);
        final store = ConnectionStore(engine: _Engine());
        await t.pumpWidget(
          _booth(AppearanceSettingsPage(store: store), locale: locale),
        );
        await t.pumpAndSettle();
        final s = AppStrings.forLocale(locale);
        final light = t.getCenter(
          find.byKey(ValueKey('preview-theme-pick-${s.themePickLight}')),
        );
        final auto = t.getCenter(
          find.byKey(ValueKey('preview-theme-pick-${s.themePickAuto}')),
        );
        expect(light.dx > auto.dx, rtl, reason: locale);
      }
    });
  });

  group('motion tokens — four distinct characters', () {
    final std = MotionStyle.standard.recipe;
    final smo = MotionStyle.smooth.recipe;
    final dyn = MotionStyle.dynamic.recipe;
    final min = MotionStyle.minimal.recipe;
    final off = MotionStyle.off.recipe;

    test('standard = Material 3 emphasized', () {
      expect(std.stateCurve, AethCurves.emphasized);
      expect(std.blockCurve, AethCurves.emphasizedDecelerate);
      expect(std.pageMoveCurve, AethCurves.emphasizedDecelerate);
      expect(std.pageScaleFrom, 1.0);
      expect(std.pageSlide.dy, greaterThan(0));
    });

    test('smooth = long decelerating fades/slides (no zoom, no overshoot)',
        () {
      expect(smo.pageMs, greaterThan(std.pageMs));
      expect(smo.containerMs, greaterThan(std.containerMs));
      expect(smo.blockRise, greaterThan(std.blockRise));
      expect(smo.blockScaleFrom, 1.0);
      expect(smo.pageSlide.dy, greaterThan(std.pageSlide.dy));
      expect(smo.blockCurve, AethCurves.longDecelerate);
      for (var t = 0.0; t <= 1.0; t += 0.01) {
        expect(smo.blockCurve.transform(t), lessThanOrEqualTo(1.0001));
      }
      expect(MotionStyle.smooth.durationMultiplier,
          greaterThan(MotionStyle.standard.durationMultiplier));
    });

    test('dynamic = springy overshoot with scale', () {
      expect(dyn.blockScaleFrom, lessThan(0.9));
      expect(dyn.pageScaleFrom, lessThan(0.95));
      var peak = 0.0;
      for (var t = 0.0; t <= 1.0; t += 0.005) {
        peak = peak < dyn.blockCurve.transform(t)
            ? dyn.blockCurve.transform(t)
            : peak;
      }
      expect(peak, greaterThan(1.08), reason: 'a visible overshoot');
      expect(dyn.blockCurve.transform(1.0), 1.0);
      expect(dyn.blockCurve, isA<SpringCurve>());
    });

    test('minimal = short fades only', () {
      expect(min.blockRise, 0);
      expect(min.blockScaleFrom, 1.0);
      expect(min.pageSlide, Offset.zero);
      expect(min.pageScaleFrom, 1.0);
      expect(min.containerMorph, isFalse);
      expect(min.pageMs, lessThan(std.pageMs ~/ 2));
    });

    test('the four personalities differ on every axis that matters', () {
      final sigs = {
        for (final r in [std, smo, dyn, min])
          (r.pageMs, r.blockRise, r.blockScaleFrom, r.controlMs, r.stateCurve),
      };
      expect(sigs.length, 4);
    });

    test('off = instant everywhere', () {
      expect(off.pageMs, 0);
      expect(off.pageReverseMs, 0);
      expect(off.containerMs, 0);
      expect(off.controlMs, 0);
      expect(off.containerMorph, isFalse);
      expect(aethPageRoute<void>(
        style: MotionStyle.off,
        builder: (_) => const SizedBox(),
      ).transitionDuration, Duration.zero);
    });

    test('routes read the tokens', () {
      for (final st in MotionStyle.values) {
        final r = aethPageRoute<void>(style: st, builder: (_) => const SizedBox());
        expect(r.transitionDuration.inMilliseconds, st.recipe.pageMs);
        final c = aethContainerRoute<void>(
          style: st,
          builder: (_) => const SizedBox(),
        );
        expect(c.transitionDuration.inMilliseconds, st.recipe.containerMs);
      }
    });
  });

  group('settings container transform', () {
    Future<ConnectionStore> settings(WidgetTester t, MotionStyle style) async {
      _phone(t, h: 1300);
      final store = ConnectionStore(engine: _Engine())..setMotionStyle(style);
      await t.pumpWidget(_booth(SettingsScreen(store: store)));
      await t.pumpAndSettle();
      return store;
    }

    testWidgets('a category grows out of its row (standard)', (t) async {
      await settings(t, MotionStyle.standard);
      final row = find.byKey(const ValueKey('settings-cat-look'));
      final rowRect = t.getRect(row);
      await t.tap(row);
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      final frame = find.byType(ContainerTransformFrame);
      expect(frame, findsOneWidget);
      // Early in the flight the card is still near the row's size.
      final clip = t.getRect(
        find.descendant(of: frame, matching: find.byType(ClipRRect)).first,
      );
      expect(clip.height, lessThan(874 * 0.9));
      expect(clip.height, greaterThanOrEqualTo(rowRect.height - 1));
      await t.pumpAndSettle();
      expect(find.byType(AppearanceSettingsPage), findsOneWidget);
      // At rest the frame is identity (full screen, the page intact).
      expect(
        t.getRect(
          find.descendant(of: frame, matching: find.byType(ClipRRect)).first,
        ),
        const Rect.fromLTWH(0, 0, 402, 1300),
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('animations off ⇒ an instant cut', (t) async {
      final store = await settings(t, MotionStyle.standard);
      store.setAnimationsEnabled(false);
      await t.pump();
      await t.tap(find.byKey(const ValueKey('settings-cat-look')));
      await t.pump();
      await t.pump();
      expect(find.byType(AppearanceSettingsPage), findsOneWidget);
      expect(find.byType(ContainerTransformFrame), findsNothing);
    });

    testWidgets('minimal ⇒ a cross-fade only (no morph)', (t) async {
      await settings(t, MotionStyle.minimal);
      await t.tap(find.byKey(const ValueKey('settings-cat-look')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      expect(find.byType(ContainerTransformFrame), findsNothing);
      await t.pumpAndSettle();
      expect(find.byType(AppearanceSettingsPage), findsOneWidget);
    });

    for (final st in [MotionStyle.smooth, MotionStyle.dynamic]) {
      testWidgets('${st.name}: the transform lands cleanly', (t) async {
        await settings(t, st);
        await t.tap(find.byKey(const ValueKey('settings-cat-general')));
        await t.pumpAndSettle();
        t.state<NavigatorState>(find.byType(Navigator)).pop();
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('settings-cat-general')),
            findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  });
}
