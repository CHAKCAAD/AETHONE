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

ShadowHub demoHub({bool enabled = true, bool data = true}) {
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
    );
  if (data) {
    ShadowSample x(String r, String d, MeasurementKind k, int ago,
            {bool ok = true, int? lat}) =>
        ShadowSample(
            routeKey: r,
            destinationId: d,
            kind: k,
            atMs: now - ago * 60000,
            ok: ok,
            failure: ok ? FailureClass.none : FailureClass.timeout,
            validity: const Validity.valid(),
            networkKey: 'n:demo',
            latencyMs: lat);
    final list = <ShadowSample>[];
    for (var i = 0; i < 6; i++) {
      for (final d in ['cf-trace', 'gstatic-204', 'msft-ncsi']) {
        list
          ..add(x('active:psiphonChain', d, MeasurementKind.experience, i * 2,
              ok: i != 3))
          ..add(x('active:psiphonChain', d, MeasurementKind.pathQuality, i * 2,
              lat: 420 + i * 30))
          ..add(x('leg:warp', d, MeasurementKind.experience, i * 2))
          ..add(x('leg:warp', d, MeasurementKind.pathQuality, i * 2,
              lat: 140 + (i % 2) * 20));
      }
    }
    hub.history.addAll(list, nowMs: now);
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

  testWidgets('connection page carries the Shadow entry row', (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 2400 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    await tester.pumpWidget(booth(ConnectionSettingsPage(store: store)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-shadow-mode')), findsOneWidget);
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

  testWidgets('on: current route, verdict, alternatives with reasons',
      (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 3200 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final hub = demoHub();
    final store = ConnectionStore(engine: EngineNotWiredAdapter());
    await tester.pumpWidget(
        booth(ShadowModeSettingsPage(store: store, hub: hub), locale: 'en'));
    await tester.pumpAndSettle();
    final t = AppStrings.forLocale('en');
    expect(find.byKey(const ValueKey('shadow-route-active:psiphonChain')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('shadow-route-leg:warp')), findsOneWidget);
    expect(find.textContaining(t.shadowLimitShared), findsWidgets);
    expect(find.textContaining(t.shadowLimitSidecar), findsOneWidget);
    expect(find.textContaining('Confidence'), findsWidgets);
    expect(find.text(t.shadowSecVerdict), findsOneWidget);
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
}
