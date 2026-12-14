/// Battery (SDM phase 2 audit) — a page-scoped periodic poll that only
/// EXISTS while the app's UI is on screen.
///
/// The pages that poll native state (Traffic Analytics live speed 1 s,
/// Hybrid Routing status 3 s, the core log 2 s) used a plain
/// `Timer.periodic` whose callback returned early while the UI was hidden.
/// That kept the Dart isolate waking every 1–3 s for as long as the page
/// stayed in the navigation stack with the phone in a pocket — wakeups that
/// did nothing. [VisiblePeriodic] cancels the timer when the UI leaves the
/// screen (AppActivity.mobileVisible / foreground) and starts a fresh one
/// (with one immediate tick) when it comes back. [dispose] removes the
/// listeners and the timer: nothing outlives the page.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_activity.dart';

class VisiblePeriodic {
  VisiblePeriodic(this.period, this.onTick, {this.tickOnResume = true}) {
    AppActivity.mobileVisible.addListener(_sync);
    AppActivity.foreground.addListener(_sync);
    _sync();
  }

  final Duration period;
  final void Function() onTick;
  /// One immediate tick when the UI comes back (fresh numbers at once).
  final bool tickOnResume;
  Timer? _timer;
  bool _disposed = false;

  /// Live timers across all instances (battery regression tests).
  @visibleForTesting
  static int activeTimers = 0;

  bool get running => _timer != null;

  void _sync() {
    if (_disposed) return;
    final on = AppActivity.uiOnScreen;
    if (on && _timer == null) {
      _timer = Timer.periodic(period, (_) => onTick());
      activeTimers++;
      if (tickOnResume && _started) onTick();
      _started = true;
    } else if (!on && _timer != null) {
      _cancel();
    }
  }

  bool _started = false;

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    activeTimers--;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    AppActivity.mobileVisible.removeListener(_sync);
    AppActivity.foreground.removeListener(_sync);
    if (_timer != null) _cancel();
  }
}
