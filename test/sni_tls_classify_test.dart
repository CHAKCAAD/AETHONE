// SNI Scanner 2.1: the TLS fallback claims no more than its evidence.
// Real loopback sockets for the reset / garbage / cancel cases; the error
// classifier is also tested directly.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/sni_probe.dart';
import 'package:aethone/connection/sni_scan.dart';

SocketException _sock(int errno, String msg) =>
    SocketException(msg, osError: OSError(msg, errno));

void main() {
  group('classifyTlsFailure', () {
    test('network path errors → networkError', () {
      expect(
        classifyTlsFailure(_sock(101, 'Network is unreachable')),
        SniHealth.networkError,
      );
      expect(
        classifyTlsFailure(_sock(113, 'No route to host')),
        SniHealth.networkError,
      );
      expect(
        classifyTlsFailure(_sock(100, 'Network is down')),
        SniHealth.networkError,
      );
      expect(
        classifyTlsFailure(const SocketException('Failed host lookup')),
        SniHealth.networkError,
      );
    });

    test('a reset / closed handshake → blocked', () {
      expect(
        classifyTlsFailure(_sock(104, 'Connection reset by peer')),
        SniHealth.blocked,
      );
      expect(classifyTlsFailure(_sock(32, 'Broken pipe')), SniHealth.blocked);
      expect(
        classifyTlsFailure(
          const HandshakeException('Connection terminated during handshake'),
        ),
        SniHealth.blocked,
      );
    });

    test('an ambiguous TLS failure is NOT called blocked', () {
      expect(
        classifyTlsFailure(
          const HandshakeException(
            'Handshake error in client',
            OSError('WRONG_VERSION_NUMBER(tls_record.cc:242)', 268435703),
          ),
        ),
        SniHealth.handshakeError,
      );
      expect(
        classifyTlsFailure(const TlsException('alert: protocol version')),
        SniHealth.handshakeError,
      );
      expect(
        classifyTlsFailure(StateError('who knows')),
        SniHealth.handshakeError,
      );
    });

    test('the card vocabulary has its own state for it', () {
      expect(
        statusOfProbe(
          const SniProbeResult(sni: 'a.com', health: SniHealth.handshakeError),
        ),
        SniScanStatus.handshakeError,
      );
    });
  });

  group('probeTls on real sockets', () {
    test('a TCP RST during the handshake reads blocked', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) {
        // SO_LINGER {on, 0}: close() sends RST instead of FIN.
        s.setRawOption(
          RawSocketOption(
            RawSocketOption.levelSocket,
            Platform.isMacOS ? 0x80 : 13,
            Uint8List(8)..[0] = 1,
          ),
        );
        s.listen((_) => s.destroy(), onError: (_) {});
      });
      final r = await probeTls(
        'blocked.example',
        '127.0.0.1:443',
        port: server.port,
      );
      await server.close();
      expect(r.health, SniHealth.blocked, reason: r.detail);
    }, skip: Platform.isWindows ? 'SO_LINGER layout differs' : false);

    test('a non-TLS answer reads handshakeError, not blocked', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) {
        s.listen((_) {
          s.add(
            'HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n'.codeUnits,
          );
        }, onError: (_) {});
      });
      final r = await probeTls(
        'odd.example',
        '127.0.0.1:443',
        port: server.port,
      );
      await server.close();
      expect(r.health, SniHealth.handshakeError, reason: r.detail);
    });

    test('a refused gateway is a network error (never the name)', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      final r = await probeTls('a.example', '127.0.0.1:443', port: port);
      expect(r.health, SniHealth.networkError, reason: r.detail);
    });

    test('a silent TCP connect ends as timeout (or unreachable), never '
        'blocked', () async {
      final r = await probeTls(
        'a.example',
        '10.255.255.1:443',
        connectTimeout: const Duration(milliseconds: 300),
      );
      expect(
        r.health,
        anyOf(SniHealth.timeout, SniHealth.networkError),
        reason: r.detail,
      );
    });

    test(
      'cancel during the TCP connect is immediate and not a failure',
      () async {
        final abort = Completer<void>();
        final watch = Stopwatch()..start();
        final f = probeTls(
          'a.example',
          '10.255.255.1:443',
          connectTimeout: const Duration(seconds: 20),
          abort: abort.future,
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        abort.complete();
        final r = await f;
        expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
        // When the sandbox has no route the connect may already have failed
        // before the abort; it is never blocked.
        expect(
          r.health,
          anyOf(SniHealth.cancelled, SniHealth.networkError),
          reason: r.detail,
        );
      },
    );

    test(
      'cancel during a silent handshake is immediate (socket released)',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final held = <Socket>[];
        final closed = Completer<void>();
        server.listen((s) {
          held.add(s);
          s.listen(
            (_) {},
            onDone: () {
              if (!closed.isCompleted) closed.complete();
            },
            onError: (_) {
              if (!closed.isCompleted) closed.complete();
            },
          );
        });
        final abort = Completer<void>();
        final f = probeTls(
          'a.example',
          '127.0.0.1:443',
          port: server.port,
          handshakeTimeout: const Duration(seconds: 20),
          abort: abort.future,
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final watch = Stopwatch()..start();
        abort.complete();
        final r = await f;
        expect(r.health, SniHealth.cancelled);
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
        // The client side really closed its socket.
        await closed.future.timeout(const Duration(seconds: 3));
        for (final s in held) {
          s.destroy();
        }
        await server.close();
      },
    );
  });
}
