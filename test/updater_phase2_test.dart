/// In-app updater phase 2: transport policy (host allowlist, redirects),
/// check bookkeeping (attempt vs success, backoff, Retry-After /
/// X-RateLimit-Reset, single flight), version policy, strict Range /
/// resume / cancel / retry / disk space, verification additions, the
/// release checksum script and the pin's two copies.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aethone/core/app_meta.dart';
import 'package:aethone/updater/signing_pin.dart';
import 'package:aethone/updater/update_controller.dart';
import 'package:aethone/updater/update_http.dart';
import 'package:aethone/updater/update_models.dart';
import 'package:aethone/updater/update_platform.dart';
import 'package:aethone/updater/update_policy.dart';
import 'package:aethone/updater/update_service.dart';

import 'support/fake_updater.dart';

const _sha = '6d66beb72371ce4bf36d012df2de43704eec709beb7378f21338bc75cddf4d3e';
const _apk = 'aethone-1.0.6-arm64-v8a.apk';

Future<UpdateService> _svc(
  FakeUpdateHttp http,
  FakeUpdaterPlatform platform, {
  DateTime Function()? clock,
  List<Duration>? sleeps,
}) async {
  SharedPreferences.setMockInitialValues({});
  return UpdateService(
    http: http,
    platform: platform,
    prefs: SharedPreferences.getInstance(),
    clock: clock,
    sleep: (d) async => sleeps?.add(d),
  );
}

UpdateHttpResponse _bytes(
  int status,
  List<int> b, {
  Map<String, String> headers = const {},
  int? contentLength,
}) => UpdateHttpResponse(
  statusCode: status,
  headers: headers,
  body: Stream.value(b),
  contentLength: contentLength ?? b.length,
);

ReleaseAsset _asset({int size = 10}) =>
    ReleaseInfo.fromJson(releaseJson(apkSize: size)).assetNamed(_apk)!;

void main() {
  // ------------------------------------------------------------------ HTTP
  group('host allowlist + redirects', () {
    test('only https:443 on the four GitHub hosts', () {
      bool ok(String u) => isAllowedUpdateHost(Uri.parse(u));
      expect(ok('https://api.github.com/repos/x'), isTrue);
      expect(ok('https://github.com/CHAKCAAD/AETHONE/releases/download/v1/a.apk'), isTrue);
      expect(ok('https://objects.githubusercontent.com/x'), isTrue);
      expect(ok('https://release-assets.githubusercontent.com/x'), isTrue);
      expect(ok('https://GITHUB.com/x'), isTrue);
      expect(ok('http://github.com/x'), isFalse, reason: 'no plain http');
      expect(ok('https://github.com:8443/x'), isFalse, reason: 'port 443 only');
      expect(ok('https://github.com:443/x'), isTrue);
      expect(ok('https://user:pw@github.com/x'), isFalse, reason: 'no userinfo');
      expect(ok('https://raw.githubusercontent.com/x'), isFalse,
          reason: 'not every *.githubusercontent.com is needed');
      expect(ok('https://github.com.evil.example/x'), isFalse);
      expect(ok('https://evilgithub.com/x'), isFalse);
      expect(ok('https://githubusercontent.com/x'), isFalse);
    });

    test('every hop is re-validated; no downgrade; limit; no credentials', () async {
      final seen = <(Uri, Map<String, String>)>[];
      var plan = <UpdateHttpResponse Function(Uri)>[];
      final core = UpdateHttpCore((u, h, t) async {
        seen.add((u, h));
        return plan.removeAt(0)(u);
      });
      UpdateHttpResponse redirect(String loc, [int code = 302]) =>
          emptyResponse(code, headers: {'location': loc});

      // github.com → objects.githubusercontent.com (the real v1.0.5 path)
      plan = [
        (_) => redirect('https://objects.githubusercontent.com/github-production-release-asset/1'),
        (_) => _bytes(200, [1, 2, 3]),
      ];
      final ok = await core.get(
        Uri.parse('https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.5/$_apk'),
        headers: {'Authorization': 'token x', 'cookie': 'c', 'range': 'bytes=5-'},
      );
      expect(ok.statusCode, 200);
      expect(seen.length, 2);
      for (final (_, h) in seen) {
        expect(h.containsKey('authorization'), isFalse);
        expect(h.containsKey('cookie'), isFalse);
        expect(h['accept-encoding'], 'identity');
        expect(h['range'], 'bytes=5-');
      }

      for (final bad in [
        'http://objects.githubusercontent.com/x', // downgrade
        'https://evil.example/x',
        'https://objects.githubusercontent.com:444/x',
        '',
      ]) {
        seen.clear();
        plan = [(_) => redirect(bad)];
        await expectLater(
          core.get(Uri.parse('https://github.com/a')),
          throwsA(isA<DisallowedUpdateUrl>()),
          reason: bad,
        );
      }

      // relative Location resolves against the current hop
      plan = [(_) => redirect('/b', 301), (_) => _bytes(200, [9])];
      seen.clear();
      await core.get(Uri.parse('https://github.com/a'));
      expect(seen.last.$1.toString(), 'https://github.com/b');

      // redirect loop → limit
      plan = List.generate(maxUpdateRedirects + 2, (_) => (_) => redirect('https://github.com/a'));
      await expectLater(
        core.get(Uri.parse('https://github.com/a')),
        throwsA(isA<DisallowedUpdateUrl>()),
      );
      // a disallowed START url never leaves the device
      seen.clear();
      await expectLater(
        core.get(Uri.parse('https://example.com/a')),
        throwsA(isA<DisallowedUpdateUrl>()),
      );
      expect(seen, isEmpty);
    });

    test('response size caps (declared and streamed)', () async {
      final big = UpdateHttpResponse(
        statusCode: 200, headers: const {}, body: Stream.value([1]), contentLength: 5000);
      await expectLater(big.readAll(maxBytes: 100), throwsA(isA<HttpException>()));
      final streamed = UpdateHttpResponse(
        statusCode: 200, headers: const {},
        body: Stream.fromIterable([List.filled(60, 1), List.filled(60, 1)]));
      await expectLater(streamed.readAll(maxBytes: 100), throwsA(isA<HttpException>()));
    });

    test('the check maps a disallowed redirect to its own failure', () async {
      final svc = await _svc(
        FakeUpdateHttp((u, h) => throw const DisallowedUpdateUrl('nope')),
        FakeUpdaterPlatform(),
      );
      await expectLater(
        svc.check(),
        throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.disallowedRedirect)),
      );
    });
  });

  // --------------------------------------------------------------- version
  group('version policy', () {
    test('strict tags; build metadata ignored; prerelease / draft skipped', () {
      expect(SemVer.tryParse('v1.0', strict: true), isNull);
      expect(SemVer.tryParse('vv1.0.5', strict: true), isNull);
      expect(SemVer.tryParse('1.0.5.1', strict: true), isNull);
      expect(SemVer.tryParse('v1.0.5', strict: true)!.core, '1.0.5');
      final r = ReleaseInfo.fromJson({...releaseJson(), 'tag_name': 'v1.0'});
      expect(r.isStable, isFalse, reason: 'incomplete tag is invalid');
      expect(ReleaseInfo.fromJson({...releaseJson(), 'tag_name': 'v1.0.4-windows'}).isStable, isFalse);
      expect(ReleaseInfo.fromJson(releaseJson(draft: true)).isStable, isFalse);
      expect(ReleaseInfo.fromJson(releaseJson(prerelease: true)).isStable, isFalse);
      final i = SemVer.tryParse('1.0.5+6')!;
      expect(isNewerVersion(SemVer.tryParse('v1.0.5+7')!, i), isFalse,
          reason: 'same versionName, higher build: never offered');
      expect(isNewerVersion(SemVer.tryParse('v1.0.5')!, i), isFalse, reason: 'equal');
      expect(isNewerVersion(SemVer.tryParse('v1.0.6+1')!, i), isTrue);
      expect(isNewerVersion(SemVer.tryParse('v1.0.4')!, i), isFalse);
    });

    test('split-per-abi versionCode → pubspec build number', () {
      expect(buildNumberFromVersionCode(2006), 6); // real 1.0.5 arm64
      expect(buildNumberFromVersionCode(1006), 6); // armeabi-v7a
      expect(buildNumberFromVersionCode(4006), 6); // x86_64
      expect(buildNumberFromVersionCode(7), 7);
    });

    test('installed version uses the real versionCode (2006 → 1.0.5+6)', () async {
      final svc = await _svc(FakeUpdateHttp((u, h) => jsonResponse(releaseJson(version: '1.0.5'))),
          FakeUpdaterPlatform(versionCode: 2006));
      final r = await svc.check();
      expect(r.installedVersion.toString(), '1.0.5+6');
      expect(r.updateAvailable, isFalse, reason: 'equal version → up to date');
    });

    test('this branch: app_meta build == pubspec (1.0.6+8: versionCode 2008 > 1.0.5 = 2006)', () {
      final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
      expect(line.split(':').last.trim(), '$appVersion+$appBuildNumber');
      expect(2000 + appBuildNumber, greaterThan(2006));
    });
  });

  // ------------------------------------------------------- check bookkeeping
  group('auto check: attempt vs success, backoff, hints', () {
    final t0 = DateTime.utc(2026, 12, 13, 12);

    test('pure backoff: 15 min doubling, capped', () {
      expect(backoffForFailures(0), Duration.zero);
      expect(backoffForFailures(1), const Duration(minutes: 15));
      expect(backoffForFailures(2), const Duration(minutes: 30));
      expect(backoffForFailures(3), const Duration(hours: 1));
      expect(backoffForFailures(5), autoBackoffCap);
      expect(backoffForFailures(50), autoBackoffCap);
      // a later server hint wins, clamped to 24 h
      expect(nextRetryAfterFailure(now: t0, failures: 1, serverHint: t0.add(const Duration(hours: 2))),
          t0.add(const Duration(hours: 2)));
      expect(nextRetryAfterFailure(now: t0, failures: 1, serverHint: t0.add(const Duration(days: 9))),
          t0.add(maxServerRetryHint));
      expect(nextRetryAfterFailure(now: t0, failures: 3, serverHint: t0.add(const Duration(minutes: 1))),
          t0.add(const Duration(hours: 1)));
    });

    test('shouldAutoCheck honours backoff and success only', () {
      expect(shouldAutoCheck(enabled: true, now: t0,
          nextRetryAt: t0.add(const Duration(minutes: 1))), isFalse);
      expect(shouldAutoCheck(enabled: true, now: t0,
          nextRetryAt: t0.subtract(const Duration(minutes: 1))), isTrue);
      // absurd future retry (clock moved back): ignored
      expect(shouldAutoCheck(enabled: true, now: t0,
          nextRetryAt: t0.add(const Duration(days: 30))), isTrue);
      expect(shouldAutoCheck(enabled: false, now: t0), isFalse);
    });

    test('Retry-After (seconds, HTTP-date) and X-RateLimit-Reset', () {
      expect(retryHintFromHeaders({'retry-after': '120'}, t0), t0.add(const Duration(seconds: 120)));
      expect(retryHintFromHeaders({'retry-after': 'Sun, 13 Dec 2026 13:00:00 GMT'}, t0),
          DateTime.utc(2026, 12, 13, 13));
      final reset = t0.add(const Duration(minutes: 40)).millisecondsSinceEpoch ~/ 1000;
      expect(retryHintFromHeaders({'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '$reset'}, t0),
          t0.add(const Duration(minutes: 40)));
      expect(retryHintFromHeaders({'x-ratelimit-remaining': '12', 'x-ratelimit-reset': '$reset'}, t0), isNull);
      expect(retryHintFromHeaders({'retry-after': 'garbage'}, t0), isNull);
      expect(isRateLimitResponse(429, const {}), isTrue);
      expect(isRateLimitResponse(403, {'x-ratelimit-remaining': '0'}), isTrue);
      expect(isRateLimitResponse(403, const {}), isFalse);
    });

    test('failures never stamp success; success clears the backoff', () async {
      var now = t0;
      var mode = 'timeout';
      final http = FakeUpdateHttp((u, h) {
        switch (mode) {
          case 'timeout':
            throw TimeoutException('slow');
          case '503':
            return emptyResponse(503);
          case 'ratelimit':
            final reset = now.add(const Duration(hours: 3)).millisecondsSinceEpoch ~/ 1000;
            return emptyResponse(403, headers: {'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '$reset'});
          case 'badjson':
            return textResponse('{"tag_name": "v1.0.6"'); // truncated
          case 'incomplete':
            return jsonResponse({'tag_name': 'v1.0.6'}); // no assets list
          default:
            return jsonResponse(releaseJson(), headers: {'etag': '"e1"'});
        }
      });
      final svc = await _svc(http, FakeUpdaterPlatform(), clock: () => now);
      Future<void> fails() async {
        try {
          await svc.check();
          fail('expected a failure');
        } on UpdateException {
          // expected
        }
      }

      await fails();
      expect(await svc.lastSuccessfulCheck(), isNull);
      expect(await svc.lastCheckAttempt(), t0.toLocal());
      expect(await svc.consecutiveFailures(), 1);
      expect(await svc.autoCheckDue(), isFalse, reason: '15 min backoff');
      now = t0.add(const Duration(minutes: 16));
      expect(await svc.autoCheckDue(), isTrue);
      mode = '503';
      await fails();
      expect(await svc.consecutiveFailures(), 2);
      expect((await svc.nextRetryAt())!.toUtc(), now.add(const Duration(minutes: 30)));
      mode = 'ratelimit';
      await fails();
      expect((await svc.nextRetryAt())!.toUtc(), now.add(const Duration(hours: 3)),
          reason: 'X-RateLimit-Reset beats the 1 h backoff');
      for (final m in ['badjson', 'incomplete']) {
        mode = m;
        try {
          await svc.check();
          fail(m);
        } on UpdateException catch (e) {
          expect(e.failure, UpdateFailure.invalidResponse, reason: m);
        }
      }
      expect(await svc.lastSuccessfulCheck(), isNull);
      mode = 'ok';
      now = now.add(const Duration(hours: 5));
      await svc.check();
      expect((await svc.lastSuccessfulCheck())!.toUtc(), now);
      expect(await svc.consecutiveFailures(), 0);
      expect(await svc.nextRetryAt(), isNull);
      expect(await svc.autoCheckDue(), isFalse, reason: '24 h after a success');
    });

    test('404 = no stable release is a SUCCESS', () async {
      final svc = await _svc(FakeUpdateHttp((u, h) => emptyResponse(404)), FakeUpdaterPlatform(),
          clock: () => t0);
      final r = await svc.check();
      expect(r.noStableRelease, isTrue);
      expect(r.updateAvailable, isFalse);
      expect((await svc.lastSuccessfulCheck())!.toUtc(), t0);
    });

    test('304 with a valid cache is a success; a corrupt cache is not', () async {
      var n = 0;
      final http = FakeUpdateHttp((u, h) => n++ == 0
          ? jsonResponse(releaseJson(), headers: {'etag': '"e"'})
          : emptyResponse(304));
      final svc = await _svc(http, FakeUpdaterPlatform(), clock: () => t0);
      await svc.check();
      final r = await svc.check();
      expect(r.fromCache, isTrue);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(UpdatePrefKeys.releaseJson, '{broken');
      await expectLater(svc.check(),
          throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.invalidResponse)));
      expect(prefs.getString(UpdatePrefKeys.etag), isNull, reason: 'cache dropped');
    });

    test('legacy phase-1 stamp counts as an attempt, never as a success', () async {
      SharedPreferences.setMockInitialValues({UpdatePrefKeys.legacyLastCheckMs: t0.millisecondsSinceEpoch});
      final svc = UpdateService(
        http: FakeUpdateHttp((u, h) => throw const SocketException('x')),
        platform: FakeUpdaterPlatform(),
        prefs: SharedPreferences.getInstance(),
        clock: () => t0.add(const Duration(hours: 1)),
      );
      expect(await svc.lastSuccessfulCheck(), isNull);
      expect(await svc.lastCheckAttempt(), isNotNull);
      expect(await svc.autoCheckDue(), isTrue);
    });

    test('single flight: concurrent checks share one request', () async {
      final gate = Completer<void>();
      final http = FakeUpdateHttp((u, h) async {
        await gate.future;
        return jsonResponse(releaseJson());
      });
      final svc = await _svc(http, FakeUpdaterPlatform());
      final a = svc.check();
      final b = svc.check();
      final c = UpdateController(service: svc);
      final c1 = c.checkNow();
      final c2 = c.checkNow();
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await Future.wait([a, b, c1, c2]);
      expect(http.requests.length, 1);
      expect(identical(await a, await b), isTrue);
    });

    test('auto check runs once per app run, only when due', () async {
      final http = FakeUpdateHttp((u, h) => jsonResponse(releaseJson()));
      final svc = await _svc(http, FakeUpdaterPlatform(), clock: () => t0);
      final c = UpdateController(service: svc);
      expect(await c.autoCheckOnStart(), isNotNull);
      expect(await c.autoCheckOnStart(), isNull, reason: 'rebuild / resume / locale change');
      expect(http.requests.length, 1);
      // a fresh process 1 h later: success < 24 h → no request
      final c2 = UpdateController(service: svc);
      expect(await c2.autoCheckOnStart(), isNull);
      expect(http.requests.length, 1);
      // toggle off → never
      await svc.setAutoCheckEnabled(false);
      final c3 = UpdateController(service: svc);
      expect(await c3.autoCheckOnStart(), isNull);
      expect(http.requests.length, 1);
      // manual check is never throttled
      await c3.checkNow();
      expect(http.requests.length, 2);
    });

    test('old-key / debug install → not upgradeable, nothing downloaded', () async {
      final http = FakeUpdateHttp((u, h) => jsonResponse(releaseJson()));
      const old = 'EB:F3:9C:82:FD:46:D5:A4:46:91:AA:08:CE:9A:3A:B6:90:68:74:AE:9D:54:D6:E4:30:64:75:6F:38:6D:1C:79';
      final platform = FakeUpdaterPlatform(signers: [old], updatesDir: '/tmp/never');
      final c = UpdateController(service: await _svc(http, platform));
      await c.checkNow();
      expect(c.phase, UpdatePhase.notUpgradeable);
      await c.download();
      expect(c.phase, UpdatePhase.notUpgradeable);
      expect(http.requests.length, 1, reason: 'no checksum / APK request');
      expect(platform.launched, isEmpty);
    });
  });

  // -------------------------------------------------------------- download
  group('download: Range / resume / cancel / retry / space', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('upd2'));
    tearDown(() async => dir.delete(recursive: true));
    final payload = List<int>.generate(10, (i) => i + 1);

    test('strict Content-Range parsing', () {
      final r = ContentRange.tryParse('bytes 4-9/10')!;
      expect((r.start, r.end, r.total, r.length), (4, 9, 10, 6));
      for (final bad in ['bytes 4-9/*', 'bytes 9-4/10', 'bytes 4-10/10', 'bytes=4-9/10',
          'items 4-9/10', 'bytes -1-9/10', 'bytes 4-9/10x', '', 'bytes 4-9']) {
        expect(ContentRange.tryParse(bad), isNull, reason: bad);
      }
      expect(ContentRange.tryParse(null), isNull);
    });

    test('resume sends Range + identity; 206 appends; byte counts match', () async {
      await File('${dir.path}/$_apk.part').writeAsBytes(payload.sublist(0, 4));
      final svc = await _svc(
        FakeUpdateHttp((u, h) {
          expect(h['range'], 'bytes=4-');
          expect(h['accept-encoding'], 'identity');
          return _bytes(206, payload.sublist(4), headers: {'content-range': 'bytes 4-9/10'});
        }),
        FakeUpdaterPlatform()..sha256 = _sha,
      );
      final f = await svc.download(_asset(), dir.path, onProgress: (_, _) {}, expectedSha256: _sha);
      expect(await f.readAsBytes(), payload);
      expect(File('${dir.path}/$_apk.part').existsSync(), isFalse, reason: 'renamed');
    });

    test('206 whose Content-Length disagrees with the range → restart', () async {
      await File('${dir.path}/$_apk.part').writeAsBytes(payload.sublist(0, 4));
      var n = 0;
      final svc = await _svc(
        FakeUpdateHttp((u, h) => n++ == 0
            ? _bytes(206, payload.sublist(4), headers: {'content-range': 'bytes 4-9/10'}, contentLength: 5)
            : _bytes(200, payload)),
        FakeUpdaterPlatform(),
      );
      final f = await svc.download(_asset(), dir.path, onProgress: (_, _) {});
      expect(await f.readAsBytes(), payload);
      expect(n, 2);
    });

    test('206 for a request without Range is not trusted', () async {
      var n = 0;
      final svc = await _svc(
        FakeUpdateHttp((u, h) => n++ == 0
            ? _bytes(206, payload, headers: {'content-range': 'bytes 0-9/10'})
            : _bytes(200, payload)),
        FakeUpdaterPlatform(),
      );
      await svc.download(_asset(), dir.path, onProgress: (_, _) {});
      expect(n, 2);
    });

    test('416 with a stale part → restart from zero', () async {
      await File('${dir.path}/$_apk.part').writeAsBytes(payload.sublist(0, 4));
      final ranges = <String?>[];
      final svc = await _svc(
        FakeUpdateHttp((u, h) {
          ranges.add(h['range']);
          return ranges.length == 1
              ? emptyResponse(416, headers: {'content-range': 'bytes */10'})
              : _bytes(200, payload);
        }),
        FakeUpdaterPlatform(),
      );
      final f = await svc.download(_asset(), dir.path, onProgress: (_, _) {});
      expect(await f.readAsBytes(), payload);
      expect(ranges, ['bytes=4-', null]);
    });

    test('short body (connection closed early) resumes', () async {
      final ranges = <String?>[];
      final svc = await _svc(
        FakeUpdateHttp((u, h) {
          ranges.add(h['range']);
          return ranges.length == 1
              ? _bytes(200, payload.sublist(0, 6), contentLength: -1)
              : _bytes(206, payload.sublist(6), headers: {'content-range': 'bytes 6-9/10'});
        }),
        FakeUpdaterPlatform(),
      );
      final f = await svc.download(_asset(), dir.path, onProgress: (_, _) {});
      expect(await f.readAsBytes(), payload);
      expect(ranges, [null, 'bytes=6-']);
    });

    test('hash mismatch on the completed .part → deleted, never renamed', () async {
      final svc = await _svc(FakeUpdateHttp((u, h) => _bytes(200, payload)),
          FakeUpdaterPlatform()..sha256 = 'f' * 64);
      await expectLater(
        svc.download(_asset(), dir.path, onProgress: (_, _) {}, expectedSha256: _sha),
        throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.checksumMismatch)),
      );
      expect(File('${dir.path}/$_apk').existsSync(), isFalse);
      expect(File('${dir.path}/$_apk.part').existsSync(), isFalse);
    });

    test('error classes: 410 gone, 400 fatal, 429 Retry-After honoured, long hint stops', () async {
      Future<UpdateFailure> f(FakeHandler h) async {
        final svc = await _svc(FakeUpdateHttp(h), FakeUpdaterPlatform());
        try {
          await svc.download(_asset(), dir.path, onProgress: (_, _) {});
        } on UpdateException catch (e) {
          return e.failure;
        }
        fail('no failure');
      }

      expect(await f((u, h) => emptyResponse(410)), UpdateFailure.assetGone);
      expect(await f((u, h) => emptyResponse(404)), UpdateFailure.assetGone);
      expect(await f((u, h) => emptyResponse(400)), UpdateFailure.github);
      expect(await f((u, h) => emptyResponse(429, headers: {'retry-after': '3600'})),
          UpdateFailure.rateLimited);
      expect(await f((u, h) => throw const DisallowedUpdateUrl('x')), UpdateFailure.disallowedRedirect);

      final sleeps = <Duration>[];
      var n = 0;
      final svc = await _svc(
        FakeUpdateHttp((u, h) => n++ == 0
            ? emptyResponse(429, headers: {'retry-after': '30'})
            : _bytes(200, payload)),
        FakeUpdaterPlatform(),
        sleeps: sleeps,
        clock: () => DateTime.utc(2026),
      );
      await svc.download(_asset(), dir.path, onProgress: (_, _) {});
      expect(sleeps.single, const Duration(seconds: 30));
    });

    test('free space is checked before any request', () async {
      final http = FakeUpdateHttp((u, h) => _bytes(200, payload));
      final svc = await _svc(http, FakeUpdaterPlatform()..free = 1000);
      await expectLater(
        svc.download(_asset(), dir.path, onProgress: (_, _) {}),
        throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.insufficientSpace)),
      );
      expect(http.requests, isEmpty);
    });

    test('stale cleanup stays inside the updates dir; links removed, not followed', () async {
      final outside = await Directory.systemTemp.createTemp('upd-outside');
      addTearDown(() => outside.delete(recursive: true));
      final victim = File('${outside.path}/keep.txt')..writeAsStringSync('x');
      await Link('${dir.path}/evil-link').create(outside.path);
      await Link('${dir.path}/$_apk').create(victim.path); // a link under the APK name
      await File('${dir.path}/old.apk.part').writeAsBytes([1]);
      final svc = await _svc(FakeUpdateHttp((u, h) => _bytes(200, payload)), FakeUpdaterPlatform());
      final f = await svc.download(_asset(), dir.path, onProgress: (_, _) {});
      expect(await f.readAsBytes(), payload);
      expect(victim.readAsStringSync(), 'x', reason: 'link target untouched');
      expect(Link('${dir.path}/evil-link').existsSync(), isFalse);
      expect(File('${dir.path}/old.apk.part').existsSync(), isFalse);
      expect(await FileSystemEntity.isLink(f.path), isFalse);
    });

    test('cancel releases the stream; a new download does not race the old one', () async {
      final controller = StreamController<List<int>>();
      var cancelledStream = false;
      controller.onCancel = () => cancelledStream = true;
      var n = 0;
      final platform = FakeUpdaterPlatform(updatesDir: dir.path)
        ..sha256 = _sha
        ..archive = const ApkArchiveInfo(packageName: 'com.chakcaad.aethone', versionCode: 2007,
            versionName: '1.0.6', signers: [pinnedReleaseSignerSha256]);
      final http = FakeUpdateHttp((u, h) {
        if (u.host == 'api.github.com') return jsonResponse(releaseJson(apkSize: 10));
        final name = u.pathSegments.last;
        if (name == 'SHA256SUMS-android.txt') return textResponse('$_sha  $_apk\n');
        if (name.startsWith('SHA256SUMS')) return textResponse('');
        n++;
        if (n == 1) {
          controller.add(payload.sublist(0, 3));
          return UpdateHttpResponse(statusCode: 200, headers: const {}, body: controller.stream,
              contentLength: 10);
        }
        expect(h['range'], 'bytes=3-');
        return _bytes(206, payload.sublist(3), headers: {'content-range': 'bytes 3-9/10'});
      });
      final c = UpdateController(service: await _svc(http, platform));
      await c.checkNow();
      final first = c.download();
      await pumpUntil(() => c.received == 3);
      c.cancelDownload();
      final second = c.download(); // must wait for the first to unwind
      await first;
      expect(cancelledStream, isTrue);
      await second;
      expect(c.phase, UpdatePhase.ready);
      expect(File('${dir.path}/$_apk').readAsBytesSync(), payload);
    });

    test('network loss mid-download → paused (partial kept), resume continues', () async {
      var n = 0;
      final platform = FakeUpdaterPlatform(updatesDir: dir.path)
        ..sha256 = _sha
        ..archive = const ApkArchiveInfo(packageName: 'com.chakcaad.aethone', versionCode: 2007,
            versionName: '1.0.6', signers: [pinnedReleaseSignerSha256]);
      final http = FakeUpdateHttp((u, h) {
        if (u.host == 'api.github.com') return jsonResponse(releaseJson(apkSize: 10));
        final name = u.pathSegments.last;
        if (name == 'SHA256SUMS-android.txt') return textResponse('$_sha  $_apk\n');
        if (name.startsWith('SHA256SUMS')) return textResponse('');
        n++;
        if (n == 1) return brokenBody(200, payload.sublist(0, 5), contentLength: 10);
        if (n <= 6) throw const SocketException('offline');
        return _bytes(206, payload.sublist(5), headers: {'content-range': 'bytes 5-9/10'});
      });
      final c = UpdateController(service: await _svc(http, platform));
      await c.checkNow();
      await c.download();
      expect(c.phase, UpdatePhase.paused);
      expect(c.failure, UpdateFailure.network);
      expect(File('${dir.path}/$_apk.part').lengthSync(), 5);
      await c.download();
      expect(c.phase, UpdatePhase.ready);
    });
  });

  // ------------------------------------------------------------- verify
  group('verification additions', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('updv2'));
    tearDown(() async => dir.delete(recursive: true));

    Future<UpdateFailure?> run(ApkArchiveInfo archive, {String? name = '1.0.6', int installedCode = 2006}) async {
      final apk = File('${dir.path}/$_apk')..writeAsBytesSync(List.filled(10, 1));
      final p = FakeUpdaterPlatform(versionCode: installedCode)
        ..sha256 = _sha
        ..archive = archive;
      final svc = await _svc(FakeUpdateHttp((u, h) => emptyResponse(500)), p);
      try {
        await svc.verify(apk, _asset(), expectedSha256: _sha, installed: await p.installedInfo(),
            expectedVersionName: name);
        return null;
      } on UpdateException catch (e) {
        expect(apk.existsSync(), isFalse);
        return e.failure;
      }
    }

    ApkArchiveInfo a({String v = '1.0.6', int code = 2007, List<String>? s}) => ApkArchiveInfo(
        packageName: 'com.chakcaad.aethone', versionCode: code, versionName: v,
        signers: s ?? [pinnedReleaseSignerSha256]);

    test('displayed version == APK versionName == versionCode gate', () async {
      expect(await run(a()), isNull);
      expect(await run(a(v: '1.0.7')), UpdateFailure.versionNameMismatch);
      expect(await run(a(code: 2006)), UpdateFailure.versionNotHigher);
      expect(await run(a(code: 2005)), UpdateFailure.versionNotHigher);
      expect(await run(a(s: [pinnedReleaseSignerSha256, 'AB' * 32])), UpdateFailure.multipleSigners);
    });

    test('native hand-off answers are mapped, size is passed', () async {
      final apk = File('${dir.path}/$_apk')..writeAsBytesSync(List.filled(10, 1));
      final p = FakeUpdaterPlatform();
      final svc = await _svc(FakeUpdateHttp((u, h) => emptyResponse(500)), p);
      final info = await p.installedInfo();
      await svc.launchInstaller(apk, sha256: _sha, installed: info, expectedSize: 10);
      expect(p.installSizes.single, 10);
      Future<UpdateFailure> code(String r) async {
        p.installResult = r;
        try {
          await svc.launchInstaller(apk, sha256: _sha, installed: info, expectedSize: 10);
        } on UpdateException catch (e) {
          return e.failure;
        }
        fail(r);
      }

      expect(await code('needs-permission'), UpdateFailure.installPermissionMissing);
      expect(await code('signer'), UpdateFailure.signerMismatch);
      expect(await code('multiple-signers'), UpdateFailure.signerMismatch);
      expect(await code('size'), UpdateFailure.installFailed);
      expect(await code('bad-path'), UpdateFailure.installFailed);
    });

    test('permission: settings failure is not success; resume re-checks', () async {
      final p = FakeUpdaterPlatform(updatesDir: dir.path)
        ..sha256 = _sha
        ..archive = a()
        ..canInstalls = false
        ..settingsOpen = false;
      final http = FakeUpdateHttp((u, h) {
        if (u.host == 'api.github.com') return jsonResponse(releaseJson(apkSize: 10));
        final name = u.pathSegments.last;
        if (name == 'SHA256SUMS-android.txt') return textResponse('$_sha  $_apk\n');
        if (name.startsWith('SHA256SUMS')) return textResponse('');
        return _bytes(200, List.filled(10, 1));
      });
      final c = UpdateController(service: await _svc(http, p));
      await c.checkNow();
      await c.download();
      expect(c.phase, UpdatePhase.ready);
      await c.install();
      expect(c.phase, UpdatePhase.needsPermission);
      expect(c.failure, UpdateFailure.permissionSettingsUnavailable);
      expect(p.launched, isEmpty);
      await c.onResumed();
      expect(c.phase, UpdatePhase.needsPermission, reason: 'still not granted');
      p.canInstalls = true;
      await c.onResumed();
      expect(c.phase, UpdatePhase.ready);
      // granted in Dart, revoked natively right before launch:
      p.installResult = 'needs-permission';
      await c.install();
      expect(c.phase, UpdatePhase.needsPermission);
      p.installResult = 'started';
      await c.install();
      expect(c.installerOpened, isTrue);
      expect(p.launched.length, 2);
    });
  });

  // ------------------------------------------------------- the pin, twice
  test('signing pin: the Dart and Kotlin constants are the same digest', () {
    final kt = File('android/app/src/main/kotlin/com/chakcaad/aethone/update/UpdateChannel.kt')
        .readAsStringSync();
    final m = RegExp(r'const val PINNED_SIGNER_SHA256 =\s*"([0-9A-F:]+)"').firstMatch(kt);
    expect(m, isNotNull);
    expect(normalizeCertDigest(m!.group(1)!), normalizeCertDigest(pinnedReleaseSignerSha256));
    expect(normalizeCertDigest(pinnedReleaseSignerSha256),
        '2E69DC89A53593F5F483B87579A6172D56340DFB18D476E689A5348AC0ADA707');
    // the native install path compares against the pin AND the installed signer
    expect(kt, contains('apkSigners[0] != pinned || apkSigners[0] != ownSigners[0]'));
    expect(kt, contains('canRequestInstalls(activity)'));
    expect(kt, contains('f.length() != expectedSize'));
  });

  // ------------------------------------------- release checksum script
  group('scripts/release_checksums.py', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('relsum'));
    tearDown(() async => dir.delete(recursive: true));

    Future<ProcessResult> run(List<String> args) =>
        Process.run('python3', ['scripts/release_checksums.py', ...args]);

    void apks(Map<String, String> files) {
      files.forEach((n, c) => File('${dir.path}/$n').writeAsStringSync(c));
    }

    test('writes GNU sha256sum lines for exactly the expected APKs', () async {
      apks({'aethone-1.0.6-arm64-v8a.apk': 'a', 'aethone-1.0.6-armeabi-v7a.apk': 'b',
          'aethone-1.0.6-x86_64.apk': 'c'});
      final r = await run(['write', '--dir', dir.path, '--version', '1.0.6',
          '--abis', 'arm64-v8a,armeabi-v7a,x86_64']);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
      final text = File('${dir.path}/SHA256SUMS-android.txt').readAsStringSync();
      expect(text.split('\n').where((l) => l.isNotEmpty).length, 3);
      final parsed = parseChecksums(text);
      expect(parsed['aethone-1.0.6-arm64-v8a.apk'],
          'ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb'); // sha256("a")
      expect(text, matches(RegExp(r'^[0-9a-f]{64}  aethone-1\.0\.6-arm64-v8a\.apk$', multiLine: true)));
      final v = await run(['verify', '--dir', dir.path, '--version', '1.0.6',
          '--abis', 'arm64-v8a,armeabi-v7a,x86_64']);
      expect(v.exitCode, 0, reason: '${v.stdout}${v.stderr}');
      // a file changed after hashing → verify fails
      File('${dir.path}/aethone-1.0.6-x86_64.apk').writeAsStringSync('tampered');
      expect((await run(['verify', '--dir', dir.path, '--version', '1.0.6',
          '--abis', 'arm64-v8a,armeabi-v7a,x86_64'])).exitCode, isNot(0));
    });

    test('fails on a missing APK, an extra / debug APK, or a bad version', () async {
      apks({'aethone-1.0.6-arm64-v8a.apk': 'a'});
      expect((await run(['write', '--dir', dir.path, '--version', '1.0.6',
          '--abis', 'arm64-v8a,x86_64'])).exitCode, isNot(0), reason: 'missing x86_64');
      apks({'aethone-1.0.6-x86_64.apk': 'c', 'app-arm64-v8a-debug.apk': 'd'});
      expect((await run(['write', '--dir', dir.path, '--version', '1.0.6',
          '--abis', 'arm64-v8a,x86_64'])).exitCode, isNot(0), reason: 'stray debug apk');
      File('${dir.path}/app-arm64-v8a-debug.apk').deleteSync();
      expect((await run(['write', '--dir', dir.path, '--version', '1.0.6+7',
          '--abis', 'arm64-v8a,x86_64'])).exitCode, isNot(0), reason: 'build metadata in version');
      expect((await run(['write', '--dir', dir.path, '--version', '1.0.6',
          '--abis', 'arm64-v8a,arm64-v8a'])).exitCode, isNot(0), reason: 'duplicate ABI');
    });

    test('parse-check rejects conflicting / duplicate lines', () async {
      final f = File('${dir.path}/SHA256SUMS-android.txt');
      f.writeAsStringSync('${'a' * 64}  x.apk\n${'b' * 64}  x.apk\n');
      expect((await run(['check-file', f.path])).exitCode, isNot(0));
      f.writeAsStringSync('${'a' * 64}  x.apk\n${'a' * 64}  x.apk\n');
      expect((await run(['check-file', f.path])).exitCode, isNot(0), reason: 'duplicate name');
      f.writeAsStringSync('${'a' * 64}  x.apk\n${'a' * 64}  y.apk\n');
      expect((await run(['check-file', f.path])).exitCode, isNot(0), reason: 'same hash, two names');
      f.writeAsStringSync('${'a' * 64}  x.apk\n');
      expect((await run(['check-file', f.path])).exitCode, 0);
      expect(utf8.decode(f.readAsBytesSync()).contains('\r'), isFalse);
    });
  });
}

Future<void> pumpUntil(bool Function() cond) async {
  for (var i = 0; i < 200 && !cond(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(cond(), isTrue);
}
