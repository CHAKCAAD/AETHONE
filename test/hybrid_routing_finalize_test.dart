/// Hybrid routing UX — finalization checks:
///  * no glyph the bundled IRANYekanX font lacks (→ ← · — …) is drawn on
///    the hybrid pages in fa / en (the font's own cmap is read here);
///  * editing an INACTIVE protocol while connected changes nothing of the
///    active one: its rules, its identity, its state, the persisted blob,
///    and the document the engine receives stay byte-identical;
///  * the protocol switcher keeps the selected chip in view (open, switch,
///    LTR + RTL, narrow widths).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aethone/app.dart';
import 'package:aethone/connection/app_catalog.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_app_selection.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/features/settings/hybrid_app_picker_page.dart';
import 'package:aethone/features/settings/hybrid_route_widgets.dart';
import 'package:aethone/features/settings/hybrid_routing_page.dart';
import 'package:aethone/features/settings/routing_page.dart';
import 'package:aethone/features/settings/settings_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _tg = 'org.telegram.messenger';
const _ig = 'com.instagram.android';
const _wa = 'com.whatsapp';
const _engineChannel = MethodChannel('aethone/engine');

class _Catalog implements AppCatalogChannel {
  @override
  Future<List<InstalledApp>> installedApps() async => const [
        InstalledApp(packageName: _tg, label: 'Telegram'),
        InstalledApp(packageName: _ig, label: 'Instagram'),
        InstalledApp(packageName: _wa, label: 'WhatsApp'),
        InstalledApp(packageName: 'com.android.chrome', label: 'Chrome', isSystem: true),
      ];

  @override
  Future<Map<String, Uint8List>> appIcons(List<String> p, int s) async => const {};
}

/// The real platform adapter (so the store's live-push path runs exactly
/// as in the app: `engine is PlatformEngineAdapter`), with only the
/// connect walk replaced: it lands `connected` at once. Everything the
/// store sends to the native side still goes through the mocked
/// `aethone/engine` channel and is recorded by the test.
class _LiveAdapter extends PlatformEngineAdapter {
  final StreamController<EngineEvent> _events = StreamController<EngineEvent>.broadcast();

  @override
  Stream<EngineEvent> get events => _events.stream;

  @override
  Future<void> connect() async {
    _events.add(const EngineStateChanged(VpnState.connecting));
    await Future<void>.delayed(Duration.zero);
    _events.add(const EngineStateChanged(VpnState.connected));
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<void> disconnect() async {
    _events.add(const EngineStateChanged(VpnState.disconnected));
  }

  @override
  Future<int?> measurePing() async => null;
}

Widget _booth(Widget child, {String locale = 'fa'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

Future<void> _surface(WidgetTester tester, {double width = 402, double height = 874}) async {
  tester.view.physicalSize = Size(width * 3, height * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

HybridRule _r(String id, HybridRuleKind k, String v, String t, {bool enabled = true, String? label}) =>
    HybridRule(id: id, kind: k, value: v, tunnel: t, enabled: enabled, label: label);

// ---------------------------------------------------------------------------
// the font's character map (TrueType 'cmap', formats 4 and 12)
// ---------------------------------------------------------------------------

Set<int> _cmap(String path) {
  final b = ByteData.sublistView(File(path).readAsBytesSync());
  final numTables = b.getUint16(4);
  int? cmap;
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + 16 * i;
    final tag = String.fromCharCodes([for (var j = 0; j < 4; j++) b.getUint8(rec + j)]);
    if (tag == 'cmap') cmap = b.getUint32(rec + 8);
  }
  final out = <int>{};
  final n = b.getUint16(cmap! + 2);
  for (var i = 0; i < n; i++) {
    final sub = cmap + b.getUint32(cmap + 4 + 8 * i + 4);
    final format = b.getUint16(sub);
    if (format == 4) {
      final segX2 = b.getUint16(sub + 6);
      final ends = sub + 14;
      final starts = ends + segX2 + 2;
      final deltas = starts + segX2;
      final ranges = deltas + segX2;
      for (var k = 0; k < segX2 ~/ 2; k++) {
        final end = b.getUint16(ends + 2 * k);
        final start = b.getUint16(starts + 2 * k);
        final delta = b.getInt16(deltas + 2 * k);
        final rangeOff = b.getUint16(ranges + 2 * k);
        for (var c = start; c <= end && c != 0xFFFF; c++) {
          int glyph;
          if (rangeOff == 0) {
            glyph = (c + delta) & 0xFFFF;
          } else {
            final at = ranges + 2 * k + rangeOff + 2 * (c - start);
            glyph = b.getUint16(at);
            if (glyph != 0) glyph = (glyph + delta) & 0xFFFF;
          }
          if (glyph != 0) out.add(c);
        }
      }
    } else if (format == 12) {
      final groups = b.getUint32(sub + 12);
      for (var g = 0; g < groups; g++) {
        final at = sub + 16 + 12 * g;
        for (var c = b.getUint32(at); c <= b.getUint32(at + 4); c++) {
          out.add(c);
        }
      }
    }
  }
  return out;
}

/// Invisible format characters (ZWNJ, LRM/RLM, isolates, …) are never
/// drawn, so a font needs no glyph for them.
bool _invisible(int c) =>
    (c >= 0x200B && c <= 0x200F) ||
    (c >= 0x202A && c <= 0x202E) ||
    (c >= 0x2066 && c <= 0x2069) ||
    c == 0xFEFF ||
    c == 0xFFFC || // a WidgetSpan placeholder (the chevron icon)
    c == 0x0A;

/// Every character drawn by a RichText under the screen that the font has
/// no glyph for, with the text it appears in.
Map<String, String> _missingGlyphs(WidgetTester tester, Set<int> font, {Finder? within}) {
  final out = <String, String>{};
  final texts = within == null
      ? find.byType(RichText)
      : find.descendant(of: within, matching: find.byType(RichText));
  for (final e in texts.evaluate()) {
    final text = (e.widget as RichText).text.toPlainText(includeSemanticsLabels: false);
    for (final c in text.runes) {
      if (_invisible(c) || font.contains(c)) continue;
      out[String.fromCharCode(c)] = text;
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// a connected store with a recorded engine channel
// ---------------------------------------------------------------------------

class _Harness {
  _Harness(this.store, this.sent);
  final ConnectionStore store;
  final List<String> sent; // every policy document sent with hybridRoutingUpdate
}

Map<String, List<HybridRule>> _seed() => {
      'psiphonChain': [
        _r('app:$_tg', HybridRuleKind.app, _tg, 'warp', label: 'Telegram'),
        _r('pin', HybridRuleKind.app, _ig, 'psiphon', label: 'Instagram'), // legacy pin
        _r('d1', HybridRuleKind.domain, 'google.com', 'warp'),
        _r('c1', HybridRuleKind.cidr, '1.1.1.0/24', 'warp', enabled: false),
      ],
      'torChain': [
        _r('app:$_wa', HybridRuleKind.app, _wa, 'warp', label: 'WhatsApp'),
      ],
    };

Future<_Harness> _connected({ProtocolId active = ProtocolId.psiphonChain}) async {
  final sent = <String>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_engineChannel,
      (call) async {
    switch (call.method) {
      case 'hybridRoutingUpdate':
        sent.add((call.arguments as Map)['policy'] as String);
        return {'ok': true, 'live': true, 'activeRules': 2, 'routed': {'psiphon': 12, 'warp': 3}, 'hits': {}};
      case 'hybridRoutingStatus':
        return {'live': true, 'activeRules': 2, 'routed': {'psiphon': 12, 'warp': 3}, 'hits': {}};
    }
    return null;
  });
  addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_engineChannel, null));
  final store = ConnectionStore(engine: _LiveAdapter());
  store.selectedProtocol = active;
  store.connectionMode = ConnectionMode.tunnel;
  store.hybridRules = _seed();
  await store.connect();
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(store.state, VpnState.connected);
  expect(store.hybridLive(active), isTrue);
  return _Harness(store, sent);
}

String _rulesJson(ConnectionStore store, ProtocolId p) =>
    jsonEncode([for (final r in store.hybridRulesFor(p)) r.toJson()]);

/// What the persisted settings blob holds for [p] after a save.
Future<Object?> _persisted(ConnectionStore store, ProtocolId p) async {
  await SettingsPersistence().save(store);
  final prefs = await SharedPreferences.getInstance();
  return (jsonDecode(prefs.getString(SettingsKeys.hybridRules)!) as Map)[p.name];
}

/// Everything about the ACTIVE protocol an edit elsewhere must not move.
class _ActiveSnapshot {
  _ActiveSnapshot(this.selected, this.state, this.rules, this.persisted, this.document);
  final ProtocolId selected;
  final VpnState state;
  final String rules;
  final String persisted;
  final String document; // the exact policy string the engine is sent

  static Future<_ActiveSnapshot> of(ConnectionStore store) async {
    final p = store.selectedProtocol;
    return _ActiveSnapshot(
      p,
      store.state,
      _rulesJson(store, p),
      jsonEncode(await _persisted(store, p)),
      HybridRouting.policyJson(p, store.hybridRulesFor(p))!,
    );
  }

  Future<void> expectUnchanged(ConnectionStore store, List<String> sent, {required String after}) async {
    expect(store.selectedProtocol, selected, reason: '$after: the active protocol is still the active one');
    expect(store.effectiveProtocol, selected, reason: after);
    expect(store.state, state, reason: '$after: still connected');
    expect(store.hybridLive(selected), isTrue, reason: after);
    expect(_rulesJson(store, selected), rules, reason: '$after: active rules in memory');
    expect(jsonEncode(await _persisted(store, selected)), persisted, reason: '$after: active rules persisted');
    for (final doc in sent) {
      expect(doc, document, reason: '$after: every document sent to the engine is the active one, byte-identical');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppCatalog savedCatalog;
  late Duration savedWarmup;
  setUp(() {
    debugShowHybridRouting = true;
    savedCatalog = AppCatalog.instance;
    savedWarmup = ConnectionStore.pingWarmup;
    ConnectionStore.pingWarmup = const Duration(days: 1);
    AppCatalog.instance = AppCatalog(channel: _Catalog(), batchDelay: Duration.zero);
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    debugShowHybridRouting = false;
    AppCatalog.instance = savedCatalog;
    ConnectionStore.pingWarmup = savedWarmup;
  });

  // -------------------------------------------------------------------------
  group('glyphs: nothing the bundled font lacks is drawn (fa + en)', () {
    final font = _cmap('design/fonts/IRANYekanX-Regular.ttf');

    test('the font really lacks → ← · — – and has • ، ؛ (why the pages avoid the former)', () {
      for (final g in hxGlyphsMissingFromFont) {
        expect(font.contains(g.runes.single), isFalse, reason: 'U+${g.runes.single.toRadixString(16)}');
      }
      for (final g in ['\u2022', '\u060C', '\u061B', '>', '/']) {
        expect(font.contains(g.runes.single), isTrue, reason: g);
      }
      // every weight the app wires has the same coverage for these
      for (final w in ['Light', 'Medium', 'DemiBold', 'Bold', 'ExtraBold']) {
        final f = _cmap('design/fonts/IRANYekanX-$w.ttf');
        for (final g in hxGlyphsMissingFromFont) {
          expect(f.contains(g.runes.single), isFalse, reason: '$w $g');
        }
        expect(f.contains(0x2022), isTrue, reason: w);
      }
    });

    test('hxFontSafe maps the separators to ones the font has', () {
      expect(hxFontSafe('a · b', rtl: false), 'a \u2022 b');
      expect(hxFontSafe('blocked — it never goes direct', rtl: false), 'blocked; it never goes direct');
      expect(hxFontSafe('الف — ب', rtl: true), 'الف\u061B ب');
      for (final s in ['x·y', 'x — y', 'x–y', 'x—y']) {
        for (final rtl in [false, true]) {
          final out = hxFontSafe(s, rtl: rtl);
          expect(out.runes.where((c) => hxGlyphsMissingFromFont.contains(String.fromCharCode(c))), isEmpty,
              reason: '$s → $out');
        }
      }
    });

    for (final locale in ['fa', 'en']) {
      testWidgets('$locale: technical details, rule rows, route map, switcher, picker', (tester) async {
        await _surface(tester, height: 3000);
        late _Harness h;
        await tester.runAsync(() async => h = await _connected());
        await tester.pumpWidget(_booth(HybridRoutingPage(store: h.store, profile: ProtocolId.psiphonChain), locale: locale));
        await tester.pump();
        await tester.runAsync(() => h.store.refreshHybridStatus());
        await tester.pump(const Duration(milliseconds: 600));

        // the technical-details tunnel lines draw hops + chevrons, the
        // live flow counter carries a bullet, and the priority note's
        // arrows are chevron icons
        expect(find.byKey(const ValueKey('hx-route-label-psiphon')), findsWidgets);
        expect(find.byKey(const ValueKey('hx-route-label-warp')), findsWidgets);
        expect(find.text('\u2022 12'), findsOneWidget);
        final arrows = find.byKey(const ValueKey('hx-arrow-text'));
        expect(arrows, findsNWidgets(2)); // priority + limits notes
        final chevrons = find.descendant(of: arrows.first, matching: find.byType(SvgGlyph));
        expect(chevrons, findsNWidgets(4), reason: 'app, exact, wildcard, IP, default: 4 arrows');
        final glyph = tester.widget<SvgGlyph>(chevrons.first);
        expect(glyph.asset, locale == 'fa' ? AppAssets.iconLeft2 : AppAssets.iconRight2,
            reason: 'chevrons point in the reading direction');

        expect(_missingGlyphs(tester, font), isEmpty);

        // an inactive, empty protocol page and the routing list
        await tester.pumpWidget(_booth(HybridRoutingPage(store: h.store, profile: ProtocolId.torReverse), locale: locale));
        await tester.pump(const Duration(milliseconds: 600));
        expect(_missingGlyphs(tester, font), isEmpty);
        // (the routing page's older sections are not part of this work;
        // only its hybrid protocol tiles are checked)
        await tester.pumpWidget(_booth(RoutingSettingsPage(store: h.store), locale: locale));
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(HxProfileTile), findsNWidgets(6)); // v1.2: + the Lantern pair
        expect(_missingGlyphs(tester, font, within: find.byType(HxProfileTile)), isEmpty);

        // the app picker
        await tester.pumpWidget(_booth(HybridRoutingPage(store: h.store, profile: ProtocolId.psiphonChain), locale: locale));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-add-apps')));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(find.byKey(const ValueKey('action-hybrid-add-apps')));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(HybridAppPickerPage), findsOneWidget);
        expect(_missingGlyphs(tester, font), isEmpty);

        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => h.store.disconnect());
      });
    }
  });
  // -------------------------------------------------------------------------
  group('editing an INACTIVE protocol while connected', () {
    test('store: every edit of every inactive protocol leaves the active one byte-identical', () async {
      final h = await _connected(active: ProtocolId.psiphonChain);
      final store = h.store;
      final before = await _ActiveSnapshot.of(store);
      // what the engine holds right now: one explicit push of the active set
      await store.pushHybridRules();
      expect(h.sent, [before.document]);
      final inactive = [for (final p in HybridAppSelection.profiles) if (p != before.selected) p];
      var edits = 0;
      for (final p in inactive) {
        final other = {for (final q in HybridAppSelection.profiles) if (q != p) q: _rulesJson(store, q)};
        final steps = <String, List<HybridRule> Function()>{
          'choose apps': () => HybridAppSelection.withChosen(p, store.hybridRulesFor(p), {_tg, _ig, _wa}),
          'un-choose one': () => HybridAppSelection.withApp(p, store.hybridRulesFor(p), _ig, chosen: false),
          'copy from the active protocol': () => HybridAppSelection.copyChosen(
              from: before.selected,
              fromRules: store.hybridRulesFor(before.selected),
              to: p,
              toRules: store.hybridRulesFor(p)),
          'add a website rule': () => [
                ...store.hybridRulesFor(p),
                _r('w-${p.name}', HybridRuleKind.domain, 'example.org', HybridAppSelection.secondRoute(p).id),
              ],
          'clear chosen apps': () => HybridAppSelection.clearChosen(p, store.hybridRulesFor(p)),
          'reset the protocol': () => const [],
        };
        for (final step in steps.entries) {
          final next = step.value();
          await store.setHybridRules(p, next);
          edits++;
          expect(_rulesJson(store, p), jsonEncode([for (final r in next) r.toJson()]),
              reason: '${p.name} ${step.key}: the edit itself is saved');
          await before.expectUnchanged(store, h.sent, after: '${p.name} ${step.key}');
          // and no OTHER protocol moved either
          for (final q in other.keys) {
            expect(_rulesJson(store, q), other[q], reason: '${p.name} ${step.key} vs ${q.name}');
          }
          // the inactive protocol is never routed, never sent
          expect(store.hybridLive(p), isFalse);
          expect(h.sent.where((d) => (jsonDecode(d) as Map)['profile'] == p.name), isEmpty);
        }
      }
      // The store re-sends the active document after any edit (its live
      // push does not look at which profile was edited) — measured here:
      // one identical re-send per edit, never a different document. The
      // native side (HybridRouter.update) rebuilds the same policy from
      // the same document and keeps its flow counters, so the re-send is
      // a no-op for routing.
      expect(h.sent, hasLength(1 + edits));
      expect(h.sent.toSet(), {before.document});
      await store.disconnect();
    });

    testWidgets('UI: picker, clear + undo and reset on an inactive protocol page keep the engine document identical',
        (tester) async {
      await _surface(tester, height: 1600);
      late _Harness h;
      await tester.runAsync(() async => h = await _connected(active: ProtocolId.torChain));
      final store = h.store;
      late _ActiveSnapshot before;
      await tester.runAsync(() async => before = await _ActiveSnapshot.of(store));

      await tester.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.psiphonReverse), locale: 'en'));
      await tester.pumpAndSettle();
      expect(tester.widget<HxStatusBadge>(find.byKey(const ValueKey('hx-status-badge'))).active, isFalse);

      // pick two apps in the picker and save
      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-add-apps')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-add-apps')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hybrid-pick-$_tg')));
      await tester.tap(find.byKey(const ValueKey('hybrid-pick-$_ig')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-picker-save')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-picker-save')));
      await tester.pumpAndSettle();
      expect(HybridAppSelection.chosen(ProtocolId.psiphonReverse, store.hybridRulesFor(ProtocolId.psiphonReverse)),
          {_tg, _ig});
      await tester.runAsync(() => before.expectUnchanged(store, h.sent, after: 'picker save'));

      // clear (with its undo toast) and undo
      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-clear-apps')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-clear-apps')));
      await tester.pumpAndSettle();
      expect(store.hybridRulesFor(ProtocolId.psiphonReverse), isEmpty);
      await tester.runAsync(() => before.expectUnchanged(store, h.sent, after: 'clear'));
      await tester.tap(find.byKey(const ValueKey('hx-undo')));
      await tester.pumpAndSettle();
      expect(HybridAppSelection.chosen(ProtocolId.psiphonReverse, store.hybridRulesFor(ProtocolId.psiphonReverse)),
          {_tg, _ig});
      await tester.runAsync(() => before.expectUnchanged(store, h.sent, after: 'undo'));

      // reset this (inactive) protocol
      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-reset-profile')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-reset-profile')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hx-dialog-confirm')));
      await tester.pumpAndSettle();
      expect(store.hybridRulesFor(ProtocolId.psiphonReverse), isEmpty);
      await tester.runAsync(() => before.expectUnchanged(store, h.sent, after: 'reset'));

      expect(h.sent, isNotEmpty, reason: 'the live push path really ran');
      expect(_rulesJson(store, ProtocolId.psiphonChain), jsonEncode([for (final r in _seed()['psiphonChain']!) r.toJson()]),
          reason: 'the third protocol is untouched too');
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => store.disconnect());
    });
  });
  // -------------------------------------------------------------------------
  group('protocol switcher keeps the edited chip in view', () {
    Rect viewport(WidgetTester t) => t.getRect(find.byKey(const ValueKey('hx-switcher-scroll')));
    Rect chip(WidgetTester t, ProtocolId p) => t.getRect(find.byKey(ValueKey('hybrid-switch-${p.name}')));
    void expectInView(WidgetTester t, ProtocolId p, String why) {
      final v = viewport(t);
      final c = chip(t, p);
      expect(c.left >= v.left - 0.5 && c.right <= v.right + 0.5, isTrue,
          reason: '$why: chip ${p.name} $c is not fully inside the row $v');
    }

    for (final locale in ['fa', 'en']) {
      for (final width in [280.0, 320.0, 360.0, 402.0]) {
        testWidgets('$locale @ ${width.toInt()} dp: on open and on every switch', (tester) async {
          await _surface(tester, width: width, height: 900);
          final store = ConnectionStore(engine: EngineNotWiredAdapter());
          store.selectedProtocol = ProtocolId.psiphonChain;
          store.hybridRules = _seed();
          // open on the LAST chip (the one furthest from the row's start;
          // v1.2 — the Lantern pair now closes the row)
          await tester.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.lanternReverse), locale: locale));
          await tester.pumpAndSettle();
          final scroll = tester.state<ScrollableState>(find.descendant(
              of: find.byKey(const ValueKey('hx-switcher-scroll')), matching: find.byType(Scrollable)));
          if (width <= 360) {
            expect(scroll.position.maxScrollExtent, greaterThan(0), reason: 'the row really overflows here');
          }
          expect(scroll.position.axisDirection,
              locale == 'fa' ? AxisDirection.left : AxisDirection.right, reason: 'row follows the reading direction');
          expectInView(tester, ProtocolId.lanternReverse, 'on open');
          final top = tester.getTopLeft(find.byKey(const ValueKey('hx-switcher-scroll'))).dy;

          // a real tap on a neighbour chip, on the part of it the row shows
          // (with six chips the long English neighbour can sit half outside)
          {
            final v = viewport(tester);
            final c = chip(tester, ProtocolId.lanternChain);
            final l = c.left < v.left ? v.left : c.left;
            final r = c.right > v.right ? v.right : c.right;
            expect(r - l, greaterThan(24), reason: 'the neighbour chip is reachable on screen');
            await tester.tapAt(Offset((l + r) / 2, c.center.dy));
          }
          await tester.pumpAndSettle();
          expect(tester.widget<HxProfileSwitcher>(find.byType(HxProfileSwitcher)).editing, ProtocolId.lanternChain);
          expectInView(tester, ProtocolId.lanternChain, 'after tapping lanternChain');

          // then every protocol in turn, through the switcher's own callback
          for (final p in [ProtocolId.psiphonChain, ProtocolId.torReverse, ProtocolId.lanternReverse, ProtocolId.torChain, ProtocolId.psiphonReverse]) {
            tester.widget<HxProfileSwitcher>(find.byType(HxProfileSwitcher)).onSelect(p);
            await tester.pumpAndSettle();
            expect(tester.widget<HxProfileSwitcher>(find.byType(HxProfileSwitcher)).editing, p);
            expectInView(tester, p, 'after switching to ${p.name}');
          }
          // only the chip row moved — the page itself did not scroll
          expect(tester.getTopLeft(find.byKey(const ValueKey('hx-switcher-scroll'))).dy, top);
          expect(store.selectedProtocol, ProtocolId.psiphonChain, reason: 'switching chips never activates');
        });
      }
    }
  });
}
