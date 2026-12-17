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

const int _offset = 48000;
const int _port = 1819 + _offset;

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
  final CoreSettings coreSettings = CoreSettings();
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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    AhreFlags.orchestrator = false;
    AhreFlags.supervisor = false;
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
      expect(r.tried, [ProtocolId.masque]);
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
