/// Round 32 — where the Lantern sidecar ships.
///
/// Android: `liblantern.so` in jniLibs (LanternSidecar.kt). Windows (r32):
/// `lantern.exe` beside aethone.exe, built by windows-installer.yml from the
/// same pinned Radiance + socks-auth patch and driven by the runner's
/// `lantern*` channel methods (desktop_shared/lantern_windows.cpp). Linux
/// has no Lantern build yet — the walk fails there with `platformLimit`.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

abstract final class LanternPlatform {
  /// Test seam: forces [supported].
  @visibleForTesting
  static bool? debugSupported;

  /// The pure rule (tested): Android and Windows carry the sidecar.
  static bool supportedOn({required bool android, required bool windows}) =>
      android || windows;

  /// True when this build can run the Lantern sidecar.
  static bool get supported =>
      debugSupported ??
      (!kIsWeb &&
          supportedOn(
            android: Platform.isAndroid,
            windows: Platform.isWindows,
          ));
}
