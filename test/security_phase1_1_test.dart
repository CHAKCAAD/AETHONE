// Security Phase 1.1 — Flutter <-> Native kill-switch consistency (CRITICAL
// #2) and the runtime protection state model (§5).
//
// The native half is a FAKE here that follows the documented ProtectionStore
// contract (stored > migrated Flutter preference > default ON, synchronous
// commit, the written value echoed back). The real store is covered by the
// Kotlin KillSwitchResolverTest (JVM) and ProtectionStoreRobolectricTest
// (CI). Real-device Always-on behaviour: NOT TESTED (see the report).
import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/protection_channel.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/features/settings/protection_section.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accent_system_test.dart' show ScriptedEngine;

/// The native ProtectionStore + VpnService.protection() contract.
class FakeNative {
  FakeNative({this.stored, this.flutterLegacy, this.withSource = true});

  bool? stored; // native key
  bool? flutterLegacy; // FlutterSharedPreferences key (pre-native installs)
  final bool withSource; // false = an older native half
  bool refuseWrites = false;
  final calls = <MethodCall>[];
  Map<String, Object?> runtime = {'state': 'off'};

  Map<String, Object?> _status() {
    String source;
    bool value;
    if (stored != null) {
      source = 'stored';
      value = stored!;
    } else if (flutterLegacy != null) {
      source = 'migrated';
      value = flutterLegacy!;
      stored = value;
    } else {
      source = 'default';
      value = true;
      stored = value;
    }
    return {
      ...runtime,
      'killSwitch': value,
      'killSwitchSource': withSource ? source : null,
      'systemExclusions': 'off',
      'level': value ? 'app-kill-switch' : 'none',
    };
  }

  void install(TestWidgetsFlutterBinding b) {
    b.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('aethone/engine'),
      (call) async {
        calls.add(call);
        switch (call.method) {
          case 'protectionStatus':
            return _status();
          case 'setProtectionConfig':
            final ks = (call.arguments as Map)['killSwitch'] as bool?;
            if (ks != null && !refuseWrites) stored = ks;
            return _status();
        }
        return null;
      },
    );
  }

  int get writes => calls.where((c) => c.method == 'setProtectionConfig').length;
}

Widget _booth(Widget child) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: AethoneApp.supportedLocales,
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  final b = TestWidgetsFlutterBinding.ensureInitialized();
  final en = AppStrings.forLocale('en');

  setUp(() => ProtectionChannel.supportedOverride = true);
  tearDown(() {
    ProtectionChannel.supportedOverride = null;
    b.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('aethone/engine'), null);
  });

  group('kill switch: one source of truth (cold start / upgrade / corrupt)', () {
    Future<ConnectionStore> restore(Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      final s = ConnectionStore(engine: ScriptedEngine());
      final p = SettingsPersistence();
      await p.restore(s);
      await p.ksReconcile;
      return s;
    }

    test('fresh install: UI and native both ON (explicit default), nothing overwritten', () async {
      final n = FakeNative()..install(b);
      final s = await restore({});
      expect(s.killSwitch, isTrue);
      expect(n.stored, isTrue);
      expect(n.writes, 0, reason: 'a default is never pushed over native');
    });

    test('native already enforces OFF (e.g. Always-on ran first after a '
        'Dart prefs loss): the UI adopts OFF instead of showing ON', () async {
      FakeNative(stored: false).install(b);
      final s = await restore({});
      expect(s.killSwitch, isFalse);
    });

    test('upgrade from a pre-native build: the user OFF choice is migrated, '
        'not replaced by the ON default', () async {
      final n = FakeNative(flutterLegacy: false)..install(b);
      final s = await restore({SettingsKeys.killSwitch: false});
      expect(s.killSwitch, isFalse);
      expect(n.stored, isFalse);
    });

    test('native and Dart disagree, both stored: native (what is enforced) wins', () async {
      FakeNative(stored: true).install(b);
      final s = await restore({SettingsKeys.killSwitch: false});
      expect(s.killSwitch, isTrue);
    });

    test('native fell back to its default but Dart holds a choice: Dart is written to native', () async {
      final n = FakeNative()..install(b);
      // the fake resolves 'default' only when it has neither value
      final s = await restore({SettingsKeys.killSwitch: false});
      expect(n.writes, 1);
      expect(n.stored, isFalse);
      expect(s.killSwitch, isFalse);
    });

    test('older native half (no source): the Dart value is pushed (Phase 1 behaviour)', () async {
      final n = FakeNative(stored: true, withSource: false)..install(b);
      final s = await restore({SettingsKeys.killSwitch: false});
      expect(n.stored, isFalse);
      expect(s.killSwitch, isFalse);
    });

    test('corrupt Dart value (wrong type) never throws and does not count as a choice', () async {
      FakeNative(stored: false).install(b);
      final s = await restore({SettingsKeys.killSwitch: 'yes'});
      expect(s.killSwitch, isFalse);
    });

    test('no native layer (desktop): the Dart value stays, no channel traffic', () async {
      ProtectionChannel.supportedOverride = false;
      final n = FakeNative()..install(b);
      final s = await restore({SettingsKeys.killSwitch: false});
      expect(s.killSwitch, isFalse);
      expect(n.calls, isEmpty);
    });
  });

  group('kill switch: runtime changes', () {
    test('toggle writes native and the UI keeps what native confirms', () async {
      final n = FakeNative(stored: true)..install(b);
      final s = ConnectionStore(engine: ScriptedEngine());
      s.setKillSwitch(false);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(n.stored, isFalse);
      expect(s.killSwitch, isFalse);
    });

    test('a refused native write reverts the switch (UI never shows OFF while native enforces ON)', () async {
      final n = FakeNative(stored: true)
        ..refuseWrites = true
        ..install(b);
      final s = ConnectionStore(engine: ScriptedEngine());
      s.setKillSwitch(false);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(n.stored, isTrue);
      expect(s.killSwitch, isTrue);
    });
  });

  group('ProtectionPhase (runtime, never settings alone)', () {
    ProtectionStatus st(Map<Object?, Object?> m) =>
        ProtectionStatus.fromMap({'killSwitch': false, ...m})!;

    test('mapping', () {
      expect(ProtectionPhase.of(null), ProtectionPhase.unavailable);
      expect(st({'state': 'protected'}).phase, ProtectionPhase.active);
      expect(st({'state': 'blocking', 'network': {'present': true}}).phase,
          ProtectionPhase.holdingTraffic);
      expect(st({'state': 'blocking', 'network': {'present': false}}).phase,
          ProtectionPhase.waitingForNetwork);
      expect(st({'state': 'blocking', 'network': {'present': true, 'captive': true}}).phase,
          ProtectionPhase.waitingForNetwork);
      expect(st({'state': 'blocking', 'network': {'present': true, 'validated': false}}).phase,
          ProtectionPhase.holdingTraffic, reason: 'VALIDATED is not required');
      expect(st({'state': 'starting'}).phase, ProtectionPhase.starting);
      expect(st({'state': 'error'}).phase, ProtectionPhase.error);
      expect(st({'state': 'off'}).phase, ProtectionPhase.disabled);
      expect(st({'state': 'off', 'killSwitch': true}).phase, ProtectionPhase.configured);
      expect(st({'state': 'off', 'lockdown': true}).phase, ProtectionPhase.configured);
    });

    test('kill switch ON without a tunnel is "configured", never "active"', () {
      final s = st({'state': 'off', 'killSwitch': true, 'level': 'app-kill-switch'});
      expect(s.phase, isNot(ProtectionPhase.active));
      expect(s.phase, isNot(ProtectionPhase.holdingTraffic));
    });
  });

  group('ProtectionSection live state', () {
    void size(WidgetTester t) {
      t.view.physicalSize = const Size(402 * 3, 2000 * 3);
      t.view.devicePixelRatio = 3.0;
      addTearDown(t.view.reset);
    }

    testWidgets('four separate concepts + hold note when the kill switch is off during a hold', (t) async {
      size(t);
      await t.pumpWidget(_booth(ProtectionSection(
        pollEvery: null,
        loader: () async => ProtectionStatus.fromMap({
          'state': 'blocking',
          'killSwitch': false,
          'level': 'none',
          'alwaysOn': true,
          'lockdown': false,
          'tunHold': true,
          'network': {'present': true},
        }),
      )));
      await t.pumpAndSettle();
      expect(find.text(en.protStateBlocking), findsOneWidget);
      expect(find.text(en.protHoldKsOff), findsOneWidget);
      expect(find.text('${en.protKillSwitchLine}: ${en.settingsOff}'), findsOneWidget);
      expect(find.text('${en.protAlwaysOn}: ${en.settingsOn}'), findsOneWidget);
      expect(find.text('${en.protLockdown}: ${en.settingsOff}'), findsOneWidget);
      expect(find.text('${en.protTunLine}: ${en.protTunHold}'), findsOneWidget);
    });

    testWidgets('error state never claims protection', (t) async {
      size(t);
      await t.pumpWidget(_booth(ProtectionSection(
        pollEvery: null,
        loader: () async => ProtectionStatus.fromMap({
          'state': 'error', 'killSwitch': true, 'level': 'app-kill-switch',
        }),
      )));
      await t.pumpAndSettle();
      expect(find.text(en.protStateError), findsOneWidget);
      expect(find.text(en.protStateProtected), findsNothing);
      expect(find.text(en.protStateBlocking), findsNothing);
      expect(find.text('${en.protTunLine}: ${en.protTunNone}'), findsOneWidget);
    });

    testWidgets('kill-switch toggle, app resume and polling all re-read native', (t) async {
      size(t);
      var reads = 0;
      var state = 'off';
      Future<ProtectionStatus?> loader() async {
        reads++;
        return ProtectionStatus.fromMap({'state': state, 'killSwitch': true, 'tunSession': state == 'protected'});
      }

      Widget w(bool ks) => _booth(ProtectionSection(
        loader: loader, killSwitch: ks, pollEvery: const Duration(seconds: 3),
      ));
      await t.pumpWidget(w(true));
      await t.pump();
      expect(reads, 1);
      expect(find.text(en.protStateConfigured), findsOneWidget);

      await t.pumpWidget(w(false)); // toggle
      await t.pump();
      expect(reads, 2);

      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed); // back from VPN settings
      await t.pump();
      expect(reads, 3);

      state = 'protected';
      await t.pump(const Duration(seconds: 3)); // live poll
      await t.pump();
      expect(reads, 4);
      expect(find.text(en.protStateProtected), findsOneWidget);
      expect(find.text('${en.protTunLine}: ${en.protTunSession}'), findsOneWidget);

      await t.pumpWidget(const SizedBox()); // disposed: timer cancelled
      await t.pump(const Duration(seconds: 10));
      expect(reads, 4);
    });
  });
}
