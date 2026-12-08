/// Round 27 — the onboarding routing default, the «None» sentinel, the
/// Dynamic motion default, the lowercase combined names, the retired
/// accent reset, the always-white Look 2 timer, the routing audit's
/// `routingAreaAppliesTo`, the Look 2 map flag cache fallback, the
/// side-by-side home look tiles and the button-mode chevron.
library;

import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/country_routes.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/map/home_map_layer.dart';
import 'package:aethone/features/home/protocol_sheet/protocol_sheet.dart';
import 'package:aethone/features/onboarding/login_flow.dart';
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/routing_page.dart';
import 'package:aethone/features/settings/settings_controls.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Engine extends EngineAdapter {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast();
  void emit(EngineEvent e) => _c.add(e);
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

Widget _booth(Widget child, {String locale = 'fa'}) => MaterialApp(
  locale: Locale(locale),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: child,
);

void _phone(WidgetTester t, {double w = 402, double h = 874}) {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3.0;
  addTearDown(t.view.reset);
}

ConnectionStore _offStore([EngineAdapter? engine]) =>
    ConnectionStore(engine: engine ?? _Engine())
      ..animationStyle = MotionStyle.off;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('onboarding routing default', () {
    testWidgets('a fresh install finishes onboarding with Iran persisted — '
        'no routing tap needed', (tester) async {
      _phone(tester);
      final store = _offStore();
      // Fresh install: no key yet → the built-in default survives restore.
      await SettingsPersistence().restore(store);
      store.animationStyle = MotionStyle.off;
      expect(store.routingRegion, 'ir');

      await tester.pumpWidget(_booth(LoginFlow(store: store)));
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.byKey(const ValueKey('login-next')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('login-go')));
      await tester.pumpAndSettle();
      expect(store.onboardingComplete, isTrue);
      expect(store.routingRegion, 'ir');

      await SettingsPersistence().save(store);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SettingsKeys.routingRegion), 'ir');

      final next = ConnectionStore(engine: _Engine());
      await SettingsPersistence().restore(next);
      expect(next.routingRegion, 'ir');
    });

    testWidgets('the routing step rings Iran (the real stored value)', (
      tester,
    ) async {
      _phone(tester);
      final store = _offStore();
      await tester.pumpWidget(_booth(LoginFlow(store: store)));
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('login-next')));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey('login-route-ir')), findsOneWidget);
      expect(store.routingRegion, 'ir');
    });
  });

  group('routing «None» sentinel', () {
    test('None is written as \'none\' and restores as None', () async {
      final a = ConnectionStore(engine: _Engine())..setRoutingRegion(null);
      expect(a.routingRegion, isNull);
      await SettingsPersistence().save(a);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SettingsKeys.routingRegion), SettingsKeys.routingNone);
      expect(SettingsKeys.routingNone, 'none');
      final b = ConnectionStore(engine: _Engine());
      expect(b.routingRegion, 'ir');
      await SettingsPersistence().restore(b);
      expect(b.routingRegion, isNull);
    });

    test('a region round-trips; a legacy missing key after onboarding stays '
        'None; a corrupt value keeps the default', () async {
      final a = ConnectionStore(engine: _Engine())..setRoutingRegion('ru');
      await SettingsPersistence().save(a);
      final b = ConnectionStore(engine: _Engine());
      await SettingsPersistence().restore(b);
      expect(b.routingRegion, 'ru');

      SharedPreferences.setMockInitialValues({
        SettingsKeys.onboardingComplete: true,
      });
      final legacy = ConnectionStore(engine: _Engine());
      await SettingsPersistence().restore(legacy);
      expect(legacy.routingRegion, isNull, reason: 'legacy None kept');

      SharedPreferences.setMockInitialValues({
        SettingsKeys.routingRegion: 'IRAN',
      });
      final bad = ConnectionStore(engine: _Engine());
      await SettingsPersistence().restore(bad);
      expect(bad.routingRegion, 'ir');
    });
  });

  group('motion default', () {
    test('a fresh store is Dynamic; a saved pick round-trips', () async {
      final a = ConnectionStore(engine: _Engine());
      expect(a.animationStyle, MotionStyle.dynamic);
      a.animationStyle = MotionStyle.smooth;
      await SettingsPersistence().save(a);
      final b = ConnectionStore(engine: _Engine());
      await SettingsPersistence().restore(b);
      expect(b.animationStyle, MotionStyle.smooth);
    });

    test('a corrupt value (string or not) falls back to Dynamic', () async {
      for (final bad in <Object>['garbage', 'Dynamic', '', 7, true]) {
        SharedPreferences.setMockInitialValues({
          SettingsKeys.motionStyle: bad,
          SettingsKeys.routingRegion: 'tm',
        });
        final s = ConnectionStore(engine: _Engine());
        await SettingsPersistence().restore(s);
        expect(s.animationStyle, MotionStyle.dynamic, reason: '$bad');
        expect(s.routingRegion, 'tm', reason: 'the rest still restores');
      }
    });
  });

  group('combined names', () {
    for (final style in [ProtocolPickerStyle.tiles, ProtocolPickerStyle.gallery]) {
      testWidgets('tow / wot / pow / wop are lowercase (${style.name})', (
        tester,
      ) async {
        _phone(tester);
        final store = _offStore()..setProtocolPickerStyle(style);
        final controller = ProtocolSheetController();
        await tester.pumpWidget(_booth(ProtocolSheetHost(
          controller: controller,
          store: store,
          mainContent: const SizedBox.expand(),
        )));
        await tester.pumpAndSettle();
        controller.open();
        await tester.pump();
        await tester.pumpAndSettle();
        Finder inSheet(String l) => find.descendant(
          of: find.byKey(const ValueKey('proto-sheet-panel')),
          matching: find.text(l),
        );
        for (final l in ['tow', 'wot', 'pow', 'wop']) {
          expect(inSheet(l), findsOneWidget, reason: l);
          expect(inSheet(l.toUpperCase()), findsNothing);
          expect(inSheet(l.toUpperCase().split('').join(' ')), findsNothing);
        }
      });
    }
  });

  testWidgets('accent reset button is gone', (tester) async {
    _phone(tester, h: 2400);
    final store = _offStore()..setAccent(const AethAccent.preset(AccentPreset.rose));
    await tester.pumpWidget(_booth(AppearanceSettingsPage(store: store)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('accent-reset')), findsNothing);
    for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
      expect(
        () => (AppStrings.forLocale(l) as dynamic).accentReset,
        throwsA(anything),
        reason: 'the accentReset string is retired ($l)',
      );
    }
  });

  testWidgets('Look 2 timer is white on a light custom accent', (tester) async {
    _phone(tester);
    AethThemeSync.palette = AethPal.night;
    final engine = _Engine();
    final store = _offStore(engine)
      ..setHomeLook(HomeLook.two)
      ..setAccent(const AethAccent.custom(Color(0xFFFDE68A)));
    await tester.pumpWidget(_booth(HomeScreen(store: store), locale: 'en'));
    await tester.pump();
    unawaited(store.connect());
    await tester.pump();
    engine.emit(const EngineStateChanged(VpnState.connecting));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    engine.emit(const EngineStateChanged(VpnState.connected));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final timer = find.byKey(const ValueKey('look2-connection-timer'));
    expect(timer, findsOneWidget);
    for (final k in ['timer-minutes', 'timer-seconds']) {
      final t = tester.widget<Text>(find.byKey(ValueKey(k)));
      // White ink (the seconds ride a softer alpha by design), never the
      // accent's on-accent colour.
      final c = t.style!.color!;
      expect((c.r, c.g, c.b), (1.0, 1.0, 1.0), reason: k);
      expect(c.a, greaterThan(0.8), reason: k);
    }
    await store.disconnect();
    await tester.pump(const Duration(seconds: 1));
  });

  group('routing audit', () {
    // Round 28: the three modes that bypassed Aether's router in round 27
    // (Lantern, Psiphon only, AETHER -> PSIPHON) are routed now, so the
    // area applies to every protocol (details in round28_test.dart).
    test('routingAreaAppliesTo: every protocol honours the routing area', () {
      for (final p in ProtocolId.values) {
        expect(routingAreaAppliesTo(p), isTrue, reason: p.name);
      }
      expect(countryRoutesFilePath('/f', 'ru'), '/f/aether/routes-ru.txt');
    });

    // (tk needs the app's private Turkmen Material seam; the widget runs
    // in the four Global* locales.)
    for (final locale in ['fa', 'en', 'ru', 'zh']) {
      testWidgets('Routing page carries no bypass note ($locale)', (
        tester,
      ) async {
        _phone(tester, h: 2000);
        final store = _offStore()..selectProtocol(ProtocolId.lantern);
        await tester.pumpWidget(
          _booth(RoutingSettingsPage(store: store), locale: locale),
        );
        await tester.pumpAndSettle();
        final s = AppStrings.forLocale(locale);
        // the area description is still there, and it is the only info
        // text under the area pills for Lantern and Masque alike
        expect(find.text(s.routingAreaDesc), findsOneWidget);
        final lanternInfo = find.byType(SettingInfoText).evaluate().length;
        expect(tester.takeException(), isNull);

        store.selectProtocol(ProtocolId.masque);
        await tester.pumpAndSettle();
        expect(find.byType(SettingInfoText).evaluate().length, lanternInfo);
        store.selectProtocol(ProtocolId.psiphonOnly);
        await tester.pumpAndSettle();
        expect(find.byType(SettingInfoText).evaluate().length, lanternInfo);
      });
    }
  });

  testWidgets('map flag cache: a code without an asset resolves to null', (
    tester,
  ) async {
    MapFlagCache.clear();
    final (missing, de) = (await tester.runAsync(() async {
      final m = await MapFlagCache.load('zz');
      final d = await MapFlagCache.load('de');
      return (m, d);
    }))!;
    expect(missing, isNull);
    expect(de, isNotNull);
    expect(AppAssets.flag('de'), endsWith('/de.png'));
    // A cached hit is the same future (no re-decode).
    expect(identical(MapFlagCache.load('zz'), MapFlagCache.load('zz')), isTrue);
    de!.dispose();
    MapFlagCache.clear();
  });

  testWidgets('home look tiles sit side by side, not full width', (
    tester,
  ) async {
    _phone(tester, h: 2400);
    final store = _offStore();
    await tester.pumpWidget(_booth(AppearanceSettingsPage(store: store)));
    await tester.pumpAndSettle();
    Finder tiles(String keyId) => find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith('preview-$keyId-');
    });
    final look = tiles('home-look');
    final theme = tiles('theme-pick');
    expect(look, findsNWidgets(2));
    expect(theme, findsNWidgets(3));
    Rect span(Finder f) {
      final rects = [for (final e in f.evaluate()) tester.getRect(find.byWidget(e.widget))];
      return rects.reduce((a, b) => a.expandToInclude(b));
    }

    final card = tester.getRect(find.byKey(const ValueKey('preview-picker-home-look')));
    final lookSpan = span(look);
    final themeSpan = span(theme);
    // Same tile size as the three-tile picker…
    final a = tester.getSize(find.byWidget(look.evaluate().first.widget));
    final b = tester.getSize(find.byWidget(theme.evaluate().first.widget));
    expect(a.width, closeTo(b.width, 0.5));
    // …but the pair is narrower than the card's content and centred.
    expect(lookSpan.width, lessThan(themeSpan.width * 0.8));
    expect(lookSpan.center.dx, closeTo(card.center.dx, 1.0));
  });

  group('button-mode chevron', () {
    Future<(String, Size)> chevron(
      WidgetTester tester,
      ProtocolPickerStyle style,
    ) async {
      final store = _offStore()..setProtocolPickerStyle(style);
      await tester.pumpWidget(_booth(HomeScreen(store: store)));
      await tester.pumpAndSettle();
      final f = find.byKey(const ValueKey('home-protocol-chevron'));
      expect(f, findsOneWidget, reason: style.name);
      final w = tester.widget<SvgPicture>(f);
      final loader = w.bytesLoader as SvgAssetLoader;
      return (loader.assetName, tester.getSize(f));
    }

    testWidgets('Button uses the same chevron as Compact and Gallery', (
      tester,
    ) async {
      _phone(tester);
      final results = [
        for (final s in ProtocolPickerStyle.values) await chevron(tester, s),
      ];
      for (final (asset, size) in results) {
        expect(asset, AppAssets.iconRight2);
        expect(size, results.first.$2);
      }
      expect(results.map((r) => r.$1), isNot(contains(AppAssets.iconRedo)));
    });
  });

  test('central motion tokens keep the shipped values', () {
    expect(MotionDurations.themeFade, 420);
    expect(MotionDurations.wheelRoulette, 2600);
    expect(MotionDurations.onboardingStep, 560);
    expect(motionDuration(MotionStyle.off, MotionDurations.barGrow), Duration.zero);
  });
}
