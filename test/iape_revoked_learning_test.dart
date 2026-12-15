// Phase 1.2 × IAPE finalization — decision 3 (PHASE1_2_IAPE_FINALIZATION_BRIEF
// §4): a session that ended by a VPN revocation has NO effect on learning
// (ranking, success-p, breaker, scorecard, performance history, adaptive
// weights, future ordering), while its measurements stay in the diagnostics.
//
// Pure engine + diagnostics: an in-memory store, a fake clock. The adapter
// side (which never hands such a session to the engine) is pinned in
// test/security_phase1_2_iape_revocation_test.dart (L-series).
import 'dart:math';

import 'package:aethone/connection/iape/iape_diagnostics.dart';
import 'package:aethone/connection/iape/iape_engine.dart';
import 'package:aethone/connection/iape/iape_model.dart';
import 'package:aethone/connection/iape/iape_store.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/connection/smart_scorecard.dart';
import 'package:flutter_test/flutter_test.dart';

const masqueH3 = IapeCandidate('masque-h3', WireClass.udp, energyPrior: .35);
const masqueH2 = IapeCandidate('masque-h2', WireClass.tcp, energyPrior: .4);
const wireguard = IapeCandidate('wireguard', WireClass.udp, energyPrior: .2);
const gool = IapeCandidate('gool', WireClass.udp, energyPrior: .5);
const ladder = [masqueH3, masqueH2, wireguard, gool];
const home = NetworkContext(transport: 'wifi', id: 'aaaaaaaaaaaa');

class _Clock {
  DateTime t = DateTime.utc(2026, 12, 15, 12);
  DateTime call() => t;
  void advance(Duration d) => t = t.add(d);
}

IntelligentProtocolEngine _engine(_Clock clock) => IntelligentProtocolEngine(
      store: IapeStore(MemoryIapeKv()),
      candidates: ladder,
      clock: clock.call,
    );

List<String> _order(IntelligentProtocolEngine e) =>
    e.plan(home).entries.map((x) => x.candidate.key).toList();

/// Everything learning reads, as one comparable string.
String _learnState(IntelligentProtocolEngine e) => e.store.encode();

void _revokedSession(IntelligentProtocolEngine e, IapeCandidate c,
    {Duration connected = const Duration(minutes: 30)}) {
  e.recordSession(home, c,
      connected: connected,
      drops: 3,
      avgPingMs: 900,
      peakDownKbps: 50000,
      peakUpKbps: 9000,
      cpuMsPerMin: 4000,
      recoveryMs: 7000,
      endedByRevoke: true);
}

void main() {
  group('decision 3 — normal sessions keep learning as before', () {
    test('L1. a normal session affects the ranking', () {
      final clock = _Clock();
      final e = _engine(clock);
      for (final c in ladder) {
        e.recordAttempt(home, c, ok: true, connectMs: 3000, probeMs: 100);
      }
      final before = _order(e);
      for (var i = 0; i < 4; i++) {
        e.recordSession(home, masqueH3,
            connected: const Duration(minutes: 3), drops: 4, avgPingMs: 400);
        e.recordSession(home, gool,
            connected: const Duration(hours: 2), avgPingMs: 60, peakDownKbps: 20000);
        clock.advance(const Duration(hours: 1));
      }
      final after = _order(e);
      expect(after, isNot(before), reason: 'real sessions move the ranking');
      expect(after.indexOf('gool'), lessThan(after.indexOf('masque-h3')));
    });

    test('L2. a successful session records what it measured (unchanged rule)', () {
      final e = _engine(_Clock());
      e.recordAttempt(home, wireguard, ok: true, connectMs: 2000, probeMs: 80);
      e.recordSession(home, wireguard,
          connected: const Duration(minutes: 40),
          avgPingMs: 120,
          peakDownKbps: 8000,
          peakUpKbps: 900);
      final s = e.store.contexts.values.first.protocols['wireguard']!;
      expect(s.sessionMin, closeTo(40, 0.001));
      expect(s.pingMs, isNotNull);
      expect(s.downKbps, isNotNull);
      expect(s.upKbps, isNotNull);
      expect(s.connectedHours, greaterThan(0));
    });

    test('L3. a normal failed attempt is learned per the existing rules', () {
      final e = _engine(_Clock());
      e.recordAttempt(home, masqueH3, ok: false);
      final s = e.store.contexts.values.first.protocols['masque-h3']!;
      expect(s.samples, 1);
      expect(s.failures, greaterThan(0));
      expect(s.successes, 0);
    });
  });

  group('decision 3 — a revoked session has zero learning effect', () {
    test('L4. endedByRevoke changes nothing in the store (any measurement)', () {
      final clock = _Clock();
      final e = _engine(clock);
      e.recordAttempt(home, wireguard, ok: true, connectMs: 2000, probeMs: 80);
      e.recordSession(home, wireguard, connected: const Duration(minutes: 10));
      final state = _learnState(e);
      final order = _order(e);
      clock.advance(const Duration(minutes: 5));
      _revokedSession(e, wireguard);
      _revokedSession(e, masqueH3, connected: const Duration(hours: 3));
      expect(_learnState(e), state, reason: 'store byte-identical');
      expect(_order(e), order);
    });

    test('L5. the revoked session\'s ping/throughput stay in the diagnostics', () {
      final d = IapeDiagnostics();
      final rec = d.begin(auto: true, networkClass: 'wifi/v4');
      d.attemptStart('wireguard');
      d.attemptEnd(ok: true);
      d.finish(success: true);
      d.revokedSession(
        const IapeRevokedSession(
          candidate: 'wireguard',
          connectedMs: 600000,
          drops: 1,
          avgPingMs: 123.4,
          peakDownKbps: 4567.8,
          peakUpKbps: 890.1,
        ),
        record: rec,
        auto: true,
        networkClass: 'wifi/v4',
      );
      final j = rec.toJson();
      expect(j['endedBy'], 'revoked');
      expect(j['revokeReason'], 'revoked');
      expect(j['revokedAtMs'], isA<int>());
      final m = j['revokedSession'] as Map;
      expect(m['avgPingMs'], 123);
      expect(m['peakDownKbps'], 4568);
      expect(m['peakUpKbps'], 890);
      expect(m['connectedMs'], 600000);
      expect(m['ownership'], 'lost');
      expect(d.report(), contains('revoked after connecting (session not learned): 1'));
      expect(rec.success, isTrue, reason: 'the connect itself had succeeded');
    });

    test('L5b. a revoked MANUAL session (no walk record) gets its own record', () {
      final d = IapeDiagnostics();
      final rec = d.revokedSession(
        const IapeRevokedSession(candidate: 'masque-h3', connectedMs: 1000, drops: 0),
        auto: false,
        networkClass: 'cellular/v4',
        reason: 'establish-failed',
      );
      expect(d.current, same(rec));
      expect(rec.auto, isFalse);
      expect(rec.endedBy, 'revoked');
      expect(rec.revokeReason, 'establish-failed');
      expect(d.summary().sessions, 0, reason: 'never a benchmark failure');
    });

    test('L6. recording a diagnostic never touches the scorecard or the ranking', () {
      final e = _engine(_Clock());
      final card = SmartScorecard()..record(ProtocolId.wireguard, true, 90);
      e.recordAttempt(home, wireguard, ok: true, connectMs: 2000, probeMs: 80);
      final state = _learnState(e), cardState = card.encode(), order = _order(e);
      final d = IapeDiagnostics();
      for (var i = 0; i < 60; i++) {
        d.revokedSession(
          IapeRevokedSession(candidate: 'wireguard', connectedMs: i * 1000, drops: i,
              avgPingMs: 10.0 * i, peakDownKbps: 100.0 * i),
          auto: i.isEven,
          networkClass: 'wifi/v4',
        );
      }
      expect(_learnState(e), state);
      expect(card.encode(), cardState);
      expect(_order(e), order);
      expect(d.sessions.length, d.capacity, reason: 'the ring stays bounded');
    });

    test('L7. a previously revoked session has no side effect on the next IAPE run', () {
      final cA = _Clock(), cB = _Clock();
      final a = _engine(cA), b = _engine(cB);
      for (final e in [a, b]) {
        e.recordAttempt(home, wireguard, ok: true, connectMs: 2500, probeMs: 90);
        e.recordAttempt(home, masqueH3, ok: true, connectMs: 2600, probeMs: 95);
      }
      _revokedSession(a, wireguard, connected: const Duration(seconds: 7));
      _revokedSession(a, wireguard, connected: const Duration(hours: 5));
      cA.advance(const Duration(minutes: 1));
      cB.advance(const Duration(minutes: 1));
      expect(_order(a), _order(b));
      expect(_learnState(a), _learnState(b));
      final pa = a.plan(home), pb = b.plan(home);
      expect(pa.reason, pb.reason);
      for (var i = 0; i < pa.entries.length; i++) {
        expect(pa.entries[i].timeout, pb.entries[i].timeout,
            reason: 'adaptive windows identical');
      }
    });

    test('L8. property: a mix of normal and revoked sessions is deterministic and '
        'equals the normal-only history (400 seeds)', () {
      for (var seed = 0; seed < 400; seed++) {
        final rnd = Random(seed);
        final steps = <(int, IapeCandidate, int, bool, bool)>[];
        for (var i = 0; i < 12; i++) {
          steps.add((
            rnd.nextInt(4), // 0 attempt ok, 1 attempt fail, 2 session, 3 session
            ladder[rnd.nextInt(ladder.length)],
            5 + rnd.nextInt(7200),
            rnd.nextBool(), // revoked?
            rnd.nextBool(),
          ));
        }
        String run({required bool withRevoked}) {
          final clock = _Clock();
          final e = _engine(clock);
          for (final (kind, c, secs, revoked, _) in steps) {
            switch (kind) {
              case 0:
                e.recordAttempt(home, c, ok: true, connectMs: secs, probeMs: 50 + secs % 300);
              case 1:
                e.recordAttempt(home, c, ok: false);
              default:
                if (revoked) {
                  if (withRevoked) _revokedSession(e, c, connected: Duration(seconds: secs));
                } else {
                  e.recordSession(home, c,
                      connected: Duration(seconds: secs), drops: secs % 3,
                      avgPingMs: 40.0 + secs % 200);
                }
            }
            clock.advance(const Duration(minutes: 7));
          }
          return '${_learnState(e)}|${_order(e)}';
        }

        final mixed1 = run(withRevoked: true);
        final mixed2 = run(withRevoked: true);
        final normalOnly = run(withRevoked: false);
        expect(mixed1, mixed2, reason: 'seed $seed: repeatable');
        expect(mixed1, normalOnly, reason: 'seed $seed: revoked sessions add nothing');
      }
    });
  });
}
