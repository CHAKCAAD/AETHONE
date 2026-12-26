// Host tests for desktop_shared/traffic_ledger.cpp. Run: scripts/check_proxy_text.sh
#include "../traffic_ledger.h"
#include "../route_policy.h"

#include <cstdio>
#include <string>

static int g_fail = 0, g_checks = 0;
#define CHECK(c)                                               \
  do {                                                         \
    ++g_checks;                                                \
    if (!(c)) {                                                \
      std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c); \
      ++g_fail;                                                \
    }                                                          \
  } while (0)

using namespace aethone;
using traffic::kHourMs;

static routing::Json J(const std::string& s) {
  routing::Json j;
  if (!routing::ParseJson(s, &j)) std::printf("BAD JSON: %s\n", s.c_str());
  return j;
}
static double N(const routing::Json& j, const char* k) {
  const auto* v = j.Get(k);
  return v ? v->n : -1;
}
static const routing::Json* Find(const routing::Json& arr, const char* key, const std::string& val) {
  for (const auto& e : arr.arr) {
    if (e.Str(key) == val) return &e;
  }
  return nullptr;
}

int main() {
  const int64_t T0 = 1766300000000LL / kHourMs * kHourMs;  // an hour start
  traffic::Ledger L;
  L.Begin("psiphonChain", {"psiphon", "aether", "direct"}, T0);
  CHECK(L.running());
  L.Tick(T0, 0, 0);  // the TUN counter base, read at the session start

  // A Telegram flow on route 0 (named), a Chrome flow on route 1, an
  // unknown flow (never opened), a direct flow on route 2.
  L.FlowOpen(6, 50000, "c:\\tg\\telegram.exe", "Api.Telegram.ORG.", T0);
  L.FlowOpen(6, 50001, "c:\\chrome\\chrome.exe", "", T0);
  L.FlowOpen(17, 50002, "c:\\x.exe", "", T0);  // UDP: not metered, ignored
  L.FlowOpen(6, 50003, "c:\\steam.exe", "cdn.steam", T0);
  L.Meter(6, 50000, 0, 1000, 5000, false, T0 + 100);
  L.Meter(6, 50000, 0, 200, 800, true, T0 + 200);  // same flow, counted once
  L.Meter(6, 50001, 1, 300, 700, false, T0 + 300);
  L.Meter(6, 59999, 0, 10, 20, true, T0 + 400);  // never opened → unattributed
  L.Meter(6, 50003, 2, 5, 5, false, T0 + 500);
  L.Meter(6, 50001, 1, 0, 0, true, T0 + 600);  // empty close: no booking
  // The TUN moved more than the meter saw: UDP/DNS = unmeasured.
  L.Tick(T0 + 2100, 2000, 9000);           // window closes; 9000 down total
  // Front (System Proxy) bytes book onto their own app, no unmeasured.
  L.Add("c:\\ff\\firefox.exe", "psiphon", "Example.COM", 40, 60, true, T0 + 2500);

  const std::string q = "{\"from\":" + std::to_string(T0) + ",\"to\":" +
                        std::to_string(T0 + kHourMs) + ",\"bucketMs\":3600000,\"tzOffsetMs\":0,\"appSeries\":true}";
  const auto r = J(L.QueryJson(q));
  CHECK(N(r, "up") == 1000 + 200 + 300 + 10 + 5 + 40);
  CHECK(N(r, "down") == 5000 + 800 + 700 + 20 + 5 + 60);
  const auto* apps = r.Get("apps");
  CHECK(apps && apps->arr.size() == 5);
  const auto* tg = Find(*apps, "app", "c:\\tg\\telegram.exe");
  CHECK(tg && N(*tg, "up") == 1200 && N(*tg, "down") == 5800 && N(*tg, "flows") == 1);
  CHECK(apps->arr[0].Str("app") == "c:\\tg\\telegram.exe");  // sorted by bytes
  const auto* un = Find(*apps, "app", "~unattributed");
  CHECK(un && N(*un, "flows") == 1);
  const auto* routes = r.Get("routes");
  CHECK(routes && Find(*routes, "route", "aether") && Find(*routes, "route", "direct"));
  const auto* ps = Find(*routes, "route", "psiphon");
  CHECK(ps && N(*ps, "apps") == 2);  // telegram + firefox (~ keys excluded)
  // unmeasured = TUN 2000/9000 minus metered (1515 up / 6525 down so far
  // from the meter only).
  CHECK(N(r, "unmeasuredUp") == 2000 - 1515);
  CHECK(N(r, "unmeasuredDown") == 9000 - 6525);
  const auto* series = r.Get("series");
  CHECK(series && series->arr.size() == 1 && N(series->arr[0], "t") == T0);
  CHECK(N(series->arr[0], "unmeasured") == (2000 - 1515) + (9000 - 6525));
  CHECK(r.Get("appSeries") && r.Get("appSeries")->Get("c:\\tg\\telegram.exe"));
  CHECK(N(r, "peakDown") > 0 && N(r, "activeS") == 2);
  CHECK(N(r, "firstRecord") == T0);
  CHECK(r.Get("domains") == nullptr);  // only app/route scoped

  // App scope → domains (lower-cased, trailing dot dropped) + app peaks.
  const std::string qa = "{\"from\":" + std::to_string(T0) + ",\"to\":" +
                         std::to_string(T0 + kHourMs) + ",\"app\":\"c:\\\\tg\\\\telegram.exe\"}";
  const auto ra = J(L.QueryJson(qa));
  CHECK(N(ra, "up") == 1200);
  CHECK(ra.Get("domains") && ra.Get("domains")->arr.size() == 1 &&
        ra.Get("domains")->arr[0].Str("domain") == "api.telegram.org");
  CHECK(N(ra, "peakDown") == 5800 / 2);
  // Out of range → nothing; firstRecord still points at history.
  const std::string qe = "{\"from\":" + std::to_string(T0 + 5 * kHourMs) + ",\"to\":" +
                         std::to_string(T0 + 6 * kHourMs) + "}";
  const auto re = J(L.QueryJson(qe));
  CHECK(N(re, "up") == 0 && re.Get("apps")->arr.empty() && N(re, "firstRecord") == T0);

  // Live.
  const auto live = J(L.LiveJson());
  CHECK(live.Bool("running", false) && live.Str("profile") == "psiphonChain");
  CHECK(live.Get("down") && live.Get("down")->arr.size() == 1);
  CHECK(live.Get("routes")->arr.size() == 3);

  // Compare with the previous hour (empty) → appChanges.
  const std::string qc = "{\"from\":" + std::to_string(T0) + ",\"to\":" +
                         std::to_string(T0 + kHourMs) + ",\"compareWith\":{\"from\":" +
                         std::to_string(T0 - kHourMs) + ",\"to\":" + std::to_string(T0) + "}}";
  const auto rc = J(L.QueryJson(qc));
  CHECK(rc.Get("compare") && N(*rc.Get("compare"), "up") == 0);
  CHECK(rc.Get("appChanges") && rc.Get("appChanges")->arr.size() == 4 &&
        rc.Get("appChanges")->arr[0].Str("app") == "c:\\tg\\telegram.exe");

  // Persistence round trip (+ config).
  L.domains = false;
  L.retentionDays = 30;
  const std::string blob = L.Serialize();
  traffic::Ledger M;
  CHECK(M.Deserialize(blob));
  CHECK(!M.domains && M.retentionDays == 30);
  const auto rm = J(M.QueryJson(q));
  CHECK(N(rm, "up") == N(r, "up") && N(rm, "down") == N(r, "down"));
  CHECK(!M.Deserialize("garbage"));
  CHECK(M.Deserialize("aethone-traffic\t1\nu\tbad\n\nzz\n"));  // damaged lines skipped

  // Retention prune + disabled recording.
  traffic::Ledger P;
  P.Deserialize(blob);
  P.Prune(T0 + 31 * traffic::kDayMs);
  CHECK(N(J(P.QueryJson(q)), "up") == 0);
  traffic::Ledger D;
  D.enabled = false;
  D.Begin("x", {}, T0);
  D.Add("a.exe", "", "", 5, 5, true, T0);
  CHECK(!D.running() && N(J(D.QueryJson(q)), "up") == 0);
  CHECK(!J(D.LiveJson()).Bool("running", true));

  // A counter reset (new engine) re-bases instead of booking a negative.
  traffic::Ledger R;
  R.Begin("p", {"p"}, T0);
  R.Tick(T0, 5000, 5000);
  R.Tick(T0 + 1000, 100, 100);
  R.Tick(T0 + 2000, 150, 160);
  const auto rr = J(R.QueryJson(q));
  CHECK(N(rr, "unmeasuredUp") == 50 && N(rr, "unmeasuredDown") == 60);

  L.End(T0 + 3000);
  CHECK(!L.running());
  L.Clear();
  CHECK(N(J(L.QueryJson(q)), "up") == 0);
  CHECK(L.ExportCsv().find("granularity,") == 0);
  {
    traffic::Ledger E;
    E.Deserialize(blob);
    const auto ej = J(E.ExportJson());
    CHECK(ej.Str("format") == "aethone-traffic-analytics" && ej.Get("usage") &&
          !ej.Get("usage")->arr.empty());
    CHECK(ej.Str("unmeasuredNote").find("UDP") != std::string::npos);
    CHECK(E.ExportCsv().find("~unmeasured") != std::string::npos);
  }
  if (g_fail == 0) std::printf("traffic_ledger: %d checks, all passed\n", g_checks);
  return g_fail == 0 ? 0 : 1;
}
