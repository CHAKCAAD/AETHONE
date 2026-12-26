// Security Phase 1 — the pure network recovery policy and the protection
// status bridge (Android behaviour itself is covered by the Kotlin net.*
// suites; device behaviour needs a real-device leak test, see the report).
import 'package:aethone/connection/network_recovery.dart';
import 'package:aethone/connection/protection_channel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NetworkRecoveryPolicy', () {
    NetworkRecoveryPolicy fast({DateTime Function()? clock}) => NetworkRecoveryPolicy(
      clock: clock,
      pollStep: const Duration(milliseconds: 5),
      settleAfterFlap: const Duration(milliseconds: 80),
    );

    test('unknown network is usable (never blocks on missing information)', () {
      final p = fast();
      expect(p.known, isFalse);
      expect(p.usable, isTrue);
      expect(p.unusableReason, isNull);
    });

    test('lost / captive are not usable and name an honest reason', () {
      final p = fast();
      p.onEvent(NetChange.lost, present: false, captive: false);
      expect(p.usable, isFalse);
      expect(p.unusableReason, 'networkUnavailable');
      p.onEvent(NetChange.captive, present: true, captive: true);
      expect(p.usable, isFalse);
      expect(p.unusableReason, 'captivePortal');
    });

    test('VALIDATED is not required (networks that block the connectivity check)', () {
      final p = fast();
      p.onEvent(NetChange.available, present: true, captive: false, validated: false);
      expect(p.usable, isTrue);
    });

    test('waitUsable returns as soon as the portal is signed in', () async {
      final p = fast();
      p.onEvent(NetChange.captive, present: true, captive: true);
      final sw = Stopwatch()..start();
      final f = p.waitUsable(budget: const Duration(seconds: 5), cancelled: () => false);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      p.onEvent(NetChange.validated, present: true, captive: false, validated: true);
      expect(await f, NetWaitOutcome.usable);
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
      expect(p.pendingWaiters, 0);
    });

    test('waitUsable is bounded and cancellable', () async {
      final p = fast();
      p.onEvent(NetChange.lost, present: false, captive: false);
      expect(
        await p.waitUsable(budget: const Duration(milliseconds: 40), cancelled: () => false),
        NetWaitOutcome.timedOut,
      );
      var cancel = false;
      final f = p.waitUsable(budget: const Duration(seconds: 5), cancelled: () => cancel);
      cancel = true;
      expect(await f, NetWaitOutcome.cancelled);
      expect(p.pendingWaiters, 0);
    });

    test('waitForChange wakes on a usable change, times out otherwise, leaks nothing', () async {
      final p = fast();
      final f = p.waitForChange(const Duration(seconds: 5));
      p.onEvent(NetChange.switched, present: true, captive: false);
      expect(await f, isTrue);
      expect(await p.waitForChange(const Duration(milliseconds: 10)), isFalse);
      // a change into an UNUSABLE network does not wake a probe
      final g = p.waitForChange(const Duration(milliseconds: 40));
      p.onEvent(NetChange.captive, present: true, captive: true);
      expect(await g, isFalse);
      expect(p.pendingWaiters, 0);
    });

    test('flapping requires a quiet settle period before recovery probes', () async {
      final p = fast();
      for (var i = 0; i < 4; i++) {
        p.onEvent(NetChange.switched, present: true, captive: false);
      }
      expect(p.flapping, isTrue);
      final sw = Stopwatch()..start();
      expect(
        await p.waitUsable(budget: const Duration(seconds: 3), cancelled: () => false),
        NetWaitOutcome.usable,
      );
      expect(sw.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 70)));
    });

    test('flap window expires with the clock', () {
      var now = DateTime(2026, 12, 14, 12);
      final p = NetworkRecoveryPolicy(clock: () => now);
      for (var i = 0; i < 4; i++) {
        p.onEvent(NetChange.lost, present: false, captive: false);
      }
      expect(p.flapping, isTrue);
      now = now.add(const Duration(seconds: 61));
      expect(p.flapping, isFalse);
    });

    test('platform map + wire names', () {
      final p = fast();
      p.onPlatformEvent(<Object?, Object?>{
        'change': 'link-changed',
        'present': true,
        'captive': false,
        'validated': true,
        'transport': 'cellular',
      });
      expect(p.transport, 'cellular');
      expect(p.validated, isTrue);
      expect(parseNetChange('bogus'), NetChange.none);
      expect(parseNetChange('validated'), NetChange.validated);
    });
  });

  group('ProtectionStatus / ProtectionChannel', () {
    test('parses the native map; unknown Always-on stays null (never guessed)', () {
      final s = ProtectionStatus.fromMap(<Object?, Object?>{
        'state': 'blocking',
        'killSwitch': true,
        'systemExclusions': 'public_wifi',
        'level': 'app-kill-switch',
        'alwaysOn': null,
        'lockdown': null,
        'holdReason': 'failure',
        'ipv6': 'blocked',
        'scope': <Object?, Object?>{'skippedSharedUid': <Object?, Object?>{'x': <String>['y']}},
        'network': <Object?, Object?>{'captive': true},
      })!;
      expect(s.blocking, isTrue);
      expect(s.alwaysOn, isNull);
      expect(s.lockdown, isNull);
      expect(s.captivePortal, isTrue);
      expect(s.ipv6, 'blocked');
      expect((s.scope['skippedSharedUid'] as Map).length, 1);
      expect(ProtectionStatus.fromMap(null), isNull);
    });

    test('off Android the bridge is inert (no platform call, no throw)', () async {
      ProtectionChannel.supportedOverride = false;
      addTearDown(() => ProtectionChannel.supportedOverride = null);
      expect(await ProtectionChannel.status(), isNull);
      expect(await ProtectionChannel.setConfig(killSwitch: true), isNull);
      expect(await ProtectionChannel.openVpnSettings(), isFalse);
    });

    test('supported but no native half answers -> null, never throws', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      ProtectionChannel.supportedOverride = true;
      addTearDown(() => ProtectionChannel.supportedOverride = null);
      expect(await ProtectionChannel.status(), isNull);
      expect(await ProtectionChannel.setConfig(systemExclusions: 'public_wifi'), isNull);
    });
  });
}
