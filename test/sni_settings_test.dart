/// v1.1 (SNI round) — the MASQUE SNI picker + health test, the scan-reuse
/// setting, the manual endpoint and the v1 → v2 CoreSettings migration.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/sni_probe.dart';

const _certPem = r"""-----BEGIN CERTIFICATE-----
MIIC/zCCAeegAwIBAgIUAuvD5msoEnPElkYgp6Fou29F5VMwDQYJKoZIhvcNAQEL
BQAwDzENMAsGA1UEAwwEdGVzdDAeFw0yNjEyMTAxNTIyMzRaFw0zNjEyMDcxNTIy
MzRaMA8xDTALBgNVBAMMBHRlc3QwggEiMA0GCSqGSIb3DQEBAQUAA4IBDwAwggEK
AoIBAQDwMBX/xfB62rrjK4kN7DJv2qsXEGvVCEkbpsVRMojoQaOjn5P0l4Rf58q6
1ezCW5X6goMMYGZ0zIrS/CXhNmriBDXUXf2RYbXOd0JYpsr5h383MoqzYMR2nhqP
nNgXpcGfRfxwulNyzPPyWrcVxMneeIe/hX8l2rlhuRRPsyh6noz6gxpa69ASmb11
GDbw6J7gsRo+0qdg9UfhGg0ISn4cozTXrmj+qEIsi0GwtolsOsiSYfKRA/DcC0Nf
ub+FjErdA4s1c+zFMyxt71fZgraj7Nlc1xVwOgNtZe+WvhlzNTGsmLRnSAxO8KPV
1YHcvhWSZdTY/aZAqj1fD0cCLiH7AgMBAAGjUzBRMB0GA1UdDgQWBBRDtCEp9Ql6
vB1AteKiBpmVw4CH+zAfBgNVHSMEGDAWgBRDtCEp9Ql6vB1AteKiBpmVw4CH+zAP
BgNVHRMBAf8EBTADAQH/MA0GCSqGSIb3DQEBCwUAA4IBAQBc/yTSE40YLBUklOhN
lpQI+C1+mRbGC55mhJ/f/RGQBiwWxQDbbIzEb9XB6J+l4aK4JoheaTvt7JnCSlyp
RfScnL0m8KyQwx97Mxb9DWn5EukkP8/4uT+UPESqxeaDmT/GV9vo1B8vE2kheXXN
WIe9afcGNPUierGr4746+F2JgOM4eK7PfUFcVRNSPm0OjfE/LGLaM9JXnIzv65Ef
lgdvziC4YLCJNIMvqNh16lRgPSLPaXxzX5nyE3AGl6J6Xrf0fZmPk2CdTtQ+Sv/4
rfKigHoNcQ4e5XxHwEitvFY//NITpUJVBMP01+SjqvwazzvvY0Q69CZfrotb03+7
ECMR
-----END CERTIFICATE-----""";
const _keyPem = r"""-----BEGIN PRIVATE KEY-----
MIIEvAIBADANBgkqhkiG9w0BAQEFAASCBKYwggSiAgEAAoIBAQDwMBX/xfB62rrj
K4kN7DJv2qsXEGvVCEkbpsVRMojoQaOjn5P0l4Rf58q61ezCW5X6goMMYGZ0zIrS
/CXhNmriBDXUXf2RYbXOd0JYpsr5h383MoqzYMR2nhqPnNgXpcGfRfxwulNyzPPy
WrcVxMneeIe/hX8l2rlhuRRPsyh6noz6gxpa69ASmb11GDbw6J7gsRo+0qdg9Ufh
Gg0ISn4cozTXrmj+qEIsi0GwtolsOsiSYfKRA/DcC0Nfub+FjErdA4s1c+zFMyxt
71fZgraj7Nlc1xVwOgNtZe+WvhlzNTGsmLRnSAxO8KPV1YHcvhWSZdTY/aZAqj1f
D0cCLiH7AgMBAAECggEABOW+G321b+CnRq8iRGEbppGekA669b7Amt2iKiWUV0QE
90OinsfUhtrkYXEWOq2AyxK/lra3SbKX/0HtiQBbWpA8A4053xQcD5sst6XWMqzs
6G4eS0nYVHpxz5oJNlls/F3op7XGfzgNnoeNMlaIyGf/WjJ5i4bzsiBPeTaNraS+
3JVI9vd+9zkaWRdOhPBHCEKtbmrnsjAalwSZ3M/Eg2HSLHBgALFgdafXOxYu913t
50CpO4sjOIyNPzkugY59Ju8/snhvDY8BvZi42OqTVHqY7obEO/4SGqU6/qeBKAGr
qQceJ6fUgsf/jsSc+Z0fgvMZhJ62r71lSxvGZsIb6QKBgQD/tI7f//o3BRKfwDFN
k5ALnRNaX6bUT1NReYgZLZ/75nadBJpQRpl6sto4IGZL5KgoHZjdLddKues6DeQZ
PY6AZcZ+sXCcwV+zRDU5cVKYsFwztetQA63l0k3IcQZK+YqqNgroJw97i0Jf/l1Y
b7LQ69Yb95V/hM2BcpN3cXFAGQKBgQDwdvMbjzZskNak0yQZJ1KkXUkEm/+bTZhj
WS9G0oS01cSJ56ADmDP0H/8lAtB4PL6xxyZdF7M3mQpLJjBHBf7EKJP/hfYIMgWv
VuNbL5yieMLRddv5T16i/tv9tn2MBCZPskCioIJATR0twnp9ovjuAc5L3wte81OF
yMLdFYjlMwKBgHG+/wNz2flZn1RC6Wup5ZzU7cP44rx04QpQNpOEsTMb7M2iO4bU
MPfc0ae/+eFuwMK/j71r4+ZQ1+uGPF5h/J7vJyI6im6gspKLF+YKnARiB1HVbey1
BklCiOlOJc96PA3FZoqovYFmjEspWpq5bWD0V9UvCGimSch4kFLEuu0ZAoGAXmsG
WArqnsRcU4nIQcwr6ffrBNFQEyXrsQ7CvndIvky1iESXkvG/bJrnrxukyaFoaxu8
V49Hwovn+8v55tlWyKT6P7nU+jDSBKAEU7ilMzJhpKc3gXQFv9B8humR8FlsxZxD
PtfxbNgane4f9Jb6UVIKM8ZXi6fVYtGKmg6rmvsCgYBzZNNleyuwixXWQsO7qVSs
AWlPgQ0JdXuXX5FlgLY0mqebSZIzPN4c9y3OgCEJJ2HPUuIdiNEDAoC6mZY3VLr3
5KEWE1QdxhKEnoA3tWvg0sL9I/ZCEBM+Nw0MyqA2ny+rsnIU7CjOZ3ymPABGRvSy
K7qmFt6aEyNkqbSyAVJf8Q==
-----END PRIVATE KEY-----""";

void main() {
  group('SNI validation (mirrors the core: quic.rs masque_sni_of)', () {
    test('domains pass, IPs and junk do not', () {
      for (final good in [
        'chatgpt.com',
        'www.chatgpt.com',
        'Tcr9i.Chat.OpenAI.com',
        'qaraati.ir',
        'example.com.',
        'a_b.example.org',
      ]) {
        expect(isValidSni(good), isTrue, reason: good);
      }
      for (final bad in [
        '',
        '   ',
        'localhost',
        '1.2.3.4',
        '2606:4700::1',
        '[::1]',
        'exa mple.com',
        'https://chatgpt.com',
        'chatgpt.com/path',
        '-bad.com',
        'bad-.com',
        'example.123',
        'a..b.com',
        '${'a' * 64}.com',
      ]) {
        expect(isValidSni(bad), isFalse, reason: bad);
      }
      expect(normalizeSni(' ChatGPT.com. '), 'chatgpt.com');
    });

    test('the preset list is de-duplicated, valid, default first, core '
        'default kept', () {
      expect(kMasqueSniPresets.toSet().length, kMasqueSniPresets.length);
      expect(kMasqueSniPresets.every(isValidSni), isTrue);
      expect(kMasqueSniPresets.first, kDefaultMasqueSni);
      expect(kDefaultMasqueSni, 'chatgpt.com');
      expect(kMasqueSniPresets, contains(kCoreDefaultMasqueSni));
      expect(kCoreDefaultMasqueSni, 'www.cloudflare.com');
      expect(kMasqueSniPresets.length, 30);
    });

    test('manual peer validation (Rust SocketAddr shape)', () {
      for (final good in [
        '162.159.198.2:443',
        '1.1.1.1:2408',
        '[2606:4700:102::3]:443',
      ]) {
        expect(isValidPeer(good), isTrue, reason: good);
      }
      for (final bad in [
        '',
        '162.159.198.2',
        '162.159.198.2:0',
        '162.159.198.2:70000',
        'host.example:443',
        '2606:4700:102::3:443',
        '[1.2.3.4]:443',
        '1.2.3.4:44a',
        '1.2.3.4:0443',
      ]) {
        expect(isValidPeer(bad), isFalse, reason: bad);
      }
    });
  });

  group('CoreSettings v1 → v2 migration', () {
    test('a fresh object: reuse on, chatgpt.com, no peer, v3', () {
      final c = CoreSettings();
      expect(c.reuseLastScan, isTrue);
      expect(c.masqueSni, 'chatgpt.com');
      expect(c.manualPeer, isEmpty);
      expect(c.chromeFingerprint, isFalse);
      expect(c.toJson()['v'], 3);
      expect(c.masqueSnis, defaultSniSelection()); // S3.11 item 3
    });

    test('a v1 blob with the old empty SNI takes the new default; the '
        'retired keys are ignored, the rest is kept', () {
      final m = CoreSettings.fromJson({
        'v': 1,
        'fragmentPreset': 'aggressive',
        'masqueSni': '',
        'tlsCustom': true,
        'disableGrease': true,
        'ciphers13': 'TLS_AES_128_GCM_SHA256',
        'perf': 'low',
        'keepalive': 25,
        'echDomain': 'x.example',
        'noize': 'gfw',
        'tlsVerify': true,
      });
      // S3.10 (item 15): a stored fragment preset is dropped (always off).
      expect(m.fragmentPreset, FragmentPreset.off);
      expect(m.noize, NoizeProfile.gfw);
      expect(m.tlsVerify, isTrue);
      expect(m.masqueSni, 'chatgpt.com');
      expect(m.reuseLastScan, isTrue);
      final json = m.toJson();
      for (final gone in const [
        'tlsCustom',
        'disableGrease',
        'ciphers13',
        'perf',
        'keepalive',
        'echDomain',
      ]) {
        expect(json.containsKey(gone), isFalse, reason: gone);
      }
    });

    test('a v1 SNI is kept only when it was really in effect', () {
      expect(
        CoreSettings.fromJson({
          'v': 1,
          'tlsCustom': true,
          'masqueSni': 'grok.com',
        }).masqueSni,
        'grok.com',
      );
      // v1 ignored masqueSni without «custom TLS» — it never reached the core.
      expect(
        CoreSettings.fromJson({'v': 1, 'masqueSni': 'grok.com'}).masqueSni,
        'chatgpt.com',
      );
      // An invalid v1 value (the core would refuse to start) is dropped.
      expect(
        CoreSettings.fromJson({
          'v': 1,
          'tlsCustom': true,
          'masqueSni': '1.2.3.4',
        }).masqueSni,
        'chatgpt.com',
      );
    });

    test('a v2 blob keeps the explicit pick, the core default included', () {
      final c = CoreSettings()
        ..masqueSni = 'www.cloudflare.com'
        ..reuseLastScan = false
        ..manualPeer = '162.159.198.2:443'
        ..chromeFingerprint = true;
      final back = CoreSettings.fromJson(
        (jsonDecode(c.encode()) as Map).cast<String, dynamic>(),
      );
      expect(back.masqueSni, 'www.cloudflare.com');
      expect(back.reuseLastScan, isFalse);
      expect(back.manualPeer, '162.159.198.2:443');
      expect(back.chromeFingerprint, isTrue);
      expect(back, c);
      // An invalid stored peer is dropped (never reaches --peer).
      expect(
        CoreSettings.fromJson({'v': 2, 'manualPeer': 'nope'}).manualPeer,
        isEmpty,
      );
    });

    test('an unknown future version still falls back to the defaults', () {
      expect(CoreSettings.fromJson({'v': 99, 'reuseLastScan': false}),
          CoreSettings());
    });
  });

  group('the SNI test', () {
    test('the gateway comes from the core\'s lastconn file', () {
      expect(sniProbePeerFrom(null), kSniProbeFallbackPeer);
      expect(sniProbePeerFrom('garbage'), kSniProbeFallbackPeer);
      expect(
        sniProbePeerFrom('peer = "162.159.198.7:443"\nprofile = "x"\n'
            'carrier = "masque-h2"\nrecent = []\n'),
        '162.159.198.7:443',
      );
      // An HTTP/3 gateway keeps its address; HTTP/2 rides TCP 443.
      expect(
        sniProbePeerFrom('peer = "162.159.198.7:8443"\n'
            'carrier = "masque-h3"\n'),
        '162.159.198.7:443',
      );
      expect(
        sniProbePeerFrom('peer = "[2606:4700:102::7]:500"\n'),
        '[2606:4700:102::7]:443',
      );
    });

    test('TLS fallback: a completed h2 handshake is healthy', () async {
      final ctx = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(_certPem))
        ..usePrivateKeyBytes(utf8.encode(_keyPem))
        ..setAlpnProtocols(['h2'], true);
      final server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        ctx,
      );
      String? seenAlpn;
      server.listen(
        (s) {
          seenAlpn = s.selectedProtocol;
          s.listen((_) {}, onError: (_) {}, cancelOnError: true);
        },
        onError: (_) {},
      );
      final r = await probeTls(
        'chatgpt.com',
        '127.0.0.1:443',
        port: server.port,
      );
      await server.close();
      expect(r.health, SniHealth.healthy, reason: r.detail);
      expect(r.method, SniProbeMethod.tls);
      expect(r.latencyMs, isNotNull);
      expect(r.detail, contains('alpn=h2'));
      expect(seenAlpn, anyOf('h2', isNull));
    });

    test('TLS fallback: a reset after the ClientHello reads blocked', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) {
        s.listen((_) => s.destroy()); // the DPI's reset on the ClientHello
      });
      final r = await probeTls(
        'www.cloudflare.com',
        '127.0.0.1:443',
        port: server.port,
      );
      await server.close();
      expect(r.health, SniHealth.blocked, reason: r.detail);
    });

    test('TLS fallback: silence reads as no answer', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final held = <Socket>[];
      server.listen(held.add); // accepts, never answers
      final r = await probeTls(
        'chatgpt.com',
        '127.0.0.1:443',
        port: server.port,
        handshakeTimeout: const Duration(milliseconds: 400),
      );
      for (final s in held) {
        s.destroy();
      }
      await server.close();
      expect(r.health, SniHealth.timeout, reason: r.detail);
    });

    test('TLS fallback: an unreachable gateway is not blamed on the SNI',
        () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      final r = await probeTls('chatgpt.com', '127.0.0.1:443', port: port);
      // SNI Manager 2.0: classified as a network/gateway error (still
      // never blamed on the name).
      expect(r.health, SniHealth.networkError, reason: r.detail);
    });
  });
  // SNI Manager 2.0 — the page and the scan runner are covered by
  // test/sni_page_test.dart and test/sni_scan_test.dart (the old page
  // behaviours — auto-select on add / pick-best, a selection that could
  // never be empty — were replaced by the manager's rules).
}
