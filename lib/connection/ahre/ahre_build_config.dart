/// AHRE — the ONE audited source of the feature flags' build-time values.
///
/// Two ways a flag is on:
///
/// A. PRODUCTION (owner decision 2026-12-21, after device testing of the
///    Build B «B-ALL» set): every AHRE capability — orchestrator,
///    supervisor, tunReuse, nativeRetarget, preflight — is ON in every
///    release build. `AHRE_PRODUCTION` defaults to [kReleaseMode]; a
///    release built with `--dart-define=AHRE_PRODUCTION=false` is the kill
///    switch (all flags off), and a debug/profile app build passes
///    `--dart-define=AHRE_PRODUCTION=true` to match release. The plain
///    `flutter test` binary has no define, so unit tests keep the old
///    all-off defaults and turn flags on per test.
///
/// B. BUILD B (Device Acceptance test build, owner decision 2026-12-18):
///    honoured only when ALL of these hold:
///  1. the build is NOT release mode;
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
///    Its label, logcat journal mirror and separate Android package
///    (`-P ahreTest=true`, debug build type only) stay test-only: a
///    release never carries them.
/// There is no runtime toggle and nothing is persisted.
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

  /// Production default: on in release, overridable by `AHRE_PRODUCTION`.
  static const bool production = bool.fromEnvironment(
    'AHRE_PRODUCTION',
    defaultValue: kReleaseMode,
  );

  /// A Build B binary (non-release + explicit authorisation).
  static const bool testBuild = !kReleaseMode && _testBuild;

  static const bool orchestrator = production || (testBuild && _orchestrator);
  static const bool supervisor = production || (orchestrator && _supervisor);
  static const bool tunReuse = production || (supervisor && _tunReuse);
  static const bool nativeRetarget =
      production || (supervisor && _nativeRetarget);
  static const bool preflight = production || (orchestrator && _preflight);

  /// The resolution rule as a pure function (tests check it for every
  /// combination, release mode included).
  static Map<String, bool> resolve({
    required bool releaseMode,
    bool? production,
    required bool testBuild,
    required bool orchestrator,
    required bool supervisor,
    required bool tunReuse,
    required bool nativeRetarget,
    required bool preflight,
  }) {
    final p = production ?? releaseMode;
    final t = !releaseMode && testBuild;
    final o = p || (t && orchestrator);
    final s = p || (o && supervisor);
    return {
      'production': p,
      'testBuild': t,
      'orchestrator': o,
      'supervisor': s,
      'tunReuse': p || (s && tunReuse),
      'nativeRetarget': p || (s && nativeRetarget),
      'preflight': p || (o && preflight),
    };
  }

  /// What a Build B shows on screen and in diagnostics.
  static String get label => testBuild
      ? 'AHRE TEST · NOT-A-RELEASE · '
            '${[if (orchestrator) 'orch', if (supervisor) 'sup', if (tunReuse) 'tun', if (nativeRetarget) 'retarget', if (preflight) 'preflight'].join('+')}'
      : '';
}
