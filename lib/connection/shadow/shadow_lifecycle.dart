/// docs/shadow-mode.md §17.9 — the one place the app's way out (Android
/// paused / hidden / detached, the desktop quit) reaches Shadow and the
/// learned Auto state.
///
/// Before: the Shadow history wrote at most every 5 minutes and never on
/// the way out; IAPE wrote 3 s after the last change. A kill inside those
/// windows lost what was learned. Now every exit-ish lifecycle edge writes
/// whatever is dirty, bounded so a stuck disk never holds the UI or the
/// quit, and stops a running probe engine (§17.4: a probe child never
/// outlives the app's interest in it).
library;

import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;

import '../ahre/ahre_coordinator.dart';
import '../iape/iape_hub.dart';
import 'shadow_hub.dart';

abstract final class ShadowLifecycle {
  /// Upper bound of one flush (each part is also individually guarded).
  static const Duration budget = Duration(seconds: 2);

  /// Extra hooks run by [flushAll] (the probe engine registers its stop
  /// here; tests add fakes). Each hook must be idempotent.
  static final List<Future<void> Function()> hooks = [];

  /// The lifecycle edges that may precede a kill.
  static bool isExitEdge(AppLifecycleState s) =>
      s == AppLifecycleState.paused ||
      s == AppLifecycleState.hidden ||
      s == AppLifecycleState.detached;

  /// Writes Shadow + IAPE state that changed and runs [hooks]. Never
  /// throws; returns within [budget].
  static Future<void> flushAll({
    ShadowHub? shadow,
    Future<void> Function()? iapeFlush,
    Future<void> Function()? ahreFlush,
  }) async {
    final s = shadow ?? ShadowHub.instance;
    final iape = iapeFlush ?? IapeHub.instance.flushNow;
    final ahre = ahreFlush ?? AhreCoordinator.flushIfLoaded;
    final parts = <Future<void>>[
      // §17.4: a probe engine never outlives the app's foreground.
      _guard(s.stopProbeEngine),
      _guard(s.flush),
      _guard(iape),
      _guard(ahre),
      for (final h in List.of(hooks)) _guard(h),
    ];
    try {
      await Future.wait(parts).timeout(budget);
    } catch (_) {}
  }

  static Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {}
  }
}
