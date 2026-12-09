// AETHONE r31 — the Windows network companions of the whole-device tunnel.
//
// Windows-only (compiled by windows/runner/CMakeLists.txt; the Linux runner
// never sees this file). Three pieces, all user-space, all inside
// aethone.exe so the zeptun strict-route WFP filters (which permit
// aethone.exe itself) never block them:
//
//  1. THE PAC SERVER — the system-proxy companion done right. The v4.40
//     companion wrote the WinInet value `socks=127.0.0.1:<port>`. Chromium
//     (Chrome / Edge) parses a WinInet `socks=` entry as SOCKS **v4** with
//     LOCAL name resolution, while Firefox reads the same entry as SOCKS v5;
//     the cores' listeners speak SOCKS5 only — exactly the owner's report
//     (Psiphon-over-Warp works in Firefox, not in Edge; Aether browsers get
//     no traffic while Telegram, which ignores the system proxy, works).
//     Now the OS proxy is an AUTO-CONFIG URL served from 127.0.0.1 whose
//     script answers `SOCKS5 127.0.0.1:<port>; DIRECT` — every PAC engine
//     (WinINet/WinHTTP, Chromium, Firefox) reads SOCKS5 as SOCKS5 with
//     REMOTE name resolution, and DIRECT (still inside the TUN) is the
//     fallback should the listener hiccup.
//
//  2. THE BYPASS RELAY — the missing Windows routing exemption for the
//     `-only` families (tor alone / psiphon alone). Windows has no per-
//     process route, so instead of exempting the core process from the TUN
//     the core is given an UPSTREAM PROXY (aether's own --upstream, which
//     tor-only hands to arti's channel proxy and psiphon-only hands to
//     psiphon-tunnel-core as UpstreamProxyURL): a loopback SOCKS5 server
//     whose outbound sockets are pinned to the PHYSICAL default interface
//     with IP_UNICAST_IF / IPV6_UNICAST_IF (the same technique WireGuard
//     for Windows uses for its own UDP socket). Loopback never enters the
//     TUN, and the pinned sockets never take the TUN's 0/1 + 128/1 routes.
//     Names are resolved over the physical interface's own DNS servers
//     (never the TUN's fake-ip resolver), with public fallbacks.
//
//  3. THE TUN METRIC — the adapter gets interface metric 1 so Windows
//     prefers it for name resolution and source selection.
#pragma once

#include <cstdint>
#include <string>

namespace aethone {
namespace winnet {

// The fixed Wintun adapter GUID BuildZeptunToml hands zeptun.
extern const char kTunGuidText[];

// ---- PAC ----
// The proxy auto-config script for the SOCKS5 listener at `socksPort`
// (pure; exposed for the build-time self-check).
std::string BuildPacScript(int socksPort);
// Starts (or re-targets) the loopback PAC server. Returns the HTTP port, or
// 0 with *err set.
int PacServerStart(int socksPort, std::string* err);
void PacServerStop();

// ---- bypass relay ----
// Starts the loopback SOCKS5 relay (idempotent). Returns its port, or 0 with
// *err set.
int BypassRelayStart(std::string* err);
void BypassRelayStop();
int BypassRelayPort();

// ---- TUN adapter ----
// Interface metric 1 on the Wintun adapter (v4 + v6). Best effort; returns
// "" on success or the honest error.
std::string SetTunInterfaceMetric();

}  // namespace winnet
}  // namespace aethone
