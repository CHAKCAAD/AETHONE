/// S3.13 item 1 — Updates page: the release notes sit BELOW the
/// «release page» button (Android and Windows layouts alike).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/accent.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/settings/updates_page.dart';
import 'package:aethone/updater/update_controller.dart';
import 'package:aethone/updater/update_service.dart';

import 'support/fake_updater.dart';

class _Engine implements EngineAdapter {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast();
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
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

Future<void> _surface(WidgetTester tester, {double h = 874}) async {
  tester.view.physicalSize = Size(402 * 3, h * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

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
  tearDown(() {
    AethThemeSync.palette = AethPal.night;
    AethThemeSync.accent = AccentTones.blue;
  });

  group('item 1 — release notes below the release-page button', () {
    for (final (name, abis, install) in [
      ('Android', const ['arm64-v8a', 'armeabi-v7a'], true),
      ('Windows', const ['windows-x64'], false),
    ]) {
      for (final locale in ['fa', 'en']) {
        testWidgets('$name / $locale', (tester) async {
          await _surface(tester, h: 2400);
          final http = FakeUpdateHttp((u, h) {
            if (u.host == 'api.github.com') {
              return jsonResponse(releaseJson());
            }
            return textResponse('');
          });
          final dir = Directory.systemTemp.createTempSync('s313u');
          addTearDown(() => dir.deleteSync(recursive: true));
          final c = _controller(
            http,
            FakeUpdaterPlatform(
              install: install,
              abis: List.of(abis),
              updatesDir: dir.path,
            ),
          );
          await tester.pumpWidget(
            _booth(
              UpdatesSettingsPage(
                store: ConnectionStore(engine: _Engine()),
                controller: c,
              ),
              locale: locale,
            ),
          );
          await tester.pumpAndSettle();
          await _drive(tester, c.checkNow());

          final notes = find.byKey(const ValueKey('upd-notes'));
          final page = find.byKey(const ValueKey('nav-upd-release-page'));
          expect(notes, findsOneWidget);
          expect(page, findsOneWidget);
          final notesTop = tester.getRect(notes).top;
          final pageBottom = tester.getRect(page).bottom;
          expect(notesTop, greaterThan(pageBottom),
              reason: 'the notes come after the release-page button');
          // The check card still comes first.
          expect(
            tester.getRect(find.byKey(const ValueKey('action-upd-check'))).top,
            lessThan(tester.getRect(page).top),
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
