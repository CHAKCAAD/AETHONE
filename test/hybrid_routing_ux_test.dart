/// Hybrid routing UX — the per-protocol «apps on the second route» model
/// (lib/connection/hybrid_app_selection.dart), its pages, and the
/// boundary where a selection becomes the routing document the native
/// engine receives (HybridRouting.policyJson → `hybridRouting` start extra
/// / `hybridRoutingUpdate`, parsed by HybridRouter.kt). The JVM half of
/// that boundary is HybridAppSelectionBoundaryTest.kt, which reads the
/// SAME fixture file this test pins:
///   android/app/src/test/resources/hybrid/app_selection_policies.json
/// Regenerate it (only on an intended contract change) with
///   HR_WRITE_FIXTURE=1 flutter test test/hybrid_routing_ux_test.dart
library;

import 'dart:convert';
import 'dart:io';

import 'package:aethone/app.dart';
import 'package:aethone/connection/app_catalog.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/hybrid_app_selection.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/features/settings/hybrid_route_widgets.dart';
import 'package:aethone/features/settings/hybrid_routing_page.dart';
import 'package:aethone/features/settings/routing_page.dart';
import 'package:aethone/features/settings/settings_screen.dart';
import 'package:aethone/l10n/hybrid_ux_strings.dart';
import 'package:flutter/cupertino.dart' show CupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _fixturePath = 'android/app/src/test/resources/hybrid/app_selection_policies.json';
const _tg = 'org.telegram.messenger';
const _ig = 'com.instagram.android';
const _wa = 'com.whatsapp';

/// The four protocols' routes, as read from hybrid_routing.dart profileOf
/// (main = the protocol's own chain, second = the single other listener).
const _expected = {
  ProtocolId.psiphonChain: ('psiphon', 'WARP → Psiphon', 1821, 'warp', 'WARP', 1819),
  ProtocolId.psiphonReverse: ('warp', 'Psiphon → WARP', 1819, 'psiphon', 'Psiphon', 1821),
  ProtocolId.torChain: ('tor', 'WARP → Tor', 1820, 'warp', 'WARP', 1819),
  ProtocolId.torReverse: ('warp', 'Tor → WARP', 1819, 'tor', 'Tor', 1820),
  // v1.2 — the Lantern pair (six profiles).
  ProtocolId.lanternChain: ('lantern', 'WARP → Lantern', 1822, 'warp', 'WARP', 1819),
  ProtocolId.lanternReverse: ('warp', 'Lantern → WARP', 1819, 'lantern', 'Lantern', 1822),
};

class _Catalog implements AppCatalogChannel {
  @override
  Future<List<InstalledApp>> installedApps() async => const [
        InstalledApp(packageName: _tg, label: 'Telegram'),
        InstalledApp(packageName: _ig, label: 'Instagram'),
        InstalledApp(packageName: _wa, label: 'WhatsApp'),
        InstalledApp(packageName: 'com.android.chrome', label: 'Chrome', isSystem: true),
      ];

  @override
  Future<Map<String, Uint8List>> appIcons(List<String> p, int s) async => const {};
}

/// tk: flutter_localizations has no Turkmen; like the app's own tk seam
/// (lib/app.dart), these test delegates serve the English framework
/// strings for exactly the tk locale.
class _TkFallback<T> extends LocalizationsDelegate<T> {
  const _TkFallback(this.base);
  final LocalizationsDelegate<T> base;
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'tk';
  @override
  Future<T> load(Locale locale) => base.load(const Locale('en'));
  @override
  bool shouldReload(covariant LocalizationsDelegate<T> old) => false;
}

Widget _booth(Widget child, {String locale = 'fa'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        _TkFallback<MaterialLocalizations>(GlobalMaterialLocalizations.delegate),
        _TkFallback<WidgetsLocalizations>(GlobalWidgetsLocalizations.delegate),
        _TkFallback<CupertinoLocalizations>(GlobalCupertinoLocalizations.delegate),
      ],
      home: child,
    );

Future<void> _surface(WidgetTester tester, {double width = 402, double height = 874}) async {
  tester.view.physicalSize = Size(width * 3, height * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

HybridRule _r(String id, HybridRuleKind k, String v, String t, {bool enabled = true}) =>
    HybridRule(id: id, kind: k, value: v, tunnel: t, enabled: enabled);

Map<String, Object?> _policy(ProtocolId p, List<HybridRule> rules) =>
    jsonDecode(HybridRouting.policyJson(p, rules)!) as Map<String, Object?>;

/// What the JVM engine will answer for an app-owned flow with no website
/// / IP rule, computed from the POLICY DOCUMENT (not the Dart model): the
/// first enabled app rule of the package → its tunnel, else tunnel[0].
String _engineRoute(Map<String, Object?> policy, String pkg) {
  final tunnels = [for (final t in policy['tunnels'] as List) (t as Map)['id'] as String];
  for (final r in policy['rules'] as List) {
    final m = r as Map;
    if (m['kind'] == 'app' && m['enabled'] == true && m['value'] == pkg) return m['tunnel'] as String;
  }
  return tunnels.first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('routes of the four hybrid protocols (main = default, second = alternate)', () {
    test('each protocol: main route, second route, ports — exactly the profile table', () {
      expect(HybridAppSelection.profiles.toSet(), _expected.keys.toSet());
      for (final e in _expected.entries) {
        final main = HybridAppSelection.mainRoute(e.key);
        final alt = HybridAppSelection.secondRoute(e.key);
        expect((main.id, main.label, main.port), (e.value.$1, e.value.$2, e.value.$3), reason: '${e.key}');
        expect((alt.id, alt.label, alt.port), (e.value.$4, e.value.$5, e.value.$6), reason: '${e.key}');
        expect(main.isDefault, isTrue);
        expect(alt.isDefault, isFalse);
        // exactly two real routes — no invented route
        expect(HybridRouting.profileOf(e.key)!.length, 2);
      }
    });

    test('hops follow the route chain', () {
      expect(HybridAppSelection.hopsOf(HybridAppSelection.mainRoute(ProtocolId.psiphonChain)), ['warp', 'psiphon']);
      expect(HybridAppSelection.hopsOf(HybridAppSelection.mainRoute(ProtocolId.torReverse)), ['tor', 'warp']);
      expect(HybridAppSelection.hopsOf(HybridAppSelection.secondRoute(ProtocolId.torReverse)), ['tor']);
    });

    test('active protocol: only a hybrid selected protocol is active', () {
      expect(HybridAppSelection.activeOf(ProtocolId.torChain), ProtocolId.torChain);
      expect(HybridAppSelection.activeOf(ProtocolId.masque), isNull);
      expect(HybridAppSelection.activeOf(ProtocolId.auto), isNull);
      expect(HybridAppSelection.activeOf(ProtocolId.psiphonOnly), isNull);
    });
  });

  group('selection semantics (per protocol)', () {
    for (final p in HybridAppSelection.profiles) {
      final main = HybridAppSelection.mainRoute(p).id;
      final alt = HybridAppSelection.secondRoute(p).id;

      test('$p: no selection leaves every app on the main route (policy has no rules)', () {
        const rules = <HybridRule>[];
        expect(HybridAppSelection.chosen(p, rules), isEmpty);
        final policy = _policy(p, rules);
        expect(policy['rules'], isEmpty);
        for (final pkg in [_tg, _ig, _wa]) {
          expect(HybridAppSelection.routeOfApp(p, rules, pkg), main);
          expect(_engineRoute(policy, pkg), main);
        }
        // the main route is tunnel[0] — the engine's default (route 0)
        expect(((policy['tunnels'] as List).first as Map)['id'], main);
      });

      test('$p: choosing one app moves only that app to the second route', () {
        final rules = HybridAppSelection.withApp(p, const [], _tg, chosen: true, label: 'Telegram');
        expect(rules, hasLength(1));
        expect(rules.single.id, 'app:$_tg');
        expect(rules.single.kind, HybridRuleKind.app);
        expect(rules.single.tunnel, alt);
        expect(rules.single.enabled, isTrue);
        final policy = _policy(p, rules);
        expect(_engineRoute(policy, _tg), alt);
        expect(_engineRoute(policy, _ig), main, reason: 'unchosen stays on the main route');
        expect(_engineRoute(policy, _wa), main, reason: 'unchosen stays on the main route');
        expect(HybridAppSelection.routeOfApp(p, rules, _tg), alt);
        expect(HybridAppSelection.routeOfApp(p, rules, _ig), main);
      });

      test('$p: un-choosing puts the app back on the main route', () {
        var rules = HybridAppSelection.withChosen(p, const [], {_tg, _ig});
        rules = HybridAppSelection.withApp(p, rules, _tg, chosen: false);
        expect(HybridAppSelection.chosen(p, rules), {_ig});
        expect(_engineRoute(_policy(p, rules), _tg), main);
        expect(_engineRoute(_policy(p, rules), _ig), alt);
      });
    }

    test('the policy for a selection is deterministic (byte-identical)', () {
      final a = HybridAppSelection.withChosen(ProtocolId.torChain, const [], {_tg, _ig});
      final b = HybridAppSelection.withChosen(ProtocolId.torChain, const [], {_tg, _ig});
      expect(HybridRouting.policyJson(ProtocolId.torChain, a), HybridRouting.policyJson(ProtocolId.torChain, b));
    });

    test('website / IP rules are never touched by app operations', () {
      final dest = [
        _r('d1', HybridRuleKind.domain, 'google.com', 'warp'),
        _r('d2', HybridRuleKind.cidr, '1.1.1.0/24', 'psiphon'),
      ];
      const p = ProtocolId.psiphonChain;
      var rules = HybridAppSelection.withChosen(p, dest, {_tg, _wa});
      rules = HybridAppSelection.withApp(p, rules, _tg, chosen: false);
      rules = HybridAppSelection.clearChosen(p, rules);
      expect(HybridAppSelection.destinationRules(rules).map((r) => r.toJson()).toList(),
          dest.map((r) => r.toJson()).toList());
    });

    test('older-editor app rules: kept as they are, listed as legacy, retargeted only when chosen', () {
      const p = ProtocolId.psiphonChain; // main psiphon, second warp
      final old = [
        _r('x1', HybridRuleKind.app, _ig, 'psiphon'), // pinned to the MAIN route
        _r('x2', HybridRuleKind.app, _wa, 'warp', enabled: false), // switched off
        _r('x3', HybridRuleKind.app, _tg, 'warp'), // = chosen
      ];
      expect(HybridAppSelection.chosen(p, old), {_tg});
      expect(HybridAppSelection.legacyAppRules(p, old).map((r) => r.id), ['x1', 'x2']);
      // engine behaviour of the old rules is unchanged by reading them
      final policy = _policy(p, old);
      expect(_engineRoute(policy, _ig), 'psiphon');
      expect(_engineRoute(policy, _wa), 'psiphon'); // disabled → default
      expect(_engineRoute(policy, _tg), 'warp');

      // editing an unrelated package leaves the legacy rules byte-identical
      final next = HybridAppSelection.withChosen(p, old, {_tg, 'com.android.chrome'});
      expect(next.where((r) => r.id == 'x1' || r.id == 'x2').map((r) => r.toJson()).toList(),
          old.take(2).map((r) => r.toJson()).toList());

      // choosing the pinned app retargets ITS rule in place (same id/position)
      final chosenIg = HybridAppSelection.withApp(p, old, _ig, chosen: true);
      expect(chosenIg.first.id, 'x1');
      expect(chosenIg.first.tunnel, 'warp');
      expect(chosenIg.first.enabled, isTrue);
      expect(chosenIg.length, old.length);

      // clear keeps legacy rules
      expect(HybridAppSelection.clearChosen(p, old).map((r) => r.id), ['x1', 'x2']);
    });

    test('copy: the same apps, on the TARGET protocol\'s own second route', () {
      final from = HybridAppSelection.withChosen(ProtocolId.psiphonChain, const [], {_tg, _ig},
          labels: {_tg: 'Telegram'});
      final to = HybridAppSelection.copyChosen(
        from: ProtocolId.psiphonChain,
        fromRules: from,
        to: ProtocolId.torReverse,
        toRules: [_r('d', HybridRuleKind.domain, 'a.com', 'warp')],
      );
      expect(HybridAppSelection.chosen(ProtocolId.torReverse, to), {_tg, _ig});
      expect(to.where((r) => r.kind == HybridRuleKind.app).map((r) => r.tunnel).toSet(), {'tor'});
      expect(to.firstWhere((r) => r.value == _tg).label, 'Telegram');
      expect(to.where((r) => r.kind == HybridRuleKind.domain), hasLength(1));
    });
  });

  group('store: six independent selections', () {
    test('editing one protocol never changes another; switching loads its own set', () async {
      SharedPreferences.setMockInitialValues({});
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      store.selectedProtocol = ProtocolId.psiphonChain;
      for (final (i, p) in HybridAppSelection.profiles.indexed) {
        await store.setHybridRules(
            p, HybridAppSelection.withChosen(p, store.hybridRulesFor(p), {[_tg, _ig, _wa, 'a.b', 'c.d', 'e.f'][i]}));
      }
      final snapshot = {
        for (final p in HybridAppSelection.profiles) p: jsonEncode(store.hybridRulesFor(p).map((r) => r.toJson()).toList()),
      };
      // edit the INACTIVE torReverse only
      await store.setHybridRules(ProtocolId.torReverse,
          HybridAppSelection.withChosen(ProtocolId.torReverse, store.hybridRulesFor(ProtocolId.torReverse), {_tg, _ig}));
      for (final p in HybridAppSelection.profiles.where((p) => p != ProtocolId.torReverse)) {
        expect(jsonEncode(store.hybridRulesFor(p).map((r) => r.toJson()).toList()), snapshot[p], reason: '$p');
      }
      // configuring is not activating
      expect(store.selectedProtocol, ProtocolId.psiphonChain);

      // switching the active protocol: the engine document follows it
      for (final p in HybridAppSelection.profiles) {
        store.selectProtocol(p);
        final doc = _policy(store.selectedProtocol, store.hybridRulesFor(store.selectedProtocol));
        expect(doc['profile'], p.name);
        expect(HybridAppSelection.chosen(p, store.hybridRulesFor(p)),
            p == ProtocolId.torReverse ? {_tg, _ig} : {[_tg, _ig, _wa, 'a.b', 'c.d', 'e.f'][HybridAppSelection.profiles.indexOf(p)]});
      }
    });

    test('migration: an existing v1.1.0 blob restores unchanged and is read as picks', () async {
      // a blob as the OLD editor wrote it: random ids, a chosen app, a pin
      // to the main route, a disabled rule, and a domain rule.
      final legacy = {
        'psiphonChain': [
          {'id': 'm1x-0', 'kind': 'app', 'value': _tg, 'tunnel': 'warp', 'enabled': true, 'label': 'Telegram'},
          {'id': 'm1x-1', 'kind': 'app', 'value': _ig, 'tunnel': 'psiphon', 'enabled': true},
          {'id': 'm1x-2', 'kind': 'app', 'value': _wa, 'tunnel': 'warp', 'enabled': false},
          {'id': 'm1x-3', 'kind': 'domain', 'value': 'google.com', 'tunnel': 'warp', 'enabled': true},
        ],
        'torChain': [
          {'id': 't-0', 'kind': 'app', 'value': _wa, 'tunnel': 'warp', 'enabled': true},
        ],
      };
      final raw = jsonEncode(legacy);
      SharedPreferences.setMockInitialValues({SettingsKeys.hybridRules: raw});
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      final persistence = SettingsPersistence();
      await persistence.restore(store);
      expect(HybridAppSelection.chosen(ProtocolId.psiphonChain, store.hybridRulesFor(ProtocolId.psiphonChain)), {_tg});
      expect(HybridAppSelection.legacyAppRules(ProtocolId.psiphonChain, store.hybridRulesFor(ProtocolId.psiphonChain))
          .map((r) => r.id), ['m1x-1', 'm1x-2']);
      expect(HybridAppSelection.chosen(ProtocolId.torChain, store.hybridRulesFor(ProtocolId.torChain)), {_wa});
      expect(store.hybridRulesFor(ProtocolId.psiphonReverse), isEmpty);
      expect(store.hybridRulesFor(ProtocolId.torReverse), isEmpty);
      // nothing is rewritten: saving again yields the same document
      await persistence.save(store);
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(SettingsKeys.hybridRules)!), legacy);
      // the storage key is the unchanged v1.1.0 key
      expect(SettingsKeys.hybridRules, 'aethone.settings.hybridRules.v110');
    });
  });

  group('settings summary: counts kept apart, for the active protocol', () {
    // psiphonChain: 2 chosen apps, 1 legacy pin, 1 legacy switched-off app
    // rule, 2 website / IP rules (one switched off). torReverse: 3 chosen.
    Map<String, List<HybridRule>> mixed() => {
          'psiphonChain': [
            _r('app:$_tg', HybridRuleKind.app, _tg, 'warp'),
            _r('app:$_ig', HybridRuleKind.app, _ig, 'warp'),
            _r('pin', HybridRuleKind.app, _wa, 'psiphon'),
            _r('off', HybridRuleKind.app, 'a.b', 'warp', enabled: false),
            _r('d1', HybridRuleKind.domain, 'google.com', 'warp'),
            _r('d2', HybridRuleKind.cidr, '1.1.1.0/24', 'warp', enabled: false),
          ],
          'torReverse': [
            _r('app:$_tg', HybridRuleKind.app, _tg, 'tor'),
            _r('app:$_ig', HybridRuleKind.app, _ig, 'tor'),
            _r('app:$_wa', HybridRuleKind.app, _wa, 'tor'),
          ],
        };
    List<HybridRule> Function(ProtocolId) reader(Map<String, List<HybridRule>> m) =>
        (p) => m[p.name] ?? const [];

    test('active protocol: chosen apps, legacy rules and website/IP rules are separate counts', () {
      final sum = HybridAppSelection.summaryOf(ProtocolId.psiphonChain, reader(mixed()));
      expect(sum.active, ProtocolId.psiphonChain);
      expect(sum.chosen, 2, reason: 'only enabled app rules on the second route');
      expect(sum.legacy, 2, reason: 'the main-route pin and the switched-off app rule');
      expect(sum.destinations, 1, reason: 'switched-on website / IP rules only');
      // the old summary merged every enabled rule of EVERY protocol: 2+1+1+3 = 7
      final oldTotal = mixed().values.expand((l) => l).where((r) => r.enabled).length;
      expect(oldTotal, 7);
      expect(HybridUxStrings.forLocale('en').settingsSummary(sum),
          'Hybrid: 2 apps on route 2, 1 site/IP rules, 2 older rules');
    });

    test('another protocol\'s rules never leak into the active protocol\'s counts', () {
      final sum = HybridAppSelection.summaryOf(ProtocolId.torReverse, reader(mixed()));
      expect((sum.active, sum.chosen, sum.legacy, sum.destinations), (ProtocolId.torReverse, 3, 0, 0));
      expect(HybridUxStrings.forLocale('en').settingsSummary(sum),
          'Hybrid: 3 apps on route 2');
      // an active protocol with nothing of its own: no hybrid line at all
      final empty = HybridAppSelection.summaryOf(ProtocolId.torChain, reader(mixed()));
      expect(empty.isEmpty, isTrue);
      expect(HybridUxStrings.forLocale('en').settingsSummary(empty), isNull);
    });

    test('no hybrid protocol active: only "N protocols set up, not active"', () {
      final sum = HybridAppSelection.summaryOf(ProtocolId.masque, reader(mixed()));
      expect(sum.active, isNull);
      expect(sum.savedProfiles, 2);
      expect(HybridUxStrings.forLocale('en').settingsSummary(sum),
          'Hybrid: 2 protocols set up, not active');
      expect(HybridAppSelection.summaryOf(ProtocolId.masque, reader(const {})).isEmpty, isTrue);
    });

    test('every locale renders every part with its number', () {
      const sum = HybridSummary(active: ProtocolId.psiphonChain, chosen: 4, legacy: 6, destinations: 5);
      const saved = HybridSummary(active: null, savedProfiles: 3);
      for (final code in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final hx = HybridUxStrings.forLocale(code);
        final line = hx.settingsSummary(sum)!;
        expect(line, allOf(contains('4'), contains('5'), contains('6')), reason: code);
        expect(line, isNot(contains('{n}')), reason: code);
        expect(hx.settingsSummary(saved), allOf(contains('3'), isNot(contains('{n}'))), reason: code);
      }
    });

    for (final (selected, expected) in [
      (ProtocolId.psiphonChain, 'Hybrid: 2 apps on route 2, 1 site/IP rules, 2 older rules'),
      (ProtocolId.masque, 'Hybrid: 2 protocols set up, not active'),
    ]) {
      testWidgets('Settings main page shows it on the Routing row (${selected.name})', (tester) async {
        await _surface(tester);
        SharedPreferences.setMockInitialValues({});
        final store = ConnectionStore(engine: EngineNotWiredAdapter());
        store.selectedProtocol = selected;
        store.hybridRules = mixed();
        await tester.pumpWidget(_booth(SettingsScreen(store: store), locale: 'en'));
        await tester.pumpAndSettle();
        final row = find.byKey(const ValueKey('settings-cat-routing'));
        await tester.ensureVisible(row);
        final texts = tester
            .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
            .map((t) => t.data ?? '')
            .toList();
        expect(texts.where((t) => t.endsWith(expected)), hasLength(1), reason: '$texts');
        expect(texts.any((t) => t.contains('7 rules')), isFalse, reason: 'no merged total');
      });
    }
  });

  group('boundary: selection → routing document', () {
    Map<String, Object?> buildFixture() => {
          'comment': 'Generated by test/hybrid_routing_ux_test.dart (HR_WRITE_FIXTURE=1). '
              'For each hybrid protocol: the policy document HybridRouting.policyJson sends to the '
              'native engine for the UI selection {Telegram, Instagram}, and the route the UI shows '
              'for each app. Read by HybridAppSelectionBoundaryTest.kt.',
          'cases': [
            for (final p in HybridAppSelection.profiles)
              {
                'profile': p.name,
                'chosen': [_tg, _ig],
                'policy': _policy(p, HybridAppSelection.withChosen(p, const [], {_tg, _ig})),
                'expect': [
                  for (final pkg in [_tg, _ig, _wa, 'com.android.chrome'])
                    {
                      'owner': pkg,
                      'tunnel': HybridAppSelection.routeOfApp(
                          p, HybridAppSelection.withChosen(p, const [], {_tg, _ig}), pkg),
                      'endpoint': '127.0.0.1:${HybridRouting.profileOf(p)!.firstWhere((t) => t.id == HybridAppSelection.routeOfApp(p, HybridAppSelection.withChosen(p, const [], {_tg, _ig}), pkg)).port}',
                    },
                ],
              },
          ],
        };

    test('the pinned fixture equals what the UI selection produces (JVM test reads it)', () {
      final fixture = buildFixture();
      final file = File(_fixturePath);
      if (Platform.environment['HR_WRITE_FIXTURE'] == '1') {
        file.createSync(recursive: true);
        file.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(fixture)}\n');
      }
      expect(jsonDecode(file.readAsStringSync()), jsonDecode(jsonEncode(fixture)));
      for (final c in (fixture['cases'] as List).cast<Map<String, Object?>>()) {
        final p = ProtocolId.values.byName(c['profile'] as String);
        for (final e in (c['expect'] as List).cast<Map<String, Object?>>()) {
          final chosen = (c['chosen'] as List).contains(e['owner']);
          expect(e['tunnel'],
              chosen ? HybridAppSelection.secondRoute(p).id : HybridAppSelection.mainRoute(p).id);
          expect(_engineRoute(c['policy'] as Map<String, Object?>, e['owner'] as String), e['tunnel']);
        }
      }
    });

    test('the live update sends exactly that document to the native engine', () async {
      final sent = <Map<Object?, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('aethone/engine'), (call) async {
        if (call.method == 'hybridRoutingUpdate') {
          sent.add(call.arguments as Map<Object?, Object?>);
          return {'ok': true};
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('aethone/engine'), null));
      final adapter = PlatformEngineAdapter();
      for (final p in HybridAppSelection.profiles) {
        final rules = HybridAppSelection.withChosen(p, const [], {_tg, _ig});
        final r = await adapter.applyHybridRouting(p, rules);
        expect(r?['ok'], isTrue);
        expect(jsonDecode(sent.last['policy'] as String), _policy(p, rules));
      }
      expect(sent, hasLength(HybridAppSelection.profiles.length));
      expect(sent, hasLength(6), reason: 'v1.2: six hybrid profiles');
    });
  });

  group('UI', () {
    late AppCatalog savedCatalog;
    setUp(() {
      debugShowHybridRouting = true;
      savedCatalog = AppCatalog.instance;
      AppCatalog.instance = AppCatalog(channel: _Catalog(), batchDelay: Duration.zero);
      SharedPreferences.setMockInitialValues({});
    });
    tearDown(() {
      debugShowHybridRouting = false;
      AppCatalog.instance = savedCatalog;
    });

    testWidgets('routing page tile opens that protocol, even when it is not active', (tester) async {
      await _surface(tester);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      store.selectedProtocol = ProtocolId.masque;
      await tester.pumpWidget(_booth(RoutingSettingsPage(store: store), locale: 'en'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('hybrid-profile-torChain')));
      await tester.tap(find.byKey(const ValueKey('hybrid-profile-torChain')));
      await tester.pumpAndSettle();
      expect(find.byType(HybridRoutingPage), findsOneWidget);
      final badge = tester.widget<HxStatusBadge>(find.byKey(const ValueKey('hx-status-badge')));
      expect(badge.active, isFalse);
      expect(find.text(HybridUxStrings.forLocale('en').editingInactive('TOR OVER WARP')), findsOneWidget);
    });

    testWidgets('pick apps for an INACTIVE protocol: only that protocol changes, nothing is activated',
        (tester) async {
      await _surface(tester);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      store.selectedProtocol = ProtocolId.psiphonChain;
      store.hybridRules = {
        'psiphonChain': [_r('app:$_wa', HybridRuleKind.app, _wa, 'warp')],
      };
      await tester.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.torReverse), locale: 'en'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hx-none-chosen')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-add-apps')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-add-apps')));
      await tester.pumpAndSettle();
      // selected-first ordering does not apply yet (nothing chosen); pick one
      await tester.tap(find.byKey(const ValueKey('hybrid-pick-$_tg')));
      await tester.pump();
      // semantics: the row says it is chosen and where it goes
      expect(
        tester.getSemantics(find.byKey(const ValueKey('hybrid-pick-$_tg'))),
        matchesSemantics(
          isChecked: true,
          hasCheckedState: true,
          isButton: true,
          hasTapAction: true,
          label: HybridUxStrings.forLocale('en').semChosen('Telegram', 'Tor'),
        ),
      );
      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-picker-save')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-picker-save')));
      await tester.pumpAndSettle();

      final tr = store.hybridRulesFor(ProtocolId.torReverse);
      expect(tr.single.value, _tg);
      expect(tr.single.tunnel, 'tor'); // torReverse's second route
      expect(tr.single.label, 'Telegram');
      expect(store.hybridRulesFor(ProtocolId.psiphonChain).single.value, _wa, reason: 'active protocol untouched');
      expect(store.selectedProtocol, ProtocolId.psiphonChain, reason: 'configuring is not activating');
      expect(find.byKey(const ValueKey('hx-chosen-$_tg')), findsOneWidget);
    });

    testWidgets('switcher edits another protocol in place; remove / clear + undo / reset', (tester) async {
      await _surface(tester, height: 1400);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      store.selectedProtocol = ProtocolId.psiphonChain;
      store.hybridRules = {
        'psiphonChain': HybridAppSelection.withChosen(ProtocolId.psiphonChain, const [], {_tg, _ig}),
        'torChain': HybridAppSelection.withChosen(ProtocolId.torChain, const [], {_wa}),
      };
      await tester.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.psiphonChain), locale: 'en'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hx-chosen-$_tg')), findsOneWidget);
      expect(tester.widget<HxStatusBadge>(find.byKey(const ValueKey('hx-status-badge'))).active, isTrue);

      await tester.ensureVisible(find.byKey(const ValueKey('hybrid-switch-torChain')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hybrid-switch-torChain')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hx-chosen-$_wa')), findsOneWidget);
      expect(find.byKey(const ValueKey('hx-chosen-$_tg')), findsNothing);
      expect(tester.widget<HxStatusBadge>(find.byKey(const ValueKey('hx-status-badge'))).active, isFalse);

      // remove one app on torChain
      await tester.ensureVisible(find.byKey(const ValueKey('hx-remove-$_wa')));
      await tester.tap(find.byKey(const ValueKey('hx-remove-$_wa')));
      await tester.pumpAndSettle();
      expect(store.hybridRulesFor(ProtocolId.torChain), isEmpty);
      expect(HybridAppSelection.chosen(ProtocolId.psiphonChain, store.hybridRulesFor(ProtocolId.psiphonChain)),
          {_tg, _ig});

      // back to psiphonChain: clear, then undo
      await tester.ensureVisible(find.byKey(const ValueKey('hybrid-switch-psiphonChain')));
      await tester.tap(find.byKey(const ValueKey('hybrid-switch-psiphonChain')));
      await tester.pumpAndSettle();
      final before = store.hybridRulesFor(ProtocolId.psiphonChain).map((r) => r.toJson()).toList();
      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-clear-apps')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-clear-apps')));
      await tester.pumpAndSettle();
      expect(store.hybridRulesFor(ProtocolId.psiphonChain), isEmpty);
      await tester.tap(find.byKey(const ValueKey('hx-undo')));
      await tester.pumpAndSettle();
      expect(store.hybridRulesFor(ProtocolId.psiphonChain).map((r) => r.toJson()).toList(), before);

      // reset (confirm dialog) wipes only this protocol
      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-reset-profile')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-reset-profile')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hx-dialog-confirm')));
      await tester.pumpAndSettle();
      expect(store.hybridRulesFor(ProtocolId.psiphonChain), isEmpty);
    });

    testWidgets('copy the chosen apps of another protocol', (tester) async {
      await _surface(tester, height: 1400);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      store.hybridRules = {
        'psiphonChain': HybridAppSelection.withChosen(ProtocolId.psiphonChain, const [], {_tg, _ig}),
      };
      await tester.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.torReverse), locale: 'en'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-copy-from')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-copy-from')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hybrid-copy-src-psiphonChain')));
      await tester.pumpAndSettle();
      final tr = store.hybridRulesFor(ProtocolId.torReverse);
      expect(HybridAppSelection.chosen(ProtocolId.torReverse, tr), {_tg, _ig});
      expect(tr.map((r) => r.tunnel).toSet(), {'tor'});
      expect(HybridAppSelection.chosen(ProtocolId.psiphonChain, store.hybridRulesFor(ProtocolId.psiphonChain)),
          {_tg, _ig});
    });

    testWidgets('picker: filters, search, chosen first, unsaved changes ask before leaving', (tester) async {
      await _surface(tester);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      store.hybridRules = {
        'psiphonChain': HybridAppSelection.withChosen(ProtocolId.psiphonChain, const [], {_wa}),
      };
      await tester.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.psiphonChain), locale: 'en'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-add-apps')));
      await tester.tap(find.byKey(const ValueKey('action-hybrid-add-apps')));
      await tester.pumpAndSettle();

      // chosen first
      final rows = find.descendant(
          of: find.byKey(const ValueKey('hybrid-picker-list')),
          matching: find.byWidgetPredicate((w) => w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('hybrid-pick-')));
      expect((tester.widgetList(rows).first.key! as ValueKey<String>).value, 'hybrid-pick-$_wa');

      await tester.ensureVisible(find.byKey(const ValueKey('hybrid-filter-system')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hybrid-filter-system')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hybrid-pick-com.android.chrome')), findsOneWidget);
      expect(find.byKey(const ValueKey('hybrid-pick-$_tg')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('hybrid-filter-chosen')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hybrid-filter-chosen')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hybrid-pick-$_wa')), findsOneWidget);
      expect(find.byKey(const ValueKey('hybrid-pick-com.android.chrome')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('hybrid-filter-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hybrid-filter-all')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('hybrid-app-search')), 'insta');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hybrid-pick-$_ig')), findsOneWidget);
      expect(find.byKey(const ValueKey('hybrid-pick-$_wa')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('hybrid-app-search')), 'zzz');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hybrid-picker-empty')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('hybrid-app-search')), '');
      await tester.pumpAndSettle();

      // change something, then go back: asked; keep editing; discard
      await tester.tap(find.byKey(const ValueKey('hybrid-pick-$_ig')));
      await tester.pumpAndSettle();
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.maybePop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hx-dialog-confirm')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hx-dialog-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(HybridRoutingPage), findsOneWidget);
      // discarded: unchanged
      expect(HybridAppSelection.chosen(ProtocolId.psiphonChain, store.hybridRulesFor(ProtocolId.psiphonChain)), {_wa});
    });

    testWidgets('legacy app rules are listed and removable, and never silently rewritten', (tester) async {
      await _surface(tester, height: 1400);
      final store = ConnectionStore(engine: EngineNotWiredAdapter());
      store.hybridRules = {
        'psiphonChain': [
          _r('old1', HybridRuleKind.app, _ig, 'psiphon'),
          _r('old2', HybridRuleKind.app, _wa, 'warp', enabled: false),
        ],
      };
      await tester.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.psiphonChain), locale: 'en'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hx-legacy-old1')), findsOneWidget);
      expect(find.byKey(const ValueKey('hx-legacy-old2')), findsOneWidget);
      expect(store.hybridRulesFor(ProtocolId.psiphonChain).map((r) => r.id), ['old1', 'old2']);
      await tester.ensureVisible(find.byKey(const ValueKey('hx-legacy-remove-old1')));
      await tester.tap(find.byKey(const ValueKey('hx-legacy-remove-old1')));
      await tester.pumpAndSettle();
      expect(store.hybridRulesFor(ProtocolId.psiphonChain).map((r) => r.id), ['old2']);
    });

    for (final locale in ['fa', 'en', 'ru', 'zh', 'tk']) {
      for (final width in [320.0, 402.0, 800.0]) {
        testWidgets('renders without overflow: $locale @ ${width.toInt()} dp', (tester) async {
          await _surface(tester, width: width, height: 2600);
          final store = ConnectionStore(engine: EngineNotWiredAdapter());
          store.selectedProtocol = ProtocolId.torReverse;
          store.hybridRules = {
            'torReverse': [
              ...HybridAppSelection.withChosen(ProtocolId.torReverse, const [], {_tg, _ig, _wa, 'a.b.c', 'd.e.f'}),
              _r('old', HybridRuleKind.app, 'x.y', 'warp'),
              _r('d', HybridRuleKind.domain, 'example.com', 'tor'),
            ],
          };
          await tester.pumpWidget(_booth(RoutingSettingsPage(store: store), locale: locale));
          await tester.pumpAndSettle();
          await tester.pumpWidget(_booth(HybridRoutingPage(store: store, profile: ProtocolId.torReverse), locale: locale));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.byKey(const ValueKey('action-hybrid-add-apps')));
          await tester.tap(find.byKey(const ValueKey('action-hybrid-add-apps')));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('hybrid-picker-list')), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('strings', () {
    test('every locale has every key (fa/en/ru/zh/tk)', () {
      final t = HybridUxStrings.table;
      expect(t.keys.toSet(), {'fa', 'en', 'ru', 'zh', 'tk'});
      final en = t['en']!.keys.toSet();
      for (final e in t.entries) {
        final keys = e.value.keys.toSet()..remove('_rtl');
        expect(keys, en, reason: e.key);
        for (final v in e.value.values) {
          expect(v.trim(), isNotEmpty, reason: e.key);
        }
      }
    });

    test('placeholders survive in every locale', () {
      for (final code in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final hx = HybridUxStrings.forLocale(code);
        expect(hx.explain('MAIN', 'ALT'), allOf(contains('MAIN'), contains('ALT')), reason: code);
        expect(hx.pickerHint('MAIN', 'ALT'), allOf(contains('MAIN'), contains('ALT')), reason: code);
        expect(hx.chosenCount(7), contains('7'), reason: code);
        expect(hx.chosenCount(0), isNot(contains('{n}')), reason: code);
        expect(hx.editingInactive('NAME'), contains('NAME'), reason: code);
      }
      // unmapped locale → English; no locale → Persian (AppStrings' rule)
      expect(HybridUxStrings.forLocale('de').active, HybridUxStrings.forLocale('en').active);
      expect(HybridUxStrings.forLocale(null).active, HybridUxStrings.forLocale('fa').active);
    });
  });
}
