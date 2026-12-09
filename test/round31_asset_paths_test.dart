// r31 — Windows MAX_PATH: every bundled asset path must be short, plain
// ASCII. Flutter percent-encodes non-ASCII asset names in flutter_assets
// (one Persian letter = 6 chars); the Persian-named design folders once
// produced ~280-char paths under the Windows bundle, which broke ISCC and
// would break an install under Program Files. The Windows installer CI
// enforces <= 150 chars on the real bundle; this test catches it earlier.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

List<String> _declaredAssets() {
  final lines = File('pubspec.yaml').readAsLinesSync();
  final out = <String>[];
  for (final l in lines) {
    final m = RegExp(r'^\s*-\s+(?:asset:\s+)?((?:assets|design)/\S.*?)\s*$')
        .firstMatch(l);
    if (m != null) out.add(m.group(1)!);
  }
  return out;
}

List<String> _expand(String entry) {
  if (!entry.endsWith('/')) return [entry];
  return Directory(entry)
      .listSync()
      .whereType<File>()
      .map((f) => f.path.replaceAll('\\', '/'))
      .toList();
}

void main() {
  test('every bundled asset is a short ASCII path under assets/ (fonts: design/fonts)', () {
    final declared = _declaredAssets();
    expect(declared, isNotEmpty);
    final offenders = <String>[];
    for (final entry in declared) {
      if (!(entry.startsWith('assets/') || entry.startsWith('design/fonts/'))) {
        offenders.add('outside assets/: $entry');
      }
      for (final path in _expand(entry)) {
        final shipped = 'data/flutter_assets/${Uri.encodeFull(path)}';
        if (RegExp(r'[^\x21-\x7E]').hasMatch(path)) {
          offenders.add('not plain ASCII (or has spaces): $path');
        }
        if (shipped.length > 150) {
          offenders.add('${shipped.length} chars: $shipped');
        }
        if (!File(path).existsSync()) offenders.add('missing: $path');
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('no non-runtime files ship from a declared asset directory', () {
    for (final entry in _declaredAssets().where((e) => e.endsWith('/'))) {
      for (final path in _expand(entry)) {
        expect(path, isNot(matches(RegExp(r'\.(md|txt\.bak|svg)$|readme', caseSensitive: false))),
            reason: '$path is not a runtime asset');
      }
    }
  });
}
