// Host integration tests of the S3.5 controller (sdm_controller.cpp) driven
// through the real S1 evaluator, the S3 planner and config store, and (for
// the double-count case) the real usage store: the path a quota decision
// takes from measured bytes to the hook's answer for one new flow.
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <string>
#include <thread>

#include "../sdm_controller.h"
#include "../usage_store.h"

using namespace aethone::sdm;

namespace {

int g_fail = 0, g_pass = 0;
void Check(bool ok, const std::string& what, int line) {
  if (ok) ++g_pass;
  else { ++g_fail; std::printf("FAIL line %d: %s\n", line, what.c_str()); }
}
#define CHECK(c) Check((c), #c, __LINE__)

const FixedTz kTz(3 * kHourMs + 30 * kMinuteMs);
const std::string kTg = "c:\\program files\\telegram desktop\\telegram.exe";
const std::string kCurl = "c:\\windows\\system32\\curl.exe";
const std::string kSteam = "c:\\program files (x86)\\steam\\steam.exe";
const std::string kSelf = "c:\\program files\\aethone\\aethone.exe";
const std::string kSvc = "c:\\windows\\system32\\svchost.exe";
const int64_t kNow = LocalToUtc(kTz, 2026, 12, 23, 12, 0);

Rule Block(const std::string& id, const std::string& app, int64_t limit, Net net = Net::kAny, Cost cost = Cost::kAny) {
  Rule r;
  r.id = id;
  r.app = app;
  r.limitBytes = limit;
  r.action = Action::kBlock;
  r.net = net;
  r.cost = cost;
  return r;
}
NetState Wifi(bool metered) {
  NetState s;
  s.known = true;
  s.kind = Net::kWifi;
  s.costKnown = true;
  s.metered = metered;
  return s;
}

// a controllable world: usage per rule id
struct World {
  std::map<std::string, Usage> usage;
  CycleInput in;
  World() {
    in.path = Path::kTun;
    in.tunCallbackInstalled = true;
    in.net = Wifi(false);
    in.health.etwRunning = true;
    in.health.coveredUntil = kNow - kMinuteMs;
    in.now = kNow;
  }
  void Set(const std::string& id, int64_t bytes, Quality q) {
    Usage u;
    u.down = bytes;
    u.quality = q;
    u.source = q == Quality::kNone ? "none" : "etw";
    if (q == Quality::kLowerBound) u.reasons = {"etw-loss"};
    if (q == Quality::kNone) u.reasons = {"no-coverage"};
    usage[id] = u;
  }
  CycleOutcome Run(Controller& c, int64_t now = 0) {
    if (now) {
      in.now = now;
      in.health.coveredUntil = now - kMinuteMs;
    }
    c.PublishNet(in.net);
    return c.RunCycle(in, [this](const Rule& r, int64_t) {
      const auto it = usage.find(r.id);
      return it == usage.end() ? Usage::None("no-coverage") : it->second;
    }, kTz);
  }
};

void Init(Controller& c, const std::string& path = "") { c.Init(path, {kSelf}, {kSvc}, kNow - kHourMs); }
EnforceSwitches On() {
  EnforceSwitches s;
  s.enforce = true;
  return s;
}

// 1+2: a cap reached refuses that app's new flows only; enforcement off
// (the default) refuses nothing and says "would block"
void TestCapReachedAndDefaultOff() {
  Controller c;
  Init(c);
  World w;
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow - kHourMs).empty());
  CHECK(!c.NeedsRouteHook());  // enforcement off: RouteTunFlow is not needed
  w.Set("tg", 60 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(!c.AnyRefuse() && !c.Refuse(kTg));
  auto s = c.Current();
  CHECK(s && s->plan.apps.count(kTg) && s->plan.apps.at(kTg).wouldBlock && !s->plan.apps.at(kTg).block);
  CHECK(c.StateJson().find("\"enforcement-off\"") != std::string::npos);

  c.SetSwitches(On(), kNow);
  CHECK(c.NeedsRouteHook());
  const CycleOutcome o = w.Run(c);
  CHECK(o.newBlocks);
  CHECK(c.AnyRefuse() && c.Refuse(kTg));
  CHECK(!c.Refuse(kSteam));  // no rule: never
  CHECK(!c.Refuse(""));      // unknown owner: never refused by a quota
  CHECK(!c.Refuse(kUnattributedApp));
  CHECK(c.HistoryJson(kTg, 10).find("block-start") != std::string::npos);
  // switching enforcement off lifts it at once (no cycle needed)
  EnforceSwitches off;
  c.SetSwitches(off, kNow);
  CHECK(!c.AnyRefuse() && !c.Refuse(kTg) && !c.NeedsRouteHook());
}

// a NOTIFY rule never needs the hook and never refuses
void TestNotifyOnly() {
  Controller c;
  Init(c);
  World w;
  Rule r = Block("tg", kTg, 50 * kMB);
  r.action = Action::kNotify;
  CHECK(c.UpsertRule(r, kNow).empty());
  c.SetSwitches(On(), kNow);
  CHECK(!c.NeedsRouteHook());
  w.Set("tg", 80 * kMB, Quality::kExact);
  const CycleOutcome o = w.Run(c);
  CHECK(!c.Refuse(kTg) && o.alerts >= 1);
  CHECK(c.HistoryJson("", 10).find("\"alert\"") != std::string::npos);
}

// independent rules of several apps
void TestIndependentApps() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  World w;
  CHECK(c.UpsertRule(Block("curl", kCurl, 50 * kMB), kNow).empty());
  CHECK(c.UpsertRule(Block("tg", kTg, 200 * kMB), kNow).empty());
  w.Set("curl", 60 * kMB, Quality::kExact);
  w.Set("tg", 100 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.Refuse(kCurl) && !c.Refuse(kTg));
  w.Set("tg", 250 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.Refuse(kCurl) && c.Refuse(kTg));
  CHECK(c.AddGrant("curl", "release-15m", 0, kNow, kTz) > 0);
  w.Run(c);
  CHECK(!c.Refuse(kCurl) && c.Refuse(kTg));
  // the release ends: curl's (still exact, still over) usage blocks again
  w.Run(c, kNow + 16 * kMinuteMs);
  CHECK(c.Refuse(kCurl) && c.Refuse(kTg));
}

// network-scoped rule: the hook follows the network of the moment
void TestNetworkScope() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  World w;
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB, Net::kAny, Cost::kMetered), kNow).empty());
  w.Set("tg", 60 * kMB, Quality::kExact);
  w.in.net = Wifi(true);
  w.Run(c);
  CHECK(c.Refuse(kTg));
  c.PublishNet(Wifi(false));  // the user moves to an unmetered network
  CHECK(!c.Refuse(kTg));
  c.PublishNet(NetState{});  // between networks: unknown → not refused
  CHECK(!c.Refuse(kTg));
  c.PublishNet(Wifi(true));
  CHECK(c.Refuse(kTg));
}

// D3 / D4 through the whole chain
void TestQualityPolicy() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  World w;
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow).empty());
  w.Set("tg", 0, Quality::kNone);
  w.Run(c);
  CHECK(!c.Refuse(kTg));
  CHECK(c.StateJson().find("unmeasured-warn-only") != std::string::npos);
  w.Set("tg", 40 * kMB, Quality::kLowerBound);
  w.Run(c);
  CHECK(!c.Refuse(kTg));  // at-least below the cap: no block
  w.Set("tg", 50 * kMB, Quality::kLowerBound);
  w.Run(c);
  CHECK(c.Refuse(kTg));  // at-least has reached the cap: D3
  // D3 switched off: a lower bound never blocks
  Controller d;
  Init(d);
  EnforceSwitches s = On();
  s.lowerBoundMayBlock = false;
  d.SetSwitches(s, kNow);
  CHECK(d.UpsertRule(Block("tg", kTg, 50 * kMB), kNow).empty());
  w.Run(d);
  CHECK(!d.Refuse(kTg));
}

// D2: a verified block survives an ETW stop; ends with the window, a rule
// change or an explicit release
void TestVerdictHoldAndEnd() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  World w;
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow - kHourMs).empty());
  w.Set("tg", 60 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.Refuse(kTg));
  // ETW stops: the figure is unmeasured / a gap
  w.in.health.etwRunning = false;
  w.Set("tg", 0, Quality::kNone);
  w.Run(c);
  CHECK(c.Refuse(kTg));
  CHECK(c.HistoryJson(kTg, 20).find("verdict-held") != std::string::npos);
  // a weaker at-least figure below the cap does not lift it either
  w.Set("tg", 20 * kMB, Quality::kLowerBound);
  w.Run(c);
  CHECK(c.Refuse(kTg));
  // the next day: window ended → released; unmeasured → no new block
  const int64_t tomorrow = LocalToUtc(kTz, 2026, 12, 24, 0, 10);
  w.Set("tg", 0, Quality::kNone);
  w.Run(c, tomorrow);
  CHECK(!c.Refuse(kTg));
  // rule change (limit raised above the verified figure) drops it
  Controller d;
  Init(d);
  d.SetSwitches(On(), kNow);
  World v;
  CHECK(d.UpsertRule(Block("tg", kTg, 50 * kMB), kNow - kHourMs).empty());
  v.Set("tg", 60 * kMB, Quality::kExact);
  v.Run(d);
  CHECK(d.Refuse(kTg));
  v.Set("tg", 60 * kMB, Quality::kLowerBound);
  CHECK(d.UpsertRule(Block("tg", kTg, 500 * kMB), kNow).empty());
  v.Run(d);
  CHECK(!d.Refuse(kTg));
}

// crash + restart: the verdict comes back from the file; a new controller
// with no data yet still refuses (D2), and a lost file starts empty
void TestRestart() {
  const std::string path = "/tmp/sdm_controller_test_cfg.tsv";
  std::remove(path.c_str());
  {
    Controller c;
    Init(c, path);
    c.SetSwitches(On(), kNow);
    World w;
    CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow - kHourMs).empty());
    w.Set("tg", 70 * kMB, Quality::kExact);
    w.Run(c);
    std::string err;
    CHECK(c.Save(&err) && err.empty());
  }
  Controller r;
  Init(r, path);
  CHECK(!r.Refuse(kTg));  // nothing published before the first cycle
  World w;
  w.in.health.etwRunning = false;
  w.in.health.coveredUntil = 0;  // just started: no coverage yet
  w.Set("tg", 0, Quality::kNone);
  w.Run(r, kNow + 5 * kMinuteMs);
  CHECK(r.Refuse(kTg));
  CHECK(r.Switches().enforce);
  // a corrupt file: empty store, nothing blocks, the state says so
  FILE* f = std::fopen(path.c_str(), "wb");
  if (f != nullptr) {
    std::fputs("garbage", f);
    std::fclose(f);
  }
  Controller z;
  Init(z, path);
  World y;
  y.Run(z);
  CHECK(!z.Refuse(kTg) && !z.Switches().enforce);
  CHECK(z.StateJson().find("\"configLost\":\"\"") == std::string::npos);
  std::remove(path.c_str());
}

// protected apps: AETHONE and system-critical components cannot get a
// BLOCK rule; an exempt app is never refused
void TestProtected() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  CHECK(c.UpsertRule(Block("self", kSelf, kMB), kNow) == "protected-app");
  CHECK(c.UpsertRule(Block("svc", kSvc, kMB), kNow) == "protected-app");
  Rule n = Block("svcn", kSvc, kMB);
  n.action = Action::kNotify;
  CHECK(c.UpsertRule(n, kNow).empty());  // notify is fine
  CHECK(c.UpsertRule(Block("tg", kTg, kMB), kNow).empty());
  c.SetExempt({kTg}, kNow);
  World w;
  w.Set("tg", 5 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(!c.Refuse(kTg));
  CHECK(c.StateJson().find("\"exempt\"") != std::string::npos);
}

// paths: no callback / VPN off / System Proxy coverage
void TestPaths() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow).empty());
  World w;
  w.Set("tg", 60 * kMB, Quality::kExact);
  w.in.tunCallbackInstalled = false;
  w.Run(c);
  CHECK(!c.Refuse(kTg) && c.StateJson().find("no-route-callback") != std::string::npos);
  w.in.path = Path::kOff;
  w.Run(c);
  CHECK(!c.Refuse(kTg) && c.StateJson().find("vpn-off") != std::string::npos);
  w.in.path = Path::kProxy;
  w.in.proxyBypassers = {kTg};
  w.Run(c);
  CHECK(c.Refuse(kTg));  // the front refuses its proxied requests ...
  auto s = c.Current();
  CHECK(s->plan.apps.at(kTg).coverage == Coverage::kPartial);  // ... and says the rest escapes
  CHECK(c.StateJson().find("proxy-unaware") != std::string::npos);
  // TUN: IPv6 is partial unless D5 is on AND the lookup is wired
  w.in.path = Path::kTun;
  w.in.tunCallbackInstalled = true;
  w.Run(c);
  CHECK(c.Current()->plan.apps.at(kTg).coverage == Coverage::kPartial && !c.Current()->ipv6Covered);
  w.in.tunOwnerIpv6 = true;
  w.Run(c);
  CHECK(!c.Current()->ipv6Covered);  // switch off: not claimed
  EnforceSwitches s6 = On();
  s6.ipv6Owner = true;
  s6.endOpenFlows = true;
  c.SetSwitches(s6, kNow);
  CHECK(c.Ipv6OwnerWanted() && c.EndOpenFlowsWanted());
  w.Run(c);
  CHECK(c.Current()->ipv6Covered && c.Current()->plan.apps.at(kTg).coverage == Coverage::kFull);
  CHECK(!c.Current()->endsOpenFlows);  // revalidate not bound: not claimed
  w.in.revalidateBound = true;
  w.Run(c);
  CHECK(c.Current()->endsOpenFlows);
}

// degraded store: no NEW block
void TestDegradedStore() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow).empty());
  World w;
  w.in.health.storeDegraded = true;
  w.Set("tg", 60 * kMB, Quality::kLowerBound);
  w.Run(c);
  CHECK(!c.Refuse(kTg));
}

// real usage store: ETW and the TUN Ledger see the same bytes — never summed
void TestNoDoubleCount() {
  UsageStore st;
  const NetTag tag = NetTag::Of(Wifi(false));
  const int64_t t0 = LocalToUtc(kTz, 2026, 12, 23, 9, 0);
  st.Add(Source::kEtw, kTg, t0 + kMinuteMs, tag, 0, 40 * kMB);
  st.Add(Source::kLedger, kTg, t0 + kMinuteMs, tag, 0, 40 * kMB);
  st.Cover(Source::kEtw, LocalToUtc(kTz, 2026, 12, 23, 0, 0), kNow, true);
  st.Cover(Source::kLedger, t0, kNow, true);
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  Rule r = Block("tg", kTg, 50 * kMB);
  CHECK(c.UpsertRule(r, LocalToUtc(kTz, 2026, 12, 23, 0, 0)).empty());
  World w;
  auto fn = [&](const Rule& rr, int64_t now) { return st.Query(rr, rr.Counted(periods::ForRule(rr, now, kTz)), now); };
  c.PublishNet(w.in.net);
  c.RunCycle(w.in, fn, kTz);
  CHECK(!c.Refuse(kTg));  // 40 MB, not 80
  st.Add(Source::kEtw, kTg, t0 + 2 * kMinuteMs, tag, 0, 15 * kMB);
  c.RunCycle(w.in, fn, kTz);
  CHECK(c.Refuse(kTg));  // 55 MB >= 50 MB
}

// hooks read while cycles publish: no torn state, never another app
void TestConcurrentHooks() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow).empty());
  World w;
  std::atomic<bool> stop{false};
  std::atomic<int> wrong{0};
  std::thread hook([&] {
    while (!stop.load()) {
      if (c.Refuse(kSteam) || c.Refuse("")) wrong.fetch_add(1);
      (void)c.Refuse(kTg);
    }
  });
  for (int i = 0; i < 300; ++i) {
    w.Set("tg", (i % 2) ? 60 * kMB : 10 * kMB, Quality::kLowerBound);
    w.Run(c, kNow + i * 1000);
    if (i % 50 == 0) (void)c.StateJson();
  }
  stop.store(true);
  hook.join();
  CHECK(wrong.load() == 0);
  CHECK(c.cycles() == 300);
}

// PackNet round trip
void TestPack() {
  NetState a = Wifi(true);
  NetState b = UnpackNet(PackNet(a));
  CHECK(b.known && b.kind == Net::kWifi && b.costKnown && b.metered);
  CHECK(!UnpackNet(0).known);
  NetState e;
  e.known = true;
  e.kind = Net::kCellular;
  NetState f = UnpackNet(PackNet(e));
  CHECK(f.known && f.kind == Net::kCellular && !f.costKnown);
}

}  // namespace

int main() {
  TestCapReachedAndDefaultOff();
  TestNotifyOnly();
  TestIndependentApps();
  TestNetworkScope();
  TestQualityPolicy();
  TestVerdictHoldAndEnd();
  TestRestart();
  TestProtected();
  TestPaths();
  TestDegradedStore();
  TestNoDoubleCount();
  TestConcurrentHooks();
  TestPack();
  std::printf("sdm_controller_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
