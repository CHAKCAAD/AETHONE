/// Psiphon CDN-only scanner — one probe of one edge with one server name.
///
/// What the core needs from an edge, tested in-process (dart:io, no
/// package): TCP to `IP:443` → TLS presenting the SNI with ALPN
/// `http/1.1` → a certificate the core would accept → an HTTP/1.1 request
/// whose Host is ANOTHER customer of the same CDN (a fronted Host), whose
/// reply must come from that CDN's edge software (`Server:` signature).
/// A pass therefore means the edge is reachable from here, the name gets
/// through the local DPI, the certificate is the CDN's own, and the edge
/// routes a fronted Host — the exact path psiphon's FRONTED-MEEK-CDN dial
/// takes with this IP/SNI pair.
///
/// Routing: the probe's sockets are the app's own. On Android the
/// VpnService always excludes this app's uid (TunPlan: the own package is
/// disallowed in "all"/"disallow" mode and outside the list in "allow"
/// mode), so probes reach the network DIRECTLY even while connected.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cdn_edge_catalog.dart';

enum CdnProbeOutcome {
  /// Every step passed.
  ok,

  /// No answer within the bound (TCP, TLS or HTTP).
  timeout,

  /// The address refused or the network is unreachable.
  unreachable,

  /// The connection was reset/closed during the handshake (how a DPI
  /// block of the name or the address usually reads).
  reset,

  /// The handshake failed otherwise (alert, protocol error).
  tlsError,

  /// A certificate the core would not accept.
  certRejected,

  /// No valid HTTP reply.
  httpError,

  /// An HTTP reply, but not from the expected CDN.
  wrongServer,
  cancelled,
}

class CdnProbeResult {
  const CdnProbeResult({
    required this.ip,
    required this.sni,
    required this.family,
    required this.outcome,
    this.tlsMs,
    this.totalMs,
    this.detail,
  });

  final String ip;
  final String sni;
  final CdnFamily family;
  final CdnProbeOutcome outcome;

  /// TCP connect + TLS handshake, ms.
  final int? tlsMs;

  /// Through the HTTP reply's headers, ms — the ranking latency.
  final int? totalMs;
  final String? detail;

  bool get ok => outcome == CdnProbeOutcome.ok;

  /// True when the failure says the network itself is down.
  bool get networkDown => outcome == CdnProbeOutcome.unreachable;
}

/// One probe. Implementations must complete (never throw) and honour
/// [abort] promptly.
abstract class CdnEdgeProber {
  Future<CdnProbeResult> probe(
    String ip,
    String sni,
    CdnFamilySpec spec, {
    Future<void>? abort,
  });
}

/// Common-name(s) from an X509 subject line such as
/// `/C=US/O=Akamai Technologies, Inc./CN=a248.e.akamai.net`.
List<String> cdnCertNamesFromSubject(String subject) {
  final out = <String>[];
  for (final m in RegExp(r'CN=([^/,]+)').allMatches(subject)) {
    out.add(m.group(1)!.trim());
  }
  return out;
}

/// Parses an HTTP/1.x reply head. Returns (status, lower-case headers) or
/// null when [head] is not one.
(int, Map<String, String>)? cdnParseHttpHead(String head) {
  final lines = head.split('\r\n');
  if (lines.isEmpty) return null;
  final m = RegExp(r'^HTTP/1\.[01] (\d{3})').firstMatch(lines.first);
  if (m == null) return null;
  final headers = <String, String>{};
  for (final l in lines.skip(1)) {
    final i = l.indexOf(':');
    if (i <= 0) continue;
    headers[l.substring(0, i).trim().toLowerCase()] =
        l.substring(i + 1).trim().toLowerCase();
  }
  return (int.parse(m.group(1)!), headers);
}

/// Classifies a socket/TLS error text.
CdnProbeOutcome cdnClassifyError(Object e, {required bool duringTls}) {
  final t = '$e'.toLowerCase();
  if (t.contains('refused') ||
      t.contains('unreachable') ||
      t.contains('no route') ||
      t.contains('network is down') ||
      t.contains('errno = 101') ||
      t.contains('errno = 111') ||
      t.contains('errno = 113')) {
    return CdnProbeOutcome.unreachable;
  }
  if (t.contains('reset') ||
      t.contains('errno = 104') ||
      t.contains('connection closed') ||
      t.contains('connection terminated') ||
      t.contains('broken pipe')) {
    return CdnProbeOutcome.reset;
  }
  if (t.contains('certificate')) return CdnProbeOutcome.certRejected;
  return duringTls ? CdnProbeOutcome.tlsError : CdnProbeOutcome.httpError;
}

class TlsCdnEdgeProber implements CdnEdgeProber {
  const TlsCdnEdgeProber({
    this.port = 443,
    this.connectTimeout = const Duration(seconds: 3),
    this.handshakeTimeout = const Duration(seconds: 4),
    this.httpTimeout = const Duration(seconds: 3),
  });

  final int port;
  final Duration connectTimeout;
  final Duration handshakeTimeout;
  final Duration httpTimeout;

  @override
  Future<CdnProbeResult> probe(
    String ip,
    String sni,
    CdnFamilySpec spec, {
    Future<void>? abort,
  }) async {
    CdnProbeResult res(CdnProbeOutcome o, {int? tls, int? total, String? d}) =>
        CdnProbeResult(
          ip: ip,
          sni: sni,
          family: spec.family,
          outcome: o,
          tlsMs: tls,
          totalMs: total,
          detail: d,
        );

    var aborted = false;
    RawSocket? live;
    RawSecureSocket? tlsLive;
    ConnectionTask<RawSocket>? connecting;
    abort?.then((_) {
      aborted = true;
      connecting?.cancel();
      live?.close();
      tlsLive?.close();
    });
    final watch = Stopwatch()..start();

    // ---- TCP
    RawSocket raw;
    try {
      final task = connecting = await RawSocket.startConnect(ip, port);
      if (aborted) task.cancel();
      raw = await task.socket.timeout(connectTimeout, onTimeout: () {
        task.cancel();
        throw TimeoutException('tcp');
      });
    } on TimeoutException {
      return res(aborted ? CdnProbeOutcome.cancelled : CdnProbeOutcome.timeout,
          d: 'tcp timeout');
    } catch (e) {
      if (aborted) return res(CdnProbeOutcome.cancelled);
      final o = cdnClassifyError(e, duringTls: false);
      return res(
          o == CdnProbeOutcome.unreachable ? o : CdnProbeOutcome.unreachable,
          d: 'tcp: $e');
    } finally {
      connecting = null;
    }
    if (aborted) {
      raw.close();
      return res(CdnProbeOutcome.cancelled);
    }
    live = raw;

    // ---- TLS (the core's rule: the SNI or an Akamai name)
    var rejected = false;
    final handshake = RawSecureSocket.secure(
      raw,
      host: sni,
      supportedProtocols: const ['http/1.1'],
      onBadCertificate: (cert) {
        final now = DateTime.now();
        final names = cdnCertNamesFromSubject(cert.subject);
        final inDate =
            cert.startValidity.isBefore(now) && cert.endValidity.isAfter(now);
        final selfSigned = cert.subject == cert.issuer;
        final ok = inDate && !selfSigned && cdnCertAccepted(sni, names);
        if (!ok) rejected = true;
        return ok;
      },
    );
    // A handshake that completes after we gave up on it is released.
    var abandoned = false;
    unawaited(handshake.then<void>((t) {
      if (abandoned) t.close();
    }, onError: (Object _) {}));
    RawSecureSocket tls;
    try {
      final t = await Future.any<RawSecureSocket?>([
        handshake,
        if (abort != null) abort.then<RawSecureSocket?>((_) => null),
      ]).timeout(handshakeTimeout);
      if (t == null || aborted) {
        abandoned = true;
        t?.close();
        raw.close();
        return res(CdnProbeOutcome.cancelled);
      }
      tls = tlsLive = t;
    } on TimeoutException {
      abandoned = true;
      raw.close();
      return res(aborted ? CdnProbeOutcome.cancelled : CdnProbeOutcome.timeout,
          d: 'tls timeout');
    } catch (e) {
      abandoned = true;
      raw.close();
      if (aborted) return res(CdnProbeOutcome.cancelled);
      return res(
          rejected
              ? CdnProbeOutcome.certRejected
              : cdnClassifyError(e, duringTls: true),
          d: 'tls: $e');
    }
    final tlsMs = watch.elapsedMilliseconds;

    // ---- HTTP: a fronted Host on the same CDN
    final request = utf8.encode('GET / HTTP/1.1\r\n'
        'Host: ${spec.httpHost}\r\n'
        'User-Agent: Mozilla/5.0\r\n'
        'Accept: */*\r\n'
        'Connection: close\r\n\r\n');
    final buf = BytesBuilder(copy: false);
    final done = Completer<String?>();
    var written = 0;
    late final StreamSubscription<RawSocketEvent> sub;
    sub = tls.listen(
      (ev) {
        if (ev == RawSocketEvent.write && written < request.length) {
          written += tls.write(request, written);
          if (written < request.length) tls.writeEventsEnabled = true;
        } else if (ev == RawSocketEvent.read) {
          final chunk = tls.read();
          if (chunk != null) buf.add(chunk);
          final text = latin1.decode(buf.toBytes(), allowInvalid: true);
          final end = text.indexOf('\r\n\r\n');
          if (end >= 0 && !done.isCompleted) done.complete(text.substring(0, end));
          if (buf.length > 16384 && !done.isCompleted) done.complete(null);
        } else if (ev == RawSocketEvent.readClosed ||
            ev == RawSocketEvent.closed) {
          if (!done.isCompleted) {
            final text = latin1.decode(buf.toBytes(), allowInvalid: true);
            final end = text.indexOf('\r\n\r\n');
            done.complete(end >= 0 ? text.substring(0, end) : null);
          }
        }
      },
      onError: (Object e) {
        if (!done.isCompleted) done.completeError(e);
      },
      cancelOnError: true,
    );
    try {
      final head = await Future.any<String?>([
        done.future,
        if (abort != null) abort.then<String?>((_) => throw StateError('abort')),
      ]).timeout(httpTimeout);
      final total = watch.elapsedMilliseconds;
      if (head == null) {
        return res(CdnProbeOutcome.httpError, tls: tlsMs, d: 'no http head');
      }
      final parsed = cdnParseHttpHead(head);
      if (parsed == null) {
        return res(CdnProbeOutcome.httpError, tls: tlsMs, d: 'not http');
      }
      final server = parsed.$2['server'] ?? '';
      if (!server.contains(spec.serverSignature)) {
        return res(CdnProbeOutcome.wrongServer,
            tls: tlsMs, total: total, d: 'server=$server');
      }
      return res(CdnProbeOutcome.ok,
          tls: tlsMs, total: total, d: 'http ${parsed.$1}');
    } on TimeoutException {
      return res(aborted ? CdnProbeOutcome.cancelled : CdnProbeOutcome.timeout,
          tls: tlsMs, d: 'http timeout');
    } catch (e) {
      if (aborted) return res(CdnProbeOutcome.cancelled);
      return res(cdnClassifyError(e, duringTls: false), tls: tlsMs, d: 'http: $e');
    } finally {
      await sub.cancel();
      tls.close();
    }
  }
}
