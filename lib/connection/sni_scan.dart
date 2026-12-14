/// SNI Manager 2.0 — the SCAN RESULTS side: one record per canonical host
/// name, a single serialized runner over the real probe
/// ([PlatformSniProbe]: the core's own `aether_verify_start`, TLS
/// fallback), real progress, cancel through the core's job cancel, and a
/// generation token so a late answer of a cancelled run never lands in a
/// newer one.
///
/// Rules this file keeps:
///  * a result NEVER touches the selection ([CoreSettings.masqueSnis]);
///  * one probe at a time (the core path plants process-wide variables,
///    so the core's real concurrency for this check is 1);
///  * a name is never queued twice; a test asked for while a scan runs is
///    appended to that run (no second job);
///  * at most [maxRetries] extra attempts, only after a network error;
///  * results carry their time and read as stale after
///    [kSniResultStaleAfter]; nothing about the network (SSID, BSSID, MAC,
///    public IP) is stored with them.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core_settings.dart';
import 'sni_probe.dart';

/// What a card shows for one name.
enum SniScanStatus {
  notTested,
  queued,
  testing,

  /// The core's own gateway verification passed with this name.
  valid,

  /// Only the TLS fallback ran and its handshake completed (reachability,
  /// not a validation).
  reachable,

  /// The handshake was reset/closed — how a name-based DPI block reads.
  blocked,
  timeout,
  networkError,

  /// SNI Scanner 2.1: the TLS fallback's handshake failed without proof of
  /// a block (an alert, a protocol error, an unknown TLS error).
  handshakeError,
  coreError,
  cancelled,
}

/// A result older than this is shown as stale (networks change).
const Duration kSniResultStaleAfter = Duration(minutes: 30);

@immutable
class SniScanRecord {
  const SniScanRecord({
    required this.host,
    required this.status,
    this.latencyMs,
    this.method,
    this.detail,
    this.at,
  });

  final String host;
  final SniScanStatus status;
  final int? latencyMs;
  final SniProbeMethod? method;
  final String? detail;

  /// When the result was produced (null while queued/testing/never).
  final DateTime? at;

  bool get isFinal =>
      status != SniScanStatus.notTested &&
      status != SniScanStatus.queued &&
      status != SniScanStatus.testing;

  bool get isPass =>
      status == SniScanStatus.valid || status == SniScanStatus.reachable;

  bool isStale(DateTime now) =>
      at != null && now.difference(at!) > kSniResultStaleAfter;

  Map<String, dynamic> toJson() => {
        'host': host,
        'status': status.name,
        if (latencyMs != null) 'ms': latencyMs,
        if (method != null) 'method': method!.name,
        if (detail != null)
          'detail': detail!.length > 200 ? detail!.substring(0, 200) : detail,
        if (at != null) 'at': at!.toUtc().toIso8601String(),
      };

  static SniScanRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final host = raw['host'];
    final st = raw['status'];
    if (host is! String || st is! String) return null;
    SniScanStatus? status;
    for (final v in SniScanStatus.values) {
      if (v.name == st) status = v;
    }
    if (status == null) return null;
    // A persisted run that was interrupted is not a result.
    if (status == SniScanStatus.queued || status == SniScanStatus.testing) {
      return null;
    }
    SniProbeMethod? method;
    for (final v in SniProbeMethod.values) {
      if (v.name == raw['method']) method = v;
    }
    final at = raw['at'];
    return SniScanRecord(
      host: normalizeSni(host),
      status: status,
      latencyMs: raw['ms'] is int ? raw['ms'] as int : null,
      method: method,
      detail: raw['detail'] is String ? raw['detail'] as String : null,
      at: at is String ? DateTime.tryParse(at) : null,
    );
  }
}

/// Maps one probe result onto the card vocabulary.
SniScanStatus statusOfProbe(SniProbeResult r) => switch (r.health) {
  SniHealth.untested => SniScanStatus.notTested,
  SniHealth.testing => SniScanStatus.testing,
  SniHealth.healthy =>
    r.method == SniProbeMethod.core
        ? SniScanStatus.valid
        : SniScanStatus.reachable,
  SniHealth.blocked => SniScanStatus.blocked,
  SniHealth.timeout => SniScanStatus.timeout,
  SniHealth.error => SniScanStatus.coreError,
  SniHealth.networkError => SniScanStatus.networkError,
  SniHealth.handshakeError => SniScanStatus.handshakeError,
  SniHealth.cancelled => SniScanStatus.cancelled,
};

/// Real progress of the current (or last) run, counted from finished
/// probes — never from a timer.
@immutable
class SniScanProgress {
  const SniScanProgress({
    this.total = 0,
    this.done = 0,
    this.current,
    this.passed = 0,
    this.failed = 0,
    this.timedOut = 0,
    this.cancelled = false,
  });

  final int total;
  final int done;
  final String? current;
  final int passed;
  final int failed;
  final int timedOut;
  final bool cancelled;

  int get remaining => total - done;
}

/// Where results live between launches (a separate key from the settings
/// blob: results are not settings).
abstract class SniResultStore {
  Future<Map<String, SniScanRecord>> load();
  Future<void> save(Map<String, SniScanRecord> records);
}

class MemorySniResultStore implements SniResultStore {
  Map<String, SniScanRecord> data = {};

  @override
  Future<Map<String, SniScanRecord>> load() async => Map.of(data);

  @override
  Future<void> save(Map<String, SniScanRecord> records) async {
    data = Map.of(records);
  }
}

class PrefsSniResultStore implements SniResultStore {
  static const String key = 'aethone.sni.results.v1';

  @override
  Future<Map<String, SniScanRecord>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null) return {};
      final list = jsonDecode(raw);
      if (list is! List) return {};
      final out = <String, SniScanRecord>{};
      for (final e in list) {
        final r = SniScanRecord.fromJson(e);
        if (r != null) out[r.host] = r;
      }
      return out;
    } catch (_) {
      return {}; // a broken blob only loses old results
    }
  }

  @override
  Future<void> save(Map<String, SniScanRecord> records) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key,
        jsonEncode([
          for (final r in records.values)
            if (r.isFinal) r.toJson(),
        ]),
      );
    } catch (_) {}
  }
}

class SniScanController extends ChangeNotifier {
  SniScanController({
    required this.probe,
    SniResultStore? store,
    DateTime Function()? clock,
    this.maxRetries = 1,
    bool Function()? allowed,
  }) : _allowed = allowed ?? _always,
       _store = store ?? PrefsSniResultStore(),
       _clock = clock ?? DateTime.now;

  /// The real probe (production: [PlatformSniProbe]).
  final SniProbe probe;
  final SniResultStore _store;
  final DateTime Function() _clock;

  /// Extra attempts after a NETWORK error only (bounded; never endless).
  final int maxRetries;

  /// SNI Scanner 2.1: false while a connection owns the core (the VPN is
  /// not disconnected). No scan starts then, and a running one stops
  /// before its next name.
  final bool Function() _allowed;
  static bool _always() => true;
  bool get allowed => _allowed();

  final Map<String, SniScanRecord> _records = {};
  final List<String> _queue = [];
  int _gen = 0;
  bool _running = false;
  bool _loading = true;
  bool _disposed = false;
  Future<void>? _loop;
  SniScanProgress _progress = const SniScanProgress();

  bool get loading => _loading;
  bool get running => _running;
  SniScanProgress get progress => _progress;
  DateTime now() => _clock();

  SniScanRecord recordOf(String host) {
    final h = normalizeSni(host);
    return _records[h] ??
        SniScanRecord(host: h, status: SniScanStatus.notTested);
  }

  /// Restores the persisted results (the page shows a loading state until
  /// this completes).
  Future<void> load() async {
    final saved = await _store.load();
    if (_disposed) return;
    for (final e in saved.entries) {
      _records.putIfAbsent(e.key, () => e.value);
    }
    _loading = false;
    notifyListeners();
  }

  /// Tests [hosts] (selected names for a group scan, one name for a
  /// single test). While a run is going, new names join it instead of
  /// starting a second job; names already queued/testing are skipped.
  Future<void> scan(List<String> hosts, CoreSettings core) {
    if (_disposed || !_allowed()) return _loop ?? Future<void>.value();
    final fresh = <String>[];
    for (final h in hosts) {
      final n = normalizeSni(h);
      if (!isValidSni(n)) continue; // never sent to the core
      if (fresh.contains(n) || _queue.contains(n) || _progress.current == n) {
        continue;
      }
      fresh.add(n);
    }
    if (fresh.isEmpty) return _loop ?? Future<void>.value();
    for (final n in fresh) {
      _records[n] = SniScanRecord(host: n, status: SniScanStatus.queued);
    }
    _queue.addAll(fresh);
    if (_running) {
      _progress = SniScanProgress(
        total: _progress.total + fresh.length,
        done: _progress.done,
        current: _progress.current,
        passed: _progress.passed,
        failed: _progress.failed,
        timedOut: _progress.timedOut,
      );
      _notify();
      return _loop!;
    }
    final previous = _loop;
    final gen = ++_gen;
    _running = true;
    _progress = SniScanProgress(total: fresh.length);
    _notify();
    final loop = _run(gen, core, previous);
    _loop = loop;
    return loop;
  }

  Future<void> testOne(String host, CoreSettings core) => scan([host], core);

  Future<void> _run(int gen, CoreSettings core, Future<void>? previous) async {
    // A cancelled run may still be unwinding its probe: never overlap.
    if (previous != null) {
      try {
        await previous;
      } catch (_) {}
    }
    try {
      while (_queue.isNotEmpty && gen == _gen && !_disposed) {
        if (!_allowed()) {
          cancel(); // a connection began: the rest of the run is cancelled
          return;
        }
        final host = _queue.removeAt(0);
        _records[host] = SniScanRecord(host: host, status: SniScanStatus.testing);
        _progress = _with(current: host);
        _notify();
        SniProbeResult r;
        var attempt = 0;
        while (true) {
          try {
            r = await probe.probe(host, core);
          } catch (e) {
            r = SniProbeResult(sni: host, health: SniHealth.error, detail: '$e');
          }
          if (gen != _gen || _disposed) break;
          if (r.health == SniHealth.networkError && attempt < maxRetries) {
            attempt++;
            continue;
          }
          break;
        }
        if (gen != _gen || _disposed) return; // stale: a cancel won
        if (r.health == SniHealth.cancelled && !_allowed()) {
          cancel(); // the probe was refused: a connection owns the core
          return;
        }
        final status = statusOfProbe(r);
        _records[host] = SniScanRecord(
          host: host,
          status: status,
          latencyMs: r.latencyMs,
          method: r.method,
          detail: r.detail,
          at: _clock(),
        );
        final pass =
            status == SniScanStatus.valid || status == SniScanStatus.reachable;
        _progress = SniScanProgress(
          total: _progress.total,
          done: _progress.done + 1,
          passed: _progress.passed + (pass ? 1 : 0),
          timedOut:
              _progress.timedOut + (status == SniScanStatus.timeout ? 1 : 0),
          failed: _progress.failed +
              (!pass && status != SniScanStatus.timeout ? 1 : 0),
        );
        _notify();
        unawaited(_store.save(_records));
      }
    } finally {
      try {
        probe.close();
      } catch (_) {}
      if (gen == _gen) {
        _running = false;
        _progress = _with(current: null, clearCurrent: true);
        _notify();
      }
    }
  }

  SniScanProgress _with({String? current, bool clearCurrent = false}) =>
      SniScanProgress(
        total: _progress.total,
        done: _progress.done,
        current: clearCurrent ? null : (current ?? _progress.current),
        passed: _progress.passed,
        failed: _progress.failed,
        timedOut: _progress.timedOut,
        cancelled: _progress.cancelled,
      );

  /// Stops the run: the core job in flight is cancelled, finished results
  /// stay, the name in flight and the queued ones read «cancelled», and
  /// the generation moves on so a late answer is dropped.
  void cancel() {
    if (!_running) return;
    _gen++;
    probe.cancelActive();
    final at = _clock();
    final current = _progress.current;
    if (current != null) {
      _records[current] = SniScanRecord(
        host: current,
        status: SniScanStatus.cancelled,
        at: at,
      );
    }
    for (final h in _queue) {
      _records[h] = SniScanRecord(host: h, status: SniScanStatus.cancelled, at: at);
    }
    _queue.clear();
    _running = false;
    _progress = SniScanProgress(
      total: _progress.total,
      done: _progress.done,
      passed: _progress.passed,
      failed: _progress.failed,
      timedOut: _progress.timedOut,
      cancelled: true,
    );
    _notify();
    unawaited(_store.save(_records));
  }

  /// Drops a name's result (its entry was deleted or renamed: the old
  /// result is no longer about anything the user has).
  void forget(String host) {
    final h = normalizeSni(host);
    _queue.remove(h);
    if (_records.remove(h) != null) {
      _notify();
      unawaited(_store.save(_records));
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    // Leaving the page cancels the run (explicit policy: no background
    // scan outlives the page).
    if (_running) cancel();
    _disposed = true;
    super.dispose();
  }
}
