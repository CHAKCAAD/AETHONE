/// M2 engine-wiring tests — the evidence-lock for the core↔UI seam:
///  * Aether argument mapping (all 11 protocol tiles, country gating, scan),
///  * zeptun TOML,
///  * the end-to-end probe against a REAL local SOCKS5 server,
///  * the PlatformEngineAdapter state walks (proxy/tunnel modes, permission
///    denial, engine death, disconnect cleanup) over a mocked
///    `aethone/engine` channel + a fake embedded core;
///  * v4.26 device-test round 4 regressions: the lost-cancel window, the
///    zombie walk, the durable-job resume, the late `down: destroy`, and
///    the resume-window holder identity.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/aether_env.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/aether_ffi.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/lantern_platform.dart';
import 'package:aethone/connection/network_recovery.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/smart_scorecard.dart';
import 'package:aethone/connection/tunnel_probe.dart';
import 'package:aethone/core/app_activity.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';

import 'support/test_ports.dart';

const _channelName = 'aethone/engine';

/// v4.34 — the displaced port the SMART TOUR test binds exclusively
/// (1819 + 41000; nothing else in the suite ever binds 42819).
late final int _tourPortOffset; // drawn in main(): see test_ports.dart

void main() {
  setUpAll(() async {
    _tourPortOffset = await reservePortOffset();
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  _lanternHybridWalks();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(_channelName), null);
  });

  group('AetherArguments.build — protocol table (evidence-locked)', () {
    // v4.20: [protocol] is the WARP LEG; a family member rides in [chain].
    List<String> build(
      ProtocolId id, {
      String? country,
      int scan = 5,
      ProtocolId? chain,
    }) => AetherArguments.build(
          protocol: (id.isTor || id.isPsiphon) ? ProtocolId.wireguard : id,
          chain: chain ?? ((id.isTor || id.isPsiphon) ? id : null),
          countryCode: country,
          scanSpeed: scan,
          filesDir: '/data/files',
          nativeLibraryDir: '/data/lib',
        );

    test('masque', () {
      expect(
        build(ProtocolId.masque),
        containsAllInOrder(['--protocol', 'masque']),
      );
    });
    test('wireguard', () {
      expect(
        build(ProtocolId.wireguard),
        containsAllInOrder(['--protocol', 'wg']),
      );
    });
    test('gool', () {
      expect(build(ProtocolId.gool), containsAllInOrder(['--protocol', 'gool']));
    });
    test('goolClassic sets BOTH the protocol and the classic submode', () {
      expect(
        build(ProtocolId.goolClassic),
        containsAllInOrder(['--protocol', 'gool', '--gool-classic']),
      );
    });
    test('mim', () {
      expect(build(ProtocolId.mim), containsAllInOrder(['--protocol', 'mim']));
    });

    test(
      'v4.20 CHAIN keeps the WARP leg: --psiphon AND --protocol wg together '
      '(«اول وایرگارد وصل شه و بعد سایفون»)',
      () {
        final args = build(ProtocolId.wireguard, chain: ProtocolId.psiphonChain);
        expect(args, contains('--psiphon'));
        expect(args, containsAllInOrder(['--protocol', 'wg']));
        expect(
          args,
          containsAllInOrder(['--psiphon-bin', '/data/lib/libpsiphon.so']),
        );
        expect(
          args,
          containsAllInOrder(['--psiphon-dir', '/data/files/aether/psiphon']),
        );
      },
    );
    test('v4.20 CHAIN honors a DIFFERENT leg too (gool under psiphon)', () {
      final args = build(ProtocolId.gool, chain: ProtocolId.psiphonChain);
      expect(args, containsAllInOrder(['--protocol', 'gool', '--psiphon']));
    });
    test('torChain rides on the leg (--tor + --protocol wg)', () {
      final args = build(ProtocolId.wireguard, chain: ProtocolId.torChain);
      expect(args, contains('--tor'));
      expect(args, containsAllInOrder(['--protocol', 'wg']));
    });
    test(
      'v4.20 tor modes carry the lyrebird PT + a writable state dir '
      '(without --tor-pt the auto-bridge plan finds NO transport on Android)',
      () {
        for (final chain in [
          ProtocolId.torChain,
          ProtocolId.torReverse,
          ProtocolId.torOnly,
        ]) {
          final args = build(ProtocolId.wireguard, chain: chain);
          expect(args, containsAllInOrder([
            '--tor-pt',
            'obfs4=/data/lib/liblyrebird.so',
          ]), reason: '$chain must claim obfs4 on the packaged lyrebird');
          expect(args, containsAllInOrder([
            '--tor-pt',
            'snowflake=/data/lib/liblyrebird.so',
          ]), reason: 'aether PT_BINARIES maps lyrebird to snowflake too');
          expect(
            args,
            containsAllInOrder(['--tor-dir', '/data/files/aether/tor-state']),
            reason: '$chain needs a writable tor state dir',
          );
        }
        // PT args are ONLY for the tor family — psiphon/plain never see them.
        expect(
          build(ProtocolId.wireguard, chain: ProtocolId.psiphonChain),
          isNot(contains('--tor-pt')),
        );
        expect(build(ProtocolId.wireguard), isNot(contains('--tor-pt')));
      },
    );
    test(
      'v4.20 REVERSE maps the UDP-to-WARP legs to masque (the core refuses '
      'wg/gool-classic on reverse: lib.rs L203-218/L229-244)',
      () {
        final args = build(ProtocolId.wireguard, chain: ProtocolId.torReverse);
        expect(args, contains('--tor-reverse'));
        expect(args, containsAllInOrder(['--protocol', 'masque']));
        expect(args, isNot(contains('wg')));

        final psiphonArgs = build(
          ProtocolId.goolClassic,
          chain: ProtocolId.psiphonReverse,
        );
        expect(psiphonArgs, contains('--psiphon-reverse'));
        expect(psiphonArgs, containsAllInOrder(['--protocol', 'masque']));
      },
    );
    test(
      'v4.20 ONLY modes pass the core default protocol (the interactive '
      'select_protocol menu must never hang a headless job)',
      () {
        final tor = build(ProtocolId.wireguard, chain: ProtocolId.torOnly);
        expect(tor, contains('--tor-only'));
        expect(tor, containsAllInOrder(['--protocol', 'masque']));

        final psiphon = build(ProtocolId.gool, chain: ProtocolId.psiphonOnly);
        expect(psiphon, contains('--psiphon-only'));
        expect(psiphon, containsAllInOrder(['--protocol', 'masque']));
        expect(psiphon, containsAllInOrder([
          '--psiphon-bin',
          '/data/lib/libpsiphon.so',
        ]));
      },
    );
    test('psiphonReverse still gets the PT binary (its exit is WARP)', () {
      final args = build(ProtocolId.masque, chain: ProtocolId.psiphonReverse);
      expect(args, contains('--psiphon-reverse'));
      expect(args, containsAllInOrder(['--psiphon-bin', '/data/lib/libpsiphon.so']));
    });
    test('psiphonOnly', () {
      final args = build(ProtocolId.masque, chain: ProtocolId.psiphonOnly);
      expect(args, contains('--psiphon-only'));
      expect(args, containsAllInOrder(['--psiphon-bin', '/data/lib/libpsiphon.so']));
    });
    test('auto falls back to the core default protocol (masque)', () {
      expect(
        build(ProtocolId.auto),
        containsAllInOrder(['--protocol', 'masque']),
      );
    });
    test('effectiveMode: the overlay wins; auto resolves to masque', () {
      expect(
        AetherArguments.effectiveMode(ProtocolId.wireguard, ProtocolId.torChain),
        ProtocolId.torChain,
      );
      expect(
        AetherArguments.effectiveMode(ProtocolId.auto, null),
        ProtocolId.masque,
      );
      expect(
        AetherArguments.effectiveMode(ProtocolId.gool, null),
        ProtocolId.gool,
      );
    });

    test('common args are always present', () {
      final args = build(ProtocolId.masque);
      expect(args, containsAllInOrder(['--bind', '127.0.0.1:1819']));
      expect(args, containsAllInOrder(['--config', '/data/files/aether/warp.toml']));
      expect(args, containsAllInOrder(['--log-level', 'info']));
      expect(args, containsAllInOrder(['--scan', 'turbo'])); // scanSpeed 5
    });
  });

  group('AetherArguments.build — country pinning is honest per exit kind', () {
    List<String> build(ProtocolId id, ProtocolId? chain, String country) =>
        AetherArguments.build(
          protocol: id,
          chain: chain,
          countryCode: country,
          filesDir: '/f',
          nativeLibraryDir: '/l',
        );

    test('WARP-exit mode pins --exit-loc (uppercased)', () {
      expect(
        build(ProtocolId.masque, null, 'de'),
        containsAllInOrder(['--exit-loc', 'DE']),
      );
      expect(
        build(ProtocolId.wireguard, null, 'nl'),
        containsAllInOrder(['--exit-loc', 'NL']),
      );
      // psiphonReverse exits through WARP → exit-loc applies.
      expect(
        build(ProtocolId.masque, ProtocolId.psiphonReverse, 'de'),
        containsAllInOrder(['--exit-loc', 'DE']),
      );
    });

    test('Psiphon-exit mode pins --psiphon-region (lowercased)', () {
      expect(
        build(ProtocolId.wireguard, ProtocolId.psiphonChain, 'de'),
        containsAllInOrder(['--psiphon-region', 'de']),
      );
      expect(
        build(ProtocolId.masque, ProtocolId.psiphonOnly, 'de'),
        containsAllInOrder(['--psiphon-region', 'de']),
      );
    });

    test('Tor exits are NOT pinned (would be a lie)', () {
      final args = build(ProtocolId.wireguard, ProtocolId.torChain, 'de');
      expect(args, isNot(contains('--exit-loc')));
      expect(args, isNot(contains('--psiphon-region')));
    });
  });

  group('AetherArguments.scanProfile — «سرعت اسکن» 1..5', () {
    test('5=turbo 4=balanced 3=thorough 2=verified 1=ironclad; clamped', () {
      expect(AetherArguments.scanProfile(5), 'turbo');
      expect(AetherArguments.scanProfile(4), 'balanced');
      expect(AetherArguments.scanProfile(3), 'thorough');
      expect(AetherArguments.scanProfile(2), 'verified');
      expect(AetherArguments.scanProfile(1), 'ironclad');
      expect(AetherArguments.scanProfile(99), 'turbo');
      expect(AetherArguments.scanProfile(0), 'ironclad');
    });
  });

  // v4.31 — the round-7 settings expansion: every new knob folds into the
  // pinned CLI surface exactly once, and only when it differs from the
  // core's own default.
  group('AetherArguments.coreArgs — the v4.31 expansion', () {
    List<String> build({
      ProtocolId protocol = ProtocolId.masque,
      ProtocolId? chain,
      CoreSettings? core,
    }) => AetherArguments.build(
          protocol: protocol,
          chain: chain,
          core: core,
          filesDir: '/data/files',
          nativeLibraryDir: '/data/lib',
        );

    test('manual tor bridges: one --tor-bridge per line (comments skipped)',
        () {
      final core = CoreSettings()
        ..torBridges = TorBridgePolicy.custom
        ..torBridgeLines = '# from bridgedb\n'
            'obfs4 1.2.3.4:443 FINGERPRINT cert=abc iat-mode=0\n'
            '\n'
            'webtunnel 5.6.7.8:8443 FINGERPRINT2 url=https://x/y\n';
      final args = build(
        protocol: ProtocolId.wireguard,
        chain: ProtocolId.torChain,
        core: core,
      );
      expect(
        args,
        containsAllInOrder([
          '--tor-bridge',
          'obfs4 1.2.3.4:443 FINGERPRINT cert=abc iat-mode=0',
        ]),
      );
      expect(
        args,
        containsAllInOrder([
          '--tor-bridge',
          'webtunnel 5.6.7.8:8443 FINGERPRINT2 url=https://x/y',
        ]),
      );
      expect(args, isNot(contains('--no-tor-bridges')));
    });

    test('bridge policy off still passes --no-tor-bridges only', () {
      final core = CoreSettings()..torBridges = TorBridgePolicy.off;
      final args = build(
        protocol: ProtocolId.wireguard,
        chain: ProtocolId.torOnly,
        core: core,
      );
      expect(args, contains('--no-tor-bridges'));
      expect(args, isNot(contains('--tor-bridge')));
    });

    // v4.37 — the NON-INTERACTIVE decree: the IP version is EXPLICIT for
    // every value (an unset AETHER_IP made the core prompt stdin when the
    // app was launched from a terminal — «IP version to scan:»).
    test('IP version: v4 → -4, v6 → -6, dual → --dual (all explicit)', () {
      expect(
        build(core: CoreSettings()..ipVersion = IpVersion.v4),
        contains('-4'),
      );
      expect(
        build(core: CoreSettings()..ipVersion = IpVersion.v6),
        contains('-6'),
      );
      expect(
        build(core: CoreSettings()..ipVersion = IpVersion.dual),
        contains('--dual'),
      );
      final plain = build(core: CoreSettings());
      expect(plain, contains('-4')); // the v4 default is EXPLICIT now
      expect(plain, isNot(contains('-6')));
      expect(plain, isNot(contains('--dual')));
    });

    // v4.37 — the MASQUE transport is explicit both ways: an unset
    // AETHER_MASQUE_HTTP2 on the H3 side prompted «MASQUE transport:».
    test('transport: h2 → --h2, h3 → --h3 (both explicit)', () {
      expect(
        build(core: CoreSettings()..h2Transport = true),
        contains('--h2'),
      );
      expect(
        build(core: CoreSettings()..h2Transport = false),
        contains('--h3'),
      );
      expect(
        build(core: CoreSettings()..h2Transport = false),
        isNot(contains('--h2')),
      );
    });

    // v4.37 — the quick-reconnect prompt («Reconnect to it now without
    // rescanning? [Y/n]») is answered explicitly: --quick-reconnect carries
    // the exact value the non-TTY default already produced.
    test('quick reconnect is explicit (--quick-reconnect by default)', () {
      expect(build(core: CoreSettings()), contains('--quick-reconnect'));
      expect(
        build(protocol: ProtocolId.wireguard, chain: ProtocolId.psiphonChain),
        contains('--quick-reconnect'),
      );
    });

    // v1.1 — the scan-reuse setting: reuse → --quick-reconnect, fresh →
    // --no-quick-reconnect. Exactly ONE of the two always rides, so the
    // core's stdin prompt (want_quick_reconnect) can never be reached.
    test('scan reuse: --quick-reconnect vs --no-quick-reconnect, never both',
        () {
      final reuse = build(core: CoreSettings()..reuseLastScan = true);
      expect(reuse, contains('--quick-reconnect'));
      expect(reuse, isNot(contains('--no-quick-reconnect')));
      final fresh = build(core: CoreSettings()..reuseLastScan = false);
      expect(fresh, contains('--no-quick-reconnect'));
      expect(fresh, isNot(contains('--quick-reconnect')));
      // The family modes follow the same setting.
      expect(
        build(
          protocol: ProtocolId.masque,
          chain: ProtocolId.torChain,
          core: CoreSettings()..reuseLastScan = false,
        ),
        contains('--no-quick-reconnect'),
      );
      // A null core keeps the v4.37 reuse.
      expect(build(), contains('--quick-reconnect'));
    });

    test('masque SNI: always explicit, app default chatgpt.com', () {
      // S3.11 item 3 — the default selection is the first six presets
      // (chatgpt.com first); a single explicit name is passed as before.
      expect(defaultSniSelection().first, 'chatgpt.com');
      expect(defaultSniSelection(), hasLength(kMaxMasqueSnis));
      expect(
        build(core: CoreSettings()..masqueSnis = ['chatgpt.com']),
        containsAllInOrder(['--masque-sni', 'chatgpt.com']),
      );
      expect(
        build(core: CoreSettings()..masqueSni = 'grok.com'),
        containsAllInOrder(['--masque-sni', 'grok.com']),
      );
      // The core default is passed explicitly too (it overrides any
      // AETHER_MASQUE_SNI the SNI test planted in-process).
      expect(
        build(core: CoreSettings()..masqueSni = 'www.cloudflare.com'),
        containsAllInOrder(['--masque-sni', 'www.cloudflare.com']),
      );
      // A value the core would refuse (IP / not a domain) never reaches it.
      for (final bad in ['1.2.3.4', 'not a domain', 'localhost', '']) {
        expect(
          build(core: CoreSettings()..masqueSni = bad),
          containsAllInOrder(['--masque-sni', 'chatgpt.com']),
          reason: bad,
        );
      }
      expect(
        build(core: CoreSettings()).where((a) => a == '--masque-sni').length,
        1,
      );
    });

    test('manual peer: plain masque/wg legs only, valid ip:port only', () {
      final c = CoreSettings()..manualPeer = '162.159.198.2:443';
      expect(build(core: c), containsAllInOrder(['--peer', '162.159.198.2:443']));
      expect(
        build(protocol: ProtocolId.wireguard, core: c),
        containsAllInOrder(['--peer', '162.159.198.2:443']),
      );
      expect(build(protocol: ProtocolId.gool, core: c), isNot(contains('--peer')));
      expect(build(protocol: ProtocolId.mim, core: c), isNot(contains('--peer')));
      expect(
        build(protocol: ProtocolId.masque, chain: ProtocolId.torOnly, core: c),
        isNot(contains('--peer')),
      );
      expect(
        build(core: CoreSettings()..manualPeer = '162.159.198.2'),
        isNot(contains('--peer')),
      );
      expect(
        build(core: CoreSettings()..manualPeer = '[2606:4700:102::3]:443'),
        containsAllInOrder(['--peer', '[2606:4700:102::3]:443']),
      );
    });

    test('TLS: pinning + the fuller Chrome fingerprint fold on their own', () {
      final plain = build(core: CoreSettings());
      expect(plain, isNot(contains('--tls-verify')));
      expect(plain, isNot(contains('--tls-alps')));
      final c = CoreSettings()
        ..tlsVerify = true
        ..chromeFingerprint = true;
      final args = build(core: c);
      expect(args, contains('--tls-verify'));
      expect(
        args,
        containsAllInOrder(
            ['--tls-cert-compression', 'brotli', '--tls-alps', 'new']),
      );
    });

    test('upstream: every Aether mode dials through it (audit D9)', () {
      final core = CoreSettings()
        ..upstreamProxy = 'socks5://10.0.0.5:1080';
      expect(
        build(core: core),
        containsAllInOrder(['--upstream', 'socks5://10.0.0.5:1080']),
      );
      // Aether v2.5.0: the chain's WARP leg dials through it, and the
      // reverse/only modes bring Tor/Psiphon up through it before lib.rs
      // re-points AETHER_UPSTREAM at their carrier — never dropped.
      expect(
        build(chain: ProtocolId.psiphonChain, core: core),
        containsAllInOrder(['--upstream', 'socks5://10.0.0.5:1080']),
      );
    });

    test('ECH: auto / manual / off fold their own flags', () {
      final auto = CoreSettings()
        ..echMode = EchMode.auto
        ..echDns = 'https://1.1.1.1/dns-query';
      expect(
        build(core: auto),
        containsAllInOrder([
          '--ech',
          'auto',
          '--ech-dns',
          'https://1.1.1.1/dns-query',
        ]),
      );
      // v1.1 — `--ech-domain` is retired (cloudflare-ech.com, the core's
      // own default, is the only domain Cloudflare's edges decrypt).
      expect(build(core: auto), isNot(contains('--ech-domain')));

      final manual = CoreSettings()
        ..echMode = EchMode.manual
        ..echKey = 'AEDW BASE64==';
      expect(build(core: manual), containsAllInOrder(['--ech', 'AEDW BASE64==']));

      expect(build(core: CoreSettings()), isNot(contains('--ech')));
    });

    test('psiphon sets + server entries fold under the family gate', () {
      final core = CoreSettings()
        ..cdnSets = 'psiphon-akamai,vercel'
        ..psiphonServerEntries = '[{"ipAddress":"1.2.3.4"}]';
      final args = build(
        protocol: ProtocolId.wireguard,
        chain: ProtocolId.psiphonChain,
        core: core,
      );
      expect(
        args,
        containsAllInOrder(['--psiphon-cdn-sets', 'psiphon-akamai,vercel']),
      );
      expect(
        args,
        containsAllInOrder([
          '--psiphon-server-entries',
          '[{"ipAddress":"1.2.3.4"}]',
        ]),
      );
      // Plain modes carry no psiphon flags at all.
      final plain = build(core: core);
      expect(plain, isNot(contains('--psiphon-cdn-sets')));
      expect(plain, isNot(contains('--psiphon-server-entries')));
    });

    test('the family leg protocol maps to its own --protocol pair', () {
      expect(
        AetherArguments.legProtocolId(AetherLegProtocol.masque),
        ProtocolId.masque,
      );
      expect(
        AetherArguments.legProtocolId(AetherLegProtocol.goolClassic),
        ProtocolId.goolClassic,
      );
    });

    test('readyBudget widens with the family timeout settings', () {
      const base = Duration(seconds: 360);
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.torChain),
        base,
      );
      expect(
        PlatformEngineAdapter.readyBudget(
          ProtocolId.torChain,
          core: CoreSettings()..torBridgeSecs = 600,
        ),
        const Duration(seconds: 630),
      );
      expect(
        PlatformEngineAdapter.readyBudget(
          ProtocolId.psiphonChain,
          core: CoreSettings()..psiphonReadySecs = 300,
        ),
        const Duration(seconds: 330),
      );
    });

    test('CoreSettings roundtrips the new fields', () {
      final s = CoreSettings()
        ..torBridges = TorBridgePolicy.custom
        ..torBridgeLines = 'obfs4 1.2.3.4:443 cert=abc iat-mode=0'
        ..torDirectSecs = 120
        ..torBridgeSecs = 500
        ..cdnSets = 'vercel'
        ..psiphonReadySecs = 240
        ..psiphonServerEntries = '[]'
        ..torLegProtocol = AetherLegProtocol.gool
        ..psiphonLegProtocol = AetherLegProtocol.masque
        ..ipVersion = IpVersion.dual
        ..upstreamProxy = 'socks5://h:1'
        ..echMode = EchMode.auto
        ..echKey = 'K=='
        ..echDns = 'https://d'
        ..masqueSni = 'grok.com'
        ..reuseLastScan = false
        ..manualPeer = '162.159.198.2:443'
        ..chromeFingerprint = true
        ..tlsVerify = true;
      final back = CoreSettings.fromJson(
        (jsonDecode(jsonEncode(s.toJson())) as Map).cast<String, dynamic>(),
      );
      expect(back.encode(), s.encode());
    });

    // v4.31c — the v4.31 single-field migration: an old blob's
    // aetherLegProtocol seeds BOTH family legs; a new blob's per-family
    // values win over the legacy key.
    test('CoreSettings migrates the legacy aetherLegProtocol into both '
        'families', () {
      final migrated = CoreSettings.fromJson({
        'v': 1,
        'aetherLegProtocol': 'gool',
      });
      expect(migrated.torLegProtocol, AetherLegProtocol.gool);
      expect(migrated.psiphonLegProtocol, AetherLegProtocol.gool);
      // The legacy field no longer round-trips (dropped from toJson).
      expect(migrated.toJson().containsKey('aetherLegProtocol'), isFalse);

      // Per-family values beat the legacy key when both are present.
      final perFamily = CoreSettings.fromJson({
        'v': 1,
        'aetherLegProtocol': 'gool',
        'torLegProtocol': 'mim',
        'psiphonLegProtocol': 'masque',
      });
      expect(perFamily.torLegProtocol, AetherLegProtocol.mim);
      expect(perFamily.psiphonLegProtocol, AetherLegProtocol.masque);
      // A no-legacy, no-new-keys blob keeps the MASQUE default (v1.0.1:
      // «پروتکل دیفالت حالت های ترکیبی سایفون و تور رو هم ماسک قرار بده»).
      final bare = CoreSettings.fromJson({'v': 1});
      expect(bare.torLegProtocol, AetherLegProtocol.masque);
      expect(bare.psiphonLegProtocol, AetherLegProtocol.masque);
    });

  });

  group('ZeptunConfigToml.build', () {
    test('mobile preset + socks5 handler on the given port + fake-IP DNS', () {
      final toml = ZeptunConfigToml.build(socksPort: 1820, tcpOnly: false);
      expect(toml, contains('preset = "mobile"'));
      expect(toml, contains('kind = "socks5"'));
      expect(toml, contains('server = "127.0.0.1:1820"'));
      expect(toml, contains('fake_ip = true'));
      // UDP stays relayed (the plain UDP-carrying legs).
      expect(toml, isNot(contains('udp = ')));
    });

    // v4.31 — the TCP-only modes (every tor/psiphon family member): zeptun
    // REFUSES UDP flows (ICMP port-unreachable) instead of relaying them
    // into the core's silent drop-everything UDP relay.
    // v4.31b — the document schema's form: `udp` is a ?bool in zeptun's
    // config-document layer (config_json.zig), so the ONLY accepted values
    // are the bare words true/false. v4.31's `udp = "disabled"` (a quoted
    // string) failed zeptun_create_from_toml with ConfigError →
    // nativeStart rc≠0 → «establish-failed» on every tcpOnly connect.
    test('tcpOnly adds handler.socks5.udp = false (bool, not the enum tag)', () {
      final toml = ZeptunConfigToml.build(socksPort: 1821, tcpOnly: true);
      expect(toml, contains('preset = "mobile"'));
      expect(toml, contains('server = "127.0.0.1:1821"'));
      expect(toml, contains('udp = false'));
      // The quoted enum tag is REJECTED by the pinned parser (config_toml
      // scalar: a bool field accepts only the words true/false).
      expect(toml, isNot(contains('"disabled"')));
      expect(toml, contains('fake_ip = true'));
    });

    // v4.38 — the psiphon family's strict-socks handshake (the round-13
    // addendum defect: proxy worked, tunnel showed Connected with no data,
    // in every version). psiphon's goptlib listener (socksFlushReadBuffer,
    // psiphon/common/goptlib/socks.go) rejects ANY byte buffered after a
    // SOCKS message, so zeptun's pipelined handshake (greeting+request in
    // one write) and its optimistic data (payload riding the request write)
    // each killed every TCP flow of the psiphon TUNNEL while the walk's
    // sequential probe passed. Both keys are ?bool in the document schema
    // (config_json.zig), same bare-word form as `udp`.
    test('socksStrict adds pipeline = false + optimistic_data = false '
        '(the psiphon goptlib handshake fix)', () {
      final toml = ZeptunConfigToml.build(
        socksPort: 1821,
        tcpOnly: true,
        socksStrict: true,
      );
      expect(toml, contains('server = "127.0.0.1:1821"'));
      expect(toml, contains('pipeline = false'));
      expect(toml, contains('optimistic_data = false'));
      expect(toml, contains('fake_ip = true'));
    });

    test('every non-psiphon mode keeps the pipelined default (no strict keys)',
        () {
      // The plain WARP legs (1819) and the tor family (1820, aether's own
      // sequential socks.rs) read the stream with exact-size reads —
      // pipelining is harmless there and stays enabled.
      final plain = ZeptunConfigToml.build(socksPort: 1819, tcpOnly: false);
      expect(plain, isNot(contains('pipeline = ')));
      expect(plain, isNot(contains('optimistic_data = ')));
      final tor = ZeptunConfigToml.build(socksPort: 1820, tcpOnly: true);
      expect(tor, isNot(contains('pipeline = ')));
      expect(tor, isNot(contains('optimistic_data = ')));
    });
  });

  group('TunnelProbe.parseBody', () {
    const body = 'fl=x\nh=www.cloudflare.com\nip=162.158.1.1\nts=1700000000.000\n'
        'visit_scheme=https\nuag=test\ncolo=FRA\nloc=DE\ntls=TLSv1.3\n'
        'sni=plaintext\nwarp=on\ngateway=off\nrbi=off\nkex=X25519\n';

    test('parses exit country, ip, warp and lowercases the code', () {
      final r = TunnelProbe.parseBody(body, 123);
      expect(r.exitCountryCode, 'de');
      expect(r.exitIp, '162.158.1.1');
      expect(r.warp, isTrue);
      expect(r.pingMs, 123);
    });

    test('parses an HTTP-wrapped trace body', () {
      final r = TunnelProbe.parseBody(
        'HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n\r\n$body',
        7,
      );
      expect(r.exitCountryCode, 'de');
      expect(r.pingMs, 7);
    });

    test('a body without loc= fails the probe (never fabricated)', () {
      expect(
        () => TunnelProbe.parseBody('fl=x\nip=1.2.3.4\n', 5),
        throwsA(isA<SocketException>()),
      );
    });

    // v4.31 — the Tor-network pseudo country (owner round 7: «اسمش رو هم
    // T1 نوشته بود»): the trace still succeeds, the raw code stays for the
    // resolver, and the STATS event carries null (no «T1» name, no fake
    // flag).
    test('loc=T1 (the Tor network) parses as a PSEUDO country', () {
      final r = TunnelProbe.parseBody(
        'fl=x\nip=185.220.101.1\ncolo=FRA\nloc=T1\ntls=TLSv1.3\nwarp=off\n',
        42,
      );
      expect(r.exitCountryCode, 't1');
      expect(r.exitIp, '185.220.101.1');
      expect(r.countryIsPseudo, isTrue);
      final stats = PlatformEngineAdapter.statsEvent(r);
      expect(stats.exitCountryCode, isNull);
      expect(stats.pingMs, 42);
    });

    test('a real country is not pseudo', () {
      const body = 'fl=x\nip=1.1.1.1\nloc=DE\nwarp=off\n';
      final r = TunnelProbe.parseBody(body, 1);
      expect(r.countryIsPseudo, isFalse);
      expect(PlatformEngineAdapter.statsEvent(r).exitCountryCode, 'de');
    });
  });

  group('TunnelProbe against a REAL local SOCKS5 listener', () {
    test('listener readiness', () async {
      final server = await _FakeSocks5Server().start();
      try {
        expect(await TunnelProbe.isListenerReady(server.port), isTrue);
        expect(await TunnelProbe.waitForListener(server.port), isTrue);
      } finally {
        await server.dispose();
      }
      expect(await TunnelProbe.isListenerReady(1), isFalse);
    });

    test('full probe: SOCKS5 CONNECT (domain) + trace → ping + exit country', () async {
      final server = await _FakeSocks5Server().start();
      try {
        final result = await TunnelProbe().trace(port: server.port);
        expect(result.exitCountryCode, 'de');
        expect(result.warp, isTrue);
        expect(result.pingMs, greaterThanOrEqualTo(0));
        // The CONNECT request dialed the DOMAIN through the proxy.
        expect(server.lastConnectTarget, 'www.cloudflare.com');
        expect(server.lastConnectWasDomain, isTrue);
      } finally {
        await server.dispose();
      }
    });

    test('a SOCKS5 server that refuses CONNECT fails the probe', () async {
      final bad = await _FakeSocks5Server(refuseConnect: true).start();
      try {
        await expectLater(
          TunnelProbe().trace(port: bad.port),
          throwsA(isA<SocketException>()),
        );
      } finally {
        await bad.dispose();
      }
    });
  });

  group('r32 item 15 — a Psiphon session never poisons the next protocol', () {
    test(
      'psiphon core leaves AETHER_* behind and fails; the next masque '
      'connect starts with a clean environment and connects', () async {
      mockChannel();
      final psiListener = await _FakeSocks5Server().startOn(1821);
      final masqueListener = await _FakeSocks5Server().startOn(1819);
      try {
        // Session 1: psiphon. The real core's cli.rs/lib.rs set_var calls
        // are simulated by the fake (upstream at the dead relay, the mode
        // select, the timeout); then the job dies (the Windows report).
        final psi = _EnvPlantingCore({
          'AETHER_PSIPHON': 'only',
          'AETHER_UPSTREAM': 'socks5://127.0.0.1:59999',
          'AETHER_MASQUE_HTTP2': '1',
          'AETHER_PSIPHON_READY_SECS': '30',
        })..pollState = 'error';
        final a1 = PlatformEngineAdapter(coreFactory: () => psi);
        final e1 = <EngineEvent>[];
        a1.events.listen(e1.add);
        a1.bind(_FixedConfig(
          selectedProtocol: ProtocolId.psiphonOnly,
          connectionMode: ConnectionMode.proxy,
        ));
        await a1.connect();
        await pumpEventQueue();
        await a1.disconnect();
        await pumpEventQueue();
        expect(aetherEnvVar('AETHER_UPSTREAM'), isNotNull,
            reason: 'the leftover the old Windows build never cleared');

        // Session 2: a different protocol in the same process.
        final masque = _EnvPlantingCore(const {});
        final a2 = PlatformEngineAdapter(coreFactory: () => masque);
        final e2 = <EngineEvent>[];
        a2.events.listen(e2.add);
        a2.bind(_FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.proxy,
        ));
        await a2.connect();
        await pumpEventQueue();
        for (final v in [
          'AETHER_PSIPHON',
          'AETHER_UPSTREAM',
          'AETHER_MASQUE_HTTP2',
          'AETHER_PSIPHON_READY_SECS',
        ]) {
          expect(masque.envAtStart[v], isNull, reason: '$v leaked');
        }
        expect(statesOf(e2).last, VpnState.connected);
        await a2.disconnect();
        await pumpEventQueue();
        expect(statesOf(e2).last, VpnState.disconnected);
      } finally {
        clearAetherEnvironment();
        await psiListener.dispose();
        await masqueListener.dispose();
      }
    });

    test('the Windows env backend is kernel32, never libc', () {
      expect(aetherEnvBackendFor(isWindows: true), AetherEnvBackend.win32);
      expect(aetherEnvBackendFor(isWindows: false), AetherEnvBackend.posix);
      // On this (Linux) host kernel32 does not exist: the win32 path must
      // fail honestly instead of silently writing the libc copy.
      debugAetherEnvBackend = AetherEnvBackend.win32;
      try {
        expect(setAetherEnvVar('AETHER_TOR', 'x'), isFalse);
        expect(aetherEnvVar('AETHER_TOR'), isNull);
        expect(clearAetherEnvironment(), 0);
      } finally {
        debugAetherEnvBackend = null;
      }
      expect(aetherEnvVar('AETHER_TOR'), isNull);
    });
  });

  group('PlatformEngineAdapter — state walks (mocked channel, fake core)', () {
    late _FakeSocks5Server listener;

    setUp(() async {
      // The adapter uses the evidence-locked ports; masque = 1819.
      listener = await _FakeSocks5Server().startOn(1819);
    });

    tearDown(() async {
      await listener.dispose();
    });

    test('proxy mode: connecting → connected ONLY via the probe; core args locked', () async {
      mockChannel();
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.proxy,
          selectedCountryCode: 'de',
        ),
      );

      await adapter.connect();
      // The adapter's broadcast controller delivers asynchronously — drain
      // the microtask queue before asserting on emitted events.
      await pumpEventQueue();

      expect(statesOf(events), [VpnState.connecting, VpnState.connected]);
      final stats = events.whereType<EngineStatsUpdated>().single;
      expect(stats.exitCountryCode, 'de');
      expect(stats.pingMs, isNotNull);

      // The core received the evidence-locked argument set.
      expect(core.startedArgs.single, containsAllInOrder(['--protocol', 'masque']));
      expect(core.startedArgs.single, containsAllInOrder(['--exit-loc', 'DE']));
      expect(
        core.startedArgs.single,
        containsAllInOrder(['--config', '/data/test/files/aether/warp.toml']),
      );

      // Steady state: the ticker refreshes REAL stats (job alive + probe).
      await adapter.debugTick();
      await pumpEventQueue();
      expect(events.whereType<EngineStatsUpdated>().length, 2);

      // Disconnect: job cancelled + freed; no VPN to stop in proxy mode.
      await adapter.disconnect();
      await pumpEventQueue();
      expect(core.cancelled, [42]);
      expect(core.freed, [42]);
      expect(statesOf(events).last, VpnState.disconnected);
    });

    test(
      'UI polish 12-11: the steady-state tick traces once per 6 ticks '
      '(local liveness in between); measurePing is one on-demand trace',
      () async {
      mockChannel();
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.proxy,
          selectedCountryCode: 'de',
        ),
      );
      await adapter.connect();
      await pumpEventQueue();
      expect(statesOf(events).last, VpnState.connected);

      final afterConnect = listener._connectsSeen;
      await adapter.debugTick(); // tick 0 — traces
      await pumpEventQueue();
      expect(listener._connectsSeen, afterConnect + 1);
      for (var i = 0; i < 5; i++) {
        await adapter.debugTick(); // ticks 1–5 — local only
      }
      await pumpEventQueue();
      expect(listener._connectsSeen, afterConnect + 1);
      // Every tick still reports the counters (ping-less stats).
      expect(events.whereType<EngineStatsUpdated>().length, 1 + 6);
      expect(events.whereType<EngineHealthProbeFailed>(), isEmpty);
      await adapter.debugTick(); // tick 6 — traces again
      await pumpEventQueue();
      expect(listener._connectsSeen, afterConnect + 2);

      final ping = await adapter.measurePing();
      expect(ping, isNotNull);
      expect(listener._connectsSeen, afterConnect + 3);

      await adapter.disconnect();
      await pumpEventQueue();
      expect(await adapter.measurePing(), isNull);
    });

    test(
      'r33 desktop background: the trace runs every 3rd tick, liveness '
      'every tick; foreground restores the per-tick trace', () async {
      mockChannel();
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.proxy,
          selectedCountryCode: 'de',
        ),
      );
      AppActivity.debugDesktop = true;
      try {
        await adapter.connect();
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        final base = events.whereType<EngineStatsUpdated>().length;

        AppActivity.onLifecycle(AppLifecycleState.inactive);
        await adapter.debugTick(); // first tick of the ticker: traces
        await pumpEventQueue();
        expect(events.whereType<EngineStatsUpdated>().length, base + 1);
        await adapter.debugTick(); // not due: listener check only
        await adapter.debugTick();
        await pumpEventQueue();
        expect(events.whereType<EngineStatsUpdated>().length, base + 1);
        expect(events.whereType<EngineHealthProbeFailed>(), isEmpty);

        AppActivity.onLifecycle(AppLifecycleState.resumed);
        await adapter.debugTick();
        await pumpEventQueue();
        expect(events.whereType<EngineStatsUpdated>().length, base + 2);

        await adapter.disconnect();
        await pumpEventQueue();
      } finally {
        AppActivity.debugDesktop = null;
        AppActivity.foreground.value = true;
        AppActivity.mobileVisible.value = true;
      }
    });

    test(
      '2.5.0 mobile background: the trace runs every 6th tick while the '
      'phone UI is paused; resume restores the per-tick trace', () async {
      mockChannel();
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.proxy,
          selectedCountryCode: 'de',
        ),
      );
      AppActivity.debugDesktop = false;
      try {
        await adapter.connect();
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        final base = events.whereType<EngineStatsUpdated>().length;

        AppActivity.onLifecycle(AppLifecycleState.paused);
        await adapter.debugTick(); // first tick: traces
        await pumpEventQueue();
        expect(events.whereType<EngineStatsUpdated>().length, base + 1);
        for (var i = 0; i < 4; i++) {
          await adapter.debugTick(); // not due: listener check only
        }
        await pumpEventQueue();
        expect(events.whereType<EngineStatsUpdated>().length, base + 1);
        expect(events.whereType<EngineHealthProbeFailed>(), isEmpty);

        AppActivity.onLifecycle(AppLifecycleState.resumed);
        await adapter.debugTick();
        await pumpEventQueue();
        expect(events.whereType<EngineStatsUpdated>().length, base + 2);

        await adapter.disconnect();
        await pumpEventQueue();
      } finally {
        AppActivity.debugDesktop = null;
        AppActivity.mobileVisible.value = true;
      }
    });

    test(
      'v4.21 per-family location: a psiphon pick pins --psiphon-region; '
      'AUTO passes no flag (the core\'s own choice)', () async {
      mockChannel();
      final listener = await _FakeSocks5Server().startOn(1821);
      try {
        final core = _FakeCore();
        final adapter = PlatformEngineAdapter(coreFactory: () => core);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.psiphonChain,
            connectionMode: ConnectionMode.proxy,
            psiphonLocation: 'de',
          ),
        );
        await adapter.connect();
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        expect(
          core.startedArgs.single,
          containsAllInOrder(['--psiphon-region', 'de']),
        );
        await adapter.disconnect();
        await pumpEventQueue();

        // AUTO: no region flag at all — the core picks its own egress
        // (owner: «این انتخاب خودکار قابلیت خود هسته هاست»).
        final core2 = _FakeCore();
        final adapter2 = PlatformEngineAdapter(coreFactory: () => core2);
        adapter2.events.listen(events.add);
        adapter2.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.psiphonChain,
            connectionMode: ConnectionMode.proxy,
            psiphonLocation: 'auto',
          ),
        );
        await adapter2.connect();
        await pumpEventQueue();
        expect(core2.startedArgs.single, isNot(contains('--psiphon-region')));
        await adapter2.disconnect();
        await pumpEventQueue();
      } finally {
        await listener.dispose();
      }
    });

    test(
      'v4.31c per-family legs: torChain rides torLegProtocol, psiphonChain '
      'its own — never the other family\'s pick', () async {
        mockChannel();
        // torChain serves 1820; psiphonChain serves 1821.
        final torListener = await _FakeSocks5Server().startOn(1820);
        final psiphonListener = await _FakeSocks5Server().startOn(1821);
        try {
          // TOR family: gool under tor (torLegProtocol = gool).
          final core = _FakeCore();
          final adapter = PlatformEngineAdapter(coreFactory: () => core);
          final events = <EngineEvent>[];
          adapter.events.listen(events.add);
          adapter.bind(
            _FixedConfig(
              selectedProtocol: ProtocolId.torChain,
              connectionMode: ConnectionMode.proxy,
              coreSettings: CoreSettings()
                ..torLegProtocol = AetherLegProtocol.gool
                ..psiphonLegProtocol = AetherLegProtocol.mim,
            ),
          );
          await adapter.connect();
          await pumpEventQueue();
          expect(statesOf(events).last, VpnState.connected);
          expect(
            core.startedArgs.single,
            containsAllInOrder(['--protocol', 'gool', '--tor']),
          );
          await adapter.disconnect();
          await pumpEventQueue();

          // PSIPHON family on the SAME settings: mim under psiphon — the
          // psiphon leg, not the tor pick.
          final core2 = _FakeCore();
          final adapter2 = PlatformEngineAdapter(coreFactory: () => core2);
          adapter2.events.listen(events.add);
          adapter2.bind(
            _FixedConfig(
              selectedProtocol: ProtocolId.psiphonChain,
              connectionMode: ConnectionMode.proxy,
              coreSettings: CoreSettings()
                ..torLegProtocol = AetherLegProtocol.gool
                ..psiphonLegProtocol = AetherLegProtocol.mim,
            ),
          );
          await adapter2.connect();
          await pumpEventQueue();
          expect(
            core2.startedArgs.single,
            containsAllInOrder(['--protocol', 'mim', '--psiphon']),
          );
          await adapter2.disconnect();
          await pumpEventQueue();

          // v1.0.1 — the family legs' factory default is MASQUE (owner:
          // «پروتکل دیفالت حالت های ترکیبی سایفون و تور رو هم ماسک قرار بده»).
          final core3 = _FakeCore();
          final adapter3 = PlatformEngineAdapter(coreFactory: () => core3);
          adapter3.events.listen(events.add);
          adapter3.bind(
            _FixedConfig(
              selectedProtocol: ProtocolId.psiphonChain,
              connectionMode: ConnectionMode.proxy,
            ),
          );
          await adapter3.connect();
          await pumpEventQueue();
          expect(
            core3.startedArgs.single,
            containsAllInOrder(['--protocol', 'masque', '--psiphon']),
          );
          await adapter3.disconnect();
          await pumpEventQueue();
        } finally {
          await torListener.dispose();
          await psiphonListener.dispose();
        }
      },
    );

    test(
      'v4.21 per-family location: a tor pick pins --exit-loc on torReverse; '
      'tor-exit modes never carry a country pin', () async {
      mockChannel();
      // Reuses the group's setUp listener on 1819 (torReverse serves the
      // main --bind listener).
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.torReverse,
          connectionMode: ConnectionMode.proxy,
          torLocation: 'nl',
        ),
      );
      await adapter.connect();
      await pumpEventQueue();
      expect(statesOf(events).last, VpnState.connected);
      // torReverse exits through WARP → the pick lands on --exit-loc.
      expect(
        core.startedArgs.single,
        containsAllInOrder(['--exit-loc', 'NL']),
      );
      await adapter.disconnect();
      await pumpEventQueue();

      // torChain/torOnly: no pin exists in the core — the pick stays a UI
      // memory and NEVER reaches the command line (asserted at the pure
      // builder level).
      expect(
        AetherArguments.build(
          protocol: ProtocolId.wireguard,
          chain: ProtocolId.torChain,
          countryCode: 'de',
          filesDir: '/data/test/files',
          nativeLibraryDir: '/data/test/lib',
        ),
        isNot(contains('--exit-loc')),
      );
    });

    test(
      'r32 Windows: startVpn carries the routing text; teardown reaps '
      'orphaned child cores', () async {
      final startArgs = <Map<Object?, Object?>>[];
      final calls = <String>[];
      mockChannel(onStartVpnArgs: startArgs.add, onCall: calls.add);
      PlatformEngineAdapter.debugWindowsRouting = true;
      try {
        final core = _FakeCore();
        final adapter = PlatformEngineAdapter(coreFactory: () => core);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.masque,
            connectionMode: ConnectionMode.tunnel,
            coreSettings: CoreSettings(routeDirect: '5.1.0.0/16\nexample.ir'),
          ),
        );
        unawaited(adapter.connect());
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        final routes = startArgs.single['directRoutes'] as String;
        expect(routes, contains('[direct]'));
        expect(routes, contains('5.1.0.0/16'));
        expect(routes, contains('example.ir'));
        await adapter.disconnect();
        await pumpEventQueue();
        expect(calls, contains('reapChildCores'));
        // Reaped after the tunnel stop (and before any next start).
        expect(calls.lastIndexOf('reapChildCores'),
            greaterThan(calls.lastIndexOf('stopVpn')));
      } finally {
        PlatformEngineAdapter.debugWindowsRouting = null;
      }
    });

    // ---- Windows parity: the System Proxy mode --------------------------
    test(
      'Windows System Proxy mode: after the probe, setSystemProxy points the '
      'OS proxy at the routing front with the session policy; disconnect '
      'restores it before the core goes', () async {
      final calls = <String>[];
      final proxyArgs = <Map<Object?, Object?>>[];
      mockChannel(
        onCall: calls.add,
        onOther: (call) {
          if (call.method == 'setSystemProxy') {
            proxyArgs.add((call.arguments as Map).cast<Object?, Object?>());
          }
          return null;
        },
      );
      PlatformEngineAdapter.debugWindowsRouting = true;
      try {
        final core = _FakeCore();
        final adapter = PlatformEngineAdapter(coreFactory: () => core);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.masque,
            connectionMode: ConnectionMode.proxy,
            coreSettings: CoreSettings(
              systemProxy: true,
              routeDirect: 'example.ir',
            ),
          ),
        );
        unawaited(adapter.connect());
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        expect(calls, isNot(contains('startVpn')));
        final a = proxyArgs.single;
        expect(a['routing'], isTrue);
        expect(a['port'], 1819);
        expect(a['directRoutes'] as String, contains('example.ir'));
        expect(a['appTunnelMode'], 'all');
        expect(a.containsKey('hybridRouting'), isFalse); // single-tunnel
        // Connected only AFTER the OS proxy moved.
        await adapter.disconnect();
        await pumpEventQueue();
        expect(calls, contains('clearSystemProxy'));
        expect(calls.indexOf('clearSystemProxy'),
            lessThan(calls.lastIndexOf('reapChildCores')));
      } finally {
        PlatformEngineAdapter.debugWindowsRouting = null;
      }
    });

    test(
      'Windows System Proxy mode: a refused setSystemProxy fails the walk '
      'honestly (systemProxyFailed), never a Connected that proxies nothing',
      () async {
      mockChannel(
        onOther: (call) {
          if (call.method == 'setSystemProxy') {
            throw PlatformException(
                code: 'systemProxyFailed',
                message: 'cannot open the Internet Settings registry key');
          }
          return null;
        },
      );
      PlatformEngineAdapter.debugWindowsRouting = true;
      try {
        final core = _FakeCore();
        final adapter = PlatformEngineAdapter(coreFactory: () => core);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.masque,
            connectionMode: ConnectionMode.proxy,
            coreSettings: CoreSettings(systemProxy: true),
          ),
        );
        unawaited(adapter.connect());
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await pumpEventQueue();
        final states = statesOf(events);
        expect(states, isNot(contains(VpnState.connected)));
        expect(states.last, VpnState.failed);
        final failure = events
            .whereType<EngineStateChanged>()
            .lastWhere((e) => e.state == VpnState.failed);
        expect(failure.errorCode, 'systemProxyFailed');
      } finally {
        PlatformEngineAdapter.debugWindowsRouting = null;
      }
    });

    test('plain proxy mode never touches the OS proxy (systemProxy off)',
        () async {
      final calls = <String>[];
      mockChannel(onCall: calls.add);
      PlatformEngineAdapter.debugWindowsRouting = true;
      try {
        final core = _FakeCore();
        final adapter = PlatformEngineAdapter(coreFactory: () => core);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.masque,
            connectionMode: ConnectionMode.proxy,
            coreSettings: CoreSettings(),
          ),
        );
        unawaited(adapter.connect());
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        await adapter.disconnect();
        await pumpEventQueue();
        expect(calls, isNot(contains('setSystemProxy')));
        expect(calls, isNot(contains('clearSystemProxy')));
      } finally {
        PlatformEngineAdapter.debugWindowsRouting = null;
      }
    });

    test('systemProxyArgs carries the hybrid policy for a hybrid protocol',
        () async {
      final args = await PlatformEngineAdapter.systemProxyArgs(
        _FixedConfig(
          selectedProtocol: ProtocolId.psiphonChain,
          connectionMode: ConnectionMode.proxy,
          coreSettings: CoreSettings(systemProxy: true),
        ),
        ProtocolId.psiphonChain,
        port: 1821,
        loadAsset: (_) async => '',
      );
      expect(args['port'], 1821);
      final policy = jsonDecode(args['hybridRouting'] as String) as Map;
      expect(policy['profile'], 'psiphonChain');
      expect((policy['tunnels'] as List).length, 2);
    });

    // ---- Windows «Tor over WARP» (Se7en-Pro pattern, tor.exe) ----------
    test(
      'Windows torChain: aether runs WARP only (no --tor), tor.exe rides '
      'the WARP SOCKS port and serves the Tor port; disconnect kills it',
      () async {
        final off = await reservePortOffset(); // displaced: 44819 = WARP, 44820 = Tor
        final warp = await _FakeSocks5Server().startOn(1819 + off);
        _FakeSocks5Server? torListener;
        final tmp = Directory.systemTemp.createTempSync('aethone_tor_');
        final torExe = File('${tmp.path}/tor.exe')..writeAsStringSync('');
        Directory('${tmp.path}/tor').createSync();
        File('${tmp.path}/tor/geoip').writeAsStringSync('');
        File('${tmp.path}/tor/geoip6').writeAsStringSync('');
        _FakeTorProcess? proc;
        List<String>? torArgs;
        final calls = <String>[];
        PlatformEngineAdapter.debugWindowsRouting = true;
        PlatformEngineAdapter.debugTorStarter = (exe, args) async {
          expect(exe, torExe.path);
          torArgs = args;
          final p = proc = _FakeTorProcess();
          torListener = await _FakeSocks5Server().startOn(1820 + off);
          p.emit('[notice] Bootstrapped 0% (starting): Starting');
          p.emit('[notice] Bootstrapped 15% (onehop_create): Establishing '
              'an encrypted directory connection');
          p.emit('[notice] Bootstrapped 100% (done): Done');
          return p;
        };
        mockChannel(
          onCall: calls.add,
          paths: () => <String, Object?>{
            'filesDir': tmp.path,
            'nativeLibraryDir': tmp.path,
            'torPath': torExe.path,
          },
        );
        try {
          final core = _FakeCore();
          final adapter = PlatformEngineAdapter(
            coreFactory: () => core,
            portOffset: off,
          );
          final events = <EngineEvent>[];
          adapter.events.listen(events.add);
          adapter.bind(_FixedConfig(
            selectedProtocol: ProtocolId.torChain,
            torLocation: 'de',
            coreSettings: CoreSettings(
              torBridges: TorBridgePolicy.custom,
              torBridgeLines: 'obfs4 192.0.2.1:443 FP cert=x iat-mode=0',
            ),
          ));
          await adapter.connect();
          await pumpEventQueue();
          expect(statesOf(events).last, VpnState.connected);

          // aether: the plain WARP leg — none of the in-process Tor args.
          final args = core.startedArgs.single;
          expect(args, containsAllInOrder(['--bind', '127.0.0.1:1819']));
          expect(args, contains('--protocol'));
          for (final a in [
            '--tor',
            '--tor-pt',
            '--tor-dir',
            '--tor-bridge',
            '--no-tor-bridges',
          ]) {
            expect(args, isNot(contains(a)), reason: a);
          }

          // tor.exe: its own torrc over the WARP port, serving the Tor port.
          expect(torArgs!.first, '-f');
          expect(torArgs, contains('--defaults-torrc'));
          final torrc = File(torArgs![1]).readAsStringSync();
          expect(torrc, contains('SocksPort 127.0.0.1:${1820 + off}\n'));
          expect(torrc, contains('Socks5Proxy 127.0.0.1:${1819 + off}\n'));
          expect(torrc, contains('ExitNodes {de}\n'));
          expect(torrc, contains('UseBridges 0\n'));
          expect(torrc, isNot(contains('obfs4')));
          expect(torrc, contains('DataDirectory "${tmp.path}/aether/tor-exe"'));
          // the bootstrap progress reached the owner's core log.
          expect(calls, contains('appendCoreLog'));
          expect(
            events.whereType<EngineLogLine>().map((e) => e.message),
            contains(contains('Bootstrapped 15%')),
          );

          await adapter.disconnect();
          await pumpEventQueue();
          expect(proc!.killed, isTrue);
        } finally {
          PlatformEngineAdapter.debugWindowsRouting = null;
          PlatformEngineAdapter.debugTorStarter = null;
          await warp.dispose();
          await torListener?.dispose();
          tmp.deleteSync(recursive: true);
        }
      },
    );

    test(
      'Windows torChain: a tor.exe that never bootstraps fails the walk '
      'honestly (torBootstrapFailed) after its stall retry',
      () async {
        final off = await reservePortOffset();
        final warp = await _FakeSocks5Server().startOn(1819 + off);
        final tmp = Directory.systemTemp.createTempSync('aethone_tor_');
        final torExe = File('${tmp.path}/tor.exe')..writeAsStringSync('');
        final procs = <_FakeTorProcess>[];
        PlatformEngineAdapter.debugWindowsRouting = true;
        PlatformEngineAdapter.debugTorStall = const Duration(milliseconds: 400);
        PlatformEngineAdapter.debugTorBudget = const Duration(seconds: 3);
        PlatformEngineAdapter.debugTorStarter = (exe, args) async {
          final p = _FakeTorProcess();
          procs.add(p);
          p.emit('[notice] Bootstrapped 15% (handshake_done): Handshake '
              'with a relay done');
          return p;
        };
        mockChannel(
          paths: () => <String, Object?>{
            'filesDir': tmp.path,
            'nativeLibraryDir': tmp.path,
            'torPath': torExe.path,
          },
        );
        try {
          final core = _FakeCore();
          final adapter = PlatformEngineAdapter(
            coreFactory: () => core,
            portOffset: off,
          );
          final events = <EngineEvent>[];
          adapter.events.listen(events.add);
          adapter.bind(_FixedConfig(selectedProtocol: ProtocolId.torChain));
          await adapter.connect();
          await pumpEventQueue();
          expect(statesOf(events).last, VpnState.failed);
          final failed = events.whereType<EngineStateChanged>().last;
          expect(failed.errorCode, 'torBootstrapFailed');
          expect(failed.message, contains('stuck at 15%'));
          expect(procs, hasLength(2), reason: 'one restart after the stall');
          expect(procs.every((p) => p.killed), isTrue);
          expect(core.cancelled, isNotEmpty, reason: 'WARP leg torn down');
        } finally {
          PlatformEngineAdapter.debugWindowsRouting = null;
          PlatformEngineAdapter.debugTorStarter = null;
          PlatformEngineAdapter.debugTorStall = null;
          PlatformEngineAdapter.debugTorBudget = null;
          await warp.dispose();
          tmp.deleteSync(recursive: true);
        }
      },
    );

    // ---- Round 32 routing (Iran profile) ------------------------------
    test(
      'r32 routing: a Windows TUNNEL core gets no --route-direct (the front '
      'dials [direct] over the physical uplink); the routing text still '
      'reaches startVpn', () async {
      final startArgs = <Map<Object?, Object?>>[];
      mockChannel(onStartVpnArgs: startArgs.add);
      PlatformEngineAdapter.debugWindowsRouting = true;
      try {
        final core = _FakeCore();
        final adapter = PlatformEngineAdapter(coreFactory: () => core);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.masque,
            connectionMode: ConnectionMode.tunnel,
            coreSettings: CoreSettings(
              routeDirect: 'ipmyp.ir',
              routeBlock: 'ads.example',
            ),
          ),
        );
        unawaited(adapter.connect());
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        final args = core.startedArgs.first;
        expect(args, isNot(contains('--route-direct')));
        expect(args, isNot(contains('ipmyp.ir')));
        // [block] stays with the core (it refuses those targets).
        expect(args, containsAllInOrder(['--route-block', 'ads.example']));
        expect(startArgs.single['directRoutes'] as String, contains('ipmyp.ir'));
        await adapter.disconnect();
        await pumpEventQueue();
      } finally {
        PlatformEngineAdapter.debugWindowsRouting = null;
      }
    });

    test(
      'r32 Tor: Windows tunnel torReverse/psiphonReverse dial through the '
      'bypass relay (one --upstream), torChain does not; relay stopped on '
      'teardown', () async {
      PlatformEngineAdapter.debugWindowsRouting = true;
      try {
        for (final mode in [
          ProtocolId.torReverse,
          ProtocolId.psiphonReverse,
          ProtocolId.torChain,
        ]) {
          final calls = <String>[];
          mockChannel(
            onCall: calls.add,
            onOther: (call) => call.method == 'startBypassRelay'
                ? <String, Object?>{'port': 50123}
                : null,
          );
          final core = _FakeCore();
          final adapter = PlatformEngineAdapter(coreFactory: () => core);
          adapter.bind(_FixedConfig(
            selectedProtocol: mode,
            connectionMode: ConnectionMode.tunnel,
          ));
          unawaited(adapter.connect());
          await Future<void>.delayed(const Duration(milliseconds: 600));
          await pumpEventQueue();
          final args = core.startedArgs.single;
          if (mode == ProtocolId.torChain) {
            expect(calls, isNot(contains('startBypassRelay')), reason: '$mode');
            expect(args, isNot(contains('--upstream')), reason: '$mode');
          } else {
            expect(calls, contains('startBypassRelay'), reason: '$mode');
            // started BEFORE the core
            expect(calls.indexOf('startBypassRelay'),
                lessThan(calls.indexOf('setCoreJob')), reason: '$mode');
            expect(args.where((a) => a == '--upstream').length, 1,
                reason: '$mode');
            expect(args[args.indexOf('--upstream') + 1],
                'socks5://127.0.0.1:50123');
          }
          await adapter.disconnect();
          await pumpEventQueue();
          expect(calls.contains('stopBypassRelay'), mode != ProtocolId.torChain,
              reason: '$mode');
        }
      } finally {
        PlatformEngineAdapter.debugWindowsRouting = null;
      }
    });

    test('r32 routing: Android tunnel and Windows proxy keep --route-direct '
        'in the core', () async {
      for (final windows in [false, true]) {
        mockChannel();
        PlatformEngineAdapter.debugWindowsRouting = windows;
        try {
          final core = _FakeCore();
          final adapter = PlatformEngineAdapter(coreFactory: () => core);
          adapter.bind(
            _FixedConfig(
              selectedProtocol: ProtocolId.masque,
              // Android: the tunnel (the app is exempt from its VpnService);
              // Windows: proxy mode (no TUN to loop through).
              connectionMode:
                  windows ? ConnectionMode.proxy : ConnectionMode.tunnel,
              coreSettings: CoreSettings(routeDirect: 'ipmyp.ir'),
            ),
          );
          unawaited(adapter.connect());
          await Future<void>.delayed(const Duration(milliseconds: 600));
          await pumpEventQueue();
          expect(core.startedArgs, isNotEmpty, reason: 'windows=$windows');
          expect(
            core.startedArgs.first,
            containsAllInOrder(['--route-direct', 'ipmyp.ir']),
            reason: 'windows=$windows',
          );
          await adapter.disconnect();
          await pumpEventQueue();
        } finally {
          PlatformEngineAdapter.debugWindowsRouting = null;
        }
      }
    });

    test('r32 Android/Linux: no routing text, no reaper call', () async {
      final startArgs = <Map<Object?, Object?>>[];
      final calls = <String>[];
      mockChannel(onStartVpnArgs: startArgs.add, onCall: calls.add);
      PlatformEngineAdapter.debugWindowsRouting = false;
      try {
        final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
        adapter.bind(_FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ));
        unawaited(adapter.connect());
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await adapter.disconnect();
        await pumpEventQueue();
        expect(startArgs.single.containsKey('directRoutes'), isFalse);
        expect(calls, isNot(contains('reapChildCores')));
      } finally {
        PlatformEngineAdapter.debugWindowsRouting = null;
      }
    });

    // ---- r32: Lantern on Windows -------------------------------------
    group('r32 Lantern sidecar walk (Windows gate lifted)', () {
      tearDown(() {
        LanternPlatform.debugSupported = null;
        PlatformEngineAdapter.debugWindowsRouting = null;
      });

      /// A fake sidecar: lanternStart brings the SOCKS listener up on the
      /// requested port (1822), lanternStatus reports it alive until
      /// lanternStop, lanternControl answers /servers.
      Future<void> Function() fakeSidecar({
        required List<String> calls,
        required List<Map<Object?, Object?>> startArgs,
        bool dies = false,
      }) {
        _FakeSocks5Server? server;
        var running = false;
        mockChannel(
          onCall: calls.add,
          onOther: (call) async {
            switch (call.method) {
              case 'lanternStart':
                final args = ((call.arguments as Map?) ?? const {})
                    .cast<Object?, Object?>();
                startArgs.add(args);
                if (!dies) {
                  server = await _FakeSocks5Server()
                      .startOn(args['port'] as int);
                  running = true;
                }
                return null;
              case 'lanternStatus':
                return running
                    ? <String, Object?>{'running': true, 'exitCode': null}
                    : <String, Object?>{
                        'running': false,
                        'exitCode': dies ? 1 : 0,
                        'lastLine': dies ? 'autoconnect: no servers' : '',
                      };
              case 'lanternControl':
                return jsonEncode({
                  'ok': true,
                  'status': 'connected',
                  'data': {
                    'servers': [
                      {'tag': 'a', 'country_code': 'DE'},
                    ],
                    'current': 'a',
                  },
                });
              case 'lanternStop':
                running = false;
                await server?.dispose();
                server = null;
                return null;
            }
            return null;
          },
        );
        return () async => server?.dispose();
      }

      test('the gate: Linux (unsupported) fails platformLimit and never '
          'starts the sidecar', () async {
        LanternPlatform.debugSupported = false;
        final calls = <String>[];
        mockChannel(onCall: calls.add);
        final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(selectedProtocol: ProtocolId.lantern));
        await adapter.connect();
        await pumpEventQueue();
        final failed = events
            .whereType<EngineStateChanged>()
            .lastWhere((e) => e.state == VpnState.failed);
        expect(failed.errorCode, 'platformLimit');
        expect(failed.message, contains('Windows'));
        expect(calls, isNot(contains('lanternStart')));
      });

      test('Windows proxy mode: lanternStart → listener on 1822 → probe → '
          'connected; disconnect stops the sidecar, then reaps', () async {
        LanternPlatform.debugSupported = true;
        PlatformEngineAdapter.debugWindowsRouting = true;
        final calls = <String>[];
        final startArgs = <Map<Object?, Object?>>[];
        final cleanup = fakeSidecar(calls: calls, startArgs: startArgs);
        try {
          final core = _FakeCore();
          final adapter = PlatformEngineAdapter(coreFactory: () => core);
          final events = <EngineEvent>[];
          adapter.events.listen(events.add);
          adapter.bind(_FixedConfig(selectedProtocol: ProtocolId.lantern));
          unawaited(adapter.connect());
          for (var i = 0; i < 40; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            if (statesOf(events).contains(VpnState.connected)) break;
          }
          expect(statesOf(events).last, VpnState.connected);
          expect(core.startedArgs, isEmpty,
              reason: 'Lantern runs no Aether core');
          final a = startArgs.single;
          expect(a['port'], 1822);
          expect(a['dataDir'], '/data/test/files/lantern');
          expect(a['socksAuthFile'], '',
              reason: 'no loopback gate on Windows: no session auth');
          expect(a['connectTimeout'], 180);
          await adapter.disconnect();
          await pumpEventQueue();
          expect(calls, contains('lanternStop'));
          expect(calls.lastIndexOf('reapChildCores'),
              greaterThan(calls.lastIndexOf('lanternStop')),
              reason: 'the reaper runs after the graceful stop');
          expect(statesOf(events).last, VpnState.disconnected);
        } finally {
          await cleanup();
        }
      });

      test('Windows tunnel mode: the TUN comes up first, then the sidecar; '
          'Lantern\'s UDP/strict switches ride startVpn', () async {
        LanternPlatform.debugSupported = true;
        PlatformEngineAdapter.debugWindowsRouting = true;
        final calls = <String>[];
        final startArgs = <Map<Object?, Object?>>[];
        final vpnArgs = <Map<Object?, Object?>>[];
        _FakeSocks5Server? server;
        var running = false;
        mockChannel(
          onCall: calls.add,
          onStartVpnArgs: vpnArgs.add,
          onOther: (call) async {
            switch (call.method) {
              case 'lanternStart':
                startArgs.add((call.arguments as Map).cast<Object?, Object?>());
                server = await _FakeSocks5Server().startOn(1822);
                running = true;
                return null;
              case 'lanternStatus':
                return <String, Object?>{'running': running};
              case 'lanternStop':
                running = false;
                await server?.dispose();
                server = null;
                return null;
            }
            return null;
          },
        );
        try {
          final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
          final events = <EngineEvent>[];
          adapter.events.listen(events.add);
          adapter.bind(_FixedConfig(
            selectedProtocol: ProtocolId.lantern,
            connectionMode: ConnectionMode.tunnel,
            coreSettings: CoreSettings(lanternUdp: false),
          ));
          unawaited(adapter.connect());
          for (var i = 0; i < 40; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            if (statesOf(events).contains(VpnState.connected)) break;
          }
          expect(statesOf(events).last, VpnState.connected);
          expect(calls.indexOf('startVpn'),
              lessThan(calls.indexOf('lanternStart')));
          expect(vpnArgs.single['port'], 1822);
          expect(vpnArgs.single['tcpOnly'], isTrue);
          expect(vpnArgs.single['socksStrict'], isTrue);
          await adapter.disconnect();
          await pumpEventQueue();
          expect(calls, containsAllInOrder(['lanternStop', 'reapChildCores']));
          expect(calls, contains('stopVpn'));
        } finally {
          await server?.dispose();
        }
      });

      test('a sidecar that exits fails the walk with its own exit status',
          () async {
        LanternPlatform.debugSupported = true;
        PlatformEngineAdapter.debugWindowsRouting = true;
        final calls = <String>[];
        final startArgs = <Map<Object?, Object?>>[];
        final cleanup =
            fakeSidecar(calls: calls, startArgs: startArgs, dies: true);
        try {
          final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
          final events = <EngineEvent>[];
          adapter.events.listen(events.add);
          adapter.bind(_FixedConfig(selectedProtocol: ProtocolId.lantern));
          unawaited(adapter.connect());
          for (var i = 0; i < 60; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            if (statesOf(events).contains(VpnState.failed)) break;
          }
          final failed = events
              .whereType<EngineStateChanged>()
              .lastWhere((e) => e.state == VpnState.failed);
          expect(failed.message, contains('exited (code: 1)'));
          expect(failed.message, contains('autoconnect: no servers'));
          expect(calls, contains('lanternStop'));
        } finally {
          await cleanup();
        }
      });
    });

    test('r32 composeDirectRoutes: country profile + the user list', () async {
      final text = await PlatformEngineAdapter.composeDirectRoutes(
        _RegionConfig('ir', CoreSettings(routeDirect: '1.2.3.0/24')),
        loadAsset: (asset) async {
          expect(asset, 'assets/routing/direct-ir.txt');
          return '[direct]\nir\n2.144.0.0/14';
        },
      );
      expect(text, contains('2.144.0.0/14'));
      expect(text, contains('1.2.3.0/24'));
      final none = await PlatformEngineAdapter.composeDirectRoutes(
        _RegionConfig(null, CoreSettings()),
        loadAsset: (_) async => fail('no region, no asset'),
      );
      expect(none, isEmpty);
    });

    test('tunnel mode: permission → VpnService → zeptun counters in stats', () async {
      var stopped = false;
      final startedPorts = <int>[];
      mockChannel(
        onStartVpn: startedPorts.add,
        onStopVpn: () => stopped = true,
      );
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      // The service comes up shortly after startVpn (as the real one does);
      // the mock emits 'up' 150 ms later — pump real time until connected.
      unawaited(adapter.connect());
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await pumpEventQueue();

      expect(startedPorts, [1819]);
      expect(statesOf(events), [VpnState.connecting, VpnState.connected]);

      await adapter.debugTick();
      await pumpEventQueue();
      final stats = events.whereType<EngineStatsUpdated>();
      // TUN tx (222) = download; TUN rx (111) = upload.
      expect(stats.last.downBytes, 222);
      expect(stats.last.upBytes, 111);

      await adapter.disconnect();
      await pumpEventQueue();
      expect(stopped, isTrue);
      expect(core.freed, [42]);
      expect(statesOf(events).last, VpnState.disconnected);
    });

    // v4.38 — the psiphon family's strict-socks handshake rides the walk's
    // startVpn call (the round-13 addendum defect: psiphon tunnel showed
    // Connected with no data while proxy worked). psiphonChain (1821) and
    // psiphonOnly (1819→psiphon's own listener) dial goptlib, which rejects
    // pipelined bytes — they must ask the platform for the sequential
    // client; the tor family (aether's own sequential socks.rs) and every
    // plain leg must NOT.
    test(
      'tunnel mode: socksStrict=true only for the psiphon family '
      '(psiphonChain/psiphonOnly); tor and plain legs stay pipelined',
      () async {
        final startArgs = <Map<Object?, Object?>>[];
        mockChannel(
          onStartVpnArgs: startArgs.add,
        );
        // 1819 comes from the group's setUp; the tor (1820) and psiphon
        // chain (1821) listeners are this test's own.
        final torListener = await _FakeSocks5Server().startOn(1820);
        final psiphonListener = await _FakeSocks5Server().startOn(1821);
        try {
          Future<List<VpnState>> walk(ProtocolId protocol) async {
            final core = _FakeCore();
            final adapter = PlatformEngineAdapter(coreFactory: () => core);
            final events = <EngineEvent>[];
            adapter.events.listen(events.add);
            adapter.bind(
              _FixedConfig(
                selectedProtocol: protocol,
                connectionMode: ConnectionMode.tunnel,
              ),
            );
            unawaited(adapter.connect());
            await Future<void>.delayed(const Duration(milliseconds: 600));
            await pumpEventQueue();
            final states = statesOf(events);
            await adapter.disconnect();
            await pumpEventQueue();
            return states;
          }

          // psiphonChain → strict (goptlib at 1821).
          expect(
            await walk(ProtocolId.psiphonChain),
            [VpnState.connecting, VpnState.connected],
          );
          expect(startArgs.last['socksStrict'], isTrue);
          expect(startArgs.last['tcpOnly'], isTrue);
          expect(startArgs.last['port'], 1821);

          // psiphonOnly → strict (the 1819 listener is handed to psiphon
          // itself, psiphon.rs run_only).
          await walk(ProtocolId.psiphonOnly);
          expect(startArgs.last['socksStrict'], isTrue);
          expect(startArgs.last['port'], 1819);

          // torChain → NOT strict (1820 is aether's own sequential
          // listener; pipelining is harmless there).
          await walk(ProtocolId.torChain);
          expect(startArgs.last['socksStrict'], isFalse);
          expect(startArgs.last['tcpOnly'], isTrue);
          expect(startArgs.last['port'], 1820);

          // a plain WARP leg → NOT strict.
          await walk(ProtocolId.wireguard);
          expect(startArgs.last['socksStrict'], isFalse);
          expect(startArgs.last['tcpOnly'], isFalse);
          expect(startArgs.last['port'], 1819);
        } finally {
          await torListener.dispose();
          await psiphonListener.dispose();
        }
      },
    );

    // Family Shield 2.1 — device log 0ee47b644975: with the shield on,
    // Psiphon and Lantern passed NO tunnel traffic. zeptun reads its RFC 1929
    // credentials (LoopbackSession.current) when startVpn builds its TOML;
    // the walk armed the gate — rotating the secret the Psiphon child and the
    // Lantern sidecar read — only AFTER startVpn, so zeptun always presented
    // the previous session's secret. The gate must be armed exactly once,
    // before startVpn, and the core must get that same session's file.
    test(
      'tunnel mode + shield: the loopback gate is armed ONCE, BEFORE startVpn '
      '(zeptun and the cores share one session secret)',
      () async {
        final psiphonListener = await _FakeSocks5Server().startOn(1821);
        try {
          for (final protocol in [
            ProtocolId.psiphonChain,
            ProtocolId.torChain,
            ProtocolId.masque,
          ]) {
            final calls = <String>[];
            var armed = 0;
            mockChannel(
              onCall: calls.add,
              loopbackGate: (tunnel) {
                armed++;
                return <Object?, Object?>{
                  'file': '/f/nobackup/loopback-gate/secret',
                  'user': 'aethone',
                  'secret': 'ab' * 32,
                };
              },
            );
            final torListener = protocol == ProtocolId.torChain
                ? await _FakeSocks5Server().startOn(1820)
                : null;
            try {
              final core = _FakeCore();
              final adapter = PlatformEngineAdapter(coreFactory: () => core);
              final events = <EngineEvent>[];
              adapter.events.listen(events.add);
              adapter.bind(
                _FixedConfig(
                  selectedProtocol: protocol,
                  connectionMode: ConnectionMode.tunnel,
                ),
              );
              unawaited(adapter.connect());
              await Future<void>.delayed(const Duration(milliseconds: 600));
              await pumpEventQueue();

              expect(armed, 1, reason: '$protocol: one gate session per walk');
              final gateAt = calls.indexOf('loopbackGate');
              final vpnAt = calls.indexOf('startVpn');
              expect(gateAt, greaterThanOrEqualTo(0), reason: '$protocol');
              expect(vpnAt, greaterThan(gateAt),
                  reason: '$protocol: zeptun must start on the ARMED session '
                      '(calls: $calls)');
              expect(
                core.startedArgs.single,
                containsAllInOrder(
                    ['--loopback-gate', '/f/nobackup/loopback-gate/secret']),
                reason: '$protocol: the core reads the same session file',
              );
              await adapter.disconnect();
              await pumpEventQueue();
            } finally {
              await torListener?.dispose();
            }
          }
        } finally {
          await psiphonListener.dispose();
        }
        TunnelProbe.sessionCredentials = null;
      },
    );

    test('VPN permission denial → failed(vpnPermissionDenied), nothing started', () async {
      var vpnStarted = false;
      mockChannel(
        prepareVpn: () => {'needsPermission': true},
        onStartVpn: (_) => vpnStarted = true,
      );
      // Deny after a short delay (the user tapped "cancel").
      Timer(const Duration(milliseconds: 100), () {
        emitTunnelEvent({'event': 'permission', 'granted': false});
      });

      final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      await adapter.connect();
      await pumpEventQueue();

      expect(vpnStarted, isFalse);
      expect(statesOf(events), [
        VpnState.waitingForPermissions,
        VpnState.failed,
      ]);
      final failure = events.whereType<EngineStateChanged>().last;
      expect(failure.errorCode, 'vpnPermissionDenied');
    });

    test(
      '2.5.0 permission fix: a grant that lands BEFORE the prepareVpn reply '
      '(the old bridge order) still continues the walk — no stall on '
      '«waiting for permission»', () async {
      var vpnStarted = false;
      mockChannel(
        prepareVpn: () async {
          // The old Android bridge: the event first, then the reply.
          await emitTunnelEvent({'event': 'permission', 'granted': true});
          return <String, Object?>{'needsPermission': true};
        },
        onStartVpn: (_) => vpnStarted = true,
      );
      final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      unawaited(adapter.connect());
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await pumpEventQueue();
      expect(vpnStarted, isTrue);
      expect(
        events
            .whereType<EngineStateChanged>()
            .where((e) => e.errorCode == 'vpnPermissionDenied'),
        isEmpty,
      );
      await adapter.disconnect();
      await pumpEventQueue();
    });

    test('2.5.0 permission fix: an inline {granted:false} reply fails at once',
        () async {
      var vpnStarted = false;
      mockChannel(
        prepareVpn: () =>
            <String, Object?>{'needsPermission': true, 'granted': false},
        onStartVpn: (_) => vpnStarted = true,
      );
      final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );
      await adapter.connect();
      await pumpEventQueue();
      expect(vpnStarted, isFalse);
      expect(events.whereType<EngineStateChanged>().last.errorCode,
          'vpnPermissionDenied');
    });

    test('engine death while connected → failed + tunnel torn down', () async {
      var stopped = false;
      mockChannel(onStopVpn: () => stopped = true);
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      unawaited(adapter.connect());
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await pumpEventQueue();
      expect(statesOf(events).last, VpnState.connected);

      // The core exits on its own → the adapter must stop faking.
      core.pollState = 'done';
      await adapter.debugTick();
      await pumpEventQueue();

      expect(stopped, isTrue);
      final failure = events.whereType<EngineStateChanged>().last;
      expect(failure.state, VpnState.failed);
      expect(failure.errorCode, 'engineClosed');
    });

    test('missing native core → honest failure (libraryMissing), never fake', () async {
      mockChannel();
      final adapter = PlatformEngineAdapter(); // no factory: real AetherCore
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.proxy,
        ),
      );

      await adapter.connect();
      await pumpEventQueue();

      final failure = events.whereType<EngineStateChanged>().last;
      expect(failure.state, VpnState.failed);
      expect(failure.errorCode, 'libraryMissing');
    });

    test(
      'v4.20 probe-RETRY: a chain listener whose data path comes up LATE '
      'still connects (the single 20 s probe used to fail these modes — '
      'owner: «تور وصل نمیشه، سایفون وصل نمیشه»)', () async {
      mockChannel();
      // psiphonChain serves 1821; the first two probes are refused (the
      // inner protocol is still bootstrapping), the third succeeds.
      final slow = await _FakeSocks5Server(refuseFirstN: 2).startOn(1821);
      try {
        final core = _FakeCore();
        final adapter = PlatformEngineAdapter(coreFactory: () => core);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.psiphonChain,
            connectionMode: ConnectionMode.proxy,
          ),
        );

        await adapter.connect(); // retries inside (~2 × 2 s)
        await pumpEventQueue();

        expect(statesOf(events), [VpnState.connecting, VpnState.connected]);
        final stats = events.whereType<EngineStatsUpdated>().first;
        expect(stats.exitCountryCode, 'de');
        // v1.0.1 — the single-knob selection with the family leg default
        // now MASQUE (owner: «پروتکل دیفالت حالت های ترکیبی سایفون و تور
        // رو هم ماسک قرار بده»): `--protocol masque --psiphon`.
        expect(core.startedArgs.single, containsAllInOrder(['--protocol', 'masque']));
        expect(core.startedArgs.single, contains('--psiphon'));
        expect(core.startedArgs.single, containsAllInOrder([
          '--psiphon-bin', '/data/test/lib/libpsiphon.so',
        ]));

        // v4.34 — teardown: end CONNECTED no more (the leaked ticker kept
        // probing 1821 past this test's lifetime).
        await adapter.disconnect();
        await pumpEventQueue();
      } finally {
        await slow.dispose();
      }
    });

    test(
      'v4.20 probe-retry: a core that dies mid-bootstrap fails FAST with '
      'the CORE\'s own error (never a probe-budget timeout)', () async {
      mockChannel();
      // All probes refused on the psiphon port; the core dies 300 ms in.
      final refusing = await _FakeSocks5Server(refuseConnect: true).startOn(1821);
      try {
        final core = _FakeCore();
        final adapter = PlatformEngineAdapter(coreFactory: () => core);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.psiphonChain,
            connectionMode: ConnectionMode.proxy,
          ),
        );

        final walking = adapter.connect();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        core.pollState = 'error'; // the core exits on its own, mid-bootstrap
        await walking;
        await pumpEventQueue();

        final failure = events.whereType<EngineStateChanged>().last;
        expect(failure.state, VpnState.failed);
        expect(failure.errorCode, 'coreExited');
        expect(failure.message, contains('the core failed'));
      } finally {
        await refusing.dispose();
      }
    });

    test(
      'v4.20 tunnel ORDER: the VpnService starts BEFORE the core (a '
      'foreground-service start is only legal while the app is visible — the '
      'old order raced the user backgrounding the app mid-wait)', () async {
      final order = <String>[];
      mockChannel(onStartVpn: (_) => order.add('vpn'));
      final core = _OrderRecordingCore(order);
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      unawaited(adapter.connect());
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await pumpEventQueue();

      expect(order, ['vpn', 'core']); // FGS first, core second
      expect(statesOf(events), [VpnState.connecting, VpnState.connected]);

      // v4.34 — teardown: this test used to end CONNECTED, leaving its
      // health ticker probing port 1819 for the rest of the FILE run —
      // the SMART TOUR test's fake server on 1819 then served the phantom
      // traces and its deterministic delay schedule shifted (the tour
      // picked goolClassic instead of wireguard under file-wide load).
      await adapter.disconnect();
      await pumpEventQueue();
    });

    test('v4.20 readyBudget mirrors the core\'s own timeouts per mode', () {
      // tor.rs: DIRECT_PROBE 75 s + BRIDGE_PROBE 360 s.
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.torChain),
        const Duration(seconds: 360),
      );
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.torReverse),
        const Duration(seconds: 360),
      );
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.torOnly),
        const Duration(seconds: 360),
      );
      // psiphon.rs: READY_TIMEOUT 180 s (+ margin).
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.psiphonChain),
        const Duration(seconds: 210),
      );
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.psiphonReverse),
        const Duration(seconds: 210),
      );
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.psiphonOnly),
        const Duration(seconds: 210),
      );
      // Plain WARP = the scan-profile-aware budget (v4.44): without a
      // scanSpeed the turbo default keeps the historical 120 s floor…
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.masque),
        const Duration(seconds: 120),
      );
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.wireguard),
        const Duration(seconds: 120),
      );
      // …while every deeper pick follows the CORE's own scan deadline
      // (prober.rs / wg_prober.rs strategy() tables — the MASQUE/WG max
      // + 45 s headroom, floored at 120 s). The fixed 120 s budget used
      // to kill the walk WHILE the core was still scanning (the owner's
      // round-7 WireGuard report).
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.wireguard, scanSpeed: 5),
        const Duration(seconds: 120), // turbo: max(45 s) + 45 → floor
      );
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.wireguard, scanSpeed: 4),
        const Duration(seconds: 165), // balanced: 120 + 45
      );
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.masque, scanSpeed: 3),
        const Duration(seconds: 345), // thorough: 300 + 45
      );
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.wireguard, scanSpeed: 2),
        const Duration(seconds: 120), // verified: 60 + 45 → floor
      );
      expect(
        PlatformEngineAdapter.readyBudget(ProtocolId.masque, scanSpeed: 1),
        const Duration(seconds: 225), // ironclad: 180 + 45
      );
    });

    test(
      'v4.26 lost-cancel: a cancel during the walk STARTUP is honored — '
      'no startVpn, no core, no tunnel (the old walk connected anyway and '
      'the UI showed «disconnected» while the tunnel ran — owner: «فقط اتصال '
      'هسته اول قطع میشه و همچنان تونل برقراره»)', () async {
      var vpnStarts = 0;
      mockChannel(
        prepareVpn: () async {
          // A slow permission round-trip: the cancel lands while the walk
          // is parked in the platform reply (the old lost-cancel window).
          await Future<void>.delayed(const Duration(milliseconds: 150));
          return <String, Object?>{'needsPermission': false};
        },
        onStartVpn: (_) => vpnStarts++,
      );
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      unawaited(adapter.connect());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await adapter.disconnect(); // mid-startup cancel
      // Let the slow reply land after the cancel.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await pumpEventQueue();

      expect(vpnStarts, 0); // the tunnel was NEVER started
      expect(core.startedArgs, isEmpty); // neither was the core
      expect(statesOf(events), [VpnState.disconnected]);
      expect(
        events
            .whereType<EngineStateChanged>()
            .where((e) => e.state == VpnState.failed),
        isEmpty,
      );
    });

    test(
      'v4.26 zombie walk: a cancelled walk can never hijack the NEXT '
      'session — exactly ONE Connected, no late failure, no stopVpn aimed '
      'at the new session', () async {
      var stopVpnCalls = 0;
      mockChannel(onStopVpn: () => stopVpnCalls++);
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      // torChain walks the 1820 listener — nothing serves it YET.
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.torChain,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      // First connect: parks in the listener wait (no 1820 listener).
      unawaited(adapter.connect());
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await adapter.disconnect(); // cancel mid-listener-wait
      await pumpEventQueue();
      expect(statesOf(events).last, VpnState.disconnected);

      // The inner protocol "comes up" — the listener appears NOW.
      final listener = await _FakeSocks5Server().startOn(1820);
      try {
        // The fake's jobCancel flipped it to done; the NEW job is running.
        core.pollState = 'running';
        await adapter.connect(); // the reconnect
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);

        // Drain well past the OLD zombie's poll interval: it must stay
        // dead — no second Connected (the zombie used to "succeed" against
        // the NEW listener), no failure, no extra stopVpn.
        await Future<void>.delayed(const Duration(milliseconds: 1600));
        await pumpEventQueue();
        final connectedCount =
            events
                .whereType<EngineStateChanged>()
                .where((e) => e.state == VpnState.connected)
                .length;
        expect(connectedCount, 1);
        expect(
          events
              .whereType<EngineStateChanged>()
              .where((e) => e.state == VpnState.failed),
          isEmpty,
        );
        // cancel(1) + the reconnect's startup hygiene(1) — nothing after.
        expect(stopVpnCalls, 2);

        // v4.34 — teardown: the second session used to stay CONNECTED
        // (its ticker probing 1820 past this test's lifetime).
        await adapter.disconnect();
        await pumpEventQueue();
      } finally {
        await listener.dispose();
      }
    });

    test(
      'v4.26 resume: a recreated isolate ADOPTS the durable job id — the '
      'disconnect after reopening the app cancels the core AND stops the '
      'VPN (the orphaned-core bug needed a force-close — owner: «باید اپ رو '
      'کلا بندی تا اتصال تونل قطع بشه»)', () async {
      var stopVpn = 0;
      var coreJobCleared = false;
      mockChannel(
        vpnStatus: () => <String, Object?>{'running': true, 'port': 1819},
        getCoreJob: () => 42,
        onStopVpn: () => stopVpn++,
        onClearCoreJob: () => coreJobCleared = true,
      );
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      // The resync walk (what bind() does on a real Android restart):
      // vpnStatus says the tunnel is up, the listener (this group's 1819
      // server) answers → resume + ADOPT job 42.
      await adapter.debugResync();
      await pumpEventQueue();
      expect(statesOf(events).last, VpnState.connected);
      expect(core.startedArgs, isEmpty); // resumed — nothing re-spawned

      await adapter.disconnect();
      await pumpEventQueue();

      // THE FIX: the adopted job is cancelled + freed, the service stopped
      // and the durable id cleared (nothing left bound for the next walk).
      expect(core.cancelled, [42]);
      expect(core.freed, [42]);
      expect(stopVpn, 1);
      expect(coreJobCleared, isTrue);
      expect(statesOf(events).last, VpnState.disconnected);
    });

    test(
      'v4.26 the late `down: destroy` of OUR OWN stop never flips a clean '
      'disconnect into failed', () async {
      var stopVpn = 0;
      mockChannel(onStopVpn: () => stopVpn++);
      final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      unawaited(adapter.connect());
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await pumpEventQueue();
      expect(statesOf(events).last, VpnState.connected);

      await adapter.disconnect();
      await pumpEventQueue();
      expect(statesOf(events).last, VpnState.disconnected);

      // The system delivers the service's onDestroy AFTER the disconnect
      // finished (session 1 — the session we stopped ourselves).
      await emitTunnelEvent({
        'event': 'down',
        'reason': 'destroy',
        'session': 1,
      });
      await pumpEventQueue();

      expect(statesOf(events).last, VpnState.disconnected); // never failed
      expect(
        events
            .whereType<EngineStateChanged>()
            .where((e) => e.state == VpnState.failed),
        isEmpty,
      );
      expect(stopVpn, 1);
    });
  });

  group('v4.32 SMART AUTO (scorecard + the candidate walk)', () {
    test('scorecard: fresh card explores in sheet order; tiers order the '
        'rest', () {
      final card = SmartScorecard();
      // Fresh: never-tried tier, the exploration ladder order.
      expect(
        card.rank(),
        smartCandidates,
        reason: 'a fresh card keeps the protocol sheet ladder',
      );

      // One candidate trusted (recent success + measured ping), one with a
      // failure streak, three untouched.
      final now = DateTime(2026, 11, 5, 12);
      card
        ..record(ProtocolId.wireguard, true, 90, now: now)
        ..record(ProtocolId.masque, false, null, now: now)
        ..record(ProtocolId.masque, false, null, now: now);
      final ranked = card.rank(now: now);
      expect(ranked.first, ProtocolId.wireguard,
          reason: 'the trusted candidate leads');
      expect(ranked.indexOf(ProtocolId.masque) > ranked.indexOf(ProtocolId.gool),
          isTrue,
          reason: 'the failed streak sits behind the untouched tier');
      // All five candidates present, no duplicates.
      expect(ranked.toSet().length, smartCandidates.length);
    });

    test('scorecard: failure streaks downgrade, EWMA smooths, roundtrips', () {
      final card = SmartScorecard();
      final now = DateTime(2026, 11, 5, 12);
      // wireguard: 2 successes with pings 100 and 200 → EWMA 120.
      card
        ..record(ProtocolId.wireguard, true, 100, now: now)
        ..record(ProtocolId.wireguard, true, 200, now: now);
      expect(card.scoreOf(ProtocolId.wireguard).ewmaPingMs, 120);
      // masque: a success then a failure streak — the streak is what
      // counts now, and successes stay recorded.
      card
        ..record(ProtocolId.masque, true, 50, now: now)
        ..record(ProtocolId.masque, false, null, now: now)
        ..record(ProtocolId.masque, false, null, now: now);
      final s = card.scoreOf(ProtocolId.masque);
      expect(s.consecutiveFailures, 2);
      expect(s.successes, 1);
      expect(s.attempts, 3);

      // Persistence roundtrip (the exact disk shape).
      final back = SmartScorecard.fromJson(
        (jsonDecode(card.encode()) as Map).cast<String, dynamic>(),
      );
      expect(back.encode(), card.encode());
    });

    test('IAPE Auto: the dead first candidate is skipped and the FIRST '
        'candidate that connects IS the session (no measurement tour, no '
        'second reconnect)', () async {
      mockChannel();
      final listener = await _FakeSocks5Server(
        refuseFirstN: 1,
        // the surviving candidate answers promptly (its connect time is
        // what the engine learns as masque-H2's window)
        connectDelaysMs: const [0, 0],
      ).startOn(1819 + _tourPortOffset);
      try {
        final core = _FlakySmartCore(failFirstN: 1);
        final scorecard = SmartScorecard();
        final hub = IapeHub.memory();
        final adapter = PlatformEngineAdapter(
          coreFactory: () => core,
          scorecard: scorecard,
          portOffset: _tourPortOffset,
          iape: hub,
        );
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.auto,
            connectionMode: ConnectionMode.proxy,
            protocolModeSmart: true,
          ),
        );

        await adapter.connect();
        await pumpEventQueue();

        expect(statesOf(events).last, VpnState.connected);
        expect(
          statesOf(events).where((s) => s == VpnState.connected).length,
          1,
        );
        final attempts = events.whereType<EngineSmartAttempt>().toList();
        // cold start: the ladder (the user's transport first — S3.11: the
        // default is HTTP/2, so masque-H2, then masque-H3) — the second
        // attempt connects and the walk stops there.
        expect(attempts.length, 2);
        expect(attempts.where((e) => e.measuring), isEmpty);
        // 2026-12-19 — standalone Psiphon joined the ladder (7 on Linux).
        expect(attempts.first.total, 7);
        expect(events.whereType<EngineSmartResolved>().single.protocol,
            ProtocolId.masque);
        expect(core.startedArgs.length, 2,
            reason: 'one core per attempt — the winner is never restarted');
        expect(core.startedArgs.first, contains('--h2'));
        expect(core.startedArgs[1].contains('--h2'), isFalse);

        // Learned: one H2 failure, one H3 success (with its connect time).
        final g = hub.store.contexts[IapeStore.globalKey]!;
        expect(g.protocols['masque-h2']!.failures, greaterThan(0.9));
        expect(g.protocols['masque-h3']!.successes, greaterThan(0.9));
        expect(g.protocols['masque-h3']!.connectMs, isNotNull);
        expect(hub.store.autoDecisions, 1);
        expect(hub.store.autoFirstTryWins, 0);
        expect(scorecard.scoreOf(ProtocolId.masque).attempts, 2);

        await adapter.disconnect();
        await pumpEventQueue();

        // The next Auto connect starts with the learned winner.
        hub.engine.candidates = IapeCandidates.ladder(h2First: true);
        expect(hub.engine.plan(NetworkContext.unknown).entries.first
            .candidate.key, 'masque-h3');
      } finally {
        await listener.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('IAPE failover: an Auto session whose core dies switches to the '
        'runner-up (demoted, never a fake Connected in between)', () async {
      mockChannel();
      final listener = await _FakeSocks5Server()
          .startOn(1819 + _tourPortOffset);
      try {
        final core = _FlakySmartCore(failFirstN: 0);
        final hub = IapeHub.memory();
        final adapter = PlatformEngineAdapter(
          coreFactory: () => core,
          portOffset: _tourPortOffset,
          iape: hub,
        );
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.auto,
            connectionMode: ConnectionMode.proxy,
            protocolModeSmart: true,
          ),
        );
        await adapter.connect();
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        expect(core.startedArgs.length, 1);

        events.clear();
        core.killCurrent();
        await adapter.debugTick();
        await pumpEventQueue();

        // reconnecting is announced first (health failure), then the
        // recovery walk: connecting → connected on the OTHER transport.
        expect(events.whereType<EngineHealthProbeFailed>(), isNotEmpty);
        final states = statesOf(events);
        expect(states.last, VpnState.connected);
        expect(states.indexOf(VpnState.connecting),
            lessThan(states.lastIndexOf(VpnState.connected)));
        expect(states, isNot(contains(VpnState.failed)));
        expect(core.startedArgs.length, 2);
        // masque-H2 (the S3.11 default transport, first on the ladder)
        // dropped → demoted: the recovery ran another candidate.
        final second = core.startedArgs[1];
        final sameAsDropped = second.contains('masque') && second.contains('--h2');
        expect(sameAsDropped, isFalse,
            reason: 'the dropped candidate is not retried first: $second');
        final g = hub.store.contexts[IapeStore.globalKey]!;
        expect(g.protocols['masque-h2']!.drops, greaterThan(0.9));

        await adapter.disconnect();
        await pumpEventQueue();
      } finally {
        await listener.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('the SMART TOUR: exhaustion fails honestly with the last reason',
        () async {
      mockChannel();
      // Every CONNECT refused + every core start instantly 'done' — no
      // candidate can ever leave the ground.
      final listener = await _FakeSocks5Server(refuseConnect: true).startOn(
        1819,
      );
      try {
        final core = _FlakySmartCore(failFirstN: 99);
        final adapter = PlatformEngineAdapter(
          coreFactory: () => core,
          iape: IapeHub.memory(),
        );
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.auto,
            connectionMode: ConnectionMode.proxy,
            protocolModeSmart: true,
          ),
        );

        await adapter.connect();
        await pumpEventQueue();

        // ALL six Auto candidates attempted (masque ×2 + the other four —
        // spec §7.2), then the honest exhaustion failure — no hidden
        // fallback, no fake connected.
        final attempts = events.whereType<EngineSmartAttempt>().toList();
        // 2026-12-19 — standalone Psiphon is the 7th candidate.
        expect(
          attempts.where((e) => !e.measuring).length,
          7,
        );
        expect(attempts.where((e) => e.measuring), isEmpty,
            reason: 'nothing ever connected');
        expect(statesOf(events).last, VpnState.failed);
        final fail = events.whereType<EngineStateChanged>().last;
        expect(fail.errorCode, 'smartExhausted');
        expect(fail.message, contains('coreExited'));
        expect(core.startedArgs.length, 7);
        expect(core.startedArgs.last, contains('--psiphon-only'));
      } finally {
        await listener.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('SMART is dormant on a MANUAL tile and on AUTO without the opt-in',
        () async {
      mockChannel();
      final listener = await _FakeSocks5Server().startOn(1819);
      try {
        // Manual wireguard tile + SMART on: the plain single walk.
        var core = _FlakySmartCore(failFirstN: 0);
        var adapter = PlatformEngineAdapter(coreFactory: () => core);
        var events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.wireguard,
            connectionMode: ConnectionMode.proxy,
            protocolModeSmart: true,
          ),
        );
        await adapter.connect();
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        expect(events.whereType<EngineSmartAttempt>(), isEmpty,
            reason: 'a manual pick is never rewritten (§7.6)');
        expect(
          core.startedArgs.single,
          containsAllInOrder(['--protocol', 'wg']),
        );
        await adapter.disconnect();
        await pumpEventQueue();

        // AUTO tile, SMART off: the core's own default (masque), one walk.
        core = _FlakySmartCore(failFirstN: 0);
        adapter = PlatformEngineAdapter(coreFactory: () => core);
        events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(
          _FixedConfig(
            selectedProtocol: ProtocolId.auto,
            connectionMode: ConnectionMode.proxy,
            protocolModeSmart: false,
          ),
        );
        await adapter.connect();
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        expect(events.whereType<EngineSmartAttempt>(), isEmpty);
        expect(
          core.startedArgs.single,
          containsAllInOrder(['--protocol', 'masque']),
        );
        await adapter.disconnect();
        await pumpEventQueue();
      } finally {
        await listener.dispose();
      }
    });
  });

  group('v4.26 device-test round 4 — the resume window (own listeners)', () {
    test(
      'a disconnect DURING the resume probe stops the VPN service — not the '
      'core hold (the tunnel used to survive it: `_activeMode` was still the '
      'proxy default until the probe finished)', () async {
      var stopVpn = 0;
      var stopCoreHold = 0;
      mockChannel(
        vpnStatus: () => <String, Object?>{'running': true, 'port': 1819},
        getCoreJob: () => 42,
        onStopVpn: () => stopVpn++,
        onStopCoreHold: () => stopCoreHold++,
      );
      final core = _FakeCore();
      final adapter = PlatformEngineAdapter(coreFactory: () => core);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(
        _FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ),
      );

      // The resume's end-to-end probe hangs on a slow data path (the first
      // CONNECT reply is delayed past the disconnect below).
      final slow = await _FakeSocks5Server(hangFirstConnect: true).startOn(
        1819,
      );
      try {
        unawaited(adapter.debugResync());
        await Future<void>.delayed(const Duration(milliseconds: 150));

        await adapter.disconnect(); // lands mid-probe
        await pumpEventQueue();

        // The RIGHT holder was stopped (the old code stopped the core hold
        // and left the VpnService — and with it the TUN — running).
        expect(stopVpn, 1);
        expect(stopCoreHold, 0);
        expect(statesOf(events), [VpnState.disconnected]);
        expect(
          events
              .whereType<EngineStateChanged>()
              .where((e) => e.state == VpnState.failed),
          isEmpty,
        );

        // The hung resume eventually completes — into a superseded
        // generation: it must stay silent (no late connected).
        await Future<void>.delayed(const Duration(milliseconds: 700));
        await pumpEventQueue();
        expect(statesOf(events), [VpnState.disconnected]);
      } finally {
        await slow.dispose();
      }
    });
  });

  // -------------------------------------------------------------------------
  // Security Phase 1 — stop reasons, protection hold, network events
  // -------------------------------------------------------------------------
  group('Security Phase 1', () {
    test('a resumed tunnel disconnected by the USER stops with reason user '
        '(the one stop that tears the protection hold down)', () async {
      final reasons = <Object?>[];
      mockChannel(
        vpnStatus: () => <String, Object?>{'running': true, 'port': 1819},
        getCoreJob: () => 42,
        onStopVpnArgs: (a) => reasons.add(a?['reason']),
      );
      final server = await _FakeSocks5Server().startOn(1819);
      try {
        final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ));
        await adapter.debugResync();
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        await adapter.disconnect();
        await pumpEventQueue();
        expect(reasons, ['user']);
      } finally {
        await server.dispose();
      }
    });

    test('resync: a protection hold is reported as failed(killSwitchBlocking), '
        'never adopted as Connected and never stopped behind the user', () async {
      var stops = 0;
      mockChannel(
        vpnStatus: () => <String, Object?>{
          'running': false,
          'port': null,
          'blocking': true,
          'holdReason': 'always-on-start',
        },
        onStopVpn: () => stops++,
      );
      final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(_FixedConfig(connectionMode: ConnectionMode.tunnel));
      await adapter.debugResync();
      await pumpEventQueue();
      final failed = events.whereType<EngineStateChanged>().last;
      expect(failed.state, VpnState.failed);
      expect(failed.errorCode, 'killSwitchBlocking');
      expect(stops, 0);
      expect(statesOf(events), isNot(contains(VpnState.connected)));
    });

    test('resync: a zombie tunnel (core gone) is stopped as a FAILURE — the '
        'kill switch decides natively whether traffic stays blocked', () async {
      final reasons = <Object?>[];
      var statusCalls = 0;
      mockChannel(
        // port 9 (discard) has no listener in the test host
        vpnStatus: () {
          statusCalls++;
          return statusCalls == 1
              ? <String, Object?>{'running': true, 'port': 9}
              : <String, Object?>{'running': false, 'port': null, 'blocking': true};
        },
        onStopVpnArgs: (a) => reasons.add(a?['reason']),
      );
      final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
      final events = <EngineEvent>[];
      adapter.events.listen(events.add);
      adapter.bind(_FixedConfig(connectionMode: ConnectionMode.tunnel));
      await adapter.debugResync();
      await pumpEventQueue();
      expect(reasons, ['failure']);
      expect(events.whereType<EngineStateChanged>().last.errorCode,
          'killSwitchBlocking');
    });

    test('a tunnel walk replacing a tunnel session stops with reason '
        'reconnect (protection hold, no gap); a PROXY walk after it stops '
        'with reason user (no hold left blocking proxy mode)', () async {
      final reasons = <Object?>[];
      mockChannel(onStopVpnArgs: (a) => reasons.add(a?['reason']));
      final server = await _FakeSocks5Server().startOn(1819);
      try {
        final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.tunnel,
        ));
        unawaited(adapter.connect());
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await pumpEventQueue();
        expect(statesOf(events).last, VpnState.connected);
        expect(reasons, isEmpty);

        // the same tunnel again (e.g. a protocol switch): reconnect
        unawaited(adapter.connect());
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await pumpEventQueue();
        expect(reasons.first, 'reconnect');
        expect(statesOf(events).last, VpnState.connected);

        // now the user picks PROXY mode and connects
        reasons.clear();
        adapter.bind(_FixedConfig(
          selectedProtocol: ProtocolId.masque,
          connectionMode: ConnectionMode.proxy,
        ));
        unawaited(adapter.connect());
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await pumpEventQueue();
        expect(reasons.first, 'user');
        await adapter.disconnect();
        await pumpEventQueue();
      } finally {
        await server.dispose();
      }
    });

    test('onNetworkEvent reaches the recovery policy (no MissingPlugin)', () async {
      mockChannel();
      final adapter = PlatformEngineAdapter(coreFactory: _FakeCore.new);
      adapter.bind(_FixedConfig());
      expect(adapter.networkPolicy.usable, isTrue);
      final data = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onNetworkEvent', <String, Object?>{
          'change': 'captive',
          'present': true,
          'captive': true,
          'validated': false,
          'transport': 'wifi',
        }),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(_channelName, data, (ByteData? _) {});
      expect(adapter.networkPolicy.captive, isTrue);
      expect(adapter.networkPolicy.usable, isFalse);
      expect(adapter.networkPolicy.unusableReason, 'captivePortal');
    });
  });
  group('Security Phase 1.1 x IAPE phase 2 (integration)', () {
    test('a captive portal before the Auto walk: no candidate is attempted '
        '(or learned as failed) until the network is usable', () async {
      mockChannel();
      final listener = await _FakeSocks5Server(refuseConnect: true).startOn(1819);
      try {
        final core = _FlakySmartCore(failFirstN: 99);
        final hub = IapeHub.memory();
        final adapter = PlatformEngineAdapter(coreFactory: () => core, iape: hub);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(
          selectedProtocol: ProtocolId.auto,
          connectionMode: ConnectionMode.proxy,
          protocolModeSmart: true,
        ));
        adapter.networkPolicy.onEvent(NetChange.captive, present: true, captive: true);
        final done = adapter.connect();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(events.whereType<EngineSmartAttempt>(), isEmpty,
            reason: 'no protocol is tried behind a portal');
        expect(core.startedArgs, isEmpty);
        expect(hub.diagnostics.current?.events.join('|'), contains('captivePortal'));
        adapter.networkPolicy.onEvent(NetChange.validated,
            present: true, captive: false, validated: true);
        await done;
        await pumpEventQueue();
        expect(events.whereType<EngineSmartAttempt>().where((e) => !e.measuring).length, 7);
        expect(statesOf(events).last, VpnState.failed);
      } finally {
        await listener.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a network loss DURING an attempt: that failure is not learned and '
        'the same candidate is retried', () async {
      mockChannel();
      final listener = await _FakeSocks5Server(refuseConnect: true).startOn(1819);
      try {
        late PlatformEngineAdapter adapter;
        final core = _HookedSmartCore(failFirstN: 99, onStart: (n) {
          if (n == 1) {
            adapter.networkPolicy.onEvent(NetChange.lost, present: false, captive: false);
            Timer(const Duration(milliseconds: 50), () {
              adapter.networkPolicy.onEvent(NetChange.available,
                  present: true, captive: false, validated: true);
            });
          }
        });
        final hub = IapeHub.memory();
        adapter = PlatformEngineAdapter(coreFactory: () => core, iape: hub);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(
          selectedProtocol: ProtocolId.auto,
          connectionMode: ConnectionMode.proxy,
          protocolModeSmart: true,
        ));
        await adapter.connect();
        await pumpEventQueue();
        final attempts = hub.diagnostics.current!.attempts;
        expect(attempts.first.failCode, 'networkChanged');
        expect(attempts[1].candidate, attempts.first.candidate,
            reason: 'the interrupted candidate is retried, not skipped');
        expect(core.startedArgs.length, 8,
            reason: '7 candidates (standalone Psiphon included) + 1 retry');
        expect(statesOf(events).last, VpnState.failed);
      } finally {
        await listener.dispose();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('NetworkRecoveryPolicy.disruptions counts lost / switched / captive only', () {
      final p = NetworkRecoveryPolicy();
      p.onEvent(NetChange.available, present: true, captive: false);
      p.onEvent(NetChange.validated, present: true, captive: false, validated: true);
      expect(p.disruptions, 0);
      p.onEvent(NetChange.lost, present: false, captive: false);
      p.onEvent(NetChange.switched, present: true, captive: false);
      p.onEvent(NetChange.captive, present: true, captive: true);
      expect(p.disruptions, 3);
    });
  });
}

class _HookedSmartCore extends _FlakySmartCore {
  _HookedSmartCore({required super.failFirstN, required this.onStart});
  final void Function(int n) onStart;
  @override
  int coreStart(List<String> args) {
    final r = super.coreStart(args);
    onStart(startedArgs.length);
    return r;
  }
}


/// The mocked `aethone/engine` channel (v4.26: hoisted to top level — the
/// round-4 groups share it; it captures nothing group-local).
void mockChannel({
  FutureOr<Map<Object?, Object?>?> Function()? prepareVpn,
  void Function(int port)? onStartVpn,
  // v4.38 — the FULL startVpn arguments (the psiphon strict-socks flag
  // rides here): the port-only callback stays for the older tests.
  void Function(Map<Object?, Object?> args)? onStartVpnArgs,
  void Function()? onStopVpn,
  // Security Phase 1 — the stopVpn ARGUMENTS (the stop reason rides here).
  void Function(Map<Object?, Object?>? args)? onStopVpnArgs,
  Map<Object?, Object?> Function()? counters,
  Map<Object?, Object?> Function()? vpnStatus,
  Map<Object?, Object?> Function()? coreHoldStatus,
  int? Function()? getCoreJob,
  void Function(int?)? onSetCoreJob,
  void Function()? onClearCoreJob,
  void Function()? onStopCoreHold,
  // Family Shield 2.1 — every method call in order (walk-order tests) and
  // the platform's answer to `loopbackGate` (null = gate disarmed).
  void Function(String method)? onCall,
  Map<Object?, Object?>? Function(bool tunnel)? loopbackGate,
  // r32 Lantern — every method the switch below does not know (lanternStart
  // / lanternStatus / lanternControl / lanternStop, reapChildCores, ...).
  FutureOr<Object?> Function(MethodCall call)? onOther,
  // Windows «Tor over WARP» — a `paths` answer with real (temp) dirs and the
  // runner's torPath; null keeps the Android-shaped default.
  Map<String, Object?> Function()? paths,
}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel(_channelName), (call) async {
        onCall?.call(call.method);
        switch (call.method) {
          case 'loopbackGate':
            final tunnel =
                (call.arguments as Map?)?['tunnel'] as bool? ?? false;
            return loopbackGate?.call(tunnel);
          case 'paths':
            if (paths != null) return paths();
            return <String, Object?>{
              'filesDir': '/data/test/files',
              'nativeLibraryDir': '/data/test/lib',
            };
          case 'prepareVpn':
            return prepareVpn?.call() ??
                <String, Object?>{'needsPermission': false};
          case 'startVpn':
            final port = (call.arguments as Map?)?['port'] as int? ?? 1819;
            onStartVpn?.call(port);
            onStartVpnArgs?.call(
                ((call.arguments as Map?) ?? const {}).cast<Object?, Object?>());
            // The real service establishes the TUN + zeptun and THEN
            // emits 'up' — the mock mirrors that timing.
            Timer(const Duration(milliseconds: 150), () {
              unawaited(emitTunnelEvent({'event': 'up', 'port': port}));
            });
            return null;
          case 'stopVpn':
            onStopVpn?.call();
            onStopVpnArgs?.call((call.arguments as Map?)?.cast<Object?, Object?>());
            return null;
          // v4.26 — the process-durable job-id seam.
          case 'setCoreJob':
            onSetCoreJob?.call((call.arguments as Map?)?['job'] as int?);
            return null;
          case 'clearCoreJob':
            onClearCoreJob?.call();
            return null;
          case 'getCoreJob':
            return <String, Object?>{'job': getCoreJob?.call()};
          case 'vpnStatus':
            return vpnStatus?.call() ??
                <String, Object?>{'running': false, 'port': null};
          case 'coreHoldStatus':
            return coreHoldStatus?.call() ??
                <String, Object?>{'running': false, 'port': null};
          case 'stopCoreHold':
            onStopCoreHold?.call();
            return null;
          case 'zeptunCounters':
            return counters?.call() ??
                <String, Object?>{'rxBytes': 111, 'txBytes': 222};
        }
        return onOther?.call(call);
      });
}

List<VpnState> statesOf(List<EngineEvent> events) =>
    events.whereType<EngineStateChanged>().map((e) => e.state).toList();

/// Records the walk order into [order] (v4.20 tunnel-order test).
class _OrderRecordingCore extends _FakeCore {
  _OrderRecordingCore(this.order);

  final List<String> order;

  @override
  int coreStart(List<String> args) {
    order.add('core');
    return super.coreStart(args);
  }
}

/// v4.32 — the SMART-walk fake: the FIRST [failFirstN] core starts exit
/// instantly (pollState 'done' — the walk's coreExited path), every later
/// start runs. Paired with a listener that refuses the matching probes,
/// this shapes per-candidate failure without any timing magic.
class _FlakySmartCore implements AetherCoreApi {
  _FlakySmartCore({required this.failFirstN});

  final int failFirstN;
  List<List<String>> startedArgs = [];
  final List<int> cancelled = [];
  final List<int> freed = [];
  bool _done = false;

  @override
  int coreStart(List<String> args) {
    startedArgs.add(args);
    _done = startedArgs.length <= failFirstN;
    return 42;
  }

  /// Test seam: the CURRENT core dies on its own (the next start is fresh).
  void killCurrent() => _done = true;

  @override
  AetherReply jobPoll(int id) => _done
      ? AetherReply(true, const {
          'state': 'done',
          'result': {'state': 'closed'},
        })
      : AetherReply(true, const {'state': 'running'});

  @override
  bool jobCancel(int id) {
    cancelled.add(id);
    _done = true; // cooperative cancel lands (the walk's grace poll ends)
    return true;
  }

  @override
  bool jobFree(int id) {
    freed.add(id);
    return true;
  }
}

/// Simulates the platform→Dart direction (Kotlin emits `onTunnelEvent`).
Future<void> emitTunnelEvent(Map<String, Object?> args) async {
  final data = const StandardMethodCodec()
      .encodeMethodCall(MethodCall('onTunnelEvent', args));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(_channelName, data, (ByteData? _) {});
}

// ---------------------------------------------------------------------------
// Fakes
// ---------------------------------------------------------------------------

/// A minimal REAL-socket SOCKS5 server: greeting → CONNECT (ATYP=domain) →
/// serves the cloudflare-trace body. [refuseConnect] makes it answer REP≠0.
class _FakeSocks5Server {
  _FakeSocks5Server({
    this.refuseConnect = false,
    this.refuseFirstN = 0,
    this.hangFirstConnect = false,
    this.connectDelaysMs = const [],
  });

  final bool refuseConnect;

  /// v4.20 — refuse the first N CONNECTs, then serve normally: the
  /// stand-in for a chained protocol whose data path comes up LATE
  /// (aether binds the listener before the inner protocol is ready).
  final int refuseFirstN;

  /// v4.26 — delay the FIRST CONNECT reply by 600 ms: the stand-in for a
  /// resumed session whose data path is slow (the resume-window test
  /// disconnects while the resume probe is still in flight).
  final bool hangFirstConnect;

  /// v4.34 — per-CONNECT response delay (ms, indexed by connect number,
  /// 0 beyond the list): the SMART TOUR test makes wireguard's
  /// measurement probes measurably the fastest, so the tour's pick is
  /// deterministic instead of a wall-clock coin flip.
  final List<int> connectDelaysMs;

  int _connectsSeen = 0;
  ServerSocket? _server;
  int get port => _server!.port;
  String? lastConnectTarget;
  bool lastConnectWasDomain = false;

  Future<_FakeSocks5Server> start() => startOn(0);

  Future<_FakeSocks5Server> startOn(int port) async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    _server!.listen(_handle, onError: (Object _) {});
    return this;
  }

  Future<void> dispose() async {
    await _server?.close();
    _server = null;
  }

  Future<void> _handle(Socket socket) async {
    final reader = StreamIterator<Uint8List>(socket);
    try {
      // --- greeting [VER NMETHODS METHODS...] → [VER METHOD] ---
      if (!await reader.moveNext()) return;
      socket.add(const <int>[0x05, 0x00]);
      await socket.flush();

      // --- CONNECT request ---
      if (!await reader.moveNext()) return;
      final req = reader.current;
      if (req.length < 5) return;
      final atyp = req[3];
      String target;
      if (atyp == 0x03) {
        final len = req[4];
        target = ascii.decode(req.sublist(5, 5 + len));
        lastConnectWasDomain = true;
      } else if (atyp == 0x01) {
        target = req.sublist(4, 8).join('.');
        lastConnectWasDomain = false;
      } else {
        return;
      }
      lastConnectTarget = target;

      final connectIndex = _connectsSeen++;
      if (hangFirstConnect && connectIndex == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
      if (refuseConnect || connectIndex < refuseFirstN) {
        socket.add(const <int>[0x05, 0x01, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        await socket.flush();
        await socket.close();
        return;
      }
      socket.add(const <int>[0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
      await socket.flush();

      // --- HTTP request until the blank line, then the trace body ---
      final http = BytesBuilder();
      while (await reader.moveNext()) {
        http.add(reader.current);
        final text = ascii.decode(http.toBytes(), allowInvalid: true);
        if (text.contains('\r\n\r\n') || text.length > 4096) break;
      }
      // v4.34 — the per-connect delay lands INSIDE the probe's ping
      // window (request written → first response byte).
      final delay = connectDelaysMs.length > connectIndex
          ? connectDelaysMs[connectIndex]
          : 0;
      if (delay > 0) {
        await Future<void>.delayed(Duration(milliseconds: delay));
      }
      socket.add(
        ascii.encode(
          'HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\n'
          '\r\nfl=x\nh=www.cloudflare.com\nip=162.158.1.1\ncolo=FRA\nloc=DE\n'
          'tls=TLSv1.3\nsni=plaintext\nwarp=on\ngateway=off\nrbi=off\nkex=X25519\n',
        ),
      );
      await socket.flush();
      await socket.close();
    } catch (_) {
      // A listener-check connection (connect + destroy) lands here — fine.
    } finally {
      await reader.cancel();
      socket.destroy();
    }
  }
}

/// Windows «Tor over WARP» — a stand-in tor.exe: lines on stdout, an exit
/// code on kill.
class _FakeTorProcess implements Process {
  final StreamController<List<int>> _out = StreamController<List<int>>();
  final StreamController<List<int>> _err = StreamController<List<int>>();
  final Completer<int> _exit = Completer<int>();
  bool killed = false;

  void emit(String line) => _out.add(utf8.encode('$line\n'));

  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _err.stream;
  @override
  IOSink get stdin => IOSink(StreamController<List<int>>().sink);
  @override
  int get pid => 4242;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!_exit.isCompleted) {
      _exit.complete(-1);
      unawaited(_out.close());
      unawaited(_err.close());
    }
    return true;
  }
}

/// Fake embedded core: records the arguments, plays a job state.
/// r32 — a fake core that plants `AETHER_*` variables the way the real
/// in-process core's set_var does, and records the env it started under.
class _EnvPlantingCore extends _FakeCore {
  _EnvPlantingCore(this.plant);
  final Map<String, String> plant;
  final Map<String, String?> envAtStart = {};

  @override
  int coreStart(List<String> args) {
    for (final v in aetherEnvVars) {
      envAtStart[v] = aetherEnvVar(v);
    }
    plant.forEach(setAetherEnvVar);
    return super.coreStart(args);
  }
}

class _FakeCore implements AetherCoreApi {
  List<List<String>> startedArgs = [];
  String pollState = 'running';
  String? pollError;
  final List<int> cancelled = [];
  final List<int> freed = [];

  @override
  int coreStart(List<String> args) {
    startedArgs.add(args);
    return 42;
  }

  @override
  AetherReply jobPoll(int id) {
    if (pollState == 'done') {
      return AetherReply(true, {
        'state': 'done',
        'result': const {'state': 'closed'},
      });
    }
    if (pollState == 'error') {
      return AetherReply(false, {'error': pollError ?? 'the core failed'});
    }
    return AetherReply(true, const {'state': 'running'});
  }

  @override
  bool jobCancel(int id) {
    cancelled.add(id);
    pollState = 'done'; // cooperative cancel lands
    return true;
  }

  @override
  bool jobFree(int id) {
    freed.add(id);
    return true;
  }
}

/// r32 — a config with a routing area.
class _RegionConfig extends _FixedConfig {
  _RegionConfig(this._region, CoreSettings settings)
      : super(coreSettings: settings);
  final String? _region;
  @override
  String? get routingRegion => _region;
}

/// A config source with fixed user choices (interface getter names).
class _FixedConfig implements EngineConfigSource {
  /// v1.1.0 — hybrid per-tunnel routing rules (none in these walks).
  @override
  List<HybridRule> hybridRulesFor(ProtocolId profile) => const [];

  /// v4.41 — the seam's new members (routing profile + per-app pick).
  @override
  String? get routingRegion => null;
  @override
  AppTunnelMode get appTunnelMode => AppTunnelMode.all;
  @override
  Set<String> get appTunnelApps => const <String>{};

  _FixedConfig({
    ProtocolId? selectedProtocol,
    ConnectionMode? connectionMode,
    this.selectedCountryCode,
    this.psiphonLocation = 'auto',
    this.torLocation = 'auto',
    this.protocolModeSmart = false,
    CoreSettings? coreSettings,
  }) : selectedProtocol = selectedProtocol ?? ProtocolId.masque,
       connectionMode = connectionMode ?? ConnectionMode.proxy,
       coreSettings = coreSettings ?? CoreSettings();

  /// v4.21 — the single-knob committed mode (a plain tile or a family
  /// member; the v4.20 chain split was reverted by the owner's decree).
  @override
  final ProtocolId selectedProtocol;

  @override
  final ConnectionMode connectionMode;
  @override
  final String? selectedCountryCode;

  /// v4.21 — the per-family location picks ('auto' or an ISO code).
  @override
  final String psiphonLocation;
  @override
  final String torLocation;
  @override
  String get lanternLocation => 'auto';

  @override
  int get scanSpeed => 5;

  /// v4.32 — the SMART opt-in (the SMART walk tests flip it on with the
  /// AUTO tile).
  @override
  final bool protocolModeSmart;

  /// v4.22 — the fine-grained core layer (the fakes run the defaults;
  /// walk tests may inject their own — e.g. the v4.31c per-family legs).
  @override
  final CoreSettings coreSettings;
}

// ---- v1.2 Lantern ⇄ WARP hybrids: the engine walk with fakes ----------
// (test items 2, 3, 4, 5, 13, 15). The fake core logs into the SAME
// ordered list as the platform channel, so «who started first» and «who
// stopped first» are read off one timeline.
class _OrderedCore extends _FakeCore {
  _OrderedCore(this.log);
  final List<String> log;
  final List<String?> upstreamAtStart = [];

  @override
  int coreStart(List<String> args) {
    log.add('coreStart');
    upstreamAtStart.add(aetherEnvVar('AETHER_UPSTREAM'));
    return super.coreStart(args);
  }

  @override
  bool jobCancel(int id) {
    log.add('jobCancel');
    return super.jobCancel(id);
  }
}

void _lanternHybridWalks() {
  group('v1.2 Lantern hybrid walks (fakes)', () {
    setUp(() => LanternPlatform.debugHybridSupported = true);
    tearDown(() {
      LanternPlatform.debugHybridSupported = null;
      unsetAetherEnvVar('AETHER_UPSTREAM');
    });

    /// A fake sidecar on the channel: lanternStart serves the requested
    /// port (unless [dies]); lanternStatus follows it; lanternStop frees it.
    ({List<Map<Object?, Object?>> starts, Future<void> Function() dispose,
        void Function() kill})
        sidecar(List<String> log, {bool dies = false,
            Map<Object?, Object?>? Function(bool)? gate}) {
      final starts = <Map<Object?, Object?>>[];
      _FakeSocks5Server? server;
      var running = false;
      mockChannel(
        onCall: log.add,
        loopbackGate: gate,
        onOther: (call) async {
          switch (call.method) {
            case 'lanternStart':
              final a = ((call.arguments as Map?) ?? const {})
                  .cast<Object?, Object?>();
              starts.add(a);
              if (!dies) {
                server = await _FakeSocks5Server().startOn(a['port'] as int);
                running = true;
              }
              return null;
            case 'lanternStatus':
              return running
                  ? <String, Object?>{'running': true}
                  : <String, Object?>{
                      'running': false,
                      'exitCode': 1,
                      'lastLine': 'lantern: no servers',
                    };
            case 'lanternStop':
              running = false;
              await server?.dispose();
              server = null;
              return null;
          }
          return null;
        },
      );
      return (
        starts: starts,
        dispose: () async => server?.dispose(),
        kill: () {
          running = false;
          unawaited(server?.dispose());
          server = null;
        },
      );
    }

    Future<void> until(List<EngineEvent> events, VpnState s,
        {int tries = 80}) async {
      for (var i = 0; i < tries; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (statesOf(events).contains(s)) return;
      }
    }

    test('Lantern over WARP: WARP job first and proven, THEN the sidecar '
        'with --upstream 127.0.0.1:1819; connected on 1822; disconnect '
        'stops the sidecar BEFORE the WARP job', () async {
      final off = await reservePortOffset();
      final warp = await _FakeSocks5Server().startOn(1819 + off);
      final log = <String>[];
      final fake = sidecar(log);
      try {
        final core = _OrderedCore(log);
        final adapter =
            PlatformEngineAdapter(coreFactory: () => core, portOffset: off);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(
          selectedProtocol: ProtocolId.lanternChain,
          coreSettings: CoreSettings(
            lanternLegProtocol: AetherLegProtocol.wireguard,
            psiphonLegProtocol: AetherLegProtocol.gool,
            upstreamProxy: 'socks5://10.0.0.1:1080',
          ),
        ));
        unawaited(adapter.connect());
        await until(events, VpnState.connected);
        expect(statesOf(events).last, VpnState.connected);
        expect(log.indexOf('coreStart'), greaterThanOrEqualTo(0));
        expect(log.indexOf('coreStart'), lessThan(log.indexOf('lanternStart')),
            reason: 'WARP (the bottom of the chain) starts first');
        expect(warp.lastConnectTarget, isNotNull,
            reason: 'WARP carried a probe before Lantern was started');
        final a = fake.starts.single;
        expect(a['upstream'], '127.0.0.1:${1819 + off}');
        expect(a['port'], 1822 + off);
        final args = core.startedArgs.single;
        // the Lantern family's own leg, verbatim (WireGuard), never the
        // psiphon pick; no user upstream / handshake-via in the chain
        expect(args.join(' '), contains('--protocol wg'));
        expect(args, isNot(contains('--upstream')));
        expect(core.upstreamAtStart.single, isNull,
            reason: 'LOW: the core dials Cloudflare itself');
        await adapter.disconnect();
        await pumpEventQueue();
        expect(log.indexOf('lanternStop'), greaterThanOrEqualTo(0));
        expect(log.indexOf('lanternStop'), lessThan(log.indexOf('jobCancel')),
            reason: 'top of the chain (Lantern) stops first');
        expect(statesOf(events).last, VpnState.disconnected);
      } finally {
        await fake.dispose();
        await warp.dispose();
      }
    });

    test('WARP over Lantern: the sidecar first (standalone, proven), THEN '
        'the core with AETHER_UPSTREAM → 1822 and MASQUE for a WireGuard '
        'pick; disconnect stops the core first and clears the env', () async {
      final off = await reservePortOffset();
      final warp = await _FakeSocks5Server().startOn(1819 + off);
      final log = <String>[];
      final fake = sidecar(log);
      try {
        final core = _OrderedCore(log);
        final adapter =
            PlatformEngineAdapter(coreFactory: () => core, portOffset: off);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(
          selectedProtocol: ProtocolId.lanternReverse,
          // v1.2.1 — a stale WARP wheel pick must NOT pin WARP's exit.
          selectedCountryCode: 'ir',
          coreSettings: CoreSettings(
            lanternLegProtocol: AetherLegProtocol.wireguard,
          ),
        ));
        unawaited(adapter.connect());
        await until(events, VpnState.connected);
        expect(statesOf(events).last, VpnState.connected);
        expect(log.indexOf('lanternStart'), lessThan(log.indexOf('coreStart')),
            reason: 'Lantern (the carrier) is up before WARP starts');
        expect(fake.starts.single['upstream'], '',
            reason: 'the carrier is a standalone Lantern');
        expect(core.upstreamAtStart.single, 'socks5://127.0.0.1:${1822 + off}');
        final args = core.startedArgs.single;
        expect(args.join(' '), contains('--protocol masque'),
            reason: 'WireGuard needs UDP to Cloudflare: mapped to MASQUE');
        expect(args.join(' '), isNot(contains('1822')),
            reason: 'the upstream never rides argv');
        expect(args, isNot(contains('--exit-loc')),
            reason: 'v1.2.1 owner log: WARP over Lantern exits where the '
                'Lantern server is; a WARP pin dropped every tunnel');
        await adapter.disconnect();
        await pumpEventQueue();
        expect(log.indexOf('jobCancel'), lessThan(log.lastIndexOf('lanternStop')),
            reason: 'WARP (top) stops before its carrier');
        expect(aetherEnvVar('AETHER_UPSTREAM'), isNull,
            reason: 'the upstream (and any secret) leaves the env');
      } finally {
        await fake.dispose();
        await warp.dispose();
      }
    });

    test('WARP over Lantern under the Family Shield gate: the upstream '
        'carries the session secret in the ENV only', () async {
      final off = await reservePortOffset();
      final warp = await _FakeSocks5Server().startOn(1819 + off);
      final log = <String>[];
      final fake = sidecar(log, gate: (_) => <Object?, Object?>{
            'file': '/f/nobackup/loopback-gate/secret',
            'user': 'aethone',
            'secret': 'ab' * 32,
          });
      try {
        final core = _OrderedCore(log);
        final adapter =
            PlatformEngineAdapter(coreFactory: () => core, portOffset: off);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(selectedProtocol: ProtocolId.lanternReverse));
        unawaited(adapter.connect());
        for (var i = 0; i < 80 && core.upstreamAtStart.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(fake.starts.single['socksAuthFile'],
            '/f/nobackup/loopback-gate/secret');
        expect(core.upstreamAtStart.single,
            'socks5://aethone:${'ab' * 32}@127.0.0.1:${1822 + off}');
        expect(core.startedArgs.single.join(' '), isNot(contains('ab' * 32)));
        await adapter.disconnect();
        await pumpEventQueue();
        expect(aetherEnvVar('AETHER_UPSTREAM'), isNull);
      } finally {
        await fake.dispose();
        await warp.dispose();
      }
    });

    test('WARP over Lantern: a Lantern that dies fails the walk and the '
        'core is NEVER started (no direct WARP fallback)', () async {
      final off = await reservePortOffset();
      final log = <String>[];
      final fake = sidecar(log, dies: true);
      try {
        final core = _OrderedCore(log);
        final adapter =
            PlatformEngineAdapter(coreFactory: () => core, portOffset: off);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(selectedProtocol: ProtocolId.lanternReverse));
        unawaited(adapter.connect());
        await until(events, VpnState.failed, tries: 120);
        expect(statesOf(events), contains(VpnState.failed));
        expect(statesOf(events), isNot(contains(VpnState.connected)));
        expect(core.startedArgs, isEmpty);
        expect(aetherEnvVar('AETHER_UPSTREAM'), isNull);
        expect(log, contains('lanternStop'));
      } finally {
        await fake.dispose();
      }
    });

    test('Lantern over WARP: a WARP core that fails never starts Lantern',
        () async {
      final off = await reservePortOffset();
      final log = <String>[];
      final fake = sidecar(log);
      try {
        final core = _OrderedCore(log)
          ..pollState = 'error'
          ..pollError = 'warp: handshake failed';
        final adapter =
            PlatformEngineAdapter(coreFactory: () => core, portOffset: off);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(selectedProtocol: ProtocolId.lanternChain));
        unawaited(adapter.connect());
        await until(events, VpnState.failed, tries: 120);
        expect(statesOf(events), contains(VpnState.failed));
        expect(statesOf(events), isNot(contains(VpnState.connected)));
        expect(log, isNot(contains('lanternStart')));
      } finally {
        await fake.dispose();
      }
    });

    test('Lantern over WARP: the sidecar dying mid-session takes the WARP '
        'job down too (no half chain left running)', () async {
      final off = await reservePortOffset();
      final warp = await _FakeSocks5Server().startOn(1819 + off);
      final log = <String>[];
      final fake = sidecar(log);
      try {
        final core = _OrderedCore(log);
        final adapter = PlatformEngineAdapter(
          coreFactory: () => core,
          portOffset: off,
          statsInterval: const Duration(milliseconds: 200),
        );
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(selectedProtocol: ProtocolId.lanternChain));
        unawaited(adapter.connect());
        await until(events, VpnState.connected);
        expect(statesOf(events).last, VpnState.connected);
        fake.kill();
        for (var i = 0; i < 60 && !log.contains('jobCancel'); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(log, contains('jobCancel'),
            reason: 'the WARP job under a dead Lantern is stopped');
        await adapter.disconnect();
        await pumpEventQueue();
      } finally {
        await fake.dispose();
        await warp.dispose();
      }
    });

    test('no hybrid build: platformLimit before any engine work', () async {
      LanternPlatform.debugHybridSupported = false;
      for (final id in [ProtocolId.lanternChain, ProtocolId.lanternReverse]) {
        final log = <String>[];
        final fake = sidecar(log);
        final core = _OrderedCore(log);
        final adapter = PlatformEngineAdapter(coreFactory: () => core);
        final events = <EngineEvent>[];
        adapter.events.listen(events.add);
        adapter.bind(_FixedConfig(selectedProtocol: id));
        await adapter.connect();
        await pumpEventQueue();
        final failed = events
            .whereType<EngineStateChanged>()
            .lastWhere((e) => e.state == VpnState.failed);
        expect(failed.errorCode, 'platformLimit', reason: '$id');
        expect(log, isNot(contains('lanternStart')));
        expect(core.startedArgs, isEmpty);
        await fake.dispose();
      }
    });
  });
}
