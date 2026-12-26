// SNI Manager 2.0 — the data side: selection (L1), custom names (L2),
// persistence / migration (restart = toJson → JSON string → fromJson, the
// exact path settings_persistence.dart takes), and the new strings in
// every locale.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/sni_catalog.dart';
import 'package:aethone/connection/sni_probe.dart';
import 'package:aethone/connection/sni_scan.dart';
import 'package:aethone/l10n/app_strings.dart';

CoreSettings restart(CoreSettings c) =>
    CoreSettings.fromJson(jsonDecode(c.encode()));

void main() {
  group('L1 selection', () {
    test('1-2 select one, deselect it; nothing else moves', () {
      // a one-name selection (the pre-S3.11 default) — toggle mechanics
      final c = CoreSettings(masqueSnis: [kDefaultMasqueSni]);
      expect(selectedSnis(c), ['chatgpt.com']);
      expect(toggleSni(c, 'grok.com'), SniToggleOutcome.selected);
      expect(selectedSnis(c), ['chatgpt.com', 'grok.com']);
      expect(toggleSni(c, 'chatgpt.com'), SniToggleOutcome.deselected);
      expect(selectedSnis(c), ['grok.com']);
      expect(toggleSni(c, 'grok.com'), SniToggleOutcome.deselected);
      expect(selectedSnis(c), isEmpty, reason: '0/6 is allowed');
      // the connect still sends one name (the core needs one)
      expect(c.effectiveMasqueSnis, [kDefaultMasqueSni]);
    });

    test('3 several independent picks keep the pick order (core order)', () {
      final c = CoreSettings()..masqueSnis = [];
      for (final n in ['github.com', 'chess.com', 'grok.com']) {
        toggleSni(c, n);
      }
      expect(selectedSnis(c), ['github.com', 'chess.com', 'grok.com']);
      toggleSni(c, 'chess.com');
      expect(selectedSnis(c), ['github.com', 'grok.com']);
      expect(c.effectiveMasqueSnis, ['github.com', 'grok.com']);
    });

    // SNI Scanner 2.2 — spec change: the 7th pick is no longer refused;
    // it evicts the OLDEST pick (FIFO). Full coverage: sni_fifo_test.dart.
    test('4-5 the 7th evicts the oldest pick (FIFO); a freed slot appends', () {
      final c = CoreSettings()..masqueSnis = [];
      final six = kMasqueSniPresets.take(6).toList();
      for (final n in six) {
        expect(toggleSni(c, n), SniToggleOutcome.selected);
      }
      expect(toggleSni(c, kMasqueSniPresets[6]), SniToggleOutcome.replaced);
      expect(selectedSnis(c), [...six.skip(1), kMasqueSniPresets[6]]);
      expect(selectedSnis(c).length, kMaxMasqueSnis);
      toggleSni(c, six[2]);
      expect(toggleSni(c, kMasqueSniPresets[7]), SniToggleOutcome.selected);
      expect(selectedSnis(c).length, 6);
      expect(selectedSnis(c).last, kMasqueSniPresets[7]);
    });

    test('6 the selection (and an empty one) survives a restart', () {
      final c = CoreSettings()..masqueSnis = ['grok.com', 'chess.com'];
      expect(selectedSnis(restart(c)), ['grok.com', 'chess.com']);
      final empty = CoreSettings()..masqueSnis = [];
      expect(restart(empty).masqueSnis, isEmpty);
      expect(restart(empty), empty);
    });

    test('7 a scan result never changes the selection', () async {
      final c = CoreSettings()..masqueSnis = ['grok.com'];
      final probe = _OneShot({
        'grok.com': SniHealth.blocked,
        'github.com': SniHealth.healthy,
      });
      final scan = SniScanController(probe: probe, store: MemorySniResultStore());
      await scan.load();
      await scan.scan(['grok.com', 'github.com'], c);
      expect(scan.recordOf('github.com').status, SniScanStatus.valid);
      expect(scan.recordOf('grok.com').status, SniScanStatus.blocked);
      expect(selectedSnis(c), ['grok.com']);
    });

    test('8 no duplicate selection, whatever the spelling', () {
      final c = CoreSettings()..masqueSnis = [];
      toggleSni(c, 'GROK.com.');
      expect(toggleSni(c, 'grok.com'), SniToggleOutcome.deselected);
      c.masqueSnis = ['grok.com', 'GROK.COM', 'grok.com.'];
      expect(selectedSnis(c), ['grok.com']);
      expect(restart(c).masqueSnis, ['grok.com']);
    });

    test('an unknown name cannot be selected', () {
      final c = CoreSettings();
      expect(toggleSni(c, 'not-listed.example'), SniToggleOutcome.unknown);
      expect(selectedSnis(c), defaultSniSelection());
    });
  });

  group('L2 custom names', () {
    test('1 add a valid name: available, NOT selected', () {
      final c = CoreSettings();
      final r = addCustomSni(c, 'cdn.example.com');
      expect(r.ok, isTrue);
      expect(c.customSnis.single.host, 'cdn.example.com');
      expect(c.customSnis.single.id, startsWith('c-'));
      expect(selectedSnis(c), defaultSniSelection());
      final a = availableSnis(c).first;
      expect(a.host, 'cdn.example.com');
      expect(a.source, SniSource.custom);
    });

    SniInputError? err(String v, [List<String> existing = const []]) =>
        validateSniInput(v, existing: existing).error;

    test('2-4 empty, scheme, path, query, port, wildcard, IP — each with '
        'its own reason', () {
      expect(err(''), SniInputError.empty);
      expect(err('   '), SniInputError.empty);
      expect(err('https://example.com'), SniInputError.scheme);
      expect(err('http://example.com/x'), SniInputError.scheme);
      expect(err('example.com/path'), SniInputError.path);
      expect(err('example.com?x=1'), SniInputError.query);
      expect(err('example.com#a'), SniInputError.query);
      expect(err('example.com:443'), SniInputError.port);
      expect(err('example.com:'), SniInputError.port);
      expect(err('*.example.com'), SniInputError.wildcard);
      expect(err('1.1.1.1'), SniInputError.ipLiteral);
      expect(err('1.1.1.1.'), SniInputError.ipLiteral);
      expect(err('2606:4700:4700::1111'), SniInputError.ipLiteral);
      expect(err('[2606:4700::1111]'), SniInputError.ipLiteral);
      expect(err('1.1.1.1:443'), SniInputError.ipLiteral);
      expect(err('www cloudflare com'), SniInputError.whitespace);
      expect(err('www..cloudflare.com'), SniInputError.emptyLabel);
      expect(err('.example.com'), SniInputError.emptyLabel);
      expect(err('example.com..'), SniInputError.emptyLabel);
      expect(err('${'a' * 64}.com'), SniInputError.labelTooLong);
      expect(err('${List.filled(51, 'abcd').join('.')}.com'),
          SniInputError.tooLong);
      expect(err('exa\$mple.com'), SniInputError.badCharacter);
      expect(err('-example.com'), SniInputError.hyphenEdge);
      expect(err('example-.com'), SniInputError.hyphenEdge);
      expect(err('localhost'), SniInputError.noDot);
      expect(err('example.123'), SniInputError.numericTld);
    });

    test('5-6 duplicates are found after canonicalisation', () {
      final c = CoreSettings();
      expect(addCustomSni(c, 'EXAMPLE.COM').host, 'example.com');
      expect(addCustomSni(c, 'example.com').error, SniInputError.duplicate);
      expect(addCustomSni(c, ' example.com. ').error, SniInputError.duplicate);
      // a preset can not be re-added as custom
      expect(addCustomSni(c, 'Grok.com').error, SniInputError.duplicate);
      expect(c.customSnis.length, 1);
      expect(validateSniInput('  WWW.Example.ORG.  ').host, 'www.example.org');
    });

    test('7 IDN: Unicode labels become the A-label the core accepts', () {
      // RFC 3492 sample vectors
      expect(punycodeEncode('bücher'), 'bcher-kva');
      expect(punycodeEncode('münchen'), 'mnchen-3ya');
      expect(validateSniInput('Bücher.example').host, 'xn--bcher-kva.example');
      expect(validateSniInput('مثال.ایران').ok, isTrue);
      final h = validateSniInput('مثال.ایران').host!;
      expect(h.split('.').every((l) => l.startsWith('xn--')), isTrue);
      expect(isValidSni(h), isTrue, reason: 'the core alphabet');
      // duplicate across forms
      expect(
        validateSniInput('xn--bcher-kva.example',
                existing: ['xn--bcher-kva.example'])
            .error,
        SniInputError.duplicate,
      );
      expect(
        validateSniInput('bücher.example', existing: ['xn--bcher-kva.example'])
            .error,
        SniInputError.duplicate,
      );
    });

    test('8 edit keeps the id and the place in the selection', () {
      final c = CoreSettings()..masqueSnis = ['grok.com'];
      addCustomSni(c, 'a.example.com');
      final id = c.customSnis.single.id;
      toggleSni(c, 'a.example.com');
      toggleSni(c, 'chess.com');
      expect(selectedSnis(c), ['grok.com', 'a.example.com', 'chess.com']);
      expect(editCustomSni(c, id, 'B.example.com').ok, isTrue);
      expect(c.customSnis.single.id, id);
      expect(c.customSnis.single.host, 'b.example.com');
      expect(selectedSnis(c), ['grok.com', 'b.example.com', 'chess.com']);
      // editing into a duplicate is refused, nothing changes
      expect(editCustomSni(c, id, 'grok.com').error, SniInputError.duplicate);
      expect(c.customSnis.single.host, 'b.example.com');
      // re-saving its own name is fine
      expect(editCustomSni(c, id, 'b.example.com').ok, isTrue);
    });

    test('9-10 delete a custom name; a selected one leaves the selection',
        () {
      final c = CoreSettings()..masqueSnis = ['grok.com'];
      addCustomSni(c, 'x.example.com');
      addCustomSni(c, 'y.example.com');
      toggleSni(c, 'x.example.com');
      expect(selectedSnis(c).length, 2);
      final xId = c.customSnis.first.id;
      expect(deleteCustomSni(c, xId), 'x.example.com');
      expect(selectedSnis(c), ['grok.com']);
      expect(c.customSnis.map((e) => e.host), ['y.example.com']);
      expect(deleteCustomSni(c, 'nope'), isNull);
      // presets have no delete path at all: only a customId deletes
      expect(availableSnis(c).where((a) => !a.isCustom).every((a) => a.customId == null),
          isTrue);
    });

    test('custom names and ids survive a restart', () {
      final c = CoreSettings();
      addCustomSni(c, 'keep.example.com');
      final back = restart(c);
      expect(back.customSnis, c.customSnis);
      expect(back, c);
    });
  });

  group('migration of an older blob (pre-manager)', () {
    test('a 2.5.0 blob with 6 names keeps all six, in order; its custom '
        'names become custom entries so they stay available', () {
      final old = {
        'v': 3,
        'masqueSnis': [
          'grok.com',
          'my.own.example',
          'chess.com',
          'other.example.org',
          'github.com',
          'chatgpt.com',
        ],
      };
      final m = CoreSettings.fromJson(old);
      expect(m.masqueSnis, old['masqueSnis']);
      expect(m.customSnis.map((e) => e.host),
          ['my.own.example', 'other.example.org']);
      // deterministic ids → stable across restores before the first save
      expect(CoreSettings.fromJson(old).customSnis, m.customSnis);
      // deselecting a migrated custom name keeps it available
      toggleSni(m, 'my.own.example');
      expect(availableSnis(m).any((a) => a.host == 'my.own.example'), isTrue);
    });

    test('a v2 single name and a v1 blob keep their old migration', () {
      expect(CoreSettings.fromJson({'v': 2, 'masqueSni': 'grok.com'}).masqueSnis,
          ['grok.com']);
      // v1 reset the name to chatgpt.com — the untouched one-name default,
      // which S3.11 item 3 migrates to the first six
      expect(
        CoreSettings.fromJson({'v': 1, 'masqueSni': 'grok.com'}).masqueSnis,
        defaultSniSelection(),
      );
    });

    test('an old blob\'s empty/garbage list is NOT read as an empty '
        'manager selection', () {
      expect(CoreSettings.fromJson({'v': 3, 'masqueSnis': []}).masqueSnis,
          defaultSniSelection());
      expect(CoreSettings.fromJson({'v': 3, 'masqueSnis': [1, 'x']}).masqueSnis,
          defaultSniSelection());
    });

    test('broken custom entries are dropped, never crash', () {
      final m = CoreSettings.fromJson({
        'v': 3,
        'masqueSnis': ['grok.com'],
        'customSnis': [
          {'id': 'a', 'host': 'ok.example.com'},
          {'id': 'a', 'host': 'dup-id.example.com'},
          {'id': 'b', 'host': 'OK.example.com'},
          {'id': 'c', 'host': '1.2.3.4'},
          {'host': 'no-id.example.com'},
          'junk',
          {'id': 'd', 'host': 'grok.com'},
        ],
      });
      expect(m.customSnis.map((e) => e.host), ['ok.example.com']);
    });
  });

  group('scan records persistence', () {
    test('records round-trip with time; interrupted states are dropped; '
        'no network identity is stored', () {
      final at = DateTime.utc(2026, 12, 13, 10);
      final r = SniScanRecord(
        host: 'grok.com',
        status: SniScanStatus.valid,
        latencyMs: 80,
        method: SniProbeMethod.core,
        detail: 'verify 1.2.3.4:443',
        at: at,
      );
      final back = SniScanRecord.fromJson(jsonDecode(jsonEncode(r.toJson())))!;
      expect(back.status, SniScanStatus.valid);
      expect(back.at, at);
      expect(back.latencyMs, 80);
      expect(r.toJson().keys.toSet(),
          {'host', 'status', 'ms', 'method', 'detail', 'at'});
      expect(
        SniScanRecord.fromJson(
            {'host': 'a.com', 'status': 'testing'}),
        isNull,
      );
      expect(r.isStale(at.add(const Duration(minutes: 29))), isFalse);
      expect(r.isStale(at.add(const Duration(minutes: 31))), isTrue);
    });
  });

  test('every SNI Manager string resolves in all five locales', () {
    for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
      final t = AppStrings.forLocale(l);
      final all = <String>[
        t.sni2Title, t.sni2Sub, t.sni2Counter(1, 6), t.sni2CapReached(6),
        t.sni2NoneSelected('x'), t.sni2OrderNote, t.sni2SecRecommended,
        t.sni2SecCustom, t.sni2CustomEmpty, t.sni2Add, t.sni2AddHint,
        t.sni2AddDesc, t.sni2AddConfirm, t.sni2Cancel, t.sni2EditTitle,
        t.sni2EditDesc, t.sni2Save, t.sni2Edit, t.sni2Delete,
        t.sni2DeleteTitle, t.sni2DeleteBody('x'), t.sni2DeleteSelected,
        t.sni2Added('x'), t.sni2Search, t.sni2NoMatch, t.sni2TagCore,
        t.sni2TagApp, t.sni2TagRecommended, t.sni2TagCustom,
        t.sni2ScanSelected, t.sni2ScanDisabled, t.sni2Scanning(1, 2),
        t.sni2CancelScan, t.sni2Summary(1, 2, 3),
        t.sni2SummaryCancelled(1, 2), t.sni2ScanNote, t.sni2Test,
        t.sni2Retest, t.sni2StNotTested, t.sni2StQueued, t.sni2StTesting,
        t.sni2StValid(1), t.sni2StReachable(1), t.sni2StBlocked,
        t.sni2StTimeout, t.sni2StNetwork, t.sni2StCoreError,
        t.sni2StCancelled, t.sni2Stale, t.sni2JustNow, t.sni2MinAgo(1),
        t.sni2HourAgo(1), t.sni2DayAgo(1), t.sni2Criteria, t.sni2Details,
        t.sni2Loading, t.sni2SelectedSem, t.sni2NotSelectedSem,
        t.sni2ErrEmpty, t.sni2ErrScheme, t.sni2ErrPath, t.sni2ErrQuery,
        t.sni2ErrPort, t.sni2ErrWildcard, t.sni2ErrIp, t.sni2ErrWhitespace,
        t.sni2ErrTooLong, t.sni2ErrEmptyLabel, t.sni2ErrLabelTooLong,
        t.sni2ErrBadChar, t.sni2ErrHyphenEdge, t.sni2ErrNoDot,
        t.sni2ErrNumericTld, t.sni2ErrBadIdn, t.sni2ErrDuplicate,
      ];
      expect(all.every((v) => v.isNotEmpty && !v.contains('{')), isTrue,
          reason: l);
    }
  });
}

/// Answers each name at once with a fixed health (core method).
class _OneShot extends SniProbe {
  _OneShot(this.health);
  final Map<String, SniHealth> health;

  @override
  Future<SniProbeResult> probe(String sni, CoreSettings core) async =>
      SniProbeResult(
        sni: sni,
        health: health[sni] ?? SniHealth.blocked,
        latencyMs: 50,
        method: SniProbeMethod.core,
      );
}
