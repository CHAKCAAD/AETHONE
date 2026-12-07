// Visual QA renders for the whole blue-identity branch (spec §11 shots
// 01–10). NOT golden assertions (font rasterization differs per host):
// each test renders the REAL widgets with the app's bundled IRANYekanX
// font to PNG for human review. Output: $SHOT_DIR (default
// /tmp/aethone_shots). Location is a FAKE provider — no GPS, no network.
//
// Run: SHOT_DIR=/some/dir flutter test test/zz_final_shots_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/map/location_provider.dart';
import 'package:aethone/features/home/map/world_map_data.dart';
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

class _Loc implements LocationProvider {
  _Loc(this.access, [this.fix]);
  final LocationAccess access;
  final DeviceFix? fix;
  @override
  Future<LocationAccess> check() async => access;
  @override
  Future<LocationAccess> request() async => access;
  @override
  Future<DeviceFix?> currentApproximate() async => fix;
}

const _key = Key('shot');
final String _dir = Platform.environment['SHOT_DIR'] ?? '/tmp/aethone_shots';
final WorldMapData _map = WorldMapData.parse(
  ByteData.sublistView(File('design/map/world_50m.bin').readAsBytesSync()),
);

Future<void> _fonts() async {
  for (final f in ['Light', 'Regular', 'Medium', 'DemiBold', 'Bold', 'ExtraBold']) {
    final data = await rootBundle.load('design/fonts/IRANYekanX-$f.ttf');
    await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
  }
  final root = Platform.environment['FLUTTER_ROOT'];
  final f = File(
    '${root ?? ''}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (root != null && f.existsSync()) {
    final bytes = await f.readAsBytes();
    await (FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.sublistView(bytes))))
        .load();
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

Future<void> _save(WidgetTester t, String name) async {
  for (var i = 0; i < 14; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 1500)),
  );
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  if (name.startsWith('_')) return;
  await t.runAsync(() async {
    final b = t.renderObject(find.byKey(_key).first) as RenderRepaintBoundary;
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

/// A home in the requested state. Connected sessions report a REAL-shaped
/// exit: country `de` + the Cloudflare FRA data centre.
Future<ConnectionStore> _home(
  WidgetTester t, {
  required bool light,
  required bool connected,
  HomeLook look = HomeLook.one,
  AccentTones tones = AccentTones.blue,
  AccentPreset? preset,
  LocationProvider? loc,
  String locale = 'en',
}) async {
  _palette(light: light, tones: tones);
  var now = DateTime(2026, 12, 7, 12);
  final engine = _Engine();
  final store = ConnectionStore(engine: engine, clock: () => now)
    ..setThemePick(light ? AethThemePick.light : AethThemePick.night)
    ..setHomeLook(look);
  if (preset != null) store.setAccent(AethAccent.preset(preset));
  await t.pumpWidget(
    _booth(
      HomeScreen(
        store: store,
        mapData: _map,
        locationProvider:
            loc ?? _Loc(LocationAccess.granted, DeviceFix(35.70, 51.40)),
      ),
      locale,
    ),
  );
  await t.runAsync(_fonts);
  if (connected) {
    unawaited(store.connect());
    engine.c.add(const EngineStateChanged(VpnState.connecting));
    await t.pump();
    engine.c.add(const EngineStatsUpdated(pingMs: 48, exitCountryCode: 'de'));
    engine.c.add(
      EngineExitLocationResolved(ExitLocation.fromCloudflareColo('FRA')!),
    );
    await t.pump();
    engine.c.add(const EngineStateChanged(VpnState.connected));
    await t.pump();
    now = now.add(const Duration(minutes: 5, seconds: 42));
    engine.c.add(
      const EngineStatsUpdated(
        pingMs: 48,
        downBytes: 18400000,
        upBytes: 2300000,
        exitCountryCode: 'de',
      ),
    );
  }
  await t.pump();
  return store;
}

void main() {
  final locale = Platform.environment['SHOT_LOCALE'] ?? 'en';

  testWidgets('01 light blue disconnected', (t) async {
    _size(t, 874);
    await _home(t, light: true, connected: false);
    await _save(t, '01_light_blue_disconnected');
  });
  testWidgets('02 light blue connected', (t) async {
    _size(t, 874);
    // Warm-up pass: decodes the flag wheel's images once so the kept
    // render shows them (first-decode timing artefact of the harness).
    await _home(t, light: true, connected: true);
    await _save(t, '_warmup');
    await _home(t, light: true, connected: true);
    await _save(t, '02_light_blue_connected');
  });
  testWidgets('03 night blue disconnected', (t) async {
    _size(t, 874);
    await _home(t, light: false, connected: false);
    await _save(t, '03_night_blue_disconnected');
  });
  testWidgets('04 night blue connected', (t) async {
    _size(t, 874);
    await _home(t, light: false, connected: true);
    await _save(t, '04_night_blue_connected');
  });
  testWidgets('05 night alternative accent (violet, look 2 connected)', (
    t,
  ) async {
    _size(t, 874);
    await _home(
      t,
      light: false,
      connected: true,
      look: HomeLook.two,
      tones: AccentTones.forPreset(AccentPreset.violet),
      preset: AccentPreset.violet,
    );
    await _save(t, '05_night_violet_look2_connected');
  });
  testWidgets('06 appearance settings with colour picker', (t) async {
    _size(t, 1900);
    for (final light in [true, false]) {
      _palette(light: light);
      final store = ConnectionStore(engine: _Engine())
        ..setThemePick(light ? AethThemePick.light : AethThemePick.night);
      await t.pumpWidget(_booth(AppearanceSettingsPage(store: store), locale));
      await t.runAsync(_fonts);
      await _save(t, '06_appearance_accent_${light ? 'light' : 'night'}');
    }
  });
  testWidgets('07 improved settings controls', (t) async {
    _size(t, 1500);
    for (final light in [true, false]) {
      _palette(light: light);
      final store = ConnectionStore(engine: _Engine());
      await t.pumpWidget(_booth(GeneralSettingsPage(store: store), locale));
      await t.runAsync(_fonts);
      await _save(t, '07_settings_controls_${light ? 'light' : 'night'}');
    }
  });
  testWidgets('08 look 2 connected timer (light + night)', (t) async {
    _size(t, 874);
    for (final light in [true, false]) {
      await _home(t, light: light, connected: true, look: HomeLook.two);
      await _save(t, '08_look2_connected_timer_${light ? 'light' : 'night'}');
    }
  });
  testWidgets('09 look 2 disconnected — device location (fake)', (t) async {
    _size(t, 874);
    for (final light in [true, false]) {
      await _home(t, light: light, connected: false, look: HomeLook.two);
      await _save(t, '09_look2_device_location_${light ? 'light' : 'night'}');
    }
  });
  testWidgets('10 look 2 location unavailable', (t) async {
    _size(t, 874);
    await _home(
      t,
      light: true,
      connected: false,
      look: HomeLook.two,
      loc: _Loc(LocationAccess.denied),
    );
    await _save(t, '10_look2_location_permission_needed_light');
    await _home(
      t,
      light: false,
      connected: false,
      look: HomeLook.two,
      loc: _Loc(LocationAccess.servicesDisabled),
    );
    await _save(t, '10_look2_location_services_off_night');
  });
}
