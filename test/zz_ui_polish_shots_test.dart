/// UI polish 12-11 — local visual capture (zz_ prefix, like the other shot
/// harnesses): the splash (native frame + live stage; one splash for both modes,
/// captured on a day and a night phone) and the
/// settings main page + one sub-page (Appearance), light + night. (The
/// onboarding is back to its pre-polish design — round 2 — so it is no
/// longer captured here; zz_onboarding_shots_test.dart covers it.)
/// Writes PNGs under build/ui_polish_shots (git-ignored build dir).
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/shared/splash_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _key = Key('polish-shot');
const _dir = 'build/ui_polish_shots';

Future<void> _fonts() async {
  for (final f in [
    'Light', 'Regular', 'Medium', 'DemiBold', 'Bold', 'ExtraBold',
  ]) {
    final path = 'design/fonts/IRANYekanX-$f.ttf';
    if (!File(path).existsSync()) continue;
    final data = await rootBundle.load(path);
    await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
  }
}

Widget _booth(Widget child) => MaterialApp(
  locale: const Locale('fa'),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  debugShowCheckedModeBanner: false,
  home: RepaintBoundary(key: _key, child: child),
);

Future<void> _save(WidgetTester t, String name) async {
  await t.runAsync(() async {
    final b = t.renderObject(find.byKey(_key).first) as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: 1.0);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_dir).create(recursive: true);
    await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void _size(WidgetTester t, double h) {
  t.view.physicalSize = Size(402, h);
  t.view.devicePixelRatio = 1.0;
  t.view.padding = const FakeViewPadding(top: 24);
  addTearDown(t.view.reset);
}

void main() {
  final saved = AethThemeSync.palette;
  final savedLight = AethThemeSync.light;
  tearDown(() {
    AethThemeSync.palette = saved;
    AethThemeSync.light = savedLight;
  });

  for (final night in [false, true]) {
    testWidgets('splash ${night ? 'night' : 'day'}', (t) async {
      _size(t, 874);
      if (night) {
        t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      }
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      // As main() does: the app icon is decoded before the first frame.
      await t.runAsync(SplashTile.preload);
      await t.pumpWidget(_booth(SplashGate(store: store, child: const Scaffold())));
      await t.runAsync(_fonts);
      await t.pump();
      await _save(t, 'splash_${night ? 'night' : 'day'}_frame0');
      await t.pump(const Duration(milliseconds: 650));
      await _save(t, 'splash_${night ? 'night' : 'day'}_live');
      await t.pumpAndSettle();
    });
  }

  for (final light in [true, false]) {
    testWidgets('settings ${light ? 'light' : 'night'}', (t) async {
      _size(t, 1000);
      AethThemeSync.palette = light ? AethPal.light : AethPal.night;
      AethThemeSync.light = light;
      final store = ConnectionStore(engine: EngineNotWiredAdapter())
        ..animationStyle = MotionStyle.off
        ..setThemeMode(light ? AethThemeMode.light : AethThemeMode.night);
      await t.pumpWidget(_booth(SettingsScreen(store: store)));
      await t.runAsync(_fonts);
      await t.pumpAndSettle();
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump();
      await _save(t, 'settings_${light ? 'light' : 'night'}');
    });
  }

  for (final light in [true, false]) {
    testWidgets('settings sub-page ${light ? 'light' : 'night'}', (t) async {
      _size(t, 1000);
      AethThemeSync.palette = light ? AethPal.light : AethPal.night;
      AethThemeSync.light = light;
      final store = ConnectionStore(engine: EngineNotWiredAdapter())
        ..animationStyle = MotionStyle.off
        ..setThemeMode(light ? AethThemeMode.light : AethThemeMode.night);
      await t.pumpWidget(_booth(AppearanceSettingsPage(store: store)));
      await t.runAsync(_fonts);
      await t.pumpAndSettle();
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump();
      await _save(t, 'settings_sub_${light ? 'light' : 'night'}');
    });
  }
}
