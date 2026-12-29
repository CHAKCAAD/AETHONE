// Port plan 2 (Fox M4.3) — the runtime half: what the adapter passes for a
// stored port, the session notice, the Pro registry reset, and the visible
// notice + one-tap fix on the Tor page. The pure migration matrix is
// test/port_plan_migration_test.dart.
//
// Fox and Tor must never both bind 1824: a Tor HTTP front stored on 1824
// (legacy default or a user choice) is KEPT in settings but never handed to
// the core (`--tor-http` withheld), with a log line and an on-page notice.
import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_pro_settings.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/features/settings/core_pro_registry.dart';
import 'package:aethone/features/settings/psiphon_page.dart';
import 'package:aethone/features/settings/tor_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

CoreSettings _core(Map<String, dynamic> pro) {
  final base = CoreProSettings().toJson()..remove('torHttpPortOrigin');
  return CoreSettings()..pro = CoreProSettings.fromJson({...base, ...pro});
}

List<String> _pro(CoreSettings c, ProtocolId leg, [ProtocolId? overlay]) =>
    AetherArguments.proArgs(c, leg, overlay);

bool _has(List<String> a, String flag, [String? value]) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != flag) continue;
    if (value == null) return true;
    if (i + 1 < a.length && a[i + 1] == value) return true;
  }
  return false;
}

const _torOverlays = [
  ProtocolId.torChain,
  ProtocolId.torOnly,
  ProtocolId.torReverse,
];

Widget _booth(Widget child, String locale) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: AethoneApp.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );

void main() {
  group('Tor + Fox with 1824 stored: never both on 1824', () {
    test('legacy 1824 (unknown provenance), front ON: --tor-http withheld, '
        'notice names Fox, setting kept', () {
      final c = _core({'torHttp': true, 'torHttpPort': 1824});
      expect(c.pro.torHttpPort, 1824);
      expect(c.pro.torHttpPortOrigin, TorHttpPortOrigin.legacy);
      for (final ov in _torOverlays) {
        final a = _pro(c, ProtocolId.masque, ov);
        expect(_has(a, '--tor-http'), isFalse, reason: '$ov');
        expect(a.join(' '), isNot(contains(':1824')), reason: '$ov');
        final n = AetherArguments.proPortNotices(c, ov);
        expect(n, hasLength(1), reason: '$ov');
        expect(n.single, contains('tor-http front NOT started'));
        expect(n.single, contains('127.0.0.1:1824'));
        expect(n.single, contains('Fox'));
        expect(n.single, contains('origin legacy'));
      }
      // the full argument list too (what coreStart receives)
      final full = AetherArguments.build(
        protocol: ProtocolId.masque,
        chain: ProtocolId.torChain,
        core: c,
        filesDir: '/f',
        nativeLibraryDir: '/l',
      );
      expect(full, isNot(contains('--tor-http')));
      expect(full.join(' '), isNot(contains('127.0.0.1:1824')));
      // and nothing was rewritten behind the user's back
      expect(c.pro.toJson()['torHttpPort'], 1824);
    });

    test('user-chosen 1824: same runtime refusal, origin user', () {
      final c = _core(
          {'torHttp': true, 'torHttpPort': 1824, 'torHttpPortOrigin': 'user'});
      expect(_has(_pro(c, ProtocolId.masque, ProtocolId.torOnly), '--tor-http'),
          isFalse);
      expect(AetherArguments.proPortNotices(c, ProtocolId.torOnly).single,
          contains('origin user'));
    });

    test('front OFF or not a Tor session: no notice, nothing passed', () {
      final off = _core({'torHttp': false, 'torHttpPort': 1824});
      expect(AetherArguments.proPortNotices(off, ProtocolId.torChain), isEmpty);
      final on = _core({'torHttp': true, 'torHttpPort': 1824});
      expect(AetherArguments.proPortNotices(on, null), isEmpty);
      expect(AetherArguments.proPortNotices(on, ProtocolId.psiphonOnly), isEmpty);
    });

    test('fresh default 1826 and a custom port are passed; no notice', () {
      final fresh = CoreSettings()..pro.torHttp = true;
      expect(_has(_pro(fresh, ProtocolId.masque, ProtocolId.torChain),
          '--tor-http', '127.0.0.1:1826'), isTrue);
      expect(AetherArguments.proPortNotices(fresh, ProtocolId.torChain), isEmpty);
      final custom = _core({'torHttp': true, 'torHttpPort': 5000});
      expect(_has(_pro(custom, ProtocolId.masque, ProtocolId.torOnly),
          '--tor-http', '127.0.0.1:5000'), isTrue);
    });

    test('the one-tap fix moves the front to 1826 and it is passed again', () {
      final c = _core({'torHttp': true, 'torHttpPort': 1824});
      c.pro.useDefaultTorHttpPort();
      expect(_has(_pro(c, ProtocolId.masque, ProtocolId.torChain),
          '--tor-http', '127.0.0.1:1826'), isTrue);
      expect(AetherArguments.proPortNotices(c, ProtocolId.torChain), isEmpty);
    });

    test('Psiphon front / HTTP proxy on 1824: withheld too (Fox reserved)', () {
      final c = _core({'psiphonHttp': true, 'psiphonHttpPort': 1824});
      expect(_has(_pro(c, ProtocolId.wireguard, ProtocolId.psiphonOnly),
          '--psiphon-http'), isFalse);
      expect(AetherArguments.proPortNotices(c, ProtocolId.psiphonOnly).single,
          contains('psiphon-http front NOT started'));
      final h = _core({'httpProxy': true, 'httpProxyPort': 1824});
      expect(_has(_pro(h, ProtocolId.masque), '--http-proxy'), isFalse);
      expect(h.pro.httpProxyPort, 1824, reason: 'kept, not rewritten');
    });

    test('HTTP proxy 1823 + Fox 1824 coexist: 1823 still passed', () {
      final h = _core({'httpProxy': true});
      expect(h.pro.httpProxyPort, 1823);
      expect(_has(_pro(h, ProtocolId.masque), '--http-proxy', '127.0.0.1:1823'),
          isTrue);
      final both = _core({'httpProxy': true, 'torHttp': true});
      final a = _pro(both, ProtocolId.masque, ProtocolId.torChain);
      expect(_has(a, '--http-proxy', '127.0.0.1:1823'), isTrue);
      expect(_has(a, '--tor-http', '127.0.0.1:1826'), isTrue);
    });
  });

  group('Pro registry (changed / reset)', () {
    test('a legacy 1824 counts as changed; reset restores 1826 + origin default',
        () {
      final spec = proSpec('tor-http');
      expect(spec.paths, contains('pro.torHttpPortOrigin'));
      expect(proChanged(spec, CoreSettings()), isFalse);
      final c = _core({'torHttp': true, 'torHttpPort': 1824});
      expect(proChanged(spec, c), isTrue);
      final r = proReset(c, [spec]);
      expect(r.pro.torHttpPort, 1826);
      expect(r.pro.torHttpPortOrigin, TorHttpPortOrigin.appDefault);
      expect(r.pro.torHttp, isFalse);
      expect(proChanged(spec, r), isFalse);
    });
  });

  for (final locale in ['en', 'fa']) {
    testWidgets('$locale: the Tor page names the Fox conflict and fixes it '
        'only on a tap', (t) async {
      t.view.physicalSize = const Size(320 * 2, 4200 * 2);
      t.view.devicePixelRatio = 2.0;
      addTearDown(t.view.reset);
      final store = ConnectionStore(engine: EngineNotWiredAdapter())
        ..selectedProtocol = ProtocolId.torChain;
      store.coreSettings = _core({'torHttp': true, 'torHttpPort': 1824});
      await t.pumpWidget(_booth(TorSettingsPage(store: store), locale));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final s = AppStrings.forLocale(locale);
      final err = find.byKey(const ValueKey('tor-http-port-error'));
      await t.ensureVisible(err);
      expect(err, findsOneWidget);
      expect((t.widget(err) as Text).data, contains(s.pro('errPortFox')));
      // rendering the page changed nothing
      expect(store.coreSettings.pro.torHttpPort, 1824);
      expect(store.coreSettings.pro.torHttpPortOrigin, TorHttpPortOrigin.legacy);
      final fix = find.byKey(const ValueKey('tor-http-port-use-default'));
      await t.ensureVisible(fix);
      await t.pumpAndSettle();
      expect(find.text(s.proN('useDefaultPort', 1826)), findsOneWidget);
      await t.tap(fix);
      await t.pumpAndSettle();
      expect(store.coreSettings.pro.torHttpPort, 1826);
      expect(store.coreSettings.pro.torHttpPortOrigin, TorHttpPortOrigin.appDefault);
      expect(find.byKey(const ValueKey('tor-http-port-error')), findsNothing);
      expect(find.byKey(const ValueKey('tor-http-port-use-default')), findsNothing);
      // typing a port marks it user-chosen
      final field = find.byKey(const ValueKey('field-tor-http-port'));
      await t.ensureVisible(field);
      await t.enterText(field, '5000');
      await t.pumpAndSettle();
      expect(store.coreSettings.pro.torHttpPort, 5000);
      expect(store.coreSettings.pro.torHttpPortOrigin, TorHttpPortOrigin.user);
    });
  }

  testWidgets('Psiphon page: a 1824 front shows the Fox notice', (t) async {
    t.view.physicalSize = const Size(320 * 2, 4200 * 2);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    final store = ConnectionStore(engine: EngineNotWiredAdapter())
      ..selectedProtocol = ProtocolId.psiphonOnly;
    store.coreSettings = _core({'psiphonHttp': true, 'psiphonHttpPort': 1824});
    await t.pumpWidget(_booth(PsiphonSettingsPage(store: store), 'en'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final err = find.byKey(const ValueKey('psiphon-http-port-error'));
    await t.ensureVisible(err);
    expect(err, findsOneWidget);
    expect(store.coreSettings.pro.psiphonHttpPort, 1824);
    final fix = find.byKey(const ValueKey('psiphon-http-port-use-default'));
    await t.ensureVisible(fix);
    await t.pumpAndSettle();
    await t.tap(fix);
    await t.pumpAndSettle();
    expect(store.coreSettings.pro.psiphonHttpPort, 1825);
  });
}
