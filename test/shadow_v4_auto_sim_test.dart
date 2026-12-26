// Shadow v4 (docs/shadow-mode.md §17.8) — probe-engine evidence and Auto.
//
// 1. Gates: nothing reaches Auto with the kill switch off (the default);
//    with it on, only VALID, FRESH, same-network END-TO-END rows, at
//    ≤ 0.3 pseudo-attempts; a leg the active session carries wins over a
//    probe reading of the same route; tunnel-up is never a success.
// 2. Simulator: can ≤ 0.3 pseudo-attempts ever overturn what real
//    attempts say? (No — analytic bound, checked exhaustively.) What does it
//    cost when the probe's result transfers poorly to the user's session?
// 3. Structural finding: with one protocol per probe run, ≥ 10 min apart,
//    rotating over 5–6 protocols, NO probe row can reach minRounds (3)
//    inside maxAge (30 min). Even with the switch on, Auto receives
//    nothing from the probe engine as scheduled today.
import 'dart:math' as math;

import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/connection/shadow/shadow_probe.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

const net = 'n:home';
const now = 1700000000000;
const min = 60000;

ShadowSample s(String r, MeasurementKind k,
        {required int at,
        bool ok = true,
        int round = 0,
        String d = 'cf-trace',
        Validity v = const Validity.valid(),
        String n = net}) =>
    ShadowSample(
      routeKey: r,
      destinationId: d,
      kind: k,
      atMs: at,
      ok: ok,
      failure: ok ? FailureClass.none : FailureClass.timeout,
      validity: v,
      networkKey: n,
      latencyMs: ok && k == MeasurementKind.pathQuality ? 120 : null,
      round: round,
    );

List<ShadowSample> rounds(String r,
    {int n = 5,
    int every = 2,
    int ageMin = 0,
    bool ok = true,
    Validity v = const Validity.valid(),
    String nk = net}) => [
      for (var i = 0; i < n; i++)
        for (final d in ['cf-trace', 'gstatic-204', 'msft-ncsi']) ...[
          s(r, MeasurementKind.experience,
              at: now - (ageMin + i * every) * min,
              ok: ok, round: i, d: d, v: v, n: nk),
          if (ok)
            s(r, MeasurementKind.pathQuality,
                at: now - (ageMin + i * every) * min,
                round: i, d: d, v: v, n: nk),
        ],
    ];

ShadowTarget probeRow(ProtocolId tile, {bool h2 = false}) => ShadowTarget(
      route: ShadowRouteId(ShadowCapability.probeKey(tile, h2), protocol: tile),
      category: ShadowCategory.independent,
      method: ShadowProbeMethod.engine,
      expectation: TraceExpectation.warp,
      dependsOn: const {ShadowFamily.warp},
      tile: tile,
      h2: h2,
    );

ShadowTarget legRow(ProtocolId tile) => ShadowTarget(
      route: ShadowRouteId('leg:warp:${tile.name}', protocol: tile),
      category: ShadowCategory.independent,
      method: ShadowProbeMethod.socks,
      dependsOn: const {ShadowFamily.warp},
      tile: tile,
    );

ShadowAdvisoryEntry entry(ShadowTarget t, List<ShadowSample> l) =>
    ShadowAdvisoryEntry(
      target: t,
      score: const ShadowScorer()
          .score(t.route.key, l, nowMs: now, networkKey: net),
      status: ShadowRouteStatus.measured,
      anomaly: RouteAnomaly.none,
    );

ShadowAutoEvidence build(List<ShadowAdvisoryEntry> e, List<ShadowSample> l,
        {bool? feed}) =>
    ShadowAutoPolicy.build(
        entries: e, samples: l, nowMs: now, networkKey: net, probeFeed: feed);

void main() {
  group('1. gates', () {
    final t = probeRow(ProtocolId.wireguard);
    final good = rounds(t.route.key);

    test('kill switch OFF (default): a perfect probe row feeds NOTHING', () {
      expect(ProbeEngineFlags.autoFeed, isFalse);
      final e = build([entry(t, good)], good);
      expect(e.candidates, isEmpty);
      expect(e.routes, isEmpty);
      expect(build([entry(t, good)], good, feed: false).isEmpty, isTrue);
    });

    test('switch ON: valid fresh end-to-end evidence, weight ≤ 0.3', () {
      final e = build([entry(t, good)], good, feed: true);
      final o = e.candidates['wireguard']!;
      expect(o.p, 1.0);
      expect(o.weight, lessThanOrEqualTo(0.3 + 1e-9));
      expect(o.weight, greaterThan(0));
    });

    test('switch ON: invalid / stale / other network / too few → nothing',
        () {
      for (final l in [
        rounds(t.route.key,
            v: const Validity.invalid(InvalidReason.networkChanged)),
        rounds(t.route.key, ageMin: 40),
        rounds(t.route.key, nk: 'n:other'),
        rounds(t.route.key, n: 2),
      ]) {
        expect(build([entry(t, l)], l, feed: true).candidates, isEmpty);
      }
    });

    test('tunnel up only (no data) is never a success', () {
      final l = [
        for (var i = 0; i < 6; i++)
          s(t.route.key, MeasurementKind.tunnelEstablishment,
              at: now - i * min, round: i, d: 'probe-bringup'),
      ];
      final sc = const ShadowScorer()
          .score(t.route.key, l, nowMs: now, networkKey: net);
      expect(sc.successRate, isNull);
      expect(build([entry(t, l)], l, feed: true).candidates, isEmpty);
    });

    test('a leg the active session carries wins over a probe reading '
        '(never averaged), in either order', () {
      final leg = legRow(ProtocolId.wireguard);
      final legL = rounds(leg.route.key, ok: false);
      final all = [...good, ...legL];
      for (final order in [
        [entry(t, good), entry(leg, legL)],
        [entry(leg, legL), entry(t, good)],
      ]) {
        final o = build(order, all, feed: true).candidates['wireguard']!;
        expect(o.p, 0.0, reason: 'the leg (failing) decides, not the probe');
        expect(o.weight, greaterThan(0.3), reason: 'leg weight, not probe');
      }
    });
  });

  group('2. simulator', () {
    // Auto's per-route belief as a Beta(1,1) posterior over real attempts
    // plus Shadow's pseudo-attempts (weight w, success share p).
    double mean(int k, int n, double w, double p) =>
        (1 + k + w * p) / (2 + n + w);

    test('≤ 0.3 pseudo-attempts never overturn a real-attempt ordering', () {
      const w = ShadowAutoPolicy.maxWeight * ShadowAutoPolicy.probeEngineWeight;
      expect(w, lessThanOrEqualTo(0.3 + 1e-9));
      var checked = 0;
      for (var n = 1; n <= 12; n++) {
        for (var ka = 0; ka <= n; ka++) {
          for (var kb = 0; kb <= n; kb++) {
            if (ka == kb) continue; // real attempts do not separate them
            final realA = mean(ka, n, 0, 0) > mean(kb, n, 0, 0);
            // the probe says the OPPOSITE as strongly as it can
            final a = mean(ka, n, w, realA ? 0 : 1);
            final b = mean(kb, n, w, realA ? 1 : 0);
            expect(a > b, realA, reason: 'n=$n ka=$ka kb=$kb');
            checked++;
          }
        }
      }
      expect(checked, greaterThan(500));
    });

    test('cost when the probe result transfers poorly (Monte Carlo)', () {
      // Two routes, real success pA, pB. The probe engine measures each
      // with its OWN identity/edge: with probability rho its outcome
      // follows the user's route, otherwise an unrelated coin (0.5).
      // Auto has NO real attempts on either (the only case the probe can
      // decide). Rate of picking the worse route, probe vs coin flip.
      final rnd = math.Random(7);
      const w = 0.3;
      final out = <String>[];
      for (final rho in [0.9, 0.6, 0.3]) {
        var wrong = 0, ties = 0;
        const trials = 20000;
        for (var i = 0; i < trials; i++) {
          final pA = 0.3 + rnd.nextDouble() * 0.7;
          final pB = 0.3 + rnd.nextDouble() * 0.7;
          bool obs(double p) =>
              rnd.nextDouble() < rho ? rnd.nextDouble() < p : rnd.nextBool();
          final a = mean(0, 0, w, obs(pA) ? 1 : 0);
          final b = mean(0, 0, w, obs(pB) ? 1 : 0);
          if (a == b) {
            ties++;
            continue;
          }
          if ((a > b) != (pA > pB)) wrong++;
        }
        final decided = trials - ties;
        out.add('rho=$rho decided=${(decided / trials * 100).toStringAsFixed(1)}% '
            'wrong-of-decided=${(wrong / decided * 100).toStringAsFixed(1)}%');
        // better than a coin whenever the probe tracks the route at all
        expect(wrong / decided, lessThan(0.5));
      }
      // ignore: avoid_print
      print('v4 probe→Auto simulator: ${out.join(' | ')}');
    });
  });

  group('3. structural finding', () {
    test('rotation + spacing: no probe row reaches minRounds within maxAge',
        () {
      final fastest = ShadowScheduler.probeEngineInterval(ShadowActivity.high);
      // the fewest probe rows any session has (a MASQUE session: 5 others)
      const rows = 5;
      final sameRowEvery = fastest * rows;
      final perWindow = ShadowAutoPolicy.maxAge.inMinutes ~/
              sameRowEvery.inMinutes +
          1;
      expect(perWindow, lessThan(ShadowAutoPolicy.minRounds),
          reason: 'documented: probe evidence cannot reach Auto as '
              'scheduled, even with AETHONE_SHADOW_PROBE_AUTO on');
    });
  });
}
