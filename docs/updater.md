# In-app updater («به‌روزرسانی») — GitHub issue #16 item 3 (phase 2)

Settings › **Updates / به‌روزرسانی** (category list + settings search).

## What it does

| Step | How |
|---|---|
| Check | `GET https://api.github.com/repos/CHAKCAAD/AETHONE/releases/latest` (stable only). `If-None-Match` with the cached ETag (a repeat check is a free `304`). Concurrent checks share ONE request (single flight). Manual button on the page — never throttled. |
| Start-up prompt | Toggle (default **on**), Android only, ~6 s after launch, **once per app run** (rebuilds, locale changes and resumes never re-trigger it), **≤ 1 successful automatic check per 24 h**, failure backoff (below). Dialog only when an update exists («Later» / «View»). No background service, no WorkManager, no alarms, no automatic APK download. |
| Compare | See «Version policy». |
| Pick APK | `Build.SUPPORTED_ABIS` order → `aethone-<version>-<abi>.apk`; fallback `aethone-<version>-universal.apk` when published. |
| Checksum | Every `SHA256SUMS*.txt` asset (≤ 64 KiB each) is fetched **before** the APK. The APK must have an entry; GitHub's own asset `digest` must agree. Conflicts fail closed. **No checksum ⇒ no download, no install.** |
| Download | See «Download». |
| Verify (fail closed) | installed app signed by exactly the pin · size == asset size · SHA-256 == published (and == GitHub digest) · `packageName` == the app's · APK `versionName` == the release version shown · `versionCode` > installed · exactly ONE signer, == installed signer, == pin. Any mismatch deletes the file and shows a clear message. |
| Install | `ACTION_VIEW` via `FileProvider` (`${applicationId}.updater.fileprovider`, exposes only `cache/updates/`) to the **system installer** — the user confirms there. Never silent. See «Native checks». |

In-place upgrade keeps settings and data (same package, same key, higher versionCode).

## States (page)

checking · up to date (or «no stable release published» on a 404) · update available · downloading (%, cancel) · paused (network loss; partial kept → «Resume») · cancelled (partial kept → «Resume») · verifying · verified · needs install permission (opens settings; re-checked on return) · opening installer / installer open · install failed · not upgradeable (installed app not signed by the pin → reinstall message, no download) · error with a specific message (network, GitHub, invalid response, rate limited, checksum missing, checksum mismatch, invalid signature, size, version, disallowed redirect, asset gone, no space, permission screen unavailable). The page shows installed / new version, APK ABI + size, release notes as plain text, and the last **successful** check time. Strings in fa / en / ru / zh / tk (RTL for fa).

## Check bookkeeping and backoff

- `updater.lastAttemptMs` — every attempt. `updater.lastSuccessMs` — only a **valid** answer: `200` with complete release JSON (object, `tag_name`, `assets` list), `304` with a valid cached copy, or `404` (= no stable release exists).
- Failures — network, timeout, TLS, `5xx`, `403`/`429` rate limit, invalid/incomplete JSON, `304` without a valid cache, a disallowed redirect — never update the success time. Each consecutive failure sets `updater.nextRetryMs` = now + 15 min × 2^(n−1), capped at **4 h**; a later server hint wins (`Retry-After` seconds or HTTP-date; `X-RateLimit-Reset` when `X-RateLimit-Remaining: 0` or 429), clamped to 24 h. A success clears the counter. A stored time far in the future (clock moved back) is ignored.
- The phase-1 key `updater.lastCheckMs` (stamped on attempts) is read as an attempt only and removed.

## Network policy (`lib/updater/update_http.dart`)

- HTTPS only, port **443** only, no user-info, host on the allowlist: `api.github.com`, `github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`. Measured 2026-12-13 against v1.0.5: `browser_download_url` (`github.com/…/releases/download/…`) → 302 → `objects.githubusercontent.com`; the API asset URL → 302 → `release-assets.githubusercontent.com`. Other `*.githubusercontent.com` hosts are not allowed.
- Redirects followed manually, each hop re-validated (no https→http, no foreign host/port), at most 5. `authorization` / `cookie` / `proxy-authorization` are never sent nor forwarded. `accept-encoding: identity` and `autoUncompress = false` — byte counts are on-disk bytes.
- Size caps: release JSON 1 MiB, checksum file 64 KiB (declared `Content-Length` checked up front), APK 400 MiB and exactly the asset size.

## Download

- `cache/updates/<asset>.part`, resumed with `Range: bytes=<have>-`. `206` is accepted only for a Range request with a strict `Content-Range: bytes <have>-<size−1>/<size>` and a matching `Content-Length`; anything else restarts from zero. `200` to a Range request restarts cleanly (truncate). `416` → stale part deleted, restart. Short bodies resume; long bodies fail (size mismatch).
- Errors: `404`/`410` → asset gone (fatal); `403`/`408`/`429`/`5xx`/timeouts/offline → retry with backoff (`Retry-After` honoured; a hint > 2 min stops as «rate limited», resumable); a disallowed redirect → fatal; `ENOSPC` → «no space»; other `4xx` → GitHub error.
- Free space (StatFs) must cover the remaining bytes + 32 MiB before any request.
- The completed `.part` is **hashed before** the atomic rename to `<asset>.apk`; a mismatch deletes it. Only then package / version / signer are inspected.
- Cancel cancels the stream subscription, closes the file and keeps the `.part`; a new download waits for the cancelled one to unwind (no two writers). Stale files in `cache/updates/` (anything but the current asset and its `.part`) are deleted; symlinks are removed as links, never followed; nothing outside the directory is touched.

## Native checks (`UpdateChannel.kt`)

`sha256` / `inspectApk` only accept a path whose canonical form is a direct child of `cache/updates/`. `install(path, sha256, minVersionCode, size)` re-checks, in order: canonical path inside `cache/updates/` (no `..`, no symlink in or out) → regular file → `.apk` → exact expected size → SHA-256 → package name → versionCode > installed (and ≥ min) → exactly one archive signer == the installed app's single signer == the pin → `canRequestPackageInstalls()` (re-checked right before launch; `needs-permission` otherwise) → `ACTION_VIEW` with a read grant. A file failing a content check is deleted (only inside `cache/updates/`). `openInstallSettings` returns `false` when no settings screen could be started (per-app screen, then the global list) — never reported as success.

## Version policy

- Tags must be a complete `vX.Y.Z`; prerelease (`-beta`, `-windows`), drafts and unparsable tags are never offered.
- Precedence follows SemVer 2.0: **build metadata (`+N`) is ignored**. An equal versionName is never offered, whatever the build number (`v1.0.5+7` over an installed 1.0.5 = «up to date»), so the displayed version always changes on an update.
- The installed build number is derived from the real versionCode (`--split-per-abi`: versionCode = 1000 × abi + build; armeabi-v7a 1, arm64-v8a 2, x86_64 4 — v1.0.5 ships 1006 / 2006 / 4006).
- After download the APK's `versionName` must equal the release version and its versionCode must exceed the installed one (Dart and native).
- The release workflow refuses ambiguous versions: pubspec must be `X.Y.Z+N` (1 ≤ N ≤ 999), and a versionName that already has a published release (incl. `+…` / `-…` variants) is refused — **bump X.Y.Z for every release**. 1.0.6 ships as `1.0.6+8` (versionCode 1008 / 2008 / 4008) — the first published release that contains this updater; the next release must be `1.0.7+9` or later (or any higher X.Y.Z with a higher build number).

## Signing pin

`2E:69:DC:89:A5:35:93:F5:F4:83:B8:75:79:A6:17:2D:56:34:0D:FB:18:D4:76:E6:89:A5:34:8A:C0:AD:A7:07`

- A deliberate code constant in `lib/updater/signing_pin.dart` and `UpdateChannel.kt`; `test/updater_phase2_test.dart` asserts both copies are the same digest (the doc-match test in `test/updater_test.dart` stays, but docs are not the proof). CI gates (`RELEASE_CERT_SHA256` in `native-ci.yml` and `android-release-arm64.yml`) require every release-signed APK to carry exactly one signer equal to it.
- Independent evidence (2026-12-13, own APK Signing Block parser + JDK `keytool -printcert -jarfile` / `jarsigner -verify`): v1.0.5 and v1.0.4 (all three ABIs) carry v1/v2/v3 signatures from ONE certificate `2E69…A707` (`O=CHAKCAAD, CN=AETHONE Release`), no v3 rotation lineage. v1.0.3 (`AETHONE-arm64-v8a.apk`) carries a v2 signature from the OLD key `EBF39C82…1C79` — the compromised key CI blocks.
- Old-key (≤ 1.0.3), debug or test installs: the check shows «not upgradeable» with reinstall guidance; nothing is downloaded and no installer is opened. The old→new change was a replacement, not an APK Signature Scheme v3 rotation (no proof-of-rotation), so Android cannot upgrade those installs in place.
- Rotation: if the key is ever rotated with a v3 lineage, Android accepts the upgrade but this pin would still refuse it. A rotation therefore needs a release that ships an updater knowing BOTH certificates first (pin set), then the rotated release; update both constants, the CI `RELEASE_CERT_SHA256`, and this document in the same change.

## Release checksums

- `scripts/release_checksums.py` (stdlib) writes / verifies `SHA256SUMS-android.txt`: GNU `sha256sum` lines (`<hex>  aethone-<v>-<abi>.apk`, LF) for exactly the expected ABIs; fails on a missing APK, a duplicate ABI, any other `*.apk` in the directory (debug / temp output), a version with `-pre`/`+build`, duplicate or conflicting lines, or two names with one hash.
- `native-ci.yml` › `publish-release` (default branch only, rotated-key APKs only): gates each final APK (name, package, versionName, versionCode, single pinned signer) → writes + re-verifies the checksum file → finds or creates a **draft** `vX.Y.Z` (never touches a published release) → uploads APKs + checksum file (an identical asset already on the draft is kept; a different one fails — assets are never deleted or replaced) → re-reads the assets and requires state `uploaded`, exact size and GitHub `digest` == local hash → only then publishes it as the latest stable release.
- `android-release-arm64.yml` (artifact only): the APK is now named `aethone-<v>-arm64-v8a.apk` and the artifact carries `SHA256SUMS-android.txt` next to `SHA256SUMS.txt`; it also gates on the single pinned signer and versionCode > 2006 (v1.0.5 arm64).
- `attach-android-checksums.yml` (manual, input `tag`): for an already-published release, downloads its APKs, requires hash == GitHub digest, and attaches `SHA256SUMS-android.txt` only if absent (identical → no-op, different → fail). Must be on the default branch to be dispatchable.
- v1.0.5: the three APK hashes were independently computed and match GitHub's digests (arm64 `6d66beb7…4d3e`, armeabi-v7a `82dc48ec…8821`, x86_64 `a5a74fe9…1819`). The asset itself was **not yet attached** (the sandbox credential could not reach `uploads.github.com`); use `attach-android-checksums.yml` after merge, or upload `SHA256SUMS-android.txt` by hand.

## Desktop

Windows / Linux show installed vs latest version, release notes and a link to the release page; nothing is downloaded or installed.

## Code

- `lib/updater/` — `update_models.dart` (semver, release JSON, ABI pick, checksum parser, notes sanitizer), `update_policy.dart` (auto-check schedule, backoff, retry hints, Content-Range), `update_http.dart` (policy + redirect core over `dart:io`), `update_service.dart`, `update_controller.dart`, `update_platform.dart` (channel `aethone/updater`), `signing_pin.dart`.
- `lib/features/settings/updates_page.dart`, `lib/l10n/app_strings_updater.dart` (fa/en/ru/zh/tk).
- `android/.../update/UpdateChannel.kt`, manifest permission + provider, `res/xml/updater_file_paths.xml`.
- Tests: `test/updater_test.dart`, `test/updater_phase2_test.dart`, `test/updater_page_test.dart`, `test/app_meta_test.dart`.

## Owner device test plan (not run — no device here)

Use a Windows PC with `adb` (Android platform-tools) or just the phone. Install the phase-2 artifact APK from `android-release-arm64.yml` over an installed **v1.0.5** (Telegram/GitHub download). Expected: install succeeds as an update (no uninstall), settings kept.

1. **Upgrade over 1.0.5, settings preserved** — note a few settings (language, routing, Family Shield on/off) → install the phase-2 APK → open → same settings; Settings › Updates shows installed `1.0.5`.
2. **Manual check** — Updates › «Check» → «You have the latest version» (latest 1.0.5 == installed; an end-to-end download needs a newer *published* release, e.g. a future v1.0.6). «Last successful check» shows the time.
3. **Auto check** — force-stop, reopen → after ~6 s no dialog (up to date). Reopen again within 24 h → no network request (optional: `adb logcat | findstr AethoneUpdater` shows nothing).
4. **Toggle off** — turn «check at start-up» off, clear nothing, reopen next day → no check (last successful check time unchanged).
5. **Offline check** — airplane mode → «Check» → network error message; last successful check time unchanged.
6. **When a newer release exists** (v1.0.6+ published with `SHA256SUMS-android.txt`): start-up dialog → «View» → Download → progress % → **Cancel** → «Cancelled» → «Resume» continues from the same % → mid-download toggle airplane mode → «Paused» → back online → «Resume» → «Verified» → Install.
7. **Permission return** — with «Install unknown apps» off for AETHONE: Install → settings screen opens → allow → press Back → page shows «Verified» again → Install → system installer → confirm → app restarts as the new version with settings kept.
8. **Old-key / debug install** (optional) — on a ≤1.0.3 or debug build of this branch, «Check» with a newer release → «not upgradeable» message, no download button.

Report per step: pass/fail + a screenshot of the Updates page.
