# SDM Windows — hardware test procedure and result template

Use this on a real Windows PC (not a CI runner). A result counts only when
this sheet is filled from a real run and the raw files are attached. Never
copy a number from the simulation or the Runner into it. Remove personal
data (user names, SSIDs, IP addresses, MAC addresses) before sharing.

## A. Procedure (reproducible)

1. Build: commit SHA ____ (Windows desktop build, Debug or Release, no installer change).
2. Fresh state: quit AETHONE; rename `%APPDATA%\…\sdm_usage.tsv` and
   `sdm_config.tsv` (keep them; restore after).
3. Ground truth: a download whose size is known — e.g. `curl.exe -o NUL
   http://<server>/1GB.zip` — and Resource Monitor / `Get-NetAdapterStatistics`
   before/after for the adapter total.
4. Accuracy (no limit): start AETHONE (TUN), run the download, wait 20 s,
   read the app's usage in the Windows usage page. Record truth, shown value,
   quality (exact / at least / not measured).
5. Overshoot: add a Block limit for `curl.exe` (e.g. 100 MB, daily), turn on
   «Block apps over their limit» and «Allow AETHONE to block this app»,
   reconnect TUN. Run (a) many short requests (a loop of 5 MB downloads) and
   (b) one long download. Record: the shown usage when the block appears, the
   adapter bytes moved after the cap (truth − cap), time from crossing to the
   first refused request, and whether the long download continued.
6. Repeat 5 in System Proxy mode with a proxy-aware client.
7. Disruption: stop/start AETHONE during a download; switch Wi-Fi ↔ Ethernet;
   kill the AETHONE process (Task Manager) and restart. Record what the page
   shows (quality, «gap», held block).
8. Out-of-scope check: another app with a Block limit but NOT allowed must
   never be refused; an app without a limit unaffected.
9. Restore the renamed files.

## A2. S3.9.1 — the end-to-end harness on a physical PC (executable procedure)

The CI job `e2e` (`.github/workflows/windows-sdm-s36.yml`) runs the same
harness on a GitHub runner. On hardware it gives the numbers the runner
cannot (a real NIC, Wi-Fi, a home uplink, a desktop's background load).
A runner result is NOT a hardware result; fill this section only from a run
on the PC itself.

Preconditions
- Windows 10/11 x64, an **administrator** console (real-time ETW needs it),
  Visual Studio 2022+ Build Tools (x64 Native Tools prompt), the repo at the
  commit under test, internet access to `ipv4.download.thinkbroadband.com`
  (plain HTTP, port 80). AETHONE itself **closed** (the harness hosts its own
  engine; two engines would fight over the ETW session name).
- Nothing else needed: no driver, no TUN, no System Proxy setting. The test
  apps are copies of a small generator under `C:\sdm-e2e`; they name the
  harness's loopback front explicitly.

Build (x64 Native Tools prompt, repo root) — the two `cl` lines of the `e2e`
job, unchanged (they produce `tgen\sdm_e2e_tgen.exe` and `out\sdm_e2e_win.exe`).

Run: `out\sdm_e2e_win.exe tgen\sdm_e2e_tgen.exe 4 > sdm_e2e_hw.log 2>&1`
(about 6 min + up to 15 min waiting for the next 15-min bucket boundary of
the «exact» phase). Do not use the PC's network heavily meanwhile; note what
else ran.

Evidence to capture: `sdm_e2e_hw.log` (all RESULT / SAMPLE / STAT lines),
`systeminfo` (edition / build / CPU / RAM), the adapter (`Get-NetAdapter`,
link speed, Wi-Fi or Ethernet), Task Manager CPU graph screenshot during the
run (optional).

Pass / fail
- PASS: `E2E-chain`, `E2E-early-flush`, `E2E-d3-no-refuse-before-record`,
  `E2E-quality-kept`, `E2E-refusal-holds`, `E2E-out-of-scope-unaffected`,
  `E2E-watch-follows-config`, `E2E-toggle-restart`, `E2E-wake-stress`,
  `E2E-persist-*`, `E2E-cleanup` all PASS and `SUMMARY failed=0`.
- FAIL: any FAILED line. BLOCKED (ETW not running, front not reachable,
  downloads failing) is not a pass — fix the precondition and re-run.
- Report the `STAT lat_*` / `seg_*` lines as the hardware latency
  distribution (n, mean, p95, min, max) next to the runner's — never merged.
- S3.9.1 (from 8ccfe99 on): every `SAMPLE` line also carries
  `allowed_after_refused_answer` (must be 0 — a refusal never flips back by
  itself while the block holds) and `owner_unknown` (quota decisions whose
  owner lookup found nothing: expected 0 for the test apps; a non-zero value
  on hardware is a finding — note it, with the sample). The `E2E-persist-*`
  lines carry `metered_all_apps`, `metered_unflushed` and `never_received`
  next to `persisted`: copy them into H14 as they are (background traffic of
  the PC inflates `metered_all_apps`; close other network apps).
- CPU: the `STAT cost_*` lines are cycle-counted (`QueryProcessCycleTime`);
  report `cpu_ms` per round (three rounds per case) into H15, never averaged
  with the runner's.

Cleanup: the harness removes `C:\sdm-e2e`, deletes its own
`%APPDATA%\aethone\sdm_config.tsv` / `sdm_usage.tsv` and puts the user's
originals back (moved aside to `*.e2e-bak` at the start). If it was
interrupted: delete `C:\sdm-e2e`, rename the `*.e2e-bak` files back, and
`logman stop AETHONE-SDM -ets` / `logman stop AETHONE-SDM-E2E-STRESS -ets`
if `logman query -ets` still lists them.

## B. Result sheet

| Field | Value |
|---|---|
| Date / tester | |
| AETHONE commit | |
| Windows edition / build | |
| CPU / RAM | |
| Network (type, nominal speed) | |
| Mode (TUN / System Proxy) | |

| # | Check | Truth | Shown / measured | Quality | Verdict (PASS / FAIL / BLOCKED / NOT TESTED) | Notes |
|---|---|---|---|---|---|---|
| H1 | usage accuracy, curl 1 GB | | | | | |
| H2 | overshoot, many short requests (cap __) | | | | | |
| H3 | overshoot, one long download | | | | | |
| H4 | time crossing → first refusal | | | | | |
| H5 | System Proxy variant | | | | | |
| H6 | stop/start during download | | | | | |
| H7 | network change | | | | | |
| H8 | crash + restart | | | | | |
| H9 | out-of-scope app never refused | | | | | |
| H10 | CPU / RAM of AETHONE during H2 | | | | | |
| H11 | S3.9.1 harness (§A2): SUMMARY failed= / samples | | | | | |
| H12 | S3.9.1 latency cross → refused (n / mean / p95 / max) | | | | | |
| H13 | S3.9.1 refusal holds under rapid reconnects (samples with allowed_after_refused_answer > 0; owner_unknown total) | 0 / 0 | | | | |
| H14 | S3.9.1 persistence on kill / stop (truth, metered, mem, persisted, metered_unflushed, never_received per variant) | | | | | |
| H15 | S3.9.1 CPU by cycles (cost_* cpu_ms ×3 per case) and peak working set | | | | | |

Attach: screenshots of the usage page, `sdmQuotaState` JSON (engine block:
`flushSeconds`, `watchedApps`, `tunRefused`, `ownerUnknown`), the curl outputs.
