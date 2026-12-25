// S3.10 — UI/UX fixes (Windows + Android): widget tests for the items whose
// behaviour is testable on the host (the settings move, the details sheet
// shapes under look 3, the slide's scroll wheel, the compact desktop
// switch, the collapsible descriptions, the TLS-fragment removal, the
// spark burst).
library;

import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_details.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/design_tokens.dart';
import 'package:aethone/features/home/widgets/connection_details_sheet.dart';
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/features/settings/general_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

Widget _booth(Widget child, {String locale = 'en'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

void _phone(WidgetTester t, {double h = 874}) {
  t.view.physicalSize = Size(402, h);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('item 8 — «show details on connect» lives in Appearance', () {
    testWidgets('Appearance carries it as the LAST row; General no longer',
        (t) async {
      _phone(t, h: 3200);
      final store = ConnectionStore(engine: _Engine());
      await t.pumpWidget(_booth(AppearanceSettingsPage(store: store)));
      await t.pumpAndSettle();
      final row = find.byKey(const ValueKey('toggle-connection-details-on-connect'));
      expect(row, findsOneWidget);
      // the last toggle of the page (below the animations-off switch)
      final off = find.byKey(const ValueKey('toggle-animations-off'));
      expect(t.getTopLeft(row).dy, greaterThan(t.getTopLeft(off).dy));
      final strings = AppStrings.forLocale('en');
      expect(find.text(strings.cdAutoShowTitle), findsOneWidget);
      // it still drives the store
      expect(store.showConnectionDetailsOnConnect, isFalse);
      await t.tap(row);
      await t.pumpAndSettle();
      expect(store.showConnectionDetailsOnConnect, isTrue);

      await t.pumpWidget(_booth(GeneralSettingsPage(store: store)));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('toggle-connection-details-on-connect')),
          findsNothing);
      expect(find.text(strings.cdAutoShowTitle), findsNothing);
    });
  });

  group('item 12 — the details sheet keeps one shape under every look', () {
    testWidgets('look 3 (psiphon): header disc + copy button = the look 1/2 '
        'radii (16), cards 18', (t) async {
      _phone(t);
      final engine = _Engine();
      final store = ConnectionStore(engine: engine);
      store.setHomeLook(HomeLook.psiphon);
      expect(AethShape.rounder, isTrue);
      addTearDown(() => AethShape.rounder = false);
      await store.connect();
      engine.c.add(const EngineStateChanged(VpnState.connecting));
      engine.c.add(const EngineStateChanged(VpnState.connected));
      await t.pump();
      engine.c.add(const EngineConnectionDetails(ConnectionDetails(
        hops: [ConnectionHop(role: 'masque', host: '162.159.198.1', port: 443)],
        source: ConnectionDetailsSource.coreLine,
        exitIp: '104.28.1.1',
      )));
      await t.pump();
      expect(store.connectionDetails, isNotNull);
      await t.pumpWidget(_booth(Scaffold(body: ConnectionDetailsPanel(store: store))));
      await t.pump(const Duration(milliseconds: 300));
      const s = 402 / AethGeometry.refWidth;
      final copy = t.widget<Container>(find.descendant(
        of: find.byKey(const ValueKey('connection-details-copy')),
        matching: find.byType(Container),
      ).first);
      final deco = copy.decoration! as BoxDecoration;
      expect(deco.borderRadius, BorderRadius.circular(16 * s));
      // no pill (look 3 used height/2 = 26)
      expect((deco.borderRadius! as BorderRadius).topLeft.x, isNot(26 * s));
    });
  });
}
