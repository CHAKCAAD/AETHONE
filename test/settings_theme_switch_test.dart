/// Owner round 25, item 8 — «وقتی روی صفحه تنظیمات هستی، تغییر حالت
/// تاریک/روشن درست عمل نمی‌کند». Drives the REAL shell, opens the settings
/// screen and a sub-page, flips the theme (animated, motion OFF and AUTO)
/// and asserts every surface on the open route lands on the new palette.
library;

import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/general_page.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/settings/subpage_frame.dart';
import 'package:aethone/core/motion.dart';
import 'package:flutter/material.dart';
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

Future<ConnectionStore> _shell(WidgetTester t, {bool motion = true}) async {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final store = ConnectionStore(engine: _Engine())
    ..completeOnboarding()
    ..setThemePick(AethThemePick.light)
    ..setAnimationsEnabled(motion);
  await t.pumpWidget(AethoneApp(store: store));
  await t.pumpAndSettle();
  return store;
}

Future<void> _push(WidgetTester t, ConnectionStore store, Widget page) async {
  final nav = t.state<NavigatorState>(find.byType(Navigator).first);
  unawaited(
    nav.push(
      aethPageRoute<void>(
        style: store.effectiveMotionStyle(t.element(find.byType(Navigator).first)),
        builder: (_) => page,
      ),
    ),
  );
  await t.pumpAndSettle();
}

Color _topScaffoldBg(WidgetTester t) =>
    t.widgetList<Scaffold>(find.byType(Scaffold)).last.backgroundColor!;

Color? _cardColor(WidgetTester t) {
  final card = find.byType(SubSectionCard);
  if (card.evaluate().isEmpty) return null;
  final box = t.widget<Container>(
    find.descendant(of: card.last, matching: find.byType(Container)).first,
  );
  return (box.decoration! as BoxDecoration).color;
}

Future<void> _ride(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 40));
  }
  await t.pumpAndSettle();
}

void main() {
  for (final motion in [true, false]) {
    final tag = motion ? 'animated' : 'motion off';
    testWidgets('settings screen follows light → night → light ($tag)', (
      t,
    ) async {
      final store = await _shell(t, motion: motion);
      await _push(t, store, SettingsScreen(store: store));
      expect(_topScaffoldBg(t), AethPal.light.bgScreen);

      store.setThemePick(AethThemePick.night);
      await _ride(t);
      expect(AethThemeSync.palette.bgScreen, AethPal.night.bgScreen);
      expect(_topScaffoldBg(t), AethPal.night.bgScreen,
          reason: 'the open settings route must repaint with the night palette');

      store.setThemePick(AethThemePick.light);
      await _ride(t);
      expect(_topScaffoldBg(t), AethPal.light.bgScreen);
    });

    testWidgets('a settings SUB-PAGE (cards included) follows the switch '
        '($tag)', (t) async {
      final store = await _shell(t, motion: motion);
      await _push(t, store, SettingsScreen(store: store));
      await _push(t, store, AppearanceSettingsPage(store: store));
      expect(_cardColor(t), AethPal.light.cardDark);

      store.setThemePick(AethThemePick.night);
      await _ride(t);
      expect(_topScaffoldBg(t), AethPal.night.bgScreen);
      expect(_cardColor(t), AethPal.night.cardDark,
          reason: 'const / cached card surfaces must update too');

      // The route UNDER it (settings main) is also right when we go back.
      t.state<NavigatorState>(find.byType(Navigator).first).pop();
      await t.pumpAndSettle();
      expect(_topScaffoldBg(t), AethPal.night.bgScreen);
    });
  }

  testWidgets('AUTO: a schedule boundary while a sub-page is open repaints '
      'it', (t) async {
    final store = await _shell(t);
    await _push(t, store, GeneralSettingsPage(store: store));
    store.setThemePick(AethThemePick.auto);
    await _ride(t);
    // Force the night half of the schedule.
    store.applyAutoThemeSchedule(DateTime(2026, 12, 7, 23));
    await _ride(t);
    expect(store.themeMode, AethThemeMode.night);
    expect(_topScaffoldBg(t), AethPal.night.bgScreen);
    store.applyAutoThemeSchedule(DateTime(2026, 12, 7, 11));
    await _ride(t);
    expect(store.themeMode, AethThemeMode.light);
    expect(_topScaffoldBg(t), AethPal.light.bgScreen);
  });
}
