// IAPE — the pure learning/selection core (docs/iape.md). Runs without any
// platform: an in-memory store and a fake clock. (IAPE phase 2 tests)
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/iape/iape_diagnostics.dart';
import 'package:aethone/connection/iape/iape_engine.dart';
import 'package:aethone/connection/iape/iape_model.dart';
import 'package:aethone/connection/iape/iape_store.dart';

const masqueH3 = IapeCandidate('masque-h3', WireClass.udp, energyPrior: .35);
const masqueH2 = IapeCandidate('masque-h2', WireClass.tcp, energyPrior: .4);
const wireguard = IapeCandidate('wireguard', WireClass.udp, energyPrior: .2);
const gool = IapeCandidate('gool', WireClass.udp, energyPrior: .5);
const lantern = IapeCandidate('lantern', WireClass.tcp, energyPrior: .55);

const ladder = [masqueH3, masqueH2, wireguard, gool, lantern];

const home = NetworkContext(transport: 'wifi', id: 'aaaaaaaaaaaa');
const office = NetworkContext(transport: 'wifi', id: 'bbbbbbbbbbbb');
const cell = NetworkContext(transport: 'cellular', id: 'cccccccccccc');

class Clock {
  DateTime t = DateTime.utc(2026, 12, 13, 12);
  DateTime call() => t;
  void advance(Duration d) => t = t.add(d);
}

IntelligentProtocolEngine engine(IapeStore store, Clock clock) =>
    IntelligentProtocolEngine(
      store: store,
      candidates: ladder,
      clock: clock.call,
      timeouts: const {
        'lantern': IapeTimeouts(
          floor: Duration(seconds: 30),
          ceiling: Duration(seconds: 120),
          unknown: Duration(seconds: 120),
        ),
      },
    );


void ok(IntelligentProtocolEngine e, NetworkContext n, IapeCandidate c,
    int times, {int ms = 3000}) {
  for (var i = 0; i < times; i++) {
    e.recordAttempt(n, c, ok: true, connectMs: ms, probeMs: 120);
  }
}

void bad(IntelligentProtocolEngine e, NetworkContext n, IapeCandidate c,
    int times) {
  for (var i = 0; i < times; i++) {
    e.recordAttempt(n, c, ok: false);
  }
}

List<String> keys(IapePlan p) => [for (final x in p.entries) x.candidate.key];

void main() {
  group('Lantern scheduling', () {
    test('deferred behind a faster candidate with good history', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      ok(e, home, lantern, 3, ms: 40000);
      ok(e, home, wireguard, 3);
      bad(e, home, masqueH3, 1);
      final k = keys(e.plan(home));
      expect(k.indexOf('lantern'), greaterThan(k.indexOf('wireguard')));
    });

    test('one success is not "good history" (no deferral on n=1)', () {
      final e = engine(IapeStore(MemoryIapeKv()), Clock());
      // Lantern has the only real history; wireguard one lucky success.
      ok(e, home, lantern, 6, ms: 35000);
      ok(e, home, wireguard, 1);
      final p = e.plan(home);
      final lw = keys(p);
      final lanternScore =
          p.entries.firstWhere((x) => x.candidate.key == 'lantern').score;
      final wgScore =
          p.entries.firstWhere((x) => x.candidate.key == 'wireguard').score;
      if (lanternScore.utility > wgScore.utility) {
        expect(lw.indexOf('lantern'), lessThan(lw.indexOf('wireguard')));
      }
      expect(wgScore.confidence, lessThan(0.3));
    });

    test('only viable candidate gets the full cold-start ceiling', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (final c in [masqueH3, masqueH2, wireguard, gool]) {
        bad(e, home, c, 3); // every breaker opens
      }
      ok(e, home, lantern, 3, ms: 31000); // learned window ≈ 30–40 s
      final p = e.plan(home);
      final l = p.entries.firstWhere((x) => x.candidate.key == 'lantern');
      expect(p.entries.first.candidate.key, 'lantern');
      expect(l.timeout, const Duration(seconds: 120));
      expect(p.budget, const Duration(seconds: 240));
    });

    test('with alternatives Lantern keeps its learned (shorter) window', () {
      final e = engine(IapeStore(MemoryIapeKv()), Clock());
      ok(e, home, lantern, 4, ms: 31000);
      final l = e.plan(home).entries.firstWhere((x) => x.candidate.key == 'lantern');
      expect(l.timeout, lessThan(const Duration(seconds: 120)));
      expect(l.timeout, greaterThanOrEqualTo(const Duration(seconds: 30)));
    });
  });

  group('multi-day learning scenario', () {
    test('WireGuard good day 1, MASQUE poor day 2 → WireGuard; then adapts',
        () {
      final clock = Clock();
      final store = IapeStore(MemoryIapeKv());
      var e = engine(store, clock);
      // Day 1: WireGuard connects fast and holds.
      ok(e, home, wireguard, 4);
      e.recordSession(home, wireguard,
          connected: const Duration(hours: 2), avgPingMs: 80);
      // Day 2: MASQUE struggles.
      clock.advance(const Duration(days: 1));
      ok(e, home, masqueH3, 1, ms: 9000);
      bad(e, home, masqueH3, 3);
      expect(e.plan(home).entries.first.candidate.key, 'wireguard');

      // Restart: a fresh engine over the same persisted store.
      e = engine(store, clock);
      expect(e.plan(home).entries.first.candidate.key, 'wireguard');

      // Days 3–6: WireGuard gets blocked, MASQUE recovers.
      for (var d = 0; d < 4; d++) {
        clock.advance(const Duration(days: 1));
        bad(e, home, wireguard, 2);
        ok(e, home, masqueH3, 3, ms: 4000);
        e.recordSession(home, masqueH3,
            connected: const Duration(hours: 2), avgPingMs: 90);
      }
      clock.advance(const Duration(hours: 7)); // breakers long closed
      expect(e.plan(home).entries.first.candidate.key, 'masque-h3');
    });

    test('policies really change the ranking', () {
      final e = engine(IapeStore(MemoryIapeKv()), Clock());
      // WireGuard: fast and low latency but drops a lot.
      ok(e, home, wireguard, 5, ms: 2500);
      e.recordSession(home, wireguard,
          connected: const Duration(hours: 3), drops: 9, avgPingMs: 40,
          peakDownKbps: 40000);
      // MASQUE H2: slow to connect, laggy, rock solid.
      ok(e, home, masqueH2, 5, ms: 20000);
      e.recordSession(home, masqueH2,
          connected: const Duration(hours: 3), avgPingMs: 400,
          peakDownKbps: 3000);
      e.policy = AutoPolicy.fastest;
      final fast = keys(e.plan(home));
      e.policy = AutoPolicy.stable;
      final stable = keys(e.plan(home));
      expect(fast.indexOf('wireguard'), lessThan(fast.indexOf('masque-h2')));
      expect(stable.indexOf('masque-h2'), lessThan(stable.indexOf('wireguard')));
    });
  });

  group('diagnostics', () {
    test('bounded ring, percentiles from real sessions only, no PII', () {
      var now = 0;
      final d = IapeDiagnostics(capacity: 5, clockMs: () => now);
      expect(d.summary().connectP50, isNull);
      for (var i = 0; i < 8; i++) {
        d.begin(auto: true, networkClass: 'wifi/dual');
        now += 2;
        d.plan('bestHere', ['wireguard u=0.7']);
        d.attemptStart('wireguard');
        now += 1000 * (i + 1);
        d.attemptEnd(ok: i.isEven, failCode: i.isEven ? null : 'probe');
        d.finish(success: i.isEven);
      }
      expect(d.sessions.length, 5);
      final b = d.summary();
      expect(b.sessions, 5);
      expect(b.decisionP50, 2);
      expect(b.successRate, closeTo(2 / 5, 1e-9)); // kept i = 3..7: 4, 6 ok
      expect(b.connectP95, isNotNull);
      d.begin(auto: true, networkClass: '192.168.1.1 MyWifi');
      expect(d.current!.networkClass, 'unknown');
      expect(d.report(), isNot(contains('192.168')));
    });

    test('Lantern phase only moves forward; percentile is nearest-rank', () {
      final d = IapeDiagnostics();
      d.begin(auto: true, networkClass: 'cellular/ipv4');
      d.attemptStart('lantern');
      d.lantern(LanternPhase.coreReady);
      d.lantern(LanternPhase.sidecarStarted);
      expect(d.current!.attempts.last.lanternPhase, LanternPhase.coreReady);
      expect(IapeDiagnostics.percentile([5, 1, 3, 2, 4], 50), 3);
      expect(IapeDiagnostics.percentile([5, 1, 3, 2, 4], 95), 5);
    });
  });
}
