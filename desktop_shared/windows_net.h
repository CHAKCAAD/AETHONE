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
#include <vector>

namespace aethone {
namespace winnet {

// The fixed Wintun adapter GUID BuildZeptunToml hands zeptun.
extern const char kTunGuidText[];

// ---- PAC ----
// Starts (or re-targets) the loopback PAC server; its script
// (proxy_text.h BuildPacScript) sends traffic to the system-proxy FRONT at
// `frontPort`. Returns the HTTP port, or 0 with *err set.
int PacServerStart(int frontPort, std::string* err);
void PacServerStop();
// r32 — the routing area's [direct] domain suffixes the PAC keeps DIRECT
// (served live: the next PAC fetch sees a change). Round 32 routing: the
// Windows tunnel now passes an EMPTY list (a browser's own DIRECT resolves
// through zeptun's fake-ip table and lands in Wintun); the FRONT dials those
// names over the physical uplink instead (SetFrontDirectRoutes).
void SetPacDirectSuffixes(const std::vector<std::string>& suffixes);
std::vector<std::string> PacDirectSuffixes();

// ---- r32: the system-proxy FRONT ----
// One loopback port speaking HTTP proxy (CONNECT + absolute-form, for
// WinHTTP/Qt apps such as Telegram Desktop) AND SOCKS5 (sniffed per
// connection), forwarding every request to the core's SOCKS5 listener at
// `corePort` with the client's own target (names stay names). Idempotent;
// a second start re-targets. Resets its byte counters on a fresh start.
// Phase 2 — Traffic Analytics hook for the system-proxy front: called on
// the request's own thread with byte DELTAS (app = the attributed exe path,
// "" unknown; route = the policy tunnel id or "direct"; newFlow on the
// first report of a request). nullptr = no metering (and no extra owner
// lookups).
using FrontMeterFn = void (*)(const std::string& app, const std::string& route,
                              const std::string& domain, uint64_t up, uint64_t down,
                              bool newFlow);
void SetFrontMeter(FrontMeterFn fn);
// SDM S3.5 — the data-quota check of the front: asked once per request
// (CONNECT / absolute-form / SOCKS5) with the client's loopback port and the
// front's port, BEFORE any routing decision or dial; true = refuse the
// request (the client gets the front's normal failure answer). nullptr =
// no check (and no extra owner lookup).
using FrontQuotaFn = bool (*)(uint16_t clientPort, uint16_t serverPort);
void SetFrontQuota(FrontQuotaFn fn);

int ProxyFrontStart(int corePort, std::string* err);
// Round 32 routing (Iran profile): the routing area's rules text (the
// country profile + the user's [direct] list, proxy_text.h ParseRouteRules).
// A [direct] match that no [block] rule overrides is dialled BY THE FRONT
// over the physical uplink (physical-adapter DNS, IP_UNICAST_IF), never by
// the core: the core's own direct socket would re-enter Wintun and loop.
// Applies to the next request (live). An empty / rule-less text clears it.
void SetFrontDirectRoutes(const std::string& routesText);
void ProxyFrontStop();
int ProxyFrontPort();
// Bytes carried since the front's start: up = client -> core, down = back.
void ProxyFrontCounters(int64_t* up, int64_t* down);

// ---- bypass relay ----
// Starts the loopback SOCKS5 relay (idempotent). Returns its port, or 0 with
// *err set.
// Kill Switch: while on, the bypass relay accepts only this process's own
// clients (zeptun's in-process direct dials); others are closed at accept.
void SetRelayOwnProcessOnly(bool on);
// Kill Switch stage 2 — the Wintun adapter's LUID (the fixed kTunGuid),
// 0 when the adapter is not present.
uint64_t TunAdapterLuid();
// TGP — the interface index of the best physical IPv4 default route (never
// the Wintun adapter), 0 when none: the Telegram Proxy's IP_UNICAST_IF pin
// (sent to the sidecar as "IFINDEX <n>"; the bypass relay uses the same).
uint32_t PhysicalIfIndexV4();
// TGP CF DNS addendum — the IPv4 DNS servers configured on interface
// `ifIndex` (GetAdaptersAddresses FirstDnsServerAddress), dotted, in order,
// unfiltered (telegram_proxy_text FilterDnsServers drops loopback, fake-ip,
// link-local, ... and the TUN's own addresses). Empty for index 0.
std::vector<std::string> DnsServersV4Of(uint32_t ifIndex);
// Every IPv4 address belonging to the Wintun adapter: its unicast addresses
// and its DNS servers (zeptun's fake-ip resolver). Empty when absent.
std::vector<std::string> TunAdapterAddressesV4();
int BypassRelayStart(std::string* err);
void BypassRelayStop();
int BypassRelayPort();

// ---- TUN adapter ----
// Interface metric 1 on the Wintun adapter (v4 + v6). Best effort; returns
// "" on success or the honest error.
std::string SetTunInterfaceMetric();

}  // namespace winnet
}  // namespace aethone
