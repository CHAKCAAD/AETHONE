/// r32 item 3 — Psiphon lifecycle hardening, the store side: whatever a
/// child-core session throws (a psiphon.exe that cannot bind its ports, a
/// teardown that blows up), the store's single-flight guard is ALWAYS
/// released, so the very next connect — any protocol — starts a fresh walk.
library;

import 'dart:async';

import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:flutter_test/flutter_test.dart';

class _ThrowingEngine implements EngineAdapter {
  final StreamController<EngineEvent> _controller =
      StreamController<EngineEvent>.broadcast();
  int connects = 0;
  int disconnects = 0;
  bool throwOnConnect = true;
  bool throwOnDisconnect = false;

  @override
  Stream<EngineEvent> get events => _controller.stream;

  @override
  Future<void> connect() async {
    connects++;
    await Future<void>.delayed(Duration.zero);
    if (throwOnConnect) {
      throw StateError('psiphon.exe: listen 127.0.0.1:1080 already in use');
    }
    _controller.add(const EngineStateChanged(VpnState.connecting));
    _controller.add(const EngineStateChanged(VpnState.connected));
  }

  @override
  Future<void> disconnect() async {
    disconnects++;
    await Future<void>.delayed(Duration.zero);
    if (throwOnDisconnect) throw StateError('teardown failed');
    _controller.add(const EngineStateChanged(VpnState.disconnected));
  }

  @override
  void bind(EngineConfigSource config) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a throwing child-core connect fails honestly and frees the lock',
      () async {
    final engine = _ThrowingEngine();
    final store = ConnectionStore(engine: engine);
    await store.connect();
    await pumpEventQueue();
    expect(store.state, VpnState.failed);
    expect(engine.connects, 1);

    // The retry is NOT swallowed by a stuck single-flight guard.
    engine.throwOnConnect = false;
    await store.connect();
    await pumpEventQueue();
    expect(engine.connects, 2);
    expect(store.state, VpnState.connected);
  });

  test('a throwing teardown still frees the lock for the next connect',
      () async {
    final engine = _ThrowingEngine()..throwOnConnect = false;
    final store = ConnectionStore(engine: engine);
    await store.connect();
    await pumpEventQueue();
    expect(store.state, VpnState.connected);

    engine.throwOnDisconnect = true;
    await store.disconnect();
    await pumpEventQueue();
    expect(engine.disconnects, 1);
    expect(store.state, VpnState.failed);

    engine.throwOnDisconnect = false;
    await store.connect();
    await pumpEventQueue();
    expect(engine.connects, 2);
    expect(store.state, VpnState.connected);
  });
}
