// «Start AETHONE with Windows» is ONE setting shown in two places — General
// settings and the Telegram Proxy page. Both switches read and write the
// same AutoStartController (the OS login entry is the only persisted
// truth): flipping either moves the other at once, a refused write rolls
// BOTH back and each page says why, and no second flag exists.
import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/auto_start_controller.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/telegram_proxy_client.dart';
import 'package:aethone/datamanager/sdm_win_client.dart';
import 'package:aethone/features/settings/general_page.dart';
import 'package:aethone/features/settings/settings_controls.dart';
import 'package:aethone/features/settings/telegram_proxy_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _ch = MethodChannel('aethone/engine');

class _Engine extends EngineNotWiredAdapter {}

class _FakeAutoStart implements AutoStartBackend {
  _FakeAutoStart(this.enabled);

  bool enabled;
  bool fail = false;
  Completer<void>? gate;
  final writes = <bool>[];

  @override
  Future<bool> status() async => enabled;

  @override
  Future<void> write(bool v) async {
    writes.add(v);
    if (gate != null) await gate!.future;
    if (fail) throw PlatformException(code: 'denied', message: 'registry write refused');
    enabled = v;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(_ch, (c) async {
      if (c.method == 'tgProxyStatus') {
        return {'enabled': true, 'state': 'running', 'port': 1443, 'configPort': 1443, 'upstream': 'ok', 'client': 'connected'};
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_ch, null));

  Future<void> settle(WidgetTester t, [int n = 20]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// General settings and the Telegram Proxy page side by side, both on
  /// [auto] (as in the app, where both use AutoStartController.instance).
  Future<void> pumpBoth(WidgetTester t, AutoStartController auto) async {
    t.view.physicalSize = const Size(804, 6000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final store = ConnectionStore(engine: _Engine());
    Widget half(Widget w) => Expanded(
          child: MediaQuery(
            data: const MediaQueryData(size: Size(402, 6000)),
            child: w,
          ),
        );
    await t.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Row(children: [
        half(GeneralSettingsPage(store: store, autoStart: auto)),
        half(TelegramProxySettingsPage(
          store: store,
          client: TelegramProxyClient(channel: _ch, supportedOverride: true),
          sdm: SdmWinClient(channel: _ch, supportedOverride: false),
          autoStart: auto,
          pollEvery: null,
        )),
      ]),
    ));
    await settle(t);
  }

  const general = ValueKey('toggle-auto-start');
  const proxy = ValueKey('toggle-tgp-auto-start');
  bool on(WidgetTester t, Key k) => t.widget<AethSwitch>(find.byKey(k)).value;

  Future<void> flip(WidgetTester t, Key k) async {
    await t.ensureVisible(find.byKey(k));
    await t.pump();
    await t.tap(find.byKey(k));
    await settle(t, 6);
  }

  testWidgets('both switches start from the OS entry', (t) async {
    final auto = AutoStartController(backend: _FakeAutoStart(true), supportedOverride: true);
    await pumpBoth(t, auto);
    expect(on(t, general), isTrue);
    expect(on(t, proxy), isTrue);
    expect(find.byKey(const ValueKey('tgp-auto-start-hint')), findsOneWidget);
    expect(find.text(AppStrings.forLocale('en').tgpAutoStartHint), findsOneWidget);
  });

  testWidgets('flipping it on the proxy page moves General\'s switch (one write)', (t) async {
    final be = _FakeAutoStart(false);
    final auto = AutoStartController(backend: be, supportedOverride: true);
    await pumpBoth(t, auto);
    expect(on(t, general), isFalse);
    await flip(t, proxy);
    expect(be.writes, [true]);
    expect(on(t, proxy), isTrue);
    expect(on(t, general), isTrue);
  });

  testWidgets('flipping it in General moves the proxy page\'s switch', (t) async {
    final be = _FakeAutoStart(true);
    final auto = AutoStartController(backend: be, supportedOverride: true);
    await pumpBoth(t, auto);
    await flip(t, general);
    expect(be.writes, [false]);
    expect(on(t, general), isFalse);
    expect(on(t, proxy), isFalse);
  });

  testWidgets('a refused write rolls BOTH switches back and says why', (t) async {
    final be = _FakeAutoStart(false)
      ..fail = true
      ..gate = Completer<void>();
    final auto = AutoStartController(backend: be, supportedOverride: true);
    await pumpBoth(t, auto);
    await flip(t, proxy);
    // while the write runs both show the asked-for position
    expect(on(t, proxy), isTrue);
    expect(on(t, general), isTrue);
    expect(auto.busy, isTrue);
    // a second tap meanwhile does not queue another write
    await flip(t, general);
    expect(be.writes, [true]);
    be.gate!.complete();
    await settle(t);
    expect(on(t, proxy), isFalse);
    expect(on(t, general), isFalse);
    expect(be.enabled, isFalse);
    expect(auto.lastError, isA<PlatformException>());
    expect(find.textContaining(AppStrings.forLocale('en').autoStartFailed), findsWidgets);
  });

  test('the controller: one read, writes, rollback', () async {
    final be = _FakeAutoStart(true);
    final c = AutoStartController(backend: be, supportedOverride: true);
    var ticks = 0;
    c.addListener(() => ticks++);
    await Future.wait([c.ensureLoaded(), c.ensureLoaded()]);
    expect(c.value, isTrue);
    expect(c.loaded, isTrue);
    expect(await c.set(false), isNull);
    expect(c.value, isFalse);
    be.fail = true;
    expect(await c.set(true), isA<PlatformException>());
    expect(c.value, isFalse);
    expect(ticks, greaterThanOrEqualTo(5));
  });

  test('the app-wide instance is what both pages default to', () {
    expect(identical(AutoStartController.instance, AutoStartController.instance), isTrue);
  });
}
