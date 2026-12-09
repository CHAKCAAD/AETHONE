import 'dart:io';
import 'dart:ui' as ui;

import 'package:aethone/app.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/shield/family_shield_page.dart';
import 'package:aethone/features/shield/shield_activity_page.dart';
import 'package:aethone/features/shield/shield_apps_page.dart';
import 'package:aethone/features/shield/shield_categories_page.dart';
import 'package:aethone/features/shield/shield_domains_page.dart';
import 'package:aethone/features/shield/shield_onboarding_page.dart';
import 'package:aethone/features/shield/pattern_lock.dart';
import 'package:aethone/features/shield/shield_pin_page.dart';
import 'package:aethone/features/shield/shield_profile_page.dart';
import 'package:aethone/features/shield/shield_settings_page.dart';
import 'package:aethone/shield/shield_client.dart';
import 'package:aethone/shield/shield_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_shield_native.dart';

// ignore_for_file: avoid_print

/// Family Shield — renders every shield screen to PNG for visual review
/// (dark + light, fa + en) into $FS_SHOTS_DIR (default /tmp/fs_shots).
/// TEST FIXTURE ONLY: the channel is the test fake; the
/// «activity_rows_fixture» shot uses hand-written event rows to judge the
/// list layout — the app itself never ships or shows fixture data.
const _key = Key('shot');

Future<void> _fonts() async {
  for (final f in ['Light', 'Regular', 'Medium', 'DemiBold', 'Bold', 'ExtraBold']) {
    final data = await rootBundle.load('design/fonts/IRANYekanX-$f.ttf');
    await (FontLoader('IRANYekanX')..addFont(Future.value(data))).load();
  }
}

Widget _booth(Widget child, String locale) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: RepaintBoundary(key: _key, child: child),
    );

void main() {
  // the controller reads one local display preference (hide the pattern path)
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final dir = Platform.environment['FS_SHOTS_DIR'] ?? '/tmp/fs_shots';
  Directory(dir).createSync(recursive: true);

  testWidgets('family shield shots', (t) async {
    t.view.physicalSize = const Size(402, 1900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    addTearDown(() {
      AethThemeSync.palette = AethPal.night;
      AethThemeSync.light = false;
    });
    await t.runAsync(_fonts);

    Future<void> save(String name) async {
      for (var i = 0; i < 25; i++) {
        await t.pump(const Duration(milliseconds: 80));
      }
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(() async {
        final b = t.renderObject(find.byKey(_key)) as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 1.0);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      });
      print('SAVED $name');
    }

    /// Drags through [dots]; [lift] false leaves the finger down (a
    /// mid-drawing shot).
    Future<TestGesture> draw(String dots, {bool lift = true}) async {
      final box = t.getRect(find.byKey(const ValueKey('shield-pattern-grid')));
      Offset at(String d) => box.topLeft + PatternLock.dotCenter(box.width, int.parse(d));
      final g = await t.startGesture(at(dots[0]));
      var from = at(dots[0]);
      for (final d in dots.substring(1).split('')) {
        final to = at(d);
        for (var i = 1; i <= 6; i++) {
          await g.moveTo(Offset.lerp(from, to, i / 6)!);
          await t.pump(const Duration(milliseconds: 16));
        }
        from = to;
      }
      if (lift) {
        await g.up();
        for (var i = 0; i < 20; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
      }
      return g;
    }

    for (final locale in ['fa', 'en']) {
      for (final light in [false, true]) {
        AethThemeSync.palette = light ? AethPal.light : AethPal.night;
        AethThemeSync.light = light;
        final sfx = '${light ? 'light' : 'dark'}_$locale';
        final store = ConnectionStore(engine: EngineNotWiredAdapter());
        store.setThemeMode(light ? AethThemeMode.light : AethThemeMode.night);

        Future<(FakeShieldNative, ShieldController)> ready({bool session = true, bool pin = true, bool profile = true}) async {
          final f = FakeShieldNative();
          if (pin) {
            f.pin = '14753';
            f.kind = 'pattern';
          }
          if (profile) {
            f.profiles.add(f.profile('p1', 'teen', name: locale == 'fa' ? 'تبلت' : 'Tablet'));
            f.activeProfileId = 'p1';
            f.rules.addAll([
              {'id': 'r1', 'profileId': 'p1', 'kind': 'root', 'value': 'casino.example', 'action': 'block'},
              {'id': 'r2', 'profileId': 'p1', 'kind': 'wildcard', 'value': 'school.example', 'action': 'allow'},
            ]);
          }
          f.install(t);
          final c = ShieldController(client: ShieldClient(supported: true), expiryTimer: false);
          if (session && pin) await c.verifyPattern('14753');
          await c.refresh();
          return (f, c);
        }

        Future<void> shot(String name, Widget page) async {
          await t.pumpWidget(_booth(page, locale));
          await save('${name}_$sfx');
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(milliseconds: 500));
        }

        const states = <String, Map<String, Object>>{
          'protected': {
            'state': 'protected',
            'reasons': <String>[],
            'enabled': true,
            'tunnelUp': true,
            'dnsBlocked': 0,
            'flowBlocked': 0,
            'flowsKilled': 0,
          },
          'degraded': {
            'state': 'degraded',
            'reasons': ['local-socks-exposed:1819,1820,1821,1822', 'ipv6-not-captured', 'per-app-exclusions:1'],
            'enabled': true,
            'tunnelUp': true,
            'dnsBlocked': 0,
            'flowBlocked': 0,
            'flowsKilled': 0,
          },
          'inactive': {'state': 'inactive', 'reasons': ['no-tunnel'], 'enabled': true, 'tunnelUp': false},
          'failed': {
            'state': 'validation_failed',
            'reasons': ['shield-snapshot-rejected:rc=3'],
            'enabled': true,
            'tunnelUp': true,
          },
        };
        for (final e in states.entries) {
          final (f, c) = await ready(session: e.key == 'degraded');
          f.enabled = true;
          f.status = e.value;
          await c.refresh();
          await shot('dashboard_${e.key}', FamilyShieldPage(store: store, controller: c));
        }
        {
          final (_, c) = await ready(pin: false, profile: false);
          await shot('onboarding', ShieldOnboardingPage(store: store, controller: c));
          await shot('pin_setup', ShieldPinPage(store: store, controller: c, mode: ShieldPinMode.setup));
        }
        {
          final (_, c) = await ready(pin: false, profile: false);
          await t.pumpWidget(_booth(ShieldPinPage(store: store, controller: c, mode: ShieldPinMode.setup), locale));
          await t.pump(const Duration(milliseconds: 300));
          await draw('14753');
          // step 2 with the second drawing in progress (finger still down)
          final g = await draw('14753', lift: false);
          await save('pattern_confirm_drawing_$sfx');
          await g.up();
          for (var i = 0; i < 20; i++) {
            await t.pump(const Duration(milliseconds: 50));
          }
          await save('pin_recovery_code_$sfx');
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(milliseconds: 500));
        }
        {
          final (f, c) = await ready(session: false);
          f.fails = 6;
          f.lockedUntil = DateTime.now().millisecondsSinceEpoch + 60000;
          await c.refresh();
          await shot('pin_unlock_locked', ShieldPinPage(store: store, controller: c, mode: ShieldPinMode.unlock));
        }
        {
          final (f, c) = await ready(session: false);
          f.biometric = true;
          await c.refresh();
          await t.pumpWidget(
            _booth(ShieldPinPage(store: store, controller: c, mode: ShieldPinMode.unlock, autoBiometric: false), locale),
          );
          await t.pump(const Duration(milliseconds: 300));
          await draw('1236');
          await save('pattern_unlock_wrong_bio_$sfx');
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(milliseconds: 500));
        }
        {
          final f = FakeShieldNative()..pin = '482915';
          f.install(t);
          final c = ShieldController(client: ShieldClient(supported: true), expiryTimer: false);
          await c.refresh();
          await shot('legacy_pin_unlock', ShieldPinPage(store: store, controller: c, mode: ShieldPinMode.unlock));
        }
        {
          final (_, c) = await ready();
          await shot('profiles', ShieldProfilePage(store: store, controller: c));
          await shot('categories', ShieldCategoriesPage(store: store, controller: c));
          await shot(
            'apps',
            ShieldAppsPage(
              store: store,
              controller: c,
              loadApps: () async => const [
                InstalledApp(packageName: 'org.example.chat', label: 'Chat'),
                InstalledApp(packageName: 'com.example.game', label: 'Game'),
                InstalledApp(packageName: 'com.example.video', label: 'Video'),
              ],
            ),
          );
          await shot('domains', ShieldDomainsPage(store: store, controller: c));
          await shot('activity_empty', ShieldActivityPage(store: store, controller: c));
          await shot('settings', ShieldSettingsPage(store: store, controller: c));
        }
        {
          final (f, c) = await ready();
          f.eventRows = [
            {'kind': 'dns_block', 'level': 4, 'category': 'adult', 'app': null, 'domain': null, 'count': 12, 'first': 0, 'last': 0},
            {'kind': 'flow_block', 'level': 3, 'category': null, 'app': 'com.example.game', 'domain': null, 'count': 5, 'first': 0, 'last': 0},
            {'kind': 'dns_block', 'level': 2, 'category': null, 'app': null, 'domain': 'casino.example', 'count': 3, 'first': 0, 'last': 0},
          ];
          await shot('activity_rows_fixture', ShieldActivityPage(store: store, controller: c));
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
