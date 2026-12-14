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
    this.scanId,
    this.attempts = 1,
  });

  final String host;
  final SniScanStatus status;
  final int? latencyMs;
  final SniProbeMethod? method;
  final String? detail;

  /// When the result was produced (null while queued/testing/never).
  final DateTime? at;

  /// SNI Scanner 2.2 — the run that produced it ([SniScanController]'s
  /// run id; never persisted, so a restored result is never «this run's»).
  final int? scanId;

  /// How many probe attempts the result took (a network error is retried
  /// up to [SniScanController.maxRetries] times). A first-attempt pass
  /// ranks above a retried one in «Select Top 6».
  final int attempts;

  /// True only for the core's own gateway verification (Aether/MASQUE) —
  /// never a TLS-only handshake.
  bool get isCoreVerified =>
      status == SniScanStatus.valid && method == SniProbeMethod.core;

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

/// SNI Scanner 2.2 — the state of the last «Scan All Domains» run.
enum SniFullScanPhase {
  idle,
  scanning,

  /// Every candidate reached a verdict (pass, block, handshake failure).
  completed,

  /// Finished, but the check itself failed for some names (timeout,
  /// network error, core error) — listed in [SniFullScanReport.errors].
  completedWithFailures,

  /// The user cancelled, or left the page.
  cancelled,

  /// Stopped by the system: a connection took the core mid-run, or no
  /// candidate was eligible.
  failed,
}

/// One per-domain error of a full run (kept in the final report).
@immutable
class SniScanError {
  const SniScanError(this.host, this.status, this.detail);
  final String host;
  final SniScanStatus status;
  final String? detail;
}

/// SNI Scanner 2.2 — the frozen outcome of one «Scan All Domains» run:
/// its own id, its candidate list (canonical, de-duplicated, in the
/// order they were scanned) and the result each one got IN THIS RUN.
/// «Select Top 6» reads only this — never older results.
@immutable
class SniFullScanReport {
  const SniFullScanReport({
    required this.runId,
    required this.phase,
    required this.candidates,
    required this.results,
    this.startedAt,
    this.finishedAt,
  });

  final int runId;
  final SniFullScanPhase phase;
  final List<String> candidates;
  final Map<String, SniScanRecord> results;
  final DateTime? startedAt;
  final DateTime? finishedAt;

  /// A full cycle: every candidate got its result and nothing stopped it.
  bool get complete =>
      phase == SniFullScanPhase.completed ||
      phase == SniFullScanPhase.completedWithFailures;

  int get scanned => results.length;
  int get coreVerified => results.values.where((r) => r.isCoreVerified).length;
  int get tlsOnly =>
      results.values.where((r) => r.status == SniScanStatus.reachable).length;
  int get timedOut =>
      results.values.where((r) => r.status == SniScanStatus.timeout).length;

  /// Everything that did not pass (blocked, handshake/network/core error,
  /// timeout).
  int get failed => scanned - coreVerified - tlsOnly - timedOut;

  /// Per-domain errors where the CHECK failed (no verdict).
  List<SniScanError> get errors => [
        for (final h in candidates)
          if (results[h] case final r?)
            if (_isCheckFailure(r.status)) SniScanError(h, r.status, r.detail),
      ];

  /// Expired: older than [kSniResultStaleAfter] (networks change).
  bool isStale(DateTime now) =>
      finishedAt == null || now.difference(finishedAt!) > kSniResultStaleAfter;
}

bool _isCheckFailure(SniScanStatus s) =>
    s == SniScanStatus.timeout ||
    s == SniScanStatus.networkError ||
    s == SniScanStatus.coreError;

/// Why «Select Top 6» could not pick.
enum SniTopRefusal { noFullScan, stale, noneVerified }

/// SNI Scanner 2.2 — ranks the CORE-VERIFIED names of one complete full
/// run, best first, at most [limit]:
///  1. only `valid` + method core (TLS-only, timeout, network/handshake
///     error, blocked, core error never qualify);
///  2. only names still [available] (a custom name deleted since is out);
///  3. stability: a first-attempt pass before one that needed a retry;
///  4. lower latency first (an unknown latency last);
///  5. deterministic tie-break: the candidate's scan position, then the
///     host name.
List<String> rankTopSnis(
  SniFullScanReport report, {
  Set<String>? available,
  int limit = kMaxMasqueSnis,
}) {
  final pos = {
    for (var i = 0; i < report.candidates.length; i++) report.candidates[i]: i,
  };
  final ok = [
    for (final r in report.results.values)
      if (r.isCoreVerified &&
          r.scanId == report.runId &&
          (available == null || available.contains(r.host)))
        r,
  ];
  ok.sort((a, b) {
    final st = a.attempts.compareTo(b.attempts);
    if (st != 0) return st;
    final la = a.latencyMs ?? 1 << 30;
    final lb = b.latencyMs ?? 1 << 30;
    final l = la.compareTo(lb);
    if (l != 0) return l;
    final p = (pos[a.host] ?? 1 << 30).compareTo(pos[b.host] ?? 1 << 30);
    if (p != 0) return p;
    return a.host.compareTo(b.host);
  });
  return [for (final r in ok.take(limit)) r.host];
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

  // ---- SNI Scanner 2.2: «Scan All Domains» ----
  int _runSeq = 0;
  int _activeRun = 0;
  int? _fullRunId;
  List<String> _fullCandidates = const [];
  final Map<String, SniScanRecord> _fullResults = {};
  DateTime? _fullStarted;
  SniFullScanPhase _fullPhase = SniFullScanPhase.idle;
  SniFullScanReport? _lastFull;

  /// The state of the last full run (idle before the first one).
  SniFullScanPhase get fullPhase => _fullPhase;

  /// True while a «Scan All Domains» run is the run in flight.
  bool get fullRunning => _running && _fullRunId == _activeRun;

  /// True when the most recent run (or the one in flight) was a full run.
  bool get lastRunFull => _lastFull != null && _lastFull!.runId == _activeRun ||
      fullRunning;

  /// The frozen report of the last full run that ENDED (any outcome).
  SniFullScanReport? get lastFullReport => _lastFull;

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
    _activeRun = ++_runSeq;
    _running = true;
    _progress = SniScanProgress(total: fresh.length);
    _notify();
    final loop = _run(gen, core, previous);
    _loop = loop;
    return loop;
  }

  Future<void> testOne(String host, CoreSettings core) => scan([host], core);

  /// SNI Scanner 2.2 — «Scan All Domains»: tests every eligible
  /// [candidates] name (the page passes the whole AVAILABLE list: presets
  /// and custom names) ONE AT A TIME through the same serialized runner
  /// and the same probe as every other scan — no second job, no parallel
  /// probe. Names are canonicalised, invalid ones skipped and duplicates
  /// dropped; the candidate list is frozen for the run (a list change
  /// mid-run never re-orders or re-identifies what is being scanned).
  ///
  /// Refused (returns false) while any scan runs, while a connection owns
  /// the core, or when no candidate is eligible (phase [failed]). A
  /// previous full run is never resumed or overlapped: the generation
  /// token drops every late answer of an older run.
  bool scanAll(List<String> candidates, CoreSettings core) {
    if (_disposed || !_allowed() || _running) return false;
    final fresh = <String>[];
    for (final h in candidates) {
      final n = normalizeSni(h);
      if (!isValidSni(n) || fresh.contains(n)) continue;
      fresh.add(n);
    }
    _fullResults.clear();
    _fullStarted = _clock();
    if (fresh.isEmpty) {
      _fullRunId = null;
      _fullCandidates = const [];
      _fullPhase = SniFullScanPhase.failed;
      _activeRun = ++_runSeq;
      _lastFull = SniFullScanReport(
        runId: _activeRun,
        phase: SniFullScanPhase.failed,
        candidates: const [],
        results: const {},
        startedAt: _fullStarted,
        finishedAt: _fullStarted,
      );
      _notify();
      return false;
    }
    _fullCandidates = List.unmodifiable(fresh);
    _fullPhase = SniFullScanPhase.scanning;
    unawaited(scan(fresh, core));
    _fullRunId = _activeRun;
    _notify();
    return true;
  }

  /// SNI Scanner 2.2 — «Select Top 6»: the ranked core-verified names of
  /// the LAST COMPLETE full run, or why there are none. A cancelled,
  /// failed or running full run, or one older than
  /// [kSniResultStaleAfter], yields nothing.
  ({List<String> ranked, SniTopRefusal? refusal}) topSnis({
    Set<String>? available,
    int limit = kMaxMasqueSnis,
  }) {
    final r = _lastFull;
    if (fullRunning || r == null || !r.complete) {
      return (ranked: const <String>[], refusal: SniTopRefusal.noFullScan);
    }
    if (r.isStale(_clock())) {
      return (ranked: const <String>[], refusal: SniTopRefusal.stale);
    }
    final ranked = rankTopSnis(r, available: available, limit: limit);
    return (
      ranked: ranked,
      refusal: ranked.isEmpty ? SniTopRefusal.noneVerified : null,
    );
  }

  void _endFull(SniFullScanPhase phase) {
    final id = _fullRunId;
    if (id == null) return;
    _fullRunId = null;
    _fullPhase = phase;
    _lastFull = SniFullScanReport(
      runId: id,
      phase: phase,
      candidates: _fullCandidates,
      results: Map.unmodifiable(_fullResults),
      startedAt: _fullStarted,
      finishedAt: _clock(),
    );
  }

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
          cancel(bySystem: true); // a connection began: the run stops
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
            attempt++;
            r = await probe.probe(host, core);
          } catch (e) {
            r = SniProbeResult(sni: host, health: SniHealth.error, detail: '$e');
          }
          if (gen != _gen || _disposed) break;
          if (r.health == SniHealth.networkError && attempt <= maxRetries) {
            continue;
          }
          break;
        }
        if (gen != _gen || _disposed) return; // stale: a cancel won
        if (r.health == SniHealth.cancelled && !_allowed()) {
          cancel(bySystem: true); // refused: a connection owns the core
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
          scanId: _activeRun,
          attempts: attempt,
        );
        if (_fullRunId == _activeRun) _fullResults[host] = _records[host]!;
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
        if (_fullRunId == _activeRun) {
          final done = _fullCandidates.every(_fullResults.containsKey);
          _endFull(!done
              ? SniFullScanPhase.failed
              : _fullResults.values.any((r) => _isCheckFailure(r.status))
                  ? SniFullScanPhase.completedWithFailures
                  : SniFullScanPhase.completed);
        }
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
  ///
  /// [bySystem]: a connection took the core (the full-run phase reads
  /// «failed», not «cancelled»). Either way a cancelled full run can never
  /// feed «Select Top 6».
  void cancel({bool bySystem = false}) {
    if (!_running) return;
    if (_fullRunId == _activeRun) {
      _endFull(bySystem ? SniFullScanPhase.failed : SniFullScanPhase.cancelled);
    }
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
    final wasQueued = _queue.remove(h);
    if (_fullRunId != null && _fullCandidates.contains(h)) {
      // The candidate no longer exists: it leaves the frozen run list.
      _fullCandidates = List.unmodifiable(
        [for (final c in _fullCandidates) if (c != h) c],
      );
      _fullResults.remove(h);
    }
    if (wasQueued && _running) {
      _progress = SniScanProgress(
        total: _progress.total - 1,
        done: _progress.done,
        current: _progress.current,
        passed: _progress.passed,
        failed: _progress.failed,
        timedOut: _progress.timedOut,
      );
    }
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
