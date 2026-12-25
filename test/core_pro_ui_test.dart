/// Pro mode — widget tests: the hub (summary, search, category badges,
/// reset-all with confirm + undo, command preview masking), every category
/// page in fa (RTL) and en (LTR) at the 320 dp floor with no overflow and
/// only glyphs IRANYekanX carries, the controls committing to the store,
/// inline validation, scope notes, section reset, and the l10n key parity.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_pro_settings.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/features/settings/core_page.dart';
import 'package:aethone/features/settings/core_pro_pages.dart';
import 'package:aethone/features/settings/core_pro_registry.dart';
import 'package:aethone/features/settings/psiphon_page.dart';
import 'package:aethone/features/settings/tor_page.dart';
import 'package:aethone/features/settings/hybrid_route_widgets.dart'
    show hxGlyphsMissingFromFont;
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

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

Future<void> _surface(WidgetTester t, {double width = 402, double height = 2400}) async {
  t.view.physicalSize = Size(width * 2, height * 2);
  t.view.devicePixelRatio = 2.0;
  addTearDown(t.view.reset);
}

ConnectionStore _store() => ConnectionStore(engine: EngineNotWiredAdapter());

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

// ---- the font's character map (TrueType cmap formats 4 + 12) ----
Set<int> _cmap(String path) {
  final b = ByteData.sublistView(File(path).readAsBytesSync());
  final numTables = b.getUint16(4);
  int? cmap;
  for (var i = 0; i < numTables; i++) {
    final rec = 12 + 16 * i;
    final tag = String.fromCharCodes([for (var j = 0; j < 4; j++) b.getUint8(rec + j)]);
    if (tag == 'cmap') cmap = b.getUint32(rec + 8);
  }
  final out = <int>{};
  final n = b.getUint16(cmap! + 2);
  for (var i = 0; i < n; i++) {
    final sub = cmap + b.getUint32(cmap + 4 + 8 * i + 4);
    final format = b.getUint16(sub);
    if (format == 4) {
      final segX2 = b.getUint16(sub + 6);
      final ends = sub + 14;
      final starts = ends + segX2 + 2;
      final deltas = starts + segX2;
      final ranges = deltas + segX2;
      for (var k = 0; k < segX2 ~/ 2; k++) {
        final end = b.getUint16(ends + 2 * k);
        final start = b.getUint16(starts + 2 * k);
        final delta = b.getInt16(deltas + 2 * k);
        final rangeOff = b.getUint16(ranges + 2 * k);
        for (var c = start; c <= end && c != 0xFFFF; c++) {
          int glyph;
          if (rangeOff == 0) {
            glyph = (c + delta) & 0xFFFF;
          } else {
            final at = ranges + 2 * k + rangeOff + 2 * (c - start);
            glyph = b.getUint16(at);
            if (glyph != 0) glyph = (glyph + delta) & 0xFFFF;
          }
          if (glyph != 0) out.add(c);
        }
      }
    } else if (format == 12) {
      final groups = b.getUint32(sub + 12);
      for (var g = 0; g < groups; g++) {
        final at = sub + 16 + 12 * g;
        for (var c = b.getUint32(at); c <= b.getUint32(at + 4); c++) {
          out.add(c);
        }
      }
    }
  }
  return out;
}

bool _invisible(int c) =>
    (c >= 0x200B && c <= 0x200F) ||
    (c >= 0x202A && c <= 0x202E) ||
    (c >= 0x2066 && c <= 0x2069) ||
    c == 0xFEFF ||
    c == 0xFFFC ||
    c == 0x0A;

Map<String, String> _missingGlyphs(WidgetTester t, Set<int> font, {Finder? within}) {
  final out = <String, String>{};
  final texts = within == null
      ? find.byType(RichText)
      : find.descendant(of: within, matching: find.byType(RichText));
  for (final e in texts.evaluate()) {
    final text = (e.widget as RichText).text.toPlainText(includeSemanticsLabels: false);
    for (final c in text.runes) {
      // Private-use code points are icon-font glyphs (MaterialIcons).
      if (c >= 0xE000 && c <= 0xF8FF) continue;
      if (_invisible(c) || font.contains(c)) continue;
      out['U+${c.toRadixString(16)}'] = text;
    }
  }
  return out;
}

void main() {
  final font = _cmap('design/fonts/IRANYekanX-Regular.ttf');

  group('l10n', () {
    test('every Pro key resolves in all five locales', () {
      for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final s = AppStrings.forLocale(l);
        for (final k in kProStringKeys) {
          expect(s.pro(k), isNotEmpty, reason: '$l $k');
        }
      }
    });

    test('fa + en Pro strings, flags and preset values draw only glyphs the '
        'font carries (no arrows, middle dots or dashes)', () {
      for (final l in ['fa', 'en']) {
        final s = AppStrings.forLocale(l);
        for (final k in kProStringKeys) {
          for (final c in s.pro(k).runes) {
            expect(_invisible(c) || font.contains(c), isTrue,
                reason: '$l $k U+${c.toRadixString(16)}');
          }
        }
      }
      for (final spec in kProSpecs) {
        for (final c in spec.flag.runes) {
          expect(font.contains(c), isTrue, reason: '${spec.flag} $c');
        }
      }
      for (final (flags, _) in kProManaged) {
        for (final c in flags.runes) {
          expect(font.contains(c), isTrue, reason: flags);
        }
      }
      for (final g in hxGlyphsMissingFromFont) {
        for (final l in ['fa', 'en', 'ru', 'tk']) {
          final s = AppStrings.forLocale(l);
          for (final k in kProStringKeys) {
            expect(s.pro(k).contains(g), isFalse, reason: '$l $k $g');
          }
        }
      }
    });

    test('every registry spec has its title (and description) in every '
        'locale', () {
      for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
        final s = AppStrings.forLocale(l);
        for (final spec in kProSpecs) {
          expect(spec.title(s), isNotEmpty, reason: '$l ${spec.id}');
          spec.desc?.call(s);
        }
        for (final info in kProCats.values) {
          s.pro(info.titleKey);
          s.pro(info.descKey);
        }
      }
    });
  });

  group('registry', () {
    test('changed count, reset and search', () {
      final c = CoreSettings();
      expect(proChangedCount(c), 0);
      c.pro
        ..startupSecs = 45
        ..opener = MasqueOpener.stun;
      c.logLevel = CoreLogLevel.debug;
      expect(proChangedCount(c), 3);
      expect(proCatChangedCount(c, ProCat.masque), 2);
      expect(proCatChangedCount(c, ProCat.diag), 1);
      final r = proReset(c, proSpecsOf(ProCat.masque));
      expect(r.pro.startupSecs, 30);
      expect(r.pro.opener, MasqueOpener.auto);
      expect(r.logLevel, CoreLogLevel.debug); // other sections untouched
      expect(proChangedCount(proReset(c, kProSpecs)), 0);
      // The simple view is never touched by a Pro reset.
      final simple = CoreSettings()
        ..masqueSnis = ['grok.com']
        ..h2Transport = true
        ..pro.insecure = true;
      final back = proReset(simple, kProSpecs);
      expect(back.masqueSnis, ['grok.com']);
      expect(back.h2Transport, isTrue);
      expect(back.pro.insecure, isFalse);

      final en = AppStrings.forLocale('en');
      expect(proSearch(en, 'opener').map((p) => p.id), contains('opener'));
      expect(proSearch(en, '--startup').map((p) => p.id), ['startup-secs']);
      expect(proSearch(en, 'zzzz'), isEmpty);
      final fa = AppStrings.forLocale('fa');
      expect(proSearch(fa, 'گول').isNotEmpty, isTrue);
    });

    test('the scope context follows the selection the adapter runs', () {
      final store = _store()..selectedProtocol = ProtocolId.gool;
      var ctx = ProContext.of(store);
      expect(ctx.active(ProScope.gool), isTrue);
      expect(ctx.active(ProScope.goolClassic), isFalse);
      // S3.11 item 4 — HTTP/2 is the default; HTTP/3 is the user's switch
      expect(ctx.active(ProScope.h2), isTrue);
      store.updateCore((c) => c.h2Transport = false);
      ctx = ProContext.of(store);
      expect(ctx.active(ProScope.h3), isTrue);
      store.updateCore((c) => c.h2Transport = true);
      ctx = ProContext.of(store);
      expect(ctx.active(ProScope.h2), isTrue);
      store.selectedProtocol = ProtocolId.torOnly;
      ctx = ProContext.of(store);
      expect(ctx.active(ProScope.warp), isFalse);
      expect(ctx.active(ProScope.any), isTrue);
      store.selectedProtocol = ProtocolId.lantern;
      expect(ProContext.of(store).aether, isFalse);
    });

    test('the command preview masks secrets and shows the env', () {
      final store = _store();
      store.updateCore((c) {
        c.upstreamProxy = 'socks5://user:pw@10.0.0.2:1080';
        c.pro
          ..ztTeam = 'acme'
          ..ztAccessId = 'id'
          ..ztAccessSecret = 'TOPSECRET'
          ..maxClients = 1024;
      });
      final p = proCommandPreview(store)!;
      final joined = p.args.join(' ');
      expect(joined, contains('--access-secret ****'));
      expect(joined, isNot(contains('TOPSECRET')));
      expect(joined, contains('socks5://****@10.0.0.2:1080'));
      expect(p.env, {'AETHER_MAX_CLIENTS': '1024'});
      store.selectedProtocol = ProtocolId.lantern;
      expect(proCommandPreview(store), isNull);
    });

    test('a wheel pick takes the NAT64 choice back from Pro mode', () {
      final store = _store();
      store.updateCore((c) => c.pro.nat64Mode = Nat64ProMode.off);
      store.setNat64ExitCode('gb');
      expect(store.coreSettings.nat64Exit, Nat64Exit.gb);
      expect(store.coreSettings.pro.nat64Mode, Nat64ProMode.follow);
      // Same pick again while overridden still returns to follow.
      store.updateCore((c) => c.pro.nat64Mode = Nat64ProMode.countries);
      store.setNat64ExitCode('gb');
      expect(store.coreSettings.pro.nat64Mode, Nat64ProMode.follow);
    });
  });

  for (final locale in ['fa', 'en']) {
    final rtl = locale == 'fa';
    group('$locale (${rtl ? 'RTL' : 'LTR'})', () {
      testWidgets('hub: summary, badges, search, reset-all + undo',
          (t) async {
        await _surface(t, height: 3200);
        final store = _store()..updateCore((c) => c.expertRevealed = true);
        await t.pumpWidget(_booth(CoreSettingsPage(store: store), locale));
        await t.pumpAndSettle();
        final s = AppStrings.forLocale(locale);

        expect(find.byKey(const ValueKey('pro-hub')), findsOneWidget);
        expect(find.text(s.pro('summaryDefault')), findsOneWidget);
        expect(find.byKey(const ValueKey('pro-badge-masque')), findsOneWidget);

        store.updateCore((c) {
          c.pro
            ..startupSecs = 45
            ..wgKeepalive = 9;
        });
        await t.pumpAndSettle();
        expect(find.text(s.proN('summaryChanged', 2)), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('pro-badge-masque')),
            matching: find.text('1'),
          ),
          findsOneWidget,
        );

        // Search narrows to the matching settings and opens their page.
        final search = find.byKey(const ValueKey('field-pro-search'));
        await t.ensureVisible(search);
        await t.enterText(search, '--opener');
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('pro-result-opener')), findsOneWidget);
        expect(find.byKey(const ValueKey('nav-pro-net')), findsNothing);
        await _tap(t, 'pro-result-opener');
        expect(find.byType(ProCategoryPage), findsOneWidget);
        expect(find.byKey(const ValueKey('pill-opener-STUN')), findsOneWidget);
        t.state<NavigatorState>(find.byType(Navigator)).pop();
        await t.pumpAndSettle();
        await t.enterText(search, 'qqqqqq');
        await t.pumpAndSettle();
        expect(find.text(s.pro('searchNone')), findsOneWidget);
        await _tap(t, 'pro-search-clear');
        expect(find.byKey(const ValueKey('nav-pro-net')), findsOneWidget);

        // Reset all: confirm, everything back, undo restores.
        await _tap(t, 'action-pro-reset-all');
        expect(find.byKey(const ValueKey('pro-confirm-yes')), findsOneWidget);
        await _tap(t, 'pro-confirm-no');
        expect(store.coreSettings.pro.startupSecs, 45);
        await _tap(t, 'action-pro-reset-all');
        await _tap(t, 'pro-confirm-yes');
        expect(store.coreSettings.pro.startupSecs, 30);
        expect(store.coreSettings.expertRevealed, isTrue);
        expect(find.text(s.pro('summaryDefault')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('pro-undo')));
        await t.pumpAndSettle();
        expect(store.coreSettings.pro.startupSecs, 45);
        expect(store.coreSettings.pro.wgKeepalive, 9);
        // The hub itself (the simple view above it is not Pro's to change).
        expect(
          _missingGlyphs(t, font, within: find.byKey(const ValueKey('pro-hub'))),
          isEmpty,
        );
      });

      testWidgets('hub: command preview + managed page (no elsewhere links)',
          (t) async {
        await _surface(t, height: 3400);
        final store = _store()..updateCore((c) => c.expertRevealed = true);
        store.updateCore((c) => c.pro.ztTeam = 'acme');
        await t.pumpWidget(_booth(CoreSettingsPage(store: store), locale));
        await t.pumpAndSettle();
        final args = t.widget<SelectableText>(
            find.byKey(const ValueKey('pro-preview-args')));
        expect(args.data, contains('--team acme'));
        expect(args.data, startsWith('aether --bind 127.0.0.1:1819'));
        for (final k in const ['nav-pro-go-sni', 'nav-pro-go-routing',
            'nav-pro-go-tor', 'nav-pro-go-psiphon']) {
          expect(find.byKey(ValueKey(k), skipOffstage: false), findsNothing);
        }
        await _tap(t, 'nav-pro-managed');
        expect(find.byType(ProManagedPage), findsOneWidget);
        expect(find.text('--dns'), findsOneWidget);
        expect(find.text('--access-email'), findsOneWidget);
        expect(_missingGlyphs(t, font), isEmpty);
      });

      for (final width in [402.0, 320.0]) {
        for (final cat in kProCats.keys) {
          testWidgets('${cat.name} page renders at ${width.toInt()} dp, '
              '${rtl ? 'rtl' : 'ltr'}, no missing glyph', (t) async {
            await _surface(t, width: width, height: 4200);
            final store = _store();
            // Non-default values so the conditional rows render too.
            store.updateCore((c) {
              c.pro
                ..httpProxy = true
                ..nat64Mode = Nat64ProMode.countries
                ..ztTeam = 'acme'
                ..stats = true
                ..insecure = true
                ..wgPeer = 'nope'; // an inline error
              c.echMode = EchMode.manual;
            });
            await t.pumpWidget(_booth(
              cat == ProCat.tlsLab
                  ? ProTlsLabPage(store: store)
                  : ProCategoryPage(store: store, cat: cat),
              locale,
            ));
            await t.pumpAndSettle();
            expect(t.takeException(), isNull);
            for (final spec in proSpecsOf(cat)) {
              if (spec.id == 'stats') continue; // two rows share the spec
              expect(
                find.byKey(ValueKey('pro-item-${spec.id}'),
                    skipOffstage: false),
                findsWidgets,
                reason: spec.id,
              );
            }
            // Content direction follows the locale.
            final item = find.byKey(
              ValueKey('pro-item-${proSpecsOf(cat).first.id}'),
              skipOffstage: false,
            );
            final dir = Directionality.of(t.element(item.first));
            expect(dir, rtl ? TextDirection.rtl : TextDirection.ltr);
            expect(_missingGlyphs(t, font), isEmpty);
          });
        }
      }

      testWidgets('controls commit, validate, show scope notes and reset',
          (t) async {
        await _surface(t, height: 4200);
        // MASQUE over HTTP/3 (the user's choice: S3.11 made HTTP/2 the
        // default, and the opener is an HTTP/3 flag)
        final store = _store()..updateCore((c) => c.h2Transport = false);
        final s = AppStrings.forLocale(locale);

        // Network: the HTTP proxy toggle + an invalid endpoint error.
        await t.pumpWidget(_booth(ProCategoryPage(store: store, cat: ProCat.net), locale));
        await t.pumpAndSettle();
        await _tap(t, 'toggle-http-proxy');
        expect(store.coreSettings.pro.httpProxy, isTrue);
        expect(find.text(s.pro('httpProxyShield')), findsOneWidget);
        final wg = find.byKey(const ValueKey('field-wg-peer'));
        await t.ensureVisible(wg);
        await t.enterText(wg, '1.2.3.4');
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('pro-error-wg-peer')), findsOneWidget);
        // WireGuard-only setting on MASQUE: the scope note says so.
        expect(find.textContaining(s.pro('notActiveNow')), findsWidgets);
        await t.enterText(wg, '162.159.192.1:2408');
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('pro-error-wg-peer')), findsNothing);
        // Section reset (+ undo).
        await _tap(t, 'action-pro-reset-section');
        expect(store.coreSettings.pro.httpProxy, isFalse);
        expect(store.coreSettings.pro.wgPeer, '');
        // The field shows the reset value at once.
        expect(t.widget<TextField>(wg).controller!.text, '');
        await t.tap(find.byKey(const ValueKey('pro-undo')));
        await t.pumpAndSettle();
        expect(store.coreSettings.pro.wgPeer, '162.159.192.1:2408');

        // MASQUE: a stepper by its step, the opener pills.
        await t.pumpWidget(_booth(ProCategoryPage(store: store, cat: ProCat.masque), locale));
        await t.pumpAndSettle();
        await _tap(t, 'step-plus-startup-secs');
        expect(store.coreSettings.pro.startupSecs, 35);
        await _tap(t, 'step-minus-reconnect-secs');
        expect(store.coreSettings.pro.reconnectSecs, 1);
        await _tap(t, 'step-minus-reconnect-secs'); // at the floor
        expect(store.coreSettings.pro.reconnectSecs, 1);
        await _tap(t, 'pill-opener-QUIC v2');
        expect(store.coreSettings.pro.opener, MasqueOpener.quicV2);
        expect(
          AetherArguments.build(
            protocol: ProtocolId.masque,
            core: store.coreSettings,
            filesDir: '/f',
            nativeLibraryDir: '/l',
          ),
          containsAllInOrder(['--opener', 'quic-v2', '--startup-secs', '35']),
        );

        // Hops: the NAT64 block is gone (2026-12-21 — the main page owns
        // the wheel and the own-prefix field).
        await t.pumpWidget(_booth(ProCategoryPage(store: store, cat: ProCat.hops), locale));
        await t.pumpAndSettle();
        expect(find.byKey(ValueKey('pill-nat64-${s.pro('nat64Countries')}'),
            skipOffstage: false), findsNothing);

        // TLS: --insecure shows its danger note.
        await t.pumpWidget(_booth(ProCategoryPage(store: store, cat: ProCat.tls), locale));
        await t.pumpAndSettle();
        await _tap(t, 'toggle-insecure');
        expect(store.coreSettings.pro.insecure, isTrue);
        expect(find.text(s.pro('insecureWarn')), findsOneWidget);

        // TLS lab: a preset, then back to Chrome default.
        await t.pumpWidget(_booth(ProTlsLabPage(store: store), locale));
        await t.pumpAndSettle();
        await _tap(t, 'tls-preset-firefox');
        expect(store.coreSettings.pro.tlsPreset, TlsPreset.firefox);
        expect(store.coreSettings.pro.disableSessionTicket, isTrue);
        await _tap(t, 'chip-cert-comp-zstd'); // edit = custom
        expect(store.coreSettings.pro.tlsPreset, TlsPreset.custom);
        expect(find.byKey(const ValueKey('tls-preset-custom')), findsOneWidget);
        await _tap(t, 'action-pro-tls-back');
        expect(store.coreSettings.pro.tlsPreset, TlsPreset.chromeDefault);
        expect(store.coreSettings.pro.tlsArgs, isEmpty);

        // Zero Trust: the credential rows appear with a team name.
        await t.pumpWidget(_booth(ProCategoryPage(store: store, cat: ProCat.zt), locale));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('field-zt-access-id')), findsNothing);
        await t.enterText(find.byKey(const ValueKey('field-zt-team')), 'acme');
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('field-zt-access-id')), findsOneWidget);
        expect(find.text(s.pro('ztNeedsCreds')), findsOneWidget);
        await t.enterText(find.byKey(const ValueKey('field-zt-access-id')), 'abc');
        await t.pumpAndSettle();
        expect(find.text(s.pro('errPair')), findsWidgets);
        // The secret is masked until shown.
        final secret = find.byKey(const ValueKey('field-zt-access-secret'));
        await t.ensureVisible(secret);
        expect(t.widget<TextField>(secret).obscureText, isTrue);
        await _tap(t, 'field-show-zt-access-secret');
        expect(t.widget<TextField>(secret).obscureText, isFalse);

        // WARP API: SNI and host that differ are flagged.
        await t.pumpWidget(_booth(ProCategoryPage(store: store, cat: ProCat.api), locale));
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const ValueKey('field-api-sni')), 'a.example.com');
        await t.enterText(find.byKey(const ValueKey('field-api-host')), 'b.example.com');
        await t.pumpAndSettle();
        expect(find.text(s.pro('apiMismatch')), findsOneWidget);

        // Performance: the perf profile; Diagnostics: the quieter levels.
        await t.pumpWidget(_booth(ProCategoryPage(store: store, cat: ProCat.perf), locale));
        await t.pumpAndSettle();
        await _tap(t, 'pill-perf-${s.pro('perfLow')}');
        expect(store.coreSettings.pro.perf, PerfProfile.low);
        await _tap(t, 'step-plus-max-clients');
        expect(store.coreSettings.pro.maxClients, 256);
        await t.pumpWidget(_booth(ProCategoryPage(store: store, cat: ProCat.diag), locale));
        await t.pumpAndSettle();
        await _tap(t, 'pill-log-level-${s.pro('logError')}');
        expect(store.coreSettings.logLevel, CoreLogLevel.error);
        await _tap(t, 'toggle-stats');
        expect(store.coreSettings.pro.stats, isTrue);
        await _tap(t, 'step-plus-stats-secs');
        expect(store.coreSettings.pro.statsSecs, 65);
      });
    });
  }

  for (final locale in ['fa', 'en']) {
    testWidgets('$locale: Tor + Psiphon pages carry the core options they '
        'lacked', (t) async {
      await _surface(t, width: 320, height: 4200);
      final store = _store()..selectedProtocol = ProtocolId.torChain;
      await t.pumpWidget(_booth(TorSettingsPage(store: store), locale));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      for (final id in const [
        'tor-relays', 'tor-relay-ports', 'tor-bridges-first', 'tor-stall',
        'tor-country', 'tor-check', 'tor-http',
      ]) {
        expect(find.byKey(ValueKey('pro-item-$id'), skipOffstage: false),
            findsOneWidget, reason: id);
      }
      final s = AppStrings.forLocale(locale);
      await _tap(t, 'pill-tor-relays-${s.pro('relaysOnly')}');
      await _tap(t, 'step-plus-tor-relay-count');
      expect(store.coreSettings.pro.torRelaysValue, 'only:10');
      await _tap(t, 'toggle-tor-http');
      expect(store.coreSettings.pro.torHttp, isTrue);
      final country = find.byKey(const ValueKey('field-tor-country'));
      await t.ensureVisible(country);
      await t.enterText(country, 'irn');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('pro-error-tor-country')), findsOneWidget);
      expect(_missingGlyphs(t, font, within: find.byKey(const ValueKey('pro-item-tor-relays'))), isEmpty);
      final args = AetherArguments.build(
        protocol: ProtocolId.masque,
        chain: ProtocolId.torChain,
        core: store.coreSettings,
        filesDir: '/f',
        nativeLibraryDir: '/l',
      );
      expect(args, containsAllInOrder(['--tor-relays', 'only:10']));
      expect(args, containsAllInOrder(['--tor-http', '127.0.0.1:1824']));

      store.selectedProtocol = ProtocolId.psiphonOnly;
      await t.pumpWidget(_booth(PsiphonSettingsPage(store: store), locale));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await _tap(t, 'toggle-psiphon-http');
      expect(store.coreSettings.pro.psiphonHttp, isTrue);
      expect(find.byKey(const ValueKey('field-psiphon-http-port')), findsOneWidget);
    });
  }

  testWidgets('the simple view is unchanged by Pro mode', (t) async {
    await _surface(t, height: 2600);
    final store = _store();
    await t.pumpWidget(_booth(CoreSettingsPage(store: store), 'fa'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('pro-hub')), findsNothing);
    for (final k in const [
      'nav-masque-sni',
      'toggle-h2-transport',
      'toggle-expert',
    ]) {
      expect(find.byKey(ValueKey(k), skipOffstage: false), findsOneWidget,
          reason: k);
    }
  });
}
