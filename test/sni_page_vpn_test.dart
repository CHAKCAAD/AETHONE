// SNI Scanner 2.1: the SNI page and the connection. A scan stops the
// moment the VPN leaves `disconnected`, no probe starts while a connection
// owns the core, and leaving the page leaves nothing running.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/aether_process_gate.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/sni_probe.dart';
import 'package:aethone/connection/sni_scan.dart';
import 'package:aethone/features/settings/sni_page.dart';
import 'package:aethone/l10n/app_strings.dart';

import 'sni_probe_ffi_test.dart' show FakeCore, FakeEnv;

final AppStrings _fa = AppStrings.forLocale('fa');

/// An engine the test drives: connect() leaves the store in `starting`,
/// [emit] pushes any later state.
class _Scripted extends EngineAdapter {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast();
  int connects = 0;
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async => connects++;
  @override
  Future<void> disconnect() async =>
      _c.add(const EngineStateChanged(VpnState.disconnected));
  void emit(VpnState s) => _c.add(EngineStateChanged(s));
}

class _Gated extends SniProbe {
  final List<String> asked = [];
  final Map<String, Completer<SniProbeResult>> pending = {};
  int cancels = 0;
  int closes = 0;

  @override
  Future<SniProbeResult> probe(String sni, CoreSettings core) {
    asked.add(sni);
    return (pending[sni] = Completer<SniProbeResult>()).future;
  }

  @override
  void cancelActive() => cancels++; // the answer stays pending: a late one

  @override
  void close() => closes++;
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

Finder _k(String k) => find.byKey(ValueKey(k), skipOffstage: false);

Future<(ConnectionStore, _Scripted)> _pump(
  WidgetTester tester,
  SniProbe probe, {
  ConnectionStore? store,
  _Scripted? engine,
}) async {
  tester.view.physicalSize = const Size(402 * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final e = engine ?? _Scripted();
  // a one-name selection (the pre-S3.11 default): these lifecycle tests
  // drive exactly one gated probe
  final s = store ??
      (ConnectionStore(engine: e)
        ..coreSettings = CoreSettings(masqueSnis: [kDefaultMasqueSni]));
  await tester.pumpWidget(
    _booth(
      SniSettingsPage(
        store: s,
        probe: probe,
        resultStore: MemorySniResultStore(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (s, e);
}

Future<void> _startScan(WidgetTester tester) async {
  await tester.ensureVisible(_k('action-sni-scan-selected'));
  await tester.tap(_k('action-sni-scan-selected'));
  await tester.pump();
}

void main() {
  testWidgets('disconnected → starting (connect tapped) cancels the scan; '
      'the late answer changes nothing', (tester) async {
    final probe = _Gated();
    final (store, engine) = await _pump(tester, probe);
    await _startScan(tester);
    expect(probe.asked, ['chatgpt.com']);
    expect(_k('sni-scan-cancel'), findsOneWidget);

    unawaited(store.connect());
    await tester.pump();
    expect(store.state, isNot(VpnState.disconnected));
    expect(probe.cancels, 1);
    expect(_k('sni-scan-cancel'), findsNothing);
    expect(engine.connects, 1); // the connect itself went ahead

    // A late success for the cancelled probe must not land.
    probe.pending['chatgpt.com']!.complete(
      const SniProbeResult(
        sni: 'chatgpt.com',
        health: SniHealth.healthy,
        method: SniProbeMethod.core,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(_fa.sni2StCancelled), findsWidgets);
    expect(find.textContaining('90'), findsNothing);
    expect(probe.asked, ['chatgpt.com']);
  });

  testWidgets('connecting / connected: no probe can start; the scan card '
      'says why; disconnect enables it again', (tester) async {
    final probe = _Gated();
    final (store, engine) = await _pump(tester, probe);
    unawaited(store.connect());
    await tester.pump();
    engine.emit(VpnState.connecting);
    await tester.pumpAndSettle();
    expect(store.state, VpnState.connecting);
    expect(_k('sni-scan-vpn'), findsOneWidget);
    await _startScan(tester);
    expect(probe.asked, isEmpty);

    engine.emit(VpnState.connected);
    await tester.pumpAndSettle();
    await tester.ensureVisible(_k('sni-test-grok.com'));
    await tester.tap(_k('sni-test-grok.com'));
    await tester.pump();
    expect(probe.asked, isEmpty);
    expect(find.text(_fa.sni2VpnActive), findsWidgets); // the snack + card

    await store.disconnect();
    await tester.pumpAndSettle();
    expect(store.state, VpnState.disconnected);
    expect(_k('sni-scan-vpn'), findsNothing);
    // S3.10 (item 14): the «VPN active» message now sits at the TOP of the
    // screen until it auto-dismisses — let it go before tapping under it.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _startScan(tester);
    expect(probe.asked, ['chatgpt.com']);
    probe.pending['chatgpt.com']!.complete(
      const SniProbeResult(sni: 'chatgpt.com', health: SniHealth.blocked),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('a connected state change during a scan cancels it too', (
    tester,
  ) async {
    final probe = _Gated();
    final (store, engine) = await _pump(tester, probe);
    await _startScan(tester);
    // The store's own path: starting is reached by connect(); here the
    // engine reports the later states directly.
    unawaited(store.connect());
    engine.emit(VpnState.connecting);
    engine.emit(VpnState.connected);
    await tester.pump();
    expect(probe.cancels, 1);
    expect(_k('sni-scan-cancel'), findsNothing);
  });

  testWidgets('leaving the page cancels, then nothing runs and no callback '
      'fires after dispose; coming back works', (tester) async {
    final probe = _Gated();
    final (store, engine) = await _pump(tester, probe);
    await _startScan(tester);
    await tester.pumpWidget(_booth(const SizedBox()));
    expect(probe.cancels, 1);
    // A late answer and later store changes must not reach the dead page.
    probe.pending['chatgpt.com']!.complete(
      const SniProbeResult(sni: 'chatgpt.com', health: SniHealth.healthy),
    );
    unawaited(store.connect());
    engine.emit(VpnState.connecting);
    await tester.pump();
    await store.disconnect();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(store.state, VpnState.disconnected);
    expect(probe.asked, ['chatgpt.com']); // no background scan

    final again = _Gated();
    await _pump(tester, again, store: store, engine: engine);
    await _startScan(tester);
    expect(again.asked, ['chatgpt.com']);
    again.pending['chatgpt.com']!.complete(
      const SniProbeResult(sni: 'chatgpt.com', health: SniHealth.blocked),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(_fa.sni2StBlocked), findsWidgets);
  });

  group('real PlatformSniProbe (fake FFI) and the page lifecycle', () {
    Future<(FakeCore, AetherProcessGate, PlatformSniProbe)> pumpReal(
      WidgetTester tester,
      ConnectionStore? store,
      _Scripted engine,
    ) async {
      final core = FakeCore();
      final gate = AetherProcessGate(
        coreWaitBudget: const Duration(seconds: 2),
      );
      late final ConnectionStore s;
      final probe = PlatformSniProbe(
        coreAllowed: () => s.state == VpnState.disconnected,
        coreFactory: () => core,
        filesDir: () async => '/nonexistent-aethone-test',
        fileExists: (_) async => true,
        env: FakeEnv(),
        gate: gate,
        pollInterval: const Duration(milliseconds: 5),
        cancelGrace: const Duration(milliseconds: 100),
      );
      final r = await _pump(tester, probe, store: store, engine: engine);
      s = r.$1;
      return (core, gate, probe);
    }

    Future<void> until(bool Function() ok) async {
      final end = DateTime.now().add(const Duration(seconds: 3));
      while (!ok()) {
        if (DateTime.now().isAfter(end)) fail('timed out');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    testWidgets('leaving during the identity open: the open job is '
        'cancelled and reaped, no verify starts, the gate frees', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final engine = _Scripted();
        final (core, gate, probe) = await pumpReal(tester, null, engine);
        await _startScan(tester);
        await until(() => core.openJobs.isNotEmpty);
        final job = core.openJobs.single;
        await tester.pumpWidget(_booth(const SizedBox()));
        expect(core.cancelled, contains(job));
        core.finishOpen(job); // the late identity
        await until(() => gate.isFree);
        expect(core.verifyJobs, isEmpty);
        expect(core.live, isEmpty);
        expect(core.identities, isEmpty);
        expect(probe.debugActiveJob, isNull);
      });
    });

    testWidgets('leaving during verify: verify cancelled and freed, the '
        'identity freed', (tester) async {
      await tester.runAsync(() async {
        final engine = _Scripted();
        final (core, gate, _) = await pumpReal(tester, null, engine);
        await _startScan(tester);
        await until(() => core.openJobs.isNotEmpty);
        core.finishOpen(core.openJobs.single);
        await until(() => core.verifyJobs.isNotEmpty);
        final v = core.verifyJobs.single;
        await tester.pumpWidget(_booth(const SizedBox()));
        await until(() => gate.isFree && core.live.isEmpty);
        expect(core.cancelled, contains(v));
        expect(core.identities, isEmpty);
      });
    });

    testWidgets('connect during verify: the scan stops and the core gate '
        'is granted only after the probe unwound', (tester) async {
      await tester.runAsync(() async {
        final engine = _Scripted();
        final (core, gate, _) = await pumpReal(tester, null, engine);
        await _startScan(tester);
        await until(() => core.openJobs.isNotEmpty);
        core.finishOpen(core.openJobs.single);
        await until(() => core.verifyJobs.isNotEmpty);
        final (store0) = tester
            .widget<SniSettingsPage>(find.byType(SniSettingsPage))
            .store;
        unawaited(store0.connect());
        await tester.pump();
        final lease = await gate.acquireForCore();
        expect(core.live, isEmpty);
        expect(lease.forced, isFalse);
        lease.release();
        await tester.pump();
        expect(core.verifyJobs.length, 1); // no new probe after the connect
      });
    });
  });
}
