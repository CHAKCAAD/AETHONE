// sdm_controller.cpp — see sdm_controller.h.
#include "sdm_controller.h"

#include <cstdio>
#include <map>
#include <utility>

namespace aethone {
namespace sdm {

namespace {

std::string Js(const std::string& s) {
  std::string o = "\"";
  for (char ch : s) {
    const unsigned char c = static_cast<unsigned char>(ch);
    if (c == '"' || c == '\\') {
      o += '\\';
      o += static_cast<char>(c);
    } else if (c < 0x20) {
      char b[8];
      std::snprintf(b, sizeof(b), "\\u%04x", c);
      o += b;
    } else {
      o += static_cast<char>(c);
    }
  }
  return o + "\"";
}
std::string B(bool v) { return v ? "true" : "false"; }
std::string N(int64_t v) { return std::to_string(v); }
std::string Arr(const std::vector<std::string>& v) {
  std::string o = "[";
  for (size_t i = 0; i < v.size(); ++i) o += (i ? "," : "") + Js(v[i]);
  return o + "]";
}

const char* HistoryKind(EventKind k) {
  switch (k) {
    case EventKind::kBlockStart: return "block-start";
    case EventKind::kBlockEnd: return "block-end";
    case EventKind::kUnenforced: return "unenforced";
    case EventKind::kVerdictHeld: return "verdict-held";
    case EventKind::kVerdictDropped: return "verdict-dropped";
  }
  return "event";
}

bool SameVerdicts(const std::vector<Verdict>& a, const std::vector<Verdict>& b) {
  if (a.size() != b.size()) return false;
  for (size_t i = 0; i < a.size(); ++i) {
    const Verdict& x = a[i];
    const Verdict& y = b[i];
    if (x.ruleId != y.ruleId || x.app != y.app || x.windowStart != y.windowStart || x.windowEnd != y.windowEnd ||
        x.used != y.used || x.limit != y.limit || x.quality != y.quality || x.ruleUpdatedAt != y.ruleUpdatedAt ||
        x.verifiedAt != y.verifiedAt) {
      return false;
    }
  }
  return true;
}

std::string NetJson(const NetState& n) {
  return "{\"known\":" + B(n.known) + ",\"kind\":" + Js(n.known ? ToString(n.kind) : "UNKNOWN") +
         ",\"metered\":" + Js(!n.costKnown ? "unknown" : n.metered ? "yes" : "no") + "}";
}

}  // namespace

uint32_t PackNet(const NetState& n) {
  // bit 0 known, bits 1-2 kind, bit 3 costKnown, bit 4 metered, bit 31 set
  // (0 = never published = unknown)
  uint32_t v = 0x80000000u;
  if (n.known) v |= 1u;
  v |= (static_cast<uint32_t>(n.kind) & 3u) << 1;
  if (n.costKnown) v |= 8u;
  if (n.metered) v |= 16u;
  return v;
}

NetState UnpackNet(uint32_t v) {
  NetState n;
  if ((v & 0x80000000u) == 0) return n;
  n.known = (v & 1u) != 0;
  n.kind = static_cast<Net>((v >> 1) & 3u);
  n.costKnown = (v & 8u) != 0;
  n.metered = (v & 16u) != 0;
  return n;
}

void Controller::Init(const std::string& configPath, const std::set<std::string>& own,
                      const std::set<std::string>& critical, int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  path_ = configPath;
  own_ = own;
  critical_ = critical;
  store_ = ConfigStore();
  if (!path_.empty()) store_.Load(path_, now);
  dirty_ = false;
  // S3.6: a re-Init (SdmStop then SdmStart in one process) must not keep the
  // previous session's plan: nothing is refused until the first new cycle
  anyRefuse_.store(false, std::memory_order_release);
  nearCap_.store(false, std::memory_order_release);
  capHeadroom_.clear();
  lastUsed_.clear();
  lastFiguresSeq_ = 0;
  std::atomic_store(&snap_, std::shared_ptr<const Snapshot>());
  Republish();
}

void Controller::Republish() {
  const EnforceSwitches sw = store_.switches();
  // S3.8: only a BLOCK rule of an app the user put in scope can ever refuse
  bool anyBlock = false;
  for (const Rule& r : store_.rules()) {
    if (r.enabled && r.action == Action::kBlock && store_.scope().count(r.app)) anyBlock = true;
  }
  needsHook_.store(sw.enforce && anyBlock, std::memory_order_release);
  ipv6Wanted_.store(sw.enforce && anyBlock && sw.ipv6Owner, std::memory_order_release);
  endFlowsWanted_.store(sw.enforce && anyBlock && sw.endOpenFlows, std::memory_order_release);
  // switching enforcement off (or emptying the scope) takes effect at once,
  // before the next cycle
  if (!sw.enforce || !anyBlock) {
    anyRefuse_.store(false, std::memory_order_release);
    nearCap_.store(false, std::memory_order_release);
    capHeadroom_.clear();
  }
}

void Controller::Touch(const std::string& kind, const std::string& ruleId, const std::string& app,
                       const std::string& detail, int64_t now) {
  HistoryEvent e;
  e.at = now;
  e.kind = kind;
  e.ruleId = ruleId;
  e.app = app;
  e.detail = detail;
  store_.AddEvent(e);
  dirty_ = true;
  Republish();
}

std::string Controller::UpsertRule(Rule r, int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  r.app = r.app.empty() ? r.app : NormalizeAppId(r.app);
  // AETHONE itself and the system-critical list can carry a NOTIFY rule,
  // never a BLOCK rule (the UI shows them as protected)
  if (r.action == Action::kBlock && (own_.count(r.app) || critical_.count(r.app))) return "protected-app";
  const bool existed = store_.Find(r.id) != nullptr;
  const std::string err = store_.Upsert(r, now);
  if (!err.empty()) return err;
  Touch(existed ? "rule-changed" : "rule-added", r.id, r.app, ToString(r.action), now);
  return "";
}

bool Controller::DeleteRule(const std::string& id, int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  const Rule* r = store_.Find(id);
  const std::string app = r != nullptr ? r->app : "";
  if (!store_.Delete(id)) return false;
  Touch("rule-deleted", id, app, "", now);
  return true;
}

bool Controller::SetEnabled(const std::string& id, bool on, int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  if (!store_.SetEnabled(id, on, now)) return false;
  const Rule* r = store_.Find(id);
  Touch(on ? "rule-enabled" : "rule-disabled", id, r != nullptr ? r->app : "", "", now);
  return true;
}

bool Controller::Pause(const std::string& id, int64_t until, int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  if (!store_.Pause(id, until, now)) return false;
  const Rule* r = store_.Find(id);
  Touch("rule-paused", id, r != nullptr ? r->app : "", N(until), now);
  return true;
}

int64_t Controller::AddGrant(const std::string& ruleId, const std::string& kind, int64_t extraBytes, int64_t now,
                             const Tz& tz) {
  std::lock_guard<std::mutex> lk(mu_);
  const int64_t id = store_.AddGrant(ruleId, kind, extraBytes, now, tz);
  if (id == 0) return 0;
  const Rule* r = store_.Find(ruleId);
  Touch("grant", ruleId, r != nullptr ? r->app : "", kind + (extraBytes > 0 ? " " + N(extraBytes) : ""), now);
  return id;
}

bool Controller::CancelGrant(int64_t grantId, int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  if (!store_.CancelGrant(grantId)) return false;
  Touch("grant-cancelled", "", "", N(grantId), now);
  return true;
}

void Controller::SetExempt(const std::set<std::string>& apps, int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  std::set<std::string> norm;
  for (const std::string& a : apps) {
    const std::string n = NormalizeAppId(a);
    if (!n.empty()) norm.insert(n);
  }
  store_.SetExempt(norm);
  Touch("exempt", "", "", N(static_cast<int64_t>(store_.exempt().size())), now);
}

void Controller::SetSwitches(const EnforceSwitches& s, int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  store_.SetSwitches(s);
  std::string d = std::string("enforce=") + (s.enforce ? "1" : "0") + " atLeast=" + (s.lowerBoundMayBlock ? "1" : "0") +
                  " hold=" + (s.holdVerifiedVerdicts ? "1" : "0") + " ipv6=" + (s.ipv6Owner ? "1" : "0") +
                  " endFlows=" + (s.endOpenFlows ? "1" : "0");
  Touch("switches", "", "", d, now);
}

EnforceSwitches Controller::Switches() const {
  std::lock_guard<std::mutex> lk(mu_);
  return store_.switches();
}

std::string Controller::SetScope(const std::set<std::string>& apps, int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  std::set<std::string> norm;
  for (const std::string& a : apps) {
    const std::string n = NormalizeAppId(a);
    if (n.empty() || IsReservedApp(n)) return "app";
    if (own_.count(n) || critical_.count(n)) return "protected-app";
    norm.insert(n);
  }
  if (norm == store_.scope()) return "";
  store_.SetScope(norm);
  Touch("scope", "", "", N(static_cast<int64_t>(store_.scope().size())), now);
  return "";
}

std::set<std::string> Controller::Scope() const {
  std::lock_guard<std::mutex> lk(mu_);
  return store_.scope();
}

bool Controller::ClearUnapproved(int64_t now) {
  std::lock_guard<std::mutex> lk(mu_);
  const EnforceSwitches cur = store_.switches();
  const EnforceSwitches ok = WithoutUnapproved(cur);
  if (ok.ipv6Owner == cur.ipv6Owner && ok.endOpenFlows == cur.endOpenFlows) return false;
  store_.SetSwitches(ok);
  Touch("switches", "", "", "unapproved-off ipv6=0 endFlows=0", now);
  return true;
}

CycleOutcome Controller::RunCycle(const CycleInput& in, const UsageFn& usage, const Tz& tz) {
  CycleOutcome out;
  std::lock_guard<std::mutex> lk(mu_);
  const int64_t now = in.now;
  const size_t grantsBefore = store_.grants().size();
  store_.PruneGrants(now);
  if (store_.grants().size() != grantsBefore) dirty_ = true;
  const EnforceSwitches sw = store_.switches();

  PolicyConfig pc;
  pc.enforce = sw.enforce;
  pc.lowerBoundMayBlock = sw.lowerBoundMayBlock;
  pc.holdVerifiedVerdicts = sw.holdVerifiedVerdicts;
  pc.tunCallbackInstalled = in.tunCallbackInstalled;
  pc.tunOwnerIpv6 = in.tunOwnerIpv6 && sw.ipv6Owner;
  pc.sidecarApps = sidecars_;

  Protected guard;
  guard.ownApps = own_;
  guard.criticalApps = critical_;
  guard.exempt = store_.exempt();

  const std::vector<Rule>& rules = store_.rules();
  std::map<std::string, Usage> used;
  for (const Rule& r : rules) {
    if (!r.enabled) continue;
    used[r.id] = usage ? usage(r, now) : Usage::None("no-source");
  }
  auto cap = [&](const std::string& a) { return CapabilityFor(a, in.path, guard, in.health, pc); };

  auto snap = std::make_shared<Snapshot>();
  snap->eval = Evaluate(rules, used, store_.grants(), store_.marks(), cap, store_.profile(), in.net, now, tz);

  const std::shared_ptr<const Snapshot> prev = std::atomic_load(&snap_);
  PlanInput pi;
  pi.rules = &rules;
  pi.eval = &snap->eval;
  pi.grants = &store_.grants();
  pi.verdicts = &store_.verdicts();
  pi.previous = prev ? &prev->plan : nullptr;
  pi.path = in.path;
  pi.net = in.net;
  pi.health = in.health;
  pi.guard = guard;
  pi.proxyBypassers = in.proxyBypassers;
  pi.enforceScope = store_.scope();
  pi.now = now;
  snap->plan = MakePlan(pi, pc);

  // ---- planner memory + history ----
  const size_t marksBefore = store_.marks().size();
  store_.MergeMarks(snap->eval.marks);
  if (store_.marks().size() != marksBefore) dirty_ = true;
  if (!SameVerdicts(store_.verdicts(), snap->plan.verdicts)) {
    store_.SetVerdicts(snap->plan.verdicts);
    dirty_ = true;
  }
  for (const PlanEvent& e : snap->plan.events) {
    HistoryEvent h;
    h.at = now;
    h.kind = HistoryKind(e.kind);
    h.ruleId = e.ruleId;
    h.app = e.app;
    h.detail = e.reason;
    store_.AddEvent(h);
    dirty_ = true;
    if (e.kind == EventKind::kBlockStart) out.newBlocks = true;
  }
  for (const Alert& a : snap->eval.alerts) {
    HistoryEvent h;
    h.at = now;
    h.kind = "alert";
    h.ruleId = a.ruleId;
    h.app = a.app;
    h.detail = std::to_string(a.threshold) + "%" + (a.atLeast ? " at-least" : "") + (a.blocked ? " blocked" : "");
    store_.AddEvent(h);
    dirty_ = true;
  }
  out.events = snap->plan.events.size();
  out.alerts = snap->eval.alerts.size();

  snap->generation = ++generation_;
  snap->builtAt = now;
  snap->path = in.path;
  snap->net = in.net;
  snap->health = in.health;
  snap->switches = sw;
  snap->tunCallbackInstalled = in.tunCallbackInstalled;
  snap->ipv6Covered = pc.tunOwnerIpv6;
  snap->endsOpenFlows = sw.endOpenFlows && in.revalidateBound && in.path == Path::kTun && in.tunCallbackInstalled;
  snap->rules = rules;
  snap->grants = store_.grants();
  snap->exempt = store_.exempt();
  snap->scope = store_.scope();
  snap->protectedApps = own_;
  snap->protectedApps.insert(critical_.begin(), critical_.end());
  snap->sidecarApps = sidecars_;
  snap->configLost = store_.lostReason();
  snap->unloadedRules = store_.unloadedCount();

  // S3.6: measuring cadence near a cap (adaptive flush; see NearCap). A
  // pass without new figures (a user change, a timer pass) keeps the last
  // measured growth instead of reading "no growth".
  const bool fresh = in.figuresSeq == 0 || in.figuresSeq != lastFiguresSeq_;
  bool nearCap = false;
  std::map<std::string, int64_t> headroom;  // S3.9 cap watch
  if (sw.enforce) {
    std::map<std::string, const Rule*> byId;
    for (const Rule& r : rules) byId[r.id] = &r;
    for (const Status& x : snap->eval.statuses) {
      const auto it = byId.find(x.ruleId);
      if (it == byId.end() || !it->second->enabled || it->second->action != Action::kBlock) continue;
      if (x.quality == Quality::kNone || x.effLimit <= 0) continue;
      // S3.9.1: only a figure the store really recorded for this rule's
      // counted window. Before the window starts (a CUSTOM window ahead, a
      // rule created after the last flush) the figure is «exact 0» with no
      // source: the app's bytes then are not the rule's, and watching them
      // would only bring flushes forward again and again (≤ 1/s). The watch
      // never changes what a rule counts — it only times the record.
      if (x.source == "none") continue;
      // only a rule still below its cap: a released / paused / expired /
      // over-but-not-refusable one gains nothing from faster measuring
      if (x.state != State::kOk && x.state != State::kWarn && x.state != State::kNear) continue;
      if (snap->plan.refuse.count(x.app)) continue;  // already refused: nothing to catch
      if (!store_.scope().count(x.app)) continue;    // S3.8: never refused: nothing to catch
      const bool pct = x.used >= x.effLimit / 100 * kNearCapPercent;
      const bool soon = x.depletionAt && *x.depletionAt >= now && *x.depletionAt - now <= kNearCapLeadMs;
      // the measured growth since the previous figure: at that pace the cap
      // is within kNearCapSteps more figures (a fast download from far below)
      const int64_t grew = GrowthLocked(x, fresh);
      const bool fast = grew > 0 && x.used + grew * kNearCapSteps >= x.effLimit;
      if (pct || soon || fast) nearCap = true;
      // S3.9: bytes left to this cap, as recorded (an at-least figure only while it may block — D3)
      // and only on a network the rule counts now (bytes it does not count
      // would bring flushes forward for nothing)
      if ((x.quality == Quality::kExact || sw.lowerBoundMayBlock) &&
          NetMatches(it->second->net, it->second->cost, in.net) == Match::kYes) {
        const int64_t left = x.effLimit - x.used;
        if (left > 0) {
          auto h = headroom.find(x.app);
          if (h == headroom.end()) headroom.emplace(x.app, left);
          else if (left < h->second) h->second = left;
        }
      }
    }
  }
  capHeadroom_.swap(headroom);
  // remember each rule's figure for the next pass (rules gone are dropped)
  if (fresh) {
    std::map<std::string, std::pair<int64_t, int64_t>> seen;
    for (const Status& x : snap->eval.statuses) {
      if (x.quality != Quality::kNone) seen[x.ruleId] = {x.used, GrowthLocked(x, true)};
    }
    lastUsed_.swap(seen);
    lastFiguresSeq_ = in.figuresSeq;
  }
  nearCap_.store(nearCap, std::memory_order_release);
  const bool refuseAny = sw.enforce && !snap->plan.refuse.empty();
  std::atomic_store(&snap_, std::shared_ptr<const Snapshot>(std::move(snap)));
  anyRefuse_.store(refuseAny, std::memory_order_release);
  Republish();
  cycles_.fetch_add(1);
  return out;
}

std::map<std::string, int64_t> Controller::CapHeadroom() const {
  std::lock_guard<std::mutex> lk(mu_);
  return capHeadroom_;
}

int64_t Controller::GrowthLocked(const Status& x, bool fresh) const {
  const auto it = lastUsed_.find(x.ruleId);
  if (it == lastUsed_.end()) return 0;
  if (!fresh) return it->second.second;
  return x.used > it->second.first ? x.used - it->second.first : 0;
}

bool Controller::Save(std::string* err) {
  std::lock_guard<std::mutex> lk(mu_);
  if (!dirty_ || path_.empty()) return true;
  if (!store_.SaveAtomic(path_, err)) return false;
  dirty_ = false;
  return true;
}

void Controller::PublishNet(const NetState& n) { net_.store(PackNet(n), std::memory_order_release); }

NetState Controller::NetNow() const { return UnpackNet(net_.load(std::memory_order_acquire)); }

bool Controller::Refuse(const std::string& app) const {
  if (!AnyRefuse() || app.empty() || IsReservedApp(app)) return false;
  const std::shared_ptr<const Snapshot> s = std::atomic_load(&snap_);
  if (!s || !s->switches.enforce) return false;
  // own / critical are never in the refuse set (MakePlan), checked again
  // here so a stale snapshot can never refuse them. S3.8: read from the
  // snapshot, not from own_ / critical_ (a re-Init replaces those while a
  // hook may still be in here); an app outside the scope never.
  if (s->protectedApps.count(app) || !s->scope.count(app)) return false;
  const bool r = ShouldRefuse(s->plan, app, NetNow());
  if (r) refuseHits_.fetch_add(1, std::memory_order_relaxed);
  return r;
}

void Controller::SetSidecars(const std::set<std::string>& apps) {
  std::set<std::string> n;
  for (const std::string& a : apps) {
    const std::string id = NormalizeAppId(a);
    if (!id.empty() && !IsReservedApp(id)) n.insert(id);
  }
  std::lock_guard<std::mutex> lk(mu_);
  sidecars_ = n;
}

std::set<std::string> Controller::Sidecars() const {
  std::lock_guard<std::mutex> lk(mu_);
  return sidecars_;
}

bool Controller::SidecarRefused(const std::string& app) const {
  if (!AnyRefuse() || app.empty() || IsReservedApp(app)) return false;
  const std::shared_ptr<const Snapshot> s = std::atomic_load(&snap_);
  if (!s || !s->switches.enforce) return false;
  if (!s->sidecarApps.count(app) || s->protectedApps.count(app) || !s->scope.count(app)) return false;
  return ShouldRefuse(s->plan, app, NetNow());
}

std::shared_ptr<const Snapshot> Controller::Current() const { return std::atomic_load(&snap_); }

std::string Controller::StateJson() const {
  const std::shared_ptr<const Snapshot> s = std::atomic_load(&snap_);
  if (!s) return "{\"ready\":false}";
  std::map<std::string, const Status*> st;
  for (const Status& x : s->eval.statuses) st[x.ruleId] = &x;
  std::string j = "{\"ready\":true,\"generation\":" + std::to_string(s->generation) + ",\"builtAt\":" + N(s->builtAt);
  j += ",\"path\":" + Js(ToString(s->path)) + ",\"net\":" + NetJson(s->net);
  j += ",\"dataState\":" + Js(s->plan.dataState) + ",\"gapNow\":" + B(s->plan.gapNow);
  j += ",\"health\":{\"etw\":" + B(s->health.etwRunning) + ",\"ledger\":" + B(s->health.ledgerRunning) +
       ",\"storeDegraded\":" + B(s->health.storeDegraded) + ",\"coveredUntil\":" + N(s->health.coveredUntil) + "}";
  const EnforceSwitches& w = s->switches;
  j += ",\"switches\":{\"enforce\":" + B(w.enforce) + ",\"atLeastMayBlock\":" + B(w.lowerBoundMayBlock) +
       ",\"holdVerified\":" + B(w.holdVerifiedVerdicts) + ",\"ipv6Owner\":" + B(w.ipv6Owner) +
       ",\"endOpenFlows\":" + B(w.endOpenFlows) + "}";
  // what the enforcement really covers right now (never claimed wider)
  j += ",\"coverage\":{\"tunHook\":" + B(s->tunCallbackInstalled) + ",\"ipv6\":" + B(s->ipv6Covered) +
       ",\"openFlows\":" + B(s->endsOpenFlows) + "}";
  j += ",\"configLost\":" + Js(s->configLost) + ",\"unloadedRules\":" + std::to_string(s->unloadedRules);
  j += ",\"rules\":[";
  for (size_t i = 0; i < s->rules.size(); ++i) {
    const Rule& r = s->rules[i];
    if (i) j += ",";
    j += "{\"id\":" + Js(r.id) + ",\"app\":" + Js(r.app) + ",\"limit\":" + N(r.limitBytes) +
         ",\"period\":" + Js(ToString(r.period)) + ",\"net\":" + Js(ToString(r.net)) + ",\"cost\":" +
         Js(ToString(r.cost)) + ",\"action\":" + Js(ToString(r.action)) + ",\"enabled\":" + B(r.enabled) +
         ",\"startDay\":" + std::to_string(r.startDay) + ",\"weekStart\":" + std::to_string(r.weekStart) +
         ",\"customFrom\":" + N(r.customFrom) + ",\"customTo\":" + N(r.customTo) + ",\"pausedUntil\":" +
         N(r.pausedUntil) + ",\"thresholds\":[";
    for (size_t k = 0; k < r.thresholds.size(); ++k) j += (k ? "," : "") + std::to_string(r.thresholds[k]);
    j += "]";
    const auto it = st.find(r.id);
    if (it != st.end()) {
      const Status& x = *it->second;
      j += ",\"status\":{\"state\":" + Js(ToString(x.state)) + ",\"used\":" + N(x.used) + ",\"up\":" + N(x.up) +
           ",\"down\":" + N(x.down) + ",\"quality\":" + Js(ToString(x.quality)) + ",\"source\":" + Js(x.source) +
           ",\"qualityReasons\":" + Arr(x.qualityReasons) + ",\"effLimit\":" + N(x.effLimit) +
           ",\"extra\":" + N(x.extraBytes) + ",\"windowStart\":" + N(x.window.start) + ",\"windowEnd\":" +
           N(x.window.end) + ",\"forecastEnd\":" + N(x.forecastEnd) + ",\"depletionAt\":" +
           N(x.depletionAt ? *x.depletionAt : 0) + ",\"releasedUntil\":" +
           N(x.releasedUntil ? *x.releasedUntil : 0) + ",\"note\":" + Js(x.enforcementNote) +
           ",\"unmeasured\":" + Js(x.unmeasuredReason) + "}";
    }
    j += "}";
  }
  j += "],\"apps\":[";
  bool first = true;
  for (const auto& kv : s->plan.apps) {
    const AppPlan& a = kv.second;
    if (!first) j += ",";
    first = false;
    // the verdict behind a block (when / with which quality it was verified)
    int64_t verifiedAt = 0;
    std::string vq;
    for (const Verdict& v : s->plan.verdicts) {
      if (v.app == a.app && (verifiedAt == 0 || v.verifiedAt < verifiedAt)) {
        verifiedAt = v.verifiedAt;
        vq = ToString(v.quality);
      }
    }
    j += "{\"app\":" + Js(a.app) + ",\"block\":" + B(a.block) + ",\"wouldBlock\":" + B(a.wouldBlock) +
         ",\"mechanism\":" + Js(ToString(a.mechanism)) + ",\"coverage\":" + Js(ToString(a.coverage)) +
         ",\"quality\":" + Js(ToString(a.quality)) + ",\"reasons\":" + Arr(a.reasons) + ",\"rules\":" +
         Arr(a.ruleIds) + ",\"verifiedAt\":" + N(verifiedAt) + ",\"verifiedQuality\":" + Js(vq) + "}";
  }
  j += "],\"grants\":[";
  for (size_t i = 0; i < s->grants.size(); ++i) {
    const Grant& g = s->grants[i];
    j += (i ? "," : "") + std::string("{\"id\":") + N(g.id) + ",\"rule\":" + Js(g.ruleId) + ",\"kind\":" + Js(g.kind) +
         ",\"until\":" + N(g.until) + ",\"extra\":" + N(g.extraBytes) + "}";
  }
  j += "],\"exempt\":[";
  first = true;
  for (const std::string& a : s->exempt) {
    j += (first ? "" : ",") + Js(a);
    first = false;
  }
  // S3.8: the apps the user allowed to be blocked, and which experimental
  // switches this build lets the user turn on at all
  j += "],\"scope\":[";
  first = true;
  for (const std::string& a : s->scope) {
    j += (first ? "" : ",") + Js(a);
    first = false;
  }
  j += "],\"approved\":{\"ipv6Owner\":" + B(kD5Approved) + ",\"endOpenFlows\":" + B(kD6Approved) + "}";
  return j + "}";
}

std::string Controller::HistoryJson(const std::string& app, size_t limit) const {
  std::vector<HistoryEvent> h;
  {
    std::lock_guard<std::mutex> lk(mu_);
    h = store_.History(app.empty() ? app : NormalizeAppId(app), limit);
  }
  std::string j = "[";
  for (size_t i = 0; i < h.size(); ++i) {
    j += (i ? "," : "") + std::string("{\"at\":") + N(h[i].at) + ",\"kind\":" + Js(h[i].kind) + ",\"rule\":" +
         Js(h[i].ruleId) + ",\"app\":" + Js(h[i].app) + ",\"detail\":" + Js(h[i].detail) + "}";
  }
  return j + "]";
}

}  // namespace sdm
}  // namespace aethone
