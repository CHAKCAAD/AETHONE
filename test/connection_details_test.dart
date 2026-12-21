// Connection details — the parsers behind the «Connection details» sheet
// (lib/connection/connection_details.dart) and the core patch they read
// (scripts/aether-connection-info.patch).
import 'dart:io';

import 'package:aethone/connection/connection_details.dart';
import 'package:flutter_test/flutter_test.dart';

const _masqueLine =
    '[2026-12-16T22:34:43Z INFO  aether::modes::masque] [+] [connection] '
    'hop=masque carrier=masque-h3 transport=udp peer=162.159.198.1:443 '
    'sni=www.cloudflare.com';

void main() {
  group('splitHostPort', () {
    test('IPv4 with and without a port', () {
      expect(ConnectionDetailsParser.splitHostPort('1.2.3.4:2408'),
          ('1.2.3.4', 2408));
      expect(ConnectionDetailsParser.splitHostPort('1.2.3.4'), ('1.2.3.4', null));
    });
    test('IPv6, bracketed with a port and bare', () {
      expect(ConnectionDetailsParser.splitHostPort('[2606:4700:103::1]:443'),
          ('2606:4700:103::1', 443));
      expect(ConnectionDetailsParser.splitHostPort('2606:4700:103::1'),
          ('2606:4700:103::1', null));
    });
    test('garbage is refused', () {
      expect(ConnectionDetailsParser.splitHostPort(''), isNull);
      expect(ConnectionDetailsParser.splitHostPort('1.2.3.4:x'), isNull);
      expect(ConnectionDetailsParser.splitHostPort('[::1'), isNull);
    });
  });

  group('core [connection] lines', () {
    test('one MASQUE hop: gateway, port, SNI, carrier, transport', () {
      final hops = ConnectionDetailsParser.parseCoreLines(_masqueLine);
      expect(hops, [
        const ConnectionHop(
          role: 'masque',
          host: '162.159.198.1',
          port: 443,
          carrier: 'masque-h3',
          transport: 'udp',
          sni: 'www.cloudflare.com',
        ),
      ]);
      expect(hops.single.address, '162.159.198.1:443');
    });

    test('masque-in-masque: outer first, a reconnect keeps the latest', () {
      const log = '''
[+] [connection] hop=outer carrier=masque-h2 transport=tcp peer=1.1.1.1:443 sni=a.example
[+] [connection] hop=inner carrier=masque-h2 transport=tcp peer=[2606:4700::2]:8443 sni=a.example
[-] MASQUE tunnel ended: boom; reconnecting
[+] [connection] hop=outer carrier=masque-h2 transport=tcp peer=3.3.3.3:443 sni=b.example
''';
      final hops = ConnectionDetailsParser.parseCoreLines(log);
      expect(hops.map((h) => h.role), ['outer', 'inner']);
      expect(hops.first.address, '3.3.3.3:443');
      expect(hops.first.sni, 'b.example');
      expect(hops.last.address, '[2606:4700::2]:8443');
    });

    test('the line the patch prints is the line the app parses', () {
      final patch =
          File('scripts/aether-connection-info.patch').readAsStringSync();
      // The core's own unit test pins these exact strings.
      const pinned = [
        '[+] [connection] hop=masque carrier=masque-h3 transport=udp peer=162.159.198.1:443 sni=www.cloudflare.com',
        '[+] [connection] hop=inner carrier=masque-h2 transport=tcp peer=[2606:4700:103::1]:443 sni=cdnjs.cloudflare.com',
      ];
      for (final line in pinned) {
        expect(patch, contains(line));
        expect(ConnectionDetailsParser.parseCoreLines(line), hasLength(1));
      }
    });
  });

  group('lastconn.toml', () {
    test('MASQUE: gateway, SNI, carrier, profile', () {
      const toml = '''
peer = "162.159.192.7:2408"
profile = "firewall"
carrier = "masque-h3"
recent = ["162.159.192.7:2408", "162.159.192.9:443"]
sni = "cdnjs.cloudflare.com"
opener = "chrome"
''';
      final saved = ConnectionDetailsParser.parseLastconn(toml)!;
      expect(saved.hop.address, '162.159.192.7:2408');
      expect(saved.hop.sni, 'cdnjs.cloudflare.com');
      expect(saved.hop.carrier, 'masque-h3');
      expect(saved.hop.transport, 'udp');
      expect(saved.hop.role, 'masque');
      expect(saved.profile, 'firewall');
    });

    test('WireGuard: gateway only, no SNI', () {
      const toml = 'peer = "162.159.192.1:2408"\n'
          'profile = "balanced"\ncarrier = "wireguard"\n';
      final saved = ConnectionDetailsParser.parseLastconn(toml)!;
      expect(saved.hop.role, 'wireguard');
      expect(saved.hop.sni, isNull);
      expect(saved.hop.transport, 'udp');
    });

    test('no usable peer ⇒ null', () {
      expect(ConnectionDetailsParser.parseLastconn('profile = "x"\n'), isNull);
      expect(ConnectionDetailsParser.parseLastconn('peer = "nope:x"\n'), isNull);
    });
  });

  group('resolve', () {
    test('core lines win; the saved profile joins its own gateway', () {
      final d = ConnectionDetailsParser.resolve(
        sessionLog: _masqueLine,
        lastconnToml: 'peer = "162.159.198.1:443"\nprofile = "gfw"\n'
            'carrier = "masque-h3"\nsni = "www.cloudflare.com"\n',
      )!;
      expect(d.source, ConnectionDetailsSource.coreLine);
      expect(d.obfsProfile, 'gfw');
      expect(d.hops.single.sni, 'www.cloudflare.com');
    });

    test('a profile saved with another gateway is not borrowed', () {
      final d = ConnectionDetailsParser.resolve(
        sessionLog: _masqueLine,
        lastconnToml: 'peer = "9.9.9.9:443"\nprofile = "gfw"\n',
      )!;
      expect(d.obfsProfile, isNull);
    });

    test('lastconn when the core printed no line', () {
      final d = ConnectionDetailsParser.resolve(
        sessionLog: '[+] using cloudflare edge 1.1.1.1:443\n',
        lastconnToml: 'peer = "1.1.1.1:443"\ncarrier = "masque-h2"\n'
            'sni = "x.example"\n',
      )!;
      expect(d.source, ConnectionDetailsSource.lastconn);
      expect(d.hops.single.transport, 'tcp');
      expect(d.hops.single.sni, 'x.example');
    });

    test('stock log lines last: the edge, then the psiphon server', () {
      final d = ConnectionDetailsParser.resolve(
        sessionLog: '[+] using cloudflare edge 1.1.1.1:443\n'
            '[+] psiphon reached a server at 5.6.7.8\n',
      )!;
      expect(d.source, ConnectionDetailsSource.logLine);
      expect(d.hops.map((h) => h.role), ['masque', 'psiphon']);
      expect(d.hops.last.port, isNull);
    });

    test('nothing ⇒ null, never a guess', () {
      expect(ConnectionDetailsParser.resolve(sessionLog: 'hello\n'), isNull);
    });
  });

  group('sessionSlice', () {
    test('only the bytes the capture grew by', () {
      const tail = 'old line\nnew line\n';
      expect(ConnectionDetailsParser.sessionSlice(tail, 100, 109), 'new line\n');
    });
    test('multi-byte text is cut by bytes, not characters', () {
      const tail = 'قدیمی\nnew\n';
      expect(ConnectionDetailsParser.sessionSlice(tail, 0, 4), 'new\n');
    });
    test('a shrunk capture (rotation/clear) keeps the whole tail', () {
      expect(ConnectionDetailsParser.sessionSlice('abc', 500, 10), 'abc');
    });
    test('no growth ⇒ nothing', () {
      expect(ConnectionDetailsParser.sessionSlice('abc', 10, 10), '');
    });
  });

  test('every core build applies the connection-info patch', () {
    for (final path in const [
      'scripts/build_native.sh',
      'scripts/build_native_desktop.sh',
      '.github/workflows/native-ci.yml',
    ]) {
      final s = File(path).readAsStringSync();
      expect(s, contains('aether-connection-info.patch'), reason: path);
      expect(s.indexOf('aether-connection-info.patch'),
          greaterThan(s.indexOf('aether-battery.patch')),
          reason: '$path: applied after the battery patch');
    }
    for (final path in const [
      'scripts/build_native.sh',
      'scripts/build_native_desktop.sh',
    ]) {
      expect(File(path).readAsStringSync(),
          contains('aether/src/modes/masque.rs aether/src/modes/mim.rs'),
          reason: '$path resets the patched files first');
    }
  });

  test('clipboard text names every field it knows', () {
    final d = ConnectionDetailsParser.resolve(sessionLog: _masqueLine)!
        .withExit(exitIp: '104.28.1.1', exitColo: 'FRA', pingMs: 120);
    final text = d.toClipboardText();
    expect(text, contains('ip: 162.159.198.1'));
    expect(text, contains('port: 443'));
    expect(text, contains('sni: www.cloudflare.com'));
    expect(text, contains('exit ip: 104.28.1.1'));
    expect(text, contains('exit colo: FRA'));
  });
}
