/// Telegram Proxy (Windows) — whether the proxy really WORKS, derived from
/// what moves through it rather than from the launcher's `client` events.
///
/// Why: the launcher reports `client connected|idle` on every first-open /
/// last-close of a local connection. Telegram Desktop opens short-lived
/// connections, so that field flaps every second — also (and most of all)
/// while every Telegram DC is unreachable and nothing is relayed. A chip
/// read from it said «Telegram connected» or flickered while Telegram was
/// in fact cut off. The runner's `upstream` is one global ok|failing flag
/// (the launcher's monitor flips it on a threshold of consecutive dial
/// failures and back on any success), and `statsUp` / `statsDown` are the
/// launcher's CUMULATIVE byte counters, refreshed by its 10-s `stats`
/// tick (no onTgProxyState event for them: they are read by polling).
///
/// [TgProxyHealth] is a pure tracker (the clock is passed in): it is fed
/// every status the page sees (events, polls, call answers) and answers
/// ONE stable [TgProxyChip] with hysteresis:
///
///  * **working** the moment bytes arrive FROM Telegram (a `statsDown`
///    increase; or `statsWsActive` > 0 when a runner reports it), and for
///    [workingHold] after the last such increase — never on client events;
///  * **degraded** while bytes flow but the upstream flag is failing or
///    said so within [degradedHold] (per-DC flapping holds it steady) —
///    some DCs fail;
///  * **checking** — Telegram is attached / the upstream just started
///    failing, and it is too early to tell (≤ [failingConfirm] /
///    [firstLook] / [triesConfirm]);
///  * **servers unreachable** only after SUSTAINED failure with no bytes:
///    the upstream flag failing for [failingConfirm], or Telegram retrying
///    ([triesMin] client attaches) for [triesConfirm] with nothing coming
///    back, or (newer runners) `statsErrors` rising with no bytes for
///    [errorsConfirm];
///  * **reconnecting** for [reconnectWindow] after a network change (the
///    runner's `ifIndex` changed — a VPN connect / disconnect, Wi-Fi
///    switch) or an automatic process restart, while Telegram had been
///    using the proxy — a brief VPN blip is never «unreachable»;
///  * **idle**: [TgProxyChip.proxyRunning] (Telegram has not used the proxy
///    in this run) or [TgProxyChip.quiet] (it has, nothing moves now);
///  * the supervisor's own hard states (off, starting, crashed, blocked,
///    port conflict, missing files, unknown) pass straight through.
library;

import 'telegram_proxy_client.dart';

/// What the hero shows: one chip plus the live figures behind it.
class TgProxyHealthView {
  const TgProxyHealthView({
    required this.chip,
    this.downRate = 0,
    this.upRate = 0,
    this.updatedAt,
    this.lastTrafficAt,
  });

  final TgProxyChip chip;

  /// bytes per second (0 = not moving / unknown)
  final double downRate;
  final double upRate;

  /// the last status the page received (poll, event or call answer)
  final DateTime? updatedAt;

  /// the last time bytes came back from Telegram (this run of the proxy)
  final DateTime? lastTrafficAt;

  bool get hasRate => downRate > 0 || upRate > 0;
}

class TgProxyHealth {
  /// «working» holds this long after the last byte from Telegram (the
  /// launcher's stats tick is 10 s: 2½ ticks of silence before leaving).
  static const Duration workingHold = Duration(seconds: 25);

  /// After Telegram attached to a fresh run, how long «checking» may last
  /// before the first stats tick proves or disproves traffic.
  static const Duration firstLook = Duration(seconds: 12);

  /// The upstream flag must stay failing this long (with no bytes) before
  /// the hero says «servers unreachable».
  static const Duration failingConfirm = Duration(seconds: 12);

  /// Telegram retrying ([triesMin] attaches) with nothing back this long =
  /// unreachable (the flapping `client` events while every DC is down).
  static const Duration triesConfirm = Duration(seconds: 20);
  static const int triesMin = 3;

  /// A retry streak ends after this long without a new attach.
  static const Duration triesForget = Duration(seconds: 30);

  /// Newer runners: `statsErrors` rising with no bytes this long.
  static const Duration errorsConfirm = Duration(seconds: 20);

  /// The upstream flag must read «ok» this long before a failure streak
  /// ends (it flips back on a single successful dial).
  static const Duration recoverConfirm = Duration(seconds: 10);

  /// Flowing traffic reads «degraded» while the flag said «failing» this
  /// recently (per-DC flapping every few seconds stays one steady state).
  static const Duration degradedHold = Duration(seconds: 15);

  /// After a network change / an automatic restart.
  static const Duration reconnectWindow = Duration(seconds: 20);

  /// The rate is shown only while the byte counters moved this recently.
  static const Duration rateStale = Duration(seconds: 25);

  /// How recently Telegram must have used the proxy for a network change
  /// or restart to read as «reconnecting».
  static const Duration usedRecently = Duration(minutes: 5);

  TgProxyStatus? _last;
  DateTime? _updatedAt;

  // the process / network identity
  int _pid = 0;
  int _restarts = -1;
  int _ifIndex = 0;

  // byte counters (cumulative in the launcher)
  int? _up, _down;
  DateTime? _bytesAt;
  double _upRate = 0, _downRate = 0;
  DateTime? _lastTrafficAt;
  int? _errors;
  DateTime? _errorsSince;

  DateTime? _runningSince;
  DateTime? _failingSince;
  DateTime? _okSince;
  DateTime? _lastFailingAt;

  // Telegram's attach attempts (client idle → connected) with no bytes
  String _client = '';
  DateTime? _triesSince;
  DateTime? _lastTryAt;
  int _tries = 0;

  DateTime? _reconnectUntil;

  TgProxyStatus? get last => _last;
  DateTime? get updatedAt => _updatedAt;
  DateTime? get lastTrafficAt => _lastTrafficAt;

  static bool _soft(TgProxyState s) => s == TgProxyState.running || s == TgProxyState.degraded;

  bool _usedRecently(DateTime now) => _lastTrafficAt != null && now.difference(_lastTrafficAt!) < usedRecently;

  void _resetRun() {
    _up = _down = null;
    _bytesAt = null;
    _upRate = _downRate = 0;
    _errors = null;
    _errorsSince = null;
    _failingSince = null;
    _okSince = null;
    _lastFailingAt = null;
    _client = '';
    _triesSince = null;
    _lastTryAt = null;
    _tries = 0;
    _runningSince = null;
  }

  void _reconnect(DateTime now) => _reconnectUntil = now.add(reconnectWindow);

  /// Feed one status (in arrival order). Idempotent for a repeated status.
  void observe(TgProxyStatus s, DateTime now) {
    final prev = _last;
    _last = s;
    _updatedAt = now;

    final st = s.quotaBlocked ? TgProxyState.blocked : s.state;
    if (!_soft(st)) {
      switch (st) {
        case TgProxyState.starting:
          // the supervisor cycling a process Telegram was using = a
          // reconnect, not a fresh start
          if (prev != null && _soft(prev.state) && _usedRecently(now)) _reconnect(now);
          _resetRun();
        case TgProxyState.crashed:
          // a process that dies under a network switch and is retried at
          // once: «reconnecting» first; «crashed» if it does not come back
          if (prev != null && _soft(prev.state) && _usedRecently(now) && !s.crashLoop) _reconnect(now);
          _resetRun();
        default:
          // off / blocked / port conflict / missing / unknown: a new story
          _resetRun();
          _lastTrafficAt = null;
          _reconnectUntil = null;
      }
      _pid = s.pid;
      _restarts = s.restarts;
      return;
    }

    // ---- a new process or a new network ----
    final newProcess = (_pid != 0 && s.pid != 0 && s.pid != _pid) || (_restarts >= 0 && s.restarts > _restarts);
    if (newProcess) {
      _resetRun();
      if (_usedRecently(now)) _reconnect(now);
    }
    if (_ifIndex != 0 && s.ifIndex != 0 && s.ifIndex != _ifIndex) {
      // a VPN connect / disconnect or a network switch: failures right
      // after it belong to the switch, not to Telegram's servers
      _failingSince = null;
      _okSince = null;
      _triesSince = null;
      _tries = 0;
      if (_usedRecently(now) || _runningSince != null) _reconnect(now);
    }
    if (s.pid != 0) _pid = s.pid;
    _restarts = s.restarts;
    if (s.ifIndex != 0) _ifIndex = s.ifIndex;
    _runningSince ??= now;

    // ---- bytes ----
    final up = s.statsUp, down = s.statsDown;
    var traffic = false;
    if (_down == null || _up == null || down < _down! || up < _up!) {
      // first sample of this run, or the counters restarted
      _up = up;
      _down = down;
      _bytesAt = now;
    } else if (down > _down! || up > _up!) {
      final dt = now.difference(_bytesAt!).inMilliseconds / 1000.0;
      final secs = dt < 1 ? 1.0 : dt;
      final dr = (down - _down!) / secs, ur = (up - _up!) / secs;
      // a light smoothing: half the new interval, half the last one
      _downRate = _downRate == 0 ? dr : (_downRate + dr) / 2;
      _upRate = _upRate == 0 ? ur : (_upRate + ur) / 2;
      traffic = down > _down!;
      _up = up;
      _down = down;
      _bytesAt = now;
    }
    final ws = s.raw['statsWsActive'];
    if (ws is num && ws > 0) traffic = true;
    if (traffic) {
      _lastTrafficAt = now;
      _reconnectUntil = null;
      _triesSince = null;
      _tries = 0;
      _errorsSince = null;
    }

    // ---- errors (newer runners) ----
    final e = s.raw['statsErrors'];
    if (e is num) {
      final ev = e.toInt();
      if (_errors != null && ev > _errors! && !traffic) _errorsSince ??= now;
      _errors = ev;
    }

    // ---- the upstream flag ----
    final failing = s.upstream == 'failing' || s.state == TgProxyState.degraded;
    if (failing) {
      _failingSince ??= now;
      _okSince = null;
      _lastFailingAt = now;
    } else if (_failingSince != null) {
      // the flag flips back on ONE success: a failure streak ends only
      // after [recoverConfirm] of «ok»
      _okSince ??= now;
      if (now.difference(_okSince!) >= recoverConfirm) {
        _failingSince = null;
        _okSince = null;
      }
    }

    // ---- Telegram's attach attempts ----
    if (_lastTryAt != null && now.difference(_lastTryAt!) > triesForget) {
      _triesSince = null;
      _tries = 0;
    }
    if (s.client == 'connected' && _client != 'connected') {
      _triesSince ??= now;
      _lastTryAt = now;
      _tries++;
    }
    _client = s.client;
  }

  /// The chip at [now] (call it on every rebuild: hysteresis is time based).
  TgProxyChip chipAt(DateTime now) {
    final s = _last;
    if (s == null) return TgProxyChip.unknown;
    if (s.quotaBlocked || s.state == TgProxyState.blocked) return TgProxyChip.blockedByLimit;
    final reconnecting = _reconnectUntil != null && now.isBefore(_reconnectUntil!);
    switch (s.state) {
      case TgProxyState.off:
        return TgProxyChip.off;
      case TgProxyState.starting:
        return reconnecting ? TgProxyChip.reconnecting : TgProxyChip.starting;
      case TgProxyState.missingBinary:
        return TgProxyChip.missingBinary;
      case TgProxyState.portConflict:
        return TgProxyChip.portConflict;
      case TgProxyState.crashed:
        return reconnecting && !s.crashLoop ? TgProxyChip.reconnecting : TgProxyChip.crashed;
      case TgProxyState.blocked:
        return TgProxyChip.blockedByLimit;
      case TgProxyState.unknown:
        return TgProxyChip.unknown;
      case TgProxyState.running:
      case TgProxyState.degraded:
        break;
    }

    // a confirmed failure streak survives [recoverConfirm] of «ok» (the
    // flag flips back on one success); an unconfirmed one ends at once
    final failingNow = _failingSince != null &&
        (_okSince == null ||
            (now.difference(_okSince!) < recoverConfirm && _okSince!.difference(_failingSince!) >= failingConfirm));
    final flowing = _lastTrafficAt != null && now.difference(_lastTrafficAt!) < workingHold;
    // a reconnect began after the last byte (any new byte ends it)
    if (reconnecting) return TgProxyChip.reconnecting;
    if (flowing) {
      final failedLately = _lastFailingAt != null && now.difference(_lastFailingAt!) < degradedHold;
      return failingNow || failedLately ? TgProxyChip.degraded : TgProxyChip.telegramConnected;
    }

    if (failingNow) {
      return now.difference(_failingSince!) >= failingConfirm ? TgProxyChip.upstreamFailing : TgProxyChip.checking;
    }
    if (_errorsSince != null && now.difference(_errorsSince!) >= errorsConfirm) return TgProxyChip.upstreamFailing;

    final trying = _triesSince != null && _lastTryAt != null && now.difference(_lastTryAt!) <= triesForget;
    if (trying) {
      if (_tries >= triesMin && now.difference(_triesSince!) >= triesConfirm) return TgProxyChip.upstreamFailing;
      // Telegram attached, no byte back yet: too early to tell — unless
      // it has been sitting on one quiet connection (no retries) a while
      if (now.difference(_triesSince!) < triesConfirm || _tries >= triesMin) return TgProxyChip.checking;
    }
    if (_runningSince != null && now.difference(_runningSince!) < firstLook && s.client == 'connected') {
      return TgProxyChip.checking;
    }
    final used = _lastTrafficAt != null || s.statsDown > 0;
    return used ? TgProxyChip.quiet : TgProxyChip.proxyRunning;
  }

  TgProxyHealthView viewAt(DateTime now) {
    final chip = chipAt(now);
    final live = (chip == TgProxyChip.telegramConnected || chip == TgProxyChip.degraded) &&
        _bytesAt != null &&
        now.difference(_bytesAt!) < rateStale;
    return TgProxyHealthView(
      chip: chip,
      downRate: live ? _downRate : 0,
      upRate: live ? _upRate : 0,
      updatedAt: _updatedAt,
      lastTrafficAt: _lastTrafficAt,
    );
  }
}
