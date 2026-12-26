/// Pro mode — renders the hub and the category pages to PNG for visual
/// review (dark + light, fa + en, the 402 dp reference and a 320 dp
/// phone). Runs only when PRO_SHOTS_DIR is set:
///   PRO_SHOTS_DIR=/tmp/pro flutter test test/zz_pro_settings_shots_test.dart
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_pro_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/core_page.dart';
import 'package:aethone/features/settings/core_pro_pages.dart';
import 'package:aethone/features/settings/core_pro_registry.dart';
import 'package:aethone/features/settings/tor_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _key = Key('shot');
final _dir = Platform.environment['PRO_SHOTS_DIR'];

Future<void> _fonts() async {
  for (final f in ['Light', 'Regular', 'Medium', 'DemiBold', 'Bold', 'ExtraBold']) {
    final data = await rootBundle.load('design/fonts/IRANYekanX-$f.ttf');
    await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
  }
}

Widget _booth(Widget child, String loc) => MaterialApp(
      debugShowCheckedModeBanner: false,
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

ConnectionStore _store() {
  final store = ConnectionStore(engine: EngineNotWiredAdapter());
  store.selectedProtocol = ProtocolId.masque;
  store.updateCore((c) {
    c.expertRevealed = true;
    c.pro
      ..startupSecs = 45
      ..opener = MasqueOpener.stun
      ..goolPeer = '162.159.192.5:2408'
      ..wiwOuter = '162.159.192.1:2408'
      ..wiwInner = '162.159.192.1:500' // same address: shows the error
      ..nat64Mode = Nat64ProMode.countries
      ..nat64Countries = ['NL', 'GB']
      ..ztTeam = 'acme'
      ..ztAccessId = 'id.access';
    c.pro.applyTlsPreset(TlsPreset.chrome120);
  });
  return store;
}

void main() {
  testWidgets('pro settings shots', (t) async {
    if (_dir == null) return;
    Directory(_dir!).createSync(recursive: true);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    addTearDown(() {
      AethThemeSync.palette = AethPal.night;
      AethThemeSync.light = false;
    });
    await t.runAsync(_fonts);
    for (final width in [402.0, 320.0]) {
      for (final loc in ['fa', 'en']) {
        for (final light in [false, true]) {
          if (light && (loc == 'en' || width != 402)) continue;
          AethThemeSync.palette = light ? AethPal.light : AethPal.night;
          AethThemeSync.light = light;
          final sfx = '${light ? 'light' : 'dark'}_${loc}_${width.toInt()}';
          final store = _store();

          t.view.physicalSize = Size(width, 3300);
          await t.pumpWidget(_booth(CoreSettingsPage(store: store), loc));
          await _save(t, 'hub_$sfx');

          for (final (cat, h) in [
            (ProCat.hops, 3300.0),
            (ProCat.masque, 2600.0),
            (ProCat.zt, 2000.0),
            (ProCat.net, 2300.0),
          ]) {
            t.view.physicalSize = Size(width, h);
            await t.pumpWidget(
              _booth(ProCategoryPage(store: store, cat: cat), loc),
            );
            await _save(t, '${cat.name}_$sfx');
          }
          t.view.physicalSize = Size(width, 3600);
          await t.pumpWidget(_booth(ProTlsLabPage(store: store), loc));
          await _save(t, 'tlslab_$sfx');
          t.view.physicalSize = Size(width, 1900);
          await t.pumpWidget(_booth(ProManagedPage(store: store), loc));
          await _save(t, 'managed_$sfx');
          store.updateCore((c) => c.pro
            ..torRelays = TorRelayMode.only
            ..torHttp = true);
          t.view.physicalSize = Size(width, 4300);
          await t.pumpWidget(_booth(TorSettingsPage(store: store), loc));
          await _save(t, 'tor_$sfx');
        }
      }
    }
  });
}
