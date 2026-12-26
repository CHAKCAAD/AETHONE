/// Windows parity (2026-12-21) — the Dart half of the Windows routing work:
/// the executable rule form (byte-identical to desktop_shared/
/// route_policy.cpp CanonicalApp — the C++ vectors live in
/// desktop_shared/tests/route_policy_test.cpp), the System Proxy mode's
/// persisted switch and its connection-page picker.
library;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/features/settings/connection_page.dart';

Widget _booth(Widget child, {Locale locale = const Locale('fa')}) => MaterialApp(
      locale: locale,
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

void main() {
  group('Windows executable rules', () {
    test('canonical forms match the native engine', () {
      String? c(String v) => HybridRouting.canonical(HybridRuleKind.app, v);
      expect(c(' Code.EXE '), 'code.exe');
      expect(c('Telegram.exe'), 'telegram.exe');
      expect(c('C:/Program Files/Mozilla Firefox/firefox.exe'),
          r'c:\program files\mozilla firefox\firefox.exe');
      expect(c(r'\\srv\share\x.exe'), r'\\srv\share\x.exe');
      expect(c('telegram'), isNull);
      expect(c(r'dir\telegram.exe'), isNull);
      expect(c('a*.exe'), isNull);
      expect(c('a|b.exe'), isNull);
      expect(c('.exe'), isNull);
      // Android packages keep working.
      expect(c('org.telegram.messenger'), 'org.telegram.messenger');
    });
  });

  group('System Proxy mode setting', () {
    test('defaults off and survives the persisted blob', () {
      expect(CoreSettings().systemProxy, isFalse);
      final s = CoreSettings(systemProxy: true);
      expect(CoreSettings.fromJson(s.toJson()).systemProxy, isTrue);
      // An older blob (no key) keeps the default.
      final old = s.toJson()..remove('systemProxy');
      expect(CoreSettings.fromJson(old).systemProxy, isFalse);
      expect(CoreSettings(systemProxy: true) == CoreSettings(), isFalse);
    });

    testWidgets('the Windows picker offers Tunnel / Proxy / System Proxy',
        (tester) async {
      debugShowSystemProxyMode = true;
      addTearDown(() => debugShowSystemProxyMode = false);
      tester.view.physicalSize = const Size(402 * 3, 874 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      await tester.pumpWidget(_booth(ConnectionSettingsPage(store: store)));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('conn-mode-systemProxy')), findsOneWidget);
      expect(find.byKey(const ValueKey('conn-mode-system-proxy-desc')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('conn-mode-systemProxy')));
      await tester.pumpAndSettle();
      expect(store.connectionMode, ConnectionMode.proxy);
      expect(store.coreSettings.systemProxy, isTrue);
      // S3.12 item 3 — no explanation text under the picker, even with
      // System Proxy selected (the option itself stays).
      expect(find.byKey(const ValueKey('conn-mode-system-proxy-desc')), findsNothing);
      expect(find.textContaining('پروکسی ویندوز'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('conn-mode-proxy')));
      await tester.pumpAndSettle();
      expect(store.connectionMode, ConnectionMode.proxy);
      expect(store.coreSettings.systemProxy, isFalse);

      await tester.tap(find.byKey(const ValueKey('conn-mode-systemProxy')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('conn-mode-tunnel')));
      await tester.pumpAndSettle();
      expect(store.connectionMode, ConnectionMode.tunnel);
      expect(store.coreSettings.systemProxy, isFalse);
    });

    testWidgets('every locale names the System Proxy option', (tester) async {
      debugShowSystemProxyMode = true;
      addTearDown(() => debugShowSystemProxyMode = false);
      tester.view.physicalSize = const Size(402 * 3, 874 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      for (final entry in const {
        'fa': 'پروکسی سیستم',
        'en': 'System Proxy',
        'ru': 'Системный прокси',
        'zh': '系统代理',
      }.entries) {
        final store = ConnectionStore(engine: EngineNotWiredAdapter());
        await tester.pumpWidget(_booth(ConnectionSettingsPage(store: store),
            locale: Locale(entry.key)));
        await tester.pumpAndSettle();
        expect(find.text(entry.value), findsOneWidget, reason: entry.key);
      }
    });
  });
}
