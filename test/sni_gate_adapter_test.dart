// SNI Scanner 2.1: the REAL connect path (PlatformEngineAdapter) shares
// the process-environment gate with the SNI probe. A probe holding it is
// preempted, the connect starts only after the probe unwound, and the gate
// is given back when the core job is torn down.
import 'dart:async';

import 'package:aethone/connection/aether_ffi.dart';
import 'package:aethone/connection/aether_process_gate.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Core implements AetherCoreApi {
  _Core(this.pollState);
  String pollState;
  final List<int> freed = [];
  int starts = 0;
  void Function()? onStart;

  @override
  int coreStart(List<String> args) {
    starts++;
    onStart?.call();
    return 42;
  }

  @override
  AetherReply jobPoll(int id) => pollState == 'done'
      ? AetherReply(true, {
          'state': 'done',
          'result': const {'state': 'closed'},
        })
      : AetherReply(true, const {'state': 'running'});

  @override
  bool jobCancel(int id) {
    pollState = 'done';
    return true;
  }

  @override
  bool jobFree(int id) {
    freed.add(id);
    return true;
  }
}

class _Cfg implements EngineConfigSource {
  @override
  List<HybridRule> hybridRulesFor(ProtocolId profile) => const [];
  @override
  String? get routingRegion => null;
  @override
  AppTunnelMode get appTunnelMode => AppTunnelMode.all;
  @override
  Set<String> get appTunnelApps => const <String>{};
  @override
  ProtocolId get selectedProtocol => ProtocolId.wireguard;
  @override
  ConnectionMode get connectionMode => ConnectionMode.proxy;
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
  bool get protocolModeSmart => false;
  @override
  CoreSettings get coreSettings => CoreSettings();
}

void _mockChannel() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('aethone/engine'), (
        call,
      ) async {
        switch (call.method) {
          case 'paths':
            return <String, Object?>{
              'filesDir': '/data/test/files',
              'nativeLibraryDir': '/data/test/lib',
            };
          case 'vpnStatus':
            return <String, Object?>{'running': false, 'port': null};
        }
        return null;
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => AetherProcessGate.instance.debugReset());
  tearDown(() => AetherProcessGate.instance.debugReset());

  test(
    'connect preempts a probe holding the gate and starts the core only '
    'after the probe released it; the failed walk gives the gate back',
    () async {
      _mockChannel();
      final gate = AetherProcessGate.instance;
      var preempted = false;
      final held = (await gate.acquireForProbe(
        onPreempt: () => preempted = true,
      ))!;

      final core = _Core('done'); // the core exits at once → coreExited
      core.onStart = () {
        // The probe released before the core started; the connect owns it.
        expect(held.isReleased, isTrue);
        expect(gate.holder?.owner, AetherGateOwner.core);
      };
      final adapter = PlatformEngineAdapter(
        coreFactory: () => core,
        portOffset: 40000,
      );
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(_Cfg());

      final walk = adapter.connect();
      await pumpEventQueue();
      expect(preempted, isTrue);
      expect(core.starts, 0); // waiting for the probe to unwind
      held.release();
      await walk;
      await pumpEventQueue();

      expect(core.starts, 1);
      final last = events.whereType<EngineStateChanged>().last;
      expect(last.state, VpnState.failed);
      expect(gate.isFree, isTrue); // no job left → released
    },
  );

  test('while a core job runs, the gate stays with the core and probes are '
      'refused; a disconnect releases it', () async {
    _mockChannel();
    final gate = AetherProcessGate.instance;
    final core = _Core('running');
    final adapter = PlatformEngineAdapter(
      coreFactory: () => core,
      portOffset: 40000,
    );
    adapter.bind(_Cfg());
    unawaited(adapter.connect());
    for (var i = 0; i < 50 && core.starts == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(core.starts, 1);
    expect(gate.holder?.owner, AetherGateOwner.core);
    expect(await gate.acquireForProbe(), isNull);
    await adapter.disconnect();
    await pumpEventQueue();
    expect(core.freed, contains(42));
    expect(gate.isFree, isTrue);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
