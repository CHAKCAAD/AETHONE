/// Shadow Mode — the shared data model (docs/shadow-mode.md §4).
///
/// Shadow Mode evaluates routes in the background, READ-ONLY, while the
/// user stays on the active route. Everything here is a plain value: no
/// sockets, no timers, no platform calls. The rules the model encodes:
///
///  * every sample names WHAT was measured ([MeasurementKind]) and WHETHER
///    the measurement can be attributed to the route it is filed under
///    ([Validity]); an invalid sample is kept for diagnostics but never
///    scored;
///  * "not measured" is a state of its own ([ShadowRouteStatus.unknown]),
///    never a zero;
///  * a failure carries a class ([FailureClass]) so a destination outage,
///    a DNS failure and a broken protocol are not counted as one thing;
///  * no sample ever holds traffic content, a user domain or a user
///    address: only the controlled destination's catalog id.
library;

import '../../core/app_assets.dart' show ProtocolId;

/// The kinds of measurement Shadow distinguishes. They are DIFFERENT
/// metrics and are never averaged together.
enum MeasurementKind {
  /// The engine behind a listener speaks its protocol (SOCKS5 greeting
  /// answered). Says nothing about the internet.
  engineHealth,

  /// The engine's loopback listener accepts a TCP connection.
  proxyReachability,

  /// The engine opened a connection to the destination (SOCKS CONNECT
  /// reply 0x00).
  destinationConnect,

  /// Request → first response byte through the engine (time-to-first-byte
  /// of a tiny HTTP request). The latency/jitter metric.
  pathQuality,

  /// The full tiny exchange completed AND the response is the one the
  /// controlled endpoint is known to give (e.g. HTTP 204). The
  /// "would a user's request work" metric.
  experience,

  /// LIMITED health-check: the OUTER wire of a WARP-family route reaches
  /// a WARP edge from the physical network (TCP 443 handshake / QUIC
  /// version negotiation). Never proof that the protocol works.
  wireReachability,

  /// v4 (docs §17.5) — the separate probe engine brought the protocol's
  /// tunnel up (the core began serving its listener from the tunnel's
  /// stack; two-layer modes: from the INNER stack). Handshake-level only:
  /// never counted as an end-to-end success.
  tunnelEstablishment,
}

/// v4 (docs §17.5) — HOW MUCH a route's latest measurement proves. Rows of
/// different levels are never compared as equals (UI, recommender, Auto).
enum MeasurementLevel {
  /// Data travelled through the route's own engine to a controlled
  /// destination and back with the known answer (and, for a WARP exit,
  /// the trace attested `warp=on`; two-layer modes: both layers up).
  endToEnd,

  /// The tunnel came up (handshake + serving), but no attested data
  /// exchange completed.
  tunnelUp,

  /// Only the outer wire reaches an edge (TCP 443 / QUIC VN).
  edgeReachable,

  /// Not measured — with a reason.
  notEvaluable,
}

/// Why a sample may not be attributed to its route.
enum InvalidReason {
  /// The active session changed (generation / port / mode) while the probe
  /// was in flight — the listener may have belonged to another session.
  sessionChanged,

  /// The probe's path could not be proven to traverse the route's engine
  /// (e.g. Windows whole-device tunnel catches the app's own direct
  /// sockets, so a "direct wire" probe would really ride the active route).
  pathUncertain,

  /// The response proved the request did NOT traverse the expected engine
  /// (e.g. a WARP leg answered the trace with `warp=off`).
  attestationMismatch,

  /// The device network changed mid-probe.
  networkChanged,

  /// The probe was cancelled (Shadow turned off, app exiting, session
  /// ending). Cancelled samples are dropped, kept here for completeness.
  cancelled,
}

/// Validity of one sample.
class Validity {
  const Validity.valid() : reason = null;
  const Validity.invalid(InvalidReason this.reason);

  final InvalidReason? reason;
  bool get isValid => reason == null;

  @override
  String toString() => isValid ? 'valid' : 'invalid:${reason!.name}';
}

/// The failure taxonomy (docs/shadow-mode.md §5.4). Ordered roughly from
/// "the engine is broken" to "the destination is broken".
enum FailureClass {
  none,

  /// The loopback listener refused / did not answer: the engine is down.
  listenerDown,

  /// The listener answered but did not speak SOCKS5 / refused auth: the
  /// engine (or the Family Shield loopback gate) refused this client.
  engineRefused,

  /// SOCKS reply 0x01 (general failure) / 0x02 (ruleset) / 0x03 (network
  /// unreachable) / 0x06 (TTL) / 0x07 / 0x08: the engine could not carry
  /// the request — a PROTOCOL/route failure.
  protocolFailure,

  /// SOCKS reply 0x04 (host unreachable) for a NAME target: the engine
  /// could not resolve or reach this one host. On its own ambiguous; the
  /// cross-destination rule turns it into [dnsFailure] or
  /// [destinationOutage].
  hostUnreachable,

  /// SOCKS reply 0x05 (connection refused): the destination refused —
  /// the route works, the destination does not.
  destinationRefused,

  /// Derived: every name target failed with host-unreachable while the
  /// engine itself answered — DNS through the route is broken.
  dnsFailure,

  /// Derived: this destination failed while other destinations on the same
  /// route, in the same round, succeeded.
  destinationOutage,

  /// The exchange did not finish inside the budget.
  timeout,

  /// The response was not the one the endpoint is known to give (captive
  /// portal, middlebox injection, block page).
  badResponse,

  /// The device has no usable network (local socket error before any
  /// byte left the device).
  networkOffline,

  /// Shadow cancelled the probe.
  cancelled,
}

extension FailureClassX on FailureClass {
  /// Failures that say something about the ROUTE (count against its
  /// success rate). Destination outages, offline networks and
  /// cancellations do not.
  bool get countsAgainstRoute => switch (this) {
        FailureClass.none => false,
        FailureClass.listenerDown => true,
        FailureClass.engineRefused => true,
        FailureClass.protocolFailure => true,
        FailureClass.hostUnreachable => true,
        FailureClass.destinationRefused => false,
        FailureClass.dnsFailure => true,
        FailureClass.destinationOutage => false,
        FailureClass.timeout => true,
        FailureClass.badResponse => true,
        FailureClass.networkOffline => false,
        FailureClass.cancelled => false,
      };
}

/// How a route reached Shadow — the capability map's categories
/// (docs/shadow-mode.md §3).
enum ShadowCategory {
  /// (1) Probed end to end through its own real engine listener.
  independent,

  /// (2) Only a limited health check (outer-wire reachability).
  healthCheckOnly,

  /// (3) Cannot be evaluated now without disrupting the active route or
  /// risking attribution errors.
  notEvaluable,
}

/// Why a route is not (fully) evaluable — shown to the user verbatim.
enum ShadowLimit {
  none,

  /// Its engine runs in the same in-process core as the active route; a
  /// second core instance would share the process-global `AETHER_*`
  /// environment and the state directories (docs §2.3).
  sharedInProcessCore,

  /// Its engine is a single-instance sidecar that the active session
  /// already owns (or would need a second instance natively).
  singleInstanceSidecar,

  /// Probing it from the physical network would reveal its use to the
  /// network (Tor guards / bridges, Psiphon, Lantern servers) — the AHRE
  /// preflight privacy rule.
  privacyDisclosure,

  /// The platform cannot prove the probe's path (Windows tunnel mode
  /// catches the app's own sockets).
  platformPath,

  /// The carrier listener of a reverse mode is not reported by the core.
  listenerUnknown,

  /// Not supported on this platform at all (LanternPlatform).
  platformUnsupported,

  /// Nothing is connected.
  notConnected,

  /// v4 — measuring it needs the isolated (separate-process) probe engine,
  /// which this build or platform does not have.
  needsIsolatedEngine,

  /// v4 — the probe engine exists but the user has not opted in.
  probeOptInOff,

  /// v4 — battery saver / metered network / power unknown: the probe
  /// engine does not run (policy, not a fault).
  resourcePolicy,

  /// v4 — the probe engine's own WARP identity is not confirmed yet and a
  /// recent attempt failed (no repeated registrations).
  probeIdentityPending,

  /// v4 — Tor / Psiphon need an informed, explicit opt-in (bootstrap
  /// cost, observable protocol use); not enabled.
  explicitOptInRequired,

  /// v4 — the last probe-engine run did not complete (cancelled, host
  /// fault): nothing valid to show.
  incompleteProbe,
}

/// The route identity Shadow files evidence under. Kept deliberately
/// coarse and user-meaningful; it never contains an address.
class ShadowRouteId {
  const ShadowRouteId(this.key, {required this.protocol, this.component});

  /// Stable key, e.g. `active:torChain`, `leg:warp`, `leg:lantern`,
  /// `wire:warp-h3`.
  final String key;

  /// The protocol tile the route corresponds to (for names/icons).
  final ProtocolId protocol;

  /// For a component leg: the composite session it was observed inside.
  final ProtocolId? component;

  @override
  bool operator ==(Object other) => other is ShadowRouteId && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => key;
}

/// One measurement. Serializable; holds no address and no content.
class ShadowSample {
  const ShadowSample({
    required this.routeKey,
    required this.destinationId,
    required this.kind,
    required this.atMs,
    required this.ok,
    required this.failure,
    required this.validity,
    required this.networkKey,
    this.latencyMs,
    this.round,
  });

  final String routeKey;

  /// The catalog id of the controlled destination (never a user domain).
  final String destinationId;
  final MeasurementKind kind;
  final int atMs;
  final bool ok;
  final FailureClass failure;
  final Validity validity;

  /// IAPE's network key (`n:<hash>` / `c:<class>`), so evidence from one
  /// network never scores a route on another.
  final String networkKey;

  /// Only for [MeasurementKind.pathQuality] / wire probes; null otherwise.
  final int? latencyMs;

  /// The probe round this sample belongs to (cross-destination analysis).
  final int? round;

  Map<String, Object?> toJson() => {
        'r': routeKey,
        'd': destinationId,
        'k': kind.name,
        't': atMs,
        'ok': ok,
        'f': failure.name,
        'v': validity.reason?.name,
        'n': networkKey,
        if (latencyMs != null) 'l': latencyMs,
        if (round != null) 'g': round,
      };

  static ShadowSample? fromJson(Object? raw) {
    if (raw is! Map) return null;
    try {
      final kind = MeasurementKind.values.byName(raw['k'] as String);
      final failure = FailureClass.values.byName(raw['f'] as String);
      final v = raw['v'] as String?;
      return ShadowSample(
        routeKey: raw['r'] as String,
        destinationId: raw['d'] as String,
        kind: kind,
        atMs: (raw['t'] as num).toInt(),
        ok: raw['ok'] as bool,
        failure: failure,
        validity: v == null
            ? const Validity.valid()
            : Validity.invalid(InvalidReason.values.byName(v)),
        networkKey: raw['n'] as String,
        latencyMs: (raw['l'] as num?)?.toInt(),
        round: (raw['g'] as num?)?.toInt(),
      );
    } catch (_) {
      return null; // a malformed entry is dropped, never guessed
    }
  }

  ShadowSample copyWith({FailureClass? failure, Validity? validity}) =>
      ShadowSample(
        routeKey: routeKey,
        destinationId: destinationId,
        kind: kind,
        atMs: atMs,
        ok: ok,
        failure: failure ?? this.failure,
        validity: validity ?? this.validity,
        networkKey: networkKey,
        latencyMs: latencyMs,
        round: round,
      );
}

/// The user-visible status of one route.
enum ShadowRouteStatus {
  /// No valid evidence on this network yet.
  unknown,

  /// A probe is in flight and there is no score yet.
  checking,

  /// Scored, fresh enough, confident enough.
  measured,

  /// Evidence exists but is older than the freshness horizon.
  stale,

  /// The route's recent valid samples are failing.
  failing,

  /// The route cannot be evaluated now (see [ShadowLimit]).
  unavailable,
}
