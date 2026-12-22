// Windows Kill Switch (option D) — the SCOPED integration test for the
// ephemeral GitHub windows-latest runner (.github/workflows/windows-guard-test.yml).
// Every BLOCK row is limited to the test targets (Config::testScope), so the
// runner's own connection is never cut. Proves: block, the own-image permit,
// the TUN-interface permit and the hold, atomic failure, release, crash and
// normal-exit cleanup by BFE, the BFE-loss re-arm (optional `bfe` mode), and
// zero objects left at the end.
// Stage 2 — `lifecycle` mode: the engine's lifecycle (guard_lifecycle.h)
// driving the real guard through a whole session: arm before start (hold),
// TUN permit, reconnect hold, failure hold, keep on reconnect, reconfigure
// under a hold without a gap, the user's release, the switch turned off,
// shutdown — with the same scoped plan (the runner is never cut).
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include "../guard_lifecycle.h"
#include "../guard_plan.h"
#include "../windows_guard.h"

using namespace aethone;

namespace {

int g_fail = 0;
void Report(bool ok, const char* what) {
  std::printf("%s %s\n", ok ? "PASS" : "FAIL", what);
  std::fflush(stdout);
  if (!ok) ++g_fail;
}

std::string SelfPath() {
  wchar_t w[MAX_PATH];
  const DWORD n = GetModuleFileNameW(nullptr, w, MAX_PATH);
  char u[MAX_PATH * 3];
  const int m = WideCharToMultiByte(CP_UTF8, 0, w, static_cast<int>(n), u, sizeof(u), nullptr, nullptr);
  return std::string(u, static_cast<size_t>(m));
}

// 0 = connected, 1 = refused/blocked/timeout.
int TcpProbe(const char* ip, int port) {
  SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  u_long nb = 1;
  ioctlsocket(s, FIONBIO, &nb);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_port = htons(static_cast<u_short>(port));
  inet_pton(AF_INET, ip, &a.sin_addr);
  connect(s, reinterpret_cast<sockaddr*>(&a), sizeof(a));
  fd_set w, e;
  FD_ZERO(&w);
  FD_ZERO(&e);
  FD_SET(s, &w);
  FD_SET(s, &e);
  timeval tv{4, 0};
  const int r = select(0, nullptr, &w, &e, &tv);
  const bool ok = r > 0 && FD_ISSET(s, &w) && !FD_ISSET(s, &e);
  closesocket(s);
  return ok ? 0 : 1;
}

int UdpDnsProbe(const char* ip) {
  SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_port = htons(53);
  inet_pton(AF_INET, ip, &a.sin_addr);
  // A minimal A query for example.com.
  const unsigned char q[] = {0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 7, 'e', 'x', 'a', 'm', 'p',
                             'l', 'e', 3, 'c', 'o', 'm', 0, 0, 1, 0, 1};
  DWORD to = 3000;
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<char*>(&to), sizeof(to));
  const int sent = sendto(s, reinterpret_cast<const char*>(q), sizeof(q), 0,
                          reinterpret_cast<sockaddr*>(&a), sizeof(a));
  char buf[512];
  const int n = sent > 0 ? recv(s, buf, sizeof(buf), 0) : -1;
  closesocket(s);
  return n > 0 ? 0 : 1;
}

// Runs `exe args`, returns its exit code (or -1).
int Run(const std::string& exe, const std::string& args, DWORD waitMs = 15000,
        PROCESS_INFORMATION* keep = nullptr) {
  std::string cmd = "\"" + exe + "\" " + args;
  STARTUPINFOA si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  if (!CreateProcessA(nullptr, &cmd[0], nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi)) {
    return -1;
  }
  if (keep != nullptr) {
    *keep = pi;
    return 0;
  }
  WaitForSingleObject(pi.hProcess, waitMs);
  DWORD code = 0;
  GetExitCodeProcess(pi.hProcess, &code);
  if (code == STILL_ACTIVE) TerminateProcess(pi.hProcess, 99);
  CloseHandle(pi.hProcess);
  CloseHandle(pi.hThread);
  return static_cast<int>(code);
}

guard::Config Scoped(const std::string& own) {
  guard::Config c;
  c.ownImages = {own};
  c.testScope = {"1.1.1.1/32", "1.0.0.1/32"};
  return c;
}

int Count() {
  bool sub = false;
  const int n = winguard::CountOwnFilters(&sub);
  return sub ? (n < 0 ? 1 : n + 1) : (n < 0 ? 0 : n);  // >0 if anything remains
}

bool WaitCount(bool wantZero, DWORD ms) {
  for (DWORD t = 0; t <= ms; t += 250) {
    const int c = Count();
    if (wantZero ? c == 0 : c > 0) return true;
    Sleep(250);
  }
  return false;
}

int MainTest(const std::string& self, const std::string& foreign) {
  const std::string tgt = "probe 1.1.1.1 443";
  Report(Count() == 0, "start: no AETHONE guard object exists");
  if (Run(foreign, tgt) != 0) {
    std::printf("BLOCKED baseline: 1.1.1.1:443 unreachable from the runner — nothing to prove\n");
    return 2;
  }
  Report(true, "baseline: target reachable before arming");
  std::string err;
  const bool armed = winguard::Arm(Scoped(self), &err);
  Report(armed, ("arm (scoped) " + err).c_str());
  if (!armed) return 1;
  Report(Count() > 1, "armed: sublayer + filters present");
  Report(Run(foreign, tgt) != 0, "hold: a foreign process is blocked (TCP)");
  Report(Run(foreign, "udp 1.1.1.1") != 0, "hold: a foreign process is blocked (UDP DNS)");
  Report(Run(self, tgt) == 0, "own image (same path) is permitted");
  Report(Run(foreign, "probe 9.9.9.9 443") == 0, "outside the test scope stays open (runner safe)");
  // The TUN permit mechanics, with the physical interface standing in for
  // a Wintun adapter (no TUN on the runner).
  DWORD idx = 0;
  sockaddr_in dst{};
  dst.sin_family = AF_INET;
  inet_pton(AF_INET, "1.1.1.1", &dst.sin_addr);
  GetBestInterfaceEx(reinterpret_cast<sockaddr*>(&dst), &idx);
  const uint64_t luid = winguard::LuidOfIndex(idx);
  Report(luid != 0, "the best interface's LUID resolved");
  Report(winguard::SetTun(luid, &err), ("SetTun(physical) " + err).c_str());
  Report(Run(foreign, tgt) == 0, "TUN up: traffic on the permitted interface passes");
  Report(winguard::SetTun(0, &err), ("SetTun(0) = hold " + err).c_str());
  Report(Run(foreign, tgt) != 0, "reconnect hold: blocked again with no TUN");
  // A second guard is refused atomically and leaves ours intact.
  const int before = Count();
  Report(Run(self, "arm-once") == 3, "a second guard (other process) is refused");
  Report(Count() == before, "the refused arm left no object behind");
  Report(Run(foreign, tgt) != 0, "after the refused arm the hold is intact");
  std::printf("status %s\n", winguard::StatusJson().c_str());
  winguard::Release();
  Report(WaitCount(true, 3000), "release: every object removed");
  Report(Run(foreign, tgt) == 0, "release: traffic restored");
  // Plan errors never touch WFP.
  guard::Config bad = Scoped(self);
  bad.directCidrs = {"0.0.0.0/0"};
  Report(!winguard::Arm(bad, &err) && Count() == 0, "a refused plan creates nothing");
  // WFP-level failure: an own image that does not exist.
  guard::Config ghost = Scoped("C:\\aethone-missing\\nothing.exe");
  const bool ghostArmed = winguard::Arm(ghost, &err);
  if (ghostArmed) {
    winguard::Release();
    std::printf("NOTE app id of a missing file resolved (WFP accepts path-only ids)\n");
  }
  Report(WaitCount(true, 2000), "after a failed/aborted arm nothing remains");
  // Crash: a holder process is killed.
  PROCESS_INFORMATION pi{};
  Run(self, "hold 60", 0, &pi);
  Report(WaitCount(false, 8000), "crash test: the holder armed");
  Report(Run(foreign, tgt) != 0, "crash test: blocked while the holder lives");
  TerminateProcess(pi.hProcess, 77);
  WaitForSingleObject(pi.hProcess, 5000);
  CloseHandle(pi.hProcess);
  CloseHandle(pi.hThread);
  Report(WaitCount(true, 5000), "crash: BFE removed every object of the killed holder");
  Report(Run(foreign, tgt) == 0, "crash: traffic restored without any cleanup code");
  // Normal exit without Release().
  Report(Run(self, "hold-exit") == 0, "normal exit: the holder armed and exited");
  Report(WaitCount(true, 5000), "normal exit: nothing remains");
  Report(Run(foreign, tgt) == 0, "normal exit: traffic restored");
  Report(Count() == 0, "end: zero AETHONE guard objects");
  return g_fail == 0 ? 0 : 1;
}

int BfeTest(const std::string& self, const std::string& foreign) {
  std::string err;
  if (!winguard::Arm(Scoped(self), &err)) {
    std::printf("FAIL arm %s\n", err.c_str());
    return 1;
  }
  const std::string tgt = "probe 1.1.1.1 443";
  Report(Run(foreign, tgt) != 0, "bfe: armed and blocking");
  std::system("net stop BFE /y");
  Sleep(4000);
  std::printf("status(stopped) %s\n", winguard::StatusJson().c_str());
  Report(winguard::StatusJson().find("\"lost\":true") != std::string::npos,
         "bfe stopped: the guard reports LOST (not armed)");
  std::system("net start BFE");
  std::system("net start mpssvc");
  bool back = false;
  for (int i = 0; i < 40 && !back; ++i) {
    Sleep(500);
    back = winguard::Armed();
  }
  std::printf("status(restarted) %s\n", winguard::StatusJson().c_str());
  Report(back, "bfe back: the guard re-armed by itself");
  Report(Run(foreign, tgt) != 0, "bfe back: blocking again");
  winguard::Release();
  Report(WaitCount(true, 3000), "bfe: release removed everything");
  return g_fail == 0 ? 0 : 1;
}

// Executes one lifecycle step the way desktop_engine.cpp RunGuardStep does
// (minus the bypass relay, which this test does not run).
bool RunStep(guardlife::Lifecycle& life, guardlife::Step step) {
  using guardlife::Step;
  std::string e;
  bool ok = true;
  switch (step) {
    case Step::kNone:
    case Step::kKeep:
      return true;
    case Step::kArm:
      ok = winguard::Arm(life.pending(), &e);
      life.ArmResult(step, ok, e);
      break;
    case Step::kReconfigure:
      ok = winguard::Reconfigure(life.pending(), &e);
      life.ArmResult(step, ok, e);
      break;
    case Step::kSetTunZero:
      ok = winguard::SetTun(0, &e);
      break;
    case Step::kRelease:
      winguard::Release();
      life.Released();
      break;
  }
  if (!ok) std::printf("step %s failed: %s\n", guardlife::StepName(step), e.c_str());
  return ok;
}

guardlife::Status LifeStatus(const guardlife::Lifecycle& life, bool tunnel) {
  guardlife::GuardReport g;
  winguard::Snapshot(&g.installed, &g.lost, &g.lastError);
  return life.Derive(g, tunnel);
}

int LifecycleTest(const std::string& self, const std::string& foreign) {
  using guardlife::Step;
  using guardlife::StopKind;
  const std::string tgt = "probe 1.1.1.1 443";
  Report(Count() == 0, "lifecycle start: no AETHONE guard object exists");
  if (Run(foreign, tgt) != 0) {
    std::printf("BLOCKED baseline: 1.1.1.1:443 unreachable from the runner — nothing to prove\n");
    return 2;
  }
  // The physical interface stands in for the Wintun adapter (no TUN here).
  DWORD idx = 0;
  sockaddr_in dst{};
  dst.sin_family = AF_INET;
  inet_pton(AF_INET, "1.1.1.1", &dst.sin_addr);
  GetBestInterfaceEx(reinterpret_cast<sockaddr*>(&dst), &idx);
  const uint64_t luid = winguard::LuidOfIndex(idx);
  Report(luid != 0, "lifecycle: the stand-in TUN LUID resolved");

  guardlife::Lifecycle life;
  const guard::Config cfg = Scoped(self);
  Report(life.BeforeStart(cfg) == Step::kNone, "switch off: no guard before start");
  Report(Count() == 0, "switch off: nothing installed");
  life.OnKillSwitch(true, false, 0);
  const Step arm = life.BeforeStart(cfg);
  Report(arm == Step::kArm, "switch on: arm before the core starts");
  Report(RunStep(life, arm), "arm applied");
  Report(LifeStatus(life, false).state == "blocking", "armed before the TUN: status blocking (connecting)");
  Report(Run(foreign, tgt) != 0, "armed before the TUN: a foreign process is blocked");
  Report(Run(self, tgt) == 0, "armed before the TUN: AETHONE's own image passes");
  std::string err;
  const bool tunOk = winguard::SetTun(luid, &err);
  life.TunResult(tunOk, luid, err);
  Report(tunOk, ("TUN up: SetTun(LUID) " + err).c_str());
  Report(LifeStatus(life, true).state == "protected", "TUN up: status protected");
  Report(Run(foreign, tgt) == 0, "TUN up: traffic on the permitted interface passes");

  const Step hold = life.OnStop(StopKind::kReconnect);
  Report(hold == Step::kSetTunZero, "stop(reconnect): hold");
  Report(RunStep(life, hold), "hold applied (SetTun(0))");
  Report(Run(foreign, tgt) != 0, "reconnect hold: a foreign process is blocked");
  guardlife::Status st = LifeStatus(life, false);
  Report(st.blocking && st.holdReason == "reconnect", "reconnect hold: blocking, holdReason reconnect");
  Report(life.OnStop(StopKind::kFailure) == Step::kNone, "stop(failure) while held: no WFP work");
  Report(LifeStatus(life, false).holdReason == "failure", "failure hold reported");
  Report(Run(foreign, tgt) != 0, "failure hold: still blocked");

  // Reconnect with the same cores: the held guard is kept, no gap.
  Report(life.BeforeStart(cfg) == Step::kKeep, "reconnect, same shape: keep");
  Report(winguard::SetTun(luid, &err), "reconnected: TUN permit again");
  life.TunResult(true, luid, "");
  Report(Run(foreign, tgt) == 0, "reconnected: traffic passes");
  RunStep(life, life.OnStop(StopKind::kFailure));
  Report(Run(foreign, tgt) != 0, "failure: held again");

  // Another protocol under the hold: reconfigure the live session; the
  // foreign probe joins the own images (it stands in for a child core).
  guard::Config other = cfg;
  other.ownImages.push_back(foreign);
  const Step rc = life.BeforeStart(other);
  Report(rc == Step::kReconfigure, "other cores under a hold: reconfigure");
  Report(RunStep(life, rc), "reconfigure applied in one transaction");
  Report(Run(foreign, tgt) == 0, "reconfigured: the new child-core image passes during the hold");
  Report(Run(self, "probe 1.0.0.1 443") == 0, "reconfigured: AETHONE still passes");
  Report(LifeStatus(life, false).blocking, "reconfigured: still a hold");

  // The user's stop releases.
  const Step rel = life.OnStop(StopKind::kUser);
  Report(rel == Step::kRelease, "stop(user): release");
  RunStep(life, rel);
  Report(WaitCount(true, 3000), "user stop: every object removed");
  Report(LifeStatus(life, false).state == "off", "user stop: status off");

  // The switch turned off releases a hold.
  RunStep(life, life.BeforeStart(cfg));
  RunStep(life, life.OnStop(StopKind::kFailure));
  Report(Count() > 0 && Run(foreign, tgt) != 0, "second session: held");
  const Step off = life.OnKillSwitch(false, false, 0);
  Report(off == Step::kRelease, "switch off: release");
  RunStep(life, off);
  Report(WaitCount(true, 3000) && Run(foreign, tgt) == 0, "switch off: traffic restored");

  // Shutdown releases.
  life.OnKillSwitch(true, false, 0);
  RunStep(life, life.BeforeStart(cfg));
  Report(Count() > 0, "third session: armed");
  RunStep(life, life.OnShutdown());
  Report(WaitCount(true, 3000), "shutdown: every object removed");
  Report(Run(foreign, tgt) == 0, "shutdown: traffic restored");

  // An arm failure refuses the start and claims nothing.
  guard::Config bad = cfg;
  bad.directCidrs = {"0.0.0.0/0"};
  const Step arm2 = life.BeforeStart(bad);
  Report(arm2 == Step::kArm && !RunStep(life, arm2), "a refused plan: the arm fails");
  st = LifeStatus(life, false);
  Report(!life.armed() && st.state != "protected" && !st.blocking && st.guard == "failed",
         "arm failure: not armed, never protected, nothing claims to block");
  Report(Count() == 0, "lifecycle end: zero AETHONE guard objects");
  return g_fail == 0 ? 0 : 1;
}

}  // namespace

int main(int argc, char** argv) {
  WSADATA w;
  WSAStartup(MAKEWORD(2, 2), &w);
  const std::string mode = argc > 1 ? argv[1] : "test";
  const std::string self = SelfPath();
  if (mode == "probe" && argc > 3) return TcpProbe(argv[2], std::atoi(argv[3]));
  if (mode == "udp" && argc > 2) return UdpDnsProbe(argv[2]);
  if (mode == "arm-once") {
    std::string err;
    if (winguard::Arm(Scoped(self), &err)) {
      winguard::Release();
      return 0;
    }
    std::printf("arm-once refused: %s\n", err.c_str());
    return 3;
  }
  if (mode == "hold" || mode == "hold-exit") {
    std::string err;
    if (!winguard::Arm(Scoped(self), &err)) {
      std::printf("hold arm failed: %s\n", err.c_str());
      return 4;
    }
    if (mode == "hold-exit") {
      Sleep(1500);
      ExitProcess(0);  // no Release(): the dynamic session dies with us
    }
    Sleep(static_cast<DWORD>(std::atoi(argc > 2 ? argv[2] : "60")) * 1000);
    return 0;
  }
  // The foreign probe: a copy of this binary under another path (another
  // application id).
  const std::string foreign = self.substr(0, self.find_last_of("\\/") + 1) + "foreign_probe.exe";
  CopyFileA(self.c_str(), foreign.c_str(), FALSE);
  const int rc = mode == "bfe"         ? BfeTest(self, foreign)
                 : mode == "lifecycle" ? LifecycleTest(self, foreign)
                                       : MainTest(self, foreign);
  std::printf("%s (%d failures)\n", rc == 0 ? "ALL PASSED" : (rc == 2 ? "BLOCKED" : "SOME FAILED"), g_fail);
  return rc;
}
