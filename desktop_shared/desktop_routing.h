// desktop_routing.h — the LIVE routing state shared by the Windows TUN
// (zeptun route callback) and the system-proxy front (portable C++17; host
// tests in desktop_shared/tests/route_policy_test.cpp).
//
// One process-wide policy (route_policy.h) is installed per session and can
// be replaced while connected (hybridRoutingUpdate / setDirectRoutes): new
// flows use the new policy at once, established flows keep the route they
// opened on — the Android HybridRouter contract.
//
// zeptun route layout on Windows (fixed for one TUN session):
//   route 0          = tunnel 0 (the protocol's default listener)
//   route 16+(i-1)   = tunnel i, i >= 1 (the hybrid second route)
//   route 16+(n-1)   = the loopback bypass relay ("direct": a SOCKS5 server
//                      whose sockets are pinned to the physical uplink),
//                      n = tunnel count, when the relay is up
// Anything the layout cannot carry is REJECTED (fail-closed), never sent
// to another route and never dialled direct by zeptun itself.
#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "route_policy.h"

namespace aethone {
namespace routing {

struct RoutingConfig {
  std::string hybridJson;  // "" for a single-tunnel protocol
  AppMode appMode = AppMode::kAll;
  std::vector<std::string> apps;
  std::string routesText;  // routing area ([direct] / [block])
  int defaultPort = 0;
};

// Builds and installs the live policy (never fails; see rejected()).
void Install(const RoutingConfig& cfg);
// Replaces only the hybrid document of the live config (the Android
// `update` contract: "not-running" with no live policy, "profile-mismatch"
// when the profile or its tunnels differ). "" on success.
std::string UpdateHybrid(const std::string& hybridJson);
// Replaces only the routing-area text of the live config.
void UpdateRoutes(const std::string& routesText);
// TGP: the built-in forced-direct images (native, never from Dart): applied
// to every policy built from now on AND to the live one at once (new flows
// decide with it; established flows keep their route). Survives Clear().
void SetForcedDirect(const std::vector<std::string>& images);
std::vector<std::string> ForcedDirect();
// Drops the live policy (session end) and resets the counters.
void Clear();
std::shared_ptr<const Policy> Current();
RoutingConfig CurrentConfig();

// zeptun answers.
constexpr uint32_t kRouteDefault = 0;
constexpr uint32_t kRouteReject = 3;
constexpr uint32_t kRouteBase = 16;

struct Layout {
  int tunnels = 1;       // tunnels routed (route 0 + extra servers)
  bool relay = false;    // the bypass relay is the last route server
};
// The route-server list for zeptun_set_route_servers ("" = none).
std::string RouteServersText(const Policy& p, int relayPort, Layout* out);
// One decision as a zeptun answer under `layout`. `udp` is kept for the
// ABI: since phase 2 the bypass relay serves UDP ASSOCIATE as well, so a
// direct UDP flow goes to the relay like TCP (formerly rejected; the app fell
// back — QUIC to TCP — instead of hanging on a dead association).
uint32_t ZeptunAnswer(const Decision& d, const Layout& layout, bool udp);

// ---- counters (hybridRoutingStatus) ----
void CountDecision(const Policy& p, const Decision& d);
void CountUnattributed();
// The status map as JSON (keys of HybridRouter.status on Android plus
// `direct`, `appMode` and `appRoutingSupported` = true on Windows).
std::string StatusJson(bool live);

}  // namespace routing
}  // namespace aethone
