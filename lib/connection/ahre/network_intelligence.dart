/// AHRE — Network Intelligence (M2).
///
/// Turns what the EXISTING network sensor already reports (IAPE's
/// [NetworkContext], fed by the platform channel; no second monitor is
/// created here) plus the device's power state into a [NetworkProfile]:
/// the walk deadline, whether a bounded preflight may run, and what the
/// store has already learned about UDP on this network.
///
/// Pure function of its inputs; holds no timers, opens no sockets.
library;

import 'dart:math' as math;

import '../iape/iape_store.dart' show NetworkContext;
import 'route_model.dart';
import 'route_scorer.dart';
import 'route_store.dart';

enum UdpVerdict {
  /// Not enough evidence either way.
  unknown,

  /// UDP routes reach their bootstrap here.
  ok,

  /// UDP routes keep failing at bootstrap while TCP routes pass.
  suspect,
}

class PowerState {
  const PowerState({
    this.batterySaver = false,
    this.charging = false,
    this.known = true,
  });

  /// The platform could not report the power state (M8: a preflight then
  /// does not run — battery saver might be on).
  const PowerState.unknown()
    : batterySaver = false,
      charging = false,
      known = false;

  final bool batterySaver;
  final bool charging;
  final bool known;
}

class NetworkProfile {
  const NetworkProfile({
    required this.context,
    required this.scoreContext,
    required this.coldStart,
    required this.metered,
    required this.batterySaver,
    required this.udp,
    required this.walkDeadline,
    required this.preflightAllowed,
    required this.preflightBudget,
  });

  final NetworkContext context;
  final ScoreContext scoreContext;

  /// Nothing learned yet on this network (and its class): the walk gets a
  /// longer deadline and relies on priors.
  final bool coldStart;
  final bool metered;
  final bool batterySaver;
  final UdpVerdict udp;

  /// Hard deadline of one AUTO walk. The orchestrator never exceeds it.
  final Duration walkDeadline;

  /// A preflight (cheap reachability probe before the walk) is allowed
  /// only on unmetered, non-battery-saver networks, and is bounded.
  final bool preflightAllowed;
  final Duration preflightBudget;
}

class NetworkIntelligence {
  NetworkIntelligence(this.store);

  final RouteStore store;

  static const Duration baseDeadline = Duration(seconds: 45);
  static const Duration coldDeadline = Duration(seconds: 60);
  static const Duration maxDeadline = Duration(seconds: 75);

  /// Per-probe timeout of the M8 preflight (architecture §7: 2–3 s).
  static const Duration preflightMax = Duration(milliseconds: 2500);

  /// Minimum decayed bootstrap attempts on each wire before a verdict.
  static const double udpMinEvidence = 3;

  /// [manualDeadline] — architecture §8: the walk's hard deadline is the
  /// worst case of a MANUAL connect of the anchor today (listener budget +
  /// its readyBudget); no new number. The app always passes it. The
  /// learned 45/60/75 s values below are only a fallback for callers with
  /// no manual budget (pure unit use) and are never used by the app.
  NetworkProfile profile(
    NetworkContext ctx,
    PowerState power, {
    Duration? manualDeadline,
  }) {
    final sc = ScoreContext(network: ctx.key, cls: ctx.classKey);
    final cold = !_hasEvidence(ctx.key) && !_hasEvidence(ctx.classKey);
    var deadline = cold ? coldDeadline : baseDeadline;
    if (ctx.transport == 'cellular') {
      deadline = Duration(
        milliseconds: (deadline.inMilliseconds * 1.25).round(),
      );
    }
    if (deadline > maxDeadline) deadline = maxDeadline;
    if (manualDeadline != null) deadline = manualDeadline;
    final preflight = !ctx.metered && !power.batterySaver && power.known;
    return NetworkProfile(
      context: ctx,
      scoreContext: sc,
      coldStart: cold,
      metered: ctx.metered,
      batterySaver: power.batterySaver,
      udp: udpVerdict(ctx.key),
      walkDeadline: deadline,
      preflightAllowed: preflight,
      preflightBudget: preflight ? preflightMax : Duration.zero,
    );
  }

  bool _hasEvidence(String ctxKey) {
    final m = store.contexts[ctxKey];
    if (m == null) return false;
    for (final e in m.entries) {
      if (!e.key.startsWith('r1:')) continue;
      if ((e.value.stages[RouteStage.core]?.reached ?? 0) >= 0.5) return true;
    }
    return false;
  }

  /// Compares bootstrap pass rates of UDP vs TCP routes on one network.
  UdpVerdict udpVerdict(String ctxKey) {
    final m = store.contexts[ctxKey];
    if (m == null) return UdpVerdict.unknown;
    var ur = 0.0, up = 0.0, tr = 0.0, tp = 0.0;
    for (final e in m.entries) {
      final r = RouteCandidate.fromKey(e.key, RouteTiles.tileOf);
      if (r == null) continue;
      final b = e.value.stages[RouteStage.bootstrap];
      if (b == null) continue;
      if (r.wire == RouteWire.udp) {
        ur += b.reached;
        up += b.passed;
      } else {
        tr += b.reached;
        tp += b.passed;
      }
    }
    if (ur < udpMinEvidence) return UdpVerdict.unknown;
    final uRate = up / ur;
    if (uRate >= 0.5) return UdpVerdict.ok;
    if (tr >= udpMinEvidence && tp / tr >= 0.5 && uRate < 0.2) {
      return UdpVerdict.suspect;
    }
    return UdpVerdict.unknown;
  }

  /// Remaining time of a walk that started at [startMs].
  static Duration remaining(NetworkProfile p, int startMs, int nowMs) =>
      Duration(
        milliseconds: math.max(
          0,
          p.walkDeadline.inMilliseconds - (nowMs - startMs),
        ),
      );
}
