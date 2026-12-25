// S3.10 — Psiphon view (look 3): item 11 (the slide follows the mouse
// wheel). Host widget tests; device behaviour is NOT TESTED here.
library;

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/core/motion.dart';
import 'package:aethone/features/home/widgets/look_three.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _booth(Widget child) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 300, child: child),
        ),
      ),
    );

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

class _Calls {
  int connect = 0;
  int disconnect = 0;
}

Future<_Calls> _pumpSlide(WidgetTester t, VpnState state,
    {MotionStyle style = MotionStyle.standard}) async {
  final c = _Calls();
  await t.pumpWidget(_booth(Look3Slide(
    state: state,
    style: style,
    onConnect: () => c.connect++,
    onDisconnect: () => c.disconnect++,
  )));
  await t.pumpAndSettle();
  return c;
}

final _slide = find.byKey(const ValueKey('look3-slide'));
final _knob = find.byKey(const ValueKey('look3-knob'));

Future<void> _wheel(WidgetTester t, Offset delta, {int times = 1}) async {
  final p = TestPointer(1, PointerDeviceKind.mouse);
  final at = t.getCenter(_slide);
  await t.sendEventToBinding(p.hover(at));
  for (var i = 0; i < times; i++) {
    await t.sendEventToBinding(p.scroll(delta));
    await t.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  group('item 11 — the slide follows the mouse wheel', () {
    testWidgets('off: wheel down all the way connects once', (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, 60));
      // the knob moved toward the left (the connect end)
      expect(t.getTopLeft(_knob).dx, lessThan(x0));
      expect(c.connect, 0, reason: 'a partial wheel does not act yet');
      await _wheel(t, const Offset(0, 120), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect, 1);
      expect(c.disconnect, 0);
    });

    testWidgets('off: a short wheel springs back when the wheel goes quiet',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, 40));
      expect(t.getTopLeft(_knob).dx, lessThan(x0));
      await t.pump(look3WheelSettle + const Duration(milliseconds: 20));
      await t.pumpAndSettle();
      expect(c.connect, 0);
      expect(t.getTopLeft(_knob).dx, moreOrLessEquals(x0, epsilon: 0.5));
    });

    testWidgets('off: wheel UP does nothing (knob already at rest)',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, -200), times: 3);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect, 0);
      expect(t.getTopLeft(_knob).dx, moreOrLessEquals(x0, epsilon: 0.5));
    });

    testWidgets('sideways wheel (shift+wheel / tilt) toward the far end acts',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      await _wheel(t, const Offset(-150, 0), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect, 1);
    });

    testWidgets('connected: wheel down disconnects', (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.connected);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, 60));
      expect(t.getTopLeft(_knob).dx, greaterThan(x0));
      await _wheel(t, const Offset(0, 150), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.disconnect, 1);
      expect(c.connect, 0);
    });

    testWidgets('disconnecting: the wheel is locked like the drag',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnecting);
      final x0 = t.getTopLeft(_knob).dx;
      await _wheel(t, const Offset(0, 200), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect + c.disconnect, 0);
      expect(t.getTopLeft(_knob).dx, moreOrLessEquals(x0, epsilon: 0.5));
    });

    testWidgets('motion off: the knob still lands without animation',
        (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected,
          style: MotionStyle.off);
      await _wheel(t, const Offset(0, 200), times: 4);
      await t.pump(look3WheelSettle * 2);
      await t.pumpAndSettle();
      expect(c.connect, 1);
    });

    testWidgets('drag still works (unchanged)', (t) async {
      _phone(t);
      final c = await _pumpSlide(t, VpnState.disconnected);
      await t.drag(_slide, const Offset(-400, 0));
      await t.pumpAndSettle();
      expect(c.connect, 1);
    });
  });
}
