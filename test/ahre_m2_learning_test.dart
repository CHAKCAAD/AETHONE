// AHRE M2 — Route Scorer, Network Intelligence, Diagnostics Journal.
// Pure logic: no platform channel, no timers.
import 'dart:convert';
import 'dart:math';

import 'package:aethone/connection/ahre/diagnostics_journal.dart';
import 'package:aethone/connection/ahre/network_intelligence.dart';
import 'package:aethone/connection/ahre/route_catalog.dart';
import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/route_scorer.dart';
import 'package:aethone/connection/ahre/route_store.dart';
import 'package:aethone/connection/iape/iape_store.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

RouteCandidate route(ProtocolId t, {bool h2 = false}) =>
    RouteTiles.routeOf(t, h2: h2)!;

const t0 = 1800000000000;

void main() {
  final android = RouteCatalog.forPlatform(PlatformCaps.android);
  const wifi = NetworkContext(transport: 'wifi', id: 'abcdef0123', ipv6: true);
  const ctx = ScoreContext(network: 'n:abcdef0123', cls: 'c:wifi:dual');

  RouteStore fresh() => RouteStore(MemoryIapeKv());

  group('RouteScorer', () {
    test('no evidence: P and E[t] come from priors, all finite', () {
      final s = RouteScorer(fresh());
      for (final r in android.routes) {
        final sc = s.score(ctx, r, t0);
        expect(sc.pSuccess, inExclusiveRange(0, 1), reason: r.key);
        expect(sc.expectedMs.isFinite && sc.expectedMs > 0, isTrue);
        expect(sc.breakerOpen(t0), isFalse);
      }
    });

    test('each event counts once: n failures equal one Beta update', () {
      // A single route on one network, nothing else recorded: the path
      // family→shape→route@global→@class all have ZERO exclusive evidence,
      // so the posterior is exactly basePrior shrunk by the n events once.
      for (final n in [1, 3, 10]) {
        final s = RouteScorer(fresh());
        final r = route(ProtocolId.psiphonOnly);
        for (var i = 0; i < n; i++) {
          s.record(ctx, r, t0, failedAt: RouteStage.bootstrap);
        }
        final m = RouteScorer.basePrior(RouteStage.bootstrap);
        const k = 2.0;
        final expected = (k * m) / (k + n);
        expect(
          s.score(ctx, r, t0).stageP[RouteStage.bootstrap],
          closeTo(expected, 1e-9),
          reason: 'n=$n',
        );
      }
    });

    test('success raises P, failure lowers it, at the failing stage', () {
      final s = RouteScorer(fresh());
      final tor = route(ProtocolId.torOnly);
      final p0 = s.score(ctx, tor, t0).pSuccess;
      s.record(ctx, tor, t0, failedAt: RouteStage.bootstrap);
      final sc1 = s.score(ctx, tor, t0 + 1);
      expect(sc1.pSuccess, lessThan(p0));
      expect(
        sc1.stageP[RouteStage.bootstrap]!,
        lessThan(RouteScorer.basePrior(RouteStage.bootstrap)),
      );
      // Core passed: not lowered.
      expect(
        sc1.stageP[RouteStage.core]!,
        greaterThanOrEqualTo(RouteScorer.basePrior(RouteStage.core)),
      );
      for (var i = 0; i < 5; i++) {
        s.record(ctx, tor, t0 + 10 + i);
      }
      expect(s.score(ctx, tor, t0 + 20).pSuccess, greaterThan(p0));
    });

    test('stages after the failing one are not touched', () {
      final store = fresh();
      final s = RouteScorer(store);
      final r = route(ProtocolId.psiphonOnly);
      s.record(ctx, r, t0, failedAt: RouteStage.socks);
      final rs = store.peek(ctx.network, r.key)!;
      expect(rs.stages[RouteStage.socks]!.reached, 1);
      expect(rs.stages[RouteStage.socks]!.passed, 0);
      expect(rs.stages.containsKey(RouteStage.tun), isFalse);
      expect(rs.stages.containsKey(RouteStage.dataPath), isFalse);
    });

    test('evidence on the family informs an untried sibling (prior)', () {
      final s = RouteScorer(fresh());
      final chain = route(ProtocolId.torChain);
      final alone = route(ProtocolId.torOnly);
      final before = s.score(ctx, chain, t0).pSuccess;
      for (var i = 0; i < 6; i++) {
        s.record(ctx, alone, t0 + i, failedAt: RouteStage.bootstrap);
      }
      expect(s.score(ctx, chain, t0 + 10).pSuccess, lessThan(before));
    });

    test('a new network borrows from its class and the global level', () {
      final s = RouteScorer(fresh());
      final r = route(ProtocolId.lantern);
      for (var i = 0; i < 6; i++) {
        s.record(ctx, r, t0 + i, failedAt: RouteStage.dataPath);
      }
      const other = ScoreContext(network: 'n:9999999999', cls: 'c:wifi:dual');
      const cell = ScoreContext(network: 'n:7777777777', cls: 'c:cellular:v4');
      final pSameClass = s.score(other, r, t0 + 10).pSuccess;
      final pOtherClass = s.score(cell, r, t0 + 10).pSuccess;
      final pFresh = RouteScorer(fresh()).score(other, r, t0).pSuccess;
      expect(pSameClass, lessThan(pOtherClass));
      expect(pOtherClass, lessThan(pFresh));
    });

    test('evidence decays: old failures fade toward the prior', () {
      final s = RouteScorer(fresh());
      final r = route(ProtocolId.masque);
      for (var i = 0; i < 6; i++) {
        s.record(ctx, r, t0 + i, failedAt: RouteStage.bootstrap);
      }
      final now = s.score(ctx, r, t0 + 10).pSuccess;
      final later = s
          .score(ctx, r, t0 + const Duration(days: 60).inMilliseconds)
          .pSuccess;
      expect(later, greaterThan(now));
    });

    test('order is by P/E[t]; faster equal-P route first', () {
      final store = fresh();
      final s = RouteScorer(store);
      final a = route(ProtocolId.psiphonOnly);
      final b = route(ProtocolId.lantern);
      for (var i = 0; i < 4; i++) {
        s.record(ctx, a, t0 + i, stageMs: {RouteStage.bootstrap: 15000});
        s.record(ctx, b, t0 + i, stageMs: {RouteStage.bootstrap: 2000});
      }
      final o = s.order(ctx, [a, b], t0 + 10);
      expect(o.first.route, b);
    });

    test('anchor keeps first place under hysteresis, loses when far worse', () {
      final s = RouteScorer(fresh());
      final a = route(ProtocolId.psiphonOnly);
      final b = route(ProtocolId.lantern);
      // Marginally better b: anchor a stays first.
      s.record(ctx, b, t0, stageMs: {RouteStage.bootstrap: 5000});
      s.record(ctx, a, t0, stageMs: {RouteStage.bootstrap: 6000});
      expect(s.order(ctx, [a, b], t0 + 1, anchor: a).first.route, a);
      // a keeps failing: b overtakes (breaker aside).
      final s2 = RouteScorer(
        fresh(),
        tuning: const ScorerTuning(breakerTripLevel: 99),
      );
      for (var i = 0; i < 8; i++) {
        s2.record(ctx, a, t0 + i, failedAt: RouteStage.bootstrap);
        s2.record(ctx, b, t0 + i);
      }
      expect(s2.order(ctx, [a, b], t0 + 20, anchor: a).first.route, b);
    });

    test('breaker opens after repeated failure, goes last, closes later', () {
      final store = fresh();
      final s = RouteScorer(store);
      final a = route(ProtocolId.torOnly);
      final b = route(ProtocolId.torChain);
      s.record(ctx, a, t0, failedAt: RouteStage.bootstrap);
      expect(s.score(ctx, a, t0 + 1).breakerOpen(t0 + 1), isFalse);
      s.record(ctx, a, t0 + 2, failedAt: RouteStage.bootstrap);
      final sc = s.score(ctx, a, t0 + 3);
      expect(sc.breakerOpen(t0 + 3), isTrue);
      expect(s.order(ctx, [a, b], t0 + 3, anchor: a).last.route, a);
      // Cooldown 2 min at level 2, never removed from the order.
      expect(s.order(ctx, [a, b], t0 + 3).length, 2);
      final after = t0 + 2 + const Duration(minutes: 2).inMilliseconds + 1;
      expect(s.score(ctx, a, after).breakerOpen(after), isFalse);
      // Exponential: next failure doubles, capped at 30 min.
      for (var i = 0; i < 20; i++) {
        s.record(ctx, a, after + i, failedAt: RouteStage.bootstrap);
      }
      final u = store.peek(ctx.network, a.key)!.breakerUntil.values.first;
      expect(u - (after + 19), const Duration(minutes: 30).inMilliseconds);
      // Success closes it.
      s.record(ctx, a, after + 100);
      expect(store.peek(ctx.network, a.key)!.breakerUntil, isEmpty);
    });

    test('order never adds a route the gate did not allow', () {
      final s = RouteScorer(fresh());
      final rng = Random(7);
      for (var i = 0; i < 300; i++) {
        final allowed = android.routes.where((_) => rng.nextBool()).toList();
        final o = s.order(ctx, allowed, t0 + i, explore: Random(i));
        expect(o.map((x) => x.route).toSet(), allowed.toSet());
        if (allowed.isNotEmpty) {
          s.record(
            ctx,
            allowed[rng.nextInt(allowed.length)],
            t0 + i,
            failedAt: rng.nextBool() ? RouteStage.values[rng.nextInt(5)] : null,
          );
        }
      }
    });

    test('store stays bounded and serialisable after scoring', () {
      final store = fresh();
      final s = RouteScorer(store);
      for (final r in android.routes) {
        s.record(
          ctx,
          r,
          t0,
          failedAt: RouteStage.tun,
          stageMs: {RouteStage.core: 100},
        );
      }
      final doc = jsonDecode(store.encode()) as Map;
      expect(doc, isNotEmpty);
      expect(
        store.encode().contains('abcdef0123'),
        isTrue,
        reason: 'opaque network hash is the context key',
      );
    });
  });

  group('NetworkIntelligence', () {
    test('cold start gets the longer deadline; cellular longer still', () {
      final ni = NetworkIntelligence(fresh());
      final p = ni.profile(wifi, const PowerState());
      expect(p.coldStart, isTrue);
      expect(p.walkDeadline, NetworkIntelligence.coldDeadline);
      final c = ni.profile(
        const NetworkContext(transport: 'cellular'),
        const PowerState(),
      );
      expect(c.walkDeadline, const Duration(seconds: 75));
      expect(c.walkDeadline <= NetworkIntelligence.maxDeadline, isTrue);
    });

    test('warm network uses the base deadline', () {
      final store = fresh();
      RouteScorer(store).record(ctx, route(ProtocolId.masque), t0);
      final p = NetworkIntelligence(store).profile(wifi, const PowerState());
      expect(p.coldStart, isFalse);
      expect(p.walkDeadline, NetworkIntelligence.baseDeadline);
    });

    test('preflight only unmetered and not in battery saver, bounded', () {
      final ni = NetworkIntelligence(fresh());
      expect(ni.profile(wifi, const PowerState()).preflightAllowed, isTrue);
      expect(
        ni.profile(wifi, const PowerState()).preflightBudget <=
            NetworkIntelligence.preflightMax,
        isTrue,
      );
      final metered = ni.profile(
        const NetworkContext(transport: 'wifi', metered: true),
        const PowerState(),
      );
      expect(metered.preflightAllowed, isFalse);
      expect(metered.preflightBudget, Duration.zero);
      final saver = ni.profile(wifi, const PowerState(batterySaver: true));
      expect(saver.preflightAllowed, isFalse);
    });

    test('UDP verdict needs real evidence and a TCP contrast', () {
      final store = fresh();
      final s = RouteScorer(store);
      final ni = NetworkIntelligence(store);
      expect(ni.udpVerdict(ctx.network), UdpVerdict.unknown);
      final udp = route(ProtocolId.masque); // H3 = UDP
      final tcp = route(ProtocolId.masque, h2: true);
      expect(udp.wire, RouteWire.udp);
      expect(tcp.wire, RouteWire.tcp);
      for (var i = 0; i < 4; i++) {
        s.record(ctx, udp, t0 + i, failedAt: RouteStage.bootstrap);
      }
      expect(
        ni.udpVerdict(ctx.network),
        UdpVerdict.unknown,
        reason: 'no TCP contrast yet',
      );
      for (var i = 0; i < 4; i++) {
        s.record(ctx, tcp, t0 + i);
      }
      expect(ni.udpVerdict(ctx.network), UdpVerdict.suspect);
    });

    test('remaining() never goes negative', () {
      final p = NetworkIntelligence(fresh()).profile(wifi, const PowerState());
      expect(NetworkIntelligence.remaining(p, t0, t0 + 999999), Duration.zero);
    });
  });

  group('DiagnosticsJournal', () {
    test('bounded ring buffer', () {
      final j = DiagnosticsJournal(capacity: 10);
      for (var i = 0; i < 25; i++) {
        j.add(JournalKind.attempt, atMs: t0 + i);
      }
      expect(j.length, 10);
      expect(j.entries.first.atMs, t0 + 15);
    });

    test('valid keys pass; anything else is redacted to ?', () {
      final j = DiagnosticsJournal();
      final r = route(ProtocolId.lanternChain);
      j.add(
        JournalKind.attemptFailed,
        atMs: t0,
        route: r.key,
        stage: RouteStage.bootstrap,
        ms: 1234,
        netClass: 'c:wifi:dual',
        code: RouteStage.bootstrap,
      );
      final e = j.entries.single;
      expect(e.route, r.key);
      expect(e.netClass, 'c:wifi:dual');
      expect(e.code, 'bootstrap');
      for (final bad in [
        'example.com',
        '192.168.1.1',
        'n:abcdef0123',
        'MyHomeWiFi',
        'r1:tor:alone:none; DROP',
        'c:wifi:dual\nsecret',
      ]) {
        j.add(JournalKind.attempt, atMs: t0, route: bad, netClass: bad);
        final x = j.entries.last;
        expect(x.route, '?', reason: bad);
        expect(x.netClass, '?', reason: bad);
      }
      final out = j.export();
      for (final leak in ['example.com', '192.168', 'abcdef0123', 'MyHome']) {
        expect(out.contains(leak), isFalse, reason: leak);
      }
    });

    test('every catalog route key is accepted', () {
      final j = DiagnosticsJournal();
      for (final r in android.routes) {
        j.add(JournalKind.attempt, atMs: t0, route: r.key);
        expect(j.entries.last.route, r.key);
      }
    });
  });
}
