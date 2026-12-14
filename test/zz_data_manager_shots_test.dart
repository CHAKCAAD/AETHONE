import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/datamanager/dm_client.dart';
import 'package:aethone/datamanager/dm_models.dart';
import 'package:aethone/datamanager/dm_strings.dart';
import 'package:aethone/features/datamanager/data_manager_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'data_manager_test.dart' as dm;

// ignore_for_file: avoid_print

/// Smart Data Manager — renders the screens to PNG for visual review
/// (/tmp/dm_shots/). TEST FIXTURE ONLY (the mock channel of
/// data_manager_test.dart); the app never ships fixture data.
const _key = Key('shot');

Future<void> _fonts() async {
  for (final f in ['Light', 'Regular', 'Medium', 'DemiBold', 'Bold', 'ExtraBold']) {
    final data = await rootBundle.load('design/fonts/IRANYekanX-$f.ttf');
    await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
  }
}

Future<void> _save(WidgetTester t, String name) async {
  for (var i = 0; i < 15; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.runAsync(() async {
    final b = t.renderObject(find.byKey(_key)) as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: 1.0);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    await File('/tmp/dm_shots/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
  print('SAVED $name');
}

void main() {
  Directory('/tmp/dm_shots').createSync(recursive: true);
  testWidgets('data manager shots', (t) async {
    t.view.physicalSize = const Size(402, 2300);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    addTearDown(() {
      AethThemeSync.palette = AethPal.night;
      AethThemeSync.light = false;
    });
    dm.installMock(t);
    await t.runAsync(_fonts);
    final locale = Platform.environment['SHOT_LOCALE'] ?? 'fa';
    final s = DmStrings.forCode(locale);
    for (final light in [false, true]) {
      AethThemeSync.palette = light ? AethPal.light : AethPal.night;
      AethThemeSync.light = light;
      final sfx = '${light ? 'light' : 'night'}_$locale';
      final store = ConnectionStore(engine: dm.Engine0());
      await t.pumpWidget(dm.booth(RepaintBoundary(key: _key, child: DataManagerPage(store: store, client: DmClient(), catalog: dm.Catalog0())), locale));
      await _save(t, 'overview_$sfx');
      await t.tap(find.byKey(ValueKey('pill-dm-tab-${s.g('tabApps')}')));
      await _save(t, 'apps_$sfx');
      await t.tap(find.byKey(ValueKey('pill-dm-tab-${s.g('tabSaver')}')));
      await _save(t, 'saver_$sfx');
      final st = DmState.fromJson(dm.stateFixtureJson());
      await t.pumpWidget(dm.booth(
          RepaintBoundary(key: _key, child: DmAppDetailPage(store: store, app: 'org.telegram.messenger', client: DmClient(), initial: st, onChanged: (_) {})),
          locale));
      await _save(t, 'detail_$sfx');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
