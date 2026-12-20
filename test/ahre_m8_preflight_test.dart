// AHRE M8 — Cold Preflight (architecture §7), behind AhreFlags.preflight.
// Fake prober + fake clock for the decision rules; the real socket prober
// only against loopback listeners (no Internet access in tests).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:aethone/connection/ahre/ahre_coordinator.dart';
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

class FakeProber implements PreflightProber {
  FakeProber(this.verdicts, {this.costMs = 0, this.onProbe});
  final Map<PreflightProbeKind, ProbeVerdict> verdicts;
  final int costMs;
  final void Function()? onProbe;
  final sent = <PreflightTarget>[];
  final timeouts = <Duration>[];

  @override
  Future<PreflightProbeResult> probe(
    PreflightTarget t,
    Duration timeout,
    bool Function() cancelled,
  ) async {
    sent.add(t);
    timeouts.add(timeout);
    onProbe?.call();
    return PreflightProbeResult(t.kind, verdicts[t.kind]!, costMs);
  }
}

const ok = AttemptOutcome(ok: true, dataPathProven: true);
const bootFail = AttemptOutcome(ok: false, failCode: 'engineStartTimeout');
const reach = ProbeVerdict.reachable;
const unreach = ProbeVerdict.unreachable;
const udpBlocked = {
  PreflightProbeKind.tcp443: reach,
  PreflightProbeKind.quicVn: unreach,
};

class Harness {
  Harness({
    bool metered = false,
    PowerState power = const PowerState(),
    Duration? deadline,
  }) {
    store = RouteStore(MemoryIapeKv());
    scorer = RouteScorer(store);
    net = NetworkContext(transport: 'wifi', id: 'ab12cd34', metered: metered);
    _power = power;
    _deadline = deadline;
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
  late final NetworkContext net;
  late final PowerState _power;
  Duration? _deadline;
  late final ConnectionOrchestrator orch;
  int now = 1800000000000;
  final tried = <RouteCandidate>[];
  final starts = <int>[];
  final windows = <Duration>[];

  NetworkProfile get profile =>
      NetworkIntelligence(store)
          .profile(net, _power, manualDeadline: _deadline);

  Future<WalkResult> walk(
    RouteIntent intent, {
    PreflightProber? prober,
    AttemptOutcome Function(RouteCandidate r, int n)? behave,
    bool Function()? cancelled,
    bool Function()? usable,
  }) => orch.walk(
    intent: intent,
    profile: profile,
    preflight: prober,
    networkUsable: usable,
    cancelled: cancelled ?? () => false,
    run: (r, w) async {
      tried.add(r);
      starts.add(now);
      windows.add(w);
      now += 3000;
      return (behave ?? (_, _) => ok)(r, tried.length);
    },
  );

  List<JournalEntry> kinds(JournalKind k) =>
      journal.entries.where((e) => e.kind == k).toList();
}

/// MASQUE H3 anchor, user allowed H2/H3 switching: the pool mixes UDP (H3,
/// WireGuard) and TCP (H2) wires — the case a preflight exists for.
RouteIntent warpMixed() => RouteIntent(
  anchor: route(ProtocolId.masque),
  scope: AutoScope.compatible,
  allowTransportSwitch: true,
);

void main() {
  group('weak evidence', () {
    test('one observation of weight 0.5 on the bootstrap stage only', () {
      final s = RouteScorer(RouteStore(MemoryIapeKv()));
      const ctx = ScoreContext(network: 'n:x', cls: 'c:wifi:v4');
      final h3 = route(ProtocolId.masque);
      final base = s.score(ctx, h3, 1);
      final fail = s.score(ctx, h3, 1, weak: WireEvidence.udpBlocked);
      final pass = s.score(ctx, h3, 1, weak: WireEvidence.bothOk);
      // prior 0.7, strength 2: (1.4 + 0) / 2.5 and (1.4 + 0.5) / 2.5.
      expect(fail.stageP[RouteStage.bootstrap], closeTo(0.56, 1e-9));
      expect(pass.stageP[RouteStage.bootstrap], closeTo(0.76, 1e-9));
      for (final st in RouteStage.values) {
        if (st == RouteStage.bootstrap) continue;
        expect(fail.stageP[st], base.stageP[st]);
      }
    });

    test('only routes whose first hop is a WARP edge are informed', () {
      const e = WireEvidence.udpBlocked;
      expect(e.observationFor(route(ProtocolId.masque)), 0.0);
      expect(e.observationFor(route(ProtocolId.wireguard)), 0.0);
      expect(e.observationFor(route(ProtocolId.masque, h2: true)), 1.0);
      expect(e.observationFor(route(ProtocolId.torChain)), 0.0);
      expect(e.observationFor(route(ProtocolId.torOnly)), isNull);
      expect(e.observationFor(route(ProtocolId.torReverse)), isNull);
      expect(e.observationFor(route(ProtocolId.psiphonOnly)), isNull);
      expect(e.observationFor(route(ProtocolId.lanternReverse)), isNull);
    });

    test('a wire is blocked only against a control that passed', () {
      WireEvidence ev(ProbeVerdict t, ProbeVerdict q) => WireEvidence.from([
        PreflightProbeResult(PreflightProbeKind.tcp443, t, 1),
        PreflightProbeResult(PreflightProbeKind.quicVn, q, 1),
      ]);
      expect(ev(reach, unreach).udp, isFalse);
      expect(ev(reach, unreach).tcp, isTrue);
      expect(ev(unreach, reach).tcp, isFalse);
      expect(ev(unreach, unreach).isEmpty, isTrue);
      expect(ev(ProbeVerdict.inconclusive, unreach).isEmpty, isTrue);
      expect(ev(reach, ProbeVerdict.inconclusive).udp, isNull);
    });
  });

  group('what is sent', () {
    test('WARP edges only, ≤3 probes, < 5 KB (estimate)', () {
      for (final t in Preflight.targets) {
        expect(t.address.startsWith('162.159.198.'), isTrue);
        expect(t.port, 443);
      }
      expect(
        Preflight.targets.length,
        lessThanOrEqualTo(Preflight.maxParallel),
      );
      final total = Preflight.targets.fold<int>(
        0,
        (a, t) => a + Preflight.bytesEstimate(t.kind),
      );
      expect(total, lessThan(Preflight.maxBytesEstimate));
      expect(
        NetworkIntelligence.preflightMax,
        const Duration(milliseconds: 2500),
      );
    });

    test('no QUIC probe when no UDP WARP-outer route is admitted', () {
      final pool = [route(ProtocolId.torOnly), route(ProtocolId.torReverse)];
      expect(Preflight.targetsFor(pool).map((t) => t.kind), [
        PreflightProbeKind.tcp443,
      ]);
    });
  });

  group('orchestrator', () {
    test('no prober (flag off): nothing sent, order unchanged', () async {
      final h = Harness();
      final res = await h.walk(warpMixed());
      expect(res.end, WalkEnd.connected);
      expect(h.tried.first, route(ProtocolId.masque));
      expect(h.kinds(JournalKind.preflightTcp), isEmpty);
      expect(h.kinds(JournalKind.preflightSkipped), isEmpty);
    });

    test('cold + mixed wires + UDP blocked: H2 goes first', () async {
      final h = Harness();
      final p = FakeProber(udpBlocked);
      final res = await h.walk(warpMixed(), prober: p);
      expect(p.sent.map((t) => t.kind).toSet(), {
        PreflightProbeKind.tcp443,
        PreflightProbeKind.quicVn,
      });
      expect(
        p.timeouts.every((t) => t == NetworkIntelligence.preflightMax),
        isTrue,
      );
      expect(res.end, WalkEnd.connected);
      expect(h.tried.first, route(ProtocolId.masque, h2: true));
      expect(h.orch.lastPreflight!.udp, isFalse);
      expect(h.kinds(JournalKind.preflightQuic).single.code, 'unreachable');
      expect(h.kinds(JournalKind.preflightTcp).single.code, 'reachable');
    });

    test('both reachable: anchor keeps first place', () async {
      final h = Harness();
      final p = FakeProber({
        PreflightProbeKind.tcp443: reach,
        PreflightProbeKind.quicVn: reach,
      });
      await h.walk(warpMixed(), prober: p);
      expect(p.sent, isNotEmpty);
      expect(h.tried.first, route(ProtocolId.masque));
    });

    test('both unreachable: no evidence is used', () async {
      final h = Harness();
      final p = FakeProber({
        PreflightProbeKind.tcp443: unreach,
        PreflightProbeKind.quicVn: unreach,
      });
      await h.walk(warpMixed(), prober: p);
      expect(h.orch.lastPreflight!.isEmpty, isTrue);
      expect(h.tried.first, route(ProtocolId.masque));
    });

    Future<void> expectSkip(
      Harness h,
      RouteIntent i,
      PreflightSkip why, {
      bool Function()? usable,
    }) async {
      final p = FakeProber(udpBlocked);
      await h.walk(i, prober: p, usable: usable);
      expect(p.sent, isEmpty, reason: why.name);
      expect(h.kinds(JournalKind.preflightSkipped).single.code, why.name);
    }

    test('metered network: skipped', () async {
      await expectSkip(
        Harness(metered: true),
        warpMixed(),
        PreflightSkip.metered,
      );
    });

    test('battery saver: skipped', () async {
      await expectSkip(
        Harness(power: const PowerState(batterySaver: true)),
        warpMixed(),
        PreflightSkip.batterySaver,
      );
    });

    test('unreadable power state: skipped', () async {
      await expectSkip(
        Harness(power: const PowerState.unknown()),
        warpMixed(),
        PreflightSkip.powerUnknown,
      );
    });

    test('network with evidence: skipped', () async {
      final h = Harness();
      final ctx = ScoreContext(network: h.net.key, cls: h.net.classKey);
      h.scorer.record(ctx, route(ProtocolId.masque), h.now);
      await expectSkip(h, warpMixed(), PreflightSkip.hasEvidence);
    });

    test('single-wire pool (Fixed scope): skipped', () async {
      await expectSkip(
        Harness(),
        RouteIntent(anchor: route(ProtocolId.masque)),
        PreflightSkip.singleWire,
      );
    });

    test('a result that could not reorder: skipped', () async {
      // Tor chain (H3, transport locked), AUTO Shape: chain (UDP) vs Tor
      // alone and reverse (TCP to Tor, never informed). No probe outcome
      // moves the chain anchor or the TCP routes behind it.
      await expectSkip(
        Harness(),
        RouteIntent(anchor: route(ProtocolId.torChain), scope: AutoScope.shape),
        PreflightSkip.cannotChangeOrder,
      );
    });

    test('no usable network: nothing sent', () async {
      await expectSkip(
        Harness(),
        warpMixed(),
        PreflightSkip.networkUnavailable,
        usable: () => false,
      );
    });

    test('too little deadline left: skipped', () async {
      await expectSkip(
        Harness(deadline: const Duration(seconds: 10)),
        warpMixed(),
        PreflightSkip.noBudget,
      );
    });

    test('preflight time is taken from the one absolute deadline', () async {
      final h = Harness(deadline: const Duration(seconds: 30));
      final start = h.now;
      final p = FakeProber(udpBlocked, onProbe: () => h.now += 1250);
      await h.walk(warpMixed(), prober: p);
      expect(h.starts.first - start, 2500);
      expect(h.windows.first, const Duration(milliseconds: 27500));
    });

    test(
      'cancelled during the preflight: no attempt, nothing learned',
      () async {
        final h = Harness();
        var stop = false;
        final p = FakeProber(udpBlocked, onProbe: () => stop = true);
        final res = await h.walk(warpMixed(), prober: p, cancelled: () => stop);
        expect(res.end, WalkEnd.cancelled);
        expect(h.tried, isEmpty);
        expect(
          h.store.contexts,
          isEmpty,
          reason: 'weak evidence is never stored',
        );
      },
    );
  });

  group('coordinator flag', () {
    tearDown(() => AhreFlags.preflight = false);

    Future<FakeProber> run(bool flag) async {
      AhreFlags.preflight = flag;
      var t = 1800000000000;
      final c = AhreCoordinator(
        catalog: RouteCatalog.forPlatform(PlatformCaps.android),
        kv: MemoryIapeKv(),
        clock: () => t,
      );
      final p = FakeProber(udpBlocked);
      c.prober = p;
      await c.walk(
        intent: warpMixed(),
        context: const NetworkContext(transport: 'wifi', id: 'ab12cd34'),
        power: const PowerState(),
        cancelled: () => false,
        run: (r, w) async {
          t += 1000;
          return ok;
        },
      );
      return p;
    }

    test('default OFF', () {
      expect(AhreFlags.preflight, isFalse);
      expect(AhreFlags.snapshot()['preflight'], isFalse);
    });

    test('flag off: the prober is never called', () async {
      expect((await run(false)).sent, isEmpty);
    });

    test('flag on: the prober runs on a cold mixed pool', () async {
      expect((await run(true)).sent, isNotEmpty);
    });
  });

  group('socket prober (loopback)', () {
    final prober = SocketPreflightProber();
    const t = Duration(milliseconds: 800);

    test('QUIC probe packet: 1200 bytes, long header, reserved version', () {
      final b = prober.quicProbePacket();
      expect(b.length, 1200);
      expect(b[0] & 0xC0, 0xC0);
      expect(b.sublist(1, 5), [0x1a, 0x2a, 0x3a, 0x4a]);
      expect(b[5], 8);
      expect(b[14], 8);
      expect(b.sublist(23).every((x) => x == 0), isTrue);
    });

    test('Version Negotiation parse (reply captured from 162.159.198.1) '
        'is accepted only for the probe whose CIDs it echoes', () {
      final vn = Uint8List.fromList([
        0xfe, 0, 0, 0, 0, 8, 0xcb, 0xdf, 0x9e, 0x16, 0x7f, 0x28, 0x96, 0xc8, //
        8, 0x19, 0x88, 0xb9, 0xf2, 0xef, 0xfc, 0x11, 0xb2, 0, 0, 0, 1,
      ]);
      // the probe that reply answered: DCID = reply SCID, SCID = reply DCID
      final probe = Uint8List(1200)
        ..setAll(0, [0xc3, 0x1a, 0x2a, 0x3a, 0x4a, 8])
        ..setAll(6, [0x19, 0x88, 0xb9, 0xf2, 0xef, 0xfc, 0x11, 0xb2])
        ..[14] = 8
        ..setAll(15, [0xcb, 0xdf, 0x9e, 0x16, 0x7f, 0x28, 0x96, 0xc8]);
      expect(SocketPreflightProber.isVersionNegotiationFor(vn, probe), isTrue);
      // another probe (random CIDs): the same bytes are NOT its answer
      expect(
        SocketPreflightProber.isVersionNegotiationFor(
          vn,
          prober.quicProbePacket(),
        ),
        isFalse,
      );
      // the probe itself is not a VN; neither is a truncated / odd list
      expect(SocketPreflightProber.isVersionNegotiationFor(probe, probe), isFalse);
      expect(
        SocketPreflightProber.isVersionNegotiationFor(
          vn.sublist(0, vn.length - 1),
          probe,
        ),
        isFalse,
      );
      expect(
        SocketPreflightProber.isVersionNegotiationFor(
          vn.sublist(0, vn.length - 4),
          probe,
        ),
        isFalse,
        reason: 'empty version list',
      );
      // a VN that offers the reserved probe version back is not genuine
      final echo = Uint8List.fromList([...vn.sublist(0, 23), 0x1a, 0x2a, 0x3a, 0x4a]);
      expect(SocketPreflightProber.isVersionNegotiationFor(echo, probe), isFalse);
    });

    test('local policy errors (EPERM/EACCES, net down) are not a wire '
        'verdict', () {
      for (final c in [1, 13, 100, 101, 10013, 10050, 10051]) {
        expect(
          SocketPreflightProber.localNetworkError(
            SocketException('x', osError: OSError('x', c)),
          ),
          isTrue,
          reason: '$c',
        );
      }
      for (final c in [104, 110, 111, 113]) {
        expect(
          SocketPreflightProber.localNetworkError(
            SocketException('x', osError: OSError('x', c)),
          ),
          isFalse,
          reason: '$c',
        );
      }
    });

    test('a prober that overruns its timeout is inconclusive, never '
        '«unreachable»', () async {
      final r = await Preflight.run(
        _HangingProber(),
        Preflight.targets,
        const Duration(milliseconds: 200),
        () => false,
      );
      expect(r.map((x) => x.verdict).toSet(), {ProbeVerdict.inconclusive});
      expect(WireEvidence.from(r).isEmpty, isTrue);
    });

    test('TCP: listener reachable, closed port unreachable', () async {
      final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((s) => s.destroy());
      final up = await prober.probe(
        PreflightTarget(PreflightProbeKind.tcp443, '127.0.0.1', srv.port),
        t,
        () => false,
      );
      final port = srv.port;
      await srv.close();
      final down = await prober.probe(
        PreflightTarget(PreflightProbeKind.tcp443, '127.0.0.1', port),
        t,
        () => false,
      );
      expect(up.verdict, ProbeVerdict.reachable);
      expect(down.verdict, ProbeVerdict.unreachable);
    });

    test('UDP: an answering edge is reachable, silence is not', () async {
      final edge = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      edge.listen((ev) {
        final d = edge.receive();
        if (d == null) return;
        // a genuine VN: echo the probe's CIDs swapped, offer version 1
        final p = d.data;
        final dl = p[5];
        final dcid = p.sublist(6, 6 + dl);
        final sl = p[6 + dl];
        final scid = p.sublist(7 + dl, 7 + dl + sl);
        edge.send(
          [0x80, 0, 0, 0, 0, sl, ...scid, dl, ...dcid, 0, 0, 0, 1],
          d.address,
          d.port,
        );
      });
      final silent = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      silent.listen((_) => silent.receive());
      final sw = Stopwatch()..start();
      final up = await prober.probe(
        PreflightTarget(PreflightProbeKind.quicVn, '127.0.0.1', edge.port),
        t,
        () => false,
      );
      final down = await prober.probe(
        PreflightTarget(PreflightProbeKind.quicVn, '127.0.0.1', silent.port),
        t,
        () => false,
      );
      edge.close();
      silent.close();
      expect(up.verdict, ProbeVerdict.reachable);
      expect(down.verdict, ProbeVerdict.unreachable);
      expect(sw.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('UDP: a datagram that is not a VN for this probe is never '
        '«reachable» (inconclusive)', () async {
      final liar = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      liar.listen((ev) {
        final d = liar.receive();
        if (d == null) return;
        // version 0 but CIDs that do not echo the probe (an injected reply)
        liar.send(
          [0x80, 0, 0, 0, 0, 8, ...List.filled(8, 7), 8, ...List.filled(8, 9), 0, 0, 0, 1],
          d.address,
          d.port,
        );
      });
      final r = await prober.probe(
        PreflightTarget(PreflightProbeKind.quicVn, '127.0.0.1', liar.port),
        t,
        () => false,
      );
      liar.close();
      expect(r.verdict, ProbeVerdict.inconclusive);
    });

    test('cancel stops a probe early and says nothing', () async {
      final silent = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      silent.listen((_) => silent.receive());
      var stop = false;
      Timer(const Duration(milliseconds: 150), () => stop = true);
      final sw = Stopwatch()..start();
      final r = await prober.probe(
        PreflightTarget(PreflightProbeKind.quicVn, '127.0.0.1', silent.port),
        const Duration(seconds: 5),
        () => stop,
      );
      silent.close();
      expect(r.verdict, ProbeVerdict.inconclusive);
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });
}

class _HangingProber implements PreflightProber {
  @override
  Future<PreflightProbeResult> probe(
    PreflightTarget target,
    Duration timeout,
    bool Function() cancelled,
  ) => Completer<PreflightProbeResult>().future;
}
