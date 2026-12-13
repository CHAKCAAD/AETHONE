/// Fakes for the in-app updater tests: a scripted HTTP seam and a native
/// platform stub (no method channel, no PackageManager).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aethone/updater/signing_pin.dart';
import 'package:aethone/updater/update_http.dart';
import 'package:aethone/updater/update_platform.dart';

typedef FakeHandler = FutureOr<UpdateHttpResponse> Function(
  Uri uri,
  Map<String, String> headers,
);

class FakeUpdateHttp implements UpdateHttp {
  FakeUpdateHttp(this.handler);

  FakeHandler handler;
  final List<(Uri, Map<String, String>)> requests = [];

  @override
  Future<UpdateHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    requests.add((uri, Map.of(headers)));
    return handler(uri, headers);
  }

  @override
  void close() {}
}

UpdateHttpResponse jsonResponse(
  Object body, {
  int status = 200,
  Map<String, String> headers = const {},
}) {
  final bytes = utf8.encode(jsonEncode(body));
  return UpdateHttpResponse(
    statusCode: status,
    headers: headers,
    body: Stream.value(bytes),
    contentLength: bytes.length,
  );
}

UpdateHttpResponse textResponse(String text, {int status = 200}) {
  final bytes = utf8.encode(text);
  return UpdateHttpResponse(
    statusCode: status,
    headers: const {},
    body: Stream.value(bytes),
    contentLength: bytes.length,
  );
}

UpdateHttpResponse emptyResponse(int status, {Map<String, String> headers = const {}}) =>
    UpdateHttpResponse(
      statusCode: status,
      headers: headers,
      body: const Stream.empty(),
    );

/// A body that delivers [bytes] and then fails with a socket error
/// (an interrupted download).
UpdateHttpResponse brokenBody(
  int status,
  List<int> bytes, {
  Map<String, String> headers = const {},
  int contentLength = -1,
}) {
  final c = StreamController<List<int>>();
  c.add(bytes);
  c.addError(const SocketException('connection reset'));
  c.close();
  return UpdateHttpResponse(
    statusCode: status,
    headers: headers,
    body: c.stream,
    contentLength: contentLength,
  );
}

class FakeUpdaterPlatform implements UpdaterPlatform {
  FakeUpdaterPlatform({
    this.install = true,
    this.versionName = '1.0.5',
    this.versionCode = 6,
    this.abis = const ['arm64-v8a', 'armeabi-v7a', 'armeabi'],
    List<String>? signers,
    this.updatesDir,
  }) : signers = signers ?? [pinnedReleaseSignerSha256];

  final bool install;
  String versionName;
  int versionCode;
  List<String> abis;
  List<String> signers;
  String? updatesDir;

  /// What sha256File returns (null = fail).
  String? sha256;
  ApkArchiveInfo? archive;
  bool canInstalls = true;
  int permissionScreens = 0;
  final List<String> launched = [];

  @override
  bool get supportsInstall => install;

  @override
  Future<InstalledAppInfo> installedInfo() async => InstalledAppInfo(
    packageName: 'com.chakcaad.aethone',
    versionName: versionName,
    versionCode: versionCode,
    supportedAbis: abis,
    signers: signers,
    updatesDir: updatesDir,
  );

  @override
  Future<String> sha256File(String path) async => sha256 ?? '';

  @override
  Future<ApkArchiveInfo?> inspectApk(String path) async => archive;

  @override
  Future<bool> canRequestInstalls() async => canInstalls;

  /// false = the settings screen cannot be opened.
  bool settingsOpen = true;

  /// What freeSpace() reports (null = unknown).
  int? free;

  /// What the native installer hand-off answers.
  String installResult = 'started';
  final List<int> installSizes = [];

  @override
  Future<bool> openInstallPermissionSettings() async {
    permissionScreens++;
    return settingsOpen;
  }

  @override
  Future<int?> freeSpace(String dir) async => free;

  @override
  Future<String> launchInstaller(
    String path, {
    required String sha256,
    required int minVersionCode,
    required int expectedSize,
  }) async {
    launched.add(path);
    installSizes.add(expectedSize);
    return installResult;
  }
}

/// A release JSON shaped exactly like the real v1.0.5 API answer
/// (id 479781605), re-versioned to [version].
Map<String, Object?> releaseJson({
  String version = '1.0.6',
  bool prerelease = false,
  bool draft = false,
  bool withApkChecksums = true,
  String body = '**Download:**\n<img src="https://img.shields.io/x"> notes for VERSION',
  Map<String, String> digests = const {},
  int apkSize = 10,
}) {
  final base = 'https://github.com/CHAKCAAD/AETHONE/releases/download/v$version';
  Map<String, Object?> asset(String name, int size, String ct) => {
    'name': name,
    'size': size,
    'browser_download_url': '$base/$name',
    'content_type': ct,
    if (digests[name] != null) 'digest': 'sha256:${digests[name]}',
  };
  const apk = 'application/vnd.android.package-archive';
  return {
    'id': 479781605,
    'tag_name': 'v$version',
    'name': 'AETHONE $version',
    'draft': draft,
    'prerelease': prerelease,
    'html_url': 'https://github.com/CHAKCAAD/AETHONE/releases/tag/v$version',
    'published_at': '2026-12-01T10:00:00Z',
    'body': body.replaceAll('VERSION', version),
    'assets': [
      asset('aethone-$version-arm64-v8a.apk', apkSize, apk),
      asset('aethone-$version-armeabi-v7a.apk', apkSize, apk),
      asset('aethone-$version-windows-arm64-setup.exe', 68218922, 'application/octet-stream'),
      asset('aethone-$version-windows-x64-setup.exe', 79993293, 'application/octet-stream'),
      asset('aethone-$version-x86_64.apk', apkSize, apk),
      asset('SHA256SUMS-arm64.txt', 105, 'text/plain; charset=utf-8'),
      asset('SHA256SUMS.txt', 103, 'text/plain; charset=utf-8'),
      if (withApkChecksums)
        asset('SHA256SUMS-android.txt', 300, 'text/plain; charset=utf-8'),
    ],
  };
}
