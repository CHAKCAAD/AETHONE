// Host tests of the S3 insights (sdm_insights.cpp): sums keep the weakest
// quality, unattributed traffic is flagged (never folded into an app), per
// network split, daily series, projection only when meaningful, JSON never
// says "exact" for a lower bound.
#include <cstdio>
#include <string>

#include "../sdm_insights.h"

using namespace aethone::sdm;

namespace {
int g_fail = 0, g_pass = 0;
void Check(bool ok, const std::string& what) {
  if (ok) ++g_pass;
  else { ++g_fail; std::printf("FAIL %s\n", what.c_str()); }
}
#define CHECK(c) Check((c), #c)

const FixedTz kUtc(0);
const char* kA = "c:\\program files\\telegram desktop\\telegram.exe";
const char* kB = "c:\\program files (x86)\\steam\\steam.exe";
const int64_t kDay0 = LocalToUtc(kUtc, 2026, 12, 14, 0, 0);
const int64_t kNow = kDay0 + 12 * kHourMs;
NetTag Tag(int kind, int cost = 2) {
  NetTag t;
  t.kind = kind;
  t.cost = cost;
  return t;
}

void TestExactOverview() {
  UsageStore s;
  s.Cover(Source::kEtw, kDay0, kNow, true);
  s.Add(Source::kEtw, kA, kDay0 + kHourMs, Tag(1), 100, 900);
  s.Add(Source::kEtw, kA, kDay0 + 2 * kHourMs, Tag(2), 0, 1000);
  s.Add(Source::kEtw, kB, kDay0 + 3 * kHourMs, Tag(2), 0, 5000);
  const Window w = periods::Day(kNow, kUtc);
  const Window prev = periods::Day(w.start - 1, kUtc);
  Overview o = BuildOverview(s, w, prev, kNow, 10);
  CHECK(o.apps.size() == 2 && o.apps[0].app == kB);
  CHECK(o.total.quality == Quality::kExact && o.total.total() == 7000);
  CHECK(o.split.wifi.total() == 1000 && o.split.ethernet.total() == 6000 && o.split.cellular.total() == 0);
  CHECK(!o.hasUnattributed);
  CHECK(o.projectedEnd == 14000 && o.projectionBasis == "linear-elapsed");
  CHECK(o.previousSameElapsed.quality == Quality::kNone);
  const std::string j = ToJson(o);
  CHECK(j.find("\"quality\":\"exact\"") != std::string::npos);
  CHECK(j.find("telegram.exe") != std::string::npos && j.find("\\\\program files") != std::string::npos);
  Overview top = BuildOverview(s, w, prev, kNow, 1);
  CHECK(top.apps.size() == 1 && top.total.total() == 7000);  // the total is not cut
}

void TestLowerBoundAndUnattributed() {
  UsageStore s;
  s.Cover(Source::kEtw, kDay0 + 6 * kHourMs, kNow, true);  // the morning is a gap
  s.Add(Source::kEtw, kA, kDay0 + 7 * kHourMs, Tag(1), 0, 1000);
  s.Add(Source::kEtw, kUnattributedApp, kDay0 + 7 * kHourMs, Tag(1), 0, 300);
  const Window w = periods::Day(kNow, kUtc);
  Overview o = BuildOverview(s, w, periods::Day(w.start - 1, kUtc), kNow, 10);
  CHECK(o.apps.size() == 1);  // the unattributed bytes are not an app
  CHECK(o.hasUnattributed);
  CHECK(o.total.quality == Quality::kLowerBound && o.total.total() == 1000);
  const std::string j = ToJson(o.total);
  CHECK(j.find("at-least") != std::string::npos && j.find("\"exact\"") == std::string::npos);
  // fully covered but unattributed present: still «at least»
  UsageStore t;
  t.Cover(Source::kEtw, kDay0, kNow, true);
  t.Add(Source::kEtw, kA, kDay0 + kHourMs, Tag(1), 0, 10);
  t.Add(Source::kEtw, kUnattributedApp, kDay0 + kHourMs, Tag(1), 0, 10);
  Overview p = BuildOverview(t, w, periods::Day(w.start - 1, kUtc), kNow, 10);
  CHECK(p.total.quality == Quality::kLowerBound);
}

void TestSum() {
  Usage a;
  a.down = 10;
  a.quality = Quality::kExact;
  Usage b = Usage::None("no-coverage");
  Usage s = Sum(a, b);
  CHECK(s.quality == Quality::kLowerBound && s.total() == 10);
  Usage n = Sum(Usage::None("x"), Usage::None("y"));
  CHECK(n.quality == Quality::kNone && ToJson(n).find("\"total\"") == std::string::npos);
  Usage c = a;
  c.quality = Quality::kExact;
  CHECK(Sum(a, c).quality == Quality::kExact && Sum(a, c).total() == 20);
}

void TestUnknownNetwork() {
  UsageStore s;
  s.Cover(Source::kEtw, kDay0, kNow, true);
  s.Add(Source::kEtw, kA, kDay0 + kHourMs, Tag(0, 0), 0, 500);
  const Window w = periods::Day(kNow, kUtc);
  Overview o = BuildOverview(s, w, periods::Day(w.start - 1, kUtc), kNow, 10);
  CHECK(o.total.total() == 500 && o.split.unknownNetwork);
  CHECK(o.split.wifi.quality == Quality::kLowerBound);
}

void TestSeries() {
  UsageStore s;
  s.Cover(Source::kEtw, kDay0 - 2 * kDayMs, kNow, true);
  s.Add(Source::kEtw, kA, kDay0 - 2 * kDayMs + kHourMs, Tag(1), 0, 1);
  s.Add(Source::kEtw, kA, kDay0 + kHourMs, Tag(1), 0, 3);
  auto d = DailySeries(s, 3, kNow, kUtc);
  CHECK(d.size() == 3 && d[0].dayStart == kDay0 - 2 * kDayMs && d[2].dayStart == kDay0);
  CHECK(d[0].total.total() == 1 && d[2].total.total() == 3);
  CHECK(d[1].total.quality == Quality::kNone);  // no app that day: nothing to sum
  CHECK(DailySeries(s, 0, kNow, kUtc).empty() && DailySeries(s, 1000, kNow, kUtc).empty());
  CHECK(ToJson(d).find("\"day\":") != std::string::npos);
}

void TestJsonEscape() {
  CHECK(JsonString("a\"b\\c\n\x01") == "\"a\\\"b\\\\c\\n\\u0001\"");
}
}  // namespace

int main() {
  TestExactOverview();
  TestLowerBoundAndUnattributed();
  TestSum();
  TestUnknownNetwork();
  TestSeries();
  TestJsonEscape();
  std::printf("sdm_insights_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
