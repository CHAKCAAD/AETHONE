// Security Phase 1 — the security page's protection block shows what is
// really ENFORCED (never more), and the desktop caveat where nothing is.
import 'package:aethone/app.dart';
import 'package:aethone/connection/protection_channel.dart';
import 'package:aethone/features/settings/protection_section.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _booth(Widget child, {String locale = 'en'}) => MaterialApp(
  locale: Locale(locale),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  final en = AppStrings.forLocale('en');

  testWidgets('blocking hold + app kill switch + unknown Always-on', (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 1600 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_booth(ProtectionSection(
      loader: () async => ProtectionStatus.fromMap(<Object?, Object?>{
        'state': 'blocking',
        'killSwitch': true,
        'systemExclusions': 'off',
        'level': 'app-kill-switch',
        'alwaysOn': null,
        'lockdown': null,
        'ipv6': 'blocked',
        'network': <Object?, Object?>{'captive': true},
        'scope': <Object?, Object?>{
          'skippedSharedUid': <Object?, Object?>{'x.app': <String>['y.app']},
        },
      }),
    )));
    await tester.pumpAndSettle();
    // Phase 1.1: a hold on a captive network is «waiting for a usable
    // network» (the runtime phase), still a blocking hold.
    expect(find.text(en.protStateWaiting), findsOneWidget);
    expect(find.text(en.protLevelApp), findsOneWidget);
    expect(find.text('${en.protAlwaysOn}: ${en.protUnknown}'), findsOneWidget);
    expect(find.text('${en.protLockdown}: ${en.protUnknown}'), findsOneWidget);
    expect(find.text('${en.protIpv6}: ${en.protIpv6Blocked}'), findsOneWidget);
    expect(find.text(en.protCaptiveNow), findsOneWidget);
    expect(find.text(en.protExclusionsSkipped(1)), findsOneWidget);
    // never claims the system-level guarantee it does not have
    expect(find.text(en.protLevelLockdown), findsNothing);
    expect(find.byKey(const ValueKey('toggle-public-wifi')), findsOneWidget);
  });

  testWidgets('system lockdown is shown as such', (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 1600 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_booth(ProtectionSection(
      loader: () async => ProtectionStatus.fromMap(<Object?, Object?>{
        'state': 'protected',
        'killSwitch': false,
        'systemExclusions': 'public_wifi',
        'level': 'system-lockdown',
        'alwaysOn': true,
        'lockdown': true,
        'ipv6': 'captured',
      }),
    )));
    await tester.pumpAndSettle();
    expect(find.text(en.protStateProtected), findsOneWidget);
    expect(find.text(en.protLevelLockdown), findsOneWidget);
    expect(find.text('${en.protLockdown}: ${en.settingsOn}'), findsOneWidget);
    expect(find.text('${en.protIpv6}: ${en.protIpv6Captured}'), findsOneWidget);
  });

  testWidgets('no native protection layer -> the honest desktop caveat (fa)', (tester) async {
    await tester.pumpWidget(_booth(ProtectionSection(loader: () async => null), locale: 'fa'));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.forLocale('fa').protDesktopNote), findsOneWidget);
  });

  test('every protection string resolves in all five locales', () {
    for (final code in ['fa', 'en', 'ru', 'zh', 'tk']) {
      final t = AppStrings.forLocale(code);
      for (final v in [
        t.protStatusTitle, t.protStateProtected, t.protStateBlocking,
        t.protStateOff, t.protLevelLockdown, t.protLevelApp, t.protLevelNone,
        t.protAlwaysOn, t.protLockdown, t.protUnknown, t.protIpv6,
        t.protIpv6Blocked, t.protIpv6Captured, t.protOpenVpnSettings,
        t.protOpenVpnSettingsDesc, t.protPublicWifi, t.protPublicWifiDesc,
        t.protCaptiveNow, t.protExclusionsSkipped(2), t.protDesktopNote,
        t.killSwitchDesc,
      ]) {
        expect(v, isNotEmpty, reason: code);
      }
      expect(t.killSwitchDesc, isNot(contains('next step')), reason: code);
    }
  });
}
