// SNI Scanner 2.1: the FFI lifecycle of the core probe (identity open,
// verify, cancel, free) and its process-environment gate. A fake
// AetherProbeCoreApi stands in for libaether.so: these tests prove the
// app-side lifecycle, not the native core.

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/aether_ffi.dart';
import 'package:aethone/connection/aether_process_gate.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/sni_probe.dart';

/// A scripted core. Jobs are `running` until the test finishes them.
class FakeCore implements AetherProbeCoreApi {
  int _next = 100;
  final Map<int, AetherReply> _done = {};
  final Set<int> live = {}; // started and not yet freed
  final List<int> openJobs = [];
  final List<int> verifyJobs = [];
  final List<int> cancelled = [];
  final List<int> freed = [];
  final Set<int> identities = {}; // opened in the core and not freed
  final List<int> identityFreed = [];
  int _nextIdentity = 7;

  /// When true, a cancelled verify job finishes at once (api.rs `guard`).
  bool verifyHonoursCancel = true;
  bool pollThrows = false;
  bool verifyStartThrows = false;
  String? pollErrorFor; // 'open' | 'verify'
  void Function()? onVerifyStart;

  bool _isOpen(int id) => openJobs.contains(id);

  @override
  int identityOpenStart(Map<String, Object?> payload) {
    final id = _next++;
    openJobs.add(id);
    live.add(id);
    return id;
  }

  @override
  int verifyStart(int identity, Map<String, Object?> payload) {
    if (verifyStartThrows) {
      throw const AetherFfiException('aether_verify_startFailed', 'boom');
    }
    final id = _next++;
    verifyJobs.add(id);
    live.add(id);
    onVerifyStart?.call();
    return id;
  }

  /// Finishes the identity open: the core keeps a new identity.
  int finishOpen(int job) {
    final ident = _nextIdentity++;
    identities.add(ident);
    _done[job] = AetherReply(true, {
      'state': 'done',
      'result': {'ok': true, 'identity': ident},
    });
    return ident;
  }

  void finishVerify(int job, {bool reachable = true}) {
    _done[job] = AetherReply(true, {
      'state': 'done',
      'result': {'ok': true, 'reachable': reachable},
    });
  }

  @override
  AetherReply jobPoll(int id) {
    if (pollThrows) throw const AetherFfiException('badReply', 'x');
    if (pollErrorFor == 'open' && _isOpen(id) ||
        pollErrorFor == 'verify' && verifyJobs.contains(id)) {
      return AetherReply(false, {'error': 'the core failed'});
    }
    if (!live.contains(id) && !_done.containsKey(id)) {
      return AetherReply(false, {'error': 'there is no job $id'});
    }
    return _done[id] ?? AetherReply(true, {'state': 'running'});
  }

  @override
  bool jobCancel(int id) {
    cancelled.add(id);
    if (verifyJobs.contains(id) && verifyHonoursCancel) {
      _done[id] = AetherReply(true, {
        'state': 'done',
        'result': {'ok': false, 'error': 'cancelled'},
      });
    }
    return true;
  }

  @override
  bool jobFree(int id) {
    freed.add(id);
    live.remove(id);
    return true;
  }

  @override
  bool identityFree(int id) {
    identityFreed.add(id);
    identities.remove(id);
    return true;
  }

  @override
  int coreStart(List<String> args) => throw UnimplementedError();
}

class FakeEnv extends AetherEnvAccess {
  FakeEnv([Map<String, String>? initial]) : vars = {...?initial};
  final Map<String, String> vars;
  final List<String> log = [];
  @override
  String? get(String name) => vars[name];
  @override
  bool set(String name, String value) {
    log.add('set $name=$value');
    vars[name] = value;
    return true;
  }

  @override
  bool unset(String name) {
    log.add('unset $name');
    vars.remove(name);
    return true;
  }
}

class Harness {
  Harness({
    Duration identityTimeout = const Duration(seconds: 5),
    Duration cancelGrace = const Duration(milliseconds: 150),
    Duration coreWait = const Duration(seconds: 2),
    Map<String, String>? env,
  }) : env = FakeEnv(env),
       gate = AetherProcessGate(
         coreWaitBudget: coreWait,
         probeWaitBudget: const Duration(milliseconds: 100),
       ) {
    probe = PlatformSniProbe(
      coreAllowed: () => allowed,
      coreFactory: () => core,
      filesDir: () async => '/nonexistent-aethone-test',
      fileExists: (_) async => true,
      env: this.env,
      gate: gate,
      pollInterval: const Duration(milliseconds: 5),
      identityTimeout: identityTimeout,
      cancelGrace: cancelGrace,
      tlsProbe: (sni, peer, abort) async {
        tlsCalls.add(sni);
        return SniProbeResult(
          sni: sni,
          health: SniHealth.healthy,
          latencyMs: 1,
          method: SniProbeMethod.tls,
        );
      },
    );
  }

  final FakeCore core = FakeCore();
  final FakeEnv env;
  final AetherProcessGate gate;
  late final PlatformSniProbe probe;
  bool allowed = true;
  final List<String> tlsCalls = [];

  Future<void> until(bool Function() ok, {int maxMs = 2000}) async {
    final end = DateTime.now().add(Duration(milliseconds: maxMs));
    while (!ok()) {
      if (DateTime.now().isAfter(end)) fail('condition not met in ${maxMs}ms');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  /// Every job freed; every identity freed (after close()).
  void expectNoLeak() {
    expect(core.live, isEmpty, reason: 'jobs not freed');
    probe.close();
    expect(core.identities, isEmpty, reason: 'identities not freed');
  }
}

final CoreSettings _settings = CoreSettings();

void main() {
  group('A. identity open and FFI lifecycle', () {
    test('cancel before the identity open: no FFI job at all', () async {
      final h = Harness();
      final f = h.probe.probe('chatgpt.com', _settings);
      h.probe.cancelActive(); // before the first await resumes
      final r = await f;
      expect(r.health, SniHealth.cancelled);
      expect(h.core.openJobs, isEmpty);
      expect(h.core.verifyJobs, isEmpty);
      expect(h.tlsCalls, isEmpty);
      expect(h.gate.isFree, isTrue);
      h.expectNoLeak();
    });

    test('cancel while waiting for the identity: fast, job cancelled, the '
        'late identity is freed, no verify', () async {
      final h = Harness();
      final f = h.probe.probe('chatgpt.com', _settings);
      await h.until(() => h.core.openJobs.isNotEmpty);
      final job = h.core.openJobs.single;
      expect(h.probe.debugActiveJob, job); // reachable by cancelActive
      final watch = Stopwatch()..start();
      h.probe.cancelActive();
      final r = await f;
      expect(r.health, SniHealth.cancelled);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(h.core.cancelled, contains(job));
      // The open ignores cancel natively: a reaper drains it, holding the
      // gate (that job may still read the environment).
      expect(h.probe.debugReaper, isNotNull);
      expect(h.gate.isFree, isFalse);
      final ident = h.core.finishOpen(job); // the late answer
      await h.probe.debugReaper;
      expect(h.core.identityFreed, contains(ident));
      expect(h.core.freed, contains(job));
      expect(h.core.verifyJobs, isEmpty);
      expect(h.gate.isFree, isTrue);
      h.expectNoLeak();
    });

    test('cancel at the moment the identity becomes ready: never used, '
        'freed', () async {
      final h = Harness();
      final f = h.probe.probe('chatgpt.com', _settings);
      await h.until(() => h.core.openJobs.isNotEmpty);
      final job = h.core.openJobs.single;
      final ident = h.core.finishOpen(job);
      h.probe.cancelActive(); // same turn as the reply
      final r = await f;
      expect(r.health, SniHealth.cancelled);
      expect(h.core.identityFreed, contains(ident));
      expect(h.core.verifyJobs, isEmpty);
      expect(h.core.freed, contains(job));
      expect(h.gate.isFree, isTrue);
      h.expectNoLeak();
    });

    test('identity open timeout: job reaped and freed, gate released, TLS '
        'fallback answers', () async {
      final h = Harness(
        identityTimeout: const Duration(milliseconds: 60),
        cancelGrace: const Duration(milliseconds: 40),
      );
      final r = await h.probe.probe('chatgpt.com', _settings);
      expect(r.method, SniProbeMethod.tls);
      expect(h.tlsCalls, ['chatgpt.com']);
      final job = h.core.openJobs.single;
      await h.probe.debugReaper;
      expect(h.core.freed, contains(job));
      expect(h.core.verifyJobs, isEmpty);
      expect(h.gate.isFree, isTrue);
      h.expectNoLeak();
    });

    test(
      'a failed identity poll frees the job and falls back to TLS',
      () async {
        final h = Harness()..core.pollErrorFor = 'open';
        final r = await h.probe.probe('chatgpt.com', _settings);
        expect(r.method, SniProbeMethod.tls);
        expect(h.core.freed, contains(h.core.openJobs.single));
        expect(h.gate.isFree, isTrue);
        h.expectNoLeak();
      },
    );

    test('a throwing jobPoll (bad reply) frees the job too', () async {
      final h = Harness()..core.pollThrows = true;
      final r = await h.probe.probe('chatgpt.com', _settings);
      expect(r.method, SniProbeMethod.tls);
      expect(h.core.freed, contains(h.core.openJobs.single));
      expect(h.gate.isFree, isTrue);
      h.expectNoLeak();
    });

    test(
      'verify success: result read, both jobs freed, env restored',
      () async {
        final h = Harness(env: {'AETHER_MASQUE_SNI': 'before.example'});
        h.core.onVerifyStart = () {
          expect(h.env.vars['AETHER_MASQUE_SNI'], 'grok.com');
          expect(h.env.vars['AETHER_MASQUE_HTTP2'], '1');
        };
        final f = h.probe.probe('grok.com', _settings);
        await h.until(() => h.core.openJobs.isNotEmpty);
        h.core.finishOpen(h.core.openJobs.single);
        await h.until(() => h.core.verifyJobs.isNotEmpty);
        h.core.finishVerify(h.core.verifyJobs.single);
        final r = await f;
        expect(r.health, SniHealth.healthy);
        expect(r.method, SniProbeMethod.core);
        expect(
          h.core.freed,
          containsAll([h.core.openJobs.single, h.core.verifyJobs.single]),
        );
        expect(h.env.vars, {'AETHER_MASQUE_SNI': 'before.example'});
        expect(h.gate.isFree, isTrue);
        h.expectNoLeak();
      },
    );

    test('cancel during verify: jobCancel, drained, freed, env restored, '
        'a late reply is ignored', () async {
      final h = Harness();
      final f = h.probe.probe('grok.com', _settings);
      await h.until(() => h.core.openJobs.isNotEmpty);
      h.core.finishOpen(h.core.openJobs.single);
      await h.until(() => h.core.verifyJobs.isNotEmpty);
      final v = h.core.verifyJobs.single;
      h.probe.cancelActive();
      h.core.finishVerify(v); // a late success must not count
      final r = await f;
      expect(r.health, SniHealth.cancelled);
      expect(h.core.cancelled, contains(v));
      expect(h.core.freed, contains(v));
      expect(h.env.vars, isEmpty);
      expect(h.gate.isFree, isTrue);
      h.expectNoLeak();
    });

    test(
      'verify timeout cancels and frees the job and restores the env',
      () async {
        final h = Harness();
        // verifyTimeout clamps to ≥5 s: drive time with a short-lived probe
        // by finishing the identity and never the verify.
        final probe = PlatformSniProbe(
          coreAllowed: () => true,
          coreFactory: () => h.core,
          filesDir: () async => '/nonexistent-aethone-test',
          fileExists: (_) async => true,
          env: h.env,
          gate: h.gate,
          pollInterval: const Duration(milliseconds: 50),
          verifyTimeout: kSniVerifyTimeoutMin,
          cancelGrace: const Duration(milliseconds: 50),
        );
        final f = probe.probe('grok.com', _settings);
        await h.until(() => h.core.openJobs.isNotEmpty);
        h.core.finishOpen(h.core.openJobs.single);
        final r = await f;
        expect(r.health, SniHealth.timeout);
        final v = h.core.verifyJobs.single;
        expect(h.core.cancelled, contains(v));
        expect(h.core.freed, contains(v));
        expect(h.env.vars, isEmpty);
        expect(h.gate.isFree, isTrue);
        probe.close();
        expect(h.core.identities, isEmpty);
        expect(h.core.live, isEmpty);
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );

    test(
      'a throwing verifyStart: error result, env restored, gate free',
      () async {
        final h = Harness()..core.verifyStartThrows = true;
        final f = h.probe.probe('grok.com', _settings);
        await h.until(() => h.core.openJobs.isNotEmpty);
        h.core.finishOpen(h.core.openJobs.single);
        final r = await f;
        expect(r.health, SniHealth.error);
        expect(h.env.vars, isEmpty);
        expect(h.gate.isFree, isTrue);
        h.expectNoLeak();
      },
    );

    test('a verify poll error reads error, frees the job', () async {
      final h = Harness()..core.pollErrorFor = 'verify';
      final f = h.probe.probe('grok.com', _settings);
      await h.until(() => h.core.openJobs.isNotEmpty);
      h.core.finishOpen(h.core.openJobs.single);
      final r = await f;
      expect(r.health, SniHealth.error);
      expect(h.core.freed, contains(h.core.verifyJobs.single));
      h.expectNoLeak();
    });

    test('job ids are never shared between two probes', () async {
      final h = Harness();
      for (final name in ['a.example.com', 'b.example.com']) {
        final f = h.probe.probe(name, _settings);
        if (h.core.identities.isEmpty) {
          await h.until(() => h.core.openJobs.isNotEmpty);
          h.core.finishOpen(h.core.openJobs.single);
        }
        final before = h.core.verifyJobs.length;
        await h.until(() => h.core.verifyJobs.length > before);
        h.core.finishVerify(h.core.verifyJobs.last);
        await f;
        expect(h.probe.debugActiveJob, isNull);
      }
      expect(h.core.verifyJobs.toSet().length, 2);
      expect(h.core.openJobs.length, 1); // the identity is reused in a run
      h.expectNoLeak();
    });
  });

  group('B. environment gate and the connect path', () {
    test('VPN not disconnected: refused with no FFI call and no TLS', () async {
      final h = Harness()..allowed = false;
      final r = await h.probe.probe('grok.com', _settings);
      expect(r.health, SniHealth.cancelled);
      expect(r.detail, kSniProbeRefusedDetail);
      expect(h.core.openJobs, isEmpty);
      expect(h.tlsCalls, isEmpty);
    });

    test('a core holding the gate refuses the probe (no FFI)', () async {
      final h = Harness();
      final lease = await h.gate.acquireForCore();
      final r = await h.probe.probe('grok.com', _settings);
      expect(r.detail, kSniProbeRefusedDetail);
      expect(h.core.openJobs, isEmpty);
      lease.release();
      expect(h.gate.isFree, isTrue);
    });

    test('connect during the identity open: probe cancelled, connect gets '
        'the gate only after the open job is drained', () async {
      final h = Harness();
      final f = h.probe.probe('grok.com', _settings);
      await h.until(() => h.core.openJobs.isNotEmpty);
      AetherGateLease? coreLease;
      final c = h.gate.acquireForCore().then((l) => coreLease = l);
      final r = await f;
      expect(r.health, SniHealth.cancelled);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(coreLease, isNull); // the open job still runs
      h.core.finishOpen(h.core.openJobs.single);
      await c;
      expect(coreLease!.isCurrent, isTrue);
      expect(coreLease!.forced, isFalse);
      expect(h.core.verifyJobs, isEmpty);
      expect(h.core.live, isEmpty);
      coreLease!.release();
      h.expectNoLeak();
    });

    test('connect during verify: verify cancelled, env restored BEFORE the '
        'connect owns it, and the connect\'s env is never touched', () async {
      final h = Harness(env: {'AETHER_LOG_LEVEL': 'info'});
      final f = h.probe.probe('grok.com', _settings);
      await h.until(() => h.core.openJobs.isNotEmpty);
      h.core.finishOpen(h.core.openJobs.single);
      await h.until(() => h.core.verifyJobs.isNotEmpty);
      final lease = await h.gate.acquireForCore();
      // At grant time the probe has unwound completely.
      expect(h.env.vars, {'AETHER_LOG_LEVEL': 'info'});
      expect(h.core.live, isEmpty);
      // The connect clears and sets its own environment.
      h.env.vars
        ..clear()
        ..['AETHER_MASQUE_SNI'] = 'connect.example';
      final r = await f;
      expect(r.health, SniHealth.cancelled);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(h.env.vars, {'AETHER_MASQUE_SNI': 'connect.example'});
      lease.release();
      h.expectNoLeak();
    });

    test(
      'a probe stuck past the core budget is taken over; its late '
      'finally neither restores the env nor releases the core gate',
      () async {
        final h = Harness(
          coreWait: const Duration(milliseconds: 80),
          cancelGrace: const Duration(milliseconds: 400),
        )..core.verifyHonoursCancel = false; // a job that will not stop
        final f = h.probe.probe('grok.com', _settings);
        await h.until(() => h.core.openJobs.isNotEmpty);
        h.core.finishOpen(h.core.openJobs.single);
        await h.until(() => h.core.verifyJobs.isNotEmpty);
        final lease = await h.gate.acquireForCore();
        expect(lease.forced, isTrue);
        h.env.vars
          ..clear()
          ..['AETHER_MASQUE_SNI'] = 'connect.example';
        final r = await f; // the probe's cancel grace ends now
        expect(r.health, SniHealth.cancelled);
        expect(h.env.vars, {'AETHER_MASQUE_SNI': 'connect.example'});
        expect(lease.isCurrent, isTrue); // the old finally did not release it
        lease.release();
        expect(h.core.live, isEmpty); // the stuck job was still freed
        h.expectNoLeak();
      },
    );

    test('several connect requests never overlap', () async {
      final gate = AetherProcessGate();
      final order = <String>[];
      Future<void> connect(String name) async {
        final l = await gate.acquireForCore();
        order.add('$name+');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        order.add('$name-');
        l.release();
      }

      await Future.wait([connect('a'), connect('b'), connect('c')]);
      expect(order, ['a+', 'a-', 'b+', 'b-', 'c+', 'c-']);
      expect(gate.isFree, isTrue);
    });

    test('no lock survives an error, a timeout, a cancel or close()', () async {
      final h = Harness()..core.verifyStartThrows = true;
      final f = h.probe.probe('grok.com', _settings);
      await h.until(() => h.core.openJobs.isNotEmpty);
      h.core.finishOpen(h.core.openJobs.single);
      await f;
      expect(h.gate.isFree, isTrue);
      h.core.verifyStartThrows = false;
      final g = h.probe.probe('grok.com', _settings);
      await h.until(() => h.core.verifyJobs.isNotEmpty);
      h.probe.cancelActive();
      await g;
      expect(h.gate.isFree, isTrue);
      h.probe.close();
      expect(h.gate.isFree, isTrue);
      h.expectNoLeak();
    });
  });

  group('gate unit rules', () {
    test('a stale lease release never frees a newer holder', () async {
      final gate = AetherProcessGate();
      final a = (await gate.acquireForProbe())!;
      a.release();
      final b = await gate.acquireForCore();
      a.release(); // again — a no-op
      expect(b.isCurrent, isTrue);
      expect(gate.holder, same(b));
      b.release();
    });

    test('a probe is preempted once and queued probes are refused when a '
        'core arrives', () async {
      final gate = AetherProcessGate();
      var preempts = 0;
      final p = (await gate.acquireForProbe(onPreempt: () => preempts++))!;
      final queued = gate.acquireForProbe();
      final core = gate.acquireForCore();
      expect(await queued, isNull);
      expect(preempts, 1);
      p.release();
      final c = await core;
      expect(c.owner, AetherGateOwner.core);
      expect(await gate.acquireForProbe(), isNull); // core holds it
      c.release();
      expect(preempts, 1);
    });
  });
}
