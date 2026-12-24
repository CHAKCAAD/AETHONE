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

Attach: screenshots of the usage page, `sdmQuotaState` JSON (engine block:
`flushSeconds`, `watchedApps`, `tunRefused`, `ownerUnknown`), the curl outputs.
