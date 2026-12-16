# Fox provider (Firefox VPN / IP Protection) — Milestone 1: proof of concept

> **Unofficial — not Mozilla.** Fox is an optional AETHONE provider that will
> use Mozilla's Firefox VPN / IP Protection service through an unofficial,
> GPL-3.0 core. It is not made, endorsed or supported by Mozilla. Users must
> use their own Firefox Account and respect Mozilla's terms. Any UI that
> exposes Fox must show this disclaimer.

Status: **M1 PoC, debug builds only, OFF by default.** No user-visible UI. No
change to Aether, Tor, Psiphon, Lantern, Smart Auto (IAPE), hybrid routing or
the VPN service. The core does not talk to Mozilla yet (that is M2+).

Branch: `feature/fox-provider` (from `095f7d4c`). Core repo: `CHAKCAAD/AETHONE-fox-core`
(prepared locally; not yet pushed).

---

## 1. Binding decisions

| Topic | Decision |
|---|---|
| Reference | Arman VPN client, pinned **v1.0.24 = `dbceb19e266d6e771a42dd1f144bc6d3a4e39dcc`** (upstream main `d42be757` has an identical tree). DicodePing is not an independent source (it vendors Arman). |
| Core repo | `CHAKCAAD/AETHONE-fox-core`, GPL-3.0, NOTICE / THIRD_PARTY_NOTICES / UPSTREAM.json, corresponding source attached to every release. AETHONE stays AGPL-3.0. |
| Delivery | Per-ABI `libfoxcore.so` (arm64-v8a, armeabi-v7a, x86_64; 16 KB aligned) **downloaded in-app**, never bundled in the APK. |
| Trust | Signed manifest, ECDSA P-256 / SHA-256, detached signature over the exact published bytes; two pinned public keys (active + standby), revocation list, monotonic serial, expiry. |
| Loading | `System.load()` inside a dedicated `android:process=":fox"` service, from app-private storage, only after a fresh hash re-check. |
| Connection (later) | SOCKS5 on `127.0.0.1:1823` only, mandatory per-session random user/pass (RFC 1929), zeptun via the existing VpnService, **TCP-only v1 (UDP explicitly rejected)**, **not in AUTO**. |
| Play | Disabled entirely for a Play-distributed build (`-Paethone.distribution=play`). |

## 2. Architecture

```
main process (com.chakcaad.aethone[.da])                       :fox process (same uid)
┌──────────────────────────────────────────────┐              ┌──────────────────────────────┐
│ FoxCorePipeline                              │              │ FoxCoreService (not exported)│
│  ├ FoxCoreDownloader  fetchSmall(manifest,sig)│              │  Messenger on HandlerThread  │
│  ├ FoxManifestVerifier verify(raw bytes, sig) │   bind /     │  MSG_LOAD:                   │
│  ├ FoxCoreDownloader  download(.part, Range)  │  Messenger   │   FoxCoreStore.activeForLoad │
│  └ FoxCoreStore  install→pending→activate     │ ───────────► │   (re-hash) → System.load    │
│ FoxCoreClient  load/start/status/stop/        │ ◄─────────── │   → nativeVersion/ApiLevel   │
│                shutdown/healthCheck           │   replies    │  MSG_START/STOP/STATUS → JNI │
│ FoxFeature (gate)   FoxSession (random creds) │              │  MSG_SHUTDOWN → kill process │
└──────────────────────────────────────────────┘              │ libfoxcore.so (Go c-shared)  │
                                                               │  SOCKS5 127.0.0.1:<port>     │
noBackupFilesDir/fox/                                          └──────────────────────────────┘
  state.json  staging/*.part  cores/<serial>-<sha8>/<abi>/libfoxcore.so (read-only)
```

Files (all in `android/app/src/main/kotlin/com/chakcaad/aethone/fox/` unless noted):

| File | Role | Pure JVM |
|---|---|---|
| `FoxManifest.kt` | schema-1 model + strict parser/validator (uses `shield/MiniJson`) | yes |
| `FoxManifestVerifier.kt` | ECDSA-P256 verification, pinned keys, revocation, expiry, anti-downgrade, ABI/min_api/min_app/core_api | yes |
| `FoxPinnedKeys.kt` | release pins — **empty on purpose** (no production key yet ⇒ release can never install) | yes |
| `FoxCoreDownloader.kt` | HTTPS-only + host allow-list (every redirect hop), resumable Range, strict Content-Range, size cap, SHA-256 | yes |
| `FoxCoreStore.kt` | versioned dirs, pending/active/previous, atomic `state.json`, activate-only-when-disconnected, health mark, rollback + bad list, cleanup, hash re-check before load | yes |
| `FoxCorePipeline.kt` | fetch → verify → record trust → download → stage → activate | yes |
| `FoxSession.kt` | per-session random SOCKS credentials, config JSON (port 1823) | yes |
| `FoxNative.kt` | JNI declarations + one-time `System.load` per process | yes |
| `FoxBytes.kt` | Base64 (minSdk 24 has no `java.util.Base64`), hex, SHA-256 | yes |
| `FoxFeature.kt` | gate: distribution allowed ∧ debuggable ∧ runtime flag (default off) | Android |
| `FoxCoreService.kt` | `:fox` host, Messenger IPC, uid check, never accepts a path over IPC | Android |
| `FoxCoreClient.kt` | main-process client, timeouts, binder death handling, `healthCheck()` | Android |
| `src/debug/.../FoxPocReceiver.kt` | adb-only PoC driver (DUMP permission + `debug.aethone.foxpoc=1`) | Android, debug only |
| `src/debug/.../FoxDebugKeys.kt` | the two **test** public keys for the PoC manifest | debug only |
| `scripts/device-test/fox-poc.sh` | real-device run of the 7 proof points | — |

Manifest / build changes: `AndroidManifest.xml` adds `.fox.FoxCoreService`
(`process=":fox"`, `exported=false`, `enabled=${foxServiceEnabled}`); debug
manifest adds the PoC receiver; `build.gradle.kts` adds the
`aethone.distribution` property → `foxServiceEnabled` placeholder +
`R.bool.fox_distribution_allowed`. No dependency was added.

## 3. Manifest (schema 1)

`fox-manifest.json` — canonical bytes produced by `foxsign manifest` (struct
field order, no whitespace, no trailing newline):

```json
{"schema":1,"engine":"fox","key_id":"fox-71e4a0bd89bc0142","serial":1,"version":"0.1.0-poc","core_api":1,
 "issued_at":1797421274,"expires_at":1805197274,
 "source":{"repo":"https://github.com/CHAKCAAD/AETHONE-fox-core","commit":"ac7d18b1…","upstream":"armanlife/arman-vpn-client@dbceb19e…"},
 "revoked_key_ids":[],"revoked_serials":[],
 "artifacts":[{"abi":"arm64-v8a","url":"https://github.com/CHAKCAAD/AETHONE-fox-core/releases/download/v0.1.0-poc/libfoxcore-0.1.0-poc-arm64-v8a.so",
               "sha256":"6db200e5…","size":3456496,"min_api":24,"min_app_version":8,"page_align":16384}, …]}
```
`fox-manifest.json.sig` — `{"alg":"ECDSA_P256_SHA256","key_id":"fox-…","sig":"<base64 ASN.1 DER>"}`.

* Signed bytes == verified bytes: the app verifies the signature over the raw
  HTTP body and only then parses it. Re-serialised JSON (even whitespace) fails.
* `key_id` = `fox-` + first 16 hex of SHA-256(SPKI DER). Inside the manifest it
  must equal the envelope's key id (binds the key choice into the signed bytes).
* Times are Unix seconds UTC. `min_app_version` = AETHONE build number
  (`versionCode % 1000`; 1.0.6+8 ⇒ 8).

## 4. Security model

1. **What protects the user:** the manifest signature (two pinned P-256 keys),
   then the per-artifact SHA-256 + size, then a fresh SHA-256 re-check of the
   stored file every time it is loaded. Nothing unverified is ever passed to
   `System.load()`; the service never accepts a path over IPC.
2. **Same-UID note (important):** `:fox` is a process of the same app — same
   Linux uid, SELinux domain (`untrusted_app`), private storage, permissions
   and VPN exclusion. It is **not a sandbox** against the core: a malicious core
   could read AETHONE's data and use its permissions. The process split is for
   lifecycle (Go runtime cannot be unloaded ⇒ upgrade = kill `:fox`), crash
   isolation (a core crash does not take down the VPN service/zeptun/libaether),
   and keeping a second Go runtime out of the main process. The trust boundary
   is the signing key. A future hardening is an `isolatedProcess` helper,
   which would need socket handoff from the main process (not in M1).
3. **Key compromise ⇒ remote code execution in AETHONE's uid.** Hence: keys
   generated offline, active key only in a protected GitHub environment
   secret with required reviewers, standby key offline; never in any repo
   (core CI fails on any `PRIVATE KEY` PEM; `.gitignore` excludes `*.key.pem`).
4. **Anti-downgrade:** the highest accepted serial is persisted; lower serials
   are rejected; `revoked_serials` blocks specific releases.
5. **Replay of an old valid manifest:** bounded by `expires_at` and the serial
   floor. (A device with a wrong clock weakens expiry only; the serial floor
   still holds.)
6. **Transport:** HTTPS only, exact host allow-list (`github.com`,
   `objects.githubusercontent.com`, `release-assets.githubusercontent.com`),
   checked on every redirect; HTTPS is defence in depth, the signature is the
   control.
7. **Never swap while connected:** a new core is staged and only activated when
   Fox is disconnected; the previous healthy version stays on disk until the new
   one passes its health check, and remains the rollback target.
8. **Loopback SOCKS:** 127.0.0.1 only, RFC 1929 mandatory (no-auth method
   refused), per-session random credentials (never logged or echoed), TCP
   CONNECT only (UDP ASSOCIATE / BIND → reply 0x07).
9. **Platform risk:** `dlopen` of app-data files is permitted by AOSP for
   targetSdk 36 (W^X only removed `execve`), but it is not a promised contract;
   hardened ROMs may block it. A failed load surfaces as
   `UnsatisfiedLinkError` in the `MSG_LOAD` reply.

## 5. Key rotation and revocation

Two keys are always pinned: **active** (signs) and **standby** (offline).

* **Planned rotation:** (1) standby becomes active (swap the environment
  secret, update `keys/ACTIVE_KEY_ID`, publish); (2) generate a new standby and
  ship an AETHONE release pinning {active, new standby}; (3) retire the old key
  only after that release is widely installed.
* **Compromise of one key:** (1) add its id to `keys/REVOKED_KEY_IDS`; the next
  manifest, signed by the other key, carries it in `revoked_key_ids` — every app
  that verifies it persists the revocation and rejects that key from then on;
  (2) ship an AETHONE release that removes the key from `FoxPinnedKeys.RELEASE`
  and adds it to `FoxPinnedKeys.REVOKED` (covers devices that never saw the
  manifest); (3) bump the serial so manifests signed earlier are below the floor.
  A manifest cannot revoke its own key (rejected).
* **Both keys compromised:** only an app release can recover (new pins).

## 6. Google Play gating

Play policy forbids apps from downloading executable code. A Play build must
be made with `-Paethone.distribution=play`, which sets
`foxServiceEnabled=false` (the `:fox` service is disabled in the merged
manifest) and `fox_distribution_allowed=false` (`FoxFeature.enabled()` is
false). The default (`github`) changes nothing for existing build commands.
A Gradle property was chosen instead of a product flavor because a flavor
would rename every Flutter build output and change every existing CI command.
Before any Play listing the Fox code should additionally be moved behind a
source set excluded from that build (later milestone).

## 7. Proof-of-concept plan (real device, Android 10+)

Build the DA debug APK from this branch, publish the PoC release (§9), then
run `scripts/device-test/fox-poc.sh`. Proof points:

| # | Proof point | How it is shown |
|---|---|---|
| P1 | Download from network | `install` fetches manifest, sig and the ABI's `.so` from GitHub Releases over HTTPS |
| P2 | Verify signature + hash | pipeline only installs after `FoxManifestVerifier` + SHA-256 pass (test keys pinned in debug) |
| P3 | `System.load` from internal storage | `/proc/<fox pid>/maps` shows `…/no_backup/fox/cores/1-6db200e5/<abi>/libfoxcore.so` |
| P4 | Call a real native function | `load` reply carries `nativeVersion()=0.1.0-poc`, `nativeApiLevel()=1` |
| P5 | Go core runs in `:fox` | reply pid ≠ main pid; `ps` names it `com.chakcaad.aethone.da:fox` |
| P6 | IPC with main process | `start`/`status`/`stop` over Messenger; `probe` from the main process: no-auth refused, UDP ASSOCIATE → 7, authenticated CONNECT + HTTP status line |
| P7 | Real device Android 10+ | `ro.build.version.sdk ≥ 29` |
| neg | Tampered core refused; feature-off refuses bind; repair by re-download | script steps after P6 |

Manual extras: interrupt `install` mid-download (airplane mode) and re-run →
resumes (`Range`); 16 KB-page device (Pixel 8+ with 16 KB developer option, or
a `ps16k` emulator) → P3/P4 still pass.

## 8. Status table (M1, 2026-12-16, offline sandbox, linux-aarch64)

| Check | Result |
|---|---|
| Go core unit tests (`go test -race ./...`: socks5 ×8, host ×3, manifest ×4 incl. 12 rejection cases) | PASS |
| `go vet` / `gofmt` | PASS |
| `.so` build arm64-v8a / armeabi-v7a / x86_64 (Go 1.27.2 c-shared, NDK r26d sysroot + compiler-rt, host clang 19 + lld) | PASS (built with `FOX_CC_MODE=sysroot`; the NDK-prebuilt-clang CI path is NOT TESTED) |
| ELF gate: PT_LOAD align 0x4000, ET_DYN, no TEXTREL, DT_NEEDED ⊆ {libc, libdl, liblog}, JNI exports, RELRO + BIND_NOW, SONAME | PASS (all 3 ABIs) |
| Reproducible build (rebuild after `go clean -cache`, byte-identical) | PASS (all 3 ABIs) |
| Test keypair generated outside all repos; manifest signed; `foxsign verify` with both pins, all 3 ABIs; verify with only the non-signing key rejected | PASS |
| Kotlin JVM unit tests (kotlinc 2.4.0 + JUnit 4.13.2, standalone runner): verifier 28 (incl. interop vector + Base64), downloader 13 (local HTTP server), store 10, session 2 | PASS (53) |
| Go→Kotlin interop vector (Go-signed manifest verifies in Kotlin; flipped byte rejected) | PASS |
| Host JNI smoke (same jni.c + Go runtime built for linux, loaded via `FoxNative.load` into a JVM; start/auth/UDP-reject/CONNECT/stop) | PASS (host Linux only — not Android) |
| Android-dependent Kotlin (`FoxFeature`, `FoxCoreService`, `FoxCoreClient`, `FoxPocReceiver`) compiles against `android.jar` API 36 | PASS (with a sandbox-only stub `R`; not a Gradle build) |
| Gradle `:app:testDebugUnitTest` | BLOCKED (needs Flutter SDK; `settings.gradle.kts` requires `flutter.sdk`) |
| Debug APK assembly | BLOCKED (linux-aarch64 sandbox: no Flutter SDK; AGP's aapt2 and the NDK toolchains ship x86_64-only Linux binaries) |
| Core CI workflow (`release-core.yml`) | NOT TESTED (not run; YAML parses) |
| P1–P7 on a real Android 10+ device | NOT TESTED (no device) |
| `System.load` of the downloaded `.so` on Android / 16 KB-page device | NOT TESTED |

## 9. What the owner needs to do

1. Reconnect GitHub, create `CHAKCAAD/AETHONE-fox-core` and push the local repo
   (`main`, commits `a8a00e2`, `ac7d18b`); push `feature/fox-provider` of AETHONE.
2. For the device PoC: create release `v0.1.0-poc` on the core repo with the
   files of the prepared PoC bundle (manifest + sig signed with the **test**
   key, 3 `.so`, source tarball, LICENSE/NOTICE/UPSTREAM). The manifest expires
   on 2027-03-16 (Unix 1805197274) and names commit `ac7d18b`.
3. Build the DA APK (`flutter build apk --debug`) and run
   `scripts/device-test/fox-poc.sh` on an Android 10+ phone.
4. Before any non-PoC release: generate the two production keys offline,
   add `FOX_MANIFEST_SIGNING_KEY` to environment `fox-manifest-signing`, commit
   the public keys in the core repo and pin them in `FoxPinnedKeys.RELEASE`.

## 10. Next milestone (M2 — real Fox core + connection)

* Core: vendor Arman v1.0.24 packages (`fxa`, `guardian`, `controlplane`,
  `firefoxtls`, `hellosplit`, `resolver`, `serverlist`, `proxy` minus
  WARP/TUN/desktop, `accounts` policy, `logx`, `securefile`) with per-file
  hashes in `UPSTREAM.json`; JNI/C API `core_api 2` (accounts in memory,
  control events, status with quota); SOCKS on 1823 backed by Mozilla H2/H1.
* App: `FoxCoreService` as `specialUse` FGS; `shield/SocksAuth.kt` slot
  `FOX(1823)`; Dart `ProtocolId.fox` + `TransportMode fox` (`tcpOnly: true`);
  engine-adapter branch modelled on Lantern; zeptun → 1823 with credentials;
  explicitly excluded from the IAPE/AUTO ladder; disclaimer in the UI.
* Delivery UI states (Not installed → Downloading → Verifying → Installed /
  Failed / Rolled back), activation-after-disconnect wiring, health check on
  first real session.
* Auth (M3): WebView sign-in + Keystore vault. UDP allow-list (M4).
