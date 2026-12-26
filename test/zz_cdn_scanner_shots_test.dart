/// Psiphon CDN-only scanner — renders the scanner page states to PNG for
/// visual review: idle, scanning with partial results, done (saved), empty
/// and blocked, plus the Psiphon page's CDN section with the entry row —
/// fa + en, dark + light, the 402 dp reference and a 320 dp phone.
/// Runs only when CDN_SHOTS_DIR is set:
///   CDN_SHOTS_DIR=/tmp/cdn flutter test test/zz_cdn_scanner_shots_test.dart
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/cdn_scan/cdn_probe.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/psiphon_cdn_scanner_page.dart';
import 'package:aethone/features/settings/psiphon_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/cdn_scan_fakes.dart';

const _key = Key('shot');
final _dir = Platform.environment['CDN_SHOTS_DIR'];

Future<void> _fonts() async {
  for (final f in ['Light', 'Regular', 'Medium', 'DemiBold', 'Bold', 'ExtraBold']) {
    final data = await rootBundle.load('design/fonts/IRANYekanX-$f.ttf');
    await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
  }
}

Widget _booth(Widget child, String loc) => MaterialApp(
      debugShowCheckedModeBanner: false,
      // The app's own theme font (app.dart) — the snackbar action too.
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

Future<void> _advance(WidgetTester t, int ms) async {
  for (var i = 0; i < ms ~/ 20; i++) {
    await t.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets('cdn scanner shots', (t) async {
    if (_dir == null) return;
    Directory(_dir!).createSync(recursive: true);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    addTearDown(() {
      AethThemeSync.palette = AethPal.night;
      AethThemeSync.light = false;
    });
    await t.runAsync(_fonts);
    final now = DateTime(2026, 12, 20, 12);
    for (final width in [402.0, 320.0]) {
      for (final loc in ['fa', 'en']) {
        for (final light in [false, true]) {
          AethThemeSync.palette = light ? AethPal.light : AethPal.night;
          AethThemeSync.light = light;
          final sfx = '${light ? 'light' : 'dark'}_${loc}_${width.toInt()}';
          ConnectionStore store() => ConnectionStore(engine: EngineNotWiredAdapter());

          // idle
          t.view.physicalSize = Size(width, 1250);
          var scan = fakeCdnScan(prober: ScriptedCdnProber(evenEdgesWork));
          await t.pumpWidget(_booth(
              PsiphonCdnScannerPage(
                  key: const ValueKey('s1'),
                  store: store(), controller: scan, clock: () => now), loc));
          await _save(t, 'idle_$sfx');

          // scanning, partial results (the run freezes after 60 probes)
          t.view.physicalSize = Size(width, 1900);
          scan = fakeCdnScan(
            prober: ScriptedCdnProber(evenEdgesWork, hangAfter: 60),
            maxProbes: 420,
            targetUsable: 1000,
          );
          await t.pumpWidget(_booth(
              PsiphonCdnScannerPage(
                  key: const ValueKey('s2'),
                  store: store(), controller: scan, clock: () => now), loc));
          await _advance(t, 100);
          await t.tap(find.byKey(const ValueKey('action-cdn-start')));
          await _advance(t, 1500);
          await _save(t, 'scanning_$sfx');
          scan.stop();
          await _advance(t, 100);

          // done (saved results, 12 min ago)
          t.view.physicalSize = Size(width, 1900);
          scan = fakeCdnScan(
            prober: ScriptedCdnProber(evenEdgesWork),
            persistence: savedCdnScan(now.subtract(const Duration(minutes: 12))),
          );
          await t.pumpWidget(_booth(
              PsiphonCdnScannerPage(
                  key: const ValueKey('s3'),
                  store: store(), controller: scan, clock: () => now), loc));
          await _save(t, 'done_$sfx');
          // applied: «In use» + «Restore previous settings» (+ the snackbar)
          await t.tap(find.byKey(const ValueKey('action-cdn-use')));
          await _save(t, 'applied_$sfx');

          // empty
          t.view.physicalSize = Size(width, 1250);
          scan = fakeCdnScan(
            prober: ScriptedCdnProber((ip, sni, f, n) => (CdnProbeOutcome.reset, 0)),
            maxProbes: 40,
          );
          await t.pumpWidget(_booth(
              PsiphonCdnScannerPage(
                  key: const ValueKey('s4'),
                  store: store(), controller: scan, clock: () => now), loc));
          await _advance(t, 100);
          await t.tap(find.byKey(const ValueKey('action-cdn-start')));
          await _advance(t, 2000);
          await _save(t, 'empty_$sfx');

          // blocked (desktop tunnel)
          scan = fakeCdnScan(prober: ScriptedCdnProber(evenEdgesWork), allowed: () => false);
          await t.pumpWidget(_booth(
              PsiphonCdnScannerPage(
                  key: const ValueKey('s5'),
                  store: store(), controller: scan, allowed: () => false, clock: () => now),
              loc));
          await _advance(t, 100);
          await t.tap(find.byKey(const ValueKey('action-cdn-start')));
          await _save(t, 'blocked_$sfx');

          // the Psiphon page (entry row in the CDN section)
          t.view.physicalSize = Size(width, 3600);
          await t.pumpWidget(_booth(PsiphonSettingsPage(store: store()), loc));
          await _save(t, 'psiphon_page_$sfx');
          await t.pumpWidget(const SizedBox());
        }
      }
    }
  });
}
