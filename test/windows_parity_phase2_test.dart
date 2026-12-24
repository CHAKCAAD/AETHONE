/// Windows parity phase 2 — the Dart half: Traffic Analytics is offered on
/// Windows (the native ledger answers the Android contract), and the
/// Windows environment answers feed IAPE's network context unchanged.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/analytics/traffic_client.dart';
import 'package:aethone/analytics/traffic_models.dart';
import 'package:aethone/connection/iape/iape_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Traffic Analytics is supported on Windows and Android only', () {
    for (final p in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = p;
      expect(TrafficClient().supported,
          p == TargetPlatform.android || p == TargetPlatform.windows,
          reason: p.name);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('a Windows trafficQuery answer decodes into the summary', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const ch = MethodChannel('aethone/test_traffic');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      expect(call.method, 'trafficQuery');
      // The exact shape desktop_shared/traffic_ledger.cpp writes.
      return '{"series":[{"t":0,"up":10,"down":20,"unmeasured":5}],'
          '"apps":[{"app":"c:\\\\tg\\\\telegram.exe","up":10,"down":20,"flows":1,"routes":1}],'
          '"routes":[{"profile":"masque","route":"masque","up":10,"down":20,"flows":1,"apps":1}],'
          '"up":10,"down":20,"unmeasuredUp":2,"unmeasuredDown":3,"flows":1,"rows":2,'
          '"peakDown":10,"peakUp":5,"activeS":2,"firstRecord":0}';
    });
    final c = TrafficClient(channel: ch);
    final now = DateTime.now();
    final s = await c.query(RangeWindow(
        now.subtract(const Duration(hours: 1)), now, 3600000));
    expect(s, isNotNull);
    expect(s!.apps.single.app, r'c:\tg\telegram.exe');
  });

  test('a Windows networkContext answer is a valid IAPE context', () {
    final ctx = NetworkContext.fromPlatform(<Object?, Object?>{
      'transport': 'wifi',
      'id': '0123456789abcdef',
      'ipv4': true,
      'ipv6': false,
      'metered': true,
    });
    expect(ctx.transport, 'wifi');
    expect(ctx.id, '0123456789abcdef');
    expect(ctx.metered, isTrue);
    final none = NetworkContext.fromPlatform(<Object?, Object?>{
      'transport': 'ethernet',
      'id': null,
    });
    expect(none.id, isNull);
  });
}
