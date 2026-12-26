// docs/shadow-mode.md §15.3–§15.4 — v3 validation fixes: wall-clock jumps,
// crash between the two renames of the atomic write, disk-write failure.
// LOCAL / CI (simulated conditions), not device measurements.
import 'dart:io';

import 'package:aethone/connection/shadow/shadow_auto_feed.dart';
import 'package:aethone/connection/shadow/shadow_model.dart';
import 'package:aethone/connection/shadow/shadow_scorer.dart';
import 'package:aethone/connection/shadow/shadow_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const net = 'n1';
  const min = 60000;
  const now = 1000 * min;
  ShadowSample smp(int at, {bool ok = true, int? round, String dest = 'd1'}) =>
      ShadowSample(
        routeKey: 'r1:warp:alone:h3',
        destinationId: dest,
        kind: MeasurementKind.experience,
        atMs: at,
        ok: ok,
        failure: ok ? FailureClass.none : FailureClass.timeout,
        validity: const Validity.valid(),
        networkKey: net,
        latencyMs: ok ? 100 : null,
        round: round,
      );

  group('wall clock jumped back', () {
    test('future samples are not evidence (no confidence inflation)', () {
      const sc = ShadowScorer();
      final future = [
        for (var i = 0; i < 12; i++)
          smp(now + 60 * min + i * 1000, round: i, dest: 'd${i % 3}'),
      ];
      final s = sc.score('r1:warp:alone:h3', future, nowMs: now, networkKey: net);
      expect(s.successRate, isNull);
      expect(s.confidence, 0);
      // A small skew (≤ 2 min) is tolerated and never inflates.
      final near = [
        for (var i = 0; i < 12; i++)
          smp(now + 60 * 1000, round: i, dest: 'd${i % 3}'),
      ];
      final s2 = sc.score('r1:warp:alone:h3', near, nowMs: now, networkKey: net);
      expect(s2.confidence, lessThanOrEqualTo(1.0));
    });

    test('future samples never raise the network-wide verdict', () {
      final l = [
        const ShadowSample(
          routeKey: 'r',
          destinationId: 'd',
          kind: MeasurementKind.experience,
          atMs: now + 30 * min,
          ok: false,
          failure: FailureClass.networkOffline,
          validity: Validity.valid(),
          networkKey: net,
          round: 9,
        ),
      ];
      expect(ShadowAutoPolicy.networkWideNow(l, nowMs: now, networkKey: net),
          isFalse);
    });

    test('withinAge', () {
      expect(ShadowScorer.withinAge(now, now - 29 * min, const Duration(minutes: 30)), isTrue);
      expect(ShadowScorer.withinAge(now, now - 31 * min, const Duration(minutes: 30)), isFalse);
      expect(ShadowScorer.withinAge(now, now + 1 * min, const Duration(minutes: 30)), isTrue);
      expect(ShadowScorer.withinAge(now, now + 3 * min, const Duration(minutes: 30)), isFalse);
    });
  });

  group('file store recovery', () {
    test('crash between the two renames: the newer .tmp wins over .bak',
        () async {
      final dir = await Directory.systemTemp.createTemp('shadow_v3');
      addTearDown(() => dir.delete(recursive: true));
      File('${dir.path}/history.json.bak').writeAsStringSync('{"v":2,"a":1}');
      File('${dir.path}/history.json.tmp').writeAsStringSync('{"v":2,"a":2}');
      final kv = FileShadowKv(directory: () async => dir.path);
      expect(await kv.read(), '{"v":2,"a":2}');
      expect(File('${dir.path}/history.json').existsSync(), isTrue);
    });

    test('a torn .tmp (partial write) is ignored → .bak', () async {
      final dir = await Directory.systemTemp.createTemp('shadow_v3');
      addTearDown(() => dir.delete(recursive: true));
      File('${dir.path}/history.json.bak').writeAsStringSync('{"v":2,"a":1}');
      File('${dir.path}/history.json.tmp').writeAsStringSync('{"v":2,"a":');
      final kv = FileShadowKv(directory: () async => dir.path);
      expect(await kv.read(), '{"v":2,"a":1}');
    });

    test('write fails on disk → the newest history stays in memory and wins',
        () async {
      final dir = await Directory.systemTemp.createTemp('shadow_v3');
      addTearDown(() => dir.delete(recursive: true));
      final kv = FileShadowKv(directory: () async => dir.path);
      await kv.write('{"v":2,"a":1}');
      // Make the next write fail: the .tmp path is a directory.
      Directory('${dir.path}/history.json.tmp').createSync();
      await kv.write('{"v":2,"a":2}');
      expect(await kv.read(), '{"v":2,"a":2}');
    });

    test('corrupt main + no backup + no legacy → empty, never a crash',
        () async {
      final dir = await Directory.systemTemp.createTemp('shadow_v3');
      addTearDown(() => dir.delete(recursive: true));
      File('${dir.path}/history.json').writeAsStringSync('\u0000garbage');
      final kv = FileShadowKv(directory: () async => dir.path);
      expect(await kv.read(), isNull);
      expect(File('${dir.path}/history.json.corrupt').existsSync(), isTrue);
    });
  });
}
