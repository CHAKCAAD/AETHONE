/// M4.6.1 — Dart side of the Fox native sign-in: only non-secret state
/// crosses the `aethone/fox` channel; a missing channel is "unavailable".
library;

import 'package:aethone/connection/fox/fox_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('aethone/fox');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(ch, null));

  test('state map: masked hint kept, token-shaped extras ignored', () {
    final s = FoxSignInState.fromMap({
      'attempt': 3,
      'state': 'done',
      'accountHint': 'u***@example.com',
      'sessionToken': 'a' * 64,
      'refresh_token': 'x',
    });
    expect(s.attempt, 3);
    expect(s.signedIn, isTrue);
    expect(s.accountHint, 'u***@example.com');
    expect(s.toString().contains('a' * 64), isFalse);
  });

  test('an unmasked email is never kept', () {
    final s = FoxSignInState.fromMap({'state': 'done', 'accountHint': 'user@example.com'});
    expect(s.accountHint, isNull);
  });

  test('missing channel = unavailable, not an exception', () async {
    final s = await FoxEngineChannel().signInState();
    expect(s.state, 'idle');
    expect(s.policy, 'unavailable');
  });

  test('channel calls carry no arguments and parse refusals', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(ch, (call) async {
      calls.add(call);
      if (call.method == 'signInBegin') return {'ok': false, 'code': 'release_build'};
      return {'attempt': 0, 'state': 'idle', 'policy': 'release_build'};
    });
    final r = await FoxEngineChannel().signInBegin();
    expect(r.ok, isFalse);
    final s = await FoxEngineChannel().signInState();
    expect(s.policy, 'release_build');
    expect(calls.map((c) => c.method), ['signInBegin', 'signInState']);
    expect(calls.every((c) => c.arguments == null), isTrue);
  });
}
