// docs/shadow-mode.md §16 — hardening round (2026-12): regression tests for
// the bugs found in the v3 audit (each written red first) plus property /
// fuzz invariants of the FailoverRanker and the SessionSupervisor. Pure.
import 'dart:math';

import 'package:aethone/connection/ahre/failover_intel.dart';
import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/session_supervisor.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/failover_sim.dart' show SimEvidence, simRoute;

typedef K = SupervisorEventKind;
typedef A = SupervisorActionKind;

const s = 1000;
const min = 60 * s;

void main() {
  final torChain = simRoute(ProtocolId.torChain);
  final psiChain = simRoute(ProtocolId.psiphonChain);
  final warp = simRoute(ProtocolId.masque);
  final lantern = simRoute(ProtocolId.lantern);
  final psiOnly = simRoute(ProtocolId.psiphonOnly);
  final torRev = simRoute(ProtocolId.torReverse);
  final all = [torChain, psiChain, warp, lantern, psiOnly, torRev];

  List<SupervisorAction> ev(SessionSupervisor sup, K k, int at,
          {RouteCandidate? route, bool inconclusive = false}) =>
      sup.on(SupervisorEvent(k, at, route: route, inconclusive: inconclusive));

  RouteCandidate? dialed(List<SupervisorAction> acts) {
    for (final a in acts) {
      if (a.kind == A.failover) return a.route;
    }
    return null;
  }

  bool gaveUp(List<SupervisorAction> acts) =>
      acts.any((a) => a.kind == A.giveUp);

  /// Drives the supervisor through «tunDown, both same-route retries fail»
  /// starting at [t]; returns the actions after the last failure and the
  /// time it happened.
  ({List<SupervisorAction> acts, int at}) exhaustRetries(
      SessionSupervisor sup, int t,
      {bool inconclusive = false}) {
    var acts = ev(sup, K.tunDown, t);
    var now = t;
    for (var i = 0; i < 2; i++) {
      expect(acts.any((a) => a.kind == A.retrySame), isTrue);
      now += 3 * s;
      acts = ev(sup, K.recoveryFailed, now, inconclusive: inconclusive);
    }
    return (acts: acts, at: now);
  }

  group('B2 minimum dwell no longer turns into a give-up', () {
    test('a fresh failover target that dies inside the dwell is waited out, '
        'then the next admitted route is dialled', () {
      final sup = SessionSupervisor(
          intel: true, failoverRoutes: [lantern, psiOnly, torRev]);
      ev(sup, K.connected, 0, route: lantern);
      var r = exhaustRetries(sup, 100 * s);
      expect(dialed(r.acts), psiOnly);
      ev(sup, K.recoveryOk, r.at + 3 * s, route: psiOnly);
      final upAt = r.at + 3 * s;
      r = exhaustRetries(sup, upAt + 10 * s);
      // Before the fix: giveUp although one switch of the budget was left.
      expect(gaveUp(r.acts), isFalse);
      final wait = r.acts.firstWhere((a) => a.kind == A.retrySame);
      expect(wait.delay.inMilliseconds, upAt + 60 * s - r.at);
      final next = ev(sup, K.recoveryFailed, upAt + 60 * s + 5 * s);
      expect(dialed(next), torRev);
    });
    test('the dwell wait happens once per connection (bounded)', () {
      final sup = SessionSupervisor(
          intel: true, failoverRoutes: [lantern, psiOnly]);
      ev(sup, K.connected, 0, route: lantern);
      var r = exhaustRetries(sup, 100 * s);
      expect(dialed(r.acts), psiOnly);
      ev(sup, K.recoveryOk, r.at + 3 * s, route: psiOnly);
      r = exhaustRetries(sup, r.at + 10 * s);
      expect(r.acts.any((a) => a.kind == A.retrySame), isTrue);
      // lantern is in its return cooldown: nothing admissible → give up,
      // never a second dwell wait.
      final end = ev(sup, K.recoveryFailed, r.at + 61 * s);
      expect(gaveUp(end), isTrue);
    });
    test('kill switch: hardening off keeps the v3 rule exactly (give up)',
        () {
      final sup = SessionSupervisor(
          intel: true,
          hardening: false,
          failoverRoutes: [lantern, psiOnly, torRev]);
      ev(sup, K.connected, 0, route: lantern);
      var r = exhaustRetries(sup, 100 * s);
      ev(sup, K.recoveryOk, r.at + 3 * s, route: psiOnly);
      r = exhaustRetries(sup, r.at + 10 * s);
      expect(gaveUp(r.acts), isTrue);
    });
    test('intel off keeps the v2 rule exactly (give up)', () {
      final sup = SessionSupervisor(failoverRoutes: [lantern, psiOnly, torRev]);
      ev(sup, K.connected, 0, route: lantern);
      var r = exhaustRetries(sup, 100 * s);
      ev(sup, K.recoveryOk, r.at + 3 * s, route: psiOnly);
      r = exhaustRetries(sup, r.at + 10 * s);
      expect(gaveUp(r.acts), isTrue);
    });
  });

  group('B3 wall-clock jumps', () {
    test('a backward jump keeps the ages (rebase) and does not freeze the '
        'switch budget for the size of the jump', () {
      final sup = SessionSupervisor(
          intel: true, failoverRoutes: [lantern, psiOnly, torRev, torChain]);
      const t0 = 10 * 60 * min;
      ev(sup, K.connected, t0, route: lantern);
      var r = exhaustRetries(sup, t0 + 100 * s);
      ev(sup, K.recoveryOk, r.at + 3 * s, route: dialed(r.acts));
      r = exhaustRetries(sup, r.at + 2 * min);
      final up = r.at + 3 * s;
      ev(sup, K.recoveryOk, up, route: dialed(r.acts));
      expect(sup.switchesInWindow, 2);
      // The wall clock is set back by one hour right after; health ticks
      // keep arriving (stamped on the new clock).
      final back = up - 60 * min;
      ev(sup, K.healthOk, back + 5 * s);
      // 11 minutes later (new clock) the route fails: both switches are
      // > 10 min old in real time — budget available again. v3 kept them
      // «in the future» for an hour and gave up.
      r = exhaustRetries(sup, back + 11 * min);
      expect(dialed(r.acts), isNotNull);
    });
    test('…and right after the jump the budget is still spent (no '
        'loosening)', () {
      final sup = SessionSupervisor(
          intel: true, failoverRoutes: [lantern, psiOnly, torRev, torChain]);
      const t0 = 10 * 60 * min;
      ev(sup, K.connected, t0, route: lantern);
      var r = exhaustRetries(sup, t0 + 100 * s);
      ev(sup, K.recoveryOk, r.at + 3 * s, route: dialed(r.acts));
      r = exhaustRetries(sup, r.at + 2 * min);
      final up = r.at + 3 * s;
      ev(sup, K.recoveryOk, up, route: dialed(r.acts));
      final back = up - 60 * min;
      ev(sup, K.healthOk, back + 5 * s);
      r = exhaustRetries(sup, back + 2 * min);
      expect(dialed(r.acts), isNull);
    });
    test('MonotoneClock: never back; sleep counts; jumps forward follow', () {
      var wall = 1000000, mono = 0;
      final c = MonotoneClock(wall: () => wall, mono: () => mono);
      expect(c.now(), 1000000);
      wall += 5000; mono += 5000;
      expect(c.now(), 1005000);
      wall -= 3600 * 1000; mono += 2000; // set back 1 h
      expect(c.now(), 1007000);
      wall += 60 * 1000; mono += 0; // device slept 60 s
      expect(c.now(), 1067000);
      wall += 1000; mono += 1000;
      expect(c.now(), 1068000);
    });
    test('a small skew (≤ 2 s) between clocks still counts', () {
      final sup = SessionSupervisor(
          intel: true, failoverRoutes: [lantern, psiOnly, torRev, torChain]);
      ev(sup, K.connected, 0, route: lantern);
      var r = exhaustRetries(sup, 100 * s);
      ev(sup, K.recoveryOk, r.at + 3 * s, route: dialed(r.acts));
      r = exhaustRetries(sup, r.at + 2 * min);
      final second = r.at;
      ev(sup, K.recoveryOk, r.at + 3 * s, route: dialed(r.acts));
      // The decision is dated 1 s BEFORE the second switch (clock skew).
      r = exhaustRetries(sup, second - 7 * s);
      expect(dialed(r.acts), isNull);
    });
    test('ranker: a failure dated in the future is not a quarantine', () {
      final res = FailoverRanker.rank(
        base: [torChain, lantern, psiOnly],
        failed: torChain,
        nowMs: 1000 * s,
        realFailureAt: {lantern.key: 1000 * s + 30 * min},
      );
      expect(res.order.first, lantern);
      expect(res.decision.notes[lantern.key], isNull);
    });
  });

  group('B1 network change seen by the adapter', () {
    test('observeNetwork(other) stops evidence reads and forgets the old '
        'network\'s failures', () {
      var reads = 0;
      final sup = SessionSupervisor(
        intel: true,
        failoverRoutes: [torChain, psiChain, warp, lantern],
        evidence: () {
          reads++;
          return SimEvidence({warp.key: (p: 0.0, weight: 0.5)});
        },
      );
      sup.observeNetwork('n:a');
      ev(sup, K.connected, 0, route: torChain);
      sup.observeNetwork('n:a');
      var r = exhaustRetries(sup, 100 * s);
      expect(reads, greaterThan(0));
      expect(sup.lastDecision!.attribution,
          FailureAttribution.sharedDependency);
      reads = 0;
      ev(sup, K.recoveryOk, r.at + 3 * s, route: dialed(r.acts));
      sup.observeNetwork('n:b');
      r = exhaustRetries(sup, r.at + 5 * min);
      expect(reads, 0);
      expect(sup.lastDecision!.evidenceUsed, isFalse);
    });
    test('an unreadable network (null) suppresses evidence for that decision '
        'only; facts are kept', () {
      var reads = 0;
      final sup = SessionSupervisor(
        intel: true,
        failoverRoutes: [lantern, psiOnly, torRev],
        evidence: () {
          reads++;
          return null;
        },
      );
      sup.observeNetwork('n:a');
      ev(sup, K.connected, 0, route: lantern);
      sup.observeNetwork(null);
      exhaustRetries(sup, 100 * s);
      expect(reads, 0);
      sup.observeNetwork('n:a');
      expect(sup.evidenceAllowed, isTrue);
    });
  });

  group('B9 failures caused by the network are not route evidence', () {
    ({List<SupervisorAction> acts, int at}) failDial(
        SessionSupervisor sup, int t, int n, bool inconclusive) {
      var acts = const <SupervisorAction>[];
      for (var i = 0; i < n; i++) {
        t += 15 * s;
        acts = ev(sup, K.recoveryFailed, t, inconclusive: inconclusive);
      }
      return (acts: acts, at: t);
    }

    for (final inconclusive in [true, false]) {
      test(inconclusive
          ? 'inconclusive dial failures neither quarantine nor correlate'
          : 'conclusive failures still quarantine and correlate (control)', () {
        final sup = SessionSupervisor(
            intel: true, failoverRoutes: [torChain, psiChain, warp, lantern]);
        ev(sup, K.connected, 0, route: torChain);
        final r = exhaustRetries(sup, 100 * s, inconclusive: inconclusive);
        expect(dialed(r.acts), psiChain);
        // psiChain fails too: its dial and both retries.
        final r2 = failDial(sup, r.at, 3, inconclusive);
        final d = sup.lastDecision!;
        expect(d.failedKey, psiChain.key);
        if (inconclusive) {
          expect(d.attribution, FailureAttribution.unknown);
          expect(d.notes[torChain.key], isNull);
        } else {
          expect(d.attribution, FailureAttribution.sharedDependency);
          expect(d.notes[torChain.key], contains('quarantined'));
        }
        expect(r2.acts, isNotEmpty);
      });
    }
  });

  group('B7 pinned route and Shadow-derived attribution', () {
    test('a pinned route is not demoted by a shared-dependency verdict that '
        'came from Shadow alone', () {
      final res = FailoverRanker.rank(
        base: [torChain, psiChain, lantern],
        failed: torChain,
        nowMs: 0,
        pinnedKey: psiChain.key,
        evidence: SimEvidence({warp.key: (p: 0.0, weight: 0.5)}),
      );
      expect(res.decision.attribution, FailureAttribution.sharedDependency);
      expect(res.order.first, psiChain);
      expect(res.decision.notes[psiChain.key], ['pinned']);
    });
    test('…but real correlated failures still demote it (real > Shadow)', () {
      final res = FailoverRanker.rank(
        base: [torChain, psiChain, warp, lantern],
        failed: torChain,
        nowMs: 0,
        pinnedKey: psiChain.key,
        failedInSession: [warp, torChain],
      );
      expect(res.order.indexOf(psiChain), greaterThan(res.order.indexOf(lantern)));
    });
  });

  group('«why this fallback» (UI reason)', () {
    test('precedence and privacy', () {
      final base = [torChain, psiChain, warp, lantern];
      Map<String, Object?> rec(RankResult r, RouteCandidate? chosen) =>
          r.decision.withChosen(chosen?.key).toJson();
      // Shared WARP leg (Shadow) → sharedPart.
      var r = FailoverRanker.rank(base: base, failed: torChain, nowMs: 0,
          evidence: SimEvidence({warp.key: (p: 0.0, weight: 0.5)}));
      expect(FailoverWhy.of(rec(r, lantern)), FailoverWhy.sharedPart);
      // Shadow saw the chosen route working AND that moved it up.
      r = FailoverRanker.rank(base: [torChain, lantern, psiChain],
          failed: torChain, nowMs: 0,
          evidence: SimEvidence({psiChain.key: (p: 0.95, weight: 0.5)}));
      expect(r.order.first, psiChain);
      expect(FailoverWhy.of(rec(r, psiChain)), FailoverWhy.shadowSawWorking);
      // Shadow agreed with the usual order: honest «usual order».
      r = FailoverRanker.rank(base: base, failed: torChain, nowMs: 0,
          evidence: SimEvidence({psiChain.key: (p: 0.95, weight: 0.5)}));
      expect(FailoverWhy.of(rec(r, psiChain)), FailoverWhy.usualOrder);
      // Real recent failure avoided.
      r = FailoverRanker.rank(base: base, failed: torChain, nowMs: 60 * s,
          realFailureAt: {psiChain.key: 0});
      expect(FailoverWhy.of(rec(r, warp)), FailoverWhy.avoidedRecentFailure);
      // Nothing special.
      r = FailoverRanker.rank(base: base, failed: torChain, nowMs: 0);
      expect(FailoverWhy.of(rec(r, psiChain)), FailoverWhy.usualOrder);
      expect(FailoverWhy.of(rec(r, null)), FailoverWhy.noAlternative);
      expect(FailoverWhy.of({'attribution': 'network', 'chosen': null}),
          FailoverWhy.networkDown);
      expect(FailoverWhy.of(null), isNull);
      expect(FailoverWhy.of(const {}), FailoverWhy.noAlternative);
    });
  });

  group('properties (fuzz)', () {
    test('ranker invariants over 4000 random inputs', () {
      final rng = Random(2026);
      const t = FailoverTuning();
      for (var k = 0; k < 4000; k++) {
        final base = List.of(all)..shuffle(rng);
        final failed = rng.nextBool() ? base[rng.nextInt(base.length)] : null;
        final obs = <String, ({double p, double weight})>{};
        for (final r in all) {
          if (rng.nextDouble() < 0.5) {
            obs[r.key] = (p: rng.nextDouble(), weight: rng.nextDouble() * 0.5);
          }
        }
        final evidence = rng.nextDouble() < 0.2
            ? null
            : SimEvidence(obs, networkWide: rng.nextDouble() < 0.1);
        final pinned = rng.nextBool() ? all[rng.nextInt(all.length)].key : null;
        const now = 100 * min;
        final rf = <String, int>{
          for (final r in all)
            if (rng.nextDouble() < 0.15) r.key: now - rng.nextInt(6 * min),
        };
        final fis = [
          for (var i = 0; i < rng.nextInt(4); i++) all[rng.nextInt(all.length)],
        ];
        RankResult run() => FailoverRanker.rank(
              base: base,
              failed: failed,
              nowMs: now,
              evidence: evidence,
              pinnedKey: pinned,
              realFailureAt: rf,
              failedInSession: fis,
            );
        final res = run();
        final cands = [for (final r in base) if (r != failed) r];
        // 1. A permutation of the admitted set minus the failed route.
        expect(res.order.toSet(), cands.toSet());
        expect(res.order.length, cands.length);
        // 2. Determinism.
        final again = run();
        expect(again.order, res.order);
        expect(again.decision.toJson(), res.decision.toJson());
        final notes = res.decision.notes;
        bool good(RouteCandidate r) =>
            notes[r.key]?.contains('shadowGood') ?? false;
        bool demoted(RouteCandidate r) => (notes[r.key] ?? const [])
            .any((n) => n == 'quarantined' || n == 'sharedDependency' ||
                n == 'shadowBad' || n == 'failedEarlier');
        // 3. Pinned is never demoted on Shadow evidence.
        if (pinned != null) {
          final n = notes[pinned] ?? const [];
          expect(n.contains('shadowBad'), isFalse);
          if (n.contains('sharedDependency')) {
            expect(fis.where((r) =>
                FailoverRanker.warpDependency(r) != null).isNotEmpty ||
                failed?.family == RouteFamily.warp, isTrue,
                reason: 'pinned demoted by Shadow-only attribution');
          }
        }
        // 4. Only proven routes move ahead of routes they followed, and by
        //    at most maxPromote places among the non-demoted.
        final head = [for (final r in res.order) if (!demoted(r)) r];
        final baseHead = [for (final r in cands) if (!demoted(r)) r];
        for (var i = 0; i < head.length; i++) {
          final from = baseHead.indexOf(head[i]);
          if (i < from) {
            expect(good(head[i]), isTrue, reason: 'unproven promoted');
            expect(from - i, lessThanOrEqualTo(t.maxPromote));
          }
        }
        // 5. Unknown stays unknown: no evidence and no real correlation.
        if (evidence == null &&
            failed != null &&
            failed.family != RouteFamily.warp &&
            fis.map((r) => r.key).toSet().length < 2) {
          expect(res.decision.attribution, FailureAttribution.unknown);
        }
        // 6. Under-weight observations never change anything.
        for (final e in obs.entries) {
          if (e.value.weight < t.minWeight) {
            final n = notes[e.key] ?? const [];
            expect(n.contains('shadowGood') || n.contains('shadowBad'),
                isFalse);
          }
        }
      }
    });

    test('supervisor invariants over random storms with evidence and '
        'network changes', () {
      final rng = Random(77);
      for (var k = 0; k < 400; k++) {
        var net = 'n:a';
        var readsAfterChange = 0;
        var changed = false;
        final sup = SessionSupervisor(
          intel: true,
          failoverRoutes: all,
          pinnedKey: rng.nextBool() ? all[rng.nextInt(all.length)].key : null,
          evidence: () {
            if (changed) readsAfterChange++;
            return SimEvidence({
              for (final r in all)
                if (rng.nextBool())
                  r.key: (p: rng.nextDouble(), weight: 0.2 + rng.nextDouble() * 0.3),
            }, networkWide: rng.nextDouble() < 0.2);
          },
        );
        sup.observeNetwork(net);
        var t = 0;
        final switches = <int>[];
        var dials = 0;
        for (var i = 0; i < 80; i++) {
          t += rng.nextInt(40 * s);
          if (rng.nextDouble() < 0.05) {
            net = net == 'n:a' ? 'n:b' : 'n:a';
            changed = true;
            sup.observeNetwork(net);
          }
          final kind = K.values[rng.nextInt(K.values.length)];
          final acts = ev(sup, kind, t,
              route: all[rng.nextInt(all.length)],
              inconclusive: rng.nextBool());
          for (final a in acts) {
            if (a.kind == A.failover) {
              switches.add(t);
              expect(all.contains(a.route), isTrue);
            }
            if (a.kind == A.retrySame || a.kind == A.failover) dials++;
          }
          switches.removeWhere((x) => t - x > 10 * min);
          expect(switches.length, lessThanOrEqualTo(2));
          expect(sup.decisions.length,
              lessThanOrEqualTo(SessionSupervisor.maxDecisions));
        }
        expect(readsAfterChange, 0, reason: 'cross-network evidence read');
        expect(dials, lessThanOrEqualTo(80 * 2));
      }
    });
  });
}

typedef RankResult = ({List<RouteCandidate> order, FailoverDecision decision});
