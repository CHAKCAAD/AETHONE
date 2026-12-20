// Psiphon CDN-only scanner — the engine: candidate generation, the
// certificate / HTTP rules, ranking, the one-tap apply + undo, persistence,
// the run itself over a FAKE prober (no network) and the arg folding.
import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/cdn_scan/cdn_candidates.dart';
import 'package:aethone/connection/cdn_scan/cdn_edge_catalog.dart';
import 'package:aethone/connection/cdn_scan/cdn_probe.dart';
import 'package:aethone/connection/cdn_scan/cdn_scan_store.dart';
import 'package:aethone/connection/cdn_scan/cdn_scanner.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/core/app_assets.dart';

/// A scripted prober: [rule] decides each probe's outcome and latency.
class FakeProber implements CdnEdgeProber {
  FakeProber(this.rule, {this.delay = Duration.zero});
  final (CdnProbeOutcome, int) Function(String ip, String sni, CdnFamily f, int n)
      rule;
  final Duration delay;
  final Map<String, int> calls = {};
  int total = 0;

  @override
  Future<CdnProbeResult> probe(
    String ip,
    String sni,
    CdnFamilySpec spec, {
    Future<void>? abort,
  }) async {
    final n = calls[ip] = (calls[ip] ?? 0) + 1;
    total++;
    if (delay > Duration.zero) {
      final aborted = Completer<bool>();
      abort?.then((_) {
        if (!aborted.isCompleted) aborted.complete(true);
      });
      Timer(delay, () {
        if (!aborted.isCompleted) aborted.complete(false);
      });
      if (await aborted.future) {
        return CdnProbeResult(
            ip: ip, sni: sni, family: spec.family, outcome: CdnProbeOutcome.cancelled);
      }
    } else {
      await Future<void>.delayed(Duration.zero);
    }
    final (o, ms) = rule(ip, sni, spec.family, n);
    return CdnProbeResult(
      ip: ip,
      sni: sni,
      family: spec.family,
      outcome: o,
      tlsMs: o == CdnProbeOutcome.ok ? ms ~/ 2 : null,
      totalMs: o == CdnProbeOutcome.ok ? ms : null,
    );
  }
}

int _lastOctet(String ip) => int.parse(ip.split('.').last);

CdnEdgeResult _edge(String ip, List<int> ms, int attempts,
        {CdnFamily f = CdnFamily.akamai, String sni = 'a248.e.akamai.net'}) =>
    CdnEdgeResult(ip: ip, family: f, sni: sni, samples: ms, attempts: attempts);

void main() {
  group('candidate generation', () {
    test('addresses are unique, valid and deterministic for a seed', () {
      List<String> draw(int seed) {
        final s = CdnCandidateSampler(random: Random(seed));
        return [for (var i = 0; i < 300; i++) s.next()!.ip];
      }

      final a = draw(7), b = draw(7), c = draw(8);
      expect(a, b);
      expect(a, isNot(c));
      expect(a.toSet().length, a.length);
      expect(a.every(isCdnIpv4), isTrue);
    });

    test('random spread: never more than two drawn addresses per /24 '
        'outside the curated edge lists', () {
      final s = CdnCandidateSampler(random: Random(1));
      final per24 = <String, int>{};
      for (var i = 0; i < 600; i++) {
        final c = s.next()!;
        if (c.source == CdnSource.akamaiSeed || c.source == CdnSource.bunnyEdge) {
          continue;
        }
        final k = c.ip.substring(0, c.ip.lastIndexOf('.'));
        per24[k] = (per24[k] ?? 0) + 1;
      }
      expect(per24.values.every((n) => n <= CdnCandidateSampler.maxPer24), isTrue);
      // Many distinct subnets, not a sequential walk of one block.
      expect(per24.length, greaterThan(200));
    });

    test('every source is drawn, and the sources that answer get more', () {
      final s = CdnCandidateSampler(random: Random(3));
      final seen = <CdnSource>{};
      for (var i = 0; i < 200; i++) {
        seen.add(s.next()!.source);
      }
      expect(seen, containsAll(CdnSource.values));

      final before = s.weightOf(CdnSource.akamaiBroad);
      for (var i = 0; i < 40; i++) {
        s.record(CdnSource.akamaiBroad, false);
        s.record(CdnSource.akamaiNeighbor, true);
      }
      expect(s.weightOf(CdnSource.akamaiBroad), lessThan(before));
      expect(s.weightOf(CdnSource.akamaiBroad), greaterThan(0)); // floor
      expect(
        s.weightOf(CdnSource.akamaiNeighbor),
        greaterThan(s.weightOf(CdnSource.akamaiBroad) * 5),
      );
    });

    test('a disabled family is never drawn; finite lists run out', () {
      final s = CdnCandidateSampler(
        random: Random(4),
        families: {CdnFamily.bunny},
        bunnyEdges: const ['1.1.1.1', '2.2.2.2', '3.3.3.3'],
      );
      final got = [s.next(), s.next(), s.next()].map((c) => c!.ip).toSet();
      expect(got, {'1.1.1.1', '2.2.2.2', '3.3.3.3'});
      expect(s.next(), isNull);

      final k = CdnCandidateSampler(random: Random(5))..disable(CdnFamily.bunny);
      for (var i = 0; i < 200; i++) {
        expect(k.next()!.family, CdnFamily.akamai);
      }
    });

    test('the catalog: valid addresses and blocks, psiphon-accepted set names', () {
      expect(kAkamaiSeedEdges.every(isCdnIpv4), isTrue);
      expect(kBunnyEdges.every(isCdnIpv4), isTrue);
      expect(kBunnyEdges.length, greaterThan(100));
      for (final b in [...kAkamaiPsiphonBlocks, ...kAkamaiBroadBlocks]) {
        final parts = b.split('/');
        expect(isCdnIpv4(parts[0]), isTrue, reason: b);
        expect(int.parse(parts[1]), inInclusiveRange(8, 32));
      }
      // The names the pinned psiphon matches (built-in-<name>).
      const known = {
        'cloudflare', 'fastly', 'cloudfront', 'psiphon-akamai', 'psiphon-bunny',
        'vercel', 'github', 'curated-fronting', 'legacy-android-overrides',
      };
      for (final f in CdnFamily.values) {
        expect(known.containsAll(cdnSpecOf(f).coreSets), isTrue);
      }
    });
  });

  group('what counts as a working edge', () {
    test('certificates: the SNI or an Akamai name, wildcards cover one label', () {
      expect(cdnCertCovers('*.akamaihd.net', 'a.akamaihd.net'), isTrue);
      expect(cdnCertCovers('*.akamaihd.net', 'x.a.akamaihd.net'), isFalse);
      expect(cdnCertCovers('*.akamaihd.net', 'akamaihd.net'), isFalse);
      // A domestic SNI on an Akamai edge: the a248 certificate is accepted
      // (the core adds Akamai's names to every scanned dial).
      expect(cdnCertAccepted('digikala.com', ['a248.e.akamai.net']), isTrue);
      expect(cdnCertAccepted('b-cdn.net', ['*.b-cdn.net']), isFalse);
      expect(cdnCertAccepted('x.b-cdn.net', ['*.b-cdn.net']), isTrue);
      expect(cdnCertAccepted('digikala.com', ['blockpage.example']), isFalse);
      expect(
        cdnCertNamesFromSubject(
            '/C=US/O=Akamai Technologies, Inc./CN=a248.e.akamai.net'),
        ['a248.e.akamai.net'],
      );
    });

    test('the HTTP head parser reads status + headers, rejects non-HTTP', () {
      final p = cdnParseHttpHead(
          'HTTP/1.1 400 Bad Request\r\nServer: AkamaiGHost\r\nX: y');
      expect(p!.$1, 400);
      expect(p.$2['server'], 'akamaighost');
      expect(cdnParseHttpHead('SSH-2.0-x'), isNull);
    });

    test('error texts classify into unreachable / reset / tls', () {
      expect(
          cdnClassifyError('SocketException: Connection refused (errno = 111)',
              duringTls: false),
          CdnProbeOutcome.unreachable);
      expect(cdnClassifyError('Connection reset by peer', duringTls: true),
          CdnProbeOutcome.reset);
      expect(cdnClassifyError('HandshakeException: WRONG_VERSION', duringTls: true),
          CdnProbeOutcome.tlsError);
    });
  });

  group('ranking + apply', () {
    test('usable before pending, fewer failures, then lower latency', () {
      final list = [
        _edge('10.0.0.1', [90], 1), // pending
        _edge('10.0.0.2', [300, 320], 2),
        _edge('10.0.0.3', [100, 120, 110], 3),
        _edge('10.0.0.4', [80, 90], 3), // one failure
      ]..sort(CdnEdgeResult.compare);
      expect(list.map((e) => e.ip), ['10.0.0.3', '10.0.0.2', '10.0.0.4', '10.0.0.1']);
      expect(list.first.quality, CdnEdgeQuality.excellent);
      expect(_edge('x', [500, 600], 2).quality, CdnEdgeQuality.good);
      expect(_edge('x', [900, 1200], 2).quality, CdnEdgeQuality.fair);
      expect(_edge('x', [100], 3).usable, isFalse); // 1 of 3
      expect(_edge('x', [100, 100], 3).usable, isTrue); // 2 of 3
    });

    test('the plan: ≤10 usable edges in order, ≤3 names, the CDN lists', () {
      final ranked = [
        for (var i = 1; i <= 12; i++)
          _edge('10.0.0.$i', [100 + i, 100 + i], 2,
              sni: i.isEven ? 'a248.e.akamai.net' : 'digikala.com'),
        _edge('10.0.1.1', [50], 1), // pending: never applied
      ];
      final plan = planCdnApply(ranked)!;
      expect(plan.count, 10);
      expect(plan.ips.split(','), [for (var i = 1; i <= 10; i++) '10.0.0.$i']);
      expect(plan.sni, 'digikala.com,a248.e.akamai.net');
      expect(plan.sets, 'psiphon-akamai,curated-fronting,legacy-android-overrides');
      expect(planCdnApply([_edge('1.2.3.4', [1], 1)]), isNull);
    });

    test('a bunny edge brings its own name even when three are taken', () {
      final plan = planCdnApply([
        _edge('1.0.0.1', [10, 10], 2, sni: 'a248.e.akamai.net'),
        _edge('1.0.0.2', [11, 11], 2, sni: 'digikala.com'),
        _edge('1.0.0.3', [12, 12], 2, sni: 'aparat.com'),
        _edge('2.0.0.1', [13, 13], 2, f: CdnFamily.bunny, sni: 'b-cdn.net'),
      ])!;
      expect(plan.sni.split(','), ['a248.e.akamai.net', 'digikala.com', 'b-cdn.net']);
      expect(plan.sets.split(','), contains('psiphon-bunny'));
    });

    test('apply writes the four settings, undo restores them exactly', () {
      final c = CoreSettings()
        ..cdnIps = '9.9.9.9'
        ..cdnSni = 'old.example'
        ..cdnSets = 'fastly';
      final plan = planCdnApply([_edge('1.0.0.1', [10, 10], 2)])!;
      final before = applyCdnPlan(c, plan);
      expect(c.psiphonFronting, PsiphonFronting.cdn);
      expect(c.cdnIps, '1.0.0.1');
      expect(c.cdnSni, 'a248.e.akamai.net');
      expect(plan.appliedIn(c), isTrue);
      before.restoreInto(c);
      expect(c.psiphonFronting, PsiphonFronting.auto);
      expect([c.cdnIps, c.cdnSni, c.cdnSets], ['9.9.9.9', 'old.example', 'fastly']);
      expect(plan.appliedIn(c), isFalse);
    });

    test('the applied settings fold into the psiphon args the core reads', () {
      final c = CoreSettings();
      applyCdnPlan(
        c,
        planCdnApply([
          _edge('23.215.0.10', [10, 10], 2),
          _edge('2.16.53.11', [20, 20], 2, sni: 'digikala.com'),
        ])!,
      );
      final args =
          AetherArguments.coreArgs(c, ProtocolId.masque, ProtocolId.psiphonOnly);
      expect(args, containsAllInOrder(['--psiphon-mode', 'cdn']));
      expect(args, containsAllInOrder(
          ['--psiphon-cdn-sni', 'a248.e.akamai.net,digikala.com']));
      expect(args, containsAllInOrder(
          ['--psiphon-cdn-ips', '23.215.0.10,2.16.53.11']));
      expect(args, containsAllInOrder([
        '--psiphon-cdn-sets',
        'psiphon-akamai,curated-fronting,legacy-android-overrides',
      ]));
      // Defaults stay untouched: no scanner, no psiphon CDN flag.
      final fresh = AetherArguments.coreArgs(
          CoreSettings(), ProtocolId.masque, ProtocolId.psiphonOnly);
      expect(fresh.any((a) => a.startsWith('--psiphon-cdn')), isFalse);
      expect(fresh.contains('--psiphon-mode'), isFalse);
    });
  });

  group('persistence', () {
    test('a record round-trips; garbage reads as nothing', () {
      final rec = CdnScanRecord(
        at: DateTime.utc(2026, 12, 20, 10),
        tested: 123,
        results: [_edge('1.0.0.1', [10, 12], 3), _edge('2.0.0.1', [30], 1, f: CdnFamily.bunny, sni: 'b-cdn.net')],
        previous: const CdnSettingsSnapshot(
            fronting: PsiphonFronting.direct, ips: '', sni: 'x', sets: ''),
      );
      final back = CdnScanRecord.decode(rec.encode())!;
      expect(back.at, rec.at);
      expect(back.tested, 123);
      expect(back.results.map((r) => r.ip), ['1.0.0.1', '2.0.0.1']);
      expect(back.results.first.attempts, 3);
      expect(back.results.first.usable, isTrue);
      expect(back.results.last.family, CdnFamily.bunny);
      expect(back.previous!.fronting, PsiphonFronting.direct);
      expect(CdnScanRecord.decode('{nope'), isNull);
      expect(CdnScanRecord.decode('{"v":2}'), isNull);
      expect(CdnScanRecord.decode(null), isNull);
    });
  });

  group('the run (fake prober)', () {
    // Edges whose last octet is even answer; odd ones time out.
    (CdnProbeOutcome, int) evenWorks(String ip, String sni, CdnFamily f, int n) =>
        _lastOctet(ip).isEven
            ? (CdnProbeOutcome.ok, 100 + _lastOctet(ip))
            : (CdnProbeOutcome.timeout, 0);

    CdnScanController make(CdnEdgeProber p, {MemoryCdnScanPersistence? mem,
        int target = 6, int maxProbes = 300, bool Function()? allowed,
        Set<CdnFamily> families = const {CdnFamily.akamai, CdnFamily.bunny}}) =>
        CdnScanController(
          prober: p,
          persistence: mem ?? MemoryCdnScanPersistence(),
          random: Random(42),
          concurrency: 8,
          targetUsable: target,
          maxProbes: maxProbes,
          allowed: allowed,
          families: families,
        );

    test('finds edges, confirms each by a retest, stops at the target', () async {
      final mem = MemoryCdnScanPersistence();
      final p = FakeProber(evenWorks);
      final c = make(p, mem: mem);
      final phases = <CdnScanPhase>{};
      c.addListener(() => phases.add(c.phase));
      await c.start();
      expect(phases, containsAll([CdnScanPhase.names, CdnScanPhase.sweep, CdnScanPhase.confirm]));
      expect(c.phase, CdnScanPhase.done);
      expect(c.usableCount, greaterThanOrEqualTo(6));
      expect(c.tested, lessThan(300)); // deterministic stop well before the cap
      expect(c.top.length, lessThanOrEqualTo(10));
      // Every usable edge was probed at least twice (the stability retest).
      for (final e in c.top.where((e) => e.usable)) {
        expect(p.calls[e.ip], greaterThanOrEqualTo(2), reason: e.ip);
        expect(_lastOctet(e.ip).isEven, isTrue);
      }
      // Ranked by latency within the usable ones.
      final usable = c.top.where((e) => e.usable).toList();
      for (var i = 1; i < usable.length; i++) {
        expect(usable[i - 1].latencyMs, lessThanOrEqualTo(usable[i].latencyMs));
      }
      expect(c.plan, isNotNull);
      // Saved: a new controller shows the same rows after load().
      final again = make(FakeProber(evenWorks), mem: mem);
      await again.load();
      expect(again.phase, CdnScanPhase.done);
      expect(again.top.map((e) => e.ip), c.top.map((e) => e.ip));
      expect(again.resultsAt, isNotNull);
    });

    test('a flaky edge (pass, then fails) is never marked usable', () async {
      final p = FakeProber((ip, sni, f, n) =>
          n == 1 ? (CdnProbeOutcome.ok, 50) : (CdnProbeOutcome.timeout, 0));
      final c = make(p, maxProbes: 120);
      await c.start();
      expect(c.usableCount, 0);
      expect(c.plan, isNull);
      expect(c.phase, CdnScanPhase.empty);
      expect(c.top.every((e) => e.pending), isTrue);
    });

    test('the probe cap is the deterministic stop when nothing works', () async {
      final p = FakeProber((ip, sni, f, n) => (CdnProbeOutcome.reset, 0));
      final c = make(p, maxProbes: 90);
      await c.start();
      expect(c.phase, CdnScanPhase.empty);
      expect(c.tested, lessThanOrEqualTo(90 + 8));
      expect(c.top, isEmpty);
    });

    test('no network at all reads as offline, early', () async {
      final p = FakeProber((ip, sni, f, n) => (CdnProbeOutcome.unreachable, 0));
      final c = make(p, maxProbes: 400);
      await c.start();
      expect(c.phase, CdnScanPhase.offline);
      expect(c.tested, lessThan(120));
    });

    test('a CDN that keeps failing here gets only a small share of the probes',
        () async {
      final p = FakeProber((ip, sni, f, n) => f == CdnFamily.bunny
          ? (CdnProbeOutcome.reset, 0)
          : (_lastOctet(ip).isEven ? (CdnProbeOutcome.ok, 120) : (CdnProbeOutcome.timeout, 0)));
      final c = make(p, target: 1000, maxProbes: 400);
      await c.start();
      expect(c.workingSnis[CdnFamily.bunny], isEmpty);
      final bunnyProbes =
          p.calls.entries.where((e) => kBunnyEdges.contains(e.key)).fold<int>(0, (a, e) => a + e.value);
      expect(bunnyProbes, lessThan(p.total * 0.15));
      expect(c.top.every((e) => e.family == CdnFamily.akamai), isTrue);
    });

    test('the sweep uses the names that passed the name check', () async {
      final used = <String>{};
      final p = FakeProber((ip, sni, f, n) {
        used.add(sni);
        return sni == 'digikala.com'
            ? (CdnProbeOutcome.ok, 90)
            : (CdnProbeOutcome.reset, 0);
      });
      final c = make(p, families: {CdnFamily.akamai});
      await c.start();
      expect(c.workingSnis[CdnFamily.akamai]!.first, 'digikala.com');
      expect(c.top.every((e) => e.sni == 'digikala.com'), isTrue);
      expect(c.plan!.sni, 'digikala.com');
    });

    test('stop keeps what was found; the run cannot continue in the background',
        () async {
      final p = FakeProber(evenWorks, delay: const Duration(milliseconds: 20));
      final c = make(p, target: 1000, maxProbes: 100000);
      final run = c.start();
      while (c.foundCount < 3) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      c.stop();
      await run;
      expect(c.phase, CdnScanPhase.stopped);
      expect(c.running, isFalse);
      final at = p.total;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(p.total, at);
      expect(c.top, isNotEmpty);
    });

    test('not allowed (a tunnel would carry the probes) → blocked, no probe',
        () async {
      final p = FakeProber(evenWorks);
      final c = make(p, allowed: () => false);
      await c.start();
      expect(c.phase, CdnScanPhase.blocked);
      expect(p.total, 0);
    });

    test('rememberPrevious persists the replaced settings with the results',
        () async {
      final mem = MemoryCdnScanPersistence();
      final c = make(FakeProber(evenWorks), mem: mem);
      await c.start();
      await c.rememberPrevious(const CdnSettingsSnapshot(
          fronting: PsiphonFronting.auto, ips: '', sni: '', sets: ''));
      final again = make(FakeProber(evenWorks), mem: mem);
      await again.load();
      expect(again.previous, isNotNull);
      await again.forgetPrevious();
      final third = make(FakeProber(evenWorks), mem: mem);
      await third.load();
      expect(third.previous, isNull);
      expect(third.top, isNotEmpty);
    });
  });
}
