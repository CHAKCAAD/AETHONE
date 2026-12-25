// SNI Manager 2.0 — the page (L4). A fake probe answers instantly or on a
// gate; UI tests prove the page's behaviour, not that any SNI works on a
// real network.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/sni_catalog.dart';
import 'package:aethone/connection/sni_probe.dart';
import 'package:aethone/connection/sni_scan.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/core/design_tokens.dart';
import 'package:aethone/features/settings/sni_page.dart';
import 'package:aethone/l10n/app_strings.dart';

final AppStrings _fa = AppStrings.forLocale('fa');

class _Probe extends SniProbe {
  _Probe({this.gated = false});
  final bool gated;
  final List<String> asked = [];
  final Map<String, Completer<SniProbeResult>> pending = {};
  int cancels = 0;

  @override
  Future<SniProbeResult> probe(String sni, CoreSettings core) {
    asked.add(sni);
    if (!gated) {
      return Future.value(SniProbeResult(
        sni: sni,
        health: sni == 'grok.com' ? SniHealth.healthy : SniHealth.blocked,
        latencyMs: 90,
        method: SniProbeMethod.core,
      ));
    }
    return (pending[sni] = Completer<SniProbeResult>()).future;
  }

  @override
  void cancelActive() {
    cancels++;
    for (final e in pending.entries.toList()) {
      pending.remove(e.key);
      e.value.complete(SniProbeResult(sni: e.key, health: SniHealth.cancelled));
    }
  }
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

Future<ConnectionStore> _pump(
  WidgetTester tester,
  SniProbe probe, {
  String locale = 'fa',
  double width = 402,
  CoreSettings? core,
  SniResultStore? results,
  DateTime Function()? clock,
}) async {
  tester.view.physicalSize = Size(width * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final store = ConnectionStore(engine: EngineNotWiredAdapter());
  if (core != null) store.coreSettings = core;
  await tester.pumpWidget(_booth(
    SniSettingsPage(
      store: store,
      probe: probe,
      resultStore: results ?? MemorySniResultStore(),
      clock: clock,
    ),
    locale: locale,
  ));
  await tester.pumpAndSettle();
  return store;
}

Finder _k(String k) => find.byKey(ValueKey(k), skipOffstage: false);

Future<void> _tapCard(WidgetTester tester, String host) async {
  await tester.ensureVisible(_k('sni-select-$host'));
  await tester.pumpAndSettle();
  await tester.tap(_k('sni-select-$host'));
  await tester.pumpAndSettle();
}

void main() {
  _sni22LocaleTests();
  // S3.11 item 3 — a fresh install selects the first six presets.
  testWidgets('every available name is listed; the default (first six) is '
      'selected; counter 6/6', (tester) async {
    await _pump(tester, _Probe());
    for (final sni in kMasqueSniPresets) {
      expect(_k('sni-card-$sni'), findsOneWidget, reason: sni);
    }
    expect(find.text(_fa.sni2Counter(6, 6)), findsOneWidget);
    expect(tester.getSemantics(_k('sni-card-chatgpt.com')),
        isSemantics(isSelected: true, isButton: true));
    expect(_k('sni-custom-empty'), findsOneWidget);
  });

  testWidgets('a card tap toggles only that name; Test never selects',
      (tester) async {
    final probe = _Probe();
    // a one-name selection (the pre-S3.11 default) — toggle mechanics
    final store = await _pump(tester, probe, core: CoreSettings(masqueSnis: [kDefaultMasqueSni]));
    await _tapCard(tester, 'grok.com');
    expect(selectedSnis(store.coreSettings), ['chatgpt.com', 'grok.com']);
    expect(find.text(_fa.sni2Counter(2, 6)), findsOneWidget);
    await tester.ensureVisible(_k('sni-test-github.com'));
    await tester.tap(_k('sni-test-github.com'));
    await tester.pumpAndSettle();
    expect(probe.asked, ['github.com']);
    expect(selectedSnis(store.coreSettings), ['chatgpt.com', 'grok.com']);
    expect(find.textContaining(_fa.sni2StBlocked), findsOneWidget);
    await _tapCard(tester, 'chatgpt.com');
    await _tapCard(tester, 'grok.com');
    expect(selectedSnis(store.coreSettings), isEmpty);
    expect(find.text(_fa.sni2Counter(0, 6)), findsOneWidget);
  });

  testWidgets('0/6: the group scan is disabled, a single test still works',
      (tester) async {
    final probe = _Probe();
    await _pump(tester, probe, core: CoreSettings()..masqueSnis = []);
    expect(find.text(_fa.sni2Counter(0, 6)), findsOneWidget);
    expect(_k('sni-scan-disabled'), findsOneWidget);
    await tester.tap(_k('action-sni-scan-selected'));
    await tester.pumpAndSettle();
    expect(probe.asked, isEmpty);
    await tester.ensureVisible(_k('sni-test-grok.com'));
    await tester.tap(_k('sni-test-grok.com'));
    await tester.pumpAndSettle();
    expect(probe.asked, ['grok.com']);
    expect(find.textContaining(_fa.sni2StValid(90)), findsOneWidget);
  });

  // SNI Scanner 2.2 — spec change: FIFO replaces the 6/6 refusal.
  testWidgets('6/6: a 7th pick evicts the oldest and says so', (tester) async {
    final six = kMasqueSniPresets.take(6).toList();
    final store = await _pump(tester, _Probe(),
        core: CoreSettings()..masqueSnis = List.of(six));
    expect(find.text(_fa.sni2Counter(6, 6)), findsOneWidget);
    expect(find.text(_fa.sni3FifoNote), findsOneWidget);
    await _tapCard(tester, kMasqueSniPresets[7]);
    expect(selectedSnis(store.coreSettings), [...six.skip(1), kMasqueSniPresets[7]]);
    expect(find.text(_fa.sni2Counter(6, 6)), findsOneWidget);
    expect(find.text(_fa.sni3Replaced(six[0], kMasqueSniPresets[7])),
        findsOneWidget);
  });

  testWidgets('Scan All: real progress + current domain, summary, then Top 6 '
      'replaces the selection; re-entering keeps it', (tester) async {
    final probe = _Probe(gated: true);
    final store = await _pump(tester, probe,
        core: CoreSettings()..masqueSnis = ['chess.com']);
    final total = availableSnis(store.coreSettings).length;
    expect(tester.widget<Opacity>(find.ancestor(
            of: _k('action-sni-select-top'), matching: find.byType(Opacity)).first)
        .opacity, lessThan(1), reason: 'Top 6 disabled before a full scan');
    await tester.ensureVisible(_k('action-sni-scan-all'));
    await tester.tap(_k('action-sni-scan-all'));
    await tester.pump();
    expect(find.text(_fa.sni3ScanningAll(1, total)), findsOneWidget);
    expect(tester.widget<Text>(_k('sni-scan-current')).data,
        availableSnis(store.coreSettings).first.host);
    final fast = {'grok.com': 30, 'github.com': 10, 'npmjs.com': 20};
    for (var i = 0; i < total; i++) {
      final host = probe.pending.keys.single;
      final ms = fast[host];
      probe.pending.remove(host)!.complete(SniProbeResult(
          sni: host,
          health: ms != null ? SniHealth.healthy : SniHealth.timeout,
          latencyMs: ms ?? 0,
          method: SniProbeMethod.core));
      await tester.pump();
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(probe.asked.length, total);
    expect(find.text(_fa.sni3DoneFailures(total, 3)), findsOneWidget);
    await tester.ensureVisible(_k('action-sni-select-top'));
    await tester.tap(_k('action-sni-select-top'));
    await tester.pumpAndSettle();
    expect(selectedSnis(store.coreSettings),
        ['github.com', 'npmjs.com', 'grok.com']);
    expect(find.text(_fa.sni3TopApplied(3)), findsOneWidget);
    // leave and re-enter: the selection and its FIFO order stay
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_booth(SniSettingsPage(
        store: store, probe: probe, resultStore: MemorySniResultStore())));
    await tester.pumpAndSettle();
    expect(selectedSnis(store.coreSettings),
        ['github.com', 'npmjs.com', 'grok.com']);
    expect(store.coreSettings.sniSelectionOrder,
        ['grok.com', 'npmjs.com', 'github.com']);
  });

  testWidgets('Scan All cancel: no Top 6 from a partial run; zero verified '
      'keeps the selection', (tester) async {
    final probe = _Probe(gated: true);
    final store = await _pump(tester, probe,
        core: CoreSettings()..masqueSnis = ['chess.com']);
    await tester.ensureVisible(_k('action-sni-scan-all'));
    await tester.tap(_k('action-sni-scan-all'));
    await tester.pump();
    await tester.ensureVisible(_k('sni-scan-cancel'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(_k('sni-scan-cancel'));
    await tester.pumpAndSettle();
    expect(probe.cancels, 1);
    expect(find.textContaining('اسکن لغو شد'), findsOneWidget);
    await tester.ensureVisible(_k('action-sni-select-top'));
    await tester.tap(_k('action-sni-select-top'));
    await tester.pumpAndSettle();
    expect(selectedSnis(store.coreSettings), ['chess.com']);
  });

  testWidgets('add sheet: precise errors, duplicate, then a valid add that '
      'is NOT selected', (tester) async {
    final store = await _pump(tester, _Probe());
    Future<void> open() async {
      await tester.ensureVisible(_k('sni-add'));
      await tester.tap(_k('sni-add'));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.enterText(_k('sni-add-field'), 'https://x.example.com');
    await tester.tap(_k('sni-add-confirm'));
    await tester.pumpAndSettle();
    expect(find.textContaining('بدون https://'), findsOneWidget);
    await tester.enterText(_k('sni-add-field'), 'x.example.com:443');
    await tester.tap(_k('sni-add-confirm'));
    await tester.pumpAndSettle();
    expect(find.textContaining('پورت مجاز نیست'), findsOneWidget);
    await tester.enterText(_k('sni-add-field'), 'GROK.com.');
    await tester.tap(_k('sni-add-confirm'));
    await tester.pumpAndSettle();
    expect(find.textContaining('از قبل در فهرست'), findsOneWidget);
    await tester.tap(_k('sni-add-cancel'));
    await tester.pumpAndSettle();
    expect(store.coreSettings.customSnis, isEmpty);

    await open();
    await tester.enterText(_k('sni-add-field'), ' CDN.Example.com ');
    await tester.tap(_k('sni-add-confirm'));
    await tester.pumpAndSettle();
    expect(store.coreSettings.customSnis.single.host, 'cdn.example.com');
    expect(selectedSnis(store.coreSettings), defaultSniSelection());
    expect(_k('sni-card-cdn.example.com'), findsOneWidget);
    expect(_k('sni-custom-empty'), findsNothing);
  });

  testWidgets('edit clears the old result; delete of a selected custom name '
      'fixes the counter', (tester) async {
    final core = CoreSettings(masqueSnis: [kDefaultMasqueSni]); // one-name selection — counter mechanics
    addCustomSni(core, 'a.example.com');
    toggleSni(core, 'a.example.com');
    final probe = _Probe();
    final store = await _pump(tester, probe, core: core);
    expect(find.text(_fa.sni2Counter(2, 6)), findsOneWidget);
    await tester.ensureVisible(_k('sni-test-a.example.com'));
    await tester.tap(_k('sni-test-a.example.com'));
    await tester.pumpAndSettle();
    expect(find.textContaining(_fa.sni2StBlocked), findsOneWidget);

    await tester.tap(_k('sni-more-a.example.com'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sni-edit-a.example.com')));
    await tester.pumpAndSettle();
    await tester.enterText(_k('sni-add-field'), 'b.example.com');
    await tester.tap(_k('sni-add-confirm'));
    await tester.pumpAndSettle();
    expect(selectedSnis(store.coreSettings), ['chatgpt.com', 'b.example.com']);
    expect(find.textContaining(_fa.sni2StBlocked), findsNothing,
        reason: 'the old result is gone with the old name');
    expect(find.descendant(of: _k('sni-card-b.example.com'), matching: find.text('بررسی نشده')),
        findsOneWidget);

    await tester.tap(_k('sni-more-b.example.com'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sni-delete-b.example.com')));
    await tester.pumpAndSettle();
    expect(find.textContaining('از انتخاب‌ها هم برداشته'), findsOneWidget);
    await tester.tap(_k('sni-delete-confirm'));
    await tester.pumpAndSettle();
    expect(store.coreSettings.customSnis, isEmpty);
    expect(selectedSnis(store.coreSettings), [kDefaultMasqueSni]);
    expect(find.text(_fa.sni2Counter(1, 6)), findsOneWidget);
  });

  testWidgets('presets have no edit/delete menu', (tester) async {
    await _pump(tester, _Probe());
    expect(_k('sni-more-grok.com'), findsNothing);
  });

  testWidgets('group scan: real progress, per-card status, cancel, summary',
      (tester) async {
    final probe = _Probe(gated: true);
    final store = await _pump(tester, probe,
        core: CoreSettings()..masqueSnis = ['grok.com', 'chess.com', 'github.com']);
    await tester.tap(_k('action-sni-scan-selected'));
    await tester.pump();
    expect(find.text('در حال بررسی 1 از 3'), findsOneWidget);
    expect(find.descendant(of: _k('sni-card-chess.com'), matching: find.text('در صف')),
        findsOneWidget);
    probe.pending.remove('grok.com')!.complete(const SniProbeResult(
        sni: 'grok.com', health: SniHealth.healthy, latencyMs: 60, method: SniProbeMethod.core));
    await tester.pump();
    await tester.pump();
    expect(find.text('در حال بررسی 2 از 3'), findsOneWidget);
    // changing the selection mid-scan does not change the job
    await _tapCardNoSettle(tester, 'github.com');
    expect(selectedSnis(store.coreSettings), ['grok.com', 'chess.com']);
    await tester.ensureVisible(_k('sni-scan-cancel'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(_k('sni-scan-cancel'));
    await tester.pump();
    await tester.pump();
    expect(probe.cancels, 1);
    expect(find.text('لغو شد • 1 از 3 بررسی شد'), findsOneWidget);
    expect(find.textContaining(_fa.sni2StValid(60)), findsOneWidget);
    expect(probe.asked, ['grok.com', 'chess.com']);
    await tester.pumpAndSettle();
  });

  testWidgets('a stale result is labelled stale with its age', (tester) async {
    final results = MemorySniResultStore()
      ..data = {
        'grok.com': SniScanRecord(
          host: 'grok.com',
          status: SniScanStatus.valid,
          latencyMs: 70,
          method: SniProbeMethod.core,
          at: DateTime.utc(2026, 12, 13, 9),
        ),
      };
    await _pump(tester, _Probe(),
        results: results, clock: () => DateTime.utc(2026, 12, 13, 11));
    expect(_k('sni-stale-grok.com'), findsOneWidget);
    expect(find.textContaining('2 ساعت پیش'), findsOneWidget);
  });

  testWidgets('search filters both groups', (tester) async {
    await _pump(tester, _Probe());
    await tester.enterText(_k('sni-search'), 'openai');
    await tester.pumpAndSettle();
    expect(_k('sni-card-chat.openai.com'), findsOneWidget);
    expect(_k('sni-card-grok.com'), findsNothing);
  });

  testWidgets('English, LTR, narrow phone: no overflow', (tester) async {
    final core = CoreSettings(masqueSnis: [kDefaultMasqueSni]); // one-name selection
    addCustomSni(core, 'a-very-long-subdomain-name-for-testing.cdn.some-long-example-domain.com');
    await _pump(tester, _Probe(), locale: 'en', width: 320, core: core);
    expect(find.text('1 / 6 selected'), findsOneWidget);
    expect(find.text('Scan selected names'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final light in [false, true]) {
    testWidgets('${light ? 'light' : 'night'} theme: semantic colours, '
        'accent selection, no overflow', (tester) async {
      final oldPal = AethThemeSync.palette;
      final oldLight = AethThemeSync.light;
      AethThemeSync.palette = light ? AethPal.light : AethPal.night;
      AethThemeSync.light = light;
      addTearDown(() {
        AethThemeSync.palette = oldPal;
        AethThemeSync.light = oldLight;
      });
      await _pump(tester, _Probe());
      // success ≠ accent, and the tones differ between modes
      expect(AethColors.semanticSuccess, isNot(AethColors.accent));
      expect(AethColors.semanticError, isNot(AethColors.accent));
      final card = tester.widget<AnimatedContainer>(_k('sni-card-chatgpt.com'));
      final deco = card.decoration! as BoxDecoration;
      expect(deco.color, AethColors.accentContainer);
      await tester.ensureVisible(_k('sni-test-grok.com'));
      await tester.tap(_k('sni-test-grok.com'));
      await tester.pumpAndSettle();
      final status = tester.widget<Text>(_k('sni-status-grok.com'));
      expect(status.style!.color, AethColors.semanticSuccess);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('accessibility: cards expose selected state and a label',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, _Probe(), locale: 'en');
    final s = tester.getSemantics(_k('sni-card-grok.com'));
    expect(s.label, contains('grok.com'));
    expect(s.label, contains('not selected'));
    expect(s, isSemantics(isButton: true, isSelected: false));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });
}

Future<void> _tapCardNoSettle(WidgetTester tester, String host) async {
  await tester.ensureVisible(_k('sni-select-$host'));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(_k('sni-select-$host'));
  await tester.pump();
}

void _sni22LocaleTests() {
  // SNI Scanner 2.2 — every new string in every locale; no overflow on a
  // narrow phone in RTL and LTR; fa numbers isolated (never reversed).
  for (final loc in ['fa', 'en', 'ru', 'zh', 'tk']) {
    testWidgets('2.2 strings + narrow layout: $loc', (tester) async {
      final t = AppStrings.forLocale(loc);
      for (final v in [
        t.sni3ScanAll, t.sni3SelectTop(6), t.sni3ScanningAll(12, 48),
        t.sni3Done(48, 17), t.sni3DoneFailures(48, 17),
        t.sni3Breakdown(17, 3, 4, 24), t.sni3Errors(5), t.sni3Cancelled(3, 48),
        t.sni3Failed, t.sni3TopApplied(6), t.sni3TopNone, t.sni3TopNeedsScan,
        t.sni3TopStale, t.sni3Replaced('a.com', 'b.com'), t.sni3FifoNote,
        t.sni3ScanAllNote,
      ]) {
        expect(v, isNotEmpty);
        expect(v.contains('{'), isFalse, reason: v);
      }
      if (loc == 'fa') {
        expect(t.sni3ScanningAll(12, 48), contains('\u206612 / 48\u2069'));
      }
      // tk reuses the English strings; this bare test harness has no
      // tk Material delegate (the app adds its own fallback), so the
      // layout pass runs for the other four.
      if (loc == 'tk') return;
      await _pump(tester, _Probe(), locale: loc, width: 320,
          core: CoreSettings()..masqueSnis = kMasqueSniPresets.take(6).toList());
      expect(tester.takeException(), isNull);
      expect(_k('action-sni-scan-all'), findsOneWidget);
      expect(_k('action-sni-select-top'), findsOneWidget);
    });
  }
}
