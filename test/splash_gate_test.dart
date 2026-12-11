/// UI polish 12-11 — the ONE-STAGE SPLASH suite: frame one is the native
/// launch frame (flat brand field + the 120 dp app tile, dead centre),
/// both sides follow the SYSTEM brightness; the master kill-switch
/// mounts no overlay at all; and while the beat plays the child beneath
/// stays mounted and TAPPABLE (the overlay is IgnorePointer — art never
/// holds the first screen hostage).
library;

import 'dart:async';
import 'dart:io';

import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/design_tokens.dart';
import 'package:aethone/features/shared/splash_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

class _IdleEngine implements EngineAdapter {
  final StreamController<EngineEvent> _controller =
      StreamController<EngineEvent>.broadcast();
  @override
  Stream<EngineEvent> get events => _controller.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

void main() {
  // The shell owns the palette slot in the real app (AethoneApp applies the
  // restored mode before the first frame); these tests drive it directly
  // the same way, and put it back for the suites that follow.
  final savedPalette = AethThemeSync.palette;
  final savedLight = AethThemeSync.light;
  tearDown(() {
    AethThemeSync.palette = savedPalette;
    AethThemeSync.light = savedLight;
  });

  testWidgets('frame one IS the native launch frame: the flat day field '
      'and the app tile at the fixed native dp, dead centre; then the one '
      'stage comes alive and yields', (tester) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    AethThemeSync.palette = AethPal.light;
    AethThemeSync.light = true;

    final store = ConnectionStore(engine: _IdleEngine());
    await tester.pumpWidget(
      MaterialApp(
        home: SplashGate(
          store: store,
          child: const Scaffold(
            body: Center(child: Text('first-screen')),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('splash-surface')), findsOneWidget);
    final scene = tester.widget<SplashScene>(find.byType(SplashScene));
    // Frame 0: nothing but the native picture (flat field + tile).
    expect(scene.night, isFalse);
    expect(scene.field, 0);
    expect(scene.wordmark, 0);
    expect(scene.shadow, 0);
    final field = tester.widget<ColoredBox>(
      find.descendant(
        of: find.byType(SplashScene),
        matching: find.byType(ColoredBox),
      ).first,
    );
    expect(field.color, AethColors.splashBg(night: false));
    expect(field.color, const Color(0xFF185ED4));
    expect(find.byType(SvgPicture), findsNothing);
    final tile = find.byKey(const ValueKey('splash-glyph'));
    expect(tile, findsOneWidget);
    expect(tester.getSize(tile), const Size(120, 120));
    expect(tester.getCenter(tile), const Offset(201, 437));

    // Inside the hold the composition has bloomed in.
    await tester.pump(const Duration(milliseconds: 600));
    final live = tester.widget<SplashScene>(find.byType(SplashScene));
    expect(live.field, 1);
    expect(live.wordmark, 1);
    expect(find.text('AETHONE'), findsOneWidget);
    expect(tester.getCenter(tile), const Offset(201, 437));

    // The beat runs out and the overlay unmounts, never to return.
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('splash-surface')), findsNothing);
    expect(find.text('first-screen'), findsOneWidget);
  });

  testWidgets('the splash follows the SYSTEM brightness (= the native '
      'night qualifier), never the app theme pick', (tester) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    // A LIGHT app pick on a night phone — the old two-stage case.
    AethThemeSync.palette = AethPal.light;
    AethThemeSync.light = true;

    final store = ConnectionStore(engine: _IdleEngine());
    store.setThemePick(AethThemePick.light);
    await tester.pumpWidget(
      MaterialApp(
        home: SplashGate(
          store: store,
          child: const Scaffold(body: SizedBox.shrink()),
        ),
      ),
    );

    final scene = tester.widget<SplashScene>(find.byType(SplashScene));
    expect(scene.night, isTrue);
    final field = tester.widget<ColoredBox>(
      find.descendant(
        of: find.byType(SplashScene),
        matching: find.byType(ColoredBox),
      ).first,
    );
    expect(field.color, const Color(0xFF0B193B));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('splash-surface')), findsNothing);
  });

  testWidgets('the kill-switch (animations off): no splash layer at all',
      (tester) async {
    final store = ConnectionStore(engine: _IdleEngine());
    store.setAnimationsEnabled(false);
    await tester.pumpWidget(
      MaterialApp(
        home: SplashGate(
          store: store,
          child: const Scaffold(
            body: Center(child: Text('first-screen')),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('splash-surface')), findsNothing);
    expect(find.text('first-screen'), findsOneWidget);
  });

  testWidgets('while the beat plays the child beneath stays tappable '
      '(the overlay never swallows a touch)', (tester) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    AethThemeSync.palette = AethPal.light;
    AethThemeSync.light = true;

    var taps = 0;
    final store = ConnectionStore(engine: _IdleEngine());
    await tester.pumpWidget(
      MaterialApp(
        home: SplashGate(
          store: store,
          child: Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('first-screen-button'),
                onPressed: () => taps++,
                child: const Text('first-screen'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('splash-surface')), findsOneWidget);

    // The splash is UP — the tap must reach the button underneath.
    await tester.tap(find.byKey(const ValueKey('first-screen-button')));
    await tester.pump();
    expect(taps, 1);

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('splash-surface')), findsNothing);
  });

  test('the tokens match the native splash resources', () {
    // scripts/brand/build_splash_tile.py renders the tile at this dp.
    expect(AethGeometry.splashTileSize, 120);
    expect(AethGeometry.splashTileRadius, 35);
    // android/app/src/main/res/values{,-night}/colors.xml splash_bg.
    expect(AethColors.splashBg(night: false), const Color(0xFF185ED4));
    expect(AethColors.splashBg(night: true), const Color(0xFF0B193B));
    for (final (path, hex) in [
      ('android/app/src/main/res/values/colors.xml', '#185ED4'),
      ('android/app/src/main/res/values-night/colors.xml', '#0B193B'),
    ]) {
      expect(
        File(path).readAsStringSync(),
        contains('<color name="splash_bg">$hex</color>'),
      );
    }
  });
}
