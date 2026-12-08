// Owner round 29 review renders. NOT golden assertions (font rasterization differs per host):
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
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/palette_scope.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/map/ip_location_provider.dart';
import 'package:aethone/features/home/map/world_map_data.dart';
import 'package:aethone/features/settings/psiphon_page.dart';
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
  builder: (context, c) =>
      RepaintBoundary(key: _key, child: AethPaletteRebuildScope(child: c!)),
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


void main() {
  final locale = Platform.environment['SHOT_LOCALE'] ?? 'fa';

  /// Holds a drag ~0.45 page into a swipe on the wheel inside [wheel] and
  /// saves the frame while the finger is still down.
  Future<void> midSwipe(WidgetTester t, Finder wheel, String name) async {
    final pv = find.descendant(of: wheel, matching: find.byType(PageView));
    final g = await t.startGesture(t.getCenter(pv.first));
    await g.moveBy(const Offset(-20, 0));
    await t.pump();
    await g.moveBy(const Offset(-32, 0));
    await t.pump();
    await _save(t, name);
    await g.up();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  testWidgets('r29 home location wheel mid-swipe', (t) async {
    _size(t, 874);
    final store =
        await _home(t, light: true, connected: false, locale: locale);
    store.selectProtocol(ProtocolId.psiphonOnly);
    await _save(t, '_warmup');
    await midSwipe(t, find.byKey(const ValueKey('location-band')),
        'r29_location_wheel_mid_swipe');
  });

  testWidgets('r29 psiphon page wheel mid-swipe', (t) async {
    _size(t, 1500);
    _palette(light: true);
    final store = ConnectionStore(engine: _Engine())
      ..setThemePick(AethThemePick.light);
    await t.pumpWidget(_booth(PsiphonSettingsPage(store: store), locale));
    await t.runAsync(_fonts);
    await _save(t, '_warmup');
    await midSwipe(t, find.byKey(const ValueKey('location-band')),
        'r29_psiphon_wheel_mid_swipe');
  });

  testWidgets('r29 look 2 connected (colour-only highlight)', (t) async {
    _size(t, 874);
    await _home(t, light: true, connected: true, look: HomeLook.two, locale: locale);
    await _save(t, '_warmup');
    await _home(t, light: true, connected: true, look: HomeLook.two, locale: locale);
    await _save(t, 'r29_look2_connected_light');
    expect(t.takeException(), isNull);
  });
}
