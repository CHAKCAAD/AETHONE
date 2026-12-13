/// Issue #16 item 3 — the «به‌روزرسانی» page: versions, the manual check,
/// release notes as plain text, the fail-closed refusal, the settings entry
/// + search index, and the five-language string table.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/features/settings/updates_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:aethone/updater/update_controller.dart';
import 'package:aethone/updater/update_service.dart';

import 'support/fake_updater.dart';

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

Future<void> _surface(WidgetTester tester) async {
  tester.view.physicalSize = const Size(402 * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

ConnectionStore _store() => ConnectionStore(engine: EngineNotWiredAdapter());

UpdateController _controller(FakeUpdateHttp http, FakeUpdaterPlatform p) {
  SharedPreferences.setMockInitialValues({});
  return UpdateController(
    service: UpdateService(
      http: http,
      platform: p,
      prefs: SharedPreferences.getInstance(),
      sleep: (_) async {},
    ),
  );
}

/// Runs a controller call to completion inside the fake-async test zone
/// (every seam is fake, so pumping drives it).
Future<void> _drive(WidgetTester tester, Future<void> f) async {
  var done = false;
  f.whenComplete(() => done = true);
  for (var i = 0; i < 50 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done, isTrue);
  await tester.pumpAndSettle();
}

void main() {
  test('every updater string resolves in all five locales', () {
    for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
      final s = AppStrings.forLocale(l);
      final en = AppStrings.forLocale('en');
      for (final k in updaterStringKeys) {
        expect(s.updaterRaw(k), isNotEmpty, reason: '$l/$k');
        if (l != 'en' && !k.startsWith('updDownloading')) {
          // a real translation, not an English copy
          expect(s.updaterRaw(k) == en.updaterRaw(k) && l != 'en', isFalse, reason: '$l/$k');
        }
      }
      expect(s.updAvailable('1.0.6'), contains('1.0.6'));
      expect(s.updDownloading('42'), contains('42'));
      expect(s.updDialogBody('1.0.6', '1.0.5'), allOf(contains('1.0.6'), contains('1.0.5')));
      for (final f in UpdateFailure.values) {
        expect(updateFailureText(s, f), isNotEmpty);
      }
    }
  });

  testWidgets('Android: check → notes (plain) → download; no checksum → refused',
      (tester) async {
    await _surface(tester);
    final http = FakeUpdateHttp((u, h) {
      if (u.host == 'api.github.com') {
        return jsonResponse(releaseJson(withApkChecksums: false));
      }
      // the real 1.0.5 layout: SHA256SUMS*.txt cover the .exe only
      return textResponse(
        '2df6d55ef5dbc259ab54472dae322a05cee49afcee6b1a570e0b6c58ad3507ea  aethone-1.0.6-windows-x64-setup.exe\r\n',
      );
    });
    final dir = Directory.systemTemp.createTempSync('updw');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = _controller(http, FakeUpdaterPlatform(updatesDir: dir.path));
    await tester.pumpWidget(
      _booth(UpdatesSettingsPage(store: _store(), controller: c)),
    );
    await tester.pumpAndSettle();

    expect(find.text('به‌روزرسانی'), findsWidgets);
    expect(find.text('1.0.5'), findsOneWidget); // installed
    expect(find.text('—'), findsOneWidget); // latest unknown yet
    expect(find.byKey(const ValueKey('toggle-upd-auto')), findsOneWidget);

    await _drive(tester, c.checkNow());
    expect(find.text('1.0.6'), findsOneWidget);
    expect(find.text('نسخهٔ 1.0.6 در دسترس است.'), findsOneWidget);
    final notes = tester.widget<Text>(
      find.descendant(of: find.byKey(const ValueKey('upd-notes')), matching: find.byType(Text)),
    );
    expect(notes.data, contains('notes for 1.0.6'));
    expect(notes.data, isNot(contains('<img')));
    expect(find.byKey(const ValueKey('action-upd-download')), findsOneWidget);

    await _drive(tester, c.download());
    expect(c.failure, UpdateFailure.checksumMissingForAsset);
    expect(
      find.textContaining('checksum منتشرشده‌ای برای APK ندارد'),
      findsOneWidget,
    );
    // nothing was downloaded: only the API + the two checksum files.
    expect(http.requests.where((r) => r.$1.path.endsWith('.apk')), isEmpty);
    expect(dir.listSync(), isEmpty);
  });

  testWidgets('phase 2 states: APK size/ABI, last check, not-upgradeable, RTL/LTR',
      (tester) async {
    await _surface(tester);
    for (final (locale, dir) in [('fa', TextDirection.rtl), ('en', TextDirection.ltr),
        ('ru', TextDirection.ltr), ('zh', TextDirection.ltr)]) {
      // tk: strings covered by the all-locales test (the test booth has no
      // Material delegate for tk; the app wires its own fallback).
      final http = FakeUpdateHttp((u, h) => jsonResponse(releaseJson(apkSize: 70302243)));
      final c = _controller(http, FakeUpdaterPlatform(updatesDir: '/tmp/x'));
      await tester.pumpWidget(_booth(UpdatesSettingsPage(store: _store(), controller: c), locale: locale));
      await tester.pumpAndSettle();
      expect(Directionality.of(tester.element(find.byType(UpdatesSettingsPage))), dir, reason: locale);
      await _drive(tester, c.checkNow());
      expect(c.phase, UpdatePhase.available, reason: '$locale ${c.failure}');
      expect(find.text('arm64-v8a · 67.0 MB'), findsOneWidget, reason: locale);
      expect(c.lastSuccessfulCheck, isNotNull);
      expect(find.text(formatCheckTime(c.lastSuccessfulCheck!)), findsOneWidget);
    }
    // old-key install: clear reinstall message, no download button
    const old = 'EB:F3:9C:82:FD:46:D5:A4:46:91:AA:08:CE:9A:3A:B6:90:68:74:AE:9D:54:D6:E4:30:64:75:6F:38:6D:1C:79';
    final c = _controller(FakeUpdateHttp((u, h) => jsonResponse(releaseJson())),
        FakeUpdaterPlatform(signers: [old], updatesDir: '/tmp/x'));
    await tester.pumpWidget(_booth(UpdatesSettingsPage(store: _store(), controller: c), locale: 'en'));
    await tester.pumpAndSettle();
    await _drive(tester, c.checkNow());
    expect(c.phase, UpdatePhase.notUpgradeable);
    expect(find.textContaining('cannot update it in place'), findsWidgets);
    expect(find.byKey(const ValueKey('action-upd-download')), findsNothing);
  });

  testWidgets('desktop: versions + release page only (en)', (tester) async {
    await _surface(tester);
    final http = FakeUpdateHttp((u, h) => jsonResponse(releaseJson()));
    final c = _controller(http, FakeUpdaterPlatform(install: false));
    await tester.pumpWidget(
      _booth(UpdatesSettingsPage(store: _store(), controller: c), locale: 'en'),
    );
    await tester.pumpAndSettle();
    await _drive(tester, c.checkNow());
    expect(find.text('Version 1.0.6 is available.'), findsOneWidget);
    expect(find.byKey(const ValueKey('action-upd-download')), findsNothing);
    expect(find.byKey(const ValueKey('toggle-upd-auto')), findsNothing);
    expect(find.text('Release page on GitHub'), findsOneWidget);
    expect(find.textContaining('download the new version from the GitHub'), findsOneWidget);
  });

  testWidgets('settings: «به‌روزرسانی» category row + search hit', (tester) async {
    await _surface(tester);
    final store = _store();
    await tester.pumpWidget(_booth(SettingsScreen(store: store)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-cat-updates')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('settings-search')), 'به‌روز');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-hit-به‌روزرسانی')), findsOneWidget);
  });
}
