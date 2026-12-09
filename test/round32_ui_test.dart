// Round 32 — regression tests for the Windows/UI items:
//  (1) not-connected red → the look-2 speed button's idle grey,
//  (3) the speed dial painter scales with its box,
//  (7) the flag wheel follows the mouse wheel / mouse drag on desktop,
//  (8) the day/night reveal origin maps into the (letterboxed) host.
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/design_tokens.dart';
import 'package:aethone/core/desktop_scroll.dart';
import 'package:aethone/core/fx/connect_ripple.dart';
import 'package:aethone/core/fx/theme_reveal.dart';
import 'package:aethone/features/home/widgets/connect_core.dart';
import 'package:aethone/features/speedtest/speed_test_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('item 1 — idle grey instead of red', () {
    test('plain not-connected states are the idle grey; failed stays red', () {
      for (final s in VpnState.values) {
        final c = connectAccentFor(s);
        final r = connectRippleInk(s);
        if (s == VpnState.connected) {
          expect(c, AethColors.accentConnected);
          expect(r, AethColors.accentConnected);
        } else if (s == VpnState.failed) {
          expect(c, AethColors.statusDisconnected);
          expect(r, AethColors.statusDisconnected);
        } else {
          expect(c, AethColors.statusIdle, reason: '$s');
          expect(r, AethColors.statusIdle, reason: '$s');
        }
      }
    });

    test('idle tokens are the speed button grey, flat, and blend to red', () {
      expect(AethColors.statusIdle, AethThemeSync.palette.homeIdleCore);
      expect(AethColors.statusIdleHalo, AethThemeSync.palette.homeIdleLayer);
      expect(AethColors.idleStops[0], AethColors.idleStops[1]);
      expect(AethColors.offStops(0), AethColors.idleStops);
      expect(AethColors.offStops(1), AethColors.redStops);
      expect(AethColors.statusIdle, isNot(AethColors.statusDisconnected));
    });
  });

  group('item 3 — speed dial scales with its box', () {
    test('scale is box width over the 216 reference width', () {
      expect(speedDialPaintScale(const Size(216, 118.5)), 1.0);
      expect(speedDialPaintScale(const Size(216 * 0.64, 118.5 * 0.64)),
          closeTo(0.64, 1e-9));
      expect(speedDialPaintScale(const Size(216 * 0.89, 105)),
          closeTo(0.89, 1e-9));
      expect(speedDialPaintScale(Size.zero), 0);
    });
  });

  group('item 7 — mouse wheel drives horizontal strips on desktop', () {
    test('dominant axis of the wheel delta', () {
      expect(DesktopHorizontalScroll.horizontalDelta(const Offset(0, 120)),
          120);
      expect(DesktopHorizontalScroll.horizontalDelta(const Offset(-80, 10)),
          -80);
      expect(DesktopHorizontalScroll.isDesktop(TargetPlatform.windows), true);
      expect(DesktopHorizontalScroll.isDesktop(TargetPlatform.android), false);
      expect(DesktopHorizontalScroll.dragDevices,
          contains(PointerDeviceKind.mouse));
    });

    Future<PageController> pumpWheel(WidgetTester tester,
        {required TargetPlatform platform,
        bool enabled = true,
        bool animate = true}) async {
      final c = PageController(viewportFraction: 0.25, initialPage: 5);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 400,
            height: 80,
            child: DesktopHorizontalScroll(
              controller: c,
              platform: platform,
              enabled: enabled,
              animate: animate,
              child: PageView.builder(
                controller: c,
                itemBuilder: (_, i) => Text('$i'),
              ),
            ),
          ),
        ),
      ));
      return c;
    }

    Future<void> wheel(WidgetTester tester, double dy) async {
      final at = tester.getCenter(find.byType(PageView));
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      pointer.hover(at);
      await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
      await tester.pumpAndSettle();
    }

    testWidgets('one notch steps exactly one page (Windows)', (tester) async {
      final c = await pumpWheel(tester, platform: TargetPlatform.windows);
      await wheel(tester, 120);
      expect(c.page!.round(), 6);
      await wheel(tester, -120);
      await wheel(tester, -120);
      expect(c.page!.round(), 4);
    });

    testWidgets('animations off jumps', (tester) async {
      final c = await pumpWheel(tester,
          platform: TargetPlatform.windows, animate: false);
      await wheel(tester, 120);
      expect(c.page, 6.0);
    });

    testWidgets('inert on Android and while locked', (tester) async {
      var c = await pumpWheel(tester, platform: TargetPlatform.android);
      await wheel(tester, 120);
      expect(c.page!.round(), 5);
      c = await pumpWheel(tester,
          platform: TargetPlatform.windows, enabled: false);
      await wheel(tester, 120);
      expect(c.page!.round(), 5);
    });

    testWidgets('a mouse drag pans the strip on Windows', (tester) async {
      final c = await pumpWheel(tester, platform: TargetPlatform.windows);
      final g = await tester.startGesture(
          tester.getCenter(find.byType(PageView)),
          kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(-150, 0));
      await g.up();
      await tester.pumpAndSettle();
      expect(c.page!.round(), greaterThan(5));
    });
  });

  group('item 8 — day/night reveal origin in a letterboxed host', () {
    testWidgets('global tap maps into the offset host space', (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.only(left: 120, top: 30),
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: const SizedBox(width: 200, height: 300),
            ),
          ),
        ),
      ));
      final box = key.currentContext!.findRenderObject()! as RenderBox;
      expect(themeRevealLocalOrigin(box, const Offset(150, 80)),
          const Offset(30, 50));
    });
  });
}
