/// v4.22 — the settings sub-pages test: every page renders its real
/// controls, every control commits to the store / CoreSettings, the
/// coreArgs folding maps the pinned CLI surface exactly, and the
/// persistence round-trips the new layers.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/connection/transport_modes.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/connection_page.dart';
import 'package:aethone/features/settings/core_page.dart';
import 'package:aethone/features/settings/general_page.dart';
import 'package:aethone/core/app_meta.dart';
import 'package:aethone/features/settings/language_page.dart';
import 'package:aethone/features/settings/lantern_page.dart';
import 'package:aethone/features/settings/psiphon_page.dart';
import 'package:aethone/features/settings/routing_page.dart';
import 'package:aethone/features/settings/security_page.dart';
import 'package:aethone/features/settings/settings_controls.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/settings/telegram_proxy_row.dart';
import 'package:aethone/features/settings/tor_page.dart';

Widget _booth(Widget child) => MaterialApp(
      locale: const Locale('fa'),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

Future<void> _useReferenceSurface(WidgetTester tester) async {
  tester.view.physicalSize = const Size(402 * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

ConnectionStore makeStore() =>
    ConnectionStore(engine: EngineNotWiredAdapter());

void main() {
  group('routing page', () {
    testWidgets('renders and commits the area + the route lists', (
      tester,
    ) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(RoutingSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // The area pills — the real Persian country names + None.
      expect(find.text('ایران'), findsOneWidget);
      expect(find.text('هیچ‌کدام'), findsOneWidget);
      expect(store.routingRegion, 'ir'); // untouched default

      // Tap «هیچ‌کدام» → the store's null (= None) and the label holds.
      await tester.tap(find.text('هیچ‌کدام'));
      await tester.pumpAndSettle();
      expect(store.routingRegion, isNull);

      // The expert lists exist and commit into CoreSettings.
      await tester.enterText(
        find.byKey(const ValueKey('field-route-block')),
        'ads.example.com',
      );
      await tester.pumpAndSettle();
      expect(store.coreSettings.routeBlock, 'ads.example.com');
    });
  });

  group('general page', () {
    testWidgets('renders the real version row', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(GeneralSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // v1.0.0 (round 18): the version row shows the REAL number
      // («در قسمت تنظیمات عمومی نسخه برنامه رو بنویس طبیعتا نسخه 1.0.0
      // باید باشه»); the repo / Telegram / Instagram link rows are back
      // from the beta-window drop (this round's decree).
      expect(find.byKey(const ValueKey('nav-app-version')), findsOneWidget);
      expect(find.text(appVersion), findsOneWidget); // == '1.0.1' (fa)
      expect(find.byKey(const ValueKey('nav-repository')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-telegram')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-instagram')), findsOneWidget);
    });
  });

  group('connection page', () {
    testWidgets('segments + the core entry row (v4.40: the protocol-mode '
        'section is REMOVED by decree)', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(ConnectionSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // r33 — the factory default is the VPN tunnel; flip to proxy and
      // back.
      expect(store.connectionMode, ConnectionMode.tunnel);
      await tester.tap(find.byKey(const ValueKey('conn-mode-proxy')));
      await tester.pumpAndSettle();
      expect(store.connectionMode, ConnectionMode.proxy);
      await tester.tap(find.byKey(const ValueKey('conn-mode-tunnel')));
      await tester.pumpAndSettle();
      expect(store.connectionMode, ConnectionMode.tunnel);

      // v4.40 (owner round 15: «حالت پروتکل در تنظیمات اتصال برنامه رو
      // کلا حذف کن») — the AUTO/SMART pills are GONE.
      expect(find.text('اسمارت'), findsNothing);
      expect(find.text('حالت پروتکل'), findsNothing);

      // v1.1.0 — the Aether core entry, IP version and upstream proxy
      // left this page (they live on the Aether Core page now); Kill
      // Switch joined it.
      expect(find.byKey(const ValueKey('nav-core-entry')), findsNothing);
      expect(find.byKey(const ValueKey('pill-ip-version-IPv6')), findsNothing);
      expect(find.byKey(const ValueKey('field-upstream')), findsNothing);
      expect(find.byKey(const ValueKey('toggle-kill-switch')), findsOneWidget);
    });

    // -----------------------------------------------------------------
    // v2.1.0 (the owner's decree): the «سرعت اسکن» (scan speed) section
    // moved BACK to the ProtocolPage (it replaced the retired Firefox
    // card there) — the connection page carries the mode / IP version /
    // upstream / core-entry sections only. The stored level keeps
    // applying wherever the pills render (the protocol page suite covers
    // the interaction itself).
    // -----------------------------------------------------------------
    testWidgets('v2.1.0: the scan speed section is gone from the '
        'connection page (it lives on the protocol page again)',
        (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(ConnectionSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // The section heading and the pills are NOT on this page anymore.
      expect(find.text('سرعت اسکن'), findsNothing);
      expect(find.byKey(const ValueKey('proto-pill-1')), findsNothing);
      expect(find.byKey(const ValueKey('proto-pill-5')), findsNothing);

      // The stored value is untouched by the move back.
      store.setScanSpeed(3);
      expect(store.scanSpeed, 3);
    });

  });

  group('core page', () {
    testWidgets('v1.0.2: the scan speed pills default to turbo and commit; '
        'the Telegram row targets the Aether listener', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      expect(store.scanSpeed, 5); // turbo, the owner's default
      await tester.pumpWidget(_booth(CoreSettingsPage(store: store)));
      await tester.pumpAndSettle();

      final balanced = find.byKey(
        const ValueKey('pill-scan-speed-متعادل'),
      );
      await tester.ensureVisible(balanced);
      await tester.tap(balanced);
      await tester.pumpAndSettle();
      expect(store.scanSpeed, 4);

      expect(find.byKey(const ValueKey('nav-aether-telegram')), findsOneWidget);
      expect(
        TelegramProxyRow.uriFor(TransportModes.byId(ProtocolId.masque))
            .toString(),
        'tg://socks?server=127.0.0.1&port=1819',
      );
    });

    testWidgets('fragment presets commit; custom reveals its fields', (
      tester,
    ) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(CoreSettingsPage(store: store)));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('pill-fragment-متعادل')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pill-fragment-استاندارد')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('pill-fragment-تهاجمی')),
          findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('pill-fragment-متعادل')));
      await tester.pumpAndSettle();
      expect(store.coreSettings.fragmentPreset, FragmentPreset.balanced);

      await tester.tap(find.byKey(const ValueKey('pill-fragment-سفارشی')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('field-frag-size')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('field-frag-size')),
        '25-60',
      );
      await tester.pumpAndSettle();
      expect(store.coreSettings.fragmentSize, '25-60');
    });

    // v1.1 (SNI round) — the simple view shows ONLY the few impactful
    // settings; everything else waits behind the expert toggle.
    testWidgets('v1.1: the non-expert view shows only the simple settings',
        (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      expect(store.coreSettings.expertRevealed, isFalse);
      await tester.pumpWidget(_booth(CoreSettingsPage(store: store)));
      await tester.pumpAndSettle();

      const simple = [
        'nav-masque-sni',
        'pill-scan-speed-توربو',
        'pill-scan-reuse-استفاده از نتیجهٔ قبلی',
        'pill-scan-reuse-اسکن تازه',
        'toggle-h2-transport',
        'pill-fragment-خاموش',
        'nav-aether-telegram',
        'toggle-expert',
      ];
      const expert = [
        'pill-ip-version-IPv4',
        'field-manual-peer',
        'field-upstream',
        'toggle-quic-v2',
        'pill-noize-متعادل',
        'toggle-tls-verify',
        'pill-ech-mode-خاموش',
        'pill-log-level-اطلاعات',
      ];
      for (final k in simple) {
        expect(find.byKey(ValueKey(k), skipOffstage: false), findsOneWidget,
            reason: k);
      }
      for (final k in expert) {
        expect(find.byKey(ValueKey(k), skipOffstage: false), findsNothing,
            reason: k);
      }
      // The retired knobs are gone for good.
      for (final k in const [
        'toggle-tls-custom',
        'step-plus-keepalive',
        'pill-perf-خودکار',
        'field-ech-domain',
        'field-masque-sni',
      ]) {
        expect(find.byKey(ValueKey(k), skipOffstage: false), findsNothing,
            reason: k);
      }
      // The SNI row shows the app default.
      expect(find.text('chatgpt.com'), findsOneWidget);

      // Scan reuse commits.
      final fresh = find.byKey(const ValueKey('pill-scan-reuse-اسکن تازه'));
      await tester.ensureVisible(fresh);
      await tester.pumpAndSettle();
      await tester.tap(fresh);
      await tester.pumpAndSettle();
      expect(store.coreSettings.reuseLastScan, isFalse);

      // Pro mode — the toggle reveals the Pro HUB (no long list any more):
      // the category rows; the controls live on the category pages.
      await tester.ensureVisible(find.byKey(const ValueKey('toggle-expert')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toggle-expert')));
      await tester.pumpAndSettle();
      for (final k in const [
        'pro-hub',
        'nav-pro-net',
        'nav-pro-hops',
        'nav-pro-masque',
        'nav-pro-tls',
        'nav-pro-zt',
        'nav-pro-api',
        'nav-pro-perf',
        'nav-pro-diag',
        'nav-pro-managed',
      ]) {
        expect(find.byKey(ValueKey(k), skipOffstage: false), findsOneWidget,
            reason: k);
      }
      for (final k in expert) {
        expect(find.byKey(ValueKey(k), skipOffstage: false), findsNothing,
            reason: k);
      }

      Future<void> open(String nav) async {
        await tester.ensureVisible(find.byKey(ValueKey(nav)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey(nav)));
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pumpAndSettle();
      }

      // Every former expert control is on its category page.
      await open('nav-pro-net');
      for (final k in const [
        'pill-ip-version-IPv4',
        'field-manual-peer',
        'field-upstream',
      ]) {
        expect(find.byKey(ValueKey(k), skipOffstage: false), findsOneWidget,
            reason: k);
      }
      final peer = find.byKey(const ValueKey('field-manual-peer'));
      await tester.ensureVisible(peer);
      await tester.pumpAndSettle();
      await tester.enterText(peer, '162.159.198.2:443');
      await tester.pumpAndSettle();
      await back();

      // QUIC v2 sits under HTTP/3 and stays visible (with a scope note)
      // whatever the transport.
      await open('nav-pro-masque');
      expect(find.byKey(const ValueKey('toggle-quic-v2'), skipOffstage: false),
          findsOneWidget);
      expect(find.byKey(const ValueKey('pill-noize-متعادل'), skipOffstage: false),
          findsOneWidget);
      await back();

      await open('nav-pro-tls');
      expect(find.byKey(const ValueKey('toggle-tls-verify'), skipOffstage: false),
          findsOneWidget);
      expect(find.byKey(const ValueKey('pill-ech-mode-خاموش'), skipOffstage: false),
          findsOneWidget);
      // The v1.1 «fuller Chrome» switch is a preset of the TLS lab now.
      await open('nav-pro-tlsLab');
      await open('tls-preset-fullerChrome');
      expect(store.coreSettings.chromeFingerprint, isTrue);
      await back();
      await back();

      await open('nav-pro-diag');
      expect(find.byKey(const ValueKey('pill-log-level-اطلاعات'), skipOffstage: false),
          findsOneWidget);
      await back();

      expect(store.coreSettings.manualPeer, '162.159.198.2:443');
    });
  });

  group('language page', () {
    testWidgets('the override commits and system restores null', (
      tester,
    ) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(LanguageSettingsPage(store: store)));
      await tester.pumpAndSettle();

      expect(store.appLocale, 'fa'); // r33 — the factory default
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(store.appLocale, 'en');

      await tester.tap(find.text('همراه سیستم'));
      await tester.pumpAndSettle();
      expect(store.appLocale, isNull);
    });
  });

  group('appearance page', () {
    testWidgets('home look, motion, patterns switch', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(AppearanceSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // Redesign: the accent picker sits above the look cards now, so
      // the look section may start below the fold.
      await tester.ensureVisible(find.text('نمای ۲'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('نمای ۲'));
      await tester.pumpAndSettle();
      expect(store.homeLook, HomeLook.two);

      await tester.ensureVisible(find.text('نرم'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('نرم'));
      await tester.pumpAndSettle();
      expect(store.animationStyle, MotionStyle.smooth);

      // Round 26 — the background-patterns switch is gone.
      expect(find.byKey(const ValueKey('toggle-show-patterns')), findsNothing);

      // v1.1.0 — the language section lives on this page now (the
      // login's flag buttons + the follow-system switch).
      await tester.ensureVisible(find.byKey(const ValueKey('settings-lang-en')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-lang-en')));
      await tester.pumpAndSettle();
      expect(store.appLocale, 'en');
      await tester.ensureVisible(find.byKey(const ValueKey('toggle-lang-system')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toggle-lang-system')));
      await tester.pumpAndSettle();
      expect(store.appLocale, isNull);
    });
  });

  group('security page', () {
    testWidgets('kill switch commits + the core-log row pushes', (
      tester,
    ) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(SecuritySettingsPage(store: store)));
      await tester.pumpAndSettle();

      expect(store.killSwitch, isTrue);
      await tester.tap(find.byKey(const ValueKey('toggle-kill-switch')));
      await tester.pumpAndSettle();
      expect(store.killSwitch, isFalse);

      // Mock the aethone/engine bridge for the core-log reader (the
      // repo's established pattern — an empty capture is the honest
      // state before the first connect).
      TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('aethone/engine'),
            (call) async {
              switch (call.method) {
                case 'readCoreLog':
                  return {'text': '', 'totalBytes': 0};
                case 'clearCoreLog':
                  return null;
              }
              return null;
            },
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
                const MethodChannel('aethone/engine'), null);
      });

      await tester.tap(find.byKey(const ValueKey('nav-core-log')));
      // The core-log page runs a 2 s poll timer — never pumpAndSettle on
      // it (it would chase the periodic frames forever). Drive the route
      // transition + the first refresh with plain pumps instead; the
      // refresh future needs a flush frame after the transition pump.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      // Capture is OFF by default (2026-12-19): the page says so and
      // offers the switch (never a fabricated log).
      expect(find.text('ثبت لاگ خاموش است'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('core-log-capture-toggle')),
        findsOneWidget,
      );
      // Pop it via the page's own back button — dispose cancels the poll
      // timer, then settle safely.
      await tester.tap(find.byKey(const ValueKey('core-log-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('subpage-info')), findsOneWidget);
    });
  });

  group('psiphon page', () {
    testWidgets('the strip + fronting pills commit', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(PsiphonSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // Round 27 — the home screen's own wheel: AUTO first + the egress
      // regions, anchored on AUTO by default.
      final wheel = find.byType(SettingsLocationWheel);
      expect(wheel, findsOneWidget);
      expect(
        tester.widget<SettingsLocationWheel>(wheel).codes.first,
        LocationWheelPolicy.autoCode,
      );
      expect(find.byKey(const ValueKey('location-wheel-name')), findsOneWidget);
      // A drag of one pitch toward the start spins to the NEXT code and
      // commits it (the home wheel's settle-commit path).
      final before = store.psiphonLocation;
      await tester.drag(
        find.descendant(of: wheel, matching: find.byType(PageView)),
        const Offset(-80, 0),
      );
      await tester.pumpAndSettle();
      expect(store.psiphonLocation, isNot(before));
      expect(
        tester.widget<SettingsLocationWheel>(wheel).codes,
        contains(store.psiphonLocation),
      );

      // Fronting: auto → cdn.
      expect(store.coreSettings.psiphonFronting, PsiphonFronting.auto);
      await tester.ensureVisible(find.text('فقط CDN'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('فقط CDN'));
      await tester.pumpAndSettle();
      expect(
        store.coreSettings.psiphonFronting,
        PsiphonFronting.cdn,
      );
    });

    // v4.30 — owner round 6, the sync round: «از همون پرچم کشور ها که
    // در صفحه اصلی استفاده کردیم باید در تنظیمات هم استفاده کنیم».
    testWidgets('the strip mirrors the home wheel\'s LIVE egress set '
        '(round 6 sync)', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      // The network's own AvailableEgressRegions report — what the home
      // wheel offers after it arrives.
      store.applyPsiphonEgressRegions(const ['us', 'de']);
      await tester.pumpWidget(_booth(PsiphonSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // The widget's OWN codes — no lazy-build vacuity: the strip list IS
      // the live set (auto first, sorted), the exact list the home wheel
      // offers for a psiphon-exit mode.
      final strip = tester.widget<SettingsLocationWheel>(find.byType(SettingsLocationWheel));
      expect(strip.codes, const [
        LocationWheelPolicy.autoCode,
        'de',
        'us',
      ]);
      // A seed-only region is honestly GONE until the network offers it.
      expect(strip.codes, isNot(contains('at')));
    });
  });

  group('lantern page', () {
    testWidgets('AUTO only until Lantern reports its countries; then the '
        'live set commits the pick', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(LanternSettingsPage(store: store)));
      await tester.pumpAndSettle();

      SettingsLocationWheel wheel() => tester.widget<SettingsLocationWheel>(
        find.byType(SettingsLocationWheel),
      );
      expect(wheel().codes, const [LocationWheelPolicy.autoCode]);

      // The sidecar's /servers report lands (EngineLanternServers).
      store.applyLanternCountries(['de', 'nl']);
      await tester.pumpAndSettle();
      expect(wheel().codes, contains('de'));
      // The wheel's commit path writes the family pick.
      wheel().onSelect('de');
      await tester.pumpAndSettle();
      expect(store.lanternLocation, 'de');
    });

    testWidgets('the tunnel switches commit; Telegram link targets 1822', (
      tester,
    ) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(LanternSettingsPage(store: store)));
      await tester.pumpAndSettle();

      expect(store.coreSettings.lanternUdp, isTrue);
      expect(store.coreSettings.lanternStrictSocks, isTrue);
      final udp = find.byKey(const ValueKey('toggle-lantern-udp'));
      await tester.ensureVisible(udp);
      await tester.tap(udp);
      await tester.pumpAndSettle();
      expect(store.coreSettings.lanternUdp, isFalse);

      expect(
        LanternSettingsPage.telegramProxyUri.toString(),
        'tg://socks?server=127.0.0.1&port=1822',
      );
    });
  });

  group('tor page', () {
    testWidgets('the exit-country strip + bridges pills commit', (
      tester,
    ) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(TorSettingsPage(store: store)));
      await tester.pumpAndSettle();

      final wheel = find.byType(SettingsLocationWheel);
      expect(wheel, findsOneWidget);
      tester.widget<SettingsLocationWheel>(wheel).onSelect('at');
      await tester.pumpAndSettle();
      expect(store.torLocation, 'at');

      // Bridges: auto → off; the tor log level pills commit too. (v4.31c —
      // the combined-mode base section moved onto this page, so the
      // bridges card now sits further down: bring each pill into view
      // before tapping it.)
      await tester.ensureVisible(
        find.byKey(const ValueKey('pill-bridges-بدون پل')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pill-bridges-بدون پل')));
      await tester.pumpAndSettle();
      expect(store.coreSettings.torBridges, TorBridgePolicy.off);

      await tester.ensureVisible(
        find.byKey(const ValueKey('pill-tor-log-دیباگ')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pill-tor-log-دیباگ')));
      await tester.pumpAndSettle();
      expect(store.coreSettings.torLog, TorLogLevel.debug);
    });

    // v4.30 — owner round 6: the settings tor picker must offer the REAL
    // Tor exit countries (the same live/snapshot list the home wheel
    // offers), never the full flag manifest again.
    testWidgets('the strip offers the REAL exit countries, never the full '
        'manifest (round 6)', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(TorSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // The widget's OWN codes — no lazy-build vacuity: the strip list IS
      // the snapshot (auto first), never the full flag manifest ('ir' has
      // no Tor exit relay — the old strip offered it dishonestly).
      var strip = tester.widget<SettingsLocationWheel>(find.byType(SettingsLocationWheel));
      expect(
        strip.codes,
        const [LocationWheelPolicy.autoCode, ...torExitCountrySnapshot],
      );
      expect(strip.codes, isNot(contains('ir')));

      // The live Onionoo swap mirrors into the strip — same source as the
      // home wheel (round 6 sync).
      store.applyTorExitCountries(const ['de', 'nl']);
      await tester.pumpAndSettle();
      strip = tester.widget<SettingsLocationWheel>(find.byType(SettingsLocationWheel));
      expect(strip.codes, const [
        LocationWheelPolicy.autoCode,
        'de',
        'nl',
      ]);
      // Snapshot-only countries are gone once the LIVE truth lands.
      expect(strip.codes, isNot(contains('jp')));
    });
  });

  group('main settings page routing (v1.1.0 control center)', () {
    Future<void> open(WidgetTester tester, Key key) async {
      await tester.ensureVisible(find.byKey(key));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    Future<void> back(WidgetTester tester) async {
      await tester.ensureVisible(find.byKey(const ValueKey('subpage-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('subpage-back')));
      await tester.pumpAndSettle();
    }

    testWidgets('categories, protocol tiles and the hero open the real '
        'pages', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(SettingsScreen(store: store)));
      await tester.pumpAndSettle();

      await open(tester, const ValueKey('settings-cat-routing'));
      expect(find.text('مسیرهای مستقیم و مسدود'), findsOneWidget);
      await back(tester);

      // Look + language is ONE page now (the language page merged in).
      await open(tester, const ValueKey('settings-cat-look'));
      expect(find.byKey(const ValueKey('pill-motion-استاندارد')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('settings-lang-fa')), findsOneWidget);
      await back(tester);

      // Connection + security is ONE page now.
      await open(tester, const ValueKey('settings-cat-connection'));
      expect(find.byKey(const ValueKey('toggle-kill-switch')), findsOneWidget);
      expect(find.byKey(const ValueKey('conn-mode-tunnel')), findsOneWidget);
      await back(tester);

      await open(tester, const ValueKey('settings-proto-psiphon'));
      expect(find.byType(SettingsLocationWheel), findsOneWidget);
      await back(tester);

      // The Aether Core tile → the core page (v1.1: the SNI row leads).
      await open(tester, const ValueKey('settings-proto-core'));
      expect(find.byKey(const ValueKey('nav-masque-sni')), findsOneWidget);
      await back(tester);

      // Support moved to the general page.
      await open(tester, const ValueKey('settings-cat-general'));
      await tester.ensureVisible(find.byKey(const ValueKey('nav-core-log')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nav-repo-zeptun')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-repo-aether')), findsOneWidget);
    });

    testWidgets('search finds a setting and opens its page', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(SettingsScreen(store: store)));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        'Kill',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-cat-routing')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('settings-hit-Kill Switch')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('toggle-kill-switch')), findsOneWidget);
      await back(tester);

      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        'zzzz-no-such-setting',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-search-empty')),
          findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings-search-clear')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-cat-routing')),
          findsOneWidget);
    });
  });

  group('AetherArguments.coreArgs — the CLI folding', () {
    test('a fresh CoreSettings carries EXACTLY the app defaults '
        '(1.0.5: HTTP/3 masque + balanced noize)', () {
      final args = AetherArguments.coreArgs(
        CoreSettings(),
        ProtocolId.wireguard,
        null,
      );
      // 1.0.5 — MASQUE defaults to HTTP/3 (explicit --h3, never --h2);
      // noize stays «متعادل» (v4.34); everything ELSE stays silent.
      expect(args, isNot(contains('--h2')));
      expect(args, contains('--h3'));
      expect(args, containsAllInOrder(['--noize', 'balanced']));
      // v1.1 — the MASQUE SNI is always explicit (app default chatgpt.com).
      expect(args, containsAllInOrder(['--masque-sni', 'chatgpt.com']));
      expect(args.where((a) => a.startsWith('--')).length, 3,
          reason: 'only --h3 + --noize + --masque-sni ride a fresh object');
    });

    test('the balanced fragment profile folds size + delay', () {
      final c = CoreSettings()..fragmentPreset = FragmentPreset.balanced;
      final args = AetherArguments.coreArgs(c, ProtocolId.masque, null);
      expect(args, containsAllInOrder(['--fragment']));
      expect(
        args,
        containsAllInOrder(['--fragment-size', '40-100']),
      );
      expect(args, containsAllInOrder(['--fragment-delay', '10-20']));
    });

    test('the standard profile is the bare --fragment', () {
      final c = CoreSettings()..fragmentPreset = FragmentPreset.standard;
      final args = AetherArguments.coreArgs(c, ProtocolId.masque, null);
      expect(args, contains('--fragment'));
      expect(args.any((a) => a.startsWith('--fragment-size')), isFalse);
      expect(args.any((a) => a.startsWith('--fragment-delay')), isFalse);
    });

    test('v1.1: the retired fingerprint/perf/keepalive flags never ride',
        () {
      final args = AetherArguments.coreArgs(
        CoreSettings()
          ..tlsVerify = true
          ..chromeFingerprint = true,
        ProtocolId.wireguard,
        ProtocolId.torChain,
      );
      for (final gone in const [
        '--disable-grease',
        '--enable-grease-sigalgs',
        '--enable-ech-grease',
        '--disable-session-ticket',
        '--disable-ocsp-stapling',
        '--disable-sct',
        '--disable-extension-permutation',
        '--tls-groups',
        '--tls-key-shares',
        '--tls-ciphers',
        '--tls13-ciphers',
        '--perf',
        '--keepalive',
        '--ech-domain',
      ]) {
        expect(args, isNot(contains(gone)), reason: gone);
      }
      expect(args, contains('--tls-verify'));
      expect(args, containsAllInOrder(['--tls-alps', 'new']));
    });

    test('transport + engine fold', () {
      final c = CoreSettings()
        ..h2Transport = true
        ..quicV2 = false
        ..noize = NoizeProfile.gfw
        ..logLevel = CoreLogLevel.debug;
      final args = AetherArguments.coreArgs(c, ProtocolId.wireguard, null);
      expect(args, contains('--h2'));
      expect(args, contains('--no-quic-v2'));
      // v2.1.0 — the custom `--dns` flag is retired with the app's DNS
      // feature: the core's built-in resolver serves every tunnel.
      expect(args, isNot(contains('--dns')));
      expect(args, containsAllInOrder(['--noize', 'gfw']));
      expect(args, containsAllInOrder(['--log-level', 'debug']));
    });

    test('psiphon fronting + cdn lists fold only in the psiphon family', () {
      final c = CoreSettings()
        ..psiphonFronting = PsiphonFronting.cdn
        ..cdnSni = 'cdn.example.com'
        ..cdnIps = '104.16.0.1';
      final plain = AetherArguments.coreArgs(c, ProtocolId.wireguard, null);
      expect(plain.contains('--psiphon-mode'), isFalse);
      expect(plain.contains('--psiphon-cdn-sni'), isFalse);

      final family = AetherArguments.coreArgs(
        c,
        ProtocolId.wireguard,
        ProtocolId.psiphonChain,
      );
      expect(family, containsAllInOrder(['--psiphon-mode', 'cdn']));
      expect(
        family,
        containsAllInOrder(['--psiphon-cdn-sni', 'cdn.example.com']),
      );
      expect(
        family,
        containsAllInOrder(['--psiphon-cdn-ips', '104.16.0.1']),
      );
    });

    test('tor bridges off folds only in the tor family', () {
      final c = CoreSettings()..torBridges = TorBridgePolicy.off;
      expect(
        AetherArguments.coreArgs(c, ProtocolId.wireguard, null)
            .contains('--no-tor-bridges'),
        isFalse,
      );
      expect(
        AetherArguments.coreArgs(c, ProtocolId.wireguard, ProtocolId.torOnly)
            .contains('--no-tor-bridges'),
        isTrue,
      );
    });

    test('the routing lists fold as lists', () {
      final c = CoreSettings()
        ..routeBlock = 'ads.example.com'
        ..routeDirect = 'bank.example.com';
      final args = AetherArguments.coreArgs(c, ProtocolId.wireguard, null);
      expect(
        args,
        containsAllInOrder(['--route-block', 'ads.example.com']),
      );
      expect(
        args,
        containsAllInOrder(['--route-direct', 'bank.example.com']),
      );
    });

    test('build() with a null core stays exactly as before', () {
      final withDefault = AetherArguments.build(
        protocol: ProtocolId.wireguard,
        filesDir: '/data',
        nativeLibraryDir: '/data/lib',
      );
      // The WG mapping + listener base — nothing extra (a null core means
      // the CORE's own defaults; the v4.34 app defaults live in
      // CoreSettings, not here).
      expect(withDefault, containsAllInOrder(['--protocol', 'wg']));
      expect(withDefault.contains('--fragment'), isFalse);
      expect(withDefault.contains('--h2'), isFalse);
      expect(withDefault.contains('--noize'), isFalse);
    });
  });

  group('core settings persistence round-trip', () {
    test('save → restore keeps every layer + the language + patterns', () async {
      // The mock store is a singleton: both persistence instances read
      // and write the SAME SharedPreferences view.
      SharedPreferences.setMockInitialValues({});
      final persistence = SettingsPersistence();

      final a = makeStore();
      a.updateCore((c) {
        c.fragmentPreset = FragmentPreset.aggressive;
        c.masqueSni = 'grok.com';
        c.reuseLastScan = false;
        c.manualPeer = '162.159.198.2:443';
        c.chromeFingerprint = true;
        c.tlsVerify = true;
        c.h2Transport = true;
        c.noize = NoizeProfile.gfw;
        c.psiphonFronting = PsiphonFronting.cdn;
        c.cdnSni = 'cdn.example.com';
        c.torBridges = TorBridgePolicy.off;
        c.torLog = TorLogLevel.trace;
        c.routeBlock = 'ads.example.com';
        c.expertRevealed = true;
      });
      a.setAppLocale('en');
      await persistence.save(a);

      final b = makeStore();
      await persistence.restore(b);
      expect(b.coreSettings.fragmentPreset, FragmentPreset.aggressive);
      expect(b.coreSettings.masqueSni, 'grok.com');
      expect(b.coreSettings.reuseLastScan, isFalse);
      expect(b.coreSettings.manualPeer, '162.159.198.2:443');
      expect(b.coreSettings.chromeFingerprint, isTrue);
      expect(b.coreSettings.tlsVerify, isTrue);
      expect(b.coreSettings.h2Transport, isTrue);
      expect(b.coreSettings.noize, NoizeProfile.gfw);
      expect(b.coreSettings.psiphonFronting, PsiphonFronting.cdn);
      expect(b.coreSettings.cdnSni, 'cdn.example.com');
      expect(b.coreSettings.torBridges, TorBridgePolicy.off);
      expect(b.coreSettings.torLog, TorLogLevel.trace);
      expect(b.coreSettings.routeBlock, 'ads.example.com');
      expect(b.coreSettings.expertRevealed, isTrue);
      expect(b.appLocale, 'en');
    });

    test('a malformed blob falls back to the defaults', () async {
      SharedPreferences.setMockInitialValues({
        'aethone.settings.coreSettings': '{not json',
      });
      final persistence = SettingsPersistence();
      final b = makeStore();
      await persistence.restore(b);
      expect(b.coreSettings.fragmentPreset, FragmentPreset.off);
      expect(b.coreSettings.masqueSni, kDefaultMasqueSni);
      expect(b.coreSettings.reuseLastScan, isTrue);
    });
  });

  // v4.31 — owner round 7 («تنظیمات بیشتر»): the new controls commit to
  // the store and render in the pages' own design language.
  group('round 7 — the settings expansion', () {
    testWidgets('tor page: manual bridges policy reveals the lines field',
        (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(TorSettingsPage(store: store)));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('pill-bridges-دستی')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pill-bridges-دستی')));
      await tester.pumpAndSettle();
      expect(store.coreSettings.torBridges, TorBridgePolicy.custom);

      await tester.ensureVisible(
        find.byKey(const ValueKey('field-tor-bridge-lines')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('field-tor-bridge-lines')),
        'obfs4 1.2.3.4:443 cert=abc iat-mode=0',
      );
      await tester.pumpAndSettle();
      expect(
        store.coreSettings.torBridgeLines,
        'obfs4 1.2.3.4:443 cert=abc iat-mode=0',
      );
    });

    testWidgets('psiphon page: the ready-budget stepper commits', (
      tester,
    ) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(PsiphonSettingsPage(store: store)));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('step-plus-psiphon-ready-secs')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('step-plus-psiphon-ready-secs')),
      );
      await tester.pumpAndSettle();
      expect(store.coreSettings.psiphonReadySecs, 181);
    });

    testWidgets('core page: the IP version commits (v1.1.0 — moved here '
        'from the connection page)', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(CoreSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // v4.31c — the leg section is GONE from this page (owner round 8:
      // «قسمت پایه حالت های ترکیبی باید توی زیرمجموعه تنطیمات تور و سایفون
      // قرار بگیره»).
      expect(find.byKey(const ValueKey('pill-aether-leg-ماسک')), findsNothing);

      // v1.1 — the IP version is an expert setting now.
      await tester.ensureVisible(find.byKey(const ValueKey('toggle-expert')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toggle-expert')));
      await tester.pumpAndSettle();
      // Pro mode — the IP version lives on «Network & endpoints».
      await tester.ensureVisible(find.byKey(const ValueKey('nav-pro-net')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-pro-net')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('pill-ip-version-IPv6')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pill-ip-version-IPv6')));
      await tester.pumpAndSettle();
      expect(store.coreSettings.ipVersion, IpVersion.v6);
    });

    // v4.31c — the per-family legs (owner round 8): each family page owns
    // its own base pick, and the two are INDEPENDENT.
    testWidgets('tor page: the family-leg pills commit torLegProtocol only',
        (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(TorSettingsPage(store: store)));
      await tester.pumpAndSettle();

      expect(
        store.coreSettings.torLegProtocol,
        AetherLegProtocol.masque,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('pill-tor-leg-گول')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pill-tor-leg-گول')));
      await tester.pumpAndSettle();
      expect(store.coreSettings.torLegProtocol, AetherLegProtocol.gool);
      // The OTHER family's leg is untouched — per family, not shared.
      expect(
        store.coreSettings.psiphonLegProtocol,
        AetherLegProtocol.masque,
      );
    });

    testWidgets('psiphon page: the family-leg pills commit '
        'psiphonLegProtocol only', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(PsiphonSettingsPage(store: store)));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('pill-psiphon-leg-گول')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pill-psiphon-leg-گول')));
      await tester.pumpAndSettle();
      expect(
        store.coreSettings.psiphonLegProtocol,
        AetherLegProtocol.gool,
      );
      expect(
        store.coreSettings.torLegProtocol,
        AetherLegProtocol.masque,
      );
    });

    testWidgets('core page: the expert ECH pills commit', (tester) async {
      await _useReferenceSurface(tester);
      final store = makeStore();
      await tester.pumpWidget(_booth(CoreSettingsPage(store: store)));
      await tester.pumpAndSettle();

      // Reveal the expert panels, then the ECH card.
      await tester.ensureVisible(find.byKey(const ValueKey('toggle-expert')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toggle-expert')));
      await tester.pumpAndSettle();
      // Pro mode — ECH lives on «Encryption & TLS».
      await tester.ensureVisible(find.byKey(const ValueKey('nav-pro-tls')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-pro-tls')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('pill-ech-mode-خودکار')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pill-ech-mode-خودکار')));
      await tester.pumpAndSettle();
      expect(store.coreSettings.echMode, EchMode.auto);
    });
  });
}
