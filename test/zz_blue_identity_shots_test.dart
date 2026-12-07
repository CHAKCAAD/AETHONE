// Visual QA renders for the blue-identity / dynamic-accent / Home Look 2
// redesign. NOT a golden assertion (font rasterization differs across
// hosts) — each test renders the real widgets to PNG for human review.
// Output: $SHOT_DIR (default /tmp/aethone_shots).
//
// Run: SHOT_DIR=/some/dir flutter test test/zz_blue_identity_shots_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/general_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore_for_file: avoid_print

class _Engine extends EngineAdapter {
  final StreamController<EngineEvent> c =
      StreamController<EngineEvent>.broadcast();
  @override
  Stream<EngineEvent> get events => c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

const _key = Key('shot');
final String _dir = Platform.environment['SHOT_DIR'] ?? '/tmp/aethone_shots';

Future<void> _fonts() async {
  for (final f in [
    'Light',
    'Regular',
    'Medium',
    'DemiBold',
    'Bold',
    'ExtraBold',
  ]) {
    final data = await rootBundle.load('design/fonts/IRANYekanX-$f.ttf');
    await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
  }
  // Material icons (the test binding ships no icon font): load the SDK's
  // own MaterialIcons from the Flutter checkout when it is reachable.
  final root = Platform.environment['FLUTTER_ROOT'];
  final f = File(
    '${root ?? ''}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (root != null && f.existsSync()) {
    final bytes = await f.readAsBytes();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}

void _palette({required bool light, AccentTones tones = AccentTones.blue}) {
  AethThemeSync.accent = tones;
  AethThemeSync.palette = AethPal.build(light: light, tones: tones);
  AethThemeSync.light = light;
}

Widget _booth(Widget child, String locale) => MaterialApp(
  locale: Locale(locale),
  supportedLocales: AethoneApp.supportedLocales,
  theme: ThemeData(
    useMaterial3: true,
    fontFamily: 'IRANYekanX',
    colorScheme: ColorScheme.fromSeed(
      seedColor: AethThemeSync.palette.accent,
      brightness: AethThemeSync.light ? Brightness.light : Brightness.dark,
    ),
  ),
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: RepaintBoundary(key: _key, child: child),
);

Future<void> _save(WidgetTester t, String name, {Finder? of}) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 500)),
  );
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.runAsync(() async {
    final b =
        t.renderObject(of ?? find.byKey(_key).first) as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: 1.5);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_dir).create(recursive: true);
    await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
  print('SAVED $_dir/$name.png');
}

void _size(WidgetTester t, double h) {
  t.view.physicalSize = Size(402, h);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  addTearDown(() => _palette(light: false));
}

void main() {
  final locale = Platform.environment['SHOT_LOCALE'] ?? 'en';

  testWidgets('06 appearance settings — accent picker (light + night)', (
    t,
  ) async {
    _size(t, 1900);
    for (final light in [true, false]) {
      _palette(light: light);
      final store = ConnectionStore(engine: _Engine())
        ..setThemePick(light ? AethThemePick.light : AethThemePick.night);
      await t.pumpWidget(_booth(AppearanceSettingsPage(store: store), locale));
      await t.runAsync(_fonts);
      await _save(
        t,
        '06_appearance_accent_${light ? 'light' : 'night'}_$locale',
      );
    }
  });

  testWidgets('06b appearance settings — violet accent, fa RTL', (t) async {
    _size(t, 1900);
    final violet = AccentTones.forPreset(AccentPreset.violet);
    _palette(light: false, tones: violet);
    final store = ConnectionStore(engine: _Engine())
      ..setThemePick(AethThemePick.night)
      ..setAccent(const AethAccent.preset(AccentPreset.violet));
    await t.pumpWidget(_booth(AppearanceSettingsPage(store: store), 'fa'));
    await t.runAsync(_fonts);
    await _save(t, '06b_appearance_violet_night_fa');
  });

  testWidgets('07 improved settings controls (general page)', (t) async {
    _size(t, 1500);
    for (final light in [true, false]) {
      _palette(light: light);
      final engine = _Engine();
      final store = ConnectionStore(engine: engine);
      unawaited(store.connect());
      engine.c.add(const EngineStateChanged(VpnState.connecting));
      await t.pump();
      await t.pumpWidget(_booth(GeneralSettingsPage(store: store), locale));
      await t.runAsync(_fonts);
      await _save(
        t,
        '07_settings_controls_${light ? 'light' : 'night'}_$locale',
      );
    }
  });
}
