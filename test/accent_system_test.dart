/// The dynamic accent system (blue-identity redesign): model, tonal
/// derivation, palette integration, persistence + migration safety, and
/// the live (no-restart, no-connection-impact) application in the shell.
library;

import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/brand_svg.dart';
import 'package:aethone/core/design_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ScriptedEngine implements EngineAdapter {
  final StreamController<EngineEvent> _controller =
      StreamController<EngineEvent>.broadcast();
  void emit(EngineEvent e) => _controller.add(e);
  @override
  Stream<EngineEvent> get events => _controller.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(402, 874);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() {
    AethThemeSync.palette = AethPal.night;
    AethThemeSync.accent = AccentTones.blue;
  });

  group('AethAccent model', () {
    test('fresh default is the Blue brand identity', () {
      expect(AethAccent.brandDefault.preset, AccentPreset.blue);
      expect(
        ConnectionStore(engine: ScriptedEngine()).accent,
        AethAccent.brandDefault,
      );
      expect(AethAccent.brandDefault.tones.primary, const Color(0xFF2563EB));
      expect(AethAccent.brandDefault.tones.light, const Color(0xFF60A5FA));
      expect(AethAccent.brandDefault.tones.deep, const Color(0xFF1D4ED8));
      expect(AethAccent.brandDefault.tones.pale, const Color(0xFFDBEAFE));
    });

    test('all eight presets round-trip through encode/parse', () {
      expect(AccentPreset.values.map((p) => p.name), [
        'blue', 'indigo', 'violet', 'cyan', 'teal', 'emerald', 'orange',
        'rose', //
      ]);
      for (final p in AccentPreset.values) {
        final a = AethAccent.preset(p);
        expect(AethAccent.parse(a.encode()), a);
      }
    });

    test('custom HEX round-trips and is upper-cased', () {
      const a = AethAccent.custom(Color(0xFFAB12CD));
      expect(a.encode(), 'custom:#AB12CD');
      expect(AethAccent.parse('custom:#ab12cd'), a);
      expect(AethAccent.parse('custom:AB12CD'), a);
    });

    test('invalid / corrupt values fall back to Blue', () {
      for (final bad in <String?>[
        null,
        '',
        'green',
        'BLUE',
        'custom:',
        'custom:#12345',
        'custom:#1234567',
        'custom:#GG0000',
        'custom:#FF00FF00',
        '#2563EB',
        'custom:red',
      ]) {
        expect(AethAccent.parse(bad), AethAccent.brandDefault, reason: '$bad');
      }
    });

    test('parseHex validates strictly', () {
      expect(AethAccent.parseHex('#00ff00'), const Color(0xFF00FF00));
      expect(AethAccent.parseHex(' 123abc '), const Color(0xFF123ABC));
      expect(AethAccent.parseHex('#fff'), isNull);
      expect(AethAccent.parseHex('zzzzzz'), isNull);
    });
  });

  group('tonal derivation', () {
    test(
      'every preset has a distinct, ordered family + readable on-accent',
      () {
        final primaries = <int>{};
        for (final p in AccentPreset.values) {
          final t = AccentTones.forPreset(p);
          primaries.add(t.primary.toARGB32());
          // light is lighter, deep is darker than primary.
          expect(
            t.light.computeLuminance(),
            greaterThan(t.primary.computeLuminance()),
            reason: p.name,
          );
          expect(
            t.deep.computeLuminance(),
            lessThan(t.primary.computeLuminance()),
            reason: p.name,
          );
          expect(t.pale.computeLuminance(), greaterThan(0.7), reason: p.name);
          // on-accent text over the gradient middle: at least AA-large.
          final mid = Color.lerp(t.gradientFrom, t.gradientTo, 0.5)!;
          expect(
            AccentTones.contrastRatio(t.onAccent, mid),
            greaterThanOrEqualTo(3.0),
            reason: p.name,
          );
        }
        expect(primaries.length, AccentPreset.values.length);
      },
    );

    test('custom seeds are clamped into a legible band', () {
      for (final seed in const [
        Color(0xFFFFFFFF),
        Color(0xFF000000),
        Color(0xFFFFFF00),
        Color(0xFF0000FF),
        Color(0xFF808080),
        Color(0xFF00FF88),
      ]) {
        final t = AccentTones.fromSeed(seed);
        final l = HSLColor.fromColor(t.primary).lightness;
        expect(l, inInclusiveRange(0.35, 0.57), reason: '$seed');
        final mid = Color.lerp(t.gradientFrom, t.gradientTo, 0.5)!;
        expect(
          AccentTones.contrastRatio(t.onAccent, mid),
          greaterThanOrEqualTo(3.0),
          reason: '$seed',
        );
      }
      // A mid seed keeps its hue.
      final t = AccentTones.fromSeed(const Color(0xFFE91E63));
      expect(
        HSLColor.fromColor(t.primary).hue,
        closeTo(HSLColor.fromColor(const Color(0xFFE91E63)).hue, 1),
      );
    });
  });

  group('palette integration', () {
    test('both modes carry the accent family for every preset', () {
      for (final p in AccentPreset.values) {
        final tones = AccentTones.forPreset(p);
        for (final light in [false, true]) {
          final pal = AethPal.build(light: light, tones: tones);
          expect(pal.accent, tones.primary);
          expect(pal.accentLight, tones.light);
          expect(pal.accentDeep, tones.deep);
          // light theme: white text on a filled accent unless the accent
          // itself is very light (owner round 2)
          final want = light && tones.primary.computeLuminance() <= 0.55 ? const Color(0xFFFFFFFF) : tones.onAccent;
          expect(pal.onPillConnected, want);
          expect(pal.onAccent, want);
          expect(pal.accentGradFrom, tones.gradientFrom);
        }
      }
    });

    test('AethColors reads the live palette (no const brand green left)', () {
      AethThemeSync.palette = AethPal.build(
        light: false,
        tones: AccentTones.forPreset(AccentPreset.violet),
      );
      expect(AethColors.accentConnected, const Color(0xFF7C3AED));
      expect(
        AethColors.accentStops.first,
        AccentTones.forPreset(AccentPreset.violet).gradientFrom,
      );
      expect(
        AethColors.onCoreDark,
        AccentTones.forPreset(AccentPreset.violet).onAccent,
      );
      AethThemeSync.palette = AethPal.night;
      expect(AethColors.accentConnected, const Color(0xFF2563EB));
      // semantic colors never follow the accent.
      expect(AethColors.statusDisconnected, const Color(0xFFEA2323));
    });

    test('light and night are separately designed surfaces', () {
      final n = AethPal.night;
      final l = AethPal.light;
      expect(n.bgScreen, isNot(l.bgScreen));
      expect(n.cardDark, isNot(n.bgScreen));
      expect(l.cardDark, isNot(l.bgScreen));
      // body text contrast on the page ≥ 7 (AAA) in both modes; secondary
      // ≥ 4.5 (AA).
      for (final p in [n, l]) {
        expect(
          AccentTones.contrastRatio(p.textPrimary, p.bgScreen),
          greaterThan(7),
        );
        expect(
          AccentTones.contrastRatio(p.textSecondary, p.bgScreen),
          greaterThan(4.5),
        );
      }
    });

    test('lerp interpolates the accent members too', () {
      final a = AethPal.nightFor(AccentTones.blue);
      final b = AethPal.nightFor(AccentTones.forPreset(AccentPreset.orange));
      final mid = AethPal.lerp(a, b, 0.5);
      expect(mid.accent, Color.lerp(a.accent, b.accent, 0.5));
    });
  });

  group('brand SVG color mapping', () {
    test('maps the legacy greens, leaves semantic colors untouched', () {
      const m = AccentColorMapper(AccentTones.blue);
      Color sub(Color c) => m.substitute(null, 'path', 'fill', c);
      expect(sub(const Color(0xFF1AD995)), AccentTones.blue.primary);
      expect(sub(const Color(0xFF2FF8B1)), AccentTones.blue.light);
      expect(sub(const Color(0xFF0C7650)), AccentTones.blue.deep);
      // alpha preserved
      expect(sub(const Color(0x801AD995)).a, closeTo(0x80 / 255, 0.01));
      // reds / ambers / whites / jitter blue are not brand green.
      for (final c in const [
        Color(0xFFEA2323),
        Color(0xFFE6D83A),
        Color(0xFFFFFFFF),
        Color(0xFF008FD5),
        Color(0xFF141C16),
      ]) {
        expect(sub(c), c);
      }
      expect(
        const AccentColorMapper(AccentTones.blue),
        const AccentColorMapper(AccentTones.blue),
      );
    });
  });

  group('persistence', () {
    test('fresh install restores Blue', () async {
      SharedPreferences.setMockInitialValues({});
      final s = ConnectionStore(engine: ScriptedEngine());
      await SettingsPersistence().restore(s);
      expect(s.accent, AethAccent.brandDefault);
    });

    test('a pick survives restart (save → new store → restore)', () async {
      SharedPreferences.setMockInitialValues({});
      final a = ConnectionStore(engine: ScriptedEngine())
        ..setAccent(const AethAccent.preset(AccentPreset.teal));
      await SettingsPersistence().save(a);
      final b = ConnectionStore(engine: ScriptedEngine());
      await SettingsPersistence().restore(b);
      expect(b.accent, const AethAccent.preset(AccentPreset.teal));

      a.setAccent(const AethAccent.custom(Color(0xFF5B21B6)));
      await SettingsPersistence().save(a);
      final c = ConnectionStore(engine: ScriptedEngine());
      await SettingsPersistence().restore(c);
      expect(c.accent, const AethAccent.custom(Color(0xFF5B21B6)));
    });

    test('corrupt stored values (wrong type / junk) fall back to Blue and '
        'keep every other setting', () async {
      SharedPreferences.setMockInitialValues({
        SettingsKeys.accent: 42, // wrong type
        SettingsKeys.themePick: 'night',
        SettingsKeys.homeLook: 'two',
      });
      final s = ConnectionStore(engine: ScriptedEngine());
      await SettingsPersistence().restore(s);
      expect(s.accent, AethAccent.brandDefault);
      expect(s.themePick, AethThemePick.night);

      SharedPreferences.setMockInitialValues({
        SettingsKeys.accent: 'custom:#XYZ',
      });
      final t = ConnectionStore(engine: ScriptedEngine());
      await SettingsPersistence().restore(t);
      expect(t.accent, AethAccent.brandDefault);
    });

    test('an existing install (no accent key) keeps its settings', () async {
      SharedPreferences.setMockInitialValues({
        SettingsKeys.themePick: 'auto',
        'aethone.settings.showPatterns': false,
        SettingsKeys.animationsEnabled: false,
      });
      final s = ConnectionStore(engine: ScriptedEngine());
      await SettingsPersistence().restore(s);
      expect(s.accent, AethAccent.brandDefault);
      expect(s.themePick, AethThemePick.auto);
      // Round 26 — the retired patterns key is dropped on restore.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('aethone.settings.showPatterns'), isFalse);
      expect(s.animationsEnabled, isFalse);
    });

    test('resetToDefaults returns the accent to Blue', () {
      final s = ConnectionStore(engine: ScriptedEngine())
        ..setAccent(const AethAccent.preset(AccentPreset.rose));
      s.resetToDefaults();
      expect(s.accent, AethAccent.brandDefault);
    });
  });

  group('live application in the shell', () {
    testWidgets('restored accent paints the FIRST frame (no Blue flash)', (
      tester,
    ) async {
      _phone(tester);
      final store = ConnectionStore(engine: ScriptedEngine())
        ..completeOnboarding()
        ..accent = const AethAccent.preset(AccentPreset.orange);
      await tester.pumpWidget(AethoneApp(store: store));
      // first frame, before any animation tick
      expect(AethThemeSync.palette.accent, const Color(0xFFEA580C));
      await tester.pumpAndSettle();
    });

    testWidgets('an accent change applies without restart, cross-fades, and '
        'never touches the connection state', (tester) async {
      _phone(tester);
      final engine = ScriptedEngine();
      final store = ConnectionStore(engine: engine)..completeOnboarding();
      await tester.pumpWidget(AethoneApp(store: store));
      await tester.pumpAndSettle();
      expect(AethThemeSync.palette.accent, const Color(0xFF2563EB));

      // bring the store to connected
      unawaited(store.connect());
      engine.emit(const EngineStateChanged(VpnState.connecting));
      await tester.pump();
      engine.emit(const EngineStateChanged(VpnState.connected));
      await tester.pump();
      expect(store.state, VpnState.connected);

      store.setAccent(const AethAccent.preset(AccentPreset.emerald));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final mid = AethThemeSync.palette.accent;
      expect(mid, isNot(const Color(0xFF2563EB)));
      expect(mid, isNot(const Color(0xFF059669)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(AethThemeSync.palette.accent, const Color(0xFF059669));
      expect(store.state, VpnState.connected);
      // the Material scheme follows the tokens (MaterialApp's own 200 ms
      // AnimatedTheme lerp runs after the palette lands)
      await tester.pump(const Duration(milliseconds: 300));
      final ctx = tester.element(find.byType(Scaffold).first);
      expect(Theme.of(ctx).colorScheme.primary, const Color(0xFF059669));
    });

    testWidgets('with animations OFF the accent jumps instantly', (
      tester,
    ) async {
      _phone(tester);
      final store = ConnectionStore(engine: ScriptedEngine())
        ..completeOnboarding()
        ..setAnimationsEnabled(false);
      await tester.pumpWidget(AethoneApp(store: store));
      await tester.pump();
      store.setAccent(const AethAccent.preset(AccentPreset.cyan));
      await tester.pump();
      expect(AethThemeSync.palette.accent, const Color(0xFF0891B2));
    });

    testWidgets('accent × light/night/AUTO combine', (tester) async {
      _phone(tester);
      final store = ConnectionStore(engine: ScriptedEngine())
        ..completeOnboarding()
        ..setAnimationsEnabled(false);
      await tester.pumpWidget(AethoneApp(store: store));
      await tester.pump();
      store.setAccent(const AethAccent.preset(AccentPreset.indigo));
      store.setThemePick(AethThemePick.night);
      await tester.pump();
      expect(AethThemeSync.palette.bgScreen, AethPal.night.bgScreen);
      expect(AethThemeSync.palette.accent, const Color(0xFF4F46E5));
      store.setThemePick(AethThemePick.light);
      await tester.pump();
      expect(AethThemeSync.palette.bgScreen, AethPal.light.bgScreen);
      expect(AethThemeSync.palette.accent, const Color(0xFF4F46E5));
      store.setThemePick(AethThemePick.auto);
      await tester.pump();
      expect(AethThemeSync.palette.accent, const Color(0xFF4F46E5));
      expect(
        AethThemeSync.palette.bgScreen,
        resolveAutoTheme(DateTime.now()) == AethThemeMode.light
            ? AethPal.light.bgScreen
            : AethPal.night.bgScreen,
      );
    });
  });
}
