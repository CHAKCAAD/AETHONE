/// S3.10 (item 9) — the redesigned accent picker: light + dark render, the
/// picked tile is announced as selected (not colour-only: it also carries a
/// check badge), every tile is a ≥ 44 px target, no reset button, and no
/// overflow at a 402 px phone or a 1280 px desktop window.
library;

import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/accent_picker.dart';
import 'package:aethone/features/settings/subpage_frame.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _Engine implements EngineAdapter {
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

Widget _booth(ConnectionStore store, {String locale = 'en'}) => MaterialApp(
  locale: locale == 'zh' ? const Locale('zh', 'CN') : Locale(locale),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: AnimatedBuilder(
        animation: store,
        builder: (_, _) => SubSectionCard(child: AccentPicker(store: store)),
      ),
    ),
  ),
);

Future<void> _size(WidgetTester tester, double w, double h) async {
  tester.view.physicalSize = Size(w * 2, h * 2);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
}

const _tiles = [
  'accent-swatch-blue',
  'accent-swatch-indigo',
  'accent-swatch-violet',
  'accent-swatch-cyan',
  'accent-swatch-teal',
  'accent-swatch-emerald',
  'accent-swatch-orange',
  'accent-swatch-rose',
  'accent-custom',
];

void main() {
  tearDown(() {
    AethThemeSync.palette = AethPal.night;
    AethThemeSync.accent = AccentTones.blue;
  });

  for (final dark in [true, false]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets('$mode: renders preview, 9 tiles, name + HEX; no reset', (
      tester,
    ) async {
      AethThemeSync.palette = dark ? AethPal.night : AethPal.light;
      AethThemeSync.accent = AccentTones.blue;
      await _size(tester, 402, 874);
      final store = ConnectionStore(engine: _Engine());
      await tester.pumpWidget(_booth(store));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('accent-preview')), findsOneWidget);
      expect(find.text('Preview'), findsOneWidget);
      for (final k in _tiles) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
      expect(find.text('Blue'), findsWidgets);
      expect(find.text('#2563EB'), findsOneWidget);
      expect(find.text('selected'), findsOneWidget);
      expect(find.byKey(const ValueKey('accent-reset')), findsNothing);
      // the selection is not colour-only: one check badge, on Blue
      expect(find.byKey(const ValueKey('accent-check')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('accent-swatch-blue')),
          matching: find.byKey(const ValueKey('accent-check')),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('semantics: one exclusive group, only the picked tile is '
      'selected; picking moves the flag and the check', (tester) async {
    final handle = tester.ensureSemantics();
    await _size(tester, 402, 874);
    final store = ConnectionStore(engine: _Engine());
    await tester.pumpWidget(_booth(store));
    await tester.pumpAndSettle();
    for (final k in _tiles) {
      final n = tester.getSemantics(find.byKey(ValueKey(k)));
      final f = n.flagsCollection;
      expect(f.isButton, isTrue, reason: k);
      expect(f.isInMutuallyExclusiveGroup, isTrue, reason: k);
      expect(
        f.isSelected == Tristate.isTrue,
        k == 'accent-swatch-blue',
        reason: k,
      );
    }
    expect(find.bySemanticsLabel('Rose'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('accent-swatch-rose')));
    await tester.pumpAndSettle();
    expect(store.accent, const AethAccent.preset(AccentPreset.rose));
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('accent-swatch-rose')))
          .flagsCollection
          .isSelected,
      Tristate.isTrue,
    );
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('accent-swatch-blue')))
          .flagsCollection
          .isSelected,
      isNot(Tristate.isTrue),
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('accent-swatch-rose')),
        matching: find.byKey(const ValueKey('accent-check')),
      ),
      findsOneWidget,
    );
    expect(find.text('#E11D48'), findsOneWidget);
    handle.dispose();
  });

  for (final w in [402.0, 360.0, 1280.0]) {
    for (final loc in ['en', 'fa', 'ru', 'zh']) {
      testWidgets('width $w / $loc: no overflow, every tile ≥ 44 px', (
        tester,
      ) async {
        await _size(tester, w, w > 1000 ? 2400 : 874);
        final store = ConnectionStore(engine: _Engine());
        await tester.pumpWidget(_booth(store, locale: loc));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final k in _tiles) {
          final size = tester.getSize(find.byKey(ValueKey(k)));
          expect(
            size.height,
            greaterThanOrEqualTo(kAccentMinTarget),
            reason: k,
          );
          expect(size.width, greaterThanOrEqualTo(kAccentMinTarget), reason: k);
        }
        // a custom accent (longest summary state) also fits
        store.setAccent(const AethAccent.custom(Color(0xFF0EA5A4)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Custom tile opens the sheet; Cancel leaves the accent alone', (
    tester,
  ) async {
    await _size(tester, 402, 874);
    final store = ConnectionStore(engine: _Engine());
    await tester.pumpWidget(_booth(store));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('accent-custom')));
    await tester.pumpAndSettle();
    for (final k in [
      'accent-hex-field',
      'accent-apply',
      'accent-cancel',
      'accent-hue',
      'accent-lightness',
      'accent-custom-preview',
    ]) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const ValueKey('accent-cancel')));
    await tester.pumpAndSettle();
    expect(store.accent, AethAccent.brandDefault);
  });
}
