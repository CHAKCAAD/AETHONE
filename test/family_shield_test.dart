// Family Shield phase 3 — the Flutter UI over the real channel contract.
//
// The channel is answered by test/support/fake_shield_native.dart (a TEST
// fake of the Kotlin dispatcher); the app code under test is the production
// client / controller / pages, unchanged.
import 'dart:io';

import 'package:aethone/app.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/features/settings/settings_screen.dart';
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
import 'package:aethone/l10n/app_strings.dart';
import 'package:aethone/shield/shield_client.dart';
import 'package:aethone/shield/shield_controller.dart';
import 'package:aethone/shield/shield_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_shield_native.dart';

const _langs = ['fa', 'en', 'ru', 'zh', 'tk'];

Widget _app(Widget child, {String locale = 'en'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

ConnectionStore _store() => ConnectionStore(engine: EngineNotWiredAdapter());

ShieldController _ctl() => ShieldController(client: ShieldClient(supported: true), expiryTimer: false);

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(402 * 2, 2600 * 2);
  t.view.devicePixelRatio = 2.0;
  addTearDown(t.view.reset);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// A fake with a parent pattern, one active profile and (optionally) an open session.
Future<(FakeShieldNative, ShieldController)> _ready(WidgetTester t, {bool session = true}) async {
  final f = FakeShieldNative()
    ..pin = '14753'
    ..kind = 'pattern';
  f.profiles.add(f.profile('p1', 'teen', name: 'Tablet'));
  f.activeProfileId = 'p1';
  f.install(t);
  final c = _ctl();
  if (session) await c.verifyPattern('14753');
  await c.refresh();
  return (f, c);
}

/// Draws [dots] on the (single) pattern grid with a real drag gesture:
/// press on the first dot, slide through each next dot in small steps,
/// lift — the same path a finger takes.
Future<void> drawPattern(WidgetTester t, String dots) async {
  final grid = find.byKey(const ValueKey('shield-pattern-grid'));
  await t.ensureVisible(grid);
  await t.pump();
  final box = t.getRect(grid);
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
  await g.up();
  await _settle(t);
}

void main() {
  // the controller reads one local display preference (hide the pattern path)
  setUp(() => SharedPreferences.setMockInitialValues({}));
  // -------------------------------------------------------------- mapping
  group('status mapping (protected only from the real native state)', () {
    ShieldUiState map(Object? raw) => ShieldStatusView.fromNative(raw).state;

    test('protected only for state=protected with an empty reasons list', () {
      expect(map({'state': 'protected', 'reasons': <String>[]}), ShieldUiState.protected);
      expect(map({'state': 'protected', 'reasons': ['ipv6-not-captured']}), ShieldUiState.degraded);
      expect(map({'state': 'protected'}), ShieldUiState.degraded, reason: 'no reasons list = not proven');
      expect(map({'state': 'protected', 'reasons': 'x'}), ShieldUiState.degraded);
    });

    test('the enabled flag never makes a state', () {
      expect(map({'state': 'inactive', 'reasons': ['no-tunnel'], 'enabled': true}), ShieldUiState.inactive);
      expect(map({'enabled': true, 'reasons': <String>[]}), ShieldUiState.validationFailed);
      expect(map({'state': 'validation_failed', 'reasons': ['snapshot-invalid'], 'enabled': true}),
          ShieldUiState.validationFailed);
    });

    test('unknown / failed answers are never protected', () {
      expect(map(null), ShieldUiState.validationFailed);
      expect(map('protected'), ShieldUiState.validationFailed);
      expect(map({'state': 'PROTECTED', 'reasons': <String>[]}), ShieldUiState.validationFailed);
      expect(map({'state': 'on', 'reasons': <String>[]}), ShieldUiState.validationFailed);
      expect(ShieldStatusView.fromNative(null).reasons.single.key, ShieldClientReasons.statusUnavailable);
      expect(ShieldStatusView.unsupported.state, ShieldUiState.inactive);
    });

    test('degraded keeps every native reason with its detail', () {
      final v = ShieldStatusView.fromNative({
        'state': 'degraded',
        'reasons': ['local-socks-exposed:1819,1822', 'ipv6-not-captured', 'per-app-exclusions:2'],
      });
      expect(v.state, ShieldUiState.degraded);
      expect(v.reasons.map((r) => r.key), ['local-socks-exposed', 'ipv6-not-captured', 'per-app-exclusions']);
      expect(v.reasons.first.detail, '1819,1822');
      final en = AppStrings.forLocale('en');
      expect(en.fsReason('local-socks-exposed', '1819,1822'), contains('1819,1822'));
      expect(en.fsReason('per-app-exclusions', '2'), contains('(2)'));
      expect(en.fsReason('ipv6-not-captured', null), isNot(contains('{')));
    });

    test('every native reason code has a localized line in all five languages', () {
      const native = [
        'shield-disabled', 'no-tunnel', 'reconnect-required', 'snapshot-invalid',
        'engine-hook-not-installed', 'ipv6-not-captured', 'per-app-exclusions',
        'local-socks-exposed', 'private-dns-strict', 'app-blocking-unsupported',
        'shield-no-active-profile', 'shield-snapshot-rejected', 'shield-compile-failed',
        'status-unavailable', 'unknown-state', 'unsupported-platform', 'inconsistent-state',
        // phase 2.1 fail-closed reasons
        'local-socks-unknown', 'listener-declarations-unreadable', 'tunnel-core-down',
      ];
      for (final l in _langs) {
        final t = AppStrings.forLocale(l);
        for (final r in native) {
          expect(ShieldStrings.shieldTable(l).containsKey('fsR_$r'), isTrue, reason: '$l fsR_$r');
          expect(t.fsReason(r, 'x'), isNot(contains('{')));
        }
        // an unknown code still renders (raw code shown, never blank)
        expect(t.fsReason('brand-new', 'z'), contains('brand-new'));
      }
    });

    test('every reason code ShieldStatus.kt can emit is covered', () {
      final kt = File('android/app/src/main/kotlin/com/chakcaad/aethone/shield/ShieldStatus.kt').readAsStringSync();
      final codes = {
        for (final m in RegExp(r'(?:r|fatal) \+= "([a-z0-9-]+)').allMatches(kt)) m.group(1)!,
        for (final m in RegExp(r'listOf\("([a-z0-9-]+)"\)').allMatches(kt)) m.group(1)!,
        for (final m in RegExp(r'"([a-z0-9-]+)" else "([a-z0-9-]+)"').allMatches(kt)) ...[m.group(1)!, m.group(2)!],
      };
      expect(codes, isNotEmpty);
      for (final c in codes) {
        expect(ShieldStrings.shieldTable('en').containsKey('fsR_$c'), isTrue, reason: 'no text for native reason $c');
      }
    });

    testWidgets('client: a failing status call is Security Validation Failed', (t) async {
      final f = FakeShieldNative()..throwOnStatus = true;
      f.install(t);
      final c = _ctl();
      await c.refresh();
      expect(c.status.state, ShieldUiState.validationFailed);
      expect(c.status.reasons.first.key, ShieldClientReasons.statusUnavailable);
    });

    test('off Android every call is unsupported (no made-up values)', () async {
      final c = ShieldController(client: ShieldClient(supported: false), expiryTimer: false);
      await c.refresh();
      expect(c.status.state, ShieldUiState.inactive);
      expect((await c.client.pinState()).error, ShieldErrors.unsupported);
    });
  });

  // --------------------------------------------------------- l10n coverage
  group('localisation', () {
    test('every Family Shield key exists, non-empty, in fa/en/ru/zh/tk', () {
      final en = ShieldStrings.shieldTable('en');
      expect(en.length, greaterThan(150));
      for (final l in _langs) {
        final m = ShieldStrings.shieldTable(l);
        expect(m.keys.toSet(), en.keys.toSet(), reason: 'key set of $l');
        for (final e in m.entries) {
          expect(e.value.trim(), isNotEmpty, reason: '$l ${e.key}');
          for (final ph in ['{n}', '{d}', '{t}']) {
            expect(e.value.contains(ph), en[e.key]!.contains(ph), reason: '$l ${e.key} $ph');
          }
        }
      }
    });

    test('the shield keys are merged into the AppStrings table of each language', () {
      for (final l in _langs) {
        final t = AppStrings.forLocale(l);
        expect(t.fsTitle, ShieldStrings.shieldTable(l)['fsTitle']);
        for (final c in ShieldCategoryKeys.all) {
          expect(t.fsCategory(c), isNot(c), reason: '$l category $c');
        }
        for (final p in ShieldPresets.keys) {
          expect(t.fsPreset(p), isNot(p), reason: '$l preset $p');
        }
        for (final w in ['length', 'digits-only', 'repeated', 'sequence', 'common']) {
          expect(t.fsError('weak-pin:$w'), ShieldStrings.shieldTable(l)['fsWeak_$w']);
        }
        for (final w in ['too-short', 'dots-only', 'repeated', 'skips-dot']) {
          expect(t.fsError('weak-pattern:$w'), ShieldStrings.shieldTable(l)['fsWeakPat_$w']);
        }
        for (final r in ['unsupported-os', 'no-hardware', 'none-enrolled', 'unavailable']) {
          expect(t.fsBioUnavailable(r), ShieldStrings.shieldTable(l)['fsBioUnavail_$r']);
        }
      }
      expect(AppStrings.forLocale('fa').fsTitle, isNot(AppStrings.forLocale('en').fsTitle));
      expect(AppStrings.forLocale('tk').fsTitle, isNot(AppStrings.forLocale('en').fsTitle));
    });

    test('the shield pages hold no hard-coded user text', () {
      // every Text in lib/features/shield takes a localized value; the only
      // literals allowed are keys, asset names and the '–' placeholder
      for (final f in Directory('lib/features/shield').listSync().whereType<File>()) {
        final src = f.readAsStringSync();
        final literalText = RegExp(r"""Text\(\s*'[^'$]*[A-Za-z\u0600-\u06FF][^']*'""").allMatches(src);
        expect(literalText, isEmpty, reason: '${f.path}: ${literalText.map((m) => m.group(0)).join(', ')}');
      }
    });
  });

  // ------------------------------------------------------------ dashboard
  group('dashboard', () {
    Future<void> pumpWith(WidgetTester t, Object status, {String locale = 'en'}) async {
      _phone(t);
      final (f, c) = await _ready(t, session: false);
      f.status = status;
      await c.refresh();
      await t.pumpWidget(_app(FamilyShieldPage(store: _store(), controller: c), locale: locale));
      await _settle(t);
    }

    testWidgets('Protected shown only for the native protected state', (t) async {
      final en = AppStrings.forLocale('en');
      await pumpWith(t, {
        'state': 'protected',
        'reasons': <String>[],
        'tunnelUp': true,
        'dnsBlocked': 4,
        'flowBlocked': 2,
        'flowsKilled': 0,
      });
      expect(find.byKey(const ValueKey('shield-status-protected')), findsOneWidget);
      expect(find.text(en.fsStateProtected), findsOneWidget);
      expect(find.byKey(const ValueKey('shield-counters')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const ValueKey('shield-counters')), matching: find.text('4')),
        findsOneWidget,
      );
    });

    testWidgets('enabled but degraded → Protection Degraded with the reasons', (t) async {
      final en = AppStrings.forLocale('en');
      await pumpWith(t, {
        'state': 'degraded',
        'enabled': true,
        'reasons': ['local-socks-exposed:1819,1820', 'ipv6-not-captured', 'per-app-exclusions:1'],
        'tunnelUp': true,
      });
      expect(find.byKey(const ValueKey('shield-status-degraded')), findsOneWidget);
      expect(find.text(en.fsStateProtected), findsNothing);
      expect(find.byKey(const ValueKey('shield-reason-local-socks-exposed')), findsOneWidget);
      expect(find.byKey(const ValueKey('shield-reason-ipv6-not-captured')), findsOneWidget);
      expect(find.byKey(const ValueKey('shield-reason-per-app-exclusions')), findsOneWidget);
    });

    testWidgets('inactive renders its own state', (t) async {
      await pumpWith(t, {'state': 'inactive', 'reasons': ['no-tunnel'], 'enabled': true});
      expect(find.byKey(const ValueKey('shield-status-inactive')), findsOneWidget);
      expect(find.byKey(const ValueKey('shield-counters-none')), findsOneWidget);
    });

    testWidgets('validation failed renders its own state with the code detail', (t) async {
      await pumpWith(t, {'state': 'validation_failed', 'reasons': ['shield-snapshot-rejected:rc=3'], 'enabled': true});
      expect(find.byKey(const ValueKey('shield-status-validationFailed')), findsOneWidget);
      expect(find.textContaining('rc=3'), findsOneWidget);
    });

    testWidgets('a malformed status never shows Protected', (t) async {
      await pumpWith(t, {'enabled': true, 'state': 'yes', 'reasons': <String>[]});
      expect(find.byKey(const ValueKey('shield-status-protected')), findsNothing);
      expect(find.byKey(const ValueKey('shield-status-validationFailed')), findsOneWidget);
    });

    testWidgets('fa renders right-to-left', (t) async {
      await pumpWith(t, {'state': 'inactive', 'reasons': ['shield-disabled']}, locale: 'fa');
      final fa = AppStrings.forLocale('fa');
      final title = find.text(fa.fsStateInactive);
      expect(title, findsOneWidget);
      expect(Directionality.of(t.element(title)), TextDirection.rtl);
    });

    testWidgets('the enable switch is gated: no session → the PIN page', (t) async {
      await pumpWith(t, {'state': 'inactive', 'reasons': ['shield-disabled']});
      await t.tap(find.byKey(const ValueKey('toggle-shield-enabled')));
      await _settle(t);
      expect(find.byType(ShieldPinPage), findsOneWidget);
    });

    testWidgets('no PIN yet → the setup entry; the switch leads to onboarding', (t) async {
      _phone(t);
      FakeShieldNative().install(t);
      final c = _ctl();
      await t.pumpWidget(_app(FamilyShieldPage(store: _store(), controller: c)));
      await _settle(t);
      expect(find.byKey(const ValueKey('action-shield-setup')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('toggle-shield-enabled')));
      await _settle(t);
      expect(find.byType(ShieldOnboardingPage), findsOneWidget);
    });

    testWidgets('the settings entry exists on Android and is hidden on desktop', (t) async {
      _phone(t);
      FakeShieldNative().install(t);
      await t.pumpWidget(_app(SettingsScreen(store: _store())));
      await _settle(t);
      expect(find.byKey(const ValueKey('settings-cat-shield'), skipOffstage: false), findsOneWidget);
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(_app(SettingsScreen(store: _store())));
        await _settle(t);
        expect(find.byKey(const ValueKey('settings-cat-shield'), skipOffstage: false), findsNothing);
        expect(ShieldClient().supported, isFalse);
        await t.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  // ------------------------------------------------------- parent lock
  group('parent lock (pattern)', () {
    Future<(FakeShieldNative, ShieldController)> pumpLock(
      WidgetTester t,
      ShieldPinMode mode, {
      FakeShieldNative? fake,
    }) async {
      _phone(t);
      final f = fake ?? FakeShieldNative();
      f.install(t);
      final c = _ctl();
      await c.refresh();
      await t.pumpWidget(_app(ShieldPinPage(store: _store(), controller: c, mode: mode, autoBiometric: false)));
      await _settle(t);
      return (f, c);
    }

    Future<void> enter(WidgetTester t, String key, String v) async {
      await t.enterText(find.byKey(ValueKey('field-$key')), v);
      await t.pump();
    }

    Future<void> submit(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('action-shield-pin-submit')));
      await _settle(t);
    }

    testWidgets('setup: no default, too short, mismatch, weak, then the one-time recovery code', (t) async {
      final en = AppStrings.forLocale('en');
      final (f, c) = await pumpLock(t, ShieldPinMode.setup);
      expect(find.text(en.fsPatNoDefault), findsOneWidget);
      expect(find.byKey(const ValueKey('shield-pattern-step-1')), findsOneWidget);

      await drawPattern(t, '123');
      expect(find.text(en.fsPatTooShort), findsOneWidget);
      expect(find.byKey(const ValueKey('shield-pattern-step-1')), findsOneWidget);

      await drawPattern(t, '14753');
      expect(find.byKey(const ValueKey('shield-pattern-step-2')), findsOneWidget);
      await drawPattern(t, '14759');
      expect(find.text(en.fsPatMismatch), findsOneWidget);
      expect(find.byKey(const ValueKey('shield-pattern-step-1')), findsOneWidget);
      expect(f.calls.where((c) => c.$1 == 'pinSetup'), isEmpty);

      await drawPattern(t, '14753');
      await drawPattern(t, '14753');
      expect(find.byKey(const ValueKey('shield-recovery-code')), findsOneWidget);
      expect(find.text(f.recoveryCode), findsOneWidget);
      final setup = f.calls.lastWhere((c) => c.$1 == 'pinSetup').$2;
      expect(setup['pattern'], '14753');
      expect(setup.containsKey('pin'), isFalse);
      expect(f.kind, 'pattern');
      expect(c.hasSession, isTrue, reason: 'setup opens a session for onboarding');
    });

    testWidgets('a stroke over an unvisited dot picks it up (phone rule)', (t) async {
      final (f, _) = await pumpLock(t, ShieldPinMode.setup);
      // 1 → 3 passes over 2, 3 → 9 over 6: drawn "139" is "12369"
      await drawPattern(t, '139');
      await drawPattern(t, '12369');
      expect(find.byKey(const ValueKey('shield-recovery-code')), findsOneWidget);
      expect(f.pin, '12369');
    });

    testWidgets('unlock: wrong pattern shows attempts, then the backoff countdown', (t) async {
      final en = AppStrings.forLocale('en');
      final (f, c) = await pumpLock(
        t,
        ShieldPinMode.unlock,
        fake: FakeShieldNative()
          ..pin = '14753'
          ..kind = 'pattern',
      );
      expect(find.text(en.fsPatUnlockHint), findsOneWidget);
      await drawPattern(t, '1236');
      expect(find.text(en.fsPatWrong(4)), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        await drawPattern(t, '1236');
      }
      expect(find.byKey(const ValueKey('shield-pin-locked')), findsOneWidget);
      expect(c.hasSession, isFalse);
      // locked: the grid is disabled, no further native attempt is made
      final n = f.calls.where((c) => c.$1 == 'pinVerify').length;
      await drawPattern(t, '14753');
      expect(f.calls.where((c) => c.$1 == 'pinVerify').length, n);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('unlock: the right pattern opens a session and pops true', (t) async {
      _phone(t);
      final f = FakeShieldNative()
        ..pin = '14753'
        ..kind = 'pattern';
      f.install(t);
      final c = _ctl();
      await c.refresh();
      bool? result;
      await t.pumpWidget(_app(Builder(
        builder: (context) => Center(
          child: GestureDetector(
            key: const ValueKey('go'),
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              result = await Navigator.of(context).push<bool>(MaterialPageRoute(
                builder: (_) => ShieldPinPage(store: _store(), controller: c, mode: ShieldPinMode.unlock),
              ));
            },
            child: const SizedBox(width: 40, height: 40),
          ),
        ),
      )));
      await t.tap(find.byKey(const ValueKey('go')));
      await _settle(t);
      await drawPattern(t, '14753');
      expect(result, isTrue);
      expect(c.hasSession, isTrue);
      expect(f.calls.lastWhere((c) => c.$1 == 'pinVerify').$2['pattern'], '14753');
    });

    testWidgets('legacy PIN install: unlock asks the PIN, with the switch hint', (t) async {
      final en = AppStrings.forLocale('en');
      final (f, c) = await pumpLock(t, ShieldPinMode.unlock, fake: FakeShieldNative()..pin = '482915');
      expect(find.byKey(const ValueKey('shield-pattern-grid')), findsNothing);
      expect(find.text(en.fsPatSwitchHint), findsOneWidget);
      await enter(t, 'shield-pin-a', '000001');
      await submit(t);
      expect(find.text(en.fsPinWrong(4)), findsOneWidget);
      await enter(t, 'shield-pin-a', '482915');
      await submit(t);
      expect(c.hasSession, isTrue);
      expect(f.calls.lastWhere((c) => c.$1 == 'pinVerify').$2['pin'], '482915');
    });

    testWidgets('legacy PIN → switch to a pattern (change mode)', (t) async {
      final en = AppStrings.forLocale('en');
      final f = FakeShieldNative()..pin = '482915';
      _phone(t);
      f.install(t);
      final c = _ctl();
      await c.verifyPin('482915');
      await c.refresh();
      await t.pumpWidget(_app(ShieldPinPage(store: _store(), controller: c, mode: ShieldPinMode.change)));
      await _settle(t);
      expect(find.text(en.fsPatSwitchTitle), findsWidgets);
      await drawPattern(t, '36987');
      await drawPattern(t, '36987');
      expect(find.text('WXYZ-2345-6789-ABCD'), findsOneWidget);
      expect(f.kind, 'pattern');
      expect(f.pin, '36987');
      expect(f.calls.lastWhere((c) => c.$1 == 'pinChange').$2['newPattern'], '36987');
      expect(c.hasSession, isTrue, reason: 'a session is reopened with the new pattern');
      expect(c.pin?.isPattern, isTrue);
    });

    testWidgets('recovery code → forced new pattern → new recovery code', (t) async {
      final en = AppStrings.forLocale('en');
      final (f, _) = await pumpLock(
        t,
        ShieldPinMode.unlock,
        fake: FakeShieldNative()
          ..pin = '14753'
          ..kind = 'pattern',
      );
      await t.tap(find.byKey(const ValueKey('shield-pin-forgot')));
      await _settle(t);
      await enter(t, 'shield-recovery', 'abcd-efgh-jklm-npqr');
      await submit(t);
      expect(find.text(en.fsRecoveryAccepted), findsOneWidget);
      await drawPattern(t, '2589');
      await drawPattern(t, '2589');
      expect(find.text('WXYZ-2345-6789-ABCD'), findsOneWidget);
      expect(f.pin, '2589');
      final change = f.calls.lastWhere((c) => c.$1 == 'pinChange');
      expect(change.$2['token'], isNotNull);
      expect(change.$2['newPattern'], '2589');
    });

    testWidgets('biometric unlock: offered only when enabled, opens a session', (t) async {
      final en = AppStrings.forLocale('en');
      final f = FakeShieldNative()
        ..pin = '14753'
        ..kind = 'pattern'
        ..biometric = true;
      final (_, c) = await pumpLock(t, ShieldPinMode.unlock, fake: f);
      expect(find.byKey(const ValueKey('action-shield-bio-unlock')), findsOneWidget);
      // the pattern stays available beside it
      expect(find.byKey(const ValueKey('shield-pattern-grid')), findsOneWidget);
      f.bioOutcome = 'biometric-cancelled';
      await t.tap(find.byKey(const ValueKey('action-shield-bio-unlock')));
      await _settle(t);
      expect(c.hasSession, isFalse);
      expect(find.byKey(const ValueKey('shield-pin-error')), findsNothing);
      f.bioOutcome = 'biometric-invalidated';
      await t.tap(find.byKey(const ValueKey('action-shield-bio-unlock')));
      await _settle(t);
      expect(find.text(en.fsBioInvalidated), findsOneWidget);
      f.bioOutcome = 'ok';
      await t.tap(find.byKey(const ValueKey('action-shield-bio-unlock')));
      await _settle(t);
      expect(c.hasSession, isTrue);
      final call = f.calls.lastWhere((c) => c.$1 == 'bioUnlock').$2;
      expect(call['title'], en.fsBioPromptTitle);
      expect(call['negative'], en.fsBioPromptNegative);
    });

    testWidgets('biometric is off by default and not offered without enrollment', (t) async {
      final (_, _) = await pumpLock(
        t,
        ShieldPinMode.unlock,
        fake: FakeShieldNative()
          ..pin = '14753'
          ..kind = 'pattern',
      );
      expect(find.byKey(const ValueKey('action-shield-bio-unlock')), findsNothing);
    });

    testWidgets('settings: enabling biometrics warns first, then needs the pattern session', (t) async {
      final en = AppStrings.forLocale('en');
      _phone(t);
      final (f, c) = await _ready(t);
      await t.pumpWidget(_app(ShieldSettingsPage(store: _store(), controller: c)));
      await _settle(t);
      expect(find.byKey(const ValueKey('toggle-shield-biometric'), skipOffstage: false), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('toggle-shield-biometric')));
      await t.tap(find.byKey(const ValueKey('toggle-shield-biometric')));
      await _settle(t);
      expect(find.text(en.fsBioWarnTitle), findsOneWidget);
      // cancel: nothing is enabled
      await t.tap(find.byKey(const ValueKey('shield-bio-warn-no')));
      await _settle(t);
      expect(f.calls.where((c) => c.$1 == 'bioEnable'), isEmpty);
      await t.tap(find.byKey(const ValueKey('toggle-shield-biometric')));
      await _settle(t);
      await t.tap(find.byKey(const ValueKey('shield-bio-warn-yes')));
      await _settle(t);
      final call = f.calls.lastWhere((c) => c.$1 == 'bioEnable').$2;
      expect(call['token'], isNotNull);
      expect(f.biometric, isTrue);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('settings: no strong biometrics → the row explains why', (t) async {
      final en = AppStrings.forLocale('en');
      _phone(t);
      final (f, c) = await _ready(t);
      f.biometricAvailability = 'none-enrolled';
      await c.refresh();
      await t.pumpWidget(_app(ShieldSettingsPage(store: _store(), controller: c)));
      await _settle(t);
      expect(find.byKey(const ValueKey('shield-biometric-unavailable'), skipOffstage: false), findsOneWidget);
      expect(find.text(en.fsBioUnavailable('none-enrolled'), skipOffstage: false), findsOneWidget);
    });

    testWidgets('session expiry: a gated call re-asks the pattern and retries once', (t) async {
      _phone(t);
      final (f, c) = await _ready(t);
      f.expireNextGated = true; // native: the token expired
      await t.pumpWidget(_app(ShieldCategoriesPage(store: _store(), controller: c)));
      await _settle(t);
      await t.tap(find.byKey(const ValueKey('toggle-shield-cat-games')));
      await _settle(t);
      expect(find.byType(ShieldPinPage), findsOneWidget);
      expect(find.text(AppStrings.forLocale('en').fsSessionExpired), findsOneWidget);
      await drawPattern(t, '14753');
      final sets = f.calls.where((c) => c.$1 == 'setCategory').toList();
      expect(sets.length, 2, reason: 'refused once, retried once with the new token');
      expect(sets.last.$2['token'], isNot(sets.first.$2['token']));
      expect(f.profiles.first['categories'], contains('games'));
    });

    testWidgets('a locally expired session is dropped before calling native', (t) async {
      var now = DateTime(2026, 11, 27, 12);
      final f = FakeShieldNative(now: () => now.millisecondsSinceEpoch)
        ..pin = '14753'
        ..kind = 'pattern';
      f.install(t);
      final c = ShieldController(client: ShieldClient(supported: true), clock: () => now, expiryTimer: false);
      await c.verifyPattern('14753');
      expect(c.hasSession, isTrue);
      now = now.add(const Duration(minutes: 6));
      expect(c.hasSession, isFalse);
      var asked = 0;
      final a = await c.gated(() async {
        asked++;
        return false;
      }, (tok) => c.client.setEnabled(tok, true));
      expect(asked, 1);
      expect(a.error, ShieldErrors.sessionRequired);
      expect(c.expiredNotice, isTrue);
      expect(f.calls.where((x) => x.$1 == 'setEnabled'), isEmpty);
    });
  });

  group('pattern grid widget', () {
    testWidgets('reports the dot sequence; never mirrors in RTL', (t) async {
      _phone(t);
      final got = <String>[];
      await t.pumpWidget(_app(
        Scaffold(body: Center(child: PatternLock(onComplete: got.add))),
        locale: 'fa',
      ));
      await drawPattern(t, '7415');
      expect(got, ['7415']);
      // top-left is dot 1 in fa too
      final box = t.getRect(find.byKey(const ValueKey('shield-pattern-grid')));
      expect(PatternLock.dotCenter(box.width, 1).dx, lessThan(PatternLock.dotCenter(box.width, 3).dx));
    });

    testWidgets('too short → onTooShort, no completion; disabled → ignores strokes', (t) async {
      _phone(t);
      final got = <String>[];
      var short = 0;
      await t.pumpWidget(_app(Scaffold(
        body: Center(child: PatternLock(onComplete: got.add, onTooShort: () => short++)),
      )));
      await drawPattern(t, '12');
      expect(short, 1);
      expect(got, isEmpty);
      await t.pumpWidget(_app(Scaffold(
        body: Center(child: PatternLock(onComplete: got.add, enabled: false)),
      )));
      await drawPattern(t, '14753');
      expect(got, isEmpty);
    });

    test('middle-dot rule matches ParentPin.patternMiddle', () {
      expect(PatternLock.middle(1, 3), 2);
      expect(PatternLock.middle(1, 9), 5);
      expect(PatternLock.middle(7, 3), 5);
      expect(PatternLock.middle(2, 8), 5);
      expect(PatternLock.middle(1, 6), isNull);
      expect(PatternLock.middle(1, 2), isNull);
      expect(PatternLock.middle(5, 9), isNull);
    });
  });

  // ------------------------------------------------------- each screen
  group('screens', () {
    testWidgets('onboarding → pattern setup → profile → done', (t) async {
      _phone(t);
      final f = FakeShieldNative()..install(t);
      final c = _ctl();
      await c.refresh();
      await t.pumpWidget(_app(ShieldOnboardingPage(store: _store(), controller: c)));
      await _settle(t);
      final en = AppStrings.forLocale('en');
      expect(find.text(en.fsObPoint2), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('action-shield-ob-start')));
      await _settle(t);
      await drawPattern(t, '14753');
      await drawPattern(t, '14753');
      await t.tap(find.byKey(const ValueKey('action-shield-recovery-saved')));
      await _settle(t);
      expect(find.byType(ShieldProfilePage), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('shield-preset-toddler')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('action-shield-profile-create')));
      await _settle(t);
      expect(find.text(en.fsObDoneTitle), findsOneWidget);
      expect(f.activeProfileId, 'p1');
      expect(f.profiles.single['preset'], 'toddler');
      expect(f.enabled, isFalse, reason: 'the parent switches it on explicitly');
    });

    testWidgets('age profiles: all five presets, the note, switching', (t) async {
      _phone(t);
      final (f, c) = await _ready(t);
      f.profiles.add(f.profile('p2', 'child', name: 'Phone'));
      await c.refresh();
      await t.pumpWidget(_app(ShieldProfilePage(store: _store(), controller: c)));
      await _settle(t);
      final en = AppStrings.forLocale('en');
      for (final p in ShieldPresets.keys) {
        expect(find.byKey(ValueKey('shield-preset-$p')), findsOneWidget);
        expect(find.text(en.fsPreset(p)), findsWidgets);
      }
      expect(find.text(en.fsPresetNote), findsOneWidget);
      await t.tap(find.text(en.fsProfileUse));
      await _settle(t);
      expect(f.activeProfileId, 'p2');
    });

    testWidgets('categories: every category visible, mandatory locked on', (t) async {
      _phone(t);
      final (f, c) = await _ready(t);
      await t.pumpWidget(_app(ShieldCategoriesPage(store: _store(), controller: c)));
      await _settle(t);
      for (final k in ShieldCategoryKeys.all) {
        final shown = find.byKey(ValueKey('shield-cat-$k')).evaluate().isNotEmpty ||
            find.byKey(ValueKey('toggle-shield-cat-$k')).evaluate().isNotEmpty;
        expect(shown, isTrue, reason: k);
      }
      expect(find.byKey(const ValueKey('toggle-shield-cat-malware')), findsNothing);
      expect(find.byKey(const ValueKey('toggle-shield-cat-phishing')), findsNothing);
      await t.tap(find.byKey(const ValueKey('toggle-shield-cat-adult')));
      await _settle(t);
      final call = f.calls.lastWhere((x) => x.$1 == 'setCategory');
      expect(call.$2, containsPair('category', 'adult'));
      expect(call.$2, containsPair('on', false));
      expect(call.$2, containsPair('profileId', 'p1'));
      expect(call.$2['token'], isA<String>());
    });

    testWidgets('app restrictions: toggling restricts by package', (t) async {
      _phone(t);
      final (f, c) = await _ready(t);
      await t.pumpWidget(_app(ShieldAppsPage(
        store: _store(),
        controller: c,
        loadApps: () async => const [
          InstalledApp(packageName: 'com.example.game', label: 'Game'),
          InstalledApp(packageName: 'org.example.chat', label: 'Chat'),
        ],
      )));
      await _settle(t);
      await t.tap(find.byKey(const ValueKey('toggle-shield-app-com.example.game')));
      await _settle(t);
      expect(f.apps['p1'], {'com.example.game'});
      expect(f.calls.lastWhere((x) => x.$1 == 'restrictApp').$2, containsPair('package', 'com.example.game'));
      expect(c.restrictedApps, {'com.example.game'});
    });

    testWidgets('domain rules: blocklist and allowlist add / remove', (t) async {
      _phone(t);
      final (f, c) = await _ready(t);
      final en = AppStrings.forLocale('en');
      await t.pumpWidget(_app(ShieldDomainsPage(store: _store(), controller: c)));
      await _settle(t);
      await t.enterText(find.byKey(const ValueKey('field-shield-rule-block')), 'bad.example');
      await t.tap(find.byKey(const ValueKey('action-shield-rule-add-block')));
      await _settle(t);
      await t.enterText(find.byKey(const ValueKey('field-shield-rule-allow')), 'school.example');
      await t.tap(find.byKey(const ValueKey('action-shield-rule-add-allow')));
      await _settle(t);
      expect(f.rules.map((r) => (r['value'], r['action'])), [('bad.example', 'block'), ('school.example', 'allow')]);
      expect(find.text('bad.example'), findsOneWidget);
      // invalid → native error, localized
      await t.enterText(find.byKey(const ValueKey('field-shield-rule-block')), 'nodot');
      await t.tap(find.byKey(const ValueKey('action-shield-rule-add-block')));
      await _settle(t);
      expect(find.text(en.fsError('invalid-argument')), findsOneWidget);
      await t.tap(find.text(en.fsRemove).first);
      await _settle(t);
      expect(f.rules.length, 1);
    });

    testWidgets('activity: empty state with no events — nothing invented', (t) async {
      _phone(t);
      final (_, c) = await _ready(t);
      await t.pumpWidget(_app(ShieldActivityPage(store: _store(), controller: c)));
      await _settle(t);
      expect(find.byKey(const ValueKey('shield-act-empty')), findsOneWidget);
      expect(find.byKey(const ValueKey('shield-act-total')), findsNothing);
    });

    testWidgets('activity: real rows are listed with their counts', (t) async {
      _phone(t);
      final (f, c) = await _ready(t);
      f.eventRows = [
        {'kind': 'dns_block', 'level': 4, 'category': 'adult', 'app': null, 'domain': null, 'count': 7, 'first': 0, 'last': 0},
        {'kind': 'flow_block', 'level': 3, 'category': null, 'app': 'com.example.game', 'domain': null, 'count': 2, 'first': 0, 'last': 0},
      ];
      await t.pumpWidget(_app(ShieldActivityPage(store: _store(), controller: c)));
      await _settle(t);
      expect(find.byKey(const ValueKey('shield-act-list')), findsOneWidget);
      expect(find.text('9'), findsOneWidget);
      final ev = f.calls.lastWhere((x) => x.$1 == 'events');
      expect(ev.$2['from'], isA<int>());
      expect(ev.$2['token'], isA<String>());
    });

    testWidgets('activity: locked without a session', (t) async {
      _phone(t);
      final (f, c) = await _ready(t, session: false);
      await t.pumpWidget(_app(ShieldActivityPage(store: _store(), controller: c)));
      await _settle(t);
      expect(find.byKey(const ValueKey('shield-act-locked')), findsOneWidget);
      expect(f.calls.where((x) => x.$1 == 'events'), isEmpty);
    });

    testWidgets('settings: strict mode default OFF, unknown policy per profile', (t) async {
      _phone(t);
      final (f, c) = await _ready(t);
      await t.pumpWidget(_app(ShieldSettingsPage(store: _store(), controller: c)));
      await _settle(t);
      expect(c.activeProfile!.strict.enabled, isFalse);
      expect(find.byKey(const ValueKey('toggle-shield-strict-dot')), findsNothing);
      final en = AppStrings.forLocale('en');
      await t.tap(find.byKey(ValueKey('pill-shield-unknown-${en.fsSetUnknownBlock}')));
      await _settle(t);
      expect(f.profiles.first['unknownPolicy'], 'block');
      await t.tap(find.byKey(const ValueKey('toggle-shield-strict')));
      await _settle(t);
      expect((f.profiles.first['strict'] as Map)['enabled'], isTrue);
      expect(find.byKey(const ValueKey('toggle-shield-strict-dot')), findsOneWidget);
    });
  });

  test('every method the Dart client sends is dispatched by the Kotlin side', () {
    final dart = File('lib/shield/shield_client.dart').readAsStringSync();
    final sent = {
      for (final m in RegExp(r"(?:call|_raw|_rawOrNull)\('([A-Za-z]+)'").allMatches(dart)) m.group(1)!,
    };
    const dir = 'android/app/src/main/kotlin/com/chakcaad/aethone/shield';
    final kotlin = File('$dir/ShieldAdmin.kt').readAsStringSync() + File('$dir/ShieldChannel.kt').readAsStringSync();
    final dispatched = {
      for (final m in RegExp(r'"([A-Za-z]+)"(?:, "[A-Za-z]+")* ->').allMatches(kotlin)) m.group(1)!,
      for (final m in RegExp(r'"[A-Za-z]+", "([A-Za-z]+)" ->').allMatches(kotlin)) m.group(1)!,
    };
    expect(sent.length, greaterThanOrEqualTo(29));
    expect(dispatched.containsAll(sent), isTrue, reason: 'not dispatched: ${sent.difference(dispatched)}');
    // the gated set mirrors ShieldAdmin.GATED verbatim
    final gatedBlock = RegExp(r'val GATED = setOf\(([^)]*)\)').firstMatch(kotlin)!.group(1)!;
    final gated = {for (final m in RegExp(r'"([A-Za-z]+)"').allMatches(gatedBlock)) m.group(1)!};
    expect(ShieldClient.gated, gated);
  });
}
