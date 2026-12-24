// Host tests of the Windows Kill Switch lifecycle (guard_lifecycle.cpp):
// the stop-reason parse, the hold / release decision per reason, arm before
// start + refusal on failure, reconfigure without a gap, the switch toggled
// at runtime, System Proxy and shutdown releases, and the honest status
// (a lost guard is an error, never protected / blocking).
#include <cstdio>
#include <string>

#include "../guard_lifecycle.h"

using namespace aethone;
using namespace aethone::guardlife;

namespace {

int g_fail = 0;
int g_pass = 0;
void Check(bool ok, const char* what) {
  if (ok) {
    ++g_pass;
  } else {
    ++g_fail;
    std::printf("FAIL %s\n", what);
  }
}

const char* kExe = "C:\\Program Files\\AETHONE\\aethone.exe";

ConfigInputs Inputs() {
  ConfigInputs in;
  in.exePath = kExe;
  in.bundled["psiphon"] = {"C:\\Program Files\\AETHONE\\psiphon.exe", true};
  in.bundled["lyrebird"] = {"C:\\Program Files\\AETHONE\\lyrebird.exe", true};
  in.bundled["lantern"] = {"C:\\Program Files\\AETHONE\\lantern.exe", true};
  in.bundled["tor"] = {"C:\\Program Files\\AETHONE\\tor.exe", false};
  in.directBudget = 8;
  return in;
}

guard::Config Cfg(const std::vector<std::string>& cores) {
  ConfigInputs in = Inputs();
  in.coresDeclared = true;
  in.cores = cores;
  return BuildConfig(in).config;
}

GuardReport Installed() {
  GuardReport g;
  g.installed = true;
  return g;
}

// A lifecycle armed and connected (TUN permit installed).
Lifecycle Connected(const guard::Config& c) {
  Lifecycle l;
  l.OnKillSwitch(true, false, 0);
  const Step s = l.BeforeStart(c);
  l.ArmResult(s, true, "");
  l.TunResult(true, 0x1234, "");
  return l;
}

void TestParse() {
  Check(ParseStopKind("user") == StopKind::kUser, "parse user");
  Check(ParseStopKind("reconnect") == StopKind::kReconnect, "parse reconnect");
  Check(ParseStopKind("failure") == StopKind::kFailure, "parse failure");
  Check(ParseStopKind("revoked") == StopKind::kRevoked, "parse revoked");
  Check(ParseStopKind("destroy") == StopKind::kDestroy, "parse destroy");
  Check(ParseStopKind("external") == StopKind::kExternal, "parse external");
  Check(ParseStopKind("") == StopKind::kReconnect, "absent reason = reconnect (Android parity)");
  Check(ParseStopKind("bogus") == StopKind::kReconnect, "unknown reason = reconnect");
  Check(std::string(StopKindWire(StopKind::kFailure)) == "failure", "wire round trip");
}

void TestConfig() {
  ConfigInputs in = Inputs();
  in.coresDeclared = true;
  in.cores = {"lantern", "psiphon", "psiphon"};
  ConfigResult r = BuildConfig(in);
  Check(r.error.empty(), "declared cores build");
  Check(r.config.ownImages.size() == 3, "exe + 2 distinct cores");
  Check(r.config.ownImages[0] == kExe, "aethone.exe first");
  Check(r.config.ownImages[1].find("psiphon.exe") != std::string::npos &&
            r.config.ownImages[2].find("lantern.exe") != std::string::npos,
        "canonical order, full paths");
  in.cores = {"tor"};
  r = BuildConfig(in);
  Check(!r.error.empty() && r.error.find("missing") != std::string::npos,
        "a declared core missing on disk refuses the arm");
  in.cores = {"evil"};
  Check(!BuildConfig(in).error.empty(), "an unknown core name is refused");
  in.cores = {};
  r = BuildConfig(in);
  Check(r.error.empty() && r.config.ownImages.size() == 1, "no child core: aethone.exe only");
  in.coresDeclared = false;
  r = BuildConfig(in);
  Check(r.error.empty() && r.config.ownImages.size() == 4,
        "undeclared (older Dart): every bundled core present on disk");
  in.exePath = "aethone.exe";
  Check(!BuildConfig(in).error.empty(), "a relative exe path is refused by the plan");
  // [direct] CIDRs from the routes text.
  in = Inputs();
  in.routesText = "[direct]\n5.0.0.0/8\n2.144.0.0/14\ndomain:example.ir\n[block]\n9.9.9.9/32\n";
  r = BuildConfig(in);
  Check(r.error.empty(), "routes text builds");
  bool has5 = false, has9 = false;
  for (const auto& c : r.config.directCidrs) {
    if (c == "5.0.0.0/8") has5 = true;
    if (c == "9.9.9.9/32") has9 = true;
  }
  Check(has5, "[direct] CIDR read from the routes text");
  Check(!has9, "[block] CIDRs are never permitted");
  in.directBudget = 0;
  Check(BuildConfig(in).config.directCidrs.empty(), "no exclude slot: no direct permit");
  Check(DirectCidrsFromRoutes("", 8).empty(), "empty routes: none");
}

void TestStartAndStop() {
  const guard::Config c = Cfg({"psiphon"});
  {
    Lifecycle l;
    Check(l.BeforeStart(c) == Step::kNone, "switch off: no guard at start");
    Check(l.OnStop(StopKind::kFailure) == Step::kNone, "switch off: stop touches nothing");
    const Status s = l.Derive(GuardReport(), true);
    Check(s.state == "protected" && s.level == "none" && !s.blocking, "switch off + tunnel: protected, level none");
  }
  {
    Lifecycle l;
    l.OnKillSwitch(true, false, 0);
    const Step s = l.BeforeStart(c);
    Check(s == Step::kArm, "switch on: arm before the core starts");
    Check(l.pending().tunLuid == 0, "first arm carries no TUN permit");
    l.ArmResult(s, false, "FwpmEngineOpen0 0x6d9");
    Check(!l.armed(), "arm failure: not armed");
    const Status st = l.Derive(GuardReport(), false);
    Check(st.state != "protected" && st.guard == "failed" && st.error.find("0x6d9") != std::string::npos,
          "arm failure: never protected, the reason is shown");
    Check(!st.blocking, "arm failure: nothing claims to block");
    Check(l.OnStop(StopKind::kReconnect) == Step::kNone, "after a refused arm a stop has nothing to hold");
  }
  {
    Lifecycle l;
    l.OnKillSwitch(true, false, 0);
    l.ArmResult(l.BeforeStart(c), true, "");
    Status st = l.Derive(Installed(), false);
    Check(st.state == "blocking" && st.holdReason == "connecting", "armed before the TUN: holding (connecting)");
    Check(l.NeedsTunPermit(), "TUN up needs the permit");
    l.TunResult(true, 0xABCD, "");
    Check(l.config().tunLuid == 0xABCD, "TUN permit recorded");
    st = l.Derive(Installed(), true);
    Check(st.state == "protected" && st.guard == "armed" && st.level == "app-kill-switch", "guarded session: protected");
    Check(!st.blocking, "connected: not blocking");
  }
  // The reason decides hold or release.
  struct Case { StopKind k; Step want; const char* why; } cases[] = {
      {StopKind::kReconnect, Step::kSetTunZero, "reconnect holds (SetTun(0))"},
      {StopKind::kFailure, Step::kSetTunZero, "failure holds"},
      {StopKind::kExternal, Step::kSetTunZero, "external holds"},
      {StopKind::kUser, Step::kRelease, "user releases"},
      {StopKind::kRevoked, Step::kRelease, "revoked releases"},
      {StopKind::kDestroy, Step::kRelease, "destroy releases"},
  };
  for (const auto& k : cases) {
    Lifecycle l = Connected(c);
    Check(l.OnStop(k.k) == k.want, k.why);
  }
  {
    Lifecycle l = Connected(c);
    l.OnStop(ParseStopKind(""));
    const Status st = l.Derive(Installed(), false);
    Check(st.blocking && st.holdReason == "reconnect", "absent reason: a reconnect hold, blocking");
    Check(l.OnStop(StopKind::kFailure) == Step::kNone, "second stop while holding: no WFP work");
    Check(l.Derive(Installed(), false).holdReason == "failure", "the hold escalates to failure");
    l.OnStop(StopKind::kReconnect);
    Check(l.holdReason() == "failure", "a failure hold is never downgraded to reconnect");
    Check(l.OnStop(StopKind::kUser) == Step::kRelease, "the user's stop ends the hold");
    l.Released();
    const Status off = l.Derive(GuardReport(), false);
    Check(off.state == "off" && !off.blocking && off.level == "app-kill-switch", "released: off, switch still on");
  }
  {
    Lifecycle l = Connected(c);
    l.OnStop(StopKind::kReconnect);
    l.OnTerminalFailure();
    Check(l.holdReason() == "failure", "vpnTerminalFailure: the reconnect hold becomes a failure hold");
    // The reconnect after the hold: same shape = keep, no gap.
    Check(l.BeforeStart(c) == Step::kKeep, "reconnect with the same cores keeps the held guard");
    l.TunResult(true, 0x77, "");
    Check(l.Derive(Installed(), true).state == "protected", "reconnected under the same guard");
  }
  {
    Lifecycle l = Connected(c);
    l.OnStop(StopKind::kFailure);
    const guard::Config other = Cfg({"lyrebird"});
    const Step s = l.BeforeStart(other);
    Check(s == Step::kReconfigure, "another protocol's cores: reconfigure the live session (no gap)");
    l.ArmResult(s, false, "commit 0x80320009");
    Check(l.armed() && l.holding(), "a failed reconfigure keeps the old hold (fail closed)");
    Check(l.Derive(Installed(), false).blocking, "still blocking after the failed reconfigure");
    const Step s2 = l.BeforeStart(other);
    l.ArmResult(s2, true, "");
    Check(SameShape(l.config(), other), "reconfigure applied");
  }
  {
    Lifecycle l;
    l.OnKillSwitch(true, false, 0);
    l.ArmResult(l.BeforeStart(c), true, "");
    l.TunResult(false, 0, "the TUN adapter is not present");
    const Status st = l.Derive(Installed(), false);
    Check(st.blocking && st.holdReason == "failure", "TUN permit failure: fail-closed failure hold");
  }
  {
    Lifecycle l;
    l.OnKillSwitch(true, false, 0);
    l.ArmResult(l.BeforeStart(c), true, "");
    Check(l.StartFailedAfterArm() == Step::kNone, "zeptun failed after a fresh arm: nothing to remove");
    Check(l.holding() && l.holdReason() == "failure", "zeptun failed after the arm: failure hold");
  }
  {
    Lifecycle l = Connected(c);
    Check(l.StartFailedAfterArm() == Step::kSetTunZero, "a failed restart removes the old TUN permit");
    Check(l.Derive(Installed(), false).blocking, "failed restart: blocking");
  }
}

void TestLiveReentry() {
  const guard::Config c = Cfg({});
  Lifecycle l;
  l.BeforeStart(c);  // connected with the switch off
  l.OnKillSwitch(true, true, 0);  // the TUN LUID was unknown: not armed
  const Step s = l.BeforeStart(c, 0x99);
  Check(s == Step::kArm && l.pending().tunLuid == 0x99,
        "re-entry of a live session arms WITH its TUN permit (never cuts it)");
  l.ArmResult(s, true, "");
  Check(!l.holding() && l.Derive(Installed(), true).state == "protected", "live re-entry: protected");
}

void TestSwitchAndShutdown() {
  const guard::Config c = Cfg({});
  {
    Lifecycle l = Connected(c);
    l.OnStop(StopKind::kFailure);
    Check(l.OnKillSwitch(false, false, 0) == Step::kRelease, "switch off releases a hold");
    l.Released();
    Check(!l.killSwitch() && l.Derive(GuardReport(), false).state == "off", "switch off: off");
  }
  {
    Lifecycle l;
    l.BeforeStart(c);  // a session started with the switch off
    Check(l.OnKillSwitch(true, true, 0) == Step::kNone, "switch on mid-session without the TUN LUID: no arm");
    Check(l.Derive(GuardReport(), true).state == "error", "switch on, session unguarded: error, never protected");
    const Step s = l.OnKillSwitch(true, true, 0x55);
    Check(s == Step::kArm && l.pending().tunLuid == 0x55, "switch on mid-session: armed with the live TUN permit");
    l.ArmResult(s, true, "");
    Check(l.Derive(Installed(), true).state == "protected", "mid-session arm: protected");
  }
  {
    Lifecycle l;
    Check(l.OnKillSwitch(true, true, 0x55) == Step::kNone, "switch on with no known session: next connect");
    Check(l.killSwitch(), "the switch value is kept");
  }
  {
    Lifecycle l = Connected(c);
    Check(l.OnSystemProxySession() == Step::kRelease, "a System Proxy session releases the guard (Tunnel only)");
    Check(l.OnShutdown() == Step::kRelease, "shutdown releases");
    l.Released();
    Check(l.OnShutdown() == Step::kNone, "shutdown with nothing armed: nothing");
    Check(l.OnSystemProxySession() == Step::kNone, "proxy session with nothing armed: nothing");
  }
}

void TestLost() {
  const guard::Config c = Cfg({});
  GuardReport lost;
  lost.lost = true;
  lost.lastError = "guard lost: the Base Filtering Engine dropped the session";
  {
    Lifecycle l = Connected(c);
    const Status st = l.Derive(lost, true);
    Check(st.state == "error" && st.guard == "lost", "lost while connected: error");
    Check(st.state != "protected" && !st.blocking, "lost: never protected, never blocking");
    Check(st.error.find("Base Filtering Engine") != std::string::npos, "lost: the reason is carried");
  }
  {
    Lifecycle l = Connected(c);
    l.OnStop(StopKind::kReconnect);
    const Status st = l.Derive(lost, false);
    Check(st.state == "error" && !st.blocking && !st.tunHold, "lost while holding: error, not blocking");
    Check(l.Derive(Installed(), false).blocking, "re-armed by the watchdog: blocking again");
  }
  {
    Lifecycle l = Connected(c);
    GuardReport gone;  // our intent says armed, WFP says nothing installed
    Check(l.Derive(gone, true).state == "error", "intent armed but nothing installed: error");
  }
}

}  // namespace

int main() {
  TestParse();
  TestConfig();
  TestStartAndStop();
  TestLiveReentry();
  TestSwitchAndShutdown();
  TestLost();
  std::printf("guard_lifecycle: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
