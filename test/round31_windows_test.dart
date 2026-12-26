// r31 — the Windows round: the bypass-relay decision + args, the desktop
// phone frame (fit maths + every main page at the Windows window sizes with
// no overflow), the localized/themed tray payload and its sync, and the
// traffic-analytics entry gated off the desktop.
import 'dart:async';
import 'dart:io';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/desktop_tray.dart';
import 'package:aethone/connection/desktop_window.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/speed_test.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/desktop_frame.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/map/ip_location_provider.dart';
import 'package:aethone/features/home/map/world_map_data.dart';
import 'package:aethone/features/settings/general_page.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/speedtest/speed_test_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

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
  @override
  Future<IpGeoFix?> lookup() async => IpGeoFix(35.70, 51.40);
}

class _IdleSpeed extends SpeedTestEngine {
  @override
  Future<void> run({int? proxyPort}) async {}
}

/// The Windows client sizes (logical px) the frame is verified at:
/// the r31 default window at 100 % (420x820 outer box → 359x781 client),
/// the owner's literal 420-wide suggestion, the WM_GETMINMAXINFO floor,
/// a maximised 1080p window and a maximised 1366x768 panel at 125 %.
const _windowsClients = <String, Size>{
  'default 359x781': Size(359, 781),
  'owner 420x781': Size(420, 781),
  'minimum 300x560': Size(300, 560),
  'maximised 1920x1009': Size(1920, 1009),
  'maximised 1093x582 @125%': Size(1093, 582),
};

Widget _framed(Widget child, {String locale = 'fa'}) => MaterialApp(
  locale: Locale(locale),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  builder: (context, c) => DesktopFrame(enabled: true, child: c!),
  home: child,
);

void _size(WidgetTester t, Size s) {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('r31 bypass relay (tor-only / psiphon-only whole-device on Windows)', () {
    test('only the Windows tunnel of a -only family takes the relay', () {
      for (final overlay in [ProtocolId.torOnly, ProtocolId.psiphonOnly]) {
        expect(
          AetherArguments.needsWindowsBypassRelay(
            windows: true,
            tunnel: true,
            overlay: overlay,
          ),
          isTrue,
          reason: '$overlay',
        );
        expect(
          AetherArguments.needsWindowsBypassRelay(
            windows: true,
            tunnel: false,
            overlay: overlay,
          ),
          isFalse,
          reason: 'proxy mode dials directly — no TUN to escape',
        );
        expect(
          AetherArguments.needsWindowsBypassRelay(
            windows: false,
            tunnel: true,
            overlay: overlay,
          ),
          isFalse,
          reason: 'Android/Linux exempt the app uid instead',
        );
      }
      for (final overlay in <ProtocolId?>[
        null,
        ProtocolId.torChain,
        ProtocolId.psiphonChain,
      ]) {
        expect(
          AetherArguments.needsWindowsBypassRelay(
            windows: true,
            tunnel: true,
            overlay: overlay,
          ),
          isFalse,
          reason: '$overlay rides the WARP carrier (excluded CIDRs)',
        );
      }
    });

    test('the relay is handed to the core as a password-less socks5 upstream',
        () {
      expect(AetherArguments.bypassRelayArgs(49731), [
        '--upstream',
        'socks5://127.0.0.1:49731',
      ]);
    });

    test('a -only build never carries the user upstream, so the relay is the '
        'only --upstream', () {
      final args = AetherArguments.build(
        protocol: ProtocolId.wireguard,
        chain: ProtocolId.psiphonOnly,
        filesDir: '/f',
        nativeLibraryDir: '/n',
        psiphonPath: '/n/psiphon.exe',
      )..addAll(AetherArguments.bypassRelayArgs(5000));
      expect(args.where((a) => a == '--upstream').length, 1);
      expect(args, contains('--psiphon-only'));
    });
  });

  group('r31 desktop phone frame', () {
    test('fitBox keeps the 402:874 design aspect and never exceeds the window',
        () {
      for (final s in _windowsClients.values) {
        final box = DesktopFrame.fitBox(s);
        expect(box.width, lessThanOrEqualTo(s.width + 1e-9));
        expect(box.height, lessThanOrEqualTo(s.height + 1e-9));
        expect(box.width / box.height, closeTo(402 / 874, 1e-9));
        // One side always touches the window.
        expect(
          (box.width - s.width).abs() < 1e-6 ||
              (box.height - s.height).abs() < 1e-6,
          isTrue,
        );
      }
      // The default r31 window is (within a pixel) the design aspect itself.
      final d = DesktopFrame.fitBox(const Size(359, 781));
      expect((d.width - 359).abs(), lessThan(1.5));
    });

    testWidgets('the frame hands its child the BOX as the media size',
        (t) async {
      _size(t, const Size(1200, 700));
      Size? seen;
      await t.pumpWidget(
        _framed(
          Builder(
            builder: (context) {
              seen = MediaQuery.sizeOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(seen, isNotNull);
      expect(seen!.height, closeTo(700, 1e-6));
      expect(seen!.width, closeTo(700 * 402 / 874, 1e-6));
    });

    testWidgets('disabled (Android / test hosts) the frame is inert', (t) async {
      _size(t, const Size(1200, 700));
      Size? seen;
      await t.pumpWidget(
        MaterialApp(
          builder: (context, c) => DesktopFrame(enabled: false, child: c!),
          home: Builder(
            builder: (context) {
              seen = MediaQuery.sizeOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(seen, const Size(1200, 700));
    });
  });

  group('r31 every main page at the Windows window sizes (no overflow)', () {
    final map = WorldMapData.parse(
      ByteData.sublistView(File('assets/map/world_50m.bin').readAsBytesSync()),
    );
    for (final entry in _windowsClients.entries) {
      testWidgets('speed test page — ${entry.key}', (t) async {
        _size(t, entry.value);
        final store = ConnectionStore(engine: _Engine());
        await t.pumpWidget(
          _framed(
            SpeedTestPage(
              store: store,
              style: MotionStyle.standard,
              engine: _IdleSpeed(),
            ),
          ),
        );
        await _settle(t);
        expect(t.takeException(), isNull);
        // The start button is fully on-screen without scrolling.
        final button = t.getRect(find.byKey(const ValueKey('speed-start')));
        expect(button.bottom, lessThanOrEqualTo(entry.value.height + 0.5));
      });

      testWidgets('home — ${entry.key}', (t) async {
        _size(t, entry.value);
        final store = ConnectionStore(engine: _Engine());
        await t.pumpWidget(
          _framed(
            HomeScreen(store: store, mapData: map, locationProvider: _Loc()),
          ),
        );
        await _settle(t);
        expect(t.takeException(), isNull);
      });

      testWidgets('settings + general — ${entry.key}', (t) async {
        _size(t, entry.value);
        final store = ConnectionStore(engine: _Engine());
        await t.pumpWidget(_framed(SettingsScreen(store: store)));
        await _settle(t);
        expect(t.takeException(), isNull);
        await t.pumpWidget(_framed(GeneralSettingsPage(store: store)));
        await _settle(t);
        expect(t.takeException(), isNull);
      });
    }
  });

  group('r31 tray menu payload', () {
    test('labels follow the language; the toggle names the next action', () {
      final fa = trayConfigPayload(
        strings: AppStrings.forLocale('fa'),
        rtl: true,
        state: VpnState.disconnected,
        palette: AethPal.night,
        light: false,
      );
      expect(fa['rtl'], isTrue);
      expect(fa['dark'], isTrue);
      expect(fa['toggle'], AppStrings.forLocale('fa').trayConnect);
      expect(fa['connected'], isFalse);

      final en = trayConfigPayload(
        strings: AppStrings.forLocale('en'),
        rtl: false,
        state: VpnState.connected,
        palette: AethPal.build(light: true, tones: AethThemeSync.accent),
        light: true,
      );
      expect(en['show'], 'Show AETHONE');
      expect(en['toggle'], 'Disconnect');
      expect(en['quit'], 'Quit AETHONE');
      expect(en['tip'], 'AETHONE — connected');
      expect(en['dark'], isFalse);
      expect(en['connected'], isTrue);
    });

    test('the colours are the palette tokens as ARGB', () {
      final pal = AethPal.night;
      final p = trayConfigPayload(
        strings: AppStrings.forLocale('ru'),
        rtl: false,
        state: VpnState.connecting,
        palette: pal,
        light: false,
      );
      expect(p['background'], pal.cardDark.toARGB32());
      expect(p['text'], pal.textPrimary.toARGB32());
      expect(p['accent'], pal.accent.toARGB32());
      expect(p['separator'], pal.sheetDescCard.toARGB32());
      // connecting is "live": the click disconnects.
      expect(p['toggle'], AppStrings.forLocale('ru').trayDisconnect);
    });

    test('every language carries every tray string', () {
      for (final code in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final s = AppStrings.forLocale(code);
        for (final v in [
          s.trayShow,
          s.trayConnect,
          s.trayDisconnect,
          s.trayQuit,
          s.trayTipConnected,
          s.trayTipDisconnected,
        ]) {
          expect(v.trim(), isNotEmpty, reason: code);
        }
      }
    });

    testWidgets('the sync pushes tray.configure once per real change',
        (t) async {
      final calls = <Map<Object?, Object?>>[];
      const channel = MethodChannel('r31-tray-test');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'tray.configure') {
          calls.add(call.arguments as Map<Object?, Object?>);
        }
        return null;
      });
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final store = ConnectionStore(engine: _Engine());
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: appNavigatorKey,
          locale: const Locale('en'),
          supportedLocales: AethoneApp.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const SizedBox.shrink(),
        ),
      );
      final sync = DesktopTraySync(store, channel: channel, enabled: true)
        ..bind();
      addTearDown(sync.dispose);
      await t.pump(const Duration(milliseconds: 300));
      expect(calls, hasLength(1));
      expect(calls.single['quit'], 'Quit AETHONE');
      expect(calls.single['rtl'], isFalse);
      // A notify with nothing changed re-sends nothing.
      AethThemeSync.changes.notify();
      await t.pump(const Duration(milliseconds: 300));
      expect(calls, hasLength(1));
    });

    test('disabled off the Windows runner: no channel traffic', () {
      final store = ConnectionStore(engine: _Engine());
      final sync = DesktopTraySync(store, enabled: false)..bind();
      sync.dispose();
    });
  });

  group('traffic analytics: Android + Windows (phase 2), not Linux', () {
    Future<void> pumpSettings(WidgetTester t) async {
      _size(t, const Size(402, 1400));
      final store = ConnectionStore(engine: _Engine());
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AethoneApp.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: SettingsScreen(store: store),
        ),
      );
      await _settle(t);
    }

    testWidgets('Windows (phase 2): the settings entry is back', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await pumpSettings(t);
        expect(
          find.byKey(const ValueKey('settings-cat-traffic')),
          findsOneWidget,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Linux: the settings entry stays hidden', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pumpSettings(t);
        expect(
          find.byKey(const ValueKey('settings-cat-traffic')),
          findsNothing,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Android: the settings entry stays', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await pumpSettings(t);
        expect(
          find.byKey(const ValueKey('settings-cat-traffic')),
          findsOneWidget,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
