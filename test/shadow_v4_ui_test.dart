// Shadow v4 (docs/shadow-mode.md §17) — the Shadow page with the separate
// probe engine: the opt-in (default off), measurement levels in words, the
// probe-engine rows and their note, Tor/Psiphon «not offered in this
// version», in all five locales; optional PNG shots (fa+en, light+dark)
// when SHADOW_SHOTS_DIR is set.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/ahre/preflight.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/connection/shadow/shadow_probe.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/shadow_mode_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shadow_support.dart';
import 'shadow_v4_probe_engine_test.dart' show FakeLauncher;

const _locales = ['fa', 'en', 'ru', 'zh', 'tk'];
const _shot = Key('v4shot');
final _dir = Platform.environment['SHADOW_SHOTS_DIR'];

class _NoProber implements PreflightProber {
  @override
  Future<PreflightProbeResult> probe(
          PreflightTarget t, Duration timeout, bool Function() cancelled) async =>
      PreflightProbeResult(t.kind, ProbeVerdict.reachable, 20);
}

Widget _booth(Widget child, String loc, {bool fonts = false}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: fonts ? ThemeData(fontFamily: 'IRANYekanX') : null,
      locale: Locale(loc),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (c, w) => RepaintBoundary(key: _shot, child: w),
      home: child,
    );

/// A hub that ran one real round with the probe engine (fake host) beside a
/// MASQUE session on Android.
Future<(ShadowHub, FakeEngine, Directory)> _probeHub(WidgetTester t,
    {bool optIn = true}) async {
  late ShadowHub hub;
  late FakeEngine active;
  late Directory tmp;
  await t.runAsync(() async {
    active = await FakeEngine.start();
    tmp = Directory.systemTemp.createTempSync('aethone_v4ui_');
    File('${tmp.path}/h').writeAsStringSync('x');
    File('${tmp.path}/l').writeAsStringSync('x');
    final paths = ProbeEnginePaths(
        host: '${tmp.path}/h',
        library: '${tmp.path}/l',
        stateDir: '${tmp.path}/probe',
        gateSupported: true);
    final session = ShadowSessionSnapshot(
      connected: true,
      modeId: ProtocolId.masque,
      activePort: active.port,
      portOffset: 0,
      connectionMode: ConnectionMode.tunnel,
      generation: 1,
      tunnelSession: 1,
      android: true,
    );
    hub = ShadowHub(
      kv: MemoryShadowKv(),
      autoSchedule: false,
      persistPrefs: false,
      probeTimeout: const Duration(seconds: 2),
      probeEngine: ProbeEngine(launcher: FakeLauncher('ok').call),
      probePaths: () async => paths,
      wireProbe: ShadowWireProbe(prober: _NoProber()),
    )
      ..credentials = (() => null)
      ..bind(
          session: () => session,
          environment: () async =>
              const ShadowEnvironment(networkKey: 'n:demo'));
    await hub.setEnabled(true);
    if (optIn) await hub.setProbeOptIn(true);
    await hub.runRoundNow();
  });
  return (hub, active, tmp);
}

Future<void> _cleanup(WidgetTester t, ShadowHub hub, FakeEngine a, Directory d) =>
    t.runAsync(() async {
      await hub.setEnabled(false);
      await a.close();
      try {
        d.deleteSync(recursive: true);
      } catch (_) {}
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    for (final ch in ['aethone/engine', 'aethone/protection', 'aethone/shield']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (c) async => null);
    }
  });

  test('every v4 string resolves in every locale; levels are distinct', () {
    for (final code in _locales) {
      final t = AppStrings.forLocale(code);
      expect(t.shadowV4Complete, isTrue, reason: code);
      final levels = {
        t.shadowLvlActive,
        t.shadowLvlEndToEnd,
        t.shadowLvlLeg,
        t.shadowLvlHealth,
        t.shadowLvlTunnelOnly,
        t.shadowLvlNotUp,
        t.shadowLvlNotYet,
      };
      expect(levels.length, 7, reason: '$code: levels never read alike');
      expect(t.shadowLastMeasured(7), contains('7'));
      expect(t.shadowRouteProbe('X'), contains('X'));
      expect(t.shadowProbeOptInDesc, contains('MASQUE'));
    }
  });

  for (final loc in _locales) {
    testWidgets('[$loc] probe rows, level words, opt-in, Tor/Psiphon reason',
        (tester) async {
      tester.view.physicalSize = const Size(402 * 3, 5200 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final (hub, active, tmp) = await _probeHub(tester);
      final t = AppStrings.forLocale(loc);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      await tester.pumpWidget(
          _booth(ShadowModeSettingsPage(store: store, hub: hub), loc));
      await tester.pump(const Duration(milliseconds: 300));
      // tk: Flutter's own Material delegates warn (the app falls back for
      // them); any other exception (overflow, missing key) fails.
      final ex = tester.takeException();
      expect(ex == null || '$ex'.contains('is not supported by all of its'),
          isTrue,
          reason: '$ex');
      expect(find.byKey(const ValueKey('toggle-shadow-probe-engine')),
          findsOneWidget);
      // exactly one protocol was measured this round, end to end
      expect(hub.engineResults.length, 1);
      expect(find.textContaining(t.shadowLvlEndToEnd), findsWidgets);
      expect(find.textContaining(t.shadowProbeNote), findsWidgets);
      // the others are listed as «not measured yet», not as failures
      expect(find.textContaining(t.shadowLvlNotYet), findsWidgets);
      expect(find.textContaining(t.shadowLimitTorOptIn), findsWidgets);
      expect(find.textContaining(t.shadowLvlTunnelOnly), findsNothing);
      await _cleanup(tester, hub, active, tmp);
    });
  }

  testWidgets('opt-in is OFF by default and the toggle drives the hub',
      (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 5200 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final (hub, active, tmp) = await _probeHub(tester, optIn: false);
    expect(hub.probeOptIn, isFalse);
    expect(hub.engineResults, isEmpty);
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    await tester.pumpWidget(
        _booth(ShadowModeSettingsPage(store: store, hub: hub), 'en'));
    await tester.pump(const Duration(milliseconds: 300));
    final t = AppStrings.forLocale('en');
    expect(find.textContaining(t.shadowLimitOptIn), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('toggle-shadow-probe-engine')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(hub.probeOptIn, isTrue);
    await _cleanup(tester, hub, active, tmp);
  });

  testWidgets('levelText: tunnel-up and not-up are never shown as success',
      (tester) async {
    final t = AppStrings.forLocale('en');
    const x = ShadowTarget(
      route: ShadowRouteId('probe:warp:wireguard', protocol: ProtocolId.wireguard),
      category: ShadowCategory.independent,
      method: ShadowProbeMethod.engine,
      tile: ProtocolId.wireguard,
    );
    const e = ShadowAdvisoryEntry(
        target: x,
        score: null,
        status: ShadowRouteStatus.unknown,
        anomaly: RouteAnomaly.none);
    expect(levelText(t, e, null), t.shadowLvlNotYet);
    expect(x.ceiling, MeasurementLevel.endToEnd);
  });

  testWidgets('v4 shots (fa+en, light+dark) when SHADOW_SHOTS_DIR is set',
      (tester) async {
    if (_dir == null) return;
    Directory(_dir!).createSync(recursive: true);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addTearDown(() {
      AethThemeSync.palette = AethPal.night;
      AethThemeSync.light = false;
    });
    await tester.runAsync(() async {
      for (final f in ['Light', 'Regular', 'Medium', 'DemiBold', 'Bold', 'ExtraBold']) {
        final data = await rootBundle.load('design/fonts/IRANYekanX-$f.ttf');
        await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
      }
    });
    final (hub, active, tmp) = await _probeHub(tester);
    for (final loc in ['fa', 'en']) {
      for (final light in [false, true]) {
        AethThemeSync.palette = light ? AethPal.light : AethPal.night;
        AethThemeSync.light = light;
        tester.view.physicalSize = const Size(402, 3000);
        final store = ConnectionStore(engine: EngineNotWiredAdapter());
        await tester.pumpWidget(_booth(
            ShadowModeSettingsPage(
                key: ValueKey('$loc$light'), store: store, hub: hub),
            loc,
            fonts: true));
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.runAsync(() async {
          final b =
              tester.renderObject(find.byKey(_shot)) as RenderRepaintBoundary;
          final img = await b.toImage(pixelRatio: 1.0);
          final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
          await File('$_dir/shadow_v4_${light ? 'light' : 'dark'}_$loc.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
        });
      }
    }
    await _cleanup(tester, hub, active, tmp);
  });
}
