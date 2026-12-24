// SDM S3.6 — the Windows quota channel contract, end to end on the Dart
// side: SdmWinClient against a mocked `aethone/engine` channel (answers,
// errors, partial / malformed answers, stale answers), and the cross-layer
// check that every method / argument the client sends is one the Win32
// runner (windows/runner/engine_channel_windows.cpp) really reads, and every
// state field the client reads is one the engine really writes
// (desktop_shared/sdm_controller.cpp, desktop_shared/desktop_engine.cpp).
import 'dart:convert';
import 'dart:io';

import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _ch = MethodChannel('aethone/engine');

Map<String, dynamic> _state({
  bool enforce = false,
  String path = 'off',
  bool tunHook = false,
  bool blockRule = false,
  int generation = 1,
}) =>
    {
      'ready': true,
      'generation': generation,
      'builtAt': 1,
      'path': path,
      'net': {'known': true, 'kind': 'WIFI', 'metered': 'no'},
      'dataState': 'ok',
      'gapNow': false,
      'health': {'etw': true, 'ledger': false, 'storeDegraded': false, 'coveredUntil': 1},
      'switches': {
        'enforce': enforce,
        'atLeastMayBlock': true,
        'holdVerified': true,
        'ipv6Owner': false,
        'endOpenFlows': false,
      },
      'coverage': {'tunHook': tunHook, 'ipv6': false, 'openFlows': false},
      'configLost': '',
      'unloadedRules': 0,
      'rules': [
        if (blockRule)
          {'id': 'r1', 'app': 'c:\\a\\curl.exe', 'limit': 100, 'action': 'BLOCK', 'enabled': true},
      ],
      'apps': const [],
      'grants': const [],
      'exempt': const [],
      'engine': {'tunHook': tunHook, 'ownerUnknown': 3, 'flushSeconds': 15},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Object? Function(MethodCall c)? answer;

  setUp(() {
    calls.clear();
    answer = null;
    messenger.setMockMethodCallHandler(_ch, (c) async {
      calls.add(c);
      final a = answer;
      if (a == null) throw MissingPluginException();
      final v = a(c);
      if (v is PlatformException) throw v;
      return v;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_ch, null));

  final client = SdmWinClient(channel: _ch, supportedOverride: true);

  group('answers', () {
    test('state parses and keeps the generation', () async {
      answer = (_) => jsonEncode(_state(generation: 7));
      final st = await client.state();
      expect(st.ready, isTrue);
      expect(st.generation, 7);
      expect(st.ownerUnknown, 3);
      expect(st.flushSeconds, 15);
    });

    test('a not-running state is a valid READ answer', () async {
      answer = (_) => '{"ready":false}';
      final st = await client.state();
      expect(st.ready, isFalse);
      expect(st.rules, isEmpty);
    });

    test('a change answers the new engine state', () async {
      answer = (_) => jsonEncode(_state(blockRule: true));
      final st = await client.upsertRule(id: 'r1', app: 'c:\\a\\curl.exe', limitBytes: 100, action: 'BLOCK');
      expect(st.rules.single['id'], 'r1');
    });

    test('an engine error is thrown with its reason, never a success', () async {
      answer = (_) => '{"error":"protected-app"}';
      await expectLater(
        client.upsertRule(id: 'x', app: 'c:\\windows\\system32\\svchost.exe', limitBytes: 1, action: 'BLOCK'),
        throwsA(isA<SdmChannelError>().having((e) => e.code, 'code', 'protected-app')),
      );
    });

    test('a change answered with {"ready":false} is a failure (not-running)', () async {
      answer = (_) => '{"ready":false}';
      await expectLater(client.deleteRule('r1'),
          throwsA(isA<SdmChannelError>().having((e) => e.code, 'code', 'not-running')));
    });

    test('empty / malformed / wrong-shape answers are bad-answer', () async {
      for (final bad in <Object?>['', null, '{not json', '[1,2]', 42]) {
        answer = (_) => bad;
        await expectLater(client.state(), throwsA(isA<SdmChannelError>().having((e) => e.code, 'code', 'bad-answer')),
            reason: 'answer $bad');
      }
    });

    test('a platform failure is a channel error; no handler is no-handler', () async {
      answer = (_) => PlatformException(code: 'boom');
      await expectLater(client.grant('r1', 'release-15m'),
          throwsA(isA<SdmChannelError>().having((e) => e.code, 'code', 'channel')));
      answer = null;
      await expectLater(client.state(), throwsA(isA<SdmChannelError>().having((e) => e.code, 'code', 'no-handler')));
    });

    test('history tolerates odd entries and rejects a non-list', () async {
      answer = (_) => '[{"at":1,"kind":"grant"},7,"x"]';
      expect((await client.history()).single['kind'], 'grant');
      answer = (_) => '{"error":"x"}';
      await expectLater(client.history(), throwsA(isA<SdmChannelError>()));
    });

    test('state fields of the wrong type never crash the view model', () async {
      answer = (_) => '{"ready":true,"switches":[],"rules":{},"apps":[1],"exempt":[1,"a"],"engine":"x"}';
      final st = await client.state();
      expect(st.switches, isEmpty);
      expect(st.rules, isEmpty);
      expect(st.apps, isEmpty);
      expect(st.exempt, ['a']);
      expect(st.enforcement, SdmEnforcement.off);
    });
  });

  group('requests', () {
    test('setSwitches sends ONLY the switch that moved', () async {
      answer = (_) => jsonEncode(_state(enforce: true));
      await client.setSwitches(enforce: true);
      expect(calls.single.method, 'sdmSetSwitches');
      expect((calls.single.arguments as Map).keys, ['enforce']);
    });

    test('pause / grant carry 64-bit values unchanged', () async {
      answer = (_) => jsonEncode(_state());
      await client.pause('r1', 1798000000000);
      await client.grant('r1', 'extra', bytes: 5 * 1024 * 1024 * 1024);
      expect((calls[0].arguments as Map)['value'], 1798000000000);
      expect((calls[1].arguments as Map)['bytes'], 5368709120);
    });
  });

  group('enforcement is what the engine runs, not the switch', () {
    SdmEnforcement e(Map<String, dynamic> m) => SdmQuotaState(m).enforcement;
    test('switch off', () => expect(e(_state(blockRule: true, path: 'tun', tunHook: true)), SdmEnforcement.off));
    test('on, no BLOCK rule', () => expect(e(_state(enforce: true, path: 'tun', tunHook: true)), SdmEnforcement.idle));
    test('on, VPN off', () => expect(e(_state(enforce: true, blockRule: true)), SdmEnforcement.vpnOff));
    test('on, TUN without the hook', () {
      expect(e(_state(enforce: true, blockRule: true, path: 'tun')), SdmEnforcement.reconnect);
    });
    test('on, TUN with the hook', () {
      expect(e(_state(enforce: true, blockRule: true, path: 'tun', tunHook: true)), SdmEnforcement.activeTun);
    });
    test('on, System Proxy', () {
      expect(e(_state(enforce: true, blockRule: true, path: 'proxy')), SdmEnforcement.activeProxy);
    });
    test('a disabled BLOCK rule enforces nothing', () {
      final m = _state(enforce: true, blockRule: true, path: 'tun', tunHook: true);
      ((m['rules'] as List).single as Map)['enabled'] = false;
      expect(e(m), SdmEnforcement.idle);
    });
  });

  group('cross-layer contract (Dart client <-> Win32 runner <-> engine)', () {
    final runner = File('windows/runner/engine_channel_windows.cpp').readAsStringSync();
    final engine = File('desktop_shared/desktop_engine.cpp').readAsStringSync() +
        File('desktop_shared/sdm_controller.cpp').readAsStringSync();

    test('every method and argument the client sends is read by the runner', () async {
      answer = (_) => jsonEncode(_state());
      await client.state();
      await client.overview('day');
      answer = (_) => '[]';
      await client.history();
      answer = (_) => jsonEncode(_state());
      await client.upsertRule(id: 'r', app: 'a', limitBytes: 1);
      await client.deleteRule('r');
      await client.setEnabled('r', true);
      await client.pause('r', 1);
      await client.cancelGrant(1);
      await client.grant('r', 'extra', bytes: 1);
      await client.setExempt(['a']);
      await client.setSwitches(
          enforce: false, atLeastMayBlock: true, holdVerified: true, ipv6Owner: false, endOpenFlows: false);
      for (final c in calls) {
        expect(runner.contains('"${c.method}"'), isTrue, reason: 'runner has no handler for ${c.method}');
        for (final k in ((c.arguments as Map?) ?? const {}).keys) {
          final read = RegExp('(Arg[A-Za-z0-9]*\\(args, "$k"|tri\\("$k"\\)|ArgValue\\(args, "$k"\\))');
          expect(read.hasMatch(runner), isTrue, reason: '${c.method}: the runner never reads "$k"');
        }
      }
    });

    test('every state field the client reads is written by the engine', () {
      for (final k in const [
        'ready', 'generation', 'path', 'dataState', 'configLost', 'switches', 'coverage', 'health', 'net',
        'engine', 'rules', 'apps', 'grants', 'exempt', 'enforce', 'atLeastMayBlock', 'holdVerified', 'ipv6Owner',
        'endOpenFlows', 'tunHook', 'ownerUnknown', 'flushSeconds', 'action', 'enabled', 'wouldBlock', 'block',
        'reasons', 'verifiedAt', 'verifiedQuality', 'quality', 'effLimit', 'depletionAt', 'openFlows', 'ipv6',
      ]) {
        expect(engine.contains('\\"$k\\":'), isTrue, reason: 'the engine never writes "$k"');
      }
    });

    test('the runner answers every change with the engine\'s own JSON result', () {
      for (final f in const ['SdmUpsertRuleJson', 'SdmRuleOpJson', 'SdmGrantJson', 'SdmSetExemptJson', 'SdmSetSwitchesJson']) {
        expect(runner.contains('aethone::$f('), isTrue, reason: f);
      }
      // the old "answer success, then read the state" path is gone
      expect(runner.contains('err.empty() ? aethone::SdmQuotaStateJson()'), isFalse);
    });
  });
}
