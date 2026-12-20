// fix/quick-connect-cold-start — the cross-language contract pin.
//
// The QS tile / home widget quick-connect hand-off has ONE wire contract,
// owned natively by QuickConnectHandoff.kt and read in Dart by
// QuickConnectContract (lib/connection/quick_connect.dart). The cold-start
// bug was exactly a drift between the two sides (a bare-bool reader vs the
// map answer), so this test reads the Kotlin constants straight from the
// source and fails the moment either side renames a method or the key,
// or the native answer stops being the contract map.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/quick_connect.dart';

const _kotlinHandoff =
    'android/app/src/main/kotlin/com/chakcaad/aethone/QuickConnectHandoff.kt';
const _kotlinActivity =
    'android/app/src/main/kotlin/com/chakcaad/aethone/MainActivity.kt';

String _constOf(String source, String name) {
  final m = RegExp('const val $name = "([^"]*)"').firstMatch(source);
  expect(m, isNotNull, reason: '$name is missing from $_kotlinHandoff');
  return m!.group(1)!;
}

void main() {
  final handoff = File(_kotlinHandoff).readAsStringSync();
  final activity = File(_kotlinActivity).readAsStringSync();

  test('the take method is the same string on both sides', () {
    expect(_constOf(handoff, 'METHOD_TAKE'), QuickConnectContract.takeMethod);
  });

  test('the poke method is the same string on both sides', () {
    expect(_constOf(handoff, 'METHOD_POKE'), QuickConnectContract.pokeMethod);
  });

  test('the answer key is the same string on both sides', () {
    expect(_constOf(handoff, 'KEY_CONNECT'), QuickConnectContract.connectKey);
  });

  test('the native answer is the contract map, never a bare Boolean', () {
    expect(
      handoff,
      contains(
        'fun answer(ask: Boolean): Map<String, Boolean> = mapOf(KEY_CONNECT to ask)',
      ),
    );
    expect(
      handoff,
      contains(
        'fun take(): Map<String, Boolean> = answer(pending.getAndSet(false))',
      ),
    );
    // MainActivity answers the pull with the handoff — no ad-hoc shape.
    expect(activity, contains('QuickConnectHandoff.METHOD_TAKE -> {'));
    expect(activity, contains('result.success(QuickConnectHandoff.take())'));
    expect(activity, isNot(contains('"takeQuickConnect" ->')));
    // The contract map parses as a request on the Dart side.
    expect(
      QuickConnectContract.parseAnswer(<Object?, Object?>{
        _constOf(handoff, 'KEY_CONNECT'): true,
      }),
      isTrue,
    );
  });

  test('the live poke is sent with the contract name', () {
    expect(
      activity,
      contains(
        'EngineBridge.channel?.invokeMethod(QuickConnectHandoff.METHOD_POKE, null)',
      ),
    );
  });

  test(
    'Dart has exactly one reader of the answer (no bare-bool pull left)',
    () {
      final offenders = <String>[];
      for (final f in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final src = f.readAsStringSync();
        if (src.contains("'takeQuickConnect'") &&
            !f.path.endsWith('quick_connect.dart')) {
          offenders.add(f.path);
        }
        if (src.contains('invokeRawBool')) offenders.add(f.path);
      }
      expect(offenders, isEmpty);
    },
  );
}
