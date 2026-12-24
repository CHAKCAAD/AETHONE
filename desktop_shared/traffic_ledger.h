// traffic_ledger.h — Windows parity phase 2: Traffic Analytics on Windows
// (portable C++17; host tests in desktop_shared/tests/traffic_ledger_test.cpp).
//
// The Android TrafficMeter + TrafficStore pair (docs/traffic-analytics.md)
// re-built for the desktop engine, with the SAME Flutter contract
// (trafficQuery / trafficLive / trafficConfig / trafficClear):
//
//  * sources — the patched zeptun meter callback (per TCP flow, deltas,
//    route index) for the TUN, and the system-proxy front's own byte counts
//    (per request) for the System Proxy mode. The app of a flow is the
//    executable the routing engine attributed (IP Helper owner tables),
//    `~unattributed` when unknown; tunnel bytes the meter cannot see (UDP,
//    DNS) are booked as `~unmeasured` from the TUN counters, never guessed
//    onto an app.
//  * storage — hour rows (profile, route, app → up, down, flows), 2-second
//    peak / active-second rows (total / per route / per app) and, when the
//    user allows it, per-domain hour rows; flushed to one TSV file in the
//    app's files dir every 15 s and at session end; retention in days.
//    Hour granularity is kept for the whole retention (the Android day
//    compaction is a storage optimisation, not a contract difference).
#pragma once

#include <cstdint>
#include <functional>
#include <map>
#include <mutex>
#include <string>
#include <tuple>
#include <vector>

namespace aethone {
namespace traffic {

constexpr int64_t kHourMs = 3600000;
constexpr int64_t kDayMs = 86400000;
extern const char* const kUnattributed;  // "~unattributed"
extern const char* const kUnmeasured;    // "~unmeasured"

struct Usage {
  int64_t up = 0, down = 0, flows = 0;
};
struct Rate {
  int64_t peakDown = 0, peakUp = 0, activeS = 0;
};

class Ledger {
 public:
  // ---- config (persisted by the caller through Save/Load) ----
  bool enabled = true;
  bool domains = true;
  int retentionDays = 90;

  // ---- session ----
  // routeIds[0] is route 0 (the default tunnel); a flow on zeptun route n
  // books to routeIds[n] (the last one is "direct" when the relay rides).
  void Begin(const std::string& profile, const std::vector<std::string>& routeIds, int64_t nowMs);
  void End(int64_t nowMs);
  bool running() const;

  // ---- TUN (zeptun) ----
  // From the route callback: the attributed app + the fake-IP name.
  void FlowOpen(int proto, uint16_t sport, const std::string& app, const std::string& domain,
                int64_t nowMs);
  void Meter(int proto, uint16_t sport, int route, uint64_t up, uint64_t down, bool closed,
             int64_t nowMs);
  // ---- System Proxy front ----
  void Add(const std::string& app, const std::string& routeId, const std::string& domain,
           uint64_t up, uint64_t down, bool newFlow, int64_t nowMs);

  // ---- the sampler: every ~1-2 s while running ----
  // tunUp / tunDown: the TUN's cumulative upstream counters (< 0 = none).
  void Tick(int64_t nowMs, int64_t tunUp, int64_t tunDown);

  // ---- Smart Data Manager tap (S2) ----
  // Called (under the ledger lock: keep it cheap) for every booked TUN
  // (proxyFront=false) or System Proxy front (proxyFront=true) report with
  // bytes. The SDM keeps TUN reports as a fallback only (ETW sees the same
  // flows) and adds the front's (ETW sees them as local). Unset = no cost.
  std::function<void(bool proxyFront, const std::string& app, uint64_t up, uint64_t down, int64_t nowMs)> sdmTap;

  // ---- reads ----
  std::string QueryJson(const std::string& queryJson) const;
  std::string LiveJson() const;
  std::string ConfigJson() const;
  std::string ExportCsv() const;
  std::string ExportJson() const;
  void Clear();
  void Prune(int64_t nowMs);

  // ---- persistence ----
  std::string Serialize() const;
  bool Deserialize(const std::string& text);
  bool dirty() const;
  void MarkClean();

 private:
  using UKey = std::tuple<int64_t, std::string, std::string, std::string>;  // t, profile, route, app
  using DKey = std::tuple<int64_t, std::string, std::string, std::string, std::string>;
  using RKey = std::tuple<int64_t, std::string, std::string, std::string>;  // t, profile, kind, k
  struct FlowInfo {
    std::string app, domain;
    bool counted = false;
    int64_t lastSeen = 0;
  };
  void BookLocked(const std::string& app, const std::string& route, const std::string& domain,
                  uint64_t up, uint64_t down, bool newFlow, int64_t nowMs);
  void CloseWindowLocked(int64_t nowMs, int64_t windowS);

  mutable std::mutex mu_;
  std::map<UKey, Usage> usage_;
  std::map<DKey, Usage> domainRows_;
  std::map<RKey, Rate> rates_;
  std::map<uint32_t, FlowInfo> flows_;  // proto<<16 | sport
  bool running_ = false;
  bool dirty_ = false;
  std::string profile_;
  std::vector<std::string> routeIds_;
  int64_t startedAt_ = 0;
  int64_t lastWindowAt_ = 0;
  std::map<std::string, std::pair<int64_t, int64_t>> winRoute_, winApp_, liveRoute_, liveApp_;
  int64_t winUp_ = 0, winDown_ = 0;
  std::vector<int64_t> liveUp_, liveDown_;  // bytes/s, newest last, <= 60
  int64_t meteredUp_ = 0, meteredDown_ = 0;
  int64_t tunBaseUp_ = -1, tunBaseDown_ = -1, unmUp_ = 0, unmDown_ = 0;
};

}  // namespace traffic
}  // namespace aethone
