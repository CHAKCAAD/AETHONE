/// Owner round 25 — the Look 2 timer digits must be OPTICALLY centred in
/// the connect button. Renders the real face with the bundled IRANYekanX
/// and measures the digit ink's bounding box against the face's box.
library;

import 'dart:ui' as ui;

import 'package:aethone/features/home/widgets/connection_timer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _fonts() async {
  final data = await rootBundle.load('design/fonts/IRANYekanX-Bold.ttf');
  await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
}

void main() {
  test('the ink shift constant matches the IRANYekanX metrics', () {
    // ascent 900, descent 400 /1000 em, digit ink 721 above / 10 below.
    expect(ConnectionTimerFace.digitInkShiftEm, closeTo(0.1055, 1e-4));
  });

  for (final elapsed in const [
    Duration(minutes: 5, seconds: 42),
    Duration(minutes: 0, seconds: 8),
    Duration(minutes: 38, seconds: 11),
  ]) {
    testWidgets('digits are centred both ways (${elapsed.inSeconds}s)', (
      t,
    ) async {
      await t.runAsync(_fonts);
      const side = 160.0;
      const key = Key('face');
      final start = DateTime(2026, 12, 7, 12);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: Container(
                color: const Color(0xFF000000),
                child: ConnectionTimerFace(
                  start: start,
                  now: () => start.add(elapsed),
                  size: side,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      late ByteData bytes;
      late int w, h;
      await t.runAsync(() async {
        final rb = t.renderObject(find.byKey(key)) as RenderRepaintBoundary;
        final img = await rb.toImage(pixelRatio: 2);
        w = img.width;
        h = img.height;
        bytes = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      });
      var x0 = w, x1 = -1, y0 = h, y1 = -1;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (bytes.getUint8((y * w + x) * 4) > 128) {
            if (x < x0) x0 = x;
            if (x > x1) x1 = x;
            if (y < y0) y0 = y;
            if (y > y1) y1 = y;
          }
        }
      }
      expect(x1, greaterThan(x0), reason: 'digits were drawn');
      final dx = (x0 + x1) / 2 - w / 2;
      final dy = (y0 + y1) / 2 - h / 2;
      // Within 1% of the face (1.6 dp of 160) — sub-pixel on a phone.
      expect(dy.abs() / 2, lessThan(side * 0.01), reason: 'vertical dy=$dy');
      // Horizontal: tabular digits; '1' has asymmetric side bearings, so
      // allow 2.5% there.
      expect(dx.abs() / 2, lessThan(side * 0.025), reason: 'horizontal dx=$dx');
    });
  }
}
