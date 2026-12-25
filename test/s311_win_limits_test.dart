// S3.11 item 1 — the Windows «Limits» bugs, one regression test each:
//  B1 quoted / UNC / forward-slash paths refused although the engine takes them
//  B2 Persian digits / «٫» refused as «not a number»
//  B3 a huge number silently clamped to int64 max (no message)
//  B4 Edit → Save without changes rewrote a non-round limit (rounding)
//  B5 a usage row of an app WITH a limit opened a blank «Add» form (engine:
//     duplicate-scope)
//  B6 sizes not bidi-isolated in Persian lines («MB 100»)
//  B7 a Notify limit never notified on Windows (alert events unread)
import 'dart:convert';

import 'package:aethone/datamanager/sdm_alert_watcher.dart';
import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:aethone/datamanager/sdm_win_input.dart';
import 'package:aethone/features/datamanager/win_quota_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _ch = MethodChannel('aethone/engine');
const _gib = 1024 * 1024 * 1024;

Map<String, dynamic> _state({int limit = 104857600, List<Map<String, dynamic>> apps = const []}) => {
      'ready': true,
      'generation': 1,
      'path': 'off',
      'dataState': 'ok',
      'switches': {'enforce': false, 'atLeastMayBlock': true, 'holdVerified': true, 'ipv6Owner': false, 'endOpenFlows': false},
      'coverage': {'tunHook': false, 'ipv6': false, 'openFlows': false},
      'configLost': '',
      'rules': [
        {
          'id': 'r1',
          'app': 'c:\\apps\\curl.exe',
          'limit': limit,
          'period': 'DAILY',
          'net': 'ANY',
          'cost': 'ANY',
          'action': 'NOTIFY',
          'enabled': true,
          'thresholds': [80, 100],
          'status': {'state': 'OK', 'used': 1048576, 'quality': 'exact', 'effLimit': limit},
        },
      ],
      'apps': apps,
      'grants': const [],
      'exempt': const [],
      'scope': const [],
      'approved': {'ipv6Owner': false, 'endOpenFlows': false},
      'engine': {'tunHook': false, 'ownerUnknown': 0, 'flushSeconds': 15},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('entry rules (sdm_win_input)', () {
    test('B1: paths as Windows users paste them', () {
      expect(sdmNormalizeAppPath(r'"C:\Program Files\App\app.exe"'), r'C:\Program Files\App\app.exe');
      expect(sdmNormalizeAppPath('C:/Tools/curl.exe'), r'C:\Tools\curl.exe');
      expect(sdmNormalizeAppPath(r'\\server\share\app.exe'), r'\\server\share\app.exe');
      expect(sdmNormalizeAppPath(r'\\?\C:\long\app.exe'), r'C:\long\app.exe');
      expect(sdmNormalizeAppPath('curl.exe'), isNull);
      expect(sdmNormalizeAppPath(r'C:\folder\'), isNull);
      expect(sdmNormalizeAppPath(r'C:\a|b.exe'), isNull);
      expect(sdmNormalizeAppPath(''), isNull);
    });

    test('B2: Persian / Arabic digits and the Persian decimal separator', () {
      expect(sdmLimitBytes('۵۰۰', 'MB'), 500 * 1024 * 1024);
      expect(sdmLimitBytes('۱٫۵', 'GB'), (1.5 * _gib).round());
      expect(sdmLimitBytes('٢', 'GB'), 2 * _gib);
      expect(sdmLimitBytes('1,5', 'GB'), (1.5 * _gib).round());
      expect(sdmLimitBytes(' 1 024 ', 'MB'), 1024 * 1024 * 1024);
    });

    test('B3: zero, negative, junk and absurd sizes are refused', () {
      expect(sdmLimitBytes('0', 'MB'), isNull);
      expect(sdmLimitBytes('-5', 'MB'), isNull);
      expect(sdmLimitBytes('abc', 'MB'), isNull);
      expect(sdmLimitBytes('1e30', 'GB'), isNull);
      expect(sdmLimitBytes('1048576', 'GB'), 1 << 50); // 1 PiB is the ceiling
      expect(sdmLimitBytes('1048577', 'GB'), isNull);
    });

    test('B5: the rule of an app is found case-insensitively', () {
      final rules = [
        {'id': 'r1', 'app': r'c:\apps\curl.exe'},
      ];
      expect(sdmRuleForApp(rules, r'C:\Apps\CURL.exe')?['id'], 'r1');
      expect(sdmRuleForApp(rules, r'c:\apps\other.exe'), isNull);
    });
  });

  group('the view', () {
    late Map<String, dynamic> current;
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      current = _state();
      messenger.setMockMethodCallHandler(_ch, (c) async {
        calls.add(c);
        switch (c.method) {
          case 'sdmQuotaState':
            return jsonEncode(current);
          case 'sdmOverview':
            return jsonEncode({
              'overview': {
                'total': {'total': 5 * 1048576, 'quality': 'exact'},
                'apps': [
                  {'app': 'c:\\apps\\curl.exe', 'usage': {'total': 5 * 1048576, 'quality': 'exact'}},
                ],
              },
            });
          case 'sdmQuotaHistory':
            return '[]';
          case 'trafficLabels':
            return <String, String>{};
          default:
            return jsonEncode(current);
        }
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(_ch, null));

    Future<void> pump(WidgetTester t, {Locale? locale}) async {
      t.view.physicalSize = const Size(900, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('fa')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: SingleChildScrollView(child: WinQuotaView(client: SdmWinClient(channel: _ch, supportedOverride: true))),
        ),
      ));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }

    Future<void> unmount(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
    }

    Future<void> openAdd(WidgetTester t) async {
      final add = find.text('Add a limit');
      await t.ensureVisible(add);
      await t.pump();
      await t.tap(add);
      await t.pumpAndSettle();
    }

    Future<void> save(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('win-quota-save')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }

    testWidgets('B1+B2: a quoted path and a Persian amount are saved as the engine expects', (t) async {
      await pump(t);
      await openAdd(t);
      await t.enterText(find.byType(TextField).first, r'"C:/Tools/curl.exe"');
      await t.enterText(find.byKey(const ValueKey('win-quota-amount')), '۵۰۰');
      await t.tap(find.byKey(const ValueKey('pill-wq-unit-MB')));
      await t.pump();
      await save(t);
      final sent = calls.where((c) => c.method == 'sdmUpsertRule').single.arguments as Map;
      expect(sent['app'], r'C:\Tools\curl.exe');
      expect(sent['limit'], 500 * 1024 * 1024);
      expect(sent['action'], 'NOTIFY');
      expect(sent['thresholds'], [80, 100]);
      await unmount(t);
    });

    testWidgets('B3: an absurd amount says why, nothing is sent', (t) async {
      await pump(t);
      await openAdd(t);
      await t.enterText(find.byType(TextField).first, r'C:\Tools\curl.exe');
      await t.enterText(find.byKey(const ValueKey('win-quota-amount')), '99999999');
      await save(t);
      await t.pump(const Duration(milliseconds: 750));
      expect(find.textContaining('too large'), findsOneWidget);
      expect(calls.where((c) => c.method == 'sdmUpsertRule'), isEmpty);
      await unmount(t);
    });

    testWidgets('B4: Edit → Save without changes keeps the exact limit', (t) async {
      current = _state(limit: 1431655765); // 1.333… GiB: not a round figure
      await pump(t);
      final edit = find.text('Edit');
      await t.ensureVisible(edit);
      await t.pump();
      await t.tap(edit);
      await t.pumpAndSettle();
      await save(t);
      final sent = calls.where((c) => c.method == 'sdmUpsertRule').single.arguments as Map;
      expect(sent['limit'], 1431655765);
      expect(sent['id'], 'r1');
      await unmount(t);
    });

    testWidgets('B5: the usage row of an app with a limit opens THAT limit', (t) async {
      await pump(t);
      // the usage list row (the program label) — tap it
      final row = find.text('curl.exe').first;
      await t.ensureVisible(row);
      await t.pump();
      await t.tap(row);
      await t.pumpAndSettle();
      expect(find.text('Edit limit'), findsOneWidget);
      await save(t);
      final sent = calls.where((c) => c.method == 'sdmUpsertRule').single.arguments as Map;
      expect(sent['id'], 'r1');
      await unmount(t);
    });

    testWidgets('B6: sizes are LTR-isolated inside a Persian line', (t) async {
      await pump(t, locale: const Locale('fa'));
      expect(find.textContaining('\u20661.0 MB\u2069 از \u2066100 MB\u2069'), findsOneWidget);
      await unmount(t);
    });

    testWidgets('the editor: pinned Save, Android-style choices, Enter saves', (t) async {
      t.view.physicalSize = const Size(420, 560); // a short desktop window
      await pump(t);
      t.view.physicalSize = const Size(420, 560);
      await t.pump();
      await openAdd(t);
      // Save is reachable without scrolling the form
      expect(t.getRect(find.byKey(const ValueKey('win-quota-save'))).bottom, lessThanOrEqualTo(560));
      expect(find.byKey(const ValueKey('pill-wq-period-Weekly')), findsOneWidget);
      expect(find.byKey(const ValueKey('wq-preset-500')), findsOneWidget);
      await t.enterText(find.byType(TextField).first, r'C:\Tools\curl.exe');
      await t.tap(find.byKey(const ValueKey('wq-preset-500')));
      await t.pump();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      final sent = calls.where((c) => c.method == 'sdmUpsertRule').single.arguments as Map;
      expect(sent['limit'], 500 * 1024 * 1024);
      expect(t.takeException(), isNull);
      await unmount(t);
    });
  });

  group('B7: Notify limits notify (alert watcher)', () {
    late List<Object> history;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      history = [];
      messenger.setMockMethodCallHandler(_ch, (c) async {
        if (c.method == 'sdmQuotaHistory') return jsonEncode(history);
        return null;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(_ch, null));

    test('parses the engine event', () {
      final a = SdmAlert.fromEvent({'at': 5, 'kind': 'alert', 'rule': 'r1', 'app': 'c:\\x.exe', 'detail': '100% at-least blocked'})!;
      expect(a.percent, 100);
      expect(a.atLeast, isTrue);
      expect(a.blocked, isTrue);
      expect(SdmAlert.fromEvent({'at': 5, 'kind': 'rule-added', 'detail': ''}), isNull);
    });

    test('first run reports nothing old; then each new alert exactly once, across restarts', () async {
      final got = <SdmAlert>[];
      SdmAlertWatcher w() => SdmAlertWatcher(client: SdmWinClient(channel: _ch, supportedOverride: true), onAlert: got.add);
      history = [
        {'at': 100, 'kind': 'alert', 'rule': 'r1', 'app': 'c:\\x.exe', 'detail': '80%'},
      ];
      expect(await w().poll(), isEmpty);
      history = [
        {'at': 200, 'kind': 'alert', 'rule': 'r1', 'app': 'c:\\x.exe', 'detail': '100%'},
        {'at': 150, 'kind': 'rule-changed', 'rule': 'r1', 'app': 'c:\\x.exe', 'detail': 'NOTIFY'},
        {'at': 100, 'kind': 'alert', 'rule': 'r1', 'app': 'c:\\x.exe', 'detail': '80%'},
      ];
      final first = await w().poll();
      expect(first.map((a) => a.percent), [100]);
      expect(got.length, 1);
      // a new watcher (an app restart) does not replay it
      expect(await w().poll(), isEmpty);
      expect(got.length, 1);
    });

    test('a channel failure is swallowed (next poll tries again)', () async {
      messenger.setMockMethodCallHandler(_ch, (c) async => throw PlatformException(code: 'x'));
      final w = SdmAlertWatcher(client: SdmWinClient(channel: _ch, supportedOverride: true), onAlert: (_) {});
      expect(await w.poll(), isEmpty);
    });
  });
}
