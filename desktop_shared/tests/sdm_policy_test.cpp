// Host tests of the S3 enforcement planner (sdm_policy.cpp), driven through
// the real S1 evaluator: quality gate (exact / at-least / none), verdict
// hold on data loss, scope (app + network only), protected apps, paths
// (off / TUN / System Proxy), coverage honesty, transitions.
#include <cstdint>
#include <cstdio>
#include <string>

#include "../sdm_policy.h"

using namespace aethone::sdm;

namespace {

int g_fail = 0, g_pass = 0;
void Check(bool ok, const std::string& what) {
  if (ok) ++g_pass;
  else { ++g_fail; std::printf("FAIL %s\n", what.c_str()); }
}
#define CHECK(c) Check((c), #c)

const FixedTz kTz(3 * kHourMs + 30 * kMinuteMs);
const char* kTg = "c:\\program files\\telegram desktop\\telegram.exe";
const char* kSteam = "c:\\program files (x86)\\steam\\steam.exe";
const char* kSelf = "c:\\program files\\aethone\\aethone.exe";
const int64_t kNow = LocalToUtc(kTz, 2026, 12, 23, 12, 0);

Rule BlockRule(const std::string& id, const std::string& app, int64_t limit, Net net = Net::kAny,
               Cost cost = Cost::kAny) {
  Rule r;
  r.id = id;
  r.app = app;
  r.limitBytes = limit;
  r.period = Period::kDaily;
  r.action = Action::kBlock;
  r.net = net;
  r.cost = cost;
  r.createdAt = r.updatedAt = kNow - kDayMs;
  return r;
}
Usage U(int64_t bytes, Quality q) {
  Usage u;
  u.down = bytes;
  u.quality = q;
  u.source = q == Quality::kNone ? "none" : "etw";
  if (q == Quality::kNone) u.reasons = {"no-coverage"};
  if (q == Quality::kLowerBound) u.reasons = {"coverage-gap"};
  return u;
}
NetState Wifi(bool metered = false) {
  NetState s;
  s.known = true;
  s.kind = Net::kWifi;
  s.costKnown = true;
  s.metered = metered;
  return s;
}
NetState Unknown() { return NetState{}; }
Health Good(int64_t now) {
  Health h;
  h.etwRunning = true;
  h.coveredUntil = now - kMinuteMs;
  return h;
}
PolicyConfig On() {
  PolicyConfig c;
  c.enforce = true;
  c.tunCallbackInstalled = true;
  return c;
}

struct World {
  std::vector<Rule> rules;
  std::map<std::string, Usage> usage;
  std::vector<Grant> grants;
  std::vector<Verdict> verdicts;
  Protected guard;
  Health health = Good(kNow);
  Path path = Path::kTun;
  NetState net = Wifi();
  std::set<std::string> bypass;
  // S3.8: every app of these tests is in the user's enforcement scope unless
  // a test says otherwise (TestScope* check what happens outside it); kSelf
  // is in it on purpose: a protected app stays unblockable even in scope
  std::set<std::string> scope{kTg, kSteam, kSelf};
  Result eval;
  Plan Run(const PolicyConfig& cfg, const Plan* prev = nullptr, int64_t now = kNow) {
    auto cap = [&](const std::string& a) { return CapabilityFor(a, path, guard, health, cfg); };
    Profile p;
    eval = Evaluate(rules, usage, grants, {}, cap, p, net, now, kTz);
    PlanInput in;
    in.rules = &rules;
    in.eval = &eval;
    in.grants = &grants;
    in.verdicts = &verdicts;
    in.previous = prev;
    in.path = path;
    in.net = net;
    in.health = health;
    in.guard = guard;
    in.proxyBypassers = bypass;
    in.enforceScope = scope;
    in.now = now;
    return MakePlan(in, cfg);
  }
};

bool HasEvent(const Plan& p, EventKind k, const std::string& app) {
  for (const auto& e : p.events) {
    if (e.kind == k && e.app == app) return true;
  }
  return false;
}
bool HasReason(const Plan& p, const std::string& app, const std::string& r) {
  const auto it = p.apps.find(app);
  if (it == p.apps.end()) return false;
  for (const auto& x : it->second.reasons) {
    if (x == r) return true;
  }
  return false;
}

void TestExactOverBlocks() {
  World w;
  w.rules = {BlockRule("a", kTg, 100 * kMB)};
  w.usage["a"] = U(100 * kMB, Quality::kExact);
  Plan p = w.Run(On());
  CHECK(p.apps[kTg].block);
  CHECK(p.apps[kTg].mechanism == Mechanism::kTunReject);
  CHECK(HasReason(p, kTg, "verified-exact"));
  CHECK(ShouldRefuse(p, kTg, Wifi()));
  CHECK(!ShouldRefuse(p, kSteam, Wifi()));  // only the named app
  CHECK(p.verdicts.size() == 1 && p.verdicts[0].quality == Quality::kExact);
  CHECK(HasEvent(p, EventKind::kBlockStart, kTg));
  // just under the limit: nothing
  w.usage["a"] = U(100 * kMB - 1, Quality::kExact);
  w.verdicts.clear();
  Plan q = w.Run(On());
  CHECK(!q.apps[kTg].block && q.refuse.empty() && q.verdicts.empty());
}

void TestLowerBound() {
  World w;
  w.rules = {BlockRule("a", kTg, 100 * kMB)};
  w.usage["a"] = U(120 * kMB, Quality::kLowerBound);
  Plan p = w.Run(On());
  CHECK(p.apps[kTg].block && HasReason(p, kTg, "verified-at-least"));
  CHECK(p.apps[kTg].quality == Quality::kLowerBound);
  PolicyConfig c = On();
  c.lowerBoundMayBlock = false;
  Plan q = w.Run(c);
  CHECK(!q.apps[kTg].block && HasReason(q, kTg, "lower-bound-not-allowed"));
  // a lower bound under the limit never blocks (the real figure is unknown)
  w.usage["a"] = U(99 * kMB, Quality::kLowerBound);
  Plan r = w.Run(On());
  CHECK(!r.apps[kTg].block);
}

void TestNoneNeverBlocks() {
  World w;
  w.rules = {BlockRule("a", kTg, 100 * kMB)};
  w.usage["a"] = U(0, Quality::kNone);
  Plan p = w.Run(On());
  CHECK(!p.apps[kTg].block && p.refuse.empty());
  CHECK(HasReason(p, kTg, "unmeasured-warn-only"));
  CHECK(HasEvent(p, EventKind::kUnenforced, kTg));
  Plan q = w.Run(On(), &p);  // said once, not every pass
  CHECK(!HasEvent(q, EventKind::kUnenforced, kTg));
  // even a "none" carrying a huge number (a buggy caller) does not block
  w.usage["a"] = U(500 * kMB, Quality::kNone);
  Plan r = w.Run(On());
  CHECK(!r.apps[kTg].block);
}

void TestVerdictHold() {
  World w;
  w.rules = {BlockRule("a", kTg, 100 * kMB)};
  w.usage["a"] = U(150 * kMB, Quality::kExact);
  Plan p1 = w.Run(On());
  CHECK(p1.apps[kTg].block);
  w.verdicts = p1.verdicts;
  // ETW stops and the store degrades: usage becomes unmeasured
  w.usage["a"] = U(0, Quality::kNone);
  w.health.etwRunning = false;
  w.health.storeDegraded = true;
  Plan p2 = w.Run(On(), &p1, kNow + 10 * kMinuteMs);
  CHECK(p2.apps[kTg].block);
  CHECK(HasReason(p2, kTg, "held-verdict"));
  CHECK(HasEvent(p2, EventKind::kVerdictHeld, kTg));
  CHECK(!HasEvent(p2, EventKind::kBlockEnd, kTg));
  CHECK(p2.dataState == "degraded");
  // hold switched off (owner decision D2 = release): the block lifts
  PolicyConfig c = On();
  c.holdVerifiedVerdicts = false;
  Plan p3 = w.Run(c, &p1, kNow + 10 * kMinuteMs);
  CHECK(!p3.apps[kTg].block && HasEvent(p3, EventKind::kBlockEnd, kTg));
  // the window rolls over: the verdict ends even with hold on
  w.health = Good(kNow + kDayMs);
  Plan p4 = w.Run(On(), &p2, kNow + kDayMs);
  CHECK(!p4.apps[kTg].block && HasEvent(p4, EventKind::kVerdictDropped, kTg));
  CHECK(p4.verdicts.empty());
  // the rule changed (e.g. limit raised): the verdict is not carried
  w.health = Good(kNow);
  w.rules[0].limitBytes = 200 * kMB;
  w.rules[0].updatedAt = kNow - kMinuteMs;
  Plan p5 = w.Run(On(), &p1);
  CHECK(!p5.apps[kTg].block && HasEvent(p5, EventKind::kVerdictDropped, kTg));
}

void TestNoNewVerdictOnDegradedStore() {
  World w;
  w.rules = {BlockRule("a", kTg, 100 * kMB)};
  w.usage["a"] = U(150 * kMB, Quality::kLowerBound);
  w.health.storeDegraded = true;
  Plan p = w.Run(On());
  CHECK(!p.apps[kTg].block && p.verdicts.empty());
}

// S3.5 regression: the degraded-store gate used to read CapabilityFor's
// FIRST reason, so with the VPN off (or no route callback, or an exempt
// app) a degraded store still produced a verdict — which then blocked once
// the VPN came back. No verdict may ever be created on a degraded store.
void TestNoVerdictOnDegradedStoreAnyPath() {
  for (int k = 0; k < 3; ++k) {
    World w;
    w.rules = {BlockRule("a", kTg, 100 * kMB)};
    w.usage["a"] = U(150 * kMB, Quality::kExact);
    w.health.storeDegraded = true;
    PolicyConfig c = On();
    if (k == 0) w.path = Path::kOff;
    if (k == 1) c.tunCallbackInstalled = false;
    if (k == 2) w.guard.exempt.insert(kTg);
    Plan p = w.Run(c);
    CHECK(p.verdicts.empty());
    // the VPN comes back, the store is still degraded: nothing blocks
    w.verdicts = p.verdicts;
    w.path = Path::kTun;
    w.guard.exempt.clear();
    Plan q = w.Run(On(), &p);
    CHECK(!q.apps[kTg].block && q.refuse.empty());
  }
}

void TestReleaseAndPause() {
  World w;
  w.rules = {BlockRule("a", kTg, 100 * kMB)};
  w.usage["a"] = U(150 * kMB, Quality::kExact);
  Plan p1 = w.Run(On());
  w.verdicts = p1.verdicts;
  Grant g;
  g.id = 1;
  g.ruleId = "a";
  g.kind = "release-1h";
  g.createdAt = kNow;
  g.until = kNow + kHourMs;
  w.grants = {g};
  Plan p2 = w.Run(On(), &p1, kNow + kMinuteMs);
  CHECK(!p2.apps[kTg].block && HasEvent(p2, EventKind::kBlockEnd, kTg));
  // extra bytes above the usage: no block, verdict dropped as limit-raised
  Grant e;
  e.id = 2;
  e.ruleId = "a";
  e.kind = "extra";
  e.extraBytes = 100 * kMB;
  e.createdAt = kNow;
  e.until = kNow + kDayMs;
  w.grants = {e};
  Plan p3 = w.Run(On(), &p1, kNow + kMinuteMs);
  CHECK(!p3.apps[kTg].block);
  w.grants.clear();
  w.rules[0].pausedUntil = kNow + kHourMs;
  Plan p4 = w.Run(On(), &p1, kNow + kMinuteMs);
  CHECK(!p4.apps[kTg].block);
}

void TestProtected() {
  World w;
  w.rules = {BlockRule("a", kSelf, kMB), BlockRule("b", kTg, kMB)};
  w.usage["a"] = U(10 * kMB, Quality::kExact);
  w.usage["b"] = U(10 * kMB, Quality::kExact);
  w.guard.ownApps = {kSelf};
  w.guard.exempt = {kTg};
  Plan p = w.Run(On());
  CHECK(!p.apps[kSelf].block && HasReason(p, kSelf, "own-app"));
  CHECK(!p.apps[kTg].block && HasReason(p, kTg, "exempt"));
  CHECK(p.refuse.empty());
  CHECK(!ShouldRefuse(p, "", Wifi()));
  CHECK(!ShouldRefuse(p, kUnattributedApp, Wifi()));
}

void TestPaths() {
  World w;
  w.rules = {BlockRule("a", kTg, kMB)};
  w.usage["a"] = U(10 * kMB, Quality::kExact);
  w.path = Path::kOff;
  Plan off = w.Run(On());
  CHECK(!off.apps[kTg].block && HasReason(off, kTg, "vpn-off"));
  w.path = Path::kTun;
  PolicyConfig nocb = On();
  nocb.tunCallbackInstalled = false;
  Plan t0 = w.Run(nocb);
  CHECK(!t0.apps[kTg].block && HasReason(t0, kTg, "no-route-callback"));
  Plan t1 = w.Run(On());
  CHECK(t1.apps[kTg].block && t1.apps[kTg].coverage == Coverage::kPartial && HasReason(t1, kTg, "ipv6-unowned"));
  PolicyConfig v6 = On();
  v6.tunOwnerIpv6 = true;
  Plan t2 = w.Run(v6);
  CHECK(t2.apps[kTg].coverage == Coverage::kFull);
  w.path = Path::kProxy;
  Plan pr = w.Run(On());
  CHECK(pr.apps[kTg].block && pr.apps[kTg].mechanism == Mechanism::kProxyRefuse);
  CHECK(pr.apps[kTg].coverage == Coverage::kFull);
  w.bypass = {kTg};
  Plan pb = w.Run(On());
  CHECK(pb.apps[kTg].coverage == Coverage::kPartial && HasReason(pb, kTg, "proxy-unaware"));
}

void TestNetworkScope() {
  World w;
  w.rules = {BlockRule("a", kTg, kMB, Net::kAny, Cost::kMetered)};
  w.usage["a"] = U(10 * kMB, Quality::kExact);
  w.net = Wifi(false);
  Plan p = w.Run(On());
  CHECK(!p.apps[kTg].block && HasReason(p, kTg, "other-network"));
  CHECK(!ShouldRefuse(p, kTg, Wifi(false)));
  CHECK(ShouldRefuse(p, kTg, Wifi(true)));  // a switch to metered applies at once
  CHECK(!ShouldRefuse(p, kTg, Unknown()));  // unknown network: not refused
  w.net = Unknown();
  Plan q = w.Run(On());
  CHECK(!q.apps[kTg].block && HasReason(q, kTg, "network-unknown"));
}

void TestEnforceOff() {
  World w;
  w.rules = {BlockRule("a", kTg, kMB)};
  w.usage["a"] = U(10 * kMB, Quality::kExact);
  PolicyConfig c = On();
  c.enforce = false;
  Plan p = w.Run(c);
  CHECK(!p.apps[kTg].block && p.apps[kTg].wouldBlock && HasReason(p, kTg, "enforcement-off"));
  CHECK(p.refuse.empty() && !ShouldRefuse(p, kTg, Wifi()));
}

void TestIndependentApps() {
  World w;
  w.rules = {BlockRule("a", kTg, 10 * kMB), BlockRule("b", kSteam, 50 * kMB)};
  w.usage["a"] = U(11 * kMB, Quality::kExact);
  w.usage["b"] = U(20 * kMB, Quality::kExact);
  Plan p = w.Run(On());
  CHECK(p.apps[kTg].block && !p.apps[kSteam].block);
  w.usage["b"] = U(60 * kMB, Quality::kLowerBound);
  Plan q = w.Run(On(), &p);
  CHECK(q.apps[kTg].block && q.apps[kSteam].block);
  CHECK(HasEvent(q, EventKind::kBlockStart, kSteam) && !HasEvent(q, EventKind::kBlockStart, kTg));
  // a rule deleted: its block ends
  w.rules.pop_back();
  Plan r = w.Run(On(), &q);
  CHECK(HasEvent(r, EventKind::kBlockEnd, kSteam));
}

void TestGap() {
  World w;
  w.rules = {BlockRule("a", kTg, kMB)};
  w.usage["a"] = U(0, Quality::kNone);
  w.health.coveredUntil = kNow - 10 * kMinuteMs;
  Plan p = w.Run(On());
  CHECK(p.gapNow && p.dataState == "gap" && !p.apps[kTg].block);
  w.health = Good(kNow);
  w.health.etwRunning = false;
  Plan q = w.Run(On());
  CHECK(!q.gapNow && q.dataState == "lower-bound");
}

// S3.8 selective enforcement: an app outside the user's scope is planned and
// shown («would block», not-in-scope) but never refused, with enforcement on
void TestScopeRequired() {
  World w;
  w.rules = {BlockRule("a", kTg, kMB), BlockRule("b", kSteam, kMB)};
  w.usage["a"] = U(10 * kMB, Quality::kExact);
  w.usage["b"] = U(10 * kMB, Quality::kExact);
  w.scope = {kSteam};
  Plan p = w.Run(On());
  CHECK(!p.apps[kTg].block && p.apps[kTg].wouldBlock && HasReason(p, kTg, "not-in-scope"));
  CHECK(!ShouldRefuse(p, kTg, Wifi()) && !p.refuse.count(kTg));
  // the other app, in scope, is decided on its own (no side effect)
  CHECK(p.apps[kSteam].block && ShouldRefuse(p, kSteam, Wifi()) && !HasReason(p, kSteam, "not-in-scope"));
  // the verdict is still recorded (bytes are a fact): scope only gates refusing
  CHECK(p.verdicts.size() == 2);
  // empty scope (the default): nothing at all is refused
  w.scope.clear();
  Plan q = w.Run(On(), &p);
  CHECK(q.refuse.empty() && !q.apps[kTg].block && !q.apps[kSteam].block);
  CHECK(HasEvent(q, EventKind::kBlockEnd, kSteam));
  // enforcement off + in scope: still nothing (two independent opt-ins)
  w.scope = {kTg, kSteam};
  PolicyConfig off = On();
  off.enforce = false;
  Plan r = w.Run(off);
  CHECK(r.refuse.empty() && HasReason(r, kTg, "enforcement-off") && !HasReason(r, kTg, "not-in-scope"));
  // both off: both reasons shown
  w.scope.clear();
  Plan z = w.Run(off);
  CHECK(HasReason(z, kTg, "enforcement-off") && HasReason(z, kTg, "not-in-scope"));
}

// S3.8: scope never overrides a protection: own / critical / exempt / an
// unknown or reserved owner stay unblockable inside the scope
void TestScopeNeverOverridesProtection() {
  World w;
  const std::string kSvc = "c:\\windows\\system32\\svchost.exe";
  w.rules = {BlockRule("a", kSelf, kMB), BlockRule("b", kSvc, kMB), BlockRule("c", kTg, kMB)};
  w.usage["a"] = U(10 * kMB, Quality::kExact);
  w.usage["b"] = U(10 * kMB, Quality::kExact);
  w.usage["c"] = U(10 * kMB, Quality::kExact);
  w.guard.ownApps = {kSelf};
  w.guard.criticalApps = {kSvc};
  w.guard.exempt = {kTg};
  w.scope = {kSelf, kSvc, kTg, "", kUnattributedApp};
  Plan p = w.Run(On());
  CHECK(p.refuse.empty());
  CHECK(HasReason(p, kSelf, "own-app") && HasReason(p, kSvc, "critical-app") && HasReason(p, kTg, "exempt"));
  CHECK(!ShouldRefuse(p, "", Wifi()) && !ShouldRefuse(p, kUnattributedApp, Wifi()));
}

// TGP: the Telegram Proxy sidecar is blocked by AETHONE stopping its own
// process (kSidecar) — on every path, VPN off included, with or without the
// route callback; D1, the S3.8 scope and every protection still gate it, and
// no other app's decision changes.
const char* kTgp = "c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe";
PolicyConfig Sidecar(PolicyConfig c) {
  c.sidecarApps = {kTgp};
  return c;
}

void TestSidecarAnyPath() {
  for (const Path path : {Path::kOff, Path::kTun, Path::kProxy}) {
    for (const bool hook : {false, true}) {
      World w;
      w.path = path;
      w.scope.insert(kTgp);
      w.rules = {BlockRule("p", kTgp, 100 * kMB), BlockRule("t", kTg, 100 * kMB)};
      w.usage["p"] = U(200 * kMB, Quality::kExact);
      w.usage["t"] = U(200 * kMB, Quality::kExact);
      PolicyConfig c = Sidecar(On());
      c.tunCallbackInstalled = hook;
      Plan p = w.Run(c);
      CHECK(p.apps[kTgp].block);
      CHECK(p.apps[kTgp].mechanism == Mechanism::kSidecar);
      CHECK(p.apps[kTgp].coverage == Coverage::kFull);
      CHECK(!HasReason(p, kTgp, "vpn-off") && !HasReason(p, kTgp, "no-route-callback"));
      CHECK(!HasReason(p, kTgp, "ipv6-unowned") && !HasReason(p, kTgp, "proxy-unaware"));
      CHECK(ShouldRefuse(p, kTgp, Wifi()));
      CHECK(p.refuse.count(kTgp) == 1);
      // the other app keeps exactly its path-dependent answer
      if (path == Path::kOff) {
        CHECK(!p.apps[kTg].block && HasReason(p, kTg, "vpn-off") && !ShouldRefuse(p, kTg, Wifi()));
      } else if (path == Path::kTun && !hook) {
        CHECK(!p.apps[kTg].block && HasReason(p, kTg, "no-route-callback"));
      } else {
        CHECK(p.apps[kTg].block && p.apps[kTg].mechanism != Mechanism::kSidecar);
      }
      CHECK(std::string(ToString(Mechanism::kSidecar)) == "sidecar-stop");
    }
  }
  // the capability the evaluator sees: blockable with the VPN off
  Protected g;
  Health h = Good(kNow);
  CHECK(CapabilityFor(kTgp, Path::kOff, g, h, Sidecar(On())).blockable);
  CHECK(!CapabilityFor(kTgp, Path::kOff, g, h, On()).blockable);  // not a sidecar: vpn-off
  CHECK(!CapabilityFor(kTg, Path::kOff, g, h, Sidecar(On())).blockable);
  h.storeDegraded = true;
  CHECK(!CapabilityFor(kTgp, Path::kOff, g, h, Sidecar(On())).blockable);
}

void TestSidecarGates() {
  World w;
  w.path = Path::kOff;
  w.rules = {BlockRule("p", kTgp, 100 * kMB)};
  w.usage["p"] = U(200 * kMB, Quality::kExact);
  // not in scope: planned and shown, never refused
  Plan a = w.Run(Sidecar(On()));
  CHECK(!a.apps[kTgp].block && a.apps[kTgp].wouldBlock && HasReason(a, kTgp, "not-in-scope") && a.refuse.empty());
  // D1 off: never refused
  w.scope.insert(kTgp);
  PolicyConfig off = Sidecar(On());
  off.enforce = false;
  Plan b = w.Run(off);
  CHECK(!b.apps[kTgp].block && HasReason(b, kTgp, "enforcement-off") && b.refuse.empty());
  // a protection still wins (never "own-app" in the engine, but if it were)
  w.guard.exempt = {kTgp};
  Plan c = w.Run(Sidecar(On()));
  CHECK(!c.apps[kTgp].block && HasReason(c, kTgp, "exempt") && c.refuse.empty());
  w.guard.exempt.clear();
  w.guard.ownApps = {kTgp};
  Plan d = w.Run(Sidecar(On()));
  CHECK(!d.apps[kTgp].block && HasReason(d, kTgp, "own-app"));
  w.guard.ownApps.clear();
  // unmeasured never blocks, even for a sidecar
  w.usage["p"] = U(0, Quality::kNone);
  Plan e = w.Run(Sidecar(On()));
  CHECK(!e.apps[kTgp].block && e.refuse.empty());
  // a network the rule does not name: refuse set carries the scope, not blocking now
  w.usage["p"] = U(200 * kMB, Quality::kExact);
  w.rules = {BlockRule("p", kTgp, 100 * kMB, Net::kCellular)};
  Plan f = w.Run(Sidecar(On()));
  CHECK(!f.apps[kTgp].block && HasReason(f, kTgp, "other-network") && !ShouldRefuse(f, kTgp, Wifi()));
  // under the limit: nothing
  w.rules = {BlockRule("p", kTgp, 100 * kMB)};
  w.usage["p"] = U(100 * kMB - 1, Quality::kExact);
  w.verdicts.clear();
  Plan g = w.Run(Sidecar(On()));
  CHECK(!g.apps[kTgp].block && g.refuse.empty());
  // a release lifts it (block-end on the transition)
  w.usage["p"] = U(200 * kMB, Quality::kExact);
  Plan h1 = w.Run(Sidecar(On()));
  CHECK(h1.apps[kTgp].block && HasEvent(h1, EventKind::kBlockStart, kTgp));
  Grant gr;
  gr.id = 1;
  gr.ruleId = "p";
  gr.kind = "release-day";
  gr.until = kNow + kHourMs;
  gr.createdAt = kNow;
  w.grants = {gr};
  w.verdicts = h1.verdicts;
  Plan h2 = w.Run(Sidecar(On()), &h1);
  CHECK(!h2.apps[kTgp].block && h2.refuse.empty() && HasEvent(h2, EventKind::kBlockEnd, kTgp));
}

}  // namespace

int main() {
  TestExactOverBlocks();
  TestLowerBound();
  TestNoneNeverBlocks();
  TestVerdictHold();
  TestNoNewVerdictOnDegradedStore();
  TestNoVerdictOnDegradedStoreAnyPath();
  TestReleaseAndPause();
  TestProtected();
  TestPaths();
  TestNetworkScope();
  TestEnforceOff();
  TestIndependentApps();
  TestGap();
  TestScopeRequired();
  TestScopeNeverOverridesProtection();
  TestSidecarAnyPath();
  TestSidecarGates();
  std::printf("sdm_policy_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
