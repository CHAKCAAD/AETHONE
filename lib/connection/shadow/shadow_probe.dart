/// Shadow Mode — the probes (docs/shadow-mode.md §5).
///
/// [ShadowSocksProbe] measures ONE controlled destination THROUGH ONE
/// engine's own loopback SOCKS5 listener, stage by stage:
///
///   listener TCP accept  → proxyReachability
///   SOCKS5 greeting      → engineHealth
///   CONNECT reply        → destinationConnect   (+ reply-code taxonomy)
///   request → 1st byte   → pathQuality          (latency)
///   known response       → experience
///
/// The destination name is resolved BY THE ENGINE (ATYP=domain): no local
/// DNS query, no direct socket to the destination — the only socket this
/// code opens goes to 127.0.0.1, which never enters a TUN on either
/// platform. So a probe can never leak a request around the route and can
/// never loop into the active tunnel.
///
/// [ShadowWireProbe] is the LIMITED health check of a WARP-family route's
/// outer wire (AHRE preflight's TCP-443 / QUIC version-negotiation
/// probes to a WARP edge — WARP endpoints only, never Tor/Psiphon/Lantern
/// servers). It is only VALID where the platform proves the app's own
/// sockets leave on the physical network (see shadow_capability.dart).
///
/// Every probe is bounded by a timeout, cancellable at any point
/// ([ShadowCancel] destroys its sockets at once) and releases every
/// socket on every path.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../ahre/preflight.dart';
import '../tunnel_probe.dart' show SocksCredentials, SocksReader;
import 'shadow_destinations.dart';
import 'shadow_model.dart';

/// A cancellation token shared by every socket of one probe round.
class ShadowCancel {
  bool _cancelled = false;
  final Set<Socket> _sockets = <Socket>{};
  final List<void Function()> _hooks = <void Function()>[];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final s in _sockets.toList()) {
      s.destroy();
    }
    _sockets.clear();
    for (final h in _hooks.toList()) {
      h();
    }
    _hooks.clear();
  }

  void _track(Socket s) {
    if (_cancelled) {
      s.destroy();
      return;
    }
    _sockets.add(s);
  }

  void _untrack(Socket s) => _sockets.remove(s);

  void onCancel(void Function() hook) {
    if (_cancelled) {
      hook();
    } else {
      _hooks.add(hook);
    }
  }

  /// Sockets still open (resource-release tests).
  int get openSockets => _sockets.length;
}

/// The deepest stage a SOCKS probe reached.
enum ProbeStage { none, listener, greeting, connected, firstByte, complete }

/// The raw outcome of one SOCKS probe (turned into samples by
/// [ShadowSocksProbe.samplesOf]).
class SocksProbeOutcome {
  const SocksProbeOutcome({
    required this.destination,
    required this.stage,
    required this.failure,
    this.socksReply,
    this.httpStatus,
    this.listenerMs,
    this.connectMs,
    this.ttfbMs,
    this.traceFields = const {},
  });

  final ShadowDestination destination;
  final ProbeStage stage;
  final FailureClass failure;
  final int? socksReply;
  final int? httpStatus;
  final int? listenerMs;
  final int? connectMs;

  /// Request written → first response byte (the pathQuality latency).
  final int? ttfbMs;

  /// Parsed `/cdn-cgi/trace` fields (only for the trace destination).
  final Map<String, String> traceFields;

  bool get ok => failure == FailureClass.none;
}

/// What a route's trace is expected to show (path attestation).
enum TraceExpectation {
  /// No attestation possible (Psiphon, Lantern exits are ordinary IPs).
  none,

  /// A WARP exit answers `warp=on` (or `plus`): anything else proves the
  /// request did NOT leave through WARP.
  warp,

  /// A Tor exit answers `loc=T1` (Cloudflare's Tor pseudo-country). Soft:
  /// recorded, never used to invalidate (exit lists lag).
  tor,
}

abstract final class SocksReplyCodes {
  static FailureClass classify(int code) => switch (code) {
        0x00 => FailureClass.none,
        0x04 => FailureClass.hostUnreachable,
        0x05 => FailureClass.destinationRefused,
        _ => FailureClass.protocolFailure, // 01,02,03,06,07,08,…
      };
}

class ShadowSocksProbe {
  const ShadowSocksProbe({this.host = '127.0.0.1'});

  /// The listener host — ALWAYS loopback in production (the constructor
  /// seam exists for tests only and is asserted loopback).
  final String host;

  Future<SocksProbeOutcome> probe({
    required int port,
    required ShadowDestination destination,
    required Duration timeout,
    required ShadowCancel cancel,
    SocksCredentials? credentials,
  }) async {
    assert(host == '127.0.0.1' || host == '::1' || host == 'localhost');
    final watch = Stopwatch()..start();
    final deadline = DateTime.now().add(timeout);
    Duration left() {
      final d = deadline.difference(DateTime.now());
      return d.isNegative ? Duration.zero : d;
    }

    SocksProbeOutcome out(
      ProbeStage stage,
      FailureClass f, {
      int? reply,
      int? status,
      int? listenerMs,
      int? connectMs,
      int? ttfbMs,
      Map<String, String> trace = const {},
    }) =>
        SocksProbeOutcome(
          destination: destination,
          stage: stage,
          failure: cancel.isCancelled ? FailureClass.cancelled : f,
          socksReply: reply,
          httpStatus: status,
          listenerMs: listenerMs,
          connectMs: connectMs,
          ttfbMs: ttfbMs,
          traceFields: trace,
        );

    if (cancel.isCancelled) return out(ProbeStage.none, FailureClass.cancelled);

    Socket socket;
    try {
      socket = await Socket.connect(host, port, timeout: left());
    } on SocketException {
      return out(ProbeStage.none, FailureClass.listenerDown);
    } catch (_) {
      return out(ProbeStage.none, FailureClass.listenerDown);
    }
    cancel._track(socket);
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
    final listenerMs = watch.elapsedMilliseconds;
    var stage = ProbeStage.listener;
    int? connectMs;
    int? reply;
    try {
      final reader = SocksReader(socket, left() == Duration.zero
          ? const Duration(milliseconds: 1)
          : left());

      // --- greeting (no-auth, + user/pass when the loopback gate is armed)
      socket.add(credentials == null
          ? const <int>[0x05, 0x01, 0x00]
          : const <int>[0x05, 0x02, 0x00, 0x02]);
      final greet = await reader.read(2);
      if (greet[0] != 0x05) {
        return out(stage, FailureClass.engineRefused, listenerMs: listenerMs);
      }
      if (greet[1] == 0x02 && credentials != null) {
        final u = utf8.encode(credentials.username);
        final p = utf8.encode(credentials.password);
        socket.add(<int>[0x01, u.length, ...u, p.length, ...p]);
        final st = await reader.read(2);
        if (st[1] != 0x00) {
          return out(stage, FailureClass.engineRefused,
              listenerMs: listenerMs);
        }
      } else if (greet[1] != 0x00) {
        return out(stage, FailureClass.engineRefused, listenerMs: listenerMs);
      }
      stage = ProbeStage.greeting;

      // --- CONNECT, name resolved by the engine
      final name = ascii.encode(destination.host);
      final cStart = watch.elapsedMilliseconds;
      socket.add(<int>[
        0x05, 0x01, 0x00, 0x03, name.length, ...name,
        destination.port >> 8, destination.port & 0xff,
      ]);
      final head = await reader.read(4);
      reply = head[1];
      if (head[0] != 0x05) {
        return out(stage, FailureClass.protocolFailure, listenerMs: listenerMs);
      }
      final cls = SocksReplyCodes.classify(reply);
      if (cls != FailureClass.none) {
        return out(stage, cls, reply: reply, listenerMs: listenerMs);
      }
      final skip = switch (head[3]) {
        0x01 => 4,
        0x04 => 16,
        0x03 => (await reader.read(1))[0],
        _ => -1,
      };
      if (skip < 0) {
        return out(stage, FailureClass.protocolFailure,
            reply: reply, listenerMs: listenerMs);
      }
      if (skip > 0) await reader.read(skip);
      await reader.read(2);
      connectMs = watch.elapsedMilliseconds - cStart;
      stage = ProbeStage.connected;

      // --- the tiny request
      final rStart = watch.elapsedMilliseconds;
      socket.add(ascii.encode(destination.request));
      final first = await reader.read(1);
      final ttfb = watch.elapsedMilliseconds - rStart;
      stage = ProbeStage.firstByte;
      final rest = await reader.readAll();
      final text = latin1.decode([...first, ...rest], allowInvalid: true);
      final status = _status(text);
      final body = _body(text);
      final trace = destination.category == DestinationCategory.cdnTrace
          ? parseTrace(body)
          : const <String, String>{};
      if (status == null || !destination.accepts(status, body)) {
        return out(stage, FailureClass.badResponse,
            reply: reply,
            status: status,
            listenerMs: listenerMs,
            connectMs: connectMs,
            ttfbMs: ttfb,
            trace: trace);
      }
      return out(ProbeStage.complete, FailureClass.none,
          reply: reply,
          status: status,
          listenerMs: listenerMs,
          connectMs: connectMs,
          ttfbMs: ttfb,
          trace: trace);
    } on SocketException catch (e) {
      final timedOut = e.message.contains('timeout');
      return out(
        stage,
        timedOut
            ? FailureClass.timeout
            : stage == ProbeStage.listener
                ? FailureClass.engineRefused
                : FailureClass.protocolFailure,
        reply: reply,
        listenerMs: listenerMs,
        connectMs: connectMs,
      );
    } catch (_) {
      return out(stage, FailureClass.protocolFailure,
          reply: reply, listenerMs: listenerMs, connectMs: connectMs);
    } finally {
      cancel._untrack(socket);
      socket.destroy();
    }
  }

  static int? _status(String text) {
    final line = text.split('\r\n').first;
    final parts = line.split(' ');
    if (parts.length < 2 || !parts[0].startsWith('HTTP/')) return null;
    return int.tryParse(parts[1]);
  }

  static String _body(String text) {
    final i = text.indexOf('\r\n\r\n');
    return i < 0 ? '' : text.substring(i + 4);
  }

  static Map<String, String> parseTrace(String body) {
    final m = <String, String>{};
    for (final line in body.split('\n')) {
      final eq = line.indexOf('=');
      if (eq > 0) m[line.substring(0, eq).trim()] = line.substring(eq + 1).trim();
    }
    return m;
  }

  /// Path attestation of a trace outcome against what the route must show.
  /// Returns an invalid [Validity] when the trace PROVES the path was not
  /// the route's (a WARP leg answering `warp=off`).
  static Validity attest(SocksProbeOutcome o, TraceExpectation e) {
    if (o.destination.category != DestinationCategory.cdnTrace) {
      return const Validity.valid();
    }
    final warp = o.traceFields['warp'];
    if (e == TraceExpectation.warp && o.ok && warp != null) {
      if (warp != 'on' && warp != 'plus') {
        return const Validity.invalid(InvalidReason.attestationMismatch);
      }
    }
    return const Validity.valid();
  }

  /// Turns one outcome into the distinct measurement samples. Route-level
  /// stages (proxyReachability / engineHealth) are emitted only when
  /// [routeLevel] (once per round, not once per destination).
  static List<ShadowSample> samplesOf(
    SocksProbeOutcome o, {
    required String routeKey,
    required String networkKey,
    required int atMs,
    required int round,
    required Validity validity,
    required bool routeLevel,
  }) {
    ShadowSample s(MeasurementKind k, bool ok, FailureClass f, {int? lat}) =>
        ShadowSample(
          routeKey: routeKey,
          destinationId: o.destination.id,
          kind: k,
          atMs: atMs,
          ok: ok,
          failure: ok ? FailureClass.none : f,
          validity: validity,
          networkKey: networkKey,
          latencyMs: lat,
          round: round,
        );
    final reached = o.stage.index;
    final out = <ShadowSample>[];
    if (routeLevel) {
      out.add(s(MeasurementKind.proxyReachability,
          reached >= ProbeStage.listener.index, o.failure,
          lat: o.listenerMs));
      if (reached >= ProbeStage.listener.index) {
        out.add(s(MeasurementKind.engineHealth,
            reached >= ProbeStage.greeting.index, o.failure));
      }
    }
    if (reached >= ProbeStage.greeting.index) {
      out.add(s(MeasurementKind.destinationConnect,
          reached >= ProbeStage.connected.index, o.failure,
          lat: o.connectMs));
    }
    if (reached >= ProbeStage.connected.index) {
      // pathQuality: latency only when a first byte came back.
      out.add(s(MeasurementKind.pathQuality,
          reached >= ProbeStage.firstByte.index, o.failure, lat: o.ttfbMs));
    }
    // v2 fix: EVERY finished probe yields exactly one experience verdict —
    // «would a user's request have worked through this route?». v1 emitted
    // it only past the CONNECT stage, so a dead listener, a refused
    // greeting or a SOCKS failure reply never reached the success rate
    // (the route stayed «unknown» instead of «failing») and an all-refused
    // round looked «offline». A cancelled probe says nothing.
    if (o.failure != FailureClass.cancelled) {
      out.add(s(MeasurementKind.experience, o.ok, o.failure));
    }
    return out;
  }
}

/// The WARP outer-wire health check (category 2). Wraps AHRE's preflight
/// prober so the two never disagree about what "reachable" means.
class ShadowWireProbe {
  ShadowWireProbe({PreflightProber? prober})
      : _prober = prober ?? SocketPreflightProber();

  final PreflightProber _prober;

  /// The WARP edge targets (literal IPs — no DNS lookup is made).
  static List<PreflightTarget> get targets => Preflight.targets;

  Future<PreflightProbeResult?> probe(
    PreflightTarget target, {
    required Duration timeout,
    required ShadowCancel cancel,
  }) async {
    if (cancel.isCancelled) return null;
    final c = Completer<PreflightProbeResult?>();
    cancel.onCancel(() {
      if (!c.isCompleted) c.complete(null);
    });
    unawaited(_prober.probe(target, timeout, () => cancel.isCancelled).then((r) {
      if (!c.isCompleted) c.complete(r);
    }, onError: (Object _) {
      if (!c.isCompleted) {
        c.complete(PreflightProbeResult(
            target.kind, ProbeVerdict.inconclusive, timeout.inMilliseconds));
      }
    }));
    return c.future;
  }

  static FailureClass failureOf(ProbeVerdict v) => switch (v) {
        ProbeVerdict.reachable => FailureClass.none,
        ProbeVerdict.unreachable => FailureClass.protocolFailure,
        ProbeVerdict.inconclusive => FailureClass.networkOffline,
      };
}
