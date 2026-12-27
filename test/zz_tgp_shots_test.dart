// Telegram Proxy page — renders the redesigned page to PNG for a visual
// check (a harness, not a golden assertion). Skipped unless TGP_SHOTS_DIR
// is set:  TGP_SHOTS_DIR=/tmp/tgp-shots flutter test test/zz_tgp_shots_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/auto_start_controller.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/telegram_proxy_client.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/datamanager/sdm_win_client.dart';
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
  final dir = Platform.environment['TGP_SHOTS_DIR'];
  final skip = dir == null ? 'set TGP_SHOTS_DIR to render the shots' : null;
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

  Future<void> shot(
    WidgetTester t,
    String name, {
    required Map<String, Object?> status,
    String locale = 'en',
    bool light = false,
    bool blocked = false,
    bool advanced = false,
    double width = 402,
    double height = 2600,
    // later onTgProxyState events: (seconds after the first status, map)
    List<(int, Map<String, Object?>)> then = const [],
  }) async {
    final t0 = DateTime(2026, 12, 26, 12);
    var clock = t0;
    final pal = AethThemeSync.palette;
    final wasLight = AethThemeSync.light;
    AethThemeSync.palette = light ? AethPal.light : AethPal.night;
    AethThemeSync.light = light;
    addTearDown(() {
      AethThemeSync.palette = pal;
      AethThemeSync.light = wasLight;
    });
    final rules = blocked
        ? [
            {
              'id': 'tg1',
              'app': _tgp,
              'limit': 500 * _mb,
              'period': 'DAILY',
              'net': 'ANY',
              'cost': 'ANY',
              'action': 'BLOCK',
              'enabled': true,
              'thresholds': [80, 100],
              'status': {'state': 'BLOCKED', 'used': 512 * _mb, 'quality': 'exact', 'effLimit': 500 * _mb},
            },
          ]
        : const <Map<String, Object?>>[];
    messenger.setMockMethodCallHandler(_ch, (c) async {
      switch (c.method) {
        case 'tgProxyStatus':
          return status;
        case 'tgProxyReadLog':
          return {
            'lines': [
              '10:41:02 aethone-tgproxy 1.12.0+aethone.1 listening on 127.0.0.1:1443',
              '10:41:03 ws pool ready (4 connections)',
              '10:42:17 ERROR upstream handshake failed: timed out',
              '10:42:19 reconnected to DC2',
            ],
          };
        case 'sdmTgProxyAppId':
          return jsonEncode({'appId': _tgp});
        case 'sdmQuotaState':
          return jsonEncode({
            'ready': true,
            'generation': 1,
            'path': 'off',
            'dataState': 'ok',
            'switches': {'enforce': true},
            'rules': rules,
            'apps': [
              {'app': _tgp, 'kind': 'telegram-proxy', 'block': blocked, 'wouldBlock': false, 'reasons': <String>[]},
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
                {'app': _tgp, 'kind': 'telegram-proxy', 'usage': {'quality': 'exact', 'up': 40 * _mb, 'down': (blocked ? 472 : 182) * _mb, 'total': (blocked ? 512 : 222) * _mb}},
              ],
            },
          });
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_ch, null));
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await t.pumpWidget(MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: RepaintBoundary(
        key: _shot,
        child: TelegramProxySettingsPage(
          store: ConnectionStore(engine: _Engine()),
          client: TelegramProxyClient(channel: _ch, supportedOverride: true),
          sdm: SdmWinClient(channel: _ch, supportedOverride: true),
          autoStart: AutoStartController(backend: _Auto(), supportedOverride: true),
          portBusy: (_) async => false,
          clock: () => clock,
          pollEvery: null,
        ),
      ),
    ));
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    for (final e in then) {
      clock = t0.add(Duration(seconds: e.$1));
      TelegramProxyClient.deliverPlatformEvent(e.$2);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    if (advanced) {
      final f = find.byKey(const ValueKey('tgp-advanced-toggle'));
      await t.ensureVisible(f);
      await t.tap(f);
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await t.pump(const Duration(milliseconds: 100));
    await t.runAsync(() async {
      final b = t.renderObject(find.byKey(_shot)) as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: 1.0);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    });
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
    print('SAVED $dir/$name.png');
  }

  Map<String, Object?> st(String state,
          {String client = 'idle',
          bool enabled = true,
          bool quota = false,
          String lastError = '',
          String upstream = 'ok',
          int? up,
          int? down}) =>
      {
        'enabled': enabled,
        'state': state,
        'port': 1443,
        'configPort': 1443,
        'pid': 4120,
        'lastError': lastError,
        'lastLine': 'ws pool ready (4 connections)',
        'upstream': upstream,
        'client': client,
        'statsUp': up ?? 41 * _mb,
        'statsDown': down ?? 183 * _mb,
        'restarts': 1,
        'quotaBlocked': quota,
        'appId': _tgp,
        'version': '1.12.0+aethone.1',
      };

  testWidgets('en light — waiting for Telegram', (t) async {
    await shot(t, 'tgp-en-light', status: st('running', up: 0, down: 0), light: true);
  }, skip: skip != null);

  testWidgets('fa dark — working (bytes moving)', (t) async {
    await shot(t, 'tgp-fa-dark', status: st('running', client: 'connected'), locale: 'fa', then: [
      (10, st('running', client: 'idle', down: 183 * _mb + 2400 * 1024, up: 41 * _mb + 180 * 1024)),
    ]);
  }, skip: skip != null);

  // hero states (status-hero): working · unreachable · idle
  testWidgets('hero — working (en dark)', (t) async {
    await shot(t, 'tgp-hero-working', status: st('running', client: 'connected'), height: 900, then: [
      (10, st('running', client: 'idle', down: 183 * _mb + 2400 * 1024, up: 41 * _mb + 180 * 1024)),
      (11, st('running', client: 'connected', down: 183 * _mb + 2400 * 1024, up: 41 * _mb + 180 * 1024)),
    ]);
  }, skip: skip != null);

  testWidgets('hero — servers unreachable (en dark)', (t) async {
    await shot(t, 'tgp-hero-unreachable', status: st('running', client: 'connected', up: 0, down: 0), height: 900, then: [
      for (var sec = 1; sec <= 24; sec++)
        (sec, st('running', client: sec.isEven ? 'connected' : 'idle', upstream: sec >= 6 ? 'failing' : 'ok', up: 0, down: 0)),
    ]);
  }, skip: skip != null);

  testWidgets('hero — servers unreachable (fa light, 320 px)', (t) async {
    await shot(t, 'tgp-hero-unreachable-fa-320', status: st('running', client: 'connected', up: 0, down: 0), locale: 'fa', light: true, width: 320, height: 1000, then: [
      for (var sec = 1; sec <= 24; sec++)
        (sec, st('running', client: sec.isEven ? 'connected' : 'idle', upstream: 'failing', up: 0, down: 0)),
    ]);
  }, skip: skip != null);

  testWidgets('hero — idle, waiting for Telegram (en dark)', (t) async {
    await shot(t, 'tgp-hero-idle', status: st('running', up: 0, down: 0), height: 900);
  }, skip: skip != null);

  testWidgets('port conflict (en dark)', (t) async {
    await shot(t, 'tgp-port-conflict', status: st('port-conflict', lastError: 'bind 127.0.0.1:1443: address already in use'), height: 1300);
  }, skip: skip != null);

  testWidgets('blocked by the data limit (fa light)', (t) async {
    await shot(t, 'tgp-blocked', status: st('blocked', quota: true), locale: 'fa', light: true, blocked: true, height: 3000);
  }, skip: skip != null);

  testWidgets('off (en dark, 320 px)', (t) async {
    await shot(t, 'tgp-off-320', status: st('off', enabled: false), width: 320, height: 1200);
  }, skip: skip != null);

  testWidgets('advanced open (en dark)', (t) async {
    await shot(t, 'tgp-advanced', status: {...st('crashed'), 'retryAt': DateTime.now().add(const Duration(seconds: 42)).millisecondsSinceEpoch}, advanced: true, height: 3900);
  }, skip: skip != null);
}
