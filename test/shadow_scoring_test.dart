// Shadow Mode — scoring, confidence, history bounds, round analysis,
// anomalies, capability map, scheduling and the recommendation hysteresis.
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/shadow/shadow_capability.dart';
import 'package:aethone/connection/shadow/shadow_history.dart';
import 'package:aethone/connection/shadow/shadow_model.dart';
import 'package:aethone/connection/shadow/shadow_policy.dart';
import 'package:aethone/connection/shadow/shadow_probe.dart' show TraceExpectation;
import 'package:aethone/connection/shadow/shadow_scorer.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

const net = 'n:test';
const min = 60 * 1000;

ShadowSample exp(String r, int at, bool ok,
        {FailureClass f = FailureClass.timeout,
        String d = 'gstatic-204',
        String n = net,
        Validity v = const Validity.valid(),
        int? round}) =>
    ShadowSample(
      routeKey: r,
      destinationId: d,
      kind: MeasurementKind.experience,
      atMs: at,
      ok: ok,
      failure: ok ? FailureClass.none : f,
      validity: v,
      networkKey: n,
      round: round,
    );

ShadowSample lat(String r, int at, int ms, {String d = 'gstatic-204'}) =>
    ShadowSample(
      routeKey: r,
      destinationId: d,
      kind: MeasurementKind.pathQuality,
      atMs: at,
      ok: true,
      failure: FailureClass.none,
      validity: const Validity.valid(),
      networkKey: net,
      latencyMs: ms,
    );

/// [n] healthy rounds over 3 destinations, every [step] ms up to [now].
List<ShadowSample> healthy(String r, int now, int n,
    {int ms = 120, int step = 2 * min, bool ok = true}) {
  final out = <ShadowSample>[];
  const ds = ['cf-trace', 'gstatic-204', 'msft-ncsi'];
  for (var i = 0; i < n; i++) {
    final at = now - (n - 1 - i) * step;
    for (final d in ds) {
      out.add(exp(r, at, ok, d: d));
      if (ok) out.add(lat(r, at, ms + (i % 3) * 5, d: d));
    }
  }
  return out;
}

void main() {
  const scorer = ShadowScorer();
  const now = 100 * 60 * min;

  group('scorer', () {
    test('Wilson lower bound: small samples are not trusted', () {
      expect(ShadowScorer.wilsonLower(1, 1), lessThan(0.25));
      expect(ShadowScorer.wilsonLower(100, 100), greaterThan(0.95));
      expect(ShadowScorer.wilsonLower(0, 0), 0);
      expect(ShadowScorer.wilsonLower(5, 10),
          closeTo(0.237, 0.01)); // textbook value
    });

    test('unmeasured is unknown, never zero', () {
      final s = scorer.score('x', const [], nowMs: now, networkKey: net);
      expect(s.quality, isNull);
      expect(s.known, isFalse);
      expect(s.successRate, isNull);
      expect(s.confidence, 0);
      expect(s.lossRate, isNull);
    });

    test('one sample: low confidence → no score', () {
      final s = scorer.score('x', [exp('x', now, true)],
          nowMs: now, networkKey: net);
      expect(s.successRate, 1);
      expect(s.confidence, lessThan(ShadowScorer.minConfidence));
      expect(s.quality, isNull);
    });

    test('confidence grows with samples and coverage', () {
      final few = scorer.score('x', healthy('x', now, 1),
          nowMs: now, networkKey: net);
      final many = scorer.score('x', healthy('x', now, 6),
          nowMs: now, networkKey: net);
      expect(many.confidence, greaterThan(few.confidence));
      expect(many.coverage, 1);
      expect(many.known, isTrue);
      expect(many.quality, greaterThan(50));
    });

    test('time decay: old evidence weighs less; stale after 45 min', () {
      final fresh = scorer.score('x', healthy('x', now, 6),
          nowMs: now, networkKey: net);
      final old = scorer.score('x', healthy('x', now - 60 * min, 6),
          nowMs: now, networkKey: net);
      expect(old.nEff, lessThan(fresh.nEff));
      expect(old.freshness, lessThan(0.1));
      expect(scorer.isStale(old, now), isTrue);
      expect(scorer.isStale(fresh, now), isFalse);
      expect(old.quality, isNull); // stale data does not produce a score
    });

    test('invalid samples and other networks are never scored', () {
      final s = scorer.score('x', [
        for (var i = 0; i < 20; i++)
          exp('x', now, true,
              v: const Validity.invalid(InvalidReason.sessionChanged)),
        for (var i = 0; i < 20; i++) exp('x', now, true, n: 'n:other'),
      ], nowMs: now, networkKey: net);
      expect(s.samples, 0);
      expect(s.known, isFalse);
    });

    test('destination outage and offline network do not count against the '
        'route', () {
      final base = healthy('x', now, 5);
      final withOutage = [
        ...base,
        for (var i = 0; i < 10; i++)
          exp('x', now, false, f: FailureClass.destinationOutage),
        for (var i = 0; i < 10; i++)
          exp('x', now, false, f: FailureClass.networkOffline),
      ];
      final a = scorer.score('x', base, nowMs: now, networkKey: net);
      final b = scorer.score('x', withOutage, nowMs: now, networkKey: net);
      expect(b.successRate, a.successRate);
    });

    test('failing route scores lower; dominant failure is reported', () {
      final good = scorer.score('g', healthy('g', now, 6),
          nowMs: now, networkKey: net);
      final mixed = [
        ...healthy('b', now, 3),
        for (var i = 0; i < 9; i++)
          exp('b', now - i * min, false, f: FailureClass.protocolFailure),
      ];
      final bad = scorer.score('b', mixed, nowMs: now, networkKey: net);
      expect(bad.successRate!, lessThan(good.successRate!));
      expect(bad.dominantFailure, FailureClass.protocolFailure);
      expect(bad.recentFailureRate, greaterThan(0.3));
      if (bad.quality != null) expect(bad.quality!, lessThan(good.quality!));
    });

    test('latency EWMA, median and jitter', () {
      final s = scorer.score(
          'x',
          [
            ...healthy('x', now, 6, ms: 100),
            lat('x', now, 100),
            lat('x', now, 300),
            lat('x', now, 100),
          ],
          nowMs: now,
          networkKey: net);
      expect(s.latencyEwmaMs, isNotNull);
      expect(s.jitterMs, greaterThan(0));
      expect(s.stability, inInclusiveRange(0, 1));
      expect(s.latencyMedianMs, isNotNull);
    });
  });

  group('history', () {
    test('bounded per route, in total and by TTL; persist/load round trip',
        () async {
      final kv = MemoryShadowKv();
      final h = ShadowHistory(kv);
      h.addAll([
        for (var i = 0; i < ShadowHistory.maxPerRoute + 50; i++)
          exp('a', now - i, true),
        exp('old', now - const Duration(hours: 25).inMilliseconds, true),
      ], nowMs: now);
      expect(h.samples.where((s) => s.routeKey == 'a').length,
          ShadowHistory.maxPerRoute);
      expect(h.samples.where((s) => s.routeKey == 'old'), isEmpty);
      for (var r = 0; r < 10; r++) {
        h.addAll([for (var i = 0; i < 300; i++) exp('r$r', now - i, true)],
            nowMs: now);
      }
      expect(h.length, lessThanOrEqualTo(ShadowHistory.maxSamples));
      await h.persist();
      final h2 = ShadowHistory(kv);
      await h2.load(nowMs: now);
      expect(h2.length, h.length);
      await h2.clear();
      expect(h2.length, 0);
      expect(kv.value, isNull);
    });

    test('corrupt store loads empty; cancelled samples are never stored',
        () async {
      final kv = MemoryShadowKv()..value = '{not json';
      final h = ShadowHistory(kv);
      await h.load(nowMs: now);
      expect(h.length, 0);
      h.addAll([exp('a', now, false, f: FailureClass.cancelled)], nowMs: now);
      expect(h.length, 0);
    });

    test('stored samples carry no address or host', () {
      final j = exp('active:torChain', now, true).toJson().toString();
      expect(j, isNot(contains('.com')));
      expect(j, isNot(contains('127.0.0.1')));
    });
  });

  group('round analysis', () {
    ShadowSample s(MeasurementKind k, bool ok, FailureClass f,
            {String d = 'gstatic-204', String r = 'x'}) =>
        ShadowSample(
            routeKey: r,
            destinationId: d,
            kind: k,
            atMs: now,
            ok: ok,
            failure: ok ? FailureClass.none : f,
            validity: const Validity.valid(),
            networkKey: net);

    test('engine answers but no name resolves → DNS failure', () {
      final out = ShadowRoundAnalysis.classifyRoute([
        s(MeasurementKind.engineHealth, true, FailureClass.none),
        s(MeasurementKind.destinationConnect, false, FailureClass.hostUnreachable),
        s(MeasurementKind.destinationConnect, false, FailureClass.hostUnreachable,
            d: 'cf-trace'),
      ]);
      expect(out.where((e) => !e.ok).every((e) => e.failure == FailureClass.dnsFailure),
          isTrue);
    });

    test('one destination fails while others pass → destination outage', () {
      final out = ShadowRoundAnalysis.classifyRoute([
        s(MeasurementKind.engineHealth, true, FailureClass.none),
        s(MeasurementKind.experience, true, FailureClass.none, d: 'cf-trace'),
        s(MeasurementKind.experience, false, FailureClass.timeout, d: 'msft-ncsi'),
      ]);
      expect(out.last.failure, FailureClass.destinationOutage);
      expect(out.last.failure.countsAgainstRoute, isFalse);
    });

    test('everything fails on a dead engine → stays a route failure', () {
      final out = ShadowRoundAnalysis.classifyRoute([
        s(MeasurementKind.proxyReachability, false, FailureClass.listenerDown),
      ]);
      expect(out.single.failure, FailureClass.listenerDown);
    });

    test('all INDEPENDENT routes fail every destination → network, not '
        'protocol (v2: disjoint failure domains required)', () {
      ShadowTarget t(String k, Set<ShadowFamily> d) => ShadowTarget(
          route: ShadowRouteId(k, protocol: ProtocolId.masque),
          category: ShadowCategory.independent,
          method: ShadowProbeMethod.socks,
          dependsOn: d);
      final out = ShadowRoundAnalysis.classifyNetwork([
        s(MeasurementKind.engineHealth, true, FailureClass.none, r: 'a'),
        s(MeasurementKind.experience, false, FailureClass.timeout, r: 'a'),
        s(MeasurementKind.engineHealth, true, FailureClass.none, r: 'b'),
        s(MeasurementKind.experience, false, FailureClass.timeout, r: 'b'),
      ], targets: {
        'a': t('a', {ShadowFamily.psiphon}),
        'b': t('b', {ShadowFamily.warp}),
      });
      expect(
          out
              .where((e) => e.kind == MeasurementKind.experience)
              .every((e) => e.failure == FailureClass.networkOffline),
          isTrue);
    });
  });

  group('anomalies', () {
    test('success drop: transient, then persistent after 3 rounds', () {
      final t = ShadowAnomalyTracker();
      final hist = [
        ...healthy('x', now - 30 * min, 8),
        for (var i = 0; i < 6; i++)
          exp('x', now - i * min, false, f: FailureClass.protocolFailure),
      ];
      expect(t.detect('x', hist, nowMs: now, networkKey: net),
          AnomalyKind.successDrop);
      expect(t.observe('x', AnomalyKind.successDrop, nowMs: now).persistence,
          AnomalyPersistence.transient);
      t.observe('x', AnomalyKind.successDrop, nowMs: now + min);
      expect(
          t.observe('x', AnomalyKind.successDrop, nowMs: now + 2 * min)
              .persistence,
          AnomalyPersistence.persistent);
      expect(t.observe('x', AnomalyKind.none, nowMs: now + 3 * min).kind,
          AnomalyKind.none);
    });

    test('latency spike detected; steady route is not anomalous', () {
      final t = ShadowAnomalyTracker();
      final steady = healthy('x', now, 20, ms: 100);
      expect(t.detect('x', steady, nowMs: now, networkKey: net),
          AnomalyKind.none);
      final spiky = [
        ...healthy('x', now - 30 * min, 8, ms: 100),
        for (var i = 0; i < 4; i++) lat('x', now - i * min, 600),
      ];
      expect(t.detect('x', spiky, nowMs: now, networkKey: net),
          AnomalyKind.latencySpike);
    });
  });

  group('capability map', () {
    ShadowSessionSnapshot snap(ProtocolId m,
            {ConnectionMode mode = ConnectionMode.tunnel,
            bool android = false,
            bool windows = false,
            bool connected = true}) =>
        ShadowSessionSnapshot(
          connected: connected,
          modeId: m,
          activePort: 1820,
          portOffset: 0,
          connectionMode: mode,
          generation: 1,
          tunnelSession: 1,
          android: android,
          windows: windows,
        );

    test('Tor over WARP exposes the WARP leg on 1819 (category 1)', () {
      final m = ShadowCapability.map(snap(ProtocolId.torChain, android: true));
      final active = m.firstWhere((t) => t.isActive);
      expect(active.category, ShadowCategory.independent);
      expect(active.expectation, TraceExpectation.tor);
      final leg = m.firstWhere((t) => t.route.key == 'leg:warp');
      expect(leg.port, 1819);
      expect(leg.expectation, TraceExpectation.warp);
      expect(leg.sharesActiveEngine, isTrue);
      // Psiphon & Lantern: not evaluable now, with reasons
      // v4 (docs §17.6): Tor/Psiphon need an isolated engine AND an
      // informed opt-in (not offered in this version).
      expect(
          m.firstWhere((t) => t.family == ShadowFamily.psiphon).limit,
          ShadowLimit.explicitOptInRequired);
      expect(m.firstWhere((t) => t.family == ShadowFamily.lantern).limit,
          ShadowLimit.singleInstanceSidecar);
      // v2: beside a measured WARP route the wire check is only a
      // supplement (Auto's per-wire evidence), never its own row.
      expect(
          m.where((t) => t.method == ShadowProbeMethod.wire)
              .every((t) => t.supplement),
          isTrue);
    });

    test('WARP over Lantern exposes the Lantern leg on 1822', () {
      final m = ShadowCapability.map(snap(ProtocolId.lanternReverse));
      expect(m.firstWhere((t) => t.route.key == 'leg:lantern').port, 1822);
      expect(m.firstWhere((t) => t.isActive).expectation,
          TraceExpectation.warp);
    });

    test('reverse Tor/Psiphon: carrier port unknown → no leg', () {
      final m = ShadowCapability.map(snap(ProtocolId.torReverse, android: true));
      expect(m.where((t) => t.route.key.startsWith('leg:')), isEmpty);
    });

    test('wire check: valid on Android; Windows only in proxy mode', () {
      Iterable<ShadowTarget> wire(ShadowSessionSnapshot s) => ShadowCapability
          .map(s)
          .where((t) => t.route.key == 'wire:warp');
      expect(wire(snap(ProtocolId.psiphonOnly, android: true)).single.method,
          ShadowProbeMethod.wire);
      final winTun = wire(snap(ProtocolId.psiphonOnly, windows: true)).single;
      expect(winTun.method, ShadowProbeMethod.none);
      expect(winTun.limit, ShadowLimit.platformPath);
      expect(
          wire(snap(ProtocolId.psiphonOnly,
                  windows: true, mode: ConnectionMode.proxy))
              .single
              .method,
          ShadowProbeMethod.wire);
    });

    test('plain WARP: the wire check is only a supplement (v2)', () {
      final m = ShadowCapability.map(snap(ProtocolId.masque, android: true));
      expect(m.where((t) => t.route.key == 'wire:warp').single.supplement,
          isTrue);
      // Windows tunnel: the path is not proven → no supplement at all.
      expect(
          ShadowCapability.map(snap(ProtocolId.masque, windows: true))
              .where((t) => t.route.key == 'wire:warp'),
          isEmpty);
      expect(m.firstWhere((t) => t.isActive).expectation, TraceExpectation.warp);
    });

    test('not connected: nothing probeable', () {
      final m = ShadowCapability.map(ShadowSessionSnapshot.idle);
      expect(m.every((t) => !t.probeable), isTrue);
      expect(m.every((t) => t.limit == ShadowLimit.notConnected), isTrue);
    });

    test('port offset applies to the legs (test displacement)', () {
      const s = ShadowSessionSnapshot(
        connected: true,
        modeId: ProtocolId.psiphonChain,
        activePort: 1821 + 7,
        portOffset: 7,
        connectionMode: ConnectionMode.proxy,
        generation: 1,
        tunnelSession: 0,
      );
      expect(ShadowCapability.map(s)
          .firstWhere((t) => t.route.key == 'leg:warp')
          .port, 1826);
    });
  });

  group('scheduler', () {
    const on = ShadowSessionSnapshot(
      connected: true,
      modeId: ProtocolId.masque,
      activePort: 1819,
      portOffset: 0,
      connectionMode: ConnectionMode.tunnel,
      generation: 1,
      tunnelSession: 1,
    );
    const env = ShadowEnvironment(networkKey: net);

    test('pauses: disabled, not connected, recovering, battery saver', () {
      ShadowPause p(
              {bool enabled = true,
              ShadowSessionSnapshot s = on,
              ShadowEnvironment e = env}) =>
          ShadowScheduler.plan(
                  enabled: enabled,
                  session: s,
                  env: e,
                  activity: ShadowActivity.balanced,
                  degraded: false)
              .pause;
      expect(p(enabled: false), ShadowPause.disabled);
      expect(p(s: ShadowSessionSnapshot.idle), ShadowPause.notConnected);
      expect(
          p(
              s: const ShadowSessionSnapshot(
                  connected: true,
                  modeId: ProtocolId.masque,
                  activePort: 1819,
                  portOffset: 0,
                  connectionMode: ConnectionMode.tunnel,
                  generation: 1,
                  tunnelSession: 1,
                  recovering: true)),
          ShadowPause.recovering);
      expect(
          p(e: const ShadowEnvironment(networkKey: net, batterySaver: true)),
          ShadowPause.batterySaver);
      expect(p(), ShadowPause.none);
    });

    test('adaptive: sparse when stable, denser when degraded; bounded', () {
      Duration i(
              {bool degraded = false,
              ShadowEnvironment e = env,
              ShadowActivity a = ShadowActivity.balanced,
              int off = 0}) =>
          ShadowScheduler.plan(
                  enabled: true,
                  session: on,
                  env: e,
                  activity: a,
                  degraded: degraded,
                  consecutiveOfflineRounds: off)
              .interval;
      expect(i(), const Duration(minutes: 10));
      expect(i(degraded: true), const Duration(minutes: 2));
      expect(i(e: const ShadowEnvironment(networkKey: net, metered: true)),
          const Duration(minutes: 20));
      expect(i(e: const ShadowEnvironment(networkKey: net, foreground: false)),
          const Duration(minutes: 30));
      expect(i(a: ShadowActivity.high, degraded: true),
          const Duration(seconds: 60));
      expect(i(off: 5), ShadowScheduler.ceiling);
      expect(i(a: ShadowActivity.high, degraded: true) >= ShadowScheduler.floor,
          isTrue);
    });

    test('metered: no legs, no wire probes, trace + 1 check only', () {
      final p = ShadowScheduler.plan(
          enabled: true,
          session: on,
          env: const ShadowEnvironment(networkKey: net, metered: true),
          activity: ShadowActivity.balanced,
          degraded: false);
      expect(p.includeLegs, isFalse);
      expect(p.includeWire, isFalse);
      expect(p.extraDestinations, 1);
    });
  });

  group('recommender (hysteresis)', () {
    ShadowAdvisoryEntry entry(String key, double q, double conf,
        {bool active = false,
        ShadowFamily fam = ShadowFamily.warp,
        ShadowCategory cat = ShadowCategory.independent,
        ShadowRouteStatus st = ShadowRouteStatus.measured,
        double lower = 0.9}) {
      return ShadowAdvisoryEntry(
        target: ShadowTarget(
          route: ShadowRouteId(key, protocol: ProtocolId.masque),
          category: cat,
          method: ShadowProbeMethod.socks,
          family: fam,
          isActive: active,
        ),
        score: ShadowScore(
          routeKey: key,
          samples: 30,
          nEff: 20,
          successLower: lower,
          freshness: 1,
          coverage: 1,
          confidence: conf,
          quality: q,
        ),
        status: st,
        anomaly: RouteAnomaly.none,
      );
    }

    test('needs margin, confidence, 3 rounds AND 10 minutes', () {
      final r = ShadowRecommender();
      final es = [
        entry('active:psiphonChain', 50, 0.9, active: true,
            fam: ShadowFamily.psiphon),
        entry('leg:warp', 80, 0.9),
      ];
      expect(r.evaluate(es, nowMs: now), isNull);
      expect(r.evaluate(es, nowMs: now + min), isNull);
      expect(r.evaluate(es, nowMs: now + 2 * min), isNull); // 3 rounds, <10min
      final rec = r.evaluate(es, nowMs: now + 11 * min);
      expect(rec?.routeKey, 'leg:warp');
      expect(rec!.margin, 30);
    });

    test('small margin, low confidence, stale or health-check-only → none',
        () {
      for (final es in [
        [entry('a', 50, 0.9, active: true), entry('b', 60, 0.9)],
        [entry('a', 50, 0.9, active: true), entry('b', 90, 0.4)],
        [entry('a', 50, 0.3, active: true), entry('b', 90, 0.9)],
        [
          entry('a', 50, 0.9, active: true),
          entry('b', 90, 0.9, st: ShadowRouteStatus.stale)
        ],
        [
          entry('a', 50, 0.9, active: true),
          entry('b', 90, 0.9, cat: ShadowCategory.healthCheckOnly)
        ],
      ]) {
        final r = ShadowRecommender(minStable: Duration.zero, minRounds: 1);
        expect(r.evaluate(es, nowMs: now), isNull);
      }
    });

    test('never recommends a privacy downgrade (Tor → non-Tor)', () {
      final r = ShadowRecommender(minStable: Duration.zero, minRounds: 1);
      final es = [
        entry('active:torChain', 30, 0.9, active: true, fam: ShadowFamily.tor),
        entry('leg:warp', 95, 0.9),
      ];
      expect(r.evaluate(es, nowMs: now), isNull);
    });

    test('cooldown: no new recommendation inside 30 min', () {
      final r = ShadowRecommender(minStable: Duration.zero, minRounds: 1);
      final a = [entry('act', 40, 0.9, active: true), entry('b', 90, 0.9)];
      expect(r.evaluate(a, nowMs: now)?.routeKey, 'b');
      final c = [entry('act', 40, 0.9, active: true), entry('c', 99, 0.9)];
      expect(r.evaluate(c, nowMs: now + min), isNull);
      expect(r.evaluate(c, nowMs: now + 31 * min)?.routeKey, 'c');
    });
  });
}
