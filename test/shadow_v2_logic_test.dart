// Shadow Mode v2 — pure logic: failure domains, network control, trend,
// diagnosis, paired comparison, calibration, per-network memory, compact
// store + migration, and the Auto evidence gates (docs/shadow-mode.md §14).
import 'dart:convert';
import 'dart:io';

import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/iape/iape_hub.dart' show IapeCandidates;
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/connection/shadow/shadow_probe.dart'
    show TraceExpectation;
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

const net = 'n:home';
const min = 60000;
const now = 1800000000000;

ShadowSample smp(
  String r,
  MeasurementKind k, {
  required int at,
  bool ok = true,
  FailureClass f = FailureClass.none,
  int? lat,
  int? round,
  String d = 'cf-trace',
  Validity v = const Validity.valid(),
  String n = net,
}) =>
    ShadowSample(
      routeKey: r,
      destinationId: d,
      kind: k,
      atMs: at,
      ok: ok,
      failure: ok ? FailureClass.none : f,
      validity: v,
      networkKey: n,
      latencyMs: lat,
      round: round,
    );

/// One round of [r]: [dests] experience probes (+ latency).
List<ShadowSample> round(String r, int i,
    {required int at, bool ok = true, int lat = 100, int dests = 3,
    FailureClass f = FailureClass.timeout}) => [
      for (var d = 0; d < dests; d++) ...[
        smp(r, MeasurementKind.experience,
            at: at, ok: ok, f: f, round: i, d: 'd$d'),
        if (ok)
          smp(r, MeasurementKind.pathQuality,
              at: at, lat: lat, round: i, d: 'd$d'),
      ],
    ];

ShadowTarget target(String k, Set<ShadowFamily> d,
        {bool active = false, ProtocolId? tile, bool h2 = false}) =>
    ShadowTarget(
      route: ShadowRouteId(k, protocol: tile ?? ProtocolId.masque),
      category: ShadowCategory.independent,
      method: ShadowProbeMethod.socks,
      isActive: active,
      dependsOn: d,
      tile: tile,
      h2: h2,
    );

void main() {
  group('failure domains + network control (v1 fix)', () {
    List<ShadowSample> allFail() => [
          smp('a', MeasurementKind.engineHealth, at: now),
          smp('a', MeasurementKind.experience,
              at: now, ok: false, f: FailureClass.timeout),
          smp('b', MeasurementKind.engineHealth, at: now),
          smp('b', MeasurementKind.experience,
              at: now, ok: false, f: FailureClass.timeout),
        ];
    bool offline(List<ShadowSample> l) => l
        .where((s) => s.kind == MeasurementKind.experience)
        .every((s) => s.failure == FailureClass.networkOffline);

    test('«Tor over WARP» + its own WARP leg failing together is a WARP '
        'fault, NOT «network down» (shared failure domain)', () {
      final out = ShadowRoundAnalysis.classifyNetwork(allFail(), targets: {
        'a': target('a', {ShadowFamily.tor, ShadowFamily.warp}, active: true),
        'b': target('b', {ShadowFamily.warp}),
      });
      expect(offline(out), isFalse);
      expect(out.where((s) => !s.ok).every((s) => s.failure.countsAgainstRoute),
          isTrue);
    });

    test('unknown targets (no domain info) never yield a network verdict', () {
      expect(offline(ShadowRoundAnalysis.classifyNetwork(allFail())), isFalse);
    });

    test('OS says VALIDATED → a failing route is a route fault, even when '
        'independent routes all fail', () {
      final out = ShadowRoundAnalysis.classifyNetwork(allFail(),
          targets: {
            'a': target('a', {ShadowFamily.psiphon}),
            'b': target('b', {ShadowFamily.warp}),
          },
          control: NetControl.validated);
      expect(offline(out), isFalse);
    });

    test('OS says the network is DOWN → network, even for a single route', () {
      final out = ShadowRoundAnalysis.classifyNetwork([
        smp('a', MeasurementKind.experience,
            at: now, ok: false, f: FailureClass.timeout),
      ], control: NetControl.down);
      expect(offline(out), isTrue);
    });

    test('domainOf: hybrids carry both families, plain modes one', () {
      expect(domainOf(ProtocolId.torChain),
          {ShadowFamily.tor, ShadowFamily.warp});
      expect(domainOf(ProtocolId.lanternReverse),
          {ShadowFamily.lantern, ShadowFamily.warp});
      expect(domainOf(ProtocolId.psiphonOnly), {ShadowFamily.psiphon});
      expect(domainOf(ProtocolId.wireguard), {ShadowFamily.warp});
    });
  });

  group('capability v2', () {
    ShadowSessionSnapshot snap(ProtocolId m,
            {ProtocolId? leg, bool h2 = false, bool android = true}) =>
        ShadowSessionSnapshot(
          connected: true,
          modeId: m,
          activePort: 1820,
          portOffset: 0,
          connectionMode: ConnectionMode.tunnel,
          generation: 1,
          tunnelSession: 1,
          android: android,
          legId: leg,
          h2: h2,
        );

    test('the WARP leg is filed under the exact route Auto knows', () {
      final m = ShadowCapability.map(
          snap(ProtocolId.psiphonChain, leg: ProtocolId.wireguard));
      final leg = m.firstWhere((t) => t.route.key.startsWith('leg:warp'));
      expect(leg.route.key, 'leg:warp:wireguard');
      expect(leg.tile, ProtocolId.wireguard);
      expect(leg.dependsOn, {ShadowFamily.warp});
      expect(leg.expectation, TraceExpectation.warp);
      final h2 = ShadowCapability.map(
          snap(ProtocolId.torChain, leg: ProtocolId.masque, h2: true));
      expect(h2.any((t) => t.route.key == 'leg:warp:masque-h2'), isTrue);
    });

    test('the active route is never a «tile» Auto evidence is filed for', () {
      final m = ShadowCapability.map(snap(ProtocolId.masque));
      expect(m.firstWhere((t) => t.isActive).tile, isNull);
    });
  });

  group('trend (Theil–Sen)', () {
    test('rising response time over 60 min → degrading', () {
      final l = [
        for (var i = 0; i < 8; i++)
          ...round('x', i, at: now - (70 - i * 10) * min, lat: 100 + i * 25),
      ];
      final r = ShadowTrendAnalyzer.analyze('x', l, nowMs: now, networkKey: net);
      expect(r.trend, ShadowTrend.degrading);
      expect(r.slopeMsPer10Min, closeTo(25, 0.01));
    });

    test('one slow outlier does not fake a trend (robust)', () {
      final l = [
        for (var i = 0; i < 8; i++)
          ...round('x', i,
              at: now - (70 - i * 10) * min, lat: i == 7 ? 900 : 100 + i % 2),
      ];
      expect(ShadowTrendAnalyzer.analyze('x', l, nowMs: now, networkKey: net)
          .trend, isNot(ShadowTrend.degrading));
    });

    test('success falling between halves → degrading', () {
      final l = [
        for (var i = 0; i < 8; i++)
          ...round('x', i, at: now - (70 - i * 10) * min, ok: i < 4),
      ];
      expect(ShadowTrendAnalyzer.analyze('x', l, nowMs: now, networkKey: net)
          .trend, ShadowTrend.degrading);
    });

    test('too few points / too short → unknown (never from two points)', () {
      final few = [
        for (var i = 0; i < 4; i++)
          ...round('x', i, at: now - i * 10 * min, lat: 100 + i * 80),
      ];
      expect(ShadowTrendAnalyzer.analyze('x', few, nowMs: now, networkKey: net)
          .trend, ShadowTrend.unknown);
      final short = [
        for (var i = 0; i < 8; i++)
          ...round('x', i, at: now - i * min, lat: 100 + i * 80),
      ];
      expect(
          ShadowTrendAnalyzer.analyze('x', short, nowMs: now, networkKey: net)
              .trend,
          ShadowTrend.unknown);
    });

    test('flat but jumpy → volatile; flat and calm → steady', () {
      final jumpy = [
        for (var i = 0; i < 8; i++)
          ...round('x', i,
              at: now - (70 - i * 10) * min, lat: i.isEven ? 60 : 400),
      ];
      expect(ShadowTrendAnalyzer.analyze('x', jumpy, nowMs: now, networkKey: net)
          .trend, ShadowTrend.volatile);
      final calm = [
        for (var i = 0; i < 8; i++)
          ...round('x', i, at: now - (70 - i * 10) * min, lat: 200 + i % 2),
      ];
      expect(ShadowTrendAnalyzer.analyze('x', calm, nowMs: now, networkKey: net)
          .trend, ShadowTrend.steady);
    });

    test('other networks and invalid samples are ignored', () {
      final l = [
        for (var i = 0; i < 8; i++) ...[
          smp('x', MeasurementKind.pathQuality,
              at: now - (70 - i * 10) * min,
              lat: 100 + i * 50,
              round: i,
              n: 'n:other'),
          smp('x', MeasurementKind.pathQuality,
              at: now - (70 - i * 10) * min,
              lat: 100 + i * 50,
              round: i,
              v: const Validity.invalid(InvalidReason.sessionChanged)),
        ],
      ];
      expect(ShadowTrendAnalyzer.analyze('x', l, nowMs: now, networkKey: net)
          .trend, ShadowTrend.unknown);
    });
  });

  group('diagnosis (protocol vs network vs destination vs measurement)', () {
    ShadowFault f(List<ShadowSample> l) =>
        ShadowDiagnoser.diagnose('x', l, nowMs: now, networkKey: net).fault;
    ShadowSample e(bool ok, FailureClass c, {int at = now}) =>
        smp('x', MeasurementKind.experience, at: at, ok: ok, f: c, round: 1);

    test('healthy', () {
      expect(f([e(true, FailureClass.none), e(true, FailureClass.none)]),
          ShadowFault.none);
    });
    test('route fault', () {
      expect(
          f([
            e(false, FailureClass.protocolFailure),
            e(false, FailureClass.timeout),
            e(true, FailureClass.none),
          ]),
          ShadowFault.route);
    });
    test('network fault', () {
      expect(
          f([
            e(false, FailureClass.networkOffline),
            e(false, FailureClass.networkOffline),
          ]),
          ShadowFault.network);
    });
    test('destination outage only', () {
      expect(
          f([
            e(false, FailureClass.destinationOutage),
            e(true, FailureClass.none),
            e(true, FailureClass.none),
          ]),
          ShadowFault.destination);
    });
    test('dns', () {
      expect(f([e(false, FailureClass.dnsFailure), e(false, FailureClass.dnsFailure)]),
          ShadowFault.dns);
    });
    test('mostly invalid → measurement, never a route verdict', () {
      final inv = smp('x', MeasurementKind.experience,
          at: now,
          ok: false,
          f: FailureClass.timeout,
          v: const Validity.invalid(InvalidReason.networkChanged));
      expect(f([inv, inv, e(true, FailureClass.none)]), ShadowFault.measurement);
    });
    test('nothing recent → unknown', () {
      expect(f([e(false, FailureClass.timeout, at: now - 60 * min)]),
          ShadowFault.unknown);
    });
  });

  group('paired (same-round) comparison', () {
    test('consistently faster in the same rounds → clearly better', () {
      final l = [
        for (var i = 0; i < 5; i++) ...[
          ...round('a', i, at: now - i * 10 * min, lat: 300 + i * 40),
          ...round('b', i, at: now - i * 10 * min, lat: 120),
        ],
      ];
      final p = ShadowPairing.compare('a', 'b', l, nowMs: now, networkKey: net);
      expect(p.latencyPairs, 5);
      expect(p.altFasterShare, 1.0);
      expect(p.medianDeltaMs, lessThan(-150));
      expect(p.altClearlyBetter, isTrue);
    });

    test('measured at different moments (no shared rounds) → not comparable',
        () {
      final l = [
        for (var i = 0; i < 5; i++) ...[
          ...round('a', i, at: now - i * 10 * min, lat: 400),
          ...round('b', 100 + i, at: now - i * 10 * min - 5 * min, lat: 100),
        ],
      ];
      final p = ShadowPairing.compare('a', 'b', l, nowMs: now, networkKey: net);
      expect(p.pairs, 0);
      expect(p.altClearlyBetter, isFalse);
    });

    test('works when the active route fails → better; mixed → not', () {
      final l = [
        for (var i = 0; i < 4; i++) ...[
          ...round('a', i, at: now - i * min, ok: i.isOdd),
          ...round('b', i, at: now - i * min),
        ],
      ];
      final p = ShadowPairing.compare('a', 'b', l, nowMs: now, networkKey: net);
      expect(p.altOnlyOk, 2);
      expect(p.activeOnlyOk, 0);
      expect(p.altClearlyBetter, isTrue);
    });

    test('recommender requires the paired evidence', () {
      ShadowAdvisoryEntry entry(String k, double q, {bool active = false}) =>
          ShadowAdvisoryEntry(
            target: target(k, {ShadowFamily.warp}, active: active),
            score: ShadowScore(
              routeKey: k,
              samples: 30,
              nEff: 20,
              successRate: 1,
              successLower: 0.9,
              freshness: 1,
              coverage: 1,
              confidence: 0.9,
              quality: q,
              newestAtMs: now,
            ),
            status: ShadowRouteStatus.measured,
            anomaly: RouteAnomaly.none,
          );
      final entries = [entry('a', 50, active: true), entry('b', 90)];
      const weak = PairedComparison(
          pairs: 4,
          latencyPairs: 4,
          medianDeltaMs: -5,
          altFasterShare: 0.5,
          altOnlyOk: 0,
          activeOnlyOk: 0);
      final r = ShadowRecommender(minRounds: 1, minStable: Duration.zero);
      expect(r.evaluate(entries, nowMs: now, paired: {'b': weak}), isNull);
      const strong = PairedComparison(
          pairs: 5,
          latencyPairs: 5,
          medianDeltaMs: -120,
          altFasterShare: 1,
          altOnlyOk: 0,
          activeOnlyOk: 0);
      expect(r.evaluate(entries, nowMs: now, paired: {'b': strong})?.routeKey,
          'b');
    });
  });

  group('confidence calibration', () {
    test('a well-predicted route keeps full confidence', () {
      final c = ShadowCalibration();
      for (var i = 0; i < 20; i++) {
        c.observe('x', 0.98, 1);
      }
      expect(c.factor('x'), 1.0);
    });
    test('a route that keeps surprising the model is trusted less', () {
      final c = ShadowCalibration();
      for (var i = 0; i < 20; i++) {
        c.observe('x', 0.95, i.isEven ? 0 : 1);
      }
      expect(c.factor('x'), lessThan(0.8));
      expect(c.factor('x'), greaterThanOrEqualTo(0.6));
    });
    test('below 10 predictions: no effect; it only ever lowers trust', () {
      final c = ShadowCalibration();
      for (var i = 0; i < 9; i++) {
        c.observe('x', 1, 0);
      }
      expect(c.factor('x'), 1.0);
    });
    test('scorer applies the factor to confidence (and may hide the score)',
        () {
      final l = [
        for (var i = 0; i < 6; i++) ...round('x', i, at: now - i * min),
      ];
      const s = ShadowScorer();
      final full = s.score('x', l, nowMs: now, networkKey: net);
      final low =
          s.score('x', l, nowMs: now, networkKey: net, confidenceFactor: 0.6);
      expect(low.confidence, closeTo(full.confidence * 0.6, 1e-9));
    });
  });

  group('per-network memory', () {
    test('decayed aggregates per network × route; hashed keys only', () {
      final m = ShadowNetworkMemory();
      for (var i = 0; i < 10; i++) {
        m.observe(net, 'active:masque',
            okShare: i == 0 ? 0 : 1, latencyMs: 200, nowMs: now + i * min);
      }
      final r = m.of(net, 'active:masque')!;
      expect(r.successRate, closeTo(0.9, 0.01));
      expect(r.latencyMs, closeTo(200, 1));
      expect(m.of('n:other', 'active:masque'), isNull);
      final json = jsonEncode(m.toJson());
      expect(json, isNot(contains('ssid')));
    });
    test('bounded: networks LRU, routes per network, 21-day TTL', () {
      final m = ShadowNetworkMemory();
      for (var n = 0; n < 30; n++) {
        m.observe('n:$n', 'r', okShare: 1, nowMs: now + n * min);
      }
      expect(m.networks, ShadowNetworkMemory.maxNetworks);
      expect(m.of('n:0', 'r'), isNull); // least recently seen dropped
      for (var r = 0; r < 20; r++) {
        m.observe(net, 'r$r', okShare: 1, nowMs: now + 40 * min + r);
      }
      expect(m.routesOf(net).length, ShadowNetworkMemory.maxRoutes);
      m.observe('n:late', 'r', okShare: 1, nowMs: now + 22 * 86400000);
      expect(m.networks, 1); // everything else expired
    });
    test('round-trips through JSON; garbage loads empty', () {
      final m = ShadowNetworkMemory()
        ..observe(net, 'r', okShare: 1, latencyMs: 90, nowMs: now);
      final m2 = ShadowNetworkMemory()..loadJson(m.toJson(), nowMs: now);
      expect(m2.of(net, 'r')!.latencyMs, closeTo(90, 1));
      final m3 = ShadowNetworkMemory()..loadJson('nonsense', nowMs: now);
      expect(m3.isEmpty, isTrue);
    });
  });

  group('compact store + migration (v1 settings-file risk fixed)', () {
    List<ShadowSample> many(int n) => [
          for (var i = 0; i < n; i++)
            smp('active:torChain', MeasurementKind.values[i % 6],
                at: now - i * 1000,
                ok: i % 5 != 0,
                f: FailureClass.timeout,
                lat: 100 + i % 50,
                round: i ~/ 6,
                d: ['cf-trace', 'gstatic-204', 'msft-ncsi'][i % 3]),
        ]..sort((a, b) => a.atMs.compareTo(b.atMs));

    test('codec round-trips (second precision) and is ≥3× smaller than v1',
        () {
      final l = many(1500);
      final v2 = jsonEncode(ShadowCodec.encode(l));
      final v1 = jsonEncode({'v': 1, 's': [for (final s in l) s.toJson()]});
      expect(v2.length * 3, lessThan(v1.length));
      expect(v2.length, lessThan(70 * 1024));
      final back = ShadowCodec.decode(jsonDecode(v2)).samples;
      expect(back.length, l.length);
      for (var i = 0; i < l.length; i++) {
        expect(back[i].routeKey, l[i].routeKey);
        expect(back[i].kind, l[i].kind);
        expect(back[i].failure, l[i].failure);
        expect(back[i].ok, l[i].ok);
        expect(back[i].latencyMs, l[i].latencyMs);
        expect(back[i].round, l[i].round);
        expect(back[i].atMs ~/ 1000, l[i].atMs ~/ 1000);
      }
    });

    test('unknown enum names / malformed rows are dropped, never guessed', () {
      final doc = jsonDecode(jsonEncode(ShadowCodec.encode(many(6)))) as Map;
      (doc['K'] as List)[0] = 'futureKind';
      (doc['s'] as List).add(['x']);
      final back = ShadowCodec.decode(doc).samples;
      expect(back.length, 5); // the engineHealth-index row + garbage dropped
      expect(ShadowCodec.decode({'v': 99}).samples, isEmpty);
    });

    test('file store: atomic write, .bak fallback on corruption, clear', () async {
      final dir = await Directory.systemTemp.createTemp('shadow_store');
      addTearDown(() => dir.delete(recursive: true));
      final kv = FileShadowKv(directory: () async => dir.path);
      await kv.write('{"v":2,"a":1}');
      await kv.write('{"v":2,"a":2}');
      expect(await kv.read(), '{"v":2,"a":2}');
      File('${dir.path}/history.json').writeAsStringSync('{"v":2,"a":');
      final kv2 = FileShadowKv(directory: () async => dir.path);
      expect(await kv2.read(), '{"v":2,"a":1}'); // the previous good copy
      await kv2.clear();
      expect(dir.listSync(), isEmpty);
    });

    test('one-time migration OUT of the settings file', () async {
      final dir = await Directory.systemTemp.createTemp('shadow_mig');
      addTearDown(() => dir.delete(recursive: true));
      final legacy = MemoryShadowKv()
        ..value = jsonEncode(
            {'v': 1, 's': [for (final s in many(30)) s.toJson()]});
      final kv = FileShadowKv(directory: () async => dir.path, legacy: legacy);
      final h = ShadowHistory(kv);
      await h.load(nowMs: now);
      expect(h.length, 30);
      expect(kv.migrated, isTrue);
      expect(legacy.value, isNull); // removed from the settings file
      expect(File('${dir.path}/history.json').existsSync(), isTrue);
      // and it is the file that is read next time
      final h2 = ShadowHistory(FileShadowKv(directory: () async => dir.path));
      await h2.load(nowMs: now);
      expect(h2.length, 30);
    });

    test('no directory → memory only, never the settings file', () async {
      final legacy = MemoryShadowKv();
      final kv = FileShadowKv(directory: () async => null, legacy: legacy);
      await kv.write('{"v":2}');
      expect(await kv.read(), '{"v":2}');
      expect(legacy.writes, 0);
    });

    test('privacy: the stored document holds catalog ids, route keys and '
        'hashed network keys only — no address, port or host', () {
      final doc = jsonEncode(ShadowCodec.encode(many(60)));
      for (final bad in ['127.0.0.1', 'cloudflare.com', 'gstatic.com', ':80']) {
        expect(doc, isNot(contains(bad)));
      }
    });

    test('history persists memory with the samples', () async {
      final kv = MemoryShadowKv();
      final h = ShadowHistory(kv)
        ..addAll(round('r', 1, at: now), nowMs: now);
      h.memory.observe(net, 'r', okShare: 1, nowMs: now);
      await h.persist();
      expect(h.lastPersistBytes, greaterThan(0));
      final h2 = ShadowHistory(kv);
      await h2.load(nowMs: now);
      expect(h2.length, h.length);
      expect(h2.memory.of(net, 'r'), isNotNull);
    });
  });

  group('Auto evidence gates', () {
    ShadowAdvisoryEntry legEntry(List<ShadowSample> l,
        {String key = 'leg:warp:wireguard',
        ProtocolId tile = ProtocolId.wireguard}) {
      const s = ShadowScorer();
      return ShadowAdvisoryEntry(
        target: target(key, {ShadowFamily.warp}, tile: tile),
        score: s.score(key, l, nowMs: now, networkKey: net),
        status: ShadowRouteStatus.measured,
        anomaly: RouteAnomaly.none,
      );
    }

    test('a measured leg becomes weak evidence for its exact route', () {
      final l = [
        for (var i = 0; i < 5; i++)
          ...round('leg:warp:wireguard', i, at: now - i * 2 * min),
      ];
      final e = ShadowAutoPolicy.build(
          entries: [legEntry(l)], samples: l, nowMs: now, networkKey: net);
      final o = e.candidates['wireguard']!;
      expect(o.p, 1.0);
      expect(o.weight, lessThanOrEqualTo(ShadowAutoPolicy.maxWeight));
      expect(o.weight, greaterThan(0));
      final r = RouteTiles.routeOf(ProtocolId.wireguard, h2: false)!;
      expect(e.forRoute(r), isNotNull);
      expect(e.observe(IapeCandidates.wireguard)?.p, 1.0);
    });

    test('too few rounds / stale / other network → nothing', () {
      final few = [
        for (var i = 0; i < 2; i++)
          ...round('leg:warp:wireguard', i, at: now - i * min, dests: 6),
      ];
      expect(
          ShadowAutoPolicy.build(
                  entries: [legEntry(few)],
                  samples: few,
                  nowMs: now,
                  networkKey: net)
              .isEmpty,
          isTrue);
      final stale = [
        for (var i = 0; i < 6; i++)
          ...round('leg:warp:wireguard', i, at: now - (40 + i) * min),
      ];
      expect(
          ShadowAutoPolicy.build(
                  entries: [legEntry(stale)],
                  samples: stale,
                  nowMs: now,
                  networkKey: net)
              .candidates,
          isEmpty);
      final l = [
        for (var i = 0; i < 5; i++)
          ...round('leg:warp:wireguard', i, at: now - i * min),
      ];
      expect(
          ShadowAutoPolicy.build(
                  entries: [legEntry(l)],
                  samples: l,
                  nowMs: now,
                  networkKey: 'n:other')
              .candidates,
          isEmpty);
    });

    test('the ACTIVE route is never fed (Auto learns it from the session)', () {
      final l = [
        for (var i = 0; i < 6; i++) ...round('active:masque', i, at: now - i * min),
      ];
      const s = ShadowScorer();
      final e = ShadowAutoPolicy.build(entries: [
        ShadowAdvisoryEntry(
          target: target('active:masque', {ShadowFamily.warp},
              active: true, tile: ProtocolId.masque),
          score: s.score('active:masque', l, nowMs: now, networkKey: net),
          status: ShadowRouteStatus.measured,
          anomaly: RouteAnomaly.none,
        ),
      ], samples: l, nowMs: now, networkKey: net);
      expect(e.candidates, isEmpty);
      expect(e.routes, isEmpty);
    });

    List<ShadowSample> wire(bool udpOk, bool tcpOk, {int n = 4}) => [
          for (var i = 0; i < n; i++) ...[
            smp('wire:warp', MeasurementKind.wireReachability,
                at: now - i * min,
                ok: udpOk,
                f: FailureClass.protocolFailure,
                d: 'warp-edge-quicVn',
                round: i),
            smp('wire:warp', MeasurementKind.wireReachability,
                at: now - i * min,
                ok: tcpOk,
                f: FailureClass.protocolFailure,
                d: 'warp-edge-tcp443',
                round: i),
          ],
        ];

    test('wire: UDP blocked only against a passing TCP control', () {
      final e = ShadowAutoPolicy.build(
          entries: const [], samples: wire(false, true), nowMs: now,
          networkKey: net);
      expect(e.udp!.p, 0);
      expect(e.asWireEvidence()!.udp, isFalse);
      expect(e.asWireEvidence()!.tcp, isTrue);
      // UDP candidates get the UDP observation, TCP ones the TCP one;
      // never Psiphon/Lantern (a WARP edge says nothing about them).
      expect(e.observe(IapeCandidates.masqueH3)!.p, 0);
      expect(e.observe(IapeCandidates.masqueH2)!.p, 1);
      expect(e.observe(IapeCandidates.lantern), isNull);
      expect(e.observe(IapeCandidates.psiphon), isNull);
    });

    test('wire: both failing → the network is the likelier cause → nothing',
        () {
      final e = ShadowAutoPolicy.build(
          entries: const [], samples: wire(false, false), nowMs: now,
          networkKey: net);
      expect(e.udp, isNull);
      expect(e.tcp, isNull);
    });

    test('network-wide verdict is fresh-only', () {
      final l = [
        smp('a', MeasurementKind.experience,
            at: now - 2 * min, ok: false, f: FailureClass.networkOffline),
      ];
      expect(
          ShadowAutoPolicy.build(
                  entries: const [], samples: l, nowMs: now, networkKey: net)
              .networkWide,
          isTrue);
      expect(
          ShadowAutoPolicy.build(
                  entries: const [],
                  samples: l,
                  nowMs: now + 20 * min,
                  networkKey: net)
              .networkWide,
          isFalse);
    });
  });
}
