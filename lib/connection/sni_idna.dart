/// SNI Scanner 2.1: IDNA for user-typed server names.
///
/// The pinned core only takes ASCII names (Aether 2.5.0 quic.rs
/// `masque_sni_of` + dns.rs `valid_domain`). A Unicode name must therefore
/// become its A-label (`xn--…`). Punycode (RFC 3492) is only the encoding.
/// IDNA2008 (RFC 5890–5893) decides which Unicode labels are VALID in the
/// first place. No maintained pure-Dart IDNA2008/UTS 46 package exists on
/// pub.dev (checked 2026-12-13: only Punycode codecs and the native-ICU
/// `icu_kit`). So this file implements the IDNA2008 validity rules
/// directly, on top of:
///  * `unorm_dart` (MIT, pure Dart, no dependencies, Unicode 18 data) for
///    NFC and NFKC;
///  * Dart's Unicode property escapes (`\p{…}`, `unicode: true`) for
///    general categories and scripts.
///
/// What it does, per label (the domain is mapped first: the ideographic
/// full stops U+3002/FF0E/FF61 become '.', then the input is lower-cased
/// and NFC-normalised, so differently composed inputs are equal):
///  * an ASCII label stays as typed. The caller applies the core's ASCII
///    rules. An `xn--` label must decode to a valid U-label that encodes
///    back to the same A-label;
///  * a U-label must be NFC, must not start with a combining mark, must not
///    have '-' at both positions 3 and 4, and must not start or end with
///    '-'. Every code point must be PVALID by RFC 5892's derivation, as
///    approximated here: general category Ll/Lo/Lm/Mn/Mc/Nd, stable under
///    NFKC(lower-case(cp)), not Hangul Jamo, plus the RFC 5892 §2.6
///    exceptions. CONTEXTO characters must meet their RFC 5892 Appendix A
///    rules. CONTEXTJ: ZWNJ is allowed only between two joining-script
///    letters, and ZWJ is refused (both conservative approximations);
///  * the Bidi Rule (RFC 5893 §2) is applied to any label that holds a
///    right-to-left character;
///  * the result is `xn--` + Punycode.
///
/// Emoji (So), symbols, punctuation, spaces, control and format
/// characters, unassigned code points, upper case after mapping and
/// compatibility characters (fullwidth forms, Arabic presentation forms,
/// ligatures) are all refused. The test suite checks this implementation
/// against the Python `idna` 3.x package (IDNA2008) on a fixed corpus.
library;

import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// One label's outcome.
class IdnaLabelResult {
  const IdnaLabelResult._(this.ascii, this.error);
  const IdnaLabelResult.ok(String ascii) : this._(ascii, null);
  const IdnaLabelResult.fail(String error) : this._(null, error);
  final String? ascii;
  final String? error;
  bool get ok => ascii != null;
}

final RegExp _pvalidCat = RegExp(
  r'^[\p{Ll}\p{Lo}\p{Lm}\p{Mn}\p{Mc}\p{Nd}]$',
  unicode: true,
);
final RegExp _mark = RegExp(r'^\p{M}$', unicode: true);
final RegExp _nsm = RegExp(r'^[\p{Mn}\p{Me}]$', unicode: true);
final RegExp _letter = RegExp(r'^\p{L}$', unicode: true);
final RegExp _rtlScript = RegExp(
  r'^[\p{Script=Arabic}\p{Script=Hebrew}\p{Script=Syriac}'
  r'\p{Script=Thaana}\p{Script=Nko}\p{Script=Samaritan}'
  r'\p{Script=Mandaic}\p{Script=Adlam}\p{Script=Hanifi_Rohingya}'
  r'\p{Script=Yezidi}]$',
  unicode: true,
);
final RegExp _joining = RegExp(
  r'^[\p{Script=Arabic}\p{Script=Syriac}\p{Script=Nko}'
  r'\p{Script=Mongolian}\p{Script=Mandaic}\p{Script=Manichaean}'
  r'\p{Script=Psalter_Pahlavi}\p{Script=Adlam}\p{Script=Hanifi_Rohingya}]$',
  unicode: true,
);
final RegExp _greek = RegExp(r'^\p{Script=Greek}$', unicode: true);
final RegExp _hebrew = RegExp(r'^\p{Script=Hebrew}$', unicode: true);
final RegExp _kanaHan = RegExp(
  r'^[\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Han}]$',
  unicode: true,
);

/// RFC 5892 §2.6 exceptions.
const Set<int> _exceptionPvalid = {
  0x00DF,
  0x03C2,
  0x06FD,
  0x06FE,
  0x0F0B,
  0x3007,
};
const Set<int> _exceptionDisallowed = {
  0x0640,
  0x07FA,
  0x302E,
  0x302F,
  0x3031,
  0x3032,
  0x3033,
  0x3034,
  0x3035,
  0x303B,
};

/// RFC 5892 CONTEXTO code points.
const Set<int> _contexto = {0x00B7, 0x0375, 0x05F3, 0x05F4, 0x30FB};

bool _isHangulJamo(int cp) =>
    (cp >= 0x1100 && cp <= 0x11FF) ||
    (cp >= 0xA960 && cp <= 0xA97F) ||
    (cp >= 0xD7B0 && cp <= 0xD7FF);

bool _isArabicIndic(int cp) => cp >= 0x0660 && cp <= 0x0669;
bool _isExtArabicIndic(int cp) => cp >= 0x06F0 && cp <= 0x06F9;

String _ch(int cp) => String.fromCharCode(cp);

/// Maps the whole name before splitting: the full stops, lower case, NFC.
String idnaMapDomain(String raw) {
  final dots = raw
      .replaceAll('\u3002', '.')
      .replaceAll('\uFF0E', '.')
      .replaceAll('\uFF61', '.');
  // U+03A3 maps to σ everywhere (UTS 46), not to the context-dependent
  // final ς that Dart's toLowerCase picks at a word end.
  return unorm.nfc(dots.replaceAll('\u03A3', '\u03C3').toLowerCase());
}

bool _pvalid(int cp) {
  if (cp < 0x80) {
    return (cp >= 0x61 && cp <= 0x7A) ||
        (cp >= 0x30 && cp <= 0x39) ||
        cp == 0x2D;
  }
  if (_exceptionPvalid.contains(cp)) return true;
  if (_exceptionDisallowed.contains(cp)) return false;
  if (_isHangulJamo(cp)) return false;
  final c = _ch(cp);
  if (!_pvalidCat.hasMatch(c)) return false;
  // RFC 5892 Unstable: a code point that changes under NFKC/case mapping
  // (compatibility forms, upper case, presentation forms) is disallowed.
  return unorm.nfkc(unorm.nfkc(c).toLowerCase()) == c;
}

/// Validates one U-label (already mapped) and returns its A-label.
IdnaLabelResult idnaUlabelToAscii(String label) {
  final err = idnaCheckUlabel(label);
  if (err != null) return IdnaLabelResult.fail(err);
  final enc = punycodeEncode(label);
  if (enc == null) return const IdnaLabelResult.fail('punycode');
  return IdnaLabelResult.ok('xn--$enc');
}

/// null when [label] is a valid IDNA2008 U-label; otherwise the reason.
String? idnaCheckUlabel(String label) {
  if (label.isEmpty) return 'empty';
  if (unorm.nfc(label) != label) return 'not NFC';
  final cps = label.runes.toList();
  if (cps.length >= 4 && cps[2] == 0x2D && cps[3] == 0x2D) {
    return 'hyphen 3-4';
  }
  if (cps.first == 0x2D || cps.last == 0x2D) return 'hyphen edge';
  if (_mark.hasMatch(_ch(cps.first))) return 'leading mark';
  var arabicIndic = false;
  var extArabicIndic = false;
  for (var i = 0; i < cps.length; i++) {
    final cp = cps[i];
    if (cp == 0x200C) {
      // CONTEXTJ (approximation): ZWNJ only between two joining letters.
      final ok =
          i > 0 &&
          i < cps.length - 1 &&
          _joining.hasMatch(_ch(cps[i - 1])) &&
          _letter.hasMatch(_ch(cps[i - 1])) &&
          _joining.hasMatch(_ch(cps[i + 1])) &&
          _letter.hasMatch(_ch(cps[i + 1]));
      if (!ok) return 'ZWNJ context';
      continue;
    }
    if (cp == 0x200D) return 'ZWJ';
    if (_contexto.contains(cp)) {
      final prev = i > 0 ? cps[i - 1] : null;
      final next = i < cps.length - 1 ? cps[i + 1] : null;
      final ok = switch (cp) {
        0x00B7 => prev == 0x6C && next == 0x6C,
        0x0375 => next != null && _greek.hasMatch(_ch(next)),
        0x05F3 || 0x05F4 => prev != null && _hebrew.hasMatch(_ch(prev)),
        0x30FB => cps.any((c) => c != 0x30FB && _kanaHan.hasMatch(_ch(c))),
        _ => false,
      };
      if (!ok) return 'CONTEXTO U+${cp.toRadixString(16)}';
      continue;
    }
    if (_isArabicIndic(cp)) arabicIndic = true;
    if (_isExtArabicIndic(cp)) extArabicIndic = true;
    if (!_pvalid(cp)) return 'disallowed U+${cp.toRadixString(16)}';
  }
  if (arabicIndic && extArabicIndic) return 'mixed Arabic-Indic digits';
  return _bidiRule(cps);
}

enum _Bidi { l, r, an, en, nsm, other }

_Bidi _bidiOf(int cp) {
  if (cp >= 0x30 && cp <= 0x39) return _Bidi.en;
  if (_isExtArabicIndic(cp)) return _Bidi.en;
  if (_isArabicIndic(cp) || cp == 0x066B || cp == 0x066C) return _Bidi.an;
  final c = _ch(cp);
  if (_nsm.hasMatch(c)) return _Bidi.nsm;
  // Letters and the Hebrew geresh/gershayim (U+05F3/05F4, class R).
  if (_rtlScript.hasMatch(c)) return _Bidi.r;
  if (cp == 0x2D || cp == 0x200C || cp == 0x00B7) return _Bidi.other;
  if (_letter.hasMatch(c)) return _Bidi.l;
  if (RegExp(r'^\p{Mc}$', unicode: true).hasMatch(c)) return _Bidi.l;
  if (RegExp(r'^\p{Nd}$', unicode: true).hasMatch(c)) return _Bidi.l;
  return _Bidi.other;
}

/// RFC 5893 §2, applied to a label that holds an RTL character (the
/// Python `idna` package's per-label check).
String? _bidiRule(List<int> cps) {
  final classes = cps.map(_bidiOf).toList();
  if (!classes.contains(_Bidi.r) && !classes.contains(_Bidi.an)) return null;
  if (classes.first != _Bidi.r) return 'bidi: first';
  if (classes.contains(_Bidi.l)) return 'bidi: LTR in RTL label';
  if (classes.contains(_Bidi.en) && classes.contains(_Bidi.an)) {
    return 'bidi: EN and AN';
  }
  var end = classes.length - 1;
  while (end > 0 && classes[end] == _Bidi.nsm) {
    end--;
  }
  final last = classes[end];
  if (last != _Bidi.r && last != _Bidi.en && last != _Bidi.an) {
    return 'bidi: last';
  }
  return null;
}

/// Converts one mapped label to its ASCII form. An ASCII label is returned
/// unchanged, except that an `xn--` label must round-trip through a valid
/// U-label.
IdnaLabelResult idnaLabelToAscii(String label) {
  if (label.codeUnits.every((c) => c < 0x80)) {
    if (label.startsWith('xn--')) {
      final u = punycodeDecode(label.substring(4));
      if (u == null || u.isEmpty || u.runes.every((c) => c < 0x80)) {
        return const IdnaLabelResult.fail('bad A-label');
      }
      final again = idnaUlabelToAscii(u);
      if (!again.ok || again.ascii != label) {
        return IdnaLabelResult.fail(again.error ?? 'A-label round trip');
      }
    }
    return IdnaLabelResult.ok(label);
  }
  return idnaUlabelToAscii(label);
}

// ---- RFC 3492 Punycode ----------------------------------------------------

const int _base = 36, _tMin = 1, _tMax = 26, _skew = 38, _damp = 700;
const int _initialBias = 72, _initialN = 128;

int _adapt(int delta, int numPoints, bool first) {
  var d = first ? delta ~/ _damp : delta ~/ 2;
  d += d ~/ numPoints;
  var k = 0;
  while (d > ((_base - _tMin) * _tMax) ~/ 2) {
    d ~/= _base - _tMin;
    k += _base;
  }
  return k + (_base - _tMin + 1) * d ~/ (d + _skew);
}

String _digit(int d) => String.fromCharCode(d < 26 ? 0x61 + d : 0x16 + d);

/// RFC 3492 encoding of one label (without the `xn--` prefix). Returns
/// null on overflow.
String? punycodeEncode(String input) {
  final cps = input.runes.toList();
  final out = StringBuffer();
  for (final c in cps) {
    if (c < 0x80) out.writeCharCode(c);
  }
  final b = out.length;
  var h = b;
  if (b > 0) out.write('-');
  var n = _initialN;
  var delta = 0;
  var bias = _initialBias;
  while (h < cps.length) {
    var m = 0x10FFFF + 1;
    for (final c in cps) {
      if (c >= n && c < m) m = c;
    }
    if ((m - n) > (0x7FFFFFFF - delta) ~/ (h + 1)) return null;
    delta += (m - n) * (h + 1);
    n = m;
    for (final c in cps) {
      if (c < n) {
        delta++;
        if (delta > 0x7FFFFFFF) return null;
      }
      if (c == n) {
        var q = delta;
        for (var k = _base; ; k += _base) {
          final t = k <= bias ? _tMin : (k >= bias + _tMax ? _tMax : k - bias);
          if (q < t) break;
          out.write(_digit(t + (q - t) % (_base - t)));
          q = (q - t) ~/ (_base - t);
        }
        out.write(_digit(q));
        bias = _adapt(delta, h + 1, h == b);
        delta = 0;
        h++;
      }
    }
    delta++;
    n++;
  }
  return out.toString();
}

/// RFC 3492 decoding of one label (without the `xn--` prefix). Returns
/// null on malformed input.
String? punycodeDecode(String input) {
  final out = <int>[];
  var n = _initialN;
  var i = 0;
  var bias = _initialBias;
  final basic = input.lastIndexOf('-');
  if (basic > 0) {
    for (final c in input.substring(0, basic).codeUnits) {
      if (c >= 0x80) return null;
      out.add(c);
    }
  }
  var pos = basic > 0 ? basic + 1 : 0;
  while (pos < input.length) {
    final oldi = i;
    var w = 1;
    for (var k = _base; ; k += _base) {
      if (pos >= input.length) return null;
      final c = input.codeUnitAt(pos++);
      final int digit;
      if (c >= 0x30 && c <= 0x39) {
        digit = c - 22;
      } else if (c >= 0x41 && c <= 0x5A) {
        digit = c - 0x41;
      } else if (c >= 0x61 && c <= 0x7A) {
        digit = c - 0x61;
      } else {
        return null;
      }
      if (digit > (0x7FFFFFFF - i) ~/ w) return null;
      i += digit * w;
      final t = k <= bias ? _tMin : (k >= bias + _tMax ? _tMax : k - bias);
      if (digit < t) break;
      if (w > 0x7FFFFFFF ~/ (_base - t)) return null;
      w *= _base - t;
    }
    bias = _adapt(i - oldi, out.length + 1, oldi == 0);
    if (i ~/ (out.length + 1) > 0x10FFFF - n) return null;
    n += i ~/ (out.length + 1);
    i %= out.length + 1;
    if (n > 0x10FFFF || (n >= 0xD800 && n <= 0xDFFF)) return null;
    out.insert(i, n);
    i++;
  }
  return String.fromCharCodes(out);
}
