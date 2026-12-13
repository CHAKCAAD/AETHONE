// SNI Manager 2.0 — the scan runner (L3). A gated fake probe stands in for
// the core so ordering, progress, cancel and stale answers are asserted
// deterministically (no sleeps); the TLS fallback's abort is exercised on
// a real local socket. These tests prove the RUNNER, not that any name
// works on a real network (that needs a device — reported separately).
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/sni_probe.dart';
import 'package:aethone/connection/sni_scan.dart';

class _Gated extends SniProbe {
  final List<String> asked = [];
  final Map<String, Completer<SniProbeResult>> pending = {};
  int active = 0;
  int maxActive = 0;
  int cancels = 0;
  int closed = 0;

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

  void answer(String sni, SniHealth h, {int ms = 40, SniProbeMethod m = SniProbeMethod.core}) {
    pending.remove(sni)!.complete(
          SniProbeResult(sni: sni, health: h, latencyMs: ms, method: m, detail: h.name),
        );
  }

  @override
  void cancelActive() {
    cancels++;
    // like the real probe: the in-flight call ends as cancelled
    for (final e in pending.entries.toList()) {
      pending.remove(e.key);
      e.value.complete(SniProbeResult(sni: e.key, health: SniHealth.cancelled));
    }
  }

  @override
  void close() => closed++;
}

Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Gated probe;
  late SniScanController scan;
  late MemorySniResultStore store;
  final core = CoreSettings();
  var now = DateTime.utc(2026, 12, 13, 12);

  setUp(() async {
    probe = _Gated();
    store = MemorySniResultStore();
    scan = SniScanController(probe: probe, store: store, clock: () => now);
    await scan.load();
  });

  test('1 a single test: queued → testing → result with time', () async {
    final f = scan.testOne('grok.com', core);
    // idle runner: the probe starts at once
    expect(scan.recordOf('grok.com').status, SniScanStatus.testing);
    expect(scan.progress.total, 1);
    await settle();
    expect(scan.recordOf('grok.com').status, SniScanStatus.testing);
    probe.answer('grok.com', SniHealth.healthy, ms: 77);
    await f;
    final r = scan.recordOf('grok.com');
    expect(r.status, SniScanStatus.valid);
    expect(r.latencyMs, 77);
    expect(r.at, now);
    expect(probe.closed, 1, reason: 'identity released after the run');
    expect(store.data['grok.com']?.status, SniScanStatus.valid);
  });

  test('2-3 a group scan of six: one probe at a time, real progress', () async {
    final six = kMasqueSniPresets.take(6).toList();
    final f = scan.scan(six, core);
    for (var i = 0; i < 6; i++) {
      await settle();
      expect(scan.progress.total, 6);
      expect(scan.progress.done, i);
      expect(scan.progress.current, six[i]);
      expect(probe.active, 1);
      probe.answer(six[i], i.isEven ? SniHealth.healthy : SniHealth.blocked);
    }
    await f;
    expect(probe.maxActive, 1);
    expect(probe.asked, six);
    expect(scan.progress.done, 6);
    expect(scan.progress.passed, 3);
    expect(scan.progress.failed, 3);
    expect(scan.running, isFalse);
  });

  test('4-6 timeout, network error (retried once, then kept), core error '
      'stay distinct', () async {
    final f = scan.scan(['a.com', 'b.com', 'c.com'], core);
    await settle();
    probe.answer('a.com', SniHealth.timeout);
    await settle();
    probe.answer('b.com', SniHealth.networkError);
    await settle();
    expect(probe.asked.where((n) => n == 'b.com').length, 2,
        reason: 'one bounded retry after a network error');
    probe.answer('b.com', SniHealth.networkError);
    await settle();
    probe.answer('c.com', SniHealth.error);
    await f;
    expect(scan.recordOf('a.com').status, SniScanStatus.timeout);
    expect(scan.recordOf('b.com').status, SniScanStatus.networkError);
    expect(scan.recordOf('c.com').status, SniScanStatus.coreError);
    expect(scan.progress.timedOut, 1);
    expect(scan.progress.failed, 2);
    expect(probe.asked.where((n) => n == 'b.com').length, 2, reason: 'no endless retry');
  });

  test('a TLS-only pass is «reachable», never «valid»', () async {
    final f = scan.testOne('a.com', core);
    await settle();
    probe.answer('a.com', SniHealth.healthy, m: SniProbeMethod.tls);
    await f;
    expect(scan.recordOf('a.com').status, SniScanStatus.reachable);
  });

  test('7 cancel: the core job is cancelled, finished results stay, the '
      'rest read cancelled, resources released', () async {
    final f = scan.scan(['a.com', 'b.com', 'c.com'], core);
    await settle();
    probe.answer('a.com', SniHealth.healthy);
    await settle();
    expect(scan.progress.current, 'b.com');
    scan.cancel();
    expect(probe.cancels, 1);
    expect(scan.running, isFalse);
    expect(scan.progress.cancelled, isTrue);
    expect(scan.recordOf('a.com').status, SniScanStatus.valid);
    expect(scan.recordOf('b.com').status, SniScanStatus.cancelled);
    expect(scan.recordOf('c.com').status, SniScanStatus.cancelled);
    await f;
    expect(probe.asked, ['a.com', 'b.com'], reason: 'c.com never ran');
    expect(probe.closed, 1);
  });

  test('8 no second job: a test asked during a scan joins it; a name is '
      'never queued twice', () async {
    final f = scan.scan(['a.com', 'b.com'], core);
    await settle();
    final g = scan.testOne('b.com', core); // already queued
    final h = scan.testOne('c.com', core); // joins the run
    expect(scan.progress.total, 3);
    probe.answer('a.com', SniHealth.healthy);
    await settle();
    probe.answer('b.com', SniHealth.healthy);
    await settle();
    probe.answer('c.com', SniHealth.blocked);
    await Future.wait([f, g, h]);
    expect(probe.asked, ['a.com', 'b.com', 'c.com']);
    expect(probe.maxActive, 1);
  });

  test('9 a late answer of a cancelled run never lands in the next run', () async {
    // A probe that ignores cancel (worst case): its late answer must drop.
    final stubborn = _Stubborn();
    final s2 = SniScanController(probe: stubborn, store: MemorySniResultStore(), clock: () => now);
    await s2.load();
    final f1 = s2.scan(['a.com'], core);
    await settle();
    s2.cancel();
    final f2 = s2.scan(['a.com'], core); // new run, same name
    expect(s2.recordOf('a.com').status, SniScanStatus.queued);
    await settle();
    expect(stubborn.calls, 1, reason: 'the new run waits for the old probe to unwind');
    stubborn.first.complete(
        const SniProbeResult(sni: 'a.com', health: SniHealth.healthy, method: SniProbeMethod.core));
    await f1;
    await settle();
    // the stale «healthy» did not land; the new run is testing
    expect(s2.recordOf('a.com').status, SniScanStatus.testing);
    expect(stubborn.calls, 2);
    stubborn.second.complete(
        const SniProbeResult(sni: 'a.com', health: SniHealth.blocked, method: SniProbeMethod.core));
    await f2;
    expect(s2.recordOf('a.com').status, SniScanStatus.blocked);
    expect(stubborn.maxActive, 1);
  });

  test('10 a retest touches one name only', () async {
    final f = scan.scan(['a.com', 'b.com'], core);
    await settle();
    probe.answer('a.com', SniHealth.healthy);
    await settle();
    probe.answer('b.com', SniHealth.blocked);
    await f;
    now = now.add(const Duration(minutes: 5));
    final g = scan.testOne('b.com', core);
    await settle();
    expect(scan.recordOf('a.com').status, SniScanStatus.valid);
    probe.answer('b.com', SniHealth.healthy);
    await g;
    expect(probe.asked, ['a.com', 'b.com', 'b.com']);
    expect(scan.recordOf('b.com').at, now);
  });

  test('invalid names are never sent to the probe', () async {
    await scan.scan(['1.2.3.4', 'https://x.com', ''], core);
    expect(probe.asked, isEmpty);
    expect(scan.running, isFalse);
  });

  test('forget drops a result (deleted/renamed entry); results reload '
      'after a restart', () async {
    final f = scan.testOne('a.com', core);
    await settle();
    probe.answer('a.com', SniHealth.healthy);
    await f;
    final again = SniScanController(probe: _Gated(), store: store, clock: () => now);
    await again.load();
    expect(again.recordOf('a.com').status, SniScanStatus.valid);
    scan.forget('a.com');
    expect(scan.recordOf('a.com').status, SniScanStatus.notTested);
    expect(store.data.containsKey('a.com'), isFalse);
  });

  test('dispose cancels a running scan (no scan outlives the page)', () async {
    final f = scan.scan(['a.com'], core);
    await settle();
    scan.dispose();
    expect(probe.cancels, 1);
    await f;
  });

  group('TLS fallback abort (real socket)', () {
    test('an abort during a silent handshake ends as cancelled at once', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final held = <Socket>[];
      server.listen(held.add); // accepts, never answers
      final abort = Completer<void>();
      final watch = Stopwatch()..start();
      final f = probeTls(
        'example.com',
        '127.0.0.1:${server.port}',
        port: server.port,
        handshakeTimeout: const Duration(seconds: 20),
        abort: abort.future,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      abort.complete();
      final r = await f;
      expect(r.health, SniHealth.cancelled);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      for (final s in held) {
        s.destroy();
      }
      await server.close();
    });
  });
}

class _Stubborn extends SniProbe {
  int calls = 0;
  int active = 0;
  int maxActive = 0;
  final first = Completer<SniProbeResult>();
  final second = Completer<SniProbeResult>();

  @override
  Future<SniProbeResult> probe(String sni, CoreSettings core) async {
    calls++;
    active++;
    if (active > maxActive) maxActive = active;
    try {
      return await (calls == 1 ? first.future : second.future);
    } finally {
      active--;
    }
  }
}
