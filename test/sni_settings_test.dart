/// v1.1 (SNI round) — the MASQUE SNI picker + health test, the scan-reuse
/// setting, the manual endpoint and the v1 → v2 CoreSettings migration.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/sni_probe.dart';
import 'package:aethone/features/settings/sni_page.dart';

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

Widget _booth(Widget child) => MaterialApp(
      locale: const Locale('fa'),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

class _FakeProbe extends SniProbe {
  _FakeProbe(this.answers);

  final Map<String, SniProbeResult> answers;
  final List<String> asked = [];
  int closed = 0;

  @override
  Future<SniProbeResult> probe(String sni, CoreSettings core) async {
    asked.add(sni);
    return answers[sni] ??
        SniProbeResult(
          sni: sni,
          health: SniHealth.blocked,
          method: SniProbeMethod.tls,
        );
  }

  @override
  void close() => closed++;
}

SniProbeResult _ok(String sni, int ms) => SniProbeResult(
      sni: sni,
      health: SniHealth.healthy,
      latencyMs: ms,
      method: SniProbeMethod.core,
    );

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
      expect(c.masqueSnis, ['chatgpt.com']);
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
      expect(m.fragmentPreset, FragmentPreset.aggressive);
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

    test('SniTester: one at a time, best = lowest healthy latency, '
        'invalid names skipped, the probe released', () async {
      final probe = _FakeProbe({
        'chatgpt.com': _ok('chatgpt.com', 300),
        'grok.com': _ok('grok.com', 120),
      });
      final tester = SniTester(probe);
      expect(tester.best(), isNull);
      await tester.testAll(
        ['chatgpt.com', 'grok.com', 'www.cloudflare.com', '1.2.3.4', 'grok.com'],
        CoreSettings(),
      );
      expect(probe.asked, ['chatgpt.com', 'grok.com', 'www.cloudflare.com']);
      expect(tester.resultOf('www.cloudflare.com').health, SniHealth.blocked);
      expect(tester.resultOf('GROK.com').latencyMs, 120);
      expect(tester.resultOf('github.com').health, SniHealth.untested);
      expect(tester.best(), 'grok.com');
      expect(tester.busy, isFalse);
      expect(probe.closed, 1);
    });

    test('SniTester: cancel stops after the current name', () async {
      final gate = Completer<void>();
      final probe = _GatedProbe(gate.future);
      final tester = SniTester(probe);
      final run = tester.testAll(['a.com', 'b.com', 'c.com'], CoreSettings());
      await Future<void>.delayed(Duration.zero);
      expect(tester.busy, isTrue);
      expect(tester.resultOf('b.com').health, SniHealth.testing);
      tester.cancel();
      gate.complete();
      await run;
      expect(probe.asked, ['a.com']);
      expect(tester.resultOf('b.com').health, SniHealth.untested);
      expect(tester.busy, isFalse);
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
      expect(r.health, SniHealth.error, reason: r.detail);
    });
  });

  group('the SNI page', () {
    Future<ConnectionStore> pump(WidgetTester tester, SniProbe probe) async {
      tester.view.physicalSize = const Size(402 * 3, 874 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      await tester.pumpWidget(
        _booth(SniSettingsPage(store: store, probe: probe)),
      );
      await tester.pumpAndSettle();
      return store;
    }

    testWidgets('every preset is listed; the default is selected', (
      tester,
    ) async {
      final store = await pump(tester, _FakeProbe({}));
      for (final sni in kMasqueSniPresets) {
        expect(
          find.byKey(ValueKey('sni-row-$sni'), skipOffstage: false),
          findsOneWidget,
          reason: sni,
        );
      }
      expect(store.coreSettings.effectiveMasqueSni, 'chatgpt.com');
    });

    testWidgets('test all → statuses; pick the best → it is selected', (
      tester,
    ) async {
      final probe = _FakeProbe({
        'chatgpt.com': _ok('chatgpt.com', 400),
        'github.com': _ok('github.com', 90),
      });
      final store = await pump(tester, probe);
      await tester.tap(find.byKey(const ValueKey('action-sni-test-all')));
      await tester.pumpAndSettle();
      expect(probe.asked.length, kMasqueSniPresets.length);
      expect(find.textContaining('سالم · 90'), findsOneWidget);
      expect(find.textContaining('مسدود'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('action-sni-pick-best')));
      await tester.pumpAndSettle();
      expect(store.coreSettings.masqueSni, 'github.com');
    });

    testWidgets('pick the best with nothing healthy says so', (tester) async {
      final store = await pump(tester, _FakeProbe({}));
      await tester.tap(find.byKey(const ValueKey('action-sni-pick-best')));
      await tester.pumpAndSettle();
      expect(find.textContaining('هنوز نام سالمی'), findsOneWidget);
      expect(store.coreSettings.masqueSni, 'chatgpt.com');
    });

    testWidgets('a row tap selects; a row test tests that name only', (
      tester,
    ) async {
      final probe = _FakeProbe({'grok.com': _ok('grok.com', 150)});
      final store = await pump(tester, probe);
      final row = find.byKey(const ValueKey('sni-row-grok.com'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sni-test-grok.com')));
      await tester.pumpAndSettle();
      expect(probe.asked, ['grok.com']);
      expect(find.textContaining('سالم · 150'), findsOneWidget);
      // Aether 2.5.0 — a tap ADDS the name to the --masque-sni list…
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(store.coreSettings.masqueSnis, ['chatgpt.com', 'grok.com']);
      expect(store.coreSettings.masqueSni, 'chatgpt.com');
      // …a second tap removes it, and the last name can never be removed.
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(store.coreSettings.masqueSnis, ['chatgpt.com']);
      final first = find.byKey(const ValueKey('sni-row-chatgpt.com'));
      await tester.ensureVisible(first);
      await tester.pumpAndSettle();
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(store.coreSettings.masqueSnis, ['chatgpt.com']);
      expect(find.text('حداقل یک نام باید انتخاب بماند'), findsOneWidget);
    });

    testWidgets('custom: an IP is refused, a domain is applied', (
      tester,
    ) async {
      final store = await pump(tester, _FakeProbe({}));
      final field = find.byKey(const ValueKey('field-sni-custom'));
      await tester.ensureVisible(field);
      await tester.enterText(field, '104.16.0.1');
      await tester.pumpAndSettle();
      final apply = find.byKey(const ValueKey('action-sni-custom-apply'));
      await tester.ensureVisible(apply);
      await tester.pumpAndSettle();
      await tester.tap(apply);
      await tester.pumpAndSettle();
      expect(find.textContaining('فقط نام دامنه'), findsOneWidget);
      expect(store.coreSettings.masqueSni, 'chatgpt.com');

      await tester.enterText(field, 'My.Example.org');
      await tester.pumpAndSettle();
      await tester.ensureVisible(apply);
      await tester.pumpAndSettle();
      await tester.tap(apply);
      await tester.pumpAndSettle();
      // Aether 2.5.0 — a valid custom name joins the list.
      expect(store.coreSettings.masqueSnis, ['chatgpt.com', 'my.example.org']);
      expect(find.textContaining('فقط نام دامنه'), findsNothing);
      // The custom name heads the list, tagged.
      expect(
        find.byKey(const ValueKey('sni-row-my.example.org'),
            skipOffstage: false),
        findsOneWidget,
      );
    });
  });
}

class _GatedProbe extends SniProbe {
  _GatedProbe(this.gate);

  final Future<void> gate;
  final List<String> asked = [];

  @override
  Future<SniProbeResult> probe(String sni, CoreSettings core) async {
    asked.add(sni);
    await gate;
    return SniProbeResult(sni: sni, health: SniHealth.blocked);
  }
}
