// Round 28 — the routing area (Iran → direct, TM/RU/CN) reaches Lantern,
// Psiphon only and AETHER → PSIPHON. These tests pin the Dart half:
//  * which enforcement point carries the area for every protocol;
//  * the Lantern sidecar's rules file (country profile + the user's own
//    block/direct lists, the aether core's rules-file language);
//  * the native patches the build applies are present and wired.
// The rule ENGINES themselves are tested natively: the Lantern front by
// `go test ./cmd/lanternsidecar` (routefront_test.go, run by
// scripts/build_lantern.sh), the Psiphon listener by the aether patch's own
// unit test.
import 'dart:io';

import 'package:aethone/connection/country_routes.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('which modes route', () {
    test('Lantern and the Psiphon relay modes have their own enforcement '
        'point; every other protocol uses Aether\'s router', () {
      for (final p in ProtocolId.values) {
        final expected = switch (p) {
          ProtocolId.lantern => CountryRoutingPath.lanternSidecar,
          ProtocolId.psiphonOnly ||
          ProtocolId.psiphonChain => CountryRoutingPath.psiphonListener,
          _ => CountryRoutingPath.aetherRouter,
        };
        expect(countryRoutingPath(p), expected, reason: p.name);
        expect(routingAreaAppliesTo(p), isTrue, reason: p.name);
      }
    });

    test('the round-27 bypass note string is gone in every language', () {
      for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final s = AppStrings.forLocale(l);
        expect(s.routingAreaDesc, isNotEmpty, reason: l);
      }
      final src = File('lib/l10n/app_strings.dart').readAsStringSync();
      expect(src.contains('routingAreaNotApplied'), isFalse);
    });
  });

  group('Lantern rules file', () {
    test('nothing to route → no file (the sidecar runs as before)', () {
      expect(composeLanternRoutes(), isNull);
      expect(
        composeLanternRoutes(
          countryProfile: '  ',
          routeBlock: ' ',
          routeDirect: '\n',
        ),
        isNull,
      );
    });

    test(
      'country profile verbatim, then the user\'s own lists as sections',
      () {
        final text = composeLanternRoutes(
          countryProfile: '[direct]\nprivate\nir\n',
          routeBlock: 'ads.example, tracker.example',
          routeDirect: 'mybank.example\n10.20.0.0/16',
        )!;
        expect(
          text,
          '[direct]\nprivate\nir\n'
          '[block]\nads.example, tracker.example\n'
          '[direct]\nmybank.example\n10.20.0.0/16\n',
        );
      },
    );

    test('user lists alone (area = none) still make a file', () {
      final text = composeLanternRoutes(routeDirect: 'example.ir')!;
      expect(text, '[direct]\nexample.ir\n');
    });

    test(
      'materialize writes the session file and clears a stale one',
      () async {
        final dir = await Directory.systemTemp.createTemp('r28_lantern');
        addTearDown(() => dir.delete(recursive: true));
        final loaded = <String>[];
        Future<String> load(String asset) async {
          loaded.add(asset);
          return '[direct]\nir\n';
        }

        final path = await materializeLanternRoutes(
          filesDir: dir.path,
          region: 'ir',
          routeBlock: 'ads.example',
          loadAsset: load,
        );
        expect(path, lanternRoutesFilePath(dir.path));
        expect(path, '${dir.path}/lantern/routes.txt');
        expect(loaded, ['design/routing/direct-ir.txt']);
        expect(
          File(path!).readAsStringSync(),
          '[direct]\nir\n[block]\nads.example\n',
        );

        // the next session picks "none" and has no lists: no file, and the
        // previous session's rules can never leak into it
        final none = await materializeLanternRoutes(
          filesDir: dir.path,
          region: null,
          loadAsset: load,
        );
        expect(none, isNull);
        expect(File(path).existsSync(), isFalse);
        expect(loaded, hasLength(1));

        // an unknown region code is "no profile", like hasCountryRouteProfile
        final unknown = await materializeLanternRoutes(
          filesDir: dir.path,
          region: 'zz',
          loadAsset: load,
        );
        expect(unknown, isNull);
      },
    );

    test('every shipped profile has a [direct] section the sidecar reads', () {
      for (final entry in countryRouteAssets.entries) {
        final text = File(entry.value).readAsStringSync();
        final composed = composeLanternRoutes(countryProfile: text)!;
        expect(composed.toLowerCase(), contains('[direct]'), reason: entry.key);
        // the country's own TLD is a bare suffix rule in its [direct] list
        final lines = composed.split('\n').map((l) => l.trim()).toList();
        expect(lines, contains(entry.key), reason: entry.key);
      }
    });
  });

  group('native wiring', () {
    test('the psiphon routing patch is applied after routes-reload in both '
        'native builds', () {
      for (final script in [
        'scripts/build_native.sh',
        'scripts/build_native_desktop.sh',
      ]) {
        final s = File(script).readAsStringSync();
        final reload = s.indexOf('aether-routes-reload.patch');
        final psiphon = s.indexOf('aether-psiphon-routing.patch');
        expect(reload, greaterThan(0), reason: script);
        expect(psiphon, greaterThan(reload), reason: script);
        expect(
          s,
          contains('checkout -- aether/src/socks.rs aether/src/psiphon.rs'),
          reason: script,
        );
      }
    });

    test('the psiphon patch routes the user-facing socks listener only', () {
      final patch = File('scripts/aether-psiphon-routing.patch')
          .readAsStringSync();
      expect(patch, contains('pub(crate) async fn forward_routed'));
      expect(patch, contains('crate::socks::forward_routed(socks_listener'));
      // the decision uses the shared, reloadable rule set and the core's own
      // direct path (protected by the VPN's app-uid exclusion on Android)
      expect(patch, contains('set.decide(host_of(&target), port)'));
      expect(
        patch,
        contains('handle_direct(sock, target, port, Vec::new(), false)'),
      );
      // strictly sequential replay for goptlib: greeting, wait, request
      final greet = patch.indexOf('remote.write_all(&[VER, 0x01, 0x00])');
      final wait = patch.indexOf('remote.read_exact(&mut choice)');
      final request = patch.indexOf('remote.write_all(&request)');
      expect(greet, greaterThan(0));
      expect(wait, greaterThan(greet));
      expect(request, greaterThan(wait));
      // the http proxy keeps the plain relay
      expect(
        patch,
        isNot(contains('forward_routed(listener, "psiphon http proxy"')),
      );
    });

    test('Lantern: the adapter, the platform channel and the sidecar agree on '
        'the routes file', () {
      final adapter = File('lib/connection/platform_engine_adapter.dart')
          .readAsStringSync();
      expect(adapter, contains("'routesFile': routesFile ?? ''"));
      expect(adapter, contains('materializeLanternRoutes('));
      final activity = File(
        'android/app/src/main/kotlin/com/chakcaad/aethone/MainActivity.kt',
      ).readAsStringSync();
      expect(activity, contains('call.argument<String>("routesFile")'));
      final sidecar = File(
        'android/app/src/main/kotlin/com/chakcaad/aethone/LanternSidecar.kt',
      ).readAsStringSync();
      expect(sidecar, contains('"--routes-file", routesFile'));
      final main = File('native/lanternbridge/cmd/lanternsidecar/main.go')
          .readAsStringSync();
      expect(main, contains('flag.String("routes-file"'));
      expect(
        main,
        contains('lanternbridge.Init(*dataDir, *logDir, radianceAddress'),
      );
      expect(
        File('native/lanternbridge/cmd/lanternsidecar/routefront_test.go')
            .existsSync(),
        isTrue,
      );
    });
  });
}
