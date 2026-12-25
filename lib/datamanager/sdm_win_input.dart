/// S3.11 item 1 — the Windows «Limits» entry rules, kept apart from the
/// widgets so they are tested on their own and match what the engine
/// itself accepts (desktop_shared/sdm_model.cpp NormalizeAppId).
library;

/// The largest limit a user can type (1 PiB). A bigger number is a typo,
/// and above 2^63 Dart's `round()` silently clamps to int64 max.
const int kSdmMaxLimitBytes = 1 << 50;

const int _kMiB = 1024 * 1024;
const int _kGiB = 1024 * 1024 * 1024;

/// Persian (U+06F0..) and Arabic-Indic (U+0660..) digits to ASCII; the
/// Persian / Arabic decimal separator (٫) and a comma to a dot; spaces and
/// the thousands separator (٬) removed. A Persian keyboard on Windows types
/// «۱٫۵» — before S3.11 it was refused as «not a number».
String sdmNormalizeNumber(String raw) {
  final b = StringBuffer();
  for (final r in raw.trim().runes) {
    if (r >= 0x06F0 && r <= 0x06F9) {
      b.writeCharCode(0x30 + r - 0x06F0);
    } else if (r >= 0x0660 && r <= 0x0669) {
      b.writeCharCode(0x30 + r - 0x0660);
    } else if (r == 0x066B || r == 0x2C) {
      b.write('.');
    } else if (r == 0x066C || r == 0x20 || r == 0xA0 || r == 0x202F) {
      // thousands separator / spaces: dropped
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

/// The limit in bytes for [text] in [unit] (`MB` | `GB`, binary units —
/// the same 1024-based units as the Android editor), or null when it is not
/// a positive number, rounds to 0 bytes or exceeds [kSdmMaxLimitBytes].
int? sdmLimitBytes(String text, String unit) {
  final v = double.tryParse(sdmNormalizeNumber(text));
  if (v == null || !v.isFinite || v <= 0) return null;
  final bytes = v * (unit == 'GB' ? _kGiB : _kMiB);
  if (bytes > kSdmMaxLimitBytes) return null;
  final n = bytes.round();
  return n > 0 ? n : null;
}

/// A program path the way the engine keys apps, or null when it cannot be
/// one. Accepts what Windows users really paste: Explorer's «Copy as path»
/// (surrounding quotes), forward slashes, a UNC share (\\server\share\x.exe)
/// and the \\?\ long-path prefix — all of which the engine normalises
/// itself, but the pre-S3.11 check (`^[A-Za-z]:\\`) refused. A path that
/// ends in a separator (a folder) is refused.
String? sdmNormalizeAppPath(String raw) {
  var p = raw.trim();
  if (p.length >= 2 && p.startsWith('"') && p.endsWith('"')) p = p.substring(1, p.length - 1).trim();
  p = p.replaceAll('/', r'\');
  if (p.startsWith(r'\\?\')) p = p.substring(4);
  final drive = RegExp(r'^[A-Za-z]:\\[^\\]').hasMatch(p);
  final unc = RegExp(r'^\\\\[^\\]+\\[^\\]+\\[^\\]').hasMatch(p);
  if (!drive && !unc) return null;
  if (p.endsWith(r'\')) return null;
  if (p.contains(RegExp(r'[<>"|?*\x00-\x1f]'))) return null;
  return p;
}

/// The existing rule of [app] the usage row should open instead of a new
/// one (case-insensitive: the engine lower-cases app ids), or null.
Map<String, dynamic>? sdmRuleForApp(List<Map<String, dynamic>> rules, String app) {
  final k = app.toLowerCase().replaceAll('/', r'\');
  for (final r in rules) {
    if ((r['app'] as String? ?? '').toLowerCase() == k) return r;
  }
  return null;
}
