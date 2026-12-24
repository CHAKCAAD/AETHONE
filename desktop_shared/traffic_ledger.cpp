// traffic_ledger.cpp — see traffic_ledger.h.
#include "traffic_ledger.h"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <set>
#include <sstream>

#include "route_policy.h"  // routing::Json / ParseJson / JsonEscape

namespace aethone {
namespace traffic {

const char* const kUnattributed = "~unattributed";
const char* const kUnmeasured = "~unmeasured";

namespace {

constexpr int64_t kWindowMs = 2000;
constexpr size_t kLivePoints = 60;
constexpr int64_t kStaleFlowMs = 10 * 60 * 1000;

std::string Q(const std::string& s) { return "\"" + routing::JsonEscape(s) + "\""; }

int64_t Num(const routing::Json& j, const std::string& key, int64_t def) {
  const routing::Json* v = j.Get(key);
  if (v == nullptr || v->type != routing::Json::Type::kNumber) return def;
  return static_cast<int64_t>(v->n);
}

int64_t FloorDiv(int64_t a, int64_t b) {
  int64_t q = a / b;
  if ((a % b != 0) && ((a < 0) != (b < 0))) --q;
  return q;
}

struct Query {
  int64_t from = 0, to = 0, bucket = kHourMs, tz = 0;
  std::string profile, app, route;
  bool appSeries = false;
};

Query ParseQuery(const routing::Json& j) {
  Query q;
  q.from = Num(j, "from", 0);
  q.to = Num(j, "to", 0);
  q.bucket = std::max<int64_t>(Num(j, "bucketMs", kHourMs), kHourMs);
  q.tz = Num(j, "tzOffsetMs", 0);
  q.profile = j.Str("profile");
  q.app = j.Str("app");
  q.route = j.Str("route");
  q.appSeries = j.Bool("appSeries", false);
  return q;
}

}  // namespace

// ------------------------------------------------------------ session --

void Ledger::Begin(const std::string& profile, const std::vector<std::string>& routeIds,
                   int64_t nowMs) {
  std::lock_guard<std::mutex> lock(mu_);
  running_ = enabled;
  profile_ = profile.empty() ? "unknown" : profile;
  routeIds_ = routeIds.empty() ? std::vector<std::string>{profile_} : routeIds;
  startedAt_ = nowMs;
  lastWindowAt_ = nowMs;
  flows_.clear();
  winRoute_.clear();
  winApp_.clear();
  liveRoute_.clear();
  liveApp_.clear();
  winUp_ = winDown_ = 0;
  liveUp_.clear();
  liveDown_.clear();
  meteredUp_ = meteredDown_ = 0;
  tunBaseUp_ = tunBaseDown_ = -1;
  unmUp_ = unmDown_ = 0;
}

void Ledger::End(int64_t nowMs) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!running_) return;
  CloseWindowLocked(nowMs, std::max<int64_t>(1, (nowMs - lastWindowAt_ + 500) / 1000));
  running_ = false;
  flows_.clear();
  liveUp_.clear();
  liveDown_.clear();
}

bool Ledger::running() const {
  std::lock_guard<std::mutex> lock(mu_);
  return running_;
}

// ------------------------------------------------------------ booking --

void Ledger::BookLocked(const std::string& app, const std::string& route,
                        const std::string& domain, uint64_t up, uint64_t down, bool newFlow,
                        int64_t nowMs) {
  const int64_t t = FloorDiv(nowMs, kHourMs) * kHourMs;
  Usage& u = usage_[UKey(t, profile_, route, app)];
  u.up += static_cast<int64_t>(up);
  u.down += static_cast<int64_t>(down);
  if (newFlow) u.flows += 1;
  if (domains && !domain.empty() && app != kUnmeasured) {
    Usage& d = domainRows_[DKey(t, profile_, route, app, domain)];
    d.up += static_cast<int64_t>(up);
    d.down += static_cast<int64_t>(down);
  }
  if (app != kUnmeasured) {
    auto& r = winRoute_[route];
    r.first += static_cast<int64_t>(up);
    r.second += static_cast<int64_t>(down);
    auto& a = winApp_[app];
    a.first += static_cast<int64_t>(up);
    a.second += static_cast<int64_t>(down);
  }
  winUp_ += static_cast<int64_t>(up);
  winDown_ += static_cast<int64_t>(down);
  dirty_ = true;
}

void Ledger::FlowOpen(int proto, uint16_t sport, const std::string& app,
                      const std::string& domain, int64_t nowMs) {
  if (proto != 6) return;  // the zeptun meter is TCP only
  std::lock_guard<std::mutex> lock(mu_);
  if (!running_) return;
  FlowInfo f;
  f.app = app.empty() ? kUnattributed : app;
  std::string d = domain;
  std::transform(d.begin(), d.end(), d.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  while (!d.empty() && d.back() == '.') d.pop_back();
  f.domain = d;
  f.lastSeen = nowMs;
  flows_[(static_cast<uint32_t>(proto) << 16) | sport] = f;
}

void Ledger::Meter(int proto, uint16_t sport, int route, uint64_t up, uint64_t down,
                   bool closed, int64_t nowMs) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!running_) return;
  const uint32_t key = (static_cast<uint32_t>(proto) << 16) | sport;
  auto it = flows_.find(key);
  FlowInfo info;
  const bool known = it != flows_.end();
  if (known) info = it->second;
  if (up == 0 && down == 0) {
    if (closed && known) flows_.erase(it);
    return;
  }
  const std::string app = known ? info.app : kUnattributed;
  const std::string routeId =
      (route >= 0 && static_cast<size_t>(route) < routeIds_.size())
          ? routeIds_[static_cast<size_t>(route)]
          : "route" + std::to_string(route);
  // One flow counted once: its first report with bytes (or its last, when
  // its open was never seen).
  bool newFlow = false;
  if (known && !info.counted) {
    newFlow = true;
    it->second.counted = true;
  } else if (!known && closed) {
    newFlow = true;
  }
  if (known) it->second.lastSeen = nowMs;
  BookLocked(app, routeId, known ? info.domain : "", up, down, newFlow, nowMs);
  if (sdmTap) sdmTap(false, app, up, down, nowMs);
  meteredUp_ += static_cast<int64_t>(up);
  meteredDown_ += static_cast<int64_t>(down);
  if (closed && known) flows_.erase(key);
}

void Ledger::Add(const std::string& app, const std::string& routeId, const std::string& domain,
                 uint64_t up, uint64_t down, bool newFlow, int64_t nowMs) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!running_ || (up == 0 && down == 0 && !newFlow)) return;
  std::string d = domain;
  std::transform(d.begin(), d.end(), d.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  BookLocked(app.empty() ? kUnattributed : app, routeId.empty() ? profile_ : routeId, d, up,
             down, newFlow, nowMs);
  if (sdmTap && (up > 0 || down > 0)) sdmTap(true, app, up, down, nowMs);
  // Front bytes never touch the TUN counters: no unmeasured share.
}

// ------------------------------------------------------------ sampler --

void Ledger::CloseWindowLocked(int64_t nowMs, int64_t windowS) {
  const int64_t t = FloorDiv(nowMs, kHourMs) * kHourMs;
  auto rate = [&](const std::string& kind, const std::string& k, int64_t up, int64_t down) {
    if (up == 0 && down == 0) return;
    Rate& r = rates_[RKey(t, profile_, kind, k)];
    r.peakUp = std::max(r.peakUp, up / windowS);
    r.peakDown = std::max(r.peakDown, down / windowS);
    r.activeS += std::min<int64_t>(windowS, 2);
    dirty_ = true;
  };
  rate("total", "", winUp_, winDown_);
  for (const auto& kv : winRoute_) rate("route", kv.first, kv.second.first, kv.second.second);
  for (const auto& kv : winApp_) rate("app", kv.first, kv.second.first, kv.second.second);
  liveUp_.push_back(winUp_ / windowS);
  liveDown_.push_back(winDown_ / windowS);
  while (liveUp_.size() > kLivePoints) liveUp_.erase(liveUp_.begin());
  while (liveDown_.size() > kLivePoints) liveDown_.erase(liveDown_.begin());
  liveRoute_ = winRoute_;
  liveApp_ = winApp_;
  winRoute_.clear();
  winApp_.clear();
  winUp_ = winDown_ = 0;
}

void Ledger::Tick(int64_t nowMs, int64_t tunUp, int64_t tunDown) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!running_) return;
  // Unmeasured = what the TUN moved minus what the meter attributed
  // (UDP + DNS + flows the meter never reported). Monotonic counters only;
  // a counter reset (new engine) re-bases instead of booking garbage.
  if (tunUp >= 0 && tunDown >= 0) {
    if (tunBaseUp_ < 0 || tunUp < tunBaseUp_ || tunDown < tunBaseDown_) {
      tunBaseUp_ = tunUp;
      tunBaseDown_ = tunDown;
      meteredUp_ = meteredDown_ = 0;
      unmUp_ = unmDown_ = 0;
    } else {
      const int64_t u = std::max<int64_t>(0, (tunUp - tunBaseUp_) - meteredUp_ - unmUp_);
      const int64_t d = std::max<int64_t>(0, (tunDown - tunBaseDown_) - meteredDown_ - unmDown_);
      if (u > 0 || d > 0) {
        unmUp_ += u;
        unmDown_ += d;
        BookLocked(kUnmeasured, "", "", static_cast<uint64_t>(u), static_cast<uint64_t>(d),
                   false, nowMs);
      }
    }
  }
  if (nowMs - lastWindowAt_ >= kWindowMs - 100) {
    CloseWindowLocked(nowMs, std::max<int64_t>(1, (nowMs - lastWindowAt_ + 500) / 1000));
    lastWindowAt_ = nowMs;
  }
  for (auto it = flows_.begin(); it != flows_.end();) {
    if (nowMs - it->second.lastSeen > kStaleFlowMs) {
      it = flows_.erase(it);
    } else {
      ++it;
    }
  }
}

// ------------------------------------------------------------ queries --

std::string Ledger::QueryJson(const std::string& queryJson) const {
  routing::Json j;
  if (!routing::ParseJson(queryJson, &j) || j.type != routing::Json::Type::kObject) {
    return "{\"error\":\"bad query\"}";
  }
  std::lock_guard<std::mutex> lock(mu_);
  auto one = [&](const Query& q) {
    const auto inScope = [&](const UKey& k) {
      const int64_t t = std::get<0>(k);
      if (t + kHourMs <= q.from || t >= q.to) return false;
      if (!q.profile.empty() && std::get<1>(k) != q.profile) return false;
      if (!q.route.empty() && std::get<2>(k) != q.route) return false;
      if (!q.app.empty() && std::get<3>(k) != q.app) return false;
      return true;
    };
    std::map<int64_t, std::tuple<int64_t, int64_t, int64_t>> series;
    std::map<std::string, std::tuple<int64_t, int64_t, int64_t, std::set<std::string>>> apps;
    std::map<std::pair<std::string, std::string>,
             std::tuple<int64_t, int64_t, int64_t, std::set<std::string>>>
        routes;
    std::map<std::string, std::map<int64_t, int64_t>> appSeries;
    int64_t up = 0, down = 0, uu = 0, ud = 0, flows = 0, rows = 0;
    for (const auto& kv : usage_) {
      if (!inScope(kv.first)) continue;
      const int64_t t = std::get<0>(kv.first);
      const std::string& app = std::get<3>(kv.first);
      const Usage& u = kv.second;
      const int64_t bk = FloorDiv(t + q.tz, q.bucket) * q.bucket - q.tz;
      auto& s = series[bk];
      const bool unm = app == kUnmeasured;
      ++rows;
      flows += u.flows;
      if (unm) {
        std::get<2>(s) += u.up + u.down;
        uu += u.up;
        ud += u.down;
        continue;
      }
      std::get<0>(s) += u.up;
      std::get<1>(s) += u.down;
      up += u.up;
      down += u.down;
      auto& a = apps[app];
      std::get<0>(a) += u.up;
      std::get<1>(a) += u.down;
      std::get<2>(a) += u.flows;
      std::get<3>(a).insert(std::get<2>(kv.first));
      auto& r = routes[{std::get<1>(kv.first), std::get<2>(kv.first)}];
      std::get<0>(r) += u.up;
      std::get<1>(r) += u.down;
      std::get<2>(r) += u.flows;
      if (app.empty() || app[0] != '~') std::get<3>(r).insert(app);
      if (q.appSeries) appSeries[app][bk] += u.up + u.down;
    }
    std::ostringstream o;
    o << "{\"series\":[";
    bool first = true;
    for (const auto& kv : series) {
      o << (first ? "" : ",") << "{\"t\":" << kv.first << ",\"up\":" << std::get<0>(kv.second)
        << ",\"down\":" << std::get<1>(kv.second) << ",\"unmeasured\":" << std::get<2>(kv.second)
        << "}";
      first = false;
    }
    o << "],\"apps\":[";
    std::vector<std::pair<std::string, std::tuple<int64_t, int64_t, int64_t, std::set<std::string>>>>
        av(apps.begin(), apps.end());
    std::stable_sort(av.begin(), av.end(), [](const auto& a, const auto& b) {
      return std::get<0>(a.second) + std::get<1>(a.second) >
             std::get<0>(b.second) + std::get<1>(b.second);
    });
    first = true;
    for (const auto& a : av) {
      o << (first ? "" : ",") << "{\"app\":" << Q(a.first) << ",\"up\":" << std::get<0>(a.second)
        << ",\"down\":" << std::get<1>(a.second) << ",\"flows\":" << std::get<2>(a.second)
        << ",\"routes\":" << std::get<3>(a.second).size() << "}";
      first = false;
    }
    o << "],\"routes\":[";
    std::vector<std::pair<std::pair<std::string, std::string>,
                          std::tuple<int64_t, int64_t, int64_t, std::set<std::string>>>>
        rv(routes.begin(), routes.end());
    std::stable_sort(rv.begin(), rv.end(), [](const auto& a, const auto& b) {
      return std::get<0>(a.second) + std::get<1>(a.second) >
             std::get<0>(b.second) + std::get<1>(b.second);
    });
    first = true;
    for (const auto& r : rv) {
      o << (first ? "" : ",") << "{\"profile\":" << Q(r.first.first)
        << ",\"route\":" << Q(r.first.second) << ",\"up\":" << std::get<0>(r.second)
        << ",\"down\":" << std::get<1>(r.second) << ",\"flows\":" << std::get<2>(r.second)
        << ",\"apps\":" << std::get<3>(r.second).size() << "}";
      first = false;
    }
    o << "]";
    if (q.appSeries) {
      o << ",\"appSeries\":{";
      first = true;
      for (const auto& a : appSeries) {
        o << (first ? "" : ",") << Q(a.first) << ":{";
        bool f2 = true;
        for (const auto& p : a.second) {
          o << (f2 ? "" : ",") << "\"" << p.first << "\":" << p.second;
          f2 = false;
        }
        o << "}";
        first = false;
      }
      o << "}";
    }
    o << ",\"up\":" << up << ",\"down\":" << down << ",\"unmeasuredUp\":" << uu
      << ",\"unmeasuredDown\":" << ud << ",\"flows\":" << flows << ",\"rows\":" << rows;
    // Rates of the scope asked (app → kind app, route → kind route, else total).
    const std::string kind = !q.app.empty() ? "app" : (!q.route.empty() ? "route" : "total");
    const std::string key = !q.app.empty() ? q.app : (!q.route.empty() ? q.route : "");
    int64_t pd = 0, pu = 0, act = 0;
    for (const auto& kv : rates_) {
      const int64_t t = std::get<0>(kv.first);
      if (t + kHourMs <= q.from || t >= q.to) continue;
      if (std::get<2>(kv.first) != kind || std::get<3>(kv.first) != key) continue;
      if (!q.profile.empty() && std::get<1>(kv.first) != q.profile) continue;
      pd = std::max(pd, kv.second.peakDown);
      pu = std::max(pu, kv.second.peakUp);
      act += kv.second.activeS;
    }
    o << ",\"peakDown\":" << pd << ",\"peakUp\":" << pu << ",\"activeS\":" << act;
    if (!q.app.empty() || !q.route.empty()) {
      std::map<std::string, std::pair<int64_t, int64_t>> dom;
      for (const auto& kv : domainRows_) {
        const int64_t t = std::get<0>(kv.first);
        if (t + kHourMs <= q.from || t >= q.to) continue;
        if (!q.profile.empty() && std::get<1>(kv.first) != q.profile) continue;
        if (!q.route.empty() && std::get<2>(kv.first) != q.route) continue;
        if (!q.app.empty() && std::get<3>(kv.first) != q.app) continue;
        auto& d = dom[std::get<4>(kv.first)];
        d.first += kv.second.up;
        d.second += kv.second.down;
      }
      std::vector<std::pair<std::string, std::pair<int64_t, int64_t>>> dv(dom.begin(), dom.end());
      std::stable_sort(dv.begin(), dv.end(), [](const auto& a, const auto& b) {
        return a.second.first + a.second.second > b.second.first + b.second.second;
      });
      if (dv.size() > 20) dv.resize(20);
      o << ",\"domains\":[";
      first = true;
      for (const auto& d : dv) {
        o << (first ? "" : ",") << "{\"domain\":" << Q(d.first) << ",\"up\":" << d.second.first
          << ",\"down\":" << d.second.second << "}";
        first = false;
      }
      o << "]";
    }
    int64_t firstRecord = -1;
    if (!usage_.empty()) firstRecord = std::get<0>(usage_.begin()->first);
    for (const auto& kv : usage_) firstRecord = std::min(firstRecord, std::get<0>(kv.first));
    o << ",\"firstRecord\":";
    if (firstRecord < 0) {
      o << "null";
    } else {
      o << firstRecord;
    }
    return o.str();  // still open: the caller closes it
  };
  const Query q = ParseQuery(j);
  std::string out = one(q);
  if (const routing::Json* prev = j.Get("compareWith")) {
    if (prev->type == routing::Json::Type::kObject) {
      Query pq = ParseQuery(*prev);
      pq.profile = q.profile;
      out += ",\"compare\":" + one(pq) + "}";
      // appChanges: the 5 apps whose totals moved most between the ranges.
      auto totals = [&](const Query& x) {
        std::map<std::string, int64_t> m;
        for (const auto& kv : usage_) {
          const int64_t t = std::get<0>(kv.first);
          const std::string& app = std::get<3>(kv.first);
          if (t + kHourMs <= x.from || t >= x.to || app.empty() || app[0] == '~') continue;
          if (!x.profile.empty() && std::get<1>(kv.first) != x.profile) continue;
          m[app] += kv.second.up + kv.second.down;
        }
        return m;
      };
      const auto cur = totals(q);
      const auto old = totals(pq);
      std::set<std::string> keys;
      for (const auto& kv : cur) keys.insert(kv.first);
      for (const auto& kv : old) keys.insert(kv.first);
      std::vector<std::tuple<std::string, int64_t, int64_t>> ch;
      for (const auto& k : keys) {
        const auto c = cur.count(k) ? cur.at(k) : 0;
        const auto p = old.count(k) ? old.at(k) : 0;
        ch.emplace_back(k, c, p);
      }
      std::stable_sort(ch.begin(), ch.end(), [](const auto& a, const auto& b) {
        return std::llabs(std::get<1>(a) - std::get<2>(a)) >
               std::llabs(std::get<1>(b) - std::get<2>(b));
      });
      if (ch.size() > 5) ch.resize(5);
      out += ",\"appChanges\":[";
      bool first = true;
      for (const auto& c : ch) {
        out += std::string(first ? "" : ",") + "{\"app\":" + Q(std::get<0>(c)) +
               ",\"current\":" + std::to_string(std::get<1>(c)) +
               ",\"previous\":" + std::to_string(std::get<2>(c)) + "}";
        first = false;
      }
      out += "]";
    }
  }
  return out + "}";
}

std::string Ledger::LiveJson() const {
  std::lock_guard<std::mutex> lock(mu_);
  if (!running_) {
    return std::string("{\"running\":false,\"enabled\":") + (enabled ? "true" : "false") + "}";
  }
  std::ostringstream o;
  o << "{\"running\":true,\"enabled\":" << (enabled ? "true" : "false")
    << ",\"profile\":" << Q(profile_) << ",\"routes\":[";
  for (size_t i = 0; i < routeIds_.size(); ++i) o << (i ? "," : "") << Q(routeIds_[i]);
  o << "],\"startedAt\":" << startedAt_ << ",\"down\":[";
  for (size_t i = 0; i < liveDown_.size(); ++i) o << (i ? "," : "") << liveDown_[i];
  o << "],\"up\":[";
  for (size_t i = 0; i < liveUp_.size(); ++i) o << (i ? "," : "") << liveUp_[i];
  auto rates = [&](const std::map<std::string, std::pair<int64_t, int64_t>>& m) {
    bool f = true;
    for (const auto& kv : m) {
      o << (f ? "" : ",") << Q(kv.first) << ":[" << kv.second.first / 2 << ","
        << kv.second.second / 2 << "]";
      f = false;
    }
  };
  o << "],\"routeRates\":{";
  rates(liveRoute_);
  o << "},\"appRates\":{";
  rates(liveApp_);
  o << "},\"openFlows\":" << flows_.size() << "}";
  return o.str();
}

std::string Ledger::ConfigJson() const {
  std::lock_guard<std::mutex> lock(mu_);
  return std::string("{\"enabled\":") + (enabled ? "true" : "false") +
         ",\"domains\":" + (domains ? "true" : "false") +
         ",\"retentionDays\":" + std::to_string(retentionDays) + ",\"appAttribution\":true}";
}

std::string Ledger::ExportCsv() const {
  std::lock_guard<std::mutex> lock(mu_);
  auto csv = [](const std::string& s) {
    if (s.find_first_of(",\"\n") == std::string::npos) return s;
    std::string o = "\"";
    for (char c : s) {
      if (c == '"') o += '"';
      o += c;
    }
    return o + "\"";
  };
  std::string out = "granularity,bucketStartUtcMs,profile,route,app,uploadBytes,downloadBytes,flows\n";
  for (const auto& kv : usage_) {
    out += "hour," + std::to_string(std::get<0>(kv.first)) + "," + csv(std::get<1>(kv.first)) +
           "," + csv(std::get<2>(kv.first)) + "," + csv(std::get<3>(kv.first)) + "," +
           std::to_string(kv.second.up) + "," + std::to_string(kv.second.down) + "," +
           std::to_string(kv.second.flows) + "\n";
  }
  return out;
}

std::string Ledger::ExportJson() const {
  std::lock_guard<std::mutex> lock(mu_);
  std::ostringstream o;
  // Owner (2026-12-21): the unmeasured share must stay explicit in every
  // export — UDP and DNS bytes are booked as app "~unmeasured", never
  // attributed to an application.
  o << "{\"format\":\"aethone-traffic-analytics\",\"version\":1,"
    << "\"unmeasuredNote\":\"rows with app ~unmeasured are tunnel bytes the "
       "per-flow meter cannot attribute (UDP, DNS); they are counted in totals "
       "but belong to no application\",\"usage\":[";
  bool first = true;
  for (const auto& kv : usage_) {
    o << (first ? "" : ",") << "{\"granularity\":\"hour\",\"bucketStartUtcMs\":"
      << std::get<0>(kv.first) << ",\"profile\":" << Q(std::get<1>(kv.first))
      << ",\"route\":" << Q(std::get<2>(kv.first)) << ",\"app\":" << Q(std::get<3>(kv.first))
      << ",\"uploadBytes\":" << kv.second.up << ",\"downloadBytes\":" << kv.second.down
      << ",\"flows\":" << kv.second.flows << "}";
    first = false;
  }
  o << "]}";
  return o.str();
}

void Ledger::Clear() {
  std::lock_guard<std::mutex> lock(mu_);
  usage_.clear();
  domainRows_.clear();
  rates_.clear();
  dirty_ = true;
}

void Ledger::Prune(int64_t nowMs) {
  std::lock_guard<std::mutex> lock(mu_);
  if (retentionDays <= 0) return;
  const int64_t cut = nowMs - static_cast<int64_t>(retentionDays) * kDayMs;
  for (auto it = usage_.begin(); it != usage_.end();) {
    it = std::get<0>(it->first) < cut ? (dirty_ = true, usage_.erase(it)) : std::next(it);
  }
  for (auto it = domainRows_.begin(); it != domainRows_.end();) {
    it = std::get<0>(it->first) < cut ? (dirty_ = true, domainRows_.erase(it)) : std::next(it);
  }
  for (auto it = rates_.begin(); it != rates_.end();) {
    it = std::get<0>(it->first) < cut ? (dirty_ = true, rates_.erase(it)) : std::next(it);
  }
}

// -------------------------------------------------------- persistence --
// One TSV file: "c" config, "u" usage, "d" domain, "r" rate rows. Fields
// never contain tabs or newlines (sanitised on write).

namespace {
std::string Clean(const std::string& s) {
  std::string o = s;
  for (char& c : o) {
    if (c == '\t' || c == '\n' || c == '\r') c = ' ';
  }
  return o;
}
std::vector<std::string> Split(const std::string& line) {
  std::vector<std::string> f;
  size_t s = 0;
  for (;;) {
    const size_t p = line.find('\t', s);
    f.push_back(line.substr(s, p == std::string::npos ? std::string::npos : p - s));
    if (p == std::string::npos) break;
    s = p + 1;
  }
  return f;
}
bool ToI(const std::string& s, int64_t* out) {
  if (s.empty()) return false;
  char* end = nullptr;
  const long long v = std::strtoll(s.c_str(), &end, 10);
  if (end == nullptr || *end != 0) return false;
  *out = v;
  return true;
}
}  // namespace

std::string Ledger::Serialize() const {
  std::lock_guard<std::mutex> lock(mu_);
  std::ostringstream o;
  o << "aethone-traffic\t1\n";
  o << "c\t" << (enabled ? 1 : 0) << "\t" << (domains ? 1 : 0) << "\t" << retentionDays << "\n";
  for (const auto& kv : usage_) {
    o << "u\t" << std::get<0>(kv.first) << "\t" << Clean(std::get<1>(kv.first)) << "\t"
      << Clean(std::get<2>(kv.first)) << "\t" << Clean(std::get<3>(kv.first)) << "\t" << kv.second.up
      << "\t" << kv.second.down << "\t" << kv.second.flows << "\n";
  }
  for (const auto& kv : domainRows_) {
    o << "d\t" << std::get<0>(kv.first) << "\t" << Clean(std::get<1>(kv.first)) << "\t"
      << Clean(std::get<2>(kv.first)) << "\t" << Clean(std::get<3>(kv.first)) << "\t"
      << Clean(std::get<4>(kv.first)) << "\t" << kv.second.up << "\t" << kv.second.down << "\n";
  }
  for (const auto& kv : rates_) {
    o << "r\t" << std::get<0>(kv.first) << "\t" << Clean(std::get<1>(kv.first)) << "\t"
      << Clean(std::get<2>(kv.first)) << "\t" << Clean(std::get<3>(kv.first)) << "\t"
      << kv.second.peakDown << "\t" << kv.second.peakUp << "\t" << kv.second.activeS << "\n";
  }
  return o.str();
}

bool Ledger::Deserialize(const std::string& text) {
  std::istringstream in(text);
  std::string line;
  if (!std::getline(in, line) || line != "aethone-traffic\t1") return false;
  std::map<UKey, Usage> u;
  std::map<DKey, Usage> d;
  std::map<RKey, Rate> r;
  bool en = true, dom = true;
  int64_t ret = 90;
  while (std::getline(in, line)) {
    const auto f = Split(line);
    int64_t a = 0, b = 0, c = 0, t = 0;
    if (f[0] == "c" && f.size() == 4 && ToI(f[3], &ret)) {
      en = f[1] == "1";
      dom = f[2] == "1";
    } else if (f[0] == "u" && f.size() == 8 && ToI(f[1], &t) && ToI(f[5], &a) && ToI(f[6], &b) &&
               ToI(f[7], &c)) {
      Usage& x = u[UKey(t, f[2], f[3], f[4])];
      x.up += a;
      x.down += b;
      x.flows += c;
    } else if (f[0] == "d" && f.size() == 8 && ToI(f[1], &t) && ToI(f[6], &a) && ToI(f[7], &b)) {
      Usage& x = d[DKey(t, f[2], f[3], f[4], f[5])];
      x.up += a;
      x.down += b;
    } else if (f[0] == "r" && f.size() == 8 && ToI(f[1], &t) && ToI(f[5], &a) && ToI(f[6], &b) &&
               ToI(f[7], &c)) {
      Rate& x = r[RKey(t, f[2], f[3], f[4])];
      x.peakDown = std::max(x.peakDown, a);
      x.peakUp = std::max(x.peakUp, b);
      x.activeS += c;
    }
    // unknown / damaged lines are skipped, never fatal
  }
  std::lock_guard<std::mutex> lock(mu_);
  usage_ = std::move(u);
  domainRows_ = std::move(d);
  rates_ = std::move(r);
  enabled = en;
  domains = dom;
  retentionDays = static_cast<int>(std::max<int64_t>(0, std::min<int64_t>(ret, 3650)));
  dirty_ = false;
  return true;
}

bool Ledger::dirty() const {
  std::lock_guard<std::mutex> lock(mu_);
  return dirty_;
}

void Ledger::MarkClean() {
  std::lock_guard<std::mutex> lock(mu_);
  dirty_ = false;
}

}  // namespace traffic
}  // namespace aethone
