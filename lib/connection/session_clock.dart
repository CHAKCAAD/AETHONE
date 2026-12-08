/// The CONNECTION SESSION clock (Home Look 2 — the live duration inside
/// the connect button).
///
/// Lifecycle rules, driven ONLY by real state-machine edges (the store
/// feeds every committed transition):
///  * the session starts at the first `connected` — never at starting /
///    waitingForPermissions / connecting;
///  * a temporary `reconnecting` (and the `connecting` retry it leads to)
///    KEEPS the original start; landing back on `connected` resumes the
///    same session;
///  * disconnecting / disconnected / failed / a fresh starting walk END the
///    session (start cleared).
///
/// The elapsed time is always computed from the start TIMESTAMP and the
/// wall clock — never an incrementing counter — so it is correct after the
/// app was suspended in the background (a counter would have stopped) and
/// cannot drift. A wall clock moved backwards clamps to zero.
library;

import 'connection_state.dart';

class ConnectionSessionClock {
  ConnectionSessionClock({DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  DateTime? _start;
  bool _recovering = false;

  /// The session's start (null = no live session).
  DateTime? get start => _start;

  /// True while a started session is in a reconnect cycle.
  bool get recovering => _recovering;

  DateTime now() => _now();

  /// Elapsed session time (zero when no session).
  Duration elapsed() {
    final s = _start;
    if (s == null) return Duration.zero;
    final d = _now().difference(s);
    return d.isNegative ? Duration.zero : d;
  }

  /// Feed one committed transition.
  void onTransition(VpnState from, VpnState to) {
    switch (to) {
      case VpnState.connected:
        _start ??= _now();
        _recovering = false;
      case VpnState.reconnecting:
        // only a LIVE session can be recovering
        _recovering = _start != null;
      case VpnState.connecting:
        // the retry leg of a reconnect keeps the session; any other
        // connecting (a fresh walk, a retry from failed) has none.
        if (!(_recovering && from == VpnState.reconnecting)) _reset();
      case VpnState.starting:
      case VpnState.waitingForPermissions:
      case VpnState.disconnecting:
      case VpnState.disconnected:
      case VpnState.failed:
        _reset();
    }
  }

  void _reset() {
    _start = null;
    _recovering = false;
  }
}
