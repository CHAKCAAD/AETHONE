// docs/shadow-mode.md §15 — FailoverRanker + supervisor integration +
// the v3 network-wide rule. Pure, no sockets.
import 'package:aethone/connection/ahre/failover_intel.dart';
import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/session_supervisor.dart';
import 'package:aethone/connection/shadow/shadow_auto_feed.dart';
import 'package:aethone/connection/shadow/shadow_model.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/failover_sim.dart' show SimEvidence, simRoute;

typedef K = SupervisorEventKind;
typedef A = SupervisorActionKind;

void main() {
  final torChain = simRoute(ProtocolId.torChain);
  final psiChain = simRoute(ProtocolId.psiphonChain);
  final warp = simRoute(ProtocolId.masque);
  final lantern = simRoute(ProtocolId.lantern);
  final psiOnly = simRoute(ProtocolId.psiphonOnly);
  final torRev = simRoute(ProtocolId.torReverse);
  final base = [torChain, psiChain, warp, lantern, psiOnly];
  List<String> keys(List<RouteCandidate> l) => [for (final r in l) r.key];

  group('dependencies', () {
    test('chain and plain WARP share the outer WARP leg; reverse does not',
        () {
      expect(FailoverRanker.warpDependency(torChain),
          FailoverRanker.warpDependency(warp));
      expect(FailoverRanker.warpDependency(psiChain),
          FailoverRanker.warpDependency(warp));
      expect(FailoverRanker.warpDependency(torRev), isNull);
      expect(FailoverRanker.warpDependency(lantern), isNull);
      expect(FailoverRanker.plainWarpKey(torChain), warp.key);
    });
  });

  group('attribution', () {
    test('unknown without evidence; a single failure proves nothing', () {
      expect(
          FailoverRanker.attribute(failed: torChain, evidence: null),
          FailureAttribution.unknown);
      expect(FailoverRanker.attribute(failed: lantern, evidence: null),
          FailureAttribution.unknown);
    });
    test('Shadow: WARP leg healthy → the route; failing → shared', () {
      expect(
          FailoverRanker.attribute(
              failed: torChain,
              evidence: SimEvidence({warp.key: (p: 0.95, weight: 0.4)})),
          FailureAttribution.route);
      expect(
          FailoverRanker.attribute(
              failed: torChain,
              evidence: SimEvidence({warp.key: (p: 0.05, weight: 0.4)})),
          FailureAttribution.sharedDependency);
    });
    test('under-weight evidence is ignored', () {
      expect(
          FailoverRanker.attribute(
              failed: torChain,
              evidence: SimEvidence({warp.key: (p: 0.05, weight: 0.1)})),
          FailureAttribution.unknown);
    });
    test('two different routes on the same leg failed for real → shared',
        () {
      expect(
          FailoverRanker.attribute(
              failed: psiChain,
              evidence: null,
              failedInSession: [torChain, psiChain]),
          FailureAttribution.sharedDependency);
      // The same route twice is NOT correlation.
      expect(
          FailoverRanker.attribute(
              failed: torChain,
              evidence: null,
              failedInSession: [torChain, torChain]),
          FailureAttribution.unknown);
    });
    test('network-wide verdict wins', () {
      expect(
          FailoverRanker.attribute(
              failed: torChain,
              evidence: SimEvidence(const {}, networkWide: true)),
          FailureAttribution.network);
    });
  });

  group('ranking is bounded', () {
    test('intel off = base order minus the failed route', () {
      final r = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 0, intel: false,
          evidence: SimEvidence({psiChain.key: (p: 0, weight: 0.5)}));
      expect(keys(r.order), keys(base.sublist(1)));
      expect(r.decision.intel, isFalse);
    });
    test('no evidence → same order (a permutation that is the identity)',
        () {
      final r = FailoverRanker.rank(base: base, failed: torChain, nowMs: 0);
      expect(keys(r.order), keys(base.sublist(1)));
      expect(r.decision.reordered, isFalse);
    });
    test('shared WARP failure demotes every dependent, keeps them dialable',
        () {
      final r = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 0,
          evidence: SimEvidence({warp.key: (p: 0.0, weight: 0.5)}));
      expect(keys(r.order), keys([lantern, psiOnly, psiChain, warp]));
      expect(r.decision.notes[psiChain.key], contains('sharedDependency'));
      expect(r.decision.evidenceUsed, isTrue);
    });
    test('Shadow-bad demoted; Shadow-good moves up at most one place', () {
      final r = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 0,
          evidence: SimEvidence({
            psiChain.key: (p: 0.0, weight: 0.5),
            psiOnly.key: (p: 1.0, weight: 0.5),
          }));
      // psiOnly: from index 3 of [warp, lantern, psiOnly] … one place up.
      expect(keys(r.order), keys([warp, psiOnly, lantern, psiChain]));
    });
    test('an unproven route is never promoted; good never passes good', () {
      final r = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 0,
          evidence: SimEvidence({
            psiChain.key: (p: 1.0, weight: 0.5),
            warp.key: (p: 1.0, weight: 0.5),
          }));
      expect(keys(r.order), keys(base.sublist(1)));
    });
    test('pinned route is never demoted nor passed on Shadow evidence', () {
      final r = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 0, pinnedKey: psiChain.key,
          evidence: SimEvidence({
            psiChain.key: (p: 0.0, weight: 0.5),
            warp.key: (p: 1.0, weight: 0.5),
          }));
      expect(r.order.first, psiChain);
    });
    test('real failure quarantines for 3 minutes, then the base order', () {
      final q = {psiChain.key: 0};
      final r1 = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 60000, realFailureAt: q);
      expect(r1.order.last, psiChain);
      // v3 (hardening off): straight back to the base order.
      final r2 = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 181000, realFailureAt: q,
          hardening: false);
      expect(r2.order.first, psiChain);
      // §16 (I2): after the quarantine it is still dialled after the routes
      // with no real failure, until the 15-minute failure memory ends.
      final r3 = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 181000, realFailureAt: q);
      expect(r3.order.first, isNot(psiChain));
      expect(r3.decision.notes[psiChain.key], ['failedEarlier']);
      final r4 = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 15 * 60000 + 1, realFailureAt: q);
      expect(r4.order.first, psiChain);
    });
    test('deterministic: same inputs, same order and record', () {
      final ev = SimEvidence({
        psiChain.key: (p: 0.0, weight: 0.5),
        lantern.key: (p: 1.0, weight: 0.5),
      });
      final a = FailoverRanker.rank(base: base, failed: torChain, nowMs: 5, evidence: ev);
      final b = FailoverRanker.rank(base: base, failed: torChain, nowMs: 5, evidence: ev);
      expect(a.decision.toJson(), b.decision.toJson());
    });
    test('decision record carries route keys and reason codes only', () {
      final r = FailoverRanker.rank(
          base: base, failed: torChain, nowMs: 0,
          evidence: SimEvidence({warp.key: (p: 0.0, weight: 0.5)}));
      final json = r.decision.withChosen(lantern.key).toJson().toString();
      expect(json, isNot(contains('net-A'))); // no network id
      expect(RegExp(r'\d+\.\d+\.\d+\.\d+').hasMatch(json), isFalse);
      expect(json, contains('r1:'));
    });
  });

  group('supervisor', () {
    SessionSupervisor up(FailoverEvidenceSource? ev, {bool intel = true}) {
      final s = SessionSupervisor(
          failoverRoutes: base, intel: intel, evidence: () => ev);
      s.on(SupervisorEvent(K.connected, 0, route: torChain));
      return s;
    }

    List<SupervisorAction> exhaust(SessionSupervisor s, int t) {
      var a = s.on(SupervisorEvent(K.tunDown, t));
      while (a.any((x) => x.kind == A.retrySame) &&
          s.decisions.isEmpty) {
        a = s.on(SupervisorEvent(K.recoveryFailed, t += 1000));
      }
      return a;
    }

    test('network-wide: bounded same-route retries, then the normal rule',
        () {
      final s = up(SimEvidence(const {}, networkWide: true));
      var t = 100000;
      var a = s.on(SupervisorEvent(K.tunDown, t));
      var holds = 0;
      for (var i = 0; i < 12; i++) {
        if (a.any((x) => x.kind == A.failover)) break;
        if (s.lastDecision?.attribution == FailureAttribution.network &&
            a.any((x) => x.kind == A.retrySame && x.delay.inSeconds == 10)) {
          holds++;
        }
        a = s.on(SupervisorEvent(K.recoveryFailed, t += 1000));
      }
      expect(holds, 3);
      expect(a.any((x) => x.kind == A.failover), isTrue,
          reason: 'never stuck: after the holds the normal failover runs');
    });

    test('evidence is never read after a network change', () {
      var reads = 0;
      final s = SessionSupervisor(
          failoverRoutes: base,
          intel: true,
          evidence: () {
            reads++;
            return SimEvidence({warp.key: (p: 0.0, weight: 0.5)});
          });
      s.on(SupervisorEvent(K.connected, 0, route: torChain));
      s.on(const SupervisorEvent(K.networkSwitched, 1000));
      s.on(SupervisorEvent(K.recoveryOk, 2000, route: torChain));
      exhaust(s, 100000);
      expect(reads, 0);
      expect(s.lastDecision!.evidenceUsed, isFalse);
    });

    test('a throwing evidence source never breaks recovery', () {
      final s = SessionSupervisor(
          failoverRoutes: base, intel: true, evidence: () => throw StateError('x'));
      s.on(SupervisorEvent(K.connected, 0, route: torChain));
      final a = exhaust(s, 100000);
      expect(a.any((x) => x.kind == A.failover), isTrue);
    });

    test('correlation is time-bounded: failures hours apart are not shared',
        () {
      final s = SessionSupervisor(failoverRoutes: base, intel: true);
      s.on(SupervisorEvent(K.connected, 0, route: torChain));
      // Tor over WARP dies at t=0 … recovered on Psiphon over WARP.
      s.on(const SupervisorEvent(K.tunDown, 1000));
      s.on(SupervisorEvent(K.recoveryOk, 2000, route: psiChain));
      // Hours later Psiphon over WARP dies: NOT a WARP outage by itself.
      const later = 4 * 3600 * 1000;
      var a = s.on(const SupervisorEvent(K.tunDown, later));
      var t = later;
      while (!a.any((x) => x.kind == A.failover)) {
        a = s.on(SupervisorEvent(K.recoveryFailed, t += 1000));
      }
      expect(s.lastDecision!.attribution, FailureAttribution.unknown);
      expect(a.firstWhere((x) => x.kind == A.failover).route, torChain);
    });

    test('intel off: v2 behaviour, evidence ignored', () {
      final s = up(SimEvidence({warp.key: (p: 0.0, weight: 0.5)}), intel: false);
      final a = exhaust(s, 100000);
      expect(a.firstWhere((x) => x.kind == A.failover).route, psiChain);
    });

    test('intel on + WARP leg failing: skips the dependents', () {
      final s = up(SimEvidence({warp.key: (p: 0.0, weight: 0.5)}));
      final a = exhaust(s, 100000);
      expect(a.firstWhere((x) => x.kind == A.failover).route, lantern);
      expect(s.decisions.length, lessThanOrEqualTo(SessionSupervisor.maxDecisions));
    });
  });

  group('v3 network-wide verdict (shadow_auto_feed)', () {
    const net = 'n';
    const min = 60000;
    const now = 100 * min;
    ShadowSample smp(int at, {required bool ok, FailureClass f = FailureClass.none,
            int? round, MeasurementKind k = MeasurementKind.experience}) =>
        ShadowSample(
          routeKey: 'r',
          destinationId: 'd',
          kind: k,
          atMs: at,
          ok: ok,
          failure: f,
          validity: const Validity.valid(),
          networkKey: net,
          round: round,
        );
    test('a later successful round clears it at once', () {
      final l = [
        smp(now - 5 * min, ok: false, f: FailureClass.networkOffline, round: 1),
        smp(now - 2 * min, ok: true, round: 2),
      ];
      expect(ShadowAutoPolicy.networkWideNow(l, nowMs: now, networkKey: net),
          isFalse);
    });
    test('newest round offline with no success → wide', () {
      final l = [
        smp(now - 5 * min, ok: true, round: 1),
        smp(now - 1 * min, ok: false, f: FailureClass.networkOffline, round: 2),
        smp(now - 1 * min, ok: false, f: FailureClass.networkOffline, round: 2),
      ];
      expect(ShadowAutoPolicy.networkWideNow(l, nowMs: now, networkKey: net),
          isTrue);
    });
    test('a WARP edge that answered in the same round is counter-evidence',
        () {
      final l = [
        smp(now - min, ok: false, f: FailureClass.networkOffline, round: 3),
        smp(now - min, ok: true, round: 3, k: MeasurementKind.wireReachability),
      ];
      expect(ShadowAutoPolicy.networkWideNow(l, nowMs: now, networkKey: net),
          isFalse);
    });
    test('another network never counts', () {
      final l = [
        smp(now - min, ok: false, f: FailureClass.networkOffline, round: 3),
      ];
      expect(ShadowAutoPolicy.networkWideNow(l, nowMs: now, networkKey: 'other'),
          isFalse);
    });
  });
}
