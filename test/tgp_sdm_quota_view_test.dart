// Telegram Proxy (Windows) in the Smart Data Manager «Limits» view: the
// app entry tagged kind "telegram-proxy" is a pinned card with its own name,
// icon and «Local service» badge (never a VPN protocol / ordinary app), its
// usage, limit progress, threshold warning, blocked state + release actions,
// and a Block limit made for it also allows it to be blocked.
import 'dart:convert';

import 'package:aethone/connection/telegram_proxy_client.dart';
import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:aethone/features/datamanager/win_quota_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _ch = MethodChannel('aethone/engine');
const _tgp = 'c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe';
const _curl = 'c:\\apps\\curl.exe';
const _mb = 1024 * 1024;

Map<String, dynamic> _rule(String id, String app, {int used = 10 * _mb, String state = 'OK', String action = 'BLOCK'}) => {
      'id': id,
      'app': app,
      'limit': 100 * _mb,
      'period': 'DAILY',
      'net': 'ANY',
      'cost': 'ANY',
      'action': action,
      'enabled': true,
      'thresholds': [80, 100],
      'status': {'state': state, 'used': used, 'quality': 'exact', 'effLimit': 100 * _mb},
    };

Map<String, dynamic> _state({
  List<Map<String, dynamic>> rules = const [],
  bool tagged = true,
  bool blocked = false,
  List<String> scope = const [],
}) =>
    {
      'ready': true,
      'generation': 1,
      'path': 'off',
      'dataState': 'ok',
      'switches': {'enforce': true, 'atLeastMayBlock': true, 'holdVerified': true, 'ipv6Owner': false, 'endOpenFlows': false},
      'coverage': {'tunHook': false, 'ipv6': false, 'openFlows': false},
      'configLost': '',
      'rules': rules,
      'apps': [
        if (tagged)
          {
            'app': _tgp,
            'kind': 'telegram-proxy',
            'block': blocked,
            'wouldBlock': false,
            'mechanism': blocked ? 'sidecar' : 'none',
            'reasons': blocked ? ['verified-exact'] : <String>[],
          },
      ],
      'grants': const [],
      'exempt': const [],
      'scope': scope,
      'approved': {'ipv6Owner': false, 'endOpenFlows': false},
      'engine': {'tunHook': false, 'ownerUnknown': 0, 'flushSeconds': 15},
    };

Map<String, dynamic> _overview({bool tagged = true}) => {
      'overview': {
        'total': {'quality': 'exact', 'up': 30 * _mb, 'down': 70 * _mb, 'total': 100 * _mb},
        'apps': [
          {
            'app': _tgp,
            if (tagged) 'kind': 'telegram-proxy',
            'usage': {'quality': 'exact', 'up': 2 * _mb, 'down': 3 * _mb, 'total': 5 * _mb},
          },
          {
            'app': _curl,
            'usage': {'quality': 'exact', 'up': 28 * _mb, 'down': 67 * _mb, 'total': 95 * _mb},
          },
        ],
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Map<String, dynamic> current;
  late Map<String, dynamic> overview;
  String? appIdAnswer;
  Map<String, Object?>? proxyStatus;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    current = _state();
    overview = _overview();
    appIdAnswer = null;
    proxyStatus = null;
    messenger.setMockMethodCallHandler(_ch, (c) async {
      calls.add(c);
      switch (c.method) {
        case 'sdmQuotaState':
          return jsonEncode(current);
        case 'sdmOverview':
          return jsonEncode(overview);
        case 'sdmQuotaHistory':
          return '[]';
        case 'trafficLabels':
          return <String, String>{};
        case 'tgProxyStatus':
          if (proxyStatus == null) throw MissingPluginException();
          return proxyStatus;
        case 'sdmTgProxyAppId':
          if (appIdAnswer == null) throw MissingPluginException();
          return jsonEncode({'appId': appIdAnswer});
        case 'sdmUpsertRule':
          final a = (c.arguments as Map).cast<String, dynamic>();
          current = _state(rules: [_rule(a['id'] as String, a['app'] as String, action: a['action'] as String)]);
          return jsonEncode(current);
        case 'sdmSetScope':
          final apps = ((c.arguments as Map)['apps'] as List).cast<String>();
          current = {...current, 'scope': apps};
          return jsonEncode(current);
        case 'sdmGrant':
          return jsonEncode(current);
        default:
          return '{"error":"no-handler"}';
      }
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_ch, null));

  Future<void> pump(WidgetTester t, {bool tgpSupported = false, VoidCallback? onOpen}) async {
    t.view.physicalSize = const Size(1200, 3000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: WinQuotaView(
            client: SdmWinClient(channel: _ch, supportedOverride: true),
            tgProxy: TelegramProxyClient(channel: _ch, supportedOverride: tgpSupported),
            onOpenTgProxy: onOpen,
          ),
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

  testWidgets('kind telegram-proxy is a pinned card, named and badged, with its usage', (t) async {
    await pump(t);
    final card = find.byKey(const ValueKey('win-quota-tgp-card'));
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Telegram Proxy')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Local service')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.textContaining('2.0 MB')), findsOneWidget); // up
    expect(find.descendant(of: card, matching: find.textContaining('3.0 MB')), findsOneWidget); // down
    expect(find.descendant(of: card, matching: find.textContaining('5.0 MB')), findsOneWidget); // total
    // pinned above the usage list
    expect(t.getTopLeft(card).dy, lessThan(t.getTopLeft(find.text('Usage')).dy));
    // in the usage list it is named + badged too, never its exe path
    final row = find.byKey(const ValueKey('win-quota-tgp-row'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Telegram Proxy')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Local service')), findsOneWidget);
    expect(find.text('aethone-tgproxy.exe'), findsNothing);
    // an ordinary app gets no badge
    expect(find.text('curl.exe'), findsOneWidget);
    expect(find.text('Local service'), findsNWidgets(2));
    // no limit yet → offers one
    expect(find.byKey(const ValueKey('win-quota-tgp-set-limit')), findsOneWidget);
    await unmount(t);
  });

  testWidgets('no kind tag and no app id from the runner: no pinned card', (t) async {
    current = _state(tagged: false);
    overview = _overview(tagged: false);
    await pump(t);
    expect(find.byKey(const ValueKey('win-quota-tgp-card')), findsNothing);
    expect(find.text('aethone-tgproxy.exe'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('the runner\'s sdmTgProxyAppId identifies it without a kind tag', (t) async {
    current = _state(tagged: false);
    overview = _overview(tagged: false);
    appIdAnswer = _tgp;
    await pump(t, tgpSupported: true);
    expect(find.byKey(const ValueKey('win-quota-tgp-card')), findsOneWidget);
    expect(calls.where((c) => c.method == 'sdmTgProxyAppId').length, 1);
    await unmount(t);
  });

  testWidgets('setting a Block limit from the card: fixed app by name, then allowed to block', (t) async {
    await pump(t);
    await t.tap(find.byKey(const ValueKey('win-quota-tgp-set-limit')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('limit-app-label')), findsOneWidget);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Telegram Proxy')), findsOneWidget);
    // action: Block
    await t.tap(find.text('Notify'));
    await t.pumpAndSettle();
    await t.tap(find.text('Block').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Save'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    final up = calls.where((c) => c.method == 'sdmUpsertRule').single;
    expect((up.arguments as Map)['app'], _tgp);
    expect((up.arguments as Map)['action'], 'BLOCK');
    final scope = calls.where((c) => c.method == 'sdmSetScope').single;
    expect((scope.arguments as Map)['apps'], [_tgp]);
    await unmount(t);
  });

  testWidgets('its limit lives in the pinned area, with a threshold warning', (t) async {
    current = _state(rules: [_rule('tg1', _tgp, used: 85 * _mb, state: 'NEAR'), _rule('c1', _curl)], scope: [_tgp]);
    await pump(t);
    expect(find.byKey(const ValueKey('win-quota-tgp-set-limit')), findsNothing);
    expect(find.byKey(const ValueKey('win-quota-tgp-threshold')), findsOneWidget);
    expect(find.text('Reached 80% of the limit'), findsOneWidget);
    // one card per rule: the proxy's rule is not repeated in the generic list
    expect(find.byKey(const ValueKey('scope-tg1')), findsOneWidget);
    expect(find.byKey(const ValueKey('scope-c1')), findsOneWidget);
    expect(t.getTopLeft(find.byKey(const ValueKey('scope-tg1'))).dy,
        lessThan(t.getTopLeft(find.text('Usage')).dy));
    await unmount(t);
  });

  testWidgets('blocked: says so, and the release actions grant on its rule', (t) async {
    current = _state(rules: [_rule('tg1', _tgp, used: 120 * _mb, state: 'BLOCKED')], blocked: true, scope: [_tgp]);
    await pump(t);
    expect(find.byKey(const ValueKey('win-quota-tgp-blocked')), findsOneWidget);
    expect(find.textContaining('stopped'), findsOneWidget);
    expect(find.text('Blocked'), findsNWidgets(2)); // card pill + rule state
    await t.tap(find.text('+1 h'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    final g = calls.where((c) => c.method == 'sdmGrant').single;
    expect(g.arguments, {'id': 'tg1', 'kind': 'release-1h', 'bytes': 0});
    await unmount(t);
  });

  testWidgets('the card names the proxy\'s state as its page does and links to it', (t) async {
    appIdAnswer = _tgp;
    // the page's rule: «connected» only from bytes, never from the client flag
    proxyStatus = {'enabled': true, 'state': 'running', 'port': 1443, 'upstream': 'failing', 'client': 'connected'};
    var opened = 0;
    await pump(t, tgpSupported: true, onOpen: () => opened++);
    final chip = find.byKey(const ValueKey('win-quota-tgp-state'));
    expect(find.descendant(of: chip, matching: find.text('Checking connection…')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('win-quota-tgp-open')));
    await t.pump();
    expect(opened, 1);
    await unmount(t);
  });

  testWidgets('the card says «Telegram connected» once bytes come back between two reads', (t) async {
    appIdAnswer = _tgp;
    proxyStatus = {'enabled': true, 'state': 'running', 'port': 1443, 'upstream': 'ok', 'client': 'idle', 'statsDown': 1000, 'statsUp': 10};
    await pump(t, tgpSupported: true);
    final chip = find.byKey(const ValueKey('win-quota-tgp-state'));
    expect(find.descendant(of: chip, matching: find.text('Proxy running — no traffic right now')), findsOneWidget);
    proxyStatus = {...proxyStatus!, 'statsDown': 90000, 'client': 'connected'};
    await t.pump(const Duration(seconds: 6)); // the card's 5-s read
    await t.pump(const Duration(milliseconds: 100));
    expect(find.descendant(of: chip, matching: find.text('Telegram connected')), findsOneWidget);
    await unmount(t);
  });

  testWidgets('no link without a callback; no chip without a runner answer', (t) async {
    await pump(t);
    expect(find.byKey(const ValueKey('win-quota-tgp-open')), findsNothing);
    expect(find.byKey(const ValueKey('win-quota-tgp-state')), findsNothing);
    await unmount(t);
  });
}
