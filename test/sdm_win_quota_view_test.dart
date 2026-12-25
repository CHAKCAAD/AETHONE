// SDM S3.6 — the Windows «Limits» view shows what the ENGINE reports:
// a switch that is on is not an active enforcement, a failed change is never
// shown as done, a channel failure is readable, D5 / D6 cannot be turned on.
import 'dart:convert';

import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:aethone/features/datamanager/win_quota_view.dart';
import 'package:aethone/features/settings/settings_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _ch = MethodChannel('aethone/engine');

Map<String, dynamic> _state(
        {bool enforce = false, String path = 'off', bool tunHook = false, int generation = 1, bool scoped = true}) =>
    {
      'ready': true,
      'generation': generation,
      'path': path,
      'dataState': 'ok',
      'switches': {
        'enforce': enforce,
        'atLeastMayBlock': true,
        'holdVerified': true,
        'ipv6Owner': false,
        'endOpenFlows': false,
      },
      'coverage': {'tunHook': tunHook, 'ipv6': false, 'openFlows': false},
      'configLost': '',
      'rules': [
        {
          'id': 'r1',
          'app': 'c:\\apps\\curl.exe',
          'limit': 104857600,
          'period': 'DAILY',
          'net': 'ANY',
          'cost': 'ANY',
          'action': 'BLOCK',
          'enabled': true,
          'status': {'state': 'OK', 'used': 1048576, 'quality': 'exact', 'effLimit': 104857600},
        },
      ],
      'apps': const [],
      'grants': const [],
      'exempt': const [],
      // S3.8: the curl BLOCK limit is allowed to block unless a test says not
      'scope': [if (scoped) 'c:\\apps\\curl.exe'],
      'approved': {'ipv6Owner': false, 'endOpenFlows': false},
      'engine': {'tunHook': tunHook, 'ownerUnknown': 0, 'flushSeconds': 15},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Map<String, dynamic> current;
  late String Function(MethodCall) onChange;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    current = _state();
    onChange = (_) => jsonEncode(current);
    messenger.setMockMethodCallHandler(_ch, (c) async {
      calls.add(c);
      switch (c.method) {
        case 'sdmQuotaState':
          return jsonEncode(current);
        case 'sdmOverview':
          return '{"overview":{}}';
        case 'sdmQuotaHistory':
          return '[]';
        case 'trafficLabels':
          return <String, String>{};
        default:
          return onChange(c);
      }
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_ch, null));

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: WinQuotaView(client: SdmWinClient(channel: _ch, supportedOverride: true)),
        ),
      ),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('switch on + VPN off is NOT shown as enforcing', (t) async {
    current = _state(enforce: true, path: 'off');
    await pump(t);
    expect(find.textContaining('not active: VPN off'), findsOneWidget);
    expect(find.textContaining('Enforcing'), findsNothing);
    await unmount(t);
  });

  testWidgets('switch on + TUN without the hook says reconnect', (t) async {
    current = _state(enforce: true, path: 'tun', tunHook: false);
    await pump(t);
    expect(find.textContaining('reconnect the VPN'), findsOneWidget);
    expect(find.textContaining('Enforcing'), findsNothing);
    await unmount(t);
  });

  testWidgets('switch on + TUN with the hook is enforcing', (t) async {
    current = _state(enforce: true, path: 'tun', tunHook: true);
    await pump(t);
    expect(find.textContaining('Enforcing (TUN)'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('a refused change keeps the engine state and says why', (t) async {
    await pump(t);
    onChange = (_) => '{"error":"not-running"}';
    final enforce = find.byKey(const ValueKey('sw-swEnforce'));  // S3.10: AethSwitch rows
    expect(t.widget<AethSwitch>(enforce).value, isFalse);
    await t.ensureVisible(enforce);
    await t.pump();
    await t.tap(enforce);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 750));  // the snack bar slides in
    expect(find.textContaining('not running — nothing was changed'), findsOneWidget);
    expect(t.widget<AethSwitch>(enforce).value, isFalse);  // never flipped by the UI itself
    // only the switch that moved was sent
    final sent = calls.where((c) => c.method == 'sdmSetSwitches').single;
    expect((sent.arguments as Map).keys, ['enforce']);
    await unmount(t);
  });

  testWidgets('D5 / D6 cannot be switched on before field validation', (t) async {
    await pump(t);
    expect(find.text('Decide IPv6 connections per app (experimental)'), findsOneWidget);
    expect(find.text('End open connections of a blocked app (experimental)'), findsOneWidget);
    final v6 = t.widget<AethSwitch>(find.byKey(const ValueKey('sw-swV6')));
    final flows = t.widget<AethSwitch>(find.byKey(const ValueKey('sw-swFlows')));
    expect(v6.onChanged, isNull);
    expect(flows.onChanged, isNull);
    await unmount(t);
  });

  testWidgets('a channel failure is shown, not an endless spinner', (t) async {
    messenger.setMockMethodCallHandler(_ch, (c) async => throw PlatformException(code: 'boom'));
    await pump(t);
    expect(find.textContaining('Could not read the quota state'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    await unmount(t);
  });

  // ---- S3.8 ----
  testWidgets('switch on, Block limit, app not allowed: says so, never "Enforcing"', (t) async {
    current = _state(enforce: true, path: 'tun', tunHook: true, scoped: false);
    await pump(t);
    expect(find.textContaining('no app is allowed to be blocked yet'), findsOneWidget);
    expect(find.textContaining('Enforcing'), findsNothing);
    await unmount(t);
  });

  testWidgets('the per-app «allow blocking» switch sends the whole scope; the view follows the engine', (t) async {
    current = _state(scoped: false);
    await pump(t);
    final tile = find.byKey(const ValueKey('scope-r1'));
    expect(t.widget<AethSwitch>(tile).value, isFalse);
    expect(find.textContaining('No app is ever blocked unless you allow it here'), findsOneWidget);
    onChange = (c) {
      current = _state(scoped: true, generation: 2);
      return jsonEncode(current);
    };
    await t.ensureVisible(tile);
    await t.pump();
    await t.tap(tile);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    final sent = calls.where((c) => c.method == 'sdmSetScope').single;
    expect((sent.arguments as Map)['apps'], ['c:\\apps\\curl.exe']);
    expect(t.widget<AethSwitch>(tile).value, isTrue);
    // a refused scope change (protected app) is said, the switch stays
    onChange = (_) => '{"error":"protected-app"}';
    await t.tap(tile);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 750));
    expect(find.textContaining('protected'), findsOneWidget);
    expect(t.widget<AethSwitch>(tile).value, isTrue);
    await unmount(t);
  });

  testWidgets('states and periods are words, not engine codes', (t) async {
    await pump(t);
    expect(find.text('OK'), findsOneWidget);
    expect(find.textContaining('Daily · Block'), findsOneWidget);
    expect(find.text('DAILY · Block'), findsNothing);
    await unmount(t);
  });

  testWidgets('a bad entry in the limit dialog says why (nothing is sent)', (t) async {
    await pump(t);
    final add = find.text('Add a limit');
    await t.ensureVisible(add);
    await t.pump();
    await t.tap(add);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'curl.exe');
    await t.tap(find.text('Save'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 750));
    expect(find.textContaining('full path of the program'), findsOneWidget);
    expect(calls.where((c) => c.method == 'sdmUpsertRule'), isEmpty);
    await unmount(t);
  });

  testWidgets('editing a limit keeps its id, thresholds and enabled state', (t) async {
    final r = ((current['rules'] as List).single as Map);
    r['thresholds'] = [50, 100];
    await pump(t);
    final edit = find.text('Edit');
    await t.ensureVisible(edit);
    await t.pump();
    await t.tap(edit);
    await t.pumpAndSettle();
    expect(find.text('Edit limit'), findsOneWidget);
    await t.tap(find.text('Save'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    final sent = calls.where((c) => c.method == 'sdmUpsertRule').single.arguments as Map;
    expect(sent['id'], 'r1');
    expect(sent['limit'], 104857600);
    expect(sent['thresholds'], [50, 100]);
    expect(sent['enabled'], isTrue);
    expect(sent['action'], 'BLOCK');
    await unmount(t);
  });

  testWidgets('the overshoot delay is stated next to BLOCK limits', (t) async {
    await pump(t);
    expect(find.textContaining('never blocked on a guess'), findsOneWidget);
    await unmount(t);
  });
}
