// AETHONE round 32 — Lantern on Windows: the pure (portable C++17) half of
// the LanternSidecar.kt port. Argument building, Windows command-line
// quoting, the control-socket request line and the sidecar's state markers
// live here so the host tests (desktop_shared/tests/lantern_text_test.cpp,
// scripts/check_proxy_text.sh) cover them without Windows. The process
// half (CreateProcessW, the job object, the pipe reader, the control
// socket) is desktop_shared/lantern_windows.cpp.
#pragma once

#include <string>
#include <vector>

namespace aethone {
namespace lantern {

// The bundled binary's file name (beside aethone.exe).
extern const char kLanternExe[];
// LanternSidecar.kt / TransportModes.lantern: the loopback SOCKS port.
constexpr int kDefaultSocksPort = 1822;

struct StartArgs {
  std::string exe;            // absolute path of lantern.exe
  std::string dataDir;        // --data-dir
  std::string logDir;         // --log-dir (dataDir\logs)
  int socksPort = kDefaultSocksPort;
  int controlPort = 0;        // app-chosen free loopback port
  std::string controlToken;   // 48 hex chars
  std::string locale;         // e.g. fa-IR
  int connectTimeout = 180;   // clamped 30..300
  std::string location;       // ISO alpha-2 or "" (auto)
  std::string routesFile;     // "" = none (caller checks the file exists)
  std::string socksAuthFile;  // "" = no loopback gate
  bool bypassPhysical = true; // Windows: the sidecar's own TUN bypass
  // S3.10 (item 16) — «Lantern over WARP»: the loopback SOCKS5 listener
  // every Radiance dial is chained through (`--upstream-socks`). Only a
  // 127.0.0.1:<port> value is ever passed ([NormalizeUpstream]); when set,
  // --bypass-physical is NOT passed (the sidecar refuses both together —
  // its only dials are to that loopback listener).
  std::string upstreamSocks;
};

// S3.10 (item 16) — "127.0.0.1:<1..65535>" as given; anything else "".
std::string NormalizeUpstream(const std::string& raw);

// 30..300, like LanternSidecar.kt's coerceIn.
int ClampConnectTimeout(int seconds);
// "ir" -> "IR"; anything that is not exactly two ASCII letters -> "".
std::string NormalizeLocation(const std::string& raw);
// argv[1..] exactly as LanternSidecar.kt builds it (+ --bypass-physical).
std::vector<std::string> BuildArgs(const StartArgs& a);
// One argument quoted for CommandLineToArgvW / the MSVC CRT parser.
std::string QuoteWindowsArg(const std::string& arg);
// "<exe>" arg1 arg2 ... (every element quoted as needed).
std::string BuildCommandLine(const StartArgs& a);

// The control request: one JSON line {token, method, path[, body]} + '\n'.
// `bodyJson` is inserted verbatim only when it is a JSON object ({...});
// anything else is dropped (the sidecar treats a missing body as empty).
std::string BuildControlRequest(const std::string& token,
                                const std::string& method,
                                const std::string& path,
                                const std::string& bodyJson);
// JSON string escaping (quotes, backslash, control chars).
std::string JsonEscape(const std::string& raw);

// The sidecar's state markers (main.go): LANTERN_STATE=connecting /
// connected / failed. Returns the new state, or "" when the line carries
// none. A "failed" line also fills *error with its error="…" text.
std::string ParseStateLine(const std::string& line, std::string* error);

// 48 lowercase hex chars from 24 random bytes.
std::string HexToken(const unsigned char* bytes, size_t n);

}  // namespace lantern
}  // namespace aethone
