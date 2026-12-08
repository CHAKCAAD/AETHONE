// Owner round 27 review renders. NOT golden assertions (font rasterization differs per host):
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
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/connection_page.dart';
import 'package:aethone/features/settings/general_page.dart';
import 'package:aethone/features/settings/psiphon_page.dart';
import 'package:aethone/features/settings/routing_page.dart';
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

  Future<void> page(
    WidgetTester t,
    String name,
    Widget Function(ConnectionStore) b, {
    double h = 1500,
    bool light = true,
    void Function(ConnectionStore)? setup,
  }) async {
    _size(t, h);
    _palette(light: light);
    final store = ConnectionStore(engine: _Engine())
      ..setThemePick(light ? AethThemePick.light : AethThemePick.night);
    setup?.call(store);
    await t.pumpWidget(_booth(b(store), locale));
    await t.runAsync(_fonts);
    await _save(t, name);
    expect(t.takeException(), isNull);
  }

  testWidgets('r27 appearance light', (t) async {
    await page(t, 'r27_appearance_light',
        (s) => AppearanceSettingsPage(store: s), h: 2300);
  });
  testWidgets('r27 appearance night', (t) async {
    await page(t, 'r27_appearance_night',
        (s) => AppearanceSettingsPage(store: s), h: 2300, light: false);
  });

  testWidgets('r27 home look 1 header with the brand lockup', (t) async {
    _size(t, 874);
    await _home(t, light: true, connected: false, locale: locale);
    expect(find.byKey(const ValueKey('aeth-brand-lockup')), findsOneWidget);
    await _save(t, 'r27_home_look1_header_light');
    expect(t.takeException(), isNull);
  });

  Future<void> sheet(WidgetTester t, ProtocolPickerStyle style, String name,
      {ProtocolId? selected}) async {
    _size(t, 874);
    final store = await _home(t, light: true, connected: false, locale: locale);
    store.setProtocolPickerStyle(style);
    if (selected != null) store.selectProtocol(selected);
    await t.pump();
    await t.tap(find.byKey(const ValueKey('home-protocol-card')));
    await t.pump();
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await _save(t, name);
    expect(t.takeException(), isNull);
  }

  testWidgets('r27 protocol sheet gallery', (t) async {
    await sheet(t, ProtocolPickerStyle.gallery, 'r27_protocol_gallery_light');
  });
  testWidgets('r27 protocol sheet compact selected', (t) async {
    await sheet(t, ProtocolPickerStyle.tiles, 'r27_protocol_compact_selected_light',
        selected: ProtocolId.torChain);
  });

  testWidgets('r27 routing page', (t) async {
    await page(t, 'r27_routing_light', (s) => RoutingSettingsPage(store: s),
        h: 1700, setup: (s) => s.selectProtocol(ProtocolId.lantern));
  });

  testWidgets('r27 psiphon page location wheel', (t) async {
    await page(t, 'r27_psiphon_light', (s) => PsiphonSettingsPage(store: s),
        h: 1500);
  });

  testWidgets('r27 look 2 connected with the flag map', (t) async {
    _size(t, 874);
    await _home(t, light: true, connected: true, look: HomeLook.two, locale: locale);
    await _save(t, '_warmup');
    for (final light in [true, false]) {
      await _home(t, light: light, connected: true, look: HomeLook.two, locale: locale);
      await _save(t, 'r27_look2_connected_flag_${light ? 'light' : 'night'}');
      expect(t.takeException(), isNull);
    }
  });

  // ON (Connection → kill switch, default on) and OFF (General →
  // autostart) side by side in one review set.
  testWidgets('r27 settings switches on/off', (t) async {
    for (final light in [true, false]) {
      final m = light ? 'light' : 'night';
      await page(t, 'r27_settings_switch_on_$m',
          (s) => ConnectionSettingsPage(store: s), h: 1100, light: light);
      await page(t, 'r27_settings_switch_off_$m',
          (s) => GeneralSettingsPage(store: s), h: 1500, light: light);
    }
  });
}
