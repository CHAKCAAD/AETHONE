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
import 'core_settings.dart';

enum SniHealth { untested, testing, healthy, blocked, timeout, error }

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
    final m = RegExp('^\\s*$name\\s*=\\s*"([^"]*)"', multiLine: true)
        .firstMatch(lastconnToml);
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
}

/// The production probe: CORE first, TLS fallback (see the library doc).
class PlatformSniProbe extends SniProbe {
  PlatformSniProbe({required this.coreAllowed});

  /// True only while no tunnel runs or starts (the store is disconnected):
  /// the planted variables must never reach a live core.
  final bool Function() coreAllowed;

  static const MethodChannel _channel = MethodChannel('aethone/engine');

  String? _filesDir;
  bool _pathsTried = false;
  AetherCore? _core;
  int? _identity;
  bool _coreUnavailable = false;

  Future<String?> _files() async {
    if (_pathsTried) return _filesDir;
    _pathsTried = true;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('paths');
      final dir = raw?['filesDir'] as String?;
      _filesDir = (dir == null || dir.isEmpty) ? null : dir;
    } catch (_) {
      _filesDir = null; // no platform bridge (tests) — TLS only
    }
    return _filesDir;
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
    final peer = await _peer();
    if (coreAllowed() && !_coreUnavailable) {
      final viaCore = await _probeCore(name, peer, core);
      if (viaCore != null) return viaCore;
    }
    return probeTls(name, peer);
  }

  /// null = the core path cannot run here (→ the TLS fallback).
  Future<SniProbeResult?> _probeCore(
    String sni,
    String peer,
    CoreSettings settings,
  ) async {
    final dir = await _files();
    if (dir == null) return null;
    if (!await File('$dir/aether/warp-masque.toml').exists()) return null;
    try {
      _core ??= AetherCore.open();
    } on AetherFfiException {
      _coreUnavailable = true;
      return null;
    }
    final core = _core!;
    try {
      _identity ??= await _openIdentity(core, '$dir/aether/warp.toml');
    } catch (_) {
      _identity = null;
    }
    final identity = _identity;
    if (identity == null) return null;

    // Plant exactly what this check needs; mirror the user's fragment +
    // fingerprint choices so the test sees the ClientHello a connect sends.
    final planted = <String, String>{
      'AETHER_MASQUE_SNI': sni,
      'AETHER_MASQUE_HTTP2': '1',
    };
    if (settings.fragmentPreset != FragmentPreset.off) {
      planted['AETHER_MASQUE_H2_FRAGMENT'] = '1';
      final f = settings.effectiveFragment;
      if (f.size.isNotEmpty) planted['AETHER_MASQUE_H2_FRAGMENT_SIZE'] = f.size;
      if (f.delay.isNotEmpty) {
        planted['AETHER_MASQUE_H2_FRAGMENT_DELAY'] = f.delay;
      }
    }
    if (settings.chromeFingerprint) {
      planted['AETHER_TLS_CERT_COMPRESSION'] = 'brotli';
      planted['AETHER_TLS_ALPS'] = 'new';
    }
    if (!coreAllowed()) return null;
    for (final e in planted.entries) {
      if (!setAetherEnvVar(e.key, e.value)) {
        _unplant(planted.keys);
        _coreUnavailable = true; // no setenv here (Windows) — TLS only
        return null;
      }
    }
    final watch = Stopwatch()..start();
    int? job;
    try {
      job = core.verifyStart(identity, {'peer': peer, 'transport': 'masque'});
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final reply = core.jobPoll(job);
        if (!reply.ok) {
          return SniProbeResult(
            sni: sni,
            health: SniHealth.error,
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
        return SniProbeResult(
          sni: sni,
          health: SniHealth.error,
          method: SniProbeMethod.core,
          detail: result is Map ? '${result['error']}' : '$result',
        );
      }
      return SniProbeResult(
        sni: sni,
        health: SniHealth.timeout,
        method: SniProbeMethod.core,
        detail: 'verify $peer: no answer in 15 s',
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
        try {
          core.jobFree(job);
        } catch (_) {}
      }
      // A connect that began meanwhile re-set these from its own args
      // (--masque-sni / --h2|--h3 are always explicit; fragment and
      // fingerprint were mirrored from the same settings) — leave them.
      if (coreAllowed()) _unplant(planted.keys);
    }
  }

  void _unplant(Iterable<String> names) {
    for (final n in names) {
      unsetAetherEnvVar(n);
    }
  }

  Future<int?> _openIdentity(AetherCore core, String base) async {
    final job = core.identityOpenStart({'path': base, 'transport': 'masque'});
    try {
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final reply = core.jobPoll(job);
        if (!reply.ok) return null;
        if (reply.body['state'] != 'done') continue;
        final result = reply.body['result'];
        if (result is Map && result['ok'] == true && result['identity'] is int) {
          return result['identity'] as int;
        }
        return null;
      }
      return null;
    } finally {
      try {
        core.jobFree(job);
      } catch (_) {}
    }
  }

  @override
  void close() {
    final id = _identity;
    _identity = null;
    if (id != null) {
      try {
        _core?.identityFree(id);
      } catch (_) {}
    }
  }
}

/// The TLS fallback: TCP to [peer] (`ip:port`, the port is replaced by
/// 443), then a TLS handshake with SNI [sni] and ALPN h2. Exposed for
/// tests (a local TLS server stands in for the gateway).
Future<SniProbeResult> probeTls(
  String sni,
  String peer, {
  int port = 443,
  Duration connectTimeout = const Duration(seconds: 5),
  Duration handshakeTimeout = const Duration(seconds: 6),
}) async {
  var host = peer.substring(0, peer.lastIndexOf(':'));
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  final watch = Stopwatch()..start();
  Socket raw;
  try {
    raw = await Socket.connect(host, port, timeout: connectTimeout);
  } catch (e) {
    // The gateway address itself is unreachable — says nothing about SNI.
    return SniProbeResult(
      sni: sni,
      health: SniHealth.error,
      method: SniProbeMethod.tls,
      detail: 'tcp $host:$port: $e',
    );
  }
  try {
    final tls = await SecureSocket.secure(
      raw,
      host: sni,
      supportedProtocols: const ['h2'],
      onBadCertificate: (_) => true,
    ).timeout(handshakeTimeout);
    final ms = watch.elapsedMilliseconds;
    final alpn = tls.selectedProtocol;
    tls.destroy();
    return SniProbeResult(
      sni: sni,
      health: SniHealth.healthy,
      latencyMs: ms,
      method: SniProbeMethod.tls,
      detail: 'tls ok, alpn=$alpn',
    );
  } on TimeoutException {
    raw.destroy();
    return SniProbeResult(
      sni: sni,
      health: SniHealth.timeout,
      method: SniProbeMethod.tls,
      detail: 'tls handshake: no answer',
    );
  } catch (e) {
    raw.destroy();
    // A reset / a closed handshake right after the ClientHello is how a
    // name-based DPI block reads.
    return SniProbeResult(
      sni: sni,
      health: SniHealth.blocked,
      method: SniProbeMethod.tls,
      detail: '$e',
    );
  }
}

/// The page-side state of the test: results per name, one test at a time
/// (the core path plants process-wide variables), cancellable.
class SniTester extends ChangeNotifier {
  SniTester(this._probe);

  final SniProbe _probe;
  final Map<String, SniProbeResult> _results = {};
  bool _busy = false;
  bool _cancel = false;

  bool get busy => _busy;

  SniProbeResult resultOf(String sni) =>
      _results[normalizeSni(sni)] ??
      SniProbeResult(sni: normalizeSni(sni), health: SniHealth.untested);

  bool get hasHealthy =>
      _results.values.any((r) => r.health == SniHealth.healthy);

  /// The healthy name with the lowest latency (null when none is healthy).
  String? best() {
    SniProbeResult? pick;
    for (final r in _results.values) {
      if (r.health != SniHealth.healthy) continue;
      if (pick == null || (r.latencyMs ?? 1 << 30) < (pick.latencyMs ?? 1 << 30)) {
        pick = r;
      }
    }
    return pick?.sni;
  }

  /// Aether 2.5.0 — every healthy name, fastest first (the core takes a
  /// list: `--masque-sni a,b,c`), capped at [limit]. Empty when none is
  /// healthy.
  List<String> healthyRanked({int limit = kMaxMasqueSnis}) {
    final healthy = _results.values
        .where((r) => r.health == SniHealth.healthy)
        .toList()
      ..sort((a, b) =>
          (a.latencyMs ?? 1 << 30).compareTo(b.latencyMs ?? 1 << 30));
    return [for (final r in healthy.take(limit)) r.sni];
  }

  Future<void> testOne(String sni, CoreSettings core) => testAll([sni], core);

  /// Tests [names] in order, one at a time; a second call while busy is
  /// ignored.
  Future<void> testAll(List<String> names, CoreSettings core) async {
    if (_busy) return;
    _busy = true;
    _cancel = false;
    final list = <String>[];
    for (final n in names) {
      final v = normalizeSni(n);
      if (isValidSni(v) && !list.contains(v)) list.add(v);
    }
    for (final n in list) {
      _results[n] = SniProbeResult(sni: n, health: SniHealth.testing);
    }
    notifyListeners();
    try {
      for (final n in list) {
        if (_cancel) {
          _results[n] = SniProbeResult(sni: n, health: SniHealth.untested);
          continue;
        }
        SniProbeResult r;
        try {
          r = await _probe.probe(n, core);
        } catch (e) {
          r = SniProbeResult(sni: n, health: SniHealth.error, detail: '$e');
        }
        _results[n] = r;
        notifyListeners();
      }
    } finally {
      _probe.close();
      _busy = false;
      notifyListeners();
    }
  }

  void cancel() {
    if (_busy) _cancel = true;
  }

  @override
  void dispose() {
    _cancel = true;
    super.dispose();
  }
}
