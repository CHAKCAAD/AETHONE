// AHRE M3/M5 — the adapter hook, end to end against the scripted core and
// the Android VPN model (the same rig the Phase 1.2 × IAPE tests use).
import 'package:aethone/connection/ahre/ahre_coordinator.dart';
import 'package:aethone/connection/ahre/network_intelligence.dart';
import 'package:aethone/connection/ahre/route_policy.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/network_recovery.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/smart_scorecard.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/android_vpn_model.dart';
import 'support/test_ports.dart';

/// Drawn per test process (test/support/test_ports.dart): fixed offsets
/// collided across files running in parallel.
late final int _offset;
int get _port => 1819 + _offset;

class _Config implements EngineConfigSource, AhreSettingsSource {
  _Config(
    this.selectedProtocol,
    this.ahreAutoScope,
    this.ahreAllowTransportSwitch,
  );
  @override
  final ProtocolId selectedProtocol;
  @override
  final AutoScope ahreAutoScope;
  @override
  final bool ahreAllowTransportSwitch;
  @override
  bool get protocolModeSmart => true;
  @override
  ConnectionMode get connectionMode => ConnectionMode.tunnel;
  @override
  String? get selectedCountryCode => null;
  @override
  String get psiphonLocation => 'auto';
  @override
  String get torLocation => 'auto';
  @override
  String get lanternLocation => 'auto';
  @override
  int get scanSpeed => 5;
  @override
  // These AHRE scenarios were written for a user on HTTP/3; S3.11 made
  // HTTP/2 the DEFAULT, so HTTP/3 is pinned here as the user's explicit
  // choice (the scenarios keep testing what they test; the new default
  // itself is covered by s311_defaults_test / aether250_test).
  final CoreSettings coreSettings = CoreSettings(h2Transport: false);
  @override
  String? get routingRegion => null;
  @override
  AppTunnelMode get appTunnelMode => AppTunnelMode.all;
  @override
  Set<String> get appTunnelApps => const <String>{};
  @override
  List<HybridRule> hybridRulesFor(ProtocolId profile) => const [];
}

class _Rig {
  _Rig(List<String> outcomes, _Config cfg)
    : core = ScriptedCore(_port, outcomes) {
    vpn.install();
    adapter = PlatformEngineAdapter(
      coreFactory: () => core,
      iape: IapeHub.memory(),
      scorecard: SmartScorecard(),
      portOffset: _offset,
      statsInterval: const Duration(hours: 1),
    );
    adapter.events.listen(events.add);
    adapter.bind(cfg);
  }
  final AndroidVpnModel vpn = AndroidVpnModel();
  final ScriptedCore core;
  late final PlatformEngineAdapter adapter;
  final List<EngineEvent> events = [];
  List<EngineStateChanged> get states =>
      events.whereType<EngineStateChanged>().toList();
  VpnState? get last => states.isEmpty ? null : states.last.state;
  List<ProtocolId> get tried => [
    for (final e in events.whereType<EngineSmartAttempt>()) e.candidate,
  ];

  Future<void> until(bool Function() c, {int maxMs = 60000}) async {
    final sw = Stopwatch()..start();
    while (!c()) {
      if (sw.elapsedMilliseconds > maxMs) {
        fail(
          'not reached; states=${states.map((s) => '${s.state.name}:${s.errorCode}').toList()}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> dispose() async {
    await adapter.disconnect();
    await core.dispose();
  }
}

void main() {
  setUpAll(() async {
    _offset = await reservePortOffset();
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    AhreFlags.orchestrator = false;
    AhreFlags.supervisor = false;
    AhreFlags.tunReuse = false;
    AhreFlags.nativeRetarget = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(engineChannelName), null);
  });

  test('flag OFF: a manual MASQUE pick with scope Extended is the plain '
      'manual walk (no AHRE attempts, no second route)', () async {
    final r = _Rig([
      'dead',
    ], _Config(ProtocolId.masque, AutoScope.extended, true));
    try {
      await r.adapter.connect();
      await r.until(() => r.last == VpnState.failed);
      expect(r.tried, isEmpty);
      expect(r.core.starts, 1);
    } finally {
      await r.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('flag ON + Fixed scope: still the plain manual walk', () async {
    AhreFlags.orchestrator = true;
    final r = _Rig(['dead'], _Config(ProtocolId.masque, AutoScope.fixed, true));
    try {
      await r.adapter.connect();
      await r.until(() => r.last == VpnState.failed);
      expect(r.tried, isEmpty);
      expect(r.core.starts, 1);
    } finally {
      await r.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('flag ON + Shape: anchor fails, an admitted WARP route connects; '
      'Connected only after the probe', () async {
    AhreFlags.orchestrator = true;
    final r = _Rig([
      'dead',
      'ok',
    ], _Config(ProtocolId.masque, AutoScope.shape, true));
    try {
      await r.adapter.connect();
      await r.until(() => r.last == VpnState.connected);
      expect(r.tried.length, 2);
      expect(r.tried.first, ProtocolId.masque, reason: 'anchor first');
      expect(r.events.whereType<EngineSmartResolved>().length, 1);
      expect(r.core.starts, 2);
    } finally {
      await r.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('flag ON + Shape, transport locked: only MASQUE with the user\'s '
      'transport may run (no WireGuard, no H2)', () async {
    AhreFlags.orchestrator = true;
    final r = _Rig([
      'dead',
      'dead',
      'dead',
    ], _Config(ProtocolId.masque, AutoScope.shape, false));
    try {
      await r.adapter.connect();
      await r.until(() => r.last == VpnState.failed);
      // Connection-model redesign: WARP's MASQUE-carried legs (gool, mim)
      // are WARP routes too, so Shape on MASQUE is no longer a disguised
      // Fixed (audit D16). Still never a WireGuard-carried leg and never H2.
      expect(r.tried, [ProtocolId.masque, ProtocolId.gool, ProtocolId.mim]);
      for (final a in r.core.startArgs) {
        expect(a.contains('--gool-classic'), isFalse, reason: '$a');
        expect(a.contains('wg'), isFalse, reason: '$a');
        expect(a.contains('--h2'), isFalse, reason: '$a');
      }
      expect(r.states.last.errorCode, 'smartExhausted');
    } finally {
      await r.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  group('M5 recovery at the adapter level (scripted core)', () {
    Future<_Rig> upOnAhre(
      List<String> outcomes, {
      bool transportSwitch = true,
    }) async {
      AhreFlags.orchestrator = true;
      final r = _Rig(
        outcomes,
        _Config(ProtocolId.masque, AutoScope.shape, transportSwitch),
      );
      await r.adapter.connect();
      await r.until(() => r.last == VpnState.connected);
      return r;
    }

    test('supervisor OFF: a dead AHRE session is never re-dialled behind '
        'the user (manual-pick semantics)', () async {
      final r = await upOnAhre(['ok', 'ok']);
      try {
        r.core.kill(); // listener gone: the recovery probes fail
        r.adapter.debugHealthFailed();
        await Future<void>.delayed(const Duration(seconds: 24));
        // Identical to the base MANUAL-pick policy (giveUp: the drop is
        // recorded, nothing is re-dialled; the core-death / ticker paths own
        // the end state, as for any manual session).
        expect(r.core.starts, 1, reason: 'no retry, no failover');
        expect(r.vpn.startRequests, 1, reason: 'no new tunnel either');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('supervisor ON: same route retried first and reconnects; every '
        're-dial stops the old session as RECONNECT (native hold)', () async {
      final r = await upOnAhre(['ok', 'ok']);
      AhreFlags.supervisor = true;
      try {
        r.core.kill();
        r.adapter.debugHealthFailed();
        await r.until(() => r.core.starts == 2, maxMs: 60000);
        await r.until(() => r.last == VpnState.connected, maxMs: 60000);
        final resolved = r.events.whereType<EngineSmartResolved>().toList();
        expect(resolved.last.protocol, ProtocolId.masque, reason: 'same route');
        expect(r.vpn.stopReasons, contains('reconnect'));
        expect(
          r.vpn.stopReasons,
          isNot(contains('user')),
          reason: 'never a full stop (no gap outside the hold)',
        );
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('supervisor ON: retries exhausted → fails over to a gate-admitted '
        'route, never outside the admitted set', () async {
      final r = await upOnAhre(['ok', 'dead', 'dead', 'ok']);
      final first = r.adapter.debugAhreRoute!;
      AhreFlags.supervisor = true;
      try {
        r.core.kill();
        r.adapter.debugHealthFailed();
        await r.until(() => r.core.starts == 4, maxMs: 90000);
        await r.until(() => r.last == VpnState.connected, maxMs: 60000);
        final resolved = r.events.whereType<EngineSmartResolved>().toList();
        final now = r.adapter.debugAhreRoute!;
        expect(now.key, isNot(first.key), reason: 'failover moved route');
        final admitted = RoutePolicy.evaluate(
          AhreCoordinator.instance.catalog,
          AhreCoordinator.instance.intent(
            anchor: first,
            scope: AutoScope.shape,
            h2: false,
            allowTransportSwitch: true,
            power: const PowerState(),
            metered: false,
          ),
        ).allowed.map((x) => x.key);
        expect(admitted, contains(now.key), reason: 'gate-admitted only');
        expect(resolved.last.protocol, now.protocol);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('M6 TUN level 1 — keep the live TUN on a same-route retry', () {
    Future<_Rig> upOnAhre(List<String> outcomes) async {
      AhreFlags.orchestrator = true;
      final r = _Rig(
        outcomes,
        _Config(ProtocolId.masque, AutoScope.shape, true),
      );
      await r.adapter.connect();
      await r.until(() => r.last == VpnState.connected);
      return r;
    }

    test('budget rule: only flag ON + tunnel + same route gets a budget', () {
      const w = Duration(seconds: 150);
      expect(
        PlatformEngineAdapter.ahreKeepBudgetFor(
          tunReuse: true, tunnelMode: true, sameRoute: true, routeWorstCase: w),
        w,
      );
      for (final c in [
        [false, true, true],
        [true, false, true],
        [true, true, false],
      ]) {
        expect(
          PlatformEngineAdapter.ahreKeepBudgetFor(
            tunReuse: c[0], tunnelMode: c[1], sameRoute: c[2], routeWorstCase: w),
          isNull,
          reason: '$c',
        );
      }
    });

    test('budget rule, level 2 (audit fix): nativeRetarget keeps the TUN '
        'for a failover between non-Tor routes only', () {
      const w = Duration(seconds: 150);
      Duration? f({
        bool tunReuse = false,
        bool tunnel = true,
        bool same = false,
        bool retarget = true,
        bool tor = false,
      }) => PlatformEngineAdapter.ahreKeepBudgetFor(
        tunReuse: tunReuse,
        tunnelMode: tunnel,
        sameRoute: same,
        routeWorstCase: w,
        nativeRetarget: retarget,
        torInvolved: tor,
      );
      expect(f(), w, reason: 'failover, retarget on, no Tor');
      expect(f(tor: true), isNull, reason: 'Tor never retargets');
      expect(f(retarget: false), isNull, reason: 'flag off');
      expect(f(tunnel: false), isNull, reason: 'proxy mode');
      expect(f(same: true), w, reason: 'level 2 keeps across retries too');
      expect(f(same: true, retarget: false), isNull, reason: 'no flag');
      expect(f(same: true, tunReuse: true), w);
      // defaults: no level 2 unless explicitly asked, Tor assumed
      expect(
        PlatformEngineAdapter.ahreKeepBudgetFor(
          tunReuse: false, tunnelMode: true, sameRoute: false, routeWorstCase: w),
        isNull,
      );
    });

    test('flag OFF (default): never asks native to keep; the retry takes '
        'the unchanged RECONNECT stop road', () async {
      final r = await upOnAhre(['ok', 'ok']);
      AhreFlags.supervisor = true;
      expect(AhreFlags.tunReuse, isFalse);
      try {
        r.core.kill();
        r.adapter.debugHealthFailed();
        await r.until(() => r.core.starts == 2, maxMs: 60000);
        await r.until(() => r.last == VpnState.connected, maxMs: 60000);
        expect(r.vpn.calls, isNot(contains('keepTunnelForRecovery')));
        expect(r.vpn.stopReasons, contains('reconnect'));
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('flag ON, native keeps: no stop at all during the retry, the TUN '
        'stays the route, Connected only after the new data path', () async {
      final r = await upOnAhre(['ok', 'ok']);
      AhreFlags.supervisor = true;
      AhreFlags.tunReuse = true;
      final stopsBefore = r.vpn.stopReasons.length;
      final startsBefore = r.vpn.startRequests;
      var tunDownDuringGap = false;
      r.vpn.onStop = (_) => tunDownDuringGap = true;
      try {
        r.core.kill();
        r.adapter.debugHealthFailed();
        await r.until(() => r.core.starts == 2, maxMs: 60000);
        await r.until(() => r.last == VpnState.connected, maxMs: 60000);
        expect(r.vpn.keepOutcomes, contains('kept'));
        expect(r.vpn.stopReasons.length, stopsBefore,
            reason: 'no stop: the session TUN was never released');
        expect(tunDownDuringGap, isFalse);
        expect(r.vpn.sessionUp, isTrue);
        expect(r.vpn.startRequests, startsBefore + 1,
            reason: 'same-target start re-enters "already serving"');
        // Connected came after the retry's own start, never from the keep
        final lastConnecting = r.states
            .lastIndexWhere((s) => s.state == VpnState.connecting);
        final lastConnected = r.states
            .lastIndexWhere((s) => s.state == VpnState.connected);
        expect(lastConnected, greaterThan(lastConnecting));
      } finally {
        await r.dispose();
      }
      expect(r.vpn.stopReasons.last, 'user',
          reason: 'user disconnect is still the full teardown');
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('flag ON: a FAILED same-route retry keeps the TUN too (its own '
        'cleanup asks for a keep), no reconnect stop during the recovery',
        () async {
      final r = await upOnAhre(['ok', 'dead', 'ok']);
      AhreFlags.supervisor = true;
      AhreFlags.tunReuse = true;
      final stopsBefore = r.vpn.stopReasons.length;
      try {
        r.core.kill();
        r.adapter.debugHealthFailed();
        await r.until(() => r.core.starts == 3, maxMs: 90000);
        await r.until(() => r.last == VpnState.connected, maxMs: 60000);
        expect(r.vpn.keepOutcomes.where((o) => o == 'kept').length,
            greaterThanOrEqualTo(2));
        expect(r.vpn.stopReasons.length, stopsBefore,
            reason: 'the failed retry did not drop the TUN into a hold');
        expect(r.vpn.sessionUp, isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('nativeRetarget ON (tunReuse OFF): retries AND the failover keep '
        'the TUN; the failover start asks native to retarget', () async {
      final r = await upOnAhre(['ok', 'dead', 'dead', 'ok']);
      final first = r.adapter.debugAhreRoute!;
      AhreFlags.supervisor = true;
      AhreFlags.nativeRetarget = true;
      final stopsBefore = r.vpn.stopReasons.length;
      final startsBefore = r.vpn.startArgs.length;
      try {
        r.core.kill();
        r.adapter.debugHealthFailed();
        await r.until(() => r.core.starts == 4, maxMs: 90000);
        await r.until(() => r.last == VpnState.connected, maxMs: 60000);
        expect(r.adapter.debugAhreRoute!.key, isNot(first.key));
        expect(r.vpn.stopReasons.length, stopsBefore,
            reason: 'engine never stopped: a retarget stays possible');
        final starts = r.vpn.startArgs.sublist(startsBefore);
        expect(starts, isNotEmpty);
        expect(starts.last['nativeRetarget'], isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('flag ON, native refuses: falls back to the RECONNECT stop '
        '(Protection Hold road unchanged)', () async {
      final r = await upOnAhre(['ok', 'ok']);
      AhreFlags.supervisor = true;
      AhreFlags.tunReuse = true;
      r.vpn.keepAllowed = false;
      try {
        r.core.kill();
        r.adapter.debugHealthFailed();
        await r.until(() => r.core.starts == 2, maxMs: 60000);
        await r.until(() => r.last == VpnState.connected, maxMs: 60000);
        expect(r.vpn.keepOutcomes, contains('refused'));
        expect(r.vpn.stopReasons, contains('reconnect'));
        expect(r.vpn.stopReasons, isNot(contains('user')));
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('flag ON: a failover to ANOTHER route never keeps (different '
        'target), and exhaustion ends a keep through the failure seam',
        () async {
      final r = await upOnAhre(['ok', 'dead', 'dead', 'ok']);
      final first = r.adapter.debugAhreRoute!;
      AhreFlags.supervisor = true;
      AhreFlags.tunReuse = true;
      try {
        r.core.kill();
        r.adapter.debugHealthFailed();
        await r.until(() => r.core.starts == 4, maxMs: 90000);
        await r.until(() => r.last == VpnState.connected, maxMs: 60000);
        expect(r.adapter.debugAhreRoute!.key, isNot(first.key));
        // tunReuse alone is level 1: the same-route retries (and their own
        // failure cleanups) keep; the failover to another route does not.
        expect(r.vpn.keepOutcomes, contains('kept'));
        expect(r.vpn.stopReasons, contains('reconnect'),
            reason: 'the failover dial takes the reconnect road');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('flag ON: user disconnect while the TUN is kept is the full USER '
        'teardown, no reconnect afterwards', () async {
      final r = await upOnAhre(['ok', 'dead', 'dead', 'dead', 'dead']);
      AhreFlags.supervisor = true;
      AhreFlags.tunReuse = true;
      try {
        r.core.kill();
        r.adapter.debugHealthFailed();
        await r.until(() => r.vpn.keepOutcomes.contains('kept'), maxMs: 60000);
        final startsAtCancel = r.core.starts;
        await r.adapter.disconnect();
        expect(r.vpn.stopReasons.last, 'user');
        expect(r.vpn.keptSession, isNull);
        expect(r.vpn.sessionUp, isFalse);
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(r.core.starts, lessThanOrEqualTo(startsAtCancel + 1),
            reason: 'no new dial after the user stop');
        expect(r.last, isNot(VpnState.connected));
      } finally {
        await r.core.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('M7 TUN level 2 — native retarget request (flag, Tor excluded)', () {
    test('rule: only flag ON and no Tor (mode or overlay) asks', () {
      expect(
        PlatformEngineAdapter.ahreNativeRetargetFor(
            nativeRetarget: true, mode: ProtocolId.masque),
        isTrue,
      );
      expect(
        PlatformEngineAdapter.ahreNativeRetargetFor(
            nativeRetarget: false, mode: ProtocolId.masque),
        isFalse,
      );
      for (final tor in [
        ProtocolId.torChain,
        ProtocolId.torReverse,
        ProtocolId.torOnly,
      ]) {
        expect(
          PlatformEngineAdapter.ahreNativeRetargetFor(
              nativeRetarget: true, mode: tor),
          isFalse,
          reason: '$tor as the mode',
        );
        expect(
          PlatformEngineAdapter.ahreNativeRetargetFor(
              nativeRetarget: true, mode: ProtocolId.masque, overlay: tor),
          isFalse,
          reason: '$tor as the overlay',
        );
      }
      expect(
        PlatformEngineAdapter.ahreNativeRetargetFor(
            nativeRetarget: true,
            mode: ProtocolId.masque,
            overlay: ProtocolId.psiphonChain),
        isTrue,
      );
    });

    Future<_Rig> up() async {
      AhreFlags.orchestrator = true;
      final r = _Rig(['ok'], _Config(ProtocolId.masque, AutoScope.shape, true));
      await r.adapter.connect();
      await r.until(() => r.last == VpnState.connected);
      return r;
    }

    test('flag OFF (default): startVpn carries no nativeRetarget key '
        '(arguments unchanged)', () async {
      expect(AhreFlags.nativeRetarget, isFalse);
      final r = await up();
      try {
        expect(r.vpn.startArgs, isNotEmpty);
        for (final a in r.vpn.startArgs) {
          expect(a.containsKey('nativeRetarget'), isFalse);
        }
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('flag ON, non-Tor route: startVpn asks for the native retarget',
        () async {
      AhreFlags.nativeRetarget = true;
      final r = await up();
      try {
        expect(r.vpn.startArgs, isNotEmpty);
        expect(r.vpn.startArgs.last['nativeRetarget'], isTrue);
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  test('AHRE walk waits for a usable network before dialling: no attempt '
      'burns on a dead network, connects once it returns', () async {
    AhreFlags.orchestrator = true;
    final r = _Rig(['ok'], _Config(ProtocolId.masque, AutoScope.shape, true));
    try {
      r.adapter.networkPolicy.onEvent(
        NetChange.lost,
        present: false,
        captive: false,
      );
      final connecting = r.adapter.connect();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(r.core.starts, 0, reason: 'parked in the network wait');
      r.adapter.networkPolicy.onEvent(
        NetChange.available,
        present: true,
        captive: false,
        validated: true,
      );
      await connecting;
      await r.until(() => r.last == VpnState.connected);
      expect(r.core.starts, 1);
      expect(r.tried, [ProtocolId.masque], reason: 'the anchor, once');
    } finally {
      await r.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
