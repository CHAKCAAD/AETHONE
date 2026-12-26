// Connection-logic finalization (audit D4–D9): the session spec, the
// active-session descriptor, learning keys with the base/transport, the
// upstream / handshake-via applicability, and the Lantern capability gate.
import 'dart:async';
import 'dart:convert';

import 'package:aethone/connection/ahre/ahre_coordinator.dart';
import 'package:aethone/connection/ahre/route_policy.dart';
import 'package:aethone/connection/ahre/route_store.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/lantern_platform.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/session_descriptor.dart';
import 'package:aethone/connection/smart_scorecard.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/android_vpn_model.dart';
import 'support/test_ports.dart';

void main() {
  setUpAll(() async {
    _offset = await reservePortOffset();
  });
  TestWidgetsFlutterBinding.ensureInitialized();

  group(
    'D9: upstream and handshake-via reach the core only where they run',
    () {
      List<String> argsFor(
        ProtocolId? chain, {
        String up = 'socks5://10.0.0.9:1080',
      }) => AetherArguments.build(
        protocol: ProtocolId.masque,
        chain: chain,
        core: CoreSettings(upstreamProxy: up),
        filesDir: '/data/f',
        nativeLibraryDir: '/data/lib',
      );

      test(
        'every Aether mode (plain, chain, only, reverse) passes --upstream',
        () {
          for (final chain in <ProtocolId?>[
            null,
            ProtocolId.torChain,
            ProtocolId.torOnly,
            ProtocolId.torReverse,
            ProtocolId.psiphonChain,
            ProtocolId.psiphonOnly,
            ProtocolId.psiphonReverse,
          ]) {
            final a = argsFor(chain);
            final i = a.indexOf('--upstream');
            expect(i, greaterThanOrEqualTo(0), reason: '$chain');
            expect(a[i + 1], 'socks5://10.0.0.9:1080', reason: '$chain');
          }
        },
      );

      test('the Lantern hybrids never carry the user upstream; the Windows '
          'relay replaces it (exactly one --upstream)', () {
        for (final h in [ProtocolId.lanternChain, ProtocolId.lanternReverse]) {
          final c = AetherArguments.lanternHybridCore(
            CoreSettings(upstreamProxy: 'socks5://10.0.0.9:1080'),
            h,
          );
          expect(c.upstreamProxy, isEmpty);
        }
        final a = AetherArguments.withoutUpstream(
          argsFor(ProtocolId.torReverse),
        )..addAll(AetherArguments.bypassRelayArgs(4000));
        expect(a.where((x) => x == '--upstream').length, 1);
        expect(a[a.indexOf('--upstream') + 1], 'socks5://127.0.0.1:4000');
      });

      test('reverse modes say --h2 (what the core runs), never --h3', () {
        for (final chain in [
          ProtocolId.torReverse,
          ProtocolId.psiphonReverse,
        ]) {
          final a = AetherArguments.build(
            protocol: ProtocolId.masque,
            chain: chain,
            core: CoreSettings()..h2Transport = false,
            filesDir: '/f',
            nativeLibraryDir: '/l',
          );
          expect(a, contains('--h2'), reason: '$chain');
          expect(a, isNot(contains('--h3')), reason: '$chain');
        }
        final chainArgs = AetherArguments.build(
          protocol: ProtocolId.masque,
          chain: ProtocolId.torChain,
          core: CoreSettings()..h2Transport = false,
          filesDir: '/f',
          nativeLibraryDir: '/l',
        );
        expect(chainArgs, contains('--h3'), reason: 'chains keep the user H3');
      });

      test('upstreamNotAppliedReason names every gap; none where it runs', () {
        final c = CoreSettings(upstreamProxy: 'http://10.0.0.9:8080');
        UpstreamGap? r(ProtocolId t, {bool w = false, bool tun = true}) =>
            AetherArguments.upstreamNotAppliedReason(
              c,
              t,
              windows: w,
              tunnel: tun,
            );
        expect(r(ProtocolId.masque), isNull);
        expect(r(ProtocolId.torChain), isNull, reason: 'WARP leg dials it');
        expect(r(ProtocolId.psiphonReverse), isNull);
        expect(r(ProtocolId.lantern), UpstreamGap.lantern);
        expect(r(ProtocolId.lanternChain), UpstreamGap.lantern);
        expect(r(ProtocolId.torOnly), UpstreamGap.torNeedsSocks5);
        expect(r(ProtocolId.torReverse), UpstreamGap.torNeedsSocks5);
        expect(r(ProtocolId.torReverse, w: true), UpstreamGap.windowsRelay);
        expect(
          AetherArguments.upstreamNotAppliedReason(
            CoreSettings(upstreamProxy: 'socks5://1.2.3.4:1080'),
            ProtocolId.torOnly,
            windows: false,
            tunnel: true,
          ),
          isNull,
        );
        expect(
          AetherArguments.upstreamNotAppliedReason(
            CoreSettings(),
            ProtocolId.lantern,
            windows: false,
            tunnel: true,
          ),
          isNull,
          reason: 'no upstream set: nothing to explain',
        );
      });

      test('handshake-via applies to the MASQUE-carried plain tiles only', () {
        final yes = {
          ProtocolId.auto,
          ProtocolId.masque,
          ProtocolId.gool,
          ProtocolId.mim,
        };
        for (final t in ProtocolId.values) {
          expect(
            AetherArguments.handshakeViaApplies(t),
            yes.contains(t),
            reason: '$t',
          );
        }
      });
    },
  );

  group('D7: learning keys carry the transport/base; old priors kept', () {
    test('IAPE gool/mim keys are per transport', () {
      expect(IapeCandidates.goolOn(false).key, 'gool-h3');
      expect(IapeCandidates.goolOn(true).key, 'gool-h2');
      expect(IapeCandidates.mimOn(false).key, 'mim-h3');
      expect(IapeCandidates.mimOn(true).key, 'mim-h2');
      expect(IapeCandidates.tileOf(IapeCandidates.goolOn(true)), (
        tile: ProtocolId.gool,
        h2: true,
      ));
      final keys = IapeCandidates.ladder(
        h2First: false,
        lanternOk: false,
      ).map((c) => c.key).toList();
      expect(keys, containsAll(['gool-h3', 'mim-h3']));
      expect(keys.toSet().length, keys.length);
    });

    test('a legacy IAPE gool record seeds both transports at half weight, '
        'once, without its breaker', () async {
      final kv = MemoryIapeKv()
        ..value = jsonEncode({
          'v': 1,
          'c': {
            '*': {
              'p': {
                'gool': {
                  's': 8.0,
                  'f': 2.0,
                  'n': 10,
                  'u': 1000,
                  'bl': 2,
                  'bo': 99999999,
                },
              },
            },
          },
        });
      final store = IapeStore(kv);
      await store.load();
      final p = store.contexts['*']!.protocols;
      expect(p.containsKey('gool'), isFalse);
      for (final k in ['gool-h3', 'gool-h2']) {
        expect(p[k], isNotNull, reason: k);
        expect(p[k]!.successes, closeTo(4, 1e-9));
        expect(p[k]!.failures, closeTo(1, 1e-9));
        expect(p[k]!.breakerLevel, 0);
        expect(p[k]!.breakerOpenUntil, isNull);
      }
      expect(store.dirty, isTrue);
      expect(store.splitLegacyTransportKeys(), isFalse, reason: 'once');
    });

    test('AHRE v2 concrete routes fold into their family/shape prior; v3 '
        'is written; nothing concrete survives', () async {
      final kv = MemoryIapeKv()
        ..value = jsonEncode({
          'v': 2,
          'c': {
            'n:x': {
              'r1:tor:chain:h3': {
                's': {
                  'dataPath': {'r': 4.0, 'p': 2.0},
                },
                'u': 10,
                'n': 4,
                'b': {'dataPath': 999999},
              },
              'r1:warp:alone:h3': {
                's': {
                  'dataPath': {'r': 2.0, 'p': 2.0},
                },
                'u': 10,
                'n': 2,
              },
            },
          },
        });
      final store = RouteStore(kv);
      await store.load();
      expect(store.loadState, 'migrated');
      final ctx = store.contexts['n:x']!;
      expect(ctx.keys.where((k) => k.startsWith('r1:')), isEmpty);
      final prior = ctx['p1:tor:chain']!;
      expect(prior.migrated, isTrue);
      expect(prior.breakerUntil, isEmpty);
      final s = prior.stages.values.single;
      expect(s.reached, closeTo(2, 1e-9));
      expect(s.passed, closeTo(1, 1e-9));
      expect(ctx['p1:warp:alone'], isNotNull);
      await store.flush();
      expect(jsonDecode(kv.value!)['v'], RouteStore.schemaVersion);
      expect(RouteStore.schemaVersion, 3);
    });
  });

  group('D8: one capability check for the tiles', () {
    tearDown(() {
      LanternPlatform.debugSupported = null;
      LanternPlatform.debugHybridSupported = null;
    });

    test('Android-like: every tile runs and the cycle is unchanged', () {
      LanternPlatform.debugSupported = true;
      LanternPlatform.debugHybridSupported = true;
      for (final t in ProtocolId.values) {
        expect(LanternPlatform.runs(t), isTrue, reason: '$t');
      }
      expect(
        nextProtocolInCycle(ProtocolId.psiphonReverse),
        ProtocolId.lantern,
      );
    });

    test('Windows-like: Lantern runs, its hybrids do not and are skipped', () {
      LanternPlatform.debugSupported = true;
      LanternPlatform.debugHybridSupported = false;
      expect(LanternPlatform.runs(ProtocolId.lantern), isTrue);
      expect(LanternPlatform.runs(ProtocolId.lanternChain), isFalse);
      expect(LanternPlatform.runs(ProtocolId.lanternReverse), isFalse);
      expect(nextProtocolInCycle(ProtocolId.lantern), ProtocolId.auto);
    });

    test('Linux-like: no Lantern tile runs; a stored pick is kept as-is', () {
      LanternPlatform.debugSupported = false;
      LanternPlatform.debugHybridSupported = false;
      expect(nextProtocolInCycle(ProtocolId.psiphonReverse), ProtocolId.auto);
      // A stored Lantern pick restarts the cycle at the first runnable tile
      // only when the user cycles; the stored value is never rewritten.
      expect(nextProtocolInCycle(ProtocolId.lanternChain), ProtocolId.auto);
      final s = ConnectionStore(engine: _QuietEngine())
        ..selectedProtocol = ProtocolId.lanternChain;
      expect(s.selectedProtocol, ProtocolId.lanternChain);
    });
  });

  group('D5: the active-session descriptor', () {
    test('round-trip, strict decode, and the match rule', () {
      const d = SessionDescriptor(
        tile: ProtocolId.torChain,
        resolved: ProtocolId.torChain,
        leg: ProtocolId.gool,
        owner: 'ahre',
        port: 1820,
        mode: ConnectionMode.tunnel,
        session: 7,
      );
      final back = SessionDescriptor.decode(d.encode())!;
      expect(back.tile, ProtocolId.torChain);
      expect(back.leg, ProtocolId.gool);
      expect(back.owner, 'ahre');
      expect(
        back.matches(port: 1820, mode: ConnectionMode.tunnel, session: 7),
        isTrue,
      );
      expect(
        back.matches(port: 1820, mode: ConnectionMode.tunnel, session: 8),
        isFalse,
        reason: 'another native session',
      );
      expect(
        back.matches(port: 1819, mode: ConnectionMode.tunnel, session: 7),
        isFalse,
      );
      expect(back.matches(port: 1820, mode: ConnectionMode.proxy), isFalse);
      expect(SessionDescriptor.decode('{"v":2}'), isNull);
      expect(SessionDescriptor.decode('garbage'), isNull);
      expect(SessionDescriptor.decode(null), isNull);
    });
  });

  group('D4: the session spec is frozen at Connect', () {
    test('store: the label keeps the running tile; a change while connected '
        'is pending until the next connection', () async {
      final e = _QuietEngine();
      final s = ConnectionStore(engine: e)
        ..selectedProtocol = ProtocolId.masque;
      await s.connect();
      e.emit(const EngineStateChanged(VpnState.connecting));
      e.emit(const EngineStateChanged(VpnState.connected));
      await pumpEventQueue();
      expect(s.state, VpnState.connected);
      expect(s.hasPendingSessionChange, isFalse);
      s.selectProtocol(ProtocolId.torChain);
      expect(s.hasPendingSessionChange, isTrue);
      expect(
        s.smartDisplayProtocol,
        ProtocolId.masque,
        reason: 'the label names what really runs',
      );
      s.selectProtocol(ProtocolId.masque);
      expect(s.hasPendingSessionChange, isFalse, reason: 'changed back');
      s.updateCore((c) => c.setLegMode('tor', LegMode.manual));
      expect(s.hasPendingSessionChange, isTrue, reason: 'base mode counts');
      await s.disconnect();
      e.emit(const EngineStateChanged(VpnState.disconnected));
      await pumpEventQueue();
      expect(s.hasPendingSessionChange, isFalse);
      expect(s.sessionProtocol, isNull);
    });

    group('adapter', () {
      setUp(() => SharedPreferences.setMockInitialValues({}));
      tearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel(engineChannelName),
              null,
            );
      });

      test(
        'an AUTO session whose tile changed while connected fails over '
        'with AUTO (never the new tile), and the descriptor says AUTO',
        () async {
          final cfg = _MutableCfg(ProtocolId.auto);
          final r = _Rig(['ok', 'ok', 'ok', 'ok'], cfg);
          try {
            await r.adapter.connect();
            await r.until(() => r.last == VpnState.connected);
            await pumpEventQueue();
            final desc = SessionDescriptor.decode(r.kv.value);
            expect(desc, isNotNull);
            expect(desc!.tile, ProtocolId.auto);
            expect(desc.owner, 'iape');
            // The user taps Tor over WARP while connected.
            cfg.selectedProtocol = ProtocolId.torChain;
            final before = r.core.startArgs.length;
            r.core.kill();
            r.adapter.debugHealthFailed();
            await r.until(() => r.core.startArgs.length > before, maxMs: 60000);
            for (final a in r.core.startArgs.skip(before)) {
              expect(a, isNot(contains('--tor')), reason: '$a');
              expect(a, isNot(contains('--tor-reverse')));
              expect(a, isNot(contains('--tor-only')));
            }
          } finally {
            await r.dispose();
          }
          expect(r.kv.value, isNull, reason: 'cleared by the user disconnect');
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    });
  });
}

class _QuietEngine implements EngineAdapter {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast();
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

/// Drawn per test process (test/support/test_ports.dart): fixed offsets
/// collided across files running in parallel.
late final int _offset;
int get _port => 1819 + _offset;

class _MutableCfg implements EngineConfigSource, AhreSettingsSource {
  _MutableCfg(this.selectedProtocol);
  @override
  ProtocolId selectedProtocol;
  @override
  AutoScope get ahreAutoScope => AutoScope.fixed;
  @override
  bool get ahreAllowTransportSwitch => false;
  @override
  final CoreSettings coreSettings = CoreSettings();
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
  _Rig(List<String> outcomes, _MutableCfg cfg)
    : core = ScriptedCore(_port, outcomes) {
    vpn.install();
    adapter = PlatformEngineAdapter(
      coreFactory: () => core,
      iape: IapeHub.memory(),
      scorecard: SmartScorecard(),
      portOffset: _offset,
      statsInterval: const Duration(hours: 1),
    )..sessionKv = kv;
    adapter.events.listen(events.add);
    adapter.bind(cfg);
  }
  final AndroidVpnModel vpn = AndroidVpnModel();
  final ScriptedCore core;
  final MemoryIapeKv kv = MemoryIapeKv();
  late final PlatformEngineAdapter adapter;
  final List<EngineEvent> events = [];
  List<EngineStateChanged> get states =>
      events.whereType<EngineStateChanged>().toList();
  VpnState? get last => states.isEmpty ? null : states.last.state;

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
    await pumpEventQueue();
    await core.dispose();
  }
}
