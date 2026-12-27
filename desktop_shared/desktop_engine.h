// AETHONE desktop shared engine layer (v4.36) — the C++ twin of the Android
// Kotlin surface, used by BOTH desktop runners:
//
//   * linux/runner/engine_channel_linux.cc   (GTK, FlMethodChannel)
//   * windows/runner/engine_channel_windows.cpp (Win32, flutter::MethodChannel)
//
// Everything platform-sensitive (path resolution, the zeptun TOML document,
// the bounded core-log capture, dlopen/LoadLibrary of the two engines) lives
// HERE so the two glue files stay thin. The surface mirrors
// android/app/src/main/kotlin/.../MainActivity.kt + AethoneVpnService.kt
// method-for-method so lib/connection/platform_engine_adapter.dart runs
// UNCHANGED on desktop — the whole point of the desktop round: same look,
// same walk, same honest failures.
//
// Pins (N1/N8; aether bumped to v2.5.0 on feature/aether-2.5.0): aether @ 88393a60 (libaether.so / aether.dll
// via its C API, called from DART through dart:ffi), zeptun @ 08a1ab05 (this
// layer: zeptun_create_from_toml / _start / _stats / _stop / _destroy through
// the vendored native/zeptun/include/zeptun.h), lyrebird fc105a03 + the
// psiphon fork 2956a96 (child cores exec'd by the aether core itself).
#pragma once

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace aethone {

// ---- resolved per-platform paths (computed once, then cached) ----
struct DesktopPaths {
  std::string exeDir;       // directory of the running executable
  std::string filesDir;     // writable app-data dir (created on first use)
  std::string aetherLib;    // aether cdylib  (Linux lib/libaether.so | aether.dll)
  std::string zeptunLib;    // zeptun shared  (Linux lib/libzeptun.so | zeptun.dll)
  std::string lyrebirdBin;  // child cores, beside the executable
  std::string psiphonBin;   // (lyrebird / lyrebird.exe, psiphon / psiphon.exe)
  std::string lanternBin;   // r32: the Lantern sidecar (lantern.exe; Windows
                            // only ships it — Android has liblantern.so)
  std::string torBin;       // Windows «Tor over WARP»: the official tor.exe
                            // (Tor Expert Bundle) beside the executable; ""
                            // elsewhere (Android/Linux keep in-process Tor)
  std::string tgProxyBin;   // Windows Telegram Proxy: <exeDir>\tgproxy\aethone-tgproxy.exe
                            // (a SUBFOLDER: outside the "*.exe" overhead
                            // glob); "" elsewhere
  std::string helperBin;    // Linux: the bundled privilege helper ("" elsewhere)
  std::string helperPolicy; // Linux: its Polkit action file ("" elsewhere)
};

// Lazily computes and caches the platform paths. Never returns empty strings.
const DesktopPaths& Paths();

// ---- the aether cdylib preload ------------------------------------------
// Preloads the embedded core by ABSOLUTE path (RTLD_GLOBAL on Linux) so the
// Dart side's `DynamicLibrary.open('libaether.so')` / `('aether.dll')`
// resolves to THIS already-loaded object (Linux dlopen has no exe-dir search
// and LD_LIBRARY_PATH cannot be changed at runtime; Windows finds aether.dll
// in the exe dir natively, so this is a Windows-side no-op returning "" when
// the file is absent). Returns an error string, empty on success.
std::string PreloadAetherLibrary();

// ---- the zeptun library handle (dlopen'd once, kept for the process) ----
// Returns an empty string when the library is missing (the honest
// `libraryMissing` face surfaces through startVpn's error).
std::string LoadZeptunLibrary();
bool ZeptunLibraryLoaded();

// ---- bounded core-log capture (MainActivity.installCoreLogRedirect twin) ----
// Call once BEFORE the Flutter engine starts. Captures the process
// stdout+stderr (the embedded Rust core logs there) into
// <filesDir>/logs/core-log.txt, rotating at 1 MiB into core-log.1.txt
// (one previous generation kept — 2 MiB hard ceiling, exactly the Kotlin
// budget). Every process start wipes BOTH generations (the owner's v4.34
// decree: the log must not survive the closed app).
void InstallCoreLogCapture();
// The bounded tail across the current file + its one previous rotation.
std::string ReadCoreLogTail(int tailBytes, int64_t* totalBytesOut);
// Instant deletion + the single-writer reader reopens a fresh file on its
// next chunk (same discipline as the Kotlin side).
void ClearCoreLog();
// 2026-12-19 — the capture switch (default OFF, persisted as a marker file;
// never touches the tunnel or the cores) and the in-memory Psiphon egress
// line kept even with capture off.
bool SetCoreLogCapture(bool enabled);
bool CoreLogCaptureEnabled();
std::string CoreLogEgressLine();

// ---- process-durable aether job id (the Kotlin companion twin) ----
void SetCoreJob(int64_t job);
int64_t GetCoreJob();  // 0 = none (the Kotlin side uses null; 0 is never a job id)
void ClearCoreJob();

// ---- zeptun tunnel lifecycle (AethoneVpnService twin) ----

// The startVpn outcome. kOk means the tunnel is UP (zeptun_start returned 0);
// the glue layer then emits the `up` event. kStaleSession mirrors the Kotlin
// straggler gate: a start superseded by a newer stop refuses to establish.
// kError carries the honest reason string for the PlatformException.
enum class TunnelStartKind { kOk, kStaleSession, kError };

struct TunnelStartResult {
  TunnelStartKind kind;
  std::string reason;   // kError: "zeptun-start-failed:rc=N (<strerror>)" etc.
};

// Builds the desktop TOML document and brings the engine up. The document
// mirrors the Kotlin AethoneVpnService TOML field-for-field where the desktop
// preset allows (preset desktop; tun 172.19.0.1/30; socks5 handler on
// 127.0.0.1:port; [dns] fake_ip; the v4.31b lesson holds: udp is the bare
// bool `false`, NEVER the string "disabled"). The desktop-only route section:
//   * Linux   — exclude_uid = [<uid>]: the app's own uid (aether in-process
//     + the child cores it spawns) bypasses the tunnel, everything else is
//     routed in (the uid-range twin of Android's addDisallowedApplication).
//   * Windows — exclude = the Cloudflare WARP pools (aether's own prober
//     CIDR set, src/prober.rs at the frozen pin) so the WARP-leg dials keep
//     the physical path instead of looping the TUN back into itself.
// Starts (or restarts) the zeptun tunnel toward the SOCKS5 listener at
// `port`. `tcpOnly` disables the SOCKS UDP ASSOCIATE (the tor/psiphon
// family); `socksStrict` forces a fully sequential SOCKS5 client
// (pipeline = false + optimistic_data = false) for the psiphon family,
// whose goptlib listener rejects pipelined bytes — the v4.38 data-path
// fix (see BuildZeptunToml and LINUX_RUNTIME_AND_TUNNEL_FIX_REPORT.md).
TunnelStartResult StartTunnel(int port, int session, bool tcpOnly,
                               bool socksStrict);

// The hardened stop (requestStop twin): generation bump + synchronous
// teardown. Returns the session id the `down` event should echo.
// Kill Switch stage 2 (Windows): `reason` is the Dart `_stopArgs` reason
// (user | reconnect | failure | …, absent = reconnect on the channel). A
// reconnect / failure stop HOLDS an armed guard (TUN permit removed, every
// other app blocked); user / revoked / destroy release it. The default
// ("user") keeps the old full teardown for every other caller.
int StopTunnel(const std::string& reason = "user");

// ---- v4.37: the Linux privilege bring-up (Polkit helper) ----------------
//
// On Linux as a NORMAL user, zeptun's TUN/link/route setup needs
// CAP_NET_ADMIN — the direct StartTunnel then fails with
// `zeptun-start-failed:rc=-3 (permission denied)` (the owner's report).
// The fix: a tiny root helper (linux/helper/aethone_tunnel_helper.cc)
// does ONLY those network operations, launched per connection via pkexec.
//
// StartTunnelAsync ACCEPTS the request (returns immediately — the walk's
// tunnelUp budget covers the Polkit dialog) and completes on the event
// sink, exactly like Android's startForegroundService → EngineBridge.emit
// model. The sink is invoked on the WORKER thread; the glue layer marshals
// it onto the platform main loop.
struct TunnelEvent {
  bool up;             // true: the tunnel is UP (zeptun running on the
                       // helper-provided, verified TUN); false: bring-up
                       // failed (or was superseded) — reason carries why.
  int port;
  int session;
  std::string reason;  // kError-class reasons, verbatim for the UI
};

using TunnelEventSink = void (*)(void* ctx, const TunnelEvent& event);

// Installs the sink (once). ctx is passed back verbatim.
void SetTunnelEventSink(TunnelEventSink sink, void* ctx);

// True when THIS build takes the helper path for tunnels: Linux, not root,
// and the runner chose the helper mode (see StartTunnelAsync).
bool TunnelPrivilegeViaHelper();

// The async bring-up. Root/Windows callers keep the synchronous StartTunnel
// (the helper adds nothing there); Linux normal-user callers use this.
void StartTunnelAsync(int port, int session, bool tcpOnly, bool socksStrict);

// ---- v4.37: the through-tunnel data-path verification (requirement D) ----
//
// The walk's SOCKS probe talks to 127.0.0.1:<port> DIRECTLY — it proves the
// CORE path, not the TUN path. When the helper owns the tunnel (normal
// user), this asks the helper (uid 0, NOT excluded by the uid rule) to make
// a REAL request THROUGH the tunnel: resolve → TUN → zeptun → SOCKS5 →
// aether → internet. The walk reports Connected only after this passes.
struct TunnelPathProbe {
  bool attempted;     // false: no helper-backed tunnel (root/direct mode) —
                      // the local SOCKS probe remains the only gate there.
  bool verified;      // the data path really passed traffic
  int64_t elapsedMs;  // first-byte RTT when verified
  std::string detail; // human-readable outcome (never secrets)
};

// SLOW (up to ~20 s): runs on a worker thread; the glue layer must not call
// it on the platform main thread.
TunnelPathProbe VerifyTunnelPath();

struct TunnelCounters {
  bool running;
  int port;                // 0 = no live tunnel
  int64_t rxBytes;         // -1 when not running (the Kotlin face)
  int64_t txBytes;
};

/// The live counters (running flag + port + rx/tx bytes). Named Read* to
/// keep the struct type and the accessor from colliding in C++ lookup.
TunnelCounters ReadTunnelCounters();

/// S3.10 (item 2) — the home counters of the two proxy modes (no TUN).
///  * front: the System Proxy front is up; frontUp/frontDown are the bytes
///    it carried this session (reset when the front starts).
///  * meter: the SDM measurement service is running with ETW; overheadUp /
///    overheadDown are the CUMULATIVE non-local bytes of AETHONE's own
///    processes (the core dialing out) — the caller keeps a per-session
///    baseline. This is what the plain Proxy mode can measure: apps dial the
///    core's listener directly, there is no front to count them.
/// Fields are 0 / false where the source does not exist (never estimated).
struct ProxyCounters {
  bool front = false;
  int64_t frontUp = 0;
  int64_t frontDown = 0;
  bool meter = false;
  int64_t overheadUp = 0;
  int64_t overheadDown = 0;
};
ProxyCounters ReadProxyCounters();

// ---- v4.39: the Linux root-from-start model (the owner's decree) --------
//
// The owner's decree (delivered in Persian, 2026-11-07): the tunnel must
// not be the only thing that runs elevated — the WHOLE app must run as
// root from launch, so it can bring the TUN up AND spawn every engine it
// needs in the background by itself, with no per-action prompts. (The
// decree's own wording is recorded in linux/runner/main.cc — this header
// compiles on MSVC too, where the sources stay pure ASCII.)
//
// ElevateAtStartup() is the FIRST statement of linux/runner/main.cc —
// before the log capture, before GTK, before any engine work. When the
// session can authenticate, the process relaunches as root through
// `pkexec env <session vars> <exe>` (ONE polkit prompt at launch; /usr/bin/
// env is root-owned, so pkexec's refusal to execute user-writable bundle
// paths does not apply — the same proven bootstrap the v4.37 helper uses).
// Returns true when an elevated child ran to completion: main() must then
// exit with *exit_code immediately. Returns false when no attempt was
// made or it was declined (headless CI launch, pkexec missing, password
// canceled) — the process continues in place and the v4.37 helper path
// remains the unprivileged fallback for tunnels.
bool ElevateAtStartup(int* exit_code);

// The root instance's one-time (idempotent, best-effort) system
// integration, called after the log capture so the outcome lands in the
// captured core log: the hicolor app icon (the owner's mark on white) and
// the .desktop menu entry. Exec always points at THIS bundle's current
// location, so a moved bundle self-heals on its next root launch.
// Windows keeps the embedded-resource model and needs none of this.
void EnsureDesktopIntegration();

// ---- v4.40: the system-proxy companion of the tunnel mode ----------------
//
// While the whole-device tunnel is up, the core's local SOCKS5 listener on
// 127.0.0.1:<port> is already tunneling — pointing the OS proxy at it routes
// every proxy-aware application (browsers first) through the same tunnel
// (owner round 14: proxy-only apps must not leak around the TUN).
//
//  * SetSystemProxy(port)  — saves the previous OS proxy state to
//    <filesDir>/system-proxy-backup.txt, then sets socks5://127.0.0.1:<port>.
//  * ClearSystemProxy()    — restores the saved state (or disables the proxy
//    when nothing was saved) and drops the backup.
//  * SystemProxyHygiene()  — call at process start: a surviving backup file
//    means a previous session died with the proxy set — restore immediately.
//
// v1.0.1 (Linux): the backend set widened from GNOME-only gsettings to
// EVERY resolvable desktop backend — org.gnome.system.proxy (GNOME family
// and Firefox wherever the schema exists, run on the HOST through
// flatpak-spawn inside a Flatpak — v1.0.2: the runtime's own gsettings can
// never write the host's dconf, so the call itself crosses the bridge, and
// every set is confirmed by a read-back before success is reported)
// AND KDE Plasma's kioslaverc [Proxy Settings] through kwriteconfig6/5
// (host-side via flatpak-spawn inside a Flatpak). Each backend's prior
// state is saved under its own `backend=` section; a desktop with no
// backend keeps the tunnel and reports the honest error.
//
// All three return "" on success or an honest error string (logged into the
// core log by the glue layer; never fatal — the tunnel itself is unaffected).
std::string SetSystemProxy(int port);
std::string ClearSystemProxy();
std::string SystemProxyHygiene();
// r31 — true while a pre-session backup exists, i.e. only while THIS app
// owns the OS proxy (StopTunnel restores only then).
bool SystemProxyBackupExists();

// ---- v4.40: the login auto-start (general settings, desktop only) ---------
// Registers/unregisters this bundle in the OS's login-start list (Windows:
// the HKCU Run entry; Linux: the session user's ~/.config/autostart/
// aethone.desktop — SUDO_USER-aware under the elevated model). SetAutoStart
// returns "" on success or an honest error string; AutoStartIsEnabled reads
// the OS's own truth (the settings toggle reads it at open).
std::string SetAutoStart(bool enabled);
bool AutoStartIsEnabled();


// ---- Windows parity: the per-flow routing engine ---------------------------
// One policy (desktop_routing.h) drives BOTH Windows data paths: the TUN
// (patched zeptun route callback, installed between create and start) and
// the system-proxy front. Call SetRoutingConfig BEFORE StartTunnel /
// SetSystemProxy of a session; SetDirectRoutes feeds its routing area.
// hybridJson = HybridRouting.policyJson ("" for a single-tunnel protocol);
// appMode = all | allow | disallow; apps = executables (name.exe or a full
// path). No-ops off Windows.
void SetRoutingConfig(const std::string& hybridJson, const std::string& appMode,
                      const std::vector<std::string>& apps, int defaultPort);
// Live hybrid rule update: "" on success, else "invalid-policy" /
// "not-running" / "profile-mismatch" (the Android HybridRouter contract).
std::string HybridRoutingUpdate(const std::string& policyJson);
// The hybridRoutingStatus map as a JSON object.
std::string RoutingStatusJson();

struct DesktopAppInfo {
  std::string path;   // lower-cased image path: the rule / picker value
  std::string label;
  bool system;
  bool running;
};
// The `installedApps` picker list (Windows; empty elsewhere).
std::vector<DesktopAppInfo> ListInstalledApps();

// ---- Windows parity phase 2: Traffic Analytics (traffic_ledger.h) --------
// The Android trafficQuery / trafficLive / trafficConfig / trafficClear
// contract (docs/traffic-analytics.md §5). Sessions start and end with the
// routed TUN (zeptun meter) or the System Proxy front; the ledger persists
// in <filesDir>/traffic.tsv. Empty / not-running answers off Windows.
void SetAnalyticsProfile(const std::string& profile);
std::string TrafficQueryJson(const std::string& query);
std::string TrafficLiveJson();
// -1 = keep; returns the config JSON.
std::string TrafficConfigure(int enabled, int domains, int retentionDays);
void TrafficClear();
// format: csv | json
std::string TrafficExport(const std::string& format);
// The display label of an executable path (FileDescription, else its name).
std::string AppLabelOf(const std::string& path);

// ---- Smart Data Manager S2.5 (Windows; desktop_shared/sdm_windows.h) -----
// The measurement service runs for the whole life of the app process (not
// only while connected): a closed AETHONE is a coverage gap, never zero.
// It measures only — no route, rule or connection changes. Off Windows
// every call is a no-op and the status says {"running":false}.
void SdmStart();
void SdmStop();
// Read-only diagnostics: ETW state and why it is not measuring, the network
// verdict, time zone, store state, meter counters, CPU / RAM of this process,
// and (during a System Proxy session) the apps that reached the network
// around the proxy. App paths only: no domain, address or SSID.
std::string SdmStatusJson();

// ---- Smart Data Manager S3.5 — quotas (desktop_shared/sdm_controller.h) ----
// The quota state: rules with their status (figure, quality, state,
// forecast), the plan per app (block / would-block, mechanism, coverage,
// the reasons), grants, exemptions, the enforcement switches (all OFF by
// default) and what the enforcement really covers now. Off Windows
// {"ready":false}.
std::string SdmQuotaStateJson();
// usage overview: period day | week | month, weekStart 1..7 (7 = Saturday),
// `days` daily points (sdm_insights JSON; never "exact" for a partial figure)
std::string SdmOverviewJson(const std::string& period, int weekStart, int days);
// newest first; app "" = all
std::string SdmQuotaHistoryJson(const std::string& app, int limit);
struct SdmRuleInput {
  std::string id, app;          // app = the executable's full path
  int64_t limitBytes = 0;
  std::string period = "DAILY";  // DAILY | WEEKLY | MONTHLY | BILLING | CUSTOM
  std::string net = "ANY";       // ANY | WIFI | ETHERNET | CELLULAR
  std::string cost = "ANY";      // ANY | METERED | UNMETERED
  std::string action = "NOTIFY";  // NOTIFY | BLOCK
  bool enabled = true;
  int startDay = 1, weekStart = 7;
  int64_t customFrom = 0, customTo = 0;
  std::vector<int> thresholds;  // empty = 80, 100
};
// ---- S3.6: every change answers the channel directly ----
// Each returns the NEW quota state JSON (as SdmQuotaStateJson) when the
// change was applied, else {"error":reason}. A change is applied, planned
// and answered under the service lock, so it never races SdmStop: with the
// service stopped the answer is {"error":"not-running"} and nothing changed.
// Reasons: not-running | unsupported | id | app | limit | period | net |
// cost | action | op | no-such-rule | no-such-grant | grant-refused |
// protected-app | duplicate-scope | ... (sdm_config Upsert reasons).
std::string SdmUpsertRuleJson(const SdmRuleInput& rule);
// op: delete | enable (value 0/1) | pause (value = until, epoch ms) |
// cancelGrant (value = grant id; id unused)
std::string SdmRuleOpJson(const std::string& op, const std::string& id, int64_t value);
// kind: release-15m | release-1h | release-day | release-reset | extra
std::string SdmGrantJson(const std::string& ruleId, const std::string& kind, int64_t extraBytes);
std::string SdmSetExemptJson(const std::vector<std::string>& apps);
// S3.8 selective enforcement: the whole set of apps (full executable paths)
// the user explicitly allowed AETHONE to block. Empty by default; nothing
// outside it is ever refused. Refused as a whole: app (empty / relative /
// reserved) | protected-app (AETHONE itself or a Windows component).
// Independent of routing rules / app tunneling; changes nothing else.
std::string SdmSetScopeJson(const std::vector<std::string>& apps);
// D1 enforce, D3 at-least may block, D2 hold verified, D5 IPv6 owner, D6 end
// open flows: 1 on, 0 off, -1 keep the current value (a partial request never
// resets the switches it did not name). S3.8: D5 / D6 are not approved in
// this build — a request to switch either ON is refused as a whole
// (d5-not-approved | d6-not-approved); switching them off is always allowed.
std::string SdmSetSwitchesJson(int enforce, int atLeastMayBlock, int holdVerified, int ipv6Owner, int endOpenFlows);

// ---- Kill Switch stage 2 (Windows, option D; docs/windows-killswitch.md) --
// The guard (windows_guard.h) follows the Tunnel-mode session, driven by the
// pure lifecycle in guard_lifecycle.h. Off Windows every call is a no-op and
// the status says "off".
//
// The child cores this session really runs (startVpn `guardCores`: psiphon /
// lyrebird / lantern / tor — fixed names, resolved to the bundled binaries).
// declared=false = an older Dart half: every bundled core on disk.
void SetGuardCores(const std::vector<std::string>& names, bool declared);
// setProtectionConfig(killSwitch): on arms at the next connect (or now, for
// a live TUN session); off releases. "" on success, else why the live arm
// failed (the status then reports error, never protected).
std::string SetKillSwitch(bool on);
// vpnTerminalFailure: a reconnect hold becomes a failure hold.
void GuardTerminalFailure();
// A System Proxy session starts: the Kill Switch is Tunnel-only, so a held
// guard is released (the proxy mode never stops through stopVpn).
void GuardSystemProxySession();

struct ProtectionInfo {
  std::string state = "off";  // protected | blocking | error | starting | off
  std::string level = "none";  // app-kill-switch | none
  bool killSwitch = false;
  std::string killSwitchSource = "default";  // stored | default
  std::string guard = "off";  // off | armed | holding | lost | failed
  std::string holdReason;     // "" = none
  std::string error;
  bool tunSession = false;
  bool tunHold = false;
  bool blocking = false;
  bool lost = false;
};
ProtectionInfo ReadProtection();

// ---- Telegram Proxy (TGP; desktop_shared/telegram_proxy_windows.h) --------
// A separate subsystem (not a VPN protocol): call once after SdmStart. Wires
// the SDM verdict (sdm::Controller::SidecarRefused), the Kill Switch own-image
// permit and the forced-direct route for the proxy image, then loads the
// config and auto-starts the proxy when it is enabled and not quota-blocked.
// No-ops off Windows.
void TgProxyStartup();
// The onTgProxyState sink (status JSON; called from the supervisor thread).
void SetTgProxyStateSink(std::function<void(const std::string&)> sink);
// A settled physical-network change (the net watcher): re-pin at once.
void TgProxyNetworkChanged();

// ---- r31: lifecycle hygiene ----------------------------------------------
// Stops the tunnel and restores the OS proxy (only if this app set it) and,
// on Windows, the PAC server and the bypass relay. Called on quit, on
// WM_ENDSESSION and when the message loop ends.
void ShutdownCleanup();

// ---- r31: the Windows routing exemption for the `-only` families --------
// A loopback SOCKS5 relay whose outbound sockets are pinned to the physical
// uplink (see desktop_shared/windows_net.h). Returns its port, or 0 with
// *err set (always 0 off Windows). Idempotent.
// r32 (item 13) — the routing area's composed routes text ([direct] CIDRs
// excluded from the TUN at the next start, [direct] suffixes kept DIRECT in
// the PAC / bypass list). Windows only; a no-op elsewhere.
void SetDirectRoutes(const std::string& routesText);
// Re-publishes the system proxy with the current routes while connected
// ("" = done or nothing to do).
std::string ApplyDirectRoutesLive();

int StartBypassRelay(std::string* err);
void StopBypassRelay();

#ifdef _WIN32
// ---- r31: `aethone.exe --cleanup` (run by the uninstaller) ---------------
// Restores a left-over OS proxy, removes the logon task and asks wintun.dll
// to delete its driver. Returns the process exit code.
int RunUninstallCleanup();
// r32 (item 15) — kills psiphon.exe / lyrebird.exe (and, r32 Lantern,
// lantern.exe; Tor over WARP, tor.exe) processes running OUR bundled
// binaries (orphans of an earlier session). Returns how many.
// TGP VPN isolation (2026-12-26): tgproxy\aethone-tgproxy.exe is NOT a VPN
// session core. Only includeTgProxy = true (app start / quit / uninstall)
// sweeps an ORPHANED proxy, and never the one the supervisor owns; the VPN
// session cleanup (the channel's reapChildCores) never touches it.
int ReapChildCores(bool includeTgProxy = false);
#endif

}  // namespace aethone
