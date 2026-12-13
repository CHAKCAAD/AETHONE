/// Issue #16 item 3 — the in-app updater's logic: versions, release JSON,
/// ABI asset selection, checksum parsing, the fail-closed verifier, the
/// resumable download and the 24 h auto-check throttle.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aethone/updater/signing_pin.dart';
import 'package:aethone/updater/update_controller.dart';
import 'package:aethone/updater/update_http.dart';
import 'package:aethone/updater/update_models.dart';
import 'package:aethone/updater/update_platform.dart';
import 'package:aethone/updater/update_service.dart';

import 'support/fake_updater.dart';

const _shaA = '6d66beb72371ce4bf36d012df2de43704eec709beb7378f21338bc75cddf4d3e';
const _shaB = '82dc48ec6e9d47c71665ed0365de9ade71586187160707fbfe625199421c8821';

Future<UpdateService> _service(
  FakeUpdateHttp http,
  FakeUpdaterPlatform platform, {
  DateTime Function()? clock,
}) async {
  SharedPreferences.setMockInitialValues({});
  return UpdateService(
    http: http,
    platform: platform,
    prefs: SharedPreferences.getInstance(),
    clock: clock,
    sleep: (_) async {},
  );
}

void main() {
  group('SemVer', () {
    test('parses tags and pubspec versions', () {
      expect(SemVer.tryParse('v1.0.5')!.core, '1.0.5');
      expect(SemVer.tryParse('1.0.5+6')!.build, 6);
      expect(SemVer.tryParse('1.2')!.core, '1.2.0');
      expect(SemVer.tryParse('v1.0.4-windows')!.isPrerelease, isTrue);
      expect(SemVer.tryParse('latest'), isNull);
      expect(SemVer.tryParse(''), isNull);
      expect(SemVer.tryParse(null), isNull);
    });

    test('newer comparison (core, prerelease, build)', () {
      final installed = SemVer.tryParse('1.0.5+6')!;
      expect(isNewerVersion(SemVer.tryParse('v1.0.5')!, installed), isFalse);
      expect(isNewerVersion(SemVer.tryParse('v1.0.6')!, installed), isTrue);
      expect(isNewerVersion(SemVer.tryParse('v1.1.0')!, SemVer.tryParse('1.0.99+50')!), isTrue);
      expect(isNewerVersion(SemVer.tryParse('v2.0.0')!, installed), isTrue);
      expect(isNewerVersion(SemVer.tryParse('v1.0.4')!, installed), isFalse);
      // Phase 2 policy: build metadata is ignored (SemVer §10) — an equal
      // versionName is never offered (docs/updater.md «Version policy»).
      expect(isNewerVersion(SemVer.tryParse('1.0.5+7')!, installed), isFalse);
      expect(isNewerVersion(SemVer.tryParse('1.0.5+6')!, installed), isFalse);
      // prereleases are never offered, even with a higher core.
      expect(isNewerVersion(SemVer.tryParse('v1.0.6-beta.1')!, installed), isFalse);
      expect(SemVer.tryParse('1.0.6-rc')!.compareTo(SemVer.tryParse('1.0.6')!), lessThan(0));
    });
  });

  group('release JSON', () {
    test('parses the real v1.0.5 shape incl. GitHub digests', () {
      final r = ReleaseInfo.fromJson(releaseJson(
        version: '1.0.5',
        digests: {'aethone-1.0.5-arm64-v8a.apk': _shaA},
      ));
      expect(r.tagName, 'v1.0.5');
      expect(r.isStable, isTrue);
      expect(r.assets.length, 8);
      expect(r.assetNamed('aethone-1.0.5-arm64-v8a.apk')!.githubSha256, _shaA);
      expect(r.assetNamed('aethone-1.0.5-x86_64.apk')!.githubSha256, isNull);
      expect(r.checksumAssets.map((a) => a.name), [
        'SHA256SUMS-arm64.txt',
        'SHA256SUMS.txt',
        'SHA256SUMS-android.txt',
      ]);
      expect(r.safeHtmlUrl, 'https://github.com/CHAKCAAD/AETHONE/releases/tag/v1.0.5');
    });

    test('drafts / prereleases are not stable; junk throws', () {
      expect(ReleaseInfo.fromJson(releaseJson(prerelease: true)).isStable, isFalse);
      expect(ReleaseInfo.fromJson(releaseJson(draft: true)).isStable, isFalse);
      expect(() => ReleaseInfo.fromJson('x'), throwsFormatException);
      expect(() => ReleaseInfo.fromJson({'name': 'no tag'}), throwsFormatException);
      final odd = releaseJson()..['html_url'] = 'https://evil.example/x';
      expect(ReleaseInfo.fromJson(odd).safeHtmlUrl, updaterReleasesPage);
    });

    test('asset names: checksum files only', () {
      expect(isChecksumAssetName('SHA256SUMS.txt'), isTrue);
      expect(isChecksumAssetName('SHA256SUMS-arm64.txt'), isTrue);
      expect(isChecksumAssetName('SHA256SUMS'), isTrue);
      expect(isChecksumAssetName('aethone-1.0.5-x86_64.apk'), isFalse);
      expect(isChecksumAssetName('notSHA256SUMS.txt'), isFalse);
    });
  });

  group('APK selection by ABI', () {
    final r = ReleaseInfo.fromJson(releaseJson(version: '1.0.5'));
    test('Build.SUPPORTED_ABIS order wins', () {
      expect(selectApkAsset(r, ['arm64-v8a', 'armeabi-v7a', 'armeabi'])!.name,
          'aethone-1.0.5-arm64-v8a.apk');
      expect(selectApkAsset(r, ['armeabi-v7a', 'armeabi'])!.name,
          'aethone-1.0.5-armeabi-v7a.apk');
      expect(selectApkAsset(r, ['x86_64', 'x86', 'arm64-v8a'])!.name,
          'aethone-1.0.5-x86_64.apk');
    });
    test('no match → universal when published, else null', () {
      expect(selectApkAsset(r, ['x86']), isNull);
      expect(selectApkAsset(r, const []), isNull);
      final j = releaseJson(version: '1.0.5');
      (j['assets'] as List).add({
        'name': 'aethone-1.0.5-universal.apk',
        'size': 1,
        'browser_download_url': 'https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.5/aethone-1.0.5-universal.apk',
      });
      expect(selectApkAsset(ReleaseInfo.fromJson(j), ['x86'])!.name,
          'aethone-1.0.5-universal.apk');
    });
  });

  group('checksum parsing', () {
    test('the real published SHA256SUMS.txt line (CRLF)', () {
      final m = parseChecksums(
        '2df6d55ef5dbc259ab54472dae322a05cee49afcee6b1a570e0b6c58ad3507ea  aethone-1.0.5-windows-x64-setup.exe\r\n',
      );
      expect(m, {
        'aethone-1.0.5-windows-x64-setup.exe':
            '2df6d55ef5dbc259ab54472dae322a05cee49afcee6b1a570e0b6c58ad3507ea',
      });
    });
    test('binary marker, dist/ prefix, upper-case, BSD form, comments', () {
      final m = parseChecksums('''
# comment
${_shaA.toUpperCase()} *dist/aethone-1.0.6-arm64-v8a.apk
$_shaB  ./aethone-1.0.6-armeabi-v7a.apk
SHA256 (aethone-1.0.6-x86_64.apk) = $_shaA
garbage line
''');
      expect(m['aethone-1.0.6-arm64-v8a.apk'], _shaA);
      expect(m['aethone-1.0.6-armeabi-v7a.apk'], _shaB);
      expect(m['aethone-1.0.6-x86_64.apk'], _shaA);
      expect(m.length, 3);
    });
    test('conflicting entries fail closed', () {
      expect(() => parseChecksums('$_shaA  a.apk\n$_shaB  a.apk\n'), throwsFormatException);
      expect(
        () => mergeChecksums([
          {'a.apk': _shaA},
          {'a.apk': _shaB},
        ]),
        throwsFormatException,
      );
      expect(mergeChecksums([
        {'a.apk': _shaA},
        {'a.apk': _shaA, 'b.apk': _shaB},
      ]).length, 2);
    });
  });

  test('release notes render as plain text', () {
    final t = plainReleaseNotes(
      '<div align="center"><a href="https://x"><img src="https://img.shields.io/b"></a></div>\n'
      '**Download:** [the APK](https://github.com/x) &amp; ![badge](https://b/c.svg)\r\n'
      '<table><tr><td><b>Android 7+</b></td></tr></table>\u202Eevil\n\n\n\nبه‌روزرسانی',
    );
    expect(t, isNot(contains('<')));
    expect(t, isNot(contains('img.shields')));
    expect(t, isNot(contains('https://github.com/x')));
    expect(t, contains('the APK &'));
    expect(t, contains('Android 7+'));
    expect(t, isNot(contains('\u202E')));
    expect(t, contains('به‌روزرسانی')); // ZWNJ kept
    expect(t, isNot(contains('\n\n\n')));
    expect(plainReleaseNotes('x' * 7000).length, lessThanOrEqualTo(6001));
  });

  group('24 h throttle', () {
    final now = DateTime(2026, 12, 13, 12);
    test('pure rule', () {
      expect(shouldAutoCheck(enabled: true, now: now), isTrue);
      expect(shouldAutoCheck(enabled: false, now: now), isFalse);
      expect(shouldAutoCheck(enabled: true, now: now,
          lastSuccess: now.subtract(const Duration(hours: 23, minutes: 59))), isFalse);
      expect(shouldAutoCheck(enabled: true, now: now,
          lastSuccess: now.subtract(const Duration(hours: 24))), isTrue);
      // clock moved back a day: allowed (and re-stamped by the check).
      expect(shouldAutoCheck(enabled: true, now: now,
          lastSuccess: now.add(const Duration(days: 1))), isTrue);
    });
    test('a check stamps the time; the toggle defaults on', () async {
      var clock = now;
      final http = FakeUpdateHttp((u, h) => jsonResponse(releaseJson()));
      final svc = await _service(http, FakeUpdaterPlatform(), clock: () => clock);
      expect(await svc.autoCheckEnabled(), isTrue);
      expect(await svc.autoCheckDue(), isTrue);
      await svc.check();
      expect(await svc.autoCheckDue(), isFalse);
      clock = now.add(const Duration(hours: 25));
      expect(await svc.autoCheckDue(), isTrue);
      await svc.setAutoCheckEnabled(false);
      expect(await svc.autoCheckDue(), isFalse);
    });
  });

  group('check (fake HTTP)', () {
    test('200 → available + ETag cached; 304 reuses the cache', () async {
      final http = FakeUpdateHttp(
        (u, h) => jsonResponse(releaseJson(), headers: {'etag': 'W/"abc"'}),
      );
      final svc = await _service(http, FakeUpdaterPlatform());
      final r = await svc.check();
      expect(http.requests.single.$1.toString(), updaterLatestApi);
      expect(http.requests.single.$2['accept'], 'application/vnd.github+json');
      expect(r.updateAvailable, isTrue);
      expect(r.release!.version!.core, '1.0.6');
      expect(r.apkAsset!.name, 'aethone-1.0.6-arm64-v8a.apk');
      expect(r.installedVersion.toString(), '1.0.5+6');
      expect(r.fromCache, isFalse);

      http.handler = (u, h) {
        expect(h['if-none-match'], 'W/"abc"');
        return emptyResponse(304);
      };
      final again = await svc.check();
      expect(again.fromCache, isTrue);
      expect(again.updateAvailable, isTrue);
    });

    test('same version → up to date; prerelease never offered', () async {
      final http = FakeUpdateHttp((u, h) => jsonResponse(releaseJson(version: '1.0.5')));
      final svc = await _service(http, FakeUpdaterPlatform());
      expect((await svc.check()).updateAvailable, isFalse);
      http.handler = (u, h) => jsonResponse(releaseJson(version: '1.0.9', prerelease: true));
      final r = await svc.check();
      expect(r.updateAvailable, isFalse);
      expect(r.release, isNull);
    });

    test('desktop: no APK picked', () async {
      final http = FakeUpdateHttp((u, h) => jsonResponse(releaseJson()));
      final svc = await _service(http, FakeUpdaterPlatform(install: false));
      final r = await svc.check();
      expect(r.updateAvailable, isTrue);
      expect(r.apkAsset, isNull);
    });

    Future<UpdateFailure> failureOf(FakeHandler h) async {
      final svc = await _service(FakeUpdateHttp(h), FakeUpdaterPlatform());
      try {
        await svc.check();
      } on UpdateException catch (e) {
        return e.failure;
      }
      fail('no exception');
    }

    test('GitHub failures map to clear failures', () async {
      expect(await failureOf((u, h) => emptyResponse(403, headers: {'x-ratelimit-remaining': '0'})),
          UpdateFailure.rateLimited);
      expect(await failureOf((u, h) => emptyResponse(429)), UpdateFailure.rateLimited);
      expect(await failureOf((u, h) => emptyResponse(403)), UpdateFailure.github);
      expect(await failureOf((u, h) => emptyResponse(502)), UpdateFailure.github);
      expect(await failureOf((u, h) => textResponse('<html>captive portal</html>')),
          UpdateFailure.invalidResponse);
      expect(await failureOf((u, h) => throw const SocketException('down')),
          UpdateFailure.network);
      expect(await failureOf((u, h) => throw TimeoutException('slow')),
          UpdateFailure.network);
      // 304 with no cache is not trusted.
      expect(await failureOf((u, h) => emptyResponse(304)), UpdateFailure.invalidResponse);
    });
  });

  group('published checksum (fail closed, before download)', () {
    const apkName = 'aethone-1.0.6-arm64-v8a.apk';
    FakeHandler sums({String android = ''}) => (u, h) {
      final n = u.pathSegments.last;
      if (n == 'SHA256SUMS.txt') {
        return textResponse('2df6d55ef5dbc259ab54472dae322a05cee49afcee6b1a570e0b6c58ad3507ea  aethone-1.0.6-windows-x64-setup.exe\r\n');
      }
      if (n == 'SHA256SUMS-arm64.txt') {
        return textResponse('0f5d63715ceb3b2d5ba57dfb8975bf7fc40ee716cb4c344d0198622ea1895d07  aethone-1.0.6-windows-arm64-setup.exe\r\n');
      }
      if (n == 'SHA256SUMS-android.txt') return textResponse(android);
      return emptyResponse(404);
    };

    test('entry found (and GitHub digest agrees)', () async {
      final rel = ReleaseInfo.fromJson(releaseJson(digests: {apkName: _shaA}));
      final svc = await _service(FakeUpdateHttp(sums(android: '$_shaA  $apkName\n')), FakeUpdaterPlatform());
      expect(await svc.expectedSha256(rel, rel.assetNamed(apkName)!), _shaA);
    });

    test('real 1.0.5 layout: checksum files cover only the .exe → refused', () async {
      final rel = ReleaseInfo.fromJson(releaseJson(withApkChecksums: false));
      final svc = await _service(FakeUpdateHttp(sums()), FakeUpdaterPlatform());
      await expectLater(
        svc.expectedSha256(rel, rel.assetNamed(apkName)!),
        throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.checksumMissingForAsset)),
      );
    });

    test('no checksum file at all → refused', () async {
      final j = releaseJson();
      (j['assets'] as List).removeWhere((a) => (a as Map)['name'].toString().startsWith('SHA256'));
      final rel = ReleaseInfo.fromJson(j);
      final svc = await _service(FakeUpdateHttp(sums()), FakeUpdaterPlatform());
      await expectLater(
        svc.expectedSha256(rel, rel.assetNamed(apkName)!),
        throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.noChecksumFile)),
      );
    });

    test('GitHub digest disagrees with the checksum file → refused', () async {
      final rel = ReleaseInfo.fromJson(releaseJson(digests: {apkName: _shaB}));
      final svc = await _service(FakeUpdateHttp(sums(android: '$_shaA  $apkName\n')), FakeUpdaterPlatform());
      await expectLater(
        svc.expectedSha256(rel, rel.assetNamed(apkName)!),
        throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.githubDigestMismatch)),
      );
    });

    test('conflicting checksum files → refused', () async {
      final rel = ReleaseInfo.fromJson(releaseJson());
      final svc = await _service(
        FakeUpdateHttp(sums(android: '$_shaA  $apkName\n$_shaB  $apkName\n')),
        FakeUpdaterPlatform(),
      );
      await expectLater(
        svc.expectedSha256(rel, rel.assetNamed(apkName)!),
        throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.checksumConflict)),
      );
    });
  });

  group('download', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('upd'));
    tearDown(() async => dir.delete(recursive: true));

    final payload = List<int>.generate(10, (i) => i + 1);
    ReleaseAsset asset() => ReleaseInfo.fromJson(releaseJson(apkSize: 10))
        .assetNamed('aethone-1.0.6-arm64-v8a.apk')!;

    test('plain 200 download with progress; stale files cleaned', () async {
      await File('${dir.path}/aethone-1.0.4-arm64-v8a.apk').writeAsBytes([1]);
      final svc = await _service(
        FakeUpdateHttp((u, h) => UpdateHttpResponse(
          statusCode: 200, headers: const {}, body: Stream.value(payload), contentLength: 10)),
        FakeUpdaterPlatform(),
      );
      final seen = <int>[];
      final f = await svc.download(asset(), dir.path, onProgress: (g, t) => seen.add(g));
      expect(await f.readAsBytes(), payload);
      expect(seen.last, 10);
      expect(File('${dir.path}/aethone-1.0.4-arm64-v8a.apk').existsSync(), isFalse);
    });

    test('interrupted stream resumes with Range (206)', () async {
      final http = FakeUpdateHttp((u, h) => brokenBody(200, payload.sublist(0, 4), contentLength: 10));
      final svc = await _service(http, FakeUpdaterPlatform());
      var calls = 0;
      http.handler = (u, h) {
        calls++;
        if (calls == 1) return brokenBody(200, payload.sublist(0, 4), contentLength: 10);
        expect(h['range'], 'bytes=4-');
        return UpdateHttpResponse(
          statusCode: 206,
          headers: const {'content-range': 'bytes 4-9/10'},
          body: Stream.value(payload.sublist(4)),
        );
      };
      final f = await svc.download(asset(), dir.path, onProgress: (_, _) {});
      expect(await f.readAsBytes(), payload);
      expect(calls, 2);
    });

    test('server ignoring Range (200) restarts cleanly', () async {
      await File('${dir.path}/aethone-1.0.6-arm64-v8a.apk.part').writeAsBytes([9, 9, 9]);
      final http = FakeUpdateHttp((u, h) {
        expect(h['range'], 'bytes=3-');
        return UpdateHttpResponse(statusCode: 200, headers: const {}, body: Stream.value(payload), contentLength: 10);
      });
      final svc = await _service(http, FakeUpdaterPlatform());
      final f = await svc.download(asset(), dir.path, onProgress: (_, _) {});
      expect(await f.readAsBytes(), payload);
    });

    test('wrong Content-Range start → restart from zero', () async {
      await File('${dir.path}/aethone-1.0.6-arm64-v8a.apk.part').writeAsBytes([1, 2, 3]);
      var calls = 0;
      final http = FakeUpdateHttp((u, h) {
        calls++;
        if (calls == 1) {
          return UpdateHttpResponse(statusCode: 206,
              headers: const {'content-range': 'bytes 0-9/10'}, body: Stream.value(payload));
        }
        expect(h.containsKey('range'), isFalse);
        return UpdateHttpResponse(statusCode: 200, headers: const {}, body: Stream.value(payload));
      });
      final svc = await _service(http, FakeUpdaterPlatform());
      final f = await svc.download(asset(), dir.path, onProgress: (_, _) {});
      expect(await f.readAsBytes(), payload);
    });

    test('CDN 503 then success (retry with backoff)', () async {
      var calls = 0;
      final http = FakeUpdateHttp((u, h) {
        calls++;
        if (calls < 3) return emptyResponse(503);
        return UpdateHttpResponse(statusCode: 200, headers: const {}, body: Stream.value(payload));
      });
      final svc = await _service(http, FakeUpdaterPlatform());
      await svc.download(asset(), dir.path, onProgress: (_, _) {});
      expect(calls, 3);
    });

    test('persistent network failure gives up with a network failure', () async {
      final http = FakeUpdateHttp((u, h) => throw const SocketException('blocked'));
      final svc = await _service(http, FakeUpdaterPlatform());
      await expectLater(
        svc.download(asset(), dir.path, onProgress: (_, _) {}, maxAttempts: 3),
        throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.network)),
      );
      expect(http.requests.length, 3);
    });

    test('404 is fatal; wrong Content-Length / too long body is a size failure', () async {
      final svc404 = await _service(FakeUpdateHttp((u, h) => emptyResponse(404)), FakeUpdaterPlatform());
      await expectLater(svc404.download(asset(), dir.path, onProgress: (_, _) {}),
          throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.assetGone)));
      final svcLen = await _service(
        FakeUpdateHttp((u, h) => UpdateHttpResponse(statusCode: 200, headers: const {},
            body: Stream.value(payload), contentLength: 11)),
        FakeUpdaterPlatform(),
      );
      await expectLater(svcLen.download(asset(), dir.path, onProgress: (_, _) {}),
          throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.sizeMismatch)));
      final svcLong = await _service(
        FakeUpdateHttp((u, h) => UpdateHttpResponse(statusCode: 200, headers: const {},
            body: Stream.value([...payload, 0]))),
        FakeUpdaterPlatform(),
      );
      await expectLater(svcLong.download(asset(), dir.path, onProgress: (_, _) {}),
          throwsA(isA<UpdateException>().having((e) => e.failure, 'f', UpdateFailure.sizeMismatch)));
      expect(File('${dir.path}/aethone-1.0.6-arm64-v8a.apk.part').existsSync(), isFalse);
    });

    test('cancel keeps the partial file for the next resume', () async {
      final ctrl = StreamController<List<int>>();
      final svc = await _service(
        FakeUpdateHttp((u, h) => UpdateHttpResponse(statusCode: 200, headers: const {}, body: ctrl.stream)),
        FakeUpdaterPlatform(),
      );
      final token = CancelToken();
      final fut = svc.download(asset(), dir.path, cancel: token, onProgress: (g, _) {
        if (g >= 4) token.cancel();
      });
      ctrl.add(payload.sublist(0, 4));
      await expectLater(fut, throwsA(isA<DownloadCancelled>()));
      await ctrl.close();
      expect(await File('${dir.path}/aethone-1.0.6-arm64-v8a.apk.part').length(), 4);
    });

    test('foreign asset URLs are refused', () async {
      final svc = await _service(FakeUpdateHttp((u, h) => emptyResponse(200)), FakeUpdaterPlatform());
      const evil = ReleaseAsset(name: 'aethone-1.0.6-arm64-v8a.apk',
          downloadUrl: 'https://evil.example/aethone.apk', size: 10);
      await expectLater(svc.download(evil, dir.path, onProgress: (_, _) {}),
          throwsA(isA<UpdateException>()));
      expect(isAllowedUpdateHost(Uri.parse('https://objects.githubusercontent.com/x')), isTrue);
      expect(isAllowedUpdateHost(Uri.parse('https://release-assets.githubusercontent.com/x')), isTrue);
      expect(isAllowedUpdateHost(Uri.parse('http://github.com/x')), isFalse);
      expect(isAllowedUpdateHost(Uri.parse('https://github.com.evil.example/x')), isFalse);
    });
  });

  group('verification (fail closed)', () {
    late Directory dir;
    late File apk;
    late FakeUpdaterPlatform platform;
    late UpdateService svc;
    late InstalledAppInfo installed;
    final asset = ReleaseInfo.fromJson(releaseJson(apkSize: 10))
        .assetNamed('aethone-1.0.6-arm64-v8a.apk')!;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('updv');
      apk = File('${dir.path}/aethone-1.0.6-arm64-v8a.apk')..writeAsBytesSync(List.filled(10, 7));
      platform = FakeUpdaterPlatform()
        ..sha256 = _shaA
        ..archive = const ApkArchiveInfo(
          packageName: 'com.chakcaad.aethone',
          versionCode: 7,
          versionName: '1.0.6',
          signers: [pinnedReleaseSignerSha256],
        );
      svc = await _service(FakeUpdateHttp((u, h) => emptyResponse(500)), platform);
      installed = await platform.installedInfo();
    });
    tearDown(() async => dir.delete(recursive: true));

    Future<UpdateFailure?> run() async {
      try {
        await svc.verify(apk, asset, expectedSha256: _shaA, installed: installed);
        return null;
      } on UpdateException catch (e) {
        expect(apk.existsSync(), isFalse, reason: 'a rejected APK is deleted');
        return e.failure;
      }
    }

    ApkArchiveInfo archive({String pkg = 'com.chakcaad.aethone', int code = 7, List<String>? signers}) =>
        ApkArchiveInfo(packageName: pkg, versionCode: code, versionName: '1.0.6',
            signers: signers ?? [pinnedReleaseSignerSha256]);

    test('all good → passes (lower-case / bare-hex signer accepted)', () async {
      platform.archive = archive(signers: [normalizeCertDigest(pinnedReleaseSignerSha256).toLowerCase()]);
      expect(await run(), isNull);
      expect(apk.existsSync(), isTrue);
    });
    test('checksum mismatch', () async {
      platform.sha256 = _shaB;
      expect(await run(), UpdateFailure.checksumMismatch);
    });
    test('hash unavailable', () async {
      platform.sha256 = '';
      expect(await run(), UpdateFailure.checksumMismatch);
    });
    test('size mismatch', () async {
      apk.writeAsBytesSync([1, 2]);
      expect(await run(), UpdateFailure.sizeMismatch);
    });
    test('unreadable APK', () async {
      platform.archive = null;
      expect(await run(), UpdateFailure.unreadableApk);
    });
    test('package name mismatch', () async {
      platform.archive = archive(pkg: 'com.chakcaad.aethone.da');
      expect(await run(), UpdateFailure.packageMismatch);
    });
    test('versionCode not higher', () async {
      platform.archive = archive(code: 6);
      expect(await run(), UpdateFailure.versionNotHigher);
    });
    test('foreign signer', () async {
      platform.archive = archive(signers: ['AA:BB']);
      expect(await run(), UpdateFailure.signerMismatch);
    });
    test('no signer', () async {
      platform.archive = archive(signers: const []);
      expect(await run(), UpdateFailure.signerMismatch);
    });
    test('multiple signers', () async {
      platform.archive = archive(signers: [pinnedReleaseSignerSha256, 'AA:BB']);
      expect(await run(), UpdateFailure.multipleSigners);
    });
    test('installed app signed by the old key (≤1.0.3) / debug key', () async {
      installed = InstalledAppInfo(
        packageName: installed.packageName, versionName: '1.0.3', versionCode: 4,
        supportedAbis: installed.supportedAbis,
        signers: const ['EB:F3:9C:82:FD:46:D5:A4:46:91:AA:08:CE:9A:3A:B6:90:68:74:AE:9D:54:D6:E4:30:64:75:6F:38:6D:1C:79'],
        updatesDir: null,
      );
      expect(await run(), UpdateFailure.installedSignerNotPinned);
    });
  });

  group('controller end-to-end (fakes)', () {
    test('check → checksum → download → verify → permission → installer', () async {
      final dir = await Directory.systemTemp.createTemp('updc');
      addTearDown(() => dir.delete(recursive: true));
      final payload = List<int>.filled(10, 3);
      const apk = 'aethone-1.0.6-arm64-v8a.apk';
      final http = FakeUpdateHttp((u, h) {
        if (u.host == 'api.github.com') return jsonResponse(releaseJson(apkSize: 10));
        final n = u.pathSegments.last;
        if (n == 'SHA256SUMS-android.txt') return textResponse('$_shaA  $apk\n');
        if (n.startsWith('SHA256SUMS')) return textResponse('');
        if (n == apk) {
          return UpdateHttpResponse(statusCode: 200, headers: const {}, body: Stream.value(payload));
        }
        return emptyResponse(404);
      });
      final platform = FakeUpdaterPlatform(updatesDir: dir.path)
        ..sha256 = _shaA
        ..archive = const ApkArchiveInfo(packageName: 'com.chakcaad.aethone',
            versionCode: 7, versionName: '1.0.6', signers: [pinnedReleaseSignerSha256])
        ..canInstalls = false;
      SharedPreferences.setMockInitialValues({});
      final c = UpdateController(service: UpdateService(http: http, platform: platform,
          prefs: SharedPreferences.getInstance(), sleep: (_) async {}));
      await c.checkNow();
      expect(c.phase, UpdatePhase.available);
      await c.download();
      expect(c.failure, isNull);
      expect(c.phase, UpdatePhase.ready);
      expect(c.received, 10);
      await c.install();
      expect(c.phase, UpdatePhase.needsPermission);
      expect(platform.permissionScreens, 1);
      expect(platform.launched, isEmpty, reason: 'never installs without the permission');
      platform.canInstalls = true;
      await c.install();
      expect(platform.launched.single, endsWith(apk));
      // the auto-check just ran (manual checks stamp too) → no prompt now.
      expect(await c.autoCheckOnStart(), isNull);
    });

    test('a tampered APK never reaches the installer', () async {
      final dir = await Directory.systemTemp.createTemp('updt');
      addTearDown(() => dir.delete(recursive: true));
      const apk = 'aethone-1.0.6-arm64-v8a.apk';
      final http = FakeUpdateHttp((u, h) {
        if (u.host == 'api.github.com') return jsonResponse(releaseJson(apkSize: 10));
        final n = u.pathSegments.last;
        if (n == 'SHA256SUMS-android.txt') return textResponse('$_shaA  $apk\n');
        if (n.startsWith('SHA256SUMS')) return textResponse('');
        return UpdateHttpResponse(statusCode: 200, headers: const {}, body: Stream.value(List.filled(10, 1)));
      });
      final platform = FakeUpdaterPlatform(updatesDir: dir.path)..sha256 = _shaB;
      SharedPreferences.setMockInitialValues({});
      final c = UpdateController(service: UpdateService(http: http, platform: platform,
          prefs: SharedPreferences.getInstance(), sleep: (_) async {}));
      await c.checkNow();
      await c.download();
      expect(c.phase, UpdatePhase.error);
      expect(c.failure, UpdateFailure.checksumMismatch);
      await c.install();
      expect(platform.launched, isEmpty);
      expect(File('${dir.path}/$apk').existsSync(), isFalse);
    });
  });

  group('pinned fingerprint has ONE source', () {
    test('Dart pin == docs/releases/1.0.5.md == Kotlin pin', () {
      final doc = File('docs/releases/1.0.5.md').readAsStringSync();
      expect(doc, contains('Android signing certificate SHA-256 (unchanged since 1.0.4): `$pinnedReleaseSignerSha256`'));
      final kt = File('android/app/src/main/kotlin/com/chakcaad/aethone/update/UpdateChannel.kt')
          .readAsStringSync();
      expect(kt, contains('"$pinnedReleaseSignerSha256"'));
      expect(pinnedReleaseSignerSha256, startsWith('2E:69:DC:89'));
      expect(pinnedReleaseSignerSha256, endsWith('AD:A7:07'));
      expect(normalizeCertDigest(pinnedReleaseSignerSha256).length, 64);
    });
    test('manifest: installer permission + a FileProvider limited to cache/updates', () {
      final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(m, contains('android.permission.REQUEST_INSTALL_PACKAGES'));
      expect(m, contains(r'${applicationId}.updater.fileprovider'));
      expect(m, isNot(contains('INSTALL_PACKAGES"/>\n    <uses-permission android:name="android.permission.DELETE_PACKAGES')));
      final paths = File('android/app/src/main/res/xml/updater_file_paths.xml').readAsStringSync();
      expect(paths, contains('<cache-path name="updates" path="updates/" />'));
      expect(paths, isNot(contains('external')));
    });
  });
}
