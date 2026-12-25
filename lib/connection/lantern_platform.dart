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

import '../core/app_assets.dart' show ProtocolId;

abstract final class LanternPlatform {
  /// Test seam: forces [supported].
  @visibleForTesting
  static bool? debugSupported;

  /// The pure rule (tested): Android and Windows carry the sidecar.
  static bool supportedOn({required bool android, required bool windows}) =>
      android || windows;

  /// Test seam: forces [hybridSupported].
  @visibleForTesting
  static bool? debugHybridSupported;

  /// v1.2 — the pure rule (tested) for the Lantern ⇄ WARP hybrids. The
  /// chain's sidecar half (`--upstream-socks`) serves its radiance/bypass
  /// relay to its own process only: Android/Linux walk /proc/self/fd;
  /// S3.10 (item 16) — Windows reads the owner pid of the client end from
  /// the kernel TCP table (ownprocess_windows.go, fail closed), and the
  /// runner passes the loopback upstream to lantern.exe (lantern_text
  /// NormalizeUpstream: `127.0.0.1:<port>` only). So Android AND Windows run
  /// the hybrids; elsewhere they are refused honestly (platformLimit).
  static bool hybridSupportedOn({required bool android, required bool windows}) =>
      android || windows;

  /// True when this build can run the Lantern hybrids.
  static bool get hybridSupported =>
      debugHybridSupported ??
      (!kIsWeb &&
          hybridSupportedOn(
            android: Platform.isAndroid,
            windows: Platform.isWindows,
          ));

  /// True when this build can run the Lantern sidecar.
  static bool get supported =>
      debugSupported ??
      (!kIsWeb &&
          supportedOn(
            android: Platform.isAndroid,
            windows: Platform.isWindows,
          ));

  /// Audit D8 — the ONE capability check for a protocol tile: whether this
  /// build can run [id] at all. Every non-Lantern tile runs everywhere;
  /// Lantern alone needs [supported], the Lantern ⇄ WARP hybrids
  /// [hybridSupported]. The protocol sheet greys an unrunnable tile out and
  /// explains why, the button-picker cycle skips it, and a stored pick of
  /// one is kept as-is (the walk refuses it honestly with platformLimit).
  static bool runs(ProtocolId id) => switch (id) {
    ProtocolId.lantern => supported,
    ProtocolId.lanternChain || ProtocolId.lanternReverse => hybridSupported,
    _ => true,
  };
}
