/// r31 — the desktop phone frame (Windows/Linux runners only).
///
/// Every AETHONE layout is drawn from the design package's 402x874 phone
/// frame and scales by WIDTH (`width / AethGeometry.refWidth`), so a window
/// whose client area is relatively SHORTER than that frame (a maximised
/// window, a snapped half, a user drag) asked every page for more height
/// than it had — the owner saw the speed test page break. The runner now
/// opens at the design aspect (windows/runner/win32_window.cpp) and this
/// frame letterboxes any other size: the app lays out inside the largest
/// 402:874 box that fits, centred, and the gutters wear the page
/// background — no page ever overflows, at any window size.
///
/// r32 — on the Windows runner the frame also carries the app's own title
/// bar ([WindowChromeBar], lib/core/window_chrome.dart) in place of the
/// native one: the bar spans the full window width on top, and the
/// letterbox fits the design box into the area BELOW it (the runner opens
/// the window at design-aspect content + the bar, so the default window
/// still has no gutters). Linux keeps its native decorations.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'design_tokens.dart';
import 'motion.dart';
import 'window_chrome.dart';

class DesktopFrame extends StatelessWidget {
  const DesktopFrame({
    super.key,
    required this.child,
    this.enabled,
    this.chrome,
    this.motionStyleOf,
  });

  final Widget child;

  /// null = the real desktop runner only (its env flag; the test hosts and
  /// Android never set it).
  final bool? enabled;

  /// r32 — the app's own title bar. null = the Windows desktop runner only
  /// (the frameless runner draws no native caption; everywhere else the
  /// bar would be a second one).
  final bool? chrome;

  /// r32 — the app's effective motion style (the animations-off switch
  /// and the platform's reduce-motion), for the bar's hover washes. null =
  /// the platform reduce-motion flag alone.
  final MotionStyle Function()? motionStyleOf;

  static bool get onDesktopRunner =>
      debugForceDesktopRunner ??
      ((Platform.isWindows || Platform.isLinux) &&
          Platform.environment['AETHONE_DESKTOP_ENGINE'] == '1');

  /// Test seam (round 32): force the desktop-runner answer so the REAL
  /// shell can be driven exactly as the Windows build lays it out.
  @visibleForTesting
  static bool? debugForceDesktopRunner;

  /// The frameless Windows runner (r32).
  static bool get chromeOnRunner =>
      onDesktopRunner && defaultTargetPlatform == TargetPlatform.windows;

  static const double aspect = AethGeometry.refWidth / AethGeometry.refHeight;

  /// The largest design-aspect box inside [window] (pure — unit-tested).
  static Size fitBox(Size window) {
    if (window.width <= 0 || window.height <= 0) return window;
    final byHeight = Size(window.height * aspect, window.height);
    if (byHeight.width <= window.width) return byHeight;
    return Size(window.width, window.width / aspect);
  }

  @override
  Widget build(BuildContext context) {
    final letterbox = enabled ?? onDesktopRunner;
    final withChrome = chrome ?? chromeOnRunner;
    if (!withChrome) {
      return letterbox ? _Letterbox(stable: false, child: child) : child;
    }
    // The bar's tooltips need an Overlay ABOVE the navigator (the frame
    // sits in MaterialApp.builder): one wrapping overlay for the whole
    // frame; every route keeps using the navigator's own overlay.
    return Overlay.wrap(
      child: ColoredBox(
        color: AethColors.bgScreen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WindowChromeBar(motionStyle: motionStyleOf?.call()),
            // Its own semantics container: a route's BlockSemantics (a
            // dialog, a page) then hides only what lies below IT, never the
            // bar's controls.
            Expanded(
              child: Semantics(
                container: true,
                child: letterbox
                    ? _Letterbox(stable: true, child: child)
                    : _BelowBar(child: child),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The content area below the bar, not letterboxed: the app's MediaQuery
/// size is the area it really has.
class _BelowBar extends StatelessWidget {
  const _BelowBar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.maybeOf(context);
        if (media == null || !constraints.biggest.isFinite) return child;
        return MediaQuery(
          data: media.copyWith(size: constraints.biggest),
          child: child,
        );
      },
    );
  }
}

class _Letterbox extends StatelessWidget {
  const _Letterbox({required this.stable, required this.child});

  /// r32 — true: ONE widget structure at every size (the box simply equals
  /// the area at the design aspect), so crossing the aspect while the user
  /// drags never re-parents the app subtree. false keeps the r31 shape
  /// (the bare child at the design aspect).
  final bool stable;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final window = constraints.biggest;
        if (!window.isFinite) return child;
        var box = DesktopFrame.fitBox(window);
        // Already at the design aspect (the default window): untouched.
        if ((window.width - box.width).abs() < 1.5 &&
            (window.height - box.height).abs() < 1.5) {
          if (!stable) return child;
          box = window;
        }
        final media = MediaQuery.maybeOf(context);
        return ColoredBox(
          color: AethColors.bgScreen,
          child: Center(
            child: SizedBox.fromSize(
              size: box,
              child: ClipRect(
                child: media == null
                    ? child
                    : MediaQuery(
                        data: media.copyWith(size: box),
                        child: child,
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}
