// docs/shadow-mode.md §15.5 — baseline (v2 supervisor) vs failover
// intelligence, on the deterministic simulator. SIMULATED results only.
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

class Row {
  Row(this.name, this.base, this.intel);
  final String name;
  final Agg base;
  final Agg intel;
  @override
  String toString() =>
      '| $name | ${base.cell} | ${intel.cell} |';
}

class Agg {
  final List<SimResult> rs = [];
  void add(SimResult r) => rs.add(r);
  double get rec => rs.where((r) => r.recovered).length / rs.length;
  double get ttr =>
      rs.map((r) => r.ttrMs).reduce((x, y) => x + y) / rs.length / 1000;
  double get sw => rs.map((r) => r.switches).reduce((x, y) => x + y) / rs.length;
  double get osc =>
      rs.map((r) => r.oscillations).reduce((x, y) => x + y) / rs.length;
  double get wrong =>
      rs.map((r) => r.wrongAttribution).reduce((x, y) => x + y) / rs.length;
  double get dials => rs.map((r) => r.dials).reduce((x, y) => x + y) / rs.length;
  String f(double v) => v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2);
  String get cell =>
      'rec ${(rec * 100).round()}% · TTR ${ttr.toStringAsFixed(0)}s · '
      'sw ${f(sw)} · osc ${f(osc)} · wrong ${f(wrong)} · dials ${f(dials)}';
}

Row scenario(String name, FailoverSim Function(int seed) mk, {int seeds = 1}) {
  final base = Agg(), intel = Agg();
  for (var i = 1; i <= seeds; i++) {
    final sim = mk(i);
    base.add(sim.run(intel: false));
    intel.add(sim.run(intel: true));
  }
  return Row(name, base, intel);
}

void main() {
  final rows = <Row>[];
  void check(Row r, {bool identical = false}) {
    rows.add(r);
    if (identical) {
      expect(r.intel.cell, r.base.cell, reason: r.name);
      return;
    }
    expect(r.intel.rec, greaterThanOrEqualTo(r.base.rec), reason: r.name);
    // Recovery time may grow by ≤ 5 % only when it buys fewer switches
    // (the network-wide hold keeps the user's route instead of hopping).
    expect(
        r.intel.ttr,
        lessThanOrEqualTo(
            r.intel.sw < r.base.sw ? r.base.ttr * 1.05 + 0.5 : r.base.ttr + 0.5),
        reason: r.name);
    expect(r.intel.sw, lessThanOrEqualTo(r.base.sw), reason: r.name);
    expect(r.intel.osc, lessThanOrEqualTo(r.base.osc), reason: r.name);
    expect(r.intel.wrong, lessThanOrEqualTo(r.base.wrong), reason: r.name);
  }

  final torDown = down({'fam:tor': (t) => t >= 60 * s});
  final warpDown = down({'warp:h3:masque': (t) => t >= 60 * s});
  final netOut = down({'net': (t) => t >= 60 * s && t < 180 * s});
  final flap = down({'net': (t) => t >= 60 * s && (t ~/ s) % 60 < 20});

  test('S1 single-protocol failure (Tor), no Shadow', () {
    check(scenario('S1 Tor fails, no Shadow',
        (_) => FailoverSim(routes: routes, truth: torDown)));
  });
  test('S1b single-protocol failure, Shadow sees the WARP leg healthy', () {
    check(scenario('S1b Tor fails, Shadow (lag 30 s)',
        (_) => FailoverSim(routes: routes, truth: torDown,
            evidence: shadowModel(torDown, [c], lagMs: 30 * s))));
  });
  test('S2 shared WARP failure, no Shadow (real correlated failures)', () {
    check(scenario('S2 WARP leg fails, no Shadow',
        (_) => FailoverSim(routes: routes, truth: warpDown)));
  });
  test('S2b shared WARP failure, Shadow lag 30 s', () {
    check(scenario('S2b WARP leg fails, Shadow (lag 30 s)',
        (_) => FailoverSim(routes: routes, truth: warpDown,
            evidence: shadowModel(warpDown, [c], lagMs: 30 * s))));
  });
  test('S2c shared WARP failure, Shadow lag 180 s (stale-ish)', () {
    check(scenario('S2c WARP leg fails, Shadow (lag 180 s)',
        (_) => FailoverSim(routes: routes, truth: warpDown,
            evidence: shadowModel(warpDown, [c], lagMs: 180 * s))));
  });
  test('S3 whole-network outage the OS does not see, Shadow lag 30 s', () {
    check(scenario('S3 network outage 120 s (OS blind), Shadow lag 30 s',
        (_) => FailoverSim(routes: routes, truth: netOut,
            evidence: shadowModel(netOut, [c], lagMs: 30 * s))));
  });
  test('S3b whole-network outage, no Shadow', () {
    check(scenario('S3b network outage 120 s (OS blind), no Shadow',
        (_) => FailoverSim(routes: routes, truth: netOut)));
  });
  test('S3c whole-network outage the OS sees (Android validated)', () {
    check(scenario('S3c network outage 120 s (OS sees)',
        (_) => FailoverSim(routes: routes, truth: netOut, osSeesNetwork: true,
            evidence: shadowModel(netOut, [c], lagMs: 30 * s))));
  });
  test('S4 flapping network (20 s down / 60 s), OS blind, Shadow', () {
    check(scenario('S4 flapping (OS blind), Shadow lag 30 s',
        (_) => FailoverSim(routes: routes, truth: flap,
            evidence: shadowModel(flap, [c], lagMs: 30 * s))));
  });
  test('S5 stale evidence after a network change is never used', () {
    // Evidence from the OLD network claims B (psiphon over WARP) fails and
    // D works; on the new network Tor fails and B works.
    SimEvidence lie(int t, _) => SimEvidence({
          b.key: (p: 0.0, weight: 0.5),
          d.key: (p: 1.0, weight: 0.5),
        });
    final r = scenario('S5 stale evidence after network change',
        (_) => FailoverSim(routes: routes, truth: torDown, evidence: lie,
            networkSwitchAtMs: 30 * s));
    check(r);
    expect(r.intel.rs.single.endRoute, b.key);
  });
  test('S6 low-weight noisy evidence is ignored (identical to baseline)', () {
    check(
        scenario('S6 noisy, under-weight evidence (err 50%, w 0.1)',
            (i) => FailoverSim(routes: routes, truth: torDown, seed: i,
                evidence: shadowModel(torDown, [b, c, d, e],
                    lagMs: 30 * s, errorRate: 0.5, weight: 0.1)),
            seeds: 100),
        identical: true);
  });
  test('S6b gated but WRONG 20% of the time (bounded harm)', () {
    final r = scenario('S6b Tor fails, evidence wrong 20%',
        (i) => FailoverSim(routes: routes, truth: torDown, seed: i,
            evidence: shadowModel(torDown, [b, c, d, e],
                lagMs: 30 * s, errorRate: 0.2)),
        seeds: 200);
    rows.add(r);
    // Not required to win; required to stay bounded: recovery never lost.
    expect(r.intel.rec, greaterThanOrEqualTo(r.base.rec));
  });
  test('S6c WARP fails, evidence wrong 20%', () {
    final r = scenario('S6c WARP fails, evidence wrong 20%',
        (i) => FailoverSim(routes: routes, truth: warpDown, seed: i,
            evidence: shadowModel(warpDown, [b, c, d, e],
                lagMs: 30 * s, errorRate: 0.2)),
        seeds: 200);
    rows.add(r);
    expect(r.intel.rec, greaterThanOrEqualTo(r.base.rec));
  });
  test('S8 Tor and Psiphon servers fail; Shadow saw Psiphon-over-WARP fail', () {
    final t = down({
      'fam:tor': (t) => t >= 60 * s,
      'fam:psiphon': (t) => t >= 0,
    });
    check(scenario('S8 Tor+Psiphon down, Shadow (lag 30 s)',
        (_) => FailoverSim(routes: routes, truth: t,
            evidence: shadowModel(t, [b, c], lagMs: 30 * s))));
  });
  test('S9 pinned route is never demoted on Shadow evidence', () {
    SimEvidence ev(int t, _) => SimEvidence({b.key: (p: 0.0, weight: 0.5)});
    final sim = FailoverSim(routes: routes, truth: torDown, evidence: ev,
        pinnedKey: b.key);
    final r = sim.run(intel: true);
    expect(r.endRoute, b.key);
    expect(r.decisions.last.notes[b.key], contains('pinned'));
  });
  test('S7 healthy session: no decisions, no switches', () {
    check(scenario('S7 nothing fails',
        (_) => FailoverSim(routes: routes, truth: down({}),
            evidence: shadowModel(down({}), [c]))), identical: true);
  });

  tearDownAll(() {
    // ignore: avoid_print
    print([
      '| scenario | baseline (v2) | failover intel |',
      '|---|---|---|',
      ...rows.map((r) => '$r'),
    ].join('\n'));
  });
}
