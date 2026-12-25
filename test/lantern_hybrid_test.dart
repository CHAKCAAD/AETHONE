/// v1.2 — Lantern ⇄ WARP hybrids, the pure layers (brief test items 1, 3,
/// 6, 7, 9, 10, 11, 12, 13, 14): protocol ids + helpers, the transport
/// table, CoreSettings migration / JSON round-trip / isolation from the
/// Psiphon and Tor legs, the two hybrid-routing profiles and per-profile
/// app selection, the Aether job's arguments and environment for both
/// directions, the routing-area enforcement point, the platform gate and
/// every new string in every locale. The engine walks (process order,
/// failure, cleanup) are in m2_engine_test.dart («v1.2 Lantern hybrid
/// walks»); the settings page in lantern_settings_hybrid_test.dart.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/country_routes.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_app_selection.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/lantern_platform.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/transport_modes.dart';
import 'package:aethone/connection/tunnel_probe.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:aethone/l10n/hybrid_ux_strings.dart';

const _low = ProtocolId.lanternChain;
const _wol = ProtocolId.lanternReverse;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ids + helpers (item 1: standalone Lantern unchanged)', () {
    test('three independent Lantern ids; helpers partition them', () {
      expect(ProtocolId.lantern.isLantern, isTrue);
      expect(_low.isLantern, isFalse, reason: 'isLantern = standalone only');
      expect(_wol.isLantern, isFalse);
      expect(ProtocolId.lantern.isLanternHybrid, isFalse);
      expect(_low.isLanternHybrid && _wol.isLanternHybrid, isTrue);
      for (final id in [ProtocolId.lantern, _low, _wol]) {
        expect(id.usesLantern, isTrue, reason: '$id runs the sidecar');
        expect(id.isTor || id.isPsiphon, isFalse);
      }
      expect(ProtocolId.lantern.isLanternExit, isTrue);
      expect(_low.isLanternExit, isTrue);
      expect(_wol.isLanternExit, isFalse, reason: 'WOL exits through WARP');
      // v1.2.1 — the Lantern location still applies under WOL (the
      // Lantern server that carries WARP): every sidecar mode picks it.
      expect(ProtocolId.lantern.usesLanternLocation, isTrue);
      expect(_low.usesLanternLocation, isTrue);
      expect(_wol.usesLanternLocation, isTrue);
      expect(LocationWheelPolicy.selectable(_wol), isTrue);
      expect(
        LocationWheelPolicy.allowedCodes(_wol, lanternCountries: ['de', 'nl']),
        [LocationWheelPolicy.autoCode, 'de', 'nl'],
      );
      for (final id in ProtocolId.values) {
        if (id == ProtocolId.lantern || id.isLanternHybrid) continue;
        expect(id.usesLantern, isFalse, reason: '$id');
      }
    });

    test('transport table: standalone Lantern exactly as before; LOW '
        'serves 1822 with a Lantern exit; WOL serves 1819, TCP only, WARP '
        'exit', () {
      final l = TransportModes.lantern;
      expect(l.socksEndpoint.port, 1822);
      expect(l.exitKind, ExitKind.lanternExit);
      final low = TransportModes.byId(_low);
      expect(low.socksEndpoint.port, 1822);
      expect(low.exitKind, ExitKind.lanternExit);
      expect(low.tcpOnly, isFalse);
      final wol = TransportModes.byId(_wol);
      expect(wol.socksEndpoint.port, 1819);
      expect(wol.exitKind, ExitKind.warp);
      expect(wol.tcpOnly, isTrue);
      for (final m in [low, wol]) {
        expect(m.socksEndpoint.host, '127.0.0.1', reason: 'loopback only');
      }
      // every protocol id has exactly one transport mode
      expect(TransportModes.all.map((m) => m.id).toSet().length,
          TransportModes.all.length);
    });

    test('the Lantern location wheel: LOW picks the exit; v1.2.1 — WOL '
        'picks the Lantern server that carries WARP', () {
      expect(LocationWheelPolicy.selectable(ProtocolId.lantern), isTrue);
      expect(LocationWheelPolicy.selectable(_low), isTrue);
      expect(LocationWheelPolicy.selectable(_wol), isTrue);
    });

    test('names in every locale; tiles in the protocol sheet', () {
      for (final lang in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final s = AppStrings.forLocale(lang);
        expect(s.protocolName(_low), isNot(s.protocolName(ProtocolId.masque)),
            reason: lang);
        expect(s.protocolName(_wol), isNot(s.protocolName(_low)), reason: lang);
      }
      final sheet =
          File('lib/features/home/protocol_sheet/protocol_sheet.dart')
              .readAsStringSync();
      expect(sheet, contains("_TileSpec(ProtocolId.lanternChain, 'low', 34)"));
      expect(sheet, contains("_TileSpec(ProtocolId.lanternReverse, 'wol', 34)"));
    });

    test('every Lantern-hybrid string exists in every locale', () {
      final src = File('lib/l10n/app_strings_lantern_hybrid.dart')
          .readAsStringSync();
      final keys = RegExp(r"_v\['(\w+)'\]")
          .allMatches(src)
          .map((m) => m.group(1)!)
          .toSet();
      expect(keys.length, greaterThan(15));
      for (final lang in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final s = AppStrings.forLocale(lang);
        // the getters throw on a missing key
        expect(s.secLanternModes, isNotEmpty);
        expect(s.lanternLegReverseMapped, isNotEmpty);
        expect(s.lanternScopeShieldUdp, isNotEmpty);
        expect(s.lanternHybridPlatformNote, isNotEmpty);
        expect(s.lanternModeChain(_low), contains('→'));
        expect(HybridUxStrings.forLocale(lang).hop('lantern'),
            isNot('LANTERN'), reason: '$lang hop name');
      }
      for (final k in keys) {
        expect(src, contains("'$k':"), reason: 'key $k has values');
        expect(RegExp("'$k':").allMatches(src).length, 5,
            reason: '$k in all five locales');
      }
    });
  });

  group('CoreSettings.lanternLegProtocol (items 6, 7, 12)', () {
    test('default MASQUE, like the other combined families', () {
      expect(CoreSettings().lanternLegProtocol, AetherLegProtocol.masque);
    });

    test('JSON round-trip of every value, its own key', () {
      for (final leg in AetherLegProtocol.values) {
        final c = CoreSettings(lanternLegProtocol: leg);
        final j = jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>;
        expect(j['lanternLegProtocol'], leg.name);
        expect(CoreSettings.fromJson(j).lanternLegProtocol, leg);
      }
    });

    test('migration: a pre-1.2 blob (no key) takes MASQUE — never the '
        'legacy single leg nor the psiphon/tor picks', () {
      final old = CoreSettings(
        psiphonLegProtocol: AetherLegProtocol.wireguard,
        torLegProtocol: AetherLegProtocol.gool,
      ).toJson()
        ..remove('lanternLegProtocol')
        ..['aetherLegProtocol'] = 'wireguard';
      final c = CoreSettings.fromJson(old);
      expect(c.lanternLegProtocol, AetherLegProtocol.masque);
      expect(c.psiphonLegProtocol, AetherLegProtocol.wireguard);
      expect(c.torLegProtocol, AetherLegProtocol.gool);
      // unknown value → default, the blob still loads
      final bad = CoreSettings().toJson()..['lanternLegProtocol'] = 'quantum';
      expect(CoreSettings.fromJson(bad).lanternLegProtocol,
          AetherLegProtocol.masque);
    });

    test('isolation: changing one family leg never moves the others', () {
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      store.updateCore((c) => c
        ..psiphonLegProtocol = AetherLegProtocol.gool
        ..torLegProtocol = AetherLegProtocol.mim);
      store.updateCore((c) => c.lanternLegProtocol = AetherLegProtocol.wireguard);
      expect(store.coreSettings.psiphonLegProtocol, AetherLegProtocol.gool);
      expect(store.coreSettings.torLegProtocol, AetherLegProtocol.mim);
      store.updateCore((c) => c.psiphonLegProtocol = AetherLegProtocol.masque);
      expect(store.coreSettings.lanternLegProtocol, AetherLegProtocol.wireguard);
      // the other Lantern settings are untouched by the leg pick
      final c = store.coreSettings;
      expect(c.lanternUdp, isTrue);
      expect(c.lanternStrictSocks, isTrue);
      expect(c.lanternConnectSecs, 180);
    });
  });

  group('Aether job of the hybrids (items 2, 3, 13, 14)', () {
    test('effective leg: LOW verbatim; WOL maps UDP legs to MASQUE', () {
      for (final leg in AetherLegProtocol.values) {
        final id = AetherArguments.legProtocolId(leg);
        expect(AetherArguments.lanternEffectiveLeg(leg, _low), id);
        final wol = AetherArguments.lanternEffectiveLeg(leg, _wol);
        if (id == ProtocolId.wireguard || id == ProtocolId.goolClassic) {
          expect(wol, ProtocolId.masque, reason: '$leg');
        } else {
          expect(wol, id, reason: '$leg');
        }
      }
      expect(
        AetherArguments.protocolArgs(ProtocolId.wireguard, null,
            lanternHybrid: _wol),
        AetherArguments.protocolArgs(ProtocolId.masque, null,
            lanternHybrid: _wol),
      );
    });

    test('hybrid core = a COPY: no user upstream, no handshake-via, WOL '
        'forces HTTP/2; the user settings are never written', () {
      final user = CoreSettings(
        upstreamProxy: 'socks5://10.1.1.1:1080',
        h2Transport: false,
      )..handshakeViaMode = HandshakeViaMode.values.last;
      final low = AetherArguments.lanternHybridCore(user, _low);
      final wol = AetherArguments.lanternHybridCore(user, _wol);
      for (final c in [low, wol]) {
        expect(c.upstreamProxy, '');
        expect(c.handshakeViaMode, HandshakeViaMode.off);
      }
      expect(low.h2Transport, isFalse);
      expect(wol.h2Transport, isTrue);
      expect(user.upstreamProxy, 'socks5://10.1.1.1:1080');
      expect(user.h2Transport, isFalse);
    });

    test('WOL upstream URL: plain without a gate; session secret with it; '
        'a non-URL-safe credential is refused', () {
      expect(AetherArguments.lanternUpstreamUrl(port: 1822),
          'socks5://127.0.0.1:1822');
      final secret = 'a1' * 32;
      expect(
        AetherArguments.lanternUpstreamUrl(
            port: 1822, credentials: SocksCredentials('aethone', secret)),
        'socks5://aethone:$secret@127.0.0.1:1822',
      );
      expect(
        () => AetherArguments.lanternUpstreamUrl(
            port: 1822, credentials: const SocksCredentials('aethone', 'p@ss:/')),
        throwsArgumentError,
      );
    });

    test('build(): the hybrid binds 1819, never carries --upstream or a '
        'secret in argv', () {
      for (final h in [_low, _wol]) {
        final args = AetherArguments.build(
          protocol: ProtocolId.masque,
          lanternHybrid: h,
          filesDir: '/data/test/files',
          nativeLibraryDir: '/data/test/lib',
          core: CoreSettings(upstreamProxy: 'socks5://10.1.1.1:1080'),
        );
        final line = args.join(' ');
        expect(line, contains('127.0.0.1:1819'), reason: '$h');
        expect(line, isNot(contains('--upstream')), reason: '$h');
        expect(line, isNot(contains('1822')), reason: '$h');
      }
    });
  });

  group('hybrid routing profiles (items 9, 10, 11)', () {
    test('six profiles, the Lantern pair last (chain before reverse)', () {
      expect(HybridAppSelection.profiles, [
        ProtocolId.psiphonChain,
        ProtocolId.psiphonReverse,
        ProtocolId.torChain,
        ProtocolId.torReverse,
        _low,
        _wol,
      ]);
      expect(HybridRouting.isHybrid(ProtocolId.lantern), isFalse,
          reason: 'standalone Lantern is a single tunnel');
    });

    test('LOW: default WARP → Lantern on 1822, alternate WARP on 1819', () {
      final main = HybridAppSelection.mainRoute(_low);
      final alt = HybridAppSelection.secondRoute(_low);
      expect((main.id, main.port, main.isDefault), ('lantern', 1822, true));
      expect(main.label, 'WARP → Lantern');
      expect((alt.id, alt.port, alt.isDefault), ('warp', 1819, false));
    });

    test('WOL: default Lantern → WARP on 1819, alternate Lantern on 1822',
        () {
      final main = HybridAppSelection.mainRoute(_wol);
      final alt = HybridAppSelection.secondRoute(_wol);
      expect((main.id, main.port, main.isDefault), ('warp', 1819, true));
      expect(main.label, 'Lantern → WARP');
      expect((alt.id, alt.port, alt.isDefault), ('lantern', 1822, false));
    });

    test('the native policy names both real loopback endpoints', () {
      for (final h in [_low, _wol]) {
        final p = jsonDecode(HybridRouting.policyJson(h, const [])!) as Map;
        expect(p['profile'], h.name);
        final eps = {
          for (final t in p['tunnels'] as List) t['id']: t['endpoint'],
        };
        expect(eps, {'warp': '127.0.0.1:1819', 'lantern': '127.0.0.1:1822'});
      }
    });

    test('choosing an app changes only that app, only in that profile; '
        'the Lantern profiles are independent of each other and of the '
        'Psiphon/Tor profiles; persistence keeps them apart', () async {
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      const app = 'org.telegram.messenger';
      await store.setHybridRules(
        _low,
        HybridAppSelection.withApp(_low, store.hybridRulesFor(_low), app,
            chosen: true),
      );
      expect(HybridAppSelection.chosen(_low, store.hybridRulesFor(_low)), {app});
      expect(HybridAppSelection.routeOfApp(_low, store.hybridRulesFor(_low), app),
          'warp');
      expect(HybridAppSelection.routeOfApp(
              _low, store.hybridRulesFor(_low), 'com.other'),
          'lantern', reason: 'every other app keeps the main route');
      for (final p in HybridAppSelection.profiles.where((p) => p != _low)) {
        expect(store.hybridRulesFor(p), isEmpty, reason: '$p untouched');
      }
      await store.setHybridRules(
        _wol,
        HybridAppSelection.withApp(_wol, store.hybridRulesFor(_wol), 'com.x',
            chosen: true),
      );
      expect(HybridAppSelection.chosen(_low, store.hybridRulesFor(_low)), {app});
      expect(HybridAppSelection.chosen(_wol, store.hybridRulesFor(_wol)),
          {'com.x'});
      expect(HybridAppSelection.routeOfApp(_wol, store.hybridRulesFor(_wol), 'com.x'),
          'lantern');
      final decoded =
          HybridRouting.decodeAll(HybridRouting.encodeAll(store.hybridRules));
      expect(decoded.keys.toSet(), {_low.name, _wol.name});
      expect(HybridAppSelection.chosen(_low, decoded[_low.name]!), {app});
      // copy settings onto the other Lantern profile = its OWN alt route
      final copied = HybridAppSelection.copyChosen(
        from: _low,
        fromRules: store.hybridRulesFor(_low),
        to: _wol,
        toRules: store.hybridRulesFor(_wol),
      );
      expect(HybridAppSelection.routeOfApp(_wol, copied, app), 'lantern');
    });
  });

  group('routing area + platforms', () {
    test('the enforcement point per direction', () {
      expect(countryRoutingPath(ProtocolId.lantern),
          CountryRoutingPath.lanternSidecar);
      expect(countryRoutingPath(_low), CountryRoutingPath.lanternSidecar,
          reason: 'LOW: the default route enters the sidecar front');
      expect(countryRoutingPath(_wol), CountryRoutingPath.aetherRouter,
          reason: 'WOL: the default route enters Aether');
    });

    test('hybrids (S3.10 item 16): Android AND Windows; standalone Lantern '
        'keeps Android + Windows', () {
      expect(LanternPlatform.hybridSupportedOn(android: true, windows: false),
          isTrue);
      expect(LanternPlatform.hybridSupportedOn(android: false, windows: true),
          isTrue);
      expect(LanternPlatform.hybridSupportedOn(android: false, windows: false),
          isFalse);
      expect(LanternPlatform.supportedOn(android: false, windows: true), isTrue);
      LanternPlatform.debugHybridSupported = true;
      expect(LanternPlatform.hybridSupported, isTrue);
      LanternPlatform.debugHybridSupported = null;
    });
  });

  group('native wiring (source checks; Kotlin/Go run in their own suites)',
      () {
    test('Android passes the upstream only as a 127.0.0.1 address; the '
        'Family Shield UDP rule covers any route reaching 1822', () {
      final sidecar = File(
              'android/app/src/main/kotlin/com/chakcaad/aethone/LanternSidecar.kt')
          .readAsStringSync();
      expect(sidecar, contains('"--upstream-socks"'));
      expect(sidecar, contains(r'^127\\.0\\.0\\.1:([0-9]{1,5})$'));
      final svc = File(
              'android/app/src/main/kotlin/com/chakcaad/aethone/AethoneVpnService.kt')
          .readAsStringSync();
      expect(svc, contains('LanternGate.forcesTcpOnly('));
    });

    test('S3.10 (item 16) — Windows passes the upstream (loopback only), '
        'and the sidecar has a Windows own-process check', () {
      final ch = File('windows/runner/engine_channel_windows.cpp')
          .readAsStringSync();
      expect(ch, contains('o.upstreamSocks = ArgString(args, "upstream")'));
      final text = File('desktop_shared/lantern_text.cpp').readAsStringSync();
      expect(text, contains('"--upstream-socks"'));
      expect(text, contains('"127.0.0.1:"'));
      final win = File(
              'native/lanternbridge/cmd/lanternsidecar/ownprocess_windows.go')
          .readAsStringSync();
      expect(win, contains('//go:build windows'));
      expect(win, contains('GetExtendedTcpTable'));
      expect(win, contains('os.Getpid()'));
      final other = File(
              'native/lanternbridge/cmd/lanternsidecar/ownprocess_other.go')
          .readAsStringSync();
      expect(other, contains('!windows'));
    });

    test('both Lantern build scripts apply the chain patch after the '
        'socks-auth patch', () {
      for (final f in [
        'scripts/build_lantern.sh',
        'scripts/build_lantern_windows.sh',
      ]) {
        final sh = File(f).readAsStringSync();
        final auth = sh.indexOf(r'< "$RAD_PATCH"');
        final chain = sh.indexOf(r'< "$RAD_CHAIN_PATCH"');
        expect(auth, greaterThan(0), reason: f);
        expect(chain, greaterThan(auth), reason: f);
      }
      expect(File('scripts/radiance-upstream-chain.patch').existsSync(), isTrue);
      expect(File('.github/workflows/native-ci.yml').readAsStringSync(),
          contains('scripts/check_radiance_patches.sh'));
    });
  });

  group('v1.2.1 — the home wheel under WARP over Lantern', () {
    test('selectable; a pick writes the Lantern location', () {
      final store = ConnectionStore(engine: EngineNotWiredAdapter())
        ..selectProtocol(_wol)
        ..applyLanternCountries(['de', 'nl']);
      expect(store.wheelSelectable, isTrue);
      expect(store.wheelAllowedCodes,
          [LocationWheelPolicy.autoCode, 'de', 'nl']);
      store.selectLocation('nl');
      expect(store.lanternLocation, 'nl');
      expect(store.wheelAnchorCode, 'nl');
    });
  });
}
