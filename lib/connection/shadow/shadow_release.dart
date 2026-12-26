/// Shadow Mode release gate (2026-12, owner: «حالت سایه تا بهبود عملکرد
/// در نسخه بعدی کامل از رابط کاربری حذف شود»).
///
/// Shadow Mode is HIDDEN and FORCED OFF in normal builds until its
/// performance is improved. The code stays in the tree so it can return by
/// flipping one build flag:
///
///     flutter build apk --dart-define=AETHONE_SHADOW_UI=true
///
/// With the flag off (the default):
///  * no Shadow entry point is shown anywhere in the app (the row on the
///    connection settings page is not built; the Shadow page, its self-test
///    button, probe opt-in toggle and «why Auto last switched» line are only
///    reachable from that row);
///  * the production [ShadowHub.instance] never loads its history, never
///    reads the stored «Shadow on» setting, never schedules a round, never
///    files a passive sample and never offers evidence to Auto — even when a
///    user had turned Shadow on in an earlier build (the stored value is left
///    untouched, just ignored);
///  * the production [ProbeEngine.instance] refuses to launch the separate
///    probe host (libaethoneprobe.so / aethone_probe_host.exe), which may
///    still be packaged.
///
/// AHRE/IAPE/Auto then run exactly their «no Shadow evidence» path, which is
/// the same path every user with Shadow off has always had.
library;

abstract final class ShadowRelease {
  /// Build-time switch. Default OFF: Shadow is unreachable and never runs.
  static const bool enabled =
      bool.fromEnvironment('AETHONE_SHADOW_UI', defaultValue: false);
}
