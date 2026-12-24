// IAPE — the pure learning/selection core (docs/iape.md). Runs without any
// platform: an in-memory store and a fake clock.
import 'package:flutter_test/flutter_test.dart';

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

void main() {
  group('cold start', () {
    test('no history: the exploration ladder, reason coldStart', () {
      final e = engine(IapeStore(MemoryIapeKv()), Clock());
      final p = e.plan(home);
      expect(p.entries.map((x) => x.candidate.key).toList(),
          ladder.map((c) => c.key).toList());
      expect(p.reason, IapeReason.coldStart);
      // Unknown timeouts are the family budgets, never a guess.
      expect(p.entries.first.timeout, const Duration(seconds: 25));
      expect(p.entries.last.timeout, const Duration(seconds: 120));
    });

    test('an unknown candidate is never ranked below a known-bad one', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 3; i++) {
        e.recordAttempt(home, masqueH3, ok: false);
      }
      final order = e.plan(home).entries.map((x) => x.candidate.key).toList();
      expect(order.indexOf('masque-h3'), order.length - 1);
      expect(order.indexOf('gool'), lessThan(order.indexOf('masque-h3')));
    });
  });

  group('learning from manual connects', () {
    test('manual WireGuard + MASQUE history steers the first Auto pick', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      // Day 1: the user picks WireGuard by hand — fast and stable.
      e.recordAttempt(home, wireguard, ok: true, connectMs: 3000, probeMs: 90);
      e.recordSession(home, wireguard,
          connected: const Duration(hours: 2), avgPingMs: 95, peakDownKbps: 9000);
      clock.advance(const Duration(days: 1));
      // Day 2: MASQUE by hand — slower, dropped twice.
      e.recordAttempt(home, masqueH3, ok: true, connectMs: 9000, probeMs: 220);
      e.recordSession(home, masqueH3,
          connected: const Duration(hours: 1), drops: 2, avgPingMs: 240);
      clock.advance(const Duration(days: 2));
      final p = e.plan(home);
      expect(p.entries.first.candidate.key, 'wireguard');
      expect(p.reason, IapeReason.bestHere);
    });

    test('stability beats raw speed (a fast candidate that keeps dropping)', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 4; i++) {
        e.recordAttempt(home, masqueH3, ok: true, connectMs: 2500, probeMs: 60);
        e.recordSession(home, masqueH3,
            connected: const Duration(minutes: 20), drops: 3, peakDownKbps: 20000);
        e.recordAttempt(home, wireguard, ok: true, connectMs: 4000, probeMs: 110);
        e.recordSession(home, wireguard,
            connected: const Duration(hours: 1), peakDownKbps: 12000);
      }
      e.policy = AutoPolicy.balanced;
      expect(e.plan(home).entries.first.candidate.key, 'wireguard');
      e.policy = AutoPolicy.stable;
      expect(e.plan(home).entries.first.candidate.key, 'wireguard');
    });
  });

  group('network context', () {
    test('each network learns its own winner', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 3; i++) {
        e.recordAttempt(home, wireguard, ok: true, connectMs: 3000, probeMs: 80);
        e.recordAttempt(home, lantern, ok: false);
        e.recordAttempt(office, wireguard, ok: false);
        e.recordAttempt(office, lantern, ok: true, connectMs: 30000, probeMs: 300);
      }
      expect(e.plan(home).entries.first.candidate.key, 'wireguard');
      expect(e.plan(office).entries.first.candidate.key, 'lantern');
    });

    test('a new network of a known type borrows the class history', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 4; i++) {
        e.recordAttempt(home, masqueH2, ok: true, connectMs: 5000, probeMs: 100);
        e.recordAttempt(home, masqueH3, ok: false);
      }
      const cafe = NetworkContext(transport: 'wifi', id: 'dddddddddddd');
      final p = e.plan(cafe);
      expect(p.entries.first.candidate.key, 'masque-h2');
      expect(p.reason, IapeReason.bestSimilar);
    });

    test('UDP restriction is inferred from real outcomes', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      e.recordAttempt(cell, masqueH3, ok: false);
      e.recordAttempt(cell, wireguard, ok: false);
      e.recordAttempt(cell, gool, ok: false);
      e.recordAttempt(cell, masqueH2, ok: true, connectMs: 6000);
      expect(e.store.contexts[cell.key]!.udpRestricted, isTrue);
      final s = e.score(cell, const IapeCandidate('mim', WireClass.udp));
      expect(s.demotedByWire, isTrue);
    });
  });

  group('decay, breaker, timeouts', () {
    test('old failures fade: a candidate recovers its standing', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 5; i++) {
        e.recordAttempt(home, masqueH3, ok: false);
      }
      final before = e.score(home, masqueH3).successP;
      clock.advance(const Duration(days: 21));
      final after = e.score(home, masqueH3).successP;
      expect(after, greaterThan(before));
    });

    test('circuit breaker opens after 3 straight failures and half-opens', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      e.recordAttempt(home, wireguard, ok: true, connectMs: 3000);
      for (var i = 0; i < 3; i++) {
        e.recordAttempt(home, wireguard, ok: false);
      }
      expect(e.score(home, wireguard).breakerOpen, isTrue);
      expect(e.plan(home).entries.last.candidate.key, 'wireguard');
      clock.advance(const Duration(minutes: 6));
      expect(e.score(home, wireguard).breakerOpen, isFalse);
    });

    test('adaptive timeout follows the candidate\'s own connect history', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (final ms in [3000, 3400, 2800, 3100]) {
        e.recordAttempt(home, wireguard, ok: true, connectMs: ms);
      }
      final t = e.timeoutFor(home, wireguard);
      expect(t, greaterThanOrEqualTo(const Duration(seconds: 10)));
      expect(t, lessThan(const Duration(seconds: 25)));
      for (final ms in [45000, 50000, 40000]) {
        e.recordAttempt(home, lantern, ok: true, connectMs: ms);
      }
      final tl = e.timeoutFor(home, lantern);
      expect(tl, greaterThan(const Duration(seconds: 45)));
      expect(tl, lessThanOrEqualTo(const Duration(seconds: 120)));
    });

    test('a user cancel teaches nothing', () {
      final e = engine(IapeStore(MemoryIapeKv()), Clock());
      e.recordAttempt(home, wireguard, ok: false, userCancelled: true);
      expect(e.store.contexts, isEmpty);
    });
  });

  group('failover + anti-flapping', () {
    test('a stable best session is retried once; a fresh failure switches', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 4; i++) {
        e.recordAttempt(home, wireguard, ok: true, connectMs: 3000, probeMs: 80);
      }
      expect(e.onDegraded(home, wireguard, uptime: const Duration(minutes: 30)),
          FailoverAction.retrySame);
      expect(e.onDegraded(home, wireguard, uptime: const Duration(seconds: 20)),
          FailoverAction.switchNext);
    });

    test('too many switches in the window → giveUp', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 3; i++) {
        e.onDegraded(home, wireguard, uptime: Duration.zero);
      }
      expect(e.onDegraded(home, wireguard, uptime: Duration.zero),
          FailoverAction.giveUp);
      clock.advance(const Duration(minutes: 11));
      expect(e.onDegraded(home, wireguard, uptime: Duration.zero),
          FailoverAction.switchNext);
    });

    test('docs §16 (B11): a wall clock set back does not pin giveUp for '
        'the size of the jump', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 3; i++) {
        e.onDegraded(home, wireguard, uptime: Duration.zero);
      }
      clock.advance(const Duration(hours: -2)); // set back 2 h
      // Right after the jump the budget is still spent (no loosening)…
      expect(e.onDegraded(home, wireguard, uptime: Duration.zero),
          FailoverAction.giveUp);
      // …and one window later it is free again (v3: two more hours).
      clock.advance(const Duration(minutes: 11));
      expect(e.onDegraded(home, wireguard, uptime: Duration.zero),
          FailoverAction.switchNext);
    });

    test('demote moves the failed candidate behind its runner-up', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 3; i++) {
        e.recordAttempt(home, wireguard, ok: true, connectMs: 3000, probeMs: 80);
        e.recordAttempt(home, masqueH2, ok: true, connectMs: 3500, probeMs: 90);
      }
      final p = e.plan(home, demote: 'wireguard');
      expect(p.entries.first.candidate.key, isNot('wireguard'));
      expect(p.entries[1].candidate.key, 'wireguard');
      expect(p.reason, IapeReason.failover);
    });
  });

  group('persistence', () {
    test('round trip survives a restart byte-for-byte', () async {
      final kv = MemoryIapeKv();
      final clock = Clock();
      final a = engine(IapeStore(kv), clock);
      a.recordAttempt(home, wireguard, ok: true, connectMs: 3000, probeMs: 80);
      a.recordSession(home, wireguard, connected: const Duration(minutes: 30));
      a.recordAutoOutcome(wireguard, IapeReason.bestHere, firstTry: true);
      await a.store.flush();
      final s2 = IapeStore(kv);
      await s2.load();
      expect(s2.loadState, 'ok');
      expect(s2.encode(), a.store.encode());
      final b = engine(s2, clock);
      expect(b.plan(home).entries.first.candidate.key, 'wireguard');
    });

    test('corrupt, future-schema and hostile blobs load empty, never throw',
        () async {
      for (final raw in [
        '{not json',
        '{"v":99,"c":{}}',
        '[]',
        '{"v":1,"c":{"n:x":{"p":{"wireguard":{"s":-5,"f":"x","cm":1e99}}}}}',
      ]) {
        final kv = MemoryIapeKv()..value = raw;
        final s = IapeStore(kv);
        await s.load();
        final e = engine(s, Clock());
        expect(() => e.plan(home), returnsNormally, reason: raw);
      }
    });

    test('flush is batched: no write without a change', () async {
      final kv = MemoryIapeKv();
      final e = engine(IapeStore(kv), Clock());
      await e.store.flush();
      expect(kv.writes, 0);
      e.recordAttempt(home, wireguard, ok: true, connectMs: 3000);
      e.recordAttempt(home, wireguard, ok: true, connectMs: 3000);
      await e.store.flush();
      await e.store.flush();
      expect(kv.writes, 1);
    });

    test('the network list is bounded (LRU)', () async {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 40; i++) {
        clock.advance(const Duration(minutes: 1));
        final ctx = NetworkContext(
            transport: 'wifi', id: i.toRadixString(16).padLeft(12, '0'));
        e.recordAttempt(ctx, wireguard, ok: true, connectMs: 3000);
      }
      await e.store.flush();
      final nets = e.store.contexts.keys.where((k) => k.startsWith('n:'));
      expect(nets.length, IapeStore.maxNetworks);
      expect(e.store.contexts.containsKey(IapeStore.globalKey), isTrue);
    });

    test('decision time is measured separately and stays tiny', () {
      final clock = Clock();
      final e = engine(IapeStore(MemoryIapeKv()), clock);
      for (var i = 0; i < 50; i++) {
        e.recordAttempt(home, ladder[i % ladder.length], ok: i.isEven,
            connectMs: 3000 + i * 10);
      }
      final p = e.plan(home);
      expect(p.decisionTime, lessThan(const Duration(milliseconds: 50)));
    });
  });

  test('privacy: the platform context id must be an opaque hex hash', () {
    final c = NetworkContext.fromPlatform(
        {'transport': 'wifi', 'id': 'MyHomeWiFi-SSID', 'ipv4': true});
    expect(c.id, isNull); // a raw name is refused, never stored
    final ok = NetworkContext.fromPlatform(
        {'transport': 'wifi', 'id': '0123456789abcdef'});
    expect(ok.key, 'n:0123456789abcdef');
  });
}
