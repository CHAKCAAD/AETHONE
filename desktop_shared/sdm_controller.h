// sdm_controller.h — Smart Data Manager (Windows) stage S3.5: the one object
// that ties the S3 pieces into a running feature.
//
//   config (sdm_config) ─┐
//   usage  (UsageFn)  ───┼─► RunCycle: Evaluate (S1) ► MakePlan (S3) ─► Snapshot
//   health / path / net ─┘                                               │
//          route callback / revalidate / System Proxy front ◄── Refuse() ┘
//
// Threads and costs (the engine contract):
//   * RunCycle runs on the SDM planner thread (and after a user change, on
//     the channel's worker thread). It holds the controller mutex for one
//     pass (S3 bench: 100 BLOCK rules ≈ 26 ms on the host). It never runs on
//     zeptun's engine thread or the front's request threads;
//   * the hooks (Refuse / AnyRefuse / NeedsRouteHook) take NO lock and do no
//     I/O: an atomic flag answers the common "nothing is refused" case, and
//     otherwise an immutable snapshot published with std::atomic_store is
//     read (O(log n)). A cycle swaps the snapshot whole: a hook sees either
//     the previous plan or the new one, never half of one;
//   * the network a flow is on is published separately (PublishNet) so a
//     network switch takes effect at the next flow, without waiting for the
//     next cycle (the refuse set holds every over-limit scope);
//   * Save() writes sdm_config.tsv atomically and only when something
//     changed; the caller calls it on the planner thread.
//
// Safety rules kept here (in addition to the planner's own):
//   * enforcement is OFF unless the user's EnforceSwitches::enforce is on
//     (default off); with it off the plan is computed and shown
//     ("would block"), nothing is refused;
//   * an unknown owner ("") and the reserved ids are never refused;
//   * AETHONE's own processes and the system-critical list are passed in
//     as Protected and can never be blocked, whatever the user's rules say;
//   * a lost / corrupt configuration starts EMPTY (no rule = nothing
//     blocks) and the state says so (configLost).
//
// Pure C++17 (no OS calls): host-tested in tests/sdm_controller_test.cpp
// and built with the runner's flags (/W4 /WX /D_HAS_EXCEPTIONS=0).
#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "sdm_config.h"
#include "sdm_model.h"
#include "sdm_policy.h"

namespace aethone {
namespace sdm {

// what the engine knows about the session at the moment of a cycle
struct CycleInput {
  Path path = Path::kOff;
  bool tunCallbackInstalled = false;  // RouteTunFlow is installed for this TUN
  bool tunOwnerIpv6 = false;          // the IPv6 owner lookup is wired (D5 code present)
  bool revalidateBound = false;       // zeptun_revalidate_flows is bound (D6 code present)
  NetState net;
  Health health;
  std::set<std::string> proxyBypassers;  // NormalizeAppId form
  int64_t now = 0;
  // S3.6: a number that changes whenever the usage figures may have moved
  // (the service's flush count); 0 = unknown (every pass counts as fresh)
  uint64_t figuresSeq = 0;
};

// one immutable published state (what the hooks and the UI read)
struct Snapshot {
  uint64_t generation = 0;
  int64_t builtAt = 0;
  Path path = Path::kOff;
  NetState net;
  Health health;
  EnforceSwitches switches;
  bool tunCallbackInstalled = false;
  bool ipv6Covered = false;     // D5 switch on AND the lookup wired
  bool endsOpenFlows = false;   // D6 switch on AND revalidate bound on TUN
  std::vector<Rule> rules;
  std::vector<Grant> grants;
  std::set<std::string> exempt;
  std::set<std::string> scope;  // S3.8: the apps the user allowed to be blocked
  // S3.8: own + critical as of this snapshot's Init (the hooks read them
  // here, never the controller's members, which a re-Init replaces)
  std::set<std::string> protectedApps;
  // TGP: the apps AETHONE supervises itself (sdm_policy kSidecar), as of
  // this cycle
  std::set<std::string> sidecarApps;
  Result eval;
  Plan plan;
  std::string configLost;
  size_t unloadedRules = 0;
};

struct CycleOutcome {
  bool newBlocks = false;  // some app became blocked (ask for revalidation)
  size_t events = 0;
  size_t alerts = 0;
};

class Controller {
 public:
  using UsageFn = std::function<Usage(const Rule&, int64_t now)>;

  // own = AETHONE's processes, critical = sdm_direct CriticalApps(); both
  // NormalizeAppId form. Loads configPath ("" = memory only).
  void Init(const std::string& configPath, const std::set<std::string>& own, const std::set<std::string>& critical,
            int64_t now);

  // ---- user changes (any thread; "" / true = done) ----
  std::string UpsertRule(Rule r, int64_t now);
  bool DeleteRule(const std::string& id, int64_t now);
  bool SetEnabled(const std::string& id, bool on, int64_t now);
  bool Pause(const std::string& id, int64_t until, int64_t now);
  int64_t AddGrant(const std::string& ruleId, const std::string& kind, int64_t extraBytes, int64_t now, const Tz& tz);
  bool CancelGrant(int64_t grantId, int64_t now);
  // exemptions: never block these apps (own / critical are added anyway)
  void SetExempt(const std::set<std::string>& apps, int64_t now);
  void SetSwitches(const EnforceSwitches& s, int64_t now);
  EnforceSwitches Switches() const;
  // S3.8 selective enforcement: the whole set of apps the user explicitly
  // allowed AETHONE to block (replaces the previous set; paths are
  // normalized). "" = applied; "app" (an empty / relative / reserved id) or
  // "protected-app" (AETHONE itself or a system-critical app) = refused and
  // NOTHING changed. Changing the scope changes nothing else: no rule, no
  // counting, no grant, no exemption, no routing rule.
  std::string SetScope(const std::set<std::string>& apps, int64_t now);
  std::set<std::string> Scope() const;
  // S3.8: switches D5 / D6 off when this build does not approve them
  // (sdm_config kD5Approved / kD6Approved); true when something changed
  bool ClearUnapproved(int64_t now);

  // TGP: the apps whose process AETHONE supervises (NormalizeAppId form;
  // today the bundled Telegram Proxy). Their quota block is path-independent
  // (sdm_policy Mechanism::kSidecar): the supervisor reads SidecarRefused()
  // after each cycle. Replaces the previous set; takes effect at the next
  // cycle; survives a re-Init (it is the build's, not the user's).
  void SetSidecars(const std::set<std::string>& apps);
  std::set<std::string> Sidecars() const;

  // ---- the planner pass ----
  CycleOutcome RunCycle(const CycleInput& in, const UsageFn& usage, const Tz& tz);
  // writes the configuration when it changed; true when nothing to do or saved
  bool Save(std::string* err);

  // ---- hooks (lock-free) ----
  void PublishNet(const NetState& n);
  NetState NetNow() const;
  bool AnyRefuse() const { return anyRefuse_.load(std::memory_order_acquire); }
  // app = NormalizeAppId of the flow's owner ("" = unknown → false)
  bool Refuse(const std::string& app) const;
  // a TUN session needs RouteTunFlow for quotas: enforcement on and at least
  // one enabled BLOCK rule whose app is in the enforcement scope (D1 + S3.8:
  // installed only when really needed)
  // TGP: the published plan refuses this sidecar app on the network of the
  // moment (D1 on, in scope, not protected). Lock-free like Refuse(), but it
  // does not count a refused flow (the supervisor asks, not a flow).
  bool SidecarRefused(const std::string& app) const;
  bool NeedsRouteHook() const { return needsHook_.load(std::memory_order_acquire); }
  bool Ipv6OwnerWanted() const { return ipv6Wanted_.load(std::memory_order_acquire); }
  bool EndOpenFlowsWanted() const { return endFlowsWanted_.load(std::memory_order_acquire); }
  // S3.6 adaptive flush: enforcement on and an enabled BLOCK rule below its
  // cap whose measured figure (never an unmeasured one) is within
  // kNearCapPercent of its limit, or whose forecast reaches the limit within
  // kNearCapLeadMs, or whose last measured growth would reach it within
  // kNearCapSteps more figures, and whose app is not refused yet. The engine then measures more often (the
  // flush interval only: nothing is blocked earlier — D3, no prediction).
  bool NearCap() const { return nearCap_.load(std::memory_order_acquire); }
  static constexpr int kNearCapPercent = 80;
  static constexpr int64_t kNearCapLeadMs = 120000;
  static constexpr int64_t kNearCapSteps = 3;
  // S3.9 cap watch: for every app the same rules as NearCap concern (enforcement on, an enabled BLOCK rule
  // below its cap, measured exact — or at-least with D3 on —, in scope, not refused yet), the bytes left to
  // its nearest cap as of the figures of the last pass (limit - recorded use, > 0). The engine hands it to
  // the measuring service, which records (flushes) as soon as that many unrecorded bytes of the app were
  // seen. Only WHEN figures are recorded changes: a block still needs the recorded figure to reach the cap
  // (D3, nothing is blocked on a forecast). Empty when nothing is watched.
  std::map<std::string, int64_t> CapHeadroom() const;
  std::shared_ptr<const Snapshot> Current() const;

  // ---- UI ----
  std::string StateJson() const;
  std::string HistoryJson(const std::string& app, size_t limit) const;

  // counters (the status surface)
  uint64_t refuseHits() const { return refuseHits_.load(); }
  uint64_t cycles() const { return cycles_.load(); }

 private:
  void Touch(const std::string& kind, const std::string& ruleId, const std::string& app, const std::string& detail,
             int64_t now);  // mu_ held
  void Republish();         // mu_ held: flags from the configuration
  int64_t GrowthLocked(const Status& x, bool fresh) const;  // mu_ held

  mutable std::mutex mu_;
  ConfigStore store_;
  std::string path_;
  std::set<std::string> own_, critical_;
  std::set<std::string> sidecars_;  // mu_ held
  bool dirty_ = false;
  std::shared_ptr<const Snapshot> snap_;  // std::atomic_load / atomic_store only
  uint64_t generation_ = 0;
  std::atomic<bool> anyRefuse_{false};
  std::atomic<bool> needsHook_{false};
  std::atomic<bool> ipv6Wanted_{false};
  std::atomic<bool> endFlowsWanted_{false};
  std::atomic<bool> nearCap_{false};
  // mu_ held: rule id -> (last measured figure, its last growth)
  std::map<std::string, std::pair<int64_t, int64_t>> lastUsed_;
  std::map<std::string, int64_t> capHeadroom_;  // S3.9, mu_ held
  uint64_t lastFiguresSeq_ = 0;
  std::atomic<uint32_t> net_{0};
  mutable std::atomic<uint64_t> refuseHits_{0};
  std::atomic<uint64_t> cycles_{0};
};

// packing of a NetState into one atomic word (exposed for tests)
uint32_t PackNet(const NetState& n);
NetState UnpackNet(uint32_t v);

}  // namespace sdm
}  // namespace aethone
