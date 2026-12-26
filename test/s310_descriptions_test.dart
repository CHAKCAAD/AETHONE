/// S3.10 (item 7) — long settings descriptions collapse to one line with a
/// «more» toggle (expand in place), a hover tooltip on desktop; a short
/// one stays whole; the screen reader always gets the whole text.
library;

import 'package:aethone/features/settings/settings_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _long = 'This is a long description that explains a setting in detail, '
    'so long that it would wrap over several lines and break the row.';

Widget _host({TargetPlatform platform = TargetPlatform.android, String desc = _long, bool reduce = false}) =>
    MaterialApp(
      theme: ThemeData(platform: platform),
      home: MediaQuery(
        data: MediaQueryData(size: const Size(400, 800), disableAnimations: reduce),
        child: Scaffold(
          body: SettingToggleRow(title: 'Title', description: desc, value: false, onChanged: (_) {}),
        ),
      ),
    );

void main() {
  testWidgets('a short description shows whole, no toggle', (t) async {
    await t.pumpWidget(_host(desc: 'Short and sweet.'));
    expect(find.text('Short and sweet.'), findsOneWidget);
    expect(find.byKey(const ValueKey('collapsible-desc-toggle')), findsNothing);
  });

  testWidgets('a long one is one line until opened; the toggle opens and closes it', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(_host());
    final text = find.byKey(const ValueKey('collapsible-desc-text'));
    expect(t.widget<Text>(text).maxLines, 1);
    final closedH = t.getSize(text).height;
    // the screen reader reads the WHOLE text while collapsed
    expect(find.bySemanticsLabel(RegExp('so long that it would wrap')), findsOneWidget);
    expect(find.bySemanticsLabel('Show description'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('collapsible-desc-toggle')));
    await t.pumpAndSettle();
    expect(t.widget<Text>(text).maxLines, isNull);
    expect(t.getSize(text).height, greaterThan(closedH));
    expect(find.bySemanticsLabel('Hide description'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('collapsible-desc-toggle')));
    await t.pumpAndSettle();
    expect(t.widget<Text>(text).maxLines, 1);
    handle.dispose();
  });

  testWidgets('desktop: the collapsed line has a hover tooltip with the whole text', (t) async {
    await t.pumpWidget(_host(platform: TargetPlatform.windows));
    expect(find.byWidgetPredicate((w) => w is Tooltip && w.message == _long), findsOneWidget);
  });

  testWidgets('reduced motion: opening is instant', (t) async {
    await t.pumpWidget(_host(reduce: true));
    final text = find.byKey(const ValueKey('collapsible-desc-text'));
    final closedH = t.getSize(text).height;
    await t.tap(find.byKey(const ValueKey('collapsible-desc-toggle')));
    await t.pump();
    await t.pump();
    expect(t.widget<Text>(text).maxLines, isNull);
    // no animated reveal: the full height is there on the next frame
    expect(t.getSize(text).height, greaterThan(closedH));
  });
}
