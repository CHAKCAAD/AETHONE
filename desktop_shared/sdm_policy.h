// sdm_policy.h — Smart Data Manager (Windows) stage S3: the enforcement
// planner. Pure (no I/O, no OS, no clock): host-tested in
// tests/sdm_policy_test.cpp under UBSan, and built with the runner's MSVC
// flags (/W4 /WX /D_HAS_EXCEPTIONS=0).
//
// sdm_model::Evaluate answers "which rule is over its limit"; this layer
// answers the question the enforcement hooks ask — "may AETHONE refuse THIS
// app's NEW flows NOW, on THIS path, and why (not)?" — and keeps the answer
// honest when the measurement is partial:
//
//   * quality gate: kExact and kLowerBound may block ONLY when the counted
//     figure is >= the effective limit (a lower bound can make a block late,
//     never early). kNone never blocks: the rule is "unenforced" and the user
//     is told so (warn-only). These are the S1 model's rules; this layer
//     re-checks them so a wrong caller cannot block on a guess;
//   * verdicts: an overage that WAS verified (exact / at-least >= limit) is
//     a fact about that rule's window — bytes cannot be un-used. When the
//     measurement later degrades (ETW stops, store degraded, coverage gap)
//     the verdict may be HELD until the window ends, the rule changes, or the
//     user releases it (PolicyConfig::holdVerifiedVerdicts, pending the
//     owner's decision D2). It is never created from unmeasured data;
//   * scope: only the app the rule names, only the networks the rule names,
//     only on a path AETHONE really controls (TUN route callback = tun-reject,
//     System Proxy front = proxy-refuse, a process AETHONE supervises itself
//     = sidecar-stop on any path). Reserved ids ("~unattributed",
//     "~unmeasured", "~aethone-overhead"), AETHONE itself, system-critical
//     apps and the user's exemptions are never blocked;
//   * coverage of the block: on the System Proxy path a proxy-unaware app
//     (seen going direct by ETW) is not stopped by refusing it at the front;
//     on the TUN path an IPv6 flow has no owner (flow_owner_windows is
//     IPv4-only today). The plan says "partial" with the reason — it never
//     claims a block it cannot deliver;
//   * hysteresis: a block lifts when the window rolls over, a grant / pause
//     applies, or the rule changes — not because a figure flickered.
//
// Nothing here installs a filter. The planner's output is consumed by the
// route callback / the front (S3 wiring, gated by PolicyConfig::enforce,
// default OFF until the owner approves the enforcement scope, D1).
#pragma once

#include <cstdint>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "sdm_model.h"

namespace aethone {
namespace sdm {

// ---- where traffic flows right now ------------------------------------------
enum class Path {
  kOff,    // no AETHONE session: nothing can be enforced
  kTun,    // TUN: every flow passes the route callback (when installed)
  kProxy,  // System Proxy: only proxy-aware apps reach the front
};
const char* ToString(Path p);

// ---- the measurement's health, as the service reports it --------------------
struct Health {
  bool etwRunning = false;
  bool ledgerRunning = false;
  bool storeDegraded = false;
  int64_t storeDegradedSince = 0;
  // the newest moment some source's coverage reaches (0 = none at all)
  int64_t coveredUntil = 0;
};

// ---- the owner's decisions, as switches (defaults = the conservative side) ---
struct PolicyConfig {
  // D1: may the plan be applied at all? false = plan + show, block nothing.
  bool enforce = false;
  // D3: may a lower-bound figure that already reached the limit block?
  // (true is sound: the real usage is >= the figure >= the limit)
  bool lowerBoundMayBlock = true;
  // D2: keep a verified overage blocking while measurement is degraded
  bool holdVerifiedVerdicts = true;
  // how stale the coverage may be before the data counts as "gap now"
  int64_t gapAfterMs = 3 * kMinuteMs;
  // the TUN route callback is installed for this session (no callback = no
  // per-flow decision is possible)
  bool tunCallbackInstalled = false;
  // owner lookup covers IPv6 flows (false today: flow_owner_windows is v4)
  bool tunOwnerIpv6 = false;
  // Telegram Proxy (TGP): the apps whose PROCESS AETHONE itself supervises
  // (NormalizeAppId form; today only the bundled aethone-tgproxy.exe). Their
  // block is path-independent: Mechanism::kSidecar (the supervisor stops the
  // process and holds it down, plus a WFP block on its app id), effective
  // with the VPN on OR off (Path::kOff included) and with or without the TUN
  // route callback. Protection, D1 and the S3.8 scope gate still apply.
  std::set<std::string> sidecarApps;
};

// ---- who may never be blocked ------------------------------------------------
struct Protected {
  std::set<std::string> ownApps;       // AETHONE UI / cores (NormalizeAppId form)
  std::set<std::string> criticalApps;  // system-critical (sdm_direct.h list)
  std::set<std::string> exempt;        // the user's exemptions
};

// one verified overage (persisted by the rule store)
struct Verdict {
  std::string ruleId, app;
  int64_t windowStart = 0, windowEnd = 0;
  int64_t used = 0, limit = 0;
  Quality quality = Quality::kExact;  // the quality it was verified with
  int64_t ruleUpdatedAt = 0;          // the rule version it belongs to
  int64_t verifiedAt = 0;
  Net net = Net::kAny;
  Cost cost = Cost::kAny;
};

// what the plan says about one app
enum class Mechanism {
  kNone,         // nothing to do / cannot
  kTunReject,    // the route callback answers REJECT for new flows
  kProxyRefuse,  // the front refuses the app's requests
  kSidecar,      // TGP: AETHONE stops the app's own process (any path)
};
const char* ToString(Mechanism m);

enum class Coverage {
  kFull,     // every flow of the app on this path is decided by AETHONE
  kPartial,  // some flows escape (IPv6 without owner, proxy-unaware app)
  kNone,
};
const char* ToString(Coverage c);

struct AppPlan {
  std::string app;
  bool block = false;            // refuse new flows (only when enforce)
  bool wouldBlock = false;       // block if enforce were on (shown in UI)
  Mechanism mechanism = Mechanism::kNone;
  Coverage coverage = Coverage::kNone;
  std::vector<std::string> ruleIds;  // the rules that decide it
  std::set<Scope> scopes;            // networks the block applies to
  // why it is (not) blocked: verified-exact, verified-at-least,
  // held-verdict, unmeasured-warn-only, lower-bound-not-allowed,
  // vpn-off, no-route-callback, proxy-unaware, ipv6-unowned,
  // own-app, critical-app, exempt, reserved-app, store-degraded,
  // other-network, network-unknown, enforcement-off, not-in-scope ...
  std::vector<std::string> reasons;
  Quality quality = Quality::kNone;  // the weakest quality behind the decision
};

enum class EventKind {
  kBlockStart,
  kBlockEnd,
  kUnenforced,      // a BLOCK rule is over / near but its data is unmeasured
  kVerdictHeld,     // measurement degraded; a verified block is held
  kVerdictDropped,  // a held verdict ended (window / rule change / release)
};
const char* ToString(EventKind k);

struct PlanEvent {
  EventKind kind;
  std::string app, ruleId, reason;
};

struct Plan {
  std::map<std::string, AppPlan> apps;  // only apps with a BLOCK rule
  std::vector<Verdict> verdicts;        // the verdicts to persist
  std::vector<PlanEvent> events;        // transitions since the previous plan
  bool gapNow = false;                  // no source covers the recent past
  std::string dataState;                // ok | lower-bound | gap | degraded
  // the set the hooks read: app -> networks it is refused on
  std::map<std::string, std::set<Scope>> refuse;
};

struct PlanInput {
  const std::vector<Rule>* rules = nullptr;
  const Result* eval = nullptr;  // sdm_model::Evaluate of the same moment
  const std::vector<Grant>* grants = nullptr;
  const std::vector<Verdict>* verdicts = nullptr;  // persisted from before
  const Plan* previous = nullptr;                  // for transitions
  Path path = Path::kOff;
  NetState net;
  Health health;
  Protected guard;
  // apps ETW saw going around the System Proxy during this session
  std::set<std::string> proxyBypassers;
  // S3.8 selective enforcement: the apps the user explicitly allowed AETHONE
  // to block (sdm_config EnforceScope). An app outside it is never refused,
  // whatever its rules say: it is planned and shown («would block»,
  // reason not-in-scope) and nothing more. Empty (the default) = nothing is
  // refused even with PolicyConfig::enforce on. Independent of routing
  // rules; never filled from installed / detected apps.
  std::set<std::string> enforceScope;
  int64_t now = 0;
};

Plan MakePlan(const PlanInput& in, const PolicyConfig& cfg);

// The question a hook asks for one new flow: refuse it?
// app = the flow owner's NormalizeAppId ("" = unknown owner: never refused
// by a quota — an unknown owner is not charged and not blocked).
bool ShouldRefuse(const Plan& plan, const std::string& app, const NetState& net);

// the capability the S1 evaluator asks for (what the plan would allow)
Capability CapabilityFor(const std::string& app, Path path, const Protected& guard, const Health& health,
                         const PolicyConfig& cfg);

}  // namespace sdm
}  // namespace aethone
