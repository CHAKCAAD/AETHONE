/// Round 29 — the location wheel's selection ring belongs to the flag
/// (it rides the flag while the wheel scrolls and hands over to the next
/// centred flag; a hard switch under animations-off), on the home wheel
/// and the settings embed alike.
library;

import 'package:aethone/app.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/settings/settings_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _codes = ['de', 'fr', 'gb', 'ir', 'nl', 'tr', 'us'];

Widget _booth(MotionStyle style, ValueChanged<String> onSelect) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: MotionScope(
    style: style,
    child: Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: SettingsLocationWheel(
            codes: _codes,
            selected: 'ir',
            onSelect: onSelect,
          ),
        ),
      ),
    ),
  ),
);

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(402 * 3, 874 * 3);
  t.view.devicePixelRatio = 3.0;
  addTearDown(t.view.reset);
}

/// Every ring on screen, keyed by the page of the flag that carries it.
Map<int, Rect> _rings(WidgetTester t) {
  final out = <int, Rect>{};
  for (final e in find
      .byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('flag-ring-'),
      )
      .evaluate()) {
    final k = (e.widget.key! as ValueKey<String>).value;
    final page = int.parse(k.substring('flag-ring-'.length));
    out[page] = t.getRect(find.byKey(ValueKey<String>(k)));
  }
  return out;
}

Rect _flag(WidgetTester t, int page) =>
    t.getRect(find.byKey(ValueKey<int>(page)));

void _expectConcentric(WidgetTester t, Map<int, Rect> rings) {
  for (final e in rings.entries) {
    final f = _flag(t, e.key);
    expect((e.value.center - f.center).distance, lessThan(0.5),
        reason: 'ring of page ${e.key} sits on its own flag');
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('FlagRingMotion tokens', () {
    test('full on the centre, gone at the hand-off span', () {
      expect(FlagRingMotion.presence(0, MotionStyle.standard), 1.0);
      expect(
        FlagRingMotion.presence(FlagRingMotion.handoffSpan, MotionStyle.dynamic),
        0.0,
      );
      expect(FlagRingMotion.presence(1, MotionStyle.smooth), 0.0);
      final mid = FlagRingMotion.presence(0.3, MotionStyle.standard);
      expect(mid, inExclusiveRange(0.0, 1.0));
      // Symmetric in the signed offset.
      expect(FlagRingMotion.presence(-0.3, MotionStyle.standard), mid);
      // Two neighbours sharing the centre both show a faint ring.
      expect(FlagRingMotion.presence(0.5, MotionStyle.standard), greaterThan(0));
    });

    test('animations OFF: a hard switch at the half page', () {
      expect(FlagRingMotion.presence(0.49, MotionStyle.off), 1.0);
      expect(FlagRingMotion.presence(0.51, MotionStyle.off), 0.0);
      expect(FlagRingMotion.presence(0.2, MotionStyle.off), 1.0);
      // A dead-even half page still has exactly one owner.
      final owners = [3, 4]
          .where((p) => FlagRingMotion.presenceAt(3.5, p, MotionStyle.off) > 0);
      expect(owners.length, 1);
    });

    test('scale settles onto the flag, never tighter than it', () {
      expect(FlagRingMotion.scale(1), 1.0);
      expect(FlagRingMotion.scale(0), FlagRingMotion.handoffScale);
      expect(FlagRingMotion.handoffScale, greaterThanOrEqualTo(1.0));
    });
  });

  testWidgets('at rest one ring, on the selected flag', (t) async {
    _phone(t);
    await t.pumpWidget(_booth(MotionStyle.standard, (_) {}));
    await t.pumpAndSettle();
    final rings = _rings(t);
    expect(rings.length, 1);
    _expectConcentric(t, rings);
    // Centred in the wheel.
    final wheel = t.getRect(find.byType(PageView));
    expect((rings.values.single.center.dx - wheel.center.dx).abs(), lessThan(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('mid-swipe the ring moves WITH its flag and hands over',
      (t) async {
    _phone(t);
    await t.pumpWidget(_booth(MotionStyle.standard, (_) {}));
    await t.pumpAndSettle();
    final rest = _rings(t);
    final restPage = rest.keys.single;
    final restRect = rest.values.single;

    final g = await t.startGesture(t.getCenter(find.byType(PageView)));
    await g.moveBy(const Offset(-20, 0));
    await t.pump();
    await g.moveBy(const Offset(-36, 0));
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));

    final mid = _rings(t);
    // The departing flag still carries its (fading) ring — and it has
    // MOVED with the flag instead of staying parked at the centre.
    expect(mid.containsKey(restPage), isTrue);
    expect(mid[restPage]!.center.dx, lessThan(restRect.center.dx - 10));
    // The arriving neighbour already shows its own ring: a cross-fade.
    expect(mid.length, 2);
    _expectConcentric(t, mid);

    await g.up();
    await t.pumpAndSettle();
    final settled = _rings(t);
    expect(settled.length, 1);
    _expectConcentric(t, settled);
    expect(t.takeException(), isNull);
  });

  testWidgets('animations OFF: one ring at all times, on the nearest flag',
      (t) async {
    _phone(t);
    await t.pumpWidget(_booth(MotionStyle.off, (_) {}));
    await t.pumpAndSettle();
    final g = await t.startGesture(t.getCenter(find.byType(PageView)));
    await g.moveBy(const Offset(-20, 0));
    await t.pump();
    await g.moveBy(const Offset(-36, 0));
    await t.pump();
    final mid = _rings(t);
    expect(mid.length, 1);
    _expectConcentric(t, mid);
    await g.up();
    await t.pumpAndSettle();
    expect(_rings(t).length, 1);
    expect(t.takeException(), isNull);
  });
}
