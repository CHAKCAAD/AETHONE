/// Pro mode (blob schema 4) — the model, its validation, the folding into
/// the Aether 2.5.0 CLI / env, the protocol gating, and the hard
/// regression: every pre-Pro blob produces BYTE-IDENTICAL arguments and no
/// new environment (fixture frozen from the 1.0.6 build, 095f7d4c; re-dumped
/// 2026-12-20 on the post-D9 merge: the only differences from 1.0.6 are the
/// post-D9 behaviour changes — the reverse hybrids run their WARP leg over
/// HTTP/2 through the SOCKS hop, and the Tor/Psiphon overlays now pass the
/// user's upstream proxy (audit D9). The Pro merge itself changed 0 of the
/// 1008 argument lists.)
library;

import 'dart:convert';
import 'dart:io';

import 'package:aethone/connection/aether_env.dart' show aetherEnvVars;
import 'package:aethone/connection/core_pro_settings.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/tor_exe.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

// The same matrix test/fixtures/core_args_v106.json was dumped with.
const _blobs = <String, Map<String, dynamic>>{
  'fresh': {},
  'v1-old': {'v': 1, 'tlsCustom': true, 'masqueSni': 'grok.com', 'chromeFingerprint': true, 'perf': 'low'},
  'v2': {'v': 2, 'masqueSni': 'chess.com', 'h2Transport': true, 'noize': 'gfw', 'logLevel': 'debug'},
  'v3-chrome': {'v': 3, 'chromeFingerprint': true, 'tlsVerify': true, 'masqueSnis': ['chatgpt.com', 'grok.com']},
  'v3-ech': {'v': 3, 'echMode': 'auto', 'echDns': 'https://1.1.1.1/dns-query', 'ipVersion': 'dual', 'quicV2': false},
  'v3-ech-manual': {'v': 3, 'echMode': 'manual', 'echKey': 'AEDWabc=', 'ipVersion': 'v6'},
  'v3-hv-country': {'v': 3, 'handshakeViaMode': 'country', 'handshakeViaCountry': 'de', 'nat64Exit': 'nl'},
  'v3-hv-proxy': {'v': 3, 'handshakeViaMode': 'proxy', 'handshakeViaProxy': 'socks5://127.0.0.1:1080', 'upstreamProxy': ''},
  'v3-upstream-peer': {'v': 3, 'upstreamProxy': 'socks5://10.0.0.2:1080', 'manualPeer': '162.159.198.2:443', 'reuseLastScan': false},
  'v3-frag': {'v': 3, 'fragmentPreset': 'custom', 'fragmentSize': '20-40', 'fragmentDelay': '5', 'routeBlock': 'ads.example', 'routeDirect': 'ir'},
  'v3-family': {'v': 3, 'torBridges': 'custom', 'torBridgeLines': 'obfs4 1.2.3.4:443 FP cert=x iat-mode=0', 'psiphonFronting': 'cdn', 'cdnSni': 'a.com', 'cdnIps': '1.1.1.1', 'cdnSets': 'vercel', 'psiphonServerEntries': '/x', 'torLegProtocol': 'gool', 'psiphonLegProtocol': 'wireguard', 'torLog': 'debug', 'torDirectSecs': 30, 'psiphonReadySecs': 240},
  'v3-noize-default': {'v': 3, 'noize': 'defaultValue', 'logLevel': 'trace', 'h2Transport': true, 'nat64Exit': 'us'},
};

const _legs = [
  ProtocolId.auto,
  ProtocolId.masque,
  ProtocolId.wireguard,
  ProtocolId.gool,
  ProtocolId.goolClassic,
  ProtocolId.mim,
];
const _overlays = <ProtocolId?>[
  null,
  ProtocolId.torChain,
  ProtocolId.torReverse,
  ProtocolId.torOnly,
  ProtocolId.psiphonChain,
  ProtocolId.psiphonReverse,
  ProtocolId.psiphonOnly,
];

List<String> _args(
  CoreSettings core,
  ProtocolId leg, [
  ProtocolId? overlay,
  String? country,
]) =>
    AetherArguments.build(
      protocol: leg,
      chain: overlay,
      countryCode: country,
      scanSpeed: 4,
      core: core,
      filesDir: '/files',
      nativeLibraryDir: '/lib',
      loopbackGateFile: country == null ? null : '/files/gate',
    );

List<String> _pro(CoreSettings c, ProtocolId leg, [ProtocolId? overlay]) =>
    AetherArguments.proArgs(c, leg, overlay);

/// `flag value` present as a consecutive pair.
bool _has(List<String> a, String flag, [String? value]) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != flag) continue;
    if (value == null) return true;
    if (i + 1 < a.length && a[i + 1] == value) return true;
  }
  return false;
}

/// The 1.0.6 argument list minus the TLS fragment flags (S3.10 item 15).
List<String> _withoutFragment(List<String> args) {
  final out = <String>[];
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--fragment') continue;
    if (a == '--fragment-size' || a == '--fragment-delay') {
      i++; // its value
      continue;
    }
    out.add(a);
  }
  return out;
}

CoreSettings _withPro(void Function(CoreProSettings p) f) {
  final c = CoreSettings();
  f(c.pro);
  return c;
}

void main() {
  group('regression: pre-Pro blobs are byte-identical to 1.0.6', () {
    final fixture = (jsonDecode(
      File('test/fixtures/core_args_v106.json').readAsStringSync(),
    ) as Map)
        .cast<String, dynamic>();

    test('the fixture covers the whole matrix', () {
      expect(fixture.length, _blobs.length * _legs.length * _overlays.length * 2);
    });

    for (final b in _blobs.entries) {
      test('${b.key}: every protocol / overlay / pin, direct and re-saved', () {
        final migrated = b.value.isEmpty
            ? CoreSettings()
            : CoreSettings.fromJson(b.value);
        // S3.11 items 3 + 4 deliberately move two DEFAULTS for blobs that
        // carry no explicit choice: HTTP/2 on, and the first six SNIs. Pin
        // those two back to what 1.0.6 derived from the same blob; every
        // other argument must still be byte-identical.
        CoreSettings as106(CoreSettings c) {
          c.h2Transport = b.value['h2Transport'] == true;
          if (b.value['sniExplicit'] != true &&
              c.sniSelectionOrder.length == defaultSniSelection().length &&
              c.sniSelectionOrder.toSet().containsAll(defaultSniSelection())) {
            c.masqueSnis = [kDefaultMasqueSni];
            c.masqueSniOrder = [kDefaultMasqueSni];
          }
          return c;
        }

        final core =
            as106(CoreSettings.fromJson(jsonDecode(migrated.encode())));
        // The same object after a schema-4 save + load (the migration path
        // every install takes on its first start of this build).
        final resaved = CoreSettings.fromJson(jsonDecode(core.encode()));
        // The migrated object differs from the 1.0.6-pinned one ONLY by the
        // two moved defaults (transport + SNI selection). Their downstream
        // effects (e.g. `--handshake-via` is HTTP/3-only, so it is not
        // passed on the HTTP/2 default) are derived from the same builder.
        final pinnedNew = CoreSettings.fromJson(jsonDecode(core.encode()))
          ..h2Transport = migrated.h2Transport
          ..masqueSnis = List.of(migrated.masqueSnis)
          ..masqueSniOrder = List.of(migrated.masqueSniOrder);

        for (final leg in _legs) {
          for (final ov in _overlays) {
            for (final country in [null, 'DE']) {
              final key = '${b.key}|${leg.name}|${ov?.name}|$country';
              // S3.10 (item 15) — the one intended deviation from 1.0.6:
              // TLS fragmentation is removed, so a blob that stored a
              // preset no longer folds `--fragment*`.
              final want = _withoutFragment(
                (fixture[key] as List).cast<String>(),
              );
              expect(_args(core, leg, ov, country), want, reason: key);
              expect(_args(resaved, leg, ov, country), want,
                  reason: 'resaved $key');
              expect(_args(migrated, leg, ov, country),
                  _args(pinnedNew, leg, ov, country),
                  reason: 'migrated $key');
            }
          }
        }
        // No Pro environment for any pre-Pro blob.
        expect(AetherArguments.proEnv(core), isEmpty);
        expect(AetherArguments.proEnv(resaved), isEmpty);
      });
    }

    test('a fresh object folds no Pro flag on any protocol and sets no env',
        () {
      final c = CoreSettings();
      for (final leg in _legs) {
        for (final ov in _overlays) {
          expect(_pro(c, leg, ov), isEmpty, reason: '$leg $ov');
        }
      }
      expect(c.pro.envTunables, isEmpty);
      expect(c.pro.tlsArgs, isEmpty);
      expect(c.pro.tlsEnv, isEmpty);
    });
  });

  group('blob schema 4', () {
    test('writes v:3 for the 1.0.6 reader, schema:4, the pro map and the '
        'legacy chromeFingerprint key', () {
      final c = CoreSettings()..chromeFingerprint = true;
      final j = c.toJson();
      expect(j['v'], CoreSettings.legacyReaderVersion);
      expect(j['v'], 3);
      expect(j['schema'], CoreSettings.blobVersion);
      expect(CoreSettings.blobVersion, 4);
      expect(j['pro'], isA<Map>());
      expect(j['chromeFingerprint'], isTrue);
      // Every key a 1.0.6 build reads is still written.
      for (final k in const [
        'fragmentPreset', 'tlsVerify', 'chromeFingerprint', 'reuseLastScan',
        'manualPeer', 'masqueSnis', 'customSnis', 'masqueSniOrder',
        'masqueSni', 'h2Transport', 'quicV2', 'noize', 'logLevel',
        'ipVersion', 'upstreamProxy', 'echMode', 'echKey', 'echDns',
        'expertRevealed', 'handshakeViaMode', 'nat64Exit',
      ]) {
        expect(j.containsKey(k), isTrue, reason: k);
      }
    });

    test('a v4-tagged blob is read too', () {
      final c = CoreSettings.fromJson({
        'v': 4,
        'masqueSnis': ['grok.com'],
        'pro': {'startupSecs': 45},
      });
      expect(c.masqueSnis, ['grok.com']);
      expect(c.pro.startupSecs, 45);
    });

    test('v1.1 chromeFingerprint migrates into the TLS lab (Fuller Chrome)',
        () {
      final c = CoreSettings.fromJson({'v': 3, 'chromeFingerprint': true});
      expect(c.pro.tlsCertCompression, 'brotli');
      expect(c.pro.tlsAlps, TlsAlps.current);
      expect(c.pro.tlsPreset, TlsPreset.fullerChrome);
      expect(c.chromeFingerprint, isTrue);
      c.chromeFingerprint = false;
      expect(c.pro.tlsPreset, TlsPreset.chromeDefault);
    });

    test('a pro map wins over the legacy key', () {
      final c = CoreSettings.fromJson({
        'v': 3,
        'chromeFingerprint': true,
        'pro': {'tlsAlps': 'legacy'},
      });
      expect(c.pro.tlsAlps, TlsAlps.legacy);
      expect(c.pro.tlsCertCompression, '');
    });

    test('every pro field round-trips (and through the IAPE copy path)', () {
      final c = CoreSettings();
      final p = c.pro
        ..httpProxy = true
        ..httpProxyPort = 1830
        ..exitLocSecs = 120
        ..wgPeer = '162.159.192.1:2408'
        ..goolPeer = '162.159.192.5:2408'
        ..nat64Mode = Nat64ProMode.countries
        ..nat64Countries = ['GB', 'NL']
        ..nat64Prefixes = '2a00:1098:2b::1:0:0/96'
        ..wiwOuter = '162.159.192.1:2408'
        ..wiwInner = '188.114.96.1:2408'
        ..wiwScan = true
        ..mimOuter = '162.159.198.1:443'
        ..mimInner = '188.114.97.1:443'
        ..mimScan = true
        ..wgKeepalive = 25
        ..wgProfileRetry = false
        ..wgStaleSecs = 20
        ..wgCooldownSecs = 600
        ..opener = MasqueOpener.quicV2
        ..h2Peer = '162.159.198.2:443'
        ..dataCheck = false
        ..validateSecs = 15
        ..startupSecs = 60
        ..reconnectSecs = 5
        ..h2KeepaliveSecs = 30
        ..h2KeepaliveTimeoutSecs = 40
        ..insecure = true
        ..echDomain = 'cloudflare-ech.com'
        ..ztTeam = 'acme'
        ..ztAccessId = 'id.access'
        ..ztAccessSecret = 's3cret'
        ..ztAccessToken = ''
        ..ztGateway = true
        ..apiAddress = '162.159.137.105'
        ..apiSni = 'api.cloudflareclient.com'
        ..apiHost = 'api.cloudflareclient.com'
        ..perf = PerfProfile.low
        ..maxClients = 1024
        ..halfCloseSecs = 60
        ..tcpKeepaliveSecs = 120
        ..tcpConnectSecs = 20
        ..routeSniff = false
        ..routeSniffMs = 800
        ..ironcladPort = 443
        ..reprovision = false
        ..stats = true
        ..statsSecs = 30;
      p.applyTlsPreset(TlsPreset.firefox);
      final back = CoreSettings.fromJson(jsonDecode(c.encode()));
      expect(back.encode(), c.encode());
      expect(back.pro.toJson(), p.toJson());
      expect(back.pro.tlsPreset, TlsPreset.firefox);
    });

    test('mistyped and out-of-range pro values fall back / clamp', () {
      final p = CoreProSettings.fromJson({
        'startupSecs': 99999,
        'validateSecs': 'x',
        'opener': 'nope',
        'nat64Countries': ['XX', 'NL', 3],
        'httpProxy': 'yes',
      });
      expect(p.startupSecs, kProRanges['startupSecs']!.max);
      expect(p.validateSecs, 10);
      expect(p.opener, MasqueOpener.auto);
      expect(p.nat64Countries, ['NL']);
      expect(p.httpProxy, isFalse);
    });
  });

  group('validation (mirrors the core parsers)', () {
    test('endpoints and hop pairs', () {
      expect(isValidEndpoint('162.159.192.1:2408'), isTrue);
      expect(isValidEndpoint('[2606:4700:d0::a29f:c001]:2408'), isTrue);
      expect(isValidEndpoint('162.159.192.1'), isFalse);
      expect(hopPairError('162.159.192.1:2408', '188.114.96.1:2408'), isNull);
      expect(hopPairError('162.159.192.1:2408', '162.159.192.1:500'),
          HopPairError.sameAddress);
      expect(hopPairError('x', ''), HopPairError.outerInvalid);
      expect(hopPairError('', '1.2.3.4'), HopPairError.innerInvalid);
    });

    test('http proxy port never takes an app port', () {
      expect(isValidHttpProxyPort(1823), isTrue);
      for (final p in [1819, 1820, 1821, 1822, 1824, 80, 70000]) {
        expect(isValidHttpProxyPort(p), isFalse, reason: '$p');
      }
    });

    test('Fox port 1824 is reserved and no user default proposes it', () {
      expect(kFoxSocksPort, 1824);
      expect(kFoxSocksPort, isNot(kDefaultHttpProxyPort));
      expect(kDefaultHttpProxyPort, 1823);
      expect(kReservedLocalPorts, contains(kFoxSocksPort));
      expect(isValidHttpProxyPort(kFoxSocksPort), isFalse);
      for (final d in [
        kDefaultHttpProxyPort,
        kDefaultTorHttpPort,
        kDefaultPsiphonHttpPort,
      ]) {
        expect(d, isNot(kFoxSocksPort), reason: '$d');
        expect(isValidHttpProxyPort(d), isTrue, reason: '$d');
      }
      expect(
        {kDefaultHttpProxyPort, kDefaultTorHttpPort, kDefaultPsiphonHttpPort}
            .length,
        3,
      );
      // Port plan 2 (M4.3): a stored 1824 of unknown provenance is KEPT
      // (never silently rewritten) and only withheld at runtime; the full
      // matrix is test/port_plan_migration_test.dart.
      final kept = CoreProSettings.fromJson({'torHttpPort': 1824});
      expect(kept.torHttpPort, kLegacyTorHttpPort);
      expect(kept.torHttpPortOrigin, TorHttpPortOrigin.legacy);
      expect(CoreProSettings.fromJson({'torHttpPort': 5000}).torHttpPort, 5000);
      expect(CoreProSettings().torHttpPort, 1826);
    });

    test('nat64 prefixes', () {
      expect(isValidNat64PrefixList('2a00:1098:2b::1:0:0/96'), isTrue);
      expect(isValidNat64PrefixList('[64:ff9b::], 2a01:4f9:c010:3f02:64::'),
          isTrue);
      expect(isValidNat64PrefixList('64:ff9b::/64'), isFalse);
      expect(isValidNat64PrefixList('1.2.3.4/96'), isFalse);
      expect(isValidNat64PrefixList(''), isFalse);
    });

    test('zero trust', () {
      expect(normalizeTeam('https://Acme.cloudflareaccess.com/warp'), 'acme');
      expect(normalizeTeam('my_team-1'), 'my_team-1');
      expect(normalizeTeam('bad name'), isNull);
      expect(normalizeTeam(''), isNull);
      expect(looksLikeJwt('eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NSJ9.c2lnbmF0dXJl'),
          isTrue);
      expect(looksLikeJwt('abc.def'), isFalse);
    });

    test('WARP API', () {
      for (final ok in [
        '162.159.137.105',
        '162.159.137.105:443',
        '[2606:4700:7::a29f:8969]:443',
        '2606:4700:7::a29f:8969',
        'api.cloudflareclient.com',
        'api.cloudflareclient.com:8443',
      ]) {
        expect(isValidApiAddress(ok), isTrue, reason: ok);
      }
      for (final bad in ['', 'nodot', 'a.com:0', 'a.com:x', '[::1']) {
        expect(isValidApiAddress(bad), isFalse, reason: bad);
      }
      expect(isValidApiName('api.cloudflareclient.com'), isTrue);
      expect(isValidApiName('162.159.137.105'), isFalse);
    });

    test('TLS lists (tls.rs check_tls_options)', () {
      expect(isValidTls12Ciphers('ALL:!aPSK:!ECDSA+SHA1:!3DES'), isTrue);
      expect(isValidTls12Ciphers('ECDHE-RSA-AES128-GCM-SHA256:NO-SUCH-SUITE'),
          isFalse);
      expect(isValidTls13Ciphers('TLS_AES_256_GCM_SHA384:TLS_AES_128_GCM_SHA256'),
          isTrue);
      for (final bad in [
        'TLS_AES_128_GCM_SHA256:ECDHE-RSA-AES128-GCM-SHA256',
        'TLS_AES_128_GCM_SHA256:TLS_AES_128_GCM_SHA256',
        'TLS_AES_128_GCM_SHA256:',
        'AES128-GCM-SHA256',
      ]) {
        expect(isValidTls13Ciphers(bad), isFalse, reason: bad);
      }
      expect(isValidTlsGroups('X25519MLKEM768:X25519:P-256:P-384'), isTrue);
      expect(isValidTlsGroups('X25519:P-999'), isFalse);
      const g = 'X25519MLKEM768:X25519:P-256:P-384';
      for (final ok in ['X25519MLKEM768', 'X25519MLKEM768:x25519:prime256v1', 'P-256:P-384']) {
        expect(isValidTlsKeyShares(ok, g), isTrue, reason: ok);
      }
      for (final bad in ['P-521', 'P-256:X25519', 'X25519:X25519', 'X25519:P-999', 'X25519:']) {
        expect(isValidTlsKeyShares(bad, g), isFalse, reason: bad);
      }
      // Against the core's own default groups when none are set.
      expect(isValidTlsKeyShares('P-256:X25519', ''), isTrue);
      expect(isValidTlsSigalgs(kChromeSigalgs), isTrue);
      expect(isValidTlsSigalgs(kFirefoxSigalgs), isTrue);
      expect(isValidTlsSigalgs('rsa_pkcs1_md5_sha1'), isFalse);
      expect(isValidTlsCertCompression('zlib:brotli:zstd'), isTrue);
      expect(isValidTlsCertCompression('brotli:brotli'), isFalse);
      expect(isValidTlsCertCompression('lz4'), isFalse);
      expect(isValidTlsTrustAnchors(kChromeTrustAnchors), isTrue);
      for (final bad in ['', '1..2', '.1', '1.', '01', '1.x', '1:', '18446744073709551616']) {
        expect(isValidTlsTrustAnchors(bad), isFalse, reason: bad);
      }
      expect(isValidTlsServerPadding('6000'), isTrue);
      expect(isValidTlsServerPadding('65536'), isFalse);
      expect(isValidTlsServerPadding('-1'), isFalse);
    });
  });

  group('folding + gating (each flag only where the core reads it)', () {
    test('--http-proxy: 127.0.0.1:<port>, never in the tunnel-less modes', () {
      final c = _withPro((p) => p..httpProxy = true..httpProxyPort = 1823);
      expect(_has(_pro(c, ProtocolId.masque), '--http-proxy', '127.0.0.1:1823'),
          isTrue);
      expect(_has(_pro(c, ProtocolId.wireguard, ProtocolId.torChain),
          '--http-proxy'), isTrue);
      expect(_has(_pro(c, ProtocolId.masque, ProtocolId.torOnly),
          '--http-proxy'), isFalse);
      c.pro.httpProxyPort = 1819; // an app port — never passed
      expect(_has(_pro(c, ProtocolId.masque), '--http-proxy'), isFalse);
    });

    test('--exit-loc-secs, --stats, --stats-secs', () {
      final c = _withPro((p) => p
        ..exitLocSecs = 120
        ..stats = true
        ..statsSecs = 30);
      final a = _pro(c, ProtocolId.masque);
      expect(_has(a, '--exit-loc-secs', '120'), isTrue);
      expect(_has(a, '--stats'), isTrue);
      expect(_has(a, '--stats-secs', '30'), isTrue);
      c.pro.stats = false;
      expect(_has(_pro(c, ProtocolId.masque), '--stats-secs'), isFalse);
    });

    test('--wg-peer: WireGuard + GOOL Classic only (not when reverse forces '
        'MASQUE)', () {
      final c = _withPro((p) => p.wgPeer = '162.159.192.1:2408');
      expect(_has(_pro(c, ProtocolId.wireguard), '--wg-peer'), isTrue);
      expect(_has(_pro(c, ProtocolId.goolClassic), '--wg-peer'), isTrue);
      expect(_has(_pro(c, ProtocolId.masque), '--wg-peer'), isFalse);
      expect(_has(_pro(c, ProtocolId.wireguard, ProtocolId.torReverse),
          '--wg-peer'), isFalse);
      c.pro.wgPeer = 'bad';
      expect(_has(_pro(c, ProtocolId.wireguard), '--wg-peer'), isFalse);
    });

    test('--gool-peer: GOOL over MASQUE only', () {
      final c = _withPro((p) => p.goolPeer = '162.159.192.5:2408');
      expect(_has(_pro(c, ProtocolId.gool), '--gool-peer', '162.159.192.5:2408'),
          isTrue);
      for (final leg in [ProtocolId.masque, ProtocolId.goolClassic, ProtocolId.mim]) {
        expect(_has(_pro(c, leg), '--gool-peer'), isFalse, reason: '$leg');
      }
    });

    test('--nat64 beyond the wheel (gool only)', () {
      final c = CoreSettings()..nat64Exit = Nat64Exit.nl;
      expect(AetherArguments.nat64Value(c, ProtocolId.gool), 'NL');
      c.pro.nat64Mode = Nat64ProMode.off;
      expect(AetherArguments.nat64Value(c, ProtocolId.gool), 'off');
      c.pro
        ..nat64Mode = Nat64ProMode.countries
        ..nat64Countries = ['US', 'NL'];
      expect(AetherArguments.nat64Value(c, ProtocolId.gool), 'NL,US');
      c.pro.nat64Countries = [];
      expect(AetherArguments.nat64Value(c, ProtocolId.gool), isNull);
      c.pro
        ..nat64Mode = Nat64ProMode.prefixes
        ..nat64Prefixes = '2a00:1098:2b::1:0:0/96, 64:ff9b::';
      expect(AetherArguments.nat64Value(c, ProtocolId.gool),
          '2a00:1098:2b::1:0:0/96,64:ff9b::');
      expect(_has(_args(c, ProtocolId.gool), '--nat64',
          '2a00:1098:2b::1:0:0/96,64:ff9b::'), isTrue);
      expect(AetherArguments.nat64Value(c, ProtocolId.masque), isNull);
      expect(_has(_args(c, ProtocolId.goolClassic), '--nat64'), isFalse);
      c.pro.nat64Prefixes = '64:ff9b::/64';
      expect(AetherArguments.nat64Value(c, ProtocolId.gool), isNull);
    });

    test('classic gool hops: only on GOOL Classic, validated, scan wins', () {
      final c = _withPro((p) => p
        ..wiwOuter = '162.159.192.1:2408'
        ..wiwInner = '188.114.96.1:2408');
      final a = _pro(c, ProtocolId.goolClassic);
      expect(_has(a, '--wiw-outer', '162.159.192.1:2408'), isTrue);
      expect(_has(a, '--wiw-inner', '188.114.96.1:2408'), isTrue);
      // Naming a hop would SELECT classic gool on another protocol.
      for (final leg in [ProtocolId.gool, ProtocolId.masque, ProtocolId.wireguard]) {
        expect(_has(_pro(c, leg), '--wiw-outer'), isFalse, reason: '$leg');
      }
      // Reverse modes run MASQUE instead of GOOL Classic.
      expect(_has(_pro(c, ProtocolId.goolClassic, ProtocolId.psiphonReverse),
          '--wiw-outer'), isFalse);
      c.pro.wiwInner = '162.159.192.1:500'; // same address — refused
      expect(_has(_pro(c, ProtocolId.goolClassic), '--wiw-outer'), isFalse);
      c.pro.wiwScan = true;
      final s = _pro(c, ProtocolId.goolClassic);
      expect(_has(s, '--wiw-scan'), isTrue);
      expect(_has(s, '--wiw-outer'), isFalse);
    });

    test('MIM hops: only on MASQUE-in-MASQUE', () {
      final c = _withPro((p) => p
        ..mimOuter = '162.159.198.1:443'
        ..mimInner = '188.114.97.1:443');
      expect(_has(_pro(c, ProtocolId.mim), '--mim-outer', '162.159.198.1:443'),
          isTrue);
      expect(_has(_pro(c, ProtocolId.mim, ProtocolId.torReverse), '--mim-inner',
          '188.114.97.1:443'), isTrue);
      expect(_has(_pro(c, ProtocolId.masque), '--mim-outer'), isFalse);
      c.pro.mimScan = true;
      expect(_pro(c, ProtocolId.mim), contains('--mim-scan'));
      expect(_has(_pro(c, ProtocolId.mim), '--mim-outer'), isFalse);
    });

    test('--keepalive / --no-profile-retry: WireGuard legs only', () {
      final c = _withPro((p) => p
        ..wgKeepalive = 25
        ..wgProfileRetry = false);
      final a = _pro(c, ProtocolId.wireguard, ProtocolId.psiphonChain);
      expect(_has(a, '--keepalive', '25'), isTrue);
      expect(_has(a, '--no-profile-retry'), isTrue);
      expect(_has(_pro(c, ProtocolId.masque), '--keepalive'), isFalse);
      expect(_has(_pro(c, ProtocolId.wireguard, ProtocolId.torReverse),
          '--keepalive'), isFalse);
    });

    test('--opener: HTTP/3 MASQUE hops only; --no-quic-v2 stays as before',
        () {
      // the opener is an HTTP/3 flag: the user's HTTP/3 choice (S3.11 made
      // HTTP/2 the default)
      final c = _withPro((p) => p.opener = MasqueOpener.stun)
        ..h2Transport = false;
      expect(_has(_pro(c, ProtocolId.masque), '--opener', 'stun'), isTrue);
      expect(_has(_pro(c, ProtocolId.gool), '--opener', 'stun'), isTrue);
      c.pro.opener = MasqueOpener.quicV2;
      expect(_has(_pro(c, ProtocolId.mim), '--opener', 'quic-v2'), isTrue);
      expect(_has(_pro(c, ProtocolId.wireguard), '--opener'), isFalse);
      expect(_has(_pro(c, ProtocolId.masque, ProtocolId.torReverse), '--opener'),
          isFalse); // reverse forces HTTP/2
      c.h2Transport = true;
      expect(_has(_pro(c, ProtocolId.masque), '--opener'), isFalse);
      // The QUIC v2 switch is untouched by the opener.
      c
        ..h2Transport = false
        ..quicV2 = false;
      final full = _args(c, ProtocolId.masque);
      expect(full, contains('--no-quic-v2'));
      expect(_has(full, '--opener', 'quic-v2'), isTrue);
    });

    test('--h2-peer: HTTP/2 MASQUE hops (switch or reverse) only', () {
      // on the user's HTTP/3 choice the plain MASQUE hop is not HTTP/2
      final c = _withPro((p) => p.h2Peer = '162.159.198.2:443')
        ..h2Transport = false;
      expect(_has(_pro(c, ProtocolId.masque), '--h2-peer'), isFalse);
      expect(_has(_pro(c, ProtocolId.masque, ProtocolId.psiphonReverse),
          '--h2-peer', '162.159.198.2:443'), isTrue);
      c.h2Transport = true;
      expect(_has(_pro(c, ProtocolId.gool), '--h2-peer'), isTrue);
      expect(_has(_pro(c, ProtocolId.wireguard), '--h2-peer'), isFalse);
    });

    test('timing flags', () {
      final c = _withPro((p) => p
        ..dataCheck = false
        ..validateSecs = 15
        ..startupSecs = 60
        ..reconnectSecs = 5);
      final m = _pro(c, ProtocolId.masque);
      expect(m, containsAll(['--no-data-check']));
      expect(_has(m, '--validate-secs', '15'), isTrue);
      expect(_has(m, '--startup-secs', '60'), isTrue);
      expect(_has(m, '--reconnect-secs', '5'), isTrue);
      final w = _pro(c, ProtocolId.wireguard);
      expect(_has(w, '--startup-secs'), isFalse); // MASQUE-side only
      expect(_has(w, '--validate-secs', '15'), isTrue);
      expect(_pro(c, ProtocolId.masque, ProtocolId.torOnly), isEmpty);
    });

    test('--insecure everywhere, --ech-domain only with ECH auto', () {
      final c = _withPro((p) => p
        ..insecure = true
        ..echDomain = 'cloudflare-ech.com');
      expect(_pro(c, ProtocolId.masque, ProtocolId.torOnly),
          contains('--insecure'));
      expect(_has(_pro(c, ProtocolId.masque), '--ech-domain'), isFalse);
      c.echMode = EchMode.auto;
      expect(_has(_pro(c, ProtocolId.masque), '--ech-domain',
          'cloudflare-ech.com'), isTrue);
      c.echMode = EchMode.manual;
      expect(_has(_pro(c, ProtocolId.masque), '--ech-domain'), isFalse);
    });

    test('Zero Trust: team + service token / token / gateway, validated', () {
      final c = _withPro((p) => p
        ..ztTeam = 'https://acme.cloudflareaccess.com'
        ..ztAccessId = 'abc.access'
        ..ztAccessSecret = 'xyz'
        ..ztGateway = true);
      final a = _pro(c, ProtocolId.masque);
      expect(_has(a, '--team', 'acme'), isTrue);
      expect(_has(a, '--access-id', 'abc.access'), isTrue);
      expect(_has(a, '--access-secret', 'xyz'), isTrue);
      expect(_has(a, '--gateway'), isTrue);
      expect(a, isNot(contains('--access-email')));
      expect(_pro(c, ProtocolId.masque, ProtocolId.psiphonOnly), isEmpty);
      c.pro.ztAccessSecret = ''; // half a pair — neither is passed
      expect(_has(_pro(c, ProtocolId.masque), '--access-id'), isFalse);
      c.pro.ztAccessToken = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NSJ9.c2lnbmF0dXJl';
      expect(_has(_pro(c, ProtocolId.masque), '--access-token'), isTrue);
      c.pro.ztTeam = 'bad team';
      final none = _pro(c, ProtocolId.masque);
      expect(_has(none, '--team') || _has(none, '--gateway'), isFalse);
    });

    test('WARP API', () {
      final c = _withPro((p) => p
        ..apiAddress = '162.159.137.105:443'
        ..apiSni = 'API.cloudflareclient.com.'
        ..apiHost = 'api.cloudflareclient.com');
      final a = _pro(c, ProtocolId.wireguard);
      expect(_has(a, '--api-address', '162.159.137.105:443'), isTrue);
      expect(_has(a, '--api-sni', 'api.cloudflareclient.com'), isTrue);
      expect(_has(a, '--api-host', 'api.cloudflareclient.com'), isTrue);
      c.pro.apiHost = '1.2.3.4'; // no domain — never passed
      expect(_has(_pro(c, ProtocolId.wireguard), '--api-host'), isFalse);
    });

    test('--perf and the quieter log levels', () {
      final c = _withPro((p) => p.perf = PerfProfile.high)
        ..logLevel = CoreLogLevel.warn;
      final a = _args(c, ProtocolId.masque);
      expect(_has(a, '--perf', 'high'), isTrue);
      expect(_has(a, '--log-level', 'warn'), isTrue);
      c.logLevel = CoreLogLevel.error;
      expect(_has(_args(c, ProtocolId.masque), '--log-level', 'error'), isTrue);
      // Tor stays at notice on the quieter levels.
      expect(TorExe.torrcLogLevel(core: CoreLogLevel.warn, tor: TorLogLevel.info),
          'notice');
      expect(TorExe.torrcLogLevel(core: CoreLogLevel.debug, tor: TorLogLevel.info),
          'info');
    });

    test('the TLS lab: presets, order, validation, env mirror', () {
      final c = CoreSettings();
      c.pro.applyTlsPreset(TlsPreset.chromeModern);
      final a = _args(c, ProtocolId.masque);
      final at = a.indexOf('--tls-cert-compression');
      expect(a[at + 1], 'brotli');
      expect(a[at + 2], '--tls-alps');
      expect(a[at + 3], 'new');
      expect(_has(a, '--tls-groups', 'X25519MLKEM768:X25519:P-256:P-384'), isTrue);
      expect(_has(a, '--tls-sigalgs', kChromeSigalgs), isTrue);
      expect(_has(a, '--tls-trust-anchors', kChromeTrustAnchors), isTrue);
      expect(_has(a, '--tls-server-padding', '6000'), isTrue);
      expect(a, containsAll(['--enable-grease-sigalgs', '--enable-ech-grease']));
      c.pro.applyTlsPreset(TlsPreset.firefox);
      final f = _args(c, ProtocolId.wireguard);
      expect(f, containsAll([
        '--disable-grease',
        '--disable-session-ticket',
        '--disable-extension-permutation',
      ]));
      expect(_has(f, '--tls-cert-compression', 'zlib:brotli:zstd'), isTrue);
      c.pro.applyTlsPreset(TlsPreset.chrome120);
      expect(_has(_args(c, ProtocolId.masque), '--tls-alps', 'old'), isTrue);
      expect(c.pro.tlsEnv['AETHER_TLS_ALPS'], 'old');
      expect(c.pro.tlsEnv['AETHER_ENABLE_ECH_GREASE'], '1');
      // An invalid list is never passed.
      c.pro.tlsGroups = 'X25519:P-999';
      expect(_has(_args(c, ProtocolId.masque), '--tls-groups'), isFalse);
      expect(c.pro.tlsPreset, TlsPreset.custom);
      c.pro.resetTls();
      expect(c.pro.tlsArgs, isEmpty);
      expect(c.pro.tlsPreset, TlsPreset.chromeDefault);
    });

    test('Tor / Psiphon gaps: only on their family, stripped for tor.exe',
        () {
      final c = _withPro((p) => p
        ..torRelays = TorRelayMode.only
        ..torRelayCount = 80
        ..torRelayPortsAny = true
        ..torBridgesFirst = true
        ..torHttp = true
        ..psiphonHttp = true);
      final tor = _pro(c, ProtocolId.masque, ProtocolId.torReverse);
      expect(_has(tor, '--tor-relays', 'only:80'), isTrue);
      expect(_has(tor, '--tor-relay-ports', 'any'), isTrue);
      expect(tor, contains('--tor-bridges'));
      expect(_has(tor, '--tor-http', '127.0.0.1:1826'), isTrue);
      expect(_has(tor, '--psiphon-http'), isFalse);
      final psi = _pro(c, ProtocolId.wireguard, ProtocolId.psiphonOnly);
      expect(_has(psi, '--psiphon-http', '127.0.0.1:1825'), isTrue);
      expect(_has(psi, '--tor-relays'), isFalse);
      expect(_has(_pro(c, ProtocolId.masque), '--tor-relays'), isFalse);
      // Bridges-first only with the automatic policy.
      c.torBridges = TorBridgePolicy.off;
      expect(_pro(c, ProtocolId.masque, ProtocolId.torOnly),
          isNot(contains('--tor-bridges')));
      // Windows «Tor over WARP» runs tor.exe: none of tor's own options.
      final ext = AetherArguments.build(
        protocol: ProtocolId.masque,
        chain: ProtocolId.torChain,
        core: c,
        filesDir: '/f',
        nativeLibraryDir: '/l',
        externalTor: true,
      );
      for (final f in ['--tor-relays', '--tor-relay-ports', '--tor-http', '--tor-bridges']) {
        expect(ext, isNot(contains(f)), reason: f);
      }
      // A port that equals the main HTTP proxy port is never passed.
      c.pro
        ..httpProxy = true
        ..httpProxyPort = 1826;
      expect(_has(_pro(c, ProtocolId.masque, ProtocolId.torChain), '--tor-http'),
          isFalse);
      // The relay value forms (bridges.rs relay_policy).
      final p = CoreProSettings();
      expect(p.torRelaysValue, isNull);
      p.torRelayCount = 40;
      expect(p.torRelaysValue, '40');
      p.torRelays = TorRelayMode.off;
      expect(p.torRelaysValue, 'off');
      p
        ..torRelays = TorRelayMode.only
        ..torRelayCount = 0;
      expect(p.torRelaysValue, 'only');
      // Env-only tor tunables.
      p
        ..torStallSecs = 120
        ..torCountry = 'IR'
        ..torCheck = 'example.com:443';
      expect(p.torEnv, {
        'AETHER_TOR_STALL_SECS': '120',
        'AETHER_TOR_COUNTRY': 'ir',
        'AETHER_TOR_CHECK': 'example.com:443',
      });
      p
        ..torCountry = 'irn'
        ..torCheck = 'nope';
      expect(p.torEnv.keys, ['AETHER_TOR_STALL_SECS']);
      for (final k in ['AETHER_TOR_STALL_SECS', 'AETHER_TOR_COUNTRY', 'AETHER_TOR_CHECK']) {
        expect(aetherEnvVars, contains(k));
      }
    });

    test('env tunables: only what differs, with the core names', () {
      final c = _withPro((p) => p
        ..routeSniff = false
        ..routeSniffMs = 800 // irrelevant while sniffing is off
        ..wgCooldownSecs = 600
        ..wgStaleSecs = 20
        ..h2KeepaliveSecs = 30
        ..h2KeepaliveTimeoutSecs = 40
        ..ironcladPort = 443
        ..maxClients = 1024
        ..halfCloseSecs = 60
        ..tcpKeepaliveSecs = 120
        ..tcpConnectSecs = 20
        ..reprovision = false);
      expect(AetherArguments.proEnv(c), {
        'AETHER_ROUTE_SNIFF': '0',
        'AETHER_WG_ENDPOINT_COOLDOWN_SECS': '600',
        'AETHER_WG_STALE_SECS': '20',
        'AETHER_MASQUE_H2_KEEPALIVE_SECS': '30',
        'AETHER_MASQUE_H2_KEEPALIVE_TIMEOUT_SECS': '40',
        'AETHER_IRONCLAD_PORT': '443',
        'AETHER_MAX_CLIENTS': '1024',
        'AETHER_HALF_CLOSE_SECS': '60',
        'AETHER_TCP_KEEPALIVE_SECS': '120',
        'AETHER_TCP_CONNECT_SECS': '20',
        'AETHER_REPROVISION': '0',
      });
      c.pro.routeSniff = true;
      expect(AetherArguments.proEnv(c)['AETHER_ROUTE_SNIFF_MS'], '800');
      // Every planted name is in the cleanup inventory, so it never
      // outlives its session (aether_env.dart clearAetherEnvironment).
      for (final k in [...AetherArguments.proEnv(c).keys, 'AETHER_ROUTE_SNIFF']) {
        expect(aetherEnvVars, contains(k), reason: k);
      }
      for (final k in c.pro.tlsEnv.keys) {
        expect(aetherEnvVars, contains(k), reason: k);
      }
    });
  });
}
