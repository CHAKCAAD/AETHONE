/// Home Look 2 — the in-button connection duration: lifecycle (starts only
/// on connected, survives reconnecting, resets on termination/failure),
/// timestamp-based elapsed (no drift after suspension), formatting (long
/// sessions), the per-second update, and Look 1 untouched.
library;

import 'dart:async';

import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/session_clock.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/widgets/connection_timer.dart';
import 'package:aethone/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class ScriptedEngine implements EngineAdapter {
  final StreamController<EngineEvent> _controller =
      StreamController<EngineEvent>.broadcast();
  void emit(EngineEvent e) => _controller.add(e);
  @override
  Stream<EngineEvent> get events => _controller.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

/// A manually advanced wall clock.
class FakeClock {
  DateTime t = DateTime(2026, 12, 7, 10, 0, 0);
  DateTime now() => t;
  void advance(Duration d) => t = t.add(d);
}

void main() {
  group('ConnectionSessionClock (pure lifecycle)', () {
    test('starts only on connected', () {
      final c = FakeClock();
      final clock = ConnectionSessionClock(now: c.now);
      clock.onTransition(VpnState.disconnected, VpnState.starting);
      expect(clock.start, isNull);
      clock.onTransition(VpnState.starting, VpnState.waitingForPermissions);
      expect(clock.start, isNull);
      clock.onTransition(VpnState.waitingForPermissions, VpnState.connecting);
      expect(clock.start, isNull);
      c.advance(const Duration(seconds: 7));
      clock.onTransition(VpnState.connecting, VpnState.connected);
      expect(clock.start, c.t);
      c.advance(const Duration(minutes: 5, seconds: 42));
      expect(clock.elapsed(), const Duration(minutes: 5, seconds: 42));
    });

    test('reconnecting → connecting → connected keeps the original start', () {
      final c = FakeClock();
      final clock = ConnectionSessionClock(now: c.now);
      clock.onTransition(VpnState.connecting, VpnState.connected);
      final start = c.t;
      c.advance(const Duration(minutes: 3));
      clock.onTransition(VpnState.connected, VpnState.reconnecting);
      expect(clock.start, start);
      expect(clock.recovering, isTrue);
      c.advance(const Duration(seconds: 20));
      clock.onTransition(VpnState.reconnecting, VpnState.connecting);
      expect(clock.start, start);
      clock.onTransition(VpnState.connecting, VpnState.connected);
      expect(clock.start, start);
      expect(clock.elapsed(), const Duration(minutes: 3, seconds: 20));
    });

    test('termination and failure reset the session', () {
      for (final end in [VpnState.disconnecting, VpnState.failed]) {
        final c = FakeClock();
        final clock = ConnectionSessionClock(now: c.now);
        clock.onTransition(VpnState.connecting, VpnState.connected);
        c.advance(const Duration(minutes: 1));
        clock.onTransition(VpnState.connected, end);
        expect(clock.start, isNull, reason: '$end');
        expect(clock.elapsed(), Duration.zero);
      }
      // a failure DURING the reconnect also ends it
      final c = FakeClock();
      final clock = ConnectionSessionClock(now: c.now);
      clock.onTransition(VpnState.connecting, VpnState.connected);
      clock.onTransition(VpnState.connected, VpnState.reconnecting);
      clock.onTransition(VpnState.reconnecting, VpnState.failed);
      expect(clock.start, isNull);
      // and a retry from failed starts a NEW session on its own connected
      clock.onTransition(VpnState.failed, VpnState.connecting);
      expect(clock.start, isNull);
      c.advance(const Duration(seconds: 30));
      clock.onTransition(VpnState.connecting, VpnState.connected);
      expect(clock.start, c.t);
    });

    test('elapsed is timestamp-based: no drift across suspension, clamps a '
        'clock moved backwards', () {
      final c = FakeClock();
      final clock = ConnectionSessionClock(now: c.now);
      clock.onTransition(VpnState.connecting, VpnState.connected);
      // 2 h 3 min 4 s in the "background" — no ticks at all
      c.advance(const Duration(hours: 2, minutes: 3, seconds: 4));
      expect(clock.elapsed(), const Duration(hours: 2, minutes: 3, seconds: 4));
      c.t = c.t.subtract(const Duration(days: 1));
      expect(clock.elapsed(), Duration.zero);
    });
  });

  group('the face formatting', () {
    test('minutes/seconds split, minutes never wrap at 60', () {
      expect(ConnectionTimerFace.split(Duration.zero), ('00', '00'));
      expect(
        ConnectionTimerFace.split(const Duration(minutes: 5, seconds: 42)),
        ('05', '42'),
      );
      expect(ConnectionTimerFace.split(const Duration(hours: 2, seconds: 9)), (
        '120',
        '09',
      ));
      expect(ConnectionTimerFace.split(const Duration(hours: 1000)), (
        '60000',
        '00',
      ));
      expect(ConnectionTimerFace.split(const Duration(seconds: -3)), (
        '00',
        '00',
      ));
    });
  });

  group('store integration', () {
    test('the store feeds the clock from real engine edges', () async {
      final c = FakeClock();
      final engine = ScriptedEngine();
      final store = ConnectionStore(engine: engine, clock: c.now);
      unawaited(store.connect());
      await Future<void>.delayed(Duration.zero);
      expect(store.state, VpnState.starting);
      expect(store.sessionStartedAt, isNull);
      engine.emit(const EngineStateChanged(VpnState.connecting));
      await Future<void>.delayed(Duration.zero);
      expect(store.sessionStartedAt, isNull);
      engine.emit(const EngineStateChanged(VpnState.connected));
      await Future<void>.delayed(Duration.zero);
      expect(store.sessionStartedAt, c.t);
      final start = c.t;
      c.advance(const Duration(minutes: 2));
      engine.emit(const EngineHealthProbeFailed());
      await Future<void>.delayed(Duration.zero);
      expect(store.state, VpnState.reconnecting);
      expect(store.sessionStartedAt, start);
      // the adapter's retry leg: reconnecting → connecting → connected
      engine.emit(const EngineStateChanged(VpnState.connecting));
      await Future<void>.delayed(Duration.zero);
      expect(store.sessionStartedAt, start);
      engine.emit(const EngineStateChanged(VpnState.connected));
      await Future<void>.delayed(Duration.zero);
      expect(store.state, VpnState.connected);
      expect(store.sessionStartedAt, start);
      await store.disconnect();
      expect(store.sessionStartedAt, isNull);
    });
  });

  group('Look 2 widget', () {
    Widget booth(ConnectionStore store) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: HomeScreen(store: store),
    );

    Future<(ConnectionStore, ScriptedEngine, FakeClock)> mount(
      WidgetTester tester,
      HomeLook look,
    ) async {
      tester.view.physicalSize = const Size(402, 874);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      AethThemeSync.palette = AethPal.night;
      final c = FakeClock();
      final engine = ScriptedEngine();
      final store = ConnectionStore(engine: engine, clock: c.now)
        ..setHomeLook(look);
      await tester.pumpWidget(booth(store));
      await tester.pump();
      return (store, engine, c);
    }

    testWidgets('no timer before connected; MM over SS once connected; '
        'updates every second; gone after disconnect', (tester) async {
      final (store, engine, c) = await mount(tester, HomeLook.two);
      final timer = find.byKey(const ValueKey('look2-connection-timer'));
      expect(timer, findsNothing);

      unawaited(store.connect());
      await tester.pump();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(timer, findsNothing, reason: 'connecting is not connected');

      engine.emit(const EngineStateChanged(VpnState.connected));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(timer, findsOneWidget);
      expect(find.byKey(const ValueKey('timer-minutes')), findsOneWidget);
      expect(find.byKey(const ValueKey('timer-seconds')), findsOneWidget);
      // numbers only — the unit labels are gone in every language
      expect(find.text('MINUTES'), findsNothing);
      expect(find.text('SECONDS'), findsNothing);
      expect(
        find.descendant(of: timer, matching: find.byType(Text)),
        findsNWidgets(2),
      );
      // minutes stacked ABOVE seconds
      expect(
        tester.getCenter(find.byKey(const ValueKey('timer-minutes'))).dy,
        lessThan(
          tester.getCenter(find.byKey(const ValueKey('timer-seconds'))).dy,
        ),
      );
      // the glyph is gone (no overlap)
      expect(find.byKey(const ValueKey('connect-center-glyph')), findsNothing);

      String secs() => tester
          .widget<Text>(find.byKey(const ValueKey('timer-seconds')))
          .data!;
      String mins() => tester
          .widget<Text>(find.byKey(const ValueKey('timer-minutes')))
          .data!;
      expect(mins(), '00');
      expect(secs(), '00');
      // one second later — the face ticks
      c.advance(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(secs(), '01');
      // 5 min 42 s
      c.advance(const Duration(minutes: 5, seconds: 41));
      await tester.pump(const Duration(seconds: 1));
      expect(mins(), '05');
      expect(secs(), '42');

      // the timer face stays inside the 108 px core
      final core = tester.getSize(timer);
      expect(core.width, lessThanOrEqualTo(110));

      await store.disconnect();
      engine.emit(const EngineStateChanged(VpnState.disconnected));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(timer, findsNothing);
      expect(
        find.byKey(const ValueKey('connect-center-glyph')),
        findsOneWidget,
      );
    });

    testWidgets('reconnecting hides the face but KEEPS the session; '
        'reconnected resumes the original count', (tester) async {
      final (store, engine, c) = await mount(tester, HomeLook.two);
      unawaited(store.connect());
      await tester.pump();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await tester.pump();
      c.advance(const Duration(minutes: 1, seconds: 10));
      engine.emit(const EngineHealthProbeFailed());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(store.state, VpnState.reconnecting);
      expect(
        find.byKey(const ValueKey('look2-connection-timer')),
        findsNothing,
      );
      c.advance(const Duration(seconds: 15));
      engine.emit(const EngineStateChanged(VpnState.connecting));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('look2-connection-timer')),
        findsNothing,
      );
      engine.emit(const EngineStateChanged(VpnState.connected));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('timer-minutes'))).data,
        '01',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('timer-seconds'))).data,
        '25',
      );
      await store.disconnect();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a long session does not overflow the button', (tester) async {
      final (store, engine, c) = await mount(tester, HomeLook.two);
      unawaited(store.connect());
      await tester.pump();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await tester.pump();
      c.advance(const Duration(hours: 250, minutes: 3));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('timer-minutes'))).data,
        '15003',
      );
      final box = tester.getRect(
        find.byKey(const ValueKey('look2-connection-timer')),
      );
      final text = tester.getRect(find.byKey(const ValueKey('timer-minutes')));
      expect(
        box.contains(text.topLeft) && box.contains(text.bottomRight),
        isTrue,
      );
      await store.disconnect();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Look 1 is unchanged — no timer face ever', (tester) async {
      final (store, engine, _) = await mount(tester, HomeLook.one);
      unawaited(store.connect());
      await tester.pump();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(store.state, VpnState.connected);
      expect(find.byType(ConnectionTimerFace), findsNothing);
      await store.disconnect();
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
