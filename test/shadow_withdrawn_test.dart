// Shadow Mode withdrawn from the release (2026-12, shadow_release.dart):
// no entry point in the UI in any language, and Shadow never starts — not
// even for a user who had turned it on in an earlier build.
//
// These tests assert the DEFAULT build (no --dart-define=AETHONE_SHADOW_UI).
// A build that turns the flag back on skips them.
import 'dart:io';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/shadow/shadow_probe.dart' show ShadowCancel;
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/connection/shadow/shadow_lifecycle.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/settings/connection_page.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/cupertino.dart' show CupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _locales = ['fa', 'en', 'ru', 'zh', 'tk'];
const _skip = ShadowRelease.enabled
    ? 'built with AETHONE_SHADOW_UI=true: Shadow is shown on purpose'
    : null;

Widget _booth(Widget child, String locale) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        _TkMaterial(),
        _TkCupertino(),
      ],
      home: child,
    );

// The app's Turkmen seam (lib/app.dart): English framework strings under
// tk, so the full settings tree (its search field) renders in tk too.
class _TkMaterial extends LocalizationsDelegate<MaterialLocalizations> {
  const _TkMaterial();
  @override
  bool isSupported(Locale l) => l.languageCode == 'tk';
  @override
  Future<MaterialLocalizations> load(Locale l) =>
      GlobalMaterialLocalizations.delegate.load(const Locale('en'));
  @override
  bool shouldReload(_TkMaterial old) => false;
}

class _TkCupertino extends LocalizationsDelegate<CupertinoLocalizations> {
  const _TkCupertino();
  @override
  bool isSupported(Locale l) => l.languageCode == 'tk';
  @override
  Future<CupertinoLocalizations> load(Locale l) =>
      GlobalCupertinoLocalizations.delegate.load(const Locale('en'));
  @override
  bool shouldReload(_TkCupertino old) => false;
}

/// Every visible trace of Shadow: its row key and its user-facing titles.
void _expectNoShadow(WidgetTester tester, AppStrings t, String where) {
  expect(tester.takeException(), isNull, reason: where);
  final reason = '$where: Shadow must not be reachable';
  expect(find.byKey(const ValueKey('nav-shadow-mode')), findsNothing,
      reason: reason);
  expect(
      find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> && k.value.contains('shadow');
      }),
      findsNothing,
      reason: reason);
  for (final s in [
    t.shadowTitle,
    t.shadowSub,
    t.shadowToggleDesc,
    t.shadowSelfTest,
    t.shadowWhyTitle,
    t.shadowCheckNow,
    t.shadowPrivacy,
  ]) {
    expect(find.text(s), findsNothing, reason: '$reason («$s»)');
    expect(find.textContaining(s), findsNothing, reason: '$reason («$s»)');
  }
}

class _CountingKv implements ShadowKv {
  int reads = 0;
  int writes = 0;
  int clears = 0;
  @override
  Future<String?> read() async {
    reads++;
    return null;
  }

  @override
  Future<void> write(String value) async => writes++;
  @override
  Future<void> clear() async => clears++;
}

const _connected = ShadowSessionSnapshot(
  connected: true,
  modeId: ProtocolId.masque,
  activePort: 1819,
  portOffset: 0,
  connectionMode: ConnectionMode.tunnel,
  generation: 1,
  tunnelSession: 1,
  android: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the default build withdraws Shadow', () {
    expect(ShadowRelease.enabled, isFalse);
    expect(ShadowHub.instance.available, isFalse);
    expect(ProbeEngine.instance.released, isFalse);
  }, skip: _skip);

  for (final loc in _locales) {
    testWidgets('[$loc] connection settings page has no Shadow entry',
        (tester) async {
      tester.view.physicalSize = const Size(402 * 3, 2400 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      await tester.pumpWidget(_booth(ConnectionSettingsPage(store: store), loc));
      await tester.pumpAndSettle();
      // Sanity: the page itself rendered (its neighbour row is there).
      expect(find.byKey(const ValueKey('nav-auto-engine')), findsOneWidget);
      _expectNoShadow(tester, AppStrings.forLocale(loc), 'connection page');
    }, skip: _skip != null);

    testWidgets('[$loc] settings home + search have no Shadow entry',
        (tester) async {
      tester.view.physicalSize = const Size(402 * 3, 2400 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final t = AppStrings.forLocale(loc);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      await tester.pumpWidget(_booth(SettingsScreen(store: store), loc));
      await tester.pumpAndSettle();
      _expectNoShadow(tester, t, 'settings');
      // The settings search does not find it either.
      final search = find.descendant(
          of: find.byKey(const ValueKey('settings-search')),
          matching: find.byType(EditableText));
      if (search.evaluate().isNotEmpty) {
        await tester.enterText(search.first, t.shadowTitle);
        await tester.pumpAndSettle();
        // The typed query itself is the only match allowed.
        expect(find.text(t.shadowSub), findsNothing);
        expect(find.byKey(const ValueKey('nav-shadow-mode')), findsNothing);
      }
    }, skip: _skip != null);

    testWidgets('[$loc] home screen has no Shadow line', (tester) async {
      tester.view.physicalSize = const Size(402 * 3, 874 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      await tester.pumpWidget(_booth(HomeScreen(store: store), loc));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      _expectNoShadow(tester, AppStrings.forLocale(loc), 'home');
    }, skip: _skip != null);
  }

  group('a previously enabled Shadow never starts', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({
        'aethone.shadow.enabled': true,
        'aethone.shadow.probeEngine': true,
        'aethone.shadow.autoFeed': true,
        'aethone.shadow.activity': 'high',
      });
    });

    test('withdrawn hub: load ignores the stored «on», reads no history',
        () async {
      final kv = _CountingKv();
      final hub = ShadowHub(kv: kv, available: false)
        ..bind(session: () => _connected);
      await hub.load();
      expect(hub.enabled, isFalse);
      expect(hub.probeOptIn, isFalse);
      expect(kv.reads, 0, reason: 'no history load');
      // Nothing scheduled, nothing in flight.
      expect(hub.nextRoundAtMs, isNull);
      expect(hub.running, isFalse);

      // Not even the session-change path or the toggle turns it on.
      hub.onSessionChanged();
      await hub.setEnabled(true);
      await hub.setProbeOptIn(true);
      expect(hub.enabled, isFalse);
      expect(hub.probeOptIn, isFalse);
      expect(hub.nextRoundAtMs, isNull);

      // No round, no passive sample, no Auto evidence.
      hub.debugSetNetworkKey('n:abc');
      await hub.runRoundNow();
      expect(hub.roundsRun, 0);
      hub.recordActiveTrace(port: 1819, ok: true, latencyMs: 90);
      expect(hub.samples, isEmpty);
      expect(hub.autoFeedActive(flag: true), isFalse);
      expect(hub.autoEvidence('n:abc', flag: true), isNull);
      expect(hub.advisoryForAuto(flag: true), isNull);

      // Flush writes nothing; the stored setting is left as it was (not
      // silently deleted), just ignored.
      await hub.flush();
      expect(kv.writes, 0);
      expect(kv.clears, 0);
      final p = await SharedPreferences.getInstance();
      expect(p.getBool('aethone.shadow.enabled'), isTrue);
      hub.dispose();
    });

    test('the app singleton stays off even with the stored «on»', () async {
      await ShadowHub.instance.load();
      expect(ShadowHub.instance.enabled, isFalse);
      expect(ShadowHub.instance.probeOptIn, isFalse);
      await ShadowHub.instance.setEnabled(true);
      expect(ShadowHub.instance.enabled, isFalse);
      expect(ShadowHub.instance.nextRoundAtMs, isNull);
      expect(ShadowHub.instance.autoEvidence('n:any', flag: true), isNull);
      // The app's exit path still runs harmlessly.
      await ShadowLifecycle.flushAll(
          iapeFlush: () async {}, ahreFlush: () async {});
      expect(ShadowHub.instance.enabled, isFalse);
    }, skip: _skip);

    test('control: an available hub DOES honour the stored «on»', () async {
      final hub = ShadowHub(kv: _CountingKv(), autoSchedule: false)
        ..bind(session: () => _connected);
      await hub.load();
      expect(hub.enabled, isTrue);
      hub.dispose();
    });
  });

  test('withdrawn probe engine never launches the probe host', () async {
    var launches = 0;
    final engine = ProbeEngine(
      released: false,
      launcher: (exe, args, env) async {
        launches++;
        throw const ProcessException('x', [], 'must not launch');
      },
    );
    final r = await engine.run(
      paths: const ProbeEnginePaths(
          host: '/nonexistent/libaethoneprobe.so',
          library: '/nonexistent/libaether.so',
          stateDir: '/nonexistent'),
      tile: ProtocolId.masque,
      h2: false,
      cancel: ShadowCancel(),
      measure: (port, creds) async => const [],
    );
    expect(launches, 0);
    expect(r.level, MeasurementLevel.notEvaluable);
    expect(r.limit, ProbeLimit.killSwitch);
    expect(engine.runs, 0);
  });

  test('app singleton probe engine never launches either', () async {
    final r = await ProbeEngine.instance.run(
      paths: const ProbeEnginePaths(
          host: '/nonexistent/aethone_probe_host.exe',
          library: '/nonexistent/aether.dll',
          stateDir: '/nonexistent'),
      tile: ProtocolId.wireguard,
      h2: false,
      cancel: ShadowCancel(),
      measure: (port, creds) async => const [],
    );
    expect(r.limit, ProbeLimit.killSwitch);
    expect(ProbeEngine.instance.runs, 0);
  }, skip: _skip);
}
