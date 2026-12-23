// Deterministic AHRE failover simulator (docs/shadow-mode.md §15.5).
//
// Drives the REAL [SessionSupervisor] (pure state machine) against a
// scripted ground truth: which dependencies are up at each millisecond.
// No timers, no sockets: a discrete-event loop with a virtual clock.
//
// SIMULATED, not measured on a device. The timings below are modelling
// assumptions (health tick 5 s, successful dial 3 s, failed dial 15 s —
// AETHONE's listener + probe budgets are of that order), chosen to compare
// policies against each other, not to predict absolute recovery times.
import 'dart:math';

import 'package:aethone/connection/ahre/failover_intel.dart';
import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/preflight.dart' show WireEvidence;
import 'package:aethone/connection/ahre/session_supervisor.dart';
import 'package:aethone/core/app_assets.dart';

RouteCandidate simRoute(ProtocolId t) => RouteTiles.routeOf(t, h2: false)!;

/// Ground truth: which «dependencies» are up at time t (ms).
///  * `net`            — the device network reaches the Internet;
///  * `warp:<t>:<leg>` — the outer WARP edge on that transport/leg;
///  * `fam:<family>`   — the family's own servers (Tor / Psiphon / Lantern).
typedef Truth = bool Function(String dep, int t);

bool routeWorks(RouteCandidate r, Truth truth, int t) {
  if (!truth('net', t)) return false;
  final w = FailoverRanker.warpDependency(r);
  if (w != null && !truth(w, t)) return false;
  if (r.family != RouteFamily.warp && !truth('fam:${r.family.name}', t)) {
    return false;
  }
  if (r.shape == RouteShape.reverse && !truth('warp:service', t)) return false;
  return true;
}

class SimEvidence implements FailoverEvidenceSource {
  SimEvidence(this.obs, {this.networkWide = false, this.networkKey = 'net-A'});
  final Map<String, ({double p, double weight})> obs;
  @override
  final bool networkWide;
  @override
  final String networkKey;
  @override
  ({double p, double weight})? observeRouteKey(String k) => obs[k];
  @override
  ({double p, double weight})? observeRoute(RouteCandidate r) => obs[r.key];
  @override
  WireEvidence? get wire => null;
}

/// What Shadow would report at time t: the ground truth of the OBSERVABLE
/// routes as it was [lagMs] earlier (Shadow rounds are minutes apart), with
/// an optional error rate, plus the network-wide verdict (same lag).
typedef EvidenceModel = FailoverEvidenceSource? Function(int t, Random rng);

EvidenceModel shadowModel(
  Truth truth,
  List<RouteCandidate> observable, {
  int lagMs = 90000,
  double errorRate = 0,
  double weight = 0.4,
  bool wide = true,
  String networkKey = 'net-A',
}) => (t, rng) {
  final tt = max(0, t - lagMs);
  final obs = <String, ({double p, double weight})>{};
  for (final r in observable) {
    var ok = routeWorks(r, truth, tt);
    if (errorRate > 0 && rng.nextDouble() < errorRate) ok = !ok;
    obs[r.key] = (p: ok ? 0.95 : 0.05, weight: weight);
  }
  return SimEvidence(
    obs,
    networkWide: wide && !truth('net', tt),
    networkKey: networkKey,
  );
};

class SimResult {
  SimResult({
    required this.recovered,
    required this.ttrMs,
    required this.switches,
    required this.oscillations,
    required this.wrongAttribution,
    required this.dials,
    required this.endRoute,
    required this.decisions,
    this.crossNetEvidence = 0,
  });
  final bool recovered;

  /// Decisions that used Shadow evidence while the device was on another
  /// network than the session's (production flips only).
  final int crossNetEvidence;

  /// From the first failed health check to the first connected state on a
  /// working route (or to the horizon when never recovered).
  final int ttrMs;
  final int switches;

  /// A → B → A inside one run.
  final int oscillations;

  /// Switches made while the network itself was down, plus switches to a
  /// route sharing a dependency that was down while a working route with
  /// no such dependency was admitted.
  final int wrongAttribution;
  final int dials;
  final String? endRoute;
  final List<FailoverDecision> decisions;
}

class FailoverSim {
  FailoverSim({
    required this.routes,
    required this.truth,
    this.evidence,
    this.osSeesNetwork = false,
    this.horizonMs = 15 * 60 * 1000,
    this.healthEveryMs = 5000,
    this.dialOkMs = 3000,
    this.dialFailMs = 15000,
    this.seed = 1,
    this.networkSwitchAtMs,
    this.pinnedKey,
    this.lossRate = 0,
    this.clockJumpAtMs,
    this.clockJumpMs = 0,
    this.prodFlipsAtMs = const [],
  });

  /// routes[0] is the live route; the rest is the admitted failover list in
  /// the scorer's order.
  final List<RouteCandidate> routes;
  final Truth truth;
  final EvidenceModel? evidence;

  /// The OS network sensor reports loss/usable (Android validated network).
  /// False models an upstream outage the OS does not see (or Windows, which
  /// has no OS validated signal).
  final bool osSeesNetwork;
  final int horizonMs;
  final int healthEveryMs;
  final int dialOkMs;
  final int dialFailMs;
  final int seed;
  final int? networkSwitchAtMs;
  final String? pinnedKey;

  /// docs §16 — harder conditions:
  /// [lossRate]: share of health checks of a WORKING active route that
  /// still fail (intermittent / partial loss, slow-but-alive timeouts).
  final double lossRate;

  /// The wall clock that stamps events jumps by [clockJumpMs] (negative =
  /// set back) at [clockJumpAtMs]; the simulation's own time stays true.
  final int? clockJumpAtMs;
  final int clockJumpMs;

  /// PRODUCTION network changes: the device moves to another network at
  /// each of these times (A→B→A…). As in the adapter's AHRE loop, the
  /// supervisor gets NO network event — only a tunDown (the tunnel dies
  /// with the old network) — and, with the §16 adapter, observeNetwork().
  final List<int> prodFlipsAtMs;

  /// The network key at [t] for [prodFlipsAtMs].
  String netKeyAt(int t) =>
      prodFlipsAtMs.where((f) => f <= t).length.isEven ? 'net-A' : 'net-B';

  /// [hardening] false = the v3 supervisor and the pre-§16 adapter (no
  /// network observation, every failed dial conclusive).
  SimResult run({required bool intel, bool hardening = true}) {
    final rng = Random(seed);
    final lossRng = Random(seed * 31 + 7);
    final live = routes.first;
    final sup = SessionSupervisor(
      failoverRoutes: routes,
      intel: intel,
      hardening: hardening,
      evidence: evidence == null ? null : () => evidence!(_now, rng),
      pinnedKey: pinnedKey,
    );
    _now = 0;
    final observe = intel && hardening;
    int stamp(int t) =>
        clockJumpAtMs != null && t >= clockJumpAtMs! ? t + clockJumpMs : t;
    void look() {
      if (observe) sup.observeNetwork(netKeyAt(_now));
    }
    var flipIdx = 0;
    look();
    sup.on(SupervisorEvent(SupervisorEventKind.connected, 0, route: live));
    RouteCandidate? active = live;
    var connected = true;
    int? failAt;
    int? recoveredAt;
    var switches = 0, osc = 0, wrong = 0, dials = 0;
    final visited = <String>[live.key];
    int? graceAt;
    ({int at, RouteCandidate route, bool failover})? pendingDial;
    var netWasUp = truth('net', 0);
    var nextHealth = healthEveryMs;
    var gaveUp = false;
    var switchDone = false;

    var crossNet = 0;
    Object? seenDecision;
    void apply(List<SupervisorAction> acts) {
      final dec = sup.lastDecision;
      if (dec != null && !identical(dec, seenDecision)) {
        seenDecision = dec;
        if (dec.evidenceUsed && netKeyAt(_now) != 'net-A') crossNet++;
      }
      for (final a in acts) {
        switch (a.kind) {
          case SupervisorActionKind.startGrace:
            graceAt = _now + a.delay.inMilliseconds;
          case SupervisorActionKind.cancelGrace:
            graceAt = null;
          case SupervisorActionKind.retrySame:
            connected = false;
            pendingDial = (
              at: _now + a.delay.inMilliseconds,
              route: sup.route ?? active!,
              failover: false,
            );
          case SupervisorActionKind.failover:
            connected = false;
            switches++;
            final r = a.route!;
            if (!truth('net', _now)) wrong++;
            final dep = FailoverRanker.warpDependency(r);
            if (dep != null &&
                !truth(dep, _now) &&
                routes.any((o) =>
                    o != r &&
                    FailoverRanker.warpDependency(o) == null &&
                    routeWorks(o, truth, _now))) {
              wrong++;
            }
            if (visited.contains(r.key) && visited.last != r.key) osc++;
            visited.add(r.key);
            pendingDial = (at: _now + a.delay.inMilliseconds, route: r, failover: true);
          case SupervisorActionKind.giveUp:
            gaveUp = true;
            connected = false;
          case SupervisorActionKind.release:
          case SupervisorActionKind.holdFailClosed:
          case SupervisorActionKind.none:
            break;
        }
      }
    }

    while (_now < horizonMs && !gaveUp) {
      // Next event time.
      final cands = <int>[
        nextHealth,
        ?graceAt,
        if (pendingDial != null) pendingDial!.at,
        horizonMs,
      ];
      if (networkSwitchAtMs != null && !switchDone) {
        cands.add(networkSwitchAtMs!);
      }
      if (flipIdx < prodFlipsAtMs.length) cands.add(prodFlipsAtMs[flipIdx]);
      final t = cands.reduce(min);
      // OS network sensor transitions between _now and t (1 s resolution).
      var sensed = false;
      if (osSeesNetwork) {
        for (var s = _now + 1000; s <= t && !sensed; s += 1000) {
          final up = truth('net', s);
          if (up != netWasUp) {
            _now = s;
            netWasUp = up;
            apply(sup.on(SupervisorEvent(
              up ? SupervisorEventKind.networkUsable : SupervisorEventKind.networkLost,
              stamp(s),
            )));
            if (!up) {
              pendingDial = null;
              connected = false;
              failAt ??= s;
            }
            // §16 sim fix: re-plan from here — an action scheduled by this
            // transition may fall before t (v3 jumped past it and spun).
            sensed = true;
          }
        }
      }
      if (sensed) continue;
      _now = max(_now, t);
      if (_now >= horizonMs) break;
      if (networkSwitchAtMs == _now && !switchDone) {
        switchDone = true;
        apply(sup.on(SupervisorEvent(
            SupervisorEventKind.networkSwitched, stamp(_now))));
        continue;
      }
      if (flipIdx < prodFlipsAtMs.length && prodFlipsAtMs[flipIdx] == _now) {
        flipIdx++;
        // The tunnel dies with the old network; the adapter's loop starts.
        if (connected || pendingDial != null) {
          failAt ??= _now;
          recoveredAt = null;
          connected = false;
          pendingDial = null;
          graceAt = null;
          look();
          apply(sup.on(SupervisorEvent(SupervisorEventKind.tunDown, stamp(_now))));
        }
        continue;
      }
      if (graceAt == _now) {
        graceAt = null;
        look();
        apply(sup.on(SupervisorEvent(
            SupervisorEventKind.graceExpired, stamp(_now))));
        continue;
      }
      if (pendingDial != null && pendingDial!.at == _now) {
        final d = pendingDial!;
        pendingDial = null;
        dials++;
        // The dial takes time; its outcome is the truth at its end.
        final start = _now;
        final okNow = routeWorks(d.route, truth, _now);
        final end = _now + (okNow ? dialOkMs : dialFailMs);
        final ok = routeWorks(d.route, truth, end);
        _now = end;
        if (ok) {
          active = d.route;
          connected = true;
          recoveredAt ??= failAt == null ? null : _now;
          apply(sup.on(SupervisorEvent(
              SupervisorEventKind.recoveryOk, stamp(_now), route: d.route)));
        } else {
          // The adapter sees a disruption only when the OS reports one.
          final inconclusive = hardening &&
              osSeesNetwork &&
              (!truth('net', start) || !truth('net', end));
          look();
          apply(sup.on(SupervisorEvent(
              SupervisorEventKind.recoveryFailed, stamp(_now),
              inconclusive: inconclusive)));
        }
        if (nextHealth < _now) nextHealth = _now + healthEveryMs;
        continue;
      }
      if (nextHealth == _now) {
        nextHealth += healthEveryMs;
        if (connected && active != null) {
          final works = routeWorks(active, truth, _now);
          final ok = works && !(lossRate > 0 && lossRng.nextDouble() < lossRate);
          if (!works) failAt ??= _now;
          if (works && failAt != null && recoveredAt == null) {
            recoveredAt = _now; // came back by itself on the same route
          }
          apply(sup.on(SupervisorEvent(
            ok ? SupervisorEventKind.healthOk : SupervisorEventKind.healthFail,
            stamp(_now),
          )));
        }
      }
    }
    final rec = failAt == null || (recoveredAt != null && connected);
    return SimResult(
      recovered: rec,
      ttrMs: failAt == null ? 0 : ((recoveredAt ?? horizonMs) - failAt),
      switches: switches,
      oscillations: osc,
      wrongAttribution: wrong,
      dials: dials,
      endRoute: connected ? active?.key : null,
      decisions: List.of(sup.decisions),
      crossNetEvidence: crossNet,
    );
  }

  int _now = 0;
}
