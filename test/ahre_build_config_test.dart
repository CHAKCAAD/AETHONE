// AHRE flag resolution: production (on in release, owner 2026-12-21) and
// Build B, checked for EVERY combination of the six Build B inputs.
import 'package:aethone/connection/ahre/ahre_build_config.dart';
import 'package:aethone/connection/ahre/ahre_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, bool> r(int bits, {required bool release, bool? production}) =>
      AhreBuildConfig.resolve(
        releaseMode: release,
        production: production,
        testBuild: bits & 1 != 0,
        orchestrator: bits & 2 != 0,
        supervisor: bits & 4 != 0,
        tunReuse: bits & 8 != 0,
        nativeRetarget: bits & 16 != 0,
        preflight: bits & 32 != 0,
      );

  test('release mode (production default): every AHRE flag ON, never a '
      'Build B, whatever the defines', () {
    for (var b = 0; b < 64; b++) {
      final m = r(b, release: true);
      expect(m['testBuild'], isFalse, reason: '$b');
      for (final k in const [
        'orchestrator',
        'supervisor',
        'tunReuse',
        'nativeRetarget',
        'preflight',
      ]) {
        expect(m[k], isTrue, reason: '$b $k');
      }
    }
  });

  test('release kill switch AHRE_PRODUCTION=false: every flag OFF', () {
    for (var b = 0; b < 64; b++) {
      expect(
        r(b, release: true, production: false).values.every((v) => !v),
        isTrue,
        reason: '$b',
      );
    }
  });

  test('debug app build with AHRE_PRODUCTION=true matches release', () {
    final m = r(0, release: false, production: true);
    expect(m['testBuild'], isFalse);
    expect(
      m['orchestrator']! &&
          m['supervisor']! &&
          m['tunReuse']! &&
          m['nativeRetarget']! &&
          m['preflight']!,
      isTrue,
    );
  });

  test(
    'no AHRE_TEST_BUILD, not production: every flag OFF in debug/profile',
    () {
      for (var b = 0; b < 64; b += 2) {
        expect(
          r(b, release: false).values.every((v) => !v),
          isTrue,
          reason: '$b',
        );
      }
    },
  );

  test('dependencies: supervisor needs orchestrator; tunReuse and '
      'nativeRetarget need supervisor; preflight needs orchestrator', () {
    for (var b = 0; b < 64; b++) {
      final m = r(b, release: false);
      expect(m['production'], isFalse);
      if (m['supervisor']!) expect(m['orchestrator'], isTrue);
      if (m['tunReuse']!) expect(m['supervisor'], isTrue);
      if (m['nativeRetarget']!) expect(m['supervisor'], isTrue);
      if (m['preflight']!) expect(m['orchestrator'], isTrue);
      if (!m['testBuild']!) expect(m.values.every((v) => !v), isTrue);
    }
  });

  test('an authorised test build gets exactly what it asked for', () {
    final all = r(63, release: false);
    expect(all['production'], isFalse);
    expect(
      all.entries.where((e) => e.key != 'production').every((e) => e.value),
      isTrue,
    );
    final orchOnly = r(1 | 2, release: false);
    expect(orchOnly['orchestrator'], isTrue);
    expect(orchOnly['supervisor'], isFalse);
    // tunReuse without supervisor is dropped (dead weight otherwise)
    expect(r(1 | 2 | 8, release: false)['tunReuse'], isFalse);
  });

  test('this test binary (no defines): Build B is off and AhreFlags '
      'defaults are all false', () {
    expect(AhreBuildConfig.production, isFalse);
    expect(AhreBuildConfig.testBuild, isFalse);
    expect(AhreBuildConfig.label, isEmpty);
    expect(AhreFlags.snapshot().values.every((v) => !v), isTrue);
  });
}
