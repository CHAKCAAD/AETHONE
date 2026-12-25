/// S3.11 item 1 — Windows: a «Notify» limit really notifies.
///
/// Root cause of the bug: the engine's planner records every threshold it
/// crosses as an `alert` history event (sdm_controller.cpp RunCycle), but
/// nothing on Windows ever read them — a Notify limit (the default action)
/// warned no one, and only the Limits page's history list showed it.
///
/// This watcher polls the engine's own history (the same sdmQuotaHistory
/// call the page uses, nothing new in the engine contract), and hands every
/// NEW alert to [onAlert] once: the app shows it as an in-app message and,
/// while the window sits in the tray, as a notification-area balloon
/// (`window.notify`). The last alert seen is persisted, so a restart never
/// replays old alerts; the very first run only records where history
/// stands (no flood of alerts from before the update).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sdm_win_client.dart';

/// One crossed threshold, parsed from the engine's history event
/// (`detail` = `80%`, `100% at-least`, `100% blocked`).
class SdmAlert {
  const SdmAlert({
    required this.at,
    required this.app,
    required this.ruleId,
    required this.percent,
    this.atLeast = false,
    this.blocked = false,
  });

  final int at;
  final String app;
  final String ruleId;
  final int percent;
  final bool atLeast;
  final bool blocked;

  static SdmAlert? fromEvent(Map<String, dynamic> e) {
    if (e['kind'] != 'alert') return null;
    final at = (e['at'] as num?)?.toInt() ?? 0;
    final detail = e['detail'] as String? ?? '';
    final m = RegExp(r'^(\d{1,3})%').firstMatch(detail);
    if (at <= 0 || m == null) return null;
    return SdmAlert(
      at: at,
      app: e['app'] as String? ?? '',
      ruleId: e['rule'] as String? ?? '',
      percent: int.parse(m.group(1)!),
      atLeast: detail.contains('at-least'),
      blocked: detail.contains('blocked'),
    );
  }
}

class SdmAlertWatcher {
  SdmAlertWatcher({
    SdmWinClient? client,
    Future<SharedPreferences>? prefs,
    required this.onAlert,
  })  : _c = client ?? SdmWinClient.instance,
        _prefs = prefs ?? SharedPreferences.getInstance();

  static const String prefKey = 'sdm.win.lastAlertAt';

  /// How often the history is read (the planner itself runs every 5 s).
  static const Duration every = Duration(seconds: 15);

  final SdmWinClient _c;
  final Future<SharedPreferences> _prefs;
  final void Function(SdmAlert alert) onAlert;
  Timer? _timer;
  bool _busy = false;

  /// Reads the history once and reports the alerts newer than the last one
  /// seen (oldest first). Returns them (tests). Never throws.
  Future<List<SdmAlert>> poll() async {
    if (!_c.supported || _busy) return const [];
    _busy = true;
    try {
      final prefs = await _prefs;
      final events = await _c.history(limit: 40);
      final alerts = [
        for (final e in events) ?SdmAlert.fromEvent(e),
      ]..sort((a, b) => a.at.compareTo(b.at));
      final newest = alerts.isEmpty ? 0 : alerts.last.at;
      final last = prefs.getInt(prefKey);
      if (last == null) {
        // first run: remember where history stands, report nothing old
        await prefs.setInt(prefKey, newest);
        return const [];
      }
      final fresh = [for (final a in alerts) if (a.at > last) a];
      if (fresh.isEmpty) return const [];
      await prefs.setInt(prefKey, fresh.last.at);
      for (final a in fresh) {
        onAlert(a);
      }
      return fresh;
    } on Object catch (e) {
      // the measuring service may be down: the next poll tries again
      debugPrint('SdmAlertWatcher: $e');
      return const [];
    } finally {
      _busy = false;
    }
  }

  void start() {
    if (!_c.supported || _timer != null) return;
    unawaited(poll());
    _timer = Timer.periodic(every, (_) => unawaited(poll()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// The words of an alert ([fa] = Persian), title + body.
(String, String) sdmAlertText(bool fa, SdmAlert a, String appLabel) {
  final p = '${a.atLeast ? (fa ? 'دست‌کم ' : 'at least ') : ''}${a.percent}%';
  if (fa) {
    return (
      'سهمیهٔ داده',
      a.percent >= 100
          ? '$appLabel به سقف سهمیه‌اش رسید ($p)${a.blocked ? ' — اتصال‌های جدیدش مسدود است' : ''}'
          : '$appLabel به $p سهمیه‌اش رسید',
    );
  }
  return (
    'Data limit',
    a.percent >= 100
        ? '$appLabel reached its limit ($p)${a.blocked ? ' — its new connections are blocked' : ''}'
        : '$appLabel reached $p of its limit',
  );
}
