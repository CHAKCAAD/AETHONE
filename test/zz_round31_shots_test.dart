// Owner round 31 review renders (the Windows window sizes). NOT golden assertions (font rasterization differs per host):
// each test renders the REAL widgets with the app's bundled IRANYekanX
// font to PNG for human review. Output: $SHOT_DIR (default
// /tmp/aethone_shots). Location is a FAKE provider — no GPS, no network.
//
// Run: SHOT_DIR=/some/dir flutter test test/zz_round25_shots_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/palette_scope.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/map/ip_location_provider.dart';
import 'package:aethone/features/home/map/world_map_data.dart';
import 'package:aethone/connection/speed_test.dart';
import 'package:aethone/core/desktop_frame.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/speedtest/speed_test_page.dart';
import 'package:flutter/foundation.dart';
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

class _Loc extends IpLocationProvider {
  _Loc([this.fix]);
  final IpGeoFix? fix;
  @override
  Future<IpGeoFix?> lookup() async => fix;
}

const _key = Key('shot');
final String _dir = Platform.environment['SHOT_DIR'] ?? '/tmp/aethone_shots';
final WorldMapData _map = WorldMapData.parse(
  ByteData.sublistView(File('assets/map/world_50m.bin').readAsBytesSync()),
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
  AethThemeSync.changes.notify();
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
  // The boundary wraps the WHOLE navigator so modal sheets (protocol
  // picker) are captured too.
  builder: (context, c) => RepaintBoundary(
    key: _key,
    child: DesktopFrame(
      enabled: true,
      child: AethPaletteRebuildScope(child: c!),
    ),
  ),
  home: child,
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

void _size(WidgetTester t, double h, [double w = 402]) {
  t.view.physicalSize = Size(w, h);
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
  IpLocationProvider? loc,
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
            loc ?? _Loc(IpGeoFix(35.70, 51.40)),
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



class _Speed extends SpeedTestEngine {
  @override
  Future<void> run({int? proxyPort}) async {}
  void emit(SpeedTestSnapshot s) => onUpdate?.call(s);
}

void main() {
  final locale = Platform.environment['SHOT_LOCALE'] ?? 'fa';

  testWidgets('r31 windows default window — home connected (dark)', (t) async {
    _size(t, 781, 359);
    await _home(t, light: false, connected: true, locale: locale);
    await _save(t, 'r31_win_default_home_dark');
  });

  testWidgets('r31 windows default window — speed test done (light)', (t) async {
    _size(t, 781, 359);
    _palette(light: true);
    final engine = _Engine();
    final store = ConnectionStore(engine: engine)
      ..setThemePick(AethThemePick.light);
    final speed = _Speed();
    await t.pumpWidget(_booth(
      SpeedTestPage(store: store, style: MotionStyle.standard, engine: speed),
      locale,
    ));
    await t.runAsync(_fonts);
    await t.tap(find.byKey(const ValueKey('speed-start')));
    await t.pump();
    speed.emit(const SpeedTestSnapshot(
      phase: null,
      pingMs: 61,
      jitterMs: 9,
      downBytes: 145 * 1024 * 1024,
      upBytes: 45 * 1024 * 1024,
      downMbps: 23.4,
      upMbps: 5.6,
    ));
    await _save(t, 'r31_win_default_speed_done_light');
    expect(t.takeException(), isNull);
  });

  testWidgets('r31 windows default window — settings (en, LTR, traffic '
      'entry on Windows)', (t) async {
    _size(t, 781, 359);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      _palette(light: false);
      final store = ConnectionStore(engine: _Engine());
      await t.pumpWidget(_booth(SettingsScreen(store: store), 'en'));
      await t.runAsync(_fonts);
      await _save(t, 'r31_win_default_settings_en');
      // Windows parity phase 2: the analytics entry is back on Windows.
      expect(find.byKey(const ValueKey('settings-cat-traffic')), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('r31 maximised 1280x680 — letterboxed home (light)', (t) async {
    _size(t, 680, 1280);
    await _home(t, light: true, connected: false, locale: locale);
    await _save(t, 'r31_win_maximised_letterbox_home_light');
  });

  testWidgets('r31 the speed test at the owner 420x781 box (letterboxed)',
      (t) async {
    _size(t, 781, 420);
    _palette(light: false);
    final store = ConnectionStore(engine: _Engine())
      ..setThemePick(AethThemePick.night);
    await t.pumpWidget(_booth(
      SpeedTestPage(store: store, style: MotionStyle.standard, engine: _Speed()),
      locale,
    ));
    await t.runAsync(_fonts);
    await _save(t, 'r31_win_420x781_speed_idle_dark');
    expect(t.takeException(), isNull);
  });
}
