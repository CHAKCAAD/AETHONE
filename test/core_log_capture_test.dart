// Core-log capture (owner decision 2026-12-19): default OFF, persisted,
// pushed to the native writer without touching the session, redacted, and
// the Psiphon egress line still available with capture off. The on-disk
// rotation/limits are proven by the native writers' own tests
// (CoreLogSinkTest on the JVM, core_log_text_test on the desktop host).
import 'dart:async';
import 'dart:io';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_log.dart';
import 'package:aethone/connection/egress_locations.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _ch = MethodChannel('aethone/engine');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];
  var nativeCapture = false;
  String? egress;

  setUp(() {
    calls.clear();
    nativeCapture = false;
    egress = null;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_ch, (c) async {
      calls.add(c);
      switch (c.method) {
        case 'setCoreLogCapture':
          nativeCapture = (c.arguments as Map)['enabled'] as bool;
          return nativeCapture;
        case 'readCoreLog':
          return {
            'text': nativeCapture
                ? 'up socks5://u:pw@1.2.3.4:1080 ok\n'
                : '',
            'totalBytes': nativeCapture ? 34 : 0,
            'capture': nativeCapture,
            'egress': egress ?? '',
          };
      }
      return null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_ch, null);
  });

  test('redaction: the shared vectors', () {
    final rows = File('test/fixtures/core_log_redaction_vectors.tsv')
        .readAsLinesSync()
        .where((l) => l.isNotEmpty && !l.startsWith('#'));
    var n = 0;
    for (final r in rows) {
      final i = r.indexOf('\t');
      expect(CoreLogReader.redact(r.substring(0, i)), r.substring(i + 1),
          reason: r);
      n++;
    }
    expect(n, greaterThanOrEqualTo(10));
  });

  test('the documented budget: 1 MiB files, ≤ 10 MiB in total', () {
    expect(CoreLogPolicy.fileMaxBytes, 1 << 20);
    expect(CoreLogPolicy.captureMaxBytes, 2 * CoreLogPolicy.fileMaxBytes);
    expect(CoreLogPolicy.aggregateMaxBytes, lessThanOrEqualTo(10 << 20));
    expect(CoreLogPolicy.maxAge, const Duration(days: 7));
  });

  test('default OFF; the choice survives a restart and is re-pushed to '
      'the native writer at start', () async {
    final a = ConnectionStore(engine: _Engine());
    expect(a.coreLogCapture, isFalse);
    await SettingsPersistence().restore(a);
    expect(a.coreLogCapture, isFalse);
    await pumpEventQueue();
    expect(calls.where((c) => c.method == 'setCoreLogCapture'), isEmpty,
        reason: 'fresh install: both sides already off');

    a.setCoreLogCapture(true);
    await pumpEventQueue();
    expect(nativeCapture, isTrue);
    await SettingsPersistence().save(a);

    calls.clear();
    final b = ConnectionStore(engine: _Engine());
    await SettingsPersistence().restore(b);
    await pumpEventQueue();
    expect(b.coreLogCapture, isTrue, reason: 'persisted');
    expect(calls.where((c) => c.method == 'setCoreLogCapture').last.arguments,
        {'enabled': true});
  });

  test('OFF → ON → OFF reaches the writer each time; read text is redacted',
      () async {
    final s = ConnectionStore(engine: _Engine());
    final r = CoreLogReader();
    expect((await r.read()).text, isEmpty, reason: 'off: nothing captured');
    s.setCoreLogCapture(true);
    await pumpEventQueue();
    final on = await r.read();
    expect(on.capture, isTrue);
    expect(on.text, contains('socks5://***@1.2.3.4:1080'));
    expect(on.text, isNot(contains('pw@')));
    s.setCoreLogCapture(false);
    await pumpEventQueue();
    final off = await r.read();
    expect(off.capture, isFalse);
    expect(off.text, isEmpty);
  });

  test('capture off still yields the Psiphon regions (in-memory line)',
      () async {
    egress = '[*] psiphon can leave from: AT CA DE';
    final snap = await CoreLogReader().read();
    expect(snap.text, isEmpty);
    final regions = EgressLocations.parsePsiphonEgressRegions(
      '${snap.text}\n${snap.egress ?? ''}',
    );
    expect(regions, isNotNull);
    expect(regions, containsAll(['at', 'ca', 'de']));
  });

  test('toggling while connected never disconnects or reconnects', () async {
    final e = _Engine();
    final s = ConnectionStore(engine: e);
    await s.connect();
    e.emit(const EngineStateChanged(VpnState.connecting));
    e.emit(const EngineStateChanged(VpnState.connected));
    await pumpEventQueue();
    final connects = e.connects;
    s
      ..setCoreLogCapture(true)
      ..setCoreLogCapture(false)
      ..setCoreLogCapture(true);
    await pumpEventQueue();
    expect(s.state, VpnState.connected);
    expect(e.disconnects, 0);
    expect(e.connects, connects);
    expect(s.hasPendingSessionChange, isFalse,
        reason: 'not a connection setting');
  });

  testWidgets('the log page: switch off by default, flips the store; the '
      'off state says capture is off', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    AethThemeSync.palette = AethPal.night;
    final store = ConnectionStore(engine: _Engine());
    await t.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: CoreLogPage(store: store),
    ));
    await t.pump(const Duration(milliseconds: 300));
    final s = AppStrings.forLocale('en');
    final sw = find.byKey(const ValueKey('core-log-capture-toggle'));
    expect(sw, findsOneWidget);
    expect(t.widget<Switch>(sw).value, isFalse);
    expect(find.text(s.coreLogCaptureOff), findsOneWidget);
    await t.tap(sw);
    await t.pump(const Duration(milliseconds: 300));
    expect(store.coreLogCapture, isTrue);
    expect(nativeCapture, isTrue);
    expect(find.textContaining('socks5://***@'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}

class _Engine implements EngineAdapter {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast();
  int connects = 0;
  int disconnects = 0;
  void emit(EngineEvent e) => _c.add(e);
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async => connects++;
  @override
  Future<void> disconnect() async => disconnects++;
  @override
  void bind(EngineConfigSource config) {}
}
