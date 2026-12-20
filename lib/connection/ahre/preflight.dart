/// AHRE — Cold Preflight (M8, architecture §7), behind
/// [AhreFlags.preflight] (default OFF).
///
/// A preflight runs ONLY when its result can change the walk's order:
///  * the network has no evidence (cold start, no UDP verdict),
///  * the admitted pool holds both UDP- and TCP-wire routes,
///  * a simulated «UDP blocked» or «TCP blocked» outcome reorders the walk,
///  * the network is unmetered, battery saver is off (and readable), the
///    device network is usable, and the walk's ONE absolute deadline still
///    leaves room for a full attempt after it.
///
/// What it sends — WARP endpoints only, never Tor guards/bridges, Psiphon
/// or Lantern servers (those would disclose the user's choice):
///  * a TCP connect to a WARP MASQUE edge on 443 (closed right away, no
///    payload);
///  * one UDP datagram to the same edge on 443: a QUIC long-header packet
///    with a reserved version (0x1a2a3a4a, RFC 9000 §15), padded to 1200
///    bytes like a client Initial, which makes a QUIC server answer with a
///    Version Negotiation packet — proof that UDP/QUIC reaches the edge,
///    without a TLS ClientHello (no SNI, no keys).
/// At most [maxParallel] probes at once, each bounded by the profile's
/// preflight budget (2.5 s), all inside the walk deadline. Traffic is a
/// labelled ESTIMATE of under [maxBytesEstimate] bytes (see [bytesEstimate]).
///
/// The result is WEAK evidence (weight [weight] = 0.5) applied to the
/// bootstrap stage of the routes whose OUTER hop is WARP, for this walk
/// only. It is never persisted and never replaces a real stage outcome.
/// A wire is judged blocked only when the other wire passed (a control):
/// when both fail the network is the likelier cause and nothing is used.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'route_model.dart';

enum PreflightProbeKind { tcp443, quicVn }

enum ProbeVerdict {
  /// The edge answered (TCP handshake done / a QUIC datagram came back).
  reachable,

  /// No answer within the timeout, or the connection was refused/reset.
  unreachable,

  /// Says nothing about the wire (no route to the network, cancelled, local
  /// socket error).
  inconclusive,
}

/// Why a walk ran without a preflight (journalled, typed — no free text).
enum PreflightSkip {
  hasEvidence,
  metered,
  batterySaver,
  powerUnknown,
  singleWire,
  cannotChangeOrder,
  noBudget,
  networkUnavailable,
}

class PreflightTarget {
  const PreflightTarget(this.kind, this.address, this.port);
  final PreflightProbeKind kind;

  /// A literal IP (no DNS lookup is made by a preflight).
  final String address;
  final int port;
}

class PreflightProbeResult {
  const PreflightProbeResult(this.kind, this.verdict, this.ms);
  final PreflightProbeKind kind;
  final ProbeVerdict verdict;
  final int ms;
}

/// Sends one probe. Must honour [timeout] and stop early when [cancelled]
/// turns true (returning [ProbeVerdict.inconclusive]).
abstract interface class PreflightProber {
  Future<PreflightProbeResult> probe(
    PreflightTarget target,
    Duration timeout,
    bool Function() cancelled,
  );
}

/// The per-wire outcome of one preflight.
class WireEvidence {
  const WireEvidence({this.udp, this.tcp});

  /// Weight of a preflight observation against the cold prior's strength.
  static const double weight = 0.5;

  /// true = the wire reached a WARP edge, false = judged blocked, null =
  /// no usable observation.
  final bool? udp;
  final bool? tcp;

  static const WireEvidence udpBlocked = WireEvidence(udp: false, tcp: true);
  static const WireEvidence tcpBlocked = WireEvidence(udp: true, tcp: false);
  static const WireEvidence bothOk = WireEvidence(udp: true, tcp: true);

  bool get isEmpty => udp == null && tcp == null;

  /// The observation for [r]'s bootstrap stage: 1 pass, 0 fail, null none.
  /// Only routes whose first hop is a WARP edge are informed — a probe to
  /// WARP says nothing about Tor, Psiphon or Lantern servers.
  double? observationFor(RouteCandidate r) {
    if (!Preflight.warpOuter(r)) return null;
    final v = r.wire == RouteWire.udp ? udp : tcp;
    return v == null ? null : (v ? 1.0 : 0.0);
  }

  /// Combines probe results with the control rule.
  static WireEvidence from(Iterable<PreflightProbeResult> results) {
    ProbeVerdict? of(PreflightProbeKind k) {
      for (final r in results) {
        if (r.kind == k) return r.verdict;
      }
      return null;
    }

    final t = of(PreflightProbeKind.tcp443);
    final q = of(PreflightProbeKind.quicVn);
    bool? udp, tcp;
    if (q == ProbeVerdict.reachable) udp = true;
    if (t == ProbeVerdict.reachable) tcp = true;
    // A wire is «blocked» only against a control that passed.
    if (q == ProbeVerdict.unreachable && t == ProbeVerdict.reachable) {
      udp = false;
    }
    if (t == ProbeVerdict.unreachable && q == ProbeVerdict.reachable) {
      tcp = false;
    }
    return WireEvidence(udp: udp, tcp: tcp);
  }

  @override
  String toString() => 'WireEvidence(udp: $udp, tcp: $tcp)';
}

abstract final class Preflight {
  static const int maxParallel = 3;

  /// Below this per-probe budget a preflight is not worth starting.
  static const Duration minTimeout = Duration(milliseconds: 1000);

  /// Hard traffic cap of one preflight (ESTIMATE, not measured on a device).
  static const int maxBytesEstimate = 5 * 1024;

  /// The WARP MASQUE edge (162.159.198.0/24, the range the SNI probe and
  /// the core's default gateway use).
  static const List<PreflightTarget> targets = [
    PreflightTarget(PreflightProbeKind.tcp443, '162.159.198.1', 443),
    PreflightTarget(PreflightProbeKind.quicVn, '162.159.198.1', 443),
  ];

  /// ESTIMATED bytes on the wire per probe, both directions, IP headers
  /// included: TCP = SYN, SYN-ACK, ACK, FIN/ACK ×2 ≈ 6 × 60; QUIC = one
  /// 1200-byte datagram + 28 header out, a ~27-byte VN + 28 back.
  static int bytesEstimate(PreflightProbeKind k) => switch (k) {
    PreflightProbeKind.tcp443 => 360,
    PreflightProbeKind.quicVn => 1283,
  };

  /// True when [r]'s first hop on the physical network is a WARP edge.
  static bool warpOuter(RouteCandidate r) =>
      r.hasWarp &&
      (r.family == RouteFamily.warp || r.shape == RouteShape.chain);

  /// The pool holds both wires (a preflight can only reorder between them).
  static bool mixedWires(List<RouteCandidate> pool) =>
      pool.any((r) => r.wire == RouteWire.udp) &&
      pool.any((r) => r.wire == RouteWire.tcp);

  /// Probes worth sending for [pool]: the QUIC probe only when a UDP
  /// WARP-outer route is admitted; the TCP probe always (it is the control
  /// that makes a UDP verdict meaningful).
  static List<PreflightTarget> targetsFor(List<RouteCandidate> pool) => [
    for (final t in targets)
      if (t.kind == PreflightProbeKind.tcp443 ||
          pool.any((r) => warpOuter(r) && r.wire == RouteWire.udp))
        t,
  ];

  /// Runs [targets] (≤ [maxParallel] at once, all in parallel here) with
  /// one timeout each. Never throws.
  static Future<List<PreflightProbeResult>> run(
    PreflightProber prober,
    List<PreflightTarget> targets,
    Duration timeout,
    bool Function() cancelled,
  ) async {
    final batch = targets.take(maxParallel).toList();
    final total = batch.fold<int>(0, (a, t) => a + bytesEstimate(t.kind));
    assert(total <= maxBytesEstimate);
    final guard = timeout + const Duration(milliseconds: 250);
    return Future.wait([
      for (final t in batch)
        prober
            .probe(t, timeout, cancelled)
            .timeout(
              guard,
              // Audit fix: a prober that overran its own timeout failed as
              // a PROBE — that says nothing about the wire (was «unreachable»,
              // which could judge a wire blocked from a local stall).
              onTimeout: () => PreflightProbeResult(
                t.kind,
                ProbeVerdict.inconclusive,
                guard.inMilliseconds,
              ),
            )
            .catchError(
              (Object _) =>
                  PreflightProbeResult(t.kind, ProbeVerdict.inconclusive, 0),
            ),
    ]);
  }
}

/// The real prober: plain sockets on the physical network (the app's own
/// uid is excluded from its TUN, so nothing here crosses the VPN).
class SocketPreflightProber implements PreflightProber {
  SocketPreflightProber({math.Random? random})
    : _rnd = random ?? math.Random.secure();

  final math.Random _rnd;

  static const int quicVersionProbe = 0x1a2a3a4a;
  static const int quicInitialSize = 1200;

  @override
  Future<PreflightProbeResult> probe(
    PreflightTarget target,
    Duration timeout,
    bool Function() cancelled,
  ) => switch (target.kind) {
    PreflightProbeKind.tcp443 => _tcp(target, timeout, cancelled),
    PreflightProbeKind.quicVn => _quic(target, timeout, cancelled),
  };

  /// (public for tests)
  static bool localNetworkError(SocketException e) {
    final c = e.osError?.errorCode;
    // ENETUNREACH / ENETDOWN (Linux/Android), WSAENETUNREACH/WSAENETDOWN,
    // and (audit fix) EPERM / EACCES / WSAEACCES: a local policy refused the
    // socket (Always-on lockdown, a firewall) — nothing reached the wire.
    return c == 101 ||
        c == 100 ||
        c == 10051 ||
        c == 10050 ||
        c == 1 ||
        c == 13 ||
        c == 10013;
  }

  Future<PreflightProbeResult> _tcp(
    PreflightTarget t,
    Duration timeout,
    bool Function() cancelled,
  ) async {
    final sw = Stopwatch()..start();
    if (cancelled()) {
      return PreflightProbeResult(t.kind, ProbeVerdict.inconclusive, 0);
    }
    ConnectionTask<Socket>? task;
    Timer? watch;
    var aborted = false;
    try {
      task = await Socket.startConnect(InternetAddress(t.address), t.port);
      watch = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (cancelled() || sw.elapsed >= timeout) {
          aborted = cancelled();
          task?.cancel();
        }
      });
      final s = await task.socket;
      watch.cancel();
      s.destroy();
      return PreflightProbeResult(
        t.kind,
        ProbeVerdict.reachable,
        sw.elapsedMilliseconds,
      );
    } on SocketException catch (e) {
      watch?.cancel();
      final v = aborted || localNetworkError(e)
          ? ProbeVerdict.inconclusive
          : ProbeVerdict.unreachable;
      return PreflightProbeResult(t.kind, v, sw.elapsedMilliseconds);
    } catch (_) {
      watch?.cancel();
      return PreflightProbeResult(
        t.kind,
        ProbeVerdict.inconclusive,
        sw.elapsedMilliseconds,
      );
    }
  }

  /// A 1200-byte long-header packet with a reserved version: byte 0 = long
  /// header + fixed bit, version, DCID (8 random), SCID (8 random), zeros.
  Uint8List quicProbePacket() {
    final b = Uint8List(quicInitialSize);
    b[0] = 0xC0 | _rnd.nextInt(16);
    b[1] = (quicVersionProbe >> 24) & 0xff;
    b[2] = (quicVersionProbe >> 16) & 0xff;
    b[3] = (quicVersionProbe >> 8) & 0xff;
    b[4] = quicVersionProbe & 0xff;
    b[5] = 8;
    for (var i = 6; i < 14; i++) {
      b[i] = _rnd.nextInt(256);
    }
    b[14] = 8;
    for (var i = 15; i < 23; i++) {
      b[i] = _rnd.nextInt(256);
    }
    return b;
  }

  /// Audit fix — a Version Negotiation packet ANSWERING [probe] (RFC 9000
  /// §17.2.1): long header, version 0, the DCID echoing the probe's SCID
  /// and the SCID echoing the probe's DCID (so a blind off-path or
  /// injected datagram cannot pass: 128 random bits), followed by a
  /// non-empty list of 32-bit versions that does not offer the reserved
  /// probe version. Anything else is not a VN for this probe.
  static bool isVersionNegotiationFor(Uint8List d, Uint8List probe) {
    if (d.length < 7 || (d[0] & 0x80) == 0) return false;
    if (d[1] != 0 || d[2] != 0 || d[3] != 0 || d[4] != 0) return false;
    final pDcidLen = probe[5];
    final pDcid = probe.sublist(6, 6 + pDcidLen);
    final pScidLen = probe[6 + pDcidLen];
    final pScid = probe.sublist(7 + pDcidLen, 7 + pDcidLen + pScidLen);
    var i = 5;
    final dcidLen = d[i++];
    if (d.length < i + dcidLen + 1) return false;
    final dcid = d.sublist(i, i + dcidLen);
    i += dcidLen;
    final scidLen = d[i++];
    if (d.length < i + scidLen) return false;
    final scid = d.sublist(i, i + scidLen);
    i += scidLen;
    if (!_eq(dcid, pScid) || !_eq(scid, pDcid)) return false;
    final rest = d.length - i;
    if (rest < 4 || rest % 4 != 0) return false;
    for (; i < d.length; i += 4) {
      final v = (d[i] << 24) | (d[i + 1] << 16) | (d[i + 2] << 8) | d[i + 3];
      if (v == quicVersionProbe) return false;
    }
    return true;
  }

  static bool _eq(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<PreflightProbeResult> _quic(
    PreflightTarget t,
    Duration timeout,
    bool Function() cancelled,
  ) async {
    final sw = Stopwatch()..start();
    if (cancelled()) {
      return PreflightProbeResult(t.kind, ProbeVerdict.inconclusive, 0);
    }
    RawDatagramSocket? sock;
    Timer? watch;
    final done = Completer<ProbeVerdict>();
    final packet = quicProbePacket();
    // A datagram from the edge that is NOT a valid VN for this probe: UDP
    // came back, but the answer cannot be trusted as the edge's — it only
    // turns a timeout into «inconclusive», never into «reachable».
    var foreign = false;
    try {
      final addr = InternetAddress(t.address);
      sock = await RawDatagramSocket.bind(
        addr.type == InternetAddressType.IPv6
            ? InternetAddress.anyIPv6
            : InternetAddress.anyIPv4,
        0,
      );
      sock.listen(
        (ev) {
          if (ev != RawSocketEvent.read || done.isCompleted) return;
          final dg = sock?.receive();
          if (dg == null || dg.address != addr || dg.port != t.port) return;
          if (isVersionNegotiationFor(dg.data, packet)) {
            done.complete(ProbeVerdict.reachable);
          } else {
            foreign = true;
          }
        },
        onError: (Object _) {
          if (!done.isCompleted) done.complete(ProbeVerdict.inconclusive);
        },
      );
      final sent = sock.send(packet, addr, t.port);
      if (sent <= 0) {
        if (!done.isCompleted) done.complete(ProbeVerdict.inconclusive);
      }
      watch = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (done.isCompleted) return;
        if (cancelled()) {
          done.complete(ProbeVerdict.inconclusive);
        } else if (sw.elapsed >= timeout) {
          done.complete(
            foreign ? ProbeVerdict.inconclusive : ProbeVerdict.unreachable,
          );
        }
      });
      final v = await done.future;
      return PreflightProbeResult(t.kind, v, sw.elapsedMilliseconds);
    } catch (_) {
      // A local socket error (bind/send) says nothing about the wire.
      return PreflightProbeResult(
        t.kind,
        ProbeVerdict.inconclusive,
        sw.elapsedMilliseconds,
      );
    } finally {
      watch?.cancel();
      sock?.close();
    }
  }
}
