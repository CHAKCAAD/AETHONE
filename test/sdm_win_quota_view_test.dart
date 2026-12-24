// SDM S3.6 — the Windows «Limits» view shows what the ENGINE reports:
// a switch that is on is not an active enforcement, a failed change is never
// shown as done, a channel failure is readable, D5 / D6 cannot be turned on.
import 'dart:convert';

import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:aethone/features/datamanager/win_quota_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _ch = MethodChannel('aethone/engine');

Map<String, dynamic> _state({bool enforce = false, String path = 'off', bool tunHook = false, int generation = 1}) => {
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
    final enforce = find.widgetWithText(SwitchListTile, 'Block apps over their limit');
    expect(t.widget<SwitchListTile>(enforce).value, isFalse);
    await t.ensureVisible(enforce);
    await t.pump();
    await t.tap(enforce);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 750));  // the snack bar slides in
    expect(find.textContaining('not running — nothing was changed'), findsOneWidget);
    expect(t.widget<SwitchListTile>(enforce).value, isFalse);  // never flipped by the UI itself
    // only the switch that moved was sent
    final sent = calls.where((c) => c.method == 'sdmSetSwitches').single;
    expect((sent.arguments as Map).keys, ['enforce']);
    await unmount(t);
  });

  testWidgets('D5 / D6 cannot be switched on before field validation', (t) async {
    await pump(t);
    final v6 = t.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Decide IPv6 connections per app (experimental)'));
    final flows =
        t.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'End open connections of a blocked app (experimental)'));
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

  testWidgets('the overshoot delay is stated next to BLOCK limits', (t) async {
    await pump(t);
    expect(find.textContaining('never blocked on a guess'), findsOneWidget);
    await unmount(t);
  });
}
