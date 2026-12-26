/// Pure data + parsing for the in-app updater (no I/O, fully unit-tested):
/// version comparison, the GitHub release JSON, APK selection by ABI,
/// checksum-file parsing and the release-notes sanitizer.
///
/// Asset naming is taken from the REAL v1.0.5 release (id 479781605):
///   aethone-1.0.5-arm64-v8a.apk / -armeabi-v7a.apk / -x86_64.apk
///   aethone-1.0.5-windows-x64-setup.exe / -windows-arm64-setup.exe
///   SHA256SUMS.txt / SHA256SUMS-arm64.txt   (GNU `sha256sum` format, CRLF)
library;

/// Repository the updater talks to. Fixed — never taken from user input
/// or from fetched content.
const String updaterRepoOwner = 'CHAKCAAD';
const String updaterRepoName = 'AETHONE';
const String updaterReleasesPage =
    'https://github.com/$updaterRepoOwner/$updaterRepoName/releases';
const String updaterLatestApi =
    'https://api.github.com/repos/$updaterRepoOwner/$updaterRepoName/releases/latest';

/// A semantic version with the optional `+build` number pubspec / Android
/// versionCode carry.
class SemVer implements Comparable<SemVer> {
  const SemVer(this.major, this.minor, this.patch, {this.pre, this.build});

  final int major;
  final int minor;
  final int patch;

  /// `-beta.1` style suffix (prereleases are never offered).
  final String? pre;

  /// `+6` build number (Android versionCode).
  final int? build;

  static final RegExp _re = RegExp(
    r'^[vV]?(\d{1,6})\.(\d{1,6})(?:\.(\d{1,6}))?(?:-([0-9A-Za-z.\-]+))?(?:\+(\d{1,9}))?$',
  );

  /// [strict] (release tags): `x.y.z` must be complete and at most one
  /// leading `v` — `v1.0`, `1.0.5.1`, `vv1.0.5` and `1.0.5 beta` are invalid.
  static SemVer? tryParse(String? raw, {bool strict = false}) {
    if (raw == null) return null;
    final m = _re.firstMatch(raw.trim());
    if (m == null) return null;
    if (strict && m.group(3) == null) return null;
    return SemVer(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3) ?? '0'),
      pre: m.group(4),
      build: m.group(5) == null ? null : int.parse(m.group(5)!),
    );
  }

  bool get isPrerelease => pre != null && pre!.isNotEmpty;

  /// `1.0.5` (no build, no prerelease) — the string release assets use.
  String get core => '$major.$minor.$patch';

  int _compareCore(SemVer o) {
    if (major != o.major) return major.compareTo(o.major);
    if (minor != o.minor) return minor.compareTo(o.minor);
    return patch.compareTo(o.patch);
  }

  /// SemVer 2.0 precedence: core first, a prerelease sorts BEFORE its
  /// release. Build metadata (`+N`) is IGNORED (SemVer §10): `1.0.5+7` and
  /// `1.0.5+6` have equal precedence. The build number / Android
  /// versionCode is a separate gate ([buildNumber], the native
  /// versionCode check) — see docs/updater.md «Version policy».
  @override
  int compareTo(SemVer o) {
    final c = _compareCore(o);
    if (c != 0) return c;
    if (isPrerelease != o.isPrerelease) return isPrerelease ? -1 : 1;
    if (isPrerelease && o.isPrerelease) {
      final p = pre!.compareTo(o.pre!);
      if (p != 0) return p;
    }
    return 0;
  }

  /// Build number comparison for diagnostics / display only.
  int compareBuild(SemVer o) => (build ?? 0).compareTo(o.build ?? 0);

  @override
  String toString() =>
      '$core${isPrerelease ? '-$pre' : ''}${build != null ? '+$build' : ''}';
}

/// True when [latest] is a STABLE version strictly newer than [installed]
/// by SemVer precedence. An equal versionName is NEVER offered, whatever
/// build number either side carries (`v1.0.5+7` over an installed 1.0.5+6
/// is "up to date"): the release workflow refuses to publish a versionName
/// twice, so «same name, higher build» can only come from a hand-made tag,
/// and the displayed version would not change. The APK's own versionCode
/// is checked again (must be > installed) after download and natively.
bool isNewerVersion(SemVer latest, SemVer installed) {
  if (latest.isPrerelease) return false;
  return latest.compareTo(installed) > 0;
}

/// Flutter `--split-per-abi` publishes versionCode = 1000 × abiCode + build
/// (armeabi-v7a 1, arm64-v8a 2, x86_64 4; measured on the real v1.0.5 APKs:
/// 1006 / 2006 / 4006 for pubspec 1.0.5+6). The pubspec build number is the
/// remainder; a plain (non-split) versionCode < 1000 is the build itself.
int buildNumberFromVersionCode(int versionCode) =>
    versionCode >= 1000 ? versionCode % 1000 : versionCode;

class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
    this.githubSha256,
    this.contentType,
  });

  final String name;
  final String downloadUrl;
  final int size;

  /// GitHub's own server-computed `digest` (`sha256:<hex>`), when the API
  /// returns one. Used as a CROSS-CHECK only — the published checksum
  /// file stays mandatory.
  final String? githubSha256;
  final String? contentType;

  static ReleaseAsset? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name'];
    final url = j['browser_download_url'];
    final size = j['size'];
    if (name is! String || url is! String || size is! int) return null;
    String? digest;
    final d = j['digest'];
    if (d is String && d.toLowerCase().startsWith('sha256:')) {
      final hex = d.substring(7).toLowerCase();
      if (RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) digest = hex;
    }
    final ct = j['content_type'];
    return ReleaseAsset(
      name: name,
      downloadUrl: url,
      size: size,
      githubSha256: digest,
      contentType: ct is String ? ct : null,
    );
  }
}

class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.name,
    required this.body,
    required this.htmlUrl,
    required this.draft,
    required this.prerelease,
    required this.assets,
    this.publishedAt,
  });

  final String tagName;
  final String name;
  final String body;
  final String htmlUrl;
  final bool draft;
  final bool prerelease;
  final List<ReleaseAsset> assets;
  final DateTime? publishedAt;

  SemVer? get version => SemVer.tryParse(tagName, strict: true);

  /// Stable = not a draft, not flagged prerelease, and a tag that parses
  /// as a complete x.y.z (a `-beta` tag is a prerelease whatever the flag;
  /// an unparsable tag such as `v1.0.4-windows` or `latest` is never
  /// stable).
  bool get isStable =>
      !draft && !prerelease && version != null && !version!.isPrerelease;

  /// Only the repository's own release pages are ever opened.
  String get safeHtmlUrl =>
      htmlUrl.startsWith('$updaterReleasesPage/') ? htmlUrl : updaterReleasesPage;

  /// Throws [FormatException] on anything that is not a release object.
  static ReleaseInfo fromJson(Object? j) {
    if (j is! Map) throw const FormatException('release: not an object');
    final tag = j['tag_name'];
    if (tag is! String || tag.isEmpty) {
      throw const FormatException('release: tag_name missing');
    }
    final rawAssets = j['assets'];
    final assets = <ReleaseAsset>[
      if (rawAssets is List)
        for (final a in rawAssets) ?ReleaseAsset.fromJson(a),
    ];
    final name = j['name'];
    final body = j['body'];
    final html = j['html_url'];
    final pub = j['published_at'];
    return ReleaseInfo(
      tagName: tag,
      name: name is String ? name : tag,
      body: body is String ? body : '',
      htmlUrl: html is String ? html : updaterReleasesPage,
      draft: j['draft'] == true,
      prerelease: j['prerelease'] == true,
      assets: assets,
      publishedAt: pub is String ? DateTime.tryParse(pub) : null,
    );
  }

  ReleaseAsset? assetNamed(String n) {
    for (final a in assets) {
      if (a.name == n) return a;
    }
    return null;
  }

  /// Every published checksum file (SHA256SUMS.txt, SHA256SUMS-arm64.txt,
  /// SHA256SUMS-android.txt, …).
  List<ReleaseAsset> get checksumAssets => [
    for (final a in assets)
      if (isChecksumAssetName(a.name)) a,
  ];
}

bool isChecksumAssetName(String name) =>
    RegExp(r'^SHA256SUMS([\-_.][A-Za-z0-9_\-.]*)?(\.txt)?$').hasMatch(name);

/// The APK file name the release workflow publishes for one ABI.
String apkAssetName(String version, String abi) => 'aethone-$version-$abi.apk';

/// Picks the APK for the device: the FIRST of [supportedAbis] (Android's
/// Build.SUPPORTED_ABIS order = most preferred first) that is published,
/// else a universal APK when one is published, else null.
ReleaseAsset? selectApkAsset(
  ReleaseInfo release,
  List<String> supportedAbis,
) {
  final v = release.version;
  if (v == null) return null;
  final version = v.core;
  for (final abi in supportedAbis) {
    final a = release.assetNamed(apkAssetName(version, abi));
    if (a != null) return a;
  }
  return release.assetNamed(apkAssetName(version, 'universal'));
}

/// S3.11 item 5 — the Windows installer name windows-installer.yml builds
/// (aethone.iss OutputBaseFilename = `aethone-<ver>-windows-<arch>-setup`)
/// and the release publishes, e.g. aethone-1.0.6-windows-x64-setup.exe.
String windowsAssetName(String version, String arch) => 'aethone-$version-windows-$arch-setup.exe';

/// The `supportedAbis` entry a Windows host reports (`windows-x64`,
/// `windows-arm64`); Android ABIs never start with it.
bool isWindowsAbi(String abi) => abi.startsWith('windows-');

/// Picks the Windows installer for the host's architecture. An arm64 host
/// falls back to the x64 installer (Windows on ARM runs x64 apps); an x64
/// host never takes the arm64 one.
ReleaseAsset? selectWindowsAsset(ReleaseInfo release, List<String> supportedAbis) {
  final v = release.version;
  if (v == null) return null;
  for (final abi in supportedAbis) {
    if (!isWindowsAbi(abi)) continue;
    final a = release.assetNamed(windowsAssetName(v.core, abi.substring('windows-'.length)));
    if (a != null) return a;
  }
  return null;
}

/// Parses `sha256sum` output (GNU `<hex>  <name>` / `<hex> *<name>`, CRLF
/// tolerated, `./` or `dist/` prefixes reduced to the base name) and the
/// BSD form `SHA256 (<name>) = <hex>`. Hashes are lower-cased. Two
/// DIFFERENT hashes for one name throw [FormatException] (fail closed).
Map<String, String> parseChecksums(String text) {
  final out = <String, String>{};
  final gnu = RegExp(r'^([0-9A-Fa-f]{64})\s+\*?(.+)$');
  final bsd = RegExp(r'^SHA256\s*\((.+)\)\s*=\s*([0-9A-Fa-f]{64})$');
  for (var line in text.split('\n')) {
    line = line.replaceAll('\r', '').trim();
    if (line.startsWith('\uFEFF')) line = line.substring(1);
    if (line.isEmpty || line.startsWith('#')) continue;
    String? hash;
    String? name;
    final g = gnu.firstMatch(line);
    if (g != null) {
      hash = g.group(1);
      name = g.group(2);
    } else {
      final b = bsd.firstMatch(line);
      if (b != null) {
        name = b.group(1);
        hash = b.group(2);
      }
    }
    if (hash == null || name == null) continue;
    name = name.trim();
    final slash = name.lastIndexOf(RegExp(r'[/\\]'));
    if (slash >= 0) name = name.substring(slash + 1);
    if (name.isEmpty) continue;
    hash = hash.toLowerCase();
    final prev = out[name];
    if (prev != null && prev != hash) {
      throw FormatException('conflicting checksums for $name');
    }
    out[name] = hash;
  }
  return out;
}

/// Merges several parsed checksum files; a conflict throws.
Map<String, String> mergeChecksums(Iterable<Map<String, String>> maps) {
  final out = <String, String>{};
  for (final m in maps) {
    m.forEach((k, v) {
      final prev = out[k];
      if (prev != null && prev != v) {
        throw FormatException('conflicting checksums for $k');
      }
      out[k] = v;
    });
  }
  return out;
}

/// The release body as PLAIN text: HTML tags, images and badges dropped,
/// markdown links reduced to their label, entities decoded, control
/// characters (except newline/tab and the ZWNJ/ZWJ Persian needs) removed.
/// Nothing in it is ever rendered as a link or markup.
String plainReleaseNotes(String body, {int maxChars = 6000}) {
  var t = body.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  t = t.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  t = t.replaceAll(RegExp(r'<img\b[^>]*>', caseSensitive: false), '');
  t = t.replaceAll(
    RegExp(r'<\s*(br|/p|/div|/tr|/li|/h[1-6]|/table)\b[^>]*>', caseSensitive: false),
    '\n',
  );
  t = t.replaceAll(RegExp(r'<\s*(td|th)\b[^>]*>', caseSensitive: false), ' ');
  t = t.replaceAll(RegExp(r'<[^>]*>'), '');
  // markdown images (badges) — dropped; links keep their label.
  t = t.replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '');
  t = t.replaceAllMapped(
    RegExp(r'\[([^\]]+)\]\([^)]*\)'),
    (m) => m.group(1)!,
  );
  const entities = {
    '&nbsp;': ' ',
    '&lt;': '<',
    '&gt;': '>',
    '&quot;': '"',
    '&#39;': "'",
    '&apos;': "'",
    '&amp;': '&', // last: never double-decode
  };
  entities.forEach((k, v) => t = t.replaceAll(k, v));
  t = t.replaceAll(
    RegExp('[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F\u202A-\u202E\u2066-\u2069]'),
    '',
  );
  final lines = t.split('\n').map((l) => l.trimRight()).toList();
  t = lines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  if (t.length > maxChars) t = '${t.substring(0, maxChars).trimRight()}…';
  return t;
}
