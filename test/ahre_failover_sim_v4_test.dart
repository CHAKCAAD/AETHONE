// docs/shadow-mode.md §16 — the hardening round on the deterministic
// simulator: v2 (intel off) vs v3 (intel on, hardening off, pre-§16
// adapter) vs v3+§16 (hardening on). SIMULATED results only: the timings
// are modelling assumptions (see test/support/failover_sim.dart).
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/failover_sim.dart';

final a = simRoute(ProtocolId.torChain); // live: Tor over WARP (h3)
final b = simRoute(ProtocolId.psiphonChain); // Psiphon over WARP (h3)
final c = simRoute(ProtocolId.masque); // plain WARP (h3)
final d = simRoute(ProtocolId.lantern); // Lantern alone
final e = simRoute(ProtocolId.psiphonOnly); // Psiphon alone
final routes = [a, b, c, d, e];
const s = 1000;

Truth down(Map<String, bool Function(int t)> rules) =>
    (dep, t) => !(rules[dep]?.call(t) ?? false);

class Agg {
  final List<SimResult> rs = [];
  double _avg(num Function(SimResult) f) =>
      rs.map(f).fold<double>(0, (x, y) => x + y) / rs.length;
  double get rec => rs.where((r) => r.recovered).length / rs.length;
  double get ttr => _avg((r) => r.ttrMs) / 1000;
  double get sw => _avg((r) => r.switches);
  double get osc => _avg((r) => r.oscillations);
  double get wrong => _avg((r) => r.wrongAttribution);
  double get dials => _avg((r) => r.dials);
  double get xnet => _avg((r) => r.crossNetEvidence);
  String f(double v) => v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2);
  String get cell =>
      'rec ${(rec * 100).round()}% · TTR ${ttr.toStringAsFixed(0)}s · '
      'sw ${f(sw)} · osc ${f(osc)} · wrong ${f(wrong)} · dials ${f(dials)}'
      '${xnet > 0 ? ' · xnet ${f(xnet)}' : ''}';
}

class Row {
  Row(this.name);
  final String name;
  final v2 = Agg(), v3 = Agg(), v4 = Agg();
  @override
  String toString() => '| $name | ${v2.cell} | ${v3.cell} | ${v4.cell} |';
}

Row scenario(String name, FailoverSim Function(int seed) mk,
    {int seeds = 1}) {
  final r = Row(name);
  for (var i = 1; i <= seeds; i++) {
    final sim = mk(i);
    r.v2.rs.add(sim.run(intel: false));
    r.v3.rs.add(sim.run(intel: true, hardening: false));
    r.v4.rs.add(sim.run(intel: true));
  }
  return r;
}

void main() {
  final rows = <Row>[];

  /// §16 must never be worse than v3 on recovery, switches, oscillation or
  /// wrong attribution; TTR may grow only by the dwell wait it introduces
  /// when that wait buys a recovery v3 did not have.
  void noWorse(Row r) {
    rows.add(r);
    expect(r.v4.rec, greaterThanOrEqualTo(r.v3.rec), reason: r.name);
    expect(r.v4.osc, lessThanOrEqualTo(r.v3.osc), reason: r.name);
    expect(r.v4.wrong, lessThanOrEqualTo(r.v3.wrong), reason: r.name);
    if (r.v4.rec == r.v3.rec) {
      expect(r.v4.sw, lessThanOrEqualTo(r.v3.sw), reason: r.name);
      expect(r.v4.ttr, lessThanOrEqualTo(r.v3.ttr + 0.5), reason: r.name);
    }
    expect(r.v4.xnet, 0, reason: '${r.name}: cross-network evidence');
  }

  test('H1 failover target dies soon after it came up (Tor 60 s; Psiphon '
      'dies at 100…298 s, sweep of 100 times)', () {
    final r = scenario('H1 fresh target dies (sweep 100–298 s)', (i) {
      final at = (98 + 2 * i) * s;
      return FailoverSim(routes: routes, truth: down({
        'fam:tor': (t) => t >= 60 * s,
        'fam:psiphon': (t) => t >= at,
      }));
    }, seeds: 100);
    noWorse(r);
    expect(r.v3.rec, lessThan(1), reason: 'v3 gives up inside the dwell');
    expect(r.v4.rec, 1);
  });

  test('H2 intermittent loss 30 % on a healthy session (no outage)', () {
    noWorse(scenario('H2 30% probe loss, nothing down',
        (i) => FailoverSim(routes: routes, truth: down({}), lossRate: 0.3,
            seed: i, evidence: shadowModel(down({}), [c])),
        seeds: 50));
  });

  test('H3 slow-but-alive route (15 % probe timeouts) then Tor fails', () {
    final t = down({'fam:tor': (t) => t >= 300 * s});
    noWorse(scenario('H3 15% timeouts, Tor fails at 300 s',
        (i) => FailoverSim(routes: routes, truth: t, lossRate: 0.15, seed: i,
            evidence: shadowModel(t, [c, d], lagMs: 30 * s)),
        seeds: 50));
  });

  test('H4 production network change: old network\'s evidence served by '
      'the hub until Shadow\'s next round', () {
    // On network B the WARP edge is blocked; Lantern and Psiphon work.
    final t = down({'warp:h3:masque': (t) => t >= 120 * s});
    // The hub still answers for the session's network (A) until its next
    // round (90 s): A said «WARP good, Lantern and Psiphon bad».
    SimEvidence? stale(int now, _) => now < 210 * s
        ? SimEvidence({
            c.key: (p: 0.95, weight: 0.45),
            b.key: (p: 0.95, weight: 0.45),
            d.key: (p: 0.05, weight: 0.45),
            e.key: (p: 0.05, weight: 0.45),
          })
        : null;
    final r = scenario('H4 Wi-Fi→other network, stale evidence (prod path)',
        (_) => FailoverSim(routes: routes, truth: t, evidence: stale,
            prodFlipsAtMs: const [120 * s]));
    noWorse(r);
    expect(r.v3.xnet, greaterThan(0));
  });

  test('H5 rapid network flips (every 30 s, 4×), nothing broken', () {
    noWorse(scenario('H5 rapid flips A↔B ×4',
        (_) => FailoverSim(routes: routes, truth: down({}),
            evidence: shadowModel(down({}), [c, d]),
            prodFlipsAtMs: const [120 * s, 150 * s, 180 * s, 210 * s])));
  });

  test('H6 flapping network the OS sees (dials cut by the network)', () {
    final flap = down({
      'net': (t) => t >= 60 * s && t < 600 * s && (t ~/ s) % 45 < 12,
    });
    noWorse(scenario('H6 flapping 12 s/45 s (OS sees)',
        (_) => FailoverSim(routes: routes, truth: flap, osSeesNetwork: true,
            dialFailMs: 8000,
            evidence: shadowModel(flap, [c], lagMs: 30 * s))));
  });

  test('H7 wall clock set back 1 h mid-session, then a third failure', () {
    final t = down({
      'fam:tor': (t) => t >= 60 * s,
      'fam:psiphon': (t) => t >= 400 * s,
      'fam:lantern': (t) => t >= 800 * s,
    });
    final r = scenario('H7 clock −1 h at 600 s, three failures',
        (_) => FailoverSim(routes: routes, truth: t,
            horizonMs: 20 * 60 * s, clockJumpAtMs: 600 * s,
            clockJumpMs: -3600 * s));
    // Same outcome as without the jump (control row below).
    final ctl = scenario('H7c control: same failures, no clock jump',
        (_) => FailoverSim(routes: routes, truth: t, horizonMs: 20 * 60 * s));
    rows.add(ctl);
    rows.add(r);
    expect(r.v4.cell, ctl.v4.cell);
  });

  test('H8 evidence arrives mid-failover (WARP leg fails, Shadow at 100 s)',
      () {
    final t = down({'warp:h3:masque': (t) => t >= 60 * s});
    final m = shadowModel(t, [c], lagMs: 0);
    noWorse(scenario('H8 evidence appears during recovery',
        (_) => FailoverSim(routes: routes, truth: t,
            evidence: (now, rng) => now < 100 * s ? null : m(now, rng))));
  });

  test('H9 failure Shadow cannot see (DNS-only for users of B)', () {
    final t = down({
      'fam:tor': (t) => t >= 60 * s,
      'fam:psiphon': (t) => t >= 0,
    });
    SimEvidence lie(int now, _) => SimEvidence({b.key: (p: 0.95, weight: 0.45)});
    noWorse(scenario('H9 Shadow says B fine, B fails for real',
        (_) => FailoverSim(routes: routes, truth: t, evidence: lie)));
  });

  test('H10 WARP fails, evidence wrong 20 % (regression of S6c)', () {
    final t = down({'warp:h3:masque': (t) => t >= 60 * s});
    noWorse(scenario('H10 WARP fails, evidence wrong 20%',
        (i) => FailoverSim(routes: routes, truth: t, seed: i,
            evidence: shadowModel(t, [b, c, d, e],
                lagMs: 30 * s, errorRate: 0.2)),
        seeds: 200));
  });

  tearDownAll(() {
    // ignore: avoid_print
    print([
      '| scenario | v2 (intel off) | v3 | v3 + §16 |',
      '|---|---|---|---|',
      ...rows.map((r) => '$r'),
    ].join('\n'));
  });
}
