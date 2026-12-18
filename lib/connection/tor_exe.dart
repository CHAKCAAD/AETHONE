/// «Tor over WARP» on Windows — the official C Tor (`tor.exe`, Tor Expert
/// Bundle) as a SEPARATE process riding the WARP leg's SOCKS listener.
///
/// WHY (owner device report): on Windows, ProtocolId.torChain stalled at
/// «Bootstrapped 15%» (right after the consensus download starts) forever,
/// while the same core on the same network bootstraps on Linux and Android.
/// On Windows the core runs IN-PROCESS as aether.dll and its embedded arti
/// dials the core's own loopback 127.0.0.1:1819 to ride WARP; something in
/// that in-process integration (one static tokio runtime inside the DLL,
/// stdio redirected into a 64 KB pipe, …) starves the directory download.
///
/// THE PATTERN (KNG7-P/Se7en-Pro ChainedEngine/TorEngine, proven on
/// Windows): the outer leg is aether as plain WARP (no `--tor`), and once
/// its SOCKS listener answers a SOCKS5 greeting and carries real traffic,
/// `tor.exe` is started with a generated torrc whose `Socks5Proxy` is that
/// listener. Progress comes from tor's own «Bootstrapped N% (tag): …»
/// notices on stdout; 100% = ready. The inner stage has a hard budget
/// (200 s) and a stall guard (no progress for 75 s → kill + one retry).
///
/// Port map stays the evidence-locked one: 1819 = WARP (aether --bind),
/// 1820 = Tor (now served by tor.exe's SocksPort), so the system proxy,
/// zeptun and the hybrid routing policy see exactly the ports they saw
/// with the in-process `--tor`.
///
/// Android and Linux are untouched: they keep the in-process `--tor`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'core_settings.dart' show CoreLogLevel, TorLogLevel;

/// The torrc inputs (pure data; [TorRc.build] renders them).
class TorExeSettings {
  const TorExeSettings({
    required this.socksPort,
    required this.upstreamSocksPort,
    required this.dataDir,
    this.geoipFile,
    this.geoip6File,
    this.exitCountry,
    this.upstreamUsername,
    this.upstreamPassword,
    this.logLevel = 'notice',
  });

  /// tor.exe's own SOCKS listener (1820 — the torChain exit port).
  final int socksPort;

  /// The WARP leg's SOCKS listener tor dials through (1819).
  final int upstreamSocksPort;

  /// Tor's DataDirectory (ASCII-safe — see [TorExe.asciiSafePath]).
  final String dataDir;

  /// The bundle's geoip / geoip6 files (null = omitted).
  final String? geoipFile;
  final String? geoip6File;

  /// ISO-3166 alpha-2 exit pin (null / invalid = any exit).
  final String? exitCountry;

  /// RFC 1929 credentials for the upstream listener (Family Shield loopback
  /// gate; null on Windows today — the gate is not armed there).
  final String? upstreamUsername;
  final String? upstreamPassword;

  /// r33 — tor's own stdout log severity: `notice` (default — bootstrap
  /// progress, warnings, errors), `info` (the user picked a debug log) or
  /// `debug` (the user picked a TRACE Tor log). See [TorExe.torrcLogLevel].
  final String logLevel;
}

/// The torrc renderer — pure and unit-tested (test/tor_exe_test.dart).
abstract final class TorRc {
  /// A torrc quoted value: tor's config parser unescapes C-style strings
  /// when a value starts with `"` (backslash and quote must be escaped), so
  /// a Windows path with spaces survives verbatim.
  static String quote(String value) =>
      '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  /// A valid two-letter exit pin, lower-cased; null otherwise.
  static String? exitCountryCode(String? code) {
    final c = code?.trim().toLowerCase();
    if (c == null || !RegExp(r'^[a-z]{2}$').hasMatch(c)) return null;
    return c;
  }

  static String build(TorExeSettings s) {
    final b = StringBuffer()
      ..writeln('# AETHONE — «Tor over WARP» (Windows, tor.exe). Generated on '
          'every connect; edits are overwritten.')
      ..writeln('SocksPort 127.0.0.1:${s.socksPort}')
      ..writeln('Socks5Proxy 127.0.0.1:${s.upstreamSocksPort}');
    final user = s.upstreamUsername;
    final pass = s.upstreamPassword;
    if (user != null && user.isNotEmpty && pass != null && pass.isNotEmpty) {
      b
        ..writeln('Socks5ProxyUsername ${quote(user)}')
        ..writeln('Socks5ProxyPassword ${quote(pass)}');
    }
    b.writeln('DataDirectory ${quote(s.dataDir)}');
    if (s.geoipFile != null) b.writeln('GeoIPFile ${quote(s.geoipFile!)}');
    if (s.geoip6File != null) b.writeln('GeoIPv6File ${quote(s.geoip6File!)}');
    b
      ..writeln('Log ${TorExe.normalizeLogLevel(s.logLevel)} stdout')
      ..writeln('ClientOnly 1')
      ..writeln('AvoidDiskWrites 1')
      // Chained over WARP: no bridges, no pluggable transports — the WARP
      // leg IS the censorship circumvention (custom bridges are ignored in
      // this mode; the adapter logs that).
      ..writeln('UseBridges 0');
    final cc = exitCountryCode(s.exitCountry);
    if (cc != null && s.geoipFile != null) {
      b
        ..writeln('ExitNodes {$cc}')
        ..writeln('StrictNodes 1')
        ..writeln('MaxCircuitDirtiness 60');
    }
    return b.toString();
  }
}

/// One parsed «Bootstrapped N% (tag): summary» notice.
class TorBootstrap {
  const TorBootstrap(this.percent, this.tag, this.summary);
  final int percent;
  final String? tag;
  final String summary;
}

abstract final class TorExe {
  /// r33 — the torrc `Log` severity for the user's log settings (owner:
  /// «تو حالت Tor over WARP لاگ فقط لاگ WARP رو نشون میده»): the default
  /// `info` app log keeps tor at `notice`; a DEBUG pick (core log level or
  /// the Tor page's own Tor log level) raises it to `info`; only an
  /// explicit TRACE Tor log level opens tor's very chatty `debug`.
  static String torrcLogLevel({
    required CoreLogLevel core,
    required TorLogLevel tor,
  }) {
    if (tor == TorLogLevel.trace) return 'debug';
    if (tor == TorLogLevel.debug ||
        core == CoreLogLevel.debug ||
        core == CoreLogLevel.trace) {
      return 'info';
    }
    // Pro mode's quieter core levels (warn / error) keep tor at notice.
    return 'notice';
  }

  /// A torrc-safe severity (anything unknown falls back to `notice`).
  static String normalizeLogLevel(String level) {
    final l = level.trim().toLowerCase();
    return const {'debug', 'info', 'notice', 'warn', 'err'}.contains(l)
        ? l
        : 'notice';
  }

  /// The EngineLogLine level of one core-log line: tor's own severity tag
  /// (`[warn]`, `[err]`, `[info]`, `[debug]`) when it carries one, else
  /// `info`.
  static String levelOf(String line) {
    if (line.contains('[err]')) return 'error';
    if (line.contains('[warn]')) return 'warn';
    if (line.contains('[debug]')) return 'debug';
    return 'info';
  }

  /// tor.exe's notice: `… [notice] Bootstrapped 15% (handshake_done): …`.
  static final RegExp _bootstrap = RegExp(
    r'Bootstrapped (\d{1,3})%(?: \(([^)]*)\))?:?\s*(.*)$',
  );

  static TorBootstrap? parseBootstrap(String line) {
    final m = _bootstrap.firstMatch(line);
    if (m == null) return null;
    final p = int.tryParse(m.group(1)!);
    if (p == null || p < 0 || p > 100) return null;
    return TorBootstrap(p, m.group(2), m.group(3)!.trim());
  }

  /// The tor.exe command line: the generated torrc plus a private (empty)
  /// defaults file, so a torrc-defaults elsewhere on the machine can never
  /// leak settings into this session.
  static List<String> commandArgs({
    required String torrcPath,
    required String defaultsPath,
  }) =>
      ['-f', torrcPath, '--defaults-torrc', defaultsPath];

  /// The Se7en-Pro readiness gate on the outer leg: a raw SOCKS5 greeting
  /// (`05 01 00`) must be answered with `05 00` (no auth). True when it is.
  static Future<bool> socks5GreetingOk(
    int port, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    Socket? socket;
    try {
      socket = await Socket.connect('127.0.0.1', port, timeout: timeout);
      socket.add(const [0x05, 0x01, 0x00]);
      final reply = <int>[];
      final done = Completer<bool>();
      late final StreamSubscription<List<int>> sub;
      sub = socket.listen(
        (data) {
          reply.addAll(data);
          if (reply.length >= 2 && !done.isCompleted) {
            done.complete(reply[0] == 0x05 && reply[1] == 0x00);
          }
        },
        onError: (_) {
          if (!done.isCompleted) done.complete(false);
        },
        onDone: () {
          if (!done.isCompleted) done.complete(false);
        },
        cancelOnError: true,
      );
      final ok = await done.future.timeout(timeout, onTimeout: () => false);
      await sub.cancel();
      return ok;
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  static bool isAscii(String s) => s.codeUnits.every((c) => c < 0x80);

  /// tor.exe opens files with the ANSI APIs: a profile path with Persian /
  /// Cyrillic / Chinese letters (common for this app's users) would not
  /// survive. Returns [path] when it is plain ASCII, else its 8.3 short
  /// form (GetShortPathNameW; the path must exist) when THAT is ASCII, else
  /// null (the caller falls back to an ASCII directory).
  static String? asciiSafePath(String path) {
    if (isAscii(path)) return path;
    if (!Platform.isWindows) return null;
    final short = debugShortPath != null
        ? debugShortPath!(path)
        : _getShortPathName(path);
    if (short != null && short.isNotEmpty && isAscii(short)) return short;
    return null;
  }

  @visibleForTesting
  static String? Function(String path)? debugShortPath;

  static String? _getShortPathName(String path) {
    try {
      final k32 = DynamicLibrary.open('kernel32.dll');
      final fn = k32.lookupFunction<
          Uint32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
          int Function(Pointer<Utf16>, Pointer<Utf16>, int)>(
        'GetShortPathNameW',
      );
      final input = path.toNativeUtf16();
      try {
        final need = fn(input, nullptr, 0);
        if (need == 0) return null;
        final out = calloc<Uint16>(need + 1).cast<Utf16>();
        try {
          final n = fn(input, out, need + 1);
          if (n == 0 || n > need) return null;
          return out.toDartString(length: n);
        } finally {
          calloc.free(out);
        }
      } finally {
        calloc.free(input);
      }
    } catch (_) {
      return null;
    }
  }
}

/// Starts the tor.exe process (test seam).
typedef TorProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments,
);

/// Supervises ONE tor.exe session: spawn, progress, stall guard + one
/// retry, budget, stop. The adapter owns it per connect walk.
class TorExeRunner {
  TorExeRunner({
    required this.executable,
    required this.arguments,
    this.log,
    TorProcessStarter? starter,
    this.stallTimeout = const Duration(seconds: 75),
    this.maxAttempts = 2,
    this.pollInterval = const Duration(milliseconds: 500),
    this.outerCheckEvery = 10,
  }) : _starter = starter ??
            ((exe, args) => Process.start(exe, args, runInShell: false));

  final String executable;
  final List<String> arguments;
  final void Function(String line)? log;
  final TorProcessStarter _starter;
  final Duration stallTimeout;
  final int maxAttempts;
  final Duration pollInterval;

  /// The outer-leg check runs every N polls (the job poll is cheap, a
  /// listener connect less so).
  final int outerCheckEvery;

  /// Inner budget (the Se7en-Pro value).
  static const Duration defaultBudget = Duration(seconds: 200);

  Process? _process;
  bool _stopping = false;
  int? _exitCode;
  int _percent = 0;
  String _lastSummary = '';
  String? _lastWarn;
  DateTime _lastProgress = DateTime.now();
  bool _ready = false;

  /// Set when tor.exe exits AFTER it was ready (the session lost its exit);
  /// the adapter's liveness polls surface it.
  String? exitFailure;

  int get percent => _percent;
  bool get ready => _ready;

  void _log(String line) => log?.call(line);

  Future<void> _spawn() async {
    _exitCode = null;
    _percent = 0;
    _lastSummary = '';
    _lastProgress = DateTime.now();
    _stopping = false;
    final p = await _starter(executable, arguments);
    _process = p;
    _log('[tor.exe] started (pid ${p.pid})');
    const decoder = Utf8Decoder(allowMalformed: true);
    p.stdout
        .transform(decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onError: (_) {});
    p.stderr
        .transform(decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onError: (_) {});
    unawaited(p.exitCode.then((code) {
      if (!identical(_process, p)) return;
      _exitCode = code;
      if (_stopping) return;
      _log('[tor.exe] exited with code $code');
      if (_ready) {
        exitFailure = 'tor.exe exited (code $code)'
            '${_lastWarn == null ? '' : ' — $_lastWarn'}';
      }
    }));
  }

  void _onLine(String raw) {
    final line = raw.trimRight();
    if (line.isEmpty) return;
    // r33 — tor's OWN output is tagged `[tor]` (the supervisor's lines stay
    // `[tor.exe] …`) so it reads apart from the WARP core's lines in the
    // shared core log.
    _log('[tor] $line');
    if (line.contains('[warn]') || line.contains('[err]')) {
      _lastWarn = line.substring(line.indexOf('['));
    }
    final b = TorExe.parseBootstrap(line);
    if (b == null) return;
    if (b.percent > _percent) {
      _percent = b.percent;
      _lastProgress = DateTime.now();
    }
    _lastSummary = b.summary;
    if (b.percent >= 100) _ready = true;
  }

  /// Runs until tor reports «Bootstrapped 100%» (returns null), or fails
  /// with an honest reason: [cancelled] (the walk was cancelled), the outer
  /// leg dropped ([outerFailure] answers non-null), tor.exe could not start
  /// or died, no progress for [stallTimeout] twice, or [budget] ran out.
  Future<String?> run({
    required bool Function() cancelled,
    required FutureOr<String?> Function() outerFailure,
    Duration budget = defaultBudget,
  }) async {
    final end = DateTime.now().add(budget);
    String? last;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (attempt > 1) {
        _log('[tor.exe] retry $attempt/$maxAttempts');
      }
      try {
        await _spawn();
      } catch (e) {
        last = 'tor.exe could not be started: $e';
        _log('[tor.exe] $last');
        return last; // a missing/blocked binary does not heal on retry
      }
      var polls = 0;
      while (true) {
        if (cancelled()) {
          await stop();
          return 'cancelled';
        }
        if (_ready) {
          _log('[tor.exe] ready — Bootstrapped 100%');
          return null;
        }
        if (++polls % outerCheckEvery == 0) {
          final outer = await outerFailure();
          if (outer != null) {
            await stop();
            return 'the WARP leg under Tor dropped: $outer';
          }
        }
        final now = DateTime.now();
        if (_exitCode != null) {
          last = 'tor.exe exited with code $_exitCode at $_percent%'
              '${_lastWarn == null ? '' : ' — $_lastWarn'}';
          break;
        }
        if (now.isAfter(end)) {
          await stop();
          return 'tor.exe did not finish bootstrapping within '
              '${_secs(budget)} (stuck at $_percent%'
              '${_lastSummary.isEmpty ? '' : ': $_lastSummary'})';
        }
        if (now.difference(_lastProgress) >= stallTimeout) {
          last = 'no Tor bootstrap progress for ${_secs(stallTimeout)} '
              '(stuck at $_percent%'
              '${_lastSummary.isEmpty ? '' : ': $_lastSummary'})';
          _log('[tor.exe] $last'
              '${attempt < maxAttempts ? ' — restarting tor.exe' : ''}');
          await stop();
          break;
        }
        await Future<void>.delayed(pollInterval);
      }
      if (DateTime.now().isAfter(end)) break;
    }
    return last ?? 'tor.exe did not bootstrap';
  }

  static String _secs(Duration d) => d.inMilliseconds < 1000
      ? '${d.inMilliseconds} ms'
      : '${d.inSeconds} s';

  /// Kills tor.exe (TerminateProcess on Windows; it has no children — no
  /// pluggable transports are configured in this mode) and waits briefly
  /// for the exit so the DataDirectory lock and port 1820 are released.
  Future<void> stop() async {
    final p = _process;
    if (p == null) return;
    _stopping = true;
    if (_exitCode == null) {
      p.kill();
      try {
        await p.exitCode.timeout(const Duration(seconds: 3));
      } catch (_) {
        // the native reaper (ReapChildCores) sweeps a straggler
      }
    }
  }
}
