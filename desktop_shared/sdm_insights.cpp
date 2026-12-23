// sdm_insights.cpp — see sdm_insights.h.
#include "sdm_insights.h"

#include <algorithm>
#include <cstdio>

namespace aethone {
namespace sdm {

namespace {

int Rank(Quality q) { return q == Quality::kExact ? 2 : q == Quality::kLowerBound ? 1 : 0; }

void AddReason(std::vector<std::string>* v, const std::string& r) {
  if (std::find(v->begin(), v->end(), r) == v->end()) v->push_back(r);
}

Usage Q(const UsageStore& s, const std::string& app, Net net, const Window& w, int64_t now) {
  Rule r;
  r.id = "~insight";
  r.app = app;
  r.net = net;
  r.limitBytes = 1;
  return s.Query(r, w, now);
}

bool HasReason(const Usage& u, const char* r) {
  return std::find(u.reasons.begin(), u.reasons.end(), r) != u.reasons.end();
}

}  // namespace

Usage Sum(const Usage& a, const Usage& b) {
  // an unmeasured part makes the sum a lower bound, unless nothing at all
  // was measured (then the sum is unmeasured too)
  if (a.quality == Quality::kNone && b.quality == Quality::kNone) {
    Usage n = Usage::None(a.reasons.empty() ? "unmeasured" : a.reasons.front());
    for (const auto& r : a.reasons) AddReason(&n.reasons, r);
    for (const auto& r : b.reasons) AddReason(&n.reasons, r);
    return n;
  }
  Usage s;
  s.up = (a.quality == Quality::kNone ? 0 : a.up) + (b.quality == Quality::kNone ? 0 : b.up);
  s.down = (a.quality == Quality::kNone ? 0 : a.down) + (b.quality == Quality::kNone ? 0 : b.down);
  const int ra = Rank(a.quality), rb = Rank(b.quality);
  s.quality = std::min(ra, rb) == 2 ? Quality::kExact : Quality::kLowerBound;
  for (const auto& r : a.reasons) AddReason(&s.reasons, r);
  for (const auto& r : b.reasons) AddReason(&s.reasons, r);
  if (a.quality == Quality::kNone || b.quality == Quality::kNone) AddReason(&s.reasons, "part-unmeasured");
  s.source = a.source == b.source ? a.source : a.source.empty() ? b.source : b.source.empty() ? a.source : "mixed";
  s.coveredMs = std::min(a.coveredMs, b.coveredMs);
  s.windowMs = std::max(a.windowMs, b.windowMs);
  return s;
}

Overview BuildOverview(const UsageStore& store, const Window& w, const Window& previous, int64_t now, size_t topN) {
  Overview o;
  o.window = w;
  bool first = true;
  const int64_t elapsed = std::max<int64_t>(0, std::min(now, w.end) - w.start);
  const Window prevSame{previous.start, std::min(previous.end, previous.start + elapsed)};
  bool firstPrev = true;
  for (const std::string& app : store.AppsIn(w)) {
    if (IsReservedApp(app)) {
      if (app != "~aethone-overhead") o.hasUnattributed = true;
      continue;
    }
    AppUsage a;
    a.app = app;
    a.total = Q(store, app, Net::kAny, w, now);
    a.split.wifi = Q(store, app, Net::kWifi, w, now);
    a.split.ethernet = Q(store, app, Net::kEthernet, w, now);
    a.split.cellular = Q(store, app, Net::kCellular, w, now);
    a.split.unknownNetwork = HasReason(a.split.wifi, "network-unknown");
    if (first) {
      o.total = a.total;
      o.split = a.split;
      first = false;
    } else {
      o.total = Sum(o.total, a.total);
      o.split.wifi = Sum(o.split.wifi, a.split.wifi);
      o.split.ethernet = Sum(o.split.ethernet, a.split.ethernet);
      o.split.cellular = Sum(o.split.cellular, a.split.cellular);
      o.split.unknownNetwork = o.split.unknownNetwork || a.split.unknownNetwork;
    }
    o.apps.push_back(a);
  }
  for (const std::string& app : store.AppsIn(prevSame)) {
    if (IsReservedApp(app) || prevSame.length() <= 0) continue;
    const Usage p = Q(store, app, Net::kAny, prevSame, now);
    o.previousSameElapsed = firstPrev ? p : Sum(o.previousSameElapsed, p);
    firstPrev = false;
  }
  if (firstPrev) o.previousSameElapsed = Usage::None("no-data");
  if (first) o.total = Usage::None("no-data");
  if (o.hasUnattributed && o.total.quality == Quality::kExact) {
    o.total.quality = Quality::kLowerBound;
    AddReason(&o.total.reasons, "unattributed-traffic");
  }
  std::stable_sort(o.apps.begin(), o.apps.end(),
                   [](const AppUsage& a, const AppUsage& b) { return a.total.total() > b.total.total(); });
  if (topN > 0 && o.apps.size() > topN) o.apps.resize(topN);
  if (o.total.quality != Quality::kNone && elapsed >= kHourMs && now < w.end) {
    const double rate = static_cast<double>(o.total.total()) / static_cast<double>(elapsed);
    const double fc = static_cast<double>(o.total.total()) + rate * static_cast<double>(w.end - now);
    o.projectedEnd = fc >= 9.0e18 ? INT64_MAX : static_cast<int64_t>(fc);
    o.projectionBasis = "linear-elapsed";
  }
  return o;
}

std::vector<DayPoint> DailySeries(const UsageStore& store, int days, int64_t now, const Tz& tz) {
  std::vector<DayPoint> out;
  if (days <= 0 || days > 400) return out;
  Window d = periods::Day(now, tz);
  std::vector<Window> ws;
  for (int i = 0; i < days; ++i) {
    ws.push_back(d);
    d = periods::Day(d.start - 1, tz);
  }
  std::reverse(ws.begin(), ws.end());
  for (const Window& w : ws) {
    DayPoint p;
    p.dayStart = w.start;
    bool first = true;
    for (const std::string& app : store.AppsIn(w)) {
      if (IsReservedApp(app)) continue;
      const Usage u = Q(store, app, Net::kAny, w, now);
      p.total = first ? u : Sum(p.total, u);
      first = false;
    }
    if (first) p.total = Usage::None("no-data");
    out.push_back(p);
  }
  return out;
}

// ---- JSON ----------------------------------------------------------------------
std::string JsonString(const std::string& s) {
  std::string o = "\"";
  for (unsigned char c : s) {
    if (c == '"' || c == '\\') { o += '\\'; o += static_cast<char>(c); }
    else if (c == '\n') o += "\\n";
    else if (c == '\r') o += "\\r";
    else if (c == '\t') o += "\\t";
    else if (c < 0x20) {
      char b[8];
      std::snprintf(b, sizeof(b), "\\u%04x", c);
      o += b;
    } else o += static_cast<char>(c);
  }
  return o + "\"";
}

std::string ToJson(const Usage& u) {
  std::string j = "{\"quality\":" + JsonString(ToString(u.quality));
  if (u.quality != Quality::kNone) {
    j += ",\"up\":" + std::to_string(u.up) + ",\"down\":" + std::to_string(u.down) +
         ",\"total\":" + std::to_string(u.total());
  }
  j += ",\"source\":" + JsonString(u.source) + ",\"reasons\":[";
  for (size_t i = 0; i < u.reasons.size(); ++i) j += (i ? "," : "") + JsonString(u.reasons[i]);
  return j + "]}";
}

std::string ToJson(const Overview& o) {
  std::string j = "{\"from\":" + std::to_string(o.window.start) + ",\"to\":" + std::to_string(o.window.end);
  j += ",\"total\":" + ToJson(o.total);
  j += ",\"wifi\":" + ToJson(o.split.wifi) + ",\"ethernet\":" + ToJson(o.split.ethernet) +
       ",\"cellular\":" + ToJson(o.split.cellular);
  j += std::string(",\"unknownNetwork\":") + (o.split.unknownNetwork ? "true" : "false");
  j += std::string(",\"hasUnattributed\":") + (o.hasUnattributed ? "true" : "false");
  if (o.projectedEnd > 0) {
    j += ",\"projection\":{\"end\":" + std::to_string(o.projectedEnd) + ",\"basis\":" + JsonString(o.projectionBasis) +
         "}";
  }
  j += ",\"previousSameElapsed\":" + ToJson(o.previousSameElapsed) + ",\"apps\":[";
  for (size_t i = 0; i < o.apps.size(); ++i) {
    const AppUsage& a = o.apps[i];
    j += (i ? "," : "") + std::string("{\"app\":") + JsonString(a.app) + ",\"usage\":" + ToJson(a.total) +
         ",\"wifi\":" + ToJson(a.split.wifi) + ",\"ethernet\":" + ToJson(a.split.ethernet) +
         ",\"cellular\":" + ToJson(a.split.cellular) + "}";
  }
  return j + "]}";
}

std::string ToJson(const std::vector<DayPoint>& s) {
  std::string j = "[";
  for (size_t i = 0; i < s.size(); ++i) {
    j += (i ? "," : "") + std::string("{\"day\":") + std::to_string(s[i].dayStart) + ",\"usage\":" + ToJson(s[i].total) +
         "}";
  }
  return j + "]";
}

}  // namespace sdm
}  // namespace aethone
