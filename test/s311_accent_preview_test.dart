/// S3.11 (item 2 follow-up) — the spotlight's live preview (switch, check
/// chip, filled button, progress) paints from the app-wide lerped palette
/// (`AethColors` → `AethThemeSync.palette`), which the app SHELL rewrites
/// on every accent change. So:
///  * in the shell, picking a disc moves the palette the preview reads to
///    that accent (no restart);
///  * in a picker harness wired the way the shell is, the preview's
///    switch / button / chip / progress equal the selected accent and
///    follow a second pick.
/// (A bare harness with neither the shell's palette sync nor its
/// AethPaletteRebuildScope keeps the brand blue — that is what the earlier
/// S3.11 screenshots showed; not an app bug.)
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/design_tokens.dart';
import 'package:aethone/core/palette_scope.dart';
import 'package:aethone/features/settings/accent_picker.dart';
import 'package:aethone/features/settings/subpage_frame.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

/// The shell's job, reduced: the palette follows the store's accent.
void _sync(ConnectionStore store, bool dark) {
  AethThemeSync.palette = AethPal.build(light: !dark, tones: store.accent.tones);
  AethThemeSync.accent = store.accent.tones;
  AethThemeSync.changes.notify();
}

Widget _booth(ConnectionStore store, String locale) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // the shell's AethPaletteRebuildScope (lib/app.dart): re-paints the
      // const preview when the palette slot changes
      builder: (_, child) => AethPaletteRebuildScope(child: child!),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: RepaintBoundary(
            key: const ValueKey('shot'),
            child: AnimatedBuilder(
              animation: store,
              builder: (_, _) =>
                  SubSectionCard(child: AccentPicker(store: store)),
            ),
          ),
        ),
      ),
    );

/// Every gradient / fill colour the preview paints.
Set<Color> _previewColors(WidgetTester tester) {
  final out = <Color>{};
  for (final e in find
      .descendant(
        of: find.byType(AccentLivePreview),
        matching: find.byType(Container),
      )
      .evaluate()) {
    final d = (e.widget as Container).decoration;
    if (d is BoxDecoration) {
      if (d.gradient != null) out.addAll(d.gradient!.colors);
      if (d.color != null) out.add(d.color!);
    }
  }
  return out;
}

void main() {
  tearDown(() {
    AethThemeSync.palette = AethPal.night;
    AethThemeSync.accent = AccentTones.blue;
  });

  testWidgets('shell: a pick moves the palette the preview reads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = ConnectionStore(engine: _Engine())..completeOnboarding();
    await tester.pumpWidget(AethoneApp(store: store));
    await tester.pumpAndSettle();
    store.setAccent(const AethAccent.preset(AccentPreset.teal));
    await tester.pumpAndSettle();
    final teal = AccentTones.forPreset(AccentPreset.teal);
    expect(AethColors.accentConnectedGradient.colors, teal.gradientStops);
    expect(AethColors.accentDeep, teal.deep);
  });

  for (final dark in [true, false]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets('$mode: preview controls equal the selected accent and '
        'follow the next pick', (tester) async {
      tester.view.physicalSize = const Size(804, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final store = ConnectionStore(engine: _Engine());
      void listener() => _sync(store, dark);
      store.addListener(listener);
      addTearDown(() => store.removeListener(listener));
      _sync(store, dark);
      await tester.pumpWidget(_booth(store, 'fa'));
      await tester.pumpAndSettle();

      for (final p in [AccentPreset.teal, AccentPreset.orange]) {
        await tester.tap(find.byKey(ValueKey('accent-swatch-${p.name}')));
        await tester.pumpAndSettle();
        final tones = AccentTones.forPreset(p);
        expect(store.accent.tones.primary, tones.primary);
        final colors = _previewColors(tester);
        // switch + filled button gradient, progress fill: the accent's
        expect(colors, containsAll(tones.gradientStops), reason: p.name);
        expect(colors, containsAll([tones.deep, tones.light]), reason: p.name);
        // and none of the brand blue's
        const blue = AccentTones.blue;
        expect(colors.intersection({...blue.gradientStops, blue.deep}), isEmpty,
            reason: p.name);
      }

      final dir = Platform.environment['AETH_SHOTS'];
      if (dir != null) {
        for (final w in [402.0, 1280.0]) {
          tester.view.physicalSize = Size(w * 2, 1600);
          await tester.tap(find.byKey(const ValueKey('accent-swatch-teal')));
          await tester.pumpAndSettle();
          final ro = tester.renderObject(find.byKey(const ValueKey('shot')))
              as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final img = await ro.toImage(pixelRatio: 2);
            final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
            File('$dir/s311_accent_${mode}_fa_${w.toInt()}.png')
                .writeAsBytesSync(bytes!.buffer.asUint8List());
          });
        }
      }
    });
  }
}
