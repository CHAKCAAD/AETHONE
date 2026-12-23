/// Shadow Mode — renders the settings page to PNG for visual review
/// (fa + en, dark + light). Runs only when SHADOW_SHOTS_DIR is set:
///   SHADOW_SHOTS_DIR=/tmp/shadow flutter test test/zz_shadow_shots_test.dart
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/shadow_mode_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shadow_ui_test.dart' show demoHub;

const _key = Key('shot');
final _dir = Platform.environment['SHADOW_SHOTS_DIR'];

Future<void> _fonts() async {
  for (final f in ['Light', 'Regular', 'Medium', 'DemiBold', 'Bold', 'ExtraBold']) {
    final data = await rootBundle.load('design/fonts/IRANYekanX-$f.ttf');
    await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
  }
}

Widget _booth(Widget child, String loc) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'IRANYekanX'),
      locale: Locale(loc),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (c, w) => RepaintBoundary(key: _key, child: w),
      home: child,
    );

Future<void> _save(WidgetTester t, String name) async {
  for (var i = 0; i < 15; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.runAsync(() async {
    final b = t.renderObject(find.byKey(_key)) as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: 1.0);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('shadow page shots', (t) async {
    if (_dir == null) return;
    Directory(_dir!).createSync(recursive: true);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    addTearDown(() {
      AethThemeSync.palette = AethPal.night;
      AethThemeSync.light = false;
    });
    await t.runAsync(_fonts);
    for (final loc in ['fa', 'en']) {
      for (final light in [false, true]) {
        AethThemeSync.palette = light ? AethPal.light : AethPal.night;
        AethThemeSync.light = light;
        t.view.physicalSize = const Size(402, 2400);
        final store = ConnectionStore(engine: EngineNotWiredAdapter());
        // docs §16: the «why Auto switched» line is in the shots.
        final hub = demoHub(decisions: const [
          {
            'attribution': 'route',
            'chosen': 'r1:lantern:alone:none',
            'notes': {
              'r1:lantern:alone:none': ['shadowGood'],
            },
            'evidence': true,
          },
        ]);
        await t.pumpWidget(_booth(
            ShadowModeSettingsPage(
                key: ValueKey('$loc$light'), store: store, hub: hub),
            loc));
        await _save(t, 'shadow_${light ? 'light' : 'dark'}_$loc');
        await hub.setEnabled(false);
      }
    }
  });
}
