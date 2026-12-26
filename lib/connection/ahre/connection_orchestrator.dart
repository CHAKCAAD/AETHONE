/// AHRE — Connection Orchestrator (M3): one bounded AUTO walk.
///
/// Policy Gate first (privacy before selection), then the scorer's order,
/// then a sequential walk — never two VPN sessions at once — under ONE
/// hard deadline from Network Intelligence. Each attempt is delegated to
/// an injected [AttemptRunner] (the app side wires the existing tunnel
/// lifecycle there: `_connectInner` with its generation/cancellation,
/// Protection Hold and Kill Switch untouched). The orchestrator owns only
/// the decision, the deadline, stage attribution, learning and the
/// journal; it never builds a tunnel itself.
///
/// Rules this file enforces (each covered by test/ahre_m3_orchestrator):
///  * only routes the gate admitted are ever attempted;
///  * at most [RoutePolicy.maxAttempts] distinct routes per walk;
///  * the walk never runs past its deadline; a window never exceeds what
///    is left;
///  * success is accepted ONLY with a proven data path — an attempt that
///    reports ok without it is recorded as a data-path failure;
///  * consent/permission/revoke outcomes end the walk and teach nothing;
///  * an attempt interrupted by a network change teaches nothing and is
///    retried (bounded);
///  * a cancelled walk returns silently and teaches nothing.
library;

import 'diagnostics_journal.dart';
import 'network_intelligence.dart';
import 'preflight.dart';
import 'route_catalog.dart';
import 'route_model.dart';
import 'route_policy.dart';
import 'route_scorer.dart';

class AttemptOutcome {
  const AttemptOutcome({
    required this.ok,
    this.dataPathProven = false,
    this.failCode,
    this.stageMs = const {},
    this.networkChanged = false,
    this.cancelled = false,
  });

  /// The tunnel reports itself up.
  final bool ok;

  /// A real end-to-end probe crossed the tunnel. `ok` without this is NOT
  /// a connection.
  final bool dataPathProven;
  final String? failCode;
  final Map<RouteStage, int> stageMs;
  final bool networkChanged;
  final bool cancelled;
}

/// Result of waiting for a usable device network before an attempt.
enum NetGate { usable, unavailable, cancelled }

/// Waits (bounded by [budget], cancellable) until the device network is
/// usable. Called by the orchestrator before every attempt, with the time
/// left until the walk's ONE absolute deadline: a network wait consumes
/// the deadline like every other stage (architecture §8).
typedef NetworkGate = Future<NetGate> Function(Duration budget);

typedef AttemptRunner = Future<AttemptOutcome> Function(
  RouteCandidate route,
  Duration window,
);

enum WalkEnd {
  connected,
  exhausted,
  deadline,
  cancelled,

  /// Consent / permission / revoke: no route can cure it.
  terminal,

  /// The gate admitted nothing runnable (anchor not on this platform).
  policyBlocked,

  /// No usable network within the wait budget.
  networkUnavailable,
}

class WalkAttempt {
  const WalkAttempt(this.route, this.ok, this.failedAt, this.code, this.ms);
  final RouteCandidate route;
  final bool ok;
  final RouteStage? failedAt;
  final String? code;
  final int ms;
}

class WalkResult {
  const WalkResult(this.end, this.connected, this.attempts, this.lastCode);
  final WalkEnd end;
  final RouteCandidate? connected;
  final List<WalkAttempt> attempts;
  final String? lastCode;
}

/// The engine's failure codes → the stage that failed. `null` = the
/// outcome says nothing about the route (not learned).
abstract final class FailureStages {
  static const Set<String> terminal = {
    'vpnPermissionDenied',
    'tunnelRevoked',
    'vpnConsentLost',
  };

  static const Map<String, RouteStage> _map = {
    'engineFailed': RouteStage.core,
    'enginePollFailed': RouteStage.core,
    'engineException': RouteStage.core,
    'torExeFailed': RouteStage.core,
    'lanternStartFailed': RouteStage.core,
    'coreExited': RouteStage.bootstrap,
    'engineStartTimeout': RouteStage.bootstrap,
    'torBootstrapFailed': RouteStage.bootstrap,
    'connectTimeout': RouteStage.bootstrap,
    'notBound': RouteStage.socks,
    'tunnelStartFailed': RouteStage.tun,
    'vpnStartFailed': RouteStage.tun,
    'tunnelDown': RouteStage.tun,
    'endToEndProbeFailed': RouteStage.dataPath,
    'tunnelDataPathFailed': RouteStage.dataPath,
  };

  /// Unknown codes and environment states (kill switch blocking, cancel,
  /// network change) are deliberately not attributed to the route.
  static RouteStage? of(String? code) => code == null ? null : _map[code];
}

enum _Code { deadline, exhausted, dataPathUnproven }

class ConnectionOrchestrator {
  ConnectionOrchestrator({
    required this.catalog,
    required this.scorer,
    required this.journal,
    int Function()? clock,
  }) : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final RouteCatalog catalog;
  final RouteScorer scorer;
  final DiagnosticsJournal journal;
  final int Function() _now;

  /// Below this, a new attempt is not started (it could not finish).
  static const Duration minWindow = Duration(seconds: 8);

  /// One attempt never takes longer than this when the caller gives no
  /// per-route budget ([ConnectionOrchestrator.walk]'s `windowFor`).
  static const Duration maxWindow = Duration(seconds: 40);
  static const int maxNetworkRetries = 2;

  /// The evidence the last walk's preflight produced (diagnostics/tests).
  WireEvidence? lastPreflight;

  /// Why a preflight must NOT run before this walk; null = run it.
  /// Architecture §7: only when the result can change the walk's order.
  PreflightSkip? preflightSkip(
    NetworkProfile profile,
    List<RouteCandidate> pool,
    List<RouteCandidate> Function(WireEvidence?) orderWith,
    int start,
  ) {
    if (profile.metered) return PreflightSkip.metered;
    if (profile.batterySaver) return PreflightSkip.batterySaver;
    if (!profile.preflightAllowed) return PreflightSkip.powerUnknown;
    if (!profile.coldStart || profile.udp != UdpVerdict.unknown) {
      return PreflightSkip.hasEvidence;
    }
    if (!Preflight.mixedWires(pool)) return PreflightSkip.singleWire;
    // The probe budget AND a full attempt after it must fit the deadline.
    final left = NetworkIntelligence.remaining(profile, start, _now());
    if (profile.preflightBudget < Preflight.minTimeout ||
        left < profile.preflightBudget + minWindow) {
      return PreflightSkip.noBudget;
    }
    final base = orderWith(null);
    bool same(List<RouteCandidate> o) {
      if (o.length != base.length) return false;
      for (var i = 0; i < o.length; i++) {
        if (o[i] != base[i]) return false;
      }
      return true;
    }

    final udpProbe = Preflight.targetsFor(pool)
        .any((t) => t.kind == PreflightProbeKind.quicVn);
    final outcomes = [
      if (udpProbe) WireEvidence.udpBlocked,
      if (udpProbe) WireEvidence.tcpBlocked,
      if (udpProbe) WireEvidence.bothOk,
      // Without a QUIC probe only the TCP side can be observed, and only
      // as «reachable» (no control for «blocked»).
      if (!udpProbe) const WireEvidence(tcp: true),
    ];
    if (outcomes.every((e) => same(orderWith(e)))) {
      return PreflightSkip.cannotChangeOrder;
    }
    return null;
  }

  Future<WalkResult> walk({
    required RouteIntent intent,
    required NetworkProfile profile,
    required AttemptRunner run,
    required bool Function() cancelled,
    NetworkGate? awaitNetwork,
    PreflightProber? preflight,
    bool Function()? networkUsable,
    Duration Function(RouteCandidate route)? windowFor,
    RouteEvidenceSource? shadow,
  }) async {
    // ONE absolute instant (architecture §8): never moved or extended.
    final start = _now();
    final nc = profile.context.classKey;
    journal.add(JournalKind.walkStart, atMs: start, netClass: nc);
    final decision = RoutePolicy.evaluate(catalog, intent);
    for (final e in decision.excluded.entries) {
      journal.add(
        JournalKind.policyExcluded,
        atMs: start,
        route: e.key,
        code: e.value,
      );
    }
    if (decision.allowed.isEmpty) {
      return const WalkResult(WalkEnd.policyBlocked, null, [], 'policyBlocked');
    }
    // A combined mode with base Auto has no preferred leg: its anchor only
    // names the structure, so evidence alone orders the legs.
    final anchor = intent.preferAnchor && catalog.contains(intent.anchor)
        ? intent.anchor
        : null;
    // Shadow v2: its per-wire evidence stands in for a preflight that did
    // not run (a preflight of THIS walk, when it runs, wins); its route
    // observations apply on top. Only for the walk's own network.
    final shadowOk =
        shadow != null && shadow.networkKey == profile.scoreContext.network;
    final shadowWire = shadowOk ? shadow.wire : null;
    List<RouteCandidate> orderWith(WireEvidence? weak) => scorer
        .order(
          profile.scoreContext,
          decision.allowed,
          start,
          anchor: anchor,
          weak: weak ?? shadowWire,
          extra: shadowOk ? shadow : null,
        )
        .take(RoutePolicy.maxAttempts)
        .map((s) => s.route)
        .toList();
    var ordered = orderWith(null);
    if (preflight != null) {
      // Shadow v2: fresh per-wire evidence already answers what the
      // preflight would ask — no extra probes (resource reuse).
      final skip = shadowWire != null
          ? PreflightSkip.hasEvidence
          : preflightSkip(profile, decision.allowed, orderWith, start);
      if (skip != null) {
        journal.add(
          JournalKind.preflightSkipped,
          atMs: _now(),
          netClass: nc,
          code: skip,
        );
      } else if (networkUsable != null && !networkUsable()) {
        // Nothing is sent while the device has no usable network.
        journal.add(
          JournalKind.preflightSkipped,
          atMs: _now(),
          netClass: nc,
          code: PreflightSkip.networkUnavailable,
        );
      } else {
        final results = await Preflight.run(
          preflight,
          Preflight.targetsFor(decision.allowed),
          profile.preflightBudget,
          cancelled,
        );
        if (cancelled()) {
          return const WalkResult(WalkEnd.cancelled, null, [], null);
        }
        for (final r in results) {
          journal.add(
            r.kind == PreflightProbeKind.tcp443
                ? JournalKind.preflightTcp
                : JournalKind.preflightQuic,
            atMs: _now(),
            ms: r.ms,
            netClass: nc,
            code: r.verdict,
          );
        }
        final ev = WireEvidence.from(results);
        lastPreflight = ev;
        if (!ev.isEmpty) ordered = orderWith(ev);
      }
    }

    final attempts = <WalkAttempt>[];
    String? lastCode;
    var netRetries = 0;
    for (var i = 0; i < ordered.length; i++) {
      if (cancelled()) {
        return WalkResult(WalkEnd.cancelled, null, attempts, lastCode);
      }
      final r = ordered[i];
      // Outcome precedence: user cancel > no usable network > deadline.
      if (awaitNetwork != null) {
        final g = await awaitNetwork(
          NetworkIntelligence.remaining(profile, start, _now()),
        );
        if (g == NetGate.cancelled || cancelled()) {
          return WalkResult(WalkEnd.cancelled, null, attempts, lastCode);
        }
        if (g == NetGate.unavailable) {
          journal.add(JournalKind.walkNetworkDown, atMs: _now(), netClass: nc);
          return WalkResult(
            WalkEnd.networkUnavailable,
            null,
            attempts,
            'networkUnavailable',
          );
        }
      }
      final now = _now();
      final left = NetworkIntelligence.remaining(profile, start, now);
      if (left < minWindow) {
        journal.add(JournalKind.walkDeadline, atMs: now, netClass: nc);
        return WalkResult(
          WalkEnd.deadline,
          null,
          attempts,
          lastCode ?? _Code.deadline.name,
        );
      }
      // Audit D3: an attempt may take what the SAME route gets as a manual
      // connect (its listener + ready budget — Tor bootstraps for minutes),
      // never more than the walk's one deadline leaves. Without a per-route
      // budget the old 40 s cap stands.
      final cap = windowFor?.call(r) ?? maxWindow;
      final window = left < cap ? left : cap;
      journal.add(JournalKind.attempt, atMs: now, route: r.key, netClass: nc);
      final out = await run(r, window);
      final end = _now();
      final ms = end - now;
      if (out.cancelled || cancelled()) {
        return WalkResult(WalkEnd.cancelled, null, attempts, lastCode);
      }
      if (out.ok && out.dataPathProven) {
        scorer.record(profile.scoreContext, r, end, stageMs: out.stageMs);
        attempts.add(WalkAttempt(r, true, null, null, ms));
        journal.add(
          JournalKind.connected,
          atMs: end,
          route: r.key,
          ms: ms,
          netClass: nc,
        );
        return WalkResult(WalkEnd.connected, r, attempts, null);
      }
      final code = out.ok
          ? _Code.dataPathUnproven.name
          : (out.failCode ?? 'unknown');
      lastCode = code;
      if (FailureStages.terminal.contains(code)) {
        attempts.add(WalkAttempt(r, false, null, code, ms));
        return WalkResult(WalkEnd.terminal, null, attempts, code);
      }
      if (out.networkChanged && netRetries < maxNetworkRetries) {
        netRetries++;
        attempts.add(WalkAttempt(r, false, null, code, ms));
        i--; // same route again; nothing learned
        continue;
      }
      final stage = out.ok ? RouteStage.dataPath : FailureStages.of(code);
      if (stage != null && !out.networkChanged) {
        scorer.record(
          profile.scoreContext,
          r,
          end,
          failedAt: stage,
          stageMs: out.stageMs,
        );
        final own = scorer.store.peek(profile.scoreContext.network, r.key);
        if (own != null && (own.breakerUntil[stage] ?? 0) > end) {
          journal.add(
            JournalKind.breakerOpen,
            atMs: end,
            route: r.key,
            stage: stage,
          );
        }
      }
      attempts.add(WalkAttempt(r, false, stage, code, ms));
      journal.add(
        JournalKind.attemptFailed,
        atMs: end,
        route: r.key,
        stage: stage,
        ms: ms,
        netClass: nc,
      );
    }
    journal.add(JournalKind.walkExhausted, atMs: _now(), netClass: nc);
    return WalkResult(
      WalkEnd.exhausted,
      null,
      attempts,
      lastCode ?? _Code.exhausted.name,
    );
  }
}
