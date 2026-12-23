// docs/shadow-mode.md §16 — Shadow-side regressions of the hardening round.
import 'package:aethone/connection/shadow/shadow_auto_feed.dart';
import 'package:aethone/connection/shadow/shadow_history.dart';
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('B10: the self-test sees the bound failover decisions', () {
    final hub = ShadowHub(
      kv: MemoryShadowKv(),
      autoSchedule: false,
      persistPrefs: false,
    );
    expect(hub.selfTestInputs().failoverDecisions, isEmpty);
    hub.bind(
      session: () => ShadowSessionSnapshot.idle,
      failoverDecisions: () => [
        {'attribution': 'route', 'chosen': 'r1:lantern:alone:none'},
      ],
    );
    expect(hub.selfTestInputs().failoverDecisions, hasLength(1));
    // An explicit list still wins; a throwing reader never breaks the test.
    expect(hub.selfTestInputs(failoverDecisions: const []).failoverDecisions,
        isEmpty);
    hub.bind(
      session: () => ShadowSessionSnapshot.idle,
      failoverDecisions: () => throw StateError('x'),
    );
    expect(hub.selfTestInputs().failoverDecisions, isEmpty);
    hub.dispose();
  });

  test('B4: only identifiable networks qualify for Auto evidence', () {
    expect(ShadowAutoPolicy.identifiable('n:0123abcd'), isTrue);
    expect(ShadowAutoPolicy.identifiable('c:wifi:v4'), isTrue);
    expect(ShadowAutoPolicy.identifiable('c:unknown:v4'), isFalse);
    expect(ShadowAutoPolicy.identifiable('c:unknown:dual'), isFalse);
    expect(ShadowAutoPolicy.identifiable(''), isFalse);
  });
}
