// r33 — Windows UX fixes (owner): the durable prefs store, the settings
// persistence hardening, the fresh-install defaults (tunnel + Persian),
// the onboarding language pick always matching the applied locale, the
// proxy-mode local address chip on the home screen, and the splash's
// minimum-visible time.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/durable_prefs_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/core/app_assets.dart' show ProtocolId;
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/widgets/proxy_address_chip.dart';
import 'package:aethone/features/onboarding/login_steps.dart';
import 'package:aethone/features/shared/splash_gate.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _Engine extends EngineAdapter {
  final StreamController<EngineEvent> c =
      StreamController<EngineEvent>.broadcast();
  @override
  Stream<EngineEvent> get events => c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

Widget _booth(Widget child, {String? locale = 'en'}) => MaterialApp(
  locale: locale == null ? null : Locale(locale),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(body: child),
);

DurablePrefsStore _store(Directory dir) =>
    DurablePrefsStore(directory: () async => dir.path);

File _main(Directory dir) => File('${dir.path}/shared_preferences.json');

void main() {
  group('r33 durable prefs store (Windows backend)', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('r33prefs'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('reads the stock plugin file (same name, same JSON shape)', () async {
      _main(dir).writeAsStringSync(
        jsonEncode({
          'flutter.aethone.onboarding.complete': true,
          'flutter.aethone.settings.appLocale': 'en',
          'flutter.list': ['a', 'b'],
        }),
      );
      final all = await _store(dir).getAll();
      expect(all['flutter.aethone.onboarding.complete'], isTrue);
      expect(all['flutter.aethone.settings.appLocale'], 'en');
      expect(all['flutter.list'], isA<List<String>>());
    });

    test('a snapshot of many keys is ONE coalesced, atomic write', () async {
      final store = _store(dir);
      for (var i = 0; i < 25; i++) {
        await store.setValue('Int', 'flutter.k$i', i);
      }
      // Nothing torn on disk yet; the write is pending for the next turn.
      expect(store.hasPendingWrite, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(store.hasPendingWrite, isFalse);
      final doc = jsonDecode(_main(dir).readAsStringSync()) as Map;
      expect(doc.length, 25);
      expect(File('${_main(dir).path}.tmp').existsSync(), isFalse);
    });

    test('flushNow writes synchronously (the quit path)', () async {
      final store = _store(dir);
      await store.setValue('Bool', 'flutter.x', true);
      expect(store.flushNow(), isTrue);
      expect(jsonDecode(_main(dir).readAsStringSync()), {'flutter.x': true});
    });

    test('a TRUNCATED file (a kill mid-write) never breaks the app: the '
        'backup is used, the damaged copy kept aside', () async {
      final a = _store(dir);
      await a.setValue('Bool', 'flutter.aethone.onboarding.complete', true);
      a.flushNow();
      await a.setValue('String', 'flutter.aethone.settings.appLocale', 'fa');
      a.flushNow(); // now .bak holds the first snapshot
      _main(dir).writeAsStringSync('{"flutter.aethone.onboard'); // torn

      final b = _store(dir);
      final all = await b.getAll();
      expect(all['flutter.aethone.onboarding.complete'], isTrue);
      expect(File('${_main(dir).path}.corrupt').existsSync(), isTrue);
      await Future<void>.delayed(Duration.zero);
      // The main file is re-materialised and readable again.
      expect(jsonDecode(_main(dir).readAsStringSync()), isA<Map>());
    });

    test(
      'torn file and no backup → an EMPTY store, never an exception',
      () async {
        _main(dir).writeAsStringSync('{"broken');
        final all = await _store(dir).getAll();
        expect(all, isEmpty);
      },
    );

    test('the legacy SharedPreferences API runs on it end to end', () async {
      final saved = SharedPreferencesStorePlatform.instance;
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = saved;
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.resetStatic();
      });
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.resetStatic();
      final backend = _store(dir);
      SharedPreferencesStorePlatform.instance = backend;
      final store = ConnectionStore(engine: _Engine());
      final p = SettingsPersistence();
      await p.restore(store);
      p.attach(store);
      store.completeOnboarding();
      await p.flush();
      DurablePrefsStore.flushInstalled(); // no-op (not installed) — safe
      backend.flushNow();
      final doc = jsonDecode(_main(dir).readAsStringSync()) as Map;
      expect(doc['flutter.${SettingsKeys.onboardingComplete}'], isTrue);
      p.detach(store);
    });
  });

  group('r33 settings persistence hardening', () {
    test('a fresh install restores tunnel + Persian', () async {
      SharedPreferences.setMockInitialValues({});
      final store = ConnectionStore(engine: _Engine());
      await SettingsPersistence().restore(store);
      expect(store.connectionMode, ConnectionMode.tunnel);
      expect(store.appLocale, 'fa');
    });

    test('the store\'s own defaults are tunnel + Persian too (a failed '
        'restore can never surface proxy / English)', () {
      final store = ConnectionStore(engine: _Engine());
      expect(store.connectionMode, ConnectionMode.tunnel);
      expect(store.appLocale, 'fa');
      store
        ..setConnectionMode(ConnectionMode.proxy)
        ..setAppLocale('en')
        ..resetToDefaults();
      expect(store.connectionMode, ConnectionMode.tunnel);
      expect(store.appLocale, 'fa');
    });

    test('an existing install keeps its own picks', () async {
      SharedPreferences.setMockInitialValues({
        SettingsKeys.onboardingComplete: true,
        SettingsKeys.connectionMode: 'proxy',
        SettingsKeys.appLocale: 'en',
      });
      final store = ConnectionStore(engine: _Engine());
      await SettingsPersistence().restore(store);
      expect(store.connectionMode, ConnectionMode.proxy);
      expect(store.appLocale, 'en');
      expect(store.onboardingComplete, isTrue);
    });

    test(
      'a restore that throws part-way still lets later saves through',
      () async {
        // A wrong-typed value makes the restore throw mid-way.
        SharedPreferences.setMockInitialValues({
          SettingsKeys.killSwitch: 'not-a-bool',
        });
        final store = ConnectionStore(engine: _Engine());
        final p = SettingsPersistence();
        await p.restore(store);
        p.attach(store);
        store.completeOnboarding();
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(SettingsKeys.onboardingComplete), isTrue);
        p.detach(store);
      },
    );

    test('critical choices save IMMEDIATELY (no debounce window)', () async {
      SharedPreferences.setMockInitialValues({});
      final store = ConnectionStore(engine: _Engine());
      final p = SettingsPersistence();
      await p.restore(store);
      p.attach(store);
      store.completeOnboarding();
      // No 200 ms wait: just let the save's own awaits run.
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SettingsKeys.onboardingComplete), isTrue);
      p.detach(store);
    });

    test('flush() writes the latest snapshot right away', () async {
      SharedPreferences.setMockInitialValues({});
      final store = ConnectionStore(engine: _Engine());
      final p = SettingsPersistence();
      await p.restore(store);
      p.attach(store);
      store.setScanSpeed(2); // non-critical → debounced
      await p.flush();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(SettingsKeys.scanSpeed), 2);
      p.detach(store);
    });
  });

  group('r33 onboarding language pick = the applied locale', () {
    Future<void> pump(
      WidgetTester t,
      ConnectionStore store, {
      String? locale,
    }) async {
      t.view.physicalSize = const Size(402 * 3, 874 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        _booth(
          LoginLanguageBody(store: store, title: 'x'),
          locale: locale,
        ),
      );
      await t.pumpAndSettle();
    }

    bool picked(WidgetTester t, String code) => t
        .widget<LoginFlagButton>(
          find.byWidgetPredicate(
            (w) => w is LoginFlagButton && w.keyId == 'login-lang-$code',
          ),
        )
        .selected;

    testWidgets('a store following the system shows the APPLIED English, '
        'not Iran', (t) async {
      final store = ConnectionStore(engine: _Engine())
        ..animationStyle = MotionStyle.off
        ..appLocale = null;
      await pump(t, store, locale: 'en');
      expect(picked(t, 'en'), isTrue);
      expect(picked(t, 'fa'), isFalse);
    });

    testWidgets('the fresh-install store shows (and is) Persian', (t) async {
      final store = ConnectionStore(engine: _Engine())
        ..animationStyle = MotionStyle.off;
      await pump(t, store, locale: store.appLocale);
      expect(store.appLocale, 'fa');
      expect(picked(t, 'fa'), isTrue);
      expect(picked(t, 'en'), isFalse);
    });

    testWidgets('the real shell: fresh store → Persian applied AND shown', (
      t,
    ) async {
      t.view.physicalSize = const Size(402 * 3, 874 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final store = ConnectionStore(engine: _Engine())
        ..animationStyle = MotionStyle.off;
      await t.pumpWidget(AethoneApp(store: store));
      await t.pump(const Duration(seconds: 3));
      final ctx = t.element(find.byType(Navigator).first);
      expect(Localizations.localeOf(ctx).languageCode, 'fa');
    });
  });

  group('r33 proxy address chip', () {
    test(
      'visible only in proxy mode while connecting/connected with a port',
      () async {
        final engine = _Engine();
        final store = ConnectionStore(engine: engine)
          ..setConnectionMode(ConnectionMode.proxy);
        expect(store.visibleProxyAddress, isNull);
        engine.c.add(
          const EngineEndpointChanged(
            ProxyEndpoint(
              modeId: ProtocolId.auto,
              host: '127.0.0.1',
              port: 1820,
              supportsUdp: false,
              isReady: false,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        // disconnected: still hidden
        expect(store.visibleProxyAddress, isNull);
        engine.c.add(const EngineStateChanged(VpnState.starting));
        engine.c.add(const EngineStateChanged(VpnState.connecting));
        engine.c.add(
          const EngineEndpointChanged(
            ProxyEndpoint(
              modeId: ProtocolId.auto,
              host: '127.0.0.1',
              port: 1820,
              supportsUdp: false,
              isReady: false,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(store.state, VpnState.connecting);
        expect(store.visibleProxyAddress, '127.0.0.1:1820');
        engine.c.add(const EngineStateChanged(VpnState.connected));
        await Future<void>.delayed(Duration.zero);
        expect(store.visibleProxyAddress, '127.0.0.1:1820');
        // Tunnel mode never shows it.
        store.connectionMode = ConnectionMode.tunnel;
        expect(store.visibleProxyAddress, isNull);
        store.connectionMode = ConnectionMode.proxy;
        engine.c.add(const EngineStateChanged(VpnState.disconnecting));
        await Future<void>.delayed(Duration.zero);
        expect(store.proxyEndpoint, isNull);
        expect(store.visibleProxyAddress, isNull);
      },
    );

    test(
      'S3.10 item 1: hidden in the Windows SYSTEM PROXY mode, kept in plain '
      'Proxy mode (and on non-Windows hosts the switch changes nothing)',
      () async {
        addTearDown(() => ConnectionStore.debugWindowsHost = null);
        final engine = _Engine();
        final store = ConnectionStore(engine: engine)
          ..setConnectionMode(ConnectionMode.proxy);
        engine.c.add(const EngineStateChanged(VpnState.starting));
        engine.c.add(const EngineStateChanged(VpnState.connecting));
        engine.c.add(const EngineStateChanged(VpnState.connected));
        engine.c.add(
          const EngineEndpointChanged(
            ProxyEndpoint(
              modeId: ProtocolId.auto,
              host: '127.0.0.1',
              port: 1819,
              supportsUdp: true,
              isReady: true,
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        ConnectionStore.debugWindowsHost = true;
        store.coreSettings.systemProxy = false;
        expect(store.systemProxyModeActive, isFalse);
        expect(store.visibleProxyAddress, '127.0.0.1:1819');
        store.coreSettings.systemProxy = true;
        expect(store.systemProxyModeActive, isTrue);
        expect(store.visibleProxyAddress, isNull);
        ConnectionStore.debugWindowsHost = false;
        expect(store.systemProxyModeActive, isFalse);
        expect(store.visibleProxyAddress, '127.0.0.1:1819');
      },
    );

    test('the copy strings exist in all five languages', () {
      for (final lang in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final s = AppStrings.forLocale(lang);
        expect(s.proxyAddressCopy.trim(), isNotEmpty, reason: lang);
        expect(
          s.proxyAddressCopied('127.0.0.1:1819'),
          contains('127.0.0.1:1819'),
        );
        if (lang != 'en') {
          expect(
            s.proxyAddressCopy,
            isNot(AppStrings.forLocale('en').proxyAddressCopy),
            reason: lang,
          );
        }
      }
    });

    // tk has no Material delegate in a bare booth (the shell's fallback
    // delegates are private) — its strings are covered above.
    for (final lang in ['fa', 'en', 'ru', 'zh']) {
      testWidgets('tap copies 127.0.0.1:port + localized toast — $lang', (
        t,
      ) async {
        String? clip;
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              clip = (call.arguments as Map)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(
          () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await t.pumpWidget(
          _booth(
            const ProxyAddressChip(
              address: '127.0.0.1:1819',
              style: MotionStyle.standard,
            ),
            locale: lang,
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('127.0.0.1:1819'), findsOneWidget);
        // The address reads LTR whatever the app direction.
        expect(
          t
              .widget<Text>(find.byKey(const ValueKey('proxy-address-text')))
              .textDirection,
          TextDirection.ltr,
        );
        await t.tap(find.byKey(const ValueKey('proxy-address-chip')));
        await t.pump();
        expect(clip, '127.0.0.1:1819');
        await t.pump(const Duration(milliseconds: 100));
        final s = AppStrings.forLocale(lang);
        expect(s.proxyAddressCopy.trim(), isNotEmpty);
        expect(
          find.text(s.proxyAddressCopied('127.0.0.1:1819')),
          findsOneWidget,
        );
        if (lang != 'en') {
          expect(
            s.proxyAddressCopied('x'),
            isNot(AppStrings.forLocale('en').proxyAddressCopied('x')),
          );
        }
        await t.pump(const Duration(seconds: 3));
        await t.pumpAndSettle();
      });
    }

    testWidgets('no shadow; hidden collapses; animations off = instant', (
      t,
    ) async {
      await t.pumpWidget(
        _booth(
          const ProxyAddressChip(
            address: '127.0.0.1:1819',
            style: MotionStyle.off,
          ),
        ),
      );
      final box = t.widget<Container>(
        find
            .descendant(
              of: find.byKey(const ValueKey('proxy-address-chip')),
              matching: find.byType(Container),
            )
            .first,
      );
      expect((box.decoration! as BoxDecoration).boxShadow, isNull);
      expect(find.byType(AnimatedSize), findsNothing); // instant cut
      await t.pumpWidget(
        _booth(const ProxyAddressChip(address: null, style: MotionStyle.off)),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('proxy-address-chip')), findsNothing);
    });
  });

  group('r33 proxy address on the home screen (both looks)', () {
    for (final look in HomeLook.values) {
      testWidgets('look ${look.name}: proxy + connected → the chip under the '
          'status pill; tunnel → none', (t) async {
        t.view.physicalSize = const Size(402 * 3, 874 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        final engine = _Engine();
        final store = ConnectionStore(engine: engine)
          ..homeLook = look
          ..animationsEnabled = false
          ..setConnectionMode(ConnectionMode.proxy);
        await t.pumpWidget(
          MaterialApp(
            locale: const Locale('fa'),
            supportedLocales: AethoneApp.supportedLocales,
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: HomeScreen(store: store),
          ),
        );
        await t.pump(const Duration(milliseconds: 500));
        expect(find.byKey(const ValueKey('proxy-address-chip')), findsNothing);
        await store.connect();
        engine.c.add(const EngineStateChanged(VpnState.connecting));
        engine.c.add(
          const EngineEndpointChanged(
            ProxyEndpoint(
              modeId: ProtocolId.auto,
              host: '127.0.0.1',
              port: 1820,
              supportsUdp: false,
              isReady: false,
            ),
          ),
        );
        engine.c.add(const EngineStateChanged(VpnState.connected));
        await t.pump(const Duration(milliseconds: 500));
        await t.pump(const Duration(milliseconds: 500));
        expect(find.text('127.0.0.1:1820'), findsOneWidget);
        expect(t.takeException(), isNull);
        store.setConnectionMode(ConnectionMode.tunnel);
        await t.pump(const Duration(milliseconds: 500));
        expect(find.byKey(const ValueKey('proxy-address-chip')), findsNothing);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      });
    }
  });

  group('r33 splash minimum time', () {
    tearDown(SplashGate.debugResetShown);

    test('max(2 s, load): the load time counts toward the minimum', () {
      const min = Duration(seconds: 2);
      expect(MotionDurations.splashMinVisible, 2000);
      expect(SplashGate.remainingHold(min, Duration.zero), min);
      expect(
        SplashGate.remainingHold(min, const Duration(milliseconds: 1500)),
        const Duration(milliseconds: 500),
      );
      expect(
        SplashGate.remainingHold(min, const Duration(seconds: 3)),
        Duration.zero,
      );
    });

    test('markShown: the first stamp wins and the clock runs', () async {
      expect(SplashGate.shownFor, Duration.zero);
      SplashGate.markShown();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final a = SplashGate.shownFor;
      expect(a, greaterThan(Duration.zero));
      SplashGate.markShown(); // ignored
      expect(SplashGate.shownFor, greaterThanOrEqualTo(a));
    });

    for (final off in [false, true]) {
      testWidgets(
        'visible for the full 2 s — animations ${off ? 'off' : 'on'}',
        (t) async {
          final store = ConnectionStore(engine: _Engine());
          if (off) store.setAnimationsEnabled(false);
          await t.pumpWidget(
            MaterialApp(
              home: SplashGate(store: store, child: const SizedBox.expand()),
            ),
          );
          final surface = find.byKey(const ValueKey('splash-surface'));
          expect(surface, findsOneWidget);
          await t.pump(const Duration(milliseconds: 1950));
          expect(surface, findsOneWidget, reason: 'still up just before 2 s');
          // Still fully opaque during the hold (the fade starts at 2 s).
          final op = t.widget<Opacity>(
            find.ancestor(of: surface, matching: find.byType(Opacity)).first,
          );
          expect(op.opacity, 1.0);
          if (off) {
            // No fade: cut away right at the minimum.
            await t.pump(const Duration(milliseconds: 60));
            await t.pump();
            expect(surface, findsNothing);
          } else {
            await t.pumpAndSettle();
            expect(surface, findsNothing);
          }
        },
      );
    }

    testWidgets('a minimum already spent while loading → no extra wait', (
      t,
    ) async {
      final store = ConnectionStore(engine: _Engine())
        ..setAnimationsEnabled(false);
      await t.pumpWidget(
        MaterialApp(
          home: SplashGate(
            store: store,
            minVisible: Duration.zero,
            child: const SizedBox.expand(),
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('splash-surface')), findsNothing);
    });
  });
}
