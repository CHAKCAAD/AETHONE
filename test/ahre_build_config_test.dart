// AHRE Device Acceptance — Build B flag resolution. The release guard and
// the dependency rule are checked for EVERY combination of the six inputs.
import 'package:aethone/connection/ahre/ahre_build_config.dart';
import 'package:aethone/connection/ahre/ahre_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, bool> r(int bits, {required bool release}) =>
      AhreBuildConfig.resolve(
        releaseMode: release,
        testBuild: bits & 1 != 0,
        orchestrator: bits & 2 != 0,
        supervisor: bits & 4 != 0,
        tunReuse: bits & 8 != 0,
        nativeRetarget: bits & 16 != 0,
        preflight: bits & 32 != 0,
      );

  test('release mode: every flag OFF even with every define set', () {
    for (var b = 0; b < 64; b++) {
      expect(r(b, release: true).values.every((v) => !v), isTrue, reason: '$b');
    }
  });

  test('no AHRE_TEST_BUILD: every flag OFF in debug/profile too', () {
    for (var b = 0; b < 64; b += 2) {
      expect(r(b, release: false).values.every((v) => !v), isTrue, reason: '$b');
    }
  });

  test('dependencies: supervisor needs orchestrator; tunReuse and '
      'nativeRetarget need supervisor; preflight needs orchestrator', () {
    for (var b = 0; b < 64; b++) {
      final m = r(b, release: false);
      if (m['supervisor']!) expect(m['orchestrator'], isTrue);
      if (m['tunReuse']!) expect(m['supervisor'], isTrue);
      if (m['nativeRetarget']!) expect(m['supervisor'], isTrue);
      if (m['preflight']!) expect(m['orchestrator'], isTrue);
      if (!m['testBuild']!) expect(m.values.every((v) => !v), isTrue);
    }
  });

  test('an authorised test build gets exactly what it asked for', () {
    final all = r(63, release: false);
    expect(all.values.every((v) => v), isTrue);
    final orchOnly = r(1 | 2, release: false);
    expect(orchOnly['orchestrator'], isTrue);
    expect(orchOnly['supervisor'], isFalse);
    // tunReuse without supervisor is dropped (dead weight otherwise)
    expect(r(1 | 2 | 8, release: false)['tunReuse'], isFalse);
  });

  test('this test binary (no defines): Build B is off and AhreFlags '
      'defaults are all false', () {
    expect(AhreBuildConfig.testBuild, isFalse);
    expect(AhreBuildConfig.label, isEmpty);
    expect(AhreFlags.snapshot().values.every((v) => !v), isTrue);
  });
}
