// r32 — the Windows frameless window chrome (lib/core/window_chrome.dart +
// the DesktopFrame wrapper): the bar's placement and size, RTL mirroring,
// the localized tooltips in all five languages, the channel calls behind
// each button, the caption geometry the native hit test reads, light/dark,
// the inactive dimming, the motion-off contract, and every main page still
// free of overflow at the Windows sizes with the bar on top.
import 'dart:async';
import 'dart:io';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart' show CloseBehavior;
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/desktop_window.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/speed_test.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/brand_svg.dart';
import 'package:aethone/core/design_tokens.dart';
import 'package:aethone/core/desktop_frame.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/core/window_chrome.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/map/ip_location_provider.dart';
import 'package:aethone/features/home/map/world_map_data.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/speedtest/speed_test_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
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

const _bar = WindowChromeBar.height;
const _aspect = 402 / 874;

/// Windows client sizes with the bar on top: the r32 default at 100 %
/// (content 362x788 + the 32 px bar), the minimum (300x560 content + bar),
/// a maximised 1080p window and a maximised 1366x768 panel at 125 %.
const _clients = <String, Size>{
  'default 362x820': Size(362, 820),
  'minimum 300x592': Size(300, 592),
  'maximised 1920x1009': Size(1920, 1009),
  'maximised 1093x582 @125%': Size(1093, 582),
};

void _palette({required bool light}) {
  AethThemeSync.palette = AethPal.build(
    light: light,
    tones: AethThemeSync.accent,
  );
  AethThemeSync.light = light;
  AethThemeSync.changes.notify();
}

Widget _framed(
  Widget child, {
  String locale = 'fa',
  MotionStyle Function()? motion,
}) => MaterialApp(
  // tk: the app's own tk seam lives in app.dart (private delegates);
  // here the frame reads the tk locale through an override below an
  // English MaterialApp — AppStrings resolves from the locale alone.
  locale: Locale(locale == 'tk' ? 'en' : locale),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  builder: (context, c) {
    final frame = DesktopFrame(
      enabled: true,
      chrome: true,
      motionStyleOf: motion,
      child: c!,
    );
    return locale == 'tk'
        ? Localizations.override(
            context: context,
            locale: const Locale('tk'),
            child: frame,
          )
        : frame;
  },
  home: child,
);

void _size(WidgetTester t, Size s, {double dpr = 1.0}) {
  t.view.physicalSize = s * dpr;
  t.view.devicePixelRatio = dpr;
  addTearDown(t.view.reset);
}

/// Records every call the bar makes on aethone/window_chrome.
List<MethodCall> _recordChannel() {
  final calls = <MethodCall>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(WindowChromeChannel.channel, (call) async {
    calls.add(call);
    return call.method == 'hideToTray' ? true : null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(WindowChromeChannel.channel, null),
  );
  return calls;
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Finder _button(WindowChromeAction a) =>
    find.byKey(ValueKey('window-chrome-${a.name}'));

void main() {
  tearDown(() => _palette(light: false));

  group('r32 caption geometry (the native hit test input)', () {
    test('payload is physical px: bar height + each button rect', () {
      final p = WindowChromeBar.captionPayload(
        height: 32,
        buttons: const [Rect.fromLTWH(280, 3, 38, 26)],
        devicePixelRatio: 1.5,
      );
      expect(p['height'], 48);
      expect(p['exclude'], [
        [420, 5, 477, 44],
      ]);
    });

    test('the Dart bar height is the runner constant', () {
      final h = File('windows/runner/window_chrome_windows.h')
          .readAsStringSync();
      expect(
        RegExp(r'kCaptionHeightLogical = (\d+);').firstMatch(h)!.group(1),
        '${_bar.toInt()}',
      );
    });

    test(
      'the runner answers every method the bar calls; quit is the real '
      'exit (cleanup first), Win11 DWM corners with a Win10 region fallback',
      () {
        final cpp = File('windows/runner/window_chrome_windows.cpp')
            .readAsStringSync();
        for (final m in [
          'minimize',
          'hideToTray',
          'quit',
          'close',
          'setCaption',
          'setDark',
        ]) {
          expect(cpp, contains('name == "$m"'), reason: m);
        }
        final quit = cpp.substring(cpp.indexOf('name == "quit"'));
        expect(
          quit.indexOf('ShutdownCleanup()') < quit.indexOf('QuitFromTray()'),
          isTrue,
        );
        expect(cpp, contains('DWMWA_WINDOW_CORNER_PREFERENCE'));
        expect(cpp, contains('CreateRoundRectRgn'));
        expect(cpp, contains('WM_NCCALCSIZE'));
        expect(cpp, contains('HTCAPTION'));
      },
    );
  });

  group('r32 the bar inside DesktopFrame', () {
    testWidgets('full width on top; the app gets the area below it', (t) async {
      _size(t, const Size(362, 820));
      Size? seen;
      await t.pumpWidget(
        _framed(
          Builder(
            builder: (context) {
              seen = MediaQuery.sizeOf(context);
              return const SizedBox.expand();
            },
          ),
        ),
      );
      final bar = t.getRect(find.byKey(const ValueKey('window-chrome-bar')));
      expect(bar, const Rect.fromLTWH(0, 0, 362, _bar));
      // The default window: content at the design aspect — no gutters.
      expect(seen!.height, closeTo(820 - _bar, 1e-6));
      expect(seen!.width, closeTo(362, 1.5));
      expect(seen!.width / seen!.height, closeTo(_aspect, 0.003));
    });

    testWidgets('maximised: the bar spans the window, the app is letterboxed '
        'below it', (t) async {
      _size(t, const Size(1920, 1009));
      Size? seen;
      await t.pumpWidget(
        _framed(
          Builder(
            builder: (context) {
              seen = MediaQuery.sizeOf(context);
              return const SizedBox.expand();
            },
          ),
        ),
      );
      expect(
        t.getSize(find.byKey(const ValueKey('window-chrome-bar'))),
        const Size(1920, _bar),
      );
      expect(seen!.height, closeTo(1009 - _bar, 1e-6));
      expect(seen!.width, closeTo((1009 - _bar) * _aspect, 1e-6));
    });

    testWidgets('chrome off by default off the Windows runner (tests, '
        'Android, Linux keep their own decorations)', (t) async {
      _size(t, const Size(362, 820));
      for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
        debugDefaultTargetPlatformOverride = platform;
        await t.pumpWidget(
          MaterialApp(
            builder: (context, c) => DesktopFrame(child: c!),
            home: const SizedBox.expand(),
          ),
        );
        expect(find.byType(WindowChromeBar), findsNothing);
        debugDefaultTargetPlatformOverride = null;
      }
      expect(DesktopFrame.chromeOnRunner, isFalse);
    });

    testWidgets('the default window keeps ONE tree while the user drags '
        'across the design aspect (no re-parenting)', (t) async {
      _size(t, const Size(362, 820));
      final key = GlobalKey<_ProbeState>();
      await t.pumpWidget(_framed(_Probe(key: key)));
      final state = key.currentState;
      t.view.physicalSize = const Size(600, 820);
      await t.pump();
      t.view.physicalSize = const Size(362, 820);
      await t.pump();
      expect(identical(key.currentState, state), isTrue);
      expect(state!.inits, 1);
    });
  });

  group('r32 direction, strings, tooltips', () {
    testWidgets('LTR: close is the right-most control; RTL (fa) mirrors it '
        'to the far left', (t) async {
      _size(t, const Size(362, 820));
      await t.pumpWidget(_framed(const SizedBox.expand(), locale: 'en'));
      final minL = t.getRect(_button(WindowChromeAction.minimize));
      final trayL = t.getRect(_button(WindowChromeAction.tray));
      final closeL = t.getRect(_button(WindowChromeAction.close));
      expect(minL.left < trayL.left && trayL.left < closeL.left, isTrue);
      expect(closeL.right, closeTo(362 - 4, 0.5));

      await t.pumpWidget(_framed(const SizedBox.expand(), locale: 'fa'));
      await t.pump();
      final minR = t.getRect(_button(WindowChromeAction.minimize));
      final trayR = t.getRect(_button(WindowChromeAction.tray));
      final closeR = t.getRect(_button(WindowChromeAction.close));
      expect(closeR.left < trayR.left && trayR.left < minR.left, isTrue);
      expect(closeR.left, closeTo(4, 0.5));
    });

    for (final lang in ['fa', 'en', 'ru', 'zh', 'tk']) {
      testWidgets('tooltips are localized — $lang', (t) async {
        final semantics = t.ensureSemantics();
        _size(t, const Size(362, 820));
        await t.pumpWidget(_framed(const SizedBox.expand(), locale: lang));
        final s = AppStrings.forLocale(lang);
        final labels = {
          WindowChromeAction.minimize: s.windowMinimize,
          WindowChromeAction.tray: s.windowHideToTray,
          WindowChromeAction.close: s.windowClose,
        };
        for (final e in labels.entries) {
          final text = e.value;
          expect(text.trim(), isNotEmpty);
          expect(find.byTooltip(text), findsOneWidget, reason: '$lang: $text');
          expect(
            t.getSemantics(_button(e.key)),
            isSemantics(label: text, isButton: true, hasTapAction: true),
          );
        }
        expect({s.windowMinimize, s.windowHideToTray, s.windowClose}.length, 3);
        semantics.dispose();
      });
    }

    testWidgets('a hovered control shows its tooltip (the bar owns an '
        'overlay above the navigator)', (t) async {
      _size(t, const Size(362, 820));
      await t.pumpWidget(_framed(const SizedBox.expand(), locale: 'fa'));
      final g = await t.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(g.removePointer);
      await g.addPointer(location: Offset.zero);
      await g.moveTo(t.getCenter(_button(WindowChromeAction.tray)));
      await t.pump(const Duration(milliseconds: 900));
      expect(t.takeException(), isNull);
      expect(find.text('رفتن به سینی سیستم'), findsOneWidget);
      await g.moveTo(const Offset(180, 400));
      await t.pump(const Duration(seconds: 1));
    });
  });

  group('r32 the controls drive the runner', () {
    testWidgets('minimise / tray / close → their channel calls; caption + '
        'theme reported (no bridge: close posts WM_CLOSE)', (t) async {
      final calls = _recordChannel();
      _size(t, const Size(362, 820), dpr: 1.25);
      _palette(light: true);
      await t.pumpWidget(_framed(const SizedBox.expand(), locale: 'en'));
      await t.pump();

      final caption = calls.lastWhere((c) => c.method == 'setCaption');
      final args = caption.arguments as Map;
      expect(args['height'], 40); // 32 logical @125 %
      final ex = (args['exclude'] as List).cast<List>();
      expect(ex, hasLength(3));
      final close = t.getRect(_button(WindowChromeAction.close));
      expect(ex.any((r) => r[2] == (close.right * 1.25).round()), isTrue);
      expect(calls.where((c) => c.method == 'setDark').last.arguments, isFalse);

      calls.clear();
      await t.tap(_button(WindowChromeAction.minimize));
      await t.tap(_button(WindowChromeAction.tray));
      await t.tap(_button(WindowChromeAction.close));
      await t.pump();
      expect(calls.map((c) => c.method).where((m) => m != 'setCaption'), [
        'minimize',
        'hideToTray',
        'close',
      ]);
    });

    // r33 (owner, item 1) — the custom X follows the General-settings close
    // pick EXACTLY like the native close path: it runs the bridge's own
    // decision (remembered tray / quit, else the ask-dialog) and never
    // calls the runner's explicit `quit`.
    for (final pick in CloseBehavior.values) {
      testWidgets('r33: the X follows the close setting — ${pick.name}',
          (t) async {
        final chrome = _recordChannel();
        final engine = <MethodCall>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const engineChannel = MethodChannel('aethone/engine');
        messenger.setMockMethodCallHandler(engineChannel, (call) async {
          engine.add(call);
          return null;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(engineChannel, null),
        );
        var flushed = 0;
        final store = ConnectionStore(engine: _Engine())
          ..setCloseBehavior(pick);
        final bridge = DesktopWindowBridge(
          store,
          beforeQuit: () async => flushed++,
        );
        WindowChromeBar.onCloseRequested = bridge.debugCloseRequested;
        addTearDown(() => WindowChromeBar.onCloseRequested = null);

        _size(t, const Size(362, 820));
        await t.pumpWidget(_framed(const SizedBox.expand(), locale: 'en'));
        await t.pump();
        chrome.clear();
        await t.tap(_button(WindowChromeAction.close));
        await t.pump();

        // Never the old direct quit on the chrome channel.
        expect(chrome.map((c) => c.method), isNot(contains('quit')));
        switch (pick) {
          case CloseBehavior.tray:
            expect(engine.map((c) => c.method), ['window.hide']);
            expect(flushed, 0);
          case CloseBehavior.close:
            expect(engine.map((c) => c.method), ['window.quit']);
            expect(flushed, 1, reason: 'settings flushed before the quit');
          case CloseBehavior.ask:
            // The ask-dialog opens (no root navigator in this harness →
            // the bridge waits for the next click: nothing is sent).
            expect(engine, isEmpty);
        }
      });
    }

    testWidgets('the caption is re-reported when the language flips the '
        'buttons to the other side', (t) async {
      final calls = _recordChannel();
      _size(t, const Size(362, 820));
      await t.pumpWidget(_framed(const SizedBox.expand(), locale: 'en'));
      await t.pump();
      final en = calls.lastWhere((c) => c.method == 'setCaption').arguments;
      await t.pumpWidget(_framed(const SizedBox.expand(), locale: 'fa'));
      await t.pump();
      await t.pump();
      final fa = calls.lastWhere((c) => c.method == 'setCaption').arguments;
      expect(fa.toString() == en.toString(), isFalse);
      final faEx = ((fa as Map)['exclude'] as List).cast<List>();
      expect(faEx.every((r) => (r[2] as int) < 181), isTrue);
    });

    testWidgets('no runner (tests / Android): taps are harmless', (t) async {
      _size(t, const Size(362, 820));
      await t.pumpWidget(_framed(const SizedBox.expand()));
      await t.tap(_button(WindowChromeAction.close));
      await t.pump();
      expect(t.takeException(), isNull);
    });
  });

  group('r32 look: light/dark, hover, inactive, motion', () {
    for (final light in [false, true]) {
      testWidgets(
        'the bar wears the page background — ${light ? 'light' : 'dark'}',
        (t) async {
          _palette(light: light);
          _size(t, const Size(362, 820));
          await t.pumpWidget(_framed(const SizedBox.expand()));
          final bar = t.widget<Container>(
            find.byKey(const ValueKey('window-chrome-bar')),
          );
          expect(bar.color, AethColors.bgScreen);
        },
      );
    }

    // r33 (owner, item 6) — no app logo and no app name in the bar: only
    // the drag area and the three controls.
    testWidgets('r33: no logo, no title in the bar', (t) async {
      _size(t, const Size(362, 820));
      await t.pumpWidget(_framed(const SizedBox.expand(), locale: 'en'));
      final bar = find.byKey(const ValueKey('window-chrome-bar'));
      expect(find.byKey(const ValueKey('window-chrome-title')), findsNothing);
      expect(
        find.descendant(of: bar, matching: find.text('AETHONE')),
        findsNothing,
      );
      expect(
        find.descendant(of: bar, matching: find.byType(BrandSvg)),
        findsNothing,
      );
      for (final a in WindowChromeAction.values) {
        expect(_button(a), findsOneWidget);
      }
    });

    testWidgets('app.dart wires the app motion style into the frame', (
      t,
    ) async {
      final src = File('lib/app.dart').readAsStringSync();
      expect(
        src,
        contains(
          'motionStyleOf: () => widget.store.effectiveMotionStyle(context)',
        ),
      );
    });

    testWidgets('close hover turns the app red; no shadow on any control', (
      t,
    ) async {
      _size(t, const Size(362, 820));
      await t.pumpWidget(_framed(const SizedBox.expand(), locale: 'en'));
      final g = await t.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(g.removePointer);
      await g.addPointer(location: Offset.zero);
      await g.moveTo(t.getCenter(_button(WindowChromeAction.close)));
      await t.pump(const Duration(milliseconds: 300));
      for (final a in WindowChromeAction.values) {
        final box = t.widget<AnimatedContainer>(_button(a));
        final d = box.decoration! as BoxDecoration;
        expect(d.boxShadow, isNull);
        expect(d.borderRadius, isNotNull);
        if (a == WindowChromeAction.close) {
          expect(d.color, AethColors.statusDisconnected);
        }
      }
      await g.moveTo(const Offset(180, 400));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('an inactive window dims the controls (onWindowState)',
        (t) async {
      _size(t, const Size(362, 820));
      await t.pumpWidget(_framed(const SizedBox.expand()));
      CustomPainter glyph() => t
          .widget<CustomPaint>(
            find.byKey(const ValueKey('window-chrome-glyph-minimize')),
          )
          .painter!;
      final before = glyph();
      Future<void> send(bool active) async {
        await t.binding.defaultBinaryMessenger.handlePlatformMessage(
          WindowChromeChannel.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('onWindowState', {'active': active, 'maximized': false}),
          ),
          (_) {},
        );
        await t.pump();
      }

      await send(false);
      final inactive = glyph();
      expect(inactive.shouldRepaint(before), isTrue);
      await send(true);
      expect(glyph().shouldRepaint(before), isFalse);
    });

    testWidgets('animations off → the hover wash is an instant cut', (t) async {
      _size(t, const Size(362, 820));
      await t.pumpWidget(
        _framed(const SizedBox.expand(), motion: () => MotionStyle.off),
      );
      for (final a in WindowChromeAction.values) {
        expect(t.widget<AnimatedContainer>(_button(a)).duration, Duration.zero);
      }
      await t.pumpWidget(
        _framed(const SizedBox.expand(), motion: () => MotionStyle.standard),
      );
      expect(
        t.widget<AnimatedContainer>(_button(WindowChromeAction.close)).duration,
        greaterThan(Duration.zero),
      );
    });

    testWidgets('platform reduce-motion with no app style wired → off', (
      t,
    ) async {
      _size(t, const Size(362, 820));
      // The bar's own fallback (no motionStyleOf wired): MotionScope +
      // the platform's reduce-motion flag.
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(362, 820),
              disableAnimations: true,
            ),
            child: Overlay.wrap(child: const WindowChromeBar()),
          ),
        ),
      );
      expect(
        t.widget<AnimatedContainer>(_button(WindowChromeAction.close)).duration,
        Duration.zero,
      );
    });
  });

  group('r32 every main page below the bar at the Windows sizes', () {
    final map = WorldMapData.parse(
      ByteData.sublistView(File('assets/map/world_50m.bin').readAsBytesSync()),
    );
    for (final entry in _clients.entries) {
      testWidgets('speed test — ${entry.key}', (t) async {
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
        final button = t.getRect(find.byKey(const ValueKey('speed-start')));
        expect(button.top, greaterThanOrEqualTo(_bar));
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

      testWidgets('settings — ${entry.key}', (t) async {
        _size(t, entry.value);
        final store = ConnectionStore(engine: _Engine());
        await t.pumpWidget(_framed(SettingsScreen(store: store), locale: 'en'));
        await _settle(t);
        expect(t.takeException(), isNull);
      });
    }
  });
}

class _Probe extends StatefulWidget {
  const _Probe({super.key});
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  int inits = 0;
  @override
  void initState() {
    super.initState();
    inits++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
