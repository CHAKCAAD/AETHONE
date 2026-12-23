// Shadow v4 §17.9 — what survives an app close / restart (SIMULATED: two
// hub instances over the same on-disk store; the process boundary is the
// hub's lifetime). Labels: local, simulated.
import 'dart:async';
import 'dart:io';

import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/connection/shadow/shadow_lifecycle.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';

import 'shadow_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeEngine active;
  late FakeEngine leg;
  late Directory dir;
  var nowMs = DateTime.utc(2026, 12, 23, 12).millisecondsSinceEpoch;

  ShadowSessionSnapshot snap() => ShadowSessionSnapshot(
        connected: true,
        modeId: ProtocolId.torChain,
        activePort: active.port,
        portOffset: leg.port - 1819,
        connectionMode: ConnectionMode.tunnel,
        generation: 1,
        tunnelSession: 1,
        android: true,
        legId: ProtocolId.masque,
      );

  ShadowHub newHub(ShadowKv kv) => ShadowHub(
        kv: kv,
        clock: () => nowMs,
        autoSchedule: false,
        persistPrefs: false,
        probeTimeout: const Duration(seconds: 2),
      )
        ..credentials = (() => null)
        ..bind(
          session: snap,
          environment: () async =>
              const ShadowEnvironment(networkKey: 'n:home'),
        );

  setUp(() async {
    active = await FakeEngine.start();
    leg = await FakeEngine.start();
    dir = await Directory.systemTemp.createTemp('shadow-v4-persist');
    nowMs = DateTime.utc(2026, 12, 23, 12).millisecondsSinceEpoch;
    for (final ch in ['aethone/engine', 'aethone/protection', 'aethone/shield']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (c) async => null);
    }
  });

  tearDown(() async {
    await active.close();
    await leg.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  FileShadowKv fileKv() => FileShadowKv(directory: () async => dir.path);

  Future<void> rounds(ShadowHub h, int n,
      {Duration step = const Duration(minutes: 2)}) async {
    for (var i = 0; i < n; i++) {
      await h.runRoundNow();
      nowMs += step.inMilliseconds;
    }
  }

  test('history + per-network memory + calibration survive a restart; '
      'flush() writes inside the 5-min throttle window', () async {
    final h1 = newHub(fileKv());
    await h1.load();
    await h1.setEnabled(true);
    await rounds(h1, 1); // first round persists (throttle starts)
    await rounds(h1, 3, step: const Duration(minutes: 1)); // these stay in memory only (inside 5 min)
    h1.calibration.observe('leg:warp:masque', 0.9, 1.0);
    final before = h1.samples.length;
    final memBefore = h1.selfTestInputs().memory.networks;
    expect(before, greaterThan(0));

    // A kill now would lose rounds 2–4 without the lifecycle flush:
    final cold = newHub(fileKv());
    await cold.load();
    expect(cold.samples.length, lessThan(before),
        reason: 'pre-v4 behaviour: throttled writes lose the tail');
    cold.dispose();

    await h1.flush();
    h1.dispose();

    final h2 = newHub(fileKv());
    await h2.load();
    expect(h2.samples.length, before);
    expect(h2.selfTestInputs().memory.networks, memBefore);
    expect(h2.calibration.count('leg:warp:masque'), 1);
    h2.dispose();
  });

  test('flush() with nothing new does not rewrite the file', () async {
    final kv = MemoryShadowKv();
    final h = newHub(kv);
    await h.load();
    await h.setEnabled(true);
    await rounds(h, 1);
    final w = kv.writes;
    await h.flush();
    await h.flush();
    expect(kv.writes, w);
    h.dispose();
  });

  test('after a restart, reloaded history does NOT reach Auto until a '
      'fresh valid round on the same network (same-session gate)', () async {
    final h1 = newHub(fileKv());
    await h1.load();
    await h1.setEnabled(true);
    await rounds(h1, 8);
    final pre = h1.autoEvidence('n:home', flag: true);
    expect(pre, isNotNull, reason: 'enough rounds for evidence pre-restart');
    await h1.flush();
    h1.dispose();

    final h2 = newHub(fileKv());
    await h2.load();
    await h2.setEnabled(true);
    expect(h2.samples, isNotEmpty);
    expect(h2.autoEvidence('n:home', flag: true), isNull,
        reason: 'no round has confirmed the network since the restart');
    // One fresh round on the same network: evidence may use the window.
    await rounds(h2, 1);
    expect(h2.autoEvidence('n:home', flag: true), isNotNull);
    // ...but never for another network.
    expect(h2.autoEvidence('n:office', flag: true), isNull);
    h2.dispose();
  });

  test('freshness (≤30 min) still gates Auto after a restart', () async {
    final h1 = newHub(fileKv());
    await h1.load();
    await h1.setEnabled(true);
    await rounds(h1, 8);
    await h1.flush();
    final samples = h1.samples;
    h1.dispose();

    // 31 minutes later: the reloaded samples are too old for Auto.
    nowMs += const Duration(minutes: 31).inMilliseconds;
    final h2 = newHub(fileKv());
    await h2.load();
    expect(h2.samples.length, samples.length, reason: 'kept for history');
    final e = ShadowAutoPolicy.build(
      entries: const [],
      samples: h2.samples,
      nowMs: nowMs,
      networkKey: 'n:home',
      scorer: h2.scorer,
    );
    expect(e.isEmpty, isTrue);
    h2.dispose();
  });

  test('calibration older than the history TTL, or from the future, is '
      'not restored', () async {
    for (final shift in [
      const Duration(hours: 25), // too old
      const Duration(hours: -2), // clock jumped back after the write
    ]) {
      final h1 = newHub(fileKv());
      await h1.load();
      await h1.setEnabled(true);
      await rounds(h1, 1);
      h1.calibration.observe('active:torChain', 0.5, 1.0);
      await h1.flush();
      h1.dispose();
      final saved = nowMs;
      nowMs += shift.inMilliseconds;
      final h2 = newHub(fileKv());
      await h2.load();
      expect(h2.calibration.count('active:torChain'), 0, reason: '$shift');
      h2.dispose();
      nowMs = saved;
      dir.listSync().forEach((f) => f.deleteSync());
    }
  });

  test('a corrupt calibration block is dropped, the history still loads',
      () async {
    final kv = MemoryShadowKv();
    final h1 = newHub(kv);
    await h1.load();
    await h1.setEnabled(true);
    await rounds(h1, 1);
    await h1.flush();
    h1.dispose();
    kv.value = kv.value!.replaceFirst('"w":', '"c":{"x":[[1,"a"],7,null]},"w":');
    final h2 = newHub(kv);
    await h2.load();
    expect(h2.samples, isNotEmpty);
    expect(h2.calibration.count('x'), 0);
    h2.dispose();
  });

  test('ShadowLifecycle: exit edges flush Shadow + IAPE + hooks, bounded '
      'even when one part hangs', () async {
    expect(ShadowLifecycle.isExitEdge(AppLifecycleState.paused), isTrue);
    expect(ShadowLifecycle.isExitEdge(AppLifecycleState.detached), isTrue);
    expect(ShadowLifecycle.isExitEdge(AppLifecycleState.hidden), isTrue);
    expect(ShadowLifecycle.isExitEdge(AppLifecycleState.resumed), isFalse);
    expect(ShadowLifecycle.isExitEdge(AppLifecycleState.inactive), isFalse);

    final kv = MemoryShadowKv();
    final h = newHub(kv);
    await h.load();
    await h.setEnabled(true);
    await rounds(h, 2);
    final w = kv.writes;
    var iape = 0, hook = 0, ahre = 0;
    Future<void> hang() => Completer<void>().future;
    Future<void> count() async => hook++;
    ShadowLifecycle.hooks.addAll([hang, count]);
    final sw = Stopwatch()..start();
    await ShadowLifecycle.flushAll(
        shadow: h,
        iapeFlush: () async => iape++,
        ahreFlush: () async => ahre++);
    sw.stop();
    ShadowLifecycle.hooks.clear();
    expect(kv.writes, w + 1);
    expect(iape, 1);
    expect(ahre, 1);
    expect(hook, 1);
    expect(sw.elapsed, lessThan(ShadowLifecycle.budget + const Duration(seconds: 1)));
    h.dispose();
  });

  test('Windows: the store lives under <filesDir>\\shadow (the runner\'s '
      'roaming AppData dir, stable across updates), never a temp dir',
      () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('aethone/engine'),
            (c) async => c.method == 'paths'
                ? {'filesDir': '/roaming/aethone'}
                : null);
    final d = await FileShadowKv.platformDirectory();
    expect(d, '/roaming/aethone${Platform.pathSeparator}shadow');
    final src = File('desktop_shared/desktop_engine.cpp').readAsStringSync();
    expect(src, contains('CSIDL_APPDATA'));
    expect(src, contains('cached.filesDir = HomeDataDir();'));
  });
}
