# M4 A1 — Fox vault foundation (implemented)

Status: **implemented as isolated new files, not wired into the app.** Branch `fox-a1-vault` from `fox-m4-api2` @ `db638e12`. Date 2026-12-26.
Supersedes `M4-ACCOUNT-VAULT-FXA.md` §1.2–1.3, §2.2–2.5 and §4.3 where they differ (§6 below lists every difference).
Nothing outside `fox/vault/` (main + test) and this file was touched: no Gradle, manifest, workflow, `AethoneVpnService` or existing Fox file.

## 1. Files

| File (`android/app/src/main/kotlin/com/chakcaad/aethone/fox/vault/`) | What |
|---|---|
| `CredentialCipher.kt` | AEAD interface + `CipherFailure(kind)` (AUTH_FAILED, KEY_INVALIDATED, KEY_MISSING, TRANSIENT). No message ever carries data. |
| `AndroidKeystoreCredentialCipher.kt` | Production cipher: AndroidKeyStore AES-256-GCM, non-extractable, randomized encryption (keystore picks the 12-byte IV), no user-auth binding, key created only when the vault allows it. Compile-checked against android-36 `android.jar`; runs only on a device. |
| `VaultRecordFormat.kt` | Versioned binary record format, `StoredCredential` (redacted), `VaultRecord`, strict decoder. |
| `FoxVault.kt` | The store: atomic writes, pending/committed rotation, deterministic startup recovery, generation floor, single-writer lock, `RecoveryRequired` (never a silent reset). |
| `AndroidVaultIo.kt` | `noBackupFilesDir/fox/vault`, directory fsync through `android.system.Os` (API 21; `java.nio.file` would need API 26, minSdk is 24), `open(context)`. |
| `FoxCredentialRotation.kt` | Rotation protocol over `FoxCredentialPort` (= `FoxCoreClient.takeCredential`), using the existing `FoxCoreStatus`/`FoxTakenCredential` parsers. |
| `FoxAccountState.kt` | 7-state account machine, events, effects, `FoxAccountSignals` (E_AUTH → needs-check only). |

Tests (`android/app/src/test/kotlin/com/chakcaad/aethone/fox/vault/`): `VaultTestSupport.kt` (JCE AES-GCM `FakeCredentialCipher` with failure switches, `CountingDirSync`, synthetic `TEST-…` tokens), `FoxVaultTest` (31), `FoxCredentialRotationTest` (8), `FoxAccountStateTest` (16).

## 2. Record format and files

Directory `noBackupFilesDir/fox/vault/`:

| File | Content |
|---|---|
| `credential.vault` | committed record (type 1) |
| `credential.pending` | pending record (type 2), only during a rotation |
| `generation.floor` | plain decimal, highest generation ever committed here; kept across `wipe()` |
| `vault.lock` | exclusive `FileLock` (single writer, also across processes) |
| `*.tmp` | in-flight writes; deleted **unread** on open |

Record (big-endian):
```
 0  4  magic "AFV1"        5 1 record type (1 committed, 2 pending)   7 1 iv length = 12
 4  1  format version = 1  6 1 key id (cipher slot)                   8 8 generation (>= 1)
16 12  IV   28 4 ciphertext length n   32 n  AES-256-GCM ciphertext || 128-bit tag
AAD = bytes[0..16) || "com.chakcaad.aethone/fox-vault/v1"
plaintext = pv(1)=1 | kind(1: refresh|session) | generation(8, must equal header) | coreSeq(8) | coreInstance(8) | savedAtMs(8) | len(2) | token
```
* AAD binds **version + record type + key id + generation** (+ purpose string): a header edit, a generation swap, or a pending record relabelled as committed fails (tag or type check).
* Strict decode: exact lengths, known codes, `FoxConfigRules.validToken`, ≤ 16 KiB. Unknown version / key id → `UNSUPPORTED_FORMAT`, structure → `CORRUPT`, tag → `AUTHENTICATION_FAILED` (wrong key and tamper are indistinguishable in GCM, by design).
* Decrypted plaintext and file buffers are zeroed after use; the token itself is a JVM `String` (cannot be wiped — same caveat as `FoxGuardian.kt`).

## 3. Crash safety, recovery, concurrency

Every file: write `x.tmp` → flush → `fd.sync()` → `rename(2)` → fsync(dir). Rotation/store = `beginRotation` (PENDING gen+1, durable) → `commit` (re-seal as COMMITTED same gen, durable) → floor → delete PENDING → fsync(dir).

Startup recovery (`FoxVault.open`/`reload`, deterministic, tested at every crash point):

| Found | Result |
|---|---|
| any `*.tmp` | deleted, never read |
| keystore transient error on any read | `Unavailable`, **nothing changed**; `reload()`/`read()` retries |
| committed or pending fails tag / structure / key | `RecoveryRequired(reason)`, **files and key kept** |
| committed gen < floor | `RecoveryRequired(ROLLBACK)` (an old file was put back) |
| pending gen ≤ committed gen | commit finished, delete did not → pending deleted |
| pending gen = max(committed, floor)+1 | roll forward (commit it) |
| pending gen anything else | `RecoveryRequired(GENERATION_GAP)` |

`RecoveryRequired` refuses all writes. The only exit is `wipe()` — called on sign-out or after the user confirms "sign in again". `wipe()` deletes records, destroys the key (crypto-shred) and **keeps the floor**, so generations stay monotonic across sign-outs. `seal` may create a key only while the vault is `Empty` with no committed file; a vanished key while `Ready` is `KEY_MISSING`, never a fresh key.

Concurrency: one monitor around every public method (thread-safe; `store` = begin+commit atomically); `PendingTicket`s are epoch-bound (a ticket from before another write/reload/wipe → `STALE_TICKET`); `FileLock` on `vault.lock` makes a second instance (same or other process) fail with `VaultBusyException`.

## 4. Generation vs. core `credential_seq`, and what is (not) guaranteed

Core facts: `credential_seq` lives in `:fox` memory, restarts at 0 with `:fox`, increments only when the core's refresh token changes; `TAKE_CREDENTIAL` → `{seq, refresh_token}`, idempotent, **no ack**.

Design: the vault's **generation** is the only durable order (persisted inside the AAD-bound header and plaintext, independent of seq). Seq is a *hint*, compared only within one `:fox` instance (`coreInstance` = `FoxIpc.KEY_INSTANCE`). Whether to write is decided by a constant-time compare of the taken token with the committed one, so a seq reset, a new instance or a repeated take never burns a generation and never misses a change.

`FoxCredentialRotation`:
* `onStatus(status, instance)` — after every START/REFRESH/STATUS reply: seq > 0 and (new instance or seq ≠ baseline) → TAKE → token differs → PENDING(gen+1) → COMMITTED(gen+1).
* `beforeStop(instance)` — before every STOP/SHUTDOWN/warm-idle retire of a guardian session: **always** TAKE (STOP destroys the core's copy), then the same persist step.
* Outcomes: `Unchanged`, `Persisted(gen)`, `NothingHeld` (E_STATE), `TakeFailed(code)`, `VaultFailed(reason)` (token NOT persisted).

### 4.1 Guaranteed
* G1 A record on disk is always a complete old or complete new version (atomic rename + fsync file + fsync dir).
* G2 Once `beginRotation` returned, the taken token survives an app crash: restart rolls it forward (tests `interruptedWrite_atEveryPoint…`, `crashAfterPendingWritten_rollsForwardToTheTakenToken`).
* G3 Generations are strictly monotonic per directory, across restarts and sign-outs (floor), and never depend on `:fox` lifetime.
* G4 Tamper/corruption/wrong key/lost key are detected and surface as `RecoveryRequired`; nothing is wiped or re-keyed without an explicit call.
* G5 A token the app took is never dropped by a STOP the app issues **if** the caller honours `beforeStop` and does not STOP on `VaultFailed` (§4.3).

### 4.2 NOT guaranteed (inherent without a core ack)
* N1 **Rotated-but-not-taken window.** The core rotates inside its renewal loop; the app learns of it only at the next STATUS poll (A4 plans 60 s) or before STOP. If `:fox` dies (crash, LMK, OS kill) in that window, the new token is gone; the vault still holds the previous one. If FxA invalidated the previous token on rotation (UNKNOWN U8), the next START fails `E_AUTH` → *needs-check* → a verified FxA result → `expired`/`revoked` → user signs in again. Visible, never silent, but a re-login.
* N2 **Taken-but-not-durable window.** Between TAKE returning and the PENDING rename+fsync, an app-process crash loses the token in memory. It is recoverable only if `:fox` is still alive and still holds it (next `onStatus` with a fresh baseline takes it again); otherwise as N1.
* N3 **Take→STOP race.** The core's renewal loop is concurrent with the request thread; a rotation between `beforeStop`'s TAKE and the STOP is lost (as N1). Window is milliseconds.
* N4 **Rollback by someone with app-uid file access** who also rewrites `generation.floor` is not detectable (the floor is not authenticated; Keystore offers no monotonic counter). Such an attacker already owns the app sandbox.
* N5 Device-level durability (fsync honoured by the storage stack) is assumed, not tested; JVM tests check the ordering of steps, not the disk.

### 4.3 Caller rules (for A4)
Run everything on the FoxEngine executor; feed every reply to `onStatus`; call `beforeStop` before every STOP/SHUTDOWN/retire; on `VaultFailed(UNAVAILABLE|IO)` **do not STOP** an automatic retire (retry at the next tick); for a user-initiated stop, stop anyway and record the risk (N1). On `VaultFailed(RECOVERY_REQUIRED)` emit `FoxAccountEvent.VaultRecovery`.

### 4.4 Recommendations to the core team (none needed for A1 to work; each shrinks N1–N3)
* **C1 Ack op** `FoxAckCredential(seq)`: the core marks the credential "unacked" after a rotation and reports `credential_unacked:true` in STATUS; STOP/SHUTDOWN of an unacked credential returns it in the STOP reply (or refuses without `force`). Closes N3 and the STOP half of N1/N2.
* **C2 Keep the previous token until ack** (do not discard on rotation in the core's own state) and expose it via TAKE `{seq, refresh_token, previous_refresh_token?}` until acked — only useful if FxA keeps the old token valid (U8).
* **C3 Rotation push**: `:fox` sends a secret-free "credential_seq changed" Messenger message to the main process when it rotates, so the app takes within milliseconds instead of a 60 s poll. Shrinks N1 to near zero.
* **C4 TAKE reply carries the instance nonce** so seq and instance come from one atomic reply (today the app pairs TAKE with a separate PING/bind nonce).
* **C5** Atomic `FoxTakeAndStop` (equivalent to C1's STOP reply) if C1 is too large.

## 5. Account state machine

States (wire names): `unauthenticated`, `login_in_progress(exchanging, returnTo, pendingCheck?)`, `verification_pending(returnTo)`, `authenticated(generation, pendingCheck?)`, `expired`, `revoked`, `recovery_required(reason)`.

| From | Event (explicit signal) | To |
|---|---|---|
| unauthenticated | `RestoredFromVault(Ready refresh)` (startup only) | authenticated(gen) |
| unauthenticated | `RestoredFromVault(RecoveryRequired)` | recovery_required |
| unauthenticated / expired / revoked | `LoginStarted` | login_in_progress(browsing, returnTo = that state) |
| login_in_progress | `SessionCaptured(verified=false)` | verification_pending |
| login_in_progress | `SessionCaptured(true)` / `SessionVerified` | login_in_progress(exchanging) |
| verification_pending | `SessionCaptured(true)` / `SessionVerified` | login_in_progress(exchanging) |
| login_in_progress(exchanging, no check out) | `CredentialStored(gen)` (vault committed) | authenticated(gen) |
| login_in_progress(exchanging) | `ExchangeFailed` (network etc.) | login_in_progress(browsing) |
| login_in_progress / verification_pending | `LoginCancelled` | returnTo |
| authenticated | `CredentialStored(gen' > gen)` (rotation) | authenticated(gen') |
| authenticated / login_in_progress(exchanging) | `CoreAuthError` (= E_AUTH) | same state + `pendingCheck=id`, effect `CheckWithFxa(id)` |
| … with pendingCheck=id | `FxaCheckResult(id, VALID)` | check cleared |
| … | `FxaCheckResult(id, INCONCLUSIVE)` | check cleared (exchange: back to browsing) |
| … | `FxaCheckResult(id, EXPIRED / REVOKED)` | expired / revoked |
| login_in_progress(exchanging) | `FxaCheckResult(id, SESSION_UNVERIFIED)` | verification_pending |
| any | `VaultRecovery(reason)` | recovery_required |
| recovery_required | `RecoveryAcknowledged` (after `wipe()`) | unauthenticated |
| any but recovery_required | `SignedOut` (after `wipe()`) | unauthenticated |

Forbidden (refused, state unchanged, tested): `CredentialStored` from unauthenticated / browsing / verification_pending / expired / revoked or while a check is out; non-newer generation; `LoginStarted` while authenticated or logging in; any event but `RecoveryAcknowledged`/`VaultRecovery`/`CoreAuthError`(no-op) in recovery_required; a check result whose id was not requested; `SESSION_UNVERIFIED` for an authenticated refresh token.
**E_AUTH never maps to `verification_pending` or `revoked` directly** — `FoxAccountSignals.fromCoreErrorCode` maps only `E_AUTH`, to `CoreAuthError`; E_QUOTA/E_REGION/E_UPSTREAM/E_CONFIG/E_STATE/E_IPC map to nothing. In states with nothing to check, E_AUTH is a no-op.

## 6. Decisions vs. `M4-ACCOUNT-VAULT-FXA.md` (critical review)

| Old doc | A1 | Why |
|---|---|---|
| §2.4: deterministic decrypt failure / invalidated key → **wipe vault + alias → signed_out(vault_lost)** | `RecoveryRequired`, files + key kept, exit only by explicit `wipe()` | Brief: never silent reset; keeps evidence, avoids destroying data on a misclassified error |
| §2.2 header = magic, version, key gen, iv len; AAD = header ‖ purpose | + record type + generation in the AAD-bound header, ciphertext length field | Pending must never be replayable as committed; generation swap must fail the tag |
| §2.2 JSON plaintext with `gen` "for diagnostics" | strict binary plaintext; `gen` = durable order + rollback floor | Generation is the app-side source of truth, seq is not durable |
| §2.3 single `vault.bin` + `.tmp` | committed + pending files, floor, lock | Two-phase rotation with deterministic roll-forward |
| §4.3 Take when `seq > baseline`; skip Take via persisted `core_seq`/`core_instance` | seq/instance only a hint; **token compare decides**; `beforeStop` always takes | Seq resets with `:fox`; the old rule is correct only if every path keeps the per-instance baseline right (a stale baseline compared with a new instance's lower seq misses a rotation — test `newCoreInstance_seqRestart…`). Comparing tokens makes the write decision independent of baseline bookkeeping, and avoids burning generations on repeated takes |
| §1.2 states signed_out / signing_in / verifying / signed_in / pending_exchange / needs_reauth | brief's 7 states | `expired`/`revoked` only from a verified FxA result |
| §1.3 E_AUTH → `needs_reauth`; E_AUTH with page open → `verifying(awaiting)` | E_AUTH → needs-check only | The old doc itself (§0.2-1) shows E_AUTH is ambiguous (unverified vs. bad token); mapping it to a verdict contradicts that |
| §1.2 `pending_exchange` persisted state | not a state; the vault can hold `kind=session`; restore of a session record stays `unauthenticated` | Exchange policy is A4's; the machine must not claim an account from an unexchanged session |
| §2.2 email HMAC + salt in the vault, masked email in `account.json` | no email at all in A1 | Not needed by the vault; `account.json` is A4/A7 |
| §2.4 transient keystore: retry once after 200 ms | `Unavailable`, retry policy left to caller | No sleeping inside a monitor |
| §2.5 sign-out order | unchanged; `wipe()` = step 2 (+ keeps floor) | — |

Things in the old doc I could not verify here and left as they were: U1–U12 (notably **U8**, whether FxA invalidates the previous refresh token on rotation, which decides how bad N1 is).

## 7. Test evidence

Local run, same pattern as `scripts/fox-jvm-tests.sh` (Kotlin 2.4.0 `-no-jdk` against android-36 `android.jar`, JDK 17 Temurin aarch64, JUnit 4.13.2): all Fox main sources + `fox/vault` compile; **55 tests, 0 failures** (`FoxVaultTest` 31, `FoxCredentialRotationTest` 8, `FoxAccountStateTest` 16).
Mutation check: removing the header from the AAD makes `tamper_aad_generation` and `aadBinding_atFormatLevel_headerMismatchFailsTag` fail (reverted).
Covered: round trip (refresh/session), header layout, token never in clear on disk, unique random IVs, wrong key, tamper of ciphertext/tag/IV/generation/record type/version/key id/magic, pending-as-committed, truncated/garbage/empty/oversized/trailing-byte, atomic replace + dir fsync, crash at all 6 write points (+ first store), leftover tmp files, stale pending, generation gap, corrupt pending, generation across restart independent of seq, rollback, wipe keeps floor + shreds key, key invalidated / missing / vanished at seal (never re-keyed), transient read and seal errors, stale tickets, single writer, 8×25 concurrent writers, redaction; rotation (first seq, seq change, new instance with lower seq, beforeStop, take failures, vault in recovery, crash after pending, session→refresh); every state-machine row and forbidden transition above.
**Not run:** `AndroidKeystoreCredentialCipher` and `AndroidVaultIo` (need a device/emulator; Robolectric has no AndroidKeyStore). CI's `testDebugUnitTest --tests 'com.chakcaad.aethone.fox.*'` (`android-debug.yml:387`) picks up the `fox.vault` package automatically.

## 8. Requests for the coordinator (I did not touch these files)

1. `scripts/fox-jvm-tests.sh`: add `$A/main/kotlin/com/chakcaad/aethone/fox/vault/*.kt` to `MAIN` and `$A/test/kotlin/com/chakcaad/aethone/fox/vault/*.kt` to the test compile (today's globs are `fox/*.kt` only, so the no-Gradle runner skips the vault; Gradle CI already includes it).
2. `res/xml/backup_rules.xml` + `data_extraction_rules.xml`: belt-and-braces `<exclude domain="root" path="no_backup/fox" />` in full-backup, cloud-backup and device-transfer (old doc §2.7). Not required for correctness (no_backup + non-exportable key).
3. `build.gradle.kts`: **no new dependency needed for A1.** For the instrumented row I1 (real Keystore round trip, `getEncoded()==null`, alias deletion → `KEY_MISSING`): `androidTestImplementation("androidx.test:runner")`, `androidx.test.ext:junit`, `androidx.test:core` (versions to pin by the coordinator) + an emulator job.
4. A4 wiring (`FoxEngine`/`FoxAccount`, owned elsewhere): open the vault once via `AndroidVaultIo.open(context)` in the main process; pass the `:fox` instance nonce (`FoxIpc.KEY_INSTANCE`) to `FoxCredentialRotation`; follow §4.3; persist `expired`/`revoked` (A1's machine is in-memory: after a restart they come back as `authenticated` from the vault until the next E_AUTH re-checks — acceptable, but A4 should persist them in `account.json`).
5. An FxA check path for `CheckWithFxa`: today core_api 2 has no non-secret session/token check (old doc U1). Until a core op exists, A4 can only issue `INCONCLUSIVE` or use a REFRESH/`renew` result; please route core recommendation C1–C5 (§4.4) and U1 to the core team.
6. Lint: `AndroidKeystoreCredentialCipher` uses API 23 keystore classes (minSdk 24, fine); `AndroidVaultIo` uses `android.system.Os` (API 21).

## 9. Cycle 2 (coordinator integration on `fox-m4.1-sync`)

**Requests of §8:** 1 done (`scripts/fox-jvm-tests.sh` compiles/runs `fox/vault`), 2 done (`<exclude domain="root" path="no_backup/fox" />` in full-backup, cloud-backup and device-transfer; the vault dir is `noBackupFilesDir/fox/vault`, `AndroidVaultIo.RELATIVE_DIR`), 3 done (pinned `androidTestImplementation` + the dispatch-only emulator job, see `docs/M4-ENGINE-INTEGRATION.md`), 4–5 still A4 / core work.

**Core rev 2.1 durable credential contract** (fox-core `m4.2-credential`, `docs/CORE-API-2.md` §9, read at `0777b97`; still `core_api 2`, discovered at runtime from `capabilities ∋ "credential_ack"`). App side, behind the existing api-version guard:

| Piece | Where |
|---|---|
| `instance` (16 hex → `Long.parseUnsignedLong`), `capabilities`, `credential {held, gen, acked_gen, unacked, rotation_deferred}` | `FoxCoreStatus` (`instanceId()`, `supportsCredentialAck`, `credentialUnacked`) |
| TAKE snapshot `instance`/`gen`/`acked` (half snapshot ⇒ refused) | `FoxTakenCredential` |
| ACK `{instance, gen[, drop]}` / reply (`instance_mismatch`, `gen_unknown`, `gen_not_newest`) | `FoxAckRequest`, `FoxAckReply` |
| IPC `MSG_ACK_CREDENTIAL = 9`, `:fox` shape check, link allows it only on api ≥ 2 **and** after a Status of THIS instance listed the capability (forgotten on new instance/death/shutdown/unbind) | `FoxIpc`, `FoxLink.ackRefusal()`, `FoxCoreService`, `FoxNative.ackCredential` (re-checks the capability via `nativeStatus()` before touching the lazily-resolved JNI symbol), `FoxCoreClient.ackCredential()` |
| `guardian.credential_ack` (rotation deferral, §9.7) — emitted only when set; set it only with the capability | `FoxGuardianConfig(credentialAck = true)`, `FoxConfigRules` |
| Protocol: after every reply `unacked` or new instance → TAKE → PENDING/COMMITTED (only if the token differs) → ACK strictly after `commit`; `afterStart` after every successful START; `beforeStop` before every STOP; vault failure ⇒ no ACK; already-stored token ⇒ ACK only (`Confirmed`); `instance_mismatch` ⇒ `STALE_INSTANCE` (token durable); `signOut` = drop-ACK + wipe; `mayStop()` (2.0: never STOP after a failed take/persist; 2.1: STOP keeps unacked tokens). 2.0 cores keep the seq-hint protocol, no ACK is ever sent | `FoxCredentialRotation` |

Tests: `FoxCredentialAckContractTest` (12, parsing / IPC / link gating / config) and `vault/FoxCredentialAckRotationTest` (11, fake core implementing §9.3 with crash before persist, crash after pending rename, crash after persist before ACK, STOP with an unacked token, vault failure before STOP, instance change, death between TAKE and ACK, ACK failure retry, 2.0 core never acked, sign-out). Not wired into a live engine yet (A4); not tested against a real rev-2.1 `libfoxcore.so` (none is pinned: `fox-core.lock` still pins the core_api-1 PoC).
