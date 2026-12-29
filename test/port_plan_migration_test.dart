// Port plan 2 (Fox M4.3, owner decision): Fox SOCKS = 1824, HTTP proxy
// default = 1823 (unchanged), Tor HTTP front default 1824 -> 1826. The
// migration must NEVER silently change a user's own setting: a stored 1824
// whose provenance is unknown is kept and resolved at runtime (front not
// started + visible notice), see [resolveStoredTorHttpPort].
//
// Pure model tests (core_pro_settings.dart + core_settings.dart only); the
// adapter / registry / UI half is test/port_plan_runtime_test.dart.
import 'dart:convert';

import 'package:aethone/connection/core_pro_settings.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:flutter_test/flutter_test.dart';

/// A pre-plan-2 pro map exactly as an older build's toJson wrote it (every
/// key, no `torHttpPortOrigin`).
Map<String, dynamic> _legacyPro({required int torHttpPort, bool torHttp = false}) {
  final m = CoreProSettings().toJson()
    ..remove('torHttpPortOrigin')
    ..['torHttpPort'] = torHttpPort
    ..['torHttp'] = torHttp;
  return m;
}

/// load -> save, the way the app persists (CoreSettings blob, JSON text).
CoreProSettings _cycle(Object? pro) {
  final c = CoreSettings()..pro = CoreProSettings.fromJson(pro);
  final back = CoreSettings.fromJson(jsonDecode(c.encode()));
  return back.pro;
}

/// What an OLDER build (no port plan 2) does to a blob it loads and saves:
/// it reads torHttpPort as a plain int and drops every key it does not know.
Map<String, dynamic> _olderBuildResave(Map<String, dynamic> pro) =>
    Map<String, dynamic>.of(pro)..remove('torHttpPortOrigin');

void main() {
  group('port plan constants', () {
    test('Fox 1824, HTTP proxy 1823, Tor front 1826, Psiphon front 1825', () {
      expect(kFoxSocksPort, 1824);
      expect(kDefaultHttpProxyPort, 1823);
      expect(kDefaultTorHttpPort, 1826);
      expect(kDefaultPsiphonHttpPort, 1825);
      expect(kLegacyTorHttpPort, kFoxSocksPort);
      expect(kReservedLocalPorts, {1819, 1820, 1821, 1822, 1824});
    });
  });

  group('migration matrix (resolveStoredTorHttpPort)', () {
    test('M1 fresh install: 1826, origin default, written as default', () {
      final p = CoreProSettings();
      expect(p.torHttpPort, 1826);
      expect(p.torHttpPortOrigin, TorHttpPortOrigin.appDefault);
      expect(p.toJson()['torHttpPortOrigin'], 'default');
      expect(p.torHttpPortIssue, isNull);
      // a blob without any pro map / without the key = fresh
      expect(CoreProSettings.fromJson(null).torHttpPort, 1826);
      expect(CoreProSettings.fromJson(<String, dynamic>{}).torHttpPort, 1826);
      expect(CoreSettings.fromJson(jsonDecode(CoreSettings().encode())).pro.torHttpPort,
          1826);
    });

    test('M2 upgrade, default never touched, provable (no stored port): 1826',
        () {
      final m = _legacyPro(torHttpPort: 0)..remove('torHttpPort');
      final p = CoreProSettings.fromJson(m);
      expect(p.torHttpPort, 1826);
      expect(p.torHttpPortOrigin, TorHttpPortOrigin.appDefault);
      // a mistyped value is not a user choice either
      final bad = _legacyPro(torHttpPort: 0)..['torHttpPort'] = '1824';
      expect(CoreProSettings.fromJson(bad).torHttpPort, 1826);
    });

    test('M2b plan-2 blob, origin default: follows THIS build\'s default', () {
      // e.g. written by a future build whose default moved again
      final p = CoreProSettings.fromJson(
          {'torHttpPort': 1830, 'torHttpPortOrigin': 'default'});
      expect(p.torHttpPort, kDefaultTorHttpPort);
      expect(p.torHttpPortOrigin, TorHttpPortOrigin.appDefault);
    });

    test('M3 stored 1824 + user-edited flag: kept exactly, withheld at runtime',
        () {
      final p = CoreProSettings.fromJson(
          {'torHttp': true, 'torHttpPort': 1824, 'torHttpPortOrigin': 'user'});
      expect(p.torHttpPort, 1824);
      expect(p.torHttpPortOrigin, TorHttpPortOrigin.user);
      expect(p.torHttpPortIssue, LocalPortIssue.foxReserved);
      expect(p.torHttpBlockedByFox, isTrue);
      expect(p.toJson()['torHttpPort'], 1824);
      expect(p.toJson()['torHttpPortOrigin'], 'user');
    });

    test('M4 unknown-provenance 1824 (pre-plan-2 blob): NOT rewritten', () {
      for (final on in [false, true]) {
        final p = CoreProSettings.fromJson(_legacyPro(torHttpPort: 1824, torHttp: on));
        expect(p.torHttpPort, 1824, reason: 'torHttp=$on');
        expect(p.torHttpPortOrigin, TorHttpPortOrigin.legacy);
        expect(p.torHttp, on);
        expect(p.torHttpBlockedByFox, on);
        expect(p.toJson()['torHttpPortOrigin'], 'legacy');
      }
      // an unknown origin spelling (another build) is treated the same way
      final odd = CoreProSettings.fromJson(
          {'torHttpPort': 1824, 'torHttpPortOrigin': 'something-new'});
      expect(odd.torHttpPort, 1824);
      expect(odd.torHttpPortOrigin, TorHttpPortOrigin.legacy);
    });

    test('M5 custom value other than 1824 is untouched (with or without flag)',
        () {
      for (final port in [1024, 1825, 1826, 5000, 8118, 65535]) {
        final legacy = CoreProSettings.fromJson(_legacyPro(torHttpPort: port));
        expect(legacy.torHttpPort, port);
        expect(legacy.torHttpPortOrigin, TorHttpPortOrigin.user, reason: '$port');
        final flagged = CoreProSettings.fromJson(
            {'torHttpPort': port, 'torHttpPortOrigin': 'user'});
        expect(flagged.torHttpPort, port);
      }
      // other port settings are never touched by the Tor migration
      final m = _legacyPro(torHttpPort: 1824)
        ..['httpProxy'] = true
        ..['httpProxyPort'] = 9000
        ..['psiphonHttp'] = true
        ..['psiphonHttpPort'] = 1824;
      final p = CoreProSettings.fromJson(m);
      expect(p.httpProxyPort, 9000);
      expect(p.psiphonHttpPort, 1824, reason: 'kept; withheld at runtime');
      expect(p.psiphonHttpPortIssue, LocalPortIssue.foxReserved);
    });

    test('M6 idempotence: load/save twice gives the same blob, every case', () {
      final cases = <Object?>[
        null,
        <String, dynamic>{},
        _legacyPro(torHttpPort: 1824),
        _legacyPro(torHttpPort: 1824, torHttp: true),
        _legacyPro(torHttpPort: 5000, torHttp: true),
        _legacyPro(torHttpPort: 1826),
        {'torHttpPort': 1824, 'torHttpPortOrigin': 'user'},
        {'torHttpPort': 1830, 'torHttpPortOrigin': 'default'},
        {'torHttpPort': 1824, 'torHttpPortOrigin': 'legacy'},
      ];
      for (final c in cases) {
        final once = _cycle(c);
        final twice = _cycle(once.toJson());
        final thrice = _cycle(twice.toJson());
        expect(jsonEncode(twice.toJson()), jsonEncode(once.toJson()), reason: '$c');
        expect(jsonEncode(thrice.toJson()), jsonEncode(once.toJson()), reason: '$c');
        // and the pure resolver is a fixed point on its own output
        final r = resolveStoredTorHttpPort(
            storedPort: once.torHttpPort, storedOrigin: once.torHttpPortOrigin.wire);
        expect(r.port, once.torHttpPort);
        expect(r.origin, once.torHttpPortOrigin);
      }
    });

    test('M7 downgrade / rollback', () {
      // (a) an older build reads the plan-2 blob: torHttpPort is still a
      // plain int holding the REAL value (no sentinel encoding), so the old
      // reader sees exactly what the user had.
      for (final c in [
        CoreProSettings(),
        CoreProSettings.fromJson(_legacyPro(torHttpPort: 1824)),
        CoreProSettings()..setTorHttpPortByUser(5000),
      ]) {
        final j = c.toJson();
        expect(j['torHttpPort'], isA<int>());
        expect(j['torHttpPort'], c.torHttpPort);
      }
      // (b) the older build re-saves (drops torHttpPortOrigin), then the
      // user upgrades again: no value is ever changed.
      final legacy = CoreProSettings.fromJson(_legacyPro(torHttpPort: 1824));
      final back1 = CoreProSettings.fromJson(_olderBuildResave(legacy.toJson()));
      expect(back1.torHttpPort, 1824);
      expect(back1.torHttpPortOrigin, TorHttpPortOrigin.legacy);
      final user = CoreProSettings()..setTorHttpPortByUser(5000);
      final back2 = CoreProSettings.fromJson(_olderBuildResave(user.toJson()));
      expect(back2.torHttpPort, 5000);
      expect(back2.torHttpPortOrigin, TorHttpPortOrigin.user);
      // a never-touched 1826 that went through an older build keeps 1826
      // (it now counts as user-chosen: the only cost is that it would not
      // follow a FUTURE default move — conservative, documented)
      final fresh = CoreProSettings();
      final back3 = CoreProSettings.fromJson(_olderBuildResave(fresh.toJson()));
      expect(back3.torHttpPort, 1826);
      expect(back3.torHttpPortOrigin, TorHttpPortOrigin.user);
      // (c) a dev build that ran the old blind rewrite (a2441aba..e70d40f3)
      // saved 1826 without an origin: kept as 1826.
      expect(CoreProSettings.fromJson(_legacyPro(torHttpPort: 1826)).torHttpPort, 1826);
    });

    test('M8 user actions: typing marks user, the one-tap fix restores default',
        () {
      final p = CoreProSettings.fromJson(_legacyPro(torHttpPort: 1824, torHttp: true));
      expect(p.torHttpBlockedByFox, isTrue);
      p.useDefaultTorHttpPort();
      expect(p.torHttpPort, 1826);
      expect(p.torHttpPortOrigin, TorHttpPortOrigin.appDefault);
      expect(p.torHttpBlockedByFox, isFalse);
      expect(p.torHttpPortIssue, isNull);
      p.setTorHttpPortByUser(1826);
      expect(p.torHttpPortOrigin, TorHttpPortOrigin.user);
      expect(_cycle(p.toJson()).torHttpPort, 1826);
      // a user who deliberately types 1824 again is kept (and warned)
      p.setTorHttpPortByUser(1824);
      final again = _cycle(p.toJson());
      expect(again.torHttpPort, 1824);
      expect(again.torHttpPortOrigin, TorHttpPortOrigin.user);
      expect(again.torHttpBlockedByFox, isTrue);
    });

    test('M9 safety net: a field set directly is never lost to a default move',
        () {
      final p = CoreProSettings()..torHttpPort = 7000; // origin still default
      expect(p.effectiveTorHttpPortOrigin, TorHttpPortOrigin.user);
      final back = _cycle(p.toJson());
      expect(back.torHttpPort, 7000);
      expect(back.torHttpPortOrigin, TorHttpPortOrigin.user);
      final l = CoreProSettings.fromJson(_legacyPro(torHttpPort: 1824))
        ..torHttpPort = 1900;
      expect(_cycle(l.toJson()).torHttpPort, 1900);
    });

    test('M10 no user setting is deleted: every other pro key survives', () {
      final m = _legacyPro(torHttpPort: 1824, torHttp: true)
        ..['torCountry'] = 'de'
        ..['torStallSecs'] = 120
        ..['psiphonHttpPort'] = 9100
        ..['httpProxyPort'] = 9200;
      final out = _cycle(m).toJson();
      for (final k in m.keys) {
        expect(out.containsKey(k), isTrue, reason: k);
        expect(jsonEncode(out[k]), jsonEncode(m[k]), reason: k);
      }
      expect(out['torHttpPortOrigin'], 'legacy');
    });
  });

  group('localFrontPortIssue', () {
    test('mirrors what the adapter refuses to pass', () {
      expect(localFrontPortIssue(1824, 1823), LocalPortIssue.foxReserved);
      for (final p in [1819, 1820, 1821, 1822]) {
        expect(localFrontPortIssue(p, 1823), LocalPortIssue.appReserved);
      }
      expect(localFrontPortIssue(80, 1823), LocalPortIssue.outOfRange);
      expect(localFrontPortIssue(70000, 1823), LocalPortIssue.outOfRange);
      expect(localFrontPortIssue(1823, 1823), LocalPortIssue.clashesHttpProxy);
      expect(localFrontPortIssue(1826, 1823), isNull);
      expect(localFrontPortIssue(1825, 1823), isNull);
      for (var port = 1000; port < 1900; port++) {
        expect(
          localFrontPortIssue(port, 1823) == null,
          isValidHttpProxyPort(port) && port != 1823,
          reason: '$port',
        );
      }
    });
  });
}
