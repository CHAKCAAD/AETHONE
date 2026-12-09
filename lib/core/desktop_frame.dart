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
library;

import 'dart:io';

import 'package:flutter/widgets.dart';

import 'design_tokens.dart';

class DesktopFrame extends StatelessWidget {
  const DesktopFrame({super.key, required this.child, this.enabled});

  final Widget child;

  /// null = the real desktop runner only (its env flag; the test hosts and
  /// Android never set it).
  final bool? enabled;

  static bool get onDesktopRunner =>
      debugForceDesktopRunner ??
      ((Platform.isWindows || Platform.isLinux) &&
          Platform.environment['AETHONE_DESKTOP_ENGINE'] == '1');

  /// Test seam (round 32): force the desktop-runner answer so the REAL
  /// shell can be driven exactly as the Windows build lays it out.
  @visibleForTesting
  static bool? debugForceDesktopRunner;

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
    if (!(enabled ?? onDesktopRunner)) return child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final window = constraints.biggest;
        if (!window.isFinite) return child;
        final box = fitBox(window);
        // Already at the design aspect (the default window): untouched.
        if ((window.width - box.width).abs() < 1.5 &&
            (window.height - box.height).abs() < 1.5) {
          return child;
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
