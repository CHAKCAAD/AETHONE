// Round 34 — battery. Owner report (2026-12-14): Psiphon over WARP took
// 8m51s of CPU in ~15 min, mostly in the background; MASQUE under a video
// load took ~25 s/min. The fixes live in recorded native patches; this test
// keeps them present and wired into every build that compiles the core.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final patch = File('scripts/aether-battery.patch').readAsStringSync();

  group('aether-battery.patch', () {
    test('Psiphon diagnostic notices only when the core logs at debug/trace',
        () {
      expect(patch, contains('fn psiphon_diagnostics() -> bool'));
      expect(patch, contains('serde_json::Value::from(diagnostic)'));
      expect(patch, contains('AETHER_PSIPHON_DIAGNOSTICS'));
    });

    test('WARP health probe: skipped while the peer talks, backed off idle',
        () {
      expect(patch, contains('const WG_IDLE_AFTER: Duration'));
      expect(patch, contains('const WG_IDLE_PROBE_MAX: Duration'));
      expect(patch, contains('fn idle_pause(quiet_rounds: u32) -> Duration'));
      expect(patch, contains('woke_h.notified()'));
      expect(patch, contains('tunnel considered dead'));
    });

    test('Tor (arti) sleeps softly after an idle spell and wakes on use', () {
      expect(patch, contains('const TOR_IDLE: Duration'));
      expect(patch, contains('arti_client::DormantMode::Soft'));
      expect(patch, contains('arti_client::DormantMode::Normal'));
      expect(patch, contains('idle.touch();'));
    });
  });

  test('every core build applies the battery patch', () {
    for (final path in const [
      'scripts/build_native.sh',
      'scripts/build_native_desktop.sh',
      '.github/workflows/native-ci.yml',
    ]) {
      final s = File(path).readAsStringSync();
      expect(s, contains('aether-battery.patch'), reason: path);
      expect(s.indexOf('aether-battery.patch'),
          greaterThan(s.indexOf('aether-routing-index.patch')),
          reason: '$path: applied after the routing index');
    }
    for (final path in const [
      'scripts/build_native.sh',
      'scripts/build_native_desktop.sh',
    ]) {
      expect(File(path).readAsStringSync(),
          contains('aether/src/wireguard.rs aether/src/tor.rs'),
          reason: '$path resets the patched files first');
    }
  });

  test('Lantern retention poller relaxes when nothing is open', () {
    final go = File('native/lanternbridge/bridge.go').readAsStringSync();
    expect(go, contains('retentionIdlePoll'));
    expect(go, contains('func foldTraffic() (int64, int64, int)'));
    expect(go, isNot(contains('time.NewTicker(150 * time.Millisecond)')));
  });
}
