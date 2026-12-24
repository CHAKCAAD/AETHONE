// UI polish 12-11 — the home ping readout: ONE automatic sample after the
// session lands (after a warm-up, never the connect-time reading), then
// tap-to-refresh only; no polling, no stale value after a disconnect.
import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _ProbeEngine extends EngineAdapter implements EnginePingProbe {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast();
  final List<int?> answers = [];
  int probes = 0;
  Completer<int?>? pending;

  void emit(EngineEvent e) => _c.add(e);

  @override
  Stream<EngineEvent> get events => _c.stream;

  @override
  Future<void> connect() async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<int?> measurePing() {
    probes++;
    if (answers.isNotEmpty) return Future.value(answers.removeAt(0));
    pending = Completer<int?>();
    return pending!.future;
  }
}

class _PlainEngine extends EngineAdapter {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast();
  void emit(EngineEvent e) => _c.add(e);
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
}

Widget _booth(Widget child) => MaterialApp(
  locale: const Locale('fa'),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: child,
);

// what pumpEventQueue did on the real clock: let the pending microtasks
// AND zero-delay timers run (tester.pump() alone runs no timer) — 1 ms of
// fake time, far below the shortest warm-up used here (10 ms)
Future<void> _flush(WidgetTester t) => t.pump(const Duration(milliseconds: 1));

void main() {
  // S3.8 (flake root cause): these cases used REAL timers — a 40 ms
  // warm-up raced the assertions that follow it, so under the load of the
  // full suite the warm-up could already have fired when the test looked
  // («Expected: warming, Actual: ready»; reproduced locally under CPU
  // load). They now run on the test binding's fake clock: the same
  // warm-ups, waits and expectations, but time moves only when the test
  // pumps it, so the order is exact on any machine.
  group('store — probe engine', () {
    testWidgets('one sample after the warm-up; the stats tick never drives it',
        (tester) async {
      ConnectionStore.pingWarmup = const Duration(milliseconds: 40);
      final engine = _ProbeEngine()..answers.add(88);
      final store = ConnectionStore(engine: engine);
      await store.connect();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      // The connect-time (warm-up) reading is ignored.
      engine.emit(const EngineStatsUpdated(pingMs: 900));
      await _flush(tester);
      expect(store.pingReadout, PingReadout.warming);
      expect(store.pingMs, isNull);
      expect(engine.probes, 0);

      await tester.pump(const Duration(milliseconds: 80));
      expect(engine.probes, 1);
      expect(store.pingMs, 88);
      expect(store.pingReadout, PingReadout.ready);

      // Later ticks change nothing.
      engine.emit(const EngineStatsUpdated(pingMs: 12, downBytes: 5));
      await tester.pump(const Duration(milliseconds: 80));
      expect(store.pingMs, 88);
      expect(engine.probes, 1);

      // A tap: exactly one more sample; the old value stays meanwhile.
      store.refreshPing();
      expect(store.pingReadout, PingReadout.measuring);
      expect(store.pingMs, 88);
      store.refreshPing(); // a second tap while measuring is ignored
      await _flush(tester);
      expect(engine.probes, 2);
      engine.pending!.complete(61);
      await _flush(tester);
      expect(store.pingMs, 61);
      expect(store.pingReadout, PingReadout.ready);

      // A failed refresh keeps the last real value.
      engine.answers.add(null);
      store.refreshPing();
      await _flush(tester);
      expect(store.pingMs, 61);
      expect(store.pingReadout, PingReadout.ready);

      // Disconnect: no stale value.
      engine.emit(const EngineStateChanged(VpnState.disconnecting));
      engine.emit(const EngineStateChanged(VpnState.disconnected));
      await _flush(tester);
      expect(store.pingMs, isNull);
      expect(store.pingReadout, PingReadout.idle);
      expect(store.canRefreshPing, isFalse);
      store.dispose();
    });

    testWidgets('a disconnect during the warm-up cancels the sample', (tester) async {
      ConnectionStore.pingWarmup = const Duration(milliseconds: 40);
      final engine = _ProbeEngine()..answers.add(70);
      final store = ConnectionStore(engine: engine);
      await store.connect();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await _flush(tester);
      engine.emit(const EngineStateChanged(VpnState.disconnecting));
      engine.emit(const EngineStateChanged(VpnState.disconnected));
      await tester.pump(const Duration(milliseconds: 80));
      expect(engine.probes, 0);
      expect(store.pingMs, isNull);
      store.dispose();
    });

    testWidgets('no sample ⇒ unavailable, a tap retries', (tester) async {
      ConnectionStore.pingWarmup = const Duration(milliseconds: 10);
      final engine = _ProbeEngine()..answers.addAll([null, 45]);
      final store = ConnectionStore(engine: engine);
      await store.connect();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await tester.pump(const Duration(milliseconds: 40));
      expect(store.pingReadout, PingReadout.unavailable);
      expect(store.canRefreshPing, isTrue);
      store.refreshPing();
      await _flush(tester);
      expect(store.pingMs, 45);
      store.dispose();
    });
  });

  test('store — probe-less engine keeps its FIRST post-landing sample',
      () async {
    final engine = _PlainEngine();
    final store = ConnectionStore(engine: engine);
    await store.connect();
    engine.emit(const EngineStateChanged(VpnState.connecting));
    engine.emit(const EngineStatsUpdated(pingMs: 999)); // before landing
    engine.emit(const EngineStateChanged(VpnState.connected));
    await pumpEventQueue();
    expect(store.pingMs, isNull);
    engine.emit(const EngineStatsUpdated(pingMs: 50));
    engine.emit(const EngineStatsUpdated(pingMs: 51));
    await pumpEventQueue();
    expect(store.pingMs, 50);
    store.refreshPing();
    engine.emit(const EngineStatsUpdated(pingMs: 40));
    await pumpEventQueue();
    expect(store.pingMs, 40);
    expect(store.pingReadout, PingReadout.ready);
    store.dispose();
  });

  testWidgets('home — skeleton while warming, value, tap → refresh arc',
      (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    ConnectionStore.pingWarmup = const Duration(milliseconds: 500);
    final engine = _ProbeEngine()..answers.add(73);
    final store = ConnectionStore(engine: engine);
    await tester.pumpWidget(_booth(HomeScreen(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('آفلاین'), findsOneWidget);

    await store.connect();
    engine.emit(const EngineStateChanged(VpnState.connecting));
    await tester.pump(const Duration(milliseconds: 300));
    engine.emit(const EngineStateChanged(VpnState.connected));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('ping-skeleton')), findsOneWidget);
    expect(find.text('آفلاین'), findsNothing);

    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(store.pingMs, 73);
    expect(find.text('73 ms'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ping-readout')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.pingReadout, PingReadout.measuring);
    expect(find.byKey(const ValueKey('ping-refresh-arc')), findsOneWidget);
    engine.pending!.complete(64);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('64 ms'), findsOneWidget);
    expect(find.byKey(const ValueKey('ping-refresh-arc')), findsNothing);

    engine.emit(const EngineStateChanged(VpnState.disconnecting));
    engine.emit(const EngineStateChanged(VpnState.disconnected));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('64 ms'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });
}
