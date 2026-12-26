// sdm_policy.cpp — see sdm_policy.h.
#include "sdm_policy.h"

#include <algorithm>

namespace aethone {
namespace sdm {

const char* ToString(Path p) {
  switch (p) {
    case Path::kOff: return "off";
    case Path::kTun: return "tun";
    case Path::kProxy: return "proxy";
  }
  return "off";
}
const char* ToString(Mechanism m) {
  switch (m) {
    case Mechanism::kNone: return "none";
    case Mechanism::kTunReject: return "tun-reject";
    case Mechanism::kProxyRefuse: return "proxy-refuse";
    case Mechanism::kSidecar: return "sidecar-stop";
  }
  return "none";
}
const char* ToString(Coverage c) {
  switch (c) {
    case Coverage::kFull: return "full";
    case Coverage::kPartial: return "partial";
    case Coverage::kNone: return "none";
  }
  return "none";
}
const char* ToString(EventKind k) {
  switch (k) {
    case EventKind::kBlockStart: return "block-start";
    case EventKind::kBlockEnd: return "block-end";
    case EventKind::kUnenforced: return "unenforced";
    case EventKind::kVerdictHeld: return "verdict-held";
    case EventKind::kVerdictDropped: return "verdict-dropped";
  }
  return "?";
}

namespace {

int Rank(Quality q) { return q == Quality::kExact ? 2 : q == Quality::kLowerBound ? 1 : 0; }
Quality Weakest(Quality a, Quality b) { return Rank(a) <= Rank(b) ? a : b; }

void AddReason(std::vector<std::string>* v, const std::string& r) {
  if (std::find(v->begin(), v->end(), r) == v->end()) v->push_back(r);
}
bool HasReason(const AppPlan& p, const std::string& r) {
  return std::find(p.reasons.begin(), p.reasons.end(), r) != p.reasons.end();
}

// states in which a rule may not block at all (whatever the data says)
bool QuietState(State s) {
  return s == State::kDisabled || s == State::kPaused || s == State::kExpired || s == State::kReleased;
}

// a protection reason (never blocked), "" when the app may be blocked
std::string Protection(const std::string& app, const Protected& g) {
  if (app.empty() || IsReservedApp(app)) return "reserved-app";
  if (g.ownApps.count(app)) return "own-app";
  if (g.criticalApps.count(app)) return "critical-app";
  if (g.exempt.count(app)) return "exempt";
  return "";
}

const Verdict* FindVerdict(const std::vector<Verdict>* vs, const std::string& ruleId) {
  if (vs == nullptr) return nullptr;
  for (const Verdict& v : *vs) {
    if (v.ruleId == ruleId) return &v;
  }
  return nullptr;
}

}  // namespace

Capability CapabilityFor(const std::string& app, Path path, const Protected& guard, const Health& health,
                         const PolicyConfig& cfg) {
  const std::string p = Protection(app, guard);
  if (!p.empty()) return Capability{false, p};
  // TGP: AETHONE owns this process — stopping it needs no session / hook
  if (cfg.sidecarApps.count(app)) {
    if (health.storeDegraded) return Capability{false, "store-degraded"};
    return Capability{true, ""};
  }
  if (path == Path::kOff) return Capability{false, "vpn-off"};
  if (path == Path::kTun && !cfg.tunCallbackInstalled) return Capability{false, "no-route-callback"};
  // a degraded store lost the past: nothing NEW may be verified on it
  if (health.storeDegraded) return Capability{false, "store-degraded"};
  return Capability{true, ""};
}

Plan MakePlan(const PlanInput& in, const PolicyConfig& cfg) {
  Plan plan;
  const int64_t now = in.now;
  plan.gapNow = in.health.coveredUntil <= 0 || now - in.health.coveredUntil > cfg.gapAfterMs;
  plan.dataState = in.health.storeDegraded ? "degraded"
                   : plan.gapNow           ? "gap"
                   : !in.health.etwRunning ? "lower-bound"
                                           : "ok";
  const bool measurementWeak = in.health.storeDegraded || plan.gapNow;

  std::map<std::string, const Status*> statusOf;
  if (in.eval != nullptr) {
    for (const Status& s : in.eval->statuses) statusOf[s.ruleId] = &s;
  }
  if (in.rules == nullptr) return plan;

  for (const Rule& r : *in.rules) {
    if (r.action != Action::kBlock || !r.enabled) continue;
    const auto sit = statusOf.find(r.id);
    if (sit == statusOf.end()) continue;  // not evaluated: nothing is decided on it
    const Status& s = *sit->second;
    AppPlan& ap = plan.apps[r.app];
    ap.app = r.app;
    if (ap.ruleIds.empty()) ap.quality = Quality::kExact;

    const Verdict* old = FindVerdict(in.verdicts, r.id);
    const bool sameWindow = old != nullptr && old->windowStart == s.window.start && old->windowEnd == s.window.end;
    const bool sameRule = old != nullptr && old->ruleUpdatedAt == r.updatedAt && old->app == r.app;

    bool over = false;
    Quality q = s.quality;
    std::string why;
    const bool reachedByData = s.quality != Quality::kNone && s.effLimit > 0 && s.used >= s.effLimit;

    if (QuietState(s.state)) {
      // paused / released / disabled / expired: never blocks; a verdict ends
      if (old != nullptr) {
        plan.events.push_back({EventKind::kVerdictDropped, r.app, r.id,
                               s.state == State::kReleased ? "released" : ToString(s.state)});
      }
      continue;
    }

    // a degraded store lost the past: NO verdict is created on it, whatever
    // else would keep the app from being enforced right now (vpn-off,
    // exempt, no callback — CapabilityFor answers only its first reason)
    if (reachedByData && (s.quality == Quality::kExact || cfg.lowerBoundMayBlock) &&
        !in.health.storeDegraded) {
      over = true;
      why = s.quality == Quality::kExact ? "verified-exact" : "verified-at-least";
      Verdict v;
      v.ruleId = r.id;
      v.app = r.app;
      v.windowStart = s.window.start;
      v.windowEnd = s.window.end;
      v.used = s.used;
      v.limit = s.effLimit;
      // a verdict keeps the BEST quality it was ever verified with in this
      // window (an exact verdict later re-read as at-least is still exact)
      v.quality = (old != nullptr && sameWindow && sameRule && Rank(old->quality) > Rank(s.quality)) ? old->quality
                                                                                                  : s.quality;
      v.ruleUpdatedAt = r.updatedAt;
      v.verifiedAt = (old != nullptr && sameWindow && sameRule) ? old->verifiedAt : now;
      v.net = r.net;
      v.cost = r.cost;
      plan.verdicts.push_back(v);
    } else if (reachedByData && s.quality == Quality::kLowerBound && !cfg.lowerBoundMayBlock) {
      AddReason(&ap.reasons, "lower-bound-not-allowed");
    }

    if (!over && old != nullptr) {
      std::string drop;
      if (!sameWindow) drop = "window-ended";
      else if (!sameRule) drop = "rule-changed";
      else if (old->used < s.effLimit) drop = "limit-raised";
      else if (s.quality == Quality::kExact) drop = "contradicted-by-exact";
      else if (!cfg.holdVerifiedVerdicts) drop = "hold-off";
      if (drop.empty()) {
        // measurement weaker than when it was verified: the overage is still
        // a fact of this window (bytes cannot be un-used) — held
        over = true;
        q = old->quality;
        why = "held-verdict";
        plan.verdicts.push_back(*old);
        if (s.quality == Quality::kNone || measurementWeak) {
          const bool already = in.previous != nullptr && in.previous->apps.count(r.app) &&
                               HasReason(in.previous->apps.at(r.app), "held-verdict");
          if (!already) plan.events.push_back({EventKind::kVerdictHeld, r.app, r.id, plan.dataState});
        }
      } else {
        plan.events.push_back({EventKind::kVerdictDropped, r.app, r.id, drop});
      }
    }

    if (!over) {
      if (s.quality == Quality::kNone) {
        AddReason(&ap.reasons, "unmeasured-warn-only");
        const bool already = in.previous != nullptr && in.previous->apps.count(r.app) &&
                             HasReason(in.previous->apps.at(r.app), "unmeasured-warn-only");
        if (!already) {
          plan.events.push_back({EventKind::kUnenforced, r.app, r.id,
                                 s.unmeasuredReason.empty() ? "unmeasured" : s.unmeasuredReason});
        }
      }
      ap.ruleIds.push_back(r.id);
      ap.quality = Weakest(ap.quality, s.quality);
      continue;
    }

    ap.ruleIds.push_back(r.id);
    ap.quality = Weakest(ap.quality, q);
    AddReason(&ap.reasons, why);

    // ---- may it be enforced, on this path, on this network? ----
    const std::string prot = Protection(r.app, in.guard);
    if (!prot.empty()) { AddReason(&ap.reasons, prot); continue; }
    Mechanism mech = Mechanism::kNone;
    Coverage cov = Coverage::kNone;
    if (cfg.sidecarApps.count(r.app)) {
      // TGP: the supervisor stops the process itself — every flow of it,
      // open ones included, on any path (VPN on or off)
      mech = Mechanism::kSidecar;
      cov = Coverage::kFull;
    } else if (in.path == Path::kOff) {
      AddReason(&ap.reasons, "vpn-off");
      continue;
    } else if (in.path == Path::kTun) {
      if (!cfg.tunCallbackInstalled) { AddReason(&ap.reasons, "no-route-callback"); continue; }
      mech = Mechanism::kTunReject;
      cov = cfg.tunOwnerIpv6 ? Coverage::kFull : Coverage::kPartial;
      if (!cfg.tunOwnerIpv6) AddReason(&ap.reasons, "ipv6-unowned");
    } else {
      mech = Mechanism::kProxyRefuse;
      cov = in.proxyBypassers.count(r.app) ? Coverage::kPartial : Coverage::kFull;
      if (cov == Coverage::kPartial) AddReason(&ap.reasons, "proxy-unaware");
    }
    ap.scopes.insert(Scope{r.net, r.cost});
    const Match m = NetMatches(r.net, r.cost, in.net);
    if (m == Match::kNo) AddReason(&ap.reasons, "other-network");
    if (m == Match::kUnknown) AddReason(&ap.reasons, "network-unknown");
    if (ap.mechanism == Mechanism::kNone) ap.mechanism = mech;
    if (ap.coverage == Coverage::kNone || cov == Coverage::kPartial) ap.coverage = cov;
    if (m == Match::kYes) ap.wouldBlock = true;
  }

  // S3.8: two independent opt-ins are needed before anything is refused —
  // the master switch (D1) AND the app in the user's enforcement scope
  for (auto& kv : plan.apps) {
    AppPlan& ap = kv.second;
    if (!ap.wouldBlock) continue;
    const bool inScope = in.enforceScope.count(ap.app) != 0;
    if (!cfg.enforce) AddReason(&ap.reasons, "enforcement-off");
    if (!inScope) AddReason(&ap.reasons, "not-in-scope");
    if (!cfg.enforce || !inScope) continue;
    ap.block = true;
  }
  // the refuse set holds every enforceable scope (a network switch takes
  // effect at the next flow, without waiting for the next plan)
  for (const auto& kv : plan.apps) {
    const AppPlan& ap = kv.second;
    if (!cfg.enforce || ap.mechanism == Mechanism::kNone || ap.scopes.empty()) continue;
    if (!Protection(ap.app, in.guard).empty()) continue;
    if (!in.enforceScope.count(ap.app)) continue;
    plan.refuse[ap.app] = ap.scopes;
  }

  // ---- transitions ----
  for (const auto& kv : plan.apps) {
    const bool was = in.previous != nullptr && in.previous->apps.count(kv.first) && in.previous->apps.at(kv.first).block;
    if (kv.second.block && !was) {
      plan.events.push_back({EventKind::kBlockStart, kv.first, kv.second.ruleIds.empty() ? "" : kv.second.ruleIds[0],
                             kv.second.reasons.empty() ? "" : kv.second.reasons[0]});
    }
  }
  if (in.previous != nullptr) {
    for (const auto& kv : in.previous->apps) {
      if (!kv.second.block) continue;
      const auto it = plan.apps.find(kv.first);
      if (it == plan.apps.end() || !it->second.block) {
        std::string why = it == plan.apps.end() ? "rule-gone" : it->second.reasons.empty() ? "" : it->second.reasons.back();
        plan.events.push_back({EventKind::kBlockEnd, kv.first, "", why});
      }
    }
  }
  return plan;
}

bool ShouldRefuse(const Plan& plan, const std::string& app, const NetState& net) {
  if (app.empty() || IsReservedApp(app)) return false;  // unknown owner: never refused by a quota
  const auto it = plan.refuse.find(app);
  if (it == plan.refuse.end()) return false;
  for (const Scope& s : it->second) {
    if (NetMatches(s.net, s.cost, net) == Match::kYes) return true;
  }
  return false;
}

}  // namespace sdm
}  // namespace aethone
