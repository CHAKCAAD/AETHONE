// S3.13 item 3 — the Telegram Proxy page at DESKTOP window sizes
// (1280x800 / 1920x1080), rendered through the real DesktopFrame (the
// Windows runner's chrome bar + the design-aspect letterbox) plus the full
// page length at the width the frame gives it. A harness, not a golden
// assertion. Skipped unless S313_SHOTS_DIR is set:
//   S313_SHOTS_DIR=/tmp/s313 flutter test test/zz_s313_tgp_desktop_shots_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/auto_start_controller.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/telegram_proxy_client.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/desktop_frame.dart';
import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:aethone/features/analytics/traffic_analytics_page.dart';
import 'package:aethone/features/settings/telegram_proxy_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore_for_file: avoid_print

const _ch = MethodChannel('aethone/engine');
const _tgp = 'c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe';
const _mb = 1024 * 1024;
const _shot = Key('shot');

class _Engine extends EngineNotWiredAdapter {}

class _Auto implements AutoStartBackend {
  @override
  Future<bool> status() async => true;
  @override
  Future<void> write(bool v) async {}
}

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    final b = File(f).readAsBytesSync();
    l.addFont(Future.value(ByteData.view(b.buffer)));
  }
  await l.load();
}

void main() {
  final dir = Platform.environment['S313_SHOTS_DIR'];
  final prefix = Platform.environment['S313_SHOTS_PREFIX'] ?? 'after';
  final skip = dir == null ? 'set S313_SHOTS_DIR to render the shots' : null;
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() async {
    if (skip != null) return;
    Directory(dir!).createSync(recursive: true);
    await _font('IRANYekanX', [
      for (final w in ['Regular', 'Medium', 'DemiBold', 'Bold', 'ExtraBold']) 'design/fonts/IRANYekanX-$w.ttf',
    ]);
    final fl = '${Platform.environment['FLUTTER_ROOT'] ?? '/tmp/flutter'}/bin/cache/artifacts/material_fonts';
    await _font('MaterialIcons', ['$fl/MaterialIcons-Regular.otf']);
    await _font('Roboto', ['$fl/Roboto-Regular.ttf', '$fl/Roboto-Medium.ttf', '$fl/Roboto-Bold.ttf']);
    await _font('monospace', ['/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf']);
  });

  Map<String, Object?> st(String state, {String client = 'idle', bool enabled = true}) => {
        'enabled': enabled,
        'state': state,
        'port': 1443,
        'configPort': 1443,
        'pid': 4120,
        'lastError': '',
        'lastLine': 'ws pool ready (4 connections)',
        'upstream': 'ok',
        'client': client,
        'statsUp': 41 * _mb,
        'statsDown': 183 * _mb,
        'restarts': 1,
        'quotaBlocked': false,
        'appId': _tgp,
        'version': '1.12.0+aethone.1',
      };

  /// [window] = the desktop window; framed = through DesktopFrame (what the
  /// Windows runner shows: the bar + the letterboxed design box); full =
  /// the page's whole length at the width the frame hands it.
  Future<void> shot(WidgetTester t, String name,
      {required Size window, required bool framed, bool host = false, String locale = 'en', bool light = false, bool dm = false}) async {
    final t0 = DateTime(2026, 12, 26, 12);
    final pal = AethThemeSync.palette;
    final wasLight = AethThemeSync.light;
    AethThemeSync.palette = light ? AethPal.light : AethPal.night;
    AethThemeSync.light = light;
    addTearDown(() {
      AethThemeSync.palette = pal;
      AethThemeSync.light = wasLight;
    });
    messenger.setMockMethodCallHandler(_ch, (c) async {
      switch (c.method) {
        case 'tgProxyStatus':
          return st('running', client: 'connected');
        case 'tgProxyReadLog':
          return {'lines': ['10:41:02 aethone-tgproxy 1.12.0+aethone.1 listening on 127.0.0.1:1443']};
        case 'sdmTgProxyAppId':
          return jsonEncode({'appId': _tgp});
        case 'sdmQuotaState':
          return jsonEncode({
            'ready': true,
            'generation': 1,
            'path': 'off',
            'dataState': 'ok',
            'switches': {'enforce': false},
            'rules': const [],
            'apps': [
              {'app': _tgp, 'kind': 'telegram-proxy', 'block': false, 'wouldBlock': false, 'reasons': <String>[]},
            ],
            'grants': const [],
            'exempt': const [],
            'scope': [_tgp],
            'engine': const {},
          });
        case 'sdmOverview':
          return jsonEncode({
            'overview': {
              'total': {'quality': 'exact', 'total': 600 * _mb},
              'apps': [
                {'app': _tgp, 'kind': 'telegram-proxy', 'usage': {'quality': 'exact', 'up': 40 * _mb, 'down': 182 * _mb, 'total': 222 * _mb}},
              ],
            },
          });
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_ch, null));
    final box = DesktopFrame.fitBox(Size(window.width, window.height - 32));
    final size = framed || host ? window : Size(box.width.roundToDouble(), 3400);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    DesktopFrame.debugForceDesktopRunner = framed;
    addTearDown(() => DesktopFrame.debugForceDesktopRunner = null);
    final page = TelegramProxySettingsPage(
      store: ConnectionStore(engine: _Engine()),
      client: TelegramProxyClient(channel: _ch, supportedOverride: true),
      sdm: SdmWinClient(channel: _ch, supportedOverride: true),
      autoStart: AutoStartController(backend: _Auto(), supportedOverride: true),
      portBusy: (_) async => false,
      clock: () => t0,
      pollEvery: null,
    );
    await t.pumpWidget(RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(locale),
        supportedLocales: AethoneApp.supportedLocales,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: framed ? (context, child) => DesktopFrame(child: child ?? const SizedBox()) : null,
        home: dm
            ? TrafficAnalyticsPage(
                store: ConnectionStore(engine: _Engine()),
                focusTelegramProxy: true,
                sdm: SdmWinClient(channel: _ch, supportedOverride: true),
                tgpClient: TelegramProxyClient(channel: _ch, supportedOverride: true),
              )
            : page,
      ),
    ));
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await t.pump(const Duration(milliseconds: 100));
    final ex = t.takeException();
    await t.runAsync(() async {
      final b = t.renderObject(find.byKey(_shot)) as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: 1.0);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      await File('$dir/$prefix-$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    });
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
    print('SAVED $dir/$prefix-$name.png ${size.width.toInt()}x${size.height.toInt()} exception=$ex');
  }

  for (final (w, h) in [(1280.0, 800.0), (1920.0, 1080.0)]) {
    for (final (locale, light) in [('fa', false), ('fa', true), ('en', false), ('en', true)]) {
      final tag = '${w.toInt()}x${h.toInt()}-$locale-${light ? 'light' : 'dark'}';
      testWidgets('framed $tag', (t) async {
        await shot(t, 'tgp-framed-$tag', window: Size(w, h), framed: true, locale: locale, light: light);
      }, skip: skip != null);
      testWidgets('full $tag', (t) async {
        await shot(t, 'tgp-full-$tag', window: Size(w, h), framed: false, locale: locale, light: light);
      }, skip: skip != null);
      // S3.13 item 4 — the Data Manager opened from the proxy page
      testWidgets('dm full $tag', (t) async {
        await shot(t, 'dm-full-$tag', window: Size(w, h), framed: false, locale: locale, light: light, dm: true);
      }, skip: skip != null || w != 1280);
      // a desktop host with NO frame (what the page itself does at that size)
      testWidgets('unframed host $tag', (t) async {
        await shot(t, 'tgp-host-$tag', window: Size(w, h), framed: false, host: true, locale: locale, light: light);
      }, skip: skip != null);
    }
  }
}
