// AHRE M1 — route model, catalog, policy gate, store v2 + v1 migration.
// Pure logic: no platform channel, no shared_preferences.
import 'dart:convert';
import 'dart:math';

import 'package:aethone/connection/ahre/route_catalog.dart';
import 'package:aethone/connection/ahre/route_model.dart';
import 'package:aethone/connection/ahre/route_policy.dart';
import 'package:aethone/connection/ahre/route_store.dart';
import 'package:aethone/connection/iape/iape_model.dart';
import 'package:aethone/connection/iape/iape_store.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

RouteCandidate route(ProtocolId t, {bool h2 = false}) =>
    RouteTiles.routeOf(t, h2: h2)!;

void main() {
  final android = RouteCatalog.forPlatform(PlatformCaps.android);

  group('RouteCandidate model', () {
    test('keys are stable and round-trip', () {
      for (final r in android.routes) {
        final back = RouteCandidate.fromKey(r.key, null);
        expect(back, isNotNull, reason: r.key);
        expect(back!.key, r.key);
        expect(back.protocol, r.protocol);
      }
    });

    test('malformed / future keys are rejected', () {
      for (final k in [
        null,
        '',
        'r1',
        'r2:tor:alone:none',
        'r1:tor:alone',
        'r1:x:alone:none',
        'r1:warp:alone:none',
        'r1:tor:alone:h3',
        'r1:tor:chain:none',
        'r1:warp:chain:h3',
      ]) {
        expect(RouteCandidate.fromKey(k, null), isNull, reason: '$k');
      }
    });

    test('exit family, privacy class, cores', () {
      expect(route(ProtocolId.torChain).exitFamily, RouteFamily.tor);
      expect(route(ProtocolId.torReverse).exitFamily, RouteFamily.warp);
      expect(route(ProtocolId.torReverse).privacy, PrivacyClass.anonymity);
      expect(route(ProtocolId.psiphonOnly).privacy, PrivacyClass.circumvention);
      expect(route(ProtocolId.masque).privacy, PrivacyClass.warp);
      expect(route(ProtocolId.lanternChain).cores, 2);
      expect(route(ProtocolId.lanternReverse).cores, 2);
      expect(route(ProtocolId.lantern).cores, 1);
      expect(route(ProtocolId.torChain).cores, 1);
    });

    test('wire class follows the outer hop', () {
      expect(route(ProtocolId.masque).wire, RouteWire.udp);
      expect(route(ProtocolId.masque, h2: true).wire, RouteWire.tcp);
      expect(route(ProtocolId.wireguard).wire, RouteWire.udp);
      expect(route(ProtocolId.torChain).wire, RouteWire.udp);
      expect(route(ProtocolId.torChain, h2: true).wire, RouteWire.tcp);
      expect(route(ProtocolId.torReverse).wire, RouteWire.tcp);
      expect(route(ProtocolId.torOnly).wire, RouteWire.tcp);
    });

    test('WOL is always MASQUE over HTTP/2', () {
      expect(route(ProtocolId.lanternReverse).transport, WarpTransport.h2);
      expect(
        route(ProtocolId.lanternReverse, h2: true).transport,
        WarpTransport.h2,
      );
    });

    test('AUTO is not an AHRE route; gool/mim/gool classic are WARP-alone '
        'routes carrying their leg (connection-model redesign)', () {
      expect(RouteTiles.routeOf(ProtocolId.auto, h2: false), isNull);
      expect(RouteTiles.routeOf(ProtocolId.gool, h2: false)!.key,
          'r1:warp:alone:h3:gool');
      expect(RouteTiles.routeOf(ProtocolId.mim, h2: true)!.key,
          'r1:warp:alone:h2:mim');
      expect(RouteTiles.routeOf(ProtocolId.goolClassic, h2: false)!.key,
          'r1:warp:alone:wireguard:goolClassic');
      // The pre-leg keys are unchanged (learned history survives).
      expect(RouteTiles.routeOf(ProtocolId.masque, h2: false)!.key,
          'r1:warp:alone:h3');
      expect(RouteTiles.routeOf(ProtocolId.wireguard, h2: false)!.key,
          'r1:warp:alone:wireguard');
    });

    test('every non-null tile mapping is in the Android catalog', () {
      for (final t in ProtocolId.values) {
        for (final h2 in [false, true]) {
          final r = RouteTiles.routeOf(t, h2: h2);
          if (r == null) continue;
          expect(
            android.contains(r),
            isTrue,
            reason: '${t.name} h2=$h2 → ${r.key}',
          );
          expect(r.protocol, t);
        }
      }
    });
  });

  group('RouteCatalog', () {
    test('Android has every family; keys unique; all well formed', () {
      final keys = android.routes.map((r) => r.key).toList();
      expect(keys.toSet().length, keys.length);
      expect(android.routes.every((r) => r.isWellFormed), isTrue);
      for (final f in RouteFamily.values) {
        expect(android.ofFamily(f), isNotEmpty, reason: f.name);
      }
      // WARP alone: masque×2, wg, gool×2, mim×2, gool classic = 8.
      // Each family: alone 1 + chain 8 (same legs) + reverse 3 (masque,
      // gool, mim — H2 only, no UDP leg through a TCP carrier) = 12.
      expect(android.routes.length, 8 + 12 + 12 + 12);
    });

    test('platform without Lantern has no Lantern routes', () {
      final c = RouteCatalog.forPlatform(const PlatformCaps(os: 'linux'));
      expect(c.ofFamily(RouteFamily.lantern), isEmpty);
    });

    test('Lantern without hybrid support has only standalone Lantern', () {
      final c = RouteCatalog.forPlatform(
        const PlatformCaps(os: 'windows', lantern: true),
      );
      expect(c.ofFamily(RouteFamily.lantern).map((r) => r.key), [
        'r1:lantern:alone:none',
      ]);
    });
  });

  group('RoutePolicy gate', () {
    test('fixed scope admits only the anchor', () {
      final a = route(ProtocolId.torChain);
      final d = RoutePolicy.evaluate(android, RouteIntent(anchor: a));
      expect(d.allowed.map((r) => r.key), [a.key]);
      expect(d.excluded.length, android.routes.length - 1);
    });

    test('shape scope: same family, user transport held', () {
      final a = route(ProtocolId.torChain); // h3
      final d = RoutePolicy.evaluate(
        android,
        RouteIntent(anchor: a, scope: AutoScope.shape),
      );
      expect(d.allowed.first.key, a.key);
      expect(d.allowed.every((r) => r.family == RouteFamily.tor), isTrue);
      // Reverse is H2 by construction (the core forces it); the manual
      // base (MASQUE by default) locks the leg of every tor combined route.
      expect(d.allowed.map((r) => r.key).toSet(), {
        'r1:tor:chain:h3',
        'r1:tor:alone:none',
        'r1:tor:reverse:h2',
      });
      expect(d.excluded['r1:tor:chain:h3:gool'], ExclusionReason.legLocked);
      expect(d.excluded['r1:tor:chain:h2'], ExclusionReason.transportLocked);
    });

    test('transport switch allowed only with explicit permission', () {
      final a = route(ProtocolId.torChain);
      final d = RoutePolicy.evaluate(
        android,
        RouteIntent(
          anchor: a,
          scope: AutoScope.shape,
          allowTransportSwitch: true,
        ),
      );
      expect(d.allowed.map((r) => r.key), contains('r1:tor:chain:h2'));
    });

    test('anchor with no WARP leg still locks MASQUE to the user switch', () {
      final a = route(ProtocolId.psiphonOnly);
      final d = RoutePolicy.evaluate(
        android,
        RouteIntent(
          anchor: a,
          scope: AutoScope.shape,
          masqueTransport: WarpTransport.h2,
        ),
      );
      expect(d.allowed.map((r) => r.key).toSet(), {
        'r1:psiphon:alone:none',
        'r1:psiphon:chain:h2',
        'r1:psiphon:reverse:h2',
      });
    });

    test('compatible: Psiphon ⇄ Lantern, never Tor/WARP', () {
      final a = route(ProtocolId.psiphonOnly);
      final d = RoutePolicy.evaluate(
        android,
        RouteIntent(anchor: a, scope: AutoScope.compatible),
      );
      expect(
        d.allowed.every((r) => r.privacy == PrivacyClass.circumvention),
        isTrue,
      );
      expect(d.allowed.any((r) => r.family == RouteFamily.lantern), isTrue);
      expect(d.excluded['r1:warp:alone:h3'], ExclusionReason.privacyDowngrade);
    });

    test(
      'anti-steering: Tor anchor never admits a non-Tor route, any scope',
      () {
        final a = route(ProtocolId.torOnly);
        for (final s in AutoScope.values) {
          final d = RoutePolicy.evaluate(
            android,
            RouteIntent(anchor: a, scope: s, allowTransportSwitch: true),
          );
          expect(
            d.allowed.every((r) => r.family == RouteFamily.tor),
            isTrue,
            reason: s.name,
          );
        }
      },
    );

    test('disabled families and battery saver', () {
      final a = route(ProtocolId.masque);
      final d = RoutePolicy.evaluate(
        android,
        RouteIntent(
          anchor: a,
          scope: AutoScope.extended,
          enabledFamilies: const {RouteFamily.warp, RouteFamily.lantern},
          batterySaver: true,
        ),
      );
      expect(d.excluded['r1:tor:alone:none'], ExclusionReason.familyDisabled);
      expect(d.excluded['r1:lantern:chain:h3'], ExclusionReason.batterySaver);
      expect(d.allowed.map((r) => r.key), contains('r1:lantern:alone:none'));
    });

    test('anchor not runnable here is reported, never silently replaced', () {
      final linux = RouteCatalog.forPlatform(const PlatformCaps(os: 'linux'));
      final a = route(ProtocolId.lantern);
      final d = RoutePolicy.evaluate(linux, RouteIntent(anchor: a));
      expect(d.allowed, isEmpty);
      expect(d.excluded[a.key], ExclusionReason.notInCatalog);
    });

    test('property: random intents never violate the invariants', () {
      final rng = Random(20261217);
      final routes = android.routes;
      for (var i = 0; i < 3000; i++) {
        final a = routes[rng.nextInt(routes.length)];
        final fams = {
          for (final f in RouteFamily.values)
            if (rng.nextBool()) f,
        };
        final intent = RouteIntent(
          anchor: a,
          scope: AutoScope.values[rng.nextInt(AutoScope.values.length)],
          enabledFamilies: fams,
          allowTransportSwitch: rng.nextBool(),
          masqueTransport: rng.nextBool() ? WarpTransport.h2 : WarpTransport.h3,
          batterySaver: rng.nextBool(),
        );
        final d = RoutePolicy.evaluate(android, intent);
        // 1. the anchor is always first.
        expect(d.allowed.first.key, a.key);
        // 2. admitted ∪ excluded = catalog, disjoint.
        final adm = d.allowed.map((r) => r.key).toSet();
        expect(adm.length, d.allowed.length);
        expect(adm.intersection(d.excluded.keys.toSet()), isEmpty);
        expect(adm.length + d.excluded.length, routes.length);
        for (final r in d.allowed.skip(1)) {
          // 3. never a privacy downgrade.
          expect(
            RoutePolicy.rank(r.privacy) >= RoutePolicy.rank(a.privacy),
            isTrue,
          );
          // 4. never a disabled family.
          expect(fams.contains(r.family), isTrue);
          // 5. scope.
          if (intent.scope == AutoScope.fixed) fail('fixed admitted ${r.key}');
          if (intent.scope == AutoScope.shape) expect(r.family, a.family);
          if (intent.scope == AutoScope.compatible) {
            expect(r.privacy, a.privacy);
          }
          // 6. battery saver drops two-core routes.
          if (intent.batterySaver) expect(r.cores, 1);
          // 7. transport lock: a reverse is H2 by construction; a combined
          // route's MASQUE-carried leg rides the user's switch; WARP alone
          // keeps the anchor's own transport.
          if (!intent.allowTransportSwitch &&
              r.hasWarp &&
              r.shape != RouteShape.reverse) {
            if (r.family == RouteFamily.warp) {
              final at = a.family == RouteFamily.warp
                  ? a.transport
                  : intent.masqueTransport;
              expect(r.transport, at, reason: '${a.key} → ${r.key}');
            } else if (r.transport != WarpTransport.wireguard) {
              expect(r.transport, intent.masqueTransport,
                  reason: '${a.key} → ${r.key}');
            }
          }
          // 8. a manual base: every combined route runs that leg.
          if (r.isHybrid) {
            expect(
              r.leg,
              RouteTiles.effectiveLeg(r.protocol, WarpLeg.masque),
              reason: 'manual MASQUE base: ${r.key}',
            );
          }
        }
      }
    });
  });

  group('RouteStore v2', () {
    test('round-trip encode/load', () async {
      final kv = MemoryIapeKv();
      final s = RouteStore(kv);
      final rs = s.stats('n:abc', 'r1:tor:chain:h3');
      rs.stage(RouteStage.core)
        ..reached = 4
        ..passed = 4
        ..ms = 120;
      rs.stage(RouteStage.bootstrap)
        ..reached = 4
        ..passed = 1;
      rs.breakerUntil[RouteStage.bootstrap] = 999;
      rs.samples = 4;
      s.dirty = true;
      await s.flush();
      final s2 = RouteStore(kv);
      await s2.load();
      expect(s2.loadState, 'ok');
      final b = s2.peek('n:abc', 'r1:tor:chain:h3')!;
      expect(b.stage(RouteStage.core).passed, 4);
      expect(b.stage(RouteStage.bootstrap).failed, 3);
      expect(b.breakerUntil[RouteStage.bootstrap], 999);
    });

    test(
      'corrupt / future / hostile documents never crash or get trusted',
      () async {
        for (final raw in [
          'garbage',
          '[]',
          '{"v":1}',
          '{"v":3,"c":{}}',
          jsonEncode({
            'v': 2,
            'c': {
              'n:x': {
                'evil.host.com': {'s': {}},
              },
            },
          }),
          jsonEncode({
            'v': 2,
            'c': {
              'n:x': {
                'r1:tor:alone:none': {
                  's': {
                    'core': {'r': 2, 'p': 99},
                  },
                  'n': 1,
                },
              },
            },
          }),
          jsonEncode({
            'v': 2,
            'c': {
              'n:x': {
                'r1:tor:alone:none': {
                  's': {
                    'core': {'r': -1, 'p': 'x'},
                  },
                },
              },
            },
          }),
        ]) {
          final kv = MemoryIapeKv()..value = raw;
          final s = RouteStore(kv);
          await s.load();
          for (final m in s.contexts.values) {
            for (final e in m.entries) {
              expect(RouteStore.validStatKey(e.key), isTrue);
              for (final st in e.value.stages.values) {
                expect(st.passed <= st.reached, isTrue);
                expect(st.reached >= 0, isTrue);
              }
            }
          }
        }
      },
    );

    test(
      'v1 migration seeds dataPath only, at half weight, v1 untouched',
      () async {
        final v1kv = MemoryIapeKv();
        final v1 = IapeStore(v1kv);
        final ps = ProtocolStats()
          ..successes = 6
          ..failures = 2
          ..connectMs = 4000
          ..samples = 8
          ..updatedAt = 1000;
        v1.bucket('n:home').protocols['masque-h3'] = ps;
        v1.bucket('n:home').protocols['torChain'] = ProtocolStats()
          ..successes = 2
          ..failures = 2
          ..samples = 4;
        v1.bucket('n:home').protocols['gool'] = ProtocolStats()
          ..successes = 9
          ..samples = 9;
        v1.dirty = true;
        await v1.flush();
        final v1Before = v1kv.value;

        final kv = MemoryIapeKv();
        final s = RouteStore(kv);
        await s.load(v1: v1);
        expect(s.loadState, 'migrated');
        final w = s.peek('n:home', 'r1:warp:alone:h3')!;
        expect(w.migrated, isTrue);
        expect(w.stages.keys, [RouteStage.dataPath]);
        expect(w.stage(RouteStage.dataPath).reached, 4);
        expect(w.stage(RouteStage.dataPath).passed, 3);
        expect(w.stage(RouteStage.dataPath).ms, 4000);
        // family-mode tiles seed the prior bucket, never an invented transport.
        expect(s.peek('n:home', 'p1:tor:chain'), isNotNull);
        expect(s.peek('n:home', 'r1:tor:chain:h3'), isNull);
        expect(s.peek('n:home', 'r1:tor:chain:h2'), isNull);
        // gool stays IAPE-only.
        expect(
          s.contexts['n:home']!.keys.any((k) => k.contains('gool')),
          isFalse,
        );
        expect(v1kv.value, v1Before);
        expect(v1kv.writes, 1);

        await s.flush();
        final s2 = RouteStore(kv);
        await s2.load(v1: v1);
        expect(s2.loadState, 'ok');
        expect(s2.migratedFromV1, isTrue);
      },
    );

    test('prune keeps the newest networks and bounded keys', () {
      final s = RouteStore(MemoryIapeKv());
      for (var i = 0; i < RouteStore.maxNetworks + 10; i++) {
        s.stats('n:$i', 'r1:tor:alone:none').samples = 1;
        s.lastSeen['n:$i'] = i;
      }
      s.stats('c:wifi:v4', 'r1:tor:alone:none').samples = 1;
      s.prune();
      final nets = s.contexts.keys.where((k) => k.startsWith('n:')).toList();
      expect(nets.length, RouteStore.maxNetworks);
      expect(nets, isNot(contains('n:0')));
      expect(s.contexts.containsKey('c:wifi:v4'), isTrue);
    });

    test('store holds no free text: only opaque keys and numbers', () async {
      final kv = MemoryIapeKv();
      final s = RouteStore(kv);
      s
              .stats('n:deadbeef', 'r1:psiphon:chain:h2')
              .stage(RouteStage.socks)
              .reached =
          1;
      s.dirty = true;
      await s.flush();
      final doc = jsonDecode(kv.value!) as Map;
      void walk(dynamic v) {
        if (v is Map) {
          for (final e in v.entries) {
            expect(e.key, isA<String>());
            expect((e.key as String).contains(' '), isFalse);
            walk(e.value);
          }
        } else {
          expect(v is num, isTrue, reason: '$v');
        }
      }

      walk(doc);
    });
  });
}
