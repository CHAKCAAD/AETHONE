// guard_lifecycle.h — Windows Kill Switch (option D), the PURE lifecycle:
// every decision the engine takes about the guard (arm / reconfigure / keep
// before a start, hold or release on a stop, the switch toggled at runtime,
// shutdown) and the honest status it reports, with no WFP and no Win32 —
// host-tested in tests/guard_lifecycle_test.cpp. desktop_engine.cpp only
// executes the returned steps against windows_guard (docs/windows-killswitch.md
// "Implementation status — stage 2").
//
// Rules (the owner's, 2026-12-22):
//  * switch on + Tunnel mode: the guard is armed BEFORE zeptun / any core
//    starts; an arm failure refuses the connection (nothing starts, never
//    "protected");
//  * stop with reason reconnect / failure (and unknown / absent = reconnect,
//    the Android ProtectionPolicy.StopKind.parse rule) HOLDS the guard
//    (TUN permit removed: everything blocked except AETHONE's own images);
//  * only the user's stop (user / revoked / destroy), the switch turned off,
//    a System Proxy session (the switch is Tunnel-only) or ShutdownCleanup
//    RELEASE it;
//  * a guard the Base Filtering Engine dropped ("lost") is an ERROR, never a
//    protected connection and never "blocking".
#pragma once

#include <cstdint>
#include <map>
#include <string>
#include <vector>

#include "guard_plan.h"

namespace aethone {
namespace guardlife {

// Who ends the tunnel (the Dart `_stopArgs` reason; Android StopKind wires).
enum class StopKind { kUser, kReconnect, kFailure, kExternal, kRevoked, kDestroy };
// Unknown / absent = kReconnect (Android parity: never a gap).
StopKind ParseStopKind(const std::string& wire);
const char* StopKindWire(StopKind k);

// ---- the guard configuration of one tunnel session -----------------------

// The child cores a session may run, by their FIXED names. The paths are the
// bundled binaries beside aethone.exe (never a path handed in from Dart).
struct CoreBinary {
  std::string path;  // absolute
  bool exists = false;
};

struct ConfigInputs {
  std::string exePath;                       // aethone.exe, absolute
  // psiphon / lyrebird / lantern / tor, and "telegram-proxy" (TGP: the
  // bundled <exeDir>\tgproxy\aethone-tgproxy.exe, resolved natively)
  std::map<std::string, CoreBinary> bundled;
  // The cores this session really runs (startVpn `guardCores`).
  // declared=false (an older Dart half that does not send the list): every
  // bundled core present on disk is permitted (documented, broader).
  bool coresDeclared = false;
  std::vector<std::string> cores;
  std::string routesText;  // the routing area's composed routes text
  size_t directBudget = 0;  // zeptun exclude slots left for [direct] CIDRs
  bool allowLan = false;
  // TGP: the Telegram Proxy subsystem is enabled (the user's own opt-in,
  // independent of the VPN protocol): its bundled image gets the same
  // exact-path own-image permit as a core. Never a Dart-supplied path, never
  // declarable through `cores`; a missing binary is skipped (it cannot run,
  // and it must never refuse the VPN connection).
  bool telegramProxy = false;
};

// The fixed own-image name of the Telegram Proxy sidecar.
extern const char kTelegramProxyCore[];  // "telegram-proxy"

struct ConfigResult {
  guard::Config config;
  std::string error;  // non-empty: the arm is refused (connect refused)
};

// The guard's [direct] CIDRs: exactly the [direct] ranges of the routes
// text that are excluded from the TUN (the only [direct] traffic of other
// apps that leaves the physical NIC by itself; every other [direct] target
// goes through aethone.exe's front / relay, already permitted).
std::vector<std::string> DirectCidrsFromRoutes(const std::string& routesText,
                                               size_t budget);

ConfigResult BuildConfig(const ConfigInputs& in);

// Same rows apart from the TUN (images, [direct], LAN, IPv6).
bool SameShape(const guard::Config& a, const guard::Config& b);

// ---- the state machine ---------------------------------------------------

enum class Step {
  kNone,         // nothing to do with the guard
  kArm,          // winguard::Arm(config)  + relay own-process-only ON
  kReconfigure,  // winguard::Reconfigure(config) on the live session (no gap)
  kKeep,         // already armed with this shape
  kSetTunZero,   // hold: winguard::SetTun(0)
  kRelease,      // winguard::Release()    + relay own-process-only OFF
};
const char* StepName(Step s);

// What the guard itself reports (windows_guard StatusJson / Armed).
struct GuardReport {
  bool installed = false;  // armed, session alive, not lost
  bool lost = false;       // BFE dropped the session (watchdog re-arms)
  std::string lastError;
};

struct Status {
  // protectionStatus
  std::string state;  // protected | blocking | error | starting | off
  std::string level;  // app-kill-switch | none
  bool killSwitch = false;
  std::string holdReason;  // "" = none
  bool tunHold = false;    // a VERIFIED guard hold (blocking)
  std::string guard;       // off | armed | holding | lost | failed
  std::string error;       // non-empty with state=error / a refused connect
  // vpnStatus extras
  bool blocking = false;
};

class Lifecycle {
 public:
  bool killSwitch() const { return killSwitch_; }
  bool armed() const { return armed_; }  // our intent: a guard is installed
  bool holding() const { return armed_ && !tunPermit_; }
  const std::string& holdReason() const { return holdReason_; }
  const guard::Config& config() const { return config_; }
  const std::string& lastError() const { return lastError_; }

  // ---- before StartTunnel brings zeptun up (Tunnel mode only) ----
  // Returns kNone (switch off), kArm (not armed), kReconfigure (armed with
  // another shape) or kKeep. `liveTunLuid` = the LUID of a TUN that is
  // already up (a re-entry / restart of a live session), so an arm never
  // cuts it; 0 = no TUN yet (the usual first start).
  Step BeforeStart(const guard::Config& wanted, uint64_t liveTunLuid = 0);
  // The config kArm / kReconfigure must apply.
  const guard::Config& pending() const { return pending_; }
  // The outcome of kArm / kReconfigure. !ok = refuse the connection; a
  // failed reconfigure of a HELD guard keeps the old hold (fail closed).
  void ArmResult(Step step, bool ok, const std::string& err);
  // zeptun is up: whether the TUN permit must be installed now.
  bool NeedsTunPermit() const { return armed_; }
  // The SetTun(luid) outcome (`luid` = the Wintun adapter's LUID, 0 = not
  // found). !ok: the caller tears the TUN down and the guard stays as a
  // failure hold (fail closed).
  void TunResult(bool ok, uint64_t luid, const std::string& err);
  // The start failed after the arm (zeptun refused): the guard holds.
  // kSetTunZero when a TUN permit was installed (a restart), else kNone.
  Step StartFailedAfterArm();

  // ---- stopVpn / StopTunnel ----
  Step OnStop(StopKind kind);
  // ---- the switch (setProtectionConfig) ----
  // `tunnelUp`: a live TUN session exists — the guard is armed for it right
  // away (kArm with the session's config + its TUN `tunLuid`) when switched
  // on; off releases.
  Step OnKillSwitch(bool on, bool tunnelUp, uint64_t tunLuid);
  // ---- a System Proxy session starts: the switch does not cover it ----
  Step OnSystemProxySession();
  // ---- TGP: the Telegram Proxy was enabled / disabled at runtime ----
  // `wanted` = the session config rebuilt with the new telegramProxy flag.
  // Not armed: only remembered for the next arm (kNone). Armed with the same
  // shape: kKeep. Otherwise kReconfigure on the live session — no gap, the
  // TUN permit (or the hold) exactly as it is now; a failed reconfigure keeps
  // the previous rows (ArmResult).
  Step OnSidecarChange(const guard::Config& wanted);
  // ---- vpnTerminalFailure: a reconnect hold becomes a failure hold ----
  void OnTerminalFailure();
  // ---- ShutdownCleanup ----
  Step OnShutdown();
  // Every kRelease the caller executed.
  void Released();
  // The session's guard config, remembered for a live arm (the switch
  // turned on mid-session). BeforeStart records it with the switch on.
  void RememberSession(const guard::Config& c) {
    session_ = c;
    session_.tunLuid = 0;
  }

  Status Derive(const GuardReport& g, bool tunnelRunning) const;

 private:
  bool killSwitch_ = false;
  bool armed_ = false;
  bool tunPermit_ = false;
  std::string holdReason_;
  std::string lastError_;
  guard::Config config_;   // what is installed
  guard::Config pending_;  // what kArm / kReconfigure must install
  guard::Config session_;  // the live session's shape (no TUN)
};

}  // namespace guardlife
}  // namespace aethone
