/// Shadow Mode v2 — the evidence Auto (IAPE / AHRE) may consume
/// (docs/shadow-mode.md §14.6). Shadow provides EVIDENCE; Auto decides.
///
/// What is fed, and only this:
///  * END-TO-END evidence about a route OTHER than the one the user is on,
///    measured through that route's own engine on THIS network: the plain
///    WARP leg inside «X over WARP» (exact leg + transport), the plain
///    Lantern leg inside «WARP over Lantern»;
///  * per-WIRE evidence (UDP vs TCP reaching a WARP edge) from the direct
///    wire check, only where its path is proven (Android; desktop proxy
///    mode), with AHRE's control rule (a wire is «blocked» only when the
///    other wire passed in the same window);
///  * a NETWORK-WIDE verdict (independent routes failed together / the OS
///    says the network is down) — a hint that a protocol switch cannot help.
///
/// Never fed: the active route (Auto already learns it from the real
/// session; feeding Shadow's copy would count it twice), health-only rows,
/// family placeholders, invalid / cancelled samples, other networks.
///
/// Gates (each covered by test/shadow_v2_*_test.dart):
///  * fresh: newest valid sample ≤ [ShadowAutoPolicy.maxAge] (30 min);
///  * enough: ≥ [ShadowAutoPolicy.minRounds] distinct rounds and decayed
///    n_eff ≥ [ShadowAutoPolicy.minNEff], confidence ≥ 0.45;
///  * WEAK: an observation weighs at most [ShadowAutoPolicy.maxWeight] = 0.5
///    pseudo-attempts (× confidence) — ONE real connect attempt weighs 1.0
///    and the scorers' priors 2.0, so real experience always dominates;
///  * per walk only: nothing is written into IAPE's or AHRE's stores;
///  * the same network key as the walk, else ignored.
library;

import '../ahre/failover_intel.dart' show FailoverEvidenceSource;
import '../ahre/preflight.dart' show WireEvidence;
import '../ahre/route_model.dart' show RouteCandidate, RouteTiles;
import '../ahre/route_scorer.dart' show RouteEvidenceSource;
import '../iape/iape_engine.dart' show IapeExternalEvidence;
import '../iape/iape_hub.dart' show IapeCandidates;
import '../iape/iape_model.dart' show IapeCandidate, WireClass;
import 'probe_engine.dart' show ProbeEngineFlags;
import 'shadow_model.dart';
import 'shadow_policy.dart';
import 'shadow_scorer.dart';

/// One weak observation: an observed success share and its weight in
/// pseudo-attempts.
class ShadowObservation {
  const ShadowObservation(this.p, this.weight, {this.rounds = 0});
  final double p;
  final double weight;
  final int rounds;

  @override
  String toString() =>
      'obs(p=${p.toStringAsFixed(2)} w=${weight.toStringAsFixed(2)} r=$rounds)';
}

class ShadowAutoEvidence
    implements IapeExternalEvidence, RouteEvidenceSource, FailoverEvidenceSource {
  const ShadowAutoEvidence({
    required this.networkKey,
    required this.atMs,
    this.candidates = const {},
    this.routes = const {},
    this.udp,
    this.tcp,
    this.networkWide = false,
  });

  @override
  final String networkKey;
  final int atMs;

  /// IAPE candidate key → observation.
  final Map<String, ShadowObservation> candidates;

  /// AHRE route key → observation.
  final Map<String, ShadowObservation> routes;

  /// Per-wire WARP-edge reachability (null = no usable observation).
  final ShadowObservation? udp;
  final ShadowObservation? tcp;

  /// A fresh network-wide outage verdict.
  @override
  final bool networkWide;

  @override
  ({double p, double weight})? observe(IapeCandidate c) {
    final o = forCandidate(c);
    return o == null ? null : (p: o.p, weight: o.weight);
  }

  @override
  ({double p, double weight})? observeRoute(RouteCandidate r) {
    final o = forRoute(r);
    return o == null ? null : (p: o.p, weight: o.weight);
  }

  @override
  ({double p, double weight})? observeRouteKey(String routeKey) {
    final o = routes[routeKey];
    return o == null ? null : (p: o.p, weight: o.weight);
  }

  @override
  WireEvidence? get wire => asWireEvidence();

  bool get isEmpty =>
      candidates.isEmpty &&
      routes.isEmpty &&
      udp == null &&
      tcp == null &&
      !networkWide;

  static bool _warpOuter(IapeCandidate c) =>
      c.key != 'lantern' && c.key != 'psiphonOnly' && !c.key.startsWith('tor');

  /// The observation for one IAPE candidate: its own end-to-end evidence
  /// first, else the wire evidence of its wire class (WARP-outer candidates
  /// only — a WARP edge says nothing about Psiphon or Lantern servers).
  ShadowObservation? forCandidate(IapeCandidate c) {
    final own = candidates[c.key];
    if (own != null) return own;
    if (!_warpOuter(c)) return null;
    return c.wire == WireClass.udp ? udp : tcp;
  }

  /// The end-to-end observation for one AHRE route (wire evidence goes
  /// through [asWireEvidence] — AHRE's own preflight seam).
  ShadowObservation? forRoute(RouteCandidate r) => routes[r.key];

  /// The wire evidence in AHRE's [WireEvidence] form, with the control
  /// rule already applied by [ShadowAutoPolicy.build]. Null when none.
  WireEvidence? asWireEvidence() {
    bool? v(ShadowObservation? o) =>
        o == null ? null : (o.p >= 0.8 ? true : (o.p <= 0.2 ? false : null));
    final e = WireEvidence(udp: v(udp), tcp: v(tcp));
    return e.isEmpty ? null : e;
  }

  @override
  String toString() =>
      'ShadowAutoEvidence($networkKey cand=$candidates routes=$routes '
      'udp=$udp tcp=$tcp wide=$networkWide)';
}

abstract final class ShadowAutoPolicy {
  static const double maxWeight = 0.5;
  static const int minRounds = 3;
  static const double minNEff = 3;
  static const Duration maxAge = Duration(minutes: 30);
  static const Duration wideWindow = Duration(minutes: 10);

  /// v4 (docs §17.8) — the extra discount on probe-engine evidence: the
  /// separate engine runs its OWN WARP identity to an edge IT picked, so a
  /// result transfers to the user's own session only partly. ≤ 0.3 pseudo-
  /// attempts per route (0.5 × 0.6), vs ≤ 0.5 for a leg the active session
  /// itself carries. The simulator (test/shadow_v4_auto_sim_test.dart)
  /// shows this never flips a decision that real attempts contradict.
  static const double probeEngineWeight = 0.6;

  /// docs §16 (B4): whether [networkKey] names a network Shadow evidence
  /// may be fed for. The unknown-transport class key is shared by every
  /// network the platform could not read, so it never qualifies.
  static bool identifiable(String networkKey) =>
      networkKey.isNotEmpty && !networkKey.startsWith('c:unknown');

  /// Builds the evidence from the advisory entries + history. Pure.
  static ShadowAutoEvidence build({
    required List<ShadowAdvisoryEntry> entries,
    required List<ShadowSample> samples,
    required int nowMs,
    required String networkKey,
    ShadowScorer scorer = const ShadowScorer(),
    bool? probeFeed,
  }) {
    final probeOn = probeFeed ?? ProbeEngineFlags.autoFeed;
    final cands = <String, ShadowObservation>{};
    final routes = <String, ShadowObservation>{};
    int roundsOf(String key) => {
          for (final s in samples)
            if (s.routeKey == key &&
                s.networkKey == networkKey &&
                s.validity.isValid &&
                s.round != null &&
                ShadowScorer.withinAge(nowMs, s.atMs, maxAge))
              s.round,
        }.length;

    for (final e in entries) {
      final t = e.target;
      if (t.isActive || t.category != ShadowCategory.independent) continue;
      // v4: probe-engine rows reach Auto only behind their own kill switch.
      if (t.viaProbeEngine && !probeOn) continue;
      final tile = t.tile;
      final sc = e.score;
      if (tile == null || sc == null || sc.successRate == null) continue;
      if (sc.newestAtMs == null ||
          !ShadowScorer.withinAge(nowMs, sc.newestAtMs!, maxAge)) {
        continue;
      }
      if (sc.nEff < minNEff || sc.confidence < ShadowScorer.minConfidence) {
        continue;
      }
      final rounds = roundsOf(t.route.key);
      if (rounds < minRounds) continue;
      final obs = ShadowObservation(
        sc.successRate!,
        maxWeight *
            sc.confidence.clamp(0.0, 1.0) *
            (t.viaProbeEngine ? probeEngineWeight : 1.0),
        rounds: rounds,
      );
      final cand = IapeCandidates.ofTile(tile, h2: t.h2);
      final route = RouteTiles.routeOf(tile, h2: t.h2);
      // A leg the active session carries outranks a probe-engine reading of
      // the same protocol (never two levels averaged; the first wins).
      if (cand != null && !(t.viaProbeEngine && cands.containsKey(cand.key))) {
        cands[cand.key] = obs;
      }
      if (route != null && !(t.viaProbeEngine && routes.containsKey(route.key))) {
        routes[route.key] = obs;
      }
    }

    // Per-wire evidence from the wire check (all wire rows, incl. the v2
    // supplement beside a WARP session).
    ShadowObservation? wire(String destId) {
      var n = 0.0, ok = 0.0, cnt = 0;
      for (final s in samples) {
        if (s.kind != MeasurementKind.wireReachability ||
            s.destinationId != destId ||
            s.networkKey != networkKey ||
            !s.validity.isValid ||
            !ShadowScorer.withinAge(nowMs, s.atMs, maxAge)) {
          continue;
        }
        if (!s.ok && !s.failure.countsAgainstRoute) continue; // inconclusive
        final w = scorer.weight(nowMs - s.atMs);
        n += w;
        cnt++;
        if (s.ok) ok += w;
      }
      if (cnt < minRounds || n <= 0) return null;
      return ShadowObservation(ok / n, maxWeight * (n / (n + 2)), rounds: cnt);
    }

    var udp = wire('warp-edge-quicVn');
    var tcp = wire('warp-edge-tcp443');
    // Control rule: a wire counts as blocked only when the other passed.
    if (udp != null && tcp != null && udp.p <= 0.2 && tcp.p <= 0.2) {
      udp = null;
      tcp = null;
    } else {
      if (udp != null && udp.p <= 0.2 && (tcp == null || tcp.p < 0.8)) {
        udp = null;
      }
      if (tcp != null && tcp.p <= 0.2 && (udp == null || udp.p < 0.8)) {
        tcp = null;
      }
    }

    final wide = networkWideNow(samples, nowMs: nowMs, networkKey: networkKey);

    return ShadowAutoEvidence(
      networkKey: networkKey,
      atMs: nowMs,
      candidates: cands,
      routes: routes,
      udp: udp,
      tcp: tcp,
      networkWide: wide,
    );
  }

  /// v3 (docs §15.3) — the network-wide verdict is the state of the NEWEST
  /// evidence, not «any offline sample in the last 10 minutes». v2 kept the
  /// flag up for 10 minutes after the network had recovered (a later round
  /// that succeeded did not clear it), so IAPE kept answering «retry the
  /// same protocol» on a network that worked again. Now: the newest valid
  /// end-to-end round on this network (same round id; or, for samples with
  /// no round, those within [roundSlack] of the newest) must carry a
  /// network-offline verdict and NO success. Wire samples count only as
  /// counter-evidence (a WARP edge answering proves the network works).
  static const Duration roundSlack = Duration(seconds: 5);
  static bool networkWideNow(
    List<ShadowSample> samples, {
    required int nowMs,
    required String networkKey,
  }) {
    final recent = [
      for (final s in samples)
        if (s.networkKey == networkKey &&
            s.validity.isValid &&
            ShadowScorer.withinAge(nowMs, s.atMs, wideWindow) &&
            (s.kind == MeasurementKind.experience ||
                s.kind == MeasurementKind.wireReachability))
          s,
    ];
    if (recent.isEmpty) return false;
    var newest = recent.first;
    for (final s in recent) {
      if (s.atMs > newest.atMs) newest = s;
    }
    final latest = [
      for (final s in recent)
        if (newest.round != null
            ? s.round == newest.round
            : newest.atMs - s.atMs <= roundSlack.inMilliseconds)
          s,
    ];
    return latest.any((s) =>
            s.kind == MeasurementKind.experience &&
            s.failure == FailureClass.networkOffline) &&
        !latest.any((s) => s.ok);
  }
}
