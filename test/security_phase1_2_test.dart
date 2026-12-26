// Security Phase 1.2 — the VPN consent race: native reports 'revoked'
// (Android revoked AETHONE / another VPN took over) and 'unknown' (a hold is
// kept but unproven). Dart must map them 1:1, never fold them into
// blocking / protected / disabled / error, and the protection card must say
// what is true.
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

ProtectionStatus _st(Map<Object?, Object?> m) =>
    ProtectionStatus.fromMap(<Object?, Object?>{'killSwitch': true, ...m})!;

void main() {
  group('ProtectionPhase — Phase 1.2 states', () {
    test('revoked maps to revoked, never holding / active / configured', () {
      final s = _st({'state': 'revoked', 'consentLost': true});
      expect(s.phase, ProtectionPhase.revoked);
      expect(s.consentLost, isTrue);
      expect(s.blocking, isFalse);
    });

    test('unknown is distinct from error, disabled and holding', () {
      final s = _st({'state': 'unknown', 'tunHoldUnverified': true});
      expect(s.phase, ProtectionPhase.unknown);
      expect(s.phase, isNot(ProtectionPhase.error));
      expect(s.phase, isNot(ProtectionPhase.disabled));
      expect(s.phase, isNot(ProtectionPhase.holdingTraffic));
      expect(s.tunHoldUnverified, isTrue);
      expect(s.blocking, isFalse);
    });

    test('older native half (no new keys) keeps the Phase 1.1 mapping', () {
      final s = _st({'state': 'blocking', 'tunHold': true});
      expect(s.phase, ProtectionPhase.holdingTraffic);
      expect(s.tunHoldUnverified, isFalse);
      expect(s.consentLost, isFalse);
    });

    test('every native wire state has its own phase', () {
      const wire = {
        'protected': ProtectionPhase.active,
        'blocking': ProtectionPhase.holdingTraffic,
        'unknown': ProtectionPhase.unknown,
        'revoked': ProtectionPhase.revoked,
        'error': ProtectionPhase.error,
        'starting': ProtectionPhase.starting,
      };
      wire.forEach((w, p) => expect(_st({'state': w}).phase, p, reason: w));
      expect(_st({'state': 'off'}).phase, ProtectionPhase.configured);
    });
  });

  group('protection card', () {
    Future<void> pump(WidgetTester tester, Map<Object?, Object?> m,
        {String locale = 'en'}) async {
      tester.view.physicalSize = const Size(402 * 3, 1600 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_booth(
        ProtectionSection(
          loader: () async => ProtectionStatus.fromMap(<Object?, Object?>{
            'killSwitch': true,
            'systemExclusions': 'off',
            'level': 'app-kill-switch',
            ...m,
          }),
        ),
        locale: locale,
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('revoked: says so, never "traffic blocked", no hold line',
        (tester) async {
      final en = AppStrings.forLocale('en');
      await pump(tester, {
        'state': 'revoked',
        'consentLost': true,
        'tunHold': false,
        'tunSession': false,
      });
      expect(find.text(en.protStateRevoked), findsOneWidget);
      expect(find.text(en.protStateBlocking), findsNothing);
      expect(find.text(en.protStateProtected), findsNothing);
      expect(find.text('${en.protTunLine}: ${en.protTunNone}'), findsOneWidget);
      expect(find.text(en.protHoldKsOff), findsNothing);
    });

    testWidgets('unknown: says unknown, the interface line is not "hold"',
        (tester) async {
      final en = AppStrings.forLocale('en');
      await pump(tester, {
        'state': 'unknown',
        'tunHold': false,
        'tunHoldUnverified': true,
        'holdReason': 'reconnect',
      });
      expect(find.text(en.protStateUnknown), findsOneWidget);
      expect(find.text(en.protStateBlocking), findsNothing);
      expect(find.text('${en.protTunLine}: ${en.protUnknownShort}'), findsOneWidget);
      expect(find.text('${en.protTunLine}: ${en.protTunHold}'), findsNothing);
    });

    // S3.11 item 11 — tk no longer aliases English: own translations.
    test('tk carries its own wording for the new strings', () {
      final tk = AppStrings.forLocale('tk');
      final en = AppStrings.forLocale('en');
      expect(tk.protStateUnknown, isNotEmpty);
      expect(tk.protStateRevoked, isNotEmpty);
      expect(tk.protStateUnknown, isNot(en.protStateUnknown));
      expect(tk.protStateRevoked, isNot(en.protStateRevoked));
    });

    // (tk is not pumped: the bare test booth lacks the app's tk Material
    // delegate — the same reason the Phase 1.1 card tests skip it.)
    for (final locale in ['fa', 'ru', 'zh']) {
      testWidgets('new strings exist in $locale', (tester) async {
        final t = AppStrings.forLocale(locale);
        expect(t.protStateUnknown, isNotEmpty);
        expect(t.protStateRevoked, isNotEmpty);
        expect(t.protUnknownShort, isNotEmpty);
        await pump(tester, {'state': 'revoked', 'consentLost': true},
            locale: locale);
        expect(find.text(t.protStateRevoked), findsOneWidget);
      });
    }
  });
}
