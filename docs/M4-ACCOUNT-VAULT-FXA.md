# M4 — Fox account layer: state machine, Keystore vault, FxA browser sign-in

Status: **design only.** No repo was changed. Date 2026-12-26.
Builds on `M4-ENGINE-INTEGRATION.md` (§4 "Credentials", slices S9/S10, see §0.3) and replaces its §4.1–4.4 where they differ.

Sources:
* `E:` = `/workspace/work/fox-fix` at HEAD `18dba6ae`. `git diff 23331635 18dba6ae -- android/app/src/main` is empty, so every `E:` line
  cited in `M4-ENGINE-INTEGRATION.md` is still valid. `K:` = `E:android/app/src/main/kotlin/com/chakcaad/aethone/`.
* `C:` = `/workspace/work/fox-core-m4` (core_api 2, `docs/CORE-API-2.md` = `C:API`; `CB:` = `C:third_party/arman/core/aethonebridge/bridge.go`; `CF:` = `C:third_party/arman/core/internal/fxa/fxa.go`).
* `A:` = `/workspace/work/fox/arman`. `D:` = `/workspace/work/fox/dicodePing/apps/android/app/src/main/java/com/v2ray/ang/`.
* `R:` = `/workspace/work/fox/RESEARCH.md`.
**UNKNOWN** = I could not prove it from the code I read. **No real Mozilla account is used anywhere in this plan** until the owner approves (§6.3, rows R1–R9).

## 0. Ground truth and findings that shape the design

### 0.1 Core credential contract (core_api 2), as implemented
| Fact | Evidence |
|---|---|
| START guardian takes `guardian.credential` = exactly one of `refresh_token` / `session_token` (16..4096 printable) | `C:API:67`; `C:internal/host/host.go:297-298, 310-330` |
| A `session_token` is exchanged at FxA (`fxa-credentials` grant, Firefox client id `5882386c6d801776`) | `CB:198-209`; `CF:25, 431-440` |
| `credential_seq` increments when the core holds a **different refresh token** (initial, exchange, rotation, Refresh) | `C:host.go:422-430`; `C:API:118` |
| **`credSeq` is a process-global counter in `:fox`**; it restarts at 0 in every new `:fox` process | `C:host.go:200, 427` (package var, never persisted) |
| START **clears** the held credential, then sets the new one; a **failed** START does **not** clear it | `C:host.go:497-498` vs. the error return at `:534-545` (no `clearCredential`) |
| STOP clears the credential | `C:host.go:579`; `C:API:26, 157` |
| `FoxRefresh{credential:…}` accepts `session_token` too (same validator) and exchanges it in place, tunnels kept | `C:host.go:602-623`; `CB:400-406` → `CB:232-240` |
| `FoxTakeCredential` = only reply with a secret; idempotent; `E_STATE` when nothing held | `C:host.go:652-659`; `C:API:150-157` |
| `E_AUTH` = FxA 400/401/403 (`ErrReauthRequired`), Guardian 401/403 not entitled | `CB:490-495`; `CF:96-110` |
| SOCKS creds: username **8..255**, password **16..255** bytes | `C:host.go:369-373` |
| `quota.reset_at` / `pass.expires_at` are **human-formatted strings** (`"Tue 2027-01-05 9:03 PM (UTC+03:30)"`), not RFC 3339/Unix | `C:API:97-98` |

### 0.2 Consequences (each is a design rule below)
1. **An unverified FxA session (email code / TOTP pending) fails the exchange with `E_AUTH`** — FxA answers 400 errno 138, which `fxaAPIError.Is` maps to `ErrReauthRequired` (`CF:104-110`; errno not in the exclusion). The app cannot tell "not yet confirmed" from "bad token" by code alone ⇒ the exchange must wait for the page to say the session is verified (§3.4). Arman waits by polling `SessionVerified` in its core (`A:app/lib/ui/browser_signin.dart:97-106`, `CF:354-392`); **core_api 2 exposes no such call**.
2. `credential_seq` is only comparable **within one `:fox` instance** ⇒ the app keeps a per-session baseline and the `:fox` instance nonce (`FoxIpc.KEY_INSTANCE`, `K:fox/FoxCoreService.kt:35, 234`; `K:fox/FoxCoreClient.kt:79, 226`), not a bare persisted seq (§4.3).
3. Because a failed START keeps the credential, the app must **always** check `credential_seq` and `TakeCredential` after any START/REFRESH reply, success or failure, **before** any STOP (§4.2).
4. **Cross-cutting bug in M4-ENGINE §1.4:** the gate user `LoopbackSession.USER = "aethone"` (`K:shield/LoopbackSession.kt:32`) is **7 bytes** → core_api 2 refuses it (`E_CONFIG`, `C:host.go:369-370`). S2/S6 must pad/choose a ≥ 8-byte user (and check the gate secret is ≥ 16). Not part of the account layer, but it blocks every guardian start.

### 0.3 Slice numbering discrepancy
The brief calls the account layer "S4–S6". In `M4-ENGINE-INTEGRATION.md` S4–S6 are FoxEngine / VpnService extras / gate `require`
(`:314-316`); the account layer is **S9 (vault) + S10 (sign-in)** (`:319-320`). This document's sub-slices are named **A1–A9** (§7); A-slices
depend on S3 (core_api 2 host contract) and S4 (`FoxEngine`) of that plan. Also: a parallel checkout `/workspace/work/fox-api2` is being
modified by other work (FoxCoreService/FoxNative/api-2 tests); I did not read or rely on it.

### 0.4 AETHONE app facts
| Fact | Evidence |
|---|---|
| Backup: `fullBackupContent=@xml/backup_rules`, `dataExtractionRules=@xml/data_extraction_rules`; `allowBackup` not set (default true) | `E:android/app/src/main/AndroidManifest.xml:35-40` |
| Backup rules exclude only Family-Shield DB + `file/shield` | `E:…/res/xml/backup_rules.xml:9-14`; `data_extraction_rules.xml:4-17` (cloud-backup + device-transfer) |
| **No `androidx.webkit`**, no appcompat/activity; deps = core-ktx 1.13.1, junit 4.13.2, robolectric 4.14.1; no `androidTest` deps | `E:android/app/build.gradle.kts:169-178` |
| minSdk 24, compileSdk/targetSdk from Flutter | `build.gradle.kts:11, 33-34` |
| No WebView plugin in Flutter (`pubspec.yaml`/`.lock` contain no "webview") | grep, 0 hits |
| `MainActivity : FlutterActivity`, channels registered in `configureFlutterEngine` (`aethone/engine`, Shield, Update) | `K:MainActivity.kt:36, 292-310` |
| Activity-result pattern exists (request codes, `onActivityResult`) | `K:MainActivity.kt:41-45, 753, 774` |
| `EngineBridge.invoke(method,args)` hops to main looper, pushes to Dart | `K:EngineBridge.kt:26-33` |
| Keystore AES-256-GCM pattern (auth-bound, for the PIN) | `K:shield/ShieldBiometric.kt:58, 84-104, 158-193` |
| Atomic temp + fsync + rename pattern | `K:fox/FoxFeature.kt:108, 128-137` |
| `:fox` = one `HandlerThread("fox-core")` → requests are **serial**; IPC knows MSG 1..6 only; START config whitelist = 4 keys, ≤ 4096 chars | `K:fox/FoxCoreService.kt:76-77, 140-167`; `K:fox/FoxLink.kt:144-160, 172-193` |
| JNI already exports `nativeRefresh` / `nativeTakeCredential` in the core; Kotlin `FoxNative` declares only 5 | `C:cmd/libfoxcore/jni.c:66, 77`; `K:fox/FoxNative.kt:34-38` |
| Client call timeout 15 s default | `K:fox/FoxCoreClient.kt:277` (guardian START blocks up to 60 s, `C:API:25, 75`) |

## 1. Account state machine

### 1.1 Owner
**`FoxAccount` (new `K:fox/FoxAccount.kt`), main process, singleton**, next to `FoxEngine` (M4-ENGINE §1.5). Reasons: the vault key and file are
used only there; the VPN service, the sign-in activity and the Dart channel all live in the main process (`AethoneVpnService` has no
`android:process`, manifest `:66-68`); `:fox` stays credential-stateless across starts (`C:API:78-80`). All transitions run on
`FoxEngine`'s **single-thread executor** (the core asks the app to serialise Start/Stop/Refresh, `C:API:32-33`). Dart is a mirror only.

### 1.2 States (persisted ones marked P, in the plain `account.json`, §2.6)
| State | Meaning | Vault |
|---|---|---|
| `signed_out(reason)` P | no usable credential. reason ∈ `none, user, vault_lost, revoked_cleared` | absent |
| `signing_in` | `FoxSignInActivity` open, page loading/user typing | absent (or old one kept for re-auth) |
| `verifying(phase)` | session token captured in memory. phase ∈ `awaiting_confirmation` (page says `verified:false`), `exchanging` (START/REFRESH with `session_token` in flight) | unchanged until success |
| `signed_in(quota?)` P | vault holds a refresh token. Sub-flags (not states): `quota_exhausted` (E_QUOTA + reset), `region_blocked` (E_REGION) | refresh |
| `pending_exchange` P | verified session token saved because the exchange failed for a **network** reason (`E_UPSTREAM`/`E_STATE` timeout) — exchange retried at next connect | session |
| `needs_reauth(reason)` P | FxA/Guardian rejected the stored credential. reason ∈ `auth_rejected, not_entitled` | kept (needed for nothing; kept only so "Sign in again" can detect same account via hash) |

`expired` in the brief = `needs_reauth(auth_rejected)`: refresh tokens do not expire on a clock we can see; they are revoked or rejected.

### 1.3 Transitions
| From → To | Trigger | Core mapping |
|---|---|---|
| signed_out / needs_reauth → signing_in | Dart `signIn` → activity started | — |
| signing_in → signed_out / previous | user backs out, renderer gone, WebView too old | — |
| signing_in → verifying(awaiting_confirmation) | `fxaccounts:login` with valid token, `verified != true` | — |
| signing_in / awaiting → verifying(exchanging) | `fxaccounts:login` with `verified == true` (or repeat message with `verified:true`, §3.4) | Fox **not running**: START guardian `{session_token}`, `listen_port:0`, throwaway creds (§4.1). Fox **running**: `FoxRefresh{credential:{session_token}}` |
| exchanging → signed_in | reply has `credential_seq > baseline` → `TakeCredential` ok → vault sealed | then STOP (only for the throwaway start) |
| exchanging → signed_in + `quota_exhausted` / `region_blocked` | START fails `E_QUOTA` / `E_REGION` **but** Take returns a token | failed START keeps the credential (`C:host.go:534-545`) |
| exchanging → verifying(awaiting) | `E_AUTH` while the page is still open (ambiguous: unverified, §0.2-1); UI: "Finish the step on Mozilla's page" + "I've finished" retry, max 3 | — |
| exchanging → pending_exchange | `E_UPSTREAM` and Take returns `E_STATE` (exchange never happened) | session token sealed as `kind:"session"` |
| exchanging → signed_out(none) / needs_reauth | `E_AUTH` after the page closed, or 3 retries | token zeroed |
| signed_in → signed_in | `credential_seq` rose (rotation) → Take → reseal | §4.3 |
| signed_in / pending_exchange → needs_reauth | START/REFRESH `error_code E_AUTH`, or status `last_error.code == "E_AUTH"` while running (`C:API:117, 144`) | walk fails `foxAuth` (M4-ENGINE §2.3) |
| any P state → signed_out(vault_lost) | vault decrypt failed deterministically (§2.4) | — |
| any → signed_out(user) | Dart `signOut` | `FoxStop` + `FoxShutdown` first, then wipe (§2.5) |

`E_QUOTA` / `E_REGION` / `E_UPSTREAM` / `E_CONFIG` never change the account state (they are session problems; M4-ENGINE §2.3).
`credential_seq` changes only the vault content, never the state.

### 1.4 Connect-walk preconditions (feeds M4-ENGINE §2.1 step 2F)
`signed_out`/`signing_in`/`verifying` → `foxNoAccount` before any TUN work; `needs_reauth` → `foxAuth` immediately (no start, no Mozilla traffic);
`pending_exchange` → START with `session_token` then Take; `signed_in` → START with `refresh_token`.

## 2. Vault (`K:fox/FoxVault.kt`)

### 2.1 Key
* AndroidKeyStore alias `aethone_fox_vault_v1`, `AES`, 256 bit, `GCM`, `NoPadding`, purposes ENCRYPT|DECRYPT, randomized encryption
  required (default true) — **non-exportable** by construction.
* **No** `setUserAuthenticationRequired` and **no** `setUnlockedDeviceRequired`: an always-on/background reconnect must read the token
  while the screen is locked (R:189 "no user auth required so the VPN can reconnect"). This is the deliberate difference from
  `ShieldBiometric` (`K:shield/ShieldBiometric.kt:101-104`).
* No StrongBox in M4 (availability + latency). Key created lazily on first seal, never by a read.

### 2.2 Blob format, file `noBackupFilesDir/fox/account/vault.bin`
```
offset size  field
0      4     magic "AFV1"   (0x41 0x46 0x56 0x31)
4      1     format version = 1
5      1     key generation = 1   (alias suffix; lets a future v2 key coexist during migration)
6      1     iv length = 12
7      12    GCM IV (from Cipher.getIV(), never chosen by us)
19     n+16  ciphertext || 128-bit tag
AAD = bytes[0..7) || "com.chakcaad.aethone/fox-vault"   (binds header + purpose; a header edit = tag failure)
```
Plaintext = UTF-8 JSON, ≤ 8 KiB, parsed strictly (unknown `v` → treat as unreadable, never guess):
```json
{"v":1,"kind":"refresh","token":"<refresh or verified session token>",
 "gen":7,"core_seq":2,"core_instance":-4711093,"email_hash":"<b64 HMAC-SHA256(salt, lower(email))>",
 "salt":"<16 random bytes b64>","created_at":1798300000,"rotated_at":1798300500}
```
* `kind` ∈ `refresh` | `session` (only in `pending_exchange`). Never `keyFetchToken`/`unwrapBKey`/password (dropped in the handler, §3.3).
* `gen` = app-side counter, +1 per seal (diagnostics, test hooks). `core_seq` + `core_instance` = the `:fox` instance and seq this token
  came from; used only to skip a redundant Take when the same `:fox` instance is still alive after a main-process restart (§4.3).
* Email: only an HMAC (detect "same account" on re-auth) inside the vault, and a **masked display string** (`m•••@g•••.com`) in the plain
  `account.json`. The full address is never stored.
* Decrypted bytes are zeroed after parse (`ByteArray.fill(0)`, as `D:core/FoxAccounts.kt:67, 75`); the token is held as a `CharArray`/
  `String` only inside `FoxEngine` while building the START/REFRESH JSON (a JVM `String` cannot be wiped — accepted, documented).

DicodePing comparison: same Keystore idea and `AtomicFile` in `noBackupFilesDir` (`D:core/FoxAccounts.kt:44-52, 69-76`) but **no
magic/version, no AAD, no key-invalidation handling** (`:57-63` throws on any failure). AETHONE adds all three.

### 2.3 Crash-safe write
* `FoxVault.seal(record)`: encrypt → write `vault.bin.tmp` → `flush` + `fd.sync()` → `rename(2)` → fsync the directory
  (`FileChannel.open(dir).force(true)` is not portable; use `Os.open(dir, O_RDONLY)` + `Os.fsync`). Same pattern as
  `K:fox/FoxFeature.kt:128-137`; `androidx.core.util.AtomicFile` (core-ktx is present) is an acceptable equivalent.
* A leftover `.tmp` at startup is deleted, never read. A reader sees the old or the new blob, never a torn one.
* Only the main process touches the vault; in-process `synchronized` + the FoxEngine executor suffice (no file lock needed, unlike
  DicodePing's multi-process lock `D:core/FoxAccounts.kt:53-55`). `FoxLegacyMigration` does not touch `fox/account/`
  (`K:fox/FoxLegacyMigration.kt:13-20, 45`).

### 2.4 Read failures and key invalidation
| Failure | Classification | Action |
|---|---|---|
| file absent | — | `signed_out(none)` (or keep plain state if consistent) |
| bad magic/version/length, `AEADBadTagException` with alias present | deterministic | wipe vault + alias → `signed_out(vault_lost)` |
| alias absent, file present (app data restored, keystore reset, "clear credentials" in system settings) | deterministic | same |
| `KeyPermanentlyInvalidatedException`, `UnrecoverableKeyException` | deterministic (rare for non-auth keys; seen on some OEMs after lock-screen removal) | same |
| `KeyStoreException`/`ProviderException`/`IllegalBlockSizeException` from keystore daemon | transient | retry once after 200 ms; then fail the connect with `foxStartFailed` **without** wiping; surfaced as "Account storage busy" |
UI copy for `vault_lost`: "Your Fox sign-in could not be read on this device (security settings changed). Sign in again." No retry loop.
Changing the lock screen does **not** invalidate a key without user-auth binding on AOSP; the table still covers OEM deviations (device row V4).

### 2.5 Wipe on sign-out (order matters)
1. `FoxEngine`: `FoxStop` (clears core credential, `C:host.go:579`) then `FoxShutdown` (no credential stays in a warm `:fox`, M4-ENGINE §2.4).
2. Delete `vault.bin` (+ `.tmp`), then `KeyStore.deleteEntry(alias)` (crypto-shred: any surviving copy, e.g. in a FS snapshot, is useless).
3. Delete `account.json`; clear WebView cookies/storage (§3.6).
4. State `signed_out(user)`; Dart refreshes.
**No server-side revocation in M4**: core_api 2 exposes neither `DestroySession` (`CF:399`) nor OAuth token destroy. The FxA "connected
services" list will still show a Firefox-desktop-like entry. Copy: "Signed out on this device. To revoke access, remove it under your
Firefox Account's connected services." (Owner may want a core `FoxRevoke` later — U6.)

### 2.6 Non-secret mirror `noBackupFilesDir/fox/account/account.json`
`{"v":1,"state":"signed_in","email_masked":"m•••@g•••.com","quota":{"known":true,"unlimited":false,"limit_bytes":…,"remaining_bytes":…,
"reset_at_text":"…","as_of":1798300500},"last_error":{"code":"E_QUOTA","at":…}}` — written atomically; lets the UI render without
decrypting; never contains a token. If it disagrees with the vault (e.g. says signed_in but vault absent), the vault wins.

### 2.7 Backup / data-extraction rules
`noBackupFilesDir` is excluded from Auto Backup by the platform, and a restored blob would be undecryptable anyway (keystore keys are never
backed up → §2.4 path). Add explicit belt-and-braces excludes in **both** files (current content: `backup_rules.xml:9-14`,
`data_extraction_rules.xml:5-16`), for `<full-backup-content>`, `<cloud-backup>` and `<device-transfer>`:
```xml
<exclude domain="root" path="no_backup/fox" />          <!-- vault + account.json (device-transfer coverage of no_backup is UNKNOWN, U7) -->
<exclude domain="root" path="app_webview" />            <!-- sign-in WebView cookies, local storage, service workers -->
<exclude domain="sharedpref" path="WebViewChromiumPrefs.xml" />
```
WebView cache lives in `cacheDir` (never backed up). Test `BackupRulesFoxTest` parses both XMLs (JVM, §6.1).

### 2.8 Never logged
No token, session token, `TakeCredential` reply, START/REFRESH config JSON, cookie, full URL with query, WebChannel payload or email
reaches `Log.*`, the core log tail, `EngineLogLine`, crash breadcrumbs (`installCrashBreadcrumb`, `K:MainActivity.kt:293`) or a channel
reply. Concretely: `FoxVault.Record.toString()`/`FoxCredential.toString()` = `"[redacted]"`; exceptions are re-thrown as
`FoxVaultException(kind)` without the cause message; `FoxCoreService.kt:197` logs `t.javaClass.simpleName: $msg` — `msg` must be the
**request code**, never Bundle content (audit in A3). Grep tests in §6.1/§6.3.

## 3. FxA browser sign-in

### 3.1 Activity
* New `K:fox/FoxSignInActivity.kt`, plain `android.app.Activity` (no appcompat), main process, `exported="false"`,
  `excludeFromRecents="true"`, `FLAG_SECURE` on the window (no screenshots / recents thumbnail of the sign-in), launched by
  `MainActivity.startActivityForResult(…, REQUEST_FOX_SIGNIN)` from `aethone/fox.signIn` (pattern `K:MainActivity.kt:41-45, 774`).
  Result extras: only `{ok, state, email_masked, code}`. **The token never crosses the activity result or the Dart channel.**
* Dependency: `androidx.webkit:webkit` (A1). Required features, checked before opening the page:
  `WEB_MESSAGE_LISTENER` (bridge), `DOCUMENT_START_SCRIPT` (hook before page scripts; fallback `evaluateJavascript` in `onPageStarted`/
  `onPageFinished` as `D:ui/main/FoxBrowserLogin.kt:245-253`), `PROXY_OVERRIDE`. Missing bridge → "Update Android System WebView"
  (`D:…FoxBrowserLogin.kt:265`) and no sign-in. Missing `PROXY_OVERRIDE` → see §3.5 fallback.
* WebView settings (`D:…FoxBrowserLogin.kt:213-218`): JS on, DOM storage on, file/content access off, `MIXED_CONTENT_NEVER_ALLOW`,
  third-party cookies on (Google/Apple buttons), Safe Browsing default on. Autofill **allowed** (user's own password manager; the page is
  Mozilla's) — DicodePing disables it (`:216`); owner decision, low risk either way.
* URL `https://accounts.firefox.com/?context=fx_desktop_v3&service=sync&action=email` (`A:app/lib/ui/browser_signin.dart:60-69`);
  on re-auth add `&email=<typed or unknown>` only if the user typed it (we do not store the address).
* UA: Firefox for Android, e.g. `Mozilla/5.0 (Android 14; Mobile; rv:145.0) Gecko/145.0 Firefox/145.0`
  (`A:…browser_signin.dart:71-79`; D uses rv:158 `:217`). The page speaks WebChannel only to Firefox. Keep it in one constant; version drift
  is a maintenance item.
* **ToS / impersonation flag:** the page sees a Firefox UA and `context=fx_desktop_v3`, and the core exchanges the session with Firefox
  desktop's OAuth client id (`CF:25, 438-439`). This is the R:§D.12-1 / F-1 owner decision; nothing here mitigates it. Mozilla may block
  it at any time; the sign-in will then fail on the page or with `E_AUTH` at exchange.

### 3.2 Navigation and request restrictions (defence in depth, independent of the proxy)
* Main-frame: `shouldOverrideUrlLoading` returns true (block) unless https, port 443/default, no userinfo, host allowed
  (`D:…FoxBrowserLogin.kt:37-43, 244`). Blocked links of Mozilla info pages (privacy, terms) open in the **external** browser via
  `ACTION_VIEW` only on a user gesture, otherwise dropped.
* Sub-resources: `shouldInterceptRequest` returns an empty 403 for a non-allowed host (catches leaks when the proxy override is absent).
* `onRenderProcessGone` → drop the captured token, close the WebView, return `signed_out`/previous (`D:…:229-242`).
* Same host predicate as the proxy (single Kotlin `FoxSignInHosts.allowed(host)`, ported from `A:core/internal/signinproxy/signinproxy.go:47-88`:
  domains `firefox.com, mozilla.com, mozilla.org, mozilla.net` + the 15 listed Google/Apple hosts; IP literals refused).

### 3.3 WebChannel handler (`FxaWebChannel`, pure Kotlin, JVM-testable)
Bridge = `WebViewCompat.addWebMessageListener(view, "aethoneFox", setOf("https://accounts.firefox.com"))` + document-start script restricted to
the same origin (`D:…:219-226`). **No `addJavascriptInterface`** (it is exposed to every frame/origin). The script is Arman's hook
(`A:…browser_signin.dart:121-140`: listen to `WebChannelMessageToChrome` on window+document, reply by dispatching `WebChannelMessageToContent`)
plus a per-activity random nonce (`D:…:77, 135`). Accept a message only if: `isMainFrame`, `sourceOrigin` = `https://accounts.firefox.com`
exactly (port −1/443, no userinfo, `D:…:37`), nonce matches, payload ≤ 8 KiB (`D:…:133`), well-formed `{id, message:{command, messageId, data}}`.
Replies go through the listener's `JavaScriptReplyProxy`.

| Command | Action |
|---|---|
| `fxaccounts:fxa_status` | reply `{"signedInUser":null,"capabilities":{}}` (`A:…:167-171`) — never report a signed-in user |
| `fxaccounts:can_link_account` | reply `{"ok":true}` (`A:…:172-173`) |
| `fxaccounts:login` | capture `sessionToken` (fallback key `token`) iff `^[0-9a-f]{64}$` (`A:…:115, 188-196`); `email` (≤ 254, contains `@`); `verified` (bool). **Drop** `keyFetchToken`, `unwrapBKey`, `uid`, anything else. Same token again → only update `verified`; different token → replace (person signed in again, `A:…:185-187`) |
| `fxaccounts:oauth_login` | Arman treats it like `login` (`A:…:174`). Accept **only** if it carries a 64-hex `sessionToken`; a code/state OAuth grant (D's "grant", `D:…:159-161`) needs PKCE + a code exchange core_api 2 lacks → ignored, logged as kind only (U3) |
| `fxaccounts:logout` | forget captured token, back to `signing_in` |
| anything else (`loaded`, `change_password`, `delete`, `pair_*`, …) | ignore, no reply |

The captured token lives only in the activity's memory and is handed to `FoxAccount.exchange(token, emailForHash, emailMasked)` in-process.

### 3.4 Verification ("verifying") — MFA/CAPTCHA handled by Mozilla's page
Mozilla's page does password, email code, TOTP, unblock code, Fastly challenge and image CAPTCHA itself (`A:docs/BROWSER-SIGNIN.md:3-10, 18-19`;
R:34). The page sends `fxaccounts:login` **right after the password, before the code** (`A:…browser_signin.dart:102-106`), so:
1. `verified == true` in the login data → exchange now.
2. `verified == false` → `verifying(awaiting_confirmation)`, page stays open; the page re-sends `login` once confirmed (`A:…:185-186`) → step 1.
3. If no `verified:true` arrives but the page navigates to a post-sign-in path (UNKNOWN exact paths, e.g. `/connect_another_device`,
   `/signin_confirmed`, `/pair` — U2), or the user taps "I've finished", try one exchange; `E_AUTH` with the page open → back to awaiting
   (§1.3), at most 3 attempts, 10 s apart.
Recommended core follow-up (U1): a non-secret `FoxCheckSession(session_token)` (wraps `CF:359`) or a `last_error.detail = "unverified"` so
step 3 needs no guessing. The design works without it.

### 3.5 Sign-in proxy: where it runs
WebView traffic is restricted by a loopback HTTP CONNECT proxy set with `ProxyController.getInstance().setProxyOverride(ProxyConfig…
addProxyRule("http://127.0.0.1:<port>") — no `addDirect()`)` while the activity exists, cleared in `onDestroy` (`D:…:94, 111-115`;
Arman arm/disarm `A:…signinproxy.go:130-149`, dispose `A:…browser_signin.dart:239-247`). Note: the override is **process-wide** (every WebView
in the main process) — fine, AETHONE has no other WebView (§0.4).

| Criterion | (K) Kotlin proxy in main process (`K:fox/FoxSignInProxy.kt`) | (G) Arman `signinproxy` in the Go core via new entry points (`FoxSignInProxyOpen/Arm/Close`) |
|---|---|---|
| Availability | works with Fox disabled/held, no `:fox`, no core loaded | needs core packaged, `FoxFeature.enabled`, `:fox` bound during sign-in; `FoxWarmIdle`/retire (120 s) must be held off; `:fox` LOAD is refused while the feature flag is off (`K:fox/FoxCoreService.kt:140`) |
| Contract churn | none | core_api 3 (new exports, JNI, `FoxIpc` MSG 9+, manifest/lock, independent core release); `signinproxy` is **not vendored** in `C:third_party/arman/core/internal/` today |
| Security | memory-safe Kotlin, ~250 lines, CONNECT-only parser, same allow-list; runs in the process holding the vault (a parser bug there is closer to secrets) | memory-safe Go, already reviewed upstream (`A:…signinproxy.go:213-236`), isolated in `:fox` (crash isolation, no vault) |
| Network quality | system DNS (first-answer, possibly poisoned), direct dial | `controlplane.DialContext`: DoH + every address tried (`A:…signinproxy.go:1-9`) — better on filtered networks |
| Size | ~0 (JDK sockets) | small Go addition; but sign-in then costs ~50 MB PSS for `:fox` (M4-ENGINE §2 / `docs/fox-provider.md:456-465`) |
| Loopback exposure to other apps | same in both: armed-only, 443-only, allow-listed hosts, 30-min arm cap | same |

**Decision: (K) for M4**, with a pluggable `Dialer`: `DirectDialer` (resolve all addresses, try each with 10 s budget, IPv4/IPv6) and a later
`SocksDialer` that goes through the **active AETHONE engine's** loopback listener with the gate credentials when a non-Fox session is
connected (helps where Mozilla hosts are filtered; the app's own uid is outside the TUN, M4-ENGINE §1.6, so without it the sign-in is always
direct). Keep (G) as the documented alternative if device rows show DNS/IP filtering of FxA (U4). Proxy rules copied from Arman: CONNECT only
(else 405), `host:443` only, allow-listed host, armed, 15 s request read timeout, 30 s dial timeout, `Disarm` closes all tunnels
(`A:…signinproxy.go:37-45, 213-236`). Hardening option: require `Proxy-Authorization` with a per-arm random secret, answered in
`WebViewClient.onReceivedHttpAuthRequest` — whether Android WebView routes **proxy** 407 there is UNKNOWN (U5, instrumented row I6).
**No PROXY_OVERRIDE** (old WebView): proceed direct, relying on §3.2 interception; show nothing extra (behaviour equals a normal browser).

### 3.6 Hygiene
After a successful exchange **and** on cancel/sign-out: `CookieManager.removeAllCookies` + `flush`, `WebStorage.deleteAllData`,
`WebViewDatabase.clearHttpAuthUsernamePassword`, `view.clearCache(true)`, `loadUrl("about:blank")`, `destroy()` (`D:…:275-284`);
`clearProxyOverride`; proxy `close()`; captured token reference nulled. This also means the browser's FxA session cookie does not persist
(each sign-in is fresh; acceptable). Optional on API 28+: `WebView.setDataDirectorySuffix("foxsignin")` before the first WebView so the data
dir is dedicated — only safe because the main process has no other WebView; not required.

## 4. Token path to the core and rotation

### 4.1 IPC additions (A3; depends on S3/S4)
* `FoxIpc`: `MSG_REFRESH = 7` (key `request`, ≤ 8192 chars, JSON object with only `credential|renew|network_changed`), `MSG_TAKE_CREDENTIAL = 8`
  (no data). `isKnownRequest` → `MSG_LOAD..MSG_TAKE_CREDENTIAL`; `validate` (`K:fox/FoxLink.kt:172-193`) whitelists the api-2 START keys
  (`mode`, `guardian` with only the §3 sub-keys) — this is S3's job; the account layer needs `MAX_CONFIG_CHARS` raised to **8192**
  (`FoxLink.kt:158`; credential may be up to 4096 per `C:API:67`, the rest of the config ~600).
* `FoxNative`: declare `nativeRefresh(String)`, `nativeTakeCredential()` (exports exist, `C:cmd/libfoxcore/jni.c:66, 77`).
* `FoxCoreService` replies to TAKE with `KEY_JSON` = the credential JSON; same-uid Messenger only (`FoxLink.kt:173`); never logged.
* `FoxCoreClient`: per-call timeout for guardian START = `start_timeout_ms + 10 s` (default 15 s at `:277` is too short). Because `:fox` is
  one HandlerThread (`FoxCoreService.kt:76-77`), a STATUS sent during a 60 s START waits behind it — the client must not treat that as
  UNRESPONSIVE (S3/S4 risk, noted here because sign-in's exchange START triggers it first).

### 4.2 Sequences (all on the FoxEngine executor)
**Sign-in exchange, Fox not running:**
```
cfg = {listen_host:127.0.0.1, listen_port:0, socks_username:rand(16), socks_password:rand(32), mode:"guardian",
       guardian:{credential:{session_token:S}, start_timeout_ms:60000}}
r = START(cfg)                         # ok or E_QUOTA/E_REGION/E_UPSTREAM/E_AUTH
if r.credential_seq > 0:  t = TAKE()   # BEFORE any STOP: failed START keeps it (C:host.go:534-545)
   seal{kind:refresh, token:t.refresh_token, core_seq:t.seq, core_instance:I}; state signed_in(+quota from r.quota)
elif r.error_code == E_AUTH: §1.3 (awaiting or needs re-sign-in)
else (network, nothing held): seal{kind:session, token:S}; state pending_exchange
STOP()                                 # throwaway listener; clears core credential
S = null
```
If a Fox VPN session is running (re-auth after `E_AUTH`, `C:API:165-166`): `REFRESH{credential:{session_token:S}}` → Take → seal; tunnels stay.
If a START is in progress (walk connecting): the sign-in exchange waits on the executor (no parallel START; `C:host.go:467-469` would give `E_STATE`).

**Connect (walk 2F):** `FoxEngine.start` reads the vault → START `{refresh_token}` (or `{session_token}` if `pending_exchange`) with gate creds on 1824 (`FoxPorts.FOX_SOCKS`).
`baseline = reply.credential_seq` (the seq of the token we sent, or of the exchange); if `kind == session` → Take → reseal as refresh.

### 4.3 Rotation persistence
FxA may rotate the refresh token during the core's own renewal loop (`C:API:118, 135-137`); the core then holds a new token with `seq > baseline`.
* **Native watcher** in `FoxEngine` (not Dart: the Dart ticker is throttled/absent in the background, M4-ENGINE §2.4): while `RUNNING`, STATUS every
  60 s (plus on every Dart `foxStatus` tick); if `credential_seq > baseline` → TAKE → seal (atomic) → `baseline = seq`.
* **Before every STOP/SHUTDOWN** except sign-out: STATUS → if rotated → TAKE → seal → then STOP. Same before `FoxWarmIdle` retire.
* `:fox` crash between rotation and Take loses the rotated token; the next START uses the previous one. Whether FxA invalidates the old token on
  rotation is UNKNOWN (U8); if it does, the result is `needs_reauth` — acceptable and visible, never silent.
* After a main-process restart with a still-alive `:fox` (instance nonce equal to the vault's `core_instance`), compare seq to `core_seq`
  and Take if higher; otherwise the persisted seq is meaningless and ignored (§0.2-2).
* Seal failure (disk full, keystore transient): keep the running session, retry at the next watcher tick, surface `last_error = vault_write`
  in `account.json`; never drop the old blob first.

## 5. Dart / UI surface

### 5.1 Channel `aethone/fox` (registered beside Shield/Update, `K:MainActivity.kt:302-309`; all off the main thread, replies on UI thread)
| Method | Reply |
|---|---|
| `account` | `{state, reason?, phase?, emailMasked?, quota?{known,unlimited,limitBytes,remainingBytes,resetAtText,asOf}, lastError?{code,at}}` from `account.json` (no decrypt) |
| `signIn` | resolves when the activity returns: `{ok, state, emailMasked?, code?}`; `code` ∈ `cancelled, webviewOutdated, rendererGone, exchangeAuth, exchangeNetwork, quota, region, busy` |
| `retryExchange` | only in `pending_exchange` (runs §4.2 with the sealed session token) |
| `signOut` | `null` after §2.5 |
Push: `EngineBridge.invoke("onFoxAccount", {state, …})` (`K:EngineBridge.kt:26-28`) on every transition (rotation does not push — not user-visible).

### 5.2 Dart model `L:connection/fox/fox_account.dart`
`sealed class FoxAccountState`: `SignedOut(reason)`, `SigningIn`, `Verifying(phase)`, `SignedIn(emailMasked, FoxQuota?)`, `PendingExchange(emailMasked)`,
`NeedsReauth(reason, emailMasked)`. `FoxQuota` = values exactly as the core reported + `asOf`; **never estimated**. Quota also updates from
`EngineFoxStatus` while connected (M4-ENGINE §2.4). Strict parse: unknown state string → `SignedOut(none)` + debug assert.

### 5.3 Fox settings page — account card (in `fox_page.dart`, M4-ENGINE §1.2; only when `FoxGate.visible`)
| State | Shows | Actions |
|---|---|---|
| SignedOut | "Use your own Firefox Account. AETHONE is not made by Mozilla; it signs in the way Firefox does, which Mozilla may stop at any time." | **Sign in with Firefox Account** |
| SignedOut(vault_lost) | + "Your sign-in could not be read on this device. Sign in again." | Sign in |
| SigningIn / Verifying | spinner; awaiting: "Finish the verification on Mozilla's page"; exchanging: "Confirming with Mozilla…" | (activity foreground) |
| SignedIn | masked email; quota bar `remaining / limit` (`unlimited` → "No monthly limit reported"; `known:false` → "Allowance shown after first connect"); "Resets <resetAtText>" + "as of <local time>"; flags quota_exhausted/region_blocked as caption | **Sign out** (confirm: "Fox disconnects and the account is removed from this device. To revoke access fully, use Firefox Account › Connected services.") |
| PendingExchange | "Signed in; finishing setup when the network is available" | Retry now, Sign out |
| NeedsReauth | warning: "Firefox Account sign-in expired or was revoked" | **Sign in again**, Sign out |
Home failure hint `foxAuth` (M4-ENGINE §1.2/§2.3) deep-links to `signIn`; `foxNoAccount` deep-links to the Fox page.
Strings in `L:l10n/app_strings.dart` for fa/en/ru/zh/tk. `resetAtText` is shown **verbatim**: the core's format is human text with its own
offset (`C:API:97`), so the app does not re-parse it until the core adds a machine field (U9). Bytes formatted with the existing data-usage formatter.

## 6. Test plan (no real Mozilla account anywhere until the owner approves)

### 6.1 JVM (`KT:` = `android/app/src/test/kotlin/com/chakcaad/aethone/`, junit + robolectric already present)
Design for testability: `FoxVault(dir, cipher: VaultCipher, clock)`; `VaultCipher` = `KeystoreCipher` (prod) | `FakeAesGcmCipher` (JCE AES-GCM with
an in-memory key — runs on the JVM; Robolectric has no AndroidKeyStore provider) with switches to throw `KeyPermanentlyInvalidated`/`ProviderException`/
alias-missing. `FoxAccount(vault, engine: FoxCorePort, store)` with a fake `FoxCorePort` scripting START/REFRESH/STATUS/TAKE/STOP replies.
* `FoxVaultTest`: `roundtrip_refresh`, `roundtrip_session_kind`, `header_layout_is_AFV1_v1_gen1_iv12`, `aad_binds_header` (flip byte 5 → unreadable),
  `tamper_ciphertext_detected`, `truncated_file_unreadable`, `unknown_plaintext_v_unreadable`, `leftover_tmp_ignored_and_deleted`,
  `crash_between_write_and_rename_keeps_old` (fault-injecting FS), `invalidated_key_wipes_and_reports_vault_lost`, `alias_missing_wipes`,
  `transient_provider_error_retries_once_never_wipes`, `wipe_deletes_file_tmp_and_alias`, `plaintext_zeroed_after_read` (spy buffer),
  `toString_and_exceptions_redacted`, `no_full_email_in_vault_or_account_json`.
* `FoxAccountStateTest` (pure transitions §1.3): every row of the table, plus `e_quota_on_exchange_still_takes_and_signs_in`,
  `take_called_before_stop_on_failed_start`, `e_auth_with_page_open_returns_to_awaiting_max3`, `network_failure_seals_session_pending`,
  `running_session_reauth_uses_refresh_not_start`, `signin_waits_for_inflight_start`, `rotation_seq_increase_takes_and_reseals`,
  `seq_from_other_core_instance_ignored`, `stop_takes_rotated_token_first`, `signout_order_stop_shutdown_wipe`, `seal_failure_keeps_session_and_old_blob`,
  `needs_reauth_blocks_connect_without_core_call`.
* `FxaWebChannelTest`: `answers_fxa_status_signed_out`, `answers_can_link_ok`, `login_captures_64hex_only`, `login_rejects_uppercase_or_short_token`,
  `drops_keyFetchToken_and_unwrapBKey`, `same_token_updates_verified_only`, `new_token_replaces`, `oauth_login_without_session_token_ignored`,
  `logout_forgets`, `rejects_foreign_origin_subframe_bad_nonce_oversize`, `reply_json_is_escaped` (injection: `id` containing `</script>"`).
* `FoxSignInHostsTest`: allow-list parity with Arman's list (fixture copied from `A:…signinproxy.go:49-70`), suffix rules (`evilfirefox.com` refused,
  `x.firefox.com.` accepted), IP literals refused, punycode/uppercase normalised.
* `FoxSignInProxyTest` (local sockets, fake dialer): `connect_allowed_443_tunnels`, `non_connect_405`, `port_80_403`, `foreign_host_403`,
  `disarmed_403`, `arm_expires_after_30min` (fake clock), `disarm_closes_tunnels`, `slow_request_times_out`, `binds_127_0_0_1_only`.
* `FoxIpcCredentialTest`: `refresh_request_whitelist`, `take_has_no_data`, `config_8192_limit`, `take_reply_never_in_log_line` (captures `Log` via robolectric `ShadowLog`).
* `BackupRulesFoxTest`: both XMLs exclude `no_backup/fox`, `app_webview`, `WebViewChromiumPrefs.xml` in every section; Shield excludes unchanged.
* Dart (`T:`): `fox_account_parse_test`, `fox_account_card_test` (each state renders its copy/buttons; quota `known:false`/`unlimited`; resetAtText verbatim),
  `fox_walk_needs_reauth_fails_fast_test` (no `foxStart` call), `fox_signout_confirm_test`.

### 6.2 Instrumented (`androidTest`, new deps: `androidx.test:runner`, `androidx.test.ext:junit`, `androidx.test:core`; emulator in CI)
* I1 `KeystoreCipherTest`: real AndroidKeyStore roundtrip; key is non-exportable (`getEncoded()==null`); `KeyInfo.isInsideSecureHardware` logged only.
* I2 vault survives process kill (`am kill`) and is read back; delete alias → `vault_lost`.
* I3 `FoxSignInActivity` with a **debug-only test page**: `WebViewAssetLoader` serves a fake FxA page whose script emits WebChannel messages; the trusted
  origin is injected via a `BuildConfig` field that exists only in the `androidTest`/debug variant (release keeps the hard-coded `https://accounts.firefox.com`).
  Asserts fxa_status/can_link replies, capture → fake exchange, nonce/origin rejection, `FLAG_SECURE` set.
* I4 `ProxyController` override applied (local proxy sees a CONNECT for the test host) and **cleared** after `onDestroy`.
* I5 cookies/storage empty after success and after cancel.
* I6 proxy `407` → does `onReceivedHttpAuthRequest` fire? (decides the hardening option, U5).
* I7 WebView without `WEB_MESSAGE_LISTENER` (old emulator image) → `webviewOutdated`, no page load.

### 6.3 Device rows (append to `scripts/device-test/fox-bundled-acceptance.sh`; none run yet)
Allowed **without** an account: V1 sign-in page loads through the Kotlin proxy (proxy log shows only allow-listed hosts; nothing typed);
V2 from another app/adb `curl -x 127.0.0.1:<port>` to `example.com:443` → 403, to `accounts.firefox.com:443` while not armed → 403;
V3 reboot → `account.json` state preserved, vault absent → SignedOut; V4 change/remove the lock screen with a **synthetic** vault (test token
`0123…` sealed by a debug command) → still readable or cleanly `vault_lost` (OEM matrix: Pixel, Samsung, Xiaomi); V5 `adb backup`/`bmgr backupnow`
+ restore on a second device → no `no_backup/fox`, no `app_webview` in the archive; V6 logcat grep for the synthetic token, `sessionToken`,
`refresh_token`, `@` during all rows → zero hits; V7 sign-in activity in recents shows a blank thumbnail.
**Blocked until owner approval (real account):** R1 password + email-code sign-in; R2 TOTP; R3 Google- and Apple-created accounts; R4 CAPTCHA/unblock;
R5 exchange → `credential_seq` → vault → connect; R6 forced rotation persisted across STOP; R7 revoked token → `needs_reauth` → re-sign-in while
connected (REFRESH, tunnels kept); R8 sign-out → FxA connected-services entry still present (documents U6); R9 `verified:false → true` message order (U2).

## 7. Ordered implementation sub-slices

| # | Slice | Depends on | Files | Tests | Risk |
|---|---|---|---|---|---|
| A1 | Gradle: `androidx.webkit:webkit` (pin a current 1.x; version UNKNOWN), `androidTest` deps | — | `build.gradle.kts:169-178` | build only | compileSdk floor of the chosen webkit version vs `flutter.compileSdkVersion` (U10) |
| A2 | `FoxVault` + `VaultCipher` + `account.json` + backup XML | — | `fox/FoxVault.kt`, `fox/FoxAccountStore.kt`, `res/xml/*` | §6.1 vault, backup; I1-I2 | OEM keystore quirks (V4) |
| A3 | IPC: `MSG_REFRESH`/`MSG_TAKE_CREDENTIAL`, `FoxNative` decls, `MAX_CONFIG_CHARS=8192`, START timeout, log audit `FoxCoreService.kt:197` | S3 | `FoxLink.kt`, `FoxNative.kt`, `FoxCoreService.kt`, `FoxCoreClient.kt` | `FoxIpcCredentialTest` | serial `:fox` thread during 60 s START |
| A4 | `FoxAccount` state machine + exchange/rotation logic against `FoxCorePort` | A2, A3, S4 | `fox/FoxAccount.kt`, `FoxEngine.kt` (watcher, take-before-stop) | `FoxAccountStateTest` | rotation race on `:fox` crash (U8) |
| A5 | `FoxSignInHosts` + `FoxSignInProxy` (direct dialer) | — | `fox/FoxSignInHosts.kt`, `fox/FoxSignInProxy.kt` | proxy/host tests; V2 | loopback exposure while armed (accepted, 30-min cap) |
| A6 | `FxaWebChannel` + `FoxSignInActivity` (+ manifest entry) | A1, A4, A5 | `fox/FxaWebChannel.kt`, `fox/FoxSignInActivity.kt`, `AndroidManifest.xml` | WebChannel tests; I3-I7; V1, V7 | WebView versions; ToS (F-1) |
| A7 | Channel `aethone/fox` account methods + `onFoxAccount` push; walk preconditions §1.4 | A4, A6, M4-ENGINE S7 | `MainActivity.kt`, `EngineBridge` use, Dart `fox_account.dart`, adapter | Dart parse/walk tests | — |
| A8 | Account card UI + l10n + hints | A7, M4-ENGINE S8 | `fox_page.dart`, `app_strings.dart`, `home_screen.dart` | widget tests, goldens fa/en | copy/legal review |
| A9 | Real-account rows R1-R9 | **owner approval**, A1-A8 | — | device | account bans; Mozilla blocking |
Optional later: A10 `SocksDialer` via active engine; A11 core-side `FoxCheckSession`/`FoxRevoke`/machine `reset_at` (core_api 2.x); A12 core-hosted sign-in proxy (G) if U4 bites.
Top risks: (1) ToS/impersonation, owner gate F-1. (2) Ambiguous `E_AUTH` during verification (§0.2-1) → mis-signalled errors until U1/U2 settle.
(3) Lost rotation on `:fox` crash (U8). (4) No server-side revoke on sign-out (U6) — users must be told. (5) Gate username 7 bytes breaks every guardian
START (§0.2-4, outside this layer). (6) Filtered networks: direct sign-in may fail where FxA is blocked (U4).

## 8. UNKNOWN register
| # | Unknown | Resolves in |
|---|---|---|
| U1 | Core exposes no session-verified check; `E_AUTH` from an unverified exchange is indistinguishable from a bad token | core 2.x follow-up / R9 |
| U2 | Exact `fxaccounts:login` field `verified` and re-send behaviour, post-confirmation URL paths of `fx_desktop_v3` | R1, R2, R9 |
| U3 | Whether `fx_desktop_v3` ever sends `oauth_login` (code grant) instead of `login` | R1, R3 |
| U4 | FxA/Google/Apple host reachability and DNS poisoning on the target networks (Kotlin direct vs. Go controlplane dialing) | V1 on target networks |
| U5 | WebView routes proxy 407 to `onReceivedHttpAuthRequest` | I6 |
| U6 | Server-side revocation of the session/refresh token on sign-out (needs a core call) | owner + core |
| U7 | Whether Android 12+ device-transfer already skips `no_backup/` (explicit exclude added regardless) | V5 |
| U8 | Whether FxA invalidates the previous refresh token on rotation for this client | R6 |
| U9 | Machine-readable `quota.reset_at`/`pass.expires_at` from the core (today human text) | core 2.x |
| U10 | `androidx.webkit` version and its compileSdk requirement vs Flutter's compileSdk | A1 |
| U11 | Keystore behaviour of non-auth AES keys after lock-screen removal on specific OEMs | V4 |
| U12 | Mozilla's tolerance of the Firefox UA/client id over time (ToS, blocking) | owner F-1 |
