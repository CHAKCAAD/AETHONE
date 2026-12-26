// Shadow Mode — the settings page, the connection-page entry row and the
// strings in every language. Unknown is shown as unknown; unavailable
// routes carry their reason; the toggle drives the hub.
import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/features/settings/connection_page.dart';
import 'package:aethone/features/settings/shadow_mode_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Widget booth(Widget child, {String locale = 'fa'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

ShadowHub demoHub(
    {bool enabled = true,
    bool data = true,
    List<Map<String, Object?>> decisions = const []}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final hub = ShadowHub(
      kv: MemoryShadowKv(), autoSchedule: false, persistPrefs: false)
    ..bind(
      session: () => const ShadowSessionSnapshot(
        connected: true,
        modeId: ProtocolId.psiphonChain,
        activePort: 1821,
        portOffset: 0,
        connectionMode: ConnectionMode.tunnel,
        generation: 1,
        tunnelSession: 1,
        android: true,
      ),
      failoverDecisions: () => decisions,
    );
  if (data) {
    ShadowSample x(String r, String d, MeasurementKind k, int ago,
            {bool ok = true, int? lat, int? round}) =>
        ShadowSample(
            routeKey: r,
            destinationId: d,
            kind: k,
            atMs: now - ago * 60000,
            ok: ok,
            failure: ok ? FailureClass.none : FailureClass.timeout,
            validity: const Validity.valid(),
            networkKey: 'n:demo',
            latencyMs: lat,
            round: round);
    final list = <ShadowSample>[];
    // v2: 12 rounds over ~2 h (rounds pair the two routes; the chart and
    // the trend read them).
    for (var i = 0; i < 12; i++) {
      final ago = i * 10;
      final round = 100 - i;
      for (final d in ['cf-trace', 'gstatic-204', 'msft-ncsi']) {
        list
          ..add(x('active:psiphonChain', d, MeasurementKind.experience, ago,
              ok: i != 3, round: round))
          ..add(x('active:psiphonChain', d, MeasurementKind.pathQuality, ago,
              lat: 420 + (11 - i) * 25 + (i % 3) * 15, round: round))
          ..add(x('leg:warp', d, MeasurementKind.experience, ago,
              round: round))
          ..add(x('leg:warp', d, MeasurementKind.pathQuality, ago,
              lat: 140 + (i % 2) * 20, round: round));
      }
    }
    hub.history.addAll(list, nowMs: now);
    for (var i = 0; i < 20; i++) {
      hub.history.memory.observe('n:demo', 'active:psiphonChain',
          okShare: i % 7 == 0 ? 0 : 1, latencyMs: 460, nowMs: now - i * 3600000);
      hub.history.memory.observe('n:demo', 'leg:warp',
          okShare: 1, latencyMs: 150, nowMs: now - i * 3600000);
    }
  }
  if (enabled) hub.setEnabled(true);
  hub.debugSetNetworkKey('n:demo');
  return hub;
}

void main() {
  test('every Shadow string resolves in every locale', () {
    for (final code in ['fa', 'en', 'ru', 'zh', 'tk']) {
      final t = AppStrings.forLocale(code);
      expect(t.shadowComplete, isTrue, reason: code);
      expect(t.shadowRec('X', 12, 80), allOf(contains('X'), contains('12')));
      expect(t.shadowQuality(70), contains('70'));
    }
    expect(AppStrings.forLocale('fa').shadowTitle, 'حالت سایه');
  });

  // 2026-12: Shadow is withdrawn from the default build (shadow_release
  // .dart) — the row exists only with --dart-define=AETHONE_SHADOW_UI=true.
  // shadow_withdrawn_test.dart asserts its absence in every locale.
  testWidgets('connection page carries the Shadow entry row only when the '
      'build re-enables Shadow', (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 2400 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    await tester.pumpWidget(booth(ConnectionSettingsPage(store: store)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-shadow-mode')),
        ShadowRelease.enabled ? findsOneWidget : findsNothing);
  });

  testWidgets('off: only the toggle, the status and the privacy promise',
      (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 2000 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final hub = demoHub(enabled: false, data: false);
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    await tester.pumpWidget(
        booth(ShadowModeSettingsPage(store: store, hub: hub)));
    await tester.pumpAndSettle();
    final t = AppStrings.forLocale('fa');
    expect(find.text(t.shadowPrivacy), findsOneWidget);
    expect(find.text(t.shadowSecAlternatives), findsNothing);
    expect(find.text(t.shadowPauseDisabled), findsOneWidget);
  });

  testWidgets('docs §16: «why Auto switched» — one honest, private line',
      (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 3200 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    final t = AppStrings.forLocale('fa');
    // No decision this session → nothing shown.
    await tester.pumpWidget(booth(
        ShadowModeSettingsPage(store: store, hub: demoHub(data: false))));
    await tester.pumpAndSettle();
    expect(find.textContaining(t.shadowWhyTitle), findsNothing);
    final hub = demoHub(data: false, decisions: [
      {
        'attribution': 'sharedDependency',
        'chosen': 'r1:lantern:alone:none',
        'notes': {
          'r1:psiphon:chain:h3': ['sharedDependency'],
        },
        'evidence': true,
      },
    ]);
    await tester.pumpWidget(
        booth(ShadowModeSettingsPage(store: store, hub: hub)));
    await tester.pumpAndSettle();
    final line = find.text('${t.shadowWhyTitle}\n${t.shadowWhySharedPart}');
    expect(line, findsOneWidget);
    // Privacy: no route key or other identifier reaches the screen.
    expect(find.textContaining('r1:'), findsNothing);
  });

  testWidgets('on: current route, verdict, alternatives with reasons',
      (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 4800 * 3); // v4: taller page
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final hub = demoHub();
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    await tester.pumpWidget(
        booth(ShadowModeSettingsPage(store: store, hub: hub), locale: 'en'));
    await tester.pumpAndSettle();
    final t = AppStrings.forLocale('en');
    // v2: the summary answers «stable? trend? cause? how sure?» first.
    expect(find.byKey(const ValueKey('shadow-summary')), findsOneWidget);
    expect(find.byKey(const ValueKey('shadow-sparkline')), findsOneWidget);
    expect(find.textContaining(t.shadowTrendDegrading(1).split('—').first),
        findsWidgets);
    expect(find.byKey(const ValueKey('shadow-route-leg:warp')), findsOneWidget);
    // v4 (§17.6): Tor needs an isolated engine AND informed consent.
    expect(find.textContaining(t.shadowLimitTorOptIn), findsWidgets);
    expect(find.textContaining(t.shadowLimitSidecar), findsOneWidget);
    expect(find.textContaining('Confidence'), findsWidgets);
    expect(find.text(t.shadowSecVerdict), findsOneWidget);
    expect(find.byKey(const ValueKey('shadow-network-memory')), findsOneWidget);
    // numbers stay behind «technical details»
    expect(find.byKey(const ValueKey('shadow-route-detail-active:psiphonChain')),
        findsNothing);
    await tester.tap(find.byKey(const ValueKey('nav-shadow-advanced')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('shadow-route-detail-active:psiphonChain')),
        findsOneWidget);
    expect(find.textContaining('setup'), findsNothing); // no connect samples
    expect(find.text(t.shadowPhaseNote), findsOneWidget);
    // the active route is Psiphon (not Tor) and WARP is clearly faster, but
    // the hysteresis needs several rounds over minutes: no recommendation
    // from one snapshot.
    expect(hub.advisory.recommendation, isNull);
  });

  testWidgets('toggle drives the hub', (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 2000 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final hub = demoHub(enabled: false, data: false);
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    await tester.pumpWidget(
        booth(ShadowModeSettingsPage(store: store, hub: hub)));
    await tester.pumpAndSettle();
    expect(hub.enabled, isFalse);
    await tester.tap(find.byKey(const ValueKey('toggle-shadow-enabled')));
    await tester.pumpAndSettle();
    expect(hub.enabled, isTrue);
    await hub.setEnabled(false);
  });

  testWidgets('Auto-feed toggle drives the hub (v2)', (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 3200 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final hub = demoHub();
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    await tester.pumpWidget(
        booth(ShadowModeSettingsPage(store: store, hub: hub)));
    await tester.pumpAndSettle();
    expect(hub.autoFeedEnabled, isTrue);
    await tester.tap(find.byKey(const ValueKey('toggle-shadow-autofeed')));
    await tester.pumpAndSettle();
    expect(hub.autoFeedEnabled, isFalse);
    expect(hub.autoFeedActive(flag: true), isFalse);
    await hub.setEnabled(false);
  });

  testWidgets('v3 self-test: copies a privacy-safe report, says the result',
      (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 3200 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final hub = demoHub(enabled: false, data: false);
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    await tester.pumpWidget(
        booth(ShadowModeSettingsPage(store: store, hub: hub), locale: 'en'));
    await tester.pumpAndSettle();
    final btn = find.byKey(const ValueKey('action-shadow-selftest'));
    await tester.ensureVisible(btn);
    await tester.pumpAndSettle();
    await tester.tap(btn);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(copied, contains('auto-feed-gate'));
    expect(copied, contains('pass'));
    final t = AppStrings.forLocale('en');
    // No private directory in tests → storage warns (memory only).
    expect(find.text(t.shadowSelfTestWarn), findsOneWidget);
  });
}
