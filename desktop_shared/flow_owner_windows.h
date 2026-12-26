// flow_owner_windows.h — Windows parity: WHO owns a connection.
//
// Android attributes a TUN flow with ConnectivityManager
// .getConnectionOwnerUid(); Windows has the same truth in the IP Helper
// owner tables (GetExtendedTcpTable / GetExtendedUdpTable with
// *_OWNER_PID): every socket's local/remote endpoint with its owning PID.
//
//  * A TUN flow: the app's socket is bound to the Wintun address
//    (172.19.0.1) with the flow's source port — zeptun's route callback
//    hands exactly that 5-tuple, so (local addr, local port) finds the row.
//  * A proxied request: the app's socket is 127.0.0.1:<client port> ->
//    127.0.0.1:<front port> — the front's accepted peer port finds it.
//
// PID → image path through QueryFullProcessImageNameW
// (PROCESS_QUERY_LIMITED_INFORMATION works for every user process and most
// services without elevation). Both lookups are cached: the owner tables
// are re-read at most every kTableTtlMs on a miss, image paths live for
// kPathTtlMs keyed by PID + process creation time (PID reuse safe).
//
// Windows-only (compiled by windows/runner/CMakeLists.txt).
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace aethone {
namespace winnet {

// Lower-cased full image path of the process owning the IPv4 TCP/UDP socket
// bound to localAddr:localPort (network byte order address, host order
// port). For TCP `remotePort` (host order, 0 = any) narrows the match.
// "" when unknown (raced away, access denied, table read failed).
std::string FlowOwnerPath(bool tcp, const uint8_t localAddr[4], uint16_t localPort,
                          uint16_t remotePort);

// The owner of a loopback client connected to one of OUR listeners.
std::string LoopbackClientOwnerPath(uint16_t clientPort, uint16_t serverPort);

// SDM S3.5 — the owner a QUOTA decision may rely on (owner_match.h): ""
// unless exactly one process owns a matching socket; family 4 or 6
// (localAddr = 4 or 16 bytes, network order); never AETHONE itself.
std::string FlowOwnerPathStrict(int family, bool tcp, const uint8_t* localAddr, uint16_t localPort,
                                uint16_t remotePort);
// the same for a loopback client of one of our listeners (the front)
std::string LoopbackClientOwnerPathStrict(uint16_t clientPort, uint16_t serverPort);

// The image path of a PID (lower-cased UTF-8, cached), "" on failure.
std::string ProcessPath(uint32_t pid);

// Counters for the status surface.
struct OwnerStats {
  int64_t lookups;
  int64_t hits;
  int64_t tableReads;
};
OwnerStats ReadOwnerStats();

// ---- the app picker (the `installedApps` channel on Windows) ----
struct DesktopApp {
  std::string path;   // lower-cased full image path (the rule value)
  std::string label;  // FileDescription, else the file name
  bool system = false;  // under %SystemRoot%
  bool running = false;
};
// Running processes + the App Paths registry + Start-menu-registered
// uninstall icons, de-duplicated by path, sorted by label.
std::vector<DesktopApp> ListDesktopApps();
// Phase 2 — a display label for an executable path (Traffic Analytics).
std::string AppLabel(const std::string& path);

}  // namespace winnet
}  // namespace aethone
