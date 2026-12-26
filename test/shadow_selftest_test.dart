// docs §15.6 — on-device self-test: gate, clock, bounds, storage, privacy.
import 'dart:io';

import 'package:aethone/connection/shadow/shadow_auto_feed.dart';
import 'package:aethone/connection/shadow/shadow_memory.dart';
import 'package:aethone/connection/shadow/shadow_model.dart';
import 'package:aethone/connection/shadow/shadow_selftest.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const now = 10000000000;
  const netKey = 'a3f9c0ffee'; // a hashed key: must never appear
  ShadowSample smp(int at) => ShadowSample(
        routeKey: 'r1:warp:alone:h3',
        destinationId: 'd1',
        kind: MeasurementKind.experience,
        atMs: at,
        ok: true,
        failure: FailureClass.none,
        validity: const Validity.valid(),
        networkKey: netKey,
        latencyMs: 80,
        round: 1,
      );
  ShadowSelfInputs inputs({
    bool enabled = true,
    ShadowAutoEvidence? Function(String)? ev,
    List<ShadowSample>? samples,
  }) =>
      ShadowSelfInputs(
        enabled: enabled,
        autoFeedFlag: true,
        autoFeedToggle: true,
        samples: samples ?? [smp(now - 60000)],
        memory: ShadowNetworkMemory(),
        evidenceFor: ev ?? (_) => null,
        currentNetworkKey: netKey,
      );

  test('Shadow off + something fed → FAIL (the gate is broken)', () async {
    final r = await ShadowSelfTest.run(
        inputs(
            enabled: false,
            ev: (k) => ShadowAutoEvidence(networkKey: k, atMs: now, networkWide: true)),
        nowMs: now);
    expect(r.checks.firstWhere((c) => c.id == 'auto-feed-gate').status,
        SelfCheckStatus.fail);
    expect(r.ok, isFalse);
  });

  test('Shadow off + nothing fed → pass; future samples → warn', () async {
    final r = await ShadowSelfTest.run(
        inputs(enabled: false, samples: [smp(now + 3600000)]),
        nowMs: now);
    expect(r.checks.firstWhere((c) => c.id == 'auto-feed-gate').status,
        SelfCheckStatus.pass);
    expect(r.checks.firstWhere((c) => c.id == 'clock').status,
        SelfCheckStatus.warn);
  });

  test('storage round-trip leaves nothing behind; unavailable → fail',
      () async {
    final dir = await Directory.systemTemp.createTemp('selftest');
    addTearDown(() => dir.delete(recursive: true));
    final r = await ShadowSelfTest.run(inputs(), nowMs: now,
        storageDirectory: dir.path);
    expect(r.checks.firstWhere((c) => c.id == 'storage').status,
        SelfCheckStatus.pass);
    expect(dir.listSync(), isEmpty);
    final blocker = File('${dir.path}/file')..writeAsStringSync('x');
    final r2 = await ShadowSelfTest.run(inputs(), nowMs: now,
        storageDirectory: '${blocker.path}/sub');
    expect(r2.checks.firstWhere((c) => c.id == 'storage').status,
        SelfCheckStatus.fail);
  });

  test('report text is privacy-safe: no network id, no path, no address',
      () async {
    final dir = await Directory.systemTemp.createTemp('selftest');
    addTearDown(() => dir.delete(recursive: true));
    final r = await ShadowSelfTest.run(
        inputs(ev: (k) => ShadowAutoEvidence(networkKey: k, atMs: now)),
        nowMs: now,
        storageDirectory: dir.path);
    final txt = r.toText();
    expect(txt, isNot(contains(netKey)));
    expect(txt, isNot(contains(dir.path)));
    expect(RegExp(r'\d+\.\d+\.\d+\.\d+').hasMatch(txt), isFalse);
    expect(txt, contains('auto-feed-gate'));
  });
}
