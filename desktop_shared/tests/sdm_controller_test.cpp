// Host integration tests of the S3.5 controller (sdm_controller.cpp) driven
// through the real S1 evaluator, the S3 planner and config store, and (for
// the double-count case) the real usage store: the path a quota decision
// takes from measured bytes to the hook's answer for one new flow.
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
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

// S3.8: the tests of S3.5 / S3.6 run with their apps in the user's
// enforcement scope (the scope itself is tested in TestScope*, starting
// from a bare Init where it is empty)
void Init(Controller& c, const std::string& path = "") {
  c.Init(path, {kSelf}, {kSvc}, kNow - kHourMs);
  (void)c.SetScope({kTg, kCurl, kSteam}, kNow - kHourMs);
}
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

// a writable scratch path: there is no /tmp under MSVC (the Windows runner
// failed Save() here), so use %TEMP% there, as sdm_config_test does
std::string TempPath(const char* name) {
#ifdef _WIN32
  const char* tmp = std::getenv("TEMP");
  return std::string(tmp ? tmp : ".") + "\\" + name;
#else
  return std::string("/tmp/") + name;
#endif
}

// crash + restart: the verdict comes back from the file; a new controller
// with no data yet still refuses (D2), and a lost file starts empty
void TestRestart() {
  const std::string path = TempPath("sdm_controller_test_cfg.tsv");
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


// ---- S3.6 ----
// a re-Init in the same process (SdmStop then SdmStart) must not keep the
// previous session's plan: nothing refused until the first new cycle
void TestReinitClearsPlan() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  World w;
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow - kHourMs).empty());
  w.Set("tg", 70 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.Refuse(kTg));
  Init(c);  // memory only: the restarted session has no rules at all
  CHECK(!c.AnyRefuse() && !c.Refuse(kTg) && !c.NearCap());
  CHECK(c.Current() == nullptr);
  CHECK(c.StateJson() == "{\"ready\":false}");
  w.Run(c);
  CHECK(!c.Refuse(kTg));  // no rule after the re-Init: never
  // repeated start / stop: no growth of anything, never a stale refuse
  for (int i = 0; i < 50; ++i) {
    Init(c);
    CHECK(!c.Refuse(kTg));
  }
}

// adaptive flush: near a cap only for an ENFORCED, enabled BLOCK rule with a
// MEASURED figure; never for an unmeasured one; off once the app is refused
void TestNearCap() {
  Controller c;
  Init(c);
  World w;
  CHECK(c.UpsertRule(Block("tg", kTg, 100 * kMB), kNow - kHourMs).empty());
  w.Set("tg", 85 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(!c.NearCap());  // enforcement off: the cadence never changes
  c.SetSwitches(On(), kNow);
  w.Run(c);
  CHECK(c.NearCap());
  CHECK(!c.Refuse(kTg));  // near is not over: never blocked early (D3)
  w.Set("tg", 50 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(!c.NearCap());
  w.Set("tg", 95 * kMB, Quality::kNone);  // unmeasured: no cadence change
  w.Run(c);
  CHECK(!c.NearCap() && !c.Refuse(kTg));
  w.Set("tg", 90 * kMB, Quality::kLowerBound);  // at least 90 %: near
  w.Run(c);
  CHECK(c.NearCap() && !c.Refuse(kTg));
  w.Set("tg", 120 * kMB, Quality::kExact);  // over: refused, nothing left to catch
  w.Run(c);
  CHECK(c.Refuse(kTg) && !c.NearCap());
  // a NOTIFY rule never asks for the fast cadence
  Controller n;
  Init(n);
  n.SetSwitches(On(), kNow);
  Rule r = Block("n", kCurl, 100 * kMB);
  r.action = Action::kNotify;
  CHECK(n.UpsertRule(r, kNow - kHourMs).empty());
  World v;
  v.Set("n", 99 * kMB, Quality::kExact);
  v.Run(n);
  CHECK(!n.NearCap());
  // switching enforcement off drops the fast cadence at once
  w.Set("tg", 90 * kMB, Quality::kExact);
  c.DeleteRule("tg", kNow);
  CHECK(c.UpsertRule(Block("tg2", kTg, 100 * kMB), kNow).empty());
  w.Set("tg2", 90 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.NearCap());
  EnforceSwitches off;
  c.SetSwitches(off, kNow);
  CHECK(!c.NearCap());
}

// adaptive flush from measured growth: a fast download far below its cap
// asks for the fast cadence; a pass without new figures keeps that answer;
// growth stopping (a new figure equal to the last) ends it
void TestNearCapGrowth() {
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  World w;
  CHECK(c.UpsertRule(Block("dl", kCurl, 100 * kMB), kNow - kHourMs).empty());
  w.in.figuresSeq = 1;
  w.Set("dl", 10 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(!c.NearCap());
  w.in.figuresSeq = 2;
  w.Set("dl", 40 * kMB, Quality::kExact);  // +30 MB: 40 + 3 x 30 >= 100
  w.Run(c);
  CHECK(c.NearCap() && !c.Refuse(kCurl));
  w.Run(c);  // same figures (a user change / timer pass): keeps it
  CHECK(c.NearCap());
  w.in.figuresSeq = 3;  // a new flush with no growth: back to normal
  w.Run(c);
  CHECK(!c.NearCap());
  w.in.figuresSeq = 4;
  w.Set("dl", 45 * kMB, Quality::kExact);  // +5 MB: 45 + 15 < 100
  w.Run(c);
  CHECK(!c.NearCap());
}

// f137ce8 regression, end to end through the controller and the config
// file: an overage read from a DEGRADED store on any path (VPN off, TUN
// without the hook, proxy, exempt app) persists no verdict; after a restart
// with the store healthy again and a figure below the cap, nothing blocks
void TestF137ce8ThroughRestart() {
  const std::string path = TempPath("sdm_controller_test_f137.tsv");
  for (int k = 0; k < 4; ++k) {
    std::remove(path.c_str());
    {
      Controller c;
      Init(c, path);
      c.SetSwitches(On(), kNow);
      CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow - kHourMs).empty());
      if (k == 3) c.SetExempt({kTg}, kNow);
      World w;
      w.in.health.storeDegraded = true;
      if (k == 0) w.in.path = Path::kOff;
      if (k == 1) w.in.tunCallbackInstalled = false;
      if (k == 2) w.in.path = Path::kProxy;
      w.Set("tg", 80 * kMB, Quality::kLowerBound);
      w.Run(c);
      CHECK(!c.Refuse(kTg));
      CHECK(c.Current() && c.Current()->plan.verdicts.empty());
      std::string err;
      CHECK(c.Save(&err));
    }
    Controller r;
    Init(r, path);
    if (k == 3) r.SetExempt({}, kNow);
    World w;  // TUN with the hook, store healthy, ETW stopped: weak figures
    w.in.health.etwRunning = false;
    w.Set("tg", 10 * kMB, Quality::kLowerBound);
    w.Run(r, kNow + kMinuteMs);
    CHECK(!r.Refuse(kTg));
    CHECK(r.Current() && r.Current()->plan.verdicts.empty());
  }
  std::remove(path.c_str());
}

// D5 / D6 stay OFF by default (a fresh config, a re-Init, enforcement on)
void TestD5D6DefaultOff() {
  Controller c;
  Init(c);
  CHECK(!c.Switches().ipv6Owner && !c.Switches().endOpenFlows && !c.Switches().enforce);
  c.SetSwitches(On(), kNow);
  CHECK(c.UpsertRule(Block("tg", kTg, 1 * kMB), kNow).empty());
  World w;
  w.Set("tg", 2 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.Refuse(kTg));
  CHECK(!c.Ipv6OwnerWanted() && !c.EndOpenFlowsWanted());
  CHECK(c.StateJson().find("\"ipv6\":false") != std::string::npos);
  CHECK(c.StateJson().find("\"openFlows\":false") != std::string::npos);
}

// ---- S3.8 ----
// selective enforcement: a fresh configuration has an EMPTY scope — with the
// master switch on and a BLOCK rule over its cap nothing is refused and the
// hook is not even needed; only the user's explicit choice puts an app in
void TestScopeDefaultEmpty() {
  Controller c;
  c.Init("", {kSelf}, {kSvc}, kNow - kHourMs);
  CHECK(c.Scope().empty());
  c.SetSwitches(On(), kNow);
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow - kHourMs).empty());
  CHECK(!c.NeedsRouteHook());  // nothing in scope: RouteTunFlow is not needed
  World w;
  w.Set("tg", 80 * kMB, Quality::kExact);
  const CycleOutcome o = w.Run(c);
  CHECK(!o.newBlocks && !c.AnyRefuse() && !c.Refuse(kTg));
  auto s = c.Current();
  CHECK(s && s->plan.apps.at(kTg).wouldBlock && !s->plan.apps.at(kTg).block);
  CHECK(c.StateJson().find("\"not-in-scope\"") != std::string::npos);
  CHECK(c.StateJson().find("\"scope\":[]") != std::string::npos);
  CHECK(!c.NearCap());
  // the user's explicit choice: now (and only now) it is refused
  CHECK(c.SetScope({kTg}, kNow).empty());
  CHECK(c.NeedsRouteHook());
  CHECK(w.Run(c).newBlocks && c.Refuse(kTg));
}

// SetScope: protected / reserved / empty ids are refused as a whole (nothing
// changed); a scope change touches no rule, grant, exemption or counting
void TestScopeChangeHasNoSideEffect() {
  Controller c;
  c.Init("", {kSelf}, {kSvc}, kNow - kHourMs);
  c.SetSwitches(On(), kNow);
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow - kHourMs).empty());
  CHECK(c.UpsertRule(Block("st", kSteam, 50 * kMB), kNow - kHourMs).empty());
  CHECK(c.AddGrant("st", "extra", 10 * kMB, kNow, kTz) != 0);
  c.SetExempt({kCurl}, kNow);
  CHECK(c.SetScope({kTg, kSelf}, kNow) == "protected-app");
  CHECK(c.SetScope({kTg, kSvc}, kNow) == "protected-app");
  CHECK(c.SetScope({kTg, kUnattributedApp}, kNow) == "app");
  CHECK(c.SetScope({kTg, "relative.exe"}, kNow) == "app");
  CHECK(c.Scope().empty());  // all-or-nothing: nothing changed
  World w;
  w.Set("tg", 80 * kMB, Quality::kExact);
  w.Set("st", 80 * kMB, Quality::kExact);
  w.Run(c);
  const auto before = c.Current();
  CHECK(c.SetScope({"C:\\Program Files\\Telegram Desktop\\Telegram.exe"}, kNow).empty());  // normalized
  CHECK(c.Scope().size() == 1 && c.Scope().count(kTg));
  w.Run(c);
  const auto after = c.Current();
  CHECK(before->rules.size() == after->rules.size());
  for (size_t i = 0; i < before->rules.size(); ++i) {
    CHECK(before->rules[i].countFrom == after->rules[i].countFrom && before->rules[i].updatedAt == after->rules[i].updatedAt);
  }
  CHECK(before->grants.size() == 1 && after->grants.size() == 1 && after->exempt.count(kCurl));
  CHECK(c.Refuse(kTg) && !c.Refuse(kSteam) && !c.Refuse(kCurl));
  CHECK(c.HistoryJson("", 30).find("\"scope\"") != std::string::npos);
  // removing the app ends its block at the next pass (the engine runs that
  // pass inside the same change); the last app out lifts everything at once
  CHECK(c.SetScope({}, kNow).empty());
  CHECK(!c.AnyRefuse() && !c.Refuse(kTg) && !c.NeedsRouteHook());
  w.Run(c);
  CHECK(!c.Refuse(kTg) && c.HistoryJson(kTg, 20).find("block-end") != std::string::npos);
}

// the scope survives a restart; a corrupt file starts with an empty one
void TestScopePersisted() {
  const std::string path = TempPath("sdm_controller_test_scope.tsv");
  std::remove(path.c_str());
  {
    Controller c;
    c.Init(path, {kSelf}, {kSvc}, kNow);
    CHECK(c.SetScope({kTg}, kNow).empty());
    std::string err;
    CHECK(c.Save(&err));
  }
  Controller r;
  r.Init(path, {kSelf}, {kSvc}, kNow);
  CHECK(r.Scope().size() == 1 && r.Scope().count(kTg));
  FILE* f = std::fopen(path.c_str(), "wb");
  if (f != nullptr) {
    std::fputs("garbage", f);
    std::fclose(f);
  }
  Controller z;
  z.Init(path, {kSelf}, {kSvc}, kNow);
  CHECK(z.Scope().empty());
  std::remove(path.c_str());
}

// D5 / D6 are not approved in this build: a configuration that has them on
// (written by an S3.5 / S3.6 build) is switched off, the rest kept
void TestUnapprovedSwitchesCleared() {
  Controller c;
  c.Init("", {kSelf}, {kSvc}, kNow);
  EnforceSwitches s = On();
  s.ipv6Owner = true;
  s.endOpenFlows = true;
  c.SetSwitches(s, kNow);
  CHECK(c.ClearUnapproved(kNow) == (!kD5Approved || !kD6Approved));
  CHECK(c.Switches().enforce && c.Switches().ipv6Owner == kD5Approved && c.Switches().endOpenFlows == kD6Approved);
  CHECK(!c.ClearUnapproved(kNow));  // nothing left to clear
  CHECK(c.HistoryJson("", 5).find("unapproved-off") != std::string::npos);
  World w;
  w.Run(c);
  CHECK(c.StateJson().find("\"approved\":{\"ipv6Owner\":false,\"endOpenFlows\":false}") != std::string::npos);
}

// a re-Init (SdmStop → SdmStart) while a hook thread is still inside
// Refuse(): the hook reads only the published snapshot, never the members a
// re-Init replaces (S3.8 fix of a data race TSan found on the S3.6 code)
void TestReinitWhileHooksRun() {
  Controller c;
  std::atomic<bool> stop{false};
  std::atomic<int> wrong{0};
  std::thread hook([&] {
    while (!stop.load()) {
      (void)c.Refuse(kTg);
      if (c.Refuse(kSelf) || c.Refuse(kSteam)) wrong.fetch_add(1);
    }
  });
  for (int i = 0; i < 100; ++i) {
    c.Init("", {kSelf, "c:\\a\\self" + std::to_string(i) + ".exe"}, {kSvc}, kNow);
    c.SetSwitches(On(), kNow);
    (void)c.SetScope({kTg}, kNow);
    (void)c.UpsertRule(Block("tg", kTg, 10 * kMB), kNow - kHourMs);
    World w;
    w.Set("tg", 20 * kMB, Quality::kExact);
    w.Run(c);
  }
  stop.store(true);
  hook.join();
  CHECK(wrong.load() == 0);
  CHECK(c.Refuse(kTg));
}

// ---- TGP: the Telegram Proxy sidecar (sdm_policy kSidecar) --------------------
const std::string kTgp = "c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe";

// refused with the VPN OFF (no TUN, no front, no hook), only that app, and only
// with D1 + scope; the TUN hook answers for it too (normal refuse set)
void TestSidecarVpnOff() {
  Controller c;
  Init(c);
  c.SetSidecars({"C:\\Program Files\\AETHONE\\tgproxy\\aethone-tgproxy.exe", "", "~unattributed"});
  CHECK(c.Sidecars().size() == 1 && c.Sidecars().count(kTgp));
  World w;
  w.in.path = Path::kOff;
  w.in.tunCallbackInstalled = false;
  CHECK(c.UpsertRule(Block("p", kTgp, 50 * kMB), kNow - kHourMs).empty());
  CHECK(c.UpsertRule(Block("tg", kTg, 50 * kMB), kNow - kHourMs).empty());
  w.Set("p", 60 * kMB, Quality::kExact);
  w.Set("tg", 60 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(!c.SidecarRefused(kTgp));  // D1 off (default)
  c.SetSwitches(On(), kNow);
  w.Run(c);
  CHECK(!c.SidecarRefused(kTgp));  // not in scope
  CHECK(c.SetScope({kTg, kCurl, kSteam, kTgp}, kNow).empty());  // the proxy is never "protected-app"
  w.Run(c);
  CHECK(c.SidecarRefused(kTgp));
  CHECK(!c.SidecarRefused(kTg));     // not a sidecar: the supervisor question is no
  CHECK(!c.Refuse(kTg));             // vpn-off for an ordinary app: unchanged
  CHECK(c.Refuse(kTgp));             // the TUN hook would REJECT its flows too
  auto s = c.Current();
  CHECK(s && s->plan.apps.at(kTgp).mechanism == Mechanism::kSidecar && s->sidecarApps.count(kTgp));
  CHECK(c.StateJson().find("\"sidecar-stop\"") != std::string::npos);
  // a grant releases it
  CHECK(c.AddGrant("p", "release-1h", 0, kNow, kTz) > 0);
  w.Run(c);
  CHECK(!c.SidecarRefused(kTgp));
  // the sidecar set dropped: back to the path-dependent answer (vpn-off)
  c.SetSidecars({});
  CHECK(c.CancelGrant(1, kNow));
  w.Run(c);
  CHECK(!c.SidecarRefused(kTgp) && !c.Refuse(kTgp));
}

// a block survives an app restart: verdict + scope + switches persisted, the
// supervisor's first question after Init + one cycle is already "refused"
void TestSidecarThroughRestart() {
  const std::string path = TempPath("sdm_controller_test_tgp.tsv");
  std::remove(path.c_str());
  {
    Controller c;
    Init(c, path);
    c.SetSidecars({kTgp});
    c.SetSwitches(On(), kNow);
    CHECK(c.SetScope({kTgp}, kNow).empty());
    CHECK(c.UpsertRule(Block("p", kTgp, 50 * kMB), kNow - kHourMs).empty());
    World w;
    w.in.path = Path::kOff;
    w.in.tunCallbackInstalled = false;
    w.Set("p", 70 * kMB, Quality::kExact);
    w.Run(c);
    CHECK(c.SidecarRefused(kTgp));
    std::string err;
    CHECK(c.Save(&err) && err.empty());
  }
  // the file a new build wrote is an ordinary version-1 file with only the
  // line types an older build reads (no schema change, no version bump)
  std::string text;
  if (FILE* f = std::fopen(path.c_str(), "rb")) {
    char buf[4096];
    size_t n;
    while ((n = std::fread(buf, 1, sizeof(buf), f)) > 0) text.append(buf, n);
    std::fclose(f);
  }
  CHECK(text.rfind("AETHONE-SDM-CONFIG\t1\n", 0) == 0);
  {
    size_t at = 0;
    bool onlyKnown = true;
    while (at < text.size()) {
      const size_t nl = text.find('\n', at);
      const std::string line = text.substr(at, nl == std::string::npos ? std::string::npos : nl - at);
      at = nl == std::string::npos ? text.size() : nl + 1;
      if (line.empty() || line.rfind("AETHONE-SDM-CONFIG\t", 0) == 0 || line.rfind("END\t", 0) == 0) continue;
      const std::string t = line.substr(0, line.find('\t'));
      if (!(t == "S" || t == "P" || t == "N" || t == "R" || t == "G" || t == "M" || t == "V" || t == "X" ||
            t == "E" || t == "H"))
        onlyKnown = false;
    }
    CHECK(onlyKnown);
    CHECK(text.find("aethone-tgproxy.exe") != std::string::npos);
    CHECK(text.find("telegram-proxy") == std::string::npos);  // the kind tag is never persisted
  }
  ConfigStore old;
  bool newer = false;
  CHECK(old.Deserialize(text, &newer) && !newer);
  CHECK(old.rules().size() == 1 && old.unloadedCount() == 0 && old.scope().count(kTgp));
  Controller r;
  Init(r, path);
  (void)r.SetScope({kTg, kCurl, kSteam, kTgp}, kNow);
  CHECK(!r.SidecarRefused(kTgp));  // nothing published before the first cycle
  r.SetSidecars({kTgp});
  World w;
  w.in.path = Path::kOff;
  w.in.tunCallbackInstalled = false;
  w.in.health.etwRunning = false;
  w.in.health.coveredUntil = 0;  // just started: the held verdict decides
  w.Set("p", 0, Quality::kNone);
  w.Run(r, kNow + 5 * kMinuteMs);
  CHECK(r.SidecarRefused(kTgp));
  std::remove(path.c_str());
}

// the supervisor asks while cycles publish: never another app, no torn state
void TestSidecarConcurrent() {
  Controller c;
  Init(c);
  c.SetSidecars({kTgp});
  c.SetSwitches(On(), kNow);
  CHECK(c.SetScope({kTg, kTgp}, kNow).empty());
  CHECK(c.UpsertRule(Block("p", kTgp, 50 * kMB), kNow).empty());
  World w;
  w.in.path = Path::kOff;
  std::atomic<bool> stop{false};
  std::atomic<int> wrong{0};
  std::thread sup([&] {
    while (!stop.load()) {
      if (c.SidecarRefused(kTg) || c.SidecarRefused("") || c.SidecarRefused(kSelf)) wrong.fetch_add(1);
      (void)c.SidecarRefused(kTgp);
    }
  });
  for (int i = 0; i < 200; ++i) {
    w.Set("p", (i % 2) ? 60 * kMB : 10 * kMB, Quality::kExact);
    w.Run(c, kNow + i * 1000);
    if (i % 40 == 0) c.SetSidecars({kTgp});
  }
  stop.store(true);
  sup.join();
  CHECK(wrong.load() == 0);
}

}  // namespace

// S3.9 cap watch: the headroom handed to the measuring service is limit -
// RECORDED use, only for what NearCap would concern (enforcement on, BLOCK,
// in scope, measured, below the cap, not refused); it never refuses anything
// by itself (D3) and empties when enforcement goes off
void TestCapHeadroom() {
  Controller c;
  Init(c);
  World w;
  CHECK(c.UpsertRule(Block("tg", kTg, 100 * kMB), kNow - kHourMs).empty());
  w.Set("tg", 30 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.CapHeadroom().empty());  // enforcement off (default): nothing watched
  c.SetSwitches(On(), kNow);
  w.Run(c);
  auto h = c.CapHeadroom();
  CHECK(h.size() == 1 && h.count(kTg) && h[kTg] == 70 * kMB);
  CHECK(!c.Refuse(kTg));  // watching is not blocking (D3)
  // the nearest of two caps of one app
  CHECK(c.UpsertRule(Block("tg2", kTg, 40 * kMB, Net::kWifi), kNow).empty());
  w.Set("tg2", 30 * kMB, Quality::kExact);
  w.Run(c);
  h = c.CapHeadroom();
  CHECK(h.size() == 1 && h[kTg] == 10 * kMB);
  c.DeleteRule("tg2", kNow);
  // unmeasured: not watched; at-least: watched only while D3 lets it block
  w.Set("tg", 30 * kMB, Quality::kNone);
  w.Run(c);
  CHECK(c.CapHeadroom().empty());
  w.Set("tg", 30 * kMB, Quality::kLowerBound);
  w.Run(c);
  CHECK(c.CapHeadroom().count(kTg));
  EnforceSwitches noLb = On();
  noLb.lowerBoundMayBlock = false;
  c.SetSwitches(noLb, kNow);
  w.Run(c);
  CHECK(c.CapHeadroom().empty() && !c.Refuse(kTg));
  c.SetSwitches(On(), kNow);
  // out of scope: never refused, never watched
  CHECK(c.UpsertRule(Block("st", kSteam, 100 * kMB), kNow).empty());
  w.Set("st", 10 * kMB, Quality::kExact);
  CHECK(c.SetScope({kTg}, kNow).empty());
  w.Set("tg", 30 * kMB, Quality::kExact);
  w.Run(c);
  h = c.CapHeadroom();
  CHECK(h.size() == 1 && h.count(kTg) && !h.count(kSteam));
  // a rule for another network than the current one is not watched (its
  // bytes are not counted here: watching would only bring flushes forward)
  CHECK(c.UpsertRule(Block("eth", kTg, 40 * kMB, Net::kEthernet), kNow).empty());
  w.Set("eth", 39 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.CapHeadroom()[kTg] == 70 * kMB);
  c.DeleteRule("eth", kNow);
  // a NOTIFY rule is never watched
  Rule n = Block("n", kTg, 50 * kMB, Net::kAny, Cost::kMetered);
  n.action = Action::kNotify;
  CHECK(c.UpsertRule(n, kNow).empty());
  w.Set("n", 45 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.CapHeadroom()[kTg] == 70 * kMB);
  // reached: refused on the RECORDED figure, and no longer watched
  w.Set("tg", 100 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.Refuse(kTg) && c.CapHeadroom().empty());
  // enforcement off clears the watch at once (before the next pass)
  w.Set("tg", 10 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(!c.CapHeadroom().empty());
  EnforceSwitches off;
  c.SetSwitches(off, kNow);
  CHECK(c.CapHeadroom().empty());
}

// S3.9.1: several rules of one app (period / network) — the watch takes the
// NEAREST cap only to time the record; each rule keeps its own verdict
// (the watch changes no rule's semantics); disabled / paused / deleted rules
// leave the watch at the next pass; nothing is refused before a recorded
// figure reaches a cap (D3)
void TestCapHeadroomRules() {
  Controller c;
  Init(c);
  World w;
  c.SetSwitches(On(), kNow);
  CHECK(c.SetScope({kTg}, kNow).empty());
  Rule day = Block("day", kTg, 100 * kMB);
  Rule month = Block("month", kTg, 1000 * kMB);
  month.period = Period::kMonthly;
  CHECK(c.UpsertRule(day, kNow).empty() && c.UpsertRule(month, kNow).empty());
  w.Set("day", 30 * kMB, Quality::kExact);
  w.Set("month", 960 * kMB, Quality::kExact);
  w.Run(c);
  auto h = c.CapHeadroom();
  CHECK(h.size() == 1 && h[kTg] == 40 * kMB);  // the monthly cap is nearer
  CHECK(!c.Refuse(kTg));
  // the monthly figure reaches its cap: refused by THAT rule, the daily one
  // is still under its own cap (its verdict did not change)
  w.Set("month", 1000 * kMB, Quality::kExact);
  w.Run(c);
  CHECK(c.Refuse(kTg) && c.CapHeadroom().empty());
  // disabling the reached rule: the daily one is watched again, not refused
  CHECK(c.SetEnabled("month", false, kNow));
  w.Run(c);
  h = c.CapHeadroom();
  CHECK(!c.Refuse(kTg) && h.size() == 1 && h[kTg] == 70 * kMB);
  // paused: not watched, not refused; resumed: watched again
  CHECK(c.Pause("day", kNow + kHourMs, kNow));
  w.Run(c);
  CHECK(c.CapHeadroom().empty() && !c.Refuse(kTg));
  CHECK(c.Pause("day", 0, kNow));
  w.Run(c);
  CHECK(c.CapHeadroom().count(kTg));
  // a figure just under the cap (1 byte left): watched with 1 byte, not refused
  w.Set("day", 100 * kMB - 1, Quality::kExact);
  w.Run(c);
  CHECK(c.CapHeadroom()[kTg] == 1 && !c.Refuse(kTg));
  // at-least is never upgraded by the watch: still at-least in the state
  w.Set("day", 100 * kMB, Quality::kLowerBound);
  w.Run(c);
  CHECK(c.Refuse(kTg) && c.StateJson().find("\"quality\":\"at-least\"") != std::string::npos);
  // deleted: nothing left to watch or refuse
  CHECK(c.DeleteRule("day", kNow) && c.DeleteRule("month", kNow));
  w.Run(c);
  CHECK(c.CapHeadroom().empty() && !c.Refuse(kTg));
}

// S3.9.1 (found on the Windows runner): a rule counts from its creation; the
// 15-minute bucket it was created in is left out (its base is not read:
// SetBase is not wired), so until the next bucket boundary the rule has NO
// figure (none: never refused, never watched) and afterwards an «at-least»
// one. A CUSTOM window ahead / a rule newer than the last flush reads «exact
// 0» with no source: not watched either (the app's bytes then are not the
// rule's — watching them only brought flushes forward, ≤ 1/s). Real store.
void TestCapWatchFollowsCountedWindow() {
  UsageStore st;
  const NetTag tag = NetTag::Of(Wifi(false));
  const int64_t day0 = LocalToUtc(kTz, 2026, 12, 23, 0, 0);
  const int64_t created = kNow + 7 * kMinuteMs;  // mid-bucket (kNow is a boundary)
  st.Add(Source::kEtw, kTg, kNow + 2 * kMinuteMs, tag, 0, 30 * kMB);  // before the rule: not its bytes
  st.Cover(Source::kEtw, day0, kNow + 9 * kMinuteMs, true);
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  CHECK(c.UpsertRule(Block("fresh", kTg, 10 * kMB), created).empty());
  Rule cu = Block("cust", kCurl, 10 * kMB);
  cu.period = Period::kCustom;
  cu.customFrom = kNow + 30 * kMinuteMs;
  cu.customTo = kNow + 3 * kHourMs;
  CHECK(c.UpsertRule(cu, created).empty());
  World w;
  auto fn = [&](const Rule& rr, int64_t now) { return st.Query(rr, rr.Counted(periods::ForRule(rr, now, kTz)), now); };
  auto run = [&](int64_t now) {
    w.in.now = now;
    w.in.health.coveredUntil = now;
    c.PublishNet(w.in.net);
    c.RunCycle(w.in, fn, kTz);
  };
  // the cycle right at creation: «exact 0», no source — not watched
  run(created);
  CHECK(c.CapHeadroom().empty() && !c.Refuse(kTg) && !c.Refuse(kCurl));
  // the creation bucket, recorded: no figure (none) — not refused (D3), not watched
  st.Add(Source::kEtw, kTg, kNow + 8 * kMinuteMs, tag, 0, 5 * kMB);
  run(kNow + 9 * kMinuteMs);
  CHECK(c.CapHeadroom().empty() && !c.Refuse(kTg));
  CHECK(c.StateJson().find("\"quality\":\"none\"") != std::string::npos);
  // next bucket: «at-least» from the boundary on (the creation bucket stays out)
  st.Add(Source::kEtw, kTg, kNow + 20 * kMinuteMs, tag, 0, 4 * kMB);
  st.Add(Source::kEtw, kCurl, kNow + 20 * kMinuteMs, tag, 0, 50 * kMB);  // before its window
  st.Cover(Source::kEtw, kNow + 9 * kMinuteMs, kNow + 25 * kMinuteMs, true);
  run(kNow + 25 * kMinuteMs);
  auto h = c.CapHeadroom();
  CHECK(h.size() == 1 && h.count(kTg) && h[kTg] == 6 * kMB);  // 10 - 4: the 30 + 5 MB are not the rule's
  CHECK(!c.Refuse(kTg) && !c.Refuse(kCurl));
  // the CUSTOM window begins: exact, watched, its earlier bytes not counted
  st.Add(Source::kEtw, kCurl, kNow + 31 * kMinuteMs, tag, 0, 3 * kMB);
  st.Cover(Source::kEtw, kNow + 25 * kMinuteMs, kNow + 32 * kMinuteMs, true);
  run(kNow + 32 * kMinuteMs);
  h = c.CapHeadroom();
  CHECK(h.size() == 2 && h[kCurl] == 7 * kMB && h[kTg] == 6 * kMB);
  // the recorded at-least figure reaches the cap: refused, still at-least
  st.Add(Source::kEtw, kTg, kNow + 31 * kMinuteMs, tag, 0, 6 * kMB);
  st.Cover(Source::kEtw, kNow + 32 * kMinuteMs, kNow + 33 * kMinuteMs, true);
  run(kNow + 33 * kMinuteMs);
  CHECK(c.Refuse(kTg) && !c.Refuse(kCurl));
  const std::string js = c.StateJson();
  const size_t fp = js.find("{\"id\":\"fresh\"");
  CHECK(fp != std::string::npos && js.find("\"quality\":\"at-least\"", fp) < js.find("{\"id\":\"cust\""));
  const size_t cp = js.find("{\"id\":\"cust\"");
  CHECK(cp != std::string::npos && js.compare(js.find("\"quality\":", cp), 17, "\"quality\":\"exact\"") == 0);
}

// S3.9.1 (step 2): a CUSTOM window that starts MID-bucket. The store keeps
// 15-minute buckets and leaves a window's leading part-bucket out (its base
// is not read), so until the next boundary the rule has no figure (none):
// it is not watched — the cap watch never counts bytes the rule does not
// count, so no early flush is triggered by them (and nothing is refused,
// D3). From the boundary on the figure is «at-least» (the part-bucket
// stays out) and the headroom is cap - that figure: the bytes of the
// part-bucket never shrink the headroom and never trigger a flush. Real store.
void TestCapWatchCustomMidBucket() {
  UsageStore st;
  const NetTag tag = NetTag::Of(Wifi(false));
  const int64_t day0 = LocalToUtc(kTz, 2026, 12, 23, 0, 0);
  st.Cover(Source::kEtw, day0, kNow + kMinuteMs, true);
  Controller c;
  Init(c);
  c.SetSwitches(On(), kNow);
  CHECK(c.SetScope({kCurl}, kNow).empty());
  Rule cu = Block("cust", kCurl, 10 * kMB);
  cu.period = Period::kCustom;
  cu.customFrom = kNow + 37 * kMinuteMs;  // mid-bucket: [kNow+30, kNow+45)
  cu.customTo = kNow + 3 * kHourMs;
  CHECK(c.UpsertRule(cu, kNow).empty());  // created well before its window
  World w;
  auto fn = [&](const Rule& rr, int64_t now) { return st.Query(rr, rr.Counted(periods::ForRule(rr, now, kTz)), now); };
  auto run = [&](int64_t now) {
    w.in.now = now;
    w.in.health.coveredUntil = now;
    c.PublishNet(w.in.net);
    c.RunCycle(w.in, fn, kTz);
  };
  // before the window: not watched
  run(kNow + 20 * kMinuteMs);
  CHECK(c.CapHeadroom().empty() && !c.Refuse(kCurl));
  // inside the leading part-bucket, 12 MB recorded (over the cap!): the rule
  // has no figure for it — not watched, not refused, at every pass
  for (int m = 38; m <= 44; ++m) {
    st.Add(Source::kEtw, kCurl, kNow + m * kMinuteMs, tag, 0, 2 * kMB);
    st.Cover(Source::kEtw, kNow + kMinuteMs, kNow + (m + 1) * kMinuteMs, true);
    run(kNow + (m + 1) * kMinuteMs - 1);
    CHECK(c.CapHeadroom().empty() && !c.Refuse(kCurl));
  }
  CHECK(c.StateJson().find("\"quality\":\"none\"") != std::string::npos);
  // after the boundary: «at-least», headroom = cap - the counted figure only
  st.Add(Source::kEtw, kCurl, kNow + 46 * kMinuteMs, tag, 0, 3 * kMB);
  st.Cover(Source::kEtw, kNow + kMinuteMs, kNow + 47 * kMinuteMs, true);
  run(kNow + 47 * kMinuteMs);
  auto h = c.CapHeadroom();
  CHECK(h.size() == 1 && h.count(kCurl) && h[kCurl] == 7 * kMB);
  CHECK(!c.Refuse(kCurl));
  CHECK(c.StateJson().find("\"quality\":\"at-least\"") != std::string::npos);  // never upgraded
  // the counted figure reaches the cap: refused (D3: on the RECORDED figure)
  st.Add(Source::kEtw, kCurl, kNow + 48 * kMinuteMs, tag, 0, 7 * kMB);
  st.Cover(Source::kEtw, kNow + kMinuteMs, kNow + 49 * kMinuteMs, true);
  run(kNow + 49 * kMinuteMs);
  CHECK(c.Refuse(kCurl) && c.CapHeadroom().empty());
}

int main() {
  TestCapHeadroom();
  TestCapWatchFollowsCountedWindow();
  TestCapWatchCustomMidBucket();
  TestCapHeadroomRules();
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
  TestReinitClearsPlan();
  TestNearCap();
  TestD5D6DefaultOff();
  TestNearCapGrowth();
  TestF137ce8ThroughRestart();
  TestScopeDefaultEmpty();
  TestScopeChangeHasNoSideEffect();
  TestScopePersisted();
  TestUnapprovedSwitchesCleared();
  TestReinitWhileHooksRun();
  TestSidecarVpnOff();
  TestSidecarThroughRestart();
  TestSidecarConcurrent();
  std::printf("sdm_controller_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
