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
          // v1.2 — «Lantern over WARP»: the default route enters the
          // sidecar's routed front, like Lantern alone.
          ProtocolId.lantern ||
          ProtocolId.lanternChain => CountryRoutingPath.lanternSidecar,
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
        expect(loaded, ['assets/routing/direct-ir.txt']);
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
    test('routes-reload is applied in both native builds; the psiphon '
        'routing patch is retired at Aether 2.5.0', () {
      // Aether 2.5.0 routes the tor and psiphon ports itself (#180:
      // psiphon.rs relay_to → socks::serve_connector with rules), which is
      // what the round-28 patch added — it is gone, not re-ported.
      expect(File('scripts/aether-psiphon-routing.patch').existsSync(), isFalse);
      for (final script in [
        'scripts/build_native.sh',
        'scripts/build_native_desktop.sh',
      ]) {
        final s = File(script).readAsStringSync();
        expect(s.indexOf('aether-routes-reload.patch'), greaterThan(0),
            reason: script);
        expect(s, isNot(contains('"\$SCRIPT_DIR/aether-psiphon-routing.patch"')),
            reason: script);
        expect(s, contains('checkout -- aether/src/socks.rs aether/src/psiphon.rs'),
            reason: script);
      }
    });

    test('the route rules are rebuilt per session and read through the '
        '2.5.0 settings table', () {
      final patch =
          File('scripts/aether-routes-reload.patch').readAsStringSync();
      expect(patch, contains('fn routes() -> Arc<RuleSet>'));
      expect(patch, contains('crate::settings::var("AETHER_ROUTES_FILE")'));
      expect(patch, contains('decide_route(&routes(),'));
    });

    test('the routed psiphon front authenticates to psiphon under the gate',
        () {
      final patch =
          File('scripts/aether-gate-routing-compat.patch').readAsStringSync();
      expect(patch, contains('crate::loopback_gate::userinfo()'));
      expect(patch, contains('Upstream::parse'));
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
