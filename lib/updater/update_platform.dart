/// The native side of the updater (Android: `aethone/updater`, see
/// android/.../update/UpdateChannel.kt). Desktop builds get a stub that
/// reports the app_meta version and never installs anything.
library;

import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;

import '../core/app_meta.dart';
import 'sha256_dart.dart';

class InstalledAppInfo {
  const InstalledAppInfo({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.supportedAbis,
    required this.signers,
    required this.updatesDir,
  });

  final String packageName;
  final String versionName;
  final int versionCode;

  /// Build.SUPPORTED_ABIS — most preferred first.
  final List<String> supportedAbis;

  /// SHA-256 of the INSTALLED app's current signing certificate(s).
  final List<String> signers;

  /// Private cache directory the downloads live in (null on desktop).
  final String? updatesDir;
}

class ApkArchiveInfo {
  const ApkArchiveInfo({
    required this.packageName,
    required this.versionCode,
    required this.versionName,
    required this.signers,
  });

  final String packageName;
  final int versionCode;
  final String versionName;

  /// SHA-256 of every certificate the archive's APK contents are signed by.
  final List<String> signers;
}

abstract class UpdaterPlatform {
  /// True only where an APK can be handed to the system installer.
  bool get supportsInstall;

  Future<InstalledAppInfo> installedInfo();

  /// Lower-case hex SHA-256 of a file (native, off the UI thread).
  Future<String> sha256File(String path);

  /// Reads package name / versionCode / signer of a downloaded APK
  /// (PackageManager.getPackageArchiveInfo). null = not a readable APK.
  Future<ApkArchiveInfo?> inspectApk(String path);

  /// PackageManager.canRequestPackageInstalls() (API 26+; true below).
  Future<bool> canRequestInstalls();

  /// Opens the «install unknown apps» screen for this app. false = no
  /// settings screen could be opened (never reported as success).
  Future<bool> openInstallPermissionSettings();

  /// Usable bytes on the volume of [dir] (StatFs). null = unknown.
  Future<int?> freeSpace(String dir);

  /// Re-verifies natively (canonical path inside cache/updates, no
  /// symlink, .apk, exact [expectedSize], SHA-256, package, versionCode >
  /// installed, exactly one signer == installed signer == pin, install
  /// permission) and only then opens the SYSTEM package installer, which
  /// asks the user to confirm. Returns 'started' or a failure code
  /// (docs/updater.md «Native checks»).
  Future<String> launchInstaller(
    String path, {
    required String sha256,
    required int minVersionCode,
    required int expectedSize,
  });

  static UpdaterPlatform? _instance;
  static UpdaterPlatform get instance =>
      _instance ??= Platform.isAndroid
          ? MethodChannelUpdaterPlatform()
          // S3.11 item 5 — Windows downloads and installs in-app too
          : Platform.isWindows
              ? WindowsUpdaterPlatform()
              : const DesktopUpdaterPlatform();
  static set instance(UpdaterPlatform p) => _instance = p;
}

class MethodChannelUpdaterPlatform implements UpdaterPlatform {
  MethodChannelUpdaterPlatform({MethodChannel? channel})
    : _ch = channel ?? const MethodChannel('aethone/updater');

  final MethodChannel _ch;

  @override
  bool get supportsInstall => true;

  static List<String> _strings(Object? v) => [
    if (v is List)
      for (final e in v)
        if (e is String) e,
  ];

  @override
  Future<InstalledAppInfo> installedInfo() async {
    final m = await _ch.invokeMapMethod<String, Object?>('info') ?? const {};
    return InstalledAppInfo(
      packageName: (m['packageName'] as String?) ?? '',
      versionName: (m['versionName'] as String?) ?? appVersion,
      versionCode: (m['versionCode'] as num?)?.toInt() ?? appBuildNumber,
      supportedAbis: _strings(m['abis']),
      signers: _strings(m['signers']),
      updatesDir: m['updatesDir'] as String?,
    );
  }

  @override
  Future<String> sha256File(String path) async =>
      (await _ch.invokeMethod<String>('sha256', {'path': path})) ?? '';

  @override
  Future<ApkArchiveInfo?> inspectApk(String path) async {
    final m = await _ch.invokeMapMethod<String, Object?>(
      'inspectApk',
      {'path': path},
    );
    if (m == null) return null;
    return ApkArchiveInfo(
      packageName: (m['packageName'] as String?) ?? '',
      versionCode: (m['versionCode'] as num?)?.toInt() ?? -1,
      versionName: (m['versionName'] as String?) ?? '',
      signers: _strings(m['signers']),
    );
  }

  @override
  Future<bool> canRequestInstalls() async =>
      (await _ch.invokeMethod<bool>('canRequestInstalls')) ?? false;

  @override
  Future<bool> openInstallPermissionSettings() async =>
      (await _ch.invokeMethod<bool>('openInstallSettings')) ?? false;

  @override
  Future<int?> freeSpace(String dir) async =>
      (await _ch.invokeMethod<num>('freeSpace', {'path': dir}))?.toInt();

  @override
  Future<String> launchInstaller(
    String path, {
    required String sha256,
    required int minVersionCode,
    required int expectedSize,
  }) async =>
      (await _ch.invokeMethod<String>('install', {
        'path': path,
        'sha256': sha256,
        'minVersionCode': minVersionCode,
        'size': expectedSize,
      })) ??
      'error';
}

/// Windows / Linux / test hosts: version info only.
class DesktopUpdaterPlatform implements UpdaterPlatform {
  const DesktopUpdaterPlatform();

  @override
  bool get supportsInstall => false;

  @override
  Future<InstalledAppInfo> installedInfo() async => const InstalledAppInfo(
    packageName: 'com.chakcaad.aethone',
    versionName: appVersion,
    versionCode: appBuildNumber,
    supportedAbis: [],
    signers: [],
    updatesDir: null,
  );

  @override
  Future<String> sha256File(String path) =>
      throw UnsupportedError('desktop: no in-app install');

  @override
  Future<ApkArchiveInfo?> inspectApk(String path) async => null;

  @override
  Future<bool> canRequestInstalls() async => false;

  @override
  Future<bool> openInstallPermissionSettings() async => false;

  @override
  Future<int?> freeSpace(String dir) async => null;

  @override
  Future<String> launchInstaller(
    String path, {
    required String sha256,
    required int minVersionCode,
    required int expectedSize,
  }) async => 'unsupported';
}

/// Starts a program detached (tests replace it). Returns the process id.
typedef UpdaterProcessStarter = Future<int> Function(String exe, List<String> args);

Future<int> _startDetached(String exe, List<String> args) async {
  final p = await Process.start(exe, args, mode: ProcessStartMode.detached, runInShell: false);
  return p.pid;
}

/// S3.11 item 5 — the Windows updater platform.
///
///  * the host is reported as `windows-x64` / `windows-arm64` in
///    [InstalledAppInfo.supportedAbis] (selectWindowsAsset picks
///    `aethone-<ver>-windows-<arch>-setup.exe`);
///  * downloads live in %LOCALAPPDATA%\AETHONE\updates (the user's own,
///    non-roaming, writable without elevation);
///  * the installer is NOT code-signed (SmartScreen may warn): its
///    integrity rests on the release's SHA256SUMS file AND GitHub's own
///    asset digest, both checked before and again right before launch;
///  * [launchInstaller] re-checks (inside the updates folder, the exact
///    installer name, size, SHA-256) and starts the Inno Setup installer
///    detached, interactive: `/SP-` (no «This will install…» prompt),
///    `/CLOSEAPPLICATIONS` (Restart Manager closes anything still holding
///    the files), `/NORESTART`. The installer elevates itself (UAC,
///    PrivilegesRequired=admin); the app then quits so no file is locked,
///    and the installer's last page offers to start AETHONE again.
class WindowsUpdaterPlatform implements UpdaterPlatform {
  WindowsUpdaterPlatform({
    String? updatesDir,
    String? arch,
    UpdaterProcessStarter? start,
    Future<String> Function(String path)? hash,
  })  : _dir = updatesDir,
        _arch = arch,  // ignore: prefer_initializing_formals
        _start = start ?? _startDetached,
        _hash = hash ?? sha256OfFile;

  final String? _dir;
  final String? _arch;
  final UpdaterProcessStarter _start;
  final Future<String> Function(String path) _hash;

  /// The arguments the installer is started with (interactive; see above).
  static const List<String> installerArgs = ['/SP-', '/CLOSEAPPLICATIONS', '/NORESTART'];

  /// The installer name a launch accepts (nothing else is ever executed).
  static final RegExp installerName = RegExp(r'^aethone-\d+\.\d+\.\d+-windows-(x64|arm64)-setup\.exe$');

  static String hostArch() => Abi.current() == Abi.windowsArm64 ? 'arm64' : 'x64';

  static String defaultUpdatesDir() {
    final base = Platform.environment['LOCALAPPDATA'];
    if (base != null && base.isNotEmpty) return '$base\\AETHONE\\updates';
    return '${Directory.systemTemp.path}${Platform.pathSeparator}aethone-updates';
  }

  String get updatesDir => _dir ?? defaultUpdatesDir();

  @override
  bool get supportsInstall => true;

  @override
  Future<InstalledAppInfo> installedInfo() async {
    final arch = _arch ?? hostArch();
    return InstalledAppInfo(
      packageName: 'com.chakcaad.aethone',
      versionName: appVersion,
      versionCode: appBuildNumber,
      // arm64 first, x64 as the fallback Windows on ARM can run
      supportedAbis: arch == 'arm64' ? const ['windows-arm64', 'windows-x64'] : const ['windows-x64'],
      signers: const [],
      updatesDir: updatesDir,
    );
  }

  @override
  Future<String> sha256File(String path) => _hash(path);

  @override
  Future<ApkArchiveInfo?> inspectApk(String path) async => null;

  @override
  Future<bool> canRequestInstalls() async => true;

  @override
  Future<bool> openInstallPermissionSettings() async => false;

  @override
  Future<int?> freeSpace(String dir) async => null;

  @override
  Future<String> launchInstaller(
    String path, {
    required String sha256,
    required int minVersionCode,
    required int expectedSize,
  }) async {
    final f = File(path);
    final name = f.uri.pathSegments.isEmpty ? '' : f.uri.pathSegments.last;
    if (!installerName.hasMatch(name)) return 'name';
    String norm(String p) => p.replaceAll('/', '\\').toLowerCase();
    final dir = norm(Directory(updatesDir).absolute.path);
    final abs = norm(f.absolute.path);
    if (!abs.startsWith(dir.endsWith('\\') ? dir : '$dir\\')) return 'location';
    if (FileSystemEntity.isLinkSync(path)) return 'location';
    if (!await f.exists()) return 'missing';
    if (await f.length() != expectedSize) return 'size';
    final got = (await _hash(path)).toLowerCase();
    if (got.isEmpty || got != sha256.toLowerCase()) {
      try {
        await f.delete();
      } on FileSystemException {
        // best effort
      }
      return 'checksum';
    }
    try {
      await _start(f.absolute.path, installerArgs);
    } on ProcessException catch (e) {
      return 'start:${e.errorCode}';
    }
    return 'started';
  }
}
