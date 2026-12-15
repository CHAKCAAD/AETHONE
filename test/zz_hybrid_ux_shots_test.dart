/// Hybrid routing UX — renders the redesigned pages to PNG for visual
/// review (light + dark, fa + en). Runs only when HR_SHOTS_DIR is set:
///   HR_SHOTS_DIR=/tmp/hr flutter test test/zz_hybrid_ux_shots_test.dart
/// TEST FIXTURE ONLY (a fake app catalog); the app never ships it.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/app_catalog.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/hybrid_routing_page.dart';
import 'package:aethone/features/settings/routing_page.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _key = Key('shot');
final _dir = Platform.environment['HR_SHOTS_DIR'];

class _Catalog implements AppCatalogChannel {
  @override
  Future<List<InstalledApp>> installedApps() async => const [
        InstalledApp(packageName: 'org.telegram.messenger', label: 'Telegram'),
        InstalledApp(packageName: 'com.instagram.android', label: 'Instagram'),
        InstalledApp(packageName: 'com.google.android.youtube', label: 'YouTube'),
        InstalledApp(packageName: 'com.whatsapp', label: 'WhatsApp'),
        InstalledApp(packageName: 'com.android.chrome', label: 'Chrome', isSystem: true),
        InstalledApp(packageName: 'com.spotify.music', label: 'Spotify'),
        InstalledApp(packageName: 'com.android.vending', label: 'Google Play Store', isSystem: true),
      ];

  @override
  Future<Map<String, Uint8List>> appIcons(List<String> p, int s) async => const {};
}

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

void main() {
  testWidgets('hybrid routing UX shots', (t) async {
    Directory(_dir!).createSync(recursive: true);
    t.view.physicalSize = const Size(402, 1900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final catalog = AppCatalog.instance;
    addTearDown(() {
      AethThemeSync.palette = AethPal.night;
      AethThemeSync.light = false;
      debugShowHybridRouting = false;
      AppCatalog.instance = catalog;
    });
    debugShowHybridRouting = true;
    AppCatalog.instance = AppCatalog(channel: _Catalog(), batchDelay: Duration.zero);
    await t.runAsync(_fonts);
    for (final loc in ['fa', 'en']) {
      for (final light in [false, true]) {
        AethThemeSync.palette = light ? AethPal.light : AethPal.night;
        AethThemeSync.light = light;
        final sfx = '${light ? 'light' : 'dark'}_$loc';
        final store = ConnectionStore(engine: EngineNotWiredAdapter());
        store.selectedProtocol = ProtocolId.masque;
        store.hybridRules = {
          'psiphonChain': const [
            HybridRule(id: 'app:org.telegram.messenger', kind: HybridRuleKind.app, value: 'org.telegram.messenger', tunnel: 'warp', label: 'Telegram'),
            HybridRule(id: 'app:com.whatsapp', kind: HybridRuleKind.app, value: 'com.whatsapp', tunnel: 'warp', label: 'WhatsApp'),
            HybridRule(id: 'b', kind: HybridRuleKind.app, value: 'com.instagram.android', tunnel: 'psiphon', label: 'Instagram'),
            HybridRule(id: 'c', kind: HybridRuleKind.domain, value: 'google.com', tunnel: 'warp'),
          ],
          'torReverse': const [
            HybridRule(id: 'app:com.spotify.music', kind: HybridRuleKind.app, value: 'com.spotify.music', tunnel: 'tor', label: 'Spotify'),
          ],
        };
        // routing page, no hybrid protocol active
        t.view.physicalSize = const Size(402, 1500);
        await t.pumpWidget(_booth(RoutingSettingsPage(store: store), loc));
        await _save(t, 'after_routing_nohybrid_$sfx');
        // settings main page: the Routing row's hybrid summary
        // (no hybrid protocol active → «saved for N protocols»)
        t.view.physicalSize = const Size(402, 1100);
        await t.pumpWidget(_booth(SettingsScreen(store: store), loc));
        await _save(t, 'after_settings_main_nohybrid_$sfx');
        t.view.physicalSize = const Size(402, 1500);
        // routing page, psiphonChain active
        store.selectedProtocol = ProtocolId.psiphonChain;
        await t.pumpWidget(_booth(RoutingSettingsPage(store: store), loc));
        await _save(t, 'after_routing_active_$sfx');
        // settings main page with psiphonChain active (its own counts)
        t.view.physicalSize = const Size(402, 1100);
        await t.pumpWidget(_booth(SettingsScreen(store: store), loc));
        await _save(t, 'after_settings_main_active_$sfx');
        // hybrid page of the active protocol (with a legacy rule)
        t.view.physicalSize = const Size(402, 2500);
        await t.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.psiphonChain), loc));
        await _save(t, 'after_hybrid_page_active_$sfx');
        // an inactive protocol with no picks
        await t.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.torChain), loc));
        await _save(t, 'after_hybrid_page_inactive_empty_$sfx');
        // the picker
        t.view.physicalSize = const Size(402, 874);
        await t.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.psiphonChain), loc));
        await t.pumpAndSettle();
        await t.ensureVisible(find.byKey(const ValueKey('action-hybrid-add-apps')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('action-hybrid-add-apps')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('hybrid-pick-com.google.android.youtube')));
        await t.pumpAndSettle();
        await _save(t, 'after_app_picker_$sfx');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      }
    }
  }, skip: _dir == null, timeout: const Timeout(Duration(minutes: 5)));
}
