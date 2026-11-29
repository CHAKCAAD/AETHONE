# Family Shield — testing (phase 1 + phase 2)

**No real device was used in any phase.** §1–§3 are host tests (Zig on Linux, Kotlin on the JVM);
§5 is the phase-2 emulator evidence from CI (x86_64 Android emulator, not a phone).

## 1. Zig (zeptun patch) — run by the CI zig-test gate on every patched tree

`flow/shield.zig`
* exact / root / wildcard rules, strict label boundary (`notexample.com`, `example.com.evil`, bare TLD)
* priority: mandatory > parent blocklist > categories > allowlist > unknown; allowlist never beats mandatory
* allowlist-only (unknown = block) profile, positive lists
* IDN → punycode normalization (`München.de`, `bücher`, `中国`), invalid names refused
* IPv4 + IPv6 CIDR (several prefix lengths, non-matching neighbours, fake addresses never CIDR-matched)
* strict mode (853, UDP/443, alternative DNS, direct IP) on and off
* invalid snapshots refused: short, truncated, bit-flip (checksum), magic, version, resealed bad entry
  hash, CIDR host bits, un-normalized names, unknown header flags
* atomic install: refused snapshot keeps the previous one; private copy; clear; swap counter
* verdict encoding; empty snapshot
* **cross-language golden**: a snapshot built by the Kotlin builder (hex embedded) parses with the same
  verdicts and the same SHA-256 as `ShieldSnapshotTest`

`flow/verdict.zig` — the shield-aware route callback wins over the plain one and receives the verdict;
revalidate callback keep/kill.

`stack/dns.zig` — NXDOMAIN (rcode 3, no answers, **no authority/SOA**) for A, AAAA, HTTPS (65),
SVCB (64), MX of a blocked name with forwarding enabled; no fake-IP slot taken; label boundary;
AAAA of an allowed name still gets a fake v6; no snapshot = unchanged behaviour.

`tests/shield_engine_tests.zig` (whole engine, external device, real loopback sockets)
* blocked TCP SYN → RST, no conn opened, nothing reaches the server
* blocked UDP → ICMP port unreachable, no session
* revalidation: after a rule change the newly blocked live flow gets a RST, the other flow keeps
  echoing data
* fake-IP DNS through the engine: NXDOMAIN for A/AAAA/HTTPS/SVCB; allowed name gets a fake IP; after the
  parent blocks that name, a SYN to the **cached** fake IP is reset at flow open (no dial)

Local result (2026-11-26, aarch64 sandbox, Zig 0.16.0, `zig test` of the targeted root with the mobile
feature set): 108 passed, 1 skipped (TUN inside a namespace, not permitted in the sandbox), 0 failed —
this includes the existing `tcp_sim` scenarios and the rest of the library's unit tests. The full
upstream gate (Debug, ReleaseSafe, mobile preset, C-ABI smoke, netns, TUN integration) runs in CI.

## 2. Kotlin JVM unit tests — `android/app/src/test/kotlin/com/chakcaad/aethone/shield/`

Run by CI step "Hybrid routing + Family Shield — Kotlin unit tests" (fail-closed: ≥ 4 suites / 30 tests).

| Suite | Covers |
|---|---|
| `ShieldPolicyTest` | mandatory priority, blocklist vs allowlist, allowlist overrides categories only, categories per preset, exact vs root list entries, unknown-domain policy (toddler allowlist-only, kids-safe), wildcard + label boundary, CIDR v4/v6 real vs fake, rule conflicts (block wins, reported), other profiles' rules ignored, **UID match by appId (work profile)**, **invalid / missing UID**, level order mandatory/blocklist > app > category/unknown, allowlist never opens a restricted app, inactive native snapshot fails closed, RouteGate (blocked flow never reaches hybrid policy nor the traffic meter; single-tunnel/hybrid answers untouched), verdict encoding = native |
| `ShieldSnapshotTest` | deterministic golden snapshot (SHA-256 shared with Zig), round trip, invalid snapshots rejected (8 kinds), compiler output validates and drops irrelevant bits, strict flags + Private DNS suppression |
| `ShieldCoreTest` | age presets (ranges, nesting, mandatory never in a preset), **profile switching keeps every profile's rules/apps/categories + history**, rule validation (IDN, CIDR host bits, bad input), names/CIDR, content sources (parsers, dedupe, truncation/shrink guards, versioning, rollback, licences, URLhaus absent), events (aggregation, domain opt-in, failing sink keeps batch), SOCKS auth plan, status reasons |
| `ParentPinTest` | PBKDF2 = RFC 7914 vector and = JDK `PBKDF2WithHmacSHA256`, 600 000 default, no default PIN, weak PINs refused, peppered hash, session expiry, **backoff** (5 free, 30 s doubling, persisted across instances), one-time recovery code, admin ops need a session, biometric session gating |

Local result (2026-11-26, Temurin 17 + kotlinc 2.1.20 on the pure sources): 33 tests, 0 failures.
(The Android-only classes `ShieldStore`, `KeystorePepper`, `FamilyShield` are compiled by the APK build
but have no instrumentation tests in phase 1.)

## 3. Regression

Existing suites keep running unchanged in CI: `HybridPolicyTest` (hybrid routing), Flutter tests
(traffic analytics, kill switch / connection store, DNS-related Dart tests), the zeptun upstream gate
(single-tunnel paths, DNS, tcp_sim). With the shield **off** the VpnService start is unchanged: no
snapshot call, no IPv6 route, no hijack, the same `nativeStart` / `nativeStartRouted` choice as before.

## 4. Device acceptance list (real device — NOT run)

The full step-by-step protocol with pass/fail criteria, evidence and the adb helper scripts is
[family-shield-device-testing.md](family-shield-device-testing.md) (branch
`feature/family-shield-device-test`). The list below is its summary. It has still **not been run on a
real device**.

1. Shield off: every protocol connects exactly as v1.0.2 (single tunnel, hybrid, Lantern, Tor, Psiphon).
2. Shield on, single tunnel + hybrid: blocked domain → browser shows "site can't be reached" immediately;
   allowed domains load; hybrid rules still route as configured.
3. App restriction (Android 10+): the restricted app gets no network, others unaffected; added live →
   its open connections drop within a second.
4. Rule change while a page streams: only newly blocked flows stop.
5. IPv6-only site / IPv6 network: traffic goes through the TUN (or status shows `ipv6-not-captured`).
6. Strict mode with Private DNS off / automatic / hostname — DNS keeps working in all three.
7. Traffic Analytics: blocked flows are not counted; totals unchanged otherwise.
8. Kill switch / always-on behaviour unchanged.
9. PIN: lockout survives app kill; recovery code works once; backup/restore does not carry the PIN.
10. Snapshot sizes and RAM with real lists (unmeasured).

## 5. Phase 2 — emulator end-to-end (CI job `shield-e2e`) — passing evidence only

Source: native-ci run **46006344077** on `feature/family-shield-phase2` @ `6eaddf5`
(https://github.com/CHAKCAAD/AETHONE/actions/runs/46006344077), job
"Family Shield e2e (emulator: DNS, uid, loopback guard, IPv6, revalidation)" = **success**, artifact
`shield-e2e-evidence` (`results.txt`: **35 PASS, 0 FAIL**, no NOTE lines; no tombstone, no
`SIGSYS`/`seccomp` line in any captured logcat; the app pid stayed 3711 from tunnel start to the end).

Whole run: 23 jobs success, 1 skipped (publish, default branch only) on attempt 2. Attempt 1 had one
failure outside the shield: "APK cold-start smoke" stopped at `adb root` (`adb: unable to connect for root:
closed`, emulator infrastructure); its re-run (attempt 2, same commit) passed, and so did "Status summary".

Environment: Android 16 (API 36) `google_apis_ps16k` x86_64 system image, pinned emulator 37.3.10,
the packaged **release** APK (`aethone-ui-r140-release-universal.apk`) with the real x86_64
`libzeptun-jni.so`; adbd root (userdebug image) only to run clients as uid 2000 / 0. The app's
`ShieldTestReceiver` (not exported, inert unless `debug.aethone.shieldtest=1`) drives the admin API through
`ShieldChannel.handle` (the dispatcher the method channel calls) and hosts a SOCKS5 **test stub** on
127.0.0.1:1819 behind `LoopbackGuard`; zeptun tunnels the emulator's traffic into that stub, so the stub's
CONNECT log is the ground truth of what reached the tunnel. **No real core (Aether / Psiphon / Tor /
Lantern) runs in this job.**

### 5.1 Seccomp fix (root cause of the previous e2e failure)
Run 45870688624 died on the first routed TCP flow: `SIGSYS / SYS_SECCOMP` "disallowed x86_64 system call
7" (`poll`) in `zeptun_run` (tombstone_00). zig's `std.os.linux.poll/open` emit the legacy syscall on
x86_64, which Android's app seccomp filter admits only for 32-bit ABIs. The zeptun patch now routes every
Linux `poll` through `sys.ppollMs` (ppoll, null sigmask) and every `open` through `sys.openAt` (openat);
`epoll_wait` already maps to `epoll_pwait` in zig 0.16 and `eventfd` to `eventfd2`.
CI gate `scripts/check_android_seccomp.py` (job "ELF & ABI inspection") disassembles
`out/x86_64/zeptun/libzeptun.so` and `libzeptun-jni.so` and fails on any direct legacy syscall
(poll, select, epoll_wait, open, access, stat, lstat, pipe, dup2, fork, eventfd, …) after a fixture
self-test. Run 46006344077: self-test OK; each library 159 direct syscall sites, 0 denied, 1 site with a
non-constant number (a loop-invariant `nanosleep`, nr 35, reviewed). Locally the unfixed x86_64 build
is flagged (`poll` ×1, `open` ×5), the fixed one is clean; zeptun unit tests 123 passed / 8 skipped /
0 failed (aarch64 host, includes a `ppollMs` test).

### 5.2 Checks that passed on the emulator
| Area | Check (results.txt) |
|---|---|
| Admin API | PIN setup + session + 2 profiles + enable; a gated call without a parent session → `session-required` |
| Start | shielded tunnel up with the snapshot installed before the engine thread; status `engineHook:true` (zeptun counter 6 = 1); listener 1819 detected and guarded; IPv6 route + address accepted by the Builder |
| Engine stability | app pid unchanged after the first routed flow and at the end (no crash, no tombstone) |
| DNS | allowed name → fake IP → reaches the tunnel; `blocked.*` and `www.blocked.*` → NXDOMAIN, no CONNECT ever reached the stub; engine `dnsBlocked` = 6 at that point (10 at the end) |
| Loopback gate (stub only) | uid 2000 and uid 0 get no SOCKS reply (reset by the gate); in-process client admitted (own-process socket match); rejections logged; zeptun's own dials admitted (`allow:own-process`); `getConnectionOwnerUid` named uid 2000 |
| Fake-IP cache | cached fake IP 198.18.0.12 reaches the tunnel while allowed; live rule applied (atomic snapshot swap, no tunnel restart); the same cached IP refused at flow open after the block; no new CONNECT for that name |
| Revalidation | open flow to a newly blocked name aborted within 1 s (`zeptun_revalidate_flows`) |
| App blocking (uid) | restricted uid 2000 refused before any SOCKS dial, no CONNECT from it; after release its flows pass again |
| Profiles | switch to profile b applies (`applied:ok`); b's rule blocks, a's rule no longer applies; back on a, a's rules apply again |
| IPv6 | TUN carries `fdfe:dcba:9876::1/126`; an IPv6 TCP flow reached the engine and the tunnel; counter 7 = 815 IPv6 packets |
| Status | final `state: protected`, no reasons — **only because the sole listener is the guarded test stub on 1819; 1820–1822 not listening** |
| Export | export validates, carries 2 profiles and no PIN |
| Fail-closed | a broken shield start is refused and no TUN is established |

Counters at the end (`status-final.json`): dnsBlocked 10, flowBlocked 1, flowsKilled 4, snapshotSwaps 5,
snapshotRejected 0, ipv6Packets 815, generation 12.

### 5.3 What this evidence does NOT cover
* Any real device (phone/tablet), vendor ROM, Private DNS modes, Always-on / lockdown VPN, battery/Doze.
* The real cores' SOCKS listeners 1819–1822 (Aether/Psiphon/Tor/Lantern) — they bind their own sockets
  and are **not** behind `LoopbackGuard`; with any of them running, status stays degraded
  (`local-socks-exposed`), never Protected.
* The Dart side of the `aethone/family_shield` method channel (no UI in phase 2; only the Kotlin dispatcher
  was driven).
* Settings import through the file picker; per-app exclusion audit beyond the whole-device case; batched
  event delivery to a UI; Keystore pepper on real hardware; snapshot size/RAM with real lists.
* arm64 / armeabi-v7a at runtime (the emulator is x86_64; arm64 has no legacy `poll` syscall, armeabi-v7a
  is admitted by the 32-bit allowlist, and the same ppoll/openat code is compiled for both).

## 6. Phase 2.1 — real-core loopback guards (CI job `shield-e2e`, `scripts/shield_e2e_cores.sh`) — guards PASS on the emulator; log-evidence checks fixed (fix loop 3)

Branch `feature/family-shield-phase2.1-socks`. Everything below is **emulator** evidence (Android 16
`google_apis_ps16k` x86_64, 16 KB pages, CI) — no real device.

* Run **46018931795** @ `643d2d0`: Kotlin unit tests did not compile (`val P = LoopbackSession.Probe`);
  e2e skipped. Fixed in `3758874`.
* Run **46184976781** @ `015123c` (https://github.com/CHAKCAAD/AETHONE/actions/runs/46184976781):
  every job green except **Family Shield e2e** (job 141108001962), step "real-core loopback gates":
  stub-listener e2e 35/35 PASS; real cores **23 PASS / 4 UNPROVEN / 4 FAIL**.

### 6.1 Run 46184976781 — per scenario (emulator)

| Scenario | Zeptun → port | Result | Evidence (`shield-e2e-evidence/cores/`) |
|---|---|---|---|
| psiphon-only | 1819 | FAIL "1819 never listening" | `psiphon-only-poll.json`: core job done, `psiphon stopped before it was ready` |
| Aether masque | 1819 | FAIL "1819 never listening" | `aether-poll.json`: same Psiphon error — the masque job ran **Psiphon** (`core-log.txt` 12:04 "starting psiphon with no tunnel underneath it") |
| Aether → Psiphon chain | 1821 | 1819 bound (PASS); 1821 never served (UNPROVEN); status FAIL `listening=0`, `state=protected reasons=[]` | masque validated + `socks5 server listening on 127.0.0.1:1819`, gate admitted `(Secret)`/`(OwnProcess)`, then `psiphon stopped before it was ready` → core job done; `psiphon-chain-listeners.json` (status time): nothing listening |
| Aether → Tor chain | 1820 | 1819 bound (PASS); 1820 never served (UNPROVEN); status FAIL `listening=0`, `state=protected reasons=[]` | the job also started Psiphon (env leak, below), Psiphon died, the core ended; arti then got `ConnectionRefused` from 1819 |
| Lantern sidecar | 1822 | all gate checks PASS (foreign uid 2000 / root `05 ff`, HTTP 407, no/wrong creds refused, secret accepted, `udp=disabled`, status guarded `auth-required`); HTTP through the tunnel UNPROVEN (CI network) | `lantern-*.txt`, `lantern-status.json` |

### 6.2 Root causes (fix loop 2)

1. **Psiphon never ran on the x86_64 16 KB emulator** — not a gate or script problem. The runtime-smoke
   artifact of the same run (`runtime-smoke-x86_64/runtime-evidence/psiphon-tunnel-core-exec.txt`)
   shows `unexpected fault address 0xdfcea0 / fatal error: fault / SIGSEGV ... pc=0xdfcea0` in
   `crypto/internal/fips140/tls12.init.0` — before `main()`. The x86_64 `psiphon-tunnel-core`'s LOADs
   are 4 KB-aligned (`align=0x1000`, rodata at `vaddr 0xdfe000`, `%16K = 0x2000`): on a 16 KB-page
   kernel the R-only segment is mapped over the last 8 KB of `.text`, and the first instruction
   there faults. Aether reads Psiphon's stderr, sees EOF without a notice and reports `psiphon
   stopped before it was ready` (the Go crash text was only logged at debug). The arm64 build
   (64 KB rounding) runs fine — checked in the sandbox with the run's own arm64 binary and an
   Aether-equivalent gated config (`LocalProxyAuthLoopback` etc.): it listens, fetches the server
   list and dials. `lyrebird` x86_64 has the same layout and the same crash (`lyrebird-exec.txt`).
   The runtime-smoke step counted these crashes as "EXEC PASS".
2. **Env leak between in-process core jobs in the self-test receiver.** The core turns every flag into
   an `AETHER_*` env var and never clears one; the app's Dart path clears the inventory before each
   start (`aether_env.dart`), `ShieldTestReceiver.core-start` did not. So `masque` inherited
   `AETHER_PSIPHON=only` (ran Psiphon-only) and `tor-chain` inherited `AETHER_PSIPHON=chain` (started
   Psiphon, whose crash ended the job). The Dart inventory itself lacked the patch's
   `AETHER_LOOPBACK_GATE` (a shield-on session followed by a shield-off one in the same process kept
   the gate armed against a deleted secret).
3. **Status: listeners=[] was truthful, `protected` was not acceptable.** At status time the core was
   already gone (job `done` with the Psiphon error; `*-listeners.json` all `listening:false`), so
   the probe did not miss 1819 — but the status still said `protected` with the TUN pointed at a
   port nobody served, because it never looked at the tunnel's own port. Review of the detection
   also found fail-open edges: a connect error other than "refused" (timeout / unexpected) read as
   "not listening"; only `127.0.0.1` was checked (`[::1]` binds invisible); a declarations file that
   exists but is unreadable read as "nothing declared"; a foreign probe that got neither an answer
   nor a reset (a held / stalled listener) was classified `reset` (= refused) — at 20:35:09 1819
   showed `listening:true probe:reset` with nothing declared, most likely before the core's accept loop
   (where the gate and the declaration live) ran; it was reported unguarded, correctly; the Psiphon child's random port was declared
   only after Psiphon had a tunnel, so for the whole bootstrap it listened undeclared. No case was
   found where an **unguarded** listening port was reported guarded.
4. `can't open .../shield-e2e-core.log`: the script ran `wc -l < $CORELOG` before the first
   `core-start` created the file (harmless; the shell redirect failed before `2>/dev/null` applied).

### 6.3 Changes (fix loop 2)

* `scripts/build_native.sh`: x86_64 (`GOARCH=amd64`) Psiphon built with `-ldflags "-s -w -R 0x4000"`
  (16 KB segment rounding; verified with Go 1.26.3: every LOAD `align=0x4000`, `vaddr%16K=0`). arm64 /
  armv7 unchanged. **lyrebird is not rebuilt** (built by Aether's sha-pinned `pt-build.sh`) — still
  crashes on 16 KB x86_64.
* `native-ci.yml` runtime smoke: a Go runtime crash is no longer an execution proof (`::error::` for
  Psiphon, `::warning::` + KNOWN note for lyrebird).
* `ShieldTestReceiver.core-start` clears the `AETHER_*` inventory first (`AetherEnv.kt`, the Kotlin
  twin of `aetherEnvVars`; a JVM test keeps both lists identical). `aetherEnvVars` gains
  `AETHER_LOOPBACK_GATE`.
* Status (`ShieldStatus`, `FamilyShield.probeListenerSet`, `LoopbackSession`), all fail-closed:
  `tunnel-core-down:<port>` when the port the TUN dials has no listener; `local-socks-unknown:<ports>`
  when reachability is neither a completed connect nor an explicit refusal; every port probed on
  `127.0.0.1` **and** `::1` (each listening address must refuse the foreign probe);
  `listener-declarations-unreadable` when the core's declaration file exists but does not parse;
  probe `no-answer` (nc had to be killed) is not a refusal and is not cached. Any of these → DEGRADED,
  never PROTECTED.
* `scripts/aether-loopback-gate.patch` (psiphon.rs): the Psiphon child's socks5 port is declared the
  moment Psiphon reports `ListeningSocksProxyPort`; "psiphon stopped before it was ready" now carries
  Psiphon's first non-notice output (e.g. a Go `fatal error`).
* `scripts/shield_e2e_cores.sh`: a core that never comes up is **UNPROVEN** with the core job's own
  error; the TUN is still brought up on the dead port and the status must not read `protected`
  (new false-Protected gate in every scenario: `protected` with an unguarded/unknown listener or no
  listener on the tunnel port = FAIL); `listening=0` is FAIL only when the core served; core-log
  line count read through `cat`.

Unit tests: `ShieldPhase21Test.kt` +6 (`tunUpWithNoCoreListenerIsNeverProtected`,
`unknownListenerStateOrUnreadableDeclarationsAreNeverProtected`, `reachabilityIsFailClosed`,
`aStalledProbeIsNoEvidence`, `declarationsParseFailClosed`, `aetherEnvInventoryMatchesTheDartList`) —
9/9 pass locally (kotlinc 2.2.20 + JUnit 4.13.2 on the pure files with Android stubs; the Gradle run is
CI's). `dart analyze` clean on `aether_env.dart` / its test (`flutter test` segfaults in the sandbox —
CI runs it). Rust patch: applies cleanly to the pin, parses (`rustc -Z parse-crate-root-only`); not
compiled locally (BoringSSL/quiche) — CI cargo-test. `shellcheck -S warning` clean.

### 6.4 Still UNPROVEN after this loop (until the next run's `cores/results.txt` says otherwise)

* ~~Every real-core guard of 1819 / 1820 / 1821 / the Psiphon child against foreign uid 2000 / root on
  the emulator~~ — **proven on the emulator in run 46261375678 (§6.5)**; was: (Aether masque bound 1819 and admitted `(Secret)`/`(OwnProcess)` in run 46184976781,
  but the foreign probes ran in no scenario).
* Psiphon on x86_64 16 KB after the `-R 0x4000` rebuild; Tor-chain bootstrap from CI; Lantern HTTP
  through the tunnel (CI network).
* lyrebird on 16 KB x86_64 (not rebuilt). Any real device (§4); arm64 / armeabi-v7a at runtime.

### 6.5 Run 46261375678 @ `497ad43` — emulator results (fix loop 3)

https://github.com/CHAKCAAD/AETHONE/actions/runs/46261375678 — every job green except **Family Shield
e2e** (job 141347396591), step "Family Shield real-core loopback gates". **Emulator** (Android 16,
sdk 36, x86_64, 16 KB pages, CI; universal release APK r146). Stub-listener e2e 35/35 PASS; real
cores **59 PASS / 4 FAIL / 3 UNPROVEN** (`shield-e2e-evidence/cores/results.txt`). All four FAILs are
log-evidence assertions (root cause below); **no** guard, status or end-to-end check failed.

| Scenario | Zeptun → port | Foreign uid 2000 / root | Status | End-to-end |
|---|---|---|---|---|
| psiphon-only | 1819 | not run (core never served) | `degraded` `tunnel-core-down:1819` — correctly not protected (PASS) | UNPROVEN: Psiphon upstream unreachable from CI ("psiphon did not come up in time") |
| Aether masque | 1819 | refused on 1819 (`05 ff`) | `protected`, 1819 `own-process+secret` / `auth-required` | HTTP/1.1 200 through TUN → zeptun → core |
| Aether → Psiphon chain | 1821 | refused on 1819 (`05 ff`), 1821 (RST, no reply), Psiphon child 41345 (`05 ff`) | `protected`, all 3 ports guarded | 1821 served by the in-process client; HTTP through the tunnel UNPROVEN (CI upstream) |
| Aether → Tor chain | 1820 | refused on 1819 (`05 ff`), 1820 (RST) | `protected`, both ports guarded | HTTP/1.1 200 |
| Lantern sidecar | 1822 | refused (`05 ff 05 02`), HTTP 407 | `protected`, 1822 `secret` | HTTP/1.1 200 |

Secret listeners (41345, 1822): no credentials → method 255, wrong credentials refused, session secret
accepted. Psiphon x86_64 now runs on 16 KB pages (fix loop 2's `-R 0x4000`): it started and only
failed to reach its servers (`lookup s3.amazonaws.com … connection refused`).

**FAILs** — `aether`, `psiphon-chain`, `tor-chain`: "no OwnProcess admission in the core log";
`psiphon-chain`: "chain served but no Secret admission logged". **Root cause: a script bug, not a
missing log.** The core logs every gate decision at info/warn into `shield-e2e-core.log`
(`core-log.txt` holds 64 `[shield-gate]` lines, e.g. `[shield-gate] socks5 127.0.0.1:1819: admitted
127.0.0.1:41204 (OwnProcess) [#2]`, `[shield-gate] psiphon socks5 127.0.0.1:1821: refused
127.0.0.1:38498 (not-own-process) [#31]`, `[shield-gate] tor socks5 127.0.0.1:1820: admitted
127.0.0.1:52648 (OwnProcess) [#61]`), but every `*-gate.log` was **empty**: `gatelog | tail -n
+$((L0+1))` filtered the log to gate lines *first* and then skipped `L0` lines, where `L0` was the
line count of the *whole* core log before the scenario (17 / 59 / 127). At each check fewer gate
lines existed than `L0`, so nothing was left (replayed on the run's own log: old slice 0 / 0 / 0
lines; new slice 17 / 33 / 14 lines with 12 / 13 / 9 OwnProcess admissions). Two weaknesses found on
the way: the gate's log budget (first 64 events loud) was process-global, and the in-process core
runs many times in one app process, so it was spent by the end of tor-chain (`#63`); and `admitted …
(Secret)` only means "another process, must authenticate" — the foreign probes on 1819 get it too
and then fail RFC 1929 silently, so it never proved the Psiphon child held the secret.

### 6.6 Changes (fix loop 3)

* `scripts/shield_e2e_cores.sh`: `gatelog <from>` slices the raw core log by line number, then filters
  `[shield-gate]` (a log shorter than `from` is read whole). OwnProcess check matches `admitted
  .*(OwnProcess)` and stays a FAIL when the core served. The chain-hop check requires `session secret
  accepted` (RFC 1929 success), still FAIL when the chain served. The refusal-line check stays a
  corroborating NOTE (the foreign probes' reply bytes are the proof).
* `scripts/aether-loopback-gate.patch` (`loopback_gate.rs`): the log budget restarts when a core run
  declares its first listener; a secret-required client that offers no credentials is logged
  `refused … (secret-required, no credentials offered)`, a wrong secret `refused … (wrong session
  secret)`, a correct one `session secret accepted from … (Secret)` — all under the same bounded budget.
  No admission decision changed. Unit test `rfc1929_is_enforced_for_secret_admissions` covers the
  budget restart. Local: 6/6 `loopback_gate` tests pass (standalone crate, `cargo test`, aarch64);
  the patch round-trips and applies cleanly to the pin. `shellcheck -S warning` clean.
