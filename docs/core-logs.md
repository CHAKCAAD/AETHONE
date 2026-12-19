# Core logs — capture, budget, redaction (2026-12-19)

## Switch
* **Settings → Core log → «Record core logs»**, default **OFF**, persisted
  (`aethone.settings.coreLogCapture`) and mirrored to a native marker file
  `<filesDir>/logs/.capture-on` that the native reader reads before Flutter
  starts. The app re-aligns the marker with the saved choice at every start.
* Toggling never touches the tunnel or the cores (no restart, no
  reconnect): the process stdout/stderr pipe is always drained; the switch
  only decides whether lines reach the disk.
* OFF: nothing is written; the capture files and the Lantern/Radiance log
  dir are deleted; the Linux privilege helper writes to `/dev/null`.
* The last `psiphon can leave from` line is kept **in memory** either way,
  so the Psiphon region list keeps working with capture off.

## Storage budget
| Store | Limit | Cleanup |
|---|---|---|
| `logs/core-log.txt` + `core-log.1.txt` (all cores of the process) | 1 MiB per file, 1 rotation → ≤ 2 MiB | deleted at every app start (v4.34 decree), on Clear, and when capture is turned off |
| `lantern/logs/*` (Radiance sidecar) | ≤ 6 MiB, files ≤ 7 days | swept at app start and before each sidecar start; all deleted when capture is off |
| `logs/helper-log.txt` (Linux helper) | ≤ 1 MiB | truncated at each helper start past the limit; deleted at start when capture is off |
| `aethone-crash.txt` (Android) | 64 KiB | dropped at start past the limit |
| **Aggregate** | **≤ 9 MiB (< 10 MiB)** | |

The capture never survives the app session (decree v4.34 kept), so the
7-day rule only applies to side logs. Writes run on the native reader
thread (never the UI thread); a write failure (full disk) drops the line
and keeps draining (Android previously stopped draining, which could block
the cores). The log page polls every 2 s only while it is on screen and
capture is on.

## Redaction
Every captured line is redacted on write (Kotlin `CoreLogSink`, C++
`core_log_text.cpp`) and again on read (Dart `CoreLogReader.redact`):
URL `user:pass@`, Tor `Socks5ProxyPassword/Username`, `password|token|
secret|api_key|private_key|license|auth = …`, `Bearer …`, PEM private
keys. Shared vectors: `test/fixtures/core_log_redaction_vectors.tsv`.

## Tests
* Dart `test/core_log_capture_test.dart` — default off, persistence,
  push to native, redaction vectors, egress with capture off, no session
  impact, log page switch.
* JVM `CoreLogSinkTest` — off drains without writing, on/off, restart,
  rotation + cap, 50 core restarts bounded, chunk-split redaction, sweep
  (age, size, nothing outside the dir).
* Desktop host `desktop_shared/tests/core_log_text_test.cpp` (CI step
  «Desktop C++ host tests») — the same vectors.
* Device: NOT TESTED.
