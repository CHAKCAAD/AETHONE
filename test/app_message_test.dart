// S3.10 (item 14) — the app-wide top message: position, auto-dismiss,
// close button, swipe, replacement, action, accessibility and both
// themes.
import 'package:aethone/core/app_message.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/design_tokens.dart';
import 'dart:ui' show SemanticsFlag;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app({bool disableAnimations = false, bool accessible = false}) {
  return MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: disableAnimations,
        accessibleNavigation: accessible,
      ),
      child: child!,
    ),
    home: Builder(
      builder: (context) => Builder(
        builder: (_) => Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const ValueKey('trigger'),
                onPressed: () => AppMessage.show(context, 'Saved'),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _advance(WidgetTester tester, Duration d) async {
  var left = d;
  const step = Duration(milliseconds: 50);
  while (left > Duration.zero) {
    final t = left < step ? left : step;
    await tester.pump(t);
    left -= t;
  }
}

BuildContext _ctx(WidgetTester tester) =>
    tester.element(find.byKey(const ValueKey('trigger')));

void main() {
  testWidgets('shows at the TOP of the screen and auto-dismisses', (tester) async {
    await tester.pumpWidget(_app());
    AppMessage.show(_ctx(tester), 'Saved');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final card = find.byKey(const ValueKey('app-message'));
    expect(card, findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    final screenH = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(tester.getTopLeft(card).dy, lessThan(screenH / 4));
    expect(AppMessage.isShowing, isTrue);

    // Still there just before its time…
    await _advance(tester, AppMessage.defaultDuration - const Duration(milliseconds: 400));
    expect(find.text('Saved'), findsOneWidget);
    // …gone after it (plus the exit slide).
    await _advance(tester, const Duration(milliseconds: 400) + AppMessage.transition * 2);
    expect(find.text('Saved'), findsNothing);
    expect(AppMessage.isShowing, isFalse);
  });

  testWidgets('the close button dismisses at once', (tester) async {
    await tester.pumpWidget(_app());
    AppMessage.show(_ctx(tester), 'Hello');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('app-message-close')));
    await _advance(tester, AppMessage.transition * 2);
    expect(find.text('Hello'), findsNothing);
  });

  testWidgets('a sideways swipe dismisses', (tester) async {
    await tester.pumpWidget(_app());
    AppMessage.show(_ctx(tester), 'Swipe me');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.fling(find.text('Swipe me'), const Offset(400, 0), 1500);
    await tester.pumpAndSettle();
    expect(find.text('Swipe me'), findsNothing);
    expect(AppMessage.isShowing, isFalse);
  });

  testWidgets('a flick up dismisses', (tester) async {
    await tester.pumpWidget(_app());
    AppMessage.show(_ctx(tester), 'Flick');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.fling(find.text('Flick'), const Offset(0, -60), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Flick'), findsNothing);
  });

  testWidgets('a new message replaces the current one', (tester) async {
    await tester.pumpWidget(_app());
    AppMessage.show(_ctx(tester), 'First');
    await tester.pump();
    AppMessage.show(_ctx(tester), 'Second');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-message')), findsOneWidget);
    AppMessage.hide();
    await tester.pumpAndSettle();
  });

  testWidgets('the action runs and closes the message; it stays longer', (tester) async {
    await tester.pumpWidget(_app());
    var undone = 0;
    AppMessage.show(
      _ctx(tester),
      'Removed',
      actionLabel: 'Undo',
      actionKey: const ValueKey('undo'),
      onAction: () => undone++,
    );
    await tester.pump();
    await tester.pump(AppMessage.defaultDuration + const Duration(milliseconds: 200));
    expect(find.text('Removed'), findsOneWidget, reason: 'an action note lives longer');
    await tester.tap(find.byKey(const ValueKey('undo')));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('Removed'), findsNothing);
  });

  // S3.11 item 6: accessible navigation gives MORE time than the default,
  // but never more than the 5 s cap (4 s -> 5 s, not 8 s)
  testWidgets('accessible navigation lengthens the time on screen, up to the 5 s cap', (tester) async {
    await tester.pumpWidget(_app(accessible: true));
    AppMessage.show(_ctx(tester), 'Slow reader');
    await tester.pump();
    await tester.pump(AppMessage.defaultDuration + const Duration(milliseconds: 500));
    expect(find.text('Slow reader'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('Slow reader'), findsNothing);
  });

  testWidgets('reduced motion: appears at once, no slide', (tester) async {
    await tester.pumpWidget(_app(disableAnimations: true));
    AppMessage.show(_ctx(tester), 'Still');
    await tester.pump();
    await tester.pump();
    final opacity = tester.widget<Opacity>(
      find.ancestor(of: find.byKey(const ValueKey('app-message')), matching: find.byType(Opacity)).first,
    );
    expect(opacity.opacity, 1.0);
    AppMessage.hide();
    await tester.pump();
    await tester.pump();
    expect(find.text('Still'), findsNothing);
  });

  testWidgets('a live region carrying the text; a labelled close button', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app());
    AppMessage.show(_ctx(tester), 'Copied');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final node = tester.getSemantics(find.bySemanticsLabel(RegExp('Copied')).first);
    expect(node.label, contains('Copied'));
    // ignore: deprecated_member_use
    expect(node.hasFlag(SemanticsFlag.isLiveRegion), isTrue);
    expect(find.byTooltip('Close'), findsOneWidget);
    AppMessage.hide();
    await tester.pumpAndSettle();
    handle.dispose();
  });

  for (final light in [true, false]) {
    testWidgets('renders on the ${light ? 'light' : 'night'} palette', (tester) async {
      final was = (AethThemeSync.light, AethThemeSync.palette);
      AethThemeSync.light = light;
      AethThemeSync.palette = light ? AethPal.light : AethPal.night;
      addTearDown(() {
        AethThemeSync.light = was.$1;
        AethThemeSync.palette = was.$2;
      });
      await tester.pumpWidget(_app());
      AppMessage.show(_ctx(tester), 'Theme');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final box = tester.widget<Container>(find.byKey(const ValueKey('app-message')));
      final deco = box.decoration! as BoxDecoration;
      expect(deco.color, AethColors.protoSheetBg);
      final text = tester.widget<Text>(find.byKey(const ValueKey('app-message-text')));
      expect(text.style!.color, AethColors.textPrimary);
      AppMessage.hide();
      await tester.pumpAndSettle();
    });
  }

  // ---- S3.11 item 6: no message stays longer than 5 s by itself ----
  group('S3.11 item 6 — 5 s cap', () {
    test('every kind of message is capped at 5 s; shorter ones keep their value', () {
      expect(AppMessage.maxDuration, const Duration(seconds: 5));
      expect(AppMessage.defaultDuration <= AppMessage.maxDuration, isTrue);
      expect(AppMessage.actionDuration <= AppMessage.maxDuration, isTrue);
      expect(AppMessage.effectiveDuration(), AppMessage.defaultDuration);
      expect(AppMessage.effectiveDuration(hasAction: true), const Duration(seconds: 5));
      expect(AppMessage.effectiveDuration(requested: const Duration(seconds: 8)), const Duration(seconds: 5));
      expect(AppMessage.effectiveDuration(requested: const Duration(seconds: 3)), const Duration(seconds: 3));
      // accessible navigation doubles, but never past the cap
      expect(AppMessage.effectiveDuration(accessible: true), const Duration(seconds: 5));
      expect(AppMessage.effectiveDuration(requested: const Duration(seconds: 2), accessible: true),
          const Duration(seconds: 4));
    });

    testWidgets('a caller asking for 8 s is gone after 5 s', (tester) async {
      await tester.pumpWidget(_app());
      AppMessage.show(_ctx(tester), 'Long', duration: const Duration(seconds: 8));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Long'), findsOneWidget);
      await _advance(tester, const Duration(seconds: 5) + AppMessage.transition * 2);
      expect(find.text('Long'), findsNothing);
      expect(AppMessage.isShowing, isFalse);
    });

    testWidgets('an action message is gone after 5 s too', (tester) async {
      await tester.pumpWidget(_app());
      AppMessage.show(_ctx(tester), 'Undo?', actionLabel: 'Undo', onAction: () {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Undo?'), findsOneWidget);
      await _advance(tester, const Duration(seconds: 5) + AppMessage.transition * 2);
      expect(find.text('Undo?'), findsNothing);
    });
  });
}
