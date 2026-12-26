// Connection details — the store's lifecycle for [EngineConnectionDetails],
// the home caption under the status pill, the details sheet and the «show
// on connect» setting.
import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_details.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/widgets/connection_details_sheet.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

const _details = ConnectionDetails(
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
  obfsProfile: 'firewall',
  exitIp: '104.28.1.1',
  exitColo: 'FRA',
  pingMs: 120,
);

Future<void> _settle(WidgetTester tester) async {
  // The connected home keeps ambient motion running: step, never settle.
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _connect(WidgetTester tester, _ScriptedEngine engine,
    ConnectionStore store) async {
  await store.connect();
  engine.emit(const EngineStateChanged(VpnState.connecting));
  await tester.pump(const Duration(milliseconds: 300));
  engine.emit(const EngineStateChanged(VpnState.connected));
  await _settle(tester);
}

void main() {
  Future<void> useReferenceSurface(WidgetTester tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('details apply only while connected and clear on disconnect',
      (tester) async {
    await useReferenceSurface(tester);
    final engine = _ScriptedEngine();
    final store = ConnectionStore(engine: engine);
    await tester.pumpWidget(_booth(HomeScreen(store: store)));
    await tester.pumpAndSettle();

    // A late harvest with no live session is dropped.
    engine.emit(const EngineConnectionDetails(_details));
    await tester.pumpAndSettle();
    expect(store.connectionDetails, isNull);
    expect(store.connectionDetailsSerial, 0);

    await _connect(tester, engine, store);
    engine.emit(const EngineConnectionDetails(_details));
    await _settle(tester);
    expect(store.connectionDetails, same(_details));
    expect(store.connectionDetailsSerial, 1);
    // 2026-12-21 — no separate caption: the status pill opens the panel.
    expect(find.byKey(const ValueKey('connection-details-caption')),
        findsNothing);
    expect(find.byKey(const ValueKey('status-pill-tap')), findsOneWidget);

    await store.disconnect();
    engine.emit(const EngineStateChanged(VpnState.disconnected));
    await tester.pumpAndSettle();
    expect(store.connectionDetails, isNull);
    expect(find.byKey(const ValueKey('status-pill-tap')), findsNothing);
  });

  testWidgets('tapping the status pill opens the details panel with every field',
      (tester) async {
    await useReferenceSurface(tester);
    final engine = _ScriptedEngine();
    final store = ConnectionStore(engine: engine);
    await tester.pumpWidget(_booth(HomeScreen(store: store)));
    await tester.pumpAndSettle();
    await _connect(tester, engine, store);
    engine.emit(const EngineConnectionDetails(_details));
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('status-pill-tap')));
    await _settle(tester);
    expect(find.byType(ConnectionDetailsSheet), findsOneWidget);
    expect(find.text('Connection details'), findsOneWidget);
    expect(find.text('162.159.198.1'), findsOneWidget);
    expect(find.text('443'), findsOneWidget);
    expect(find.text('www.cloudflare.com'), findsOneWidget);
    expect(find.text('masque-h3  •  UDP'), findsOneWidget);
    expect(find.text('firewall'), findsOneWidget);
    expect(find.text('104.28.1.1'), findsOneWidget);
    expect(find.text('FRA'), findsOneWidget);
    expect(find.text('Source: core report'), findsOneWidget);

    // The session ends under the open sheet: it closes itself.
    await store.disconnect();
    engine.emit(const EngineStateChanged(VpnState.disconnected));
    // The home keeps decorative loops running: settle by time.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ConnectionDetailsSheet), findsNothing);
  });

  testWidgets('S3.10 item 13: «Copy details» copies, closes the panel and '
      'confirms at the top (a single value copy keeps it open)', (tester) async {
    await useReferenceSurface(tester);
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final engine = _ScriptedEngine();
    final store = ConnectionStore(engine: engine);
    await tester.pumpWidget(_booth(HomeScreen(store: store)));
    await tester.pumpAndSettle();
    await _connect(tester, engine, store);
    engine.emit(const EngineConnectionDetails(_details));
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('status-pill-tap')));
    await _settle(tester);
    expect(find.byType(ConnectionDetailsSheet), findsOneWidget);

    // One value: copied, the panel stays.
    await tester.tap(find.text('104.28.1.1'));
    await _settle(tester);
    expect(copied, ['104.28.1.1']);
    expect(find.byType(ConnectionDetailsSheet), findsOneWidget);

    // Copy all: copied, the panel closes, the confirmation is on screen
    // in the TOP half.
    final copy = find.byKey(const ValueKey('connection-details-copy'));
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await _settle(tester);
    expect(copied.length, 2);
    expect(copied.last, contains('162.159.198.1'));
    expect(find.byType(ConnectionDetailsSheet), findsNothing);
    final msg = find.byKey(const ValueKey('connection-details-copied'));
    expect(msg, findsOneWidget);
    expect(tester.getTopLeft(msg).dy, lessThan(874 / 2));
  });

  testWidgets('«show on connect» opens the sheet once per session',
      (tester) async {
    await useReferenceSurface(tester);
    final engine = _ScriptedEngine();
    final store = ConnectionStore(engine: engine);
    await tester.pumpWidget(_booth(HomeScreen(store: store)));
    await tester.pumpAndSettle();

    // OFF (the default): details arrive, no sheet.
    expect(store.showConnectionDetailsOnConnect, isFalse);
    await _connect(tester, engine, store);
    engine.emit(const EngineConnectionDetails(_details));
    await _settle(tester);
    expect(find.byType(ConnectionDetailsSheet), findsNothing);
    await store.disconnect();
    engine.emit(const EngineStateChanged(VpnState.disconnected));
    await tester.pumpAndSettle();

    // ON: the next session's details open it.
    store.setShowConnectionDetailsOnConnect(true);
    await _connect(tester, engine, store);
    engine.emit(const EngineConnectionDetails(_details));
    await _settle(tester);
    expect(find.byType(ConnectionDetailsSheet), findsOneWidget);
    expect(find.text('www.cloudflare.com'), findsOneWidget);
  });

  testWidgets('an entry-less session (Lantern) says so, exit still shown',
      (tester) async {
    await tester.pumpWidget(_booth(
      const Scaffold(
        body: ConnectionDetailsSheet(
          details: ConnectionDetails(
            hops: [],
            source: null,
            exitIp: '8.8.4.4',
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('This protocol does not report its entry point.'),
        findsOneWidget);
    expect(find.text('8.8.4.4'), findsOneWidget);
    expect(connectionDetailsSummary(
            const ConnectionDetails(hops: [], source: null)),
        isNull);
  });

  testWidgets('the sheet renders under fa (RTL) with LTR addresses',
      (tester) async {
    await tester.pumpWidget(_booth(
      const Scaffold(
        body: SingleChildScrollView(
          child: ConnectionDetailsSheet(details: _details),
        ),
      ),
      locale: const Locale('fa'),
    ));
    await tester.pumpAndSettle();
    // 2026-12-21 — the title lives in the panel header; the body's values
    // stay LTR under fa.
    expect(find.text('خروجی'), findsOneWidget);
    final value = tester.widget<Text>(find.text('162.159.198.1'));
    expect(value.textDirection, TextDirection.ltr);
  });

  test('every locale carries every connection-details string', () {
    for (final locale in const ['fa', 'en', 'ru', 'zh', 'tk']) {
      final strings = AppStrings.forLocale(locale);
      expect(strings.cdTitle, isNotEmpty, reason: locale);
      expect(strings.cdAutoShowDesc, isNotEmpty, reason: locale);
      expect(strings.cdHopName('inner'), isNotEmpty, reason: locale);
    }
  });
}
