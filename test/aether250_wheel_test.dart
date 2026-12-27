// Aether v2.5.0 — the home location wheel for MASQUE (the «handshake via»
// region, HTTP/3 + country only) and GOOL (the NAT64 exit), kept in sync
// with the Core settings page.
import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/transport_modes.dart';
import 'package:aethone/core/app_assets.dart' show ProtocolId;
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/settings/core_page.dart';
import 'package:aethone/features/settings/settings_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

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

Future<void> _surface(WidgetTester tester) async {
  tester.view.physicalSize = const Size(402 * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

void main() {
  group('MASQUE home wheel = handshake-via country', () {
    test('locked in IPv6-only mode (core refuses handshake-via with -6)', () {
      final store = ConnectionStore(engine: _Engine());
      store.updateCore((c) {
        c.h2Transport = false;
        c.handshakeViaMode = HandshakeViaMode.country;
      });
      expect(store.masqueWheelLock, MasqueWheelLock.none);
      expect(store.wheelSelectable, isTrue);

      store.updateCore((c) => c.ipVersion = IpVersion.v6);
      expect(store.masqueWheelLock, MasqueWheelLock.needsIpv4);
      expect(store.wheelSelectable, isFalse);
      expect(store.wheelAllowedCodes, isNot(store.handshakeCountryCodes));
      final before = store.coreSettings.handshakeViaCountry;
      store.selectLocation(before == 'us' ? 'de' : 'us');
      expect(store.coreSettings.handshakeViaCountry, before);

      store.selectProtocol(ProtocolId.mim);
      expect(store.wheelSelectable, isFalse);

      store.updateCore((c) => c.ipVersion = IpVersion.v4);
      expect(store.masqueWheelLock, MasqueWheelLock.none);
      expect(store.wheelSelectable, isTrue);
    });

    test('locked on HTTP/2, and on HTTP/3 unless the mode is country', () {
      final store = ConnectionStore(engine: _Engine());
      expect(store.selectedProtocol, ProtocolId.masque);
      // S3.11 item 4 — the fresh default is HTTP/2 → locked (needs H3)
      expect(store.coreSettings.h2Transport, isTrue);
      expect(store.wheelSelectable, isFalse);
      expect(store.masqueWheelLock, MasqueWheelLock.needsHttp3);

      store.updateCore((c) => c.h2Transport = false);
      expect(store.wheelSelectable, isFalse);
      expect(store.masqueWheelLock, MasqueWheelLock.needsCountryMode);

      store.updateCore((c) => c.h2Transport = true);
      expect(store.wheelSelectable, isFalse);
      expect(store.masqueWheelLock, MasqueWheelLock.needsHttp3);

      store.updateCore((c) => c.h2Transport = false);
      expect(store.wheelSelectable, isFalse);
      expect(store.masqueWheelLock, MasqueWheelLock.needsCountryMode);

      store.updateCore((c) => c.handshakeViaMode = HandshakeViaMode.proxy);
      expect(store.wheelSelectable, isFalse);
      expect(store.masqueWheelLock, MasqueWheelLock.needsCountryMode);

      store.updateCore((c) => c.handshakeViaMode = HandshakeViaMode.country);
      expect(store.wheelSelectable, isTrue);
      expect(store.masqueWheelLock, MasqueWheelLock.none);
      expect(store.wheelAllowedCodes, store.handshakeCountryCodes);
      expect(store.wheelAllowedCodes, containsAll(psiphonEgressRegions));
      expect(store.wheelAnchorCode, kDefaultHandshakeCountry);

      // A wheel pick writes the setting the Core page reads…
      store.selectLocation('nl');
      expect(store.coreSettings.handshakeViaCountry, 'nl');
      expect(store.wheelAnchorCode, 'nl');
      // …and a Core-page write moves the wheel anchor.
      store.setHandshakeViaCountry('GB');
      expect(store.wheelAnchorCode, 'gb');
      // The AUTO sentinel is not a region.
      store.selectLocation(LocationWheelPolicy.autoCode);
      expect(store.coreSettings.handshakeViaCountry, 'gb');

      // Back to HTTP/2: locked again, a pick is ignored.
      store.updateCore((c) => c.h2Transport = true);
      store.selectLocation('fr');
      expect(store.coreSettings.handshakeViaCountry, 'gb');
      expect(store.wheelSelectable, isFalse);
    });

    test('MIM follows the MASQUE wheel rule exactly', () {
      final store = ConnectionStore(engine: _Engine());
      store.selectProtocol(ProtocolId.mim);
      // S3.11: the default is HTTP/2 → pick HTTP/3 (the user's choice)
      store.updateCore((c) => c.h2Transport = false);
      // HTTP/3 but «handshake via» off → locked
      expect(store.wheelSelectable, isFalse);
      store.updateCore((c) => c.handshakeViaMode = HandshakeViaMode.country);
      expect(store.wheelSelectable, isTrue);
      expect(store.wheelAllowedCodes, store.handshakeCountryCodes);
      store.selectLocation('nl');
      expect(store.coreSettings.handshakeViaCountry, 'nl');
      expect(store.wheelAnchorCode, 'nl');
      // HTTP/2 on → locked, a pick is ignored
      store.updateCore((c) => c.h2Transport = true);
      expect(store.wheelSelectable, isFalse);
      store.selectLocation('fr');
      expect(store.coreSettings.handshakeViaCountry, 'nl');
      // a custom proxy → locked
      store.updateCore((c) {
        c.h2Transport = false;
        c.handshakeViaMode = HandshakeViaMode.proxy;
      });
      expect(store.wheelSelectable, isFalse);
    });

    test('other protocols keep their policy', () {
      final store = ConnectionStore(engine: _Engine());
      store.selectProtocol(ProtocolId.psiphonChain);
      expect(store.wheelSelectable, isTrue);
      store.selectProtocol(ProtocolId.wireguard);
      expect(store.wheelSelectable, isFalse);
    });
  });

  group('GOOL home wheel = NAT64 exit', () {
    test('selectable, offers auto/nl/gb/fi/us, syncs nat64Exit', () {
      final store = ConnectionStore(engine: _Engine());
      store.selectProtocol(ProtocolId.gool);
      expect(store.wheelSelectable, isTrue);
      expect(store.wheelAllowedCodes, ['auto', 'nl', 'gb', 'fi', 'us']);
      expect(store.wheelAnchorCode, 'auto');

      store.selectLocation('fi');
      expect(store.coreSettings.nat64Exit, Nat64Exit.fi);
      store.setNat64ExitCode('us');
      expect(store.wheelAnchorCode, 'us');
      store.selectLocation('de'); // not a NAT64 exit — ignored
      expect(store.coreSettings.nat64Exit, Nat64Exit.us);
      store.selectLocation('auto');
      expect(store.coreSettings.nat64Exit, Nat64Exit.auto);
      // The plain wheel pick is untouched by the NAT64 commits.
      expect(store.selectedCountryCode, isNull);
    });

    test('code helpers round-trip', () {
      for (final e in Nat64Exit.values) {
        expect(nat64ExitFromCode(nat64WheelCode(e)), e);
      }
      expect(nat64ExitFromCode('GB'), Nat64Exit.gb);
      expect(nat64ExitFromCode('xx'), isNull);
    });
  });

  group('widgets', () {
    testWidgets('core page: the NAT64 exit is a flag wheel (no pills) and '
        'commits nat64Exit', (tester) async {
      await _surface(tester);
      final store = ConnectionStore(engine: _Engine());
      await tester.pumpWidget(_booth(CoreSettingsPage(store: store)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pill-nat64-NL')), findsNothing);
      final finder = find.byKey(const ValueKey('nat64-wheel'));
      expect(finder, findsOneWidget);
      final wheel = tester.widget<SettingsLocationWheel>(finder);
      expect(wheel.codes, nat64WheelCodes);
      expect(wheel.selected, 'auto');
      wheel.onSelect('nl');
      await tester.pumpAndSettle();
      expect(store.coreSettings.nat64Exit, Nat64Exit.nl);
      expect(
        tester.widget<SettingsLocationWheel>(finder).selected,
        'nl',
      );
    });

    testWidgets('home: MASQUE shows «آفلاین» (no lock hint) whether the '
        'wheel is locked or a selector', (tester) async {
      await _surface(tester);
      final store = ConnectionStore(engine: _Engine());
      store.updateCore((c) => c.h2Transport = true);
      await tester.pumpWidget(_booth(HomeScreen(store: store)));
      await tester.pumpAndSettle();
      expect(store.wheelSelectable, isFalse);
      expect(find.text('آفلاین'), findsOneWidget);
      expect(find.text('HTTP/3 only'), findsNothing);
      expect(find.text('فقط با HTTP/3'), findsNothing);

      store.updateCore((c) => c.h2Transport = false);
      await tester.pumpAndSettle();
      expect(store.wheelSelectable, isFalse);
      expect(find.text('آفلاین'), findsOneWidget);
      expect(find.text('هندشیک: کشور را بزنید'), findsNothing);

      store.updateCore((c) => c.handshakeViaMode = HandshakeViaMode.country);
      await tester.pumpAndSettle();
      expect(store.wheelSelectable, isTrue);
      expect(find.text('آفلاین'), findsOneWidget);
    });
  });
}
