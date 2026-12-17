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
    this.networkUnavailable = false,
    this.pausedMs = 0,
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

  /// No usable network appeared within the wait budget: the walk ends
  /// (no route can cure it) and nothing is learned.
  final bool networkUnavailable;

  /// Time the runner spent waiting for a usable network before dialing.
  /// It does not count against the walk deadline (the deadline measures
  /// connection attempts, not time without a network — as IAPE's walk).
  final int pausedMs;
}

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

  /// One attempt never takes longer than this, whatever is left.
  static const Duration maxWindow = Duration(seconds: 40);
  static const int maxNetworkRetries = 2;

  Future<WalkResult> walk({
    required RouteIntent intent,
    required NetworkProfile profile,
    required AttemptRunner run,
    required bool Function() cancelled,
  }) async {
    var start = _now();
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
    final ordered = scorer
        .order(
          profile.scoreContext,
          decision.allowed,
          start,
          anchor: catalog.contains(intent.anchor) ? intent.anchor : null,
        )
        .take(RoutePolicy.maxAttempts)
        .map((s) => s.route)
        .toList();

    final attempts = <WalkAttempt>[];
    String? lastCode;
    var netRetries = 0;
    for (var i = 0; i < ordered.length; i++) {
      if (cancelled()) {
        return WalkResult(WalkEnd.cancelled, null, attempts, lastCode);
      }
      final r = ordered[i];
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
      final window = left < maxWindow ? left : maxWindow;
      journal.add(JournalKind.attempt, atMs: now, route: r.key, netClass: nc);
      final out = await run(r, window);
      final end = _now();
      start += out.pausedMs.clamp(0, end - now);
      final ms = end - now - out.pausedMs.clamp(0, end - now);
      if (out.cancelled || cancelled()) {
        return WalkResult(WalkEnd.cancelled, null, attempts, lastCode);
      }
      if (out.networkUnavailable) {
        return WalkResult(
          WalkEnd.networkUnavailable,
          null,
          attempts,
          out.failCode ?? 'networkUnavailable',
        );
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
