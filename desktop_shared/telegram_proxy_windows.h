// telegram_proxy_windows.h — Windows Telegram Proxy (TGP): the Win32 half of
// the aethone-tgproxy.exe sidecar (contract: notes/tgproxy-contract.md v1;
// docs/windows-telegram-proxy.md). A SEPARATE subsystem, not a VPN protocol:
// its lifecycle is independent of the VPN session.
//
// The Lantern sidecar pattern (lantern_windows.cpp), plus a supervisor:
//  * CreateProcessW(CREATE_NO_WINDOW | CREATE_SUSPENDED), its OWN
//    kill-on-close job before the first instruction, then ResumeThread;
//  * exactly two inherited handles (PROC_THREAD_ATTRIBUTE_HANDLE_LIST): the
//    write end of ONE stdout+stderr pipe and the read end of a stdin pipe
//    (control: "IFINDEX <n>" / "SHUTDOWN"; EOF = the parent is gone => the
//    child exits at once — orphan protection);
//  * a native supervisor thread (telegram_proxy_text Supervisor): restart
//    back-off, crash-loop cap, the SDM quota verdict consulted before EVERY
//    spawn and after every planner cycle (blocked => stop + hold; release =>
//    restart when enabled), a dynamic WFP block filter on the proxy's app id
//    in its own sublayer while blocked (removed on release / shutdown);
//  * IFINDEX = the best physical IPv4 interface (windows_net), sent on start,
//    on every REAL change and after a resume from sleep (a VPN event alone
//    sends nothing; a transient index 0 never unpins) — never a restart;
//  * stop: SHUTDOWN, 2 s grace, TerminateProcess, job closed;
//  * config <filesDir>\tgproxy\config.tsv (secret DPAPI-protected, user
//    scope); log <filesDir>\tgproxy\logs\tgproxy.log (1 MiB x 3, redacted).
//
// Every call is thread-safe and returns quickly: the spawn / stop work runs
// on the supervisor thread. The channel still calls them off the platform
// thread (they read / write the config file).
#pragma once

#ifdef _WIN32

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace aethone {
namespace tgproxy {

struct EngineHooks {
  // the SDM verdict for the proxy id (lock-free; desktop_engine.cpp wires it
  // to sdm::Controller::SidecarRefused). Null = never blocked.
  std::function<bool()> quotaRefused;
  // the subsystem was enabled / disabled (and once at Init): the engine
  // updates the Kill Switch own-image permit and the forced-direct list.
  // Called WITHOUT any TGP lock held.
  std::function<void(bool enabled)> enabledChanged;
  // a status map (JSON) whenever the visible state changed (onTgProxyState).
  // Called from the supervisor thread, without any TGP lock held.
  std::function<void(const std::string& statusJson)> stateChanged;
};

// Hooks first, then Init (loads the config, starts the supervisor; auto-
// starts the proxy when it is enabled and not quota-blocked). Idempotent.
void SetHooks(const EngineHooks& hooks);
void Init();
// Graceful stop, WFP block removed, supervisor joined (ShutdownCleanup).
void Shutdown();

// The bundled image (absolute) and its SDM / WFP identity.
std::string ImagePath();
std::string AppId();  // sdm::NormalizeAppId(ImagePath())
bool Enabled();

// ---- the channel surface (each returns the tgProxyStatus JSON) ----
std::string StatusJson();
std::string SetEnabled(bool on);
std::string Restart();
// port: -1 = keep, 0 = auto (prefer 1443), 1..65535 fixed. "" in *err when
// applied, else the reason (nothing changed).
std::string Configure(int port, bool regenerateSecret, std::string* err);
// The plaintext secret (32 hex) — only for an explicit copy / link request.
std::string Secret();
// ShellExecute of the tg://proxy link. "" on success, else the reason.
std::string OpenTelegram();
// The redacted log tail (oldest first).
std::vector<std::string> ReadLog(size_t maxLines);

// ---- engine nudges (non-blocking) ----
// after each SDM planner cycle: re-read the verdict now
void OnQuotaCycle();
// a settled network change (incl. a VPN connect / disconnect / mode switch):
// re-read the physical interface now. Only a REAL change of the index or its
// DNS servers is sent to the proxy (new dials only); the process is never
// restarted for it.
void OnNetworkChange();
// The pid of the process the supervisor owns (0 = none spawned yet). The
// child-core reaper never terminates it (ReapMayKillTgProxy).
uint32_t SupervisedPid();

}  // namespace tgproxy
}  // namespace aethone

#endif  // _WIN32
