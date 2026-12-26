// Shadow Mode — the SOCKS probe through a (fake) engine listener:
// staged metrics, the failure taxonomy, attestation, timeout, cancel,
// resource release, loopback-only dialing, Family Shield credentials.
import 'dart:io';

import 'package:aethone/connection/shadow/shadow_destinations.dart';
import 'package:aethone/connection/shadow/shadow_model.dart';
import 'package:aethone/connection/shadow/shadow_probe.dart';
import 'package:aethone/connection/tunnel_probe.dart' show SocksCredentials;
import 'package:flutter_test/flutter_test.dart';

import 'shadow_support.dart';

void main() {
  late FakeEngine engine;
  setUp(() async => engine = await FakeEngine.start());
  tearDown(() async => engine.close());

  const probe = ShadowSocksProbe();
  Future<SocksProbeOutcome> run(ShadowDestination d,
          {Duration timeout = const Duration(seconds: 3),
          ShadowCancel? cancel,
          SocksCredentials? creds,
          int? port}) =>
      probe.probe(
        port: port ?? engine.port,
        destination: d,
        timeout: timeout,
        cancel: cancel ?? ShadowCancel(),
        credentials: creds,
      );

  test('204 endpoint: every stage reached, latency measured', () async {
    engine.delay = const Duration(milliseconds: 40);
    final o = await run(ShadowDestinations.gstatic204);
    expect(o.ok, isTrue);
    expect(o.stage, ProbeStage.complete);
    expect(o.httpStatus, 204);
    expect(o.ttfbMs, greaterThanOrEqualTo(35));
    final s = ShadowSocksProbe.samplesOf(o,
        routeKey: 'active:masque',
        networkKey: 'n:x',
        atMs: 1,
        round: 1,
        validity: const Validity.valid(),
        routeLevel: true);
    expect(s.map((e) => e.kind).toSet(), {
      MeasurementKind.proxyReachability,
      MeasurementKind.engineHealth,
      MeasurementKind.destinationConnect,
      MeasurementKind.pathQuality,
      MeasurementKind.experience,
    });
    expect(s.every((e) => e.ok), isTrue);
    expect(
        s.firstWhere((e) => e.kind == MeasurementKind.pathQuality).latencyMs,
        isNotNull);
  });

  test('the engine resolves the name: CONNECT carries the catalog host only',
      () async {
    await run(ShadowDestinations.msftConnectTest);
    expect(engine.connectHosts, ['www.msftconnecttest.com']);
    final req = engine.requests.single;
    expect(req, startsWith('GET /connecttest.txt HTTP/1.1\r\n'));
    expect(req, contains('Host: www.msftconnecttest.com'));
    expect(req.toLowerCase(), isNot(contains('cookie')));
  });

  test('dead listener → listenerDown: reachability + ONE failed experience '
      'verdict (v2: a dead route counts against its success rate)', () async {
    final o = await run(ShadowDestinations.gstatic204, port: await deadPort());
    expect(o.failure, FailureClass.listenerDown);
    final s = ShadowSocksProbe.samplesOf(o,
        routeKey: 'r', networkKey: 'n', atMs: 1, round: 1,
        validity: const Validity.valid(), routeLevel: true);
    expect(s.map((x) => x.kind), [
      MeasurementKind.proxyReachability,
      MeasurementKind.experience,
    ]);
    expect(s.every((x) => !x.ok && x.failure == FailureClass.listenerDown),
        isTrue);
    expect(FailureClass.listenerDown.countsAgainstRoute, isTrue);
  });

  test('a SOCKS failure reply is an experience failure too (v2)', () async {
    engine.replyCode = 0x01;
    final o = await run(ShadowDestinations.gstatic204);
    final s = ShadowSocksProbe.samplesOf(o,
        routeKey: 'r', networkKey: 'n', atMs: 1, round: 1,
        validity: const Validity.valid(), routeLevel: false);
    final e = s.where((x) => x.kind == MeasurementKind.experience).single;
    expect(e.ok, isFalse);
    expect(e.failure, FailureClass.protocolFailure);
  });

  test('engine that drops on accept → engine refused / protocol failure, '
      'never success', () async {
    engine.dropOnAccept = true;
    final o = await run(ShadowDestinations.gstatic204);
    expect(o.ok, isFalse);
    expect(o.stage, ProbeStage.listener);
  });

  test('SOCKS reply codes map to the taxonomy', () async {
    for (final (code, cls) in [
      (0x04, FailureClass.hostUnreachable),
      (0x05, FailureClass.destinationRefused),
      (0x01, FailureClass.protocolFailure),
      (0x03, FailureClass.protocolFailure),
    ]) {
      engine.replyCode = code;
      final o = await run(ShadowDestinations.gstatic204);
      expect(o.failure, cls, reason: 'code $code');
      expect(o.socksReply, code);
      expect(o.stage, ProbeStage.greeting);
    }
  });

  test('block page instead of 204 → badResponse (never success)', () async {
    engine.blockPage = true;
    final o = await run(ShadowDestinations.gstatic204);
    expect(o.failure, FailureClass.badResponse);
    expect(o.httpStatus, 200);
  });

  test('timeout is bounded by the budget', () async {
    engine.hang = true;
    final sw = Stopwatch()..start();
    final o = await run(ShadowDestinations.gstatic204,
        timeout: const Duration(milliseconds: 600));
    expect(o.failure, FailureClass.timeout);
    expect(sw.elapsedMilliseconds, lessThan(2500));
    // pathQuality recorded as failed, no latency fabricated
    final s = ShadowSocksProbe.samplesOf(o,
        routeKey: 'r', networkKey: 'n', atMs: 1, round: 1,
        validity: const Validity.valid(), routeLevel: false);
    final pq = s.firstWhere((e) => e.kind == MeasurementKind.pathQuality);
    expect(pq.ok, isFalse);
    expect(pq.latencyMs, isNull);
  });

  test('cancel mid-probe returns at once and releases the socket', () async {
    engine.hang = true;
    final cancel = ShadowCancel();
    final f = run(ShadowDestinations.gstatic204,
        timeout: const Duration(seconds: 20), cancel: cancel);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final sw = Stopwatch()..start();
    cancel.cancel();
    final o = await f;
    expect(o.failure, FailureClass.cancelled);
    expect(sw.elapsedMilliseconds, lessThan(1000));
    expect(cancel.openSockets, 0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(engine.openConnections, 0);
  });

  test('trace attestation: a WARP leg answering warp=off is INVALID', () async {
    engine.warp = 'off';
    final o = await run(ShadowDestinations.cloudflareTrace);
    expect(o.ok, isTrue);
    expect(o.traceFields['warp'], 'off');
    expect(ShadowSocksProbe.attest(o, TraceExpectation.warp).reason,
        InvalidReason.attestationMismatch);
    expect(ShadowSocksProbe.attest(o, TraceExpectation.none).isValid, isTrue);
    engine.warp = 'on';
    final ok = await run(ShadowDestinations.cloudflareTrace);
    expect(ShadowSocksProbe.attest(ok, TraceExpectation.warp).isValid, isTrue);
  });

  test('Family Shield loopback gate: authenticates with the session secret',
      () async {
    engine.requirePassword = 's3cret';
    final bad = await run(ShadowDestinations.gstatic204);
    expect(bad.failure, FailureClass.engineRefused);
    final good = await run(ShadowDestinations.gstatic204,
        creds: const SocksCredentials('aethone', 's3cret'));
    expect(good.ok, isTrue);
  });

  test('destination catalog: rounds mix operators and stay tiny', () {
    for (var r = 0; r < 8; r++) {
      final d = ShadowDestinations.forRound(r);
      expect(d.first.id, 'cf-trace');
      expect(d.map((e) => e.operator).toSet().length, d.length);
      expect(d.length, 3);
    }
    expect(ShadowDestinations.forRound(0, extra: 0).length, 1);
    for (final d in ShadowDestinations.all) {
      expect(d.request.length, lessThan(200));
      expect(d.port, 80);
    }
  });

  test('no catalog destination is DIRECT-routed by any routing-area profile '
      '(a probe can never bypass the route it measures)', () {
    for (final f in Directory('assets/routing').listSync().whereType<File>()) {
      var inDirect = false;
      for (final raw in f.readAsLinesSync()) {
        final line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        if (line.startsWith('[')) {
          inDirect = line == '[direct]';
          continue;
        }
        if (!inDirect || line.contains('/') || line == 'private') continue;
        for (final d in ShadowDestinations.all) {
          expect(d.host == line || d.host.endsWith('.$line'), isFalse,
              reason: '${d.host} matches $line in ${f.path}');
        }
      }
    }
  });
}
