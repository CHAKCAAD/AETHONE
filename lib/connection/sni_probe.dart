/// v1.1 — the MASQUE SNI health test (owner round: censors started blocking
/// masque-h2 for some server names, the core default www.cloudflare.com
/// among them).
///
/// Two methods, the first one that can run wins:
///
///  1. CORE (preferred, Android/desktop builds with the embedded core, only
///     while NO tunnel runs): the pinned core's own library API (ffi.rs) —
///     `aether_identity_open` on the SAVED masque identity
///     (`<filesDir>/aether/warp-masque.toml`; never registers a new one),
///     then `aether_verify_start` against the last working gateway (or
///     162.159.198.1:443) with `AETHER_MASQUE_SNI=<name>` +
///     `AETHER_MASQUE_HTTP2=1` planted in the process environment (the
///     core reads both per call: quic.rs masque_sni(), masque_h2::enabled()).
///     That is the core's own quick gateway check — the real masque-h2
///     path: Chrome-fingerprint TLS with that SNI (+ the user's fragment
///     settings, mirrored), the h2 CONNECT-IP request, the pinned gateway
///     certificate and the data-plane check. Only the planted variables
///     are removed afterwards.
///  2. TLS (fallback — no saved identity yet, a tunnel is up, or no
///     embedded core): a plain TLS handshake over TCP to the same gateway
///     on :443 with that SNI and ALPN h2. A DPI that blocks the name resets
///     or black-holes it; a completed handshake reads healthy. It does not
///     prove the CONNECT-IP step and its ClientHello is Dart's, not the
///     core's Chrome one — the UI says which method produced each result.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'aether_env.dart';
import 'aether_ffi.dart';
import 'aether_process_gate.dart';
import 'core_settings.dart';

/// The outcome of one probe. [healthy] means the probe's own criterion
/// passed — for [SniProbeMethod.core] the core's gateway verification, for
/// [SniProbeMethod.tls] only a completed TLS handshake (reachability; see
/// the library doc). [networkError] = the gateway/network itself could not
/// be reached (says nothing about the name); [error] = the core reported
/// an error; [cancelled] = the user cancelled while this name ran.
enum SniHealth {
  untested,
  testing,
  healthy,
  blocked,
  timeout,
  error,
  networkError,

  /// SNI Scanner 2.1: the TLS fallback's handshake failed for a reason
  /// that does not prove a block (an alert, a protocol error, unknown).
  handshakeError,
  cancelled,
}

enum SniProbeMethod { core, tls }

@immutable
class SniProbeResult {
  const SniProbeResult({
    required this.sni,
    required this.health,
    this.latencyMs,
    this.method,
    this.detail,
  });

  final String sni;
  final SniHealth health;
  final int? latencyMs;
  final SniProbeMethod? method;

  /// A short technical reason (logs/tests; the UI shows [health]).
  final String? detail;
}

/// The Cloudflare MASQUE edge the test dials when no last working gateway
/// is saved (the WARP MASQUE range, 162.159.198.0/24).
const String kSniProbeFallbackPeer = '162.159.198.1:443';

/// The gateway a test dials, read from the core's own last-connection file
/// (`<config>-masque-lastconn.toml`, lastconn.rs: `peer = "ip:port"`,
/// `carrier = "masque-h2|masque-h3"`). HTTP/2 always rides TCP :443, so an
/// HTTP/3 gateway keeps its address with port 443.
String sniProbePeerFrom(String? lastconnToml) {
  if (lastconnToml == null) return kSniProbeFallbackPeer;
  String? field(String name) {
    final m = RegExp(
      '^\\s*$name\\s*=\\s*"([^"]*)"',
      multiLine: true,
    ).firstMatch(lastconnToml);
    return m?.group(1)?.trim();
  }

  final peer = field('peer');
  if (peer == null || !isValidPeer(peer)) return kSniProbeFallbackPeer;
  if (field('carrier') == 'masque-h2') return peer;
  final host = peer.substring(0, peer.lastIndexOf(':'));
  return '$host:443';
}

/// One probe of one name.
abstract class SniProbe {
  Future<SniProbeResult> probe(String sni, CoreSettings core);

  /// Releases whatever the probe holds (the opened identity).
  void close() {}

  /// Aborts the probe in flight (if any) as fast as the method allows: the
  /// core path calls `aether_job_cancel` on the running verify job, the TLS
  /// path destroys its socket. The aborted [probe] completes with
  /// [SniHealth.cancelled].
  void cancelActive() {}
}

/// The supported range of one verify attempt (the core's verify has no
/// timeout of its own on this API; the app bounds it).
const Duration kSniVerifyTimeoutMin = Duration(seconds: 5);
const Duration kSniVerifyTimeoutMax = Duration(seconds: 30);
const Duration kSniVerifyTimeoutDefault = Duration(seconds: 15);

/// True for an error text that means the network/gateway path is down
/// (not a verdict on the name).
bool sniLooksLikeNetworkError(String text) {
  final t = text.toLowerCase();
  return t.contains('network is unreachable') ||
      t.contains('no route to host') ||
      t.contains('network is down') ||
      t.contains('failed host lookup') ||
      t.contains('connection refused') ||
      t.contains('errno = 101') ||
      t.contains('errno = 113') ||
      t.contains('errno = 111');
}

/// Process-environment access the probe uses for its plants (a seam: the
/// tests substitute an in-memory environment). Production drives the
/// native environment the in-process core reads (`aether_env.dart`).
class AetherEnvAccess {
  const AetherEnvAccess();
  String? get(String name) => aetherEnvVar(name);
  bool set(String name, String value) => setAetherEnvVar(name, value);
  bool unset(String name) => unsetAetherEnvVar(name);
}

/// Detail text of a probe that did not run because a connection owns the
/// core (VPN state is not `disconnected`, or a connect holds the gate).
const String kSniProbeRefusedDetail = 'refused: a connection owns the core';

/// The production probe: CORE first, TLS fallback (see the library doc).
///
/// SNI Scanner 2.1 lifecycle (every FFI job is owned and released):
///  * no probe of any method runs unless [coreAllowed] (VPN disconnected);
///    it is re-checked before the identity open, before the plants and
///    before `verifyStart`;
///  * the core path holds [AetherProcessGate] from before
///    `aether_identity_open` until the verify job is `done` (or the bounded
///    [cancelGrace] after a cancel) and the plants are restored. A connect
///    preempts it through the gate (its `onPreempt` is [cancelActive]);
///  * the identity-open job and the verify job are both [_activeJob], so
///    [cancelActive] reaches both (`aether_job_cancel`). The waits are
///    raced against the abort signal, so a cancel is seen at once and not
///    after a sleep;
///  * `aether_job_free` runs on every road. The identity-open job ignores
///    cancellation natively (ffi.rs `spawn_job(move |_| …)`). A cancelled
///    or timed-out open is therefore handed to a bounded reaper that frees
///    the identity it yields and then the job. The probe keeps the gate
///    until the reaper is done, because that job may read the environment;
///  * a result that lands after the abort is never used: an identity is
///    freed, and no verify starts.
class PlatformSniProbe extends SniProbe {
  PlatformSniProbe({
    required this.coreAllowed,
    Duration verifyTimeout = kSniVerifyTimeoutDefault,
    this.coreFactory,
    Future<String?> Function()? filesDir,
    this.fileExists,
    this.env = const AetherEnvAccess(),
    AetherProcessGate? gate,
    this.pollInterval = const Duration(milliseconds: 100),
    this.identityTimeout = const Duration(seconds: 20),
    this.cancelGrace = const Duration(seconds: 3),
    this.tlsProbe,
  }) : verifyTimeout = verifyTimeout < kSniVerifyTimeoutMin
           ? kSniVerifyTimeoutMin
           : (verifyTimeout > kSniVerifyTimeoutMax
                 ? kSniVerifyTimeoutMax
                 : verifyTimeout),
       _filesDirLoader = filesDir,
       _gateOverride = gate;

  /// One verify attempt's bound, clamped to the supported range.
  final Duration verifyTimeout;

  /// True only while no tunnel runs or starts (the store is disconnected):
  /// the planted variables must never reach a live core.
  final bool Function() coreAllowed;

  /// The job poll cadence (the pinned FFI has no event callback).
  final Duration pollInterval;

  /// The identity open's bound (a saved identity loads from a file; an
  /// expiring MASQUE certificate is refreshed over the network).
  final Duration identityTimeout;

  /// How long a cancelled job gets to reach `done` before it is freed
  /// anyway (verify honours cancel at once: api.rs `guard`, biased select).
  final Duration cancelGrace;

  /// Test seams (production: the embedded core, the files on disk, the
  /// native environment, the real TLS fallback).
  final AetherProbeCoreApi Function()? coreFactory;
  final Future<String?> Function()? _filesDirLoader;
  final Future<bool> Function(String path)? fileExists;
  final AetherEnvAccess env;
  final AetherProcessGate? _gateOverride;
  final Future<SniProbeResult> Function(
    String sni,
    String peer,
    Future<void> abort,
  )?
  tlsProbe;

  AetherProcessGate get _gate => _gateOverride ?? AetherProcessGate.instance;

  static const MethodChannel _channel = MethodChannel('aethone/engine');

  String? _filesDir;
  bool _pathsTried = false;
  AetherProbeCoreApi? _core;
  int? _identity;
  bool _coreUnavailable = false;

  /// The FFI job in flight (identity open OR verify) and the abort signal
  /// of the probe in flight (both paths) — see [cancelActive].
  int? _activeJob;
  Completer<void>? _abort;

  /// A bounded reaper still draining a cancelled/timed-out identity open.
  Future<void>? _reaper;

  /// Test/diagnostic view.
  @visibleForTesting
  int? get debugActiveJob => _activeJob;
  @visibleForTesting
  int? get debugIdentity => _identity;
  @visibleForTesting
  Future<void>? get debugReaper => _reaper;

  Future<String?> _files() async {
    if (_pathsTried) return _filesDir;
    _pathsTried = true;
    final loader = _filesDirLoader;
    if (loader != null) {
      try {
        _filesDir = await loader();
      } catch (_) {
        _filesDir = null;
      }
      return _filesDir;
    }
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('paths');
      final dir = raw?['filesDir'] as String?;
      _filesDir = (dir == null || dir.isEmpty) ? null : dir;
    } catch (_) {
      _filesDir = null; // no platform bridge (tests) — TLS only
    }
    return _filesDir;
  }

  Future<bool> _exists(String path) async {
    final f = fileExists;
    if (f != null) return f(path);
    try {
      return await File(path).exists();
    } catch (_) {
      return false;
    }
  }

  Future<String> _peer() async {
    final dir = await _files();
    if (dir == null) return kSniProbeFallbackPeer;
    try {
      final f = File('$dir/aether/warp-masque-lastconn.toml');
      if (await f.exists()) return sniProbePeerFrom(await f.readAsString());
    } catch (_) {}
    return kSniProbeFallbackPeer;
  }

  @override
  Future<SniProbeResult> probe(String sni, CoreSettings core) async {
    final name = normalizeSni(sni);
    final abort = _abort = Completer<void>();
    try {
      if (!coreAllowed()) return _refused(name);
      final peer = await _peer();
      if (abort.isCompleted) return _cancelledResult(name, null);
      if (!coreAllowed()) return _refused(name);
      if (!_coreUnavailable) {
        final viaCore = await _probeCore(name, peer, core, abort);
        if (viaCore != null) return viaCore;
      }
      if (abort.isCompleted) return _cancelledResult(name, null);
      // The fallback follows the same VPN policy: never beside a tunnel.
      if (!coreAllowed()) return _refused(name);
      final tls = tlsProbe;
      if (tls != null) return await tls(name, peer, abort.future);
      return await probeTls(name, peer, abort: abort.future);
    } finally {
      if (identical(_abort, abort)) _abort = null;
    }
  }

  @override
  void cancelActive() {
    final a = _abort;
    if (a != null && !a.isCompleted) a.complete();
    final job = _activeJob;
    if (job != null) {
      try {
        _core?.jobCancel(job); // cooperative cancel (ffi.rs aether_job_cancel)
      } catch (_) {}
    }
  }

  static SniProbeResult _cancelledResult(String sni, SniProbeMethod? m) =>
      SniProbeResult(
        sni: sni,
        health: SniHealth.cancelled,
        method: m,
        detail: 'cancelled',
      );

  static SniProbeResult _refused(String sni) => SniProbeResult(
    sni: sni,
    health: SniHealth.cancelled,
    detail: kSniProbeRefusedDetail,
  );

  /// Waits [pollInterval], or less when [abort] completes first.
  Future<void> _tick(Completer<void> abort) =>
      Future.any<void>([Future<void>.delayed(pollInterval), abort.future]);

  /// After `jobCancel`: polls until the job is `done` or [cancelGrace]
  /// runs out. Returns the last reply (null when unreadable/not done).
  Future<AetherReply?> _drain(
    AetherProbeCoreApi core,
    int job, {
    Duration? budget,
  }) async {
    final deadline = DateTime.now().add(budget ?? cancelGrace);
    while (true) {
      try {
        final r = core.jobPoll(job);
        if (!r.ok || r.body['state'] == 'done') return r;
      } catch (_) {
        return null;
      }
      if (!DateTime.now().isBefore(deadline)) return null;
      await Future<void>.delayed(pollInterval);
    }
  }

  void _free(AetherProbeCoreApi core, int job) {
    try {
      core.jobFree(job);
    } catch (_) {}
  }

  void _freeIdentity(AetherProbeCoreApi core, int id) {
    try {
      core.identityFree(id);
    } catch (_) {}
  }

  static int? _identityOf(AetherReply? r) {
    if (r == null || !r.ok || r.body['state'] != 'done') return null;
    final result = r.body['result'];
    if (result is Map && result['ok'] == true && result['identity'] is int) {
      return result['identity'] as int;
    }
    return null;
  }

  /// null = the core path cannot run here (→ the TLS fallback).
  Future<SniProbeResult?> _probeCore(
    String sni,
    String peer,
    CoreSettings settings,
    Completer<void> abort,
  ) async {
    final dir = await _files();
    if (dir == null) return null;
    if (!await _exists('$dir/aether/warp-masque.toml')) return null;
    try {
      final factory = coreFactory;
      _core ??= factory == null ? AetherCore.open() : factory();
    } on AetherFfiException {
      _coreUnavailable = true;
      return null;
    }
    final core = _core!;
    if (abort.isCompleted) return _cancelledResult(sni, SniProbeMethod.core);
    if (!coreAllowed()) return _refused(sni);

    // A previous identity open may still be draining: it owns the gate.
    final previous = _reaper;
    if (previous != null) {
      await Future.any<void>([previous, abort.future]);
      if (abort.isCompleted) return _cancelledResult(sni, SniProbeMethod.core);
    }

    final lease = await _gate.acquireForProbe(onPreempt: cancelActive);
    if (lease == null) return _refused(sni); // a connect owns the core
    var keepLease = false;
    final planted = <String, String?>{}; // name → value before the plant
    int? job;
    try {
      if (abort.isCompleted) return _cancelledResult(sni, SniProbeMethod.core);
      if (!coreAllowed()) return _refused(sni);

      var identity = _identity;
      if (identity == null) {
        final opened = await _openIdentity(
          core,
          '$dir/aether/warp.toml',
          abort,
        );
        if (opened.reaper != null) {
          // The open job outlives this probe; the gate stays held until the
          // reaper has freed it (the job may still read the environment).
          keepLease = true;
          _reaper = opened.reaper!.whenComplete(() {
            lease.release();
            _reaper = null;
          });
        }
        if (opened.cancelled) {
          return _cancelledResult(sni, SniProbeMethod.core);
        }
        identity = opened.identity;
        if (identity == null) return null; // → TLS fallback
        _identity = identity;
      }

      if (abort.isCompleted) return _cancelledResult(sni, SniProbeMethod.core);
      if (!coreAllowed() || !lease.isCurrent) return _refused(sni);

      // Plant exactly what this check needs; mirror the user's fragment +
      // fingerprint choices so the test sees the ClientHello a connect
      // sends. The value each name had before is kept: the restore puts
      // back exactly that (owned names only).
      final wanted = <String, String>{
        'AETHER_MASQUE_SNI': sni,
        'AETHER_MASQUE_HTTP2': '1',
      };
      if (settings.fragmentPreset != FragmentPreset.off) {
        wanted['AETHER_MASQUE_H2_FRAGMENT'] = '1';
        final f = settings.effectiveFragment;
        if (f.size.isNotEmpty) {
          wanted['AETHER_MASQUE_H2_FRAGMENT_SIZE'] = f.size;
        }
        if (f.delay.isNotEmpty) {
          wanted['AETHER_MASQUE_H2_FRAGMENT_DELAY'] = f.delay;
        }
      }
      // Pro mode — the whole TLS fingerprint lab (the v1.1 «fuller
      // Chrome» switch is its brotli + ALPS «new» subset, same two vars).
      wanted.addAll(settings.pro.tlsEnv);
      for (final e in wanted.entries) {
        planted[e.key] = env.get(e.key);
        if (!env.set(e.key, e.value)) {
          _coreUnavailable = true; // no setenv here (Windows) — TLS only
          return null;
        }
      }
      if (abort.isCompleted) return _cancelledResult(sni, SniProbeMethod.core);
      if (!coreAllowed()) return _refused(sni);

      final watch = Stopwatch()..start();
      job = core.verifyStart(identity, {'peer': peer, 'transport': 'masque'});
      _activeJob = job;
      final deadline = DateTime.now().add(verifyTimeout);
      // The pinned core's FFI has no progress/event callback: a job is
      // read with aether_job_poll, bounded by the deadline, and only while
      // a user-started test runs.
      while (DateTime.now().isBefore(deadline)) {
        await _tick(abort);
        if (abort.isCompleted) {
          try {
            core.jobCancel(job);
          } catch (_) {}
          await _drain(core, job); // the core stops reading the env
          return _cancelledResult(sni, SniProbeMethod.core);
        }
        final reply = core.jobPoll(job);
        if (!reply.ok) {
          final why = reply.error ?? '';
          return SniProbeResult(
            sni: sni,
            health: sniLooksLikeNetworkError(why)
                ? SniHealth.networkError
                : SniHealth.error,
            method: SniProbeMethod.core,
            detail: reply.error,
          );
        }
        if (reply.body['state'] != 'done') continue;
        final result = reply.body['result'];
        final ms = watch.elapsedMilliseconds;
        if (result is Map && result['ok'] == true) {
          final reachable = result['reachable'] == true;
          return SniProbeResult(
            sni: sni,
            health: reachable ? SniHealth.healthy : SniHealth.blocked,
            latencyMs: reachable ? ms : null,
            method: SniProbeMethod.core,
            detail: 'verify $peer',
          );
        }
        final why = result is Map ? '${result['error']}' : '$result';
        return SniProbeResult(
          sni: sni,
          health: sniLooksLikeNetworkError(why)
              ? SniHealth.networkError
              : SniHealth.error,
          method: SniProbeMethod.core,
          detail: why,
        );
      }
      try {
        core.jobCancel(job);
      } catch (_) {}
      await _drain(core, job);
      return SniProbeResult(
        sni: sni,
        health: SniHealth.timeout,
        method: SniProbeMethod.core,
        detail: 'verify $peer: no answer in ${verifyTimeout.inSeconds} s',
      );
    } on AetherFfiException catch (e) {
      return SniProbeResult(
        sni: sni,
        health: SniHealth.error,
        method: SniProbeMethod.core,
        detail: '$e',
      );
    } finally {
      if (job != null) {
        if (_activeJob == job) _activeJob = null;
        _free(core, job);
      }
      // Restore ONLY the names this probe planted, and only while it still
      // owns the gate. A connect that took the gate over owns the
      // environment now (it cleared and re-set it); an old probe's finally
      // must never undo that.
      if (lease.isCurrent) {
        for (final e in planted.entries) {
          final before = e.value;
          if (before == null) {
            env.unset(e.key);
          } else {
            env.set(e.key, before);
          }
        }
      }
      if (!keepLease) lease.release();
    }
  }

  /// Opens the saved identity. `identity` is set on success; `cancelled`
  /// when the abort won; `reaper` when the open job outlives this call
  /// (cancelled or timed out before `done`) and is drained in the
  /// background (bounded by [identityTimeout]).
  Future<({int? identity, bool cancelled, Future<void>? reaper})> _openIdentity(
    AetherProbeCoreApi core,
    String base,
    Completer<void> abort,
  ) async {
    final int job;
    try {
      job = core.identityOpenStart({'path': base, 'transport': 'masque'});
    } on AetherFfiException {
      return (identity: null, cancelled: false, reaper: null);
    }
    _activeJob = job;
    var handedOff = false;
    final started = DateTime.now();
    final deadline = started.add(identityTimeout);
    try {
      while (DateTime.now().isBefore(deadline)) {
        await _tick(abort);
        if (abort.isCompleted) {
          try {
            core.jobCancel(job); // contract; the open itself ignores it
          } catch (_) {}
          final last = await _drain(core, job);
          if (last != null) {
            final late = _identityOf(last);
            if (late != null) _freeIdentity(core, late); // never used
            return (identity: null, cancelled: true, reaper: null);
          }
          handedOff = true;
          final left = deadline.difference(DateTime.now());
          return (
            identity: null,
            cancelled: true,
            reaper: _reap(core, job, left),
          );
        }
        final AetherReply reply;
        try {
          reply = core.jobPoll(job);
        } on AetherFfiException {
          return (identity: null, cancelled: false, reaper: null);
        }
        if (!reply.ok) return (identity: null, cancelled: false, reaper: null);
        if (reply.body['state'] != 'done') continue;
        final id = _identityOf(reply);
        if (id != null && (abort.isCompleted || !coreAllowed())) {
          _freeIdentity(core, id); // late: the probe no longer wants it
          return (identity: null, cancelled: true, reaper: null);
        }
        return (identity: id, cancelled: false, reaper: null);
      }
      // Timed out: the open still runs natively.
      handedOff = true;
      return (
        identity: null,
        cancelled: false,
        reaper: _reap(core, job, cancelGrace),
      );
    } finally {
      if (_activeJob == job) _activeJob = null;
      if (!handedOff) _free(core, job);
    }
  }

  /// Drains an identity open that this probe gave up on: frees the
  /// identity it yields and then the job. Bounded: after [budget] the job
  /// is freed anyway (a remaining core-side identity entry is the
  /// documented residual risk; the open cannot be cancelled natively).
  Future<void> _reap(AetherProbeCoreApi core, int job, Duration budget) async {
    try {
      final last = await _drain(
        core,
        job,
        budget: budget < cancelGrace ? cancelGrace : budget,
      );
      final id = _identityOf(last);
      if (id != null) _freeIdentity(core, id);
    } finally {
      _free(core, job);
    }
  }

  @override
  void close() {
    final id = _identity;
    _identity = null;
    if (id != null) {
      final core = _core;
      if (core != null) _freeIdentity(core, id);
    }
  }
}

/// SNI Scanner 2.1: what a failed TLS fallback says, claiming no more than
/// the evidence shows.
///  * [SniHealth.networkError]: the path to the gateway is down
///    (unreachable network/host, network down, no route, DNS). This says
///    nothing about the name.
///  * [SniHealth.blocked]: the gateway's path RESET (ECONNRESET / EPIPE) or
///    CLOSED the connection during the handshake, right after it saw the
///    ClientHello. That is how a name-based DPI block reads.
///  * [SniHealth.handshakeError]: any other TLS failure (an alert, a
///    protocol or version error, an unknown error). The server or path
///    answered but the handshake failed for a reason that does not prove a
///    block.
SniHealth classifyTlsFailure(Object error) {
  int? code;
  String text = '$error';
  if (error is SocketException) {
    code = error.osError?.errorCode;
    text = '${error.message} ${error.osError?.message ?? ''}';
  } else if (error is TlsException) {
    code = error.osError?.errorCode;
    text = '${error.message} ${error.osError?.message ?? ''} $error';
  }
  final t = text.toLowerCase();
  // Linux/Android errno: 100 ENETDOWN, 101 ENETUNREACH, 113 EHOSTUNREACH;
  // Windows WSA: 10050, 10051, 10065.
  const net = {100, 101, 113, 10050, 10051, 10065};
  if ((code != null && net.contains(code)) || sniLooksLikeNetworkError(t)) {
    return SniHealth.networkError;
  }
  // 104 ECONNRESET, 32 EPIPE; Windows 10054 WSAECONNRESET.
  const reset = {104, 32, 10054};
  if ((code != null && reset.contains(code)) ||
      t.contains('connection reset') ||
      t.contains('broken pipe') ||
      t.contains('terminated during handshake')) {
    return SniHealth.blocked;
  }
  return SniHealth.handshakeError;
}

/// The TLS fallback: TCP to [peer] (`ip:port`, the port is replaced by
/// 443), then a TLS handshake with SNI [sni] and ALPN h2. Exposed for
/// tests (a local TLS server stands in for the gateway).
///
/// This is a REACHABILITY check of the name through the DPI, not a
/// certificate validation: the MASQUE gateway never holds a certificate
/// for an arbitrary front name, so the handshake accepts the gateway's
/// certificate here exactly as it always has (unchanged by SNI Manager
/// 2.0). The UI therefore never shows a TLS-only pass as «valid» — only
/// as «reachable (TLS only)». The real connect keeps the core's own
/// gateway pinning (`--tls-verify`), untouched.
///
/// [abort] completing destroys the socket and yields [SniHealth.cancelled].
Future<SniProbeResult> probeTls(
  String sni,
  String peer, {
  int port = 443,
  Duration connectTimeout = const Duration(seconds: 5),
  Duration handshakeTimeout = const Duration(seconds: 6),
  Future<void>? abort,
}) async {
  var host = peer.substring(0, peer.lastIndexOf(':'));
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  var aborted = false;
  RawSocket? live;
  ConnectionTask<RawSocket>? connecting;
  // SNI Scanner 2.1: RawSocket + RawSecureSocket, so an abort can CLOSE
  // the socket under a pending handshake. A Socket handed to
  // SecureSocket.secure is detached, and destroying it did not release the
  // connection until the handshake timeout.
  abort?.then((_) {
    aborted = true;
    connecting?.cancel(); // a pending TCP connect ends at once
    live?.close();
  });
  SniProbeResult cancelled() => SniProbeResult(
    sni: sni,
    health: SniHealth.cancelled,
    method: SniProbeMethod.tls,
    detail: 'cancelled',
  );
  final watch = Stopwatch()..start();
  RawSocket raw;
  try {
    final task = connecting = await RawSocket.startConnect(host, port);
    if (aborted) task.cancel();
    raw = await task.socket.timeout(
      connectTimeout,
      onTimeout: () {
        task.cancel();
        throw TimeoutException('tcp connect', connectTimeout);
      },
    );
  } on TimeoutException {
    if (aborted) return cancelled();
    return SniProbeResult(
      sni: sni,
      health: SniHealth.timeout,
      method: SniProbeMethod.tls,
      detail: 'tcp $host:$port: no answer in ${connectTimeout.inSeconds} s',
    );
  } catch (e) {
    if (aborted) return cancelled();
    // The gateway address itself could not be reached (refused, no route,
    // network down). This says nothing about the SNI.
    final h = classifyTlsFailure(e);
    return SniProbeResult(
      sni: sni,
      health: h == SniHealth.handshakeError || h == SniHealth.blocked
          ? SniHealth.networkError
          : h,
      method: SniProbeMethod.tls,
      detail: 'tcp $host:$port: $e',
    );
  } finally {
    connecting = null;
  }
  if (aborted) {
    raw.close();
    return cancelled();
  }
  live = raw;
  final handshake = RawSecureSocket.secure(
    raw,
    host: sni,
    supportedProtocols: const ['h2'],
    onBadCertificate: (_) => true,
  );
  // A late outcome of an abandoned handshake is released, never reported.
  unawaited(handshake.then<void>((t) => t.close(), onError: (Object _) {}));
  try {
    final RawSecureSocket? tls = await Future.any<RawSecureSocket?>([
      handshake,
      if (abort != null) abort.then<RawSecureSocket?>((_) => null),
    ]).timeout(handshakeTimeout);
    if (tls == null || aborted) {
      raw.close();
      return cancelled();
    }
    final ms = watch.elapsedMilliseconds;
    final alpn = tls.selectedProtocol;
    tls.close();
    return SniProbeResult(
      sni: sni,
      health: SniHealth.healthy,
      latencyMs: ms,
      method: SniProbeMethod.tls,
      detail: 'tls ok, alpn=$alpn',
    );
  } on TimeoutException {
    raw.close();
    if (aborted) return cancelled();
    return SniProbeResult(
      sni: sni,
      health: SniHealth.timeout,
      method: SniProbeMethod.tls,
      detail: 'tls handshake: no answer',
    );
  } catch (e) {
    raw.close();
    if (aborted) return cancelled();
    // SNI Scanner 2.1: only a reset/close during the handshake reads as
    // blocked; an ambiguous TLS failure is not claimed to be a block.
    return SniProbeResult(
      sni: sni,
      health: classifyTlsFailure(e),
      method: SniProbeMethod.tls,
      detail: '$e',
    );
  }
}
