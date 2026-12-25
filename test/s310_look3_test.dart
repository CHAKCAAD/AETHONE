// S3.10 — Psiphon view (look 3): item 11 (the slide follows the mouse
// wheel). Host widget tests; device behaviour is NOT TESTED here.
library;

import 'dart:async';
import 'dart:io';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/app_assets.dart' show ProtocolId;
import 'package:aethone/core/fx/github_spark.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/map/home_map_layer.dart';
import 'package:aethone/features/home/map/ip_location_provider.dart';
import 'package:aethone/features/home/map/world_map_data.dart';
import 'package:aethone/features/home/widgets/glow_pill.dart'
    show SpeedTestButton;
import 'package:aethone/features/home/widgets/look_three.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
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

Widget _booth(Widget child) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 300, child: child),
        ),
      ),
    );

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

class _Calls {
  int connect = 0;
  int disconnect = 0;
}

Future<_Calls> _pumpSlide(WidgetTester t, VpnState state,
    {MotionStyle style = MotionStyle.standard}) async {
  final c = _Calls();
  await t.pumpWidget(_booth(Look3Slide(
    state: state,
    style: style,
    onConnect: () => c.connect++,
    onDisconnect: () => c.disconnect++,
  )));
  await t.pumpAndSettle();
  return c;
}

final _slide = find.byKey(const ValueKey('look3-slide'));
final _knob = find.byKey(const ValueKey('look3-knob'));

Future<void> _wheel(WidgetTester t, Offset delta, {int times = 1}) async {
  final p = TestPointer(1, PointerDeviceKind.mouse);
  final at = t.getCenter(_slide);
  await t.sendEventToBinding(p.hover(at));
  for (var i = 0; i < times; i++) {
    await t.sendEventToBinding(p.scroll(delta));
    await t.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  group('item 11 — the slide follows the mouse wheel', () {
    testWidgets('off: wheel down all the way connects once', (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, 60));
      // the knob moved toward the left (the connect end)
      expect(t.getTopLeft(_knob).dx, lessThan(x0));
      expect(c.connect, 0, reason: 'a partial wheel does not act yet');
      await _wheel(t, const Offset(0, 120), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect, 1);
      expect(c.disconnect, 0);
    });

    testWidgets('off: a short wheel springs back when the wheel goes quiet',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, 40));
      expect(t.getTopLeft(_knob).dx, lessThan(x0));
      await t.pump(look3WheelSettle + const Duration(milliseconds: 20));
      await t.pumpAndSettle();
      expect(c.connect, 0);
      expect(t.getTopLeft(_knob).dx, moreOrLessEquals(x0, epsilon: 0.5));
    });

    testWidgets('off: wheel UP does nothing (knob already at rest)',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, -200), times: 3);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect, 0);
      expect(t.getTopLeft(_knob).dx, moreOrLessEquals(x0, epsilon: 0.5));
    });

    testWidgets('sideways wheel (shift+wheel / tilt) toward the far end acts',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      await _wheel(t, const Offset(-150, 0), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect, 1);
    });

    // S3.11 item 8 — wheel DOWN connects, wheel UP disconnects
    testWidgets('connected: wheel UP disconnects, once', (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.connected);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, -60));
      expect(t.getTopLeft(_knob).dx, greaterThan(x0));
      // one long spin: acts once, the rest of the burst is swallowed
      await _wheel(t, const Offset(0, -150), times: 10);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.disconnect, 1);
      expect(c.connect, 0);
    });

    testWidgets('connected: wheel DOWN does nothing', (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.connected);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, 200), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect + c.disconnect, 0);
      expect(t.getTopLeft(_knob).dx, moreOrLessEquals(x0, epsilon: 0.5));
    });

    testWidgets('connecting: wheel UP cancels (disconnect), wheel DOWN does nothing', (t) async {
      _phone(t);
      var c = await _pumpSlide(t, VpnState.connecting);
      await _wheel(t, const Offset(0, 200), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect + c.disconnect, 0);
      await t.pumpWidget(const SizedBox());
      c = await _pumpSlide(t, VpnState.connecting);
      await _wheel(t, const Offset(0, -200), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.disconnect, 1);
      expect(c.connect, 0);
    });

    testWidgets('off: one long wheel-down spin connects exactly once', (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      await _wheel(t, const Offset(0, 120), times: 12);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect, 1);
      expect(c.disconnect, 0);
    });

    testWidgets('disconnecting: the wheel is locked like the drag',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnecting);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, 200), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect + c.disconnect, 0);
      expect(t.getTopLeft(_knob).dx, moreOrLessEquals(x0, epsilon: 0.5));
    });

    testWidgets('motion off: the knob still lands without animation',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected,
          style: MotionStyle.off);
      await _wheel(t, const Offset(0, 200), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect, 1);
    });

    testWidgets('drag still works (unchanged)', (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      await t.drag(_slide, const Offset(-400, 0));
      await t.pumpAndSettle();
      expect(c.connect, 1);
    });
  });

  group('item 10 — the proxy address never overlaps (every look, sizes)', () {
    final map = WorldMapData.parse(
      ByteData.sublistView(File('assets/map/world_50m.bin').readAsBytesSync()),
    );
    const others = [
      'home-map-city',
      'look3-orb',
      'look3-stat-down',
      'look3-stat-up',
      'look3-slide',
      'look3-protocol',
    ];
    for (final look in HomeLook.values) {
      // S3.11 item 7: the Windows window too (runner main.cpp opens it at
      // 420x820; the client area under the title bar, and a resized one)
      for (final (w, h) in [(402.0, 700.0), (402.0, 874.0), (402.0, 1000.0), (420.0, 780.0), (520.0, 960.0)]) {
        testWidgets('${look.name} @${w.toInt()}x${h.toInt()}', (t) async {
          t.view.physicalSize = Size(w, h);
          t.view.devicePixelRatio = 1.0;
          addTearDown(t.view.reset);
          final engine = _Engine();
          final store = ConnectionStore(engine: engine)
            ..homeLook = look
            ..animationsEnabled = false
            ..setConnectionMode(ConnectionMode.proxy);
          await t.pumpWidget(MaterialApp(
            locale: const Locale('fa'),
            supportedLocales: AethoneApp.supportedLocales,
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: HomeScreen(
                store: store, mapData: map, locationProvider: _Loc()),
          ));
          await t.pump(const Duration(milliseconds: 500));
          unawaited(store.connect());
          engine.c.add(const EngineStateChanged(VpnState.connecting));
          engine.c.add(const EngineEndpointChanged(ProxyEndpoint(
              modeId: ProtocolId.auto,
              host: '127.0.0.1',
              port: 1819,
              supportsUdp: false,
              isReady: true)));
          engine.c.add(
              EngineExitLocationResolved(ExitLocation.fromCloudflareColo('FRA')!));
          engine.c.add(const EngineStateChanged(VpnState.connected));
          for (var i = 0; i < 8; i++) {
            await t.pump(const Duration(milliseconds: 250));
          }
          final chip = find.byKey(const ValueKey('proxy-address-chip'));
          expect(chip, findsOneWidget);
          final r = t.getRect(chip);
          // inside the screen
          expect(r.top, greaterThanOrEqualTo(0));
          expect(r.bottom, lessThanOrEqualTo(h));
          var checked = 0;
          for (final k in others) {
            for (final e in find.byKey(ValueKey(k)).evaluate()) {
              final o = t.getRect(find.byWidget(e.widget).first);
              checked++;
              expect(r.overlaps(o), isFalse,
                  reason: 'chip $r overlaps $k $o (${look.name}, h=$h)');
            }
          }
          for (final e in find.byType(SpeedTestButton).evaluate()) {
            final o = t.getRect(find.byWidget(e.widget).first);
            checked++;
            expect(r.overlaps(o), isFalse,
                reason: 'chip $r overlaps speed button $o');
          }
          expect(checked, greaterThan(0));
          if (look == HomeLook.psiphon) {
            final orb = t.getRect(find.byKey(const ValueKey('look3-orb')));
            final speed = t.getRect(find.byType(SpeedTestButton).first);
            // under the orb, above the speed-test button
            expect(r.top, greaterThanOrEqualTo(orb.bottom));
            expect(r.bottom, lessThanOrEqualTo(speed.top));
            // S3.11 item 7 — exactly halfway (±2 px) between the orb's
            // bottom and the speed button's top, horizontally centred
            // S3.11 item 9 — proxy mode: the city tag sits higher by the
            // proxy lift, with clear air to the orb and the chip
            final sc = w / 402;
            final city = t.getRect(find.byKey(const ValueKey('home-map-city')));
            expect(city.top,
                moreOrLessEquals(h * HomeMapLayer.anchor.dy - 40 * sc - look3ProxyCityLift * sc, epsilon: 0.6));
            expect(orb.top - city.bottom, greaterThanOrEqualTo(12 * sc), reason: 'city $city vs orb $orb');
            expect(r.top - city.bottom, greaterThanOrEqualTo(12 * sc));
            expect(city.top, greaterThanOrEqualTo(0));
            final above = r.top - orb.bottom;
            final below = speed.top - r.bottom;
            expect((above - below).abs(), lessThanOrEqualTo(2),
                reason: 'gap above $above vs below $below (h=$h)');
            expect((r.center.dx - w / 2).abs(), lessThanOrEqualTo(2));
            expect((r.center.dx - orb.center.dx).abs(), lessThanOrEqualTo(2));
          }
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 1));
        });
      }
    }
  });

  group('S3.11 item 9 — the city tag moves ONLY in proxy mode', () {
    final map = WorldMapData.parse(
      ByteData.sublistView(File('assets/map/world_50m.bin').readAsBytesSync()),
    );
    for (final (w, h) in [(402.0, 700.0), (402.0, 874.0), (402.0, 1000.0), (420.0, 780.0)]) {
      testWidgets('tunnel mode @${w.toInt()}x${h.toInt()}: the tag keeps its spot', (t) async {
        t.view.physicalSize = Size(w, h);
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        final engine = _Engine();
        final store = ConnectionStore(engine: engine)
          ..homeLook = HomeLook.psiphon
          ..animationsEnabled = false
          ..setConnectionMode(ConnectionMode.tunnel);
        await t.pumpWidget(MaterialApp(
          locale: const Locale('fa'),
          supportedLocales: AethoneApp.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: HomeScreen(store: store, mapData: map, locationProvider: _Loc()),
        ));
        await t.pump(const Duration(milliseconds: 500));
        unawaited(store.connect());
        engine.c.add(const EngineStateChanged(VpnState.connecting));
        engine.c.add(EngineExitLocationResolved(ExitLocation.fromCloudflareColo('FRA')!));
        engine.c.add(const EngineStateChanged(VpnState.connected));
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 250));
        }
        expect(store.visibleProxyAddress, isNull);
        expect(find.byKey(const ValueKey('proxy-address-chip')), findsNothing);
        final sc = w / 402;
        final city = t.getRect(find.byKey(const ValueKey('home-map-city')));
        // the pre-S3.11 spot: 14 px + the 26 px tag above the marker
        expect(city.top, moreOrLessEquals(h * HomeMapLayer.anchor.dy - 40 * sc, epsilon: 0.6));
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      });
    }
  });

  group('item 17 — the landing sparks (wider, longer, look 3 behind the orb)',
      () {
    test('longer: every style runs ×2.4 its celebration slot; off = none',
        () {
      expect(GitHubSparkBurst.tempo, 2.4);
      expect(GitHubSparkBurst.durationFor(MotionStyle.standard),
          const Duration(milliseconds: 2280));
      for (final st in MotionStyle.values) {
        final d = GitHubSparkBurst.durationFor(st);
        if (st == MotionStyle.off) {
          expect(d, Duration.zero);
        } else {
          // longer than the old ×1.5
          expect(d.inMilliseconds,
              greaterThan((st.recipe.celebrationMs * 1.5).round()));
        }
      }
    });

    test('wider: the default family reaches further than round 24', () {
      const b = GitHubSparkBurst(
          state: VpnState.disconnected,
          style: MotionStyle.standard,
          size: 100);
      expect(b.quantity, greaterThan(34));
      expect(b.reachMin, greaterThan(0.95));
      expect(b.reachMax, greaterThan(2.0));
      expect(b.birth, 0);
    });

    Future<(_Engine, ConnectionStore)> pumpHome(WidgetTester t,
        {bool osReduce = false, bool appAnimations = true}) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final engine = _Engine();
      final store = ConnectionStore(engine: engine)
        ..homeLook = HomeLook.psiphon
        ..animationsEnabled = appAnimations;
      await t.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AethoneApp.supportedLocales,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: osReduce),
          child: child!,
        ),
        home: HomeScreen(store: store),
      ));
      await t.pump(const Duration(milliseconds: 500));
      unawaited(store.connect());
      engine.c.add(const EngineStateChanged(VpnState.connecting));
      await t.pump();
      await t.pump();
      engine.c.add(const EngineStateChanged(VpnState.connected));
      await t.pump();
      await t.pump();
      return (engine, store);
    }

    final sparkPaint = find.descendant(
      of: find.byKey(const ValueKey('look3-spark')),
      matching: find.byType(CustomPaint),
    );

    testWidgets('look 3: the edge fires the burst BEHIND the orb, once',
        (t) async {
      await pumpHome(t);
      expect(find.byKey(const ValueKey('look3-spark')), findsOneWidget);
      expect(sparkPaint, findsOneWidget);
      final burst = t.widget<GitHubSparkBurst>(
          find.byKey(const ValueKey('look3-spark')));
      expect(burst.birth, greaterThan(0));
      // born under the orb: birth radius inside the orb's radius
      final orb = t.getRect(find.byKey(const ValueKey('look3-orb')));
      expect(burst.size / 2 * burst.birth, lessThan(orb.width / 2));
      // and flies past the rim
      expect(burst.size / 2 * burst.reachMin, greaterThan(orb.width / 2));
      // paint order: the spark's branch comes BEFORE the orb's in the
      // shared Stack (drawn first = behind).
      final stack = find
          .ancestor(
              of: find.byKey(const ValueKey('look3-orb')),
              matching: find.byType(Stack))
          .evaluate()
          .firstWhere((e) => find
              .descendant(
                  of: find.byWidget(e.widget),
                  matching: find.byKey(const ValueKey('look3-spark')))
              .evaluate()
              .isNotEmpty);
      final kids = (stack.widget as Stack).children;
      int indexOf(Key k) => kids.indexWhere((w) => find
          .descendant(of: find.byWidget(w), matching: find.byKey(k))
          .evaluate()
          .isNotEmpty);
      final iSpark = indexOf(const ValueKey('look3-spark'));
      final iOrb = indexOf(const ValueKey('look3-orb'));
      expect(iSpark, greaterThanOrEqualTo(0));
      expect(iSpark, lessThan(iOrb));
      // still in flight past the old 1425 ms (longer now)
      await t.pump(const Duration(milliseconds: 1600));
      expect(sparkPaint, findsOneWidget);
      await t.pump(const Duration(milliseconds: 800));
      await t.pump(const Duration(milliseconds: 50));
      expect(sparkPaint, findsNothing, reason: 'one-shot, nothing loops');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('OS reduce-motion: no burst', (t) async {
      await pumpHome(t, osReduce: true);
      expect(sparkPaint, findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('app animations off: no burst', (t) async {
      await pumpHome(t, appAnimations: false);
      expect(sparkPaint, findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });
}
