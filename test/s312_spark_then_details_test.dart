// S3.12 item 2 — the landing sequence on the home screen: the spark burst
// plays FIRST, then (only with «show connection details on connect» ON)
// the details sheet opens. Before the fix a protocol whose details arrive
// right after Connected (every core-log protocol) opened the sheet on the
// next frame; opening the sheet re-parents the home subtree
// (ProtocolSheetHost's AnimatedBuilder wraps it in Transform/ClipRRect),
// which re-mounted the GitHubSparkBurst mid-flight and killed it. Lantern
// differed only because its details land ~2 s later (its first harvest
// attempt finds no core-log entry and retries after 2 s).
import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_details.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/fx/github_spark.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/widgets/connection_details_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _ScriptedEngine extends EngineAdapter {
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

Widget _booth(Widget child, {Locale locale = const Locale('en')}) =>
    MaterialApp(
      locale: locale,
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

const _masque = ConnectionDetails(
  hops: [
    ConnectionHop(
      role: 'masque',
      host: '162.159.198.1',
      port: 443,
      carrier: 'masque-h3',
      transport: 'udp',
      sni: 'www.cloudflare.com',
    ),
  ],
  source: ConnectionDetailsSource.coreLine,
  exitIp: '104.28.1.1',
  pingMs: 120,
);

// Lantern: no entry source, exit only (what the adapter emits for it).
const _lantern = ConnectionDetails(
  hops: <ConnectionHop>[],
  source: null,
  exitIp: '104.28.1.2',
  pingMs: 150,
);

/// Whether a burst is painting right now (the burst draws a CustomPaint
/// only while its sparks are live; idle it is an empty SizedBox).
bool _sparking() => find
    .descendant(of: find.byType(GitHubSparkBurst), matching: find.byType(CustomPaint))
    .evaluate()
    .isNotEmpty;

bool _sheetOpen() => find.byType(ConnectionDetailsSheet).evaluate().isNotEmpty;

void main() {
  Future<({_ScriptedEngine engine, ConnectionStore store})> home(
      WidgetTester tester, {required bool showOnConnect}) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final engine = _ScriptedEngine();
    final store = ConnectionStore(engine: engine);
    store.setShowConnectionDetailsOnConnect(showOnConnect);
    await tester.pumpWidget(_booth(HomeScreen(store: store)));
    await tester.pumpAndSettle();
    await store.connect();
    engine.emit(const EngineStateChanged(VpnState.connecting));
    await tester.pump(const Duration(milliseconds: 300));
    return (engine: engine, store: store);
  }

  final burst = GitHubSparkBurst.durationFor(ConnectionStore(engine: _ScriptedEngine()).animationStyle);

  test('the default style plays a burst (the sequence below is meaningful)', () {
    expect(burst, greaterThan(const Duration(milliseconds: 500)));
    expect(burst, lessThan(const Duration(seconds: 4)));
  });

  testWidgets('non-Lantern (details right after Connected): spark first, then the sheet',
      (tester) async {
    final h = await home(tester, showOnConnect: true);
    // The core-log harvest answers at once: Connected and the details land
    // together.
    h.engine.emit(const EngineStateChanged(VpnState.connected));
    h.engine.emit(const EngineConnectionDetails(_masque));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(_sparking(), isTrue, reason: 'the burst starts on the landing edge');
    expect(_sheetOpen(), isFalse, reason: 'the sheet waits for the burst');

    // Mid-burst: still sparking, still no sheet.
    await tester.pump(burst ~/ 2);
    expect(_sparking(), isTrue, reason: 'the burst is not cut short');
    expect(_sheetOpen(), isFalse);

    // The burst ends → the sheet opens.
    await tester.pump(burst ~/ 2 + const Duration(milliseconds: 50));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_sparking(), isFalse);
    expect(_sheetOpen(), isTrue);
    expect(find.text('www.cloudflare.com'), findsOneWidget);
  });

  testWidgets('setting OFF: the spark plays, no sheet ever opens', (tester) async {
    final h = await home(tester, showOnConnect: false);
    h.engine.emit(const EngineStateChanged(VpnState.connected));
    h.engine.emit(const EngineConnectionDetails(_masque));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(_sparking(), isTrue);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_sparking(), isFalse);
    expect(_sheetOpen(), isFalse);
  });

  testWidgets('setting turned OFF during the burst: no sheet after it', (tester) async {
    final h = await home(tester, showOnConnect: true);
    h.engine.emit(const EngineStateChanged(VpnState.connected));
    h.engine.emit(const EngineConnectionDetails(_masque));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    h.store.setShowConnectionDetailsOnConnect(false);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_sheetOpen(), isFalse);
  });

  testWidgets('Lantern (details ~2 s later) unchanged: spark, then the sheet',
      (tester) async {
    final h = await home(tester, showOnConnect: true);
    h.engine.emit(const EngineStateChanged(VpnState.connected));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(_sparking(), isTrue);
    expect(_sheetOpen(), isFalse);
    // The adapter's second harvest attempt, 2 s after landing.
    await tester.pump(const Duration(milliseconds: 1984));
    h.engine.emit(const EngineConnectionDetails(_lantern));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_sparking(), isFalse);
    expect(_sheetOpen(), isTrue);
  });

  testWidgets('animations OFF: no burst, the sheet opens at once', (tester) async {
    final h = await home(tester, showOnConnect: true);
    h.store.setAnimationsEnabled(false);
    await tester.pump();
    h.engine.emit(const EngineStateChanged(VpnState.connected));
    h.engine.emit(const EngineConnectionDetails(_masque));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_sparking(), isFalse);
    expect(_sheetOpen(), isTrue);
  });

  testWidgets('a disconnect during the burst cancels the pending sheet', (tester) async {
    final h = await home(tester, showOnConnect: true);
    h.engine.emit(const EngineStateChanged(VpnState.connected));
    h.engine.emit(const EngineConnectionDetails(_masque));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await h.store.disconnect();
    h.engine.emit(const EngineStateChanged(VpnState.disconnected));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_sheetOpen(), isFalse);
  });
}
