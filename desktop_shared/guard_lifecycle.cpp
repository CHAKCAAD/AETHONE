// guard_lifecycle.cpp — see guard_lifecycle.h. Portable C++17, no Win32.
#include "guard_lifecycle.h"

#include <algorithm>

#include "proxy_text.h"

namespace aethone {
namespace guardlife {

namespace {

// The fixed child-core names, in the order their permits are written.
const char* const kCoreNames[] = {"psiphon", "lyrebird", "lantern", "tor"};

bool KnownCore(const std::string& n) {
  for (const char* k : kCoreNames) {
    if (n == k) return true;
  }
  return false;
}

}  // namespace

const char kTelegramProxyCore[] = "telegram-proxy";

StopKind ParseStopKind(const std::string& wire) {
  if (wire == "user") return StopKind::kUser;
  if (wire == "failure") return StopKind::kFailure;
  if (wire == "external") return StopKind::kExternal;
  if (wire == "revoked") return StopKind::kRevoked;
  if (wire == "destroy") return StopKind::kDestroy;
  return StopKind::kReconnect;  // "reconnect", absent, unknown
}

const char* StopKindWire(StopKind k) {
  switch (k) {
    case StopKind::kUser: return "user";
    case StopKind::kReconnect: return "reconnect";
    case StopKind::kFailure: return "failure";
    case StopKind::kExternal: return "external";
    case StopKind::kRevoked: return "revoked";
    case StopKind::kDestroy: return "destroy";
  }
  return "reconnect";
}

const char* StepName(Step s) {
  switch (s) {
    case Step::kNone: return "none";
    case Step::kArm: return "arm";
    case Step::kReconfigure: return "reconfigure";
    case Step::kKeep: return "keep";
    case Step::kSetTunZero: return "hold";
    case Step::kRelease: return "release";
  }
  return "none";
}

std::vector<std::string> DirectCidrsFromRoutes(const std::string& routesText,
                                               size_t budget) {
  if (routesText.empty() || budget == 0) return {};
  const RouteRules rules = ParseRouteRules(routesText);
  return SelectTunExcludes(ParseRouteCidrs(routesText), budget,
                           rules.direct.privateRanges);
}

ConfigResult BuildConfig(const ConfigInputs& in) {
  ConfigResult r;
  r.config.ownImages.push_back(in.exePath);
  std::vector<std::string> want;
  if (in.coresDeclared) {
    for (const auto& n : in.cores) {
      if (!KnownCore(n)) {
        r.error = "unknown child core: " + n;
        return r;
      }
      if (std::find(want.begin(), want.end(), n) == want.end()) want.push_back(n);
    }
  } else {
    for (const char* k : kCoreNames) {
      const auto it = in.bundled.find(k);
      if (it != in.bundled.end() && it->second.exists && !it->second.path.empty()) {
        want.push_back(k);
      }
    }
  }
  for (const char* k : kCoreNames) {
    if (std::find(want.begin(), want.end(), k) == want.end()) continue;
    const auto it = in.bundled.find(k);
    if (it == in.bundled.end() || it->second.path.empty()) {
      r.error = std::string("child core ") + k + " is not bundled";
      return r;
    }
    if (!it->second.exists) {
      r.error = std::string("child core ") + k + " is missing: " + it->second.path;
      return r;
    }
    r.config.ownImages.push_back(it->second.path);
  }
  // TGP: after the cores, only when the subsystem is enabled and the bundled
  // image is really there (exact path; KnownCore() never accepts it from Dart)
  if (in.telegramProxy) {
    const auto it = in.bundled.find(kTelegramProxyCore);
    if (it != in.bundled.end() && it->second.exists && !it->second.path.empty() &&
        std::find(r.config.ownImages.begin(), r.config.ownImages.end(), it->second.path) == r.config.ownImages.end()) {
      r.config.ownImages.push_back(it->second.path);
    }
  }
  r.config.directCidrs = DirectCidrsFromRoutes(in.routesText, in.directBudget);
  r.config.allowLan = in.allowLan;
  const guard::Plan p = guard::Build(r.config);
  if (!p.errors.empty()) r.error = "plan: " + p.errors.front();
  return r;
}

bool SameShape(const guard::Config& a, const guard::Config& b) {
  return a.ownImages == b.ownImages && a.directCidrs == b.directCidrs &&
         a.allowLan == b.allowLan && a.ipv6 == b.ipv6 && a.testScope == b.testScope;
}

Step Lifecycle::BeforeStart(const guard::Config& wanted, uint64_t liveTunLuid) {
  lastError_.clear();
  RememberSession(wanted);
  if (!killSwitch_) return Step::kNone;
  if (!armed_) {
    pending_ = session_;
    pending_.tunLuid = liveTunLuid;
    return Step::kArm;
  }
  if (SameShape(config_, wanted)) return Step::kKeep;
  pending_ = session_;
  pending_.tunLuid = config_.tunLuid;  // a live TUN keeps its permit
  return Step::kReconfigure;
}

void Lifecycle::ArmResult(Step step, bool ok, const std::string& err) {
  if (step == Step::kArm) {
    if (ok) {
      armed_ = true;
      config_ = pending_;
      tunPermit_ = pending_.tunLuid != 0;
      holdReason_ = tunPermit_ ? std::string() : std::string("connecting");
      lastError_.clear();
    } else {
      armed_ = false;
      tunPermit_ = false;
      holdReason_.clear();
      lastError_ = err;
    }
    return;
  }
  if (step == Step::kReconfigure) {
    if (ok) {
      config_ = pending_;
      lastError_.clear();
    } else {
      lastError_ = err;  // the previous rows (and any hold) stay in force
    }
  }
}

void Lifecycle::TunResult(bool ok, uint64_t luid, const std::string& err) {
  if (!armed_) return;
  if (ok && luid != 0) {
    tunPermit_ = true;
    config_.tunLuid = luid;
    holdReason_.clear();
    lastError_.clear();
    return;
  }
  tunPermit_ = false;
  config_.tunLuid = 0;
  holdReason_ = "failure";
  lastError_ = err.empty() ? std::string("the TUN permit could not be installed") : err;
}

Step Lifecycle::StartFailedAfterArm() {
  if (!armed_) return Step::kNone;
  const bool had = tunPermit_;
  tunPermit_ = false;
  config_.tunLuid = 0;
  holdReason_ = "failure";
  return had ? Step::kSetTunZero : Step::kNone;
}

Step Lifecycle::OnStop(StopKind kind) {
  if (!armed_) return Step::kNone;
  switch (kind) {
    case StopKind::kUser:
    case StopKind::kRevoked:
    case StopKind::kDestroy:
      return Step::kRelease;
    case StopKind::kReconnect:
    case StopKind::kFailure:
    case StopKind::kExternal:
      break;
  }
  // A failure hold is never downgraded back to a reconnect hold.
  if (!(holdReason_ == "failure" && kind == StopKind::kReconnect)) {
    holdReason_ = StopKindWire(kind);
  }
  if (!tunPermit_) return Step::kNone;  // already holding
  tunPermit_ = false;
  config_.tunLuid = 0;
  return Step::kSetTunZero;
}

Step Lifecycle::OnKillSwitch(bool on, bool tunnelUp, uint64_t tunLuid) {
  if (!on) {
    killSwitch_ = false;
    lastError_.clear();
    return armed_ ? Step::kRelease : Step::kNone;
  }
  killSwitch_ = true;
  if (armed_ || !tunnelUp) return Step::kNone;  // the next connect arms
  if (session_.ownImages.empty()) {
    lastError_ = "no session to guard yet; the Kill Switch applies at the next connect";
    return Step::kNone;
  }
  if (tunLuid == 0) {
    // Arming without the TUN permit would cut the live tunnel.
    lastError_ = "the TUN adapter was not found; the Kill Switch applies at the next connect";
    return Step::kNone;
  }
  pending_ = session_;
  pending_.tunLuid = tunLuid;
  return Step::kArm;
}

Step Lifecycle::OnSidecarChange(const guard::Config& wanted) {
  // the session's shape follows (a later live arm uses it) — only when a
  // session was ever started (an empty session means "no session yet")
  if (!session_.ownImages.empty()) RememberSession(wanted);
  if (!armed_) return Step::kNone;
  if (SameShape(config_, wanted)) return Step::kKeep;
  pending_ = wanted;
  pending_.tunLuid = config_.tunLuid;  // a live TUN keeps its permit; a hold stays a hold
  return Step::kReconfigure;
}

Step Lifecycle::OnSystemProxySession() { return armed_ ? Step::kRelease : Step::kNone; }

void Lifecycle::OnTerminalFailure() {
  if (holding()) holdReason_ = "failure";
}

Step Lifecycle::OnShutdown() { return armed_ ? Step::kRelease : Step::kNone; }

void Lifecycle::Released() {
  armed_ = false;
  tunPermit_ = false;
  holdReason_.clear();
  config_ = guard::Config();
}

Status Lifecycle::Derive(const GuardReport& g, bool tunnelRunning) const {
  Status s;
  s.killSwitch = killSwitch_;
  s.level = killSwitch_ ? "app-kill-switch" : "none";
  if (armed_) {
    if (g.lost) {
      // Never "protected", never "blocking": BFE dropped every filter.
      s.state = "error";
      s.guard = "lost";
      s.error = "kill-switch guard lost" +
                (g.lastError.empty() ? std::string() : ": " + g.lastError);
      s.holdReason = holdReason_;
      return s;
    }
    if (!g.installed) {
      s.state = "error";
      s.guard = "failed";
      s.error = g.lastError.empty() ? std::string("kill-switch guard not installed")
                                    : g.lastError;
      return s;
    }
    if (tunPermit_ && tunnelRunning) {
      s.state = "protected";
      s.guard = "armed";
      return s;
    }
    if (tunnelRunning) {  // armed, TUN up, permit not yet installed
      s.state = "starting";
      s.guard = "armed";
      return s;
    }
    s.state = "blocking";
    s.guard = "holding";
    s.blocking = true;
    s.tunHold = true;
    s.holdReason = holdReason_.empty() ? std::string("hold") : holdReason_;
    return s;
  }
  if (killSwitch_ && tunnelRunning) {
    // The switch is on but this live session is not guarded: never claimed.
    s.state = "error";
    s.guard = "failed";
    s.error = lastError_.empty()
                  ? std::string("the Kill Switch is on but this session is not guarded")
                  : lastError_;
    return s;
  }
  s.state = tunnelRunning ? "protected" : "off";
  s.guard = lastError_.empty() ? "off" : "failed";
  s.error = lastError_;
  return s;
}

}  // namespace guardlife
}  // namespace aethone
