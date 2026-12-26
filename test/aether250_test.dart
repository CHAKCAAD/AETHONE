// Aether v2.5.0 — the new core settings and their CLI folding:
//  * MASQUE H3 «handshake via» (--handshake-via <CC|url>, handoff.rs);
//  * gool's NAT64 exit (--nat64 NL|GB|FI|US, nat64.rs);
//  * several MASQUE SNIs (--masque-sni a,b,c, sni.rs);
//  * the v2 → v3 settings migration.
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> build({
  ProtocolId protocol = ProtocolId.masque,
  ProtocolId? chain,
  String? country,
  CoreSettings? core,
}) =>
    AetherArguments.build(
      protocol: protocol,
      chain: chain,
      countryCode: country,
      core: core,
      filesDir: '/data/files',
      nativeLibraryDir: '/data/lib',
    );

String? valueOf(List<String> args, String flag) {
  final i = args.indexOf(flag);
  return i < 0 || i + 1 >= args.length ? null : args[i + 1];
}

CoreSettings h3() => CoreSettings()..h2Transport = false;

void main() {
  group('MASQUE transport default (S3.11 item 4: HTTP/2)', () {
    test('fresh objects and blobs without the marker take HTTP/2; an '
        'explicit pick is kept', () {
      expect(CoreSettings().h2Transport, isTrue);
      expect(CoreSettings.fromJson({'v': 3}).h2Transport, isTrue);
      expect(CoreSettings.fromJson(<String, dynamic>{}).h2Transport, isTrue);
      expect(CoreSettings.fromJson({'v': 3, 'h2Transport': true}).h2Transport,
          isTrue);
      // a pre-S3.11 blob cannot tell a user's «off» from the old default:
      // it takes the new default (documented migration)
      expect(CoreSettings.fromJson({'v': 3, 'h2Transport': false}).h2Transport,
          isTrue);
      // an explicit choice (marker written by S3.11+) is kept
      expect(
          CoreSettings.fromJson(
              {'v': 3, 'h2Transport': false, 'h2Explicit': true}).h2Transport,
          isFalse);
      expect(CoreSettings.fromJson(h3().toJson()).h2Transport, isFalse);
      expect(build(core: CoreSettings()), contains('--h2'));
      expect(build(core: h3()), isNot(contains('--h2')));
    });
  });

  group('handshake via', () {
    test('off by default: nothing passed', () {
      expect(build(core: h3()), isNot(contains('--handshake-via')));
    });

    test('a country on HTTP/3: --handshake-via CC, the exit pinned to it, '
        'psiphon binary handed in', () {
      final c = h3()
        ..handshakeViaMode = HandshakeViaMode.country
        ..handshakeViaCountry = 'de';
      final a = build(core: c, country: 'NL');
      expect(valueOf(a, '--handshake-via'), 'DE');
      // location = the handshake country (the wheel pick NL is overridden)
      expect(valueOf(a, '--exit-loc'), 'DE');
      expect(valueOf(a, '--psiphon-bin'), '/data/lib/libpsiphon.so');
      expect(valueOf(a, '--psiphon-dir'), '/data/files/aether/psiphon');
      expect(a, contains('--h3'));
    });

    test('a proxy on HTTP/3 is passed verbatim; an invalid one is not', () {
      final c = h3()
        ..handshakeViaMode = HandshakeViaMode.proxy
        ..handshakeViaProxy = 'socks5://10.0.0.2:1080';
      expect(valueOf(build(core: c), '--handshake-via'),
          'socks5://10.0.0.2:1080');
      expect(build(core: c), isNot(contains('--psiphon-bin')));
      c.handshakeViaProxy = 'not a proxy';
      expect(build(core: c), isNot(contains('--handshake-via')));
      // the core refuses a proxy together with --upstream
      c
        ..handshakeViaProxy = 'http://1.2.3.4:8080'
        ..upstreamProxy = 'socks5://127.0.0.1:9050';
      expect(build(core: c), isNot(contains('--handshake-via')));
    });

    test('never on HTTP/2, IPv6-only, WireGuard or the family modes', () {
      final c = CoreSettings()
        ..handshakeViaMode = HandshakeViaMode.country
        ..handshakeViaCountry = 'de';
      expect(c.h2Transport, isTrue); // the app default (S3.11: HTTP/2)
      c.h2Transport = true;
      expect(build(core: c), isNot(contains('--handshake-via')));
      c.h2Transport = false;
      expect(build(core: c, protocol: ProtocolId.wireguard),
          isNot(contains('--handshake-via')));
      expect(build(core: c, protocol: ProtocolId.gool),
          contains('--handshake-via'));
      expect(build(core: c, protocol: ProtocolId.mim),
          contains('--handshake-via'));
      expect(
          build(
              core: c,
              protocol: ProtocolId.masque,
              chain: ProtocolId.psiphonReverse),
          isNot(contains('--handshake-via')));
      c.ipVersion = IpVersion.v6;
      expect(build(core: c), isNot(contains('--handshake-via')));
    });
  });

  group('gool NAT64 exit', () {
    test('auto passes nothing; a country passes --nat64 CC on gool only', () {
      expect(build(core: CoreSettings(), protocol: ProtocolId.gool),
          isNot(contains('--nat64')));
      final c = CoreSettings()..nat64Exit = Nat64Exit.gb;
      expect(valueOf(build(core: c, protocol: ProtocolId.gool), '--nat64'),
          'GB');
      expect(build(core: c, protocol: ProtocolId.masque),
          isNot(contains('--nat64')));
    });
  });

  group('several MASQUE SNIs', () {
    test('the list goes comma-joined, valid + de-duplicated + capped', () {
      final c = CoreSettings()
        ..masqueSnis = [
          'grok.com',
          'GitHub.com.',
          '1.2.3.4',
          'grok.com',
          'chess.com',
        ];
      expect(valueOf(build(core: c), '--masque-sni'),
          'grok.com,github.com,chess.com');
      c.masqueSnis = [for (var i = 0; i < 10; i++) 'n$i.example.org'];
      expect(valueOf(build(core: c), '--masque-sni')!.split(',').length,
          kMaxMasqueSnis);
      c.masqueSnis = ['bad', ''];
      expect(valueOf(build(core: c), '--masque-sni'), kDefaultMasqueSni);
    });
  });

  group('settings migration v2 → v3', () {
    test('a v2 blob seeds the list from its single name; new keys default',
        () {
      final m = CoreSettings.fromJson({'v': 2, 'masqueSni': 'grok.com'});
      expect(m.masqueSnis, ['grok.com']);
      expect(m.handshakeViaMode, HandshakeViaMode.off);
      expect(m.nat64Exit, Nat64Exit.auto);
      // S3.10 (item 15) — a stored TLS fragment preset is dropped: the
      // option no longer exists and always reads off
      final f = CoreSettings.fromJson({
        'v': 2,
        'fragmentPreset': 'aggressive',
      });
      expect(f.fragmentPreset, FragmentPreset.off);
    });

    test('a v3 blob round-trips; garbage values fall back', () {
      final c = CoreSettings()
        ..masqueSnis = ['grok.com', 'chess.com']
        ..handshakeViaMode = HandshakeViaMode.proxy
        ..handshakeViaProxy = 'socks5://1.1.1.1:1080'
        ..handshakeViaCountry = 'fi'
        ..nat64Exit = Nat64Exit.us;
      final back = CoreSettings.fromJson(c.toJson());
      expect(back, c);
      final g = CoreSettings.fromJson({
        'v': 3,
        'masqueSnis': [1, 'x'],
        'handshakeViaMode': 'teleport',
        'handshakeViaCountry': 'germany',
        'nat64Exit': 'mars',
      });
      expect(g.masqueSnis, defaultSniSelection()); // S3.11 item 3
      expect(g.handshakeViaMode, HandshakeViaMode.off);
      expect(g.handshakeViaCountry, kDefaultHandshakeCountry);
      expect(g.nat64Exit, Nat64Exit.auto);
    });
  });

  group('TLS fragment — removed (S3.10, item 15)', () {
    test('no preset ever reaches the core: no --fragment* flag', () {
      final c = CoreSettings()..fragmentPreset = FragmentPreset.aggressive;
      expect(c.fragmentPreset, FragmentPreset.off);
      final a = build(core: c);
      expect(a.any((x) => x.startsWith('--fragment')), isFalse);
      expect(build(core: CoreSettings()), isNot(contains('--fragment')));
      // a stored «on» blob from an older build migrates to off
      final old = CoreSettings.fromJson({
        'v': 3,
        'fragmentPreset': 'custom',
        'fragmentSize': '20-40',
        'fragmentDelay': '5',
      });
      expect(old.fragmentPreset, FragmentPreset.off);
      expect(build(core: old).any((x) => x.startsWith('--fragment')), isFalse);
      // and is written back as off
      expect(old.toJson()['fragmentPreset'], 'off');
    });
  });
}
