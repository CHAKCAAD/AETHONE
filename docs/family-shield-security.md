# Family Shield — security (phase 1)

Status: implemented as described below; **nothing here is device tested**.

## 1. Threat model (what the shield can and can not stop)

The shield filters traffic **that crosses AETHONE's TUN** while the tunnel is up. Without Device Owner /
MDM rights, Android lets the device user: turn the VPN off or start another VPN, force-stop or clear the
app, uninstall it, boot into safe mode, factory-reset. None of that can be prevented by a normal app.
Parents should enable Android's *Always-on VPN* + *Block connections without VPN* for AETHONE (manual
system setting; no public API sets it). Every honest limitation is reported as a status reason, never
hidden behind a green badge.

Not inspected, by design: TLS content, SNI, ECH, URLs (no interception). Filtering is per name / address.

## 2. Parent lock — pattern (default) or legacy PIN (`ParentPin.kt`, `ShieldStore.kt`)

Every new setup uses a **pattern lock** (3×3 grid, drawn like the phone's own lock). Installs that set a
numeric PIN before the pattern lock keep it (`pin_state.kind = 'pin'`) until the parent switches
(Shield settings → «Switch to a pattern lock», the same gated `pinChange` with `newPattern`).

| Property | Implementation |
|---|---|
| Pattern encoding | The ordered dot sequence, dots `1`..`9` row-major (top-left = 1) in every locale (the grid never mirrors in RTL), e.g. `14753`. Fed to the KDF as `"aethone-pattern-v1:" + dots` — domain separation, so a pattern never derives the same input as a PIN of the same digits. |
| Pattern rules | 4–9 distinct dots; a stroke may not jump over a dot that was not visited yet (the grid picks that dot up itself, exactly like Android's lock; `ParentPin.patternMiddle` / Dart `PatternLock.middle`). Refused with `weak-pattern:<too-short|dots-only|repeated|skips-dot>`. The keyspace is small (≈389 000 valid patterns) — which is why the pepper and the backoff below matter. |
| Kind is not caller-chosen | `verify(secret, kind)` derives `encode(kind, secret)` and compares with the stored hash; a secret sent as the wrong kind simply fails and **counts as a wrong attempt** — no downgrade to a weaker kind. |
| KDF | PBKDF2-HMAC-SHA256 (RFC 8018), 16-byte `SecureRandom` salt, **600 000 iterations** (OWASP Password Storage Cheat Sheet, PBKDF2-HMAC-SHA256 — checked 2026-11-26; the phase-0 figure of 210 000 was wrong). Implemented on `Mac("HmacSHA256")`, so API 24/25 behave like 26+; unit-tested against the RFC 7914 vector and the JDK's `PBKDF2WithHmacSHA256`. Iterations are stored per state (upgradable). Same KDF for patterns, PINs and recovery codes. |
| Pepper | Post-hash: stored = HMAC-SHA256(Keystore key, PBKDF2(secret, salt)). The key is generated inside the Android Keystore (`KEY_ALGORITHM_HMAC_SHA256`, StrongBox when available, fallback otherwise) and never leaves it. A copied database is useless off the device — important because both a pattern and a 6-digit PIN have well under 10⁶ values. |
| Legacy PIN rules | 6–12 digits; refused: one repeated digit, ascending/descending runs (`123456`, `987654`), a few well-known PINs. |
| No default | Until `setup` runs, every admin operation is refused (`NotSet`). |
| Backoff | 5 free attempts, then 30 s, doubling per failure, cap 1 h. Counter + lock are persisted **before** answering (killing the app does not reset them). Pattern, PIN and recovery-code attempts share the counter. |
| Recovery | One-time 16-character code (Crockford-like alphabet, grouped 4-4-4-4) shown once at setup / change; only its peppered hash is stored; consumed on use. A recovery always leads to a **new pattern**. Lost pattern and code → only "clear app data" (which also removes the shield — documented, not hidden). |
| Session | 5-minute random token (192 bits) after a successful pattern / PIN / recovery / biometric unlock; admin operations take it; a credential change ends every session (the UI reopens one with the new pattern); `endSessions()` drops all. |
| Constant time | Hash comparisons use `MessageDigest.isEqual`. |
| Migration | `ShieldStore` schema v2: `pin_state.kind TEXT NOT NULL DEFAULT 'pin'` (existing rows = legacy PIN), plus `bio_ct`, `bio_iv`, `bio_check`. The v1 `bio` flag had no key behind it and is reset to 0. |
| Display option | «Hide the pattern while drawing» (local preference `aethone.shield.hidePatternPath`, not a secret): no line, no highlighted dots, only a haptic tick per dot. |

### 2.1 Biometric unlock (`ShieldBiometric.kt`) — optional, OFF by default

On a **child's** phone the fingerprints / faces enrolled on the device may be the child's. So:

* **Off by default.** Turning it on needs a live parent session (the pattern first) **and** a successful
  system prompt; the UI shows a warning dialog before that («Only if these biometrics are yours»). The
  admin channel can only switch it **off** (`setBiometric on=true` → `biometric-prompt-required`).
* **Class 3 only, never the device credential.** The framework `BiometricPrompt` is built with
  `setAllowedAuthenticators(BIOMETRIC_STRONG)`; the Keystore key with
  `setUserAuthenticationParameters(0, AUTH_BIOMETRIC_STRONG)` (per operation). `DEVICE_CREDENTIAL` is never
  allowed anywhere: the phone's own screen-lock PIN / pattern is usually known to the child who uses the
  phone, so it must never open the parent lock.
* **Cryptographic, not a flag.** Enrollment encrypts a random 32-byte secret with an AES-256-GCM key in
  the Android Keystore that can only be used inside a successful prompt (`CryptoObject`). `ParentPin` keeps
  the ciphertext, the IV and `HMAC(pepper, "aethone-bio-v1:" + secret)`. An unlock must decrypt the secret
  inside the prompt; `ParentPin.biometricUnlock(secret)` compares in constant time. No channel call can
  open a session without a real prompt (the old flag-only `biometricSession()` is gone).
* **New enrollment ⇒ off.** The key is created with `setInvalidatedByBiometricEnrollment(true)`. After a
  new fingerprint / face is added, `Cipher.init` throws `KeyPermanentlyInvalidatedException`; biometric
  unlock is switched off (`disableBiometricInvalidated`, ungated because it only removes an unlock path)
  and the key deleted. `pinState` checks this proactively (`biometricInvalidated`), the UI says so.
* **Backoff wins.** A biometric success is refused while the lock is in a backoff window and never resets
  the failure counter.
* **The pattern always works** beside the biometric button (the prompt's negative button is «Use pattern»).
* **Android 11+ (API 30)** only — below that `BIOMETRIC_STRONG` can not be requested from the framework
  prompt; the option is hidden with the reason (`biometricAvailability`).

## 3. Storage and backup

* SQLite `family_shield.db` lives in `noBackupFilesDir` (never part of Auto Backup).
* `res/xml/backup_rules.xml` (Android 6–11) and `res/xml/data_extraction_rules.xml` (12+, cloud + device
  transfer) additionally exclude the shield database (and its WAL/SHM) and the `files/shield` directory.
  They only *exclude*; every other app file keeps its previous backup behaviour.
* The Keystore pepper key is never backed up by the platform; a restored copy of the DB (if one ever got
  out) would not verify.
* Flutter stores nothing of the shield (phase 1 has no Flutter part at all).

## 4. Privacy

* Protection events are aggregated per minute × kind × level × category × app; a **domain** is kept only
  when the parent opts in (`logDomains`, default off). No URLs ever (they are never seen). Default retention
  30 days; everything stays on the device.
* Batched writes every 15 s (no write per query / per flow).

## 5. Bypass paths

| Path | Status | Detail |
|---|---|---|
| (A) Local SOCKS listeners 127.0.0.1:1819–1822 | **Still open for the real cores — measured, reported, never Protected** (phase 2: accept-gate PoC proven on the emulator, see §8) | Loopback never crosses the TUN, so any app can dial a core's SOCKS listener. Phase-1 source audit stands: Aether 1819 and Tor-via-Aether 1820 always answer method `0x00`; Psiphon 1821 (goptlib) treats user/pass as PT args; Lantern 1822 not verified. Phase 2: `FamilyShield.probeListeners()` connects to each port at status time; a listening port that is not owned by a `LoopbackGuard` listener of this process is reported `local-socks-exposed:<ports>` and the state can not be Protected. |
| (B) IPv6 | **Implemented (not device tested)** | With the shield on the TUN gets `fdfe:dcba:9876::1/126` + `::/0` + a v6 DNS server; zeptun carries IPv6 (fake range `fc00::/18`, CIDR rules for real v6 addresses). If the Builder refuses → the TUN is rebuilt IPv4-only (IPv6 blocked, not bypassing; Security Phase 1) + status `ipv6-not-captured` + logcat error (explicit). |
| (C) Per-app tunneling exclusions | **Audited per app (phase 2)** | `ExclusionAudit` mirrors the Builder code: `disallow` → each installed listed app `excluded-disallow-list` (no DNS / flow filtering at all); `allow` → listed apps `filtered`, **every other app** `excluded-not-in-allow-list`; uninstalled entries `not-installed` (no effect); an allow list with nothing installed falls back to the whole device (as the Builder does); AETHONE itself `self-excluded-loop-prevention` (its own sockets are `protect()`ed — its traffic is the tunnels' traffic). Any app other than AETHONE outside the TUN → Degraded `per-app-exclusions:<n>`. The lists are unchanged (owner rule). |
| DoT / DoQ (853), QUIC (UDP/443), alternative DNS, direct IPs | Strict mode (optional, default **off**) | `strict_dot`, `strict_quic`, `strict_alt_dns`, `strict_direct_ip` (the last stays off even in strict mode by default: it breaks apps that connect by IP). If Android Private DNS is in strict *hostname* mode the 853 block is dropped (it would cut the device's DNS) and the status says `private-dns-strict`. |
| Hard-coded resolvers on UDP/53 | Closed while the shield is on | `[dns] hijack = true`. |
| DoH by name | Category `bypass` (HaGeZi DoH/VPN/Proxy bypass, UT1 vpn/doh) | DoH with unknown endpoints / IPs can not be detected (no TLS inspection). |
| Cached fake IPs | Closed | Flow-time re-check of the fake-IP name. |
| UDP to a second peer on an allowed socket | Closed | Per-datagram check when the destination differs from the session's. |

## 6. BiometricPrompt without `FlutterFragmentActivity`

`androidx.biometric` (and `local_auth`) need a `FragmentActivity`; `MainActivity` is a `FlutterActivity`
with `startActivityForResult` flows (VPN consent, the export / import pickers) that a switch to
`FlutterFragmentActivity` would have to re-verify on devices. The parent lock therefore uses the
**framework** `android.hardware.biometrics.BiometricPrompt` (API 28+, used here from API 30 for the
explicit `BIOMETRIC_STRONG` authenticator), which takes a plain `Activity` / `Context`: no new
dependency, no change to `MainActivity`'s base class. `ShieldChannel` keeps a weak reference to the
activity it was registered with and runs `bioEnable` / `bioUnlock` on the main thread; exactly one channel
answer is sent per prompt (negative button, error and success are guarded). Permission:
`android.permission.USE_BIOMETRIC` (normal).

## 7. Package visibility

The existing `<queries>` LAUNCHER intent is enough: restricted apps are picked from launchable apps and
resolved with `getApplicationInfo`; owner uids come from `getConnectionOwnerUid`. **`QUERY_ALL_PACKAGES` is
not added** (not technically needed; packages without a launcher show as `uid:N`). App blocking needs
Android 10+ (owner uid lookup); below that the status says `app-blocking-unsupported` when restrictions exist.
Distribution is GitHub-only (no Play constraints, no Play Services dependency was added).

## 8. Phase 2 — loopback SOCKS accept gate (`LoopbackGuard.kt`)

Goal: admit only AETHONE itself to a local SOCKS listener; reject every other uid and every unknown
client (fail-closed); no port hiding, no random ports, no "loopback is safe".

Identification of the client of an accepted loopback TCP connection:
1. **Own-process socket match** — walk `/proc/self/fd`, keep `socket:[…]` links, `dup` each
   (`ParcelFileDescriptor.fromFd`) and compare `getsockname` = client address and `getpeername` =
   listener address. Recognises the in-process clients (zeptun's dial, Aether).
2. **`ConnectivityManager.getConnectionOwnerUid(IPPROTO_TCP, local, remote)`** (Android 10+, active VPN
   app), queried both ways (local = client/remote = listener, and the reverse). AOSP filters the answer to
   uids the VPN *applies to*: AETHONE excludes itself from its own VPN, so its own sockets come back as
   `INVALID_UID`; apps inside the VPN come back with their uid. It can name a foreign client, never confirm
   our own — so it is evidence, not the allow criterion.

Decision (pure, unit-tested): own-process match → allow; foreign uid → reject; INVALID_UID / our uid in
another process / walk failed / Android < 10 → reject (fail-closed). Rejected clients get an RST.

Where it applied at the end of phase 2 (superseded by §8.1 for the real cores): the guard is a library + a guarded listener. It is proven on the emulator in
front of the CI SOCKS stub (zeptun → guarded listener admitted; shell uid 2000 and root rejected —
results in `family-shield-testing.md` §5). It does **not** protect the real cores yet, because each core
binds its own TCP listener on 127.0.0.1 and any front proxy would still leave that listener reachable
(that would be port hiding). Production wiring needs one of:
* **Aether (1819, 1820 Tor)** — an accept hook in the pinned Rust core (`socks.rs`) running the same
  own-process check natively (`/proc/self/fd` + `getsockname`/`getpeername` work in-process without
  Android APIs), or a Unix-domain listener in the app's private directory (unreachable by other uids by
  file permission + SELinux);
* **Psiphon (1821)** — psiphon-tunnel-core runs as a separate process: an in-process check can not see
  zeptun's socket; needs the client fd check against AETHONE's main pid (same uid → `/proc/<pid>/fd`
  readable) or a Unix-socket listener; not done;
* **Lantern (1822)** — Radiance listener (Go, separate process): same as Psiphon; not done.
Per-session random SOCKS credentials remain non-viable while none of the four listeners enforces RFC 1929
(phase-1 audit; no core was patched).

### 8.1 Phase 2.1 — guards inside the real cores (implemented; emulator proof PENDING)

Why per core and not a Unix-domain socket: zeptun's SOCKS5 dialer only dials an IP:port and Aether's
chain uses UDP ASSOCIATE, so a UDS listener is not viable without rewriting both. Each core therefore
enforces its own guard on the TCP listener it already binds:

| Listener | Guard at runtime | Where | Evidence so far |
|---|---|---|---|
| Aether 1819 (socks5) | own-process accept gate **and** per-session secret | `scripts/aether-loopback-gate.patch` → `loopback_gate.rs`, `--loopback-gate <file>` | Aether crate tests green in CI run 46018931795; emulator: **pending** |
| Aether/Tor 1820 | own-process accept gate | same patch | emulator: **pending** |
| Psiphon 1821 + child random port | RFC 1929 secret, loopback exemption removed (`LocalProxyAuthLoopback`); SOCKS4 refused, HTTP needs Proxy-Authorization | `scripts/psiphon-local-proxy-auth.patch` | psiphon fork tests (incl. `localProxyAuth_test.go`) green in run 46018931795; emulator: **pending** |
| Lantern 1822 | RFC 1929 secret on the Radiance mixed inbound, `--socks-auth-file`; zeptun runs TCP-only through it (no UDP) | `scripts/radiance-socks-auth.patch` | sidecar builds green in run 46018931795; emulator: **pending** |

Session secret: `LoopbackSession` writes a fresh random 256-bit secret per tunnel session under the app's
`noBackupFilesDir` (dir 0700, file 0600, excluded from backup), rotates it on every arm and deletes it
on disarm.

Status rule (unit-tested, `LoopbackSession.guarded` + `ShieldStatus`): a listening port counts as
guarded only when a guard is in force for it at runtime **and** a probe from another process (toybox
`nc`, a child of the app: same uid, different process, no secret) was refused (reset, `0xFF`, or
another non-no-auth answer). A probe that could not run is never evidence. Any listening, unguarded
port → `local-socks-exposed:<port>` → Degraded, never Protected. The static table in `SocksAuth.kt` is
documentation only and is not consulted by the status.

**Claim boundary.** No tunnel may be shown as Protected on the strength of this section alone. Until the
`shield-e2e` job (scripts `shield_e2e.sh` + `shield_e2e_cores.sh`) has passed for a scenario on the CI
emulator, that core is **pending**; a core that never comes up in CI (e.g. its network is unreachable)
stays **UNPROVEN**, not passed. No real device has been tested.

Residual risks (accepted, documented):
* **root** (or anything able to read the app's private data dir) can read the session secret and use
  the secret-guarded listeners (Psiphon, Lantern; Aether 1819's own-process gate still applies). Root
  is outside the threat model (§1).
* **Lantern control token on the command line**: the sidecar's bearer token for its control socket is
  passed as an argument (`--control-token`) and is readable in `/proc/<pid>/cmdline` by the app's own
  uid, root and the adb shell uid (not assumed hidden from other uids on every ROM). With it a reader can
  list/select Lantern servers on the control port; it is not the SOCKS credential. The SOCKS secret is
  passed as a file path (`--socks-auth-file`), never in argv. Moving the token to a file is open work.
* Lantern through the guard is TCP-only: UDP (QUIC, DNS over UDP to non-fake IPs) is not carried.
* The foreign probe is an in-app child process; it proves "another process without the secret is
  refused", not every possible client behaviour on vendor kernels — real-device testing is still required.

