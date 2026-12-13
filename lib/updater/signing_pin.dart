/// The pinned Android release-signing certificate (GitHub issue #16 item 3).
///
/// SOURCE (never a guess): docs/releases/1.0.5.md — «Android signing
/// certificate SHA-256 (unchanged since 1.0.4)». The same value is pinned
/// natively in android/app/src/main/kotlin/com/chakcaad/aethone/update/
/// UpdateChannel.kt; test/updater_test.dart asserts the two copies and the
/// release document agree, so they can never drift apart.
///
/// Builds signed with the OLD (compromised, ≤1.0.3) key carry a different
/// certificate and can never be upgraded in place by Android.
library;

/// Colon-separated upper-case form, exactly as docs/releases/1.0.5.md
/// prints it.
const String pinnedReleaseSignerSha256 =
    '2E:69:DC:89:A5:35:93:F5:F4:83:B8:75:79:A6:17:2D:'
    '56:34:0D:FB:18:D4:76:E6:89:A5:34:8A:C0:AD:A7:07';

/// Normalizes a certificate digest to bare upper-case hex (no separators)
/// so `2e69dc…`, `2E:69:DC:…` and `2E 69 DC …` compare equal.
String normalizeCertDigest(String raw) =>
    raw.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
