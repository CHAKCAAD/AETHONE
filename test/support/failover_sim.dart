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
  });
  final bool recovered;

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

  SimResult run({required bool intel}) {
    final rng = Random(seed);
    final live = routes.first;
    final sup = SessionSupervisor(
      failoverRoutes: routes,
      intel: intel,
      evidence: evidence == null ? null : () => evidence!(_now, rng),
      pinnedKey: pinnedKey,
    );
    _now = 0;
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

    void apply(List<SupervisorAction> acts) {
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
      final t = cands.reduce(min);
      // OS network sensor transitions between _now and t (1 s resolution).
      if (osSeesNetwork) {
        for (var s = _now + 1000; s <= t; s += 1000) {
          final up = truth('net', s);
          if (up != netWasUp) {
            _now = s;
            netWasUp = up;
            apply(sup.on(SupervisorEvent(
              up ? SupervisorEventKind.networkUsable : SupervisorEventKind.networkLost,
              s,
            )));
            if (!up) {
              pendingDial = null;
              connected = false;
              failAt ??= s;
            }
          }
        }
      }
      _now = max(_now, t);
      if (_now >= horizonMs) break;
      if (networkSwitchAtMs == _now && !switchDone) {
        switchDone = true;
        apply(sup.on(SupervisorEvent(SupervisorEventKind.networkSwitched, _now)));
        continue;
      }
      if (graceAt == _now) {
        graceAt = null;
        apply(sup.on(SupervisorEvent(SupervisorEventKind.graceExpired, _now)));
        continue;
      }
      if (pendingDial != null && pendingDial!.at == _now) {
        final d = pendingDial!;
        pendingDial = null;
        dials++;
        // The dial takes time; its outcome is the truth at its end.
        final okNow = routeWorks(d.route, truth, _now);
        final end = _now + (okNow ? dialOkMs : dialFailMs);
        final ok = routeWorks(d.route, truth, end);
        _now = end;
        if (ok) {
          active = d.route;
          connected = true;
          recoveredAt ??= failAt == null ? null : _now;
          apply(sup.on(SupervisorEvent(SupervisorEventKind.recoveryOk, _now, route: d.route)));
        } else {
          apply(sup.on(SupervisorEvent(SupervisorEventKind.recoveryFailed, _now)));
        }
        if (nextHealth < _now) nextHealth = _now + healthEveryMs;
        continue;
      }
      if (nextHealth == _now) {
        nextHealth += healthEveryMs;
        if (connected && active != null) {
          final ok = routeWorks(active, truth, _now);
          if (!ok) failAt ??= _now;
          if (ok && failAt != null && recoveredAt == null) {
            recoveredAt = _now; // came back by itself on the same route
          }
          apply(sup.on(SupervisorEvent(
            ok ? SupervisorEventKind.healthOk : SupervisorEventKind.healthFail,
            _now,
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
    );
  }

  int _now = 0;
}
