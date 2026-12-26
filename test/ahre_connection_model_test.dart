// Connection-model redesign (2026-12-18): the user's choice reaches the
// engine unchanged, AUTO frees only what the user handed over, and a
// combined mode's structure (family + direction) never changes.
//
//  * model/catalog matrix: every combined tile × every base leg maps to a
//    well-formed catalog route that names what REALLY runs;
//  * Policy Gate: base Auto (Fixed scope) admits only the same family and
//    direction on other legs; a manual base locks the leg; property test
//    over random intents;
//  * adapter: every AHRE attempt runs AS ITSELF (overlay flag + leg in the
//    core argv) — the audit's D1/D2 root cause — and base Auto walks legs
//    of the user's own combined mode only.
import 'dart:math';

import 'package:aethone/connection/ahre/ahre_coordinator.dart';
import 'package:aethone/connection/ahre/route_catalog.dart';
import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/route_policy.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/smart_scorecard.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/android_vpn_model.dart';
import 'support/test_ports.dart';

const _hybrids = [
  ProtocolId.torChain,
  ProtocolId.torReverse,
  ProtocolId.psiphonChain,
  ProtocolId.psiphonReverse,
  ProtocolId.lanternChain,
  ProtocolId.lanternReverse,
];

bool _reverse(ProtocolId t) =>
    t == ProtocolId.torReverse ||
    t == ProtocolId.psiphonReverse ||
    t == ProtocolId.lanternReverse;

final _android = RouteCatalog.forPlatform(PlatformCaps.android);

void main() {
  setUpAll(() async {
    _offset = await reservePortOffset();
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  group('model × catalog matrix', () {
    test('every combined tile × every base leg is a catalog route that '
        'names what runs (reverse: TCP carrier → H2, UDP legs → MASQUE)', () {
      for (final t in _hybrids) {
        for (final leg in WarpLeg.values) {
          for (final h2 in [false, true]) {
            final r = RouteTiles.routeOf(t, h2: h2, leg: leg)!;
            expect(r.isWellFormed, isTrue, reason: '$t $leg');
            expect(_android.contains(r), isTrue, reason: r.key);
            expect(r.protocol, t);
            expect(r.isHybrid, isTrue);
            if (_reverse(t)) {
              expect(r.transport, WarpTransport.h2, reason: r.key);
              expect(r.leg, leg.isUdp ? WarpLeg.masque : leg);
            } else {
              expect(r.leg, leg);
              expect(
                r.transport,
                leg.isUdp
                    ? WarpTransport.wireguard
                    : (h2 ? WarpTransport.h2 : WarpTransport.h3),
              );
            }
          }
        }
      }
    });

    test('keys round-trip; the five-part keys only for gool/gc/mim; no H3 '
        'or UDP reverse route exists', () {
      for (final r in _android.routes) {
        final back = RouteCandidate.fromKey(r.key, null)!;
        expect(back.key, r.key);
        expect(back.protocol, r.protocol);
        expect(back.leg, r.leg);
        final parts = r.key.split(':').length;
        expect(
          parts == 5,
          r.leg == WarpLeg.gool ||
              r.leg == WarpLeg.goolClassic ||
              r.leg == WarpLeg.mim,
          reason: r.key,
        );
        if (r.shape == RouteShape.reverse) {
          expect(r.transport, WarpTransport.h2, reason: r.key);
          expect(r.leg!.isUdp, isFalse, reason: r.key);
        }
      }
      for (final k in [
        'r1:tor:reverse:h3', // the core forces H2 (lib.rs L216)
        'r1:tor:reverse:wireguard', // refused by the core
        'r1:tor:chain:h3:masque', // default leg is never spelled
        'r1:tor:chain:h3:wireguard', // leg/transport mismatch
        'r1:tor:chain:wireguard:gool',
        'r1:tor:alone:none:gool',
      ]) {
        expect(RouteCandidate.fromKey(k, null), isNull, reason: k);
      }
    });

    test('legFamilyOf names the family of every combined tile only', () {
      for (final t in ProtocolId.values) {
        final f = RouteTiles.legFamilyOf(t);
        expect(f != null, _hybrids.contains(t), reason: '$t');
      }
    });
  });

  group('Policy Gate: base Auto keeps the structure', () {
    RouteIntent intentFor(
      ProtocolId tile, {
      AutoScope scope = AutoScope.fixed,
      Set<RouteFamily> auto = const {},
      Map<RouteFamily, WarpLeg> legs = const {},
      bool h2 = false,
      bool sw = false,
    }) {
      final f = RouteTiles.legFamilyOf(tile);
      return RouteIntent(
        anchor: RouteTiles.routeOf(
          tile,
          h2: h2,
          leg: f == null ? null : legs[f],
        )!,
        scope: scope,
        baseAuto: auto,
        legs: legs,
        masqueTransport: h2 ? WarpTransport.h2 : WarpTransport.h3,
        allowTransportSwitch: sw,
        preferAnchor: f == null || !auto.contains(f),
      );
    }

    test(
      'Tor over WARP + base Auto: only Tor-over-WARP routes on other '
      'legs, the user\'s H3 held; never WARP alone, Tor alone or reverse',
      () {
        final d = RoutePolicy.evaluate(
          _android,
          intentFor(ProtocolId.torChain, auto: {RouteFamily.tor}),
        );
        expect(d.allowed.map((r) => r.key).toSet(), {
          'r1:tor:chain:h3',
          'r1:tor:chain:wireguard',
          'r1:tor:chain:h3:gool',
          'r1:tor:chain:h3:mim',
          'r1:tor:chain:wireguard:goolClassic',
        });
        for (final r in d.allowed) {
          expect(r.protocol, ProtocolId.torChain);
        }
      },
    );

    test('WARP over Tor + base Auto: masque/gool/mim over H2 only', () {
      final d = RoutePolicy.evaluate(
        _android,
        intentFor(ProtocolId.torReverse, auto: {RouteFamily.tor}),
      );
      expect(d.allowed.map((r) => r.key).toSet(), {
        'r1:tor:reverse:h2',
        'r1:tor:reverse:h2:gool',
        'r1:tor:reverse:h2:mim',
      });
    });

    test('manual base + Fixed: the anchor only (the manual walk)', () {
      for (final t in _hybrids) {
        final d = RoutePolicy.evaluate(
          _android,
          intentFor(t, legs: {RouteTiles.legFamilyOf(t)!: WarpLeg.gool}),
        );
        expect(d.allowed.length, 1, reason: '$t');
        expect(d.allowed.single.leg, WarpLeg.gool);
      }
    });

    test('base Auto of ANOTHER family frees nothing here', () {
      final d = RoutePolicy.evaluate(
        _android,
        intentFor(ProtocolId.torChain, auto: {RouteFamily.psiphon}),
      );
      expect(d.allowed.length, 1);
    });

    test('a manual base locks the leg of every combined route under a wide '
        'scope', () {
      final d = RoutePolicy.evaluate(
        _android,
        intentFor(
          ProtocolId.psiphonChain,
          scope: AutoScope.compatible,
          legs: {
            RouteFamily.psiphon: WarpLeg.mim,
            RouteFamily.lantern: WarpLeg.gool,
          },
          sw: true,
        ),
      );
      for (final r in d.allowed.where((r) => r.isHybrid)) {
        final want = r.family == RouteFamily.psiphon
            ? WarpLeg.mim
            : WarpLeg.gool;
        expect(r.leg, want, reason: r.key);
      }
      expect(d.excluded['r1:psiphon:chain:h3'], ExclusionReason.legLocked);
    });

    test('property: base Auto never changes family or direction; manual '
        'never changes the leg; privacy never drops', () {
      final rng = Random(20261218);
      for (var i = 0; i < 4000; i++) {
        final tile = _hybrids[rng.nextInt(_hybrids.length)];
        final auto = {
          for (final f in [
            RouteFamily.tor,
            RouteFamily.psiphon,
            RouteFamily.lantern,
          ])
            if (rng.nextBool()) f,
        };
        final legs = {
          for (final f in [
            RouteFamily.tor,
            RouteFamily.psiphon,
            RouteFamily.lantern,
          ])
            f: WarpLeg.values[rng.nextInt(WarpLeg.values.length)],
        };
        final scope = rng.nextInt(3) == 0
            ? AutoScope.values[rng.nextInt(AutoScope.values.length)]
            : AutoScope.fixed;
        final intent = intentFor(
          tile,
          scope: scope,
          auto: auto,
          legs: legs,
          h2: rng.nextBool(),
          sw: rng.nextBool(),
        );
        final a = intent.anchor;
        final d = RoutePolicy.evaluate(_android, intent);
        expect(d.allowed.first.key, a.key);
        for (final r in d.allowed.skip(1)) {
          expect(
            RoutePolicy.rank(r.privacy) >= RoutePolicy.rank(a.privacy),
            isTrue,
          );
          if (scope == AutoScope.fixed) {
            expect(r.family, a.family, reason: '${a.key} → ${r.key}');
            expect(r.shape, a.shape, reason: '${a.key} → ${r.key}');
            expect(auto.contains(a.family), isTrue);
          }
          if (r.isHybrid && !auto.contains(r.family)) {
            expect(
              r.leg,
              RouteTiles.effectiveLeg(r.protocol, legs[r.family]!),
              reason: '${a.key} → ${r.key}',
            );
          }
          if (!intent.allowTransportSwitch &&
              r.isHybrid &&
              r.shape != RouteShape.reverse &&
              r.transport != WarpTransport.wireguard) {
            expect(r.transport, intent.masqueTransport);
          }
        }
      }
    });
  });

  group('coordinator gating', () {
    tearDown(() => AhreFlags.orchestrator = false);

    test(
      'base Auto routes a combined tile through AHRE only with the '
      'orchestrator compiled in; plain tiles and AUTO never by base Auto',
      () {
        for (final on in [false, true]) {
          AhreFlags.orchestrator = on;
          for (final t in ProtocolId.values) {
            expect(
              AhreCoordinator.handles(t, AutoScope.fixed, baseAuto: true),
              on && _hybrids.contains(t),
              reason: '$t on=$on',
            );
            expect(AhreCoordinator.handles(t, AutoScope.fixed), isFalse);
          }
        }
      },
    );

    test('settings → BaseChoice: Auto only with the flag; the manual leg is '
        'carried either way', () {
      final c = CoreSettings()
        ..torLegMode = LegMode.auto
        ..psiphonLegMode = LegMode.manual
        ..torLegProtocol = AetherLegProtocol.gool
        ..psiphonLegProtocol = AetherLegProtocol.mim;
      AhreFlags.orchestrator = false;
      var b = PlatformEngineAdapter.baseChoicesOf(c);
      expect(b[RouteFamily.tor]!.auto, isFalse, reason: 'no backend → manual');
      expect(b[RouteFamily.tor]!.leg, WarpLeg.gool);
      AhreFlags.orchestrator = true;
      b = PlatformEngineAdapter.baseChoicesOf(c);
      expect(b[RouteFamily.tor]!.auto, isTrue);
      expect(b[RouteFamily.tor]!.leg, WarpLeg.gool);
      expect(b[RouteFamily.psiphon]!.auto, isFalse);
      expect(b[RouteFamily.psiphon]!.leg, WarpLeg.mim);
    });

    test('LegMode: default Auto; an explicit choice persists; an absent or '
        'merely implicit (old default) value reads as Auto', () {
      final fresh = CoreSettings();
      expect(fresh.torLegMode, LegMode.auto);
      expect(fresh.psiphonLegMode, LegMode.auto);
      expect(fresh.lanternLegMode, LegMode.auto);
      final c = CoreSettings()
        ..setLegMode('tor', LegMode.manual)
        ..setLegMode('lantern', LegMode.auto);
      final back = CoreSettings.fromJson(c.toJson());
      expect(back.torLegMode, LegMode.manual, reason: 'explicit, kept');
      expect(back.psiphonLegMode, LegMode.auto);
      expect(back.lanternLegMode, LegMode.auto);
      expect(back.legModeExplicit, {'tor', 'lantern'});
      // A blob written before the default changed: 'manual' for every
      // family, never chosen by the user (no explicit marker).
      final implicit = CoreSettings().toJson()
        ..['torLegMode'] = 'manual'
        ..['psiphonLegMode'] = 'manual'
        ..['lanternLegMode'] = 'manual'
        ..remove('legModeExplicit');
      final o = CoreSettings.fromJson(implicit);
      expect(o.torLegMode, LegMode.auto);
      expect(o.psiphonLegMode, LegMode.auto);
      expect(o.lanternLegMode, LegMode.auto);
      final noKeys = CoreSettings().toJson()
        ..remove('torLegMode')
        ..remove('legModeExplicit');
      expect(CoreSettings.fromJson(noKeys).torLegMode, LegMode.auto);
      final bad = CoreSettings().toJson()
        ..['torLegMode'] = 'sometimes'
        ..['legModeExplicit'] = ['tor'];
      expect(CoreSettings.fromJson(bad).torLegMode, LegMode.auto);
      // A second round-trip changes nothing (stable migration).
      expect(CoreSettings.fromJson(back.toJson()).torLegMode, LegMode.manual);
    });
  });

  group('adapter: every attempt runs as itself (audit D1/D2)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    tearDown(() {
      AhreFlags.orchestrator = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel(engineChannelName),
            null,
          );
    });

    String? overlayFlag(List<String> a) {
      for (final f in const [
        '--tor',
        '--tor-reverse',
        '--tor-only',
        '--psiphon',
        '--psiphon-reverse',
        '--psiphon-only',
      ]) {
        if (a.contains(f)) return f;
      }
      return null;
    }

    String? protocolOf(List<String> a) {
      final i = a.indexOf('--protocol');
      if (i < 0) return null;
      final p = a[i + 1];
      return a.contains('--gool-classic') ? '$p+classic' : p;
    }

    test('Tor only + Shape scope: the Tor chain / reverse routes run WITH '
        'their own overlay flag, never the anchor\'s', () async {
      AhreFlags.orchestrator = true;
      final r = _Rig([
        'dead',
        'dead',
        'dead',
      ], _Cfg(ProtocolId.torOnly, AutoScope.shape, true, CoreSettings()));
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.failed);
        final tried = r.tried;
        expect(tried.length, greaterThan(1));
        expect(r.core.startArgs.length, tried.length);
        for (var i = 0; i < tried.length; i++) {
          final want = switch (tried[i]) {
            ProtocolId.torOnly => '--tor-only',
            ProtocolId.torChain => '--tor',
            ProtocolId.torReverse => '--tor-reverse',
            _ => 'unexpected ${tried[i]}',
          };
          expect(
            overlayFlag(r.core.startArgs[i]),
            want,
            reason: 'attempt $i ran ${r.core.startArgs[i]}',
          );
        }
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('Tor over WARP + base Auto (Fixed scope): every attempt is Tor over '
        'WARP (--tor), legs differ, the structure never changes', () async {
      AhreFlags.orchestrator = true;
      final core = CoreSettings()
        ..torLegMode = LegMode.auto
        ..torLegProtocol = AetherLegProtocol.masque;
      final r = _Rig([
        'dead',
        'dead',
        'dead',
      ], _Cfg(ProtocolId.torChain, AutoScope.fixed, false, core));
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.failed);
        expect(r.tried, everyElement(ProtocolId.torChain));
        expect(
          r.core.startArgs.length,
          greaterThan(1),
          reason: 'base Auto walks more than one leg',
        );
        final legs = <String?>{};
        for (final a in r.core.startArgs) {
          expect(overlayFlag(a), '--tor', reason: '$a');
          legs.add(protocolOf(a));
        }
        expect(
          legs.length,
          r.core.startArgs.length,
          reason: 'each attempt a different leg: $legs',
        );
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('flag off: base Auto is the manual leg, one plain attempt', () async {
      final core = CoreSettings()
        ..torLegMode = LegMode.auto
        ..torLegProtocol = AetherLegProtocol.mim;
      final r = _Rig([
        'dead',
      ], _Cfg(ProtocolId.torChain, AutoScope.fixed, false, core));
      try {
        await r.adapter.connect();
        await r.until(() => r.last == VpnState.failed);
        expect(r.tried, isEmpty);
        expect(r.core.startArgs.length, 1);
        expect(overlayFlag(r.core.startArgs.single), '--tor');
        expect(protocolOf(r.core.startArgs.single), 'mim');
      } finally {
        await r.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}

/// Drawn per test process (test/support/test_ports.dart): fixed offsets
/// collided across files running in parallel.
late final int _offset;
int get _port => 1819 + _offset;

class _Cfg implements EngineConfigSource, AhreSettingsSource {
  _Cfg(
    this.selectedProtocol,
    this.ahreAutoScope,
    this.ahreAllowTransportSwitch,
    this.coreSettings,
  );
  @override
  final ProtocolId selectedProtocol;
  @override
  final AutoScope ahreAutoScope;
  @override
  final bool ahreAllowTransportSwitch;
  @override
  final CoreSettings coreSettings;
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
  String? get routingRegion => null;
  @override
  AppTunnelMode get appTunnelMode => AppTunnelMode.all;
  @override
  Set<String> get appTunnelApps => const <String>{};
  @override
  List<HybridRule> hybridRulesFor(ProtocolId profile) => const [];
}

class _Rig {
  _Rig(List<String> outcomes, _Cfg cfg) : core = ScriptedCore(_port, outcomes) {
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

  Future<void> until(bool Function() c, {int maxMs = 90000}) async {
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
