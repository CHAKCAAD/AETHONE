// SNI Scanner 2.2 — «Scan All Domains» + «Select Top 6» (controller L3).
// Scripted / gated fake probes stand in for the core (aether_verify_start
// → aether_job_poll → aether_job_cancel live behind SniProbe), so every
// assertion is deterministic and none of them proves a name works on a
// real network (that needs a device).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/sni_catalog.dart';
import 'package:aethone/connection/sni_probe.dart';
import 'package:aethone/connection/sni_scan.dart';

typedef _Answer = ({SniHealth h, int ms, SniProbeMethod m});

/// Answers at once from a script; unknown names are core-verified at 50 ms.
/// A list value answers successive attempts (network-error retries).
class _Scripted extends SniProbe {
  _Scripted(this.script);
  final Map<String, List<_Answer>> script;
  final List<String> asked = [];
  int active = 0;
  int maxActive = 0;
  int cancels = 0;
  int closed = 0;

  @override
  Future<SniProbeResult> probe(String sni, CoreSettings core) async {
    asked.add(sni);
    active++;
    if (active > maxActive) maxActive = active;
    await Future<void>.delayed(Duration.zero);
    active--;
    final list = script[sni];
    final n = asked.where((a) => a == sni).length - 1;
    final a = list == null
        ? (h: SniHealth.healthy, ms: 50, m: SniProbeMethod.core)
        : list[n.clamp(0, list.length - 1)];
    return SniProbeResult(
      sni: sni,
      health: a.h,
      latencyMs: a.ms,
      method: a.m,
      detail: a.h.name,
    );
  }

  @override
  void cancelActive() => cancels++;

  @override
  void close() => closed++;
}

/// Holds every probe until answered (for cancel / restart / mid-run edits).
class _Gated extends SniProbe {
  final List<String> asked = [];
  final Map<String, Completer<SniProbeResult>> pending = {};
  int active = 0;
  int maxActive = 0;
  int cancels = 0;

  @override
  Future<SniProbeResult> probe(String sni, CoreSettings core) async {
    asked.add(sni);
    active++;
    if (active > maxActive) maxActive = active;
    final c = pending[sni] = Completer<SniProbeResult>();
    try {
      return await c.future;
    } finally {
      active--;
    }
  }

  void answer(String sni, SniHealth h, {int ms = 40}) => pending
      .remove(sni)!
      .complete(SniProbeResult(
          sni: sni, health: h, latencyMs: ms, method: SniProbeMethod.core));

  @override
  void cancelActive() {
    cancels++;
    for (final e in pending.entries.toList()) {
      pending.remove(e.key);
      e.value.complete(SniProbeResult(sni: e.key, health: SniHealth.cancelled));
    }
  }
}

_Answer _core(int ms) => (h: SniHealth.healthy, ms: ms, m: SniProbeMethod.core);
_Answer _tls(int ms) => (h: SniHealth.healthy, ms: ms, m: SniProbeMethod.tls);
_Answer _bad(SniHealth h) => (h: h, ms: 0, m: SniProbeMethod.core);

Future<void> settle([int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> runToEnd(SniScanController s) async {
  for (var i = 0; i < 2000 && s.running; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

List<String> allHosts(CoreSettings c) => [for (final a in availableSnis(c)) a.host];

void main() {
  var now = DateTime.utc(2026, 12, 14, 9);
  late CoreSettings settings;

  setUp(() {
    now = DateTime.utc(2026, 12, 14, 9);
    settings = CoreSettings();
  });

  SniScanController ctl(SniProbe p, {bool Function()? allowed}) =>
      SniScanController(
        probe: p,
        store: MemorySniResultStore(),
        clock: () => now,
        allowed: allowed,
      );

  group('Scan All Domains', () {
    test('scans every preset + valid custom name once, sequentially', () async {
      addCustomSni(settings, 'cdn.example.com');
      addCustomSni(settings, 'bücher.example'); // IDN → punycode
      final p = _Scripted({});
      final s = ctl(p);
      await s.load();
      final cands = allHosts(settings);
      expect(cands.length, kMasqueSniPresets.length + 2);
      expect(s.scanAll(cands, settings), isTrue);
      expect(s.fullPhase, SniFullScanPhase.scanning);
      expect(s.fullRunning, isTrue);
      await runToEnd(s);
      expect(p.asked.toSet().length, cands.length);
      expect(p.asked.length, cands.length, reason: 'no name twice');
      expect(p.asked, contains('xn--bcher-kva.example'));
      expect(p.maxActive, 1, reason: 'never two probes at once');
      expect(p.closed, 1, reason: 'resources released once at the end');
      final r = s.lastFullReport!;
      expect(r.complete, isTrue);
      expect(r.scanned, cands.length);
      expect(r.coreVerified, cands.length);
      expect(s.fullPhase, SniFullScanPhase.completed);
    });

    test('dedupe (case, trailing dot) and invalid names never reach the probe',
        () async {
      final p = _Scripted({});
      final s = ctl(p);
      await s.load();
      s.scanAll(
          ['GitHub.com', 'github.com.', 'github.com', 'bad', '1.2.3.4', 'x..y'],
          settings);
      await runToEnd(s);
      expect(p.asked, ['github.com']);
      expect(s.lastFullReport!.candidates, ['github.com']);
    });

    test('zero eligible candidates: refused, phase failed', () async {
      final s = ctl(_Scripted({}));
      await s.load();
      expect(s.scanAll(['nope', ''], settings), isFalse);
      expect(s.fullPhase, SniFullScanPhase.failed);
      expect(s.topSnis().refusal, SniTopRefusal.noFullScan);
    });

    test('many candidates (300): real progress counts every finished probe',
        () async {
      final hosts = [for (var i = 0; i < 300; i++) 'h$i.example.com'];
      final p = _Scripted({});
      final s = ctl(p);
      await s.load();
      final seen = <int>[];
      s.addListener(() => seen.add(s.progress.done));
      final sw = Stopwatch()..start();
      s.scanAll(hosts, settings);
      expect(s.progress.total, 300);
      await runToEnd(s);
      sw.stop();
      // ignore: avoid_print
      print('SCAN-ALL 300 fake candidates in ${sw.elapsedMilliseconds} ms');
      expect(s.progress.done, 300);
      expect(seen.where((d) => d > 0).toSet().length, 300,
          reason: 'one progress step per finished name, never a timer');
      expect(p.maxActive, 1);
    });

    test('classification: core / TLS-only / timeout / network (retried) / '
        'handshake / blocked / core error, stored per name', () async {
      final p = _Scripted({
        'a.com': [_core(80)],
        'b.com': [_tls(20)],
        'c.com': [_bad(SniHealth.timeout)],
        'd.com': [_bad(SniHealth.networkError)],
        'e.com': [_bad(SniHealth.handshakeError)],
        'f.com': [_bad(SniHealth.blocked)],
        'g.com': [_bad(SniHealth.error)],
        'h.com': [_bad(SniHealth.networkError), _core(30)],
      });
      final s = ctl(p);
      await s.load();
      s.scanAll(['a.com', 'b.com', 'c.com', 'd.com', 'e.com', 'f.com', 'g.com', 'h.com'],
          settings);
      await runToEnd(s);
      expect(s.recordOf('a.com').status, SniScanStatus.valid);
      expect(s.recordOf('b.com').status, SniScanStatus.reachable);
      expect(s.recordOf('c.com').status, SniScanStatus.timeout);
      expect(s.recordOf('d.com').status, SniScanStatus.networkError);
      expect(s.recordOf('d.com').attempts, 2, reason: 'one bounded retry');
      expect(s.recordOf('e.com').status, SniScanStatus.handshakeError);
      expect(s.recordOf('f.com').status, SniScanStatus.blocked);
      expect(s.recordOf('g.com').status, SniScanStatus.coreError);
      expect(s.recordOf('h.com').status, SniScanStatus.valid);
      expect(s.recordOf('h.com').attempts, 2);
      final r = s.lastFullReport!;
      expect(r.coreVerified, 2);
      expect(r.tlsOnly, 1);
      expect(r.timedOut, 1);
      expect(r.failed, 4);
      expect(s.fullPhase, SniFullScanPhase.completedWithFailures);
      expect([for (final e in r.errors) e.host], ['c.com', 'd.com', 'g.com']);
      expect(r.errors.first.status, SniScanStatus.timeout);
    });

    test('cancel: job cancelled, rest marked cancelled, no Top 6 from a '
        'partial run, resources released', () async {
      final p = _Gated();
      final s = ctl(p);
      await s.load();
      s.scanAll(['a.com', 'b.com', 'c.com'], settings);
      await settle();
      p.answer('a.com', SniHealth.healthy);
      await settle();
      expect(s.progress.current, 'b.com');
      s.cancel();
      expect(p.cancels, 1);
      expect(s.running, isFalse);
      expect(s.fullPhase, SniFullScanPhase.cancelled);
      expect(s.recordOf('c.com').status, SniScanStatus.cancelled);
      await settle();
      expect(p.active, 0, reason: 'no probe left behind');
      expect(p.asked, ['a.com', 'b.com']);
      final top = s.topSnis();
      expect(top.ranked, isEmpty);
      expect(top.refusal, SniTopRefusal.noFullScan);
    });

    test('a connection taking the core mid-run: phase failed, no Top 6',
        () async {
      var ok = true;
      final p = _Gated();
      final s = ctl(p, allowed: () => ok);
      await s.load();
      s.scanAll(['a.com', 'b.com'], settings);
      await settle();
      ok = false;
      p.answer('a.com', SniHealth.healthy);
      await settle();
      expect(s.running, isFalse);
      expect(s.fullPhase, SniFullScanPhase.failed);
      expect(p.asked, ['a.com']);
      expect(s.topSnis().ranked, isEmpty);
      expect(s.scanAll(['a.com'], settings), isFalse,
          reason: 'never starts while a connection owns the core');
    });

    test('no concurrent scans: Scan All refused while any scan runs; a '
        'restart after cancel never overlaps the old probe', () async {
      final p = _Gated();
      final s = ctl(p);
      await s.load();
      expect(s.scanAll(['a.com', 'b.com'], settings), isTrue);
      expect(s.scanAll(['c.com'], settings), isFalse);
      await settle();
      s.cancel();
      expect(s.scanAll(['c.com', 'd.com'], settings), isTrue);
      await settle();
      expect(p.maxActive, 1);
      p.answer('c.com', SniHealth.healthy);
      await settle();
      p.answer('d.com', SniHealth.healthy);
      await runToEnd(s);
      expect(s.fullPhase, SniFullScanPhase.completed);
      expect(s.lastFullReport!.candidates, ['c.com', 'd.com']);
      expect(s.recordOf('a.com').status, SniScanStatus.cancelled,
          reason: 'the old run\'s late answer never landed');
    });

    test('a deleted candidate mid-run leaves the frozen list; the run still '
        'completes with consistent progress', () async {
      final p = _Gated();
      final s = ctl(p);
      await s.load();
      s.scanAll(['a.com', 'b.com', 'c.com'], settings);
      await settle();
      s.forget('c.com');
      expect(s.progress.total, 2);
      p.answer('a.com', SniHealth.healthy);
      await settle();
      p.answer('b.com', SniHealth.healthy);
      await runToEnd(s);
      expect(p.asked, ['a.com', 'b.com']);
      expect(s.progress.done, s.progress.total);
      expect(s.lastFullReport!.complete, isTrue);
      expect(s.lastFullReport!.candidates, ['a.com', 'b.com']);
    });

    test('old results are reset to queued at start (never shown as new); '
        'run results carry the run id', () async {
      final store = MemorySniResultStore()
        ..data = {
          'a.com': SniScanRecord(
            host: 'a.com',
            status: SniScanStatus.valid,
            method: SniProbeMethod.core,
            latencyMs: 5,
            at: now.subtract(const Duration(hours: 3)),
          ),
        };
      final p = _Gated();
      final s = SniScanController(probe: p, store: store, clock: () => now);
      await s.load();
      expect(s.recordOf('a.com').scanId, isNull);
      s.scanAll(['a.com', 'b.com'], settings);
      expect(s.recordOf('a.com').status, isNot(SniScanStatus.valid));
      await settle();
      p.answer('a.com', SniHealth.timeout);
      await settle();
      p.answer('b.com', SniHealth.healthy);
      await runToEnd(s);
      expect(s.recordOf('a.com').status, SniScanStatus.timeout);
      expect(s.recordOf('a.com').scanId, s.lastFullReport!.runId);
    });

    test('dispose mid-run cancels (no scan outlives the page)', () async {
      final p = _Gated();
      final s = ctl(p);
      await s.load();
      s.scanAll(['a.com', 'b.com'], settings);
      await settle();
      s.dispose();
      expect(p.cancels, 1);
      expect(s.fullPhase, SniFullScanPhase.cancelled);
    });
  });

  group('Select Top 6', () {
    Future<SniScanController> scanned(Map<String, List<_Answer>> script) async {
      final s = ctl(_Scripted(script));
      await s.load();
      s.scanAll(script.keys.toList(), settings);
      await runToEnd(s);
      return s;
    }

    test('six best core-verified by latency; TLS-only / errors never; rank '
        'order kept', () async {
      final s = await scanned({
        'a.com': [_core(300)],
        'b.com': [_tls(5)], // fastest, but TLS-only
        'c.com': [_core(120)],
        'd.com': [_core(90)],
        'e.com': [_bad(SniHealth.timeout)],
        'f.com': [_core(40)],
        'g.com': [_core(200)],
        'h.com': [_bad(SniHealth.blocked)],
        'i.com': [_core(60)],
        'j.com': [_core(500)],
        'k.com': [_bad(SniHealth.handshakeError)],
      });
      final top = s.topSnis();
      expect(top.refusal, isNull);
      expect(top.ranked,
          ['f.com', 'i.com', 'd.com', 'c.com', 'g.com', 'a.com']);
      expect(top.ranked, isNot(contains('b.com')));
      expect(top.ranked, isNot(contains('j.com')), reason: '7th is out');
    });

    test('stability before latency: a retried pass ranks after a clean one',
        () async {
      final s = await scanned({
        'a.com': [_bad(SniHealth.networkError), _core(10)],
        'b.com': [_core(90)],
      });
      expect(s.topSnis().ranked, ['b.com', 'a.com']);
    });

    test('latency ties break deterministically by scan position', () async {
      final s = await scanned({
        'z.com': [_core(50)],
        'a.com': [_core(50)],
        'm.com': [_core(50)],
      });
      expect(s.topSnis().ranked, ['z.com', 'a.com', 'm.com']);
      expect(s.topSnis().ranked, s.topSnis().ranked);
    });

    test('fewer than six verified → only those; zero → refusal', () async {
      final few = await scanned({
        'a.com': [_core(70)],
        'b.com': [_bad(SniHealth.timeout)],
        'c.com': [_core(20)],
      });
      expect(few.topSnis().ranked, ['c.com', 'a.com']);
      final none = await scanned({
        'a.com': [_tls(10)],
        'b.com': [_bad(SniHealth.networkError)],
      });
      expect(none.topSnis().ranked, isEmpty);
      expect(none.topSnis().refusal, SniTopRefusal.noneVerified);
    });

    test('stale (expired) full run is refused', () async {
      final s = await scanned({'a.com': [_core(10)]});
      now = now.add(kSniResultStaleAfter + const Duration(minutes: 1));
      expect(s.topSnis().refusal, SniTopRefusal.stale);
      expect(s.topSnis().ranked, isEmpty);
    });

    test('only this run counts: a later cancelled run blocks Top 6; a name '
        'no longer available is skipped', () async {
      final s = await scanned({'a.com': [_core(10)], 'b.com': [_core(20)]});
      expect(s.topSnis(available: {'b.com'}).ranked, ['b.com']);
      // a second full run is cancelled → no full cycle any more
      final p = _Gated();
      final s2 = ctl(p);
      await s2.load();
      s2.scanAll(['a.com'], settings);
      await settle();
      s2.cancel();
      expect(s2.topSnis().ranked, isEmpty);
    });

    test('applyTopSnis replaces the whole selection in rank order; the '
        'lowest-ranked is the oldest FIFO pick; zero keeps the old one', () {
      final c = CoreSettings()..masqueSnis = ['grok.com', 'chess.com'];
      final ranked = ['github.com', 'npmjs.com', 'yahoo.com', 'tgju.org',
          'scopus.com', 'verizon.com'];
      expect(applyTopSnis(c, ranked), isTrue);
      expect(selectedSnis(c), ranked);
      expect(c.effectiveMasqueSnis, ranked, reason: 'core tries best first');
      expect(c.sniSelectionOrder, ranked.reversed.toList());
      final before = List.of(c.masqueSnis);
      expect(applyTopSnis(c, const []), isFalse);
      expect(c.masqueSnis, before);
    });

    test('rescan recomputes and replaces', () async {
      final s1 = await scanned({'a.com': [_core(10)], 'b.com': [_core(90)]});
      final c = CoreSettings()..customSnis = [];
      for (final h in ['a.com', 'b.com']) {
        addCustomSni(c, h);
      }
      applyTopSnis(c, s1.topSnis().ranked);
      expect(selectedSnis(c), ['a.com', 'b.com']);
      final s2 = await scanned({'a.com': [_bad(SniHealth.timeout)], 'b.com': [_core(90)]});
      applyTopSnis(c, s2.topSnis().ranked);
      expect(selectedSnis(c), ['b.com']);
    });
  });
}
