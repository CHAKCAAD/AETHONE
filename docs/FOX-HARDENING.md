# Fox Android hardening audit (M4.3 Workstream C3)

Scope: `android/app/src/{main,debug}/kotlin/com/chakcaad/aethone/fox/**`, the manifest,
backup rules and the crash breadcrumb. Pinned by `FoxHardeningAuditTest` (H1–H9).

| # | Area | Finding | Severity | Status |
|---|---|---|---|---|
| H1 | Logs | `Log.*` in `fox/**`: 5 lines in `FoxCoreService` (refusal reasons name fields only; failures go through `FoxRedact`). No `println`/Timber. No Bundle content logged. | — | PASS (test pins it) |
| H2 | Logs (debug) | `FoxPocReceiver` logged `t.message` unredacted on an exception. Debug-only, DUMP-gated. | Low | FIXED (`FoxRedact.json`) |
| H3 | Crash reports | `MainActivity` crash breadcrumb wrote the raw stack trace (exception messages) to `filesDir/aethone-crash.txt`. | Medium | FIXED: scrubbed with `FoxRedact.json` (masks refresh/session/access tokens, SOCKS creds) |
| H4 | Backup / transfer | `aethone-crash.txt` lived in the `file` domain and was included in Auto Backup and device transfer. `no_backup/fox` was already excluded everywhere. | Medium | FIXED: excluded in `backup_rules.xml` and both sections of `data_extraction_rules.xml` |
| H5 | IPC | `FoxCoreService`: `exported=false`, `process=":fox"`, no intent-filter; debug drivers DUMP-gated + system-property gated. | — | PASS |
| H6 | IPC | Every request: `sendingUid == myUid` (else no reply), known code, exact Bundle keys, bounded JSON, field-named refusals. | — | PASS |
| H7 | Vault files | Vault under `noBackupFilesDir/fox/vault`; modes relied on the app umask. | Low | FIXED: `AndroidVaultIo.open` enforces `fox/`, `fox/vault/` 0700 and files 0600 |
| H8 | Temp files | Only the vault's own `*.tmp` (deleted on open) and `health.json.tmp` (atomic rename). No cache/temp files. | — | PASS |
| H9 | R8 | Narrow JNI keep only (docs/FOX-R8.md). | — | PASS |
| H10 | Keystore | `AndroidKeystoreCredentialCipher` maps every provider exception to a typed `CipherFailure` without the message (no key material/alias leakage); invalidated/missing key → `RecoveryRequired`. | — | PASS (reviewed; instrumented by FoxVaultInstrumentedTest) |
| H11 | Loopback gate secret | `noBackupFilesDir/loopback-gate/secret` 0600 in a 0700 dir, written via tmp + rename. | — | PASS (not Fox; unchanged) |

Residual (not fixed here, by scope): the crash breadcrumb is unbounded in size and has no
rotation; `FoxRedact` masks known JSON keys only — a token quoted outside JSON would pass
(no code path does this today); Fox is not wired into the tunnel, so the on-device vault
mode rule is checked statically plus on the emulator's `no_backup` listing only.
