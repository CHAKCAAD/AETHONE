// AHRE — the requested candidate is ATTEMPTED before any other route,
// whatever another route's (or the family's) earlier success says. A prior
// orders the fallbacks; it never stands in for an attempt.
import 'package:aethone/connection/ahre/connection_orchestrator.dart';
import 'package:aethone/connection/ahre/diagnostics_journal.dart';
import 'package:aethone/connection/ahre/network_intelligence.dart';
import 'package:aethone/connection/ahre/preflight.dart';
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

const ok = AttemptOutcome(ok: true, dataPathProven: true);
const fail = AttemptOutcome(ok: false, failCode: 'handshakeFailed');

class _H {
  _H() {
    store = RouteStore(MemoryIapeKv());
    scorer = RouteScorer(store);
    profile = NetworkIntelligence(store).profile(
      const NetworkContext(transport: 'wifi', id: 'ab12cd34'),
      const PowerState(),
    );
    orch = ConnectionOrchestrator(
      catalog: RouteCatalog.forPlatform(PlatformCaps.android),
      scorer: scorer,
      journal: DiagnosticsJournal(),
      clock: () => now,
    );
  }
  late final RouteStore store;
  late final RouteScorer scorer;
  late final NetworkProfile profile;
  late final ConnectionOrchestrator orch;
  int now = 1800000000000;
  final tried = <RouteCandidate>[];

  Future<WalkResult> walk(
    RouteIntent intent,
    AttemptOutcome Function(RouteCandidate r) behave,
  ) {
    tried.clear();
    return orch.walk(
      intent: intent,
      profile: profile,
      cancelled: () => false,
      run: (r, w) async {
        tried.add(r);
        now += 3000;
        return behave(r);
      },
    );
  }

  /// [n] real, successful MASQUE sessions (Fixed scope, MASQUE picked).
  Future<void> masqueSucceeded(int n, {bool h2 = false}) async {
    for (var i = 0; i < n; i++) {
      final res = await walk(
        RouteIntent(anchor: route(ProtocolId.masque, h2: h2)),
        (_) => ok,
      );
      expect(res.end, WalkEnd.connected);
      now += 60000;
    }
  }
}

String trace(List<RouteCandidate> t) => t.map((r) => r.key).join(' → ');

void main() {
  final wg = route(ProtocolId.wireguard);
  final masqueH3 = route(ProtocolId.masque);

  group('WireGuard requested (Shape), MASQUE succeeded before', () {
    test('WireGuard works: it is the ONLY attempt (MASQUE never tried)',
        () async {
      final h = _H();
      await h.masqueSucceeded(8);
      final res = await h.walk(
        RouteIntent(anchor: wg, scope: AutoScope.shape),
        (r) => r == wg ? ok : fail,
      );
      // ignore: avoid_print
      print('trace (wg ok): ${trace(h.tried)}');
      expect(h.tried, [wg]);
      expect(res.end, WalkEnd.connected);
      expect(res.connected, wg);
    });

    test('WireGuard fails: WireGuard is attempted FIRST, then the policy '
        'fallback (MASQUE, on evidence)', () async {
      final h = _H();
      await h.masqueSucceeded(8);
      final res = await h.walk(
        RouteIntent(anchor: wg, scope: AutoScope.shape),
        (r) => r == wg ? fail : ok,
      );
      // ignore: avoid_print
      print('trace (wg fails): ${trace(h.tried)}');
      expect(h.tried.first, wg);
      expect(h.tried.length, greaterThanOrEqualTo(2));
      expect(res.end, WalkEnd.connected);
      expect(res.connected, isNot(wg));
    });

    test('a family-level success never marks WireGuard as having succeeded '
        'without a real WireGuard attempt', () async {
      final h = _H();
      await h.masqueSucceeded(8);
      final ctx = h.profile.scoreContext;
      final own = [
        for (final c in ctx.chain) h.store.peek(c, wg.key),
      ].whereType<RouteStats>();
      expect(own, isEmpty, reason: 'no WireGuard evidence exists');
      final s = h.scorer.score(ctx, wg, h.now);
      expect(s.evidence, 0, reason: 'its score is a prior, not an attempt');
    });
  });

  group('inverse and transport combinations', () {
    test('MASQUE requested after WireGuard successes: MASQUE first', () async {
      final h = _H();
      for (var i = 0; i < 8; i++) {
        await h.walk(RouteIntent(anchor: wg), (_) => ok);
        h.now += 60000;
      }
      await h.walk(
        RouteIntent(anchor: masqueH3, scope: AutoScope.shape),
        (r) => r == masqueH3 ? ok : fail,
      );
      expect(h.tried, [masqueH3]);
    });

    test('gool requested after MASQUE H3 successes: gool first; the H2 '
        'variants stay out without the transport permission', () async {
      final h = _H();
      await h.masqueSucceeded(8);
      final gool = route(ProtocolId.gool);
      await h.walk(
        RouteIntent(anchor: gool, scope: AutoScope.shape),
        (r) => r == gool ? fail : ok,
      );
      expect(h.tried.first, gool);
      expect(h.tried.every((r) => r.transport != WarpTransport.h2), isTrue,
          reason: trace(h.tried));
    });

    test('MASQUE H2 requested with the switch allowed after H3 successes: '
        'H2 first, H3 only as the fallback', () async {
      final h = _H();
      await h.masqueSucceeded(8);
      final h2 = route(ProtocolId.masque, h2: true);
      await h.walk(
        RouteIntent(
          anchor: h2,
          scope: AutoScope.shape,
          allowTransportSwitch: true,
          masqueTransport: WarpTransport.h2,
        ),
        (r) => r == h2 ? fail : ok,
      );
      expect(h.tried.first, h2);
      expect(h.tried[1], masqueH3);
    });

    test('a MIXED family prior (MASQUE ok, gool failing) never displaces '
        'an untried WireGuard', () async {
      final h = _H();
      final gool = route(ProtocolId.gool);
      for (var i = 0; i < 12; i++) {
        await h.walk(RouteIntent(anchor: masqueH3), (_) => ok);
        await h.walk(RouteIntent(anchor: gool), (_) => fail);
        h.now += 60000;
      }
      await h.walk(
        RouteIntent(anchor: wg, scope: AutoScope.shape),
        (r) => r == wg ? ok : fail,
      );
      // ignore: avoid_print
      print('trace (mixed prior): ${trace(h.tried)}');
      expect(h.tried, [wg]);
    });
  });

  group('scorer: an untried requested route keeps first place', () {
    test('even when MASQUE evidence + a UDP-blocked preflight would rank '
        'MASQUE far above it', () async {
      final h = _H();
      await h.masqueSucceeded(12);
      final allowed = [
        for (final p in [ProtocolId.masque, ProtocolId.wireguard])
          route(p),
        route(ProtocolId.masque, h2: true),
      ];
      final noAnchor = h.scorer.order(
        h.profile.scoreContext,
        allowed,
        h.now,
        weak: WireEvidence.udpBlocked,
      );
      // ignore: avoid_print
      print('evidence-only order: '
          '${noAnchor.map((s) => '${s.route.key}=${s.ratio.toStringAsExponential(2)}').join(', ')}');
      final ordered = h.scorer.order(
        h.profile.scoreContext,
        allowed,
        h.now,
        anchor: wg,
        weak: WireEvidence.udpBlocked,
      );
      // ignore: avoid_print
      print('anchored order: ${ordered.map((s) => s.route.key).join(' → ')}');
      expect(ordered.first.route, wg,
          reason: 'no WireGuard attempt exists: nothing may stand in for it');
    });
  });
}
