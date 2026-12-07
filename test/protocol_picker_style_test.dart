/// Owner round 25 (item 7) — the protocol picker's alternative GALLERY
/// layout, its Appearance setting and its persistence.
library;

import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/core/app_assets.dart' show ProtocolId;
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/settings/appearance_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

Future<void> _openSheet(WidgetTester t, ConnectionStore store) async {
  t.view.physicalSize = const Size(402 * 3, 874 * 3);
  t.view.devicePixelRatio = 3.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(_booth(HomeScreen(store: store)));
  await t.pumpAndSettle();
  final label = AppStrings.forLocale('fa').protocolName(
    store.smartDisplayProtocol,
  );
  await t.tap(find.text(label).first);
  await t.pump();
  await t.pumpAndSettle();
}

void main() {
  group('persistence', () {
    test('default is the current tile style; round-trips; corrupt ⇒ tiles',
        () async {
      SharedPreferences.setMockInitialValues({});
      final a = ConnectionStore(engine: _Engine());
      expect(a.protocolPickerStyle, ProtocolPickerStyle.tiles);
      a.setProtocolPickerStyle(ProtocolPickerStyle.gallery);
      await SettingsPersistence().save(a);
      final b = ConnectionStore(engine: _Engine());
      await SettingsPersistence().restore(b);
      expect(b.protocolPickerStyle, ProtocolPickerStyle.gallery);
      for (final bad in <Object>['grid??', 7, true]) {
        SharedPreferences.setMockInitialValues({
          'aethone.settings.protocolPickerStyle': bad,
        });
        final c = ConnectionStore(engine: _Engine());
        await SettingsPersistence().restore(c);
        expect(c.protocolPickerStyle, ProtocolPickerStyle.tiles, reason: '$bad');
      }
    });

    test('reset to defaults returns to tiles', () {
      final s = ConnectionStore(engine: _Engine())
        ..setProtocolPickerStyle(ProtocolPickerStyle.gallery)
        ..resetToDefaults();
      expect(s.protocolPickerStyle, ProtocolPickerStyle.tiles);
    });
  });

  testWidgets('tiles style: the standing grid, no gallery', (t) async {
    final store = ConnectionStore(engine: _Engine());
    await _openSheet(t, store);
    expect(find.byKey(const ValueKey('proto-sheet-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('proto-gallery')), findsNothing);
    expect(find.byKey(const ValueKey('proto-tile-masque')), findsOneWidget);
  });

  testWidgets('gallery style: every protocol is a tile, the selection shows '
      'a check badge and a tap selects', (t) async {
    final store = ConnectionStore(engine: _Engine())
      ..setProtocolPickerStyle(ProtocolPickerStyle.gallery);
    await _openSheet(t, store);
    expect(find.byKey(const ValueKey('proto-gallery')), findsOneWidget);
    for (final id in [
      ProtocolId.auto,
      ProtocolId.wireguard,
      ProtocolId.masque,
      ProtocolId.mim,
      ProtocolId.goolClassic,
      ProtocolId.gool,
      ProtocolId.torOnly,
      ProtocolId.torChain,
      ProtocolId.torReverse,
      ProtocolId.psiphonOnly,
      ProtocolId.psiphonChain,
      ProtocolId.psiphonReverse,
      ProtocolId.lantern,
    ]) {
      expect(find.byKey(ValueKey('proto-tile-${id.name}')), findsOneWidget,
          reason: id.name);
    }
    final selected = store.selectedProtocol;
    expect(
      find.byKey(ValueKey('proto-gallery-check-${selected.name}')),
      findsOneWidget,
    );
    await t.tap(find.byKey(const ValueKey('proto-tile-masque')));
    await t.pump();
    expect(store.selectedProtocol, ProtocolId.masque);
    await t.pump(const Duration(milliseconds: 320)); // the selection hold
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  for (final locale in ['fa', 'en']) {
    testWidgets('Appearance offers both styles and switches ($locale)', (
      t,
    ) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final store = ConnectionStore(engine: _Engine());
      await t.pumpWidget(
        _booth(AppearanceSettingsPage(store: store), locale: locale),
      );
      await t.pumpAndSettle();
      final strings = AppStrings.forLocale(locale);
      expect(find.text(strings.secProtocolPicker), findsOneWidget);
      await t.tap(find.text(strings.protoStyleGallery));
      await t.pumpAndSettle();
      expect(store.protocolPickerStyle, ProtocolPickerStyle.gallery);
      await t.tap(find.text(strings.protoStyleTiles));
      await t.pumpAndSettle();
      expect(store.protocolPickerStyle, ProtocolPickerStyle.tiles);
      expect(t.takeException(), isNull);
    });
  }
}
