// Psiphon CDN-only scanner — the page: idle, scanning with live rows, done
// (saved results), apply + undo + restore, empty / offline / blocked, the
// entry row on the Psiphon page, and the 48 dp touch targets.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/cdn_scan/cdn_probe.dart';
import 'package:aethone/connection/cdn_scan/cdn_scan_store.dart';
import 'package:aethone/connection/cdn_scan/cdn_scanner.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/features/settings/psiphon_cdn_scanner_page.dart';
import 'package:aethone/features/settings/psiphon_page.dart';
import 'package:aethone/l10n/app_strings.dart';

import 'support/cdn_scan_fakes.dart';

Widget _booth(Widget child, {String locale = 'en'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

Future<void> _surface(WidgetTester t, {double width = 402}) async {
  t.view.physicalSize = Size(width * 3, 2400 * 3);
  t.view.devicePixelRatio = 3.0;
  addTearDown(t.view.reset);
}

/// Pumps fake time without settling (the scan rings loop forever).
Future<void> _run(WidgetTester t, {int ms = 600}) async {
  for (var i = 0; i < ms ~/ 20; i++) {
    await t.pump(const Duration(milliseconds: 20));
  }
}

ConnectionStore _store() => ConnectionStore(engine: EngineNotWiredAdapter());

final _en = AppStrings.forLocale('en');

void main() {
  testWidgets('idle: one big start action, nothing to type, no list yet', (t) async {
    await _surface(t);
    final scan = fakeCdnScan(prober: ScriptedCdnProber(evenEdgesWork));
    await t.pumpWidget(_booth(PsiphonCdnScannerPage(store: _store(), controller: scan)));
    await _run(t, ms: 200);
    expect(find.text(_en.cdnScanIdleTitle), findsOneWidget);
    expect(find.text(_en.cdnScanStart), findsOneWidget);
    expect(find.text(_en.cdnScanResultsTitle), findsNothing); // no empty card
    expect(find.byType(TextField), findsNothing);
    expect(find.byKey(const ValueKey('action-cdn-use')), findsNothing);
    // ≥ 48 dp touch target.
    expect(t.getSize(find.byKey(const ValueKey('action-cdn-start'))).height,
        greaterThanOrEqualTo(48));
  });

  testWidgets('scanning: progress + live rows; «Use» enables once confirmed; '
      'stop keeps the rows', (t) async {
    await _surface(t);
    final store = _store();
    final scan = fakeCdnScan(
      prober: ScriptedCdnProber(evenEdgesWork),
      maxProbes: 100000,
      targetUsable: 1000,
    );
    await t.pumpWidget(_booth(PsiphonCdnScannerPage(store: store, controller: scan)));
    await _run(t, ms: 100);
    await t.tap(find.byKey(const ValueKey('action-cdn-start')));
    await _run(t, ms: 60);
    expect(scan.running, isTrue);
    expect(find.text(_en.cdnScanStop), findsOneWidget);

    await _run(t, ms: 900);
    expect(scan.phase, CdnScanPhase.sweep);
    expect(find.byKey(const ValueKey('cdn-status-body')), findsOneWidget);
    expect(find.textContaining(' tested • '), findsOneWidget);
    expect(scan.usableCount, greaterThan(0));
    final first = scan.top.first;
    expect(find.byKey(ValueKey('cdn-edge-${first.ip}')), findsOneWidget);
    expect(find.text(_en.cdnScanUse(scan.plan!.count)), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('action-cdn-stop')));
    await _run(t, ms: 100);
    expect(scan.phase, CdnScanPhase.stopped);
    expect(find.text(_en.cdnScanStoppedTitle), findsOneWidget);
    expect(find.byKey(ValueKey('cdn-edge-${first.ip}')), findsOneWidget);
    expect(find.text(_en.cdnScanRescan), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a run to the end shows the done state and saves it', (t) async {
    await _surface(t);
    final mem = MemoryCdnScanPersistence();
    final scan = fakeCdnScan(
        prober: ScriptedCdnProber(evenEdgesWork), persistence: mem, targetUsable: 4);
    await t.pumpWidget(_booth(PsiphonCdnScannerPage(store: _store(), controller: scan)));
    await _run(t, ms: 100);
    await t.tap(find.byKey(const ValueKey('action-cdn-start')));
    await _run(t, ms: 4000);
    expect(scan.phase, CdnScanPhase.done);
    expect(find.text(_en.cdnScanDoneTitle(scan.usableCount)), findsOneWidget);
    expect(CdnScanRecord.decode(mem.value), isNotNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('saved results: apply writes the settings, undo restores, '
      'restore brings back the originals', (t) async {
    await _surface(t);
    final now = DateTime(2026, 12, 20, 12);
    final store = _store();
    store.updateCore((c) => c
      ..cdnIps = '9.9.9.9'
      ..cdnSni = 'mine.example');
    final scan = fakeCdnScan(
      prober: ScriptedCdnProber(evenEdgesWork),
      persistence: savedCdnScan(now.subtract(const Duration(minutes: 12))),
    );
    await t.pumpWidget(_booth(PsiphonCdnScannerPage(
        store: store, controller: scan, clock: () => now)));
    await _run(t, ms: 200);
    expect(find.text(_en.cdnScanDoneTitle(10)), findsOneWidget);
    expect(find.text(_en.cdnScanSaved(_en.cdnScanAgoMin(12))), findsOneWidget);
    expect(find.text(_en.cdnScanRescan), findsOneWidget);
    final revision = cdnScanApplyRevision.value;

    final use = find.byKey(const ValueKey('action-cdn-use'));
    expect(t.getSize(use).height, greaterThanOrEqualTo(48));
    await t.tap(use);
    await _run(t, ms: 300);
    final c = store.coreSettings;
    expect(c.psiphonFronting, PsiphonFronting.cdn);
    expect(c.cdnIps.split(',').length, 10);
    expect(c.cdnIps.split(',').first, '23.48.203.10');
    expect(c.cdnSni.split(','), containsAll(['a248.e.akamai.net', 'b-cdn.net']));
    expect(c.cdnSets, contains('psiphon-akamai'));
    expect(c.cdnSets, contains('psiphon-bunny'));
    expect(cdnScanApplyRevision.value, revision + 1);
    expect(find.text(_en.cdnScanApplied(10)), findsOneWidget);
    expect(find.text(_en.cdnScanInUse), findsOneWidget);

    // Undo (snackbar) → the exact previous values.
    await t.tap(find.text(_en.cdnScanUndo));
    await _run(t, ms: 300);
    expect(c.psiphonFronting, PsiphonFronting.auto);
    expect(c.cdnIps, '9.9.9.9');
    expect(c.cdnSni, 'mine.example');
    expect(c.cdnSets, '');

    // Apply again, then «Restore previous settings».
    await t.tap(find.byKey(const ValueKey('action-cdn-use')));
    await _run(t, ms: 300);
    expect(c.psiphonFronting, PsiphonFronting.cdn);
    await t.tap(find.byKey(const ValueKey('action-cdn-restore')));
    await _run(t, ms: 300);
    expect(c.cdnIps, '9.9.9.9');
    expect(c.psiphonFronting, PsiphonFronting.auto);
    expect(find.text(_en.cdnScanRestored), findsOneWidget);
  });

  testWidgets('nothing works: the empty state explains what to do', (t) async {
    await _surface(t);
    final scan = fakeCdnScan(
      prober: ScriptedCdnProber((ip, sni, f, n) => (CdnProbeOutcome.reset, 0)),
      maxProbes: 60,
    );
    await t.pumpWidget(_booth(PsiphonCdnScannerPage(store: _store(), controller: scan)));
    await _run(t, ms: 100);
    await t.tap(find.byKey(const ValueKey('action-cdn-start')));
    await _run(t, ms: 3000);
    expect(scan.phase, CdnScanPhase.empty);
    expect(find.text(_en.cdnScanEmptyTitle), findsOneWidget);
    expect(find.text(_en.cdnScanEmpty), findsOneWidget);
    expect(find.text(_en.cdnScanRescan), findsOneWidget);
  });

  testWidgets('no network: the offline state', (t) async {
    await _surface(t);
    final scan = fakeCdnScan(
      prober: ScriptedCdnProber((ip, sni, f, n) => (CdnProbeOutcome.unreachable, 0)),
    );
    await t.pumpWidget(_booth(PsiphonCdnScannerPage(store: _store(), controller: scan)));
    await _run(t, ms: 100);
    await t.tap(find.byKey(const ValueKey('action-cdn-start')));
    await _run(t, ms: 3000);
    expect(scan.phase, CdnScanPhase.offline);
    expect(find.text(_en.cdnScanOfflineTitle), findsOneWidget);
  });

  testWidgets('a tunnel that would carry the probes: «Disconnect first»', (t) async {
    await _surface(t);
    final prober = ScriptedCdnProber(evenEdgesWork);
    final scan = fakeCdnScan(prober: prober, allowed: () => false);
    await t.pumpWidget(_booth(PsiphonCdnScannerPage(
        store: _store(), controller: scan, allowed: () => false)));
    await _run(t, ms: 100);
    await t.tap(find.byKey(const ValueKey('action-cdn-start')));
    await _run(t, ms: 200);
    expect(find.text(_en.cdnScanBlockedTitle), findsOneWidget);
    expect(prober.total, 0);
  });

  testWidgets('Persian: the page renders RTL with the Persian strings at 320 dp',
      (t) async {
    await _surface(t, width: 320);
    final fa = AppStrings.forLocale('fa');
    final now = DateTime(2026, 12, 20, 12);
    final scan = fakeCdnScan(
      prober: ScriptedCdnProber(evenEdgesWork),
      persistence: savedCdnScan(now),
    );
    await t.pumpWidget(_booth(
        PsiphonCdnScannerPage(store: _store(), controller: scan, clock: () => now),
        locale: 'fa'));
    await _run(t, ms: 200);
    expect(find.text(fa.cdnScanTitle), findsWidgets);
    expect(find.text(fa.cdnScanUse(10)), findsOneWidget);
    expect(t.takeException(), isNull); // no overflow at 320 dp
  });

  testWidgets('the Psiphon page offers the scanner and reflects an apply', (t) async {
    await _surface(t);
    final store = _store();
    await t.pumpWidget(_booth(PsiphonSettingsPage(store: store)));
    await _run(t, ms: 400);
    final row = find.byKey(const ValueKey('nav-cdn-scanner'));
    expect(row, findsOneWidget);
    expect(find.text(_en.cdnScanEntryTitle), findsOneWidget);
    expect(find.text(_en.cdnScanEntryDesc), findsOneWidget);

    // An apply elsewhere: the fields show the written values, the row the count.
    store.updateCore((c) => c
      ..psiphonFronting = PsiphonFronting.cdn
      ..cdnIps = '1.2.3.4,5.6.7.8'
      ..cdnSni = 'a248.e.akamai.net');
    cdnScanApplyRevision.value++;
    await _run(t, ms: 300);
    expect(find.text(_en.cdnScanEntryInUse(2)), findsOneWidget);
    final ips = t.widget<TextField>(find.byKey(const ValueKey('field-cdn-ips')));
    expect(ips.controller!.text, '1.2.3.4,5.6.7.8');

    // Typing in a field does not rebuild it away (focus/text kept).
    await t.enterText(find.byKey(const ValueKey('field-cdn-ips')), '1.2.3.4');
    await _run(t, ms: 100);
    expect(store.coreSettings.cdnIps, '1.2.3.4');
    expect(t.widget<TextField>(find.byKey(const ValueKey('field-cdn-ips')))
        .controller!.text, '1.2.3.4');
  });
}
