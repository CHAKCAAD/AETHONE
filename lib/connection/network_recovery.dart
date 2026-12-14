/// Security Phase 1 (C + E) — the network side of connection recovery.
///
/// The Android VPN service owns ONE default-network callback for its
/// lifetime (net/NetworkWatch.kt) and pushes settled changes here
/// (`onNetworkEvent`: available / lost / switched / captive / validated /
/// link-changed + present/captive/validated flags — no addresses).
///
/// What this policy decides (pure, clock-injected, unit-tested):
///  * a session that went unhealthy while the physical network is GONE or
///    behind a CAPTIVE PORTAL is not a protocol failure: recovery WAITS for
///    a usable network (bounded) instead of burning the IAPE failover budget
///    on candidates that are fine;
///  * a usable change (validated after a portal sign-in, a switch to a new
///    network, the network coming back) WAKES a waiting recovery at once
///    instead of letting it sleep through its fixed probe delays;
///  * flapping (>= [flapThreshold] switches/losses within [flapWindow])
///    makes recovery wait for [settleAfterFlap] of quiet before it probes —
///    no reconnect storm on a bouncing Wi-Fi.
///
/// Usable = present AND not captive. VALIDATED is deliberately NOT required:
/// on networks that block Android's own connectivity check (common where
/// this app is used) the network never validates although the tunnel works.
///
/// Ownership: one instance per [PlatformEngineAdapter]; every wait is
/// bounded, cancellable through its `cancelled` predicate, and leaves no
/// timer behind (each waiter is removed when it completes).
library;

import 'dart:async';

enum NetChange { available, lost, switched, captive, validated, linkChanged, none }

NetChange parseNetChange(String? wire) => switch (wire) {
  'available' => NetChange.available,
  'lost' => NetChange.lost,
  'switched' => NetChange.switched,
  'captive' => NetChange.captive,
  'validated' => NetChange.validated,
  'link-changed' => NetChange.linkChanged,
  _ => NetChange.none,
};

enum NetWaitOutcome { usable, timedOut, cancelled }

class NetworkRecoveryPolicy {
  NetworkRecoveryPolicy({
    DateTime Function()? clock,
    this.flapWindow = const Duration(seconds: 60),
    this.flapThreshold = 4,
    this.settleAfterFlap = const Duration(seconds: 8),
    this.pollStep = const Duration(milliseconds: 250),
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration flapWindow;
  final int flapThreshold;
  final Duration settleAfterFlap;

  /// Granularity of the cancellation check while waiting.
  final Duration pollStep;

  // Until the first event the network is unknown: assume usable (the
  // pre-Phase-1 behaviour; never block recovery on missing information).
  bool _present = true;
  bool _captive = false;
  bool _validated = false;
  String _transport = 'unknown';
  bool _known = false;
  DateTime? _lastChangeAt;
  final List<DateTime> _churn = <DateTime>[];
  final List<Completer<bool>> _wakers = <Completer<bool>>[];

  bool get known => _known;
  bool get present => _present;
  bool get captive => _captive;
  bool get validated => _validated;
  String get transport => _transport;
  bool get usable => _present && !_captive;

  /// Security Phase 1.1 — how many disruptive events (lost / switched /
  /// captive) were seen. A connect attempt that spans a change of this
  /// counter ran across a network disruption: its outcome must not be
  /// learned as the candidate's (IAPE integration).
  int get disruptions => _disruptions;
  int _disruptions = 0;

  /// True while the network changed families/links too often recently.
  bool get flapping {
    _prune();
    return _churn.length >= flapThreshold;
  }

  /// Feeds one settled native event.
  void onEvent(
    NetChange change, {
    required bool present,
    required bool captive,
    bool validated = false,
    String transport = 'unknown',
  }) {
    if (change == NetChange.none) return;
    final now = _clock();
    _known = true;
    _present = present;
    _captive = captive;
    _validated = validated;
    _transport = transport;
    _lastChangeAt = now;
    if (change == NetChange.switched || change == NetChange.lost) {
      _churn.add(now);
      _prune();
    }
    if (change == NetChange.switched ||
        change == NetChange.lost ||
        change == NetChange.captive) {
      _disruptions++;
    }
    final wakes = change == NetChange.available ||
        change == NetChange.switched ||
        change == NetChange.validated ||
        change == NetChange.linkChanged;
    if (wakes && usable) _wakeAll();
  }

  /// Convenience for the platform map (`onNetworkEvent` arguments).
  void onPlatformEvent(Map<Object?, Object?> args) => onEvent(
    parseNetChange(args['change'] as String?),
    present: args['present'] == true,
    captive: args['captive'] == true,
    validated: args['validated'] == true,
    transport: (args['transport'] as String?) ?? 'unknown',
  );

  /// Sleeps up to [max]; returns true early when a USABLE change arrives
  /// (the recovery should probe right now), false when [max] elapsed.
  Future<bool> waitForChange(Duration max) => _sleep(max);

  /// Waits until the network is usable (and, after flapping, quiet for
  /// [settleAfterFlap]) — at most [budget]. [cancelled] is checked every
  /// [pollStep]; a cancelled wait returns at once.
  Future<NetWaitOutcome> waitUsable({
    required Duration budget,
    required bool Function() cancelled,
  }) async {
    final deadline = _clock().add(budget);
    while (true) {
      if (cancelled()) return NetWaitOutcome.cancelled;
      if (_readyNow()) return NetWaitOutcome.usable;
      final now = _clock();
      if (!now.isBefore(deadline)) return NetWaitOutcome.timedOut;
      final left = deadline.difference(now);
      await _sleep(left < pollStep ? left : pollStep);
    }
  }

  bool _readyNow() {
    if (!usable) return false;
    if (!flapping) return true;
    final last = _lastChangeAt;
    return last == null || _clock().difference(last) >= settleAfterFlap;
  }

  /// A sleep that a usable change cuts short: completes true when woken,
  /// false when [d] elapsed. The waiter and its timer are always released.
  Future<bool> _sleep(Duration d) {
    final c = Completer<bool>();
    _wakers.add(c);
    final t = Timer(d, () {
      if (!c.isCompleted) c.complete(false);
    });
    return c.future.whenComplete(() {
      t.cancel();
      _wakers.remove(c);
    });
  }

  void _wakeAll() {
    for (final c in List<Completer<bool>>.of(_wakers)) {
      if (!c.isCompleted) c.complete(true);
    }
  }

  void _prune() {
    final cutoff = _clock().subtract(flapWindow);
    _churn.removeWhere((t) => t.isBefore(cutoff));
  }

  /// Pending waiters (test seam: proves no waiter outlives its wait).
  int get pendingWaiters => _wakers.length;

  /// The failure reason when recovery gives up on a network that is still
  /// not usable — honest instead of blaming the protocol.
  String? get unusableReason => !_present
      ? 'networkUnavailable'
      : _captive
      ? 'captivePortal'
      : null;
}
