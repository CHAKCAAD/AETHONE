// Look 3 («سایفون») visual QA renders + behaviour.
// (Derived from zz_final_shots_test.)  Visual QA renders for the whole blue-identity branch (spec §11 shots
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
import 'package:aethone/connection/connection_details.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/features/shared/protocol_glyph.dart';
import 'package:aethone/features/home/widgets/look_three.dart';
import 'package:aethone/core/design_tokens.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/map/ip_location_provider.dart';
import 'package:aethone/features/home/map/world_map_data.dart';
import 'package:aethone/features/settings/appearance_page.dart';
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
_Engine? _lastEngine;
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
  IpLocationProvider? loc,
  String locale = 'en',
}) async {
  _palette(light: light, tones: tones);
  var now = DateTime(2026, 12, 7, 12);
  final engine = _Engine();
  _lastEngine = engine;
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
  for (final light in [true, false]) {
    final mode = light ? 'light' : 'night';
    testWidgets('look3 $mode disconnected', (t) async {
      _size(t, 874);
      await _home(t, light: light, connected: false, look: HomeLook.psiphon, locale: 'fa');
      await _save(t, '_warmup');
      await _home(t, light: light, connected: false, look: HomeLook.psiphon, locale: 'fa');
      await _save(t, 'look3_${mode}_1_disconnected');
      expect(find.byKey(const ValueKey('look3-orb')), findsOneWidget);
      expect(find.byKey(const ValueKey('look3-slide')), findsOneWidget);
      expect(t.takeException(), isNull);
    });
    testWidgets('look3 $mode connecting', (t) async {
      _size(t, 874);
      final store = await _home(t, light: light, connected: false, look: HomeLook.psiphon, locale: 'fa');
      unawaited(store.connect());
      await _save(t, 'look3_${mode}_2_connecting');
      expect(t.takeException(), isNull);
    });
    testWidgets('look3 $mode connected', (t) async {
      _size(t, 874);
      await _home(t, light: light, connected: true, look: HomeLook.psiphon, locale: 'fa');
      await _save(t, '_warmup');
      await _home(t, light: light, connected: true, look: HomeLook.psiphon, locale: 'fa');
      await _save(t, 'look3_${mode}_3_connected');
      expect(find.text('Frankfurt am Main'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('look2 connected names the exit city', (t) async {
    _size(t, 874);
    await _home(t, light: true, connected: true, look: HomeLook.two, locale: 'fa');
    await _save(t, '_warmup');
    await _home(t, light: true, connected: true, look: HomeLook.two, locale: 'fa');
    await _save(t, 'look2_light_connected_city');
    expect(find.text('Frankfurt am Main'), findsOneWidget);
  });

  testWidgets('look3 slide: a partial drag springs back, a full LEFT drag '
      'connects, a full RIGHT drag stops', (t) async {
    _size(t, 874);
    final store = await _home(t, light: true, connected: false, look: HomeLook.psiphon, locale: 'fa');
    await _save(t, '_warmup');
    final slide = find.byKey(const ValueKey('look3-slide'));
    await t.drag(slide, const Offset(-60, 0));
    await t.pumpAndSettle(const Duration(milliseconds: 50));
    expect(store.state, VpnState.disconnected);
    await t.drag(slide, const Offset(-400, 0));
    await t.pump(const Duration(milliseconds: 50));
    expect(store.state, isNot(VpnState.disconnected));
    await _save(t, '_settle');
    expect(find.byKey(const ValueKey('look3-status')), findsOneWidget);
    await t.drag(find.byKey(const ValueKey('look3-slide')), const Offset(400, 0));
    await t.pump(const Duration(milliseconds: 50));
    expect(
      store.state == VpnState.disconnecting || store.state == VpnState.disconnected,
      isTrue,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('look3 settings: round top tiles + search, cards a bit rounder',
      (t) async {
    _size(t, 874);
    _palette(light: true);
    final store = ConnectionStore(engine: _Engine())..setHomeLook(HomeLook.psiphon);
    expect(AethShape.rounder, isTrue);
    await t.pumpWidget(_booth(AppearanceSettingsPage(store: store), 'fa'));
    await t.runAsync(_fonts);
    await _save(t, 'look3_settings_appearance');
    store.setHomeLook(HomeLook.two);
    expect(AethShape.rounder, isFalse);
  });

  for (final light in [true, false]) {
    testWidgets('look3 protocol disc sheet ${light ? 'light' : 'night'}', (t) async {
      _size(t, 520);
      _palette(light: light);
      await t.pumpWidget(_booth(
        Builder(builder: (context) => ColoredBox(
          color: AethColors.bgScreen,
          child: Center(
            child: Wrap(
              spacing: 22,
              runSpacing: 18,
              alignment: WrapAlignment.center,
              children: [
                for (final id in ProtocolId.values)
                  Column(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 62,
                      height: 62,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AethColors.topTile,
                        shape: BoxShape.circle,
                      ),
                      child: ProtocolGlyph(id: id, size: look3ProtocolGlyphSize(id)),
                    ),
                    const SizedBox(height: 4),
                    Text(id.name, style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 10, color: AethColors.textPrimary)),
                  ]),
              ],
            ),
          ),
        )),
        'fa',
      ));
      await t.runAsync(_fonts);
      await _save(t, 'look3_protocols_${light ? 'light' : 'night'}');
    });
  }

  for (final light in [true, false]) {
    for (final look in const [HomeLook.psiphon, HomeLook.two]) {
      final mode = light ? 'light' : 'night';
      testWidgets('details panel ${look.name} $mode', (t) async {
        _size(t, 874);
        await _home(t, light: light, connected: true, look: look, locale: 'fa');
        await _save(t, '_warmup');
        await _home(t, light: light, connected: true, look: look, locale: 'fa');
        _lastEngine!.c.add(const EngineConnectionDetails(ConnectionDetails(
          hops: [
            ConnectionHop(
              role: 'masque',
              host: '162.159.198.1',
              port: 443,
              carrier: 'masque-h3',
              transport: 'udp',
              sni: 'www.cloudflare.com',
            ),
          ],
          source: ConnectionDetailsSource.coreLine,
          obfsProfile: 'firewall',
          exitIp: '104.28.1.1',
          exitColo: 'FRA',
          exitCountryCode: 'de',
          pingMs: 48,
        )));
        await t.pump();
        await t.tap(find.byKey(ValueKey(
            look == HomeLook.psiphon ? 'look3-status-tap' : 'status-pill-tap')));
        await _save(t, 'details_${look.name}_$mode');
        expect(find.byKey(const ValueKey('connection-details-panel')), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  }
}
