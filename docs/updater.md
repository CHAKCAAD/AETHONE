# In-app updater («به‌روزرسانی») — GitHub issue #16 item 3

Settings › **Updates / به‌روزرسانی** (category list + settings search).

## What it does

| Step | How |
|---|---|
| Check | `GET https://api.github.com/repos/CHAKCAAD/AETHONE/releases/latest` (stable only; drafts / prereleases / `-suffix` tags are never offered). `If-None-Match` with the cached ETag, so a repeat check is a free `304`. Manual button on the page. |
| Start-up prompt | Optional toggle (default **on**), Android only, **at most once per 24 h**, one GET ~6 s after launch, an in-app dialog («Later» / «View»). No background service, no WorkManager, no alarms. |
| Compare | Release tag (`v1.0.6`) vs installed `versionName` + `versionCode` (PackageManager; desktop: `lib/core/app_meta.dart`). Same core version ⇒ not newer; the APK's own `versionCode` is checked again after download. |
| Pick APK | `Build.SUPPORTED_ABIS` order → `aethone-<version>-<abi>.apk`; fallback `aethone-<version>-universal.apk` when published. |
| Checksum | Every `SHA256SUMS*.txt` asset is fetched **before** the APK. The APK must have an entry; GitHub's own asset `digest` (when the API returns one) must agree. **No checksum ⇒ no download, no install.** |
| Download | `cache/updates/<asset>.part`, resumed with `Range` across interruptions / app restarts; servers ignoring `Range` restart cleanly; backoff retries on network errors, timeouts, 403/429/5xx; 30 s idle timeout; cancel keeps the partial file. Redirects are followed manually, https + GitHub hosts only. Plain app networking — works with or without the tunnel. |
| Verify (fail closed) | size == asset size · SHA-256 == published · `packageName` == the app's · `versionCode` > installed · exactly ONE signer, == the installed app's signer, == the pinned key. Any mismatch deletes the file and shows a clear message. |
| Install | `ACTION_VIEW` through `FileProvider` (`${applicationId}.updater.fileprovider`, exposes only `cache/updates/`) to the **system installer** — the user confirms there. `REQUEST_INSTALL_PACKAGES`; when «install unknown apps» is off, the page opens that settings screen. Native code re-verifies hash / package / versionCode / signer right before the hand-off. Never a silent install. |

In-place upgrade keeps settings and data. Builds signed with the **old key (≤ 1.0.3)** cannot be upgraded in place (the page says so; the verifier refuses).

## Pinned signing certificate

`2E:69:DC:89:A5:35:93:F5:F4:83:B8:75:79:A6:17:2D:56:34:0D:FB:18:D4:76:E6:89:A5:34:8A:C0:AD:A7:07`

Source: `docs/releases/1.0.5.md` («Android signing certificate SHA-256 (unchanged since 1.0.4)»). Copies: `lib/updater/signing_pin.dart`, `android/.../update/UpdateChannel.kt`. `test/updater_test.dart` fails if any copy drifts from the release document.

## Release requirement (action needed)

The real **v1.0.5** release publishes `SHA256SUMS.txt` and `SHA256SUMS-arm64.txt`, but they list only the Windows installers — **no APK is covered**, so the updater refuses those APKs by design. For in-app updates to work, a release must attach a checksum file listing the APKs, e.g. `SHA256SUMS-android.txt`:

```
<sha256>  aethone-1.0.6-arm64-v8a.apk
<sha256>  aethone-1.0.6-armeabi-v7a.apk
<sha256>  aethone-1.0.6-x86_64.apk
```

Any asset named `SHA256SUMS*.txt` is read (GNU `sha256sum` or BSD format, CRLF ok); conflicting entries fail closed. Note that `windows-installer.yml` uploads its own `SHA256SUMS.txt`, so an APK list should use a distinct name.

## Desktop

Windows / Linux show installed vs latest version, release notes and a link to the release page; nothing is downloaded or installed.

## Code

- `lib/updater/` — models (semver, release JSON, ABI pick, checksum parser, notes sanitizer), HTTP seam (`dart:io` HttpClient — no new package), service (check / download / verify), controller, platform channel `aethone/updater`.
- `lib/features/settings/updates_page.dart`, `lib/l10n/app_strings_updater.dart` (fa/en/ru/zh/tk).
- `android/app/src/main/kotlin/com/chakcaad/aethone/update/UpdateChannel.kt`, manifest permission + provider, `res/xml/updater_file_paths.xml`.
- Tests: `test/updater_test.dart`, `test/updater_page_test.dart`.
