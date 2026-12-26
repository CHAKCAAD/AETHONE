// AHRE M3 — Connection Orchestrator: gate → order → bounded walk.
// A fake runner + fake clock; no platform channel, no real tunnel.
import 'dart:math';

import 'package:aethone/connection/ahre/ahre_coordinator.dart';
import 'package:aethone/connection/ahre/connection_orchestrator.dart';
import 'package:aethone/connection/ahre/diagnostics_journal.dart';
import 'package:aethone/connection/ahre/network_intelligence.dart';
import 'package:aethone/connection/ahre/route_catalog.dart';
import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/route_policy.dart';
import 'package:aethone/connection/ahre/route_scorer.dart';
import 'package:aethone/connection/ahre/route_store.dart';
import 'package:aethone/connection/iape/iape_store.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

RouteCandidate route(ProtocolId t, {bool h2 = false}) =>
    RouteTiles.routeOf(t, h2: h2)!;

class Harness {
  Harness({NetworkContext? net, PowerState power = const PowerState()}) {
    store = RouteStore(MemoryIapeKv());
    scorer = RouteScorer(store);
    profile = NetworkIntelligence(store).profile(
      net ?? const NetworkContext(transport: 'wifi', id: 'ab12cd34'),
      power,
    );
    orch = ConnectionOrchestrator(
      catalog: catalog,
      scorer: scorer,
      journal: journal,
      clock: () => now,
    );
  }

  final catalog = RouteCatalog.forPlatform(PlatformCaps.android);
  final journal = DiagnosticsJournal();
  late final RouteStore store;
  late final RouteScorer scorer;
  late final NetworkProfile profile;
  late final ConnectionOrchestrator orch;
  int now = 1800000000000;
  final tried = <RouteCandidate>[];
  final windows = <Duration>[];
  final starts = <int>[];

  Future<WalkResult> walk(
    RouteIntent intent,
    AttemptOutcome Function(RouteCandidate r, int n) behave, {
    int costMs = 3000,
    bool Function()? cancelled,
    NetworkGate? awaitNetwork,
  }) {
    return orch.walk(
      intent: intent,
      profile: profile,
      awaitNetwork: awaitNetwork,
      cancelled: cancelled ?? () => false,
      run: (r, w) async {
        tried.add(r);
        windows.add(w);
        starts.add(now);
        now += costMs;
        return behave(r, tried.length);
      },
    );
  }
}

const ok = AttemptOutcome(ok: true, dataPathProven: true);
const bootFail = AttemptOutcome(ok: false, failCode: 'torBootstrapFailed');

void main() {
  test('Fixed scope: only the anchor, ever', () async {
    final h = Harness();
    final a = route(ProtocolId.torOnly);
    final res = await h.walk(RouteIntent(anchor: a), (_, _) => bootFail);
    expect(h.tried.toSet(), {a});
    expect(res.end, WalkEnd.exhausted);
    expect(res.connected, isNull);
  });

  test('Shape scope: walks the family, connects, records success', () async {
    final h = Harness();
    final a = route(ProtocolId.torOnly);
    final res = await h.walk(
      RouteIntent(anchor: a, scope: AutoScope.shape),
      (r, n) => n == 2 ? ok : bootFail,
    );
    expect(res.end, WalkEnd.connected);
    expect(res.connected!.family, RouteFamily.tor);
    expect(h.tried.first, a, reason: 'anchor first with no evidence');
    expect(h.tried.every((r) => r.family == RouteFamily.tor), isTrue);
    expect(
      h.journal.entries.any((e) => e.kind == JournalKind.connected),
      isTrue,
    );
  });

  test('ok without a proven data path is NOT a connection', () async {
    final h = Harness();
    final a = route(ProtocolId.psiphonOnly);
    final res = await h.walk(
      RouteIntent(anchor: a),
      (_, _) => const AttemptOutcome(ok: true),
    );
    expect(res.end, WalkEnd.exhausted);
    expect(res.connected, isNull);
    expect(res.attempts.single.failedAt, RouteStage.dataPath);
  });

  test('at most maxAttempts distinct routes', () async {
    final h = Harness();
    final res = await h.walk(
      RouteIntent(anchor: route(ProtocolId.masque), scope: AutoScope.extended),
      (_, _) => bootFail,
    );
    expect(h.tried.toSet().length, lessThanOrEqualTo(RoutePolicy.maxAttempts));
    expect(res.end, WalkEnd.exhausted);
  });

  test('hard deadline: no attempt starts without a useful window', () async {
    final h = Harness();
    final res = await h.walk(
      RouteIntent(anchor: route(ProtocolId.torOnly), scope: AutoScope.shape),
      (_, _) => bootFail,
      costMs: 30000,
    );
    // 60 s cold deadline: attempt 1 at 0 s, 2 at 30 s; 60 s left < 8 s → stop.
    expect(h.tried.length, 2);
    expect(res.end, WalkEnd.deadline);
    for (var i = 0; i < h.windows.length; i++) {
      expect(h.windows[i] <= ConnectionOrchestrator.maxWindow, isTrue);
    }
    expect(h.windows[1], const Duration(seconds: 30));
  });

  test('permission / revoke end the walk and teach nothing', () async {
    for (final code in FailureStages.terminal) {
      final h = Harness();
      final a = route(ProtocolId.torOnly);
      final res = await h.walk(
        RouteIntent(anchor: a, scope: AutoScope.shape),
        (_, _) => AttemptOutcome(ok: false, failCode: code),
      );
      expect(res.end, WalkEnd.terminal, reason: code);
      expect(h.tried.length, 1);
      expect(h.store.contexts, isEmpty, reason: '$code must not be learned');
    }
  });

  test('network change: same route retried, not learned (bounded)', () async {
    final h = Harness();
    final a = route(ProtocolId.lantern);
    final res = await h.walk(
      RouteIntent(anchor: a),
      (_, n) => n <= 2
          ? const AttemptOutcome(
              ok: false,
              failCode: 'endToEndProbeFailed',
              networkChanged: true,
            )
          : ok,
    );
    expect(h.tried, [a, a, a]);
    expect(res.end, WalkEnd.connected);
    final st = h.store.peek(h.profile.scoreContext.network, a.key)!;
    expect(st.stages[RouteStage.dataPath]!.failed, 0);
  });

  group('deadline contract (architecture §8): one absolute instant', () {
    final a = route(ProtocolId.torOnly);
    final intent = RouteIntent(anchor: a, scope: AutoScope.shape);

    test('no usable network → networkUnavailable, nothing dialled or '
        'learned; the wait got exactly the time left', () async {
      final h = Harness();
      final budgets = <Duration>[];
      final res = await h.walk(
        intent,
        (_, _) => ok,
        awaitNetwork: (left) async {
          budgets.add(left);
          h.now += left.inMilliseconds; // waited it all
          return NetGate.unavailable;
        },
      );
      expect(res.end, WalkEnd.networkUnavailable);
      expect(h.tried, isEmpty);
      expect(h.store.contexts, isEmpty);
      expect(budgets.single, h.profile.walkDeadline);
    });

    test('a network wait CONSUMES the deadline: window shrinks, and a wait '
        'that leaves < minWindow ends as deadline, not unavailable', () async {
      final h = Harness();
      final d = h.profile.walkDeadline.inMilliseconds;
      var call = 0;
      final res = await h.walk(
        intent,
        (_, _) =>
            const AttemptOutcome(ok: false, failCode: 'torBootstrapFailed'),
        costMs: 1000,
        awaitNetwork: (left) async {
          call++;
          if (call == 1) {
            // network came back after most of the deadline
            h.now += d - 20000;
          }
          if (call == 2) {
            h.now += 15000; // a second outage eats the rest
          }
          return NetGate.usable;
        },
      );
      expect(
        h.windows.first,
        const Duration(seconds: 20),
        reason: 'route window = what is left after the wait',
      );
      expect(res.end, WalkEnd.deadline);
      expect(h.tried.length, 1);
    });

    test('precedence: user cancel during the network wait is cancel, never '
        'networkUnavailable or deadline', () async {
      final h = Harness();
      var cancelled = false;
      final res = await h.walk(
        intent,
        (_, _) => ok,
        cancelled: () => cancelled,
        awaitNetwork: (left) async {
          h.now += left.inMilliseconds;
          cancelled = true;
          return NetGate.cancelled;
        },
      );
      expect(res.end, WalkEnd.cancelled);
      expect(h.tried, isEmpty);
    });

    test('the deadline never moves: total wall time ≤ walkDeadline whatever '
        'the waits and attempts do', () async {
      for (final seed in [1, 2, 3, 4, 5, 6, 7, 8]) {
        final h = Harness();
        final t0 = h.now;
        final rnd = seed * 7919;
        await h.walk(
          intent,
          (_, n) => const AttemptOutcome(ok: false, failCode: 'unknown'),
          costMs: 5000 + (rnd % 9000),
          awaitNetwork: (left) async {
            h.now += ((rnd % 13) * 1000).clamp(0, left.inMilliseconds);
            return NetGate.usable;
          },
        );
        // the last attempt may run its own window to the end, never past it
        expect(
          h.starts.every((s) => s - t0 < h.profile.walkDeadline.inMilliseconds),
          isTrue,
          reason: 'seed $seed',
        );
      }
    });
  });

  test('profile: the app\'s manual worst case is the deadline (no new '
      'number)', () {
    final p = NetworkIntelligence(RouteStore(MemoryIapeKv())).profile(
      const NetworkContext(transport: 'cellular', id: 'x'),
      const PowerState(),
      manualDeadline: const Duration(seconds: 480),
    );
    expect(p.walkDeadline, const Duration(seconds: 480));
  });

  test('cancel: silent, nothing learned', () async {
    final h = Harness();
    var c = false;
    final res = await h.walk(
      RouteIntent(anchor: route(ProtocolId.torOnly), scope: AutoScope.shape),
      (_, _) {
        c = true;
        return bootFail;
      },
      cancelled: () => c,
    );
    expect(res.end, WalkEnd.cancelled);
    expect(h.store.contexts, isEmpty);
  });

  test(
    'failure is attributed to its stage; unknown codes are not learned',
    () async {
      final h = Harness();
      final a = route(ProtocolId.psiphonOnly);
      await h.walk(
        RouteIntent(anchor: a),
        (_, _) => const AttemptOutcome(ok: false, failCode: 'notBound'),
      );
      final st = h.store.peek(h.profile.scoreContext.network, a.key)!;
      expect(st.stages[RouteStage.socks]!.failed, 1);
      final h2 = Harness();
      await h2.walk(
        RouteIntent(anchor: a),
        (_, _) =>
            const AttemptOutcome(ok: false, failCode: 'killSwitchBlocking'),
      );
      expect(h2.store.contexts, isEmpty);
    },
  );

  test(
    'anchor not on this platform: policyBlocked, nothing attempted',
    () async {
      final h = Harness();
      final linux = RouteCatalog.forPlatform(const PlatformCaps(os: 'linux'));
      final orch = ConnectionOrchestrator(
        catalog: linux,
        scorer: h.scorer,
        journal: h.journal,
        clock: () => h.now,
      );
      final res = await orch.walk(
        intent: RouteIntent(anchor: route(ProtocolId.lantern)),
        profile: h.profile,
        run: (r, w) async => fail('must not run'),
        cancelled: () => false,
      );
      expect(res.end, WalkEnd.policyBlocked);
    },
  );

  test(
    'property: random walks never leave the gate, deadline or cap',
    () async {
      final rng = Random(11);
      final android = RouteCatalog.forPlatform(PlatformCaps.android);
      for (var k = 0; k < 400; k++) {
        final h = Harness(
          net: rng.nextBool()
              ? const NetworkContext(transport: 'cellular')
              : const NetworkContext(transport: 'wifi', id: 'ab12cd34'),
          power: PowerState(batterySaver: rng.nextBool()),
        );
        final anchor = android.routes[rng.nextInt(android.routes.length)];
        final intent = RouteIntent(
          anchor: anchor,
          scope: AutoScope.values[rng.nextInt(4)],
          batterySaver: rng.nextBool(),
          allowTransportSwitch: rng.nextBool(),
          masqueTransport: rng.nextBool() ? WarpTransport.h2 : WarpTransport.h3,
        );
        final allowed = RoutePolicy.evaluate(android, intent).allowed.toSet();
        final start = h.now;
        final codes = [
          'torBootstrapFailed',
          'notBound',
          'endToEndProbeFailed',
          'tunnelStartFailed',
          'coreExited',
          'weird',
        ];
        final res = await h.walk(
          intent,
          (_, _) => rng.nextInt(6) == 0
              ? ok
              : AttemptOutcome(
                  ok: rng.nextInt(10) == 0,
                  failCode: codes[rng.nextInt(codes.length)],
                  networkChanged: rng.nextInt(8) == 0,
                ),
          costMs: 1000 + rng.nextInt(25000),
        );
        expect(allowed.containsAll(h.tried), isTrue);
        expect(
          h.tried.toSet().length,
          lessThanOrEqualTo(RoutePolicy.maxAttempts),
        );
        // Every attempt STARTED within the deadline with ≥ minWindow left.
        for (var i = 0; i < h.windows.length; i++) {
          final w = h.windows[i];
          expect(w >= ConnectionOrchestrator.minWindow, isTrue);
          expect(
            h.starts[i] - start + w.inMilliseconds <=
                h.profile.walkDeadline.inMilliseconds,
            isTrue,
          );
        }
        if (res.end == WalkEnd.connected) {
          expect(allowed.contains(res.connected), isTrue);
        }
      }
    },
  );

  group('AhreCoordinator gating (no-regression)', () {
    tearDown(() => AhreFlags.orchestrator = false);

    test('every flag defaults OFF', () {
      expect(AhreFlags.snapshot().values.every((v) => !v), isTrue);
    });

    test('flag off: no tile/scope ever routes through AHRE', () {
      for (final t in ProtocolId.values) {
        for (final sc in AutoScope.values) {
          expect(AhreCoordinator.handles(t, sc), isFalse, reason: '$t $sc');
        }
      }
    });

    test('flag on: the AUTO tile and Fixed scope (manual base) bypass AHRE; '
        'gool/mim are routes now', () {
      AhreFlags.orchestrator = true;
      for (final t in ProtocolId.values) {
        final isRoute = AhreCoordinator.anchorOf(t, h2: false) != null;
        expect(AhreCoordinator.handles(t, AutoScope.fixed), isFalse);
        expect(AhreCoordinator.handles(t, AutoScope.shape), isRoute);
      }
      expect(
        AhreCoordinator.handles(ProtocolId.auto, AutoScope.extended),
        isFalse,
      );
    });

    test('coordinator walk persists learning to store v2 only', () async {
      final kv = MemoryIapeKv();
      var now = 1800000000000;
      final c = AhreCoordinator(
        catalog: RouteCatalog.forPlatform(PlatformCaps.android),
        kv: kv,
        clock: () => now,
      );
      final a = route(ProtocolId.torOnly);
      final res = await c.walk(
        intent: c.intent(anchor: a, scope: AutoScope.shape, h2: false),
        context: const NetworkContext(transport: 'wifi', id: 'ab12cd34'),
        power: const PowerState(),
        cancelled: () => false,
        run: (r, w) async {
          now += 2000;
          return const AttemptOutcome(ok: true, dataPathProven: true);
        },
      );
      expect(res.end, WalkEnd.connected);
      final doc = await kv.read();
      expect(doc, isNotNull);
      expect(doc!.contains('r1:tor:alone:none'), isTrue);
    });
  });
}
