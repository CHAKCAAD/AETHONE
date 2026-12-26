// Shadow Mode — the hub end to end against fake engine listeners:
// off-by-default, valid evaluation of the active route and a composite
// session's leg, stop mid-probe, session/protocol change, network change,
// engine crash, dedupe, metered/battery gating, no platform calls (Kill
// Switch / Family Shield / VpnService untouched), no direct sockets on an
// unproven path, resource release, Auto feed gating.

import 'package:aethone/connection/ahre/preflight.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/connection/shadow/shadow_probe.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shadow_support.dart';

class RecordingProber implements PreflightProber {
  final List<PreflightTarget> seen = [];
  @override
  Future<PreflightProbeResult> probe(
      PreflightTarget t, Duration timeout, bool Function() cancelled) async {
    seen.add(t);
    return PreflightProbeResult(t.kind, ProbeVerdict.reachable, 30);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeEngine active;
  late FakeEngine leg;
  late ShadowSessionSnapshot session;
  late ShadowEnvironment env;
  late RecordingProber prober;
  late ShadowHub hub;
  final platformCalls = <String>[];

  ShadowSessionSnapshot snap(ProtocolId mode,
          {int gen = 1,
          bool connected = true,
          bool android = true,
          bool windows = false,
          ConnectionMode cm = ConnectionMode.tunnel}) =>
      ShadowSessionSnapshot(
        connected: connected,
        modeId: mode,
        activePort: active.port,
        // the WARP leg (1819 + offset) lands on the fake leg listener
        portOffset: leg.port - 1819,
        connectionMode: cm,
        generation: gen,
        tunnelSession: gen,
        android: android,
        windows: windows,
      );

  setUp(() async {
    active = await FakeEngine.start();
    leg = await FakeEngine.start();
    env = const ShadowEnvironment(networkKey: 'n:home');
    prober = RecordingProber();
    session = snap(ProtocolId.torChain);
    hub = ShadowHub(
      kv: MemoryShadowKv(),
      autoSchedule: false,
      persistPrefs: false,
      wireProbe: ShadowWireProbe(prober: prober),
      probeTimeout: const Duration(seconds: 2),
    )
      ..credentials = (() => null)
      ..bind(session: () => session, environment: () async => env);
    platformCalls.clear();
    for (final ch in ['aethone/engine', 'aethone/protection', 'aethone/shield']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (c) async {
        platformCalls.add('$ch:${c.method}');
        return null;
      });
    }
  });

  tearDown(() async {
    hub.dispose();
    await active.close();
    await leg.close();
  });

  test('OFF by default: a round opens no socket and records nothing',
      () async {
    expect(hub.enabled, isFalse);
    await hub.runRoundNow();
    hub.recordActiveTrace(port: active.port, ok: true, latencyMs: 50);
    expect(active.accepted + leg.accepted, 0);
    expect(hub.samples, isEmpty);
    expect(hub.advisory.entries, isEmpty);
  });

  test('Tor over WARP: active route AND the WARP leg are probed through '
      'their own listeners; Psiphon/Lantern are reported not evaluable',
      () async {
    await hub.setEnabled(true);
    await hub.runRoundNow();
    expect(active.accepted, greaterThan(0));
    expect(leg.accepted, greaterThan(0));
    final keys = hub.samples.map((s) => s.routeKey).toSet();
    // v2: round 1 also carries the wire supplement (every 3rd round).
    expect(keys, {'active:torChain', 'leg:warp', 'wire:warp'});
    expect(hub.samples.every((s) => s.validity.isValid), isTrue);
    expect(hub.samples.every((s) => s.networkKey == 'n:home'), isTrue);
    final unavailable = hub.advisory.entries
        .where((e) => e.status == ShadowRouteStatus.unavailable)
        .map((e) => e.target.family)
        .toSet();
    // «Tor alone» is a different route from the active «Tor over WARP».
    // v4: + the probe-engine «why not» row (WARP family; no probe host in
    // a test build → «needs an isolated engine»).
    expect(unavailable, {
      ShadowFamily.tor,
      ShadowFamily.psiphon,
      ShadowFamily.lantern,
      ShadowFamily.warp,
    });
    expect(
        hub.advisory.entries
            .firstWhere((e) => e.target.route.key == 'probe:warp')
            .target
            .limit,
        isNot(ShadowLimit.none));
    // only the catalog hosts were requested, nothing else
    for (final h in [...active.connectHosts, ...leg.connectHosts]) {
      expect(ShadowDestinations.all.map((d) => d.host), contains(h));
    }
    // v2: the wire supplement (WARP edge only — never a Tor/Psiphon/
    // Lantern server) runs on round 1 (then every 3rd round).
    expect(prober.seen.map((t) => t.address).toSet(),
        ShadowWireProbe.targets.map((t) => t.address).toSet());
    prober.seen.clear();
    await hub.runRoundNow(); // round 2: no supplement
    expect(prober.seen, isEmpty);
  });

  test('no platform channel is touched (VpnService, Kill Switch, Family '
      'Shield, routing stay as they are)', () async {
    await hub.setEnabled(true);
    await hub.runRoundNow();
    expect(platformCalls, isEmpty);
  });

  test('WARP leg answering warp=off → whole leg round INVALID (never '
      'attributed)', () async {
    leg.warp = 'off';
    await hub.setEnabled(true);
    await hub.runRoundNow();
    final legSamples = hub.samples.where((s) => s.routeKey == 'leg:warp');
    expect(legSamples, isNotEmpty);
    expect(
        legSamples.every(
            (s) => s.validity.reason == InvalidReason.attestationMismatch),
        isTrue);
    final sc = hub.scorer.score('leg:warp', hub.samples,
        nowMs: DateTime.now().millisecondsSinceEpoch, networkKey: 'n:home');
    expect(sc.samples, 0);
  });

  test('stopping Shadow mid-probe: returns fast, records nothing, frees '
      'sockets', () async {
    active.hang = true;
    leg.hang = true;
    await hub.setEnabled(true);
    final round = hub.runRoundNow();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final sw = Stopwatch()..start();
    await hub.setEnabled(false);
    await round;
    expect(sw.elapsedMilliseconds, lessThan(1000));
    expect(hub.samples, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(active.openConnections + leg.openConnections, 0);
  });

  test('active protocol / session change mid-round → samples INVALID',
      () async {
    active.delay = const Duration(milliseconds: 300);
    leg.delay = const Duration(milliseconds: 300);
    await hub.setEnabled(true);
    final round = hub.runRoundNow();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    session = snap(ProtocolId.masque, gen: 2); // user switched protocol
    hub.onSessionChanged();
    await round;
    expect(hub.samples.where((s) => s.validity.isValid), isEmpty);
    expect(
        hub.samples.every(
            (s) => s.validity.reason == InvalidReason.sessionChanged),
        isTrue);
  });

  test('network change during a round → INVALID (networkChanged)', () async {
    active.delay = const Duration(milliseconds: 150);
    await hub.setEnabled(true);
    final round = hub.runRoundNow();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    env = const ShadowEnvironment(networkKey: 'n:cafe');
    await round;
    expect(hub.samples, isNotEmpty);
    expect(
        hub.samples
            .every((s) => s.validity.reason == InvalidReason.networkChanged),
        isTrue);
  });

  test('engine crash: leg listener gone → listenerDown, then back-off',
      () async {
    await leg.close();
    await hub.setEnabled(true);
    await hub.runRoundNow();
    final legS = hub.samples.where((s) => s.routeKey == 'leg:warp').toList();
    expect(legS.map((s) => s.kind),
        [MeasurementKind.proxyReachability, MeasurementKind.experience]);
    expect(legS.every((s) => s.failure == FailureClass.listenerDown), isTrue);
    // active route still measured fine (no cross-attribution)
    expect(
        hub.samples
            .where((s) =>
                s.routeKey == 'active:torChain' &&
                s.kind == MeasurementKind.experience)
            .every((s) => s.ok),
        isTrue);
    for (var i = 0; i < 4; i++) {
      await hub.runRoundNow();
    }
    // after 3 dead rounds the leg is probed only every 4th round
    final dead = hub.samples
        .where((s) =>
            s.routeKey == 'leg:warp' && s.kind == MeasurementKind.experience)
        .length;
    expect(dead, lessThan(5));
  });

  test('dedupe: concurrent requests join one round', () async {
    active.delay = const Duration(milliseconds: 100);
    await hub.setEnabled(true);
    final a = hub.runRoundNow();
    final b = hub.runRoundNow();
    expect(identical(a, b), isTrue);
    await a;
    expect(hub.roundsRun, 1);
  });

  test('not connected / recovering / battery saver: no probe', () async {
    await hub.setEnabled(true);
    session = snap(ProtocolId.masque, connected: false);
    await hub.runRoundNow();
    session = ShadowSessionSnapshot(
        connected: true,
        modeId: ProtocolId.masque,
        activePort: active.port,
        portOffset: 0,
        connectionMode: ConnectionMode.tunnel,
        generation: 3,
        tunnelSession: 3,
        recovering: true);
    await hub.runRoundNow();
    session = snap(ProtocolId.masque);
    env = const ShadowEnvironment(networkKey: 'n:home', batterySaver: true);
    await hub.runRoundNow();
    expect(active.accepted + leg.accepted, 0);
    expect(hub.plan?.pause, ShadowPause.batterySaver);
  });

  test('metered: active route only (no legs, no wire)', () async {
    env = const ShadowEnvironment(networkKey: 'n:home', metered: true);
    await hub.setEnabled(true);
    await hub.runRoundNow();
    expect(active.accepted, greaterThan(0));
    expect(leg.accepted, 0);
    expect(active.connectHosts.length, 2); // trace + 1 check
  });

  test('wire check: Android Psiphon session probes only the WARP edge '
      'targets; Windows tunnel mode never dials direct', () async {
    session = snap(ProtocolId.psiphonOnly);
    await hub.setEnabled(true);
    await hub.runRoundNow();
    expect(prober.seen.map((t) => t.address).toSet(),
        Preflight.targets.map((t) => t.address).toSet());
    prober.seen.clear();
    session = snap(ProtocolId.psiphonOnly, android: false, windows: true);
    await hub.runRoundNow();
    expect(prober.seen, isEmpty);
    expect(
        hub.advisory.entries
            .firstWhere((e) => e.target.route.key == 'wire:warp')
            .target
            .limit,
        ShadowLimit.platformPath);
  });

  test('passive dedupe: the adapter trace is recorded for the active route '
      'only when ports match', () async {
    await hub.setEnabled(true);
    await hub.runRoundNow(); // learns the network key
    final before = hub.samples.length;
    hub.recordActiveTrace(port: active.port + 1, ok: true, latencyMs: 80);
    expect(hub.samples.length, before);
    hub.recordActiveTrace(port: active.port, ok: true, latencyMs: 80);
    expect(hub.samples.length, before + 2);
    hub.recordActiveTrace(port: active.port, ok: false, listenerAlive: false);
    expect(hub.samples.last.failure, FailureClass.listenerDown);
  });

  test('clear history wipes everything', () async {
    await hub.setEnabled(true);
    await hub.runRoundNow();
    expect(hub.samples, isNotEmpty);
    await hub.clearHistory();
    expect(hub.samples, isEmpty);
  });

  test('Auto feed: null while the flag is off; fresh + same session when on',
      () async {
    await hub.setEnabled(true);
    await hub.runRoundNow();
    expect(hub.advisoryForAuto(flag: false), isNull);
    expect(hub.advisoryForAuto(flag: true), isNotNull);
    session = snap(ProtocolId.torChain, gen: 9);
    expect(hub.advisoryForAuto(flag: true), isNull); // other session
  });

  test('scores become KNOWN only after enough fresh valid rounds', () async {
    await hub.setEnabled(true);
    await hub.runRoundNow();
    final e1 = hub.advisory.entries.firstWhere((e) => e.target.isActive);
    expect(e1.status, isNot(ShadowRouteStatus.measured));
    for (var i = 0; i < 4; i++) {
      await hub.runRoundNow();
    }
    final e2 = hub.advisory.entries.firstWhere((e) => e.target.isActive);
    expect(e2.score!.confidence, greaterThan(e1.score!.confidence));
    expect(e2.status, ShadowRouteStatus.measured);
    expect(e2.score!.quality, isNotNull);
  });

  test('bounded data: a round stays within a few KB', () async {
    await hub.setEnabled(true);
    await hub.runRoundNow();
    // 6 probes ≤ 2 KB each + (round 1) the 1.6 KB wire supplement.
    expect(hub.bytesEstimate, lessThanOrEqualTo(6 * 2048 + 1600));
  });
}
