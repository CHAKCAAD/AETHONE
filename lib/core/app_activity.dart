/// r33 (Windows CPU/RAM round) — the app's foreground truth for the work
/// that only matters while somebody LOOKS at the window.
///
/// Owner: «مصرف CPU و RAM روی ویندوز یه مقدار بالاست». On the desktop the
/// window stays VISIBLE while the user works in another app (or sits behind
/// it): Flutter keeps rendering every frame a running ticker asks for, so
/// the home's decorative infinite loops (the connected aurora + breath, the
/// hero bob, the map pulse, the side-pattern sway, the walk marches) kept
/// repainting at the display rate all day. Flutter itself stops producing
/// frames only once the window is HIDDEN/minimised; an unfocused-but-visible
/// window (AppLifecycleState.inactive on the Windows embedder) still paints.
///
/// [AppActivity.foreground] is true while the app is `resumed` — on the
/// desktop that is "the window is visible AND focused". Two consumers:
///  * [LoopGate] — the decorative infinite loops park while it is false
///    (one-shots, implicit animations and state text are NOT gated: what
///    the window shows stays true, it just stops idling at 60 fps);
///  * the engine adapter's steady-state ticker — the end-to-end trace (a
///    TLS request through the tunnel) runs at a slower cadence while the
///    stats it feeds are not on screen.
///
/// Android keeps its pre-r33 decorative-loop behaviour ([foreground]
/// stays true there); 2.5.0 adds [AppActivity.mobileVisible], which only
/// slows the connected trace cadence while the phone UI is backgrounded.
library;

import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';

abstract final class AppActivity {
  /// True while the app is in the foreground (desktop: visible + focused).
  static final ValueNotifier<bool> foreground = ValueNotifier<bool>(true);

  /// Test seam: force the desktop gating on/off (null = the real platform).
  @visibleForTesting
  static bool? debugDesktop;

  /// Whether the lifecycle gating applies on this host: the REAL desktop
  /// runners only (Windows / Linux set `AETHONE_DESKTOP_ENGINE=1` in their
  /// main before Dart starts; `flutter test` hosts never do, exactly like
  /// [DesktopTraySync]). Android/iOS keep every loop and the 5 s trace.
  static bool get isDesktop =>
      debugDesktop ??
      ((Platform.isWindows || Platform.isLinux) &&
          Platform.environment['AETHONE_DESKTOP_ENGINE'] == '1');

  /// 2.5.0 battery round — true while the app's UI is on screen on a
  /// MOBILE host (resumed or merely inactive — a system dialog such as the
  /// VPN consent, the notification shade). False once it is paused/hidden
  /// (home button, screen off). The decorative [foreground] gate keeps its
  /// desktop-only rule; this flag only slows the connected trace cadence
  /// while nobody can see its numbers.
  static final ValueNotifier<bool> mobileVisible = ValueNotifier<bool>(true);

  /// Feeds one lifecycle state (the root widget's observer calls this).
  static void onLifecycle(AppLifecycleState state) {
    if (!isDesktop) {
      mobileVisible.value = state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive;
      return;
    }
    foreground.value = state == AppLifecycleState.resumed;
  }

  /// Battery audit — whether the app's UI is on screen on ANY host
  /// (desktop: visible + focused; mobile: resumed/inactive). Page-scoped
  /// live pollers (analytics, hybrid status, settings) skip their
  /// platform-channel reads while this is false; the next tick after the
  /// UI returns reads again.
  static bool get uiOnScreen =>
      isDesktop ? foreground.value : mobileVisible.value;

  /// Whether decorative infinite loops may run right now.
  static bool get loopsAllowed => foreground.value;
}

/// Mixin for a State that owns a decorative infinite loop: [loopsAllowed]
/// joins the loop's run condition, and [onLoopGateChanged] re-evaluates it
/// whenever the app moves between foreground and background.
mixin LoopGate<T extends StatefulWidget> on State<T> {
  bool get loopsAllowed => AppActivity.loopsAllowed;

  /// Re-run the loop's own retune/sync with the new [loopsAllowed].
  @protected
  void onLoopGateChanged();

  void _onGate() {
    if (mounted) onLoopGateChanged();
  }

  @override
  void initState() {
    super.initState();
    AppActivity.foreground.addListener(_onGate);
  }

  @override
  void dispose() {
    AppActivity.foreground.removeListener(_onGate);
    super.dispose();
  }
}
