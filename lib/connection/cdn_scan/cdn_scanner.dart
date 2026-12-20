/// Psiphon CDN-only scanner — the one-tap run.
///
///  1. NAMES (a few seconds): every server name of each CDN is tried on a
///     couple of known edges; the names the local network lets through are
///     the ones the sweep uses (none passing: the sweep rotates them all),
///     and the outcomes seed the sampler's per-CDN hit rate.
///  2. SWEEP: fresh addresses drawn at random across the CDNs' blocks
///     ([CdnCandidateSampler]), [concurrency] probes at a time, the best
///     working name each. A first pass queues a RETEST of that edge (ahead
///     of new addresses); two passes (≥ 2/3 of the tries) make it usable.
///  3. STOP, deterministically, at the first of: [targetUsable] usable
///     edges, [maxProbes] probes, [maxDuration], or no address left. The
///     pending retests drain, then the top 10 get one more probe each
///     (stability), and the result is saved.
/// Cancel aborts every probe in flight at once; nothing runs in the
/// background after the page is left.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'cdn_candidates.dart';
import 'cdn_edge_catalog.dart';
import 'cdn_probe.dart';
import 'cdn_scan_store.dart';

enum CdnScanPhase {
  /// Nothing ran in this visit (a saved result may still show).
  idle,

  /// Step 1 — finding the server names that get through.
  names,

  /// Step 2 — testing addresses.
  sweep,

  /// Step 3 — the final stability retests.
  confirm,

  /// Finished with at least one usable edge.
  done,

  /// Finished with none.
  empty,

  /// Every probe failed for lack of a network.
  offline,

  /// Stopped by the user (results so far are kept).
  stopped,

  /// Not allowed to run now (a tunnel would carry the probes).
  blocked,
}

class CdnScanController extends ChangeNotifier {
  CdnScanController({
    required this.prober,
    required this.persistence,
    Random? random,
    DateTime Function()? clock,
    bool Function()? allowed,
    this.concurrency = 16,
    this.maxProbes = 420,
    this.targetUsable = 12,
    this.maxDuration = const Duration(minutes: 3),
    this.namesEdges = 2,
    this.families = const {CdnFamily.akamai, CdnFamily.bunny},
  })  : _random = random ?? Random(),
        _clock = clock ?? DateTime.now,
        _allowed = allowed ?? (() => true);

  final CdnEdgeProber prober;
  final CdnScanPersistence persistence;
  final Random _random;
  final DateTime Function() _clock;
  final bool Function() _allowed;
  final int concurrency;
  final int maxProbes;
  final int targetUsable;
  final Duration maxDuration;
  final int namesEdges;
  final Set<CdnFamily> families;

  static const int topCount = 10;

  CdnScanPhase _phase = CdnScanPhase.idle;
  CdnScanPhase get phase => _phase;

  bool get running =>
      _phase == CdnScanPhase.names ||
      _phase == CdnScanPhase.sweep ||
      _phase == CdnScanPhase.confirm;

  /// Probes finished in this run (or in the saved one).
  int _tested = 0;
  int get tested => _tested;

  /// The probe budget the progress reads against.
  int get budget => maxProbes;

  final Map<String, CdnEdgeResult> _edges = {};

  CdnScanRecord? _saved;

  /// The settings the last apply replaced (undo / restore).
  CdnSettingsSnapshot? get previous => _saved?.previous;

  /// When the shown results were produced (null = never).
  DateTime? get resultsAt => _runAt ?? _saved?.at;
  DateTime? _runAt;

  bool _loaded = false;
  bool get loaded => _loaded;

  /// Every edge that answered (passes ≥ 1), ranked.
  List<CdnEdgeResult> get ranked {
    final l = _edges.values.where((e) => e.passes > 0).toList()
      ..sort(CdnEdgeResult.compare);
    return l;
  }

  /// The rows the page shows: the best [topCount].
  List<CdnEdgeResult> get top => ranked.take(topCount).toList();

  int get usableCount => _edges.values.where((e) => e.usable).length;
  int get foundCount => _edges.values.where((e) => e.passes > 0).length;

  /// What «Use these» would write now (null = nothing usable yet).
  CdnApplyPlan? get plan => planCdnApply(ranked);

  /// Server names that passed in step 1, per family (best first).
  final Map<CdnFamily, List<String>> workingSnis = {};

  Completer<void>? _abort;
  int _gen = 0;

  Future<void> load() async {
    final rec = CdnScanRecord.decode(await persistence.read());
    _saved = rec;
    if (rec != null && !running && _edges.isEmpty) {
      for (final r in rec.results) {
        _edges[r.ip] = r;
      }
      _tested = rec.tested;
      if (_phase == CdnScanPhase.idle && rec.results.any((r) => r.usable)) {
        _phase = CdnScanPhase.done;
      }
    }
    _loaded = true;
    notifyListeners();
  }

  /// Records the settings an apply replaced (persisted with the results).
  Future<void> rememberPrevious(CdnSettingsSnapshot snapshot) async {
    final base = _saved ??
        CdnScanRecord(at: resultsAt ?? _clock(), tested: _tested, results: top);
    _saved = base.copyWith(previous: snapshot);
    await persistence.write(_saved!.encode());
    notifyListeners();
  }

  Future<void> forgetPrevious() async {
    if (_saved == null) return;
    _saved = _saved!.copyWith(clearPrevious: true);
    await persistence.write(_saved!.encode());
    notifyListeners();
  }

  /// Stops a run; what was found stays (and is saved).
  void stop() {
    if (!running) return;
    _finish(byUser: true);
  }

  /// Called when the environment stops allowing probes mid-run.
  void block() {
    if (!running) {
      _phase = CdnScanPhase.blocked;
      notifyListeners();
      return;
    }
    _finish(blocked: true);
  }

  @override
  void dispose() {
    _gen++;
    _abort?.complete();
    _abort = null;
    super.dispose();
  }

  // ------------------------------------------------------------------ run

  late CdnCandidateSampler _sampler;
  final List<CdnEdgeResult> _retests = [];
  final Set<String> _inFlight = {};
  final Map<CdnFamily, int> _sniTurn = {};
  bool _sweepClosed = false;
  int _unreachable = 0;
  DateTime? _startedAt;

  Future<void> start() async {
    if (running) return;
    if (!_allowed()) {
      _phase = CdnScanPhase.blocked;
      notifyListeners();
      return;
    }
    final gen = ++_gen;
    _abort = Completer<void>();
    _edges.clear();
    _retests.clear();
    _inFlight.clear();
    workingSnis.clear();
    _sniTurn.clear();
    _tested = 0;
    _unreachable = 0;
    _sweepClosed = false;
    _startedAt = _clock();
    _runAt = null;
    _sampler = CdnCandidateSampler(random: _random, families: families);
    _phase = CdnScanPhase.names;
    notifyListeners();

    await _namesStep(gen);
    if (gen != _gen || !running) return;
    if (_isOffline()) {
      _finish(offline: true);
      return;
    }
    _phase = CdnScanPhase.sweep;
    notifyListeners();
    await Future.wait([for (var i = 0; i < concurrency; i++) _worker(gen)]);
    if (gen != _gen || !running) return;
    if (_isOffline()) {
      _finish(offline: true);
      return;
    }

    // Step 3 — one more probe for each of the top rows (stability).
    _phase = CdnScanPhase.confirm;
    notifyListeners();
    final finals = top.where((e) => e.passes > 0 && e.attempts < 3).toList();
    await _pool(gen, finals, (e) => _probeEdge(gen, e));
    if (gen != _gen || !running) return;
    _finish();
  }

  bool _isOffline() =>
      _tested >= 8 && foundCount == 0 && _unreachable >= _tested * 0.9;

  Future<void> _namesStep(int gen) async {
    final jobs = <(CdnFamily, String, String)>[];
    for (final f in families) {
      final spec = cdnSpecOf(f);
      for (final ip in _sampler.warmupEdges(f, namesEdges)) {
        for (final sni in spec.snis) {
          jobs.add((f, ip, sni));
        }
      }
    }
    final wins = <CdnFamily, Map<String, List<int>>>{};
    await _pool(gen, jobs, (job) async {
      final (f, ip, sni) = job;
      final r = await _probe(gen, ip, sni, f);
      if (r == null) return;
      _sampler.record(
          f == CdnFamily.bunny ? CdnSource.bunnyEdge : CdnSource.akamaiSeed, r.ok);
      if (r.ok) {
        (wins[f] ??= {})
            .putIfAbsent(sni, () => <int>[])
            .add(r.totalMs ?? r.tlsMs ?? 0);
        _recordPass(ip, f, sni, r);
      } else {
        _recordFail(ip, f, sni);
      }
    });
    for (final f in families) {
      final w = wins[f] ?? {};
      final names = w.keys.toList()
        ..sort((a, b) {
          final c = w[b]!.length.compareTo(w[a]!.length);
          if (c != 0) return c;
          int med(List<int> l) => (([...l]..sort())[l.length ~/ 2]);
          return med(w[a]!).compareTo(med(w[b]!));
        });
      workingSnis[f] = names;
      // No name got through: the sweep rotates every name of this CDN (the
      // known edges may be the blocked ones, not the names), and the
      // sampler's running hit rate — seeded by this step — shrinks the
      // share of a CDN that keeps failing here.
    }
  }

  String _sniFor(CdnFamily f) {
    final spec = cdnSpecOf(f);
    final ok = workingSnis[f] ?? const <String>[];
    final turn = _sniTurn[f] = (_sniTurn[f] ?? -1) + 1;
    if (ok.isEmpty) return spec.snis[turn % spec.snis.length];
    // Mostly the best name; every fourth probe the runner-up (keeps a
    // second working name measured for the apply's SNI list).
    if (ok.length > 1 && turn % 4 == 3) return ok[1];
    return ok.first;
  }

  bool get _budgetLeft {
    if (_tested + _inFlight.length >= maxProbes) return false;
    if (usableCount >= targetUsable) return false;
    if (_startedAt != null && _clock().difference(_startedAt!) >= maxDuration) {
      return false;
    }
    return true;
  }

  Future<void> _worker(int gen) async {
    while (gen == _gen && running) {
      if (!_allowed()) {
        block();
        return;
      }
      if (_isOffline()) return;
      // Retests first: they turn a pass into a usable edge.
      if (_retests.isNotEmpty) {
        final e = _retests.removeAt(0);
        await _probeEdge(gen, e);
        continue;
      }
      if (!_sweepClosed && !_budgetLeft) _sweepClosed = true;
      if (_sweepClosed) {
        // Wait for the retests still in flight elsewhere to land.
        if (_inFlight.isEmpty) return;
        await Future<void>.delayed(const Duration(milliseconds: 40));
        continue;
      }
      final c = _sampler.next();
      if (c == null) {
        _sweepClosed = true;
        continue;
      }
      final sni = _sniFor(c.family);
      final r = await _probe(gen, c.ip, sni, c.family);
      if (r == null) return;
      _sampler.record(c.source, r.ok);
      if (r.ok) {
        final e = _recordPass(c.ip, c.family, sni, r);
        if (!e.usable) _retests.add(e);
      } else {
        _recordFail(c.ip, c.family, sni);
      }
    }
  }

  Future<void> _probeEdge(int gen, CdnEdgeResult e) async {
    final r = await _probe(gen, e.ip, e.sni, e.family);
    if (r == null) return;
    if (r.ok) {
      _recordPass(e.ip, e.family, e.sni, r);
    } else {
      _recordFail(e.ip, e.family, e.sni);
      // A single slip: one tie-break try (two passes of three = usable).
      if (e.passes == 1 && e.attempts == 2 && _phase == CdnScanPhase.sweep) {
        _retests.add(e);
      }
    }
  }

  /// One probe; null when the run is gone (cancel/dispose).
  Future<CdnProbeResult?> _probe(
    int gen,
    String ip,
    String sni,
    CdnFamily f,
  ) async {
    final token = '$ip|$sni|${_random.nextInt(1 << 30)}';
    _inFlight.add(token);
    final abort = _abort;
    CdnProbeResult r;
    try {
      r = await prober.probe(ip, sni, cdnSpecOf(f), abort: abort?.future);
    } catch (e) {
      r = CdnProbeResult(
        ip: ip,
        sni: sni,
        family: f,
        outcome: CdnProbeOutcome.tlsError,
        detail: '$e',
      );
    } finally {
      _inFlight.remove(token);
    }
    if (gen != _gen || !running) return null;
    if (r.outcome == CdnProbeOutcome.cancelled) return null;
    _tested++;
    if (r.networkDown) _unreachable++;
    notifyListeners();
    return r;
  }

  CdnEdgeResult _recordPass(String ip, CdnFamily f, String sni, CdnProbeResult r) {
    final e = _edges[ip] ??= CdnEdgeResult(ip: ip, family: f, sni: sni);
    if (e.passes == 0) e.sni = sni;
    e.attempts++;
    e.samples.add(r.totalMs ?? r.tlsMs ?? 0);
    return e;
  }

  void _recordFail(String ip, CdnFamily f, String sni) {
    final e = _edges[ip];
    if (e != null) {
      e.attempts++;
    } else {
      // Remember the miss only for edges never seen passing: they are not
      // shown and not saved, but a duplicate draw is skipped.
      _edges[ip] = CdnEdgeResult(ip: ip, family: f, sni: sni, attempts: 1);
    }
  }

  Future<void> _pool<T>(int gen, List<T> items, Future<void> Function(T) run) async {
    var i = 0;
    Future<void> lane() async {
      while (gen == _gen && running && i < items.length) {
        if (!_allowed()) {
          block();
          return;
        }
        final item = items[i++];
        await run(item);
      }
    }

    await Future.wait([for (var k = 0; k < min(concurrency, items.length); k++) lane()]);
  }

  void _finish({bool byUser = false, bool offline = false, bool blocked = false}) {
    _gen++;
    _abort?.complete();
    _abort = null;
    _retests.clear();
    _runAt = _clock();
    if (blocked) {
      _phase = CdnScanPhase.blocked;
    } else if (offline) {
      _phase = CdnScanPhase.offline;
    } else if (usableCount > 0) {
      _phase = byUser ? CdnScanPhase.stopped : CdnScanPhase.done;
    } else {
      _phase = byUser ? CdnScanPhase.stopped : CdnScanPhase.empty;
    }
    // Save what is worth reopening: the answered edges (top rows).
    if (foundCount > 0) {
      _saved = CdnScanRecord(
        at: _runAt!,
        tested: _tested,
        results: top,
        previous: _saved?.previous,
      );
      unawaited(persistence.write(_saved!.encode()));
    }
    notifyListeners();
  }
}
