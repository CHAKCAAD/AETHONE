// S3.11 item 11 — every user-visible wording exists in all five languages
// (fa / en / ru / zh / tk): no locale map is missing a key, no locale is an
// alias of another (an English fallback), and the per-feature tables carry
// five entries per key.
import 'dart:io';

import 'package:aethone/datamanager/sdm_alert_watcher.dart';
import 'package:aethone/features/datamanager/win_quota_view.dart';
import 'package:aethone/features/settings/updates_page.dart';
import 'package:aethone/l10n/s310_strings.dart';
import 'package:flutter_test/flutter_test.dart';

const _locales = ['fa', 'en', 'ru', 'zh', 'tk'];

/// Key sets per locale of the const string maps in one Dart source file.
/// Recognised shapes: `const Map<String, String> _xxFa = {` (suffix Fa / En
/// / Ru / Zh / Tk), `static const Map<String, String> _fa = {` and a nested
/// `'fa': {` block. Entries are `'key':` at the start of a line.
Map<String, Set<String>> _maps(String path, List<String> aliases) {
  final blocks = <String, Set<String>>{};
  String? cur;
  final top = RegExp(
    r"^\s*(?:static )?const (?:Map<String, String> )?_\w*?(Fa|En|Ru|Zh|Tk)\s*=\s*(?:<String, String>)?\s*(\{|_\w+;)",
  );
  final stat = RegExp(
    r'^\s*static const Map<String, String> _(fa|en|ru|zh|tk) = \{',
  );
  final nested = RegExp(r"^    '(fa|en|ru|zh|tk)': \{");
  final key = RegExp(r"^\s*'([A-Za-z0-9_.]+)'\s*:");
  for (final l in File(path).readAsLinesSync()) {
    final n = nested.firstMatch(l);
    if (n != null) {
      cur = n.group(1);
      blocks.putIfAbsent(cur!, () => {});
      continue;
    }
    final t = top.firstMatch(l);
    if (t != null) {
      final loc = t.group(1)!.toLowerCase();
      if (t.group(2) != '{') {
        aliases.add('$path: $loc = ${t.group(2)}');
        cur = null;
      } else {
        cur = loc;
        blocks.putIfAbsent(loc, () => {});
      }
      continue;
    }
    final s = stat.firstMatch(l);
    if (s != null) {
      cur = s.group(1);
      blocks.putIfAbsent(cur!, () => {});
      continue;
    }
    if (cur == null) continue;
    final k = key.firstMatch(l);
    if (k != null && !k.group(1)!.startsWith('_')) {
      blocks[cur]!.add(k.group(1)!);
    }
  }
  return blocks;
}

void main() {
  test('every l10n map file: all five locales, every key, no alias', () {
    final files = [
      ...Directory('lib/l10n')
          .listSync()
          .whereType<File>()
          .map((f) => f.path)
          .where((p) => p.endsWith('.dart')),
      'lib/analytics/traffic_strings.dart',
      'lib/datamanager/dm_strings.dart',
    ]..sort();
    final aliases = <String>[];
    final problems = <String>[];
    var checked = 0;
    for (final f in files) {
      final m = _maps(f, aliases);
      if (m.isEmpty) continue;
      checked++;
      final all = m.values.fold<Set<String>>({}, (a, b) => a..addAll(b));
      for (final loc in _locales) {
        final missing = all.difference(m[loc] ?? const {});
        if (missing.isNotEmpty) {
          problems.add(
            '$f [$loc] misses ${missing.length}: ${missing.take(8).join(', ')}',
          );
        }
      }
    }
    expect(checked, greaterThanOrEqualTo(20));
    expect(
      aliases,
      isEmpty,
      reason: 'a locale must not be another locale\'s map',
    );
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('S310Strings: all five locales carry every key', () {
    final t = S310Strings.table;
    final all = t.values.expand((m) => m.keys).toSet();
    for (final loc in _locales) {
      expect(t[loc]?.keys.toSet(), all, reason: loc);
    }
  });

  test('Windows Limits screen wording: five non-empty entries per key', () {
    final t = winQuotaStringTables();
    expect(t.length, greaterThan(150));
    for (final e in t.entries) {
      expect(e.value.length, 5, reason: e.key);
      for (final v in e.value) {
        expect(v.trim(), isNotEmpty, reason: e.key);
      }
    }
  });

  test('data-limit alert + Windows updater wording: all five locales', () {
    for (final loc in _locales) {
      expect(
        kSdmAlertWords[loc]?.keys.toSet(),
        kSdmAlertWords['en']!.keys.toSet(),
        reason: loc,
      );
    }
    for (final e in windowsUpdaterStrings.entries) {
      expect(e.value.keys.toSet(), _locales.toSet(), reason: e.key);
    }
  });

  test('placeholders survive translation', () {
    final ph = RegExp(r'\{[a-zA-Z]+\}');
    final s310 = S310Strings.table;
    for (final k in s310['en']!.keys) {
      final want = ph.allMatches(s310['en']![k]!).map((m) => m[0]).toSet();
      for (final loc in _locales) {
        expect(
          ph.allMatches(s310[loc]![k]!).map((m) => m[0]).toSet(),
          want,
          reason: '$k/$loc',
        );
      }
    }
    for (final k in kSdmAlertWords['en']!.keys) {
      final want = ph
          .allMatches(kSdmAlertWords['en']![k]!)
          .map((m) => m[0])
          .toSet();
      for (final loc in _locales) {
        expect(
          ph.allMatches(kSdmAlertWords[loc]![k]!).map((m) => m[0]).toSet(),
          want,
          reason: '$k/$loc',
        );
      }
    }
  });
}
