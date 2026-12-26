/// Owner round 25 (item 9) — per-app tunnel picker: apps + real icons from
/// PackageManager via a FAKE channel (no device): list first, icons
/// lazily, batched, cached, placeholder fallback, search + selection.
library;

import 'dart:async';
import 'dart:convert';

import 'package:aethone/app.dart';
import 'package:aethone/connection/app_catalog.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/features/settings/app_tunnel_page.dart';
import 'package:aethone/features/settings/routing_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1×1 opaque PNG.
final Uint8List kPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class FakeAppChannel implements AppCatalogChannel {
  FakeAppChannel(this.apps, {Set<String>? withIcon})
    : withIcon = withIcon ?? apps.map((a) => a.packageName).toSet();
  final List<InstalledApp> apps;
  final Set<String> withIcon;
  final List<List<String>> batches = [];
  int listCalls = 0;

  @override
  Future<List<InstalledApp>> installedApps() async {
    listCalls++;
    return apps;
  }

  @override
  Future<Map<String, Uint8List>> appIcons(List<String> packages, int sizePx) async {
    batches.add(List.of(packages));
    expect(sizePx, 96);
    return {for (final p in packages) if (withIcon.contains(p)) p: kPng};
  }
}

class _Engine extends EngineAdapter {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast();
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

List<InstalledApp> fakeApps(int n) => [
  for (var i = 0; i < n; i++)
    InstalledApp(
      packageName: 'com.example.app$i',
      label: i == 0 ? 'Telegram' : (i == 1 ? 'Chrome' : 'App $i'),
    ),
];

void main() {
  group('AppCatalog', () {
    test('fromMap reads label, package and the system flag', () {
      final a = InstalledApp.fromMap({
        'package': 'org.x',
        'label': 'X',
        'system': true,
      });
      expect((a.packageName, a.label, a.isSystem), ('org.x', 'X', true));
      expect(InstalledApp.fromMap({}).isSystem, isFalse);
    });

    test('icons are batched (≤ batchSize per call) and cached', () async {
      final ch = FakeAppChannel(fakeApps(30));
      final cat = AppCatalog(channel: ch, batchSize: 24, batchDelay: Duration.zero);
      final futures = [
        for (final a in ch.apps) cat.icon(a.packageName),
      ];
      final got = await Future.wait(futures);
      expect(got.every((b) => b != null), isTrue);
      expect(ch.batches.map((b) => b.length), [24, 6]);
      // Cached: no new calls, synchronous answer.
      await cat.icon('com.example.app3');
      expect(ch.batches.length, 2);
      expect(cat.cachedIcon('com.example.app3'), isNotNull);
    });

    test('a missing icon resolves to null once and is never re-asked', () async {
      final ch = FakeAppChannel(fakeApps(2), withIcon: {'com.example.app0'});
      final cat = AppCatalog(channel: ch, batchDelay: Duration.zero);
      expect(await cat.icon('com.example.app1'), isNull);
      expect(await cat.icon('com.example.app1'), isNull);
      expect(ch.batches.length, 1);
      expect(cat.hasResolved('com.example.app1'), isTrue);
    });

    test('concurrent asks for one package share one request', () async {
      final ch = FakeAppChannel(fakeApps(1));
      final cat = AppCatalog(channel: ch, batchDelay: Duration.zero);
      final r = await Future.wait([
        cat.icon('com.example.app0'),
        cat.icon('com.example.app0'),
      ]);
      expect(r.every((b) => b != null), isTrue);
      expect(ch.batches.single, ['com.example.app0']);
    });

    test('the app list is fetched once and cached', () async {
      final ch = FakeAppChannel(fakeApps(3));
      final cat = AppCatalog(channel: ch);
      await cat.apps();
      await cat.apps();
      expect(ch.listCalls, 1);
    });

    test('the method-channel implementation maps the batch call', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const ch = MethodChannel('aethone/engine');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ch, (call) async {
            calls.add(call);
            return switch (call.method) {
              'installedApps' => [
                {'package': 'a.b', 'label': 'AB', 'system': false},
                {'label': 'no package'},
              ],
              'appIcons' => {'a.b': kPng},
              _ => null,
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ch, null),
      );
      final impl = MethodChannelAppCatalog();
      final apps = await impl.installedApps();
      expect(apps.single.packageName, 'a.b');
      final icons = await impl.appIcons(['a.b', 'c.d'], 96);
      expect(icons.keys, ['a.b']);
      expect(calls.last.arguments, {
        'packages': ['a.b', 'c.d'],
        'size': 96,
      });
    });
  });

  group('tunnel apps page — per-app tunnel list', () {
    late FakeAppChannel ch;
    setUp(() {
      debugShowAppTunnel = true;
      ch = FakeAppChannel(fakeApps(40), withIcon: {
        for (var i = 0; i < 40; i++)
          if (i != 1) 'com.example.app$i',
      });
      AppCatalog.instance = AppCatalog(channel: ch, batchDelay: Duration.zero);
    });
    tearDown(() {
      debugShowAppTunnel = false;
      AppCatalog.instance = AppCatalog();
    });

    Future<ConnectionStore> mount(WidgetTester t,
        {String locale = 'en', bool viaRouting = false}) async {
      t.view.physicalSize = const Size(402, 2400);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final store = ConnectionStore(engine: _Engine())
        ..setAppTunnelMode(AppTunnelMode.allow);
      await t.pumpWidget(
        MaterialApp(
          locale: Locale(locale),
          supportedLocales: AethoneApp.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: viaRouting
              ? RoutingSettingsPage(store: store)
              : AppTunnelPage(store: store),
        ),
      );
      await t.pumpAndSettle();
      return store;
    }

    testWidgets('icons from the channel; placeholder when none; only the '
        'visible rows ask', (t) async {
      await mount(t);
      expect(find.byKey(const ValueKey('app-icon-com.example.app0')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('app-icon-fallback-com.example.app1')),
        findsOneWidget,
      );
      final asked = ch.batches.expand((b) => b).toSet();
      expect(asked.length, lessThan(40), reason: 'lazy: off-screen rows wait');
      expect(t.takeException(), isNull);
    });

    testWidgets('search filters by label and package; selection persists in '
        'the store', (t) async {
      final store = await mount(t);
      await t.enterText(find.byKey(const ValueKey('tunnel-app-search')), 'tele');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tunnel-app-com.example.app0')), findsOneWidget);
      expect(find.byKey(const ValueKey('tunnel-app-com.example.app2')), findsNothing);
      await t.tap(find.byKey(const ValueKey('tunnel-app-com.example.app0')));
      await t.pumpAndSettle();
      expect(store.appTunnelApps, contains('com.example.app0'));
      expect(find.text('1 selected'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('tunnel-app-search')), 'zzz');
      await t.pumpAndSettle();
      expect(find.text('No app matches'), findsOneWidget);
    });

    testWidgets('2026-12-21: the routing page lists it as a row that '
        'opens its own page; the mode cards commit', (t) async {
      final store = await mount(t, viaRouting: true);
      expect(find.byKey(const ValueKey('tunnel-app-list')), findsNothing);
      expect(find.byKey(const ValueKey('nav-tunnel-apps')), findsOneWidget);
      expect(find.text('Only selected apps · 0 selected'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('nav-tunnel-apps')));
      await t.pumpAndSettle();
      expect(find.byType(AppTunnelPage), findsOneWidget);
      expect(find.byKey(const ValueKey('tunnel-app-list')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tunnel-mode-disallow')));
      await t.pumpAndSettle();
      expect(store.appTunnelMode, AppTunnelMode.disallow);
      await t.tap(find.byKey(const ValueKey('tunnel-mode-all')));
      await t.pumpAndSettle();
      expect(store.appTunnelMode, AppTunnelMode.all);
      expect(find.byKey(const ValueKey('tunnel-app-list')), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('filters and clear all', (t) async {
      final store = await mount(t);
      await t.tap(find.byKey(const ValueKey('tunnel-app-com.example.app0')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tunnel-filter-chosen')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tunnel-app-com.example.app0')), findsOneWidget);
      expect(find.byKey(const ValueKey('tunnel-app-com.example.app2')), findsNothing);
      await t.tap(find.byKey(const ValueKey('tunnel-app-clear-all')));
      await t.pumpAndSettle();
      expect(store.appTunnelApps, isEmpty);
    });

    testWidgets('RTL (fa) renders without overflow', (t) async {
      await mount(t, locale: 'fa');
      expect(find.byKey(const ValueKey('tunnel-app-list')), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
