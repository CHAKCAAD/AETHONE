// Owner: the Home Look 2 stats row is symmetric — the UP block hugs the
// RIGHT edge with the SAME inset DOWN keeps from the LEFT edge, mirrored
// (glyph at the outer edge), in LTR and in RTL (Persian) alike.
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/home/widgets/bottom_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dir in TextDirection.values) {
    testWidgets('look 2 stats row: UP mirrors DOWN (${dir.name})', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(402 * 3, 874 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: dir,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: HomeStatsRow(
                  connected: true,
                  style: MotionStyle.values.first,
                  downBytes: 18350080,
                  upBytes: 2306867,
                  onSpeedTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Rect glyph(String key) => tester.getRect(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(SvgPicture),
        ),
      );
      Rect text(String key, String label) => tester.getRect(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.text(label),
        ),
      );
      final down = glyph('look2-stat-down');
      final up = glyph('look2-stat-up');
      // DOWN keeps its 32 px left inset; UP mirrors it on the right.
      expect(down.left, closeTo(32, 0.5));
      expect(402 - up.right, closeTo(down.left, 0.5));
      expect(up.width, closeTo(down.width, 0.01));
      // mirrored: glyph on the outer edge, text inside of it
      expect(text('look2-stat-down', 'DOWN:').left, greaterThan(down.right));
      expect(text('look2-stat-up', 'UP:').right, lessThan(up.left));
      expect(
        up.left - text('look2-stat-up', 'UP:').right,
        closeTo(text('look2-stat-down', 'DOWN:').left - down.right, 0.5),
      );
    });
  }
}
