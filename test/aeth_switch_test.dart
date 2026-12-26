/// Round 25 — the custom AethSwitch: toggled semantics follow the value,
/// a tap flips it, the thumb travels toward the logical END when ON
/// (right in LTR, LEFT in RTL — Persian), and the hit target is ≥ 48 dp.
library;

import 'package:aethone/features/settings/settings_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, {TextDirection dir = TextDirection.ltr}) =>
    MaterialApp(
      home: Directionality(
        textDirection: dir,
        child: Scaffold(body: Center(child: child)),
      ),
    );

class _Harness extends StatefulWidget {
  const _Harness();
  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  bool value = false;
  @override
  Widget build(BuildContext context) => AethSwitch(
        value: value,
        semanticLabel: 'kill switch',
        onChanged: (v) => setState(() => value = v),
      );
}

void main() {
  testWidgets('toggled semantics follow the value and a tap flips it',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_host(const _Harness()));
    final sw = find.byType(AethSwitch);
    expect(
      tester.getSemantics(sw),
      matchesSemantics(
        label: 'kill switch',
        hasToggledState: true,
        isToggled: false,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(sw),
      matchesSemantics(
        label: 'kill switch',
        hasToggledState: true,
        isToggled: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('disabled: no flip, semantics report disabled', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(const AethSwitch(value: true, onChanged: null)),
    );
    expect(
      tester.getSemantics(find.byType(AethSwitch)),
      matchesSemantics(
        hasToggledState: true,
        isToggled: true,
        hasEnabledState: true,
        isEnabled: false,
      ),
    );
    handle.dispose();
  });

  for (final dir in TextDirection.values) {
    testWidgets('thumb travels to the logical end when ON ($dir)',
        (tester) async {
      await tester.pumpWidget(_host(const _Harness(), dir: dir));
      final thumb = find.byKey(const ValueKey('aeth-switch-thumb'));
      final offX = tester.getCenter(thumb).dx;
      await tester.tap(find.byType(AethSwitch));
      await tester.pumpAndSettle();
      final onX = tester.getCenter(thumb).dx;
      if (dir == TextDirection.ltr) {
        expect(onX, greaterThan(offX + 15), reason: 'LTR: ON is right');
      } else {
        expect(onX, lessThan(offX - 15), reason: 'RTL: ON is left');
      }
      // The thumb stays inside the 54-wide track.
      final track = tester.getRect(find.byType(AnimatedContainer).first);
      expect(track.width, AethSwitch.width);
      final t = tester.getRect(thumb);
      expect(t.left, greaterThanOrEqualTo(track.left));
      expect(t.right, lessThanOrEqualTo(track.right));
    });
  }

  testWidgets('touch target is at least 48 dp', (tester) async {
    await tester.pumpWidget(_host(const _Harness()));
    final size = tester.getSize(find.byType(AethSwitch));
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThanOrEqualTo(48));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  });

  // S3.10 (item 4) — desktop: a compact track (smaller than the phone one)
  // that follows the page scale; the phone track stays 54×32 / 48 dp.
  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('desktop ($platform): the compact track', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: platform),
        home: const Scaffold(body: Center(child: _Harness())),
      ));
      final track = tester.getSize(
        find.byKey(const ValueKey('aeth-switch-track')),
      );
      expect(track.width, lessThan(AethSwitch.width));
      expect(track.height, lessThan(AethSwitch.height));
      expect(track.width,
          greaterThanOrEqualTo(AethSwitch.desktopWidth * AethSwitch.minScale));
      expect(track.width,
          lessThanOrEqualTo(AethSwitch.desktopWidth * AethSwitch.maxScale));
      // the knob still travels and the switch still flips on a click
      await tester.tap(find.byType(AethSwitch));
      await tester.pumpAndSettle();
      final t = tester.getRect(find.byKey(const ValueKey('aeth-switch-thumb')));
      final r = tester.getRect(find.byKey(const ValueKey('aeth-switch-track')));
      expect(t.right, lessThanOrEqualTo(r.right));
      expect(t.left, greaterThanOrEqualTo(r.left));
    });
  }

  testWidgets('phone (android): the 54×32 track is unchanged', (tester) async {
    await tester.pumpWidget(_host(const _Harness()));
    final track =
        tester.getSize(find.byKey(const ValueKey('aeth-switch-track')));
    expect(track, const Size(AethSwitch.width, AethSwitch.height));
  });
}
