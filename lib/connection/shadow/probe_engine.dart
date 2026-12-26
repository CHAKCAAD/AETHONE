/// Shadow v4 — the SEPARATE-PROCESS probe engine (docs/shadow-mode.md §17).
///
/// WHY a separate process (audit §17.2, verified at the pinned core
/// Aether v2.5.0 @88393a60 + the AETHONE patch line): the core keeps
/// process-global state a second in-process instance would clobber.
/// `lib.rs run_with` calls `settings::fresh()` — it CLEARS the global
/// settings table when a run starts and again when it ends (Drop) — and
/// `sni::forget()`, `opener::forget()`, `handoff::forget()`, `egress::init()`,
/// `stats::init()`, installs the panic hook and the global logger; `api.rs
/// connect` writes AETHER_HTTP_PROXY into the same table; the FFI keeps one
/// tokio runtime and one job/identity registry per process; ~40 statics
/// (socks GATEWAY_PROXY/ROUTES, tls SESSION_ECH, upstream DETOURS, the
/// loopback gate's NEED_SECRET/DECLARED, ...) are process-wide. A probe core
/// in the app's process would reset the ACTIVE core's configuration.
///
/// So the probe core runs in its own OS process: the tiny host
/// (native/probe_host/aethone_probe_host.c) loads the SAME core library the
/// app ships and runs ONE core job. The OS gives it fresh copies of every
/// global above. What is still shared — and how each is separated:
///  * environment: the host starts with an ALLOW-LISTED environment
///    (no AETHER_*, no *_PROXY, no RUST_LOG/SSLKEYLOGFILE) — [environmentFor];
///  * files: its own state dir `<filesDir>/shadow/probe/` (its own WARP
///    identity `warp.toml` + lastconn files); never `<filesDir>/aether/`;
///  * listener: 127.0.0.1 only, an ephemeral port picked per run (no fixed
///    shared port), RFC 1929 secret on Android (its own loopback gate file);
///  * network path: Android — the app uid is outside its own VpnService, the
///    child shares the uid → physical network (the same proof the wire check
///    uses); Windows — only in PROXY mode (no TUN); tunnel mode is NOT
///    EVALUABLE (zeptun's TUN catches every process, the bypass relay is
///    TCP-only, the path cannot be proven per socket);
///  * CPU/RAM/battery: one probe engine at a time, bounded lifetime, killed
///    on session change / Shadow off / app exit.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../../core/app_assets.dart' show ProtocolId;
import '../tunnel_probe.dart' show SocksCredentials;
import 'shadow_model.dart';
import 'shadow_probe.dart' show ShadowCancel;
import 'shadow_release.dart';

/// Build-time kill switches (docs §17.7).
abstract final class ProbeEngineFlags {
  /// The probe engine itself. Off: every probe-engine row is «not
  /// evaluable — needs an isolated probe engine» exactly as in v3.
  static const bool engine =
      bool.fromEnvironment('AETHONE_SHADOW_PROBE_ENGINE', defaultValue: true);

  /// Probe-engine evidence reaching Auto (IAPE/AHRE). Default OFF until the
  /// separate engine is validated on hardware: its WARP identity and edge
  /// differ from the active one, so a per-route result transfers only
  /// partly (docs §17.8, simulator test).
  static const bool autoFeed =
      bool.fromEnvironment('AETHONE_SHADOW_PROBE_AUTO', defaultValue: false);
}

/// Where the host, the core library and the private state live.
class ProbeEnginePaths {
  const ProbeEnginePaths({
    required this.host,
    required this.library,
    required this.stateDir,
    this.gateSupported = false,
  });

  final String host;
  final String library;
  final String stateDir;

  /// The core's loopback accept gate works on Linux/Android only (the
  /// pinned gate has no fd walk on Windows: it would refuse everyone).
  final bool gateSupported;

  static String _join(String a, String b) => '$a${Platform.pathSeparator}$b';

  /// Resolves the paths from the existing `paths` platform call. Null when
  /// this platform ships no probe host (Linux desktop, tests).
  static Future<ProbeEnginePaths?> resolve() async {
    if (!(Platform.isAndroid || Platform.isWindows)) return null;
    try {
      final raw = await const MethodChannel('aethone/engine')
          .invokeMethod<Map<Object?, Object?>>('paths')
          .timeout(const Duration(seconds: 2));
      final files = raw?['filesDir'];
      final libs = raw?['nativeLibraryDir'];
      if (files is! String || libs is! String || files.isEmpty || libs.isEmpty) {
        return null;
      }
      final state = _join(_join(files, 'shadow'), 'probe');
      return Platform.isAndroid
          ? ProbeEnginePaths(
              host: _join(libs, 'libaethoneprobe.so'),
              library: _join(libs, 'libaether.so'),
              stateDir: state,
              gateSupported: true,
            )
          : ProbeEnginePaths(
              host: _join(libs, 'aethone_probe_host.exe'),
              library: _join(libs, 'aether.dll'),
              stateDir: state,
            );
    } catch (_) {
      return null;
    }
  }

  bool get installed =>
      File(host).existsSync() && File(library).existsSync();
}

/// Starts the host. Test seam; the default never inherits the parent env.
typedef ProbeLauncher = Future<Process> Function(
    String executable, List<String> arguments, Map<String, String> environment);

Future<Process> _defaultLauncher(
        String exe, List<String> args, Map<String, String> env) =>
    Process.start(exe, args,
        environment: env, includeParentEnvironment: false, runInShell: false);

/// The protocols the probe engine can bring up (the WARP family).
abstract final class ProbeTiles {
  static const List<ProtocolId> warp = [
    ProtocolId.masque,
    ProtocolId.wireguard,
    ProtocolId.gool,
    ProtocolId.goolClassic,
    ProtocolId.mim,
  ];

  /// Two-layer modes: a result counts as end to end only when BOTH layers
  /// came up (the core serves the main listener from the inner stack only
  /// — modes/gool.rs, modes/mim.rs — and the run must see that marker).
  static bool twoLayer(ProtocolId p) =>
      p == ProtocolId.gool || p == ProtocolId.goolClassic || p == ProtocolId.mim;
}

/// What one probe-engine run established.
class ProbeRunResult {
  const ProbeRunResult({
    required this.level,
    this.samples = const [],
    this.bringUpMs,
    this.limit,
    this.invalid,
    this.failure = FailureClass.none,
    this.innerReady = false,
    this.cleanExit = true,
    this.bytesEstimate = 0,
  });

  final MeasurementLevel level;

  /// The data-path samples (experience / pathQuality / ...) when the
  /// tunnel came up and the measurement ran; empty otherwise.
  final List<ShadowSample> samples;
  final int? bringUpMs;

  /// Why the run did not happen (not evaluable).
  final ProbeLimit? limit;

  /// Why the run's result may not be attributed (probe-side faults, a
  /// cancel): an INVALID run, never a route failure.
  final InvalidReason? invalid;

  /// The route-side failure class when the tunnel did not come up.
  final FailureClass failure;
  final bool innerReady;

  /// The host exited by itself after «stop» (false = it had to be killed
  /// or its listener stayed open: reported by the self-test).
  final bool cleanExit;
  final int bytesEstimate;
}

/// Why the probe engine is not evaluable right now (shown verbatim).
enum ProbeLimit {
  killSwitch,
  optInOff,
  notInstalled,
  platformUnsupported,
  physicalPathNotProvable,
  resourcePolicy,
  identityPending,
  busy,
  notDue,
}

/// One bring-up of a WARP-family protocol in the separate process, plus the
/// caller's data measurement through it. Concurrency 1 process-wide.
class ProbeEngine {
  ProbeEngine({
    this.launcher = _defaultLauncher,
    int Function()? clock,
    this.bringUpBudget = const Duration(seconds: 40),
    this.lifetimeCap = const Duration(seconds: 90),
    this.stopGrace = const Duration(seconds: 3),
    this.registrationBackoff = const Duration(hours: 6),
    math.Random? random,
    this.parentEnvironment,
    this.released = true,
  })  : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _rnd = random ?? math.Random.secure();

  final ProbeLauncher launcher;
  final int Function() _clock;
  final Duration bringUpBudget;
  final Duration lifetimeCap;
  final Duration stopGrace;

  /// A protocol whose probe identity was never confirmed is retried at most
  /// once per this window (no repeated WARP registrations).
  final Duration registrationBackoff;
  final math.Random _rnd;

  /// Test seam: the environment the allow-list filters (default: this
  /// process's own). Never passed through as a whole.
  final Map<String, String>? parentEnvironment;

  /// The app's engine. Gated by [ShadowRelease.enabled] (default OFF): in
  /// a normal build the probe host is never launched.
  static final ProbeEngine instance =
      ProbeEngine(released: ShadowRelease.enabled);

  /// False: Shadow is withdrawn from this build — [run] never launches the
  /// host (shadow_release.dart). Test engines default to true.
  final bool released;

  Process? _proc;
  bool _busy = false;
  int runs = 0;
  int kills = 0;
  int leaks = 0;

  bool get busy => _busy;

  /// Stops a running host NOW (Shadow off, app exit). Idempotent.
  ///
  /// Returns false when the host had to be killed (it did not exit by
  /// itself within [stopGrace] after «stop» + stdin EOF).
  Future<bool> shutdown() async {
    final p = _proc;
    if (p == null) return true;
    _proc = null;
    try {
      p.stdin.writeln('stop');
    } catch (_) {}
    try {
      await p.stdin.close().timeout(stopGrace);
    } catch (_) {}
    try {
      await p.exitCode.timeout(stopGrace);
      return true;
    } catch (_) {
      p.kill(ProcessSignal.sigkill);
      kills++;
      return false;
    }
  }

  /// The allow-listed environment of the host (nothing else crosses).
  static Map<String, String> environmentFor(
    String stateDir, {
    Map<String, String>? parent,
    bool? windows,
  }) {
    final src = parent ?? Platform.environment;
    final win = windows ?? Platform.isWindows;
    const keepWin = {'SystemRoot', 'windir', 'SystemDrive', 'NUMBER_OF_PROCESSORS'};
    const keepPosix = {
      'ANDROID_ROOT',
      'ANDROID_DATA',
      'ANDROID_ART_ROOT',
      'ANDROID_I18N_ROOT',
      'ANDROID_TZDATA_ROOT',
      'PATH',
    };
    final keep = win ? keepWin : keepPosix;
    final out = <String, String>{};
    src.forEach((k, v) {
      // Windows env names are case-insensitive.
      final hit = win
          ? keep.any((x) => x.toLowerCase() == k.toLowerCase())
          : keep.contains(k);
      if (hit) out[k] = v;
    });
    final tmp = '$stateDir${Platform.pathSeparator}tmp';
    if (win) {
      out['TEMP'] = tmp;
      out['TMP'] = tmp;
    } else {
      out['TMPDIR'] = tmp;
      out['HOME'] = stateDir;
    }
    return out;
  }

  /// The core arguments of one probe run (non-interactive, no exit pin,
  /// no upstream, no route lists, the probe's own identity and listener).
  static List<String> argumentsFor({
    required ProtocolId tile,
    required bool h2,
    required int port,
    required String stateDir,
    String? gateFile,
  }) {
    final sep = Platform.pathSeparator;
    final args = <String>[
      '--bind', '127.0.0.1:$port',
      '--config', '$stateDir${sep}warp.toml',
      '--log-level', 'info',
      '--scan', 'turbo',
      '--quick-reconnect',
      '-4',
      ...switch (tile) {
        ProtocolId.wireguard => const ['--protocol', 'wg'],
        ProtocolId.gool => const ['--protocol', 'gool'],
        ProtocolId.goolClassic => const ['--protocol', 'gool', '--gool-classic'],
        ProtocolId.mim => const ['--protocol', 'mim'],
        _ => const ['--protocol', 'masque'],
      },
      h2 ? '--h2' : '--h3',
    ];
    if (gateFile != null) args.addAll(['--loopback-gate', gateFile]);
    return args;
  }

  /// The RFC 1929 user the pinned loopback gate expects (loopback_gate.rs).
  static const String gateUser = 'aethone';

  static String _key(ProtocolId tile, bool h2) =>
      '${tile.name}${tile == ProtocolId.masque && h2 ? '-h2' : ''}';

  /// Brings [tile] up in the separate process, runs [measure] through its
  /// listener once it serves, stops it. Never throws.
  Future<ProbeRunResult> run({
    required ProbeEnginePaths paths,
    required ProtocolId tile,
    required bool h2,
    required ShadowCancel cancel,
    required Future<List<ShadowSample>> Function(
            int port, SocksCredentials? credentials)
        measure,
    Set<int> avoidPorts = const {},
  }) async {
    if (!ProbeEngineFlags.engine || !released) {
      return const ProbeRunResult(
          level: MeasurementLevel.notEvaluable, limit: ProbeLimit.killSwitch);
    }
    if (_busy) {
      return const ProbeRunResult(
          level: MeasurementLevel.notEvaluable, limit: ProbeLimit.busy);
    }
    _busy = true;
    try {
      return await _run(paths, tile, h2, cancel, measure, avoidPorts);
    } catch (_) {
      return const ProbeRunResult(
          level: MeasurementLevel.notEvaluable,
          invalid: InvalidReason.pathUncertain);
    } finally {
      await shutdown();
      _busy = false;
    }
  }

  // ---------------------------------------------------------- identity

  File _registry(String dir) =>
      File('$dir${Platform.pathSeparator}probe-identity.json');

  Map<String, Object?> _readRegistry(String dir) {
    try {
      final v = jsonDecode(_registry(dir).readAsStringSync());
      return v is Map<String, Object?> ? v : <String, Object?>{};
    } catch (_) {
      return <String, Object?>{};
    }
  }

  void _writeRegistry(String dir, Map<String, Object?> m) {
    try {
      final f = _registry(dir);
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(m), flush: true);
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  /// Whether [tile]'s probe identity may be used/created now: once
  /// confirmed (a run reached the serving marker) always; otherwise at
  /// most one attempt per [registrationBackoff].
  bool identityAllowed(String dir, ProtocolId tile, bool h2) {
    final m = _readRegistry(dir);
    final e = m[_key(tile, h2)];
    if (e is! Map) return true;
    if (e['ok'] == true) return true;
    final at = e['at'];
    if (at is! num) return true;
    final age = _clock() - at.toInt();
    return age < 0 || age >= registrationBackoff.inMilliseconds;
  }

  void _noteIdentity(String dir, ProtocolId tile, bool h2, {required bool ok}) {
    final m = _readRegistry(dir);
    final prev = m[_key(tile, h2)];
    final wasOk = prev is Map && prev['ok'] == true;
    m[_key(tile, h2)] = {'at': _clock(), 'ok': ok || wasOk};
    _writeRegistry(dir, m);
  }

  // --------------------------------------------------------------- run

  /// Test seam: the port picker (default: an OS-assigned loopback port).
  Future<int?> Function()? portPicker;

  Future<int?> _freePort() async {
    final pick = portPicker;
    if (pick != null) return pick();
    try {
      final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final p = s.port;
      await s.close();
      return p;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _portOpen(int port) async {
    try {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, port,
          timeout: const Duration(milliseconds: 300));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  String _secret() {
    final b = List<int>.generate(32, (_) => _rnd.nextInt(256));
    return b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<ProbeRunResult> _run(
    ProbeEnginePaths paths,
    ProtocolId tile,
    bool h2,
    ShadowCancel cancel,
    Future<List<ShadowSample>> Function(int, SocksCredentials?) measure,
    Set<int> avoidPorts,
  ) async {
    if (!paths.installed) {
      return const ProbeRunResult(
          level: MeasurementLevel.notEvaluable, limit: ProbeLimit.notInstalled);
    }
    final dir = Directory(paths.stateDir);
    try {
      Directory('${dir.path}${Platform.pathSeparator}tmp')
          .createSync(recursive: true);
    } catch (_) {
      return const ProbeRunResult(
          level: MeasurementLevel.notEvaluable, limit: ProbeLimit.notInstalled);
    }
    if (!identityAllowed(dir.path, tile, h2)) {
      return const ProbeRunResult(
          level: MeasurementLevel.notEvaluable,
          limit: ProbeLimit.identityPending);
    }
    // Ephemeral loopback port, never one of the active session's listeners
    // (no loop: the probe never measures through the active engine).
    var port = await _freePort();
    if (port != null && avoidPorts.contains(port)) port = await _freePort();
    if (port != null && avoidPorts.contains(port)) port = null;
    if (port == null || cancel.isCancelled) {
      return ProbeRunResult(
          level: MeasurementLevel.notEvaluable,
          invalid: cancel.isCancelled
              ? InvalidReason.cancelled
              : InvalidReason.pathUncertain);
    }
    SocksCredentials? creds;
    String? gateFile;
    if (paths.gateSupported) {
      final secret = _secret();
      gateFile = '${dir.path}${Platform.pathSeparator}gate';
      try {
        File(gateFile).writeAsStringSync(secret, flush: true);
        creds = SocksCredentials(gateUser, secret);
      } catch (_) {
        gateFile = null;
      }
    }
    final args = argumentsFor(
        tile: tile, h2: h2, port: port, stateDir: dir.path, gateFile: gateFile);

    runs++;
    final kills0 = kills;
    final watch = Stopwatch()..start();
    final Process p;
    try {
      p = await launcher(paths.host, [paths.library, '${lifetimeCap.inSeconds}'],
          environmentFor(dir.path, parent: parentEnvironment));
    } catch (_) {
      return const ProbeRunResult(
          level: MeasurementLevel.notEvaluable, limit: ProbeLimit.notInstalled);
    }
    _proc = p;
    cancel.onCancel(() {
      unawaited(shutdown());
    });

    final serving = Completer<bool>();
    var innerReady = false;
    var exited = false;
    var hostFailed = false; // «PH fail …»: the host itself could not run
    var coreStarted = false; // «PH started»: the core job is running
    var coreEnded = false; // «PH done …»: the core job ended by itself
    final outDone = Completer<void>();
    final marker = 'socks5 server listening on 127.0.0.1:$port';
    // The core's log is read for FIXED markers only; no line is kept.
    void onErr(String line) {
      // Only the INNER layer's own ready line counts: «establishing inner
      // WARP tunnel» means the OUTER layer is up and the inner one is still
      // being built — outer-only is never the chain working (§17.5).
      if (line.contains('gool ready:') ||
          line.contains('masque-in-masque ready:')) {
        innerReady = true;
      }
      // A local listener that could not bind (port taken between pick and
      // bind) is a PROBE-side fault, never the route's.
      final low = line.toLowerCase();
      if (low.contains('bind failed') ||
          low.contains('failed to bind') ||
          low.contains('address already in use') ||
          low.contains('addrinuse')) {
        hostFailed = true;
      }
      if (line.contains(marker) && !serving.isCompleted) serving.complete(true);
    }

    final errSub = p.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(onErr, onError: (_) {});
    final outSub = p.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((l) {
      if (l.startsWith('PH started')) coreStarted = true;
      if (l.startsWith('PH fail')) hostFailed = true;
      if (l.startsWith('PH done')) coreEnded = true;
      if ((l.startsWith('PH fail') || l.startsWith('PH done')) &&
          !serving.isCompleted) {
        serving.complete(false);
      }
    }, onError: (_) {}, onDone: () {
      if (!outDone.isCompleted) outDone.complete();
    });
    unawaited(p.exitCode.then((_) {
      exited = true;
      if (!serving.isCompleted) serving.complete(false);
    }));
    cancel.onCancel(() {
      if (!serving.isCompleted) serving.complete(false);
    });
    try {
      p.stdin.writeln(jsonEncode(args));
      await p.stdin.flush();
    } catch (_) {}

    bool up;
    try {
      up = await serving.future.timeout(bringUpBudget);
    } on TimeoutException {
      up = false;
    }
    final bringUpMs = watch.elapsedMilliseconds;

    ProbeRunResult result;
    if (cancel.isCancelled) {
      result = const ProbeRunResult(
          level: MeasurementLevel.notEvaluable,
          invalid: InvalidReason.cancelled);
    } else if (!up) {
      // Read the host's last markers before classifying (exit can be seen
      // before its stdout is drained).
      if (exited) {
        try {
          await outDone.future.timeout(const Duration(milliseconds: 500));
        } catch (_) {}
      }
      // The tunnel never served. A host that could not run (missing
      // library/symbol, refused start, could not drop elevation, died
      // before the core started) is a probe-side fault → INVALID; a core
      // that ran out the budget or ended its job on its own is the ROUTE
      // failing to come up on this network.
      final hostFault = hostFailed || (exited && !coreStarted);
      // Only a core that really tried counts toward the identity back-off.
      if (!hostFault) _noteIdentity(dir.path, tile, h2, ok: false);
      result = ProbeRunResult(
        level: MeasurementLevel.notEvaluable,
        bringUpMs: bringUpMs,
        invalid: hostFault ? InvalidReason.pathUncertain : null,
        failure: hostFault
            ? FailureClass.none
            : (exited || coreEnded)
                ? FailureClass.protocolFailure
                : FailureClass.timeout,
      );
    } else {
      _noteIdentity(dir.path, tile, h2, ok: true);
      final samples = await measure(port, creds);
      final innerOk = !ProbeTiles.twoLayer(tile) || innerReady;
      final dataOk = samples.any((s) =>
          s.kind == MeasurementKind.experience && s.ok && s.validity.isValid);
      result = ProbeRunResult(
        level: dataOk && innerOk
            ? MeasurementLevel.endToEnd
            : MeasurementLevel.tunnelUp,
        samples: samples,
        bringUpMs: bringUpMs,
        innerReady: innerReady,
        bytesEstimate: 64 * 1024,
      );
    }

    // Stop and prove the cleanup: process gone, listener closed.
    final hadProc = _proc != null;
    var clean = await shutdown();
    if (!hadProc) {
      // Stopped earlier (cancel): make sure it is really gone.
      try {
        await p.exitCode.timeout(stopGrace);
      } catch (_) {
        p.kill(ProcessSignal.sigkill);
        kills++;
        clean = false;
      }
    }
    if (kills != kills0) clean = false; // killed, here or by a cancel
    if (await _portOpen(port)) {
      leaks++;
      clean = false;
    }
    await errSub.cancel();
    await outSub.cancel();
    if (gateFile != null) {
      try {
        File(gateFile).deleteSync();
      } catch (_) {}
    }
    return ProbeRunResult(
      level: result.level,
      samples: result.samples,
      bringUpMs: result.bringUpMs,
      limit: result.limit,
      invalid: result.invalid,
      failure: result.failure,
      innerReady: result.innerReady,
      cleanExit: clean,
      bytesEstimate: result.bytesEstimate,
    );
  }
}
