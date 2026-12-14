/// SNI Scanner 2.1: the one gate for every operation that touches the
/// Aether core's shared process environment.
///
/// WHY a gate (evidence: Aether v2.5.0, pin 88393a60, aether/src):
///  * `ffi.rs`: `aether_identity_open`, `aether_verify_start` and
///    `aether_core_start` only parse their JSON payload on the calling
///    thread. Each one then returns `{"job":id}` and does ALL of its work
///    in a job on the core's own tokio runtime (`spawn_job` →
///    `runtime.spawn`). So returning from an FFI call is NOT the point where
///    the environment has been read.
///  * `settings.rs`: every core setting is read through `settings::var`.
///    That checks an in-memory table that the CLI parser fills, and falls
///    back to `std::env::var` (libc `getenv`) for any key the CLI did not
///    set. Reads are LAZY and happen while the job runs, for example
///    `quic.rs masque_sni()` at each handshake.
///  * `aether_core_start` → `lib.rs run_with` resets the table
///    (`settings::fresh()`) and parses the CLI INSIDE the job. Then, for
///    as long as the core runs, it falls back to the environment for
///    every unset key.
///  * POSIX `setenv`/`unsetenv` racing a `getenv` on another thread is not
///    thread-safe (bionic/glibc).
///
/// Therefore:
///  * an SNI probe owns the environment from the moment it plants its
///    variables (and through `aether_identity_open`) until its job has
///    reached `done`, or until a bounded wait after cancellation, and its
///    plants are restored;
///  * a connect owns it from `clearAetherEnvironment()` until its core job
///    is torn down. The core reads the environment for its whole run, so
///    no probe may write it meanwhile. The VPN-state policy enforces the
///    same rule on the scanner side: probes run only while disconnected.
///
/// Policy:
///  * one holder at a time, served first come, first served;
///  * a CORE request preempts a probe. The holding probe's [onPreempt] runs
///    at once (it cancels its job), and the core waits for the release.
///    The wait is bounded by [coreWaitBudget], so a connect is never stuck
///    behind a probe that does not unwind (the probe paths themselves are
///    bounded);
///  * a PROBE request is refused (null) while a core holds the gate or
///    waits for it, and gives up after its own budget. A probe never waits
///    behind a connect;
///  * a lease is released exactly once. Releasing a stale lease (one that
///    already released or was superseded) is a no-op, so an old probe's
///    `finally` can never release a newer holder's gate.
library;

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Who holds or wants the gate.
enum AetherGateOwner { core, probe }

/// One holding of the gate. Release it exactly once (idempotent).
class AetherGateLease {
  AetherGateLease._(this._gate, this.owner, this.id);

  final AetherProcessGate _gate;
  final AetherGateOwner owner;

  /// Monotonic id. A later lease always has a larger id.
  final int id;
  bool _released = false;

  bool get isReleased => _released;

  /// True while this lease is the gate's holder. A probe lease stops being
  /// current when a core took the gate over after [coreWaitBudget]. Its
  /// owner must then leave the environment alone, because the connect
  /// already owns it.
  bool get isCurrent => !_released && identical(_gate._holder, this);

  /// True when a core took this gate over from a probe that did not unwind
  /// within [AetherProcessGate.coreWaitBudget].
  bool forced = false;

  /// Hands the gate to the next waiter. A second call does nothing.
  void release() {
    if (_released) return;
    _released = true;
    _gate._release(this);
  }
}

class _Waiter {
  _Waiter(this.owner, this.onPreempt);
  final AetherGateOwner owner;
  final VoidCallback? onPreempt;
  final Completer<AetherGateLease?> done = Completer<AetherGateLease?>();
}

class AetherProcessGate {
  AetherProcessGate({
    this.coreWaitBudget = const Duration(seconds: 8),
    this.probeWaitBudget = const Duration(seconds: 2),
  });

  /// The process-wide instance shared by the connect path
  /// (`platform_engine_adapter.dart`) and the SNI probe
  /// (`sni_probe.dart`).
  static AetherProcessGate instance = AetherProcessGate();

  /// How long a core request waits for a preempted probe before it goes
  /// ahead anyway (the probe paths are bounded well below this).
  final Duration coreWaitBudget;

  /// How long a probe waits for the gate before it gives up.
  final Duration probeWaitBudget;

  AetherGateLease? _holder;
  VoidCallback? _holderPreempt;
  final Queue<_Waiter> _waiters = Queue<_Waiter>();
  int _nextId = 0;

  /// Debug/test view.
  AetherGateLease? get holder => _holder;
  bool get isFree => _holder == null;
  int get waiting => _waiters.length;
  bool get coreHeldOrWaiting =>
      _holder?.owner == AetherGateOwner.core ||
      _waiters.any((w) => w.owner == AetherGateOwner.core);

  /// For the connect path. Preempts a probe holder (its [onPreempt]),
  /// then waits for the gate. When [coreWaitBudget] runs out, the core
  /// TAKES the gate over (a [AetherGateLease.forced] lease): the stuck
  /// probe's lease stops being current, so its late `finally` neither
  /// restores the environment nor releases the core's gate. A connect is
  /// never blocked forever.
  Future<AetherGateLease> acquireForCore() {
    final h = _holder;
    if (h == null && _waiters.isEmpty) {
      return Future.value(_grant(AetherGateOwner.core, null));
    }
    if (h != null && h.owner == AetherGateOwner.probe) {
      final p = _holderPreempt;
      _holderPreempt = null; // preempt once
      if (p != null) {
        try {
          p();
        } catch (_) {}
      }
    }
    // A core request goes ahead of queued probes, which are refused.
    for (final w in _waiters.where((w) => w.owner == AetherGateOwner.probe)) {
      if (!w.done.isCompleted) w.done.complete(null);
    }
    _waiters.removeWhere((w) => w.owner == AetherGateOwner.probe);
    final w = _Waiter(AetherGateOwner.core, null);
    _waiters.add(w);
    return w.done.future
        .timeout(
          coreWaitBudget,
          onTimeout: () {
            _waiters.remove(w);
            // Take over: the current holder (a stuck probe) is superseded.
            return _grant(AetherGateOwner.core, null)..forced = true;
          },
        )
        .then((l) => l!);
  }

  /// For the SNI probe. Returns null when a core holds or wants the gate,
  /// or when [probeWaitBudget] runs out. [onPreempt] is called (at most
  /// once) if a connect arrives while this probe holds the gate.
  Future<AetherGateLease?> acquireForProbe({VoidCallback? onPreempt}) {
    if (coreHeldOrWaiting) return Future.value(null);
    if (_holder == null && _waiters.isEmpty) {
      return Future.value(_grant(AetherGateOwner.probe, onPreempt));
    }
    final w = _Waiter(AetherGateOwner.probe, onPreempt);
    _waiters.add(w);
    return w.done.future.timeout(
      probeWaitBudget,
      onTimeout: () {
        _waiters.remove(w);
        return null;
      },
    );
  }

  AetherGateLease _grant(AetherGateOwner owner, VoidCallback? onPreempt) {
    final lease = AetherGateLease._(this, owner, ++_nextId);
    _holder = lease;
    _holderPreempt = onPreempt;
    return lease;
  }

  void _release(AetherGateLease lease) {
    if (!identical(_holder, lease)) return; // stale: never touch a newer one
    _holder = null;
    _holderPreempt = null;
    while (_waiters.isNotEmpty) {
      final w = _waiters.removeFirst();
      if (w.done.isCompleted) continue; // timed out meanwhile
      w.done.complete(_grant(w.owner, w.onPreempt));
      return;
    }
  }

  /// Tests only: a fresh gate state.
  @visibleForTesting
  void debugReset() {
    for (final w in _waiters) {
      if (!w.done.isCompleted) w.done.complete(null);
    }
    _waiters.clear();
    _holder = null;
    _holderPreempt = null;
  }
}
