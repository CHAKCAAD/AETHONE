/// Shadow Mode — the app-side hub (docs/shadow-mode.md §4).
///
/// Owns the schedule, the in-flight round, the history, the scores, the
/// anomaly tracker and the advisory. It is a [ChangeNotifier] for the
/// settings page; Auto (IAPE/AHRE) may read [advisory] — read-only.
///
/// Guarantees (each covered by test/shadow_*_test.dart):
///  * OFF by default; while off it opens no socket and records nothing;
///  * one round at a time (a second request joins the running one);
///  * at most [maxParallelTargets] routes probed at once, each route's
///    destinations one after the other, each probe bounded by
///    [probeTimeout];
///  * every round is bound to the session stamp it started on: a session
///    change (new walk, reconnect, protocol change, mode change, port
///    change) or a network change mid-round cancels it and files whatever
///    it already measured as INVALID;
///  * [setEnabled] false / [dispose] cancel the in-flight round, close
///    its sockets and stop the timer at once;
///  * it never starts, stops or reconfigures an engine, never touches the
///    VpnService / TUN / WFP / system proxy, Kill Switch or Family Shield:
///    it only dials loopback listeners that already exist (and, where the
///    capability map proves the path, the WARP edge preflight targets).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tunnel_probe.dart' show SocksCredentials, TunnelProbe;
import '../ahre/preflight.dart' show PreflightProbeKind, ProbeVerdict;
import 'probe_engine.dart';
import 'shadow_auto_feed.dart';
import 'shadow_capability.dart';
import 'shadow_destinations.dart';
import 'shadow_history.dart';
import 'shadow_insight.dart';
import 'shadow_model.dart';
import 'shadow_policy.dart';
import 'shadow_probe.dart';
import 'shadow_release.dart';
import 'shadow_scorer.dart';
import 'shadow_selftest.dart';
import 'shadow_store.dart';

export 'probe_engine.dart';
export 'shadow_auto_feed.dart';
export 'shadow_capability.dart';
export 'shadow_destinations.dart';
export 'shadow_history.dart';
export 'shadow_insight.dart';
export 'shadow_memory.dart';
export 'shadow_model.dart';
export 'shadow_release.dart';
export 'shadow_policy.dart';
export 'shadow_scorer.dart';
export 'shadow_store.dart';

/// Feature flags.
///
/// [autoFeed] is the BUILD-TIME KILL SWITCH of the Auto evidence path
/// (docs §14.6). v1 shipped it off because nothing consumed it; v2 has a
/// bounded, gated consumer in IAPE and AHRE, so it defaults ON — but it
/// only ever acts while the user has turned Shadow ON (itself off by
/// default) AND left «let Auto use these measurements» on. A build with
/// `--dart-define=AETHONE_SHADOW_AUTO_FEED=false` removes the path.
abstract final class ShadowFlags {
  static const bool autoFeed =
      bool.fromEnvironment('AETHONE_SHADOW_AUTO_FEED', defaultValue: true);
}

/// v1 name of the legacy prefs location (kept for the migration seam).
typedef PrefsShadowKv = LegacyPrefsShadowKv;

/// Reads the device conditions (network key, metered, power, visibility).
typedef ShadowEnvironmentReader = Future<ShadowEnvironment> Function();

/// The live session (the adapter's [ShadowSessionSnapshot]).
typedef ShadowSessionReader = ShadowSessionSnapshot Function();

class ShadowHub extends ChangeNotifier {
  ShadowHub({
    ShadowKv? kv,
    int Function()? clock,
    ShadowSocksProbe socksProbe = const ShadowSocksProbe(),
    ShadowWireProbe? wireProbe,
    math.Random? random,
    this.autoSchedule = true,
    this.probeTimeout = const Duration(seconds: 12),
    this.persistPrefs = true,
    ProbeEngine? probeEngine,
    Future<ProbeEnginePaths?> Function()? probePaths,
    this.available = true,
  })  : _engine = probeEngine ?? ProbeEngine.instance,
        _probePathsReader = probePaths ?? ProbeEnginePaths.resolve,
        _history = ShadowHistory(kv ??
            FileShadowKv(
              directory: FileShadowKv.platformDirectory,
              legacy: LegacyPrefsShadowKv(),
            )),
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _socks = socksProbe,
        _wire = wireProbe,
        _rnd = random ?? math.Random();

  /// The app's hub. Gated by [ShadowRelease.enabled] (default OFF): in a
  /// normal build it never loads, never runs and never feeds Auto, whatever
  /// the user stored in an earlier build.
  static final ShadowHub instance =
      ShadowHub(available: ShadowRelease.enabled);

  /// False: Shadow is withdrawn from this build (shadow_release.dart). The
  /// hub then stays OFF for good — [load] reads nothing, [setEnabled] and
  /// [setProbeOptIn] refuse to turn anything on, no round, passive sample,
  /// probe-engine run or Auto evidence ever happens. Test hubs default to
  /// true so the core logic stays testable directly.
  final bool available;

  static const String _enabledKey = 'aethone.shadow.enabled';
  static const String _activityKey = 'aethone.shadow.activity';
  static const String _autoFeedKey = 'aethone.shadow.autoFeed';
  static const String _probeKey = 'aethone.shadow.probeEngine';

  // ------------------------------------------------ v4: probe engine
  final ProbeEngine _engine;
  final Future<ProbeEnginePaths?> Function() _probePathsReader;
  ProbeEnginePaths? _probePaths;
  bool _probePathsRead = false;
  bool _probeOptIn = false;
  ShadowEnvironment? _lastEnv;
  int? _lastEngineRunMs;
  final Map<String, int> _engineLastRun = {};
  final Map<String, ProbeRunResult> _engineLast = {};

  /// The user's informed opt-in to the separate probe engine (default off).
  bool get probeOptIn => _probeOptIn;

  /// The last probe-engine run per row key (UI: level, time, cleanup).
  Map<String, ProbeRunResult> get engineResults =>
      Map.unmodifiable(_engineLast);
  Map<String, int> get engineRunAt => Map.unmodifiable(_engineLastRun);
  ProbeEngine get probeEngine => _engine;

  Future<void> setProbeOptIn(bool v) async {
    if (v && !available) return;
    if (_probeOptIn == v) return;
    _probeOptIn = v;
    if (!v) await stopProbeEngine();
    _rebuild();
    if (persistPrefs) {
      try {
        await (await SharedPreferences.getInstance()).setBool(_probeKey, v);
      } catch (_) {}
    }
  }

  /// Stops a running probe engine now and invalidates the round it belongs
  /// to (a cancelled run is INVALID, never a route failure). Lifecycle /
  /// Shadow off / opt-in off.
  Future<void> stopProbeEngine() async {
    if (_engine.busy) _cancel?.cancel();
    await _engine.shutdown();
  }

  /// v4 — whether the probe engine may run beside the current session and
  /// conditions, or why not (pure over cached inputs).
  ProbeAvailability probeAvailability() {
    if (!ProbeEngineFlags.engine) return ProbeAvailability.off;
    final paths = _probePaths;
    if (_probePathsRead && (paths == null || !paths.installed)) {
      return ProbeAvailability.off;
    }
    if (!_probeOptIn) {
      return const ProbeAvailability.unavailable(ShadowLimit.probeOptInOff);
    }
    if (!_probePathsRead) return ProbeAvailability.off;
    final env = _lastEnv;
    if (env != null && !ShadowScheduler.probeEngineAllowed(env)) {
      return const ProbeAvailability.unavailable(ShadowLimit.resourcePolicy);
    }
    return const ProbeAvailability.available();
  }

  Future<void> _readProbePaths() async {
    if (_probePathsRead) return;
    try {
      _probePaths = await _probePathsReader();
    } catch (_) {
      _probePaths = null;
    }
    _probePathsRead = true;
  }
  static const int maxParallelTargets = 2;

  final ShadowHistory _history;
  final int Function() _clock;
  final ShadowSocksProbe _socks;
  ShadowWireProbe? _wire;
  final math.Random _rnd;
  final bool autoSchedule;
  final Duration probeTimeout;
  final bool persistPrefs;
  final ShadowScorer scorer = const ShadowScorer();
  final ShadowAnomalyTracker anomalies = ShadowAnomalyTracker();
  final ShadowRecommender recommender = ShadowRecommender();

  /// v2 — confidence learning (how well scores predict the next round).
  final ShadowCalibration calibration = ShadowCalibration();

  ShadowSessionReader _session = () => ShadowSessionSnapshot.idle;
  ShadowEnvironmentReader _env = () async =>
      const ShadowEnvironment(networkKey: 'c:unknown:v4');

  /// The loopback-gate credentials (Family Shield 2.1) — read at probe
  /// time from the same source the adapter's own probe uses.
  SocksCredentials? Function() credentials =
      () => TunnelProbe.sessionCredentials;

  bool _enabled = false;
  bool _autoFeedEnabled = true;
  ShadowActivity _activity = ShadowActivity.balanced;
  final Map<String, ({int atMs, bool ok})> _lastPassive = {};

  /// v2 — at most one passive (adapter health-trace) sample per route per
  /// this window unless the outcome flips. v1 filed every trace (~every
  /// 30 s healthy, every 5 s degraded): the active route then had ~20× the
  /// samples of a leg probed by rounds — its score, confidence and EWMA
  /// were on a different footing from the alternatives it was compared
  /// with, and it crowded the 400-per-route cap to ~1.5 h.
  static const Duration passiveEvery = Duration(minutes: 2);
  bool _disposed = false;
  Timer? _timer;
  Future<void>? _inFlight;
  ShadowCancel? _cancel;
  int _round = 0;
  int _offlineRounds = 0;
  String? _lastStamp;
  String? _lastNetworkKey;
  ShadowPlan? _plan;
  int? _lastRoundAtMs;
  int? _nextRoundAtMs;
  int _bytesEstimate = 0;
  int? _lastPersistMs;
  static const Duration persistEvery = Duration(minutes: 5);
  final Map<String, int> _listenerDownStreak = {};
  final Set<String> _checking = <String>{};
  ShadowAdvisory _advisory = ShadowAdvisory.empty;

  // ---------------------------------------------------------------- state

  bool get enabled => _enabled;

  /// The live session as Shadow sees it (read-only).
  ShadowSessionSnapshot get session => _session();

  /// Test seam: the network key evidence is scored under before any round.
  @visibleForTesting
  void debugSetNetworkKey(String key) {
    _lastNetworkKey = key;
    _rebuild();
  }

  /// Test/UI seam: re-derive the advisory now.
  void refresh() => _rebuild();
  ShadowActivity get activity => _activity;
  bool get running => _inFlight != null;
  ShadowPlan? get plan => _plan;
  int? get lastRoundAtMs => _lastRoundAtMs;
  int? get nextRoundAtMs => _nextRoundAtMs;
  int get roundsRun => _round;

  /// Consecutive rounds that looked like a network-wide outage.
  int get offlineRounds => _offlineRounds;

  /// Upper-bound estimate of the bytes Shadow moved since the app started.
  int get bytesEstimate => _bytesEstimate;
  List<ShadowSample> get samples => _history.samples;
  ShadowHistory get history => _history;

  /// The read-only feed. Empty while Shadow is off.
  ShadowAdvisory get advisory => _enabled ? _advisory : ShadowAdvisory.empty;

  /// v2 — «let Auto use these measurements» (default on; only matters
  /// while Shadow itself is on).
  bool get autoFeedEnabled => _autoFeedEnabled;

  /// Whether Auto may read Shadow evidence right now.
  bool autoFeedActive({bool? flag}) =>
      available && (flag ?? ShadowFlags.autoFeed) && _enabled &&
      _autoFeedEnabled;

  /// v2 — the evidence Auto (IAPE/AHRE) may use for a walk on
  /// [networkKey]: null unless [autoFeedActive], the evidence belongs to
  /// that network and is not empty. Built fresh from the history (pure;
  /// microseconds). See shadow_auto_feed.dart for every gate.
  /// docs §15.6 — inputs for the on-device self-test (privacy-safe report).
  ///
  /// docs §16 (B10): the decisions default to the bound reader — the
  /// Settings page called this without them, so the self-test always said
  /// «none this session».
  ShadowSelfInputs selfTestInputs({
    List<Map<String, Object?>>? failoverDecisions,
  }) => ShadowSelfInputs(
    enabled: _enabled,
    autoFeedFlag: ShadowFlags.autoFeed,
    autoFeedToggle: _autoFeedEnabled,
    samples: List.unmodifiable(_history.samples),
    memory: _history.memory,
    evidenceFor: autoEvidence,
    currentNetworkKey: _lastNetworkKey,
    bytesEstimate: _bytesEstimate,
    roundsRun: _round,
    failoverDecisions: failoverDecisions ?? _safeDecisions(),
  );

  /// docs §16 — the live AHRE session's failover decisions (route keys
  /// and reason codes only; empty when none / not bound).
  List<Map<String, Object?>> get failoverDecisions => _safeDecisions();

  List<Map<String, Object?>> Function() _decisions = () => const [];
  List<Map<String, Object?>> _safeDecisions() {
    try {
      return _decisions();
    } catch (_) {
      return const [];
    }
  }

  ShadowAutoEvidence? autoEvidence(String networkKey, {bool? flag}) {
    if (!available || !autoFeedActive(flag: flag) || _disposed) return null;
    if (_lastNetworkKey == null || _lastNetworkKey != networkKey) return null;
    // docs §16 (B4): an unidentified network ('c:unknown:*' — the platform
    // read failed, or Windows, which has no network-context reader) is not
    // ONE network: evidence filed under it may come from any network.
    if (!ShadowAutoPolicy.identifiable(networkKey)) return null;
    final e = ShadowAutoPolicy.build(
      entries: _advisory.entries,
      samples: _history.samples,
      nowMs: _clock(),
      networkKey: networkKey,
      scorer: scorer,
    );
    return e.isEmpty ? null : e;
  }

  /// What Auto may consume: null unless [ShadowFlags.autoFeed] is on and
  /// the advisory is fresh and belongs to the current session.
  ShadowAdvisory? advisoryForAuto({bool? flag}) {
    if (!autoFeedActive(flag: flag)) return null;
    final s = _session();
    if (!s.connected || _advisory.sessionStamp != s.stamp) return null;
    if (_clock() - _advisory.atMs > scorer.staleAfter.inMilliseconds) {
      return null;
    }
    return _advisory;
  }

  // ------------------------------------------------------------- wiring

  void bind({
    required ShadowSessionReader session,
    ShadowEnvironmentReader? environment,
    List<Map<String, Object?>> Function()? failoverDecisions,
  }) {
    _session = session;
    if (environment != null) _env = environment;
    if (failoverDecisions != null) _decisions = failoverDecisions;
  }

  Future<void> load() async {
    if (!available) {
      // Withdrawn build: no history read, the stored «on» is ignored (left
      // as is, never deleted), nothing is scheduled.
      _enabled = false;
      _probeOptIn = false;
      return;
    }
    await _history.load(nowMs: _clock());
    // docs §17.9: the Brier calibration survives a restart (it can only
    // LOWER confidence, so a restored window never inflates trust).
    calibration.loadJson(_history.loadedCalibration);
    if (persistPrefs) {
      try {
        final p = await SharedPreferences.getInstance();
        _enabled = p.getBool(_enabledKey) ?? false;
        _autoFeedEnabled = p.getBool(_autoFeedKey) ?? true;
        _probeOptIn = p.getBool(_probeKey) ?? false;
        final a = p.getString(_activityKey);
        _activity = ShadowActivity.values.firstWhere(
          (x) => x.name == a,
          orElse: () => ShadowActivity.balanced,
        );
      } catch (_) {
        _enabled = false;
      }
    }
    _rebuild();
    if (_enabled) _schedule(const Duration(seconds: 30));
  }

  Future<void> setEnabled(bool v) async {
    if (v && !available) return;
    if (_enabled == v) return;
    _enabled = v;
    if (!v) {
      _stopAll();
      recommender.reset();
      anomalies.reset();
      unawaited(_engine.shutdown());
      unawaited(flush());
    } else {
      _schedule(const Duration(seconds: 5));
    }
    _rebuild();
    if (persistPrefs) {
      try {
        await (await SharedPreferences.getInstance()).setBool(_enabledKey, v);
      } catch (_) {}
    }
  }

  Future<void> setAutoFeed(bool v) async {
    if (_autoFeedEnabled == v) return;
    _autoFeedEnabled = v;
    _rebuild();
    if (persistPrefs) {
      try {
        await (await SharedPreferences.getInstance()).setBool(_autoFeedKey, v);
      } catch (_) {}
    }
  }

  Future<void> setActivity(ShadowActivity a) async {
    if (_activity == a) return;
    _activity = a;
    if (_enabled && _inFlight == null) _schedule(_nextInterval());
    _rebuild();
    if (persistPrefs) {
      try {
        await (await SharedPreferences.getInstance())
            .setString(_activityKey, a.name);
      } catch (_) {}
    }
  }

  Future<void> clearHistory() async {
    _cancel?.cancel();
    await _history.clear();
    anomalies.reset();
    recommender.reset();
    calibration.reset();
    _lastPassive.clear();
    _listenerDownStreak.clear();
    _rebuild();
  }

  /// Called by the store/adapter on every state change: a session change
  /// cancels the in-flight round at once (its samples become invalid).
  void onSessionChanged() {
    if (_disposed || !available) return;
    final s = _session();
    if (_lastStamp != null && s.stamp != _lastStamp) {
      _cancel?.cancel();
      recommender.reset();
    }
    _lastStamp = s.connected ? s.stamp : null;
    if (_enabled && s.connected && _inFlight == null && _timer == null) {
      // A fresh session settles first (the adapter's own warm-up).
      _schedule(const Duration(seconds: 45));
    }
    _rebuild();
  }

  /// The adapter's own periodic health trace through the active route,
  /// reused instead of probing the same thing twice (dedupe).
  void recordActiveTrace({
    required int port,
    required bool ok,
    int? latencyMs,
    bool listenerAlive = true,
    bool? warp,
  }) {
    if (!available || !_enabled || _disposed) return;
    final s = _session();
    if (!s.connected || s.activePort != port || s.modeId == null) return;
    final net = _lastNetworkKey;
    if (net == null) return; // no round yet: network key unknown
    final key = 'active:${s.modeId!.name}';
    final now = _clock();
    var validity = const Validity.valid();
    if (ok &&
        warp == false &&
        exitExpectation(s.modeId!) == TraceExpectation.warp) {
      validity = const Validity.invalid(InvalidReason.attestationMismatch);
    }
    // v2 thinning: one passive sample per [passiveEvery] unless the
    // outcome flipped (a transition is always kept — detection stays
    // timely).
    final last = _lastPassive[key];
    if (last != null &&
        last.ok == ok &&
        now - last.atMs < passiveEvery.inMilliseconds) {
      return;
    }
    _lastPassive[key] = (atMs: now, ok: ok);
    final failure = ok
        ? FailureClass.none
        : listenerAlive
            ? FailureClass.protocolFailure
            : FailureClass.listenerDown;
    ShadowSample sample(MeasurementKind k, bool okk, {int? lat}) => ShadowSample(
          routeKey: key,
          destinationId: 'cf-trace-passive',
          kind: k,
          atMs: now,
          ok: okk,
          failure: okk ? FailureClass.none : failure,
          validity: validity,
          networkKey: net,
          latencyMs: lat,
        );
    _history.addAll([
      sample(MeasurementKind.experience, ok),
      if (ok && latencyMs != null)
        sample(MeasurementKind.pathQuality, true, lat: latencyMs),
    ], nowMs: now);
    _rebuild();
  }

  // ------------------------------------------------------------- rounds

  /// Runs one round now (the «check now» button; tests). Joins the round
  /// already in flight instead of starting a second one.
  Future<void> runRoundNow() {
    final f = _inFlight;
    if (f != null) return f;
    if (!available || !_enabled) return Future<void>.value();
    _timer?.cancel();
    _timer = null;
    final run = _runRound().whenComplete(() {
      _inFlight = null;
      _cancel = null;
      if (_enabled && !_disposed) _schedule(_nextInterval());
      _rebuild();
    });
    _inFlight = run;
    _rebuild();
    return run;
  }

  Duration _nextInterval() {
    final p = _plan;
    final base = p?.interval ??
        ShadowScheduler.stableInterval(_activity);
    return ShadowScheduler.jittered(base, _rnd);
  }

  void _schedule(Duration d) {
    if (!available || !autoSchedule || _disposed || !_enabled) return;
    _timer?.cancel();
    _nextRoundAtMs = _clock() + d.inMilliseconds;
    _timer = Timer(d, () {
      _timer = null;
      unawaited(runRoundNow());
    });
  }

  void _stopAll() {
    _timer?.cancel();
    _timer = null;
    _nextRoundAtMs = null;
    _cancel?.cancel();
  }

  bool _degraded() {
    for (final e in _advisory.entries) {
      if (e.anomaly.kind != AnomalyKind.none) return true;
      if (e.status == ShadowRouteStatus.failing) return true;
      final r = e.score?.recentFailureRate;
      if (r != null && r > 0.3) return true;
    }
    return false;
  }

  Future<void> _runRound() async {
    final cancel = ShadowCancel();
    _cancel = cancel;
    final session = _session();
    _lastStamp = session.connected ? session.stamp : null;
    ShadowEnvironment env;
    try {
      env = await _env();
    } catch (_) {
      env = const ShadowEnvironment(networkKey: 'c:unknown:v4', powerKnown: false);
    }
    if (cancel.isCancelled) return;
    _lastEnv = env;
    await _readProbePaths();
    final plan = ShadowScheduler.plan(
      enabled: _enabled,
      session: session,
      env: env,
      activity: _activity,
      degraded: _degraded(),
      consecutiveOfflineRounds: _offlineRounds,
    );
    _plan = plan;
    if (!plan.runs) return;
    if (_session().stamp != session.stamp) return; // moved while reading env
    if (_lastNetworkKey != null && _lastNetworkKey != env.networkKey) {
      // A new network: old evidence is not this network's; the advisory
      // starts over (history keeps it, filed under the old key).
      recommender.reset();
      anomalies.reset();
    }
    _lastNetworkKey = env.networkKey;
    final round = ++_round;
    final now = _clock();
    _lastRoundAtMs = now;

    // v4: at most ONE probe-engine row per round, and only when due —
    // the least recently measured protocol first (rotation).
    final avail = probeAvailability();
    String? engineKey;
    if (avail.available &&
        plan.includeLegs &&
        (_lastEngineRunMs == null ||
            now - _lastEngineRunMs! >=
                ShadowScheduler.probeEngineInterval(_activity).inMilliseconds ||
            now < _lastEngineRunMs!)) {
      final rows = ShadowCapability.map(session, probe: avail)
          .where((t) => t.viaProbeEngine)
          .toList()
        ..sort((a, b) => (_engineLastRun[a.route.key] ?? 0)
            .compareTo(_engineLastRun[b.route.key] ?? 0));
      if (rows.isNotEmpty) engineKey = rows.first.route.key;
    }
    final targets = ShadowCapability.map(session, probe: avail).where((t) {
      if (!t.probeable) return false;
      if (t.viaProbeEngine) return t.route.key == engineKey;
      // v2: the wire check beside an already-measured WARP route is a
      // supplement for Auto's per-wire evidence — every 3rd round only.
      if (t.supplement && round % 3 != 1) return false;
      if (t.method == ShadowProbeMethod.wire && !plan.includeWire) return false;
      if (!t.isActive && t.method == ShadowProbeMethod.socks && !plan.includeLegs) {
        return false;
      }
      // Back-off for a leg whose listener keeps refusing.
      final streak = _listenerDownStreak[t.route.key] ?? 0;
      if (streak >= 3 && round % 4 != 0) return false;
      return true;
    }).toList();

    final roundSamples = <ShadowSample>[];
    final queue = List<ShadowTarget>.of(targets);
    Future<void> worker() async {
      while (queue.isNotEmpty && !cancel.isCancelled) {
        final t = queue.removeAt(0);
        _checking.add(t.route.key);
        _rebuild();
        try {
          final got = switch (t.method) {
            ShadowProbeMethod.socks =>
              await _probeSocks(t, plan, round, env.networkKey, cancel),
            ShadowProbeMethod.engine =>
              await _probeEngine(t, plan, round, env.networkKey, cancel),
            _ => await _probeWire(t, round, env.networkKey, cancel),
          };
          roundSamples.addAll(got);
        } finally {
          _checking.remove(t.route.key);
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < math.min(maxParallelTargets, targets.length); i++)
        worker(),
    ]);

    // Bind the round to its session and network.
    var invalid = cancel.isCancelled && !_disposed && _enabled
        ? InvalidReason.sessionChanged
        : null;
    final after0 = _session();
    if (after0.stamp != session.stamp) invalid = InvalidReason.sessionChanged;
    // v2: the adapter's network sensor saw a disruption mid-round.
    if (invalid == null && after0.netEpoch != session.netEpoch) {
      invalid = InvalidReason.networkChanged;
    }
    if (invalid == null) {
      try {
        final after = await _env();
        if (after.networkKey != env.networkKey) {
          invalid = InvalidReason.networkChanged;
        }
      } catch (_) {}
    }
    if (!_enabled || _disposed) return; // turned off: record nothing
    var filed = roundSamples;
    if (invalid != null) {
      filed = [
        for (final s in roundSamples)
          s.failure == FailureClass.cancelled
              ? s
              : s.copyWith(validity: Validity.invalid(invalid)),
      ];
    } else {
      final byRoute = <String, List<ShadowSample>>{};
      for (final s in roundSamples) {
        byRoute.putIfAbsent(s.routeKey, () => []).add(s);
      }
      final control = !session.netKnown
          ? NetControl.unknown
          : !session.netUsable
              ? NetControl.down
              : session.netValidated
                  ? NetControl.validated
                  : NetControl.unknown;
      filed = ShadowRoundAnalysis.classifyNetwork(
        [
          for (final l in byRoute.values)
            ...ShadowRoundAnalysis.classifyRoute(l),
        ],
        targets: {for (final t in targets) t.route.key: t},
        control: control,
      );
      // v2 fix: `every` on an EMPTY list is true — v1 counted a round
      // with no experience verdict at all as «offline».
      final verdicts =
          filed.where((s) => s.kind == MeasurementKind.experience).toList();
      final offline = verdicts.isNotEmpty &&
          verdicts.every((s) => s.failure == FailureClass.networkOffline);
      _offlineRounds = offline ? _offlineRounds + 1 : 0;
    }
    if (invalid == null) _learnFromRound(filed, env.networkKey);
    _history.addAll(filed, nowMs: _clock());
    // Disk writes are throttled (the store is ~100-200 KB at its cap): at
    // most one every [persistEvery]; a kill loses at most that window.
    final t = _clock();
    if (_lastPersistMs == null || t - _lastPersistMs! >= persistEvery.inMilliseconds) {
      _lastPersistMs = t;
      try {
        await _persist();
      } catch (_) {}
    }
    _rebuild(observeAnomalies: invalid == null);
  }

  /// v4 — one probe-engine run: bring [t]'s protocol up in the separate
  /// process, measure end to end through its own listener with the same
  /// destinations and attestation as every other row, stop it.
  Future<List<ShadowSample>> _probeEngine(
    ShadowTarget t,
    ShadowPlan plan,
    int round,
    String net,
    ShadowCancel cancel,
  ) async {
    final paths = _probePaths;
    final tile = t.tile;
    if (paths == null || tile == null) return const [];
    _lastEngineRunMs = _clock();
    _engineLastRun[t.route.key] = _clock();
    final r = await _engine.run(
      paths: paths,
      tile: tile,
      h2: t.h2,
      cancel: cancel,
      measure: (port, creds) => _probeSocks(t, plan, round, net, cancel,
          port: port, creds: creds, useCreds: true),
      avoidPorts: {
        for (final x in ShadowCapability.map(_session()))
          if (x.port != null) x.port!,
      },
    );
    _engineLast[t.route.key] = r;
    _bytesEstimate += r.bytesEstimate;
    final at = _clock();
    final out = <ShadowSample>[];
    if (r.limit != null && r.bringUpMs == null) {
      return out; // did not run (identity back-off, busy, not installed)
    }
    final invalid = r.invalid == null ? null : Validity.invalid(r.invalid!);
    final up = r.level == MeasurementLevel.endToEnd ||
        r.level == MeasurementLevel.tunnelUp;
    out.add(ShadowSample(
      routeKey: t.route.key,
      destinationId: 'probe-bringup',
      kind: MeasurementKind.tunnelEstablishment,
      atMs: at,
      ok: up,
      failure: up ? FailureClass.none : r.failure,
      validity: invalid ?? const Validity.valid(),
      networkKey: net,
      latencyMs: up ? r.bringUpMs : null,
      round: round,
    ));
    if (!up && invalid == null && r.failure != FailureClass.none) {
      // The protocol did not come up on this network: end to end, that is
      // a failed experience (it counts against the route, like a dead leg).
      out.add(ShadowSample(
        routeKey: t.route.key,
        destinationId: 'probe-bringup',
        kind: MeasurementKind.experience,
        atMs: at,
        ok: false,
        failure: r.failure,
        validity: const Validity.valid(),
        networkKey: net,
        round: round,
      ));
    }
    // Two-layer modes: data without the inner-layer marker is NOT the
    // chain working (only the outer layer may have carried it).
    final chainOk = !ProbeTiles.twoLayer(tile) || r.innerReady;
    for (final s in r.samples) {
      out.add(chainOk
          ? s
          : s.copyWith(
              validity:
                  const Validity.invalid(InvalidReason.attestationMismatch)));
    }
    return out;
  }

  Future<List<ShadowSample>> _probeSocks(
    ShadowTarget t,
    ShadowPlan plan,
    int round,
    String net,
    ShadowCancel cancel, {
    int? port,
    SocksCredentials? creds,
    bool useCreds = false,
  }) async {
    final out = <ShadowSample>[];
    final dests = ShadowDestinations.forRound(round, extra: plan.extraDestinations);
    var first = true;
    final routeSamples = <ShadowSample>[];
    var validity = const Validity.valid();
    for (final d in dests) {
      if (cancel.isCancelled) break;
      final o = await _socks.probe(
        port: port ?? t.port!,
        destination: d,
        timeout: probeTimeout,
        cancel: cancel,
        credentials: useCreds ? creds : credentials(),
      );
      _bytesEstimate += ShadowDestinations.bytesPerProbeEstimate;
      final att = ShadowSocksProbe.attest(o, t.expectation);
      if (!att.isValid) validity = att;
      routeSamples.addAll(ShadowSocksProbe.samplesOf(
        o,
        routeKey: t.route.key,
        networkKey: net,
        atMs: _clock(),
        round: round,
        validity: const Validity.valid(),
        routeLevel: first,
      ));
      if (first && o.failure == FailureClass.listenerDown) {
        _listenerDownStreak[t.route.key] =
            (_listenerDownStreak[t.route.key] ?? 0) + 1;
        break; // nothing behind a dead listener; do not hammer it
      }
      if (first) _listenerDownStreak.remove(t.route.key);
      first = false;
    }
    // One attestation mismatch disqualifies the whole route's round.
    for (final s in routeSamples) {
      out.add(validity.isValid ? s : s.copyWith(validity: validity));
    }
    return out;
  }

  Future<List<ShadowSample>> _probeWire(
    ShadowTarget t,
    int round,
    String net,
    ShadowCancel cancel,
  ) async {
    final wire = _wire ??= ShadowWireProbe();
    final out = <ShadowSample>[];
    for (final target in ShadowWireProbe.targets) {
      if (cancel.isCancelled) break;
      final r = await wire.probe(target,
          timeout: const Duration(milliseconds: 2500), cancel: cancel);
      if (r == null) break;
      _bytesEstimate += target.kind == PreflightProbeKind.quicVn ? 1400 : 200;
      final f = ShadowWireProbe.failureOf(r.verdict);
      out.add(ShadowSample(
        routeKey: t.route.key,
        destinationId: 'warp-edge-${target.kind.name}',
        kind: MeasurementKind.wireReachability,
        atMs: _clock(),
        ok: f == FailureClass.none,
        failure: f,
        // v3 (docs §15.3): an INCONCLUSIVE wire probe (budget hit, probe
        // error) is unknown, not «network offline». v2 filed it as a valid
        // networkOffline sample, which alone raised the network-wide verdict
        // for 10 minutes and made IAPE retry instead of switching.
        validity: r.verdict == ProbeVerdict.inconclusive
            ? const Validity.invalid(InvalidReason.pathUncertain)
            : const Validity.valid(),
        networkKey: net,
        latencyMs: f == FailureClass.none ? r.ms : null,
        round: round,
      ));
    }
    return out;
  }

  /// v2 — per valid round: confidence calibration (did the score before
  /// the round predict it?) and the per-network memory.
  void _learnFromRound(List<ShadowSample> filed, String net) {
    final byRoute = <String, List<ShadowSample>>{};
    for (final s in filed) {
      byRoute.putIfAbsent(s.routeKey, () => []).add(s);
    }
    final now = _clock();
    byRoute.forEach((key, l) {
      final pts = ShadowRounds.of(key, l, networkKey: net, sinceMs: 0);
      if (pts.isEmpty) return;
      final p = pts.last;
      if (p.ok == null) return;
      for (final e in _advisory.entries) {
        if (e.target.route.key == key &&
            _advisory.networkKey == net &&
            e.score?.successRate != null &&
            e.score!.known) {
          calibration.observe(key, e.score!.successRate!, p.ok!);
        }
      }
      // docs §16 (B4): no per-network memory under the key every
      // unidentified network shares.
      if (!ShadowAutoPolicy.identifiable(net)) return;
      _history.memory
          .observe(net, key, okShare: p.ok!, latencyMs: p.latencyMs, nowMs: now);
    });
  }

  // -------------------------------------------------------------- views

  void _rebuild({bool observeAnomalies = false}) {
    if (_disposed) return;
    final session = _session();
    final now = _clock();
    final net = _lastNetworkKey ?? '';
    final entries = <ShadowAdvisoryEntry>[];
    for (final t in ShadowCapability.map(session, probe: probeAvailability())) {
      if (!t.probeable) {
        entries.add(ShadowAdvisoryEntry(
          target: t,
          score: null,
          status: ShadowRouteStatus.unavailable,
          anomaly: RouteAnomaly.none,
        ));
        continue;
      }
      final sc = scorer.score(t.route.key, _history.samples,
          nowMs: now,
          networkKey: net,
          confidenceFactor: calibration.factor(t.route.key));
      var anomaly = RouteAnomaly.none;
      final raw = anomalies.detect(t.route.key, _history.samples,
          nowMs: now, networkKey: net);
      if (observeAnomalies) {
        anomaly = anomalies.observe(t.route.key, raw, nowMs: now);
      } else if (raw != AnomalyKind.none) {
        anomaly = RouteAnomaly(raw, AnomalyPersistence.transient);
      }
      entries.add(ShadowAdvisoryEntry(
        target: t,
        score: sc,
        status: _statusOf(t, sc, now),
        anomaly: anomaly,
        trend: ShadowTrendAnalyzer.analyze(t.route.key, _history.samples,
            nowMs: now, networkKey: net),
        diagnosis: ShadowDiagnoser.diagnose(t.route.key, _history.samples,
            nowMs: now, networkKey: net),
      ));
    }
    // v2: same-conditions (same-round) comparison of every independent
    // alternative against the active route.
    String? activeKey;
    for (final e in entries) {
      if (e.target.isActive) activeKey = e.target.route.key;
    }
    final paired = <String, PairedComparison>{};
    if (activeKey != null) {
      for (final e in entries) {
        if (e.target.isActive ||
            e.target.category != ShadowCategory.independent ||
            !e.target.probeable) {
          continue;
        }
        paired[e.target.route.key] = ShadowPairing.compare(
            activeKey, e.target.route.key, _history.samples,
            nowMs: now, networkKey: net);
      }
    }
    final rec = _enabled && session.connected
        ? recommender.evaluate(entries, nowMs: now, paired: paired)
        : null;
    _advisory = ShadowAdvisory(
      atMs: now,
      networkKey: net,
      sessionStamp: session.stamp,
      entries: entries,
      recommendation: rec,
      paired: paired,
    );
    notifyListeners();
  }

  ShadowRouteStatus _statusOf(ShadowTarget t, ShadowScore sc, int now) {
    if (_checking.contains(t.route.key) && !sc.known) {
      return ShadowRouteStatus.checking;
    }
    if (sc.samples == 0 || sc.nEff == 0) {
      return _checking.contains(t.route.key)
          ? ShadowRouteStatus.checking
          : ShadowRouteStatus.unknown;
    }
    if (scorer.isStale(sc, now)) return ShadowRouteStatus.stale;
    final r = sc.recentFailureRate;
    if (r != null && r >= 0.5) return ShadowRouteStatus.failing;
    if (t.category == ShadowCategory.healthCheckOnly) {
      return ShadowRouteStatus.measured;
    }
    return sc.known ? ShadowRouteStatus.measured : ShadowRouteStatus.unknown;
  }

  /// Diagnostics export (no addresses — catalog ids and hashed keys only).
  String debugJson() => jsonEncode({
        'enabled': _enabled,
        'activity': _activity.name,
        'rounds': _round,
        'bytes': _bytesEstimate,
        'platform': Platform.operatingSystem,
        'samples': _history.length,
        'storeBytes': _history.lastPersistBytes,
        'networks': _history.memory.networks,
        'autoFeed': autoFeedActive(),
      });

  Future<void> _persist() => _history.persist(
      calibration: calibration.isEmpty ? null : calibration.toJson(),
      nowMs: _clock());

  /// docs §17.9 — writes the history, per-network memory and calibration
  /// NOW when anything changed since the last write. v1–v3 wrote at most
  /// once per [persistEvery] (5 min) and never on the way out, so a kill
  /// or a quit lost up to five minutes of measurements. Called by the app
  /// lifecycle (Android paused/detached, desktop hide/quit) through
  /// [ShadowLifecycle.flushAll]. Bounded by the caller; never throws.
  Future<void> flush() async {
    if (!available || !_history.dirty) return;
    _lastPersistMs = _clock();
    try {
      await _persist();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _stopAll();
    unawaited(_engine.shutdown());
    super.dispose();
  }
}
