// Shadow Mode — the adapter's read-only session view.
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a fresh adapter reports no connected session (Shadow stays idle)',
      () {
    final a = PlatformEngineAdapter(portOffset: 4100);
    final s = a.shadowSnapshot();
    expect(s.connected, isFalse);
    expect(s.modeId, isNull);
    expect(s.portOffset, 4100);
    // v2: no leg while idle; the network sensor has not reported yet, so the
    // OS control is UNKNOWN (never assumed validated).
    expect(s.legId, isNull);
    expect(s.netKnown, isFalse);
    expect(s.netValidated, isFalse);
    expect(s.netEpoch, 0);
  });

  test('idle adapter: no Auto walk receives Shadow evidence while Shadow is '
      'off (default)', () {
    // ShadowHub.instance is OFF by default → autoEvidence is null for any
    // network, so IAPE/AHRE behave exactly as without Shadow.
    expect(ShadowHub.instance.enabled, isFalse);
    expect(ShadowHub.instance.autoEvidence('n:any', flag: true), isNull);
  });
}
