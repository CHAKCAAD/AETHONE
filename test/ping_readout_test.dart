// UI polish 12-11 — the home ping readout: ONE automatic sample after the
// session lands (after a warm-up, never the connect-time reading), then
// tap-to-refresh only; no polling, no stale value after a disconnect.
import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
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

void main() {
  group('store — probe engine', () {
    test('one sample after the warm-up; the stats tick never drives it',
        () async {
      ConnectionStore.pingWarmup = const Duration(milliseconds: 40);
      final engine = _ProbeEngine()..answers.add(88);
      final store = ConnectionStore(engine: engine);
      await store.connect();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      // The connect-time (warm-up) reading is ignored.
      engine.emit(const EngineStatsUpdated(pingMs: 900));
      await pumpEventQueue();
      expect(store.pingReadout, PingReadout.warming);
      expect(store.pingMs, isNull);
      expect(engine.probes, 0);

      await Future<void>.delayed(const Duration(milliseconds: 80));
      await pumpEventQueue();
      expect(engine.probes, 1);
      expect(store.pingMs, 88);
      expect(store.pingReadout, PingReadout.ready);

      // Later ticks change nothing.
      engine.emit(const EngineStatsUpdated(pingMs: 12, downBytes: 5));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await pumpEventQueue();
      expect(store.pingMs, 88);
      expect(engine.probes, 1);

      // A tap: exactly one more sample; the old value stays meanwhile.
      store.refreshPing();
      expect(store.pingReadout, PingReadout.measuring);
      expect(store.pingMs, 88);
      store.refreshPing(); // a second tap while measuring is ignored
      await pumpEventQueue();
      expect(engine.probes, 2);
      engine.pending!.complete(61);
      await pumpEventQueue();
      expect(store.pingMs, 61);
      expect(store.pingReadout, PingReadout.ready);

      // A failed refresh keeps the last real value.
      engine.answers.add(null);
      store.refreshPing();
      await pumpEventQueue();
      expect(store.pingMs, 61);
      expect(store.pingReadout, PingReadout.ready);

      // Disconnect: no stale value.
      engine.emit(const EngineStateChanged(VpnState.disconnecting));
      engine.emit(const EngineStateChanged(VpnState.disconnected));
      await pumpEventQueue();
      expect(store.pingMs, isNull);
      expect(store.pingReadout, PingReadout.idle);
      expect(store.canRefreshPing, isFalse);
      store.dispose();
    });

    test('a disconnect during the warm-up cancels the sample', () async {
      ConnectionStore.pingWarmup = const Duration(milliseconds: 40);
      final engine = _ProbeEngine()..answers.add(70);
      final store = ConnectionStore(engine: engine);
      await store.connect();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await pumpEventQueue();
      engine.emit(const EngineStateChanged(VpnState.disconnecting));
      engine.emit(const EngineStateChanged(VpnState.disconnected));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await pumpEventQueue();
      expect(engine.probes, 0);
      expect(store.pingMs, isNull);
      store.dispose();
    });

    test('no sample ⇒ unavailable, a tap retries', () async {
      ConnectionStore.pingWarmup = const Duration(milliseconds: 10);
      final engine = _ProbeEngine()..answers.addAll([null, 45]);
      final store = ConnectionStore(engine: engine);
      await store.connect();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await pumpEventQueue();
      expect(store.pingReadout, PingReadout.unavailable);
      expect(store.canRefreshPing, isTrue);
      store.refreshPing();
      await pumpEventQueue();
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
    // Aether 2.5.0 — MASQUE on HTTP/2 shows its wheel-lock hint in the
    // ping slot; HTTP/3 + handshake «country» keeps the plain «آفلاین».
    store.updateCore((c) {
      c.h2Transport = false;
      c.handshakeViaMode = HandshakeViaMode.country;
    });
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
