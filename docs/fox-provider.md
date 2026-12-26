# Fox provider (Firefox VPN / IP Protection) — M1 proof of concept + Phase 1.1 hardening

> **Unofficial — not Mozilla.** Fox is an optional AETHONE provider that will
> use Mozilla's Firefox VPN / IP Protection service through an unofficial,
> GPL-3.0 core. It is not made, endorsed or supported by Mozilla. Users must
> use their own Firefox Account and respect Mozilla's terms. Any UI that
> exposes Fox must show this disclaimer.

Status: **Phase 1.1 — release-ready architecture, OFF by default.** No
user-visible UI. Release activation is wired and **ready pending production
key pinning** (`FoxPinnedKeys.RELEASE` is empty until the owner approves
production keys; test keys are never release pins). No change to Aether, Tor,
Psiphon, Lantern, Smart Auto (IAPE), hybrid routing or the VPN service; Fox is
not in AUTO. The core does not talk to Mozilla yet (that is M2+).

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
| Connection (later) | SOCKS5 on `127.0.0.1:1824` only (`FoxPorts.FOX_SOCKS`; 1823 is the user HTTP proxy default and never Fox's — owner decision, cycle 2), mandatory per-session random user/pass (RFC 1929), zeptun via the existing VpnService, **TCP-only v1 (UDP explicitly rejected)**, **not in AUTO**. |
| Distribution | **AETHONE is not distributed on Google Play** (owner decision, P1.1). No Play gate: Fox core download/load is part of normal Release builds; gated only by the runtime flag (default off) and, in Release, by pinned production keys. |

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
| `FoxSession.kt` | per-session random SOCKS credentials, config JSON (port 1824) | yes |
| `FoxNative.kt` | JNI declarations + one-time `System.load` per process | yes |
| `FoxBytes.kt` | Base64 (minSdk 24 has no `java.util.Base64`), hex, SHA-256 | yes |
| `FoxFeature.kt` | gate: runtime flag (default off) ∧ `FoxReleaseReadiness` (debuggable, or Release with pinned production keys) | Android (+ pure `FoxReleaseReadiness`) |
| `FoxElf.kt` | P1.1: bounds-checked ELF inspector (class/e_machine per ABI, ET_DYN, PT_LOAD align ≥ 16 KB, no PT_INTERP/TEXTREL) | yes |
| `FoxFailurePolicy.kt` | P1.1: classified failure policy (§12) + reply error classes `E_*` | yes |
| `FoxLink.kt` | P1.1: `FoxLink` link state machine + `FoxIpc` protocol/validation (§13) | yes |
| `FoxCoreService.kt` | `:fox` host, Messenger IPC, uid check, never accepts a path over IPC | Android |
| `FoxCoreClient.kt` | main-process client, timeouts, binder death handling, `healthCheck()` | Android |
| `src/debug/.../FoxPocReceiver.kt` | adb-only PoC driver (DUMP permission + `debug.aethone.foxpoc=1`) | Android, debug only |
| `src/debug/.../FoxDebugKeys.kt` | the two **test** public keys for the PoC manifest | debug only |
| `scripts/device-test/fox-poc.sh` | real-device run of the 7 proof points | — |

Manifest / build changes: `AndroidManifest.xml` adds `.fox.FoxCoreService`
(`process=":fox"`, `exported=false`); debug manifest adds the PoC receiver.
P1.1 removed the M1 `aethone.distribution` property, the `foxServiceEnabled`
placeholder and `R.bool.fox_distribution_allowed` — `build.gradle.kts` is
identical to `095f7d4c` again. No dependency was added.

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
   targetSdk 36 (W^X only removed `execve`); for targetSdk 37+ Android 17
   requires the file to be read-only (§11), which the store enforces. It is
   not a promised contract;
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

## 6. Distribution and release readiness (P1.1 — replaces the M1 Play gate)

AETHONE is **not** distributed on Google Play, so the Play-policy gate of M1
(`-Paethone.distribution=play`) and its docs were removed. The architecture is
release-ready:

* Normal Release builds contain the downloader, verifier, store and `:fox`
  service. `FoxFeature.enabled()` = runtime flag (default **off**) ∧
  `FoxReleaseReadiness.activationReady(debuggable, FoxPinnedKeys.RELEASE)`.
* Debug builds pass the PoC **test** keys explicitly (`src/debug/FoxDebugKeys`).
* Release builds use `FoxPinnedKeys.RELEASE`, which stays **empty** until the
  owner approves two production keys (active + standby). With it empty, a
  Release build refuses to turn the flag on, and every manifest would fail
  `UNKNOWN_KEY` anyway. `FoxReleaseReadinessTest` fails the build if the list
  becomes non-empty without review, if only one key is pinned, or if a test
  key id/SPKI is ever pinned as a release key.
* **Release activation = ready, pending key pinning.** Turning it on is a
  reviewed commit adding the two `FoxPinnedKey` lines (and updating the
  "stays empty" test) — no other code change.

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
   `scripts/device-test/fox-poc.sh`, then `scripts/device-test/fox-acceptance.sh`
   (matrix: `docs/fox-device-acceptance.md`) on real devices.
   P1.1 prepared a second TEST-signed bundle built with the **real NDK
   toolchain** (`/workspace/work/fox/p11/poc-release-ndk`, serial 2, release
   tag `v0.1.0-poc.2`, core commit `a2be007`); prefer it over the M1 bundle,
   whose `.so` files were built with `FOX_CC_MODE=sysroot` (not the NDK
   toolchain).
4. Before any non-PoC release: generate the two production keys offline,
   add `FOX_MANIFEST_SIGNING_KEY` to environment `fox-manifest-signing`, commit
   the public keys in the core repo and pin them in `FoxPinnedKeys.RELEASE`.

## 10. Next milestone (M2 — real Fox core + connection)

* Core: vendor Arman v1.0.24 packages (`fxa`, `guardian`, `controlplane`,
  `firefoxtls`, `hellosplit`, `resolver`, `serverlist`, `proxy` minus
  WARP/TUN/desktop, `accounts` policy, `logx`, `securefile`) with per-file
  hashes in `UPSTREAM.json`; JNI/C API `core_api 2` (accounts in memory,
  control events, status with quota); SOCKS on 1824 backed by Mozilla H2/H1.
* App: `FoxCoreService` as `specialUse` FGS; `shield/SocksAuth.kt` slot
  `FOX(1824)`; Dart `ProtocolId.fox` + `TransportMode fox` (`tcpOnly: true`);
  engine-adapter branch modelled on Lantern; zeptun → 1824 with credentials;
  explicitly excluded from the IAPE/AUTO ladder; disclaimer in the UI.
* Delivery UI states (Not installed → Downloading → Verifying → Installed /
  Failed / Rolled back), activation-after-disconnect wiring, health check on
  first real session.
* Auth (M3): WebView sign-in + Keystore vault. UDP allow-list (M4).

---

## 11. Store chain and Android 17 (P1.1)

Android 17 behaviour change for apps targeting API 37+ ("Safer Native DCL—C",
https://developer.android.com/about/versions/17/behavior-changes-17, page dated
2026-12-09): *"All native files loaded using `System.load()` must be marked as
read-only. Otherwise, the system throws `UnsatisfiedLinkError`."* AETHONE
targets `flutter.targetSdkVersion` = 36 today (Flutter 3.47.9); the store is
already compliant for 37.

Install (`FoxCoreStore.install`), nothing becomes loadable before every step:
manifest signature (pipeline) → staged part is a regular file inside
`staging/`, no symlink → size cap (64 MiB) + exact signed size → SHA-256 ==
signed → `FoxElf.check` (ABI class/machine, ET_DYN, PT_LOAD ≥ 16 KB, no
PT_INTERP/TEXTREL) → rename into `cores/.tmp-<rand>/<abi>/` → file **0444** →
atomic directory rename to `cores/<serial>-<sha8>` → dirs **0500** → state.json
(pending). The downloader closed its write handle before; the store never
opens a core for writing.

Load (`FoxCoreStore.verifyForLoad`, called by `:fox` immediately before
`System.load`): path shape regex → canonical path == absolute path (no symlink
in any component; API-24-safe, no `java.nio.file`) → inside `cores/` →
regular file → read-only (re-applied, then required) → size → SHA-256 → ELF.
Residual TOCTOU: a same-uid writer could race between the check and `dlopen`;
the file and its directory are read-only, and same-uid code could do anything
anyway (§4.2).

Updates: a new core is only staged while Fox is connected; activation happens
after disconnect, then `:fox` is restarted (a loaded Go runtime is never
replaced in-process); the previous healthy core stays until the new one passes
its health check.

## 12. Failure policy (P1.1 — replaces the permanent hash blacklist)

| Failure | Action | Notes |
|---|---|---|
| Integrity (bytes ≠ signed sha256/size; local copy fails path/read-only/size/sha256 load checks, `E_INTEGRITY`) | `DISCARD_LOCAL_COPY` (P1.2): retire only that local copy (out of active/previous/pending, previous healthy core restored, files deleted after the atomic state write) | the **signed** hash is never recorded, so the same artifact can be re-downloaded from a valid manifest. Legacy `rejected[sha]="integrity"` entries (written by P1.1 for local corruption) are dropped on read; other reasons (`owner-revoked`, `legacy-m1-bad`) are kept |
| Manifest signature/key/schema | refuse; persist nothing | contents of an unauthenticated manifest are never stored |
| ABI mismatch (ELF class/machine) | refuse install, no record | |
| ELF invalid (install, or at load time: `E_ELF`) | quarantine (this app build) | lifted by an app update; never a permanent rejection of the signed hash |
| Deterministic load failure (`UnsatisfiedLinkError`, api/version mismatch) | rollback to previous, keep staged; quarantine after **2** | |
| Native crash of `:fox` | keep; quarantine version after **3** | cause via `ApplicationExitInfo` (API 30+); system kills (low memory, force-stop) not counted; unknown cause (API < 30) counts as crash |
| Network timeout in health check | rollback, keep staged, **no** blacklist | |
| Control plane / auth / quota (M2+) | keep core | |
| Owner revocation | permanent reject | only via `revoked_artifacts` inside a **verified** signed manifest |

## 13. `:fox` lifecycle (P1.1)

Bind (P1.2, `FoxBinder`, pure and tested): the runtime flag is a file
(`noBackupFilesDir/fox_enabled.flag`, `1`/`0`, atomic replace) re-read by `:fox`
on every `onBind` and on every LOAD/START (`E_DISABLED`); SharedPreferences are
cached per process and are only the legacy source for a one-time migration in
the main process. The system caches what `onBind` returns, null included, for
the life of a service instance, so every failed attempt (`bindService=false`,
null binding, timeout, failed PING handshake, early `onBindingDied`) is unbound
at once with its own ServiceConnection, and is reported with its own
`E_IPC: …` cause. One bounded recovery per bind: on a null binding while the
main process says ON, a timeout, a failed PING or an early death, leftover `:fox`
processes are ended and the bind is tried once more; a system refusal and a null
binding while OFF are final.

`FoxLink` (pure, tested) drives `FoxCoreClient`: one request in flight (fair
lock, bounded wait), each request carries `(generation, id)`, replies must match
the single outstanding `(generation, id, what)` and the `:fox` instance nonce
learned at bind (random per process) — late replies after a timeout and replies
from a previous `:fox` are dropped. Timeout ⇒ UNRESPONSIVE (restart required:
the client kills that `:fox` pid). `linkToDeath`, `onServiceDisconnected`,
`onBindingDied` fail the in-flight request and move to DEAD. **Connected** is
reported only after `start` and a `status` reply showing a `127.0.0.1:` listener.
Server side (`FoxIpc.validate`): sending uid must equal the app uid (`-1`
refused), known request codes only, only START carries data (bounded JSON,
loopback host, non-empty credentials, no unknown keys); no path is ever
accepted. One HandlerThread ⇒ strictly serial execution. SHUTDOWN stops the
listener and confirms it is closed before the process exits; `onUnbind` closes
the listener when the last client disappears.

**P1.3 (device acceptance follow-up).**
* *Death → rebind:* when `:fox` dies under a live link (`onServiceDisconnected`),
  the connection is unbound at once, so no `BIND_AUTO_CREATE` binding keeps a
  background restart of the dead service pending. A `bindService()=false` while
  Fox is ON gets exactly one retry after 1.5 s (no process is killed); while
  OFF it is final. Still at most one recovery per bind, distinct diagnostics.
* *Downloader errors:* connect-phase failures are classified as `DNS`,
  `CONNECT_REFUSED`, `CONNECT_TIMEOUT`, `NETWORK`, `TLS` (plus `HTTP` with its
  status, `POLICY` naming the rejected redirect hop, `HASH_MISMATCH`,
  `OVERSIZE`). Transient kinds (DNS, refused, timeout, network, interrupted
  body, HTTP 5xx/408/429) are retried up to 3 attempts with 1 s / 2 s backoff;
  everything else fails at once. TLS validation and the https host allow-list
  are unchanged. The downloader never binds to a network or uses a proxy; the
  app's own package is always excluded from AETHONE's VPN, so its downloads use
  the device's ordinary default network.
* *Network diagnosis:* `FoxNetDiag` collects what the app UID itself sees
  (default network, transports, VPN owner, blocked status, data saver,
  importance, standby bucket, proxy, DNS, TCP 443, real downloader fetch and
  redirect chain); `FoxNetVerdict` names the first failing stage. On Android a
  UID whose network is blocked gets EAI_NODATA ("No address associated with
  hostname") from DNS and dropped SYNs, also on loopback.
* *Store:* re-activating the same signed bytes no longer makes them their own
  rollback target; `rollback()` without a different previous core is a no-op.

**P1.4 (device follow-up: A10, A12, A12b, A15b).**
* *Execution model:* Fox core download/repair and `:fox` (re)start are
  user-path work, run while the app is in the foreground (or later from a
  foreground service / network job). No battery-optimisation exemption, no
  autostart request, no network-policy bypass. A process that only runs a
  broadcast is a background process (device A12b: importance 300, standby
  bucket 40, `uid_blocked=true`); Android hides the default network from such
  a UID, so its requests fail with `EAI_NODATA` and the acceptance A4n success
  in the foreground does not contradict it. Background repair is not a
  feature today; if it becomes one it uses JobScheduler/WorkManager with a
  network constraint.
* *Network gate:* `FoxCoreDownloader(netGate = FoxNetGate.android(ctx))` asks
  the system before every attempt and after a DNS/connect failure; it reports
  `UID_BLOCKED` (with importance + standby bucket) or `NO_NETWORK` instead of
  a misleading DNS error, and neither is retried. `FoxNetVerdict` checks the
  UID block before "no default network". TLS, host allow-list, signature,
  SHA-256, size and ELF checks are unchanged.
* *Bind:* the client binds an explicit `ComponentName(package, FoxCoreService)`;
  a link whose binder is already dead (`isBinderAlive=false`, death callback
  still queued) is dropped before reuse; a final `bindService()=false` carries
  the component, its manifest registration (process / exported / enabled),
  the caller's importance and standby bucket and the live `:fox` pids. Retries
  stay bounded (one delayed retry for a refusal, one stale recovery otherwise).
* *Acceptance:* A10/A12/A12b run only with the app confirmed foreground
  (receiver `ping` reports importance 100), otherwise the row is `BLOCKED`,
  never PASS/FAIL; A12 is `BLOCKED` unless A10 passed, PASSes only with a proven
  byte change of the active file, `E_INTEGRITY` (never `E_IPC`), the copy
  discarded and the trust state unchanged; A15b waits for the main process and
  receiver before reading state and never takes a missing reply as
  `active=null`. Logcat (all buffers, filtered) is recorded around the kill,
  the bind attempts and failed downloads.

**P1.5 (device follow-up: every bind after the health check refused).**
Device evidence (P1.4, Redmi Note 13 4G, SDK 35): the health check's `:fox`
(pid 23671) exited by itself 0.77 s after it started (`am_proc_died`, adj 905,
no `am_kill`), then every `bindService()` returned false while the app was
foreground (importance 100, bucket 10, not uid-blocked, component registered
and enabled), and no new `am_proc_start` for `:fox` was ever logged. The
system_server/ROM reason was NOT captured: the harness ran `adb logcat -c`
before every command. Root cause therefore NOT proven; P1.5 removes the
suspect lifecycle and makes the next device run decide it.

* Retire after onDestroy (`FoxRetire`, tested): SHUTDOWN no longer kills the
  process on a 200 ms timer racing the client's unbind and the system's
  onUnbind/onDestroy. The process exits on the main-looper turn after
  onDestroy (after ActivityThread reported it to the system), with one bounded
  fallback (3 s) if onDestroy never comes. `stopSelf()` (meaningless for a
  bound-only service) is gone.
* Healthy check keeps `:fox` warm: success = stop + unbind only; failure still
  retires. The next request binds without a process start while the process
  lives; if the system reclaimed it, a new one is started. A warm `:fox` that
  holds a different core answers `E_RESTART_REQUIRED`; `FoxCoreClient.load()`
  retires it and loads once more (one restart, never a loop). Memory: an idle
  Go runtime stays mapped in a cached process until reclaimed; no listener, no
  network. Its PSS/RSS and freezer state were measured once on one device
  (P1.5.1, see below); battery/CPU cost is still NOT measured.
* `shutdown()` waits (bounded, 5 s) until the retired pid is gone instead of a
  fixed 400 ms sleep, so a rebind never races a dying process.
* Diagnostics: a REFUSED bind now also names the last `:fox` exits from
  ApplicationExitInfo (`fox_exits=[pid reason status age desc]`).
* Unchanged: `exported=false`, uid-checked IPC, signature / SHA-256 / size /
  ELF / read-only / anti-rollback / revocation checks, no new permission, no
  battery exemption, one delayed retry after a refusal.
* Harness: no `logcat -c` (per-command nonce `RESULT <cmd> n=<N>`); the first
  refusal and failed sensitive rows save `logcat -b all` since the step start
  + `dumpsys activity services|exit-info|processes`, `dumpsys package`, pids
  into `fox-evidence-<serial>-<ts>/`; A9 needs a live bound pid and a proven
  kill; A10 split into A10a (after retire) and A10b (after kill); A7b/A8/A11/
  A12/A12b BLOCKED without their preconditions; fixed-order summary with
  PASS/FAIL/BLOCKED/NOT TESTED/SKIP counts (exit 0 / 1 / 3).

**P1.5 device result (2026-12-19, one device).** Redmi Note 13 4G, SDK 35,
arm64-v8a, debug APK sha256 `1c664da9…76f2` built by CI run 50517265257 from
`e0f2c8aa`: `fox-acceptance.sh` PASS=19 FAIL=0 BLOCKED=0 NOT_TESTED=0 SKIP=2
(A13 one version published, A16 targetSdk 36 on SDK 35). Lifecycle observed:
health and the following load ran in the same `:fox` (pid 26024,
`fresh_load=false`, warm reuse); after SHUTDOWN the retired pid was gone and the
rebind started a new `:fox` (26335, A10a); after a proven kill of that live,
bound pid the link reported DEAD and the rebind started 26519 with the main
process unchanged (25581, A9/A10b); a tampered core was refused with
`E_INTEGRITY: sha256 mismatch` and repaired by re-download (A12/A12b).
No bind was refused, so the P1.4 symptom did not reproduce with the P1.5
lifecycle on this device. The exact system_server/ROM reason behind the P1.4
refusals is still NOT proven (P1.4 evidence was wiped by `logcat -c`, and P1.5
produced no refusal to capture). No other device or Android version is
covered by this result.

**P1.5.1 warm `:fox` resource capture (2026-12-20 13:38 +03:30, same device and
APK).** Local, uncommitted harness `scripts/device-test/fox-resource-capture.sh`
(sha256 `dedb3c58…bb6f`; read-only `dumpsys meminfo`, `ps`, `/proc/<pid>/status`,
`dumpsys activity`; nothing written to cgroups; no `logcat -c`). The APK's
built-in `POC_BASE` (`v0.1.0-poc`) returns HTTP 404, so the harness passes the
`v0.1.0-poc.2` manifest and signature URLs explicitly; that release's
signature verifies against the pinned TEST key `fox-71e4a0bd89bc0142` (app
verifier on JVM and `openssl dgst -sha256 -verify`). The core installed through
the signed-manifest flow (serial 2, arm64-v8a sha256 `81e0addc…e01f`).
One `:fox` pid (2183) through all four snapshots:

| Snapshot | Process state | TOTAL PSS | RSS (ps) | Native Heap PSS | VmSwap | Frozen |
|---|---|---|---|---|---|---|
| S1 after health | cached, procState 19, oom adj 905 | 48,609 KB | 129,404 KB | 2,394 KB | 30,256 kB | no |
| S2 60.184 s idle after S1 | cached, procState 19 | 53,450 KB | 138,784 KB | 2,858 KB | 19,540 kB | no |
| S3 listener running (no traffic) | procState 3, bound | 51,161 KB | 136,468 KB | 2,866 KB | 19,540 kB | no |
| S4 after stop (state=stopped confirmed) | procState 3 | 51,145 KB | 136,432 KB | 2,866 KB | 19,540 kB | no |

A warm idle `:fox` costs about 49–53 MB PSS (129–139 MB RSS, mostly shared ART
and library pages; native heap about 3 MB). The cached process was NOT frozen
60 s after health (`dumpsys` `isFrozen=false`); the cgroup v2 freezer files
were unreadable without root, so requested/actual cgroup freeze state is NOT
OBSERVABLE. Before this run the app held no core and a trust floor of 0
(`minAcceptedSerial=0`, uid 10961) although P1.5 acceptance had raised it to 2.
Cause (confirmed from the code, corrected in M2.0b): acceptance row A14 ran the
debug `remove` command, which deleted the whole store root
(`noBackupFilesDir/fox`, including `state.json`); with no `state.json` the store
reads a floor of 0. No uninstall or clear-data is needed to explain it. The run's exit code was not kept in the
evidence. NOT measured: battery/CPU cost, freezing after longer idle, other
devices or Android versions.

## 14. NDK toolchain build (P1.1)

On the linux-aarch64 sandbox the NDK r26d `linux-x86_64` prebuilts run through
Debian's `qemu-user` 10.0.13 + `binfmt_misc` (`qemu-user-binfmt`, with
`libc6:amd64` from the official Debian archive). `scripts/build-android.sh`
with `FOX_CC_MODE=ndk` (the CI path) built all ABIs with NDK clang 17.0.2,
byte-identical after `go clean -cache`:

| ABI | sha256 | size | PT_LOAD align |
|---|---|---|---|
| arm64-v8a | `81e0addc0783f3c3c11c53068dd7159d83d5301a335d83ed49889232d715e01f` | 3456376 | 0x4000 |
| armeabi-v7a | `8b198ec6c51f7f734d13581e75ff812dd1b1450164423fa13ba48855f429960c` | 3376372 | 0x4000 |
| x86_64 | `816ac29d35c15ca7edde315d1fa75385f0763087746a2d3e75ede2eeceba3cdb` | 3665304 | 0x4000 |
| x86 (evaluation only, not released) | `7e13db4b70dba81332e6fdb55ecb6e203633f1b9e169021d91d480cf3299caca` | 3331092 | 0x4000 |

The M1 bundle (`poc-release/`, `FOX_CC_MODE=sysroot`, host clang 19) remains
labelled non-NDK-toolchain.

## 15. Status (Phase 1.1, 2026-12-16)

See `/workspace/work/fox/P11-REPORT.md` for the full PASS / NOT TESTED /
BLOCKED table with evidence. Summary: JVM tests 110 PASS (standalone
kotlinc 2.4.0, not Gradle); Go tests PASS; NDK-toolchain build PASS (3 ABIs +
x86 eval); Debug APK BLOCKED (Gradle 9.8.2 distribution is served only from
GitHub release assets — forbidden in P1.1 — and no cached copy exists); device
acceptance NOT TESTED (no device).

## Running the Fox JVM tests without Gradle

`scripts/fox-jvm-tests.sh` compiles the Fox package and its tests with `-no-jdk` against `android.jar`,
matching Gradle's Android unit-test classpath, so JDK-only APIs (for example `com.sun.net.httpserver`)
fail locally the same way they fail in CI.

```bash
KT_DIR=/path/to/kotlin-2.4.0-jars ANDROID_JAR=/path/to/android-36/android.jar ./scripts/fox-jvm-tests.sh
```

Optional: `FOX_POCBUNDLE`, `FOX_DIST`, `COMPILE_ONLY=1`, `OUT_DIR`. In CI, Gradle remains the source of truth.

## M2.0 (2026-12-20)

**M2.0a** (`fox-m20-warm-ttl`, commit `81287a6f`): a healthy, unbound `:fox`
stays warm for at most 120 s (`FoxWarmIdle`); the retire runs in the main
process through the proven bind → SHUTDOWN → onDestroy → awaitGone path under
the bind lock, never as a self-kill timer in `:fox`, and never starts a process
only to retire it. Debug `POC_BASE` → `v0.1.0-poc.2` (`v0.1.0-poc` is 404).
CI run 50614528768 built the arm64 debug APK (sha256 `652ea09e…6175`); it was
signed with a new per-runner debug key, so it does not install over the P1.5 APK
without an uninstall. Device result: NOT TESTED.

**M2.0b**: (1) debug `remove` now calls `FoxCoreStore.removeAllCores()`: every
core, its files and staging are removed, while `max_serial`, revoked key ids,
owner rejections and quarantine are kept (state.json rewritten first, then the
unreferenced dirs deleted). A14 passes only when cores are gone, `active` is
null and the trust string is unchanged. Uninstall / clear data still reset the
floor to 0 (Android behaviour; `noBackupFilesDir` is not backed up).
(2) The debug variant can be built as `com.chakcaad.aethone.dam` ("AETHONE
DAM", workflow input `package=dam`) to install beside `.da` with its own data.
(3) Optional fixed TEST key for the debug variant from repo secrets
`AETHONE_DA_KEYSTORE_B64/_PASSWORD`, `AETHONE_DA_KEY_ALIAS/_PASSWORD`; without
them the per-runner AGP debug key is used as before. The build report records
`debug_key` and `signer_sha256`. Never a release key; release signing is
unchanged.


## M3 — bundled core (2026-12-25, branch `fox-bundled-core`)

Owner decision: Fox ships **inside the APK like the other engines**. No core
download, no manifest, no runtime signature check, no on-device core store.
This replaces §1 "Delivery" / "Trust" and the download half of §2.

### What the bundled design is

| Topic | M3 |
|---|---|
| Bytes | `lib/<abi>/libfoxcore.so` for arm64-v8a, armeabi-v7a, x86_64 — exactly the `v0.1.0-poc.2` release assets (source `AETHONE-fox-core@a2be007b`), sha256 + size pinned in `android/fox-core.lock` (arm64 `81e0addc…` = the bytes the P1.5 device run loaded). |
| Build | `scripts/stage-fox-core.sh <abi>` (fail-closed: allow-listed URL, size, sha256; nothing unverified is left in jniLibs) after the four other cores in `android-debug.yml`; the APK gate checks `lib/<abi>/libfoxcore.so` is present and byte-identical to the lock. |
| Install | `useLegacyPackaging = true` (unchanged): PackageManager extracts the library into the read-only `nativeLibraryDir` at install/update. First use needs no network. |
| Integrity | APK signature (verified by the system at install/update) + build-time pin. The library is not writable by the app uid (acceptance B4 checks it on the device). No runtime re-hash: it would re-check what the system guarantees. |
| Update | The core changes only with an app update (new lock + `FoxBundledCore.EXPECTED_VERSION`). An update replaces the library atomically and restarts every app process, so no in-process core switch exists any more. |
| Loading | `System.loadLibrary("foxcore")` in `:fox`, then the contract check (`core_api == 1`, `version == EXPECTED_VERSION`). |
| Release gate | `FoxBundledCore.RELEASE_READY = false`: a release build cannot turn Fox on because the bundled core is still the M1 PoC (authenticated loopback SOCKS5 only; it does **not** talk to Mozilla). Debug builds can. Flip only with a core that has the real protocol, its UI/engine wiring and device acceptance. |

### Process architecture: kept, and why

`:fox` stays a separate process, `FoxWarmIdle` keeps its 120 s bound:

1. **Two Go runtimes.** `libaether` is a Go c-shared library loaded in the
   main process; loading a second Go c-shared runtime (libfoxcore) into the
   same process is not a supported Go configuration (each has its own
   scheduler and installs its own signal handlers). In-process would be the
   simpler design only if Fox were not Go.
2. **Crash isolation.** A core crash or hang ends `:fox`, not the VPN service
   or the other engines.
3. **Memory.** A Go runtime cannot be unloaded; exiting `:fox` is the only way
   to return its ~49–53 MB PSS (P1.5.1 measurement) when Fox is idle. That is
   what the 120 s warm window bounds.

What became simpler: no core switching inside a warm process (the
E_RESTART_REQUIRED path is defensive only), no rollback/quarantine.

### Removed with the dynamic path (reviewed, still in git history)

`FoxCoreDownloader`, `FoxCorePipeline`, `FoxManifest`, `FoxManifestVerifier`,
`FoxPinnedKeys`, `FoxCoreStore`, `FoxElf`, debug `FoxDebugKeys`, their tests
and fixtures, and the debug receiver commands `install`, `rollback`, `remove`,
`discard`. `scripts/device-test/fox-acceptance.sh` and `fox-poc.sh` (dynamic
rows) are replaced by `fox-bundled-acceptance.sh`. The signing tooling stays in
the core repo (`tools/foxsign`) for a possible future signed-update channel.
Replacements:

| Dynamic feature | Bundled replacement |
|---|---|
| manifest signature + pinned keys + revocation | APK signature + `fox-core.lock` pin + CI gate |
| anti-downgrade `max_serial` | Android refuses a lower versionCode on `install -r` (without `-d`) |
| quarantine / bad list / rollback | `FoxCoreHealth` crash-loop guard: 2 load failures or 3 native crashes (no healthy check between) **hold** Fox for this APK (`E_HELD`); a new APK starts clean; system kills / network / account never count |
| hash + ELF re-check before load | system-extracted read-only library + contract check after load |
| `netdiag` download fetch | `netdiag` keeps DNS / TCP / blocked-UID facts (no download) |

### Migration of existing installs (`FoxLegacyMigration`)

Only debug (DA) installs ever had a dynamic store (release pins were empty).
On the first Fox use in the main process, `noBackupFilesDir/fox/`:

* `state.json` (active/previous/pending, `max_serial`, `revoked_key_ids`,
  `rejected`, `quarantine`, counters) is **moved byte for byte** to
  `fox/legacy/dynamic-state.json` (atomic rename; a later second copy becomes
  `dynamic-state.2.json`, never overwritten). It is kept as security history
  and no longer consulted.
* `cores/` (downloaded binaries, read-only dirs), `staging/` and
  `state.json.tmp` are deleted, never following symlinks.
* `noBackupFilesDir/fox_enabled.flag` and everything outside `fox/` are not
  touched.
* State is moved first, binaries deleted second: a crash between leaves only
  unreferenced binaries for the next run. Idempotent.

The M2.0b `removeAllCores` fix is superseded (there is no `remove` any more),
so no command can reset the history.

### Size

| | Before | After |
|---|---|---|
| APK, per ABI (deflated, legacy packaging) | — | +1.35 MB arm64, +1.39 MB v7a, +1.47 MB x86_64 |
| Universal debug APK | — | about +4.2 MB |
| Installed (extracted lib) | 3.46 MB in `no_backup` after a download | 3.46 MB in `nativeLibraryDir` (arm64); the old copy is deleted by the migration |

Figures computed from the pinned files (deflate level 6); the real APK delta is
NOT measured until CI builds it.

### Tests (M3)

* JVM (`scripts/fox-jvm-tests.sh`): lock ↔ Kotlin expectations, locate,
  contract, crash-loop guard, migration (real P1.5 layout, idempotence, crash
  between steps, second history, symlinks), IPC/link/bind/warm-idle/retire
  suites unchanged.
* `scripts/stage-fox-core.sh` self-test (wrong bytes, wrong size, foreign URL,
  unknown ABI, cache still hash-checked).
* Device: `scripts/device-test/fox-bundled-acceptance.sh` rows B1–B14 (APK
  pin, update install, nativeLibraryDir + read-only, migration, cold health,
  warm reuse, 8 concurrent requests, kill -9 recovery, TTL retire, offline
  first load (opt-in), other engines (NOT TESTED, needs a VPN session),
  disabled → no load, warm PSS). **Not run on a device yet.**

### Not covered / next

* The core is still the PoC: no Mozilla protocol, so Fox is not usable by end
  users yet. M4 = vendor the pinned Arman protocol into the core, then UI,
  engine selection wiring (Dart `lib/`) and hybrid-routing integration.
* `android-release-arm64.yml` does not stage the core yet: shipping the PoC in
  release would add ~1.35 MB with no user-visible function. Add the same
  stage step + gate together with M4. A release APK must then carry the GPL-3.0
  notice and the corresponding-source offer of the core.
* The core is not built from source in AETHONE CI (pinned release bytes
  instead); its go.mod needs Go 1.27.2 while the native-cores job pins Go
  1.26.3. A reproducible from-source job is a follow-up.

## M3.2 — lifecycle and port contract (from the first device run of M3.1)

Device: Redmi Note 13 4G (23124RA7EO), Android 15 / SDK 35, arm64-v8a,
`com.chakcaad.aethone.dam` 1.0.6-dam (8), APK sha256 `6eff9c18…f36ef`,
libfoxcore `81e0addc…e01f`. Automated B1–B11, B13, B14: PASS (13), B12 NOT
TESTED in the script, then run by hand. B5 passed with an empty legacy store
(`legacy: []`), so migration of REAL dynamic-store data is still unproven.
B14 PSS 48,901 KB; CPU and battery not measured.

Three findings from the manual B12 run, and the fixes:

1. **Dynamic port.** `start --ei port 0` bound `127.0.0.1:41853`, the probe
   dialled `127.0.0.1:0` (LOOPBACK_REFUSED): the session kept the REQUESTED
   port. The core already reports the real address in `listen`; Kotlin ignored
   it. Fix: `FoxIpc.boundPort(requested, startReply)` is the contract
   (loopback only, 1..65535, an explicit port must be honoured exactly, 0 takes
   the kernel's port, anything else is `E_START`, which stops the listener and
   counts as a deterministic load failure). `FoxSession.bound()` carries the
   real port; `endpointPort()` refuses to dial an unstarted session.
2. **Empty :fox killed by the system.** After a healthy check the warm :fox
   (unbound, no client) was killed ~5 s later: exit reason 13 OTHER, "too many
   empty state=empty", PSS 0 — the platform's empty-process limit, not a core
   crash. The warm TTL is therefore an UPPER bound only; Android may reclaim
   earlier. No keep-alive service was added: while a session is in use the
   main process holds a BIND_AUTO_CREATE binding (and the VPN service makes the
   main process foreground), which is what keeps :fox alive; an idle :fox
   costs nothing to lose.
3. **Load/Start contract.** On the new process START answered `E_IPC: core not
   loaded`. Fix: `FoxLink` refuses START/STOP/STATUS in BOUND (a fresh
   instance) locally; `FoxCoreClient.start()` binds, loads when this :fox
   instance has not loaded the core (idempotent `fresh_load:false` otherwise),
   starts, resolves the bound port, and on a :fox death during that sequence
   makes exactly one fresh attempt.

Also: the client is now the single owner of the active session
(`activeSession`, cleared on stop/shutdown/unbind/binder death); the debug
receiver keeps no session of its own. `healthCheck()` on a client with a live
session checks STATUS only instead of shutting the session down (audit
warning "healthCheck on running service").

Tests: JVM `FoxPortContractTest` (8 new; suite 86/86). Device rows B15
(dynamic port → probe on the bound port) and B16 (START on a fresh :fox with
no explicit load) added to `fox-bundled-acceptance.sh`; **not run on a device
yet**.

## M4 S1–S3 — core_api 2 support in the app (Kotlin only)

Branch `fox-m4-api2` (base `23331635`). The APK still bundles the core_api-1
PoC (`fox-core.lock` unchanged); everything below keeps working against it,
and every api-2-only path is refused cleanly when the loaded core reports
api 1. Contract: AETHONE-fox-core `docs/CORE-API-2.md` (branch
`m4-guardian-core`). Note: these S1–S3 are the slices of the M4 Kotlin brief,
not rows S1–S3 of the M4 design table (port slot / gate session / host
contract); the design's S2 "gate-credential session" is not done here.

**S1 — contract.** `FoxBundledCore.SUPPORTED_CORE_APIS = {1, 2}`;
`contractProblem` accepts either level but still requires the exact pinned
`EXPECTED_VERSION` (the APK can only hold the lock's bytes, so a different
version string means the wrong library). Moving the bundle to an api-2 core
changes the lock, `EXPECTED_VERSION` and `EXPECTED_CORE_API` together.
`FoxNative` declares `nativeRefresh(String): String` and
`nativeTakeCredential(): String` (jni.c names). Declaring them is harmless on
an api-1 library (JNI binds lazily); they are only reached through
`FoxNative.refresh/takeCredential`, which check `loadedApi` (recorded after the
contract check in `:fox` LOAD) and throw `E_UNSUPPORTED: … needs core_api >= 2`
or `E_IPC: core not loaded` without touching the symbol. `E_UNSUPPORTED` is a
usage refusal: unlike `E_API` it never counts toward the crash-loop hold.

**S2 — IPC, config, status.**
* `FoxIpc.MSG_REFRESH = 7` (payload `KEY_REQUEST`) and
  `MSG_TAKE_CREDENTIAL = 8` (no payload). `FoxLink` remembers the `api` of
  the LOAD reply per `:fox` instance (`coreApi`, reset on new instance /
  death / unbind / shutdown) and allows both only in LOADED/RUNNING with
  `coreApi >= 2`; `FoxCoreClient.refresh/takeCredential` refuse locally with
  the same coded reason. `:fox` gates REFRESH on the runtime flag like START.
  A successful REFRESH reply is a running Status (updates `isConnected`).
* `FoxIpc.validate` (`FoxConfigRules`): START = the api-1 four keys plus
  optional `mode` (`direct` default | `guardian`) and `guardian` (forbidden in
  direct, required in guardian) with `credential` = exactly one of
  `refresh_token`/`session_token` (16..4096 printable ASCII, no space/`"`/`\`;
  optional `access_token`+`access_expires_at` only with `refresh_token`, both
  or neither), `endpoint` https://, `server` host:port, `country` 2 letters,
  `transports` ⊆ {h2,h1} no duplicates (h3 refused), `dns` ≤16 strings,
  booleans, `start_timeout_ms` 0..180000, `connect_timeout_ms` 0..60000;
  unknown keys refused at every level. REFRESH request = `credential` /
  `renew` / `network_changed`, at least one action. `MAX_CONFIG_CHARS` and
  `MAX_REQUEST_CHARS` = 16384 (two 4096-char tokens + the rest). Refusal
  reasons name fields, never values.
* `FoxSession.guardian(FoxGuardianConfig(FoxCredential.Refresh|Session …))`
  builds the api-2 config; the credential lives in memory only (JVM strings
  cannot be wiped: dropping the session is the erase). Direct sessions emit
  exactly the api-1 keys (no `mode`), so the api-1 core still accepts them.
  Guardian START waits `start_timeout_ms` (default 60 s) + 15 s on the IPC,
  refresh 75 s — the fixed 15 s would mark a healthy `:fox` UNRESPONSIVE.
  Caveat: `:fox` handles requests on one thread, so a STATUS sent while a
  guardian START/REFRESH blocks waits behind it.
* `FoxCoreStatus.parse` (state, mode, listen, tcp_only, udp,
  allowed_tcp_ports, upstream, quota, pass, last_error, credential_seq, …):
  strict types, unknown keys ignored, missing ⇒ null (unknown quota is never
  0). `credentialRotatedSince(storedSeq)` says when to TakeCredential.
  `FoxTakenCredential.parse` for §7. `FoxIpc.boundPort` / `statusListening`
  unchanged and tested with the api-2 reply.
* Failure policy: new `FoxFailure.REGION/UPSTREAM/USAGE`; `classifyCode`
  maps E_AUTH→AUTH, E_QUOTA→QUOTA, E_REGION→REGION, E_UPSTREAM→UPSTREAM,
  E_CONFIG/E_STATE/E_UNSUPPORTED→USAGE, matching the exact code before `:`
  (E_STATE is never read as E_START). Only LOAD_FAILED and NATIVE_CRASH
  `countsTowardHold`. `FoxCoreClient` lifts a failed core reply's
  `error_code` into `Reply.error` ("E_X: redacted message").
* Redaction: `FoxRedact` masks the values of refresh/session/access token
  and SOCKS user/password keys. `FoxCoreClient.Reply.toString`,
  `FoxSession`/`FoxGuardianConfig`/`FoxCredential`/`FoxRefreshRequest`/
  `FoxTakenCredential.toString`, `:fox` failure logs and the debug receiver's
  RESULT log are redacted; tests assert none of them contains a secret.

**S3 — testability.** The fox suite runs under Gradle with
`:app:testDebugUnitTest --tests 'com.chakcaad.aethone.fox.*'` without
`returnDefaultValues` or Robolectric (no fox test calls an Android method;
working dir `android/app` finds `../fox-core.lock`). `FoxNativeHostSmokeTest`
skips via JUnit Assume unless `fox.hostlib` names an existing file; Gradle
forwards `-Pfox.hostlib=…` as that system property (no other suite reads
it). New `api2EntryPointsWithoutGuardianSession` runs only on an api-2 host
core. `FoxSession` usernames are now `fox` + 16 hex (was `fox-` + 16 hex):
same 64 random bits, letters+digits only, so `shield/SocksAuth.tomlLines`
accepts them (`socksAuthTomlLinesAcceptsFoxCredentials` cross-checks the real
function when it is on the classpath and skips in the fox-only runner).

Tests: standalone fox runner 123 run, 0 failures (3 skipped by Assume:
2 host smoke, 1 SocksAuth cross-check — the latter runs when
`shield/SocksAuth.kt` is compiled in). Not run: Gradle itself (no Gradle
distribution in this environment), any device row, any api-2 host library.
