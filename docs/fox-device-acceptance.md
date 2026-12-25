# Fox — device acceptance matrix (Phase 1.1)

> **M3 (2026-12-25):** the dynamic-core rows below are history. Bundled builds use
> `scripts/device-test/fox-bundled-acceptance.sh` (rows B1–B14, see docs/fox-provider.md §M3);
> `fox-acceptance.sh` / `fox-poc.sh` were removed with the download path.

Script (dynamic era): `scripts/device-test/fox-acceptance.sh` (`APK=<debug apk>`), after the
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
| A1 | APK contains no `libfoxcore.so` | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5) | NOT TESTED | NOT TESTED |
| A2 | install APK | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5) | NOT TESTED | NOT TESTED |
| A4 | download lib + manifest signature + sha256 + ELF | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5) | NOT TESTED | NOT TESTED |
| A5 | read-only on disk (0444 file, 0500 dirs, no symlink) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5) | NOT TESTED | NOT TESTED |
| A6 | health check in `:fox` (P1.5: healthy → link released, `:fox` kept warm) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5, pid 26024) | NOT TESTED | NOT TESTED |
| A7 | `System.load` from app-private store + native call | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5, warm reuse pid 26024, fresh_load=false) | NOT TESTED | NOT TESTED |
| A8 | IPC main ↔ `:fox` + loopback SOCKS (auth, UDP refused) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5, HTTP 200 via SOCKS) | NOT TESTED | NOT TESTED |
| A10a | rebind after intentional retire (SHUTDOWN) → new `:fox` pid (P1.5) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5, 26024 → 26335) | NOT TESTED | NOT TESTED |
| A9 | force-kill a live, bound `:fox` (kill proven) → no false Connected | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5, killed 26335, link DEAD) | NOT TESTED | NOT TESTED |
| A10b | rebind after force-kill → new `:fox` pid, main unchanged (P1.5) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5, 26335 → 26519, main 25581) | NOT TESTED | NOT TESTED |
| A11 | persistence after force-stop + real cold start (launcher) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5) | NOT TESTED | NOT TESTED |
| A12 | tampered core refused; repair by re-download | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5, E_INTEGRITY; A12b repair PASS) | NOT TESTED | NOT TESTED |
| A13 | rollback (needs 2 published versions) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | SKIP (P1.5, one version published) | NOT TESTED | NOT TESTED |
| A14 | remove test version + state | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5) | NOT TESTED | NOT TESTED |
| A15 | reinstall; app works without core; other protocols unaffected | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | PASS (P1.5, reinstall + no core; other protocols NOT exercised) | NOT TESTED | NOT TESTED |
| A16 | Android 17 read-only rule exercised | n/a | n/a | n/a | NOT TESTED | n/a (SKIP, SDK 35, targetSdk 36) | n/a | n/a |

**P1.5 device run (column F only).** Xiaomi Redmi Note 13 4G (`23124RA7EO`),
Android SDK 35, arm64-v8a, page 4096, ADB serial `aca87199`, package
`com.chakcaad.aethone.da`, APK `AETHONE-DA-Debug.apk` sha256
`1c664da9fe7f4366c306fbb7662bccfc51ff62fbef1151283ec91e0686fc76f2` (debug, CI run
50517265257 on commit `e0f2c8aa`, same sha256 in that run's report), Wi-Fi, VPN off,
2026-12-19 22:07 (+03:30). Log `fox-acceptance-aca87199-20261219-220724.log`:
PASS=19 FAIL=0 BLOCKED=0 NOT_TESTED=0 SKIP=2 (of 21), exit 0. Rows not in this
matrix that also PASSED there: A3 enable, A4n direct GitHub HTTPS from the app
uid, A7b core mapped from the app-private store, A15b no core after
remove + reinstall. The evidence directory held only the nonce counter: no
refusal and no failed sensitive row, so nothing was captured. This is ONE
device and ONE Android version; every other column stays NOT TESTED.
Warm `:fox` memory (PSS/RSS) and battery cost were NOT measured on this run.
P1.5.1 (2026-12-20, same device and APK, resource capture only, not an
acceptance run): warm idle `:fox` 48.6–53.5 MB PSS, 129–139 MB RSS, one pid
through health, 60 s idle, running and stop; not frozen after 60 s cached
(`isFrozen=false`); core installed from `v0.1.0-poc.2` (the APK default
`v0.1.0-poc` is 404). Details in `docs/fox-provider.md`. Battery/CPU still NOT
measured.

Order of scripts: `fox-poc.sh` still runs `adb logcat -c` (unchanged owner
baseline). Run it BEFORE `fox-acceptance.sh`, never during or between an
acceptance run and collecting its evidence: it wipes the system log the
acceptance evidence (`logcat -b all -T <start>`) is read from.

Device notes: F (Redmi Note 13 4G) — check that MIUI/HyperOS battery
restrictions do not kill `:fox` during the health check, and record
`getconf PAGE_SIZE`. G (API 24) — `ApplicationExitInfo` is absent below API 30,
so a `:fox` death of unknown cause counts as a native crash (policy §12).
