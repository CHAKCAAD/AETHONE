// Owner round 25 review renders (overwrites /workspace/work/aethone_shots). NOT golden assertions (font rasterization differs per host):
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
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/general_page.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/connection/app_catalog.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/features/settings/connection_page.dart';
import 'package:aethone/features/settings/core_page.dart';
import 'package:aethone/features/settings/language_page.dart';
import 'package:aethone/features/settings/routing_page.dart';
import 'package:aethone/features/settings/security_page.dart';
import 'package:aethone/features/settings/tor_page.dart';
import 'package:aethone/features/settings/psiphon_page.dart';
import 'package:aethone/features/settings/lantern_page.dart';
import 'package:aethone/features/shared/splash_gate.dart';
import 'package:aethone/l10n/app_strings.dart';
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
  final locale = Platform.environment['SHOT_LOCALE'] ?? 'en';

  testWidgets('r25 look 2 connected (light + night)', (t) async {
    _size(t, 874);
    await _home(t, light: true, connected: true, look: HomeLook.two);
    await _save(t, '_warmup');
    for (final light in [true, false]) {
      await _home(t, light: light, connected: true, look: HomeLook.two);
      await _save(t, 'r25_look2_connected_${light ? 'light' : 'night'}');
    }
  });
  testWidgets('r25 look 2 disconnected — IP location (fake)', (t) async {
    _size(t, 874);
    for (final light in [true, false]) {
      await _home(t, light: light, connected: false, look: HomeLook.two);
      await _save(t, 'r25_look2_disconnected_ip_${light ? 'light' : 'night'}');
    }
  });

  Future<void> page(WidgetTester t, String name, Widget Function(ConnectionStore) b,
      {double h = 1500, List<bool> modes = const [true, false]}) async {
    _size(t, h);
    for (final light in modes) {
      _palette(light: light);
      final store = ConnectionStore(engine: _Engine())
        ..setThemePick(light ? AethThemePick.light : AethThemePick.night);
      await t.pumpWidget(_booth(b(store), locale));
      await t.runAsync(_fonts);
      await _save(t, '${name}_${light ? 'light' : 'night'}');
    }
  }

  testWidgets('r25 settings main', (t) async {
    await page(t, 'r25_settings_main', (s) => SettingsScreen(store: s), h: 1300);
  });
  testWidgets('r25 settings subpage with switches (general)', (t) async {
    await page(t, 'r25_settings_general', (s) => GeneralSettingsPage(store: s), h: 1700);
  });
  testWidgets('r25 appearance', (t) async {
    await page(t, 'r25_appearance', (s) => AppearanceSettingsPage(store: s), h: 2300);
  });

  // ---- other settings subpages (sanity renders, light) ----
  for (final e in <String, Widget Function(ConnectionStore)>{
    'connection': (s) => ConnectionSettingsPage(store: s),
    'core': (s) => CoreSettingsPage(store: s),
    'language': (s) => LanguageSettingsPage(store: s),
    'routing': (s) => RoutingSettingsPage(store: s),
    'security': (s) => SecuritySettingsPage(store: s),
    'tor': (s) => TorSettingsPage(store: s),
    'psiphon': (s) => PsiphonSettingsPage(store: s),
    'lantern': (s) => LanternSettingsPage(store: s),
  }.entries) {
    testWidgets('r25 subpage ${e.key}', (t) async {
      await page(t, 'r25_sub_${e.key}', e.value, h: 1700, modes: const [true]);
      expect(t.takeException(), isNull);
    });
  }

  // ---- protocol picker: tiles + gallery (night) ----
  for (final style in ProtocolPickerStyle.values) {
    testWidgets('r25 protocol ${style.name} night', (t) async {
      _size(t, 874);
      final store = await _home(t, light: false, connected: false, locale: locale);
      store.setProtocolPickerStyle(style);
      await t.pump();
      final label = AppStrings.forLocale(locale).protocolName(
        store.smartDisplayProtocol,
      );
      await t.tap(find.text(label).first);
      await t.pump();
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final shot = style == ProtocolPickerStyle.tiles
          ? 'r25_protocol_tiles_night'
          : 'r25_protocol_gallery_night';
      await _save(t, shot);
      expect(t.takeException(), isNull);
    });
  }

  // ---- split tunnel app list with fake icons (light) ----
  testWidgets('r25 split tunnel apps light', (t) async {
    _size(t, 1500);
    _palette(light: true);
    final icons = await t.runAsync(_fakeIcons);
    debugShowAppTunnel = true;
    AppCatalog.instance = AppCatalog(
      channel: _FakeApps(icons!),
      batchDelay: Duration.zero,
    );
    addTearDown(() {
      debugShowAppTunnel = false;
      AppCatalog.instance = AppCatalog();
    });
    final store = ConnectionStore(engine: _Engine())
      ..setThemePick(AethThemePick.light)
      ..setAppTunnelMode(AppTunnelMode.allow);
    store.toggleAppTunnelApp('org.telegram.messenger', selected: true);
    store.toggleAppTunnelApp('com.instagram.android', selected: true);
    await t.pumpWidget(_booth(RoutingSettingsPage(store: store), locale));
    await t.runAsync(_fonts);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await _save(t, 'r25_split_tunnel_apps_light');
    expect(t.takeException(), isNull);
  });

  // ---- splash: the first Flutter frame (the native handoff) ----
  for (final light in [true, false]) {
    testWidgets('r25 splash ${light ? 'light' : 'night'}', (t) async {
      _size(t, 874);
      _palette(light: light);
      final store = ConnectionStore(engine: _Engine())
        ..setThemePick(light ? AethThemePick.light : AethThemePick.night);
      await t.pumpWidget(
        _booth(SplashGate(store: store, child: const Scaffold()), locale),
      );
      await t.pump(const Duration(milliseconds: 200)); // still in the hold
      expect(find.byKey(const ValueKey('splash-glyph')), findsOneWidget);
      await t.runAsync(() async {
        final b = t.renderObject(find.byKey(_key).first) as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 1.5);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        await Directory(_dir).create(recursive: true);
        await File('$_dir/r25_splash_${light ? 'light' : 'night'}.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      });
      await t.pumpAndSettle();
    });
  }
}

const _fakeAppList = <(String, String, int)>[
  ('org.telegram.messenger', 'Telegram', 0xFF2AABEE),
  ('com.instagram.android', 'Instagram', 0xFFE1306C),
  ('com.whatsapp', 'WhatsApp', 0xFF25D366),
  ('com.android.chrome', 'Chrome', 0xFFFBBC04),
  ('com.google.android.youtube', 'YouTube', 0xFFFF0000),
  ('com.spotify.music', 'Spotify', 0xFF1DB954),
  ('com.twitter.android', 'X', 0xFF111111),
  ('com.discord', 'Discord', 0xFF5865F2),
  ('com.example.noicon', 'Bank (no icon)', 0),
  ('org.mozilla.firefox', 'Firefox', 0xFFFF7139),
  ('com.netflix.mediaclient', 'Netflix', 0xFFE50914),
  ('com.zhiliaoapp.musically', 'TikTok', 0xFF010101),
];

Future<Map<String, Uint8List>> _fakeIcons() async {
  final out = <String, Uint8List>{};
  for (final (pkg, _, color) in _fakeAppList) {
    if (color == 0) continue;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    const sz = 96.0;
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, sz, sz),
        const Radius.circular(24),
      ),
      Paint()..color = Color(color),
    );
    c.drawCircle(const Offset(sz / 2, sz / 2), sz * 0.22,
        Paint()..color = const Color(0xE6FFFFFF));
    final img = await rec.endRecording().toImage(96, 96);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    out[pkg] = data!.buffer.asUint8List();
  }
  return out;
}

class _FakeApps implements AppCatalogChannel {
  _FakeApps(this.icons);
  final Map<String, Uint8List> icons;
  @override
  Future<List<InstalledApp>> installedApps() async => [
    for (final (pkg, label, _) in _fakeAppList)
      InstalledApp(packageName: pkg, label: label),
  ];
  @override
  Future<Map<String, Uint8List>> appIcons(List<String> packages, int sizePx) async =>
      {for (final p in packages) if (icons.containsKey(p)) p: icons[p]!};
}
