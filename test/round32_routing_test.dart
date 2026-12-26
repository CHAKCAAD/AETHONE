// Round 32 routing (Iran profile) — the Windows-tunnel split of the routing
// area: the core keeps [block], the native front takes [direct].
//
// Owner report: with the Iran profile on Windows, Iranian sites (ipmyp.ir)
// reset in Firefox (PR_CONNECT_RESET_ERROR) while foreign sites work; the
// same profile works on Android. Root cause: the in-process core dialled
// [direct] targets itself, and on Windows (no per-process route) that
// socket and its system-resolver lookup (zeptun's fake-ip table) went
// straight back into Wintun -> zeptun -> the core: a loop with no exit.
import 'dart:io';

import 'package:aethone/connection/country_routes.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/core/app_assets.dart' show ProtocolId;
import 'package:aethone/connection/core_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final irProfile = File('assets/routing/direct-ir.txt').readAsStringSync();

  group('coreDialsDirect', () {
    test('only a Windows tunnel takes the [direct] dial away from the core',
        () {
      expect(coreDialsDirect(isWindows: true, tunnel: true), isFalse);
      expect(coreDialsDirect(isWindows: true, tunnel: false), isTrue);
      expect(coreDialsDirect(isWindows: false, tunnel: true), isTrue);
      expect(coreDialsDirect(isWindows: false, tunnel: false), isTrue);
    });
  });

  group('Iran profile (round 33, geoip:ir + geosite:ir)', () {
    test('carries IPv4, IPv6, the TLDs and the Iran Hosted Domains', () {
      final lines = irProfile.split('\n').map((l) => l.trim()).toSet();
      expect(lines, containsAll(<String>[
        '[direct]', 'private', 'ir', 'xn--mgba3a4f16a', 'aparat.com',
        'snapp.taxi', '2.144.0.0/14',
      ]));
      expect(lines.where((l) => RegExp(r'^\d+\.\d+\.\d+\.\d+/\d+$').hasMatch(l)).length,
          greaterThan(1500));
      expect(lines.where((l) => l.contains(':') && l.contains('/') && !l.startsWith('#')).length,
          greaterThan(100));
      for (final foreign in ['google.com', 'telegram.org', 'instagram.com', 'com']) {
        expect(lines, isNot(contains(foreign)), reason: foreign);
      }
    });
  });

  group('routesTextWithoutDirect', () {
    test('the shipped Iran profile is all [direct]: nothing left for the core',
        () {
      expect(irProfile, contains('\nir\n'));
      final core = routesTextWithoutDirect(irProfile);
      expect(routesTextHasRules(core), isFalse);
      expect(core, isNot(contains('2.144.0.0/14')));
    });

    test('[block] and other sections survive, [direct] goes', () {
      const text = '# hdr\n[block]\nads.example\n[direct]\nir\n5.22.0.0/17\n'
          '[DIRECT]\nmore.ir\n[block]\ntracker.example\n';
      final core = routesTextWithoutDirect(text);
      expect(core, contains('ads.example'));
      expect(core, contains('tracker.example'));
      expect(core, isNot(contains('\nir\n')));
      expect(core, isNot(contains('5.22.0.0/17')));
      expect(core, isNot(contains('more.ir')));
      expect(routesTextHasRules(core), isTrue);
    });

    test('a bare list (no section header) is all [direct]', () {
      expect(routesTextWithoutDirect('ipmyp.ir\n1.2.3.0/24'), isEmpty);
    });
  });

  group('materializeCountryRoutes', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('r32route'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<String> load(String asset) async => File(asset).readAsString();

    test('Android / proxy: the full profile at routes-ir.txt', () async {
      final path = await materializeCountryRoutes(
        filesDir: dir.path,
        region: 'ir',
        loadAsset: load,
      );
      expect(path, countryRoutesFilePath(dir.path, 'ir'));
      expect(File(path!).readAsStringSync(), irProfile);
    });

    test('Windows tunnel: no file, no AETHER_ROUTES_FILE (null)', () async {
      final path = await materializeCountryRoutes(
        filesDir: dir.path,
        region: 'ir',
        withDirect: false,
        loadAsset: load,
      );
      expect(path, isNull);
      expect(
        File(countryRoutesFilePath(dir.path, 'ir', withDirect: false))
            .existsSync(),
        isFalse,
      );
    });

    test('the no-direct variant has its own path (the core reloads by path)',
        () {
      expect(
        countryRoutesFilePath('/f', 'ir', withDirect: false),
        isNot(countryRoutesFilePath('/f', 'ir')),
      );
    });
  });

  group('AetherArguments.build routeDirectInCore', () {
    List<String> build({required bool inCore}) => AetherArguments.build(
          protocol: ProtocolId.masque,
          core: CoreSettings(routeDirect: 'ipmyp.ir', routeBlock: 'ads.ir'),
          filesDir: '/f',
          nativeLibraryDir: '/l',
          routeDirectInCore: inCore,
        );

    test('default keeps --route-direct', () {
      expect(build(inCore: true),
          containsAllInOrder(['--route-direct', 'ipmyp.ir']));
    });

    test('off drops the pair, keeps --route-block', () {
      final args = build(inCore: false);
      expect(args, isNot(contains('--route-direct')));
      expect(args, isNot(contains('ipmyp.ir')));
      expect(args, containsAllInOrder(['--route-block', 'ads.ir']));
    });

    test('withoutRouteDirect leaves every other flag alone', () {
      expect(
        AetherArguments.withoutRouteDirect(
          ['--bind', 'x', '--route-direct', 'a,b', '--route-block', 'c'],
        ),
        ['--bind', 'x', '--route-block', 'c'],
      );
    });
  });

  group('native wiring (source checks)', () {
    final net = File('desktop_shared/windows_net.cpp').readAsStringSync();
    final engine = File('desktop_shared/desktop_engine.cpp').readAsStringSync();

    test('the front dials through FrontDial (direct over the physical uplink)',
        () {
      // Windows parity (2026-12-21): FrontDial also carries the request's
      // client context (the app attribution of the routing engine).
      expect(net, contains('SOCKET up = FrontDial(host, port, ctx);'));
      expect(net, contains('SOCKET up = FrontDial(r.host, r.port, ctx);'));
      expect(net, contains('const auto policy = routing::Current();'));
      expect(net, contains('ResolvePhysical(host, idx, &addrs)'));
      expect(net, contains('DialPinned(to, sizeof(v4), why)'));
    });

    test('PAC/bypass no longer return DIRECT for [direct] names; the TUN '
        'excludes fit zeptun\'s 32 slots', () {
      expect(engine,
          contains('winnet::SetPacDirectSuffixes(std::vector<std::string>());'));
      expect(engine, contains('winnet::SetFrontDirectRoutes(routesText);'));
      expect(engine, contains('const size_t kZeptunExcludeSlots = 32;'));
      expect(engine, isNot(contains('kMaxDirectExcludes = 4096')));
    });
  });
}
