// Shadow Mode — the adapter's read-only session view.
import 'package:aethone/connection/platform_engine_adapter.dart';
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
  });
}
