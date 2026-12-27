// desktop_routing.cpp — see desktop_routing.h. Portable C++17.
#include "desktop_routing.h"

#include <map>
#include <mutex>

namespace aethone {
namespace routing {

namespace {

std::mutex g_mutex;
std::shared_ptr<const Policy> g_policy;
RoutingConfig g_cfg;
bool g_installed = false;

std::mutex g_count_mutex;
std::map<std::string, int64_t> g_routed;  // tunnel id -> new flows
std::map<std::string, int64_t> g_hits;    // rule id -> new flows
int64_t g_direct = 0;
int64_t g_refused = 0;
int64_t g_unattributed = 0;

std::mutex g_forced_mutex;
std::vector<std::string> g_forced;  // TGP: built-in forced-direct images

std::shared_ptr<const Policy> BuildFrom(const RoutingConfig& c) {
  std::vector<std::string> forced;
  {
    std::lock_guard<std::mutex> lock(g_forced_mutex);
    forced = g_forced;
  }
  return Policy::Build(c.hybridJson, c.defaultPort, c.appMode, c.apps, c.routesText, forced);
}

}  // namespace

void Install(const RoutingConfig& cfg) {
  auto p = BuildFrom(cfg);
  std::lock_guard<std::mutex> lock(g_mutex);
  g_cfg = cfg;
  g_policy = std::move(p);
  g_installed = true;
}

std::string UpdateHybrid(const std::string& hybridJson) {
  RoutingConfig next;
  std::shared_ptr<const Policy> cur;
  {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_installed || !g_policy) return "not-running";
    next = g_cfg;
    cur = g_policy;
  }
  next.hybridJson = hybridJson;
  auto p = BuildFrom(next);
  // The TUN's route layout was fixed at start: the profile and its tunnels
  // must be the same ones (Android HybridRouter.update contract).
  bool same = p->profile() == cur->profile() && p->tunnels().size() == cur->tunnels().size();
  for (size_t i = 0; same && i < p->tunnels().size(); ++i) {
    same = p->tunnels()[i].id == cur->tunnels()[i].id &&
           p->tunnels()[i].port == cur->tunnels()[i].port;
  }
  if (!same) return "profile-mismatch";
  std::lock_guard<std::mutex> lock(g_mutex);
  g_cfg = next;
  g_policy = std::move(p);
  return "";
}

void UpdateRoutes(const std::string& routesText) {
  RoutingConfig next;
  {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_installed) return;
    next = g_cfg;
  }
  next.routesText = routesText;
  auto p = BuildFrom(next);
  std::lock_guard<std::mutex> lock(g_mutex);
  g_cfg = next;
  g_policy = std::move(p);
}

void SetForcedDirect(const std::vector<std::string>& images) {
  {
    std::lock_guard<std::mutex> lock(g_forced_mutex);
    if (g_forced == images) return;
    g_forced = images;
  }
  // rebuild the live policy (same config) so new flows see it at once
  RoutingConfig next;
  {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_installed) return;
    next = g_cfg;
  }
  auto p = BuildFrom(next);
  std::lock_guard<std::mutex> lock(g_mutex);
  if (!g_installed) return;
  g_policy = std::move(p);
}

std::vector<std::string> ForcedDirect() {
  std::lock_guard<std::mutex> lock(g_forced_mutex);
  return g_forced;
}

void Clear() {
  {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_policy.reset();
    g_cfg = RoutingConfig{};
    g_installed = false;
  }
  std::lock_guard<std::mutex> lock(g_count_mutex);
  g_routed.clear();
  g_hits.clear();
  g_direct = g_refused = g_unattributed = 0;
}

std::shared_ptr<const Policy> Current() {
  std::lock_guard<std::mutex> lock(g_mutex);
  return g_policy;
}

RoutingConfig CurrentConfig() {
  std::lock_guard<std::mutex> lock(g_mutex);
  return g_cfg;
}

std::string RouteServersText(const Policy& p, int relayPort, Layout* out) {
  Layout l;
  std::string text;
  const auto& ts = p.tunnels();
  // At most 4 route servers (ZEPTUN_MAX_ROUTES); keep one for the relay.
  const size_t maxExtra = relayPort > 0 ? 3 : 4;
  size_t extra = 0;
  for (size_t i = 1; i < ts.size() && extra < maxExtra; ++i, ++extra) {
    if (!text.empty()) text += ",";
    text += ts[i].host + ":" + std::to_string(ts[i].port);
  }
  l.tunnels = static_cast<int>(1 + extra);
  if (relayPort > 0) {
    if (!text.empty()) text += ",";
    text += "127.0.0.1:" + std::to_string(relayPort);
    l.relay = true;
  }
  if (out) *out = l;
  return text;
}

uint32_t ZeptunAnswer(const Decision& d, const Layout& layout, bool udp) {
  switch (d.kind) {
    case Decision::Kind::kTunnel:
      if (d.tunnel == 0) return kRouteDefault;
      if (d.tunnel > 0 && d.tunnel < layout.tunnels) {
        return kRouteBase + static_cast<uint32_t>(d.tunnel - 1);
      }
      return kRouteReject;
    case Decision::Kind::kDirect:
      // Phase 2: the relay speaks UDP ASSOCIATE too (pinned to the
      // physical uplink), so a direct UDP flow really leaves direct.
      (void)udp;
      if (!layout.relay) return kRouteReject;
      return kRouteBase + static_cast<uint32_t>(layout.tunnels - 1);
    case Decision::Kind::kRefuse:
      return kRouteReject;
  }
  return kRouteReject;
}

void CountDecision(const Policy& p, const Decision& d) {
  std::lock_guard<std::mutex> lock(g_count_mutex);
  switch (d.kind) {
    case Decision::Kind::kTunnel:
      if (d.tunnel >= 0 && static_cast<size_t>(d.tunnel) < p.tunnels().size()) {
        ++g_routed[p.tunnels()[static_cast<size_t>(d.tunnel)].id];
      }
      break;
    case Decision::Kind::kDirect:
      ++g_direct;
      break;
    case Decision::Kind::kRefuse:
      ++g_refused;
      break;
  }
  if (!d.ruleId.empty() && g_hits.size() < 4096) ++g_hits[d.ruleId];
}

void CountUnattributed() {
  std::lock_guard<std::mutex> lock(g_count_mutex);
  ++g_unattributed;
}

std::string StatusJson(bool live) {
  auto p = Current();
  std::string o = "{";
  o += "\"live\":" + std::string(live && p ? "true" : "false");
  o += ",\"profile\":";
  o += p && !p->profile().empty() ? "\"" + JsonEscape(p->profile()) + "\"" : "null";
  o += ",\"tunnels\":";
  if (p && !p->profile().empty()) {
    o += "[";
    for (size_t i = 0; i < p->tunnels().size(); ++i) {
      o += (i ? ",\"" : "\"") + JsonEscape(p->tunnels()[i].id) + "\"";
    }
    o += "]";
  } else {
    o += "null";
  }
  o += ",\"activeRules\":" + std::to_string(p ? p->activeRules() : 0);
  o += ",\"rejected\":[";
  if (p) {
    for (size_t i = 0; i < p->rejected().size(); ++i) {
      o += (i ? "," : "") + std::string("{\"id\":\"") + JsonEscape(p->rejected()[i].first.id) +
           "\",\"reason\":\"" + JsonEscape(p->rejected()[i].second) + "\"}";
    }
  }
  o += "]";
  const char* mode = "all";
  if (p && p->appMode() == AppMode::kAllow) mode = "allow";
  if (p && p->appMode() == AppMode::kDisallow) mode = "disallow";
  o += ",\"appMode\":\"" + std::string(mode) + "\"";
  std::lock_guard<std::mutex> lock(g_count_mutex);
  o += ",\"routed\":{";
  bool first = true;
  for (const auto& kv : g_routed) {
    o += (first ? "\"" : ",\"") + JsonEscape(kv.first) + "\":" + std::to_string(kv.second);
    first = false;
  }
  o += "},\"hits\":{";
  first = true;
  for (const auto& kv : g_hits) {
    o += (first ? "\"" : ",\"") + JsonEscape(kv.first) + "\":" + std::to_string(kv.second);
    first = false;
  }
  o += "}";
  o += ",\"direct\":" + std::to_string(g_direct);
  o += ",\"refused\":" + std::to_string(g_refused);
  o += ",\"unattributed\":" + std::to_string(g_unattributed);
  o += ",\"appRoutingSupported\":true,\"error\":null}";
  return o;
}

}  // namespace routing
}  // namespace aethone
