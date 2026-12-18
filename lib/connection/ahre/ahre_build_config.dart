/// AHRE — the ONE audited source of the feature flags' build-time values
/// (Device Acceptance «Build B», owner decision 2026-12-18).
///
/// Every flag is a compile-time `--dart-define` and is honoured only when
/// ALL of these hold:
///  1. the build is NOT release mode ([kReleaseMode] is a compile-time
///     constant: in a release build every expression below folds to
///     `false` and the flag code is tree-shaken — passing every define to
///     `flutter build apk --release` changes nothing);
///  2. `AHRE_TEST_BUILD=true` (the explicit test-build authorisation);
///  3. the flag's own define is `true`;
///  4. the flags it depends on are effective (the dependency is real in the
///     code, so a flag whose prerequisite is off would be dead weight):
///       supervisor     → orchestrator   (it supervises AHRE sessions only,
///                                         which only the orchestrator makes)
///       tunReuse       → supervisor     (the keep is asked only by the
///                                         supervisor's recovery dials)
///       nativeRetarget → supervisor     (same seam)
///       preflight      → orchestrator   (it runs inside the walk).
/// There is no runtime toggle and nothing is persisted: a Build B APK is
/// rebuilt to change its flags. The Android package of such a build is
/// separated by Gradle (`-P ahreTest=true`, debug build type only).
library;

import 'package:flutter/foundation.dart' show kReleaseMode;

abstract final class AhreBuildConfig {
  static const bool _testBuild = bool.fromEnvironment('AHRE_TEST_BUILD');
  static const bool _orchestrator = bool.fromEnvironment('AHRE_ORCHESTRATOR');
  static const bool _supervisor = bool.fromEnvironment('AHRE_SUPERVISOR');
  static const bool _tunReuse = bool.fromEnvironment('AHRE_TUN_REUSE');
  static const bool _nativeRetarget = bool.fromEnvironment(
    'AHRE_NATIVE_RETARGET',
  );
  static const bool _preflight = bool.fromEnvironment('AHRE_PREFLIGHT');

  /// A Build B binary (non-release + explicit authorisation).
  static const bool testBuild = !kReleaseMode && _testBuild;

  static const bool orchestrator = testBuild && _orchestrator;
  static const bool supervisor = orchestrator && _supervisor;
  static const bool tunReuse = supervisor && _tunReuse;
  static const bool nativeRetarget = supervisor && _nativeRetarget;
  static const bool preflight = orchestrator && _preflight;

  /// The resolution rule as a pure function (tests check it for every
  /// combination, release mode included).
  static Map<String, bool> resolve({
    required bool releaseMode,
    required bool testBuild,
    required bool orchestrator,
    required bool supervisor,
    required bool tunReuse,
    required bool nativeRetarget,
    required bool preflight,
  }) {
    final t = !releaseMode && testBuild;
    final o = t && orchestrator;
    final s = o && supervisor;
    return {
      'testBuild': t,
      'orchestrator': o,
      'supervisor': s,
      'tunReuse': s && tunReuse,
      'nativeRetarget': s && nativeRetarget,
      'preflight': o && preflight,
    };
  }

  /// What a Build B shows on screen and in diagnostics.
  static String get label => testBuild
      ? 'AHRE TEST · NOT-A-RELEASE · '
            '${[if (orchestrator) 'orch', if (supervisor) 'sup', if (tunReuse) 'tun', if (nativeRetarget) 'retarget', if (preflight) 'preflight'].join('+')}'
      : '';
}
