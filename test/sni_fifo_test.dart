// SNI Scanner 2.2 — manual FIFO selection (cap 6), its persistence and
// the migration of pre-2.2 blobs that carry no pick order.
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/sni_catalog.dart';

CoreSettings restart(CoreSettings c) => CoreSettings.fromJson(c.toJson());

const p = kMasqueSniPresets;

void main() {
  CoreSettings empty() => CoreSettings()..masqueSnis = [];

  test('up to six: appended in pick order', () {
    final c = empty();
    for (final n in p.take(6)) {
      expect(toggleSniFifo(c, n).outcome, SniToggleOutcome.selected);
    }
    expect(selectedSnis(c), p.take(6).toList());
    expect(c.sniSelectionOrder, p.take(6).toList());
  });

  test('7th evicts the OLDEST pick (not alpha/latency/screen order)', () {
    final c = empty();
    // picked in a non-alphabetical, non-list order
    final picks = [p[5], p[2], p[9], p[0], p[7], p[3]];
    for (final n in picks) {
      toggleSniFifo(c, n);
    }
    final r = toggleSniFifo(c, p[11]);
    expect(r.outcome, SniToggleOutcome.replaced);
    expect(r.evicted, p[5]);
    expect(r.added, p[11]);
    expect(selectedSnis(c), [...picks.skip(1), p[11]]);
    expect(selectedSnis(c).length, 6);
  });

  test('8th and 9th keep evicting the next oldest; never more than six', () {
    final c = empty();
    for (final n in p.take(6)) {
      toggleSniFifo(c, n);
    }
    expect(toggleSniFifo(c, p[6]).evicted, p[0]);
    expect(toggleSniFifo(c, p[7]).evicted, p[1]);
    expect(toggleSniFifo(c, p[8]).evicted, p[2]);
    expect(selectedSnis(c), [p[3], p[4], p[5], p[6], p[7], p[8]]);
    for (var i = 9; i < p.length; i++) {
      toggleSniFifo(c, p[i]);
      expect(selectedSnis(c).length, lessThanOrEqualTo(kMaxMasqueSnis));
    }
  });

  test('reselecting a selected name never duplicates (it deselects)', () {
    final c = empty();
    toggleSniFifo(c, p[0]);
    toggleSniFifo(c, p[1]);
    expect(toggleSniFifo(c, 'CHATGPT.COM.').outcome, SniToggleOutcome.deselected);
    expect(selectedSnis(c), [p[1]]);
    expect(c.masqueSnis.where((n) => n == p[1]).length, 1);
  });

  test('unselect removes from FIFO; a later reselect is the NEWEST pick', () {
    final c = empty();
    for (final n in p.take(6)) {
      toggleSniFifo(c, n);
    }
    toggleSniFifo(c, p[0]); // unselect oldest
    expect(c.sniSelectionOrder, p.sublist(1, 6));
    toggleSniFifo(c, p[0]); // back → newest
    expect(c.sniSelectionOrder.last, p[0]);
    // a 7th now evicts p[1] (the oldest), not p[0]
    expect(toggleSniFifo(c, p[6]).evicted, p[1]);
  });

  test('FIFO order survives a restart', () {
    final c = empty();
    for (final n in [p[4], p[1], p[3]]) {
      toggleSniFifo(c, n);
    }
    final back = restart(c);
    expect(back.sniSelectionOrder, [p[4], p[1], p[3]]);
    expect(restart(back), back, reason: 'stable across round trips');
  });

  test('migration: a pre-2.2 blob (no order key) keeps its list order as '
      'the pick order, deterministically', () {
    final blob = CoreSettings()
      ..masqueSnis = [p[3], p[0], p[8], p[2], p[6], p[1]];
    final json = blob.toJson()..remove('masqueSniOrder');
    final a = CoreSettings.fromJson(json);
    final b = CoreSettings.fromJson(json);
    expect(a.sniSelectionOrder, [p[3], p[0], p[8], p[2], p[6], p[1]]);
    expect(b.sniSelectionOrder, a.sniSelectionOrder);
    expect(toggleSniFifo(a, p[10]).evicted, p[3]);
  });

  test('migration: a partial / junk order is reconciled (unknown and '
      'unselected dropped, missing appended in core order)', () {
    final json = (CoreSettings()..masqueSnis = [p[0], p[1], p[2]]).toJson()
      ..['masqueSniOrder'] = [p[2], 'not a host', p[9], 7, p[2]];
    final c = CoreSettings.fromJson(json);
    expect(c.sniSelectionOrder, [p[2], p[0], p[1]]);
  });

  test('a write that only touches masqueSnis keeps the order consistent', () {
    final c = empty();
    toggleSniFifo(c, p[0]);
    toggleSniFifo(c, p[1]);
    c.masqueSni = p[5]; // legacy single-name setter
    expect(c.sniSelectionOrder, [p[5]]);
  });

  test('mixed with Top 6: a manual 7th evicts the lowest-ranked auto pick', () {
    final c = empty();
    final ranked = [p[9], p[4], p[7], p[1], p[3], p[0]];
    applyTopSnis(c, ranked);
    final r = toggleSniFifo(c, p[12]);
    expect(r.evicted, p[0], reason: 'rank #6 is the oldest pick');
    expect(selectedSnis(c), [p[9], p[4], p[7], p[1], p[3], p[12]]);
    expect(toggleSniFifo(c, p[13]).evicted, p[3]);
    final back = restart(c);
    expect(back.sniSelectionOrder, c.sniSelectionOrder);
    expect(selectedSnis(back), selectedSnis(c));
  });

  test('custom rename keeps the pick age; delete drops it from FIFO', () {
    final c = empty();
    addCustomSni(c, 'one.example.com');
    addCustomSni(c, 'two.example.com');
    toggleSniFifo(c, 'one.example.com');
    toggleSniFifo(c, p[0]);
    final id = c.customSnis.first.id;
    editCustomSni(c, id, 'uno.example.com');
    expect(c.sniSelectionOrder, ['uno.example.com', p[0]]);
    deleteCustomSni(c, id);
    expect(c.sniSelectionOrder, [p[0]]);
    expect(selectedSnis(c), [p[0]]);
  });
}
