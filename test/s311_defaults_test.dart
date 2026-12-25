// S3.11 items 3 + 4 — the first 6 SNIs selected and MASQUE over HTTP/2 by
// default (fresh installs and users who never changed them); an explicit
// user choice is never overridden; the engine argv carries both.
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/sni_catalog.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _args(CoreSettings core) => AetherArguments.build(
      protocol: ProtocolId.masque,
      core: core,
      filesDir: '/data/files',
      nativeLibraryDir: '/data/lib',
    );

String? _val(List<String> a, String f) {
  final i = a.indexOf(f);
  return i < 0 || i + 1 >= a.length ? null : a[i + 1];
}

CoreSettings _rt(CoreSettings c) => CoreSettings.fromJson(c.toJson());

void main() {
  final first6 = kMasqueSniPresets.take(6).toList();

  test('kill switches default ON', () {
    expect(kSniFirstSixDefault, isTrue);
    expect(kH2TransportDefault, isTrue);
  });

  group('item 3 — SNI: the first 6 of the list', () {
    test('fresh install: the first 6 presets, in list order, reach the engine', () {
      final c = CoreSettings();
      expect(first6.length, 6);
      expect(selectedSnis(c), first6);
      expect(c.sniExplicit, isFalse);
      expect(_val(_args(c), '--masque-sni'), first6.join(','));
      // and it survives a save / load
      expect(selectedSnis(_rt(c)), first6);
    });

    test('an old blob still on the one-name default migrates to the first 6', () {
      final c = CoreSettings.fromJson({
        'v': 3,
        'schema': 4,
        'masqueSnis': ['chatgpt.com'],
        'customSnis': <Object>[],
        'masqueSniOrder': ['chatgpt.com'],
      });
      expect(selectedSnis(c), first6);
      expect(c.sniExplicit, isFalse);
    });

    test('a blob with nothing saved (pre-SNI) takes the first 6', () {
      expect(selectedSnis(CoreSettings.fromJson({'v': 3})), first6);
    });

    test('an old blob with the user\'s own picks is kept and marked explicit', () {
      final c = CoreSettings.fromJson({
        'v': 3,
        'schema': 4,
        'masqueSnis': ['github.com', 'chess.com'],
        'customSnis': <Object>[],
      });
      expect(selectedSnis(c), ['github.com', 'chess.com']);
      expect(c.sniExplicit, isTrue);
      expect(selectedSnis(_rt(c)), ['github.com', 'chess.com']);
    });

    test('an explicitly emptied selection (0/6) stays empty', () {
      final c = CoreSettings.fromJson({
        'v': 3,
        'schema': 4,
        'masqueSnis': <String>[],
        'customSnis': <Object>[],
      });
      expect(selectedSnis(c), isEmpty);
      expect(c.sniExplicit, isTrue);
    });

    test('explicit marker: even the one-name selection is the user\'s choice', () {
      final c = CoreSettings.fromJson({
        'v': 3,
        'schema': 4,
        'masqueSnis': ['chatgpt.com'],
        'customSnis': <Object>[],
        'sniExplicit': true,
      });
      expect(selectedSnis(c), ['chatgpt.com']);
      expect(selectedSnis(_rt(c)), ['chatgpt.com']);
    });

    test('a user pick / unpick marks the selection explicit and it is kept', () {
      final c = CoreSettings();
      toggleSniFifo(c, first6.first); // unpick
      expect(c.sniExplicit, isTrue);
      final back = _rt(c);
      expect(selectedSnis(back), first6.sublist(1));
      expect(back.sniExplicit, isTrue);
    });
  });

  group('item 4 — MASQUE over HTTP/2 by default', () {
    test('fresh install: ON, and the engine gets --h2', () {
      final c = CoreSettings();
      expect(c.h2Transport, isTrue);
      expect(c.h2Explicit, isFalse);
      expect(_args(c), contains('--h2'));
      expect(_args(c), isNot(contains('--h3')));
    });

    test('old blobs without the marker take the new default (never changed)', () {
      expect(CoreSettings.fromJson({'v': 3, 'h2Transport': false}).h2Transport, isTrue);
      expect(CoreSettings.fromJson({'v': 3}).h2Transport, isTrue);
      expect(CoreSettings.fromJson(<String, dynamic>{}).h2Transport, isTrue);
    });

    test('an explicit user choice is respected both ways and survives a restart', () {
      final off = CoreSettings.fromJson({'v': 3, 'h2Transport': false, 'h2Explicit': true});
      expect(off.h2Transport, isFalse);
      expect(_args(off), contains('--h3'));
      expect(_rt(off).h2Transport, isFalse);
      final on = CoreSettings.fromJson({'v': 3, 'h2Transport': true, 'h2Explicit': true});
      expect(on.h2Transport, isTrue);
    });

    test('the Core-settings switch marks the choice explicit', () {
      final c = CoreSettings()
        ..h2Transport = false
        ..h2Explicit = true;
      final back = _rt(c);
      expect(back.h2Transport, isFalse);
      expect(back.h2Explicit, isTrue);
    });
  });

  test('a non-default value is written as explicit, so every save / load '
      'and settings COPY (IAPE / hybrid) keeps it', () {
    final h3 = CoreSettings(h2Transport: false);
    expect(h3.h2Explicit, isFalse);
    expect(h3.toJson()['h2Explicit'], isTrue);
    expect(_rt(h3).h2Transport, isFalse);
    expect(_rt(_rt(h3)), h3);
    final one = CoreSettings()..masqueSnis = ['grok.com'];
    expect(one.toJson()['sniExplicit'], isTrue);
    expect(selectedSnis(_rt(one)), ['grok.com']);
    // the defaults themselves stay unmarked (they keep following the
    // default until the user moves them)
    expect(CoreSettings().toJson()['h2Explicit'], isFalse);
    expect(CoreSettings().toJson()['sniExplicit'], isFalse);
  });
}
