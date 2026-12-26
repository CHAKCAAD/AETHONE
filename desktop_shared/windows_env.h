// windows_env.h — Windows parity phase 2: the environment signals the
// Dart engines already ask for (IapeHub.readContext / readPower /
// processCpuMs), answered natively on Windows instead of «unknown».
//
//  * NetworkContextJson — the UNDERLYING network (never the Wintun adapter):
//    transport class, IPv4 / global IPv6 presence, metered (Windows' own
//    connection-cost API — the user's "metered connection" switch) and the
//    salted opaque id (env_text.h). No SSID / BSSID / MAC is ever read.
//  * PowerStateJson — battery saver (SYSTEM_POWER_STATUS.SystemStatusFlag)
//    and AC power; a desktop with no battery reports charging = true.
//  * ProcessCpuMs — kernel + user time of aethone.exe (the in-process
//    aether core included; child cores excluded, like Android).
// Windows-only (compiled by windows/runner/CMakeLists.txt).
#pragma once

#include <cstdint>
#include <string>

namespace aethone {
namespace winenv {

// {"transport":…,"id":…|null,"ipv4":bool,"ipv6":bool,"metered":bool}
std::string NetworkContextJson(const std::string& filesDir);
}  // namespace winenv
namespace netwatch { struct Snapshot; }
namespace winenv {
// Phase 3 — the network watcher's snapshot of the underlying network.
bool ReadSnapshot(const std::string& filesDir, netwatch::Snapshot* out);
// {"saver":bool,"charging":bool} or "{}" when unreadable.
std::string PowerStateJson();
int64_t ProcessCpuMs();

}  // namespace winenv
}  // namespace aethone
