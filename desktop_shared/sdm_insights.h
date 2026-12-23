// sdm_insights.h — Smart Data Manager (Windows) stage S3: what the user
// reads — usage per app and per network over a day / week / month / any
// window, a daily series, the trend against the previous period, and the
// projection to the window's end — each figure carrying its quality.
//
// Built only from usage_store reads (UsageStore::Query per app, so the
// same ETW / Ledger / front rules hold: never summed twice, gaps = «at
// least»). Rules of honesty:
//   * a sum is only as good as its weakest part: one «at least» app makes
//     the total «at least», with every reason carried up;
//   * traffic no app can be charged with ("~unattributed", "~unmeasured")
//     is never folded into an app and never silently dropped: the overview
//     says it exists (hasUnattributed) and the total is then «at least»;
//   * a projection is a projection: it is offered only with >= 1 h elapsed
//     and never for an unmeasured figure, and labelled with its basis.
// Pure apart from the store it reads; host-tested in tests/sdm_insights_test.cpp.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "sdm_model.h"
#include "usage_store.h"

namespace aethone {
namespace sdm {

struct NetSplit {
  Usage wifi, ethernet, cellular;
  // bytes on a network whose kind was not readable (only in the ANY total)
  bool unknownNetwork = false;
};

struct AppUsage {
  std::string app;
  Usage total;  // any network
  NetSplit split;
};

struct Overview {
  Window window;
  std::vector<AppUsage> apps;  // largest first
  Usage total;                 // sum over apps, weakest quality
  NetSplit split;              // sums per network kind
  bool hasUnattributed = false;
  // linear projection of total to window.end (0 = not offered)
  int64_t projectedEnd = 0;
  std::string projectionBasis;  // "" | linear-elapsed
  // the previous window up to the same elapsed time (trend)
  Usage previousSameElapsed;
};

struct DayPoint {
  int64_t dayStart = 0;
  Usage total;
};

// sum two usages (weakest quality, union of reasons)
Usage Sum(const Usage& a, const Usage& b);

Overview BuildOverview(const UsageStore& store, const Window& w, const Window& previous, int64_t now, size_t topN);
// one point per local day, oldest first, `days` days ending today
std::vector<DayPoint> DailySeries(const UsageStore& store, int days, int64_t now, const Tz& tz);

// JSON for the dm channel (UTF-8; app ids escaped); never says "exact" for
// a figure that is not
std::string ToJson(const Usage& u);
std::string ToJson(const Overview& o);
std::string ToJson(const std::vector<DayPoint>& s);
std::string JsonString(const std::string& s);

}  // namespace sdm
}  // namespace aethone
