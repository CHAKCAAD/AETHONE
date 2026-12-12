// Windows «Tor over WARP» — the Se7en-Pro pattern (lib/connection/tor_exe.dart):
// aether runs the WARP leg only, the official tor.exe rides its SOCKS port.
//  * the torrc builder output is pinned;
//  * the bootstrap-notice parser;
//  * the SOCKS5 greeting gate on the outer leg;
//  * the supervisor: ready at 100%, stall guard → one restart → fail,
//    outer-leg drop aborts, exit after ready is surfaced;
//  * Windows-only arg shaping: Android/Linux keep the in-process `--tor`.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/tor_exe.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTor implements Process {
  final StreamController<List<int>> _out = StreamController<List<int>>();
  final StreamController<List<int>> _err = StreamController<List<int>>();
  final Completer<int> _exit = Completer<int>();
  bool killed = false;

  void emit(String line) => _out.add(utf8.encode('$line\n'));
  void exit(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _err.stream;
  @override
  IOSink get stdin => IOSink(StreamController<List<int>>().sink);
  @override
  int get pid => 7;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    exit(-1);
    return true;
  }
}

void main() {
  group('TorRc.build — the generated torrc (pinned)', () {
    test('chained over WARP, Windows paths with spaces quoted', () {
      final rc = TorRc.build(const TorExeSettings(
        socksPort: 1820,
        upstreamSocksPort: 1819,
        dataDir: r'C:\Users\Some User\AppData\Roaming\aethone\aether\tor-exe',
        geoipFile: r'C:\Program Files\AETHONE\tor\geoip',
        geoip6File: r'C:\Program Files\AETHONE\tor\geoip6',
      ));
      expect(
        rc,
        '# AETHONE — «Tor over WARP» (Windows, tor.exe). Generated on every '
        'connect; edits are overwritten.\n'
        'SocksPort 127.0.0.1:1820\n'
        'Socks5Proxy 127.0.0.1:1819\n'
        r'DataDirectory "C:\\Users\\Some User\\AppData\\Roaming\\aethone\\aether\\tor-exe"'
        '\n'
        r'GeoIPFile "C:\\Program Files\\AETHONE\\tor\\geoip"'
        '\n'
        r'GeoIPv6File "C:\\Program Files\\AETHONE\\tor\\geoip6"'
        '\n'
        'Log notice stdout\n'
        'ClientOnly 1\n'
        'AvoidDiskWrites 1\n'
        'UseBridges 0\n',
      );
    });

    test('an exit country pins ExitNodes + StrictNodes + MaxCircuitDirtiness',
        () {
      final rc = TorRc.build(const TorExeSettings(
        socksPort: 1820,
        upstreamSocksPort: 1819,
        dataDir: r'C:\d',
        geoipFile: r'C:\g',
        exitCountry: 'DE',
      ));
      expect(rc, endsWith(
        'UseBridges 0\nExitNodes {de}\nStrictNodes 1\nMaxCircuitDirtiness 60\n',
      ));
    });

    test('no exit pin without GeoIP data, nor for an invalid code', () {
      expect(
        TorRc.build(const TorExeSettings(
          socksPort: 1820,
          upstreamSocksPort: 1819,
          dataDir: r'C:\d',
          exitCountry: 'de',
        )),
        isNot(contains('ExitNodes')),
      );
      for (final bad in ['auto', 'D', 'd3', '', 'deu']) {
        expect(TorRc.exitCountryCode(bad), isNull, reason: bad);
      }
    });

    test('loopback-gate credentials, when armed, ride Socks5Proxy auth', () {
      final rc = TorRc.build(const TorExeSettings(
        socksPort: 1820,
        upstreamSocksPort: 1819,
        dataDir: r'C:\d',
        upstreamUsername: 'aethone',
        upstreamPassword: r'se"cr\et',
      ));
      expect(rc, contains('Socks5ProxyUsername "aethone"\n'));
      expect(rc, contains(r'Socks5ProxyPassword "se\"cr\\et"' '\n'));
    });

    test('command line: the torrc plus a private empty defaults file', () {
      expect(
        TorExe.commandArgs(torrcPath: r'C:\d\torrc', defaultsPath: r'C:\d\x'),
        ['-f', r'C:\d\torrc', '--defaults-torrc', r'C:\d\x'],
      );
    });
  });

  group('TorExe.parseBootstrap', () {
    test('reads tor 0.4.x notices', () {
      final b = TorExe.parseBootstrap(
        'Dec 12 10:00:01.000 [notice] Bootstrapped 15% (handshake_done): '
        'Handshake with a relay done',
      )!;
      expect(b.percent, 15);
      expect(b.tag, 'handshake_done');
      expect(b.summary, 'Handshake with a relay done');
      expect(
        TorExe.parseBootstrap('[notice] Bootstrapped 100% (done): Done')!
            .percent,
        100,
      );
      expect(TorExe.parseBootstrap('[notice] Opening Socks listener'), isNull);
    });
  });

  group('TorExe.asciiSafePath', () {
    tearDown(() => TorExe.debugShortPath = null);
    test('ASCII stays verbatim; non-ASCII needs an ASCII 8.3 alias', () {
      expect(TorExe.asciiSafePath(r'C:\Users\Ali\x'), r'C:\Users\Ali\x');
      if (!Platform.isWindows) {
        // the alias lookup is Windows-only
        expect(TorExe.asciiSafePath(r'C:\Users\علی\x'), isNull);
      }
    });
  });

  group('TorExe.socks5GreetingOk — the outer-leg gate', () {
    test('05 01 00 answered 05 00 passes; 05 FF / closed fails', () async {
      Future<ServerSocket> server(List<int> reply) async {
        final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        s.listen((c) {
          c.listen((data) {
            expect(data, [0x05, 0x01, 0x00]);
            c.add(reply);
          }, onError: (_) {});
        });
        return s;
      }

      final ok = await server([0x05, 0x00]);
      final refused = await server([0x05, 0xff]);
      try {
        expect(await TorExe.socks5GreetingOk(ok.port), isTrue);
        expect(await TorExe.socks5GreetingOk(refused.port), isFalse);
        final dead = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = dead.port;
        await dead.close();
        expect(await TorExe.socks5GreetingOk(port), isFalse);
      } finally {
        await ok.close();
        await refused.close();
      }
    });
  });

  group('TorExeRunner — budget, stall guard, outer drop', () {
    TorExeRunner runner(
      List<_FakeTor> spawned,
      void Function(_FakeTor p) script, {
      Duration stall = const Duration(milliseconds: 300),
      List<String>? log,
    }) =>
        TorExeRunner(
          executable: 'tor.exe',
          arguments: const ['-f', 'torrc'],
          log: log?.add,
          stallTimeout: stall,
          pollInterval: const Duration(milliseconds: 20),
          outerCheckEvery: 2,
          starter: (exe, args) async {
            final p = _FakeTor();
            spawned.add(p);
            script(p);
            return p;
          },
        );

    test('ready at «Bootstrapped 100%»; progress lands in the log', () async {
      final spawned = <_FakeTor>[];
      final log = <String>[];
      final r = runner(spawned, (p) {
        p.emit('[notice] Bootstrapped 15% (handshake_done): Handshake');
        Timer(const Duration(milliseconds: 100),
            () => p.emit('[notice] Bootstrapped 100% (done): Done'));
      }, log: log);
      final failure = await r.run(
        cancelled: () => false,
        outerFailure: () => null,
        budget: const Duration(seconds: 5),
      );
      expect(failure, isNull);
      expect(r.ready, isTrue);
      expect(spawned, hasLength(1));
      expect(log, contains(contains('Bootstrapped 15%')));
      // an exit after ready is surfaced for the session's liveness polls.
      spawned.single.exit(1);
      await Future<void>.delayed(Duration.zero);
      expect(r.exitFailure, contains('code 1'));
      // …but not after an intentional stop.
    });

    test('stall at 15% → kill + one restart → honest failure', () async {
      final spawned = <_FakeTor>[];
      final r = runner(spawned, (p) {
        p.emit('[notice] Bootstrapped 15% (handshake_done): Handshake');
      });
      final failure = await r.run(
        cancelled: () => false,
        outerFailure: () => null,
        budget: const Duration(seconds: 5),
      );
      expect(failure, contains('no Tor bootstrap progress'));
      expect(failure, contains('stuck at 15%'));
      expect(spawned, hasLength(2));
      expect(spawned.every((p) => p.killed), isTrue);
    });

    test('the 200 s-style budget ends a slow-but-moving bootstrap', () async {
      final spawned = <_FakeTor>[];
      final r = runner(spawned, (p) {
        var pct = 5;
        Timer.periodic(const Duration(milliseconds: 50), (t) {
          if (p.killed || pct >= 95) return t.cancel();
          p.emit('[notice] Bootstrapped $pct% (loading): Loading');
          pct += 5;
        });
      }, stall: const Duration(seconds: 5));
      final failure = await r.run(
        cancelled: () => false,
        outerFailure: () => null,
        budget: const Duration(milliseconds: 400),
      );
      expect(failure, contains('did not finish bootstrapping within'));
      expect(spawned.single.killed, isTrue);
    });

    test('the outer WARP leg dropping aborts at once', () async {
      final spawned = <_FakeTor>[];
      final r = runner(spawned, (p) {
        p.emit('[notice] Bootstrapped 10% (conn_done): Connected');
      }, stall: const Duration(seconds: 5));
      final failure = await r.run(
        cancelled: () => false,
        outerFailure: () async => 'the core exited',
        budget: const Duration(seconds: 5),
      );
      expect(failure, 'the WARP leg under Tor dropped: the core exited');
      expect(spawned.single.killed, isTrue);
    });

    test('a cancelled walk stops tor.exe', () async {
      final spawned = <_FakeTor>[];
      var cancel = false;
      final r = runner(spawned, (p) {}, stall: const Duration(seconds: 5));
      Timer(const Duration(milliseconds: 60), () => cancel = true);
      final failure = await r.run(
        cancelled: () => cancel,
        outerFailure: () => null,
        budget: const Duration(seconds: 5),
      );
      expect(failure, 'cancelled');
      expect(spawned.single.killed, isTrue);
      await r.stop(); // idempotent
    });
  });

  group('Windows-only arg shaping (Android/Linux unchanged)', () {
    test('usesExternalTor: Windows + torChain only', () {
      expect(
        AetherArguments.usesExternalTor(
            windows: true, overlay: ProtocolId.torChain),
        isTrue,
      );
      for (final o in <ProtocolId?>[
        null,
        ProtocolId.torReverse,
        ProtocolId.torOnly,
        ProtocolId.psiphonChain,
      ]) {
        expect(AetherArguments.usesExternalTor(windows: true, overlay: o),
            isFalse,
            reason: '$o');
      }
      expect(
        AetherArguments.usesExternalTor(
            windows: false, overlay: ProtocolId.torChain),
        isFalse,
      );
    });

    test('externalTor drops --tor, the PT/state args and bridge args only',
        () {
      List<String> build({required bool external}) => AetherArguments.build(
            protocol: ProtocolId.wireguard,
            chain: ProtocolId.torChain,
            core: CoreSettings(
              torBridges: TorBridgePolicy.custom,
              torBridgeLines: 'obfs4 192.0.2.1:443 FP cert=x iat-mode=0',
            ),
            filesDir: r'C:\data',
            nativeLibraryDir: r'C:\app',
            lyrebirdPath: r'C:\app\lyrebird.exe',
            externalTor: external,
          );
      final inProcess = build(external: false);
      final external = build(external: true);
      expect(inProcess, contains('--tor'));
      expect(inProcess, contains('--tor-bridge'));
      for (final a in ['--tor', '--tor-pt', '--tor-dir', '--tor-bridge']) {
        expect(external, isNot(contains(a)), reason: a);
      }
      // everything else is the same WARP leg, in the same order.
      final strip = <String>[];
      for (var i = 0; i < inProcess.length; i++) {
        final a = inProcess[i];
        if (a == '--tor') continue;
        if (a == '--tor-pt' || a == '--tor-dir' || a == '--tor-bridge') {
          i++;
          continue;
        }
        strip.add(a);
      }
      expect(external, strip);
      expect(external, containsAllInOrder(['--bind', '127.0.0.1:1819']));
      expect(external, containsAllInOrder(['--protocol', 'wg']));
    });

    test('the flag is inert for every other family member', () {
      for (final chain in [
        ProtocolId.torReverse,
        ProtocolId.torOnly,
        ProtocolId.psiphonChain,
      ]) {
        List<String> b(bool e) => AetherArguments.build(
              protocol: ProtocolId.wireguard,
              chain: chain,
              filesDir: '/f',
              nativeLibraryDir: '/l',
              externalTor: e,
            );
        expect(b(true), b(false), reason: '$chain');
      }
    });
  });

  group('packaging + native reaper carry tor.exe', () {
    test('windows-installer.yml pins the bundle version and sha256', () {
      final wf = File('.github/workflows/windows-installer.yml')
          .readAsStringSync();
      expect(wf, contains('TOR_EB_VERSION: "16.0.4"'));
      expect(wf, contains(
        'TOR_EB_SHA256: '
        'a604c095282582fb7a466a47c945715f0ea148cbe8bbfe71a070970c702dbbd9',
      ));
      expect(wf, contains(r'"$actual" != "$TOR_EB_SHA256"'));
      expect(wf, contains(r'cp tor-out/tor/tor.exe "$B/tor.exe"'));
      expect(wf, contains('audit "tor.exe"'));
    });

    test('ReapChildCores and the paths answer know tor.exe', () {
      final cpp = File('desktop_shared/desktop_engine.cpp').readAsStringSync();
      expect(cpp, contains(r'cached.torBin = cached.exeDir + "\\tor.exe";'));
      expect(cpp, contains('L"tor.exe"'));
      expect(cpp, contains('Utf8ToWide(p.torBin)'));
      final ch =
          File('windows/runner/engine_channel_windows.cpp').readAsStringSync();
      expect(ch, contains('SetStr(out, "torPath", p.torBin);'));
      expect(ch, contains('name == "appendCoreLog"'));
    });
  });
}
