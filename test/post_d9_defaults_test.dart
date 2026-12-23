// Post D4–D9 corrections: Base Auto by default, H2/H3 switching on by
// default (and honored by IAPE + AHRE), the connected label without the
// base, standalone Psiphon as an IAPE candidate.
import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/ahre/ahre_coordinator.dart';
import 'package:aethone/connection/ahre/route_catalog.dart';
import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/route_policy.dart';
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
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/android_vpn_model.dart';
import 'support/test_ports.dart';

void main() {
  setUpAll(() async {
    _offset = await reservePortOffset();
  });
  group('1. hybrid Base defaults to Auto (where AHRE exists)', () {
    tearDown(() => AhreFlags.orchestrator = false);

    test('every hybrid family is Auto on a fresh install; the gate frees '
        'the legs only with the orchestrator compiled in', () {
      final c = CoreSettings();
      AhreFlags.orchestrator = true;
      final on = PlatformEngineAdapter.baseChoicesOf(c);
      for (final f in [RouteFamily.tor, RouteFamily.psiphon, RouteFamily.lantern]) {
        expect(on[f]!.auto, isTrue, reason: '$f');
      }
      AhreFlags.orchestrator = false;
      final off = PlatformEngineAdapter.baseChoicesOf(c);
      for (final f in [RouteFamily.tor, RouteFamily.psiphon, RouteFamily.lantern]) {
        expect(off[f]!.auto, isFalse, reason: 'release: the manual leg runs');
        expect(off[f]!.leg, WarpLeg.masque);
      }
    });

    test('all six hybrid tiles go to AHRE with base Auto (flag on), never '
        'in release', () {
      for (final tile in [
        ProtocolId.torChain,
        ProtocolId.psiphonChain,
        ProtocolId.torReverse,
        ProtocolId.psiphonReverse,
        ProtocolId.lanternChain,
        ProtocolId.lanternReverse,
      ]) {
        AhreFlags.orchestrator = true;
        expect(AhreCoordinator.handles(tile, AutoScope.fixed, baseAuto: true),
            isTrue, reason: '$tile');
        AhreFlags.orchestrator = false;
        expect(AhreCoordinator.handles(tile, AutoScope.fixed, baseAuto: true),
            isFalse, reason: '$tile');
      }
    });
  });

  group('2. Smart Auto H2/H3 switching: default on, really honored', () {
    test('store default on; reset keeps it on', () {
      final s = ConnectionStore(engine: _QuietEngine());
      expect(s.ahreAllowTransportSwitch, isTrue);
      expect(s.ahreTransportSwitchExplicit, isFalse);
      s
        ..setAhreAllowTransportSwitch(false)
        ..resetToDefaults();
      expect(s.ahreAllowTransportSwitch, isTrue);
    });

    test('IAPE ladder: on = both MASQUE transports; off = the user\'s only',
        () {
      List<String> keys(bool h2, bool allow) => IapeCandidates.ladder(
        h2First: h2,
        lanternOk: false,
        allowTransportSwitch: allow,
      ).map((c) => c.key).toList();
      expect(keys(false, true), containsAll(['masque-h3', 'masque-h2']));
      expect(keys(false, true).first, 'masque-h3');
      expect(keys(true, true).first, 'masque-h2');
      expect(keys(false, false), contains('masque-h3'));
      expect(keys(false, false), isNot(contains('masque-h2')));
      expect(keys(true, false), contains('masque-h2'));
      expect(keys(true, false), isNot(contains('masque-h3')));
      expect(keys(true, false), containsAll(['gool-h2', 'mim-h2']));
    });

    test('AHRE gate: on admits the other MASQUE transport for a plain '
        'MASQUE pick; off refuses it; the H2-only reverses never get H3', () {
      final catalog = RouteCatalog.forPlatform(PlatformCaps.android);
      final h3 = RouteTiles.routeOf(ProtocolId.masque, h2: false)!;
      final h2 = RouteTiles.routeOf(ProtocolId.masque, h2: true)!;
      Set<RouteCandidate> allowed(bool allow, RouteCandidate anchor) =>
          RoutePolicy.evaluate(
            catalog,
            RouteIntent(
              anchor: anchor,
              scope: AutoScope.extended,
              allowTransportSwitch: allow,
            ),
          ).allowed.toSet();
      expect(allowed(true, h3), contains(h2));
      expect(allowed(false, h3), isNot(contains(h2)));
      for (final r in allowed(true, h3)) {
        if (r.shape == RouteShape.reverse) {
          expect(r.transport, WarpTransport.h2, reason: r.key);
        }
      }
    });
  });

  group('3. connected label: the combined protocol only', () {
    final cases = <(ProtocolId, ProtocolId?)>[
      (ProtocolId.lanternChain, ProtocolId.masque),
      (ProtocolId.torChain, ProtocolId.wireguard),
      (ProtocolId.psiphonChain, ProtocolId.gool),
      (ProtocolId.lanternReverse, ProtocolId.masque),
      (ProtocolId.torReverse, ProtocolId.mim),
      (ProtocolId.psiphonReverse, ProtocolId.masque),
      (ProtocolId.masque, null),
    ];
    for (final (running, base) in cases) {
      testWidgets('$running (base $base) → its own name only', (t) async {
        t.view.physicalSize = const Size(402, 874);
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        AethThemeSync.palette = AethPal.night;
        final e = _QuietEngine();
        final store = ConnectionStore(engine: e)
          ..selectedProtocol = running;
        await t.pumpWidget(MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AethoneApp.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: HomeScreen(store: store),
        ));
        await t.pump();
        unawaited(store.connect());
        await t.pump();
        e.emit(const EngineStateChanged(VpnState.connecting));
        e.emit(const EngineStateChanged(VpnState.connected));
        await t.pump();
        e.emit(EngineSmartResolved(running, leg: base));
        await t.pump(const Duration(milliseconds: 600));
        // A pick made after Connect never renames the running session.
        store.selectProtocol(ProtocolId.wireguard == running
            ? ProtocolId.masque
            : ProtocolId.wireguard);
        await t.pump(const Duration(milliseconds: 600));
        final s = AppStrings.forLocale('en');
        final name = s.protocolName(running);
        expect(find.text(name), findsWidgets);
        expect(store.smartResolvedLeg, base, reason: 'the data is kept');
        if (base != null) {
          final baseName = s.protocolName(base);
          expect(find.textContaining('$name ·'), findsNothing);
          expect(find.textContaining('$name $baseName'), findsNothing);
          expect(find.textContaining('over $baseName'), findsNothing);
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 5));
      });
    }
  });

  group('4. standalone Psiphon is an IAPE candidate', () {
    test('in the ladder in its own identity, never a hybrid', () {
      final l = IapeCandidates.ladder(h2First: false, lanternOk: true);
      expect(l.map((c) => c.key), contains('psiphonOnly'));
      expect(
        l.map((c) => c.key),
        isNot(anyOf(contains('psiphonChain'), contains('psiphonReverse'))),
      );
      expect(IapeCandidates.tileOf(IapeCandidates.psiphon),
          (tile: ProtocolId.psiphonOnly, h2: null));
      expect(
        IapeCandidates.ofTile(ProtocolId.psiphonOnly, h2: false),
        same(IapeCandidates.psiphon),
        reason: 'a manual Psiphon session teaches the same key',
      );
    });

    group('adapter', () {
      setUp(() {
        SharedPreferences.setMockInitialValues({});
        LanternPlatform.debugSupported = false;
        LanternPlatform.debugHybridSupported = false;
      });
      tearDown(() {
        LanternPlatform.debugSupported = null;
        LanternPlatform.debugHybridSupported = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel(engineChannelName),
              null,
            );
      });

      test('AUTO: when every WARP candidate fails, standalone Psiphon is '
          'started (--psiphon-only), connects, is reported and learned',
          () async {
        final hub = IapeHub.memory();
        // Six WARP candidates die, the seventh start (Psiphon) works.
        final r = _Rig(
          ['dead', 'dead', 'dead', 'dead', 'dead', 'dead', 'ok'],
          hub,
        );
        try {
          await r.adapter.connect();
          await r.until(() => r.last == VpnState.connected);
          final psi = r.core.startArgs.where((a) => a.contains('--psiphon-only'));
          expect(psi, isNotEmpty, reason: 'Psiphon was really started');
          expect(r.core.startArgs.last, contains('--psiphon-only'));
          expect(r.core.startArgs.last, isNot(contains('--psiphon')));
          expect(
            r.events.whereType<EngineSmartAttempt>().map((e) => e.candidate),
            contains(ProtocolId.psiphonOnly),
          );
          final resolved = r.events.whereType<EngineSmartResolved>().last;
          expect(resolved.protocol, ProtocolId.psiphonOnly);
          await pumpEventQueue();
          expect(SessionDescriptor.decode(r.kv.value)!.resolved,
              ProtocolId.psiphonOnly);
          final stats = hub.store.contexts.values
              .map((c) => c.protocols['psiphonOnly'])
              .whereType<Object>();
          expect(stats, isNotEmpty, reason: 'its attempt was scored');
        } finally {
          await r.dispose();
        }
      }, timeout: const Timeout(Duration(minutes: 4)));

      test('AUTO: a failing Psiphon is scored as a failure and the walk '
          'moves on (here: nothing left → an honest failure)', () async {
        final hub = IapeHub.memory();
        final r = _Rig(['dead'], hub);
        try {
          await r.adapter.connect();
          await r.until(() => r.last == VpnState.failed);
          expect(
            r.core.startArgs.where((a) => a.contains('--psiphon-only')),
            hasLength(1),
          );
          final failures = hub.store.contexts.values
              .map((c) => c.protocols['psiphonOnly']?.failures ?? 0)
              .fold<double>(0, (a, b) => a + b);
          expect(failures, greaterThan(0));
        } finally {
          await r.dispose();
        }
      }, timeout: const Timeout(Duration(minutes: 4)));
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

class _AutoCfg implements EngineConfigSource, AhreSettingsSource {
  @override
  ProtocolId get selectedProtocol => ProtocolId.auto;
  @override
  AutoScope get ahreAutoScope => AutoScope.fixed;
  @override
  bool get ahreAllowTransportSwitch => true;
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
  _Rig(List<String> outcomes, IapeHub hub) : core = ScriptedCore(_port, outcomes) {
    vpn.install();
    adapter = PlatformEngineAdapter(
      coreFactory: () => core,
      iape: hub,
      scorecard: SmartScorecard(),
      portOffset: _offset,
      statsInterval: const Duration(hours: 1),
    )..sessionKv = kv;
    adapter.events.listen(events.add);
    adapter.bind(_AutoCfg());
  }
  final AndroidVpnModel vpn = AndroidVpnModel();
  final ScriptedCore core;
  final kv = MemoryIapeKv();
  late final PlatformEngineAdapter adapter;
  final List<EngineEvent> events = [];
  List<EngineStateChanged> get states =>
      events.whereType<EngineStateChanged>().toList();
  VpnState? get last => states.isEmpty ? null : states.last.state;

  Future<void> until(bool Function() c, {int maxMs = 200000}) async {
    final sw = Stopwatch()..start();
    while (!c()) {
      if (sw.elapsedMilliseconds > maxMs) {
        fail(
          'not reached; states=${states.map((s) => '${s.state.name}:${s.errorCode}').toList()} '
          'starts=${core.startArgs.length}',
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

