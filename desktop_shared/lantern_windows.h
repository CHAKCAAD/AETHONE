// AETHONE round 32 — Lantern on Windows: the LanternSidecar.kt twin.
//
// lantern.exe (native/lanternbridge/cmd/lanternsidecar, cross-built by
// windows-installer.yml from the SAME pinned Radiance + the SAME
// scripts/radiance-socks-auth.patch as the Android liblantern.so) runs as
// a console-less child of aethone.exe:
//
//  * CreateProcessW(CREATE_NO_WINDOW | CREATE_SUSPENDED), assigned to its
//    OWN kill-on-close job before it runs a single instruction (on top of
//    main.cpp's process-wide job), so it can never outlive the app;
//  * the stdout/stderr pipe is the ONLY handle it inherits
//    (PROC_THREAD_ATTRIBUTE_HANDLE_LIST); a reader thread forwards it into
//    the core log (fd 2) and follows the LANTERN_STATE= markers
//    (readiness: connecting / connected / failed) and the last line;
//  * a random 24-byte bearer token + an app-chosen free loopback port for
//    the control socket (Lantern server list / selection), exactly the
//    Kotlin contract; the session-auth secret FILE (Family Shield) is
//    passed through when the walk armed one;
//  * --bypass-physical: the sidecar's own dials skip AETHONE's TUN (see
//    bypassproxy.go); zeptun's strict WFP filters permit lantern.exe
//    (allow_app) and the orphan reaper knows it (ReapChildCores);
//  * stop: POST /shutdown on the control socket (Radiance shuts down
//    cleanly — the SIGTERM twin), then TerminateProcess after 3 s, then the
//    job handle closes (kill-on-close reaps anything left).
//
// Every call is thread-safe. Start/Stop/Control BLOCK (seconds): the glue
// layer runs them off the platform thread.
#pragma once

#ifdef _WIN32

#include <cstdint>
#include <string>

namespace aethone {
namespace lantern {

struct WinStartOptions {
  int port = 1822;
  std::string dataDir;        // UTF-8; created when missing
  std::string locale;
  int connectTimeout = 180;
  std::string location;       // ISO alpha-2 or ""
  std::string routesFile;     // passed only when the file exists
  std::string socksAuthFile;  // passed only when the file exists
  // S3.10 (item 16) — «Lantern over WARP»: 127.0.0.1:<port> of the WARP
  // listener (`--upstream-socks`); "" = standalone Lantern.
  std::string upstreamSocks;
};

// "" on success, the honest reason otherwise (e.g. lantern.exe missing).
std::string Start(const WinStartOptions& options);
// Idempotent. Graceful first, then forced; records the exit code.
void Stop();

struct WinStatus {
  bool running = false;
  bool hasExitCode = false;
  int64_t exitCode = 0;
  std::string state;     // starting | connecting | connected | failed | ""
  std::string lastLine;  // the sidecar's last log line
  std::string error;     // the LANTERN_STATE=failed error text
  int port = 0;          // the SOCKS port of the running sidecar
};
WinStatus GetStatus();

// One request on the control socket (JSON line out, JSON line back).
// false + *err when the sidecar is not running or the socket fails.
bool Control(const std::string& method, const std::string& path,
             const std::string& bodyJson, std::string* reply,
             std::string* err);

}  // namespace lantern
}  // namespace aethone

#endif  // _WIN32
