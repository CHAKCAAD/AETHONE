# Fox — device acceptance matrix (Phase 1.1)

Script: `scripts/device-test/fox-acceptance.sh` (`APK=<debug apk>`), after the
M1 proof points of `scripts/device-test/fox-poc.sh`. Every cell below is
**NOT TESTED** — no device was available in the P1.1 sandbox. Fill each cell
with PASS / FAIL / SKIP from the script log of that device.

App facts (from source): `minSdk = 24`, `targetSdk = compileSdk =
flutter.targetSdkVersion` = **36** with Flutter 3.47.9. The Android 17
read-only rule only applies to apps targeting **37**: the API 37 platform is
obtainable (`platforms;android-37.0`, `platform-37.0_r02.zip`, and
`build-tools;37.0.0` on dl.google.com; the Fox sources compile against the API
37 `android.jar`), but a targetSdk-37 APK needs a Flutter/AGP combination that
accepts it plus an explicit `targetSdk = 37` override — a separate build
variant for column D, not done in P1.1.

| Row | Check | A: Android 10 (API 29, targetSdk 36 ≥ 29) | B: Android 14 (API 34) | C: Android 16 (API 36) | D: Android 17 (API 37) + **targetSdk 37** APK | E: real ARM64 phone (any, 16 KB page if available) | F: Redmi Note 13 4G (arm64, MIUI/HyperOS) | G: API 24 (minSdk) emulator/device |
|---|---|---|---|---|---|---|---|---|
| A1 | APK contains no `libfoxcore.so` | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A2 | install APK | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A4 | download lib + manifest signature + sha256 + ELF | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A5 | read-only on disk (0444 file, 0500 dirs, no symlink) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A6 | health check in `:fox` (P1.5: healthy → link released, `:fox` kept warm) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A7 | `System.load` from app-private store + native call | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A8 | IPC main ↔ `:fox` + loopback SOCKS (auth, UDP refused) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A10a | rebind after intentional retire (SHUTDOWN) → new `:fox` pid (P1.5) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A9 | force-kill a live, bound `:fox` (kill proven) → no false Connected | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A10b | rebind after force-kill → new `:fox` pid, main unchanged (P1.5) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A11 | persistence after force-stop + real cold start (launcher) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A12 | tampered core refused; repair by re-download | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A13 | rollback (needs 2 published versions) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A14 | remove test version + state | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A15 | reinstall; app works without core; other protocols unaffected | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| A16 | Android 17 read-only rule exercised | n/a | n/a | n/a | NOT TESTED | n/a | n/a | n/a |

Device notes: F (Redmi Note 13 4G) — check that MIUI/HyperOS battery
restrictions do not kill `:fox` during the health check, and record
`getconf PAGE_SIZE`. G (API 24) — `ApplicationExitInfo` is absent below API 30,
so a `:fox` death of unknown cause counts as a native crash (policy §12).
