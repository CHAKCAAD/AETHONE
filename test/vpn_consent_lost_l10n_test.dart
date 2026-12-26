// Phase 1.2 × IAPE finalization — decision 2 (PHASE1_2_IAPE_FINALIZATION_BRIEF
// §3): vpnConsentLost is its own state in the error model and the UI, with
// its own localized words in fa / en / ru / zh / tk — never the generic
// «error code: …» caption, never the consent-denied hint, never naming
// another app as the cause.
import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/engine_failure.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

class _Engine implements EngineAdapter {
  final StreamController<EngineEvent> _c = StreamController.broadcast();
  void emit(EngineEvent e) => _c.add(e);
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

const _locales = ['fa', 'en', 'ru', 'zh', 'tk'];

/// The brief's own Persian wording (§3), verbatim.
const _faDetail =
    'مجوز یا مالکیت اتصال VPN تغییر کرده است. عملیات خودکار متوقف شد. '
    'برای اتصال مجدد، دوباره دکمهٔ اتصال را بزنید.';

Widget _booth(Locale locale, Widget child) => MaterialApp(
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
  group('decision 2 — the error model', () {
    test('ownership loss, consent denial and normal failures are three kinds', () {
      expect(engineFailureKind('tunnelRevoked'), EngineFailureKind.vpnConsentLost);
      expect(engineFailureKind('vpnConsentLost'), EngineFailureKind.vpnConsentLost);
      expect(engineFailureKind('vpnPermissionDenied'),
          EngineFailureKind.vpnPermissionDenied);
      for (final c in [
        'tunnelStartFailed', // a normal establish()/start error
        'tunnelDown',
        'smartExhausted',
        'engineException',
        'platformBridgeMissing',
        null,
      ]) {
        expect(engineFailureKind(c), EngineFailureKind.other, reason: '$c');
      }
    });
  });

  group('decision 2 — the strings in five languages', () {
    for (final l in _locales) {
      test('$l: own short + long text, distinct from every other failure text', () {
        final s = AppStrings.forLocale(l);
        final hint = s.vpnConsentLostHint, detail = s.vpnConsentLostDetail;
        expect(hint.trim(), isNotEmpty);
        expect(detail.trim(), isNotEmpty);
        expect(hint, isNot(detail));
        expect(hint, isNot(s.vpnPermissionDeniedHint));
        expect(detail, isNot(s.vpnPermissionDeniedHint));
        expect(hint, isNot(contains(s.failureCodeLabel)),
            reason: 'not the generic error-code caption');
        expect(hint, isNot(s.statusFailed));
        expect(hint.length, lessThanOrEqualTo(64), reason: 'a one-line caption');
        expect(detail.length, greaterThan(hint.length));
        expect(s.failureHint(EngineFailureKind.vpnConsentLost), hint);
        expect(s.failureDetail(EngineFailureKind.vpnConsentLost), detail);
        expect(s.failureHint(EngineFailureKind.vpnPermissionDenied),
            s.vpnPermissionDeniedHint);
        expect(s.failureHint(EngineFailureKind.other), isNull);
        expect(s.failureDetail(EngineFailureKind.other), isNull);
        expect(s.failureDetail(EngineFailureKind.vpnPermissionDenied), isNull);
        // never blames another app (AETHONE cannot know who took the VPN)
        for (final blame in [
          'another app', 'other app', 'another VPN', 'другое приложение',
          'другой VPN', 'برنامهٔ دیگر', 'برنامه دیگر', 'VPN دیگر', '其他应用',
          '其他 VPN', 'başga programma', 'başga VPN',
        ]) {
          expect(hint.contains(blame) || detail.contains(blame), isFalse,
              reason: '$l mentions "$blame"');
        }
      });
    }

    test('fa is the brief\'s wording verbatim', () {
      expect(AppStrings.forLocale('fa').vpnConsentLostDetail, _faDetail);
    });

    test('tk is real Turkmen (not the English table)', () {
      final tk = AppStrings.forLocale('tk'), en = AppStrings.forLocale('en');
      expect(tk.vpnConsentLostHint, isNot(en.vpnConsentLostHint));
      expect(tk.vpnConsentLostDetail, isNot(en.vpnConsentLostDetail));
    });

    test('default language and fallback resolve without errors', () {
      expect(AppStrings.forLocale(null).vpnConsentLostDetail, _faDetail,
          reason: 'fa is the default');
      expect(AppStrings.forLocale('de').vpnConsentLostHint,
          AppStrings.forLocale('en').vpnConsentLostHint,
          reason: 'unmapped locales fall back to en');
    });
  });

  group('decision 2 — the home screen shows it (RTL, sizes)', () {
    const sizes = [Size(320, 568), Size(402, 874), Size(800, 1280)];
    for (final l in ['fa', 'en', 'ru', 'zh']) {
      for (final size in sizes) {
        for (final code in ['tunnelRevoked', 'vpnConsentLost']) {
          testWidgets('$l ${size.width.toInt()}x${size.height.toInt()} $code: '
              'caption + details sheet, no overflow', (tester) async {
            tester.view.physicalSize = size * 3;
            tester.view.devicePixelRatio = 3.0;
            addTearDown(tester.view.reset);
            final engine = _Engine();
            final store = ConnectionStore(engine: engine);
            final locale = l == 'zh' ? const Locale('zh', 'CN') : Locale(l);
            await tester.pumpWidget(_booth(locale, HomeScreen(store: store)));
            await tester.pumpAndSettle();
            await store.connect();
            engine.emit(EngineStateChanged(
              VpnState.failed,
              errorCode: code,
              message: 'Android no longer lets AETHONE hold the VPN (revoked)',
            ));
            await tester.pumpAndSettle();
            final s = AppStrings.forLocale(l);
            expect(store.state, VpnState.failed);
            final caption = find.text(s.vpnConsentLostHint);
            expect(caption, findsOneWidget);
            expect(find.text('${s.failureCodeLabel}: $code'), findsNothing,
                reason: 'not the generic caption');
            expect(Directionality.of(tester.element(caption)),
                l == 'fa' ? TextDirection.rtl : TextDirection.ltr);
            expect(tester.takeException(), isNull);
            await tester.tap(caption);
            await tester.pumpAndSettle();
            expect(find.text(s.vpnConsentLostDetail), findsOneWidget);
            expect(find.text(code), findsOneWidget,
                reason: 'the precise code stays for troubleshooting');
            expect(tester.takeException(), isNull, reason: 'no overflow');
          });
        }
      }
    }

    testWidgets('a normal start failure keeps the generic caption', (tester) async {
      tester.view.physicalSize = const Size(402 * 3, 874 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final engine = _Engine();
      final store = ConnectionStore(engine: engine);
      await tester.pumpWidget(_booth(const Locale('fa'), HomeScreen(store: store)));
      await tester.pumpAndSettle();
      await store.connect();
      engine.emit(const EngineStateChanged(VpnState.failed,
          errorCode: 'tunnelStartFailed', message: 'start-threw:X'));
      await tester.pumpAndSettle();
      final s = AppStrings.forLocale('fa');
      expect(find.text('${s.failureCodeLabel}: tunnelStartFailed'), findsOneWidget);
      expect(find.text(s.vpnConsentLostHint), findsNothing);
    });

    testWidgets('tk text lays out in the caption / sheet constraints (no overflow)',
        (tester) async {
      // MaterialApp has no tk Material delegate in tests (the app's own tk
      // fallback delegates are private) — the tk text is laid out in the
      // caption's and the sheet's exact constraints instead.
      final s = AppStrings.forLocale('tk');
      for (final w in [320.0, 402.0]) {
        await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: w - 48,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(s.vpnConsentLostHint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11 * w / 402)),
                Text(s.vpnConsentLostDetail,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14, height: 1.6)),
              ]),
            ),
          ),
        ));
        expect(tester.takeException(), isNull);
      }
    });
  });
}
