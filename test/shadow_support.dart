// Shadow Mode test support: a scriptable fake engine listener (SOCKS5 on
// 127.0.0.1, ephemeral port) that answers the controlled destinations the
// way the real endpoints do — or fails the way an engine/destination can.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class FakeEngine {
  FakeEngine._(this._server);

  final ServerSocket _server;
  int get port => _server.port;

  /// SOCKS reply code for CONNECT (0 = success).
  int replyCode = 0;

  /// Per-host reply code overrides.
  final Map<String, int> replyFor = {};

  /// `warp=` value of the trace body.
  String warp = 'on';

  /// Delay before the HTTP response (simulates path latency).
  Duration delay = Duration.zero;

  /// Never answer the HTTP request (timeout).
  bool hang = false;

  /// Answer every request with a block page (captive/middlebox).
  bool blockPage = false;

  /// Require RFC 1929 username/password.
  String? requirePassword;

  /// Close the connection right after accept (crashing engine).
  bool dropOnAccept = false;

  int accepted = 0;
  final List<String> connectHosts = [];
  final List<String> requests = [];
  final Set<Socket> _open = {};
  int get openConnections => _open.length;

  static Future<FakeEngine> start({int port = 0}) async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    final e = FakeEngine._(s);
    s.listen(e._handle);
    return e;
  }

  Future<void> close() async {
    for (final s in _open.toList()) {
      s.destroy();
    }
    await _server.close();
  }

  Future<void> _handle(Socket s) async {
    accepted++;
    _open.add(s);
    unawaited(s.done.then((_) {}, onError: (_) {}).whenComplete(() => _open.remove(s)));
    if (dropOnAccept) {
      s.destroy();
      _open.remove(s);
      return;
    }
    final buf = BytesBuilder();
    final it = StreamIterator<Uint8List>(s);
    Future<List<int>> need(int n) async {
      while (buf.length < n) {
        if (!await it.moveNext()) throw const SocketException('closed');
        buf.add(it.current);
      }
      final all = buf.takeBytes();
      buf.add(all.sublist(n));
      return all.sublist(0, n);
    }

    try {
      final g = await need(2);
      final methods = await need(g[1]);
      if (requirePassword != null) {
        if (!methods.contains(0x02)) {
          s.add([0x05, 0xff]);
          await s.flush();
          s.destroy();
          return;
        }
        s.add([0x05, 0x02]);
        final v = await need(2);
        await need(v[1]);
        final pl = (await need(1))[0];
        final pass = utf8.decode(await need(pl));
        final ok = pass == requirePassword;
        s.add([0x01, ok ? 0x00 : 0x01]);
        if (!ok) {
          await s.flush();
          s.destroy();
          return;
        }
      } else {
        s.add([0x05, 0x00]);
      }
      final h = await need(4);
      String host;
      if (h[3] == 0x03) {
        final l = (await need(1))[0];
        host = ascii.decode(await need(l));
      } else {
        host = 'ip';
        await need(h[3] == 0x01 ? 4 : 16);
      }
      await need(2);
      connectHosts.add(host);
      final code = replyFor[host] ?? replyCode;
      s.add([0x05, code, 0x00, 0x01, 127, 0, 0, 1, 0, 0]);
      if (code != 0) {
        await s.flush();
        s.destroy();
        return;
      }
      // read the HTTP request
      final req = StringBuffer();
      while (!req.toString().contains('\r\n\r\n')) {
        req.write(latin1.decode(await need(1)));
      }
      requests.add(req.toString());
      if (hang) {
        // never answer; notice when the client goes away
        while (await it.moveNext()) {}
        s.destroy();
        _open.remove(s);
        return;
      }
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      String resp;
      if (blockPage) {
        resp = 'HTTP/1.1 200 OK\r\n\r\n<html>blocked</html>';
      } else if (host == 'www.cloudflare.com') {
        resp = 'HTTP/1.1 200 OK\r\n\r\nfl=1\nip=203.0.113.9\nloc=DE\nwarp=$warp\n';
      } else if (host == 'www.msftconnecttest.com') {
        resp = 'HTTP/1.1 200 OK\r\n\r\nMicrosoft Connect Test';
      } else if (host == 'captive.apple.com') {
        resp = 'HTTP/1.1 200 OK\r\n\r\n<HTML>Success</HTML>';
      } else {
        resp = 'HTTP/1.1 204 No Content\r\n\r\n';
      }
      s.add(latin1.encode(resp));
      await s.flush();
      await s.close();
    } catch (_) {
      s.destroy();
    }
  }
}

/// A port nothing listens on (bound then released).
Future<int> deadPort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final p = s.port;
  await s.close();
  return p;
}
