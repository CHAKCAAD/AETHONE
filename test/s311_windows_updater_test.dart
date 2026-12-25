// S3.11 item 5 — the in-app updater on Windows: asset choice, checksum
// (SHA256SUMS + GitHub digest), download into the updates folder, the
// re-checked launch of the Inno Setup installer (mocked process), the app
// quitting after it starts. Nothing is published; no real network.
import 'dart:convert';
import 'dart:io';

import 'package:aethone/updater/sha256_dart.dart';
import 'package:aethone/updater/update_controller.dart';
import 'package:aethone/updater/update_http.dart';
import 'package:aethone/updater/update_models.dart';
import 'package:aethone/updater/update_platform.dart';
import 'package:aethone/updater/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_updater.dart';

const _ver = '9.9.9';
final _exe = utf8.encode('MZ fake inno setup payload ' * 40);

Map<String, Object?> _release({String? x64Digest, bool arm64 = true}) {
  const base = 'https://github.com/CHAKCAAD/AETHONE/releases/download/v$_ver';
  Map<String, Object?> a(String n, int size, {String? digest}) => {
        'name': n,
        'size': size,
        'browser_download_url': '$base/$n',
        'content_type': 'application/octet-stream',
        if (digest != null) 'digest': 'sha256:$digest',
      };
  return {
    'id': 1,
    'tag_name': 'v$_ver',
    'name': 'AETHONE $_ver',
    'draft': false,
    'prerelease': false,
    'html_url': 'https://github.com/CHAKCAAD/AETHONE/releases/tag/v$_ver',
    'body': 'notes',
    'assets': [
      a('aethone-$_ver-arm64-v8a.apk', 10),
      if (arm64) a('aethone-$_ver-windows-arm64-setup.exe', _exe.length),
      a('aethone-$_ver-windows-x64-setup.exe', _exe.length, digest: x64Digest ?? sha256Hex(_exe)),
      a('SHA256SUMS.txt', 103),
    ],
  };
}

FakeUpdateHttp _http({String? sums, String? x64Digest}) => FakeUpdateHttp((uri, headers) {
      final p = uri.path;
      if (p.endsWith('/releases/latest')) return jsonResponse(_release(x64Digest: x64Digest));
      if (p.endsWith('SHA256SUMS.txt')) {
        return textResponse(sums ?? '${sha256Hex(_exe)}  aethone-$_ver-windows-x64-setup.exe\r\n');
      }
      if (p.endsWith('-windows-x64-setup.exe')) {
        return UpdateHttpResponse(statusCode: 200, headers: const {}, body: Stream.value(_exe), contentLength: _exe.length);
      }
      return emptyResponse(404);
    });

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('s311upd');
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('pure-Dart SHA-256 = the FIPS 180-4 vectors', () {
    expect(sha256Hex(utf8.encode('abc')), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    expect(sha256Hex(const []), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    final s = Sha256Sink();
    for (var i = 0; i < 1000; i++) {
      s.add(List.filled(1000, 0x61)); // a million «a», fed in odd-sized pieces
    }
    expect(s.close(), 'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0');
  });

  test('asset names match windows-installer.yml / the v1.0.6 release', () {
    expect(windowsAssetName('1.0.6', 'x64'), 'aethone-1.0.6-windows-x64-setup.exe');
    expect(windowsAssetName('1.0.6', 'arm64'), 'aethone-1.0.6-windows-arm64-setup.exe');
    final r = ReleaseInfo.fromJson(_release());
    expect(selectWindowsAsset(r, const ['windows-x64'])!.name, 'aethone-$_ver-windows-x64-setup.exe');
    expect(selectWindowsAsset(r, const ['windows-arm64', 'windows-x64'])!.name, 'aethone-$_ver-windows-arm64-setup.exe');
    // arm64 host, no arm64 installer: the x64 one (Windows on ARM runs it)
    final noArm = ReleaseInfo.fromJson(_release(arm64: false));
    expect(selectWindowsAsset(noArm, const ['windows-arm64', 'windows-x64'])!.name, 'aethone-$_ver-windows-x64-setup.exe');
    // never an APK for Windows, never an installer for Android
    expect(selectWindowsAsset(r, const ['arm64-v8a']), isNull);
    expect(selectApkAsset(r, const ['windows-x64']), isNull);
  });

  test('Windows platform: reports its arch and a per-user updates folder', () async {
    final p = WindowsUpdaterPlatform(updatesDir: tmp.path, arch: 'arm64');
    final i = await p.installedInfo();
    expect(i.supportedAbis, ['windows-arm64', 'windows-x64']);
    expect(i.updatesDir, tmp.path);
    expect(p.supportsInstall, isTrue);
    expect(WindowsUpdaterPlatform.installerArgs, ['/SP-', '/CLOSEAPPLICATIONS', '/NORESTART']);
  });

  test('end to end: check → download → verify → launch → the app quits', () async {
    final started = <(String, List<String>)>[];
    final platform = WindowsUpdaterPlatform(
      updatesDir: tmp.path,
      arch: 'x64',
      start: (exe, args) async {
        started.add((exe, args));
        return 42;
      },
    );
    final svc = UpdateService(http: _http(), platform: platform, prefs: SharedPreferences.getInstance(), sleep: (_) async {});
    final c = UpdateController(service: svc);
    var quit = 0;
    c.onInstallerStarted = () async => quit++;
    await c.checkNow();
    expect(c.phase, UpdatePhase.available);
    expect(c.result!.apkAsset!.name, 'aethone-$_ver-windows-x64-setup.exe');
    await c.download();
    expect(c.phase, UpdatePhase.ready, reason: '${c.failure}');
    final f = File('${tmp.path}/aethone-$_ver-windows-x64-setup.exe');
    expect(f.existsSync(), isTrue);
    expect(File('${f.path}.part').existsSync(), isFalse);
    await c.install();
    expect(c.installerOpened, isTrue);
    expect(started.single.$2, WindowsUpdaterPlatform.installerArgs);
    expect(started.single.$1.endsWith('aethone-$_ver-windows-x64-setup.exe'), isTrue);
    expect(quit, 1);
  });

  test('a checksum that does not match the published one: nothing is kept or run', () async {
    final started = <String>[];
    final platform = WindowsUpdaterPlatform(updatesDir: tmp.path, arch: 'x64', start: (e, a) async {
      started.add(e);
      return 1;
    });
    final bad = 'a' * 64;
    final svc = UpdateService(
      http: _http(sums: '$bad  aethone-$_ver-windows-x64-setup.exe\n', x64Digest: bad),
      platform: platform,
      prefs: SharedPreferences.getInstance(),
      sleep: (_) async {},
    );
    final c = UpdateController(service: svc);
    await c.checkNow();
    await c.download();
    expect(c.phase, UpdatePhase.error);
    expect(c.failure, UpdateFailure.checksumMismatch);
    expect(File('${tmp.path}/aethone-$_ver-windows-x64-setup.exe').existsSync(), isFalse);
    expect(started, isEmpty);
  });

  test('GitHub digest and SHA256SUMS disagree: refused before any download', () async {
    final platform = WindowsUpdaterPlatform(updatesDir: tmp.path, arch: 'x64');
    final svc = UpdateService(
      http: _http(x64Digest: 'b' * 64),
      platform: platform,
      prefs: SharedPreferences.getInstance(),
      sleep: (_) async {},
    );
    final c = UpdateController(service: svc);
    await c.checkNow();
    await c.download();
    expect(c.failure, UpdateFailure.githubDigestMismatch);
  });

  group('launch re-checks (nothing else is ever executed)', () {
    Future<String> launch(WindowsUpdaterPlatform p, String path, {String? sha, int? size}) => p.launchInstaller(
          path,
          sha256: sha ?? sha256Hex(_exe),
          minVersionCode: 0,
          expectedSize: size ?? _exe.length,
        );

    test('wrong name, outside the folder, wrong size, wrong hash', () async {
      var runs = 0;
      final p = WindowsUpdaterPlatform(updatesDir: tmp.path, start: (e, a) async => ++runs);
      final good = File('${tmp.path}/aethone-$_ver-windows-x64-setup.exe')..writeAsBytesSync(_exe);
      final evil = File('${tmp.path}/evil.exe')..writeAsBytesSync(_exe);
      final other = Directory.systemTemp.createTempSync('s311out');
      addTearDown(() => other.deleteSync(recursive: true));
      final outside = File('${other.path}/aethone-$_ver-windows-x64-setup.exe')..writeAsBytesSync(_exe);
      expect(await launch(p, evil.path), 'name');
      expect(await launch(p, outside.path), 'location');
      expect(await launch(p, good.path, size: 1), 'size');
      expect(await launch(p, good.path, sha: 'c' * 64), 'checksum');
      expect(good.existsSync(), isFalse, reason: 'a file that fails the hash is deleted');
      expect(runs, 0);
      good.writeAsBytesSync(_exe);
      expect(await launch(p, good.path), 'started');
      expect(runs, 1);
    });

    test('a process that cannot start is reported, not shown as started', () async {
      final p = WindowsUpdaterPlatform(
        updatesDir: tmp.path,
        start: (e, a) async => throw const ProcessException('x', [], 'denied', 1223),
      );
      final f = File('${tmp.path}/aethone-$_ver-windows-x64-setup.exe')..writeAsBytesSync(_exe);
      expect(await launch(p, f.path), 'start:1223');
    });
  });
}
