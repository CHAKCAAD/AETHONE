/// S3.10 (item 2) — the home counters of the Windows proxy modes: the
/// System Proxy front's session bytes, the plain Proxy mode's measured core
/// overhead relative to the session's first read, nothing when neither
/// source exists (never an estimate).
library;

import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ({int up, int down})? base;
  void keep(({int up, int down}) b) => base = b;
  setUp(() => base = null);

  test('System Proxy: the front bytes as they are', () {
    final r = PlatformEngineAdapter.proxyCountersFrom(
      {'front': true, 'frontUp': 120, 'frontDown': 4096, 'meter': true,
        'overheadUp': 9, 'overheadDown': 9},
      systemProxy: true, base: base, onBase: keep,
    );
    expect(r, (up: 120, down: 4096));
    expect(base, isNull);
  });

  test('System Proxy without a live front: no figure', () {
    expect(
      PlatformEngineAdapter.proxyCountersFrom(
        {'front': false, 'meter': true, 'overheadUp': 1, 'overheadDown': 1},
        systemProxy: true, base: base, onBase: keep,
      ),
      isNull,
    );
  });

  test('plain Proxy: the measured overhead minus the session baseline', () {
    final first = PlatformEngineAdapter.proxyCountersFrom(
      {'front': false, 'meter': true, 'overheadUp': 1000, 'overheadDown': 5000},
      systemProxy: false, base: base, onBase: keep,
    );
    expect(first, (up: 0, down: 0));
    expect(base, (up: 1000, down: 5000));
    final next = PlatformEngineAdapter.proxyCountersFrom(
      {'front': false, 'meter': true, 'overheadUp': 1500, 'overheadDown': 9000},
      systemProxy: false, base: base, onBase: keep,
    );
    expect(next, (up: 500, down: 4000));
  });

  test('plain Proxy: a meter restart re-bases instead of going negative', () {
    base = (up: 1000, down: 5000);
    final r = PlatformEngineAdapter.proxyCountersFrom(
      {'meter': true, 'overheadUp': 10, 'overheadDown': 20},
      systemProxy: false, base: base, onBase: keep,
    );
    expect(r, (up: 0, down: 0));
    expect(base, (up: 10, down: 20));
  });

  test('plain Proxy without the meter (no ETW): no figure', () {
    expect(
      PlatformEngineAdapter.proxyCountersFrom(
        {'front': false, 'meter': false},
        systemProxy: false, base: base, onBase: keep,
      ),
      isNull,
    );
  });
}
