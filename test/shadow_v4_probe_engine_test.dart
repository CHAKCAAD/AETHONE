// Shadow v4 — the separate-process probe engine (docs/shadow-mode.md §17).
//
// Part A drives ProbeEngine with a FAKE Process (scripted host: markers on
// stdout/stderr, a real loopback SOCKS listener from test/shadow_support).
// Part B drives the ShadowHub with that fake: opt-in, gating, rotation,
// session/network change, Windows tunnel, the active snapshot untouched.
// Part C (in shadow_v4_probe_host_test.dart) runs the REAL C host against a
// fake libaether when a C compiler is available.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aethone/connection/ahre/preflight.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/shadow/shadow_hub.dart';
import 'package:aethone/connection/shadow/shadow_probe.dart';
import 'package:aethone/connection/tunnel_probe.dart' show SocksCredentials;
import 'package:aethone/core/app_assets.dart' show ProtocolId;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shadow_support.dart';

/// One scripted host process. Modes:
///  ok | warpoff | gool (inner ready) | goolOuter (outer only) | nolisten |
///  fail (core job ends with an error) | hostfail (library missing) |
///  bindfail (listener could not bind) | deaf (ignores «stop»).
class FakeHostProcess implements Process {
  FakeHostProcess(this.mode, this.env, this.args, {this.onArgs});

  final String mode;
  final Map<String, String> env;
  final List<String> args;
  final void Function(FakeHostProcess p)? onArgs;
  static final List<FakeHostProcess> all = [];

  final _in = StreamController<List<int>>();
  final _out = StreamController<List<int>>();
  final _err = StreamController<List<int>>();
  final _exit = Completer<int>();
  late final IOSink _stdin = IOSink(_in.sink);
  FakeEngine? engine;
  int? port;
  List<String>? coreArgs;
  bool killed = false;
  bool get alive => !_exit.isCompleted;

  void _say(String l) {
    if (!_out.isClosed) _out.add(utf8.encode('$l\n'));
  }

  void _log(String l) {
    if (!_err.isClosed) _err.add(utf8.encode('$l\n'));
  }

  bool _finishing = false;
  Future<void> _finish(int code) async {
    if (_finishing) return;
    _finishing = true;
    final e = engine;
    engine = null;
    unawaited(_out.close());
    unawaited(_err.close());
    _exit.complete(code);
    await e?.close();
  }

  void start() {
    all.add(this);
    var first = true;
    _in.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) async {
      if (first) {
        first = false;
        coreArgs = (jsonDecode(line) as List).cast<String>();
        final bind = coreArgs![coreArgs!.indexOf('--bind') + 1];
        port = int.parse(bind.split(':').last);
        onArgs?.call(this);
        await _boot();
      } else if (line.trim() == 'stop' && mode != 'deaf') {
        _say('PH stopped');
        await _finish(0);
      }
    }, onDone: () async {
      if (mode != 'deaf') await _finish(0);
    });
  }

  Future<void> _boot() async {
    if (mode == 'hostfail') {
      _say('PH fail lib');
      await _finish(5);
      return;
    }
    _say('PH ready');
    _say('PH started');
    switch (mode) {
      case 'fail':
        await Future<void>.delayed(const Duration(milliseconds: 50));
        _say('PH done err');
        await _finish(3);
        return;
      case 'bindfail':
        _log('[-] bind failed');
        _say('PH done err');
        await _finish(3);
        return;
      case 'nolisten':
        return;
    }
    final e = await FakeEngine.start(port: port!);
    if (_finishing) {
      await e.close(); // stopped while booting
      return;
    }
    engine = e;
    if (mode == 'warpoff') e.warp = 'off';
    final gi = coreArgs!.indexOf('--loopback-gate');
    if (gi >= 0) {
      e.requirePassword = File(coreArgs![gi + 1]).readAsStringSync().trim();
    }
    if (mode == 'gool') _log('[+] gool ready: masque X carries wireguard Y');
    if (mode == 'goolOuter') _log('[+] establishing inner WARP tunnel');
    _log('[+] socks5 server listening on 127.0.0.1:$port');
  }

  @override
  Future<int> get exitCode => _exit.future;
  @override
  int get pid => 4242;
  @override
  IOSink get stdin => _stdin;
  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _err.stream;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    unawaited(_finish(-9));
    return true;
  }
}

class FakeLauncher {
  FakeLauncher(this.mode);
  String mode;
  int launches = 0;
  void Function(FakeHostProcess p)? onArgs;
  FakeHostProcess? last;

  Future<Process> call(
      String exe, List<String> args, Map<String, String> env) async {
    launches++;
    final p = FakeHostProcess(mode, env, args, onArgs: onArgs)..start();
    last = p;
    return p;
  }
}

/// A measurement through the probe listener the way the hub does it for one
/// destination: SOCKS → trace, attested warp=on.
Future<List<ShadowSample>> traceMeasure(int port, SocksCredentials? c) async {
  final o = await const ShadowSocksProbe().probe(
    port: port,
    destination: ShadowDestinations.cloudflareTrace,
    timeout: const Duration(seconds: 3),
    cancel: ShadowCancel(),
    credentials: c,
  );
  final v = ShadowSocksProbe.attest(o, TraceExpectation.warp);
  return [
    ShadowSample(
      routeKey: 'probe:test',
      destinationId: 'cf-trace',
      kind: MeasurementKind.experience,
      atMs: 0,
      ok: o.failure == FailureClass.none,
      failure: o.failure,
      validity: v,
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
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ProbeEnginePaths paths;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('aethone_probe_');
    final host = File('${tmp.path}/libaethoneprobe.so')..writeAsStringSync('x');
    final lib = File('${tmp.path}/libaether.so')..writeAsStringSync('x');
    paths = ProbeEnginePaths(
      host: host.path,
      library: lib.path,
      stateDir: '${tmp.path}/files/shadow/probe',
      gateSupported: true,
    );
    FakeHostProcess.all.clear();
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('A. ProbeEngine with a fake host process', () {
    test('build switches: engine on, Auto use OFF by default', () {
      expect(ProbeEngineFlags.engine, isTrue);
      expect(ProbeEngineFlags.autoFeed, isFalse);
    });

    test('environment allow-list: no AETHER_*, no *_PROXY, no log/key vars',
        () {
      final parent = {
        'PATH': '/system/bin',
        'ANDROID_ROOT': '/system',
        'AETHER_HTTP_PROXY': 'http://x',
        'AETHER_ANYTHING': '1',
        'HTTP_PROXY': 'http://p',
        'https_proxy': 'http://p',
        'ALL_PROXY': 'socks5://p',
        'RUST_LOG': 'trace',
        'SSLKEYLOGFILE': '/sdcard/keys',
        'HOME': '/data/user/0/x',
      };
      final e = ProbeEngine.environmentFor('/st', parent: parent, windows: false);
      expect(e.keys.toSet(), {'PATH', 'ANDROID_ROOT', 'TMPDIR', 'HOME'});
      expect(e['HOME'], '/st'); // the probe's own state dir, not the app's
      final w = ProbeEngine.environmentFor(r'C:\st', parent: {
        'SYSTEMROOT': r'C:\Windows',
        'Path': r'C:\x',
        'AETHER_HTTP_PROXY': 'x',
        'HTTPS_PROXY': 'y',
        'USERPROFILE': r'C:\Users\u',
      }, windows: true);
      expect(w.keys.toSet(), {'SYSTEMROOT', 'TEMP', 'TMP'});
      for (final k in [...e.keys, ...w.keys]) {
        expect(k.toUpperCase().startsWith('AETHER_'), isFalse);
        expect(k.toUpperCase().endsWith('_PROXY'), isFalse);
      }
    });

    test('core arguments: loopback ephemeral bind, own identity, no upstream',
        () {
      for (final t in ProbeTiles.warp) {
        final a = ProbeEngine.argumentsFor(
            tile: t, h2: false, port: 40123, stateDir: '/st', gateFile: '/st/g');
        expect(a[a.indexOf('--bind') + 1], '127.0.0.1:40123');
        expect(a[a.indexOf('--config') + 1],
            '/st${Platform.pathSeparator}warp.toml');
        expect(a.join(' '), isNot(contains('aether/')));
        for (final bad in ['--upstream', '--proxy', '--exit', '--routes']) {
          expect(a, isNot(contains(bad)));
        }
      }
      final g = ProbeEngine.argumentsFor(
          tile: ProtocolId.goolClassic, h2: false, port: 1, stateDir: '/s');
      expect(g, containsAllInOrder(['--protocol', 'gool', '--gool-classic']));
      final h2 = ProbeEngine.argumentsFor(
          tile: ProtocolId.masque, h2: true, port: 1, stateDir: '/s');
      expect(h2, contains('--h2'));
    });

    test('success: end to end through the probe listener, then clean stop',
        () async {
      final l = FakeLauncher('ok');
      final eng = ProbeEngine(launcher: l.call, parentEnvironment: const {
        'PATH': '/bin',
        'AETHER_HTTP_PROXY': 'http://active',
        'HTTPS_PROXY': 'x',
      });
      final r = await eng.run(
          paths: paths,
          tile: ProtocolId.wireguard,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure);
      expect(r.level, MeasurementLevel.endToEnd);
      expect(r.invalid, isNull);
      expect(r.cleanExit, isTrue);
      final p = l.last!;
      expect(p.alive, isFalse);
      expect(p.killed, isFalse);
      expect(await portOpen(p.port!), isFalse);
      expect(p.env.keys.where((k) => k.startsWith('AETHER_')), isEmpty);
      expect(p.env.keys.where((k) => k.toUpperCase().endsWith('_PROXY')),
          isEmpty);
      // the state dir is the probe's own; the gate file is gone afterwards
      expect(p.coreArgs!.join(' '), contains('shadow/probe'));
      expect(File('${paths.stateDir}/gate').existsSync(), isFalse);
      expect(eng.busy, isFalse);
    });

    test('warp=off at the exit: data moved but the attestation fails → '
        'tunnelUp, never endToEnd', () async {
      final eng = ProbeEngine(launcher: FakeLauncher('warpoff').call);
      final r = await eng.run(
          paths: paths,
          tile: ProtocolId.masque,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure);
      expect(r.level, MeasurementLevel.tunnelUp);
    });

    test('Gool / MIM: outer layer only ≠ success; inner ready → endToEnd',
        () async {
      for (final t in [ProtocolId.gool, ProtocolId.goolClassic, ProtocolId.mim]) {
        final outer = await ProbeEngine(launcher: FakeLauncher('goolOuter').call)
            .run(
                paths: paths,
                tile: t,
                h2: false,
                cancel: ShadowCancel(),
                measure: traceMeasure);
        expect(outer.level, MeasurementLevel.tunnelUp, reason: '$t outer');
        expect(outer.innerReady, isFalse);
      }
      final inner = await ProbeEngine(launcher: FakeLauncher('gool').call).run(
          paths: paths,
          tile: ProtocolId.gool,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure);
      expect(inner.level, MeasurementLevel.endToEnd);
      expect(inner.innerReady, isTrue);
    });

    test('tunnel never comes up → a route failure (timeout), process stopped',
        () async {
      final l = FakeLauncher('nolisten');
      final r = await ProbeEngine(
              launcher: l.call,
              bringUpBudget: const Duration(milliseconds: 400))
          .run(
              paths: paths,
              tile: ProtocolId.masque,
              h2: true,
              cancel: ShadowCancel(),
              measure: traceMeasure);
      expect(r.level, MeasurementLevel.notEvaluable);
      expect(r.invalid, isNull);
      expect(r.failure, FailureClass.timeout);
      expect(l.last!.alive, isFalse);
    });

    test('core job ends with an error → protocolFailure; identity back-off',
        () async {
      var now = 1000000;
      final eng = ProbeEngine(launcher: FakeLauncher('fail').call, clock: () => now);
      final r = await eng.run(
          paths: paths,
          tile: ProtocolId.wireguard,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure);
      expect(r.failure, FailureClass.protocolFailure);
      expect(r.invalid, isNull);
      // no repeated WARP registrations: blocked for 6 h, then one retry
      expect(eng.identityAllowed(paths.stateDir, ProtocolId.wireguard, false),
          isFalse);
      final again = await eng.run(
          paths: paths,
          tile: ProtocolId.wireguard,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure);
      expect(again.limit, ProbeLimit.identityPending);
      expect(eng.runs, 1);
      now += const Duration(hours: 6).inMilliseconds;
      expect(eng.identityAllowed(paths.stateDir, ProtocolId.wireguard, false),
          isTrue);
      // other protocols are not affected
      expect(eng.identityAllowed(paths.stateDir, ProtocolId.masque, false),
          isTrue);
    });

    test('host fault / listener bind failure → INVALID, never a route failure',
        () async {
      for (final m in ['hostfail', 'bindfail']) {
        final eng = ProbeEngine(launcher: FakeLauncher(m).call);
        final r = await eng.run(
            paths: paths,
            tile: ProtocolId.masque,
            h2: false,
            cancel: ShadowCancel(),
            measure: traceMeasure);
        expect(r.invalid, InvalidReason.pathUncertain, reason: m);
        expect(r.failure, FailureClass.none, reason: m);
        expect(eng.identityAllowed(paths.stateDir, ProtocolId.masque, false),
            isTrue,
            reason: '$m must not start the identity back-off');
      }
    });

    test('no free port / only the active port offered → invalid, no launch',
        () async {
      final l = FakeLauncher('ok');
      final eng = ProbeEngine(launcher: l.call)..portPicker = () async => null;
      final r = await eng.run(
          paths: paths,
          tile: ProtocolId.masque,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure);
      expect(r.invalid, InvalidReason.pathUncertain);
      eng.portPicker = () async => 1819;
      final r2 = await eng.run(
          paths: paths,
          tile: ProtocolId.masque,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure,
          avoidPorts: {1819});
      expect(r2.invalid, InvalidReason.pathUncertain);
      expect(l.launches, 0);
    });

    test('cancel mid-bring-up and mid-measure → invalid(cancelled), stopped',
        () async {
      final l = FakeLauncher('nolisten');
      final c = ShadowCancel();
      final eng = ProbeEngine(launcher: l.call);
      l.onArgs = (_) => Timer(const Duration(milliseconds: 100), c.cancel);
      final r = await eng.run(
          paths: paths,
          tile: ProtocolId.masque,
          h2: false,
          cancel: c,
          measure: traceMeasure);
      expect(r.invalid, InvalidReason.cancelled);
      expect(l.last!.alive, isFalse);

      final l2 = FakeLauncher('ok');
      final c2 = ShadowCancel();
      final r2 = await ProbeEngine(launcher: l2.call).run(
          paths: paths,
          tile: ProtocolId.masque,
          h2: false,
          cancel: c2,
          measure: (port, creds) async {
            c2.cancel();
            return traceMeasure(port, creds);
          });
      expect(l2.last!.alive, isFalse);
      expect(await portOpen(l2.last!.port!), isFalse);
      expect(r2.level == MeasurementLevel.endToEnd, isFalse,
          reason: 'a cancelled run never files a success');
    }, skip: false);

    test('a host that ignores «stop» is killed; concurrency is 1', () async {
      final l = FakeLauncher('deaf');
      final eng = ProbeEngine(
          launcher: l.call, stopGrace: const Duration(milliseconds: 200));
      final a = eng.run(
          paths: paths,
          tile: ProtocolId.masque,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final b = await eng.run(
          paths: paths,
          tile: ProtocolId.wireguard,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure);
      expect(b.limit, ProbeLimit.busy);
      final ra = await a;
      expect(l.last!.killed, isTrue);
      expect(l.last!.alive, isFalse);
      expect(ra.cleanExit, isFalse);
      expect(eng.kills, greaterThanOrEqualTo(1));
      expect(l.launches, 1);
    });

    test('repeated cycles: no leaked process or listener', () async {
      final l = FakeLauncher('ok');
      final eng = ProbeEngine(launcher: l.call);
      for (var i = 0; i < 6; i++) {
        final r = await eng.run(
            paths: paths,
            tile: ProbeTiles.warp[i % ProbeTiles.warp.length],
            h2: false,
            cancel: ShadowCancel(),
            measure: traceMeasure);
        expect(r.cleanExit, isTrue);
      }
      expect(eng.runs, 6);
      expect(eng.leaks, 0);
      expect(FakeHostProcess.all.where((p) => p.alive), isEmpty);
    });

    test('not installed → not evaluable, nothing launched', () async {
      final l = FakeLauncher('ok');
      final r = await ProbeEngine(launcher: l.call).run(
          paths: ProbeEnginePaths(
              host: '${tmp.path}/missing', library: paths.library,
              stateDir: paths.stateDir),
          tile: ProtocolId.masque,
          h2: false,
          cancel: ShadowCancel(),
          measure: traceMeasure);
      expect(r.limit, ProbeLimit.notInstalled);
      expect(l.launches, 0);
    });
  });

  group('B. ShadowHub with the probe engine', () {
    late FakeEngine active;
    late FakeEngine leg;
    late ShadowSessionSnapshot session;
    late ShadowEnvironment env;
    late ShadowHub hub;
    late FakeLauncher launcher;
    late ProbeEngine engine;
    var now = 1700000000000;

    ShadowSessionSnapshot snap(ProtocolId mode,
            {int gen = 1,
            bool android = true,
            bool windows = false,
            ConnectionMode cm = ConnectionMode.tunnel}) =>
        ShadowSessionSnapshot(
          connected: true,
          modeId: mode,
          activePort: active.port,
          portOffset: leg.port - 1819,
          connectionMode: cm,
          generation: gen,
          tunnelSession: gen,
          android: android,
          windows: windows,
        );

    setUp(() async {
      active = await FakeEngine.start();
      leg = await FakeEngine.start();
      env = const ShadowEnvironment(networkKey: 'n:home');
      session = snap(ProtocolId.masque);
      launcher = FakeLauncher('ok');
      engine = ProbeEngine(
          launcher: launcher.call,
          clock: () => now,
          bringUpBudget: const Duration(seconds: 2));
      hub = ShadowHub(
        kv: MemoryShadowKv(),
        autoSchedule: false,
        persistPrefs: false,
        clock: () => now,
        probeTimeout: const Duration(seconds: 2),
        probeEngine: engine,
        probePaths: () async => paths,
        wireProbe: ShadowWireProbe(prober: _NoProber()),
      )
        ..credentials = (() => null)
        ..bind(session: () => session, environment: () async => env);
      for (final ch in ['aethone/engine', 'aethone/protection', 'aethone/shield']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(ch), (c) async => null);
      }
      await hub.setEnabled(true);
    });

    tearDown(() async {
      hub.dispose();
      await active.close();
      await leg.close();
    });

    List<ShadowSample> probeSamples() =>
        hub.samples.where((s) => s.routeKey.startsWith('probe:warp:')).toList();

    ShadowAdvisoryEntry? whyNot() {
      for (final e in hub.advisory.entries) {
        if (e.target.route.key == 'probe:warp') return e;
      }
      return null;
    }

    test('opt-in OFF (default): no host is launched; the row says why',
        () async {
      expect(hub.probeOptIn, isFalse);
      await hub.runRoundNow();
      expect(launcher.launches, 0);
      expect(whyNot()!.target.limit, ShadowLimit.probeOptInOff);
    });

    test('opt-in ON: ONE protocol per round, end to end, beside the active '
        'engine (snapshot unchanged, probe port ≠ active ports)', () async {
      final before = jsonEncode([
        session.modeId!.name,
        session.activePort,
        session.portOffset,
        session.generation,
      ]);
      final envBefore = Map.of(Platform.environment);
      await hub.setProbeOptIn(true);
      await hub.runRoundNow();
      expect(launcher.launches, 1);
      final p = launcher.last!;
      expect(p.port, isNot(anyOf(active.port, leg.port, 1819)));
      expect(p.engine, isNull); // stopped
      expect(p.alive, isFalse);
      expect(
          jsonEncode([
            session.modeId!.name,
            session.activePort,
            session.portOffset,
            session.generation,
          ]),
          before);
      expect(Platform.environment, envBefore);
      final ps = probeSamples();
      expect(ps, isNotEmpty);
      final exp = ps.where((s) => s.kind == MeasurementKind.experience);
      expect(exp.every((s) => s.ok && s.validity.isValid), isTrue);
      // the active route itself is never a probe-engine row
      expect(ps.map((s) => s.routeKey), isNot(contains('probe:warp:masque-h3')));
      expect(hub.engineResults.values.single.level, MeasurementLevel.endToEnd);

      // not due again until the interval passed
      await hub.runRoundNow();
      expect(launcher.launches, 1);
      now += const Duration(minutes: 21).inMilliseconds;
      await hub.runRoundNow();
      expect(launcher.launches, 2);
      // rotation: a different protocol the second time
      expect(hub.engineResults.length, 2);
    });

    test('battery saver / metered / background / power unknown: no launch',
        () async {
      await hub.setProbeOptIn(true);
      for (final e in const [
        ShadowEnvironment(networkKey: 'n:home', metered: true),
        ShadowEnvironment(networkKey: 'n:home', batterySaver: true),
        ShadowEnvironment(networkKey: 'n:home', foreground: false),
        ShadowEnvironment(networkKey: 'n:home', powerKnown: false),
      ]) {
        env = e;
        now += const Duration(hours: 1).inMilliseconds;
        await hub.runRoundNow();
      }
      expect(launcher.launches, 0);
    });

    test('Windows: tunnel mode → not evaluable; proxy mode → measured',
        () async {
      await hub.setProbeOptIn(true);
      session = snap(ProtocolId.masque, android: false, windows: true);
      hub.onSessionChanged();
      await hub.runRoundNow();
      expect(launcher.launches, 0);
      expect(whyNot()!.target.limit, ShadowLimit.platformPath);
      expect(whyNot()!.target.category, ShadowCategory.notEvaluable);
      session = snap(ProtocolId.masque,
          android: false, windows: true, cm: ConnectionMode.proxy, gen: 2);
      hub.onSessionChanged();
      now += const Duration(hours: 1).inMilliseconds;
      await hub.runRoundNow();
      expect(launcher.launches, 1);
    });

    test('session change mid-run → the run is INVALID, the host is stopped',
        () async {
      await hub.setProbeOptIn(true);
      launcher.onArgs = (_) {
        session = snap(ProtocolId.masque, gen: 2);
        hub.onSessionChanged();
      };
      await hub.runRoundNow();
      expect(launcher.launches, 1);
      expect(launcher.last!.alive, isFalse);
      expect(probeSamples().where((s) => s.validity.isValid && !s.ok), isEmpty);
      expect(probeSamples().where((s) => s.validity.isValid), isEmpty);
    });

    test('network change mid-run → invalid, not a failure', () async {
      await hub.setProbeOptIn(true);
      launcher.mode = 'nolisten';
      launcher.onArgs = (_) {
        env = const ShadowEnvironment(networkKey: 'n:cafe');
      };
      await hub.runRoundNow();
      expect(launcher.launches, 1);
      final ps = probeSamples();
      expect(ps.where((s) => s.validity.isValid), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('Shadow OFF / opt-in OFF stop a running host at once', () async {
      await hub.setProbeOptIn(true);
      launcher.mode = 'nolisten';
      final round = hub.runRoundNow();
      while (launcher.last?.port == null) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await hub.setProbeOptIn(false);
      await round;
      expect(launcher.last!.alive, isFalse);
      expect(probeSamples().where((s) => s.validity.isValid), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('the recommender never proposes a switch from a probe-engine row',
        () async {
      await hub.setProbeOptIn(true);
      for (var i = 0; i < 4; i++) {
        now += const Duration(minutes: 21).inMilliseconds;
        await hub.runRoundNow();
      }
      for (final r in hub.advisory.entries) {
        if (r.target.viaProbeEngine) {
          expect(r.target.ceiling, MeasurementLevel.endToEnd);
        }
      }
      final rec = hub.advisory.recommendation;
      expect(rec?.routeKey.startsWith('probe:') ?? false, isFalse);
    });
  });
}

class _NoProber implements PreflightProber {
  @override
  Future<PreflightProbeResult> probe(
          PreflightTarget t, Duration timeout, bool Function() cancelled) async =>
      PreflightProbeResult(t.kind, ProbeVerdict.reachable, 20);
}
