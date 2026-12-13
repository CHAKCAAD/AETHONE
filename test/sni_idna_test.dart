// SNI Scanner 2.1: IDNA validation of user-typed names (sni_idna.dart +
// sni_catalog.dart validateSniInput). The reference outcomes come from the
// Python `idna` 3.21 package (IDNA2008), see sni_idna_corpus.dart.
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/sni_catalog.dart';
import 'package:aethone/connection/sni_idna.dart';

import 'sni_idna_corpus.dart';

/// Where this implementation knowingly differs from the reference, and why.
/// Each difference refuses a label or picks the UTS 46 mapping; none of
/// them accepts a label the reference refuses.
const Map<String, String?> _knownDivergences = {
  // Python's str.lower() applies Final_Sigma (Σ → ς at a word end); the app
  // maps Σ → σ everywhere, which is the UTS 46 mapping.
  '\u{3be}\u{3a3}': 'xn--zxak',
  // GREEK CAPITAL YOT (Unicode 7): Dart's toLowerCase has no mapping for
  // it, so the upper-case letter stays and is refused (the safe side).
  '\u{37f}': null,
};

String? _app(String input) {
  final r = idnaLabelToAscii(idnaMapDomain(input));
  return r.ascii;
}

void main() {
  group('reference corpus (Python idna, IDNA2008)', () {
    test('hand-picked cases agree', () {
      final bad = <String>[];
      for (final (input, want) in kIdnaReferenceCorpus) {
        final expected = _knownDivergences.containsKey(input)
            ? _knownDivergences[input]
            : want;
        final got = _app(input);
        if (got != expected) bad.add('$input: got $got, want $expected');
      }
      expect(bad, isEmpty);
      expect(kIdnaReferenceCorpus.length, greaterThan(80));
    });

    test('500 random labels (seed 20261213) agree', () {
      final bad = <String>[];
      var accepted = 0;
      for (final (input, want) in kIdnaRandomCorpus) {
        final expected = _knownDivergences.containsKey(input)
            ? _knownDivergences[input]
            : want;
        final got = _app(input);
        if (got != null) accepted++;
        if (got != expected) bad.add('$input: got $got, want $expected');
      }
      expect(bad, isEmpty);
      expect(kIdnaRandomCorpus.length, 500);
      expect(accepted, greaterThan(150)); // the set exercises both outcomes
    });

    test('no divergence ever accepts what the reference refuses', () {
      for (final (input, want) in [
        ...kIdnaReferenceCorpus,
        ...kIdnaRandomCorpus,
      ]) {
        if (want == null) expect(_app(input), isNull, reason: input);
      }
    });
  });

  group('validateSniInput with IDN', () {
    test('bücher.de → xn--bcher-kva.de', () {
      final r = validateSniInput('bücher.de');
      expect(r.host, 'xn--bcher-kva.de');
      expect(isValidSni(r.host!), isTrue);
      expect(normalizeSni(r.host!), r.host);
    });

    test('a valid Persian name → its A-label', () {
      expect(validateSniInput('ایران.ir').host, 'xn--mgba3a4f16a.ir');
      expect(validateSniInput('پارسی.ir').host, 'xn--mgbug11aqn.ir');
      // ZWNJ between two Arabic-script letters is allowed (CONTEXTJ).
      expect(
        validateSniInput('می\u200cخواهم.ir').host,
        'xn--mgbn2ecje63gr19l.ir',
      );
    });

    test('invalid Unicode is refused (presentation form, fullwidth, mark)', () {
      for (final s in [
        '\u{fe8d}.ir',
        'ｅｘａｍｐｌｅ.com',
        '\u0301abc.com',
        'ⓐb.com',
        'ﬁle.com',
        '١۲.ir',
        'aب.com',
      ]) {
        expect(validateSniInput(s).error, SniInputError.badIdn, reason: s);
      }
    });

    test('emoji in a host name is refused', () {
      for (final s in ['😀.com', 'a😀b.com', 'shop.📦.com', '🇮🇷.ir']) {
        expect(validateSniInput(s).error, SniInputError.badIdn, reason: s);
      }
    });

    test('control and format characters are refused', () {
      expect(validateSniInput('a\u0000b.com').ok, isFalse);
      expect(validateSniInput('a\u0007b.com').ok, isFalse);
      for (final s in [
        'a\u200db.com',
        'a\u200cb.com',
        '\u200cب.ir',
        'a\u00adb.com',
        'a\u2060b.com',
        '\u200eexample.com',
      ]) {
        expect(validateSniInput(s).error, SniInputError.badIdn, reason: s);
      }
    });

    test('different compositions canonicalise to the same name', () {
      final composed = validateSniInput('\u00e9xample.com'); // é
      final decomposed = validateSniInput('e\u0301xample.com'); // e + ◌́
      expect(composed.host, isNotNull);
      expect(decomposed.host, composed.host);
      expect(validateSniInput('ÉXAMPLE.com').host, composed.host);
      expect(
        validateSniInput('e\u0301xample.com', existing: [composed.host!]).error,
        SniInputError.duplicate,
      );
    });

    test('a label over 63 bytes after conversion is refused', () {
      const ok44 = 'سلامدنیایزیبایایرانمنوشماهمهباهمهستیمدراینجا';
      const long49 = 'سلامدنیایزیبایایرانمنوشماهمهباهمهستیمدراینجاوآنجا';
      expect(validateSniInput('$ok44.ir').host!.split('.').first.length, 61);
      expect(validateSniInput('$long49.ir').error, SniInputError.labelTooLong);
    });

    test('a name over 253 bytes after conversion is refused', () {
      const l = 'سلامدنیایزیبایایرانمنوشماهمهباهمهستیمدراینجا'; // → 61 bytes
      final four = validateSniInput('$l.$l.$l.$l.ir');
      expect(four.host!.length, 250);
      expect(
        validateSniInput('$l.$l.$l.$l.$l.ir').error,
        SniInputError.tooLong,
      );
    });

    test('duplicates are found between the Unicode form and its A-label', () {
      expect(
        validateSniInput('bücher.de', existing: ['xn--bcher-kva.de']).error,
        SniInputError.duplicate,
      );
      expect(
        validateSniInput(
          'XN--BCHER-KVA.de',
          existing: ['xn--bcher-kva.de'],
        ).error,
        SniInputError.duplicate,
      );
      final c = CoreSettings()..masqueSnis = [];
      expect(addCustomSni(c, 'bücher.de').ok, isTrue);
      expect(
        addCustomSni(c, 'xn--bcher-kva.de').error,
        SniInputError.duplicate,
      );
    });

    test('an xn-- label must decode to a valid U-label and round-trip', () {
      expect(validateSniInput('xn--mgba3a4f16a.ir').host, 'xn--mgba3a4f16a.ir');
      for (final s in ['xn--zz.com', 'xn--ls8h.com', 'xn--abc.com']) {
        expect(validateSniInput(s).error, SniInputError.badIdn, reason: s);
      }
    });

    test('ASCII names and every preset keep their old outcome', () {
      for (final p in kMasqueSniPresets) {
        expect(validateSniInput(p).host, normalizeSni(p), reason: p);
      }
      expect(validateSniInput('A_B.example.com').host, 'a_b.example.com');
      expect(validateSniInput('-bad.com').error, SniInputError.hyphenEdge);
      expect(validateSniInput('example').error, SniInputError.noDot);
    });

    test('editing a custom name to its Unicode form keeps its stable id', () {
      final c = CoreSettings()..masqueSnis = [];
      final added = addCustomSni(c, 'old.example.com');
      final id = c.customSnis.single.id;
      expect(added.ok, isTrue);
      final r = editCustomSni(c, id, 'bücher.de');
      expect(r.host, 'xn--bcher-kva.de');
      expect(c.customSnis.single.id, id);
      expect(c.customSnis.single.host, 'xn--bcher-kva.de');
    });
  });

  test('punycode decode is the inverse of encode', () {
    for (final s in ['bücher', 'ایران', '中国', 'ドメイン名例', 'a-b-ü']) {
      expect(punycodeDecode(punycodeEncode(s)!), s);
    }
    expect(punycodeDecode('99999999999999'), isNull);
  });
}
