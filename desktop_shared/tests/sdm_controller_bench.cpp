// Host micro-benchmark of the S3.5 controller (not a pass/fail test):
// 300 apps x 30 days of 15-minute buckets in the real usage store, 100 BLOCK
// rules; one planner cycle (100 store queries + Evaluate + MakePlan +
// publish), and the hook's cost per new flow (nothing refused / refused).
#include <chrono>
#include <cstdio>
#include <string>
#include <sys/resource.h>

#include "../sdm_controller.h"
#include "../usage_store.h"

using namespace aethone::sdm;

int main() {
  const FixedTz tz(3 * kHourMs + 30 * kMinuteMs);
  const int64_t now = LocalToUtc(tz, 2026, 12, 23, 12, 0);
  UsageStore st;
  NetState wifi;
  wifi.known = true;
  wifi.kind = Net::kWifi;
  wifi.costKnown = true;
  const NetTag tag = NetTag::Of(wifi);
  const int64_t from = now - 30 * kDayMs;
  std::vector<std::string> apps;
  for (int a = 0; a < 300; ++a) apps.push_back("c:\\apps\\app" + std::to_string(a) + ".exe");
  size_t adds = 0;
  for (int64_t t = from; t < now; t += kBucketMs) {
    for (int a = 0; a < 300; a += 7) {  // ~43 apps per bucket
      st.Add(Source::kEtw, apps[static_cast<size_t>((a + t / kBucketMs) % 300)], t + 1000, tag, 1000, 50000);
      ++adds;
    }
  }
  st.Cover(Source::kEtw, from, now, true);
  Controller c;
  c.Init("", {}, {}, from);
  EnforceSwitches sw;
  sw.enforce = true;
  c.SetSwitches(sw, from);
  for (int i = 0; i < 100; ++i) {
    Rule r;
    r.id = "r" + std::to_string(i);
    r.app = apps[static_cast<size_t>(i * 3)];
    r.limitBytes = (i % 2) ? 1 * kMB : 100 * kGB;  // half over
    r.action = Action::kBlock;
    r.period = Period::kMonthly;
    c.UpsertRule(r, from);
  }
  CycleInput in;
  in.path = Path::kTun;
  in.tunCallbackInstalled = true;
  in.net = wifi;
  in.health.etwRunning = true;
  in.health.coveredUntil = now;
  in.now = now;
  auto fn = [&](const Rule& r, int64_t n) { return st.Query(r, r.Counted(periods::ForRule(r, n, tz)), n); };
  c.PublishNet(wifi);
  c.RunCycle(in, fn, tz);
  const int runs = 20;
  auto t0 = std::chrono::steady_clock::now();
  for (int i = 0; i < runs; ++i) c.RunCycle(in, fn, tz);
  const double cycleMs =
      std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count() / runs;
  const int hooks = 2000000;
  volatile int hit = 0;
  t0 = std::chrono::steady_clock::now();
  for (int i = 0; i < hooks; ++i) hit += c.Refuse(apps[static_cast<size_t>(i % 300)]) ? 1 : 0;
  const double hookNs =
      std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - t0).count() / hooks;
  EnforceSwitches off;
  c.SetSwitches(off, now);
  t0 = std::chrono::steady_clock::now();
  for (int i = 0; i < hooks; ++i) hit += c.Refuse(apps[static_cast<size_t>(i % 300)]) ? 1 : 0;
  const double idleNs =
      std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - t0).count() / hooks;
  rusage ru{};
  getrusage(RUSAGE_SELF, &ru);
  std::printf("buckets=%zu adds=%zu rules=100 refused=%d\n", st.bucketCount(), adds, hit);
  std::printf("cycle_ms=%.2f hook_ns_refusing=%.1f hook_ns_nothing_refused=%.1f peak_rss_mb=%.1f\n", cycleMs, hookNs,
              idleNs, static_cast<double>(ru.ru_maxrss) / 1024.0);
  std::printf("cpu_at_5s_cadence_pct_of_one_core=%.3f\n", cycleMs / 5000.0 * 100.0);
  return 0;
}
