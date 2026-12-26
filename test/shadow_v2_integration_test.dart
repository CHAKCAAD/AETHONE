// Shadow Mode v2 — integration: the hub against fake engines on loopback
// (passive thinning, network-sensor invalidation, exact leg identity,
// crash/timeout cleanup, failure domains, network change, protocol
// change, Auto-feed gating) and the Auto consumers (IAPE plan / failover,
// AHRE scorer / walk) with the evidence (docs/shadow-mode.md §14).
import 'package:aethone/connection/ahre/connection_orchestrator.dart';
import 'package:aethone/connection/ahre/diagnostics_journal.dart';
import 'package:aethone/connection/ahre/network_intelligence.dart';
import 'package:aethone/connection/ahre/preflight.dart';
import 'package:aethone/connection/ahre/route_catalog.dart';
import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/route_policy.dart';
import 'package:aethone/connection/ahre/route_scorer.dart';
import 'package:aethone/connection/ahre/route_store.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shadow_support.dart';

class OkProber implements PreflightProber {
  OkProber({this.udp = ProbeVerdict.reachable});
  final ProbeVerdict udp;
  final List<PreflightTarget> sent = [];
  @override
  Future<PreflightProbeResult> probe(
      PreflightTarget t, Duration timeout, bool Function() cancelled) async {
    sent.add(t);
    return PreflightProbeResult(
        t.kind,
        t.kind == PreflightProbeKind.quicVn ? udp : ProbeVerdict.reachable,
        20);
  }
}

/// A fixed external evidence (the IAPE/AHRE seams, without Shadow).
class FixedEvidence implements IapeExternalEvidence, RouteEvidenceSource {
  FixedEvidence(this.networkKey,
      {this.cand = const {},
      this.route = const {},
      this.networkWide = false,
      this.wire});
  @override
  final String networkKey;
  final Map<String, ({double p, double weight})> cand;
  final Map<String, ({double p, double weight})> route;
  @override
  final bool networkWide;
  @override
  final WireEvidence? wire;
  @override
  ({double p, double weight})? observe(IapeCandidate c) => cand[c.key];
  @override
  ({double p, double weight})? observeRoute(RouteCandidate r) => route[r.key];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('hub v2 against fake engines', () {
    late FakeEngine active;
    late FakeEngine leg;
    late ShadowSessionSnapshot session;
    late ShadowEnvironment env;
    late ShadowHub hub;
    late int clock;

    ShadowSessionSnapshot snap(ProtocolId mode,
            {int gen = 1,
            ProtocolId? legId = ProtocolId.wireguard,
            bool netKnown = false,
            bool netUsable = true,
            bool netValidated = false,
            int netEpoch = 0}) =>
        ShadowSessionSnapshot(
          connected: true,
          modeId: mode,
          activePort: active.port,
          portOffset: leg.port - 1819,
          connectionMode: ConnectionMode.tunnel,
          generation: gen,
          tunnelSession: gen,
          windows: true, // no wire supplement (path not proven) → sockets only
          legId: legId,
          netKnown: netKnown,
          netUsable: netUsable,
          netValidated: netValidated,
          netEpoch: netEpoch,
        );

    setUp(() async {
      active = await FakeEngine.start();
      leg = await FakeEngine.start();
      env = const ShadowEnvironment(networkKey: 'n:home');
      session = snap(ProtocolId.psiphonChain);
      clock = DateTime.now().millisecondsSinceEpoch;
      hub = ShadowHub(
        kv: MemoryShadowKv(),
        autoSchedule: false,
        persistPrefs: false,
        clock: () => clock,
        probeTimeout: const Duration(seconds: 2),
      )
        ..credentials = (() => null)
        ..bind(session: () => session, environment: () async => env);
      for (final ch in ['aethone/engine', 'aethone/protection']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(ch), (c) async => null);
      }
    });

    tearDown(() async {
      hub.dispose();
      await active.close();
      await leg.close();
    });

    test('the leg is filed under its exact route; Auto evidence appears only '
        'after enough fresh rounds, and every gate turns it off', () async {
      await hub.setEnabled(true);
      await hub.runRoundNow();
      expect(hub.samples.map((s) => s.routeKey).toSet(),
          {'active:psiphonChain', 'leg:warp:wireguard'});
      expect(hub.autoEvidence('n:home'), isNull); // one round is not enough
      for (var i = 0; i < 3; i++) {
        clock += 60000;
        await hub.runRoundNow();
      }
      final e = hub.autoEvidence('n:home', flag: true);
      expect(e, isNotNull);
      expect(e!.candidates.keys, ['wireguard']); // never the active route
      expect(e.candidates['wireguard']!.weight,
          lessThanOrEqualTo(ShadowAutoPolicy.maxWeight));
      expect(hub.autoEvidence('n:other', flag: true), isNull);
      expect(hub.autoEvidence('n:home', flag: false), isNull); // kill flag
      await hub.setAutoFeed(false);
      expect(hub.autoEvidence('n:home', flag: true), isNull); // user setting
      await hub.setAutoFeed(true);
      await hub.setEnabled(false);
      expect(hub.autoEvidence('n:home', flag: true), isNull); // Shadow off
    });

    test('docs §16 (B4): no Auto evidence for an UNIDENTIFIED network — '
        'every unknown network shares one key', () async {
      env = const ShadowEnvironment(networkKey: 'c:unknown:v4');
      await hub.setEnabled(true);
      for (var i = 0; i < 4; i++) {
        clock += 60000;
        await hub.runRoundNow();
      }
      expect(hub.samples, isNotEmpty); // still measured and shown
      expect(hub.autoEvidence('c:unknown:v4', flag: true), isNull);
      expect(hub.autoEvidence('c:unknown:dual', flag: true), isNull);
      // …and no per-network memory is learned under the shared key.
      expect(hub.selfTestInputs().memory.networks, 0);
    });

    test('passive traces are thinned: one per 2 min unless the outcome flips',
        () async {
      await hub.setEnabled(true);
      hub.debugSetNetworkKey('n:home');
      int exp() => hub.samples
          .where((s) => s.kind == MeasurementKind.experience)
          .length;
      for (var i = 0; i < 8; i++) {
        hub.recordActiveTrace(port: active.port, ok: true, latencyMs: 80);
        clock += 15000; // the adapter's ~30 s / 5 s ticks
      }
      expect(exp(), 1);
      hub.recordActiveTrace(port: active.port, ok: false);
      expect(exp(), 2); // a flip is always kept
      clock += 130000;
      hub.recordActiveTrace(port: active.port, ok: false);
      expect(exp(), 3);
    });

    test('a network-sensor disruption mid-round invalidates the round',
        () async {
      active.delay = const Duration(milliseconds: 150);
      await hub.setEnabled(true);
      final f = hub.runRoundNow();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      session = snap(ProtocolId.psiphonChain, netEpoch: 1); // same stamp
      await f;
      expect(hub.samples, isNotEmpty);
      expect(
          hub.samples.every(
              (s) => s.validity.reason == InvalidReason.networkChanged),
          isTrue);
      // invalid rounds teach nothing (memory, calibration)
      expect(hub.history.memory.isEmpty, isTrue);
    });

    test('active protocol change mid-round → sessionChanged; the next round '
        'is filed under the new route', () async {
      active.delay = const Duration(milliseconds: 150);
      await hub.setEnabled(true);
      final f = hub.runRoundNow();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      session = snap(ProtocolId.torChain, gen: 2);
      hub.onSessionChanged();
      await f;
      expect(
          hub.samples.where((s) => s.validity.isValid), isEmpty);
      active.delay = Duration.zero;
      await hub.runRoundNow();
      expect(hub.samples.where((s) => s.validity.isValid).map((s) => s.routeKey),
          contains('active:torChain'));
    });

    test('an isolated engine crash (drop on accept) and a hang (timeout) are '
        'contained: the round ends, sockets are released, the active route is '
        'unaffected', () async {
      leg.dropOnAccept = true;
      await hub.setEnabled(true);
      await hub.runRoundNow();
      final legS =
          hub.samples.where((s) => s.routeKey == 'leg:warp:wireguard').toList();
      expect(legS.where((s) => s.ok && s.kind == MeasurementKind.experience),
          isEmpty);
      expect(
          hub.samples.where((s) =>
              s.routeKey == 'active:psiphonChain' &&
              s.kind == MeasurementKind.experience &&
              s.ok),
          isNotEmpty);
      leg
        ..dropOnAccept = false
        ..hang = true;
      clock += 60000;
      final sw = Stopwatch()..start();
      await hub.runRoundNow();
      expect(sw.elapsed, lessThan(const Duration(seconds: 12)));
      expect(
          hub.samples.where((s) =>
              s.routeKey == 'leg:warp:wireguard' &&
              s.failure == FailureClass.timeout),
          isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(leg.openConnections, 0);
      expect(active.openConnections, 0);
    });

    test('«Tor over WARP» and its WARP leg failing together are counted as a '
        'WARP fault, not «network down»; the OS «down» verdict is honoured',
        () async {
      active.replyCode = 0x01;
      leg.replyCode = 0x01;
      session = snap(ProtocolId.torChain);
      await hub.setEnabled(true);
      await hub.runRoundNow();
      final exp =
          hub.samples.where((s) => s.kind == MeasurementKind.experience);
      expect(exp.where((s) => s.failure == FailureClass.networkOffline),
          isEmpty);
      expect(hub.offlineRounds, 0);
      clock += 60000;
      session = snap(ProtocolId.torChain, netKnown: true, netUsable: false);
      await hub.runRoundNow();
      expect(
          hub.samples
              .where((s) =>
                  s.kind == MeasurementKind.experience &&
                  s.failure == FailureClass.networkOffline)
              .isNotEmpty,
          isTrue);
      expect(hub.offlineRounds, 1);
    });

    test('a new network: evidence of the old one never scores the new one',
        () async {
      await hub.setEnabled(true);
      for (var i = 0; i < 4; i++) {
        await hub.runRoundNow();
        clock += 60000;
      }
      expect(hub.autoEvidence('n:home', flag: true), isNotNull);
      env = const ShadowEnvironment(networkKey: 'n:cafe');
      await hub.runRoundNow();
      expect(hub.autoEvidence('n:cafe', flag: true), isNull);
      expect(hub.autoEvidence('n:home', flag: true), isNull);
      final leg = hub.advisory.entries
          .firstWhere((e) => e.target.route.key == 'leg:warp:wireguard');
      expect(leg.score!.known, isFalse); // one round on the cafe network
    });

    test('valid rounds feed the per-network memory and calibration', () async {
      await hub.setEnabled(true);
      for (var i = 0; i < 3; i++) {
        await hub.runRoundNow();
        clock += 60000;
      }
      expect(hub.history.memory.of('n:home', 'leg:warp:wireguard'), isNotNull);
      expect(hub.calibration.count('leg:warp:wireguard'), greaterThan(0));
      await hub.clearHistory();
      expect(hub.history.memory.isEmpty, isTrue);
      expect(hub.calibration.count('leg:warp:wireguard'), 0);
    });
  });

  group('IAPE consumes evidence weakly', () {
    const home = NetworkContext(transport: 'wifi', id: 'aaaaaaaaaaaa');
    IntelligentProtocolEngine eng() => IntelligentProtocolEngine(
          store: IapeStore(MemoryIapeKv()),
          candidates: IapeCandidates.ladder(h2First: false, lanternOk: true),
          clock: () => DateTime.utc(2026, 12, 22, 12),
        );

    test('bounded nudge on the success posterior; real attempts dominate', () {
      final e = eng();
      const c = IapeCandidates.wireguard;
      e.recordAttempt(home, IapeCandidates.masqueH3, ok: true, connectMs: 3000);
      final base = e.score(home, c).successP;
      final ev = FixedEvidence(home.key,
          cand: {'wireguard': (p: 1.0, weight: 5.0)}); // over the cap
      final up = e.score(home, c, external: ev).successP;
      expect(up, greaterThan(base));
      // capped at 0.5 pseudo-attempts against the prior's 2.0
      expect(up - base, lessThanOrEqualTo(0.5 * (1 - base) / 2.5 + 1e-9));
      for (var i = 0; i < 20; i++) {
        e.recordAttempt(home, c, ok: false);
      }
      final real = e.score(home, c).successP;
      final withEv = e.score(home, c, external: ev).successP;
      expect(withEv - real, lessThan(0.03)); // 20 real failures dominate
    });

    test('another network\'s evidence is ignored', () {
      final e = eng();
      final ev = FixedEvidence('n:elsewhere',
          cand: {'wireguard': (p: 0.0, weight: 0.5)});
      expect(e.score(home, IapeCandidates.wireguard, external: ev).successP,
          e.score(home, IapeCandidates.wireguard).successP);
    });

    test('cold start: the exploration ladder is not reordered', () {
      final e = eng();
      final ev = FixedEvidence(home.key,
          cand: {'lantern': (p: 1.0, weight: 0.5)});
      expect(e.plan(home, external: ev).entries.map((x) => x.candidate.key),
          e.plan(home).entries.map((x) => x.candidate.key));
    });

    test('evidence can reorder close candidates with history', () {
      final e = eng();
      e
        ..recordAttempt(home, IapeCandidates.masqueH3, ok: true, connectMs: 3000)
        ..recordAttempt(home, IapeCandidates.masqueH2, ok: true, connectMs: 3000);
      final bad = FixedEvidence(home.key,
          cand: {'masque-h3': (p: 0.0, weight: 0.5)});
      final p1 = e.plan(home).entries.map((x) => x.candidate.key).toList();
      final p2 =
          e.plan(home, external: bad).entries.map((x) => x.candidate.key).toList();
      expect(p2.indexOf('masque-h3'), greaterThanOrEqualTo(p1.indexOf('masque-h3')));
    });

    test('network-wide verdict → retry the same, never a switch; the switch '
        'budget still ends in give-up (no flapping)', () {
      final e = eng();
      final wide = FixedEvidence(home.key, networkWide: true);
      const c = IapeCandidates.masqueH3;
      final got = [
        for (var i = 0; i < 4; i++)
          e.onDegraded(home, c,
              uptime: const Duration(seconds: 5), external: wide),
      ];
      expect(got.take(3), everyElement(FailoverAction.retrySame));
      expect(got.last, FailoverAction.giveUp);
      // without the verdict a short-lived session switches
      expect(eng().onDegraded(home, c, uptime: const Duration(seconds: 5)),
          FailoverAction.switchNext);
    });
  });

  group('AHRE consumes evidence weakly', () {
    const ctx = ScoreContext(network: 'n:x', cls: 'c:wifi:v4');
    RouteCandidate route(ProtocolId t, {bool h2 = false}) =>
        RouteTiles.routeOf(t, h2: h2)!;

    test('a route observation moves the bootstrap stage only, capped', () {
      final s = RouteScorer(RouteStore(MemoryIapeKv()));
      final r = route(ProtocolId.wireguard);
      final base = s.score(ctx, r, 1);
      final x = FixedEvidence('n:x', route: {r.key: (p: 0.0, weight: 9.0)});
      final got = s.score(ctx, r, 1, extra: x);
      final b0 = base.stageP[RouteStage.bootstrap]!;
      expect(got.stageP[RouteStage.bootstrap],
          closeTo(2 * b0 / 2.5, 1e-9)); // weight capped at 0.5 vs prior 2
      for (final st in RouteStage.values) {
        if (st == RouteStage.bootstrap) continue;
        expect(got.stageP[st], base.stageP[st]);
      }
      final other = FixedEvidence('n:y', route: {r.key: (p: 0.0, weight: 0.5)});
      expect(s.score(ctx, r, 1, extra: other).pSuccess, base.pSuccess);
    });

    test('walk: fresh Shadow wire evidence replaces the preflight (no probes '
        'sent) and orders H2 first when UDP is blocked', () async {
      final store = RouteStore(MemoryIapeKv());
      final journal = DiagnosticsJournal();
      var now = 1800000000000;
      final orch = ConnectionOrchestrator(
        catalog: RouteCatalog.forPlatform(PlatformCaps.android),
        scorer: RouteScorer(store),
        journal: journal,
        clock: () => now,
      );
      const net = NetworkContext(transport: 'wifi', id: 'ab12cd34');
      final profile =
          NetworkIntelligence(store).profile(net, const PowerState());
      final prober = OkProber();
      final tried = <RouteCandidate>[];
      final res = await orch.walk(
        intent: RouteIntent(
          anchor: route(ProtocolId.masque),
          scope: AutoScope.compatible,
          allowTransportSwitch: true,
        ),
        profile: profile,
        preflight: prober,
        cancelled: () => false,
        shadow: FixedEvidence(net.key, wire: WireEvidence.udpBlocked),
        run: (r, w) async {
          tried.add(r);
          now += 1000;
          return const AttemptOutcome(ok: true, dataPathProven: true);
        },
      );
      expect(res.end, WalkEnd.connected);
      expect(prober.sent, isEmpty);
      expect(
          journal.entries
              .where((e) => e.kind == JournalKind.preflightSkipped)
              .single
              .code,
          PreflightSkip.hasEvidence.name);
      expect(tried.first, route(ProtocolId.masque, h2: true));
    });

    test('walk: evidence of another network is ignored (preflight runs)',
        () async {
      final store = RouteStore(MemoryIapeKv());
      var now = 1800000000000;
      final orch = ConnectionOrchestrator(
        catalog: RouteCatalog.forPlatform(PlatformCaps.android),
        scorer: RouteScorer(store),
        journal: DiagnosticsJournal(),
        clock: () => now,
      );
      const net = NetworkContext(transport: 'wifi', id: 'ab12cd34');
      final prober = OkProber();
      await orch.walk(
        intent: RouteIntent(
          anchor: route(ProtocolId.masque),
          scope: AutoScope.compatible,
          allowTransportSwitch: true,
        ),
        profile: NetworkIntelligence(store).profile(net, const PowerState()),
        preflight: prober,
        cancelled: () => false,
        shadow: FixedEvidence('n:other', wire: WireEvidence.udpBlocked),
        run: (r, w) async {
          now += 1000;
          return const AttemptOutcome(ok: true, dataPathProven: true);
        },
      );
      expect(prober.sent, isNotEmpty);
    });
  });
}
