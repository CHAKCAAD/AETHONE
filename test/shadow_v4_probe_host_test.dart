// Shadow v4 (docs/shadow-mode.md §17.10) — the REAL probe host
// (native/probe_host/aethone_probe_host.c) driven by ProbeEngine against a
// FAKE libaether (test/fixtures/probe_host/fake_aether.c). Proves on this
// machine: the separate process, the env allow-list as the CORE sees it,
// the own state dir + one-time identity, the loopback gate secret, stop on
// «stop» / stdin EOF / lifetime cap, no leaked listener.
//
// Needs a C compiler: AETHONE_TEST_CC (a command, e.g. "zig cc"), else cc /
// gcc / clang on PATH. Linux/macOS only. Without one every test SKIPS.
@TestOn('linux || mac-os')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/connection/shadow/shadow_probe.dart';
import 'package:aethone/connection/tunnel_probe.dart' show SocksCredentials;
import 'package:aethone/core/app_assets.dart' show ProtocolId;
import 'package:flutter_test/flutter_test.dart';

List<String>? _compiler() {
  final env = Platform.environment['AETHONE_TEST_CC'];
  if (env != null && env.trim().isNotEmpty) return env.trim().split(' ');
  for (final c in ['cc', 'gcc', 'clang']) {
    try {
      final r = Process.runSync('which', [c]);
      if (r.exitCode == 0) return [c];
    } catch (_) {}
  }
  return null;
}

Future<List<ShadowSample>> traceMeasure(int port, SocksCredentials? c) async {
  final o = await const ShadowSocksProbe().probe(
    port: port,
    destination: ShadowDestinations.cloudflareTrace,
    timeout: const Duration(seconds: 3),
    cancel: ShadowCancel(),
    credentials: c,
  );
  return [
    ShadowSample(
      routeKey: 'probe:test',
      destinationId: 'cf-trace',
      kind: MeasurementKind.experience,
      atMs: 0,
      ok: o.failure == FailureClass.none,
      failure: o.failure,
      validity: ShadowSocksProbe.attest(o, TraceExpectation.warp),
      networkKey: 'n:test',
    ),
  ];
}

Future<bool> portOpen(int port) async {
  try {
    final s = await Socket.connect(InternetAddress.loopbackIPv4, port,
        timeout: const Duration(milliseconds: 300));
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

void main() {
  final cc = _compiler();
  final skip = cc == null ? 'no C compiler (set AETHONE_TEST_CC)' : null;
  late Directory dir;
  late String host;
  late String lib;
  var built = false;

  setUpAll(() async {
    if (cc == null) return;
    dir = Directory.systemTemp.createTempSync('aethone_ph_');
    host = '${dir.path}/aethone-probe-host';
    lib = '${dir.path}/libfake.so';
    final root = Directory.current.path;
    final a = await Process.run(cc.first, [
      ...cc.skip(1),
      '-std=c99', '-O1', '-Wall', '-Wextra',
      '-o', host, '$root/native/probe_host/aethone_probe_host.c',
      '-ldl', '-lpthread',
    ]);
    final b = await Process.run(cc.first, [
      ...cc.skip(1),
      '-std=c99', '-O1', '-shared', '-fPIC',
      '-o', lib, '$root/test/fixtures/probe_host/fake_aether.c', '-lpthread',
    ]);
    if (a.exitCode != 0 || b.exitCode != 0) {
      fail('compile failed:\n${a.stderr}\n${b.stderr}');
    }
    built = true;
  });

  tearDownAll(() {
    if (built) {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  ProbeEnginePaths pathsFor(String name, String mode) {
    final st = Directory('${dir.path}/$name/files/shadow/probe')
      ..createSync(recursive: true);
    File('${st.path}/fake.mode').writeAsStringSync(mode);
    return ProbeEnginePaths(
        host: host, library: lib, stateDir: st.path, gateSupported: true);
  }

  ProbeEngine engine({Duration bringUp = const Duration(seconds: 8)}) =>
      ProbeEngine(
        bringUpBudget: bringUp,
        lifetimeCap: const Duration(seconds: 30),
        parentEnvironment: {
          ...Platform.environment,
          'AETHER_HTTP_PROXY': 'http://127.0.0.1:1819',
          'AETHER_SECRET': 'x',
          'HTTPS_PROXY': 'http://p',
          'http_proxy': 'http://p',
        },
      );

  test('real host: end to end, env isolated as the CORE sees it, own '
      'identity created once, clean exit, listener gone', () async {
    final p = pathsFor('ok', 'ok');
    final e = engine();
    final r = await e.run(
        paths: p,
        tile: ProtocolId.wireguard,
        h2: false,
        cancel: ShadowCancel(),
        measure: traceMeasure);
    expect(r.level, MeasurementLevel.endToEnd);
    expect(r.cleanExit, isTrue);
    final seen = File('${p.stateDir}/fake-env.txt').readAsLinesSync();
    expect(seen.where((l) => !l.startsWith('pid=')), isEmpty,
        reason: 'no AETHER_* / *_PROXY variable reaches the probe core');
    final pid = int.parse(seen.last.substring(4));
    expect(pid, greaterThan(0));
    expect(Directory('/proc/$pid').existsSync() && Platform.isLinux, isFalse,
        reason: 'the host process is gone');
    // second run: the identity is reused, not registered again
    final r2 = await e.run(
        paths: p,
        tile: ProtocolId.wireguard,
        h2: false,
        cancel: ShadowCancel(),
        measure: traceMeasure);
    expect(r2.level, MeasurementLevel.endToEnd);
    expect(File('${p.stateDir}/registrations.log').readAsLinesSync().length, 1);
    expect(File('${p.stateDir}/gate').existsSync(), isFalse);
    expect(e.leaks, 0);
  }, skip: skip);

  test('real host: the loopback gate refuses a client without the secret',
      () async {
    final p = pathsFor('gate', 'ok');
    final r = await engine().run(
        paths: p,
        tile: ProtocolId.masque,
        h2: false,
        cancel: ShadowCancel(),
        measure: (port, creds) => traceMeasure(port, null));
    expect(r.level, MeasurementLevel.tunnelUp);
  }, skip: skip);

  test('real host: warp=off → tunnelUp; job error → protocolFailure; '
      'never serving → timeout; all stopped', () async {
    final off = await engine().run(
        paths: pathsFor('warpoff', 'warpoff'),
        tile: ProtocolId.masque,
        h2: true,
        cancel: ShadowCancel(),
        measure: traceMeasure);
    expect(off.level, MeasurementLevel.tunnelUp);
    final fail = await engine().run(
        paths: pathsFor('fail', 'fail'),
        tile: ProtocolId.masque,
        h2: false,
        cancel: ShadowCancel(),
        measure: traceMeasure);
    expect(fail.failure, FailureClass.protocolFailure);
    expect(fail.invalid, isNull);
    final none = await engine(bringUp: const Duration(seconds: 1)).run(
        paths: pathsFor('nolisten', 'nolisten'),
        tile: ProtocolId.masque,
        h2: false,
        cancel: ShadowCancel(),
        measure: traceMeasure);
    expect(none.failure, FailureClass.timeout);
    expect(none.cleanExit, isTrue);
  }, skip: skip);

  test('real host: Gool needs the inner marker; slow + cancel → invalid',
      () async {
    final g = await engine().run(
        paths: pathsFor('gool', 'gool'),
        tile: ProtocolId.gool,
        h2: false,
        cancel: ShadowCancel(),
        measure: traceMeasure);
    expect(g.level, MeasurementLevel.endToEnd);
    final outer = await engine().run(
        paths: pathsFor('goolouter', 'ok'),
        tile: ProtocolId.mim,
        h2: false,
        cancel: ShadowCancel(),
        measure: traceMeasure);
    expect(outer.level, MeasurementLevel.tunnelUp);
    final c = ShadowCancel();
    Timer(const Duration(milliseconds: 600), c.cancel);
    final slow = await engine().run(
        paths: pathsFor('slow', 'slow'),
        tile: ProtocolId.masque,
        h2: false,
        cancel: c,
        measure: traceMeasure);
    expect(slow.invalid, InvalidReason.cancelled);
  }, skip: skip);

  test('real host: missing library → host fault → INVALID', () async {
    final p = pathsFor('nolib', 'ok');
    final r = await engine().run(
        paths: ProbeEnginePaths(
            host: host, library: '${dir.path}/libfake.so', stateDir: p.stateDir),
        tile: ProtocolId.masque,
        h2: false,
        cancel: ShadowCancel(),
        measure: traceMeasure);
    expect(r.level, isNot(MeasurementLevel.notEvaluable)); // sanity: lib ok
    final bad = File('${dir.path}/not-a-lib.so')..writeAsStringSync('nope');
    final r2 = await engine().run(
        paths: ProbeEnginePaths(
            host: host, library: bad.path, stateDir: p.stateDir),
        tile: ProtocolId.masque,
        h2: false,
        cancel: ShadowCancel(),
        measure: traceMeasure);
    expect(r2.invalid, InvalidReason.pathUncertain);
    expect(r2.failure, FailureClass.none);
  }, skip: skip);

  test('real host: parent gone (stdin EOF) and lifetime cap end the process',
      () async {
    final p = pathsFor('eof', 'nolisten');
    final args = jsonEncode(ProbeEngine.argumentsFor(
        tile: ProtocolId.masque, h2: false, port: 0, stateDir: p.stateDir));
    final a = await Process.start(host, [lib, '30'],
        environment: const {}, includeParentEnvironment: false);
    a.stdin.writeln(args);
    await a.stdin.flush();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await a.stdin.close(); // the app died: EOF
    expect(await a.exitCode.timeout(const Duration(seconds: 8)), 0);
    final b = await Process.start(host, [lib, '5'],
        environment: const {}, includeParentEnvironment: false);
    b.stdin.writeln(args); // never stopped, never EOF
    final out = b.stdout.transform(utf8.decoder).join();
    expect(await b.exitCode.timeout(const Duration(seconds: 15)), 4);
    expect(await out, contains('PH deadline'));
    await b.stdin.close();
  }, skip: skip, timeout: const Timeout(Duration(seconds: 60)));
}
