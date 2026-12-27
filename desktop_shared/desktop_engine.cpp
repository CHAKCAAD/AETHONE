// desktop_engine.cpp — see desktop_shared/desktop_engine.h for the contract.
// Pure C++17, no Flutter headers: both runners link this once.
#include "desktop_engine.h"
#include "core_log_text.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#ifdef _WIN32
#include <cwchar>
#include <direct.h>
#include <fcntl.h>
#include <io.h>
#include <objbase.h>
#include <shlobj.h>
#include <wininet.h>
#include <windows.h>
#define GETCWD _getcwd
// v4.39 — the Windows path layer is UTF-8 end-to-end: every path the
// engine layer builds travels as UTF-8 and converts through
// MultiByteToWideChar(CP_UTF8) exactly once, at the Win32 boundary.
#define MKDIR(p) _wmkdir(Utf8ToWide(p).c_str())
#else
#include <arpa/inet.h>
#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>  // O_RDONLY
#include <pwd.h>    // v4.40 — getpwnam(SUDO_USER): the autostart lands in the
                    // desktop session user's config, not root's
#include <signal.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>
#define GETCWD getcwd
#define MKDIR(p) mkdir(p, 0755)
extern char** environ;
#endif

#include <zeptun.h>  // the frozen pin's own header (native/zeptun/include)

#ifdef _WIN32
#include <tlhelp32.h>     // r32 — the orphaned child-core reaper
#include "proxy_text.h"   // r32 — PAC/bypass text, routes-file parsing
#include "sdm_windows.h"  // SDM S2.5 — the measurement service
#include "sdm_controller.h"  // SDM S3.5 — quotas: config + planner + hooks
#include "sdm_direct.h"      // SDM S3 — the system-critical (never blocked) list
#include <psapi.h>
#include "windows_net.h"  // r31 — PAC server, bypass relay, TUN metric
#include "lantern_windows.h"  // r32 — the Lantern sidecar (ShutdownCleanup)
#include "desktop_routing.h"     // Windows parity — the per-flow routing engine
#include "flow_owner_windows.h"  // Windows parity — flow -> owning process
#include "traffic_ledger.h"      // Windows parity phase 2 — Traffic Analytics
#include "guard_lifecycle.h"     // Kill Switch stage 2 — the pure lifecycle
#include "windows_guard.h"       // Kill Switch option D — the dynamic WFP guard
#include "telegram_proxy_text.h"     // TGP — the sidecar's pure half (kind tag)
#include "telegram_proxy_windows.h"  // TGP — the Telegram Proxy sidecar + supervisor
#endif

namespace aethone {
namespace {

// 2026-12-19 — the capture switch (default OFF; the marker file is the
// native source of truth, read before Flutter starts) and the in-memory
// Psiphon egress line the app needs even with capture off.
std::atomic<bool> g_capture_enabled{false};
std::string g_marker_path;  // .../logs/.capture-on
std::mutex g_egress_mutex;
std::string g_egress_line;

std::string SideLogDir();
void SweepDir(const std::string& dir, int64_t maxBytes, int64_t maxAgeSec);


// ---- the zeptun shared library, loaded once per process ----
struct ZeptunApi {
  void* handle = nullptr;
  int (*create_from_toml)(const char*, size_t, Zeptun**) = nullptr;
  int (*start)(Zeptun*) = nullptr;
  int (*stop)(Zeptun*) = nullptr;
  void (*destroy)(Zeptun*) = nullptr;
  int (*stats)(Zeptun*, ZeptunStats*) = nullptr;
  const char* (*strerror_)(int) = nullptr;
  int (*set_log_callback)(zeptun_log_cb, void*, int) = nullptr;
  // Windows parity — the AETHONE routing patch (scripts/zeptun-hybrid-
  // routing.patch, now applied on the Windows leg too). Optional: a
  // pristine zeptun.dll has none of them and the tunnel then runs the
  // unchanged single-upstream path (routing reported unavailable).
  int (*set_route_callback)(Zeptun*, uint32_t (*)(void*, const ZeptunFlow*,
                                                  const char*, size_t),
                            void*) = nullptr;
  int (*set_route_servers)(Zeptun*, const char*) = nullptr;
  // Phase 2 — the per-flow byte meter of the same patch (Traffic Analytics).
  int (*set_meter_callback)(Zeptun*, void (*)(void*, const void*), void*) = nullptr;
  // SDM S3.5 (D6) — the same patch's flow revalidation (optional symbols).
  int (*set_revalidate_callback)(Zeptun*, uint32_t (*)(void*, const ZeptunFlow*, const char*, size_t, uint32_t),
                                 void*) = nullptr;
  int (*revalidate_flows)(Zeptun*) = nullptr;
};

ZeptunApi g_zeptun;
std::once_flag g_zeptun_once;
std::string g_zeptun_error;

// v4.40 — the zeptun log bridge. Up to and including r86 the tunnel library
// logged into a NULL sink (zeptun's log.zig: `sink orelse return`), so the
// single most diagnostic line of a failed Windows bring-up — wintun.zig's
// "wintun: cannot open or create adapter … (error N)" — was thrown away and
// the owner's screen showed only the generic "rc=-5 (device error)". The
// callback below fwrites every line to stderr, which InstallCoreLogCapture
// has already dup2'd onto the core log — the lines become visible in the
// in-app core log AND feed the error augmentation in BringUpZeptun. The last
// few lines are also kept in a small ring buffer (mutex-guarded) so a failed
// start can quote the exact wintun/zeptun error in the tunnelStartFailed
// reason the failure screen shows.
std::mutex g_zeptun_log_mutex;
std::deque<std::string> g_zeptun_log_tail;

void ZeptunLogLine(int level, const char* message, size_t len) {
  if (message == nullptr || len == 0) return;
  std::string line(message, strnlen(message, len));
  static const char* kTag[] = {"[zeptun err] ", "[zeptun warn] ",
                               "[zeptun info] ", "[zeptun debug] ",
                               "[zeptun trace] "};
  const char* tag = kTag[(level >= 0 && level <= 4) ? level : 1];
  {
    std::lock_guard<std::mutex> lock(g_zeptun_log_mutex);
    g_zeptun_log_tail.push_back(line);
    while (g_zeptun_log_tail.size() > 16) g_zeptun_log_tail.pop_front();
  }
  // stderr here IS the captured core log (dup2'd before any engine work).
  fflush(stdout);
  fprintf(stderr, "%s%s\n", tag, line.c_str());
  fflush(stderr);
}

// The last zeptun line that names a bring-up failure (wintun/route/config) —
// quoted into the start error so the real Windows error code reaches the
// owner's screen (the strerror of rc=-5 is only "device error").
std::string LastZeptunFailureLine() {
  std::lock_guard<std::mutex> lock(g_zeptun_log_mutex);
  for (auto it = g_zeptun_log_tail.rbegin(); it != g_zeptun_log_tail.rend();
       ++it) {
    if (it->rfind("wintun:", 0) == 0 || it->rfind("route:", 0) == 0 ||
        it->rfind("tun:", 0) == 0 || it->rfind("device:", 0) == 0) {
      return *it;
    }
  }
  return std::string();
}

#ifdef _WIN32
// v4.39 — the UTF-8/W boundary helpers. The v4.36 code used the ANSI
// entry points (GetModuleFileNameA / SHGetFolderPathA / GetFileAttributesA
// / fopen) and, at LoadLibrary time, widened with
// std::wstring(str.begin(), str.end()) — a byte-wise widening that is only
// correct for pure ASCII. The owner's device test of the r85 Windows
// bundle hit exactly that: a non-ASCII install path (a Persian user name
// or extract folder) widens to garbage and LoadLibraryExW reports 126 —
// ERROR_MOD_NOT_FOUND, "LoadLibrary zeptun.dll failed (126)" — while the
// very same bundle works under an ASCII path. Every path below is UTF-8
// in the C++ layer and converts exactly once, here.
std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int need = MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                       static_cast<int>(s.size()), nullptr, 0);
  if (need <= 0) return std::wstring();
  std::wstring w(static_cast<size_t>(need), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      &w[0], need);
  return w;
}
std::string WideToUtf8(const wchar_t* w, size_t n) {
  if (w == nullptr || n == 0) return std::string();
  const int bytes = WideCharToMultiByte(CP_UTF8, 0, w, static_cast<int>(n),
                                        nullptr, 0, nullptr, nullptr);
  if (bytes <= 0) return std::string();
  std::string s(static_cast<size_t>(bytes), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w, static_cast<int>(n), &s[0], bytes,
                      nullptr, nullptr);
  return s;
}
#endif  // _WIN32

// v4.39 — codepage-safe file helpers for the captured-core-log paths (the
// filesDir can carry non-ASCII; the ANSI CRT entry points would miss the
// very files the W layer just created). Linux keeps the POSIX calls.
std::FILE* FileOpen(const std::string& path, const char* mode) {
#ifdef _WIN32
  return _wfopen(Utf8ToWide(path).c_str(), Utf8ToWide(mode).c_str());
#else
  return fopen(path.c_str(), mode);
#endif
}
int FileRemove(const std::string& path) {
#ifdef _WIN32
  return _wremove(Utf8ToWide(path).c_str());
#else
  return remove(path.c_str());
#endif
}
int FileRename(const std::string& from, const std::string& to) {
#ifdef _WIN32
  return _wrename(Utf8ToWide(from).c_str(), Utf8ToWide(to).c_str());
#else
  return rename(from.c_str(), to.c_str());
#endif
}

template <typename Fn>
Fn Sym(void* lib, const char* name) {
#ifdef _WIN32
  return reinterpret_cast<Fn>(reinterpret_cast<void*>(
      GetProcAddress(reinterpret_cast<HMODULE>(lib), name)));
#else
  return reinterpret_cast<Fn>(dlsym(lib, name));
#endif
}

void LoadZeptunOnce() {
  const DesktopPaths& p = Paths();
#ifdef _WIN32
  // v4.39 — the wide path comes through the CP_UTF8 boundary (the v4.36
  // byte-widening broke every non-ASCII install path: LoadLibrary reported
  // 126 while the DLL sat right beside aethone.exe). The absolute path
  // keeps the load independent of the CWD; APPLICATION_DIR resolves
  // zeptun.dll's own imports against the bundle first.
  const std::wstring wide = Utf8ToWide(p.zeptunLib);
  HMODULE lib = LoadLibraryExW(  // NOLINT: wide string on Windows
      wide.c_str(), nullptr, LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
  if (lib == nullptr) {
    // A second chance with the altered search path — some downlevel
    // Windows builds mishandle the flag combination on absolute paths;
    // never a reason to fail silently.
    lib = LoadLibraryExW(wide.c_str(), nullptr,
                         LOAD_WITH_ALTERED_SEARCH_PATH);
  }
  if (lib == nullptr) {
    char buf[200];
    snprintf(buf, sizeof(buf),
             "LoadLibrary zeptun.dll failed (%lu) at %s — is the DLL "
             "shipped beside aethone.exe?",
             GetLastError(), p.zeptunLib.c_str());
    g_zeptun_error = buf;
    return;
  }
  g_zeptun.handle = reinterpret_cast<void*>(lib);
#else
  void* lib = dlopen(p.zeptunLib.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (lib == nullptr) {
    const char* why = dlerror();
    g_zeptun_error = std::string("dlopen ") + p.zeptunLib + " failed: " +
                     (why ? why : "?");
    return;
  }
  g_zeptun.handle = lib;
#endif
  g_zeptun.create_from_toml = Sym<decltype(g_zeptun.create_from_toml)>(
      g_zeptun.handle, "zeptun_create_from_toml");
  g_zeptun.start =
      Sym<decltype(g_zeptun.start)>(g_zeptun.handle, "zeptun_start");
  g_zeptun.stop = Sym<decltype(g_zeptun.stop)>(g_zeptun.handle, "zeptun_stop");
  g_zeptun.destroy =
      Sym<decltype(g_zeptun.destroy)>(g_zeptun.handle, "zeptun_destroy");
  g_zeptun.stats =
      Sym<decltype(g_zeptun.stats)>(g_zeptun.handle, "zeptun_stats");
  g_zeptun.strerror_ =
      Sym<decltype(g_zeptun.strerror_)>(g_zeptun.handle, "zeptun_strerror");
  g_zeptun.set_log_callback =
      Sym<decltype(g_zeptun.set_log_callback)>(g_zeptun.handle,
                                               "zeptun_set_log_callback");
  g_zeptun.set_route_callback = Sym<decltype(g_zeptun.set_route_callback)>(
      g_zeptun.handle, "zeptun_set_route_callback");
  g_zeptun.set_route_servers = Sym<decltype(g_zeptun.set_route_servers)>(
      g_zeptun.handle, "zeptun_set_route_servers");
  g_zeptun.set_meter_callback = Sym<decltype(g_zeptun.set_meter_callback)>(
      g_zeptun.handle, "zeptun_set_meter_callback");
  g_zeptun.set_revalidate_callback = Sym<decltype(g_zeptun.set_revalidate_callback)>(
      g_zeptun.handle, "zeptun_set_revalidate_callback");
  g_zeptun.revalidate_flows =
      Sym<decltype(g_zeptun.revalidate_flows)>(g_zeptun.handle, "zeptun_revalidate_flows");
  if (!g_zeptun.create_from_toml || !g_zeptun.start || !g_zeptun.stop ||
      !g_zeptun.destroy || !g_zeptun.stats || !g_zeptun.strerror_) {
    g_zeptun_error = "zeptun shared library is missing required symbols";
    g_zeptun = ZeptunApi{};  // refuse a half-loaded engine
    return;
  }
  // v4.40 — route zeptun's own log into the captured core log (see
  // ZeptunLogLine). set_log_callback may be absent in an older pin — the
  // bridge is then simply inactive (the required symbols above already
  // gated the load).
  if (g_zeptun.set_log_callback != nullptr) {
    g_zeptun.set_log_callback(
        [](void*, int level, const char* msg, size_t len) {
          ZeptunLogLine(level, msg, len);
        },
        nullptr, /*level=*/2 /*err+warn+info*/);
  }
}

// ---- the live tunnel state (all guarded by one mutex) ----
struct TunnelState {
  Zeptun* engine = nullptr;
  bool up = false;
  int port = 0;
  bool tcpOnly = false;
  int session = 0;
  int liveSession = 0;
  int stopGeneration = 0;
  std::string routeKey;  // Windows parity: the route layout's tunnels
};
std::mutex g_tunnel_mutex;
TunnelState g_tunnel;


#ifdef _WIN32
// ---- Windows parity: the per-flow routing engine on the TUN -------------
//
// ---- Phase 2: Traffic Analytics (traffic_ledger.h) ----------------------
// The ledger lives for the process; a session (TUN or System Proxy) feeds
// it. A 1 s sampler books the TUN's unmeasured share and the 2 s rate
// windows, and writes the ledger to <filesDir>/traffic.tsv every 15 s when
// it changed (and at session end) — atomically (tmp + MoveFileEx).

// zeptun's ZeptunMeterRecord (scripts/zeptun-hybrid-routing.patch).
struct AethMeterRecord {
  ZeptunFlow flow;
  uint8_t route;
  uint8_t closed;
  uint64_t up;
  uint64_t down;
};

traffic::Ledger g_traffic;
std::once_flag g_traffic_load_once;
std::mutex g_traffic_thread_mutex;
std::thread g_traffic_thread;
std::atomic<bool> g_traffic_stop{false};
std::atomic<bool> g_traffic_on_tun{false};
std::string g_analytics_profile;  // guarded by g_traffic_thread_mutex

int64_t NowMs() {
  FILETIME ft;
  GetSystemTimeAsFileTime(&ft);
  const uint64_t t = (static_cast<uint64_t>(ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
  return static_cast<int64_t>((t - 116444736000000000ULL) / 10000ULL);
}

std::wstring TrafficPathW(const char* suffix) {
  return Utf8ToWide(Paths().filesDir + "\\traffic.tsv" + suffix);
}

void TrafficLoadOnce() {
  std::call_once(g_traffic_load_once, [] {
    FILE* f = _wfopen(TrafficPathW("").c_str(), L"rb");
    if (f == nullptr) return;
    std::string text;
    char buf[64 * 1024];
    size_t n;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) text.append(buf, n);
    fclose(f);
    if (!g_traffic.Deserialize(text)) {
      fprintf(stderr, "traffic: ledger file unreadable — starting empty\n");
    }
  });
}

void TrafficSave() {
  if (!g_traffic.dirty()) return;
  const std::string text = g_traffic.Serialize();
  const std::wstring tmp = TrafficPathW(".tmp");
  FILE* f = _wfopen(tmp.c_str(), L"wb");
  if (f == nullptr) return;
  const bool ok = fwrite(text.data(), 1, text.size(), f) == text.size();
  fclose(f);
  if (ok && MoveFileExW(tmp.c_str(), TrafficPathW("").c_str(),
                        MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    g_traffic.MarkClean();
  }
}

// TUN upstream counters (the meter's own measuring point), -1 when none.
void TunUpstream(int64_t* up, int64_t* down);

std::mutex g_traffic_wake_mutex;
std::condition_variable g_traffic_wake;

void TrafficSampler() {
  int ticks = 0;
  for (;;) {
    {
      std::unique_lock<std::mutex> lk(g_traffic_wake_mutex);
      g_traffic_wake.wait_for(lk, std::chrono::seconds(1),
                              [] { return g_traffic_stop.load(); });
    }
    if (g_traffic_stop.load()) break;
    int64_t up = -1, down = -1;
    if (g_traffic_on_tun.load()) TunUpstream(&up, &down);
    g_traffic.Tick(NowMs(), up, down);
    if (++ticks % 15 == 0) TrafficSave();
  }
}

// ---- SDM S2.5 ----------------------------------------------------------------
std::mutex g_sdm_mutex;
std::unique_ptr<sdm::win::Service> g_sdm;  // guarded by g_sdm_mutex (pointer only)
std::atomic<sdm::win::Service*> g_sdm_live{nullptr};
std::atomic<int64_t> g_sdm_proxy_since{0};  // a System Proxy session's start, 0 = none

// S3.6: every use of the live service from another thread (the ledger's tap,
// a TUN / proxy session start or end) is counted in flight; SdmStop clears
// g_sdm_live and then waits for the count to drain before it destroys the
// service, so no thread can be inside a Service method while it is freed
// (both sides seq_cst: a user that entered after the drain read null).
std::atomic<int> g_sdm_live_users{0};
template <typename F>
void SdmWithLive(F f) {
  g_sdm_live_users.fetch_add(1);
  if (sdm::win::Service* s = g_sdm_live.load()) f(s);
  g_sdm_live_users.fetch_sub(1);
}

void SdmLedgerTap(bool front, const std::string& app, uint64_t up, uint64_t down, int64_t nowMs) {
  SdmWithLive([&](sdm::win::Service* s) { s->LedgerTap(front, app, up, down, nowMs); });
}

// ---- SDM S3.5 — quotas on the real traffic path ------------------------------
// The controller lives for the whole process (never destroyed: a hook on
// zeptun's engine thread or a front request thread may hold it at any
// moment). g_sdm_ctl_active gates every hook: false before SdmStart and
// after SdmStop, so a stale plan can never refuse anything.
sdm::Controller& SdmCtl() {
  static sdm::Controller* c = new sdm::Controller();  // intentionally leaked
  return *c;
}
std::atomic<bool> g_sdm_ctl_active{false};
// RouteTunFlow is installed on the live TUN (with or without a routing policy)
std::atomic<bool> g_sdm_tun_hook{false};
// the revalidate callback is bound on the live TUN (D6)
std::atomic<bool> g_sdm_reval_bound{false};
std::atomic<bool> g_sdm_reval_pending{false};
std::atomic<uint64_t> g_sdm_tun_refused{0}, g_sdm_front_refused{0}, g_sdm_reval_killed{0};
std::atomic<uint64_t> g_sdm_owner_unknown{0};
// S3.6: the measuring cadence the planner chose (adaptive flush) and how
// many planner passes ran in the near-cap (fast) cadence
std::atomic<int> g_sdm_flush_seconds_now{0};
std::atomic<uint64_t> g_sdm_fast_flush_cycles{0};
std::atomic<int> g_sdm_watched_apps{0};  // S3.9 cap watch

bool SdmQuotaActive() { return g_sdm_ctl_active.load(std::memory_order_acquire) && SdmCtl().AnyRefuse(); }

// One TUN flow: refuse it for a quota? Strict owner only (owner_match.h);
// an IPv6 flow only when D5 is switched on; an unknown owner never.
bool SdmQuotaRefusesFlow(const ZeptunFlow* flow) {
  if (flow == nullptr || !SdmQuotaActive()) return false;
  if (flow->protocol != 6 && flow->protocol != 17) return false;
  if (flow->family == 6 && !SdmCtl().Ipv6OwnerWanted()) return false;
  if (flow->family != 4 && flow->family != 6) return false;
  const std::string owner = winnet::FlowOwnerPathStrict(flow->family, flow->protocol == 6, flow->source,
                                                        flow->source_port, flow->destination_port);
  if (owner.empty()) {
    g_sdm_owner_unknown.fetch_add(1, std::memory_order_relaxed);
    return false;
  }
  return SdmCtl().Refuse(sdm::NormalizeAppId(owner));
}

// zeptun asks this for every live flow after zeptun_revalidate_flows (D6):
// non-zero ends the flow. Only a flow whose owner is certain and refused.
uint32_t SdmRevalidateFlow(void*, const ZeptunFlow* flow, const char*, size_t, uint32_t) {
  if (!SdmCtl().EndOpenFlowsWanted()) return 0;
  const bool kill = SdmQuotaRefusesFlow(flow);
  if (kill) g_sdm_reval_killed.fetch_add(1, std::memory_order_relaxed);
  return kill ? 1u : 0u;
}

// the System Proxy front asks this per request (its own thread)
bool SdmFrontQuota(uint16_t clientPort, uint16_t serverPort) {
  if (!SdmQuotaActive() || clientPort == 0) return false;
  const std::string owner = winnet::LoopbackClientOwnerPathStrict(clientPort, serverPort);
  if (owner.empty()) {
    g_sdm_owner_unknown.fetch_add(1, std::memory_order_relaxed);
    return false;
  }
  const bool r = SdmCtl().Refuse(sdm::NormalizeAppId(owner));
  if (r) g_sdm_front_refused.fetch_add(1, std::memory_order_relaxed);
  return r;
}

// binds the D6 callback on a TUN being created (before zeptun_start)
void SdmBindRevalidate(Zeptun* engine) {
  g_sdm_reval_bound.store(false);
  if (!g_zeptun.set_revalidate_callback || !g_zeptun.revalidate_flows) return;
  if (g_zeptun.set_revalidate_callback(engine, &SdmRevalidateFlow, nullptr) == ZEPTUN_OK) {
    g_sdm_reval_bound.store(true);
  }
}

void FrontMeterHook(const std::string& app, const std::string& route,
                    const std::string& domain, uint64_t up, uint64_t down, bool newFlow) {
  g_traffic.Add(app, route, domain, up, down, newFlow, NowMs());
}

void TrafficSessionEnd() {
  std::lock_guard<std::mutex> lock(g_traffic_thread_mutex);
  winnet::SetFrontMeter(nullptr);
  if (g_traffic_thread.joinable()) {
    {
      std::lock_guard<std::mutex> lk(g_traffic_wake_mutex);
      g_traffic_stop.store(true);
    }
    g_traffic_wake.notify_all();
    g_traffic_thread.join();
  }
  g_traffic_on_tun.store(false);
  g_sdm_proxy_since.store(0);
  SdmWithLive([](sdm::win::Service* s) { s->SetLedgerRunning(false); });
  if (g_traffic.running()) {
    g_traffic.End(NowMs());
    g_traffic.Prune(NowMs());
    TrafficSave();
    fprintf(stderr, "traffic: metering off\n");
  }
}

void TrafficSessionBegin(const routing::Policy& p, bool relay, bool tun) {
  TrafficLoadOnce();
  TrafficSessionEnd();
  std::lock_guard<std::mutex> lock(g_traffic_thread_mutex);
  std::vector<std::string> ids;
  for (const auto& t : p.tunnels()) ids.push_back(t.id);
  if (ids.empty()) ids.push_back(g_analytics_profile.empty() ? "default" : g_analytics_profile);
  if (relay) ids.push_back("direct");
  const std::string profile =
      !g_analytics_profile.empty() ? g_analytics_profile : (p.profile().empty() ? "unknown" : p.profile());
  g_traffic.Begin(profile, ids, NowMs());
  g_sdm_proxy_since.store(tun ? 0 : NowMs());
  if (!g_traffic.running()) return;  // recording switched off by the user
  // the TUN meter covers this session as the SDM fallback source (ETW
  // stays the primary; the front's reports are additive, not coverage)
  SdmWithLive([tun](sdm::win::Service* s) { s->SetLedgerRunning(tun); });
  // TUN: the sampler's first read is the counter base (this runs inside
  // the bring-up, under the tunnel lock — no counter read here).
  g_traffic_on_tun.store(tun);
  if (!tun) winnet::SetFrontMeter(&FrontMeterHook);
  g_traffic_stop.store(false);
  g_traffic_thread = std::thread(TrafficSampler);
  fprintf(stderr, "traffic: metering on (%s, profile=%s, routes=%zu)\n",
          tun ? "tunnel" : "system proxy", profile.c_str(), ids.size());
}

void MeterTunFlow(void*, const void* raw) {
  const auto* r = static_cast<const AethMeterRecord*>(raw);
  if (r == nullptr) return;
  g_traffic.Meter(r->flow.protocol, r->flow.source_port, r->route, r->up, r->down,
                  r->closed != 0, NowMs());
}

// The Android HybridRouter twin. zeptun (patched) asks RouteTunFlow once
// per new TCP/UDP flow, on its engine thread, BEFORE the upstream dial:
//   * the owner comes from the IP Helper owner tables (flow_owner_windows),
//     looked up only when the live policy has an app rule / app mode;
//   * routing::Policy decides (per-app tunneling, [block]/[direct],
//     hybrid app / domain / wildcard / CIDR rules, default);
//   * the answer names a route of the layout fixed at this TUN's start
//     (desktop_routing.h): the default listener, the hybrid second
//     listener, or the loopback bypass relay for "direct".
// Never throws; anything unexpected rejects the flow (fail-closed).
std::mutex g_route_layout_mutex;
routing::Layout g_route_layout;
std::atomic<bool> g_routing_on_tun{false};

uint32_t RouteTunFlow(void*, const ZeptunFlow* flow, const char* name,
                      size_t nameLen) {
  try {
    if (flow == nullptr) return routing::kRouteDefault;
    // SDM S3.5 (D1): a quota REJECT comes before the routing decision and
    // only for an app the published plan refuses; with nothing refused this
    // is one atomic load. The routing answer for every other flow is
    // exactly what it was.
    if (SdmQuotaRefusesFlow(flow)) {
      g_sdm_tun_refused.fetch_add(1, std::memory_order_relaxed);
      return routing::kRouteReject;
    }
    const auto policy = routing::Current();
    if (!policy) return routing::kRouteDefault;
    routing::FlowQuery q;
    q.port = flow->destination_port;
    if (name != nullptr && nameLen > 0 && nameLen < 256) {
      q.domain.assign(name, nameLen);
    } else if (flow->family == 4) {
      q.dst.assign(flow->destination, flow->destination + 4);
    } else if (flow->family == 6) {
      q.dst.assign(flow->destination, flow->destination + 16);
    }
    const bool metering = flow->protocol == 6 && g_traffic_on_tun.load();
    if ((policy->NeedsApp() || metering) && flow->family == 4) {
      q.appPath = winnet::FlowOwnerPath(flow->protocol == 6, flow->source,
                                        flow->source_port,
                                        flow->destination_port);
      if (q.appPath.empty() && policy->NeedsApp()) routing::CountUnattributed();
    }
    const routing::Decision d = policy->Decide(q);
    routing::CountDecision(*policy, d);
    if (metering && d.kind != routing::Decision::Kind::kRefuse) {
      g_traffic.FlowOpen(6, flow->source_port, q.appPath, q.domain, NowMs());
    }
    routing::Layout layout;
    {
      std::lock_guard<std::mutex> lock(g_route_layout_mutex);
      layout = g_route_layout;
    }
    return routing::ZeptunAnswer(d, layout, flow->protocol == 17);
  } catch (...) {
    return routing::kRouteReject;
  }
}

// The tunnels a TUN session's route layout was fixed with: a start whose
// policy names other listeners (another hybrid profile on the same default
// port, e.g. PSIPHON → AETHER and TOR → AETHER both on 1819) must restart.
std::string CurrentRouteKey() {
  const auto policy = routing::Current();
  // SDM S3.5: a TUN started without the quota hook restarts on the next
  // connect once quotas need it (and the other way round)
  const std::string sdmKey = g_sdm_ctl_active.load() && SdmCtl().NeedsRouteHook() ? "|sdm-quota" : "";
  if (!g_zeptun.set_route_callback) return "";
  if (!policy) return sdmKey;
  std::string key = policy->profile() + sdmKey;
  for (const auto& t : policy->tunnels()) key += "|" + t.id + "@" + std::to_string(t.port);
  return key;
}

// Called between zeptun_create and zeptun_start: fixes this session's route
// layout and installs the callback. "" on success (or nothing to do), the
// honest reason otherwise — the tunnel then runs unrouted, never half-routed.
std::string InstallTunnelRouting(Zeptun* engine) {
  g_routing_on_tun.store(false);
  g_sdm_tun_hook.store(false);
  g_sdm_reval_bound.store(false);
  const auto policy = routing::Current();
  if (!policy) {
    // SDM S3.5 (D1): no routing policy — the route callback is installed
    // ONLY when quotas really need it (enforcement on + an enabled BLOCK
    // rule). No route servers, no relay: every answer is the default
    // route except a quota REJECT.
    if (!(g_sdm_ctl_active.load() && SdmCtl().NeedsRouteHook())) return "";
    if (!g_zeptun.set_route_callback) return "zeptun.dll has no routing ABI (quota hook unavailable)";
    {
      std::lock_guard<std::mutex> lock(g_route_layout_mutex);
      g_route_layout = routing::Layout{};
    }
    if (g_zeptun.set_route_callback(engine, &RouteTunFlow, nullptr) != ZEPTUN_OK) {
      return "zeptun_set_route_callback failed (quota hook)";
    }
    g_sdm_tun_hook.store(true);
    SdmBindRevalidate(engine);
    fprintf(stderr, "sdm: TUN quota hook installed (no routing policy; revalidate %s)\n",
            g_sdm_reval_bound.load() ? "bound" : "unavailable");
    return "";
  }
  if (!g_zeptun.set_route_callback || !g_zeptun.set_route_servers) {
    return "zeptun.dll has no routing ABI (pristine build)";
  }
  std::string relay_err;
  const int relay = winnet::BypassRelayStart(&relay_err);
  routing::Layout layout;
  const std::string servers = routing::RouteServersText(*policy, relay, &layout);
  if (!servers.empty() && g_zeptun.set_route_servers(engine, servers.c_str()) != ZEPTUN_OK) {
    return "zeptun_set_route_servers refused \"" + servers + "\"";
  }
  if (g_zeptun.set_route_callback(engine, &RouteTunFlow, nullptr) != ZEPTUN_OK) {
    return "zeptun_set_route_callback failed";
  }
  {
    std::lock_guard<std::mutex> lock(g_route_layout_mutex);
    g_route_layout = layout;
  }
  g_routing_on_tun.store(true);
  g_sdm_tun_hook.store(true);  // RouteTunFlow carries the quota check too
  SdmBindRevalidate(engine);
  // Phase 2 — Traffic Analytics rides the same patch (optional symbol).
  if (g_zeptun.set_meter_callback &&
      g_zeptun.set_meter_callback(engine, &MeterTunFlow, nullptr) == ZEPTUN_OK) {
    TrafficSessionBegin(*policy, layout.relay, true);
  } else {
    fprintf(stderr, "traffic: zeptun.dll has no meter ABI — analytics off\n");
  }
  fprintf(stderr,
          "routing: TUN routed (tunnels=%d, direct relay %s, servers \"%s\"%s)\n",
          layout.tunnels, layout.relay ? "on" : ("off: " + relay_err).c_str(),
          servers.c_str(), policy->NeedsApp() ? ", per-app attribution on" : "");
  return "";
}
#endif  // _WIN32

int64_t g_core_job = 0;  // 0 = none (see header)
std::mutex g_core_job_mutex;

#ifndef _WIN32
// ---- v4.37: the Linux privilege helper client --------------------------------
// (path helpers MkDirAll/PathExists are declared later in this file —
// forward-declared here so the client can sit next to the tunnel state)
bool PathExists(const std::string& p);
void MkDirAll(const std::string& path);

// ---- v1.0.1: the Flatpak host bridges (system proxy + tunnel helper) ------
// The Flatpak package (packaging/linux/flatpak) runs this same binary
// inside the sandbox. Two host boundaries exist and both route through
// `flatpak-spawn --host` (the manifest grants org.freedesktop.Flatpak):
//   * the KDE proxy tools are not in the GNOME runtime — the HOST's
//     kwriteconfig/kreadconfig edit the HOST's kioslaverc as the user;
//   * pkexec + the companion aethone-tunnel-helper live on the HOST —
//     see EnsureHelperInstalled/StartHelper for the tunnel bridge.
bool InFlatpakSandbox() { return access("/.flatpak-info", F_OK) == 0; }

// Runs <cmdline> under /bin/sh capturing stdout ("" on failure); stderr
// is dropped — every caller treats the exit status as the truth.
std::string RunCapture(const std::string& cmdline, bool* ok) {
  *ok = false;
  FILE* p = popen((cmdline + " 2>/dev/null").c_str(), "r");
  if (p == nullptr) return std::string();
  std::string out;
  char buf[512];
  while (fgets(buf, sizeof(buf), p) != nullptr) out += buf;
  const int rc = pclose(p);
  *ok = (rc == 0);
  return out;
}

// The state of the pkexec-launched aethone-tunnel-helper (one per connect).
struct HelperState {
  int sock = -1;             // the live client socket (>= 0 while serving)
  int tun_fd = -1;           // the TUN fd we adopted (closed with the tunnel)
  pid_t pid = -1;            // pkexec/helper process (reaped lazily)
  std::string sockPath;
  std::string logPath;       // <filesDir>/logs/helper-log.txt (root appends)
};
HelperState g_helper;
std::mutex g_helper_mutex;

TunnelEventSink g_tunnel_sink = nullptr;
void* g_tunnel_sink_ctx = nullptr;
std::atomic<int> g_async_stop_gen{0};   // stop generations during async bring-up
std::atomic<bool> g_async_bringing{false};

void EmitTunnelEvent(bool up, int port, int session, const std::string& reason) {
  if (g_tunnel_sink == nullptr) return;
  TunnelEvent e;
  e.up = up;
  e.port = port;
  e.session = session;
  e.reason = reason;
  g_tunnel_sink(g_tunnel_sink_ctx, e);
}

std::string HelperLogLine(const std::string& what) {
  char stamp[40];
  const time_t now = time(nullptr);
  struct tm tmv;
  localtime_r(&now, &tmv);
  strftime(stamp, sizeof(stamp), "%Y-%m-%d %H:%M:%S", &tmv);
  return std::string("[") + stamp + "] desktop-engine: " + what + "\n";
}

// The helper's own stderr lands in its own separable log file (the owner's
// logging decree: aether / zeptun / helper logs must stay distinguishable).
void HelperLog(const std::string& line) {
  const std::string& path = g_helper.logPath;
  if (path.empty()) return;
  FILE* f = fopen(path.c_str(), "ab");
  if (f == nullptr) return;
  fwrite(line.data(), 1, line.size(), f);
  fclose(f);
}

// Where the system-installed helper must live. pkexec only executes
// root-owned paths, so the BUNDLED helper installs itself there on first
// connect (pkexec /usr/bin/env <bundle> --self-install — ONE prompt).
static const char* kHelperInstallPath = "/usr/libexec/aethone-tunnel-helper";
static const char* kHelperPolicyInstallPath =
    "/usr/share/polkit-1/actions/com.chakcaad.aethone.tunnel-helper.policy";

bool HelperInstalled() {
  struct stat st;
  return stat(kHelperInstallPath, &st) == 0 && S_ISREG(st.st_mode) &&
         st.st_uid == 0 && (st.st_mode & 0222) == 0 &&
         access(kHelperInstallPath, X_OK) == 0 &&
         stat(kHelperPolicyInstallPath, &st) == 0;
}

// v1.0.1 — the Flatpak probe: the companion package's two files on the
// HOST filesystem (flatpak-spawn exits nonzero when either is missing).
bool HelperInstalledOnHost() {
  bool ok = false;
  RunCapture("flatpak-spawn --host sh -c 'test -x " +
                 std::string(kHelperInstallPath) + " -a -f " +
                 std::string(kHelperPolicyInstallPath) + "'",
             &ok);
  return ok;
}

// One pkexec round: /usr/bin/env (a root-owned system binary — pkexec's
// refusal to execute user-writable BUNDLE paths does not apply to it) runs
// the bundled helper as root, whose --self-install copies itself to
// /usr/libexec and writes the Polkit action, verifying both (fail-closed).
bool EnsureHelperInstalled(std::string* err) {
  // v1.0.1 — inside a Flatpak the bundled helper CANNOT self-install (the
  // host cannot see the sandbox's /app tree). The tunnel mode needs the
  // HOST-side companion package instead — probe it honestly and point the
  // user at the install step; the proxy mode works without it.
  if (InFlatpakSandbox()) {
    if (HelperInstalledOnHost()) return true;
    *err = "the Flatpak build needs the host-side helper package for the "
           "tunnel mode (aethone-tunnel-helper .deb/.rpm from the release "
           "page — see packaging/linux/README.md); the proxy mode works "
           "without it";
    return false;
  }
  if (HelperInstalled()) return true;
  const DesktopPaths& p = Paths();
  if (p.helperBin.empty() || access(p.helperBin.c_str(), X_OK) != 0) {
    *err = "the privilege helper is missing from the bundle (" + p.helperBin +
           ") — is this a complete desktop bundle?";
    return false;
  }
  const char* env_exe = access("/usr/bin/env", X_OK) == 0 ? "/usr/bin/env"
                                                          : "/bin/env";
  if (access(env_exe, X_OK) != 0) {
    *err = "/usr/bin/env is not available — cannot bootstrap the privilege "
           "helper on this system";
    return false;
  }
  const char* pkexec = access("/usr/bin/pkexec", X_OK) == 0
                           ? "/usr/bin/pkexec"
                           : "/bin/pkexec";
  if (access(pkexec, X_OK) != 0) {
    *err = "pkexec (polkit) is not available — install policykit-1 to use "
           "the tunnel mode, or run the app from an administrator session";
    return false;
  }
  char self_install[] = "--self-install";
  char* const argv[] = {const_cast<char*>(env_exe),
                        const_cast<char*>(p.helperBin.c_str()), self_install,
                        nullptr};
  HelperLog(HelperLogLine("bootstrap: installing the privilege helper + Polkit "
                          "action (one pkexec password prompt)"));
  pid_t pid = -1;
  if (posix_spawn(&pid, pkexec, nullptr, nullptr, argv, environ) != 0) {
    *err = "spawning pkexec failed";
    return false;
  }
  int status = 0;
  if (waitpid(pid, &status, 0) < 0) {
    *err = "waiting for pkexec failed";
    return false;
  }
  if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
    const int code = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
    if (code == 126) {
      *err = "the administrator permission was declined (polkit) — the tunnel "
             "cannot be set up without it";
    } else if (code == 127) {
      *err = "pkexec failed to run the installer (127) — is policykit-1 "
             "installed and a polkit agent active?";
    } else {
      *err = "installing the privilege helper failed (exit " +
             std::to_string(code) + ")";
    }
    return false;
  }
  if (!HelperInstalled()) {
    *err = "the helper did not land at " + std::string(kHelperInstallPath) +
           " after installation";
    return false;
  }
  HelperLog(HelperLogLine("bootstrap: helper installed system-wide"));
  return true;
}

// Spawns `pkexec aethone-tunnel-helper --serve <sock>` and connects.
// `stop_gen` is the async stop generation at bring-up entry — a disconnect
// during the Polkit dialog cancels the wait instead of hanging for minutes.
//
// LOCK DISCIPLINE (the deadlock lesson): the LONG waits (spawn → socket →
// connect, up to 180 s while the user stares at the password prompt) run
// WITHOUT g_helper_mutex — only the brief state updates take it. A single
// bring-up worker exists at a time (g_async_bringing), so the unlocked
// stretches are worker-owned; StopTunnel's teardown may race them and the
// worker treats every failed step as a clean abort.
bool StartHelper(int stop_gen, std::string* err) {
  {
    std::lock_guard<std::mutex> lock(g_helper_mutex);
    if (g_helper.sock >= 0) return true;  // already serving
  }

  // The socket lives in the user's runtime dir (0700, user-owned) — the
  // helper refuses root-owned socket dirs and checks SO_PEERCRED against
  // the directory's owner. Inside a Flatpak only the app-private runtime
  // subdir is writable AND host-visible at the same path — exactly where
  // the host-side helper (root) needs to bind the socket.
  const bool in_flatpak = InFlatpakSandbox();
  const char* xdg = getenv("XDG_RUNTIME_DIR");
  std::string dir;
  if (xdg && *xdg) {
    if (in_flatpak) {
      const char* app_id = getenv("FLATPAK_ID");
      dir = std::string(xdg) + "/app/" +
            (app_id != nullptr && *app_id != 0
                 ? app_id
                 : "com.chakcaad.Aethone") +
            "/aethone";
    } else {
      dir = std::string(xdg) + "/aethone";
    }
  } else {
    dir = "/tmp/aethone-helper-" + std::to_string(static_cast<long>(getuid()));
  }
  MkDirAll(dir);
  chmod(dir.c_str(), 0700);
  const std::string path = dir + "/tunnel-helper.sock";
  unlink(path.c_str());  // a stale socket from a crashed pair
  {
    std::lock_guard<std::mutex> lock(g_helper_mutex);
    g_helper.sockPath = path;
    g_helper.logPath = Paths().filesDir + "/logs/helper-log.txt";
  }

  // The helper's stderr → its own log file (created by US, appended by root
  // through the inherited descriptor — the app can read it back).
  // 2026-12-19 — the helper log is bounded: truncated at each helper start
  // past its 1 MiB budget, and never written while core-log capture is off.
  {
    struct stat hs {};
    if (stat(g_helper.logPath.c_str(), &hs) == 0 &&
        static_cast<int64_t>(hs.st_size) > aethone_log::kHelperLogMaxBytes) {
      FileRemove(g_helper.logPath);
    }
  }
  const int log_fd = open(
      g_capture_enabled.load() ? g_helper.logPath.c_str() : "/dev/null",
      O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  if (log_fd >= 0) {
    posix_spawn_file_actions_adddup2(&fa, log_fd, 1);
    posix_spawn_file_actions_adddup2(&fa, log_fd, 2);
  }
  char sock_arg[256];
  snprintf(sock_arg, sizeof(sock_arg), "%s", path.c_str());
  pid_t pid = -1;
  int rc = -1;
  if (in_flatpak) {
    // v1.0.1 — the Flatpak VPN bridge: pkexec and the companion helper
    // live on the HOST. flatpak-spawn --host (org.freedesktop.Flatpak is
    // granted by the manifest) runs the host's pkexec; the session vars
    // are forwarded explicitly, and the session-bus address is REBUILT as
    // the standard user bus (unix:path=$XDG_RUNTIME_DIR/bus — the same
    // socket on both sides of the sandbox) so the polkit prompt can be
    // driven by the desktop's authentication agent.
    std::vector<std::string> hold;
    hold.push_back("flatpak-spawn");
    hold.push_back("--host");
    hold.push_back("--forward-fd=1");
    hold.push_back("--forward-fd=2");
    if (xdg != nullptr && *xdg != 0) {
      hold.push_back("--env=XDG_RUNTIME_DIR=" + std::string(xdg));
      hold.push_back("--env=DBUS_SESSION_BUS_ADDRESS=unix:path=" +
                     std::string(xdg) + "/bus");
    }
    static const char* const kForward[] = {
        "DISPLAY", "WAYLAND_DISPLAY", "XDG_SESSION_TYPE",
        "XDG_CURRENT_DESKTOP", "DESKTOP_SESSION", "LANG", "XAUTHORITY"};
    for (const char* name : kForward) {
      const char* const v = getenv(name);
      if (v != nullptr && *v != 0) {
        hold.push_back(std::string("--env=") + name + "=" + v);
      }
    }
    hold.push_back("pkexec");
    hold.push_back(kHelperInstallPath);
    hold.push_back("--serve");
    hold.push_back(sock_arg);
    std::vector<char*> spawn_argv;
    spawn_argv.reserve(hold.size() + 1);
    for (const std::string& a : hold) {
      spawn_argv.push_back(const_cast<char*>(a.c_str()));
    }
    spawn_argv.push_back(nullptr);
    rc = posix_spawn(&pid, "/usr/bin/flatpak-spawn", &fa, nullptr,
                     spawn_argv.data(), environ);
  } else {
    const char* pkexec = access("/usr/bin/pkexec", X_OK) == 0
                             ? "/usr/bin/pkexec"
                             : "/bin/pkexec";
    char* const argv[] = {const_cast<char*>("pkexec"),
                          const_cast<char*>(kHelperInstallPath),
                          const_cast<char*>("--serve"), sock_arg, nullptr};
    rc = posix_spawn(&pid, pkexec, &fa, nullptr, argv, environ);
  }
  posix_spawn_file_actions_destroy(&fa);
  if (log_fd >= 0) close(log_fd);
  if (rc != 0) {
    *err = in_flatpak ? "spawning flatpak-spawn failed (is the "
                         "org.freedesktop.Flatpak grant present?)"
                      : "spawning the privilege helper failed";
    return false;
  }
  {
    std::lock_guard<std::mutex> lock(g_helper_mutex);
    g_helper.pid = pid;
  }

  // Wait for the socket (pkexec may sit on a password prompt for minutes —
  // the Dart walk's Linux tunnelUp budget covers it) and connect. NO lock:
  // a concurrent StopTunnel must stay responsive.
  const int kWaitMs = 180000;  // mirrors the Android permission budget
  bool appeared = false;
  for (int waited = 0; waited < kWaitMs; waited += 100) {
    struct stat st;
    if (stat(path.c_str(), &st) == 0) {
      appeared = true;
      break;
    }
    if (g_async_stop_gen.load() != stop_gen) {
      kill(pid, SIGTERM);  // cancel the dialog; the walk already ended
      *err = "cancelled while waiting for the privilege prompt";
      return false;
    }
    usleep(100 * 1000);
  }
  if (!appeared) {
    *err = "the privilege helper did not come up (did the polkit password "
           "prompt appear? is a polkit authentication agent running?)";
    kill(pid, SIGTERM);
    return false;
  }
  int sock = -1;
  for (int waited = 0; waited < 10000 && sock < 0; waited += 200) {
    sock = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (sock >= 0) {
      sockaddr_un sa;
      memset(&sa, 0, sizeof(sa));
      sa.sun_family = AF_UNIX;
      strncpy(sa.sun_path, path.c_str(), sizeof(sa.sun_path) - 1);
      if (connect(sock, reinterpret_cast<sockaddr*>(&sa), sizeof(sa)) != 0) {
        close(sock);
        sock = -1;
        usleep(200 * 1000);
      }
    }
  }
  if (sock < 0) {
    *err = "could not connect to the privilege helper";
    kill(pid, SIGTERM);
    return false;
  }
  {
    std::lock_guard<std::mutex> lock(g_helper_mutex);
    g_helper.sock = sock;
  }
  HelperLog(HelperLogLine("helper: connected (pkexec pid " +
                          std::to_string(static_cast<long>(pid)) + ")"));
  return true;
}

// One request → one reply line, optionally receiving an fd (SCM_RIGHTS).
bool HelperRequest(const char* cmd, std::string* reply, int* fd_out) {
  std::lock_guard<std::mutex> lock(g_helper_mutex);
  if (g_helper.sock < 0) {
    *reply = "ERR helper is not running";
    return false;
  }
  const std::string line = std::string(cmd) + "\n";
  if (write(g_helper.sock, line.data(), line.size()) !=
      static_cast<ssize_t>(line.size())) {
    *reply = "ERR writing to the helper failed";
    return false;
  }
  char buf[512];
  iovec iov{buf, sizeof(buf) - 1};
  char control[64];
  msghdr msg;
  memset(&msg, 0, sizeof(msg));
  msg.msg_iov = &iov;
  msg.msg_iovlen = 1;
  msg.msg_control = control;
  msg.msg_controllen = sizeof(control);
  const ssize_t n = recvmsg(g_helper.sock, &msg, 0);
  if (n <= 0) {
    *reply = "ERR the helper closed the connection";
    return false;
  }
  buf[n] = 0;
  *reply = buf;
  if (fd_out != nullptr) *fd_out = -1;
  for (cmsghdr* ch = CMSG_FIRSTHDR(&msg); ch != nullptr;
       ch = CMSG_NXTHDR(&msg, ch)) {
    if (ch->cmsg_level == SOL_SOCKET && ch->cmsg_type == SCM_RIGHTS &&
        ch->cmsg_len >= CMSG_LEN(sizeof(int))) {
      int got = -1;
      memcpy(&got, CMSG_DATA(ch), sizeof(int));
      if (fd_out != nullptr) {
        *fd_out = got;
      } else {
        close(got);
      }
    }
  }
  return reply->rfind("OK", 0) == 0;
}

// Tears the helper pair down: sends `down` (the helper reverts routes/rules/
// resolved on it OR on EOF), closes the socket and the adopted fd, and reaps
// the process from a detached thread. Idempotent; takes g_helper_mutex only
// for the brief state swap (never blocks: the long waits in StartHelper run
// unlocked — the deadlock lesson).
void StopHelperPair() {
  int sock = -1, tun_fd = -1;
  pid_t pid = -1;
  {
    std::lock_guard<std::mutex> lock(g_helper_mutex);
    sock = g_helper.sock;
    g_helper.sock = -1;
    tun_fd = g_helper.tun_fd;
    g_helper.tun_fd = -1;
    pid = g_helper.pid;
    g_helper.pid = -1;
  }
  if (sock >= 0) {
    // best-effort `down` (EOF triggers the same teardown in the helper)
    (void)!write(sock, "down\n", 5);
    shutdown(sock, SHUT_RDWR);
    close(sock);
  }
  if (tun_fd >= 0) {
    close(tun_fd);  // the interface dies with the last fd
  }
  if (pid > 0) {
    std::thread([pid] {
      for (int i = 0; i < 50; ++i) {
        if (waitpid(pid, nullptr, WNOHANG) == pid) return;
        usleep(100 * 1000);
      }
      kill(pid, SIGKILL);
      waitpid(pid, nullptr, 0);
    }).detach();
  }
}
#endif  // !_WIN32

// ---- the core log capture state ----
std::string g_log_dir;    // <filesDir>/logs
std::string g_log_path;   // .../core-log.txt
std::string g_log_prev;   // .../core-log.1.txt
std::mutex g_log_clear_mutex;
bool g_log_clear_requested = false;
bool g_log_installed = false;

std::string DirName(const std::string& path) {
  const size_t slash = path.find_last_of("/\\");
  if (slash == std::string::npos) return ".";
  if (slash == 0) return "/";
  return path.substr(0, slash);
}

bool PathExists(const std::string& p) {
#ifdef _WIN32
  // v4.39 — W entry point: the v4.36 GetFileAttributesA misread every
  // non-ASCII path (same class as the LoadLibrary 126).
  return GetFileAttributesW(Utf8ToWide(p).c_str()) != INVALID_FILE_ATTRIBUTES;
#else
  struct stat st {};
  return stat(p.c_str(), &st) == 0;
#endif
}

void MkDirAll(const std::string& path) {
  std::string cur;
  size_t i = 0;
  if (!path.empty() && (path[0] == '/' || path[0] == '\\')) {
    cur = path[0];
    i = 1;
  }
  while (i < path.size()) {
    const size_t next = path.find_first_of("/\\", i);
    const std::string seg =
        path.substr(i, next == std::string::npos ? std::string::npos : next - i);
    if (!seg.empty()) {
      if (cur.empty() && path[0] != '/' && path[0] != '\\') {
        cur = seg;  // relative / windows drive-relative
      } else {
        cur += (cur.empty() || cur.back() == '/' || cur.back() == '\\')
                   ? ""
                   : "/";
        cur += seg;
      }
      if (!PathExists(cur)) MKDIR(cur.c_str());
    }
    if (next == std::string::npos) break;
    i = next + 1;
  }
}

std::string ExePath() {
#ifdef _WIN32
  wchar_t buf[MAX_PATH];
  const DWORD n = GetModuleFileNameW(nullptr, buf, MAX_PATH);
  return n > 0 ? WideToUtf8(buf, n) : std::string("aethone.exe");
#else
  char buf[4096];
  const ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf) - 1);
  if (n <= 0) return std::string();
  buf[n] = 0;
  return std::string(buf, n);
#endif
}

std::string HomeDataDir() {
#ifdef _WIN32
  wchar_t roaming[MAX_PATH];
  if (SUCCEEDED(
          SHGetFolderPathW(nullptr, CSIDL_APPDATA, nullptr, 0, roaming))) {
    return WideToUtf8(roaming, wcslen(roaming)) + "\\aethone";
  }
  wchar_t buf[MAX_PATH];
  if (_wgetcwd(buf, MAX_PATH)) {
    return WideToUtf8(buf, wcslen(buf)) + "\\aethone";
  }
  return "aethone";
#else
  const char* xdg = getenv("XDG_DATA_HOME");
  if (xdg && *xdg) return std::string(xdg) + "/aethone";
  const char* home = getenv("HOME");
  if (home && *home) return std::string(home) + "/.local/share/aethone";
  char buf[4096];
  if (GETCWD(buf, sizeof(buf))) return std::string(buf) + "/aethone";
  return "aethone";
#endif
}

#ifdef _WIN32
// The Cloudflare WARP pools aether itself scans (aether/src/prober.rs at the
// frozen pin, MASQUE_CIDRS_V4 + MASQUE_DOH + the API fronts from consts.rs).
// Windows only: excluded from the tunnel so the WARP-leg dials keep the
// physical path (the `-only` families are refused earlier, on the Dart side).
const char* kWarpExcludeWindows[] = {
    "1.1.1.1/32",        "1.0.0.1/32",        "162.159.36.0/24",
    "162.159.46.0/24",   "162.159.137.0/24",  "162.159.192.0/24",
    "162.159.193.0/24",  "162.159.195.0/24",  "162.159.196.0/24",
    "162.159.197.0/24",  "162.159.198.0/24",  "162.159.199.0/24",
    "162.159.204.0/24",  "172.65.251.0/24",   "188.114.96.0/24",
    "188.114.97.0/24",   "188.114.98.0/24",   "188.114.99.0/24",
    "104.18.0.0/24",     "104.24.4.0/24",
};
#endif  // _WIN32

#ifdef _WIN32
// r32 — the routing area on Windows (item 13). Dart hands the composed
// routes text (the country profile + the user's own [direct] list) over
// with startVpn / setDirectRoutes; its IPv4 CIDRs are EXCLUDED from the TUN
// (Windows has no per-process route: the core's own direct dials to those
// ranges must take the physical path instead of looping back into the TUN
// — and every other app's traffic to them goes direct too, the Android
// semantics of a [direct] range), and its domain suffixes stay DIRECT in
// the PAC / the manual bypass list.
std::mutex g_direct_mutex;
std::vector<std::string> g_direct_cidrs;
// Windows parity — the full routes text, kept for the routing policy.
std::mutex g_routes_text_mutex;
std::string g_routes_text;
// Round 32 routing (Iran profile): zeptun at the pin (08a1ab05) keeps at
// most 32 excludes in its fixed list (config.zig max_prefixes) and its
// Windows route code installs ONLY that list (route/windows.zig applyRoutes
// walks cfg.route.exclude; the overflow lands in exclude_extra, which only
// the Linux backend reads). The old 4096 cap therefore installed the WARP
// pool + the first 12 Iranian /24s and silently dropped ~1960 ranges. The
// slots left after the WARP pool now go to the private ranges and the
// WIDEST [direct] ranges (SelectTunExcludes); every other [direct] target
// of a proxied app is dialled by the front over the physical uplink.
const size_t kZeptunExcludeSlots = 32;
size_t DirectExcludeBudget() {
  const size_t warp = sizeof(kWarpExcludeWindows) / sizeof(kWarpExcludeWindows[0]);
  return warp >= kZeptunExcludeSlots ? 0 : kZeptunExcludeSlots - warp;
}
#endif  // _WIN32

#ifdef _WIN32
// r31 — a TOML basic string (double-quoted, backslash and quote escaped):
// the Windows paths carry backslashes and may carry quotes or non-ASCII.
std::string TomlString(const std::string& raw) {
  std::string out = "\"";
  for (const char c : raw) {
    if (c == '\\' || c == '"') out += '\\';
    out += c;
  }
  out += "\"";
  return out;
}
#endif  // _WIN32

std::string BuildZeptunToml(int port, bool tcpOnly, bool socksStrict) {
  std::string doc;
  doc.reserve(900);
  doc += "preset = \"desktop\"\n";
  doc += "\n[tun]\n";
  doc += "name = \"aethone0\"\n";
  doc += "address = [\"172.19.0.1/30\"]\n";
#ifdef _WIN32
  doc += "guid = \"{6B9C1A4E-8F2D-4C37-9E61-2D0A5F3B7E88}\"\n";
#endif
  doc += "\n[handler]\n";
  doc += "kind = \"socks5\"\n";
  doc += "\n[handler.socks5]\n";
  doc += "server = \"127.0.0.1:";
  doc += std::to_string(port);
  doc += "\"\n";
  // v4.31b (the masquerading-TOML lesson): the VALUE is the document schema's
  // bool `false`, never the enum tag string "disabled". Only emitted for
  // TCP-only modes, exactly like the Kotlin builder.
  if (tcpOnly) doc += "udp = false\n";
  // v4.38 — the psiphon tunnel data-path fix (the round-13 addendum defect,
  // every version: proxy worked, tunnel showed Connected with no data).
  // The psiphon family's SOCKS target is psiphon-tunnel-core's goptlib
  // server; its socksFlushReadBuffer (psiphon/common/goptlib/socks.go)
  // rejects ANY byte buffered after a SOCKS message. zeptun's defaults
  // pipeline the handshake (greeting+request in one write — and pooled
  // connections always) and attach optimistic data, so every TCP flow of
  // the psiphon tunnel died at the handshake while the sequential probe
  // passed. Strict mode = a fully sequential SOCKS5 client (same keys as
  // the Kotlin + Dart builders; byte-level proof:
  // scripts/psiphon_socks_pipeline_check.py).
  if (socksStrict) {
    doc += "pipeline = false\n";
    doc += "optimistic_data = false\n";
  }
  doc += "\n[dns]\n";
  doc += "fake_ip = true\n";
#ifdef _WIN32
  // r31 — the browser fix, DNS half (owner: Aether tunnel up, Telegram
  // works, browsers get nothing). zeptun puts the fake-ip resolver on the
  // adapter, but Windows' multi-homed resolver ALSO asks the physical
  // adapter's (on-link, never tunneled) DNS server and takes whichever
  // answers first — poisoned answers for blocked names won. hijack = true
  // answers EVERY port-53 query that enters the TUN from the fake-ip table,
  // and with strict (below) zeptun's WFP sublayer blocks port 53 on every
  // other interface (aethone.exe itself stays permitted).
  doc += "hijack = true\n";
#endif
  doc += "\n[route]\n";
  doc += "auto_route = true\n";
#ifdef _WIN32
  // r31 — strict route: zeptun's WFP filters (dynamic session — they die
  // with the process) permit aethone.exe and the two child cores, permit
  // the TUN, block port-53 leaks (hijack above) and, because the TUN has no
  // IPv6 address, block IPv6 connects that would bypass the IPv4-only TUN
  // (the IPv6 leak; apps fall back to IPv4 at once).
  doc += "strict = true\n";
  {
    const DesktopPaths& p = Paths();
    // r32 Lantern — lantern.exe dials its own servers (pinned to the
    // physical interface, lanternsidecar --bypass-physical), so the strict
    // filters must permit it like the two child cores.
    doc += "allow_app = [" + TomlString(p.psiphonBin) + ", " +
           TomlString(p.lyrebirdBin) + ", " + TomlString(p.lanternBin) +
           "]\n";
    // TGP VPN isolation (2026-12-26) — the Telegram Proxy dials pinned to
    // the physical NIC, and its CF-fallback resolver asks the physical
    // adapter's DNS on UDP/TCP 53. The strict filters' port-53 block (and
    // the IPv6 block) hit that pinned DNS: with the VPN on the CF fallback
    // had DoH only, which Iran blocks too — total loss in TUN mode. It is
    // NOT an allow_app: that is a HARD permit (CLEAR_ACTION_RIGHT) in a
    // sublayer of weight 0xFFFF, above the TGP quota block's 0xFFFE, so the
    // quota block would silently lose. soft_allow_app (AETHONE patch
    // scripts/zeptun-windows-soft-permit.patch) is a SOFT permit of exactly
    // this image: it passes zeptun's own blocks and nothing else, so the
    // quota block (a hard block in its own sublayer) still wins
    // (tgproxy::TgpWfpPermits, telegram_proxy_text_test). Present whenever
    // the binary is bundled, enabled or not: the subsystem can be enabled
    // while the tunnel is up (zeptun installs its filters once per session),
    // and the image only runs while enabled.
    const DWORD tgpAttr = GetFileAttributesW(Utf8ToWide(p.tgProxyBin).c_str());
    if (!p.tgProxyBin.empty() && tgpAttr != INVALID_FILE_ATTRIBUTES &&
        (tgpAttr & FILE_ATTRIBUTE_DIRECTORY) == 0) {
      doc += "soft_allow_app = [" + TomlString(p.tgProxyBin) + "]\n";
    }
  }
  doc += "exclude = [";
  for (size_t i = 0; i < sizeof(kWarpExcludeWindows) / sizeof(kWarpExcludeWindows[0]);
       ++i) {
    if (i) doc += ", ";
    doc += "\"";
    doc += kWarpExcludeWindows[i];
    doc += "\"";
  }
  {
    std::lock_guard<std::mutex> lock(g_direct_mutex);
    size_t n = 0;
    for (const std::string& cidr : g_direct_cidrs) {
      if (n++ >= DirectExcludeBudget()) break;
      doc += ", \"" + cidr + "\"";
    }
  }
  doc += "]\n";
#else
  doc += "exclude_uid = [\"";
  doc += std::to_string(static_cast<int>(getuid()));
  doc += "\"]\n";
#endif
  return doc;
}

#ifndef _WIN32
// v4.37 — the HELPER-mode TOML: the privileged bring-up (TUN + address +
// MTU + policy routes/rules + the resolved DNS delegation) was ALREADY done
// by aethone-tunnel-helper, which handed us the open TUN fd. zeptun adopts
// it in .fd mode (the Android VpnService model: raw IP packets, one queue,
// no vnet header) and runs the UNPRIVILEGED data plane only. The route
// section is intentionally absent — RouteConfig.auto_route defaults to false
// and the rules live in the helper's table 2022 (config keys per the frozen
// pin: tun.fd sets device.kind = .fd, tun.configure skips the link setup).
std::string BuildZeptunTomlFd(int port, bool tcpOnly, int fd, bool socksStrict) {
  std::string doc;
  doc.reserve(300);
  doc += "preset = \"desktop\"\n";
  doc += "\n[tun]\n";
  doc += "fd = ";
  doc += std::to_string(fd);
  doc += "\n";
  doc += "configure = false\n";
  doc += "\n[handler]\n";
  doc += "kind = \"socks5\"\n";
  doc += "\n[handler.socks5]\n";
  doc += "server = \"127.0.0.1:";
  doc += std::to_string(port);
  doc += "\"\n";
  if (tcpOnly) doc += "udp = false\n";
  // v4.38 — the psiphon strict-socks keys, identical to BuildZeptunToml
  // (the helper path serves the same psiphon family; see the comment there).
  if (socksStrict) {
    doc += "pipeline = false\n";
    doc += "optimistic_data = false\n";
  }
  doc += "\n[dns]\n";
  doc += "fake_ip = true\n";
  return doc;
}
#endif  // !_WIN32

// The reader thread of the capture (single writer — the Kotlin discipline).
// The pipe is drained for the life of the process whatever the switch says
// (a full pipe would block every core write); lines reach the disk only
// with capture ON, redacted, rotated at 1 MiB with one previous rotation.
void LogReaderLoop(int read_fd) {
  const std::string current = g_log_path;
  const std::string prev = g_log_prev;
  FILE* out = nullptr;
  int64_t written = 0;
  auto close_out = [&]() {
    if (out) fclose(out);
    out = nullptr;
  };
  auto open_out = [&]() {
    close_out();
    int64_t len = 0;
    FILE* probe = FileOpen(current, "rb");
    if (probe) {
#ifdef _WIN32
      _fseeki64(probe, 0, SEEK_END);
      len = _ftelli64(probe);
#else
      fseeko(probe, 0, SEEK_END);
      len = ftello(probe);
#endif
      fclose(probe);
    }
    if (len >= aethone_log::kFileMaxBytes) {
      FileRemove(prev);
      FileRename(current, prev);  // rotate: keep ONE generation
      len = 0;
    }
    out = FileOpen(current, "ab");
    written = len;
    if (out && len == 0) {
      // The session header (restored: the pre-switch capture wrote it at
      // install; it now opens each fresh file, i.e. once capture is ON).
      char stamp[40];
      const time_t now = time(nullptr);
      struct tm tmv {};
#ifdef _WIN32
      localtime_s(&tmv, &now);
#else
      localtime_r(&now, &tmv);
#endif
      strftime(stamp, sizeof(stamp), "%Y-%m-%d %H:%M:%S", &tmv);
      const int h = fprintf(out, "\n=== AETHONE session %s ===\n", stamp);
      if (h > 0) written += h;
      fflush(out);
    }
  };
  // Capture ON at start: the file (and its header) exists at once, as
  // before the switch, even before the first core line.
  if (g_capture_enabled.load()) open_out();
  std::string pending;
  auto line = [&]() {
    if (aethone_log::IsEgressLine(pending)) {
      std::string l = pending;
      while (!l.empty() && (l.back() == '\n' || l.back() == '\r')) l.pop_back();
      std::lock_guard<std::mutex> lock(g_egress_mutex);
      g_egress_line = l;
    }
    {
      std::lock_guard<std::mutex> lock(g_log_clear_mutex);
      if (g_log_clear_requested) {
        g_log_clear_requested = false;
        close_out();
      }
    }
    if (!g_capture_enabled.load()) {
      close_out();
      pending.clear();
      return;
    }
    if (!out || written >= aethone_log::kFileMaxBytes) open_out();
    if (out) {
      const std::string r = aethone_log::Redact(pending);
      const size_t w = fwrite(r.data(), 1, r.size(), out);
      if (w != r.size()) {
        close_out();  // full disk etc.: drop, keep draining
      } else {
        written += static_cast<int64_t>(w);
      }
    }
    pending.clear();
  };
  char buf[64 * 1024];
  for (;;) {
    const auto n =
#ifdef _WIN32
        _read(read_fd, buf, sizeof(buf));
#else
        read(read_fd, buf, sizeof(buf));
#endif
    if (n <= 0) break;
    for (int i = 0; i < static_cast<int>(n); ++i) {
      pending.push_back(buf[i]);
      if (buf[i] == '\n') line();
    }
    if (pending.size() > 16 * 1024) line();
    if (out) fflush(out);
  }
  close_out();
}

std::string SideLogDir() {
#ifdef _WIN32
  return Paths().filesDir + "\\lantern\\logs";
#else
  return Paths().filesDir + "/lantern/logs";
#endif
}

// Deletes regular files directly in [dir] older than [maxAgeSec], then the
// oldest until the total is <= [maxBytes]. Never recurses, never touches
// anything outside [dir].
void SweepDir(const std::string& dir, int64_t maxBytes, int64_t maxAgeSec) {
  struct Entry {
    std::string path;
    int64_t size;
    int64_t mtime;
  };
  std::vector<Entry> files;
  const int64_t now = static_cast<int64_t>(time(nullptr));
#ifdef _WIN32
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW(Utf8ToWide(dir + "\\*").c_str(), &fd);
  if (h == INVALID_HANDLE_VALUE) return;
  do {
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
    const int len = WideCharToMultiByte(CP_UTF8, 0, fd.cFileName, -1, nullptr,
                                        0, nullptr, nullptr);
    std::string name(len > 0 ? static_cast<size_t>(len - 1) : 0, '\0');
    if (len > 1) {
      WideCharToMultiByte(CP_UTF8, 0, fd.cFileName, -1, &name[0], len,
                          nullptr, nullptr);
    }
    ULARGE_INTEGER t;
    t.LowPart = fd.ftLastWriteTime.dwLowDateTime;
    t.HighPart = fd.ftLastWriteTime.dwHighDateTime;
    const int64_t mtime =
        static_cast<int64_t>(t.QuadPart / 10000000ULL) - 11644473600LL;
    const int64_t size = (static_cast<int64_t>(fd.nFileSizeHigh) << 32) |
                         static_cast<int64_t>(fd.nFileSizeLow);
    files.push_back({dir + "\\" + name, size, mtime});
  } while (FindNextFileW(h, &fd));
  FindClose(h);
#else
  DIR* d = opendir(dir.c_str());
  if (!d) return;
  while (struct dirent* e = readdir(d)) {
    const std::string path = dir + "/" + e->d_name;
    struct stat st {};
    if (stat(path.c_str(), &st) != 0 || !S_ISREG(st.st_mode)) continue;
    files.push_back({path, static_cast<int64_t>(st.st_size),
                     static_cast<int64_t>(st.st_mtime)});
  }
  closedir(d);
#endif
  std::vector<Entry> live;
  for (const Entry& f : files) {
    if (now - f.mtime > maxAgeSec) {
      FileRemove(f.path);
    } else {
      live.push_back(f);
    }
  }
  std::sort(live.begin(), live.end(),
            [](const Entry& a, const Entry& b) { return a.mtime < b.mtime; });
  int64_t total = 0;
  for (const Entry& f : live) total += f.size;
  for (const Entry& f : live) {
    if (total <= maxBytes) break;
    FileRemove(f.path);
    total -= f.size;
  }
}

}  // namespace

// ------------------------------------------------------------------ paths --
const DesktopPaths& Paths() {
  static DesktopPaths cached;
  static std::once_flag once;
  std::call_once(once, [] {
    const std::string exe = ExePath();
    cached.exeDir = DirName(exe);
    cached.filesDir = HomeDataDir();
    MkDirAll(cached.filesDir);
#ifdef _WIN32
    // Everything lives beside the executable; the DLL search order finds it.
    cached.aetherLib = cached.exeDir + "\\aether.dll";
    cached.zeptunLib = cached.exeDir + "\\zeptun.dll";
    cached.lyrebirdBin = cached.exeDir + "\\lyrebird.exe";
    cached.psiphonBin = cached.exeDir + "\\psiphon.exe";
    cached.lanternBin = cached.exeDir + "\\lantern.exe";
    // «Tor over WARP» — the official C Tor runs as a separate process over
    // the WARP leg's SOCKS listener (lib/connection/tor_exe.dart).
    cached.torBin = cached.exeDir + "\\tor.exe";
    // Telegram Proxy (TGP) — the PyInstaller onedir sidecar in its own
    // subfolder (docs/windows-telegram-proxy.md).
    cached.tgProxyBin = cached.exeDir + "\\tgproxy\\aethone-tgproxy.exe";
    // The privilege helper is a Linux concept (Polkit); Windows keeps its
    // own requireAdministrator manifest model — both stay empty here.
#else
    // Flutter's linux bundle convention: shared libraries under lib/.
    // The executable's INSTALL_RPATH is $ORIGIN/lib (linux/CMakeLists.txt).
    cached.aetherLib = cached.exeDir + "/lib/libaether.so";
    cached.zeptunLib = cached.exeDir + "/lib/libzeptun.so";
    cached.lyrebirdBin = cached.exeDir + "/lyrebird";
    cached.psiphonBin = cached.exeDir + "/psiphon";
    cached.lanternBin = cached.exeDir + "/lantern";  // not shipped on Linux
    // v4.37 — the bundled privilege helper + its Polkit action, shipped in
    // the bundle root by linux/CMakeLists.txt (installed system-wide on the
    // first tunnel connect; see EnsureHelperInstalled).
    cached.helperBin = cached.exeDir + "/aethone-tunnel-helper";
    cached.helperPolicy =
        cached.exeDir + "/com.chakcaad.aethone.tunnel-helper.policy";
#endif
  });
  return cached;
}

std::string PreloadAetherLibrary() {
#ifndef _WIN32
  const std::string& path = Paths().aetherLib;
  if (!PathExists(path)) {
    return std::string("libaether.so missing from the bundle (") + path + ")";
  }
  if (dlopen(path.c_str(), RTLD_NOW | RTLD_GLOBAL) == nullptr) {
    const char* why = dlerror();
    return std::string("dlopen ") + path + " failed: " + (why ? why : "?");
  }
  return "";
#else
  // Windows: LoadLibrary searches the application directory first — the
  // Dart side's DynamicLibrary.open('aether.dll') finds it natively. Nothing
  // to preload; existence is checked (the file must ship in the bundle).
  if (!PathExists(Paths().aetherLib)) {
    return std::string("aether.dll missing from the bundle (") +
           Paths().aetherLib + ")";
  }
  return "";
#endif
}

std::string LoadZeptunLibrary() {
  std::call_once(g_zeptun_once, LoadZeptunOnce);
  return g_zeptun_error;
}

bool ZeptunLibraryLoaded() {
  std::call_once(g_zeptun_once, LoadZeptunOnce);
  return g_zeptun.handle != nullptr;
}

// -------------------------------------------------------------- core log --
void InstallCoreLogCapture() {
  if (g_log_installed) return;
  const DesktopPaths& p = Paths();
  g_log_dir = p.filesDir + "/logs";
  MkDirAll(g_log_dir);
  g_log_path = g_log_dir + "/core-log.txt";
  g_log_prev = g_log_dir + "/core-log.1.txt";
  // v4.34 decree: every process starts with an EMPTY capture (a force-killed
  // session leaves no residue either).
  FileRemove(g_log_path);
  FileRemove(g_log_prev);
  // 2026-12-19 — the capture switch (default OFF) and the bounded side logs.
  g_marker_path = g_log_dir + "/.capture-on";
  g_capture_enabled.store(PathExists(g_marker_path));
  SweepDir(SideLogDir(),
           g_capture_enabled.load() ? aethone_log::kSideLogMaxBytes : 0,
           aethone_log::kMaxAgeSeconds);
#ifndef _WIN32
  {
    const std::string helperLog = g_log_dir + "/helper-log.txt";
    struct stat hs {};
    if (stat(helperLog.c_str(), &hs) == 0 &&
        (!g_capture_enabled.load() ||
         static_cast<int64_t>(hs.st_size) > aethone_log::kHelperLogMaxBytes)) {
      FileRemove(helperLog);
    }
  }
#endif

#ifdef _WIN32
  int fds[2];
  if (_pipe(fds, 64 * 1024, _O_BINARY) != 0) return;
  const int read_fd = fds[0];
  const int write_fd = fds[1];
#else
  int fds[2];
  if (pipe(fds) != 0) return;
  const int read_fd = fds[0];
  const int write_fd = fds[1];
#endif
  std::thread(LogReaderLoop, read_fd).detach();
  // Redirect the process stdout+stderr onto the pipe. The embedded Rust core
  // (aether) writes its env_logger output to fd 2 — the whole point of the
  // capture (the Kotlin layer does the same with Os.dup2).
#ifdef _WIN32
  _dup2(write_fd, 1);
  _dup2(write_fd, 2);
  _close(write_fd);  // the reader keeps fds[0]; the write end lives as 1 & 2
  // r32 (Tor round) — the Win32 standard handles too. The UCRT's _dup2 only
  // calls SetStdHandle for fds 0-2 in a CONSOLE app
  // (__acrt_lowio_set_os_handle checks _query_app_type()); aethone.exe is a
  // /SUBSYSTEM:WINDOWS app, so STD_ERROR_HANDLE stayed NULL. The embedded
  // aether core is Rust: its env_logger and arti's tracing write through
  // std::io::stderr → GetStdHandle(STD_ERROR_HANDLE), which a NULL handle
  // turns into a silent sink (and aether.dll links its own static CRT, so
  // the runner's fd table is not even visible to it). Every core and Tor
  // line ("[*] tor …: …", the bootstrap percentages, the core's own exit
  // reason) was therefore thrown away on Windows, while Android's
  // Os.dup2 capture shows them — the in-app core log carried only the
  // runner's and zeptun's lines, which is why a Windows Tor failure left
  // no evidence. Pointing the Win32 handles at the same pipe fixes that;
  // child processes started with inherited stdio (arti's lyrebird PT)
  // land in the same capture, as on Android.
  {
    const intptr_t out_h = _get_osfhandle(1);
    const intptr_t err_h = _get_osfhandle(2);
    if (out_h != -1) ::SetStdHandle(STD_OUTPUT_HANDLE, reinterpret_cast<HANDLE>(out_h));
    if (err_h != -1) ::SetStdHandle(STD_ERROR_HANDLE, reinterpret_cast<HANDLE>(err_h));
  }
#else
  dup2(write_fd, 1);
  dup2(write_fd, 2);
  close(write_fd);
#endif
  g_log_installed = true;
}

std::string ReadCoreLogTail(int tailBytes, int64_t* totalBytesOut) {
  int64_t& total = *totalBytesOut;
  total = 0;
  if (tailBytes < 1024) tailBytes = 1024;
  if (tailBytes > 1024 * 1024) tailBytes = 1024 * 1024;

  int64_t currentLen = 0, prevLen = 0;
  {
    FILE* f = FileOpen(g_log_path, "rb");
    if (f) {
#ifdef _WIN32
      _fseeki64(f, 0, SEEK_END);
      currentLen = _ftelli64(f);
#else
      fseeko(f, 0, SEEK_END);
      currentLen = ftello(f);
#endif
      fclose(f);
    }
    f = FileOpen(g_log_prev, "rb");
    if (f) {
#ifdef _WIN32
      _fseeki64(f, 0, SEEK_END);
      prevLen = _ftelli64(f);
#else
      fseeko(f, 0, SEEK_END);
      prevLen = ftello(f);
#endif
      fclose(f);
    }
  }
  total = currentLen + prevLen;

  const int64_t tail = tailBytes;
  int64_t fromPrev = tail - currentLen;
  if (fromPrev < 0) fromPrev = 0;
  if (fromPrev > prevLen) fromPrev = prevLen;
  std::string out;
  out.reserve(static_cast<size_t>(tail));
  if (fromPrev > 0) {
    // r31 — FileOpen (the W entry point on Windows): the plain fopen here
    // missed the previous rotation under a non-ASCII profile path.
    FILE* f = FileOpen(g_log_prev, "rb");
    if (f) {
#ifdef _WIN32
      _fseeki64(f, prevLen - fromPrev, SEEK_SET);
#else
      fseeko(f, prevLen - fromPrev, SEEK_SET);
#endif
      std::string chunk(static_cast<size_t>(fromPrev), '\0');
      const size_t got = fread(&chunk[0], 1, chunk.size(), f);
      out.append(chunk, 0, got);
      fclose(f);
    }
  }
  FILE* f = FileOpen(g_log_path, "rb");
  if (f) {
    const int64_t currentFrom = currentLen - (tail - fromPrev);
#ifdef _WIN32
    _fseeki64(f, currentFrom < 0 ? 0 : currentFrom, SEEK_SET);
#else
    fseeko(f, currentFrom < 0 ? 0 : currentFrom, SEEK_SET);
#endif
    std::string chunk(static_cast<size_t>(
                          currentLen - (currentFrom < 0 ? 0 : currentFrom)),
                      '\0');
    const size_t got = fread(&chunk[0], 1, chunk.size(), f);
    out.append(chunk, 0, got);
    fclose(f);
  }
  return out;
}

void ClearCoreLog() {
  std::lock_guard<std::mutex> lock(g_log_clear_mutex);
  g_log_clear_requested = true;
  FileRemove(g_log_path);
  FileRemove(g_log_prev);
}

bool SetCoreLogCapture(bool enabled) {
  if (g_marker_path.empty()) {
    g_marker_path = Paths().filesDir + "/logs/.capture-on";
  }
  if (enabled) {
    MkDirAll(DirName(g_marker_path));
    FILE* m = FileOpen(g_marker_path, "ab");
    if (m) fclose(m);
  } else {
    FileRemove(g_marker_path);
    ClearCoreLog();
    SweepDir(SideLogDir(), 0, aethone_log::kMaxAgeSeconds);
  }
  g_capture_enabled.store(enabled);
  return enabled;
}

bool CoreLogCaptureEnabled() { return g_capture_enabled.load(); }

std::string CoreLogEgressLine() {
  std::lock_guard<std::mutex> lock(g_egress_mutex);
  return g_egress_line;
}

// ------------------------------------------------------------- core job --
void SetCoreJob(int64_t job) {
  std::lock_guard<std::mutex> lock(g_core_job_mutex);
  g_core_job = job;
}
int64_t GetCoreJob() {
  std::lock_guard<std::mutex> lock(g_core_job_mutex);
  return g_core_job;
}
void ClearCoreJob() {
  std::lock_guard<std::mutex> lock(g_core_job_mutex);
  g_core_job = 0;
}

// ---------------------------------------------------------------- tunnel --
namespace {

// The shared zeptun bring-up: TOML in, engine up (or the honest error).
TunnelStartResult BringUpZeptun(const std::string& toml,
                                bool routed = false) {
  TunnelStartResult res{TunnelStartKind::kError, ""};
  const std::string load_err = LoadZeptunLibrary();
  if (!load_err.empty()) {
    res.reason = "zeptun-library-missing: " + load_err;
    return res;
  }
  Zeptun* engine = nullptr;
  const int rc = g_zeptun.create_from_toml(toml.c_str(), toml.size(), &engine);
  if (rc != ZEPTUN_OK || engine == nullptr) {
    res.reason = std::string("zeptun-start-failed:rc=") + std::to_string(rc) +
                 " (" + (g_zeptun.strerror_ ? g_zeptun.strerror_(rc) : "?") +
                 ")";
    // v4.40 — quote the tunnel library's own failure line (the wintun
    // error code) into the reason: "rc=-5 (device error)" alone never told
    // the owner WHAT failed; with the log bridge the exact Windows error
    // (adapter creation, driver install, …) reaches the failure screen.
    const std::string detail = LastZeptunFailureLine();
    if (!detail.empty()) res.reason += " [" + detail + "]";
    return res;
  }
#ifdef _WIN32
  // Windows parity — the routing engine joins BEFORE the first packet.
  if (routed) {
    const std::string route_err = InstallTunnelRouting(engine);
    if (!route_err.empty()) {
      fprintf(stderr, "routing: TUN NOT routed (%s) — default route only\n",
              route_err.c_str());
    }
  }
#else
  (void)routed;
#endif
  const int rc2 = g_zeptun.start(engine);
  if (rc2 != ZEPTUN_OK) {
    g_zeptun.destroy(engine);
    res.reason = std::string("zeptun-start-failed:rc=") + std::to_string(rc2) +
                 " (" + (g_zeptun.strerror_ ? g_zeptun.strerror_(rc2) : "?") +
                 ")";
    const std::string detail2 = LastZeptunFailureLine();
    if (!detail2.empty()) res.reason += " [" + detail2 + "]";
    return res;
  }
  g_tunnel.engine = engine;
  g_tunnel.up = true;
  res.kind = TunnelStartKind::kOk;
  return res;
}

}  // namespace

#ifdef _WIN32
// ---- Kill Switch stage 2 (option D) — the guard follows the TUN session ----
// guard_lifecycle.h decides; this block only executes its steps against
// windows_guard (one DYNAMIC WFP session: it dies with aethone.exe, so it
// can never outlive the app). Lock order: g_tunnel_mutex, then g_guard_mutex.
namespace {

std::mutex g_guard_mutex;
guardlife::Lifecycle g_guard_life;
std::atomic<bool> g_tgp_enabled{false};  // TGP: the subsystem is enabled
std::vector<std::string> g_guard_cores;
bool g_guard_cores_declared = false;
bool g_kill_switch_stored = false;

bool FileExistsUtf8(const std::string& path) {
  if (path.empty()) return false;
  const DWORD a = GetFileAttributesW(Utf8ToWide(path).c_str());
  return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

// The guard config of the session about to start (caller holds g_guard_mutex).
guardlife::ConfigResult GuardConfigLocked() {
  const DesktopPaths& p = Paths();
  guardlife::ConfigInputs in;
  in.exePath = ExePath();
  in.bundled["psiphon"] = {p.psiphonBin, FileExistsUtf8(p.psiphonBin)};
  in.bundled["lyrebird"] = {p.lyrebirdBin, FileExistsUtf8(p.lyrebirdBin)};
  in.bundled["lantern"] = {p.lanternBin, FileExistsUtf8(p.lanternBin)};
  in.bundled["tor"] = {p.torBin, FileExistsUtf8(p.torBin)};
  // TGP: the fixed own-image "telegram-proxy" — the exact bundled path,
  // resolved here (never from Dart), only while the subsystem is enabled
  in.bundled[guardlife::kTelegramProxyCore] = {p.tgProxyBin, FileExistsUtf8(p.tgProxyBin)};
  in.telegramProxy = g_tgp_enabled.load();
  in.coresDeclared = g_guard_cores_declared;
  in.cores = g_guard_cores;
  {
    std::lock_guard<std::mutex> lock(g_routes_text_mutex);
    in.routesText = g_routes_text;
  }
  in.directBudget = DirectExcludeBudget();
  in.allowLan = false;  // "Allow local network": not offered yet (default OFF)
  return guardlife::BuildConfig(in);
}

// Executes one lifecycle step (caller holds g_guard_mutex). false = the
// step failed (*err says why); the lifecycle already recorded the outcome.
bool RunGuardStep(guardlife::Step step, std::string* err) {
  using guardlife::Step;
  std::string e;
  bool ok = true;
  switch (step) {
    case Step::kNone:
    case Step::kKeep:
      return true;
    case Step::kArm:
      // The relay serves only aethone.exe's own clients while guarded, so
      // no other program can escape through its loopback port.
      winnet::SetRelayOwnProcessOnly(true);
      ok = winguard::Arm(g_guard_life.pending(), &e);
      if (!ok) winnet::SetRelayOwnProcessOnly(false);
      g_guard_life.ArmResult(step, ok, e);
      break;
    case Step::kReconfigure:
      ok = winguard::Reconfigure(g_guard_life.pending(), &e);
      g_guard_life.ArmResult(step, ok, e);
      break;
    case Step::kSetTunZero:
      ok = winguard::SetTun(0, &e);
      break;
    case Step::kRelease:
      winguard::Release();  // dynamic session closed: BFE deletes everything
      winnet::SetRelayOwnProcessOnly(false);
      g_guard_life.Released();
      break;
  }
  fprintf(stderr, "guard: %s %s%s\n", guardlife::StepName(step),
          ok ? "ok" : "FAILED: ", ok ? "" : e.c_str());
  if (!ok && err) *err = e;
  return ok;
}

// Before zeptun / any core starts (caller holds g_tunnel_mutex). false =
// the connection is refused with *err: nothing starts, nothing is claimed.
bool GuardBeforeStart(std::string* err) {
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  const guardlife::ConfigResult cfg = GuardConfigLocked();
  if (!cfg.error.empty()) {
    if (!g_guard_life.killSwitch()) return true;  // no guard wanted
    *err = cfg.error;
    g_guard_life.ArmResult(guardlife::Step::kArm, false, cfg.error);
    fprintf(stderr, "guard: config refused: %s — connection refused\n", cfg.error.c_str());
    return false;
  }
  // A live TUN (re-entry / restart of the same session) keeps its permit.
  const uint64_t live = g_tunnel.up ? winnet::TunAdapterLuid() : 0;
  const guardlife::Step step = g_guard_life.BeforeStart(cfg.config, live);
  return RunGuardStep(step, err);
}

// zeptun is up (caller holds g_tunnel_mutex): install the TUN permit.
bool GuardAfterTunUp(std::string* err) {
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  if (!g_guard_life.NeedsTunPermit()) return true;
  const uint64_t luid = winnet::TunAdapterLuid();
  std::string e = luid == 0 ? std::string("the Wintun adapter was not found") : std::string();
  const bool ok = luid != 0 && winguard::SetTun(luid, &e);
  g_guard_life.TunResult(ok, luid, e);
  fprintf(stderr, "guard: TUN permit %s%s\n", ok ? "installed" : "FAILED: ", ok ? "" : e.c_str());
  if (!ok) *err = e;
  return ok;
}

void GuardStartFailed() {
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  RunGuardStep(g_guard_life.StartFailedAfterArm(), nullptr);
}

void GuardOnStop(const std::string& reason) {
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  const guardlife::StopKind kind = guardlife::ParseStopKind(reason);
  const guardlife::Step step = g_guard_life.OnStop(kind);
  if (step != guardlife::Step::kNone) {
    fprintf(stderr, "guard: stop (%s) -> %s\n", guardlife::StopKindWire(kind),
            guardlife::StepName(step));
  }
  RunGuardStep(step, nullptr);
}

}  // namespace
#endif  // _WIN32

TunnelStartResult StartTunnel(int port, int session, bool tcpOnly,
                               bool socksStrict) {
  std::lock_guard<std::mutex> lock(g_tunnel_mutex);
  TunnelStartResult res{TunnelStartKind::kError, ""};

  // The straggler gate (the v4.26 Kotlin lesson): a start superseded by a
  // newer stop refuses to establish — nobody owns the TUN it would create.
  if (session != 0 && session <= g_tunnel.stopGeneration) {
    res.kind = TunnelStartKind::kStaleSession;
    res.reason = "stale-start";
    return res;
  }

#ifdef _WIN32
  // Kill Switch stage 2 — with the switch on the guard is armed HERE, before
  // zeptun and before any core (the Dart walk starts the core only after
  // startVpn answered). An arm failure refuses the connection outright.
  {
    std::string guard_err;
    if (!GuardBeforeStart(&guard_err)) {
      res.kind = TunnelStartKind::kError;
      res.reason = "kill-switch-arm-failed: " + guard_err;
      return res;
    }
  }
#endif

  // A different target (port / udp mode) is a full restart, exactly like the
  // Kotlin port-change branch; the same target is the plain re-entry.
  if (g_tunnel.up) {
#ifdef _WIN32
    const bool layoutChanged = CurrentRouteKey() != g_tunnel.routeKey;
#else
    const bool layoutChanged = false;
#endif
    if (port != g_tunnel.port || tcpOnly != g_tunnel.tcpOnly || layoutChanged) {
      Zeptun* old = g_tunnel.engine;
      g_tunnel.engine = nullptr;
      g_tunnel.up = false;
      if (old) {
        if (g_zeptun.stop) g_zeptun.stop(old);
        if (g_zeptun.destroy) g_zeptun.destroy(old);
      }
    } else {
      res.kind = TunnelStartKind::kOk;
      return res;  // already serving this exact target
    }
  }

  res = BringUpZeptun(BuildZeptunToml(port, tcpOnly, socksStrict),
                      /*routed=*/true);
#ifdef _WIN32
  if (res.kind != TunnelStartKind::kOk) {
    GuardStartFailed();  // an armed guard stays as a failure hold
  } else {
    // The TUN is up: permit its interface. Without that permit nothing
    // could pass, so a failure tears the TUN down and keeps the hold.
    std::string guard_err;
    if (!GuardAfterTunUp(&guard_err)) {
      Zeptun* failed = g_tunnel.engine;
      g_tunnel.engine = nullptr;
      g_tunnel.up = false;
      if (failed) {
        if (g_zeptun.stop) g_zeptun.stop(failed);
        if (g_zeptun.destroy) g_zeptun.destroy(failed);
      }
      // The same routing / analytics teardown StopTunnel does.
      g_routing_on_tun.store(false);
      g_sdm_tun_hook.store(false);
      g_sdm_reval_bound.store(false);
      routing::Clear();
      TrafficSessionEnd();
      res.kind = TunnelStartKind::kError;
      res.reason = "kill-switch-tun-permit-failed: " + guard_err;
      return res;
    }
  }
#endif
  if (res.kind == TunnelStartKind::kOk) {
    g_tunnel.port = port;
    g_tunnel.tcpOnly = tcpOnly;
#ifdef _WIN32
    g_tunnel.routeKey = CurrentRouteKey();
#endif
    g_tunnel.session = session;
    if (session > g_tunnel.liveSession) g_tunnel.liveSession = session;
#ifdef _WIN32
    // r31 — interface metric 1 on the Wintun adapter: Windows then ranks
    // the TUN first for name resolution and source selection.
    {
      const std::string metric_err = winnet::SetTunInterfaceMetric();
      fprintf(stderr, "tun: interface metric 1 %s\n",
              metric_err.empty() ? "applied" : ("not applied: " + metric_err).c_str());
    }
#endif
    // v4.40 — the system-proxy companion (owner round 14): while the
    // whole-device tunnel is up, the OS proxy points at the same local
    // SOCKS5 listener so proxy-only apps (browsers first) ride the tunnel
    // too. Honest failure: the outcome lands in the captured core log,
    // the tunnel itself is unaffected.
    const std::string proxy_err = SetSystemProxy(port);
    if (!proxy_err.empty()) {
      fprintf(stderr,
              "system-proxy: NOT set (err=\"%s\") — the tunnel still "
              "works; proxy-aware apps may not follow it\n",
              proxy_err.c_str());
    } else {
      fprintf(stderr,
              "system-proxy: OS proxy -> socks5://127.0.0.1:%d "
              "(restored on stop)\n",
              port);
    }
  }
  return res;
}

#ifndef _WIN32
// ---- v4.37: the async helper bring-up (Linux normal-user tunnel mode) ----

bool TunnelPrivilegeViaHelper() { return geteuid() != 0; }

void SetTunnelEventSink(TunnelEventSink sink, void* ctx) {
  g_tunnel_sink = sink;
  g_tunnel_sink_ctx = ctx;
}

namespace {

// The full helper-path bring-up, run on a worker thread. Every failure
// surfaces through the event sink with the exact stage named — the walk's
// tunnelStartFailed screen shows it verbatim.
void HelperBringUpWorker(int port, int session, bool tcpOnly,
                         bool socksStrict) {
  const int stop_gen = g_async_stop_gen.load();

  // Straggler gate: a stop already superseded this start.
  if (session != 0 && session <= stop_gen) {
    EmitTunnelEvent(false, 0, session, "stale-start");
    g_async_bringing.store(false);
    return;
  }

  // A previous session's tunnel (if any) must be gone before we build the
  // next — no two TUNs, no two zeptun engines (the owner's lifecycle rules).
  {
    std::lock_guard<std::mutex> lock(g_tunnel_mutex);
    if (g_tunnel.up) {
      Zeptun* old = g_tunnel.engine;
      g_tunnel.engine = nullptr;
      g_tunnel.up = false;
      if (old) {
        if (g_zeptun.stop) g_zeptun.stop(old);
        if (g_zeptun.destroy) g_zeptun.destroy(old);
      }
    }
  }
  StopHelperPair();  // idempotent; reverts routes/rules of the old pair

  std::string err;
  if (!EnsureHelperInstalled(&err)) {
    EmitTunnelEvent(false, 0, session, "helper-install-failed: " + err);
    g_async_bringing.store(false);
    return;
  }
  if (!StartHelper(stop_gen, &err)) {
    EmitTunnelEvent(false, 0, session, "helper-start-failed: " + err);
    g_async_bringing.store(false);
    return;
  }

  std::string reply;
  int fd = -1;
  if (!HelperRequest("up", &reply, &fd) || fd < 0) {
    // The reply carries the helper's own diagnosis (TUNSETIFF EPERM,
    // netlink error, verification failure …) — strip the "ERR " prefix.
    const std::string why = reply.rfind("ERR ", 0) == 0
                                ? reply.substr(4)
                                : (reply.empty() ? "no reply" : reply);
    EmitTunnelEvent(false, 0, session,
                    "tunnel-privileged-setup-failed: " + why);
    g_async_bringing.store(false);
    return;
  }

  // zeptun adopts the pre-created, VERIFIED TUN fd (configure=false,
  // auto_route=false — the helper already did the privileged half).
  bool ok = false;
  std::string fail_reason;
  {
    std::lock_guard<std::mutex> lock(g_tunnel_mutex);
    if (session != 0 && session <= g_tunnel.stopGeneration) {
      fail_reason = "stale-start";  // a stop landed while the dialog was up
    } else {
      const TunnelStartResult res =
          BringUpZeptun(BuildZeptunTomlFd(port, tcpOnly, fd, socksStrict));
      if (res.kind == TunnelStartKind::kOk) {
        g_tunnel.port = port;
        g_tunnel.tcpOnly = tcpOnly;
        g_tunnel.session = session;
        if (session > g_tunnel.liveSession) g_tunnel.liveSession = session;
        ok = true;
      } else {
        fail_reason = res.reason;
      }
    }
  }
  if (ok) {
    {
      std::lock_guard<std::mutex> lock(g_helper_mutex);
      g_helper.tun_fd = fd;  // ours to close on stop (zeptun .fd never owns)
    }
    HelperLog(
        HelperLogLine("tunnel: up (helper fd adopted, zeptun running)"));
    // v4.40 — the system-proxy companion on the helper path too (the
    // same round-14 decree; see StartTunnel).
    {
      const std::string proxy_err = SetSystemProxy(port);
      if (!proxy_err.empty()) {
        HelperLog(HelperLogLine("system-proxy: NOT set (" + proxy_err +
                                ") — the tunnel still works"));
      } else {
        HelperLog(HelperLogLine(
            "system-proxy: OS proxy -> socks5://127.0.0.1:" +
            std::to_string(port) + " (restored on stop)"));
      }
    }
    EmitTunnelEvent(true, port, session, "");
  } else {
    close(fd);
    HelperLog(HelperLogLine("tunnel: zeptun failed on the helper fd — " +
                            fail_reason));
    EmitTunnelEvent(false, 0, session, fail_reason);
    StopHelperPair();
  }
  g_async_bringing.store(false);
}

}  // namespace

void StartTunnelAsync(int port, int session, bool tcpOnly, bool socksStrict) {
  if (g_async_bringing.exchange(true)) {
    // A bring-up is already in flight (the walk serializes starts, but a
    // straggler start must never stack a second helper): report it stale.
    EmitTunnelEvent(false, 0, session, "stale-start");
    return;
  }
  std::thread(HelperBringUpWorker, port, session, tcpOnly, socksStrict)
      .detach();
}

TunnelPathProbe VerifyTunnelPath() {
  TunnelPathProbe out{false, false, 0, ""};
  // Only meaningful when the helper owns the tunnel. In direct/root mode the
  // app's own uid is excluded from the TUN, so an in-process probe could
  // never traverse it — the local SOCKS probe remains the gate there
  // (documented in LINUX_RUNTIME_AND_TUNNEL_FIX_REPORT.md).
  {
    std::lock_guard<std::mutex> lock(g_helper_mutex);
    if (g_helper.sock < 0 || g_helper.tun_fd < 0) {
      out.detail = "not attempted: the tunnel is not helper-backed";
      return out;
    }
  }
  std::string reply;
  if (!HelperRequest("probe", &reply, nullptr)) {
    out.detail = reply.empty() ? "the helper did not answer the probe"
                               : reply.substr(reply.rfind("ERR ", 0) == 0
                                                  ? 4
                                                  : 0);
    return out;
  }
  out.attempted = true;
  if (reply.rfind("OK ", 0) == 0) {
    const size_t sp = reply.find(' ', 3);
    out.elapsedMs = strtoll(reply.c_str() + 3, nullptr, 10);
    out.verified = true;
    out.detail = sp == std::string::npos ? reply
                                         : reply.substr(sp + 1);
    // one line only — the detail is for a UI reason line
    const size_t nl = out.detail.find('\n');
    if (nl != std::string::npos) out.detail.resize(nl);
  } else {
    out.detail = reply.rfind("ERR ", 0) == 0 ? reply.substr(4) : reply;
    const size_t nl = out.detail.find('\n');
    if (nl != std::string::npos) out.detail.resize(nl);
  }
  HelperLog(HelperLogLine("verify: " + reply));
  return out;
}

#else  // _WIN32

bool TunnelPrivilegeViaHelper() { return false; }
void SetTunnelEventSink(TunnelEventSink, void*) {}
void StartTunnelAsync(int, int, bool, bool) {}
TunnelPathProbe VerifyTunnelPath() {
  return TunnelPathProbe{false, false, 0,
                         "not attempted: helper is Linux-only"};
}

#endif  // !_WIN32

int StopTunnel(const std::string& reason) {
  std::lock_guard<std::mutex> lock(g_tunnel_mutex);
  if (g_tunnel.liveSession > g_tunnel.stopGeneration) {
    g_tunnel.stopGeneration = g_tunnel.liveSession;
  }
#ifdef _WIN32
  // Kill Switch stage 2 — the hold is taken BEFORE the TUN goes away
  // (reconnect / failure: TUN permit removed, the guard stays) or the guard
  // is released (user / revoked / destroy). No guard: nothing happens.
  GuardOnStop(reason);
#else
  (void)reason;
#endif
#ifndef _WIN32
  g_async_stop_gen.store(g_tunnel.stopGeneration);  // cancel an in-flight bring-up
#endif
  Zeptun* engine = g_tunnel.engine;
  g_tunnel.engine = nullptr;
  g_tunnel.up = false;
  if (engine) {
    if (g_zeptun.stop) g_zeptun.stop(engine);  // idempotent by bridge design
    if (g_zeptun.destroy) g_zeptun.destroy(engine);
  }
#ifdef _WIN32
  // Windows parity — the session's routing state ends with its TUN (the
  // Android markLive(false) twin); the next start installs a fresh policy.
  g_tunnel.routeKey.clear();
  g_routing_on_tun.store(false);
  g_sdm_tun_hook.store(false);
  g_sdm_reval_bound.store(false);
#endif
#ifndef _WIN32
  // The helper pair goes down too (routes/rules/resolved reverted; the
  // helper exits on the socket close — EOF is its teardown trigger).
  StopHelperPair();
  HelperLog(HelperLogLine("tunnel: down (user stop)"));
#endif
  // v4.40 — the system-proxy companion goes down with the tunnel: the
  // user's own pre-session OS proxy state is restored (the backup file was
  // written at set time; SystemProxyHygiene covers a crashed session).
  // r31 — only when a backup exists, i.e. only when THIS app set the proxy:
  // a stop without a set (quit while disconnected, a straggler stop) used
  // to run the "nothing saved" branch and switch the user's own proxy off.
  if (SystemProxyBackupExists()) {
    const std::string proxy_err = ClearSystemProxy();
    if (!proxy_err.empty()) {
      fprintf(stderr, "system-proxy: restore failed (err=\"%s\")\n",
              proxy_err.c_str());
    }
  }
#ifdef _WIN32
  routing::Clear();
  TrafficSessionEnd();
#endif
  return g_tunnel.session;
}

TunnelCounters ReadTunnelCounters() {
  std::lock_guard<std::mutex> lock(g_tunnel_mutex);
  TunnelCounters out{false, 0, -1, -1};
  if (!g_tunnel.up || g_tunnel.engine == nullptr) return out;
  ZeptunStats stats{};
  if (g_zeptun.stats && g_zeptun.stats(g_tunnel.engine, &stats) == ZEPTUN_OK) {
    out.running = true;
    out.port = g_tunnel.port;
    // include/zeptun.h field order: 0 rx_packets, 1 rx_bytes, 2 tx_packets,
    // 3 tx_bytes — TUN rx = upload, TUN tx = download (the Kotlin mapping).
    out.rxBytes = static_cast<int64_t>(stats.rx_bytes);
    out.txBytes = static_cast<int64_t>(stats.tx_bytes);
#ifdef _WIN32
    // r32 (item 10) — the system-proxy FRONT's bytes: browsers / Telegram
    // reach the core over loopback (never through the TUN), so the TUN
    // counters alone missed them. The two paths are disjoint (a proxied
    // flow never enters the TUN; a tunneled flow never touches the front),
    // so the sum never double counts. Front up = upload (TUN rx side),
    // front down = download (TUN tx side); both reset per session.
    int64_t front_up = 0;
    int64_t front_down = 0;
    winnet::ProxyFrontCounters(&front_up, &front_down);
    out.rxBytes += front_up;
    out.txBytes += front_down;
#endif
  }
  return out;
}

#ifndef _WIN32
// ---- v4.39: the Linux root-from-start model + the system integration ----

namespace {

bool WriteFileIfChanged(const std::string& path, const std::string& data) {
  bool same = false;
  FILE* f = FileOpen(path, "rb");
  if (f != nullptr) {
    std::string existing(data.size(), '\0');
    const size_t got = fread(&existing[0], 1, existing.size(), f);
    existing.resize(got);
    same = got == data.size() && existing == data;
    fclose(f);
  }
  if (same) return true;  // idempotent: no churn on every root launch
  f = FileOpen(path, "wb");
  if (f == nullptr) return false;
  const size_t wrote = fwrite(data.data(), 1, data.size(), f);
  fclose(f);
  return wrote == data.size();
}

bool ReadAllBytes(const std::string& path, std::string* out) {
  FILE* f = FileOpen(path, "rb");
  if (f == nullptr) return false;
  char buf[8192];
  for (;;) {
    const size_t n = fread(buf, 1, sizeof(buf), f);
    if (n == 0) break;
    out->append(buf, n);
  }
  fclose(f);
  return !out->empty();
}

}  // namespace

bool ElevateAtStartup(int* exit_code) {
  *exit_code = 0;
  if (geteuid() == 0) return false;  // already root (sudo / the menu entry)
  // v1.0.1 — never inside a Flatpak: the host cannot exec the sandbox's
  // /app tree, so the pkexec relaunch would only fail; the tunnel mode
  // uses the host helper bridge instead (EnsureHelperInstalled).
  if (InFlatpakSandbox()) return false;
  // The loop guard doubles as the user's escape hatch: the elevated side
  // sets it (so the root instance never re-prompts), and anyone can plant
  // it to force the unprivileged mode on purpose.
  if (getenv("AETHONE_ELEVATION_ATTEMPT") != nullptr) return false;
  // Headless / CI launches (the desktop-smoke Xvfb boot) must never sit on
  // a polkit prompt: only ask when a real session marked the environment.
  // CI=true covers every hosted-runner environment explicitly — the smoke
  // gate stays deterministic even if an image ever sets XDG_CURRENT_DESKTOP.
  if (getenv("CI") != nullptr) return false;
  const char* const desktop = getenv("XDG_CURRENT_DESKTOP");
  const char* const session = getenv("DESKTOP_SESSION");
  const bool interactive = (desktop != nullptr && *desktop != 0) ||
                           (session != nullptr && *session != 0);
  if (!interactive) return false;
  const char* pkexec =
      access("/usr/bin/pkexec", X_OK) == 0
          ? "/usr/bin/pkexec"
          : (access("/bin/pkexec", X_OK) == 0 ? "/bin/pkexec" : nullptr);
  if (pkexec == nullptr) return false;  // no polkit — the v4.37 helper path stays
  const char* const env_exe =
      access("/usr/bin/env", X_OK) == 0 ? "/usr/bin/env" : "/bin/env";
  if (access(env_exe, X_OK) != 0) return false;

  // The session plumbing the elevated instance needs to reach the user's
  // display. Everything else (HOME, XDG_DATA_HOME) deliberately re-roots:
  // the root instance's app data lives under /root, never inside the
  // invoking user's directories — root-owned files there would break the
  // unprivileged fallback's own writes.
  std::vector<std::string> pass;
  const char* const kSessionVars[] = {
      "DISPLAY",         "WAYLAND_DISPLAY", "XAUTHORITY",
      "XDG_RUNTIME_DIR", "XDG_SESSION_TYPE", "XDG_CURRENT_DESKTOP",
      "DESKTOP_SESSION", "DBUS_SESSION_BUS_ADDRESS", "LANG",
  };
  for (const char* name : kSessionVars) {
    const char* const value = getenv(name);
    if (value != nullptr && *value != 0) {
      pass.push_back(std::string(name) + "=" + value);
    }
  }
  pass.push_back("AETHONE_ELEVATION_ATTEMPT=1");

  const std::string self = ExePath();
  if (self.empty() || access(self.c_str(), X_OK) != 0) return false;

  std::vector<char*> argv;
  argv.push_back(const_cast<char*>("pkexec"));
  argv.push_back(const_cast<char*>(env_exe));
  for (const std::string& kv : pass) {
    argv.push_back(const_cast<char*>(kv.c_str()));
  }
  argv.push_back(const_cast<char*>(self.c_str()));
  argv.push_back(nullptr);

  pid_t pid = -1;
  if (posix_spawn(&pid, pkexec, nullptr, nullptr, argv.data(), environ) != 0) {
    return false;
  }
  // The user may sit on the password prompt for a while (the walk's Linux
  // permission-budget twin); the cap cancels instead of hanging forever.
  const int kElevateWaitMs = 300000;
  int status = 0;
  bool ran = false;
  for (int waited = 0; waited < kElevateWaitMs; waited += 100) {
    if (waitpid(pid, &status, WNOHANG) == pid) {
      ran = true;
      break;
    }
    usleep(100 * 1000);
  }
  if (!ran) {
    kill(pid, SIGTERM);
    waitpid(pid, &status, 0);
    return false;
  }
  if (WIFEXITED(status) && WEXITSTATUS(status) == 0) {
    *exit_code = 0;  // the elevated session ran to completion
    return true;
  }
  // Declined (126) / no agent (127) / the root instance exited nonzero:
  // fall through in THIS process as the unprivileged app — the v4.37
  // helper path remains available for tunnels.
  return false;
}

void EnsureDesktopIntegration() {
  if (geteuid() != 0) return;  // only the root instance writes /usr/share
  const DesktopPaths& p = Paths();
  const std::string icon_src = p.exeDir + "/aethone-icon.png";
  const std::string hicolor_dir = "/usr/share/icons/hicolor/256x256/apps";
  const std::string hicolor_icon =
      hicolor_dir + "/com.chakcaad.aethone.png";
  const std::string desktop_path =
      "/usr/share/applications/com.chakcaad.aethone.desktop";

  // 1. the hicolor app icon — the owner's mark on white (the menu/grid
  //    face; the tray keeps the transparent mark, shipped as the bundle's
  //    aethone-tray.png).
  bool icon_ok = false;
  std::string icon_bytes;
  if (ReadAllBytes(icon_src, &icon_bytes)) {
    MkDirAll(hicolor_dir);
    icon_ok = WriteFileIfChanged(hicolor_icon, icon_bytes);
  }

  // 2. the menu entry — Exec always points at THIS bundle's current
  //    location, so a moved bundle self-heals on its next root launch.
  const std::string entry =
      "[Desktop Entry]\n"
      "Type=Application\n"
      "Name=AETHONE\n"
      "Exec=" + p.exeDir + "/aethone\n"
      "Icon=com.chakcaad.aethone\n"
      "Terminal=false\n"
      "Categories=Network;\n"
      "StartupWMClass=com.chakcaad.aethone\n";
  MkDirAll("/usr/share/applications");
  const bool entry_ok = WriteFileIfChanged(desktop_path, entry);

  if (!icon_ok || !entry_ok) {
    // Best effort by decree: a read-only /usr (immutable ostree) or a
    // missing bundle icon must never block the launch — the outcome lands
    // in the captured core log for the settings page.
    fprintf(stderr,
            "desktop-integration: icon_ok=%d entry_ok=%d (best effort; "
            "the app runs regardless)\n",
            icon_ok ? 1 : 0, entry_ok ? 1 : 0);
  }
}

#else  // _WIN32

bool ElevateAtStartup(int*) { return false; }  // the exe manifest already carries requireAdministrator
void EnsureDesktopIntegration() {}             // Windows uses embedded resources

#endif  // !_WIN32

// ---------------------------------------------------------------------------
// v4.40 — the SYSTEM-PROXY COMPANION of the tunnel mode (owner round 14:
// «وقتی حالت تونل فعاله ... علاوه بر این که تونل فعال میشه پروکسی سیستم هم
// ست بشه تا مرورگر ها و برنامه هایی که پروکسی فقط ساپورت میکنن تونل بشن»).
//
// While the whole-device tunnel is up, the core's local SOCKS5 listener is
// ALREADY reachable on 127.0.0.1:<port> — pointing the OS proxy at it routes
// every proxy-aware application (browsers first) through the very same
// tunnel, so proxy-only apps no longer leak around the TUN.
//
//  * SetSystemProxy(port): saves the OS's previous proxy state to
//    <filesDir>/system-proxy-backup.txt, then points the OS at
//    socks5://127.0.0.1:<port>.
//  * ClearSystemProxy(): restores the saved state (or disables the proxy
//    when nothing was saved).
//  * SystemProxyHygiene(): called at EVERY process start — if a previous
//    session crashed while the proxy was set (the backup file survived),
//    the state is restored right there, before the UI even comes up.
//
// v1.0.1 — the LINUX MULTI-BACKEND round (the owner's Linux decree: every
// major desktop, not only GNOME). The Linux side now writes EVERY backend
// it can resolve, saving each one's prior state in the same backup file
// under its own `backend=` section:
//   * gsettings (org.gnome.system.proxy) — GNOME/Cinnamon/MATE/Budgie and
//     Firefox wherever the schema is installed; inside a Flatpak the call
//     itself runs on the HOST through flatpak-spawn (v1.0.2 — the sandbox's
//     own gsettings can never write the host's dconf; see GSettings below);
//   * kioslaverc [Proxy Settings] via kwriteconfig6/kwriteconfig5 — KDE
//     Plasma 5/6 (Firefox's nsUnixSystemProxySettings and Chromium's
//     proxy_config_service_linux.cc parse exactly these keys under
//     Plasma; the value format is the Qv2ray-proven "socks://<host> <port>").
//     Inside a Flatpak the tools run on the HOST through flatpak-spawn.
// A desktop with NEITHER backend keeps the tunnel — only the companion is
// missing (the honest error names what was tried).
//
// Honest-failure discipline: every function returns an error string (empty
// = success) which the glue layer logs into the core log.
// ---------------------------------------------------------------------------
namespace {

std::string ProxyBackupPath() { return Paths().filesDir + "/system-proxy-backup.txt"; }

bool ProxyFileRead(const std::string& path, std::string* out) {
  FILE* f = FileOpen(path, "rb");
  if (f == nullptr) return false;
  std::string data;
  char buf[4096];
  size_t got;
  while ((got = fread(buf, 1, sizeof(buf), f)) > 0) data.append(buf, got);
  fclose(f);
  *out = data;
  return true;
}

bool ProxyFileWrite(const std::string& path, const std::string& data) {
  FILE* f = FileOpen(path, "wb");
  if (f == nullptr) return false;
  const size_t wrote = fwrite(data.data(), 1, data.size(), f);
  fclose(f);
  return wrote == data.size();
}

#ifdef _WIN32

// The WinInet proxy (the setting Chrome/Edge/FollowSystem read):
// HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings.
constexpr wchar_t kInetSettingsKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings";

bool RegReadString(HKEY key, const wchar_t* name, std::string* out) {
  DWORD type = 0, size = 0;
  if (RegQueryValueExW(key, name, nullptr, &type, nullptr, &size) !=
          ERROR_SUCCESS ||
      (type != REG_SZ && type != REG_EXPAND_SZ) || size == 0 || size > 8192) {
    return false;
  }
  std::wstring wide(size / sizeof(wchar_t), L'\0');
  if (RegQueryValueExW(key, name, nullptr, &type,
                       reinterpret_cast<LPBYTE>(&wide[0]), &size) !=
      ERROR_SUCCESS) {
    return false;
  }
  wide.resize(size / sizeof(wchar_t));
  while (!wide.empty() && wide.back() == L'\0') wide.pop_back();
  *out = WideToUtf8(wide.c_str(), wide.size());
  return true;
}

bool RegWriteString(HKEY key, const wchar_t* name, const std::string& value) {
  const std::wstring wide = Utf8ToWide(value);
  return RegSetValueExW(key, name, 0, REG_SZ,
                        reinterpret_cast<const BYTE*>(wide.c_str()),
                        static_cast<DWORD>((wide.size() + 1) *
                                           sizeof(wchar_t))) == ERROR_SUCCESS;
}

bool RegReadDword(HKEY key, const wchar_t* name, DWORD* out) {
  DWORD type = 0, size = sizeof(DWORD);
  return RegQueryValueExW(key, name, nullptr, &type,
                          reinterpret_cast<LPBYTE>(out), &size) ==
             ERROR_SUCCESS &&
         type == REG_DWORD;
}

bool RegWriteDword(HKEY key, const wchar_t* name, DWORD value) {
  return RegSetValueExW(key, name, 0, REG_DWORD,
                        reinterpret_cast<const BYTE*>(&value),
                        sizeof(value)) == ERROR_SUCCESS;
}

void NotifyWininetSettingsChanged() {
  InternetSetOptionW(nullptr, INTERNET_OPTION_SETTINGS_CHANGED, nullptr, 0);
  InternetSetOptionW(nullptr, INTERNET_OPTION_REFRESH, nullptr, 0);
}

// v4.40 v1 backup format (still restored — a v1 file may survive an
// upgrade):  enable=<0|1>\nserver=<raw ProxyServer value>\n
bool WinProxyApplySavedV1(HKEY key, const std::string& saved) {
  DWORD enable = 0;
  std::string server;
  size_t e = saved.find("enable="), s = saved.find("server=");
  if (e == std::string::npos || s == std::string::npos) return false;
  enable = static_cast<DWORD>(atoi(saved.c_str() + e + 7));
  server = saved.substr(s + 7);
  const size_t nl = server.find('\n');
  if (nl != std::string::npos) server.resize(nl);
  while (!server.empty() && server.back() == '\r') server.pop_back();
  const bool ok = RegWriteDword(key, L"ProxyEnable", enable) &&
                  (server.empty() ? true
                                  : RegWriteString(key, L"ProxyServer", server));
  NotifyWininetSettingsChanged();
  return ok;
}

// ---- r31: the PAC-based companion (see windows_net.h for WHY) ----------
//
// WinInet keeps the live proxy configuration in the per-connection blob
// (Connections\DefaultConnectionSettings) that Chromium and WinHTTP read;
// the v4.40 code wrote only the ProxyEnable/ProxyServer registry values,
// which Firefox reads but the per-connection readers may not. The r31
// companion goes through INTERNET_OPTION_PER_CONNECTION_OPTION (the
// documented API, which updates both) AND mirrors the registry values.

struct WinProxyState {
  DWORD flags = PROXY_TYPE_DIRECT;
  std::string server;
  std::string bypass;
  std::string autoconfig;
};

std::string TakeGlobalWide(LPWSTR p) {
  if (p == nullptr) return std::string();
  const std::string out = WideToUtf8(p, wcslen(p));
  GlobalFree(p);
  return out;
}

bool WinProxyQuery(WinProxyState* st) {
  INTERNET_PER_CONN_OPTIONW opts[4] = {};
  opts[0].dwOption = INTERNET_PER_CONN_FLAGS;
  opts[1].dwOption = INTERNET_PER_CONN_PROXY_SERVER;
  opts[2].dwOption = INTERNET_PER_CONN_PROXY_BYPASS;
  opts[3].dwOption = INTERNET_PER_CONN_AUTOCONFIG_URL;
  INTERNET_PER_CONN_OPTION_LISTW list = {};
  list.dwSize = sizeof(list);
  list.pszConnection = nullptr;  // the LAN connection
  list.dwOptionCount = 4;
  list.pOptions = opts;
  DWORD size = sizeof(list);
  if (!InternetQueryOptionW(nullptr, INTERNET_OPTION_PER_CONNECTION_OPTION,
                            &list, &size)) {
    return false;
  }
  st->flags = opts[0].Value.dwValue;
  st->server = TakeGlobalWide(opts[1].Value.pszValue);
  st->bypass = TakeGlobalWide(opts[2].Value.pszValue);
  st->autoconfig = TakeGlobalWide(opts[3].Value.pszValue);
  return true;
}

bool WinProxyApply(const WinProxyState& st) {
  std::wstring server = Utf8ToWide(st.server);
  std::wstring bypass = Utf8ToWide(st.bypass);
  std::wstring autoconfig = Utf8ToWide(st.autoconfig);
  INTERNET_PER_CONN_OPTIONW opts[4] = {};
  opts[0].dwOption = INTERNET_PER_CONN_FLAGS;
  opts[0].Value.dwValue = st.flags;
  opts[1].dwOption = INTERNET_PER_CONN_PROXY_SERVER;
  opts[1].Value.pszValue = &server[0];
  opts[2].dwOption = INTERNET_PER_CONN_PROXY_BYPASS;
  opts[2].Value.pszValue = &bypass[0];
  opts[3].dwOption = INTERNET_PER_CONN_AUTOCONFIG_URL;
  opts[3].Value.pszValue = &autoconfig[0];
  INTERNET_PER_CONN_OPTION_LISTW list = {};
  list.dwSize = sizeof(list);
  list.pszConnection = nullptr;
  list.dwOptionCount = 4;
  list.pOptions = opts;
  const bool ok = InternetSetOptionW(nullptr,
                                     INTERNET_OPTION_PER_CONNECTION_OPTION,
                                     &list, sizeof(list)) != FALSE;
  NotifyWininetSettingsChanged();
  return ok;
}

std::string BackupField(const std::string& saved, const std::string& name) {
  const std::string tag = "\n" + name + "=";
  const std::string text = "\n" + saved;
  const size_t at = text.find(tag);
  if (at == std::string::npos) return std::string();
  const size_t from = at + tag.size();
  size_t to = text.find('\n', from);
  if (to == std::string::npos) to = text.size();
  std::string v = text.substr(from, to - from);
  while (!v.empty() && v.back() == '\r') v.pop_back();
  return v;
}

// Writes the v2 backup ONCE per session: a second set (a port change
// restart) must never overwrite the user's own state with ours.
bool WinProxySaveBackupV2(HKEY key) {
  std::string existing;
  if (ProxyFileRead(ProxyBackupPath(), &existing)) return true;
  WinProxyState st;
  if (!WinProxyQuery(&st)) {
    st = WinProxyState();
  }
  DWORD enable = 0;
  RegReadDword(key, L"ProxyEnable", &enable);
  std::string reg_server, reg_autoconfig, reg_override;
  RegReadString(key, L"ProxyServer", &reg_server);
  RegReadString(key, L"AutoConfigURL", &reg_autoconfig);
  RegReadString(key, L"ProxyOverride", &reg_override);
  return ProxyFileWrite(
      ProxyBackupPath(),
      "format=2\nflags=" + std::to_string(st.flags) + "\nserver=" + st.server +
          "\nbypass=" + st.bypass + "\nautoconfig=" + st.autoconfig +
          "\nenable=" + std::to_string(enable) + "\nregserver=" + reg_server +
          "\nregautoconfig=" + reg_autoconfig + "\nregoverride=" +
          reg_override + "\nhasoverride=" + (reg_override.empty() ? "0" : "1") +
          "\n");
}

bool IsOurAutoConfig(const std::string& url) {
  return url.find("127.0.0.1") != std::string::npos &&
         url.find("/aethone.pac") != std::string::npos;
}

// r32 — the manual server string the front publishes (http + https on the
// front; WinINet/WinHTTP readers that never run a PAC use it).
std::string FrontServerString(int front) {
  const std::string f = "127.0.0.1:" + std::to_string(front);
  return "http=" + f + ";https=" + f;
}

bool IsOurServerString(const std::string& v) {
  return v.rfind("http=127.0.0.1:", 0) == 0 &&
         v.find(";https=127.0.0.1:") != std::string::npos;
}

// The PAC URL's cache-buster: bumped on every (re)apply so a routing change
// while connected is re-fetched by every PAC engine at once.
std::atomic<int> g_pac_version{0};


#else  // !_WIN32 — the multi-backend system proxy (v1.0.1)

// v1.0.2 — the gsettings host discipline. Two boundaries can sit between
// this process and the org.gnome.system.proxy the desktop actually reads:
//
//  * FLATPAK: inside the sandbox the runtime's own gsettings can NEVER
//    write the desktop's proxy — flatpak's D-Bus filtering confines
//    sandboxed dconf writers to the app-scoped database (the v1.0.1
//    dconf-grant trio proved it on a real GNOME host: every write exited
//    0 and vanished, the host's settings never moved, not even an
//    app-scoped dconf file appeared). Every gsettings call therefore runs
//    the HOST's gsettings as the session user through `flatpak-spawn
//    --host` — the very bridge the tunnel helper (pkexec) and the KDE
//    tools already cross.
//  * THE NATIVE ELEVATED INSTANCE (v4.39 root-from-start): as root the
//    dconf READ path would resolve against /root's databases — pin HOME
//    and XDG_CONFIG_HOME to the DESKTOP session user's home so the backup
//    captures the state the user's desktop actually had.

// A value about to be interpolated into a single-quoted shell argument
// (the backup file's contents are NOT trusted input): quotes, backslashes
// and control characters would break out of the quoting.
std::string SanitizeProxyValue(const std::string& v) {
  std::string out;
  for (const char c : v) {
    const unsigned char u = static_cast<unsigned char>(c);
    if ((u >= 0x20 && u < 0x7f) || u >= 0x80) {
      if (c != '\'' && c != '\\') out += c;
    }
  }
  return out;
}

// The v4.39 elevated instance runs as root, where the config tools would
// target /root/.config — pin HOME to the DESKTOP session user's home so
// the writes land in the config the desktop actually reads (the same
// SUDO_USER discipline as the autostart entry, plus the /run/user/<uid>
// fallback the forwarded XDG_RUNTIME_DIR carries). Shared by the gsettings
// and KDE backends.
std::string ElevatedHomePrefix() {
  if (geteuid() != 0) return std::string();
  std::string home;
  const char* sudo_user = getenv("SUDO_USER");
  if (sudo_user != nullptr && sudo_user[0] != '\0') {
    const passwd* pw = getpwnam(sudo_user);
    if (pw != nullptr && pw->pw_dir != nullptr) home = pw->pw_dir;
  }
  if (home.empty()) {
    const char* xdg = getenv("XDG_RUNTIME_DIR");  // /run/user/<uid>
    if (xdg != nullptr) {
      const std::string xdg_dir(xdg);
      const size_t slash = xdg_dir.rfind('/');
      if (slash != std::string::npos) {
        const long uid = strtol(xdg_dir.c_str() + slash + 1, nullptr, 10);
        if (uid > 0) {
          const passwd* pw = getpwuid(static_cast<uid_t>(uid));
          if (pw != nullptr && pw->pw_dir != nullptr) home = pw->pw_dir;
        }
      }
    }
  }
  if (home.empty()) return std::string();
  const std::string safe = SanitizeProxyValue(home);
  return "HOME='" + safe + "' XDG_CONFIG_HOME='" + safe + "/.config' ";
}

// The flatpak-spawn prefix every gsettings invocation goes through inside
// the sandbox. --clear-env + an explicitly rebuilt environment: the
// sandbox's own XDG_* (the app-scoped config paths, the runtime's schema
// dirs) and its private session-bus address must NOT leak into the host
// side — the host gsettings' schema lookup, its dconf read path and its
// session bus must all resolve against the HOST. The bus address is
// rebuilt as the standard user bus (unix:path=$XDG_RUNTIME_DIR/bus — the
// same socket on both sides of the sandbox), exactly like the tunnel
// helper bridge in StartHelper. (flatpak-spawn forwards the CALLING —
// sandbox — environment to the host command by default; --clear-env is
// what makes the explicit rebuild the whole truth.)
std::string FlatpakHostGSettingsPrefix() {
  std::string xdg;
  const char* xdg_env = getenv("XDG_RUNTIME_DIR");
  if (xdg_env != nullptr && *xdg_env != 0) xdg = xdg_env;
  if (xdg.empty()) {
    xdg = "/run/user/" + std::to_string(static_cast<long>(getuid()));
  }
  std::string home;
  const passwd* pw = getpwuid(getuid());
  if (pw != nullptr && pw->pw_dir != nullptr) home = pw->pw_dir;
  if (home.empty()) {
    const char* home_env = getenv("HOME");
    if (home_env != nullptr) home = home_env;
  }
  std::string lang = "C.UTF-8";
  const char* lang_env = getenv("LANG");
  if (lang_env != nullptr && *lang_env != 0) lang = lang_env;
  const std::string safe_xdg = SanitizeProxyValue(xdg);
  const std::string safe_home = SanitizeProxyValue(home);
  std::string prefix =
      "flatpak-spawn --host --clear-env "
      "--env=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
  if (!safe_home.empty()) {
    prefix += " --env=HOME='" + safe_home + "' --env=XDG_CONFIG_HOME='" +
              safe_home + "/.config'";
  }
  prefix += " --env=XDG_RUNTIME_DIR='" + safe_xdg +
            "' --env=DBUS_SESSION_BUS_ADDRESS='unix:path=" + safe_xdg +
            "/bus'";
  if (!lang.empty()) {
    prefix += " --env=LANG='" + SanitizeProxyValue(lang) + "'";
  }
  return prefix + " ";
}

std::string GSettings(const std::string& args, bool* ok) {
  if (InFlatpakSandbox()) {
    return RunCapture(FlatpakHostGSettingsPrefix() + "gsettings " + args, ok);
  }
  return RunCapture(ElevatedHomePrefix() + "gsettings " + args, ok);
}

bool GSettingsAvailable() {
  bool ok = false;
  GSettings("get org.gnome.system.proxy mode", &ok);
  return ok;
}

std::string GSettingsTrim(const std::string& v) {
  std::string s = v;
  while (!s.empty() && (s.back() == '\n' || s.back() == '\r' || s.back() == ' '))
    s.pop_back();
  // strip the single quotes gsettings get wraps values in
  if (s.size() >= 2 && s.front() == '\'' && s.back() == '\'')
    s = s.substr(1, s.size() - 2);
  return s;
}

// ---- v1.0.1: the KDE Plasma backend (kioslaverc [Proxy Settings]) --------
// Firefox (nsUnixSystemProxySettings) and Chromium
// (proxy_config_service_linux.cc) parse exactly these keys under a Plasma
// session; the value format is the Qv2ray-proven "socks://<host> <port>".
// kwriteconfig6/kreadconfig6 for Plasma 6, the *5 pair for Plasma 5.
// (ElevatedHomePrefix — the root-instance HOME pinning — now lives beside
// GSettings above, shared by both backends since v1.0.2.)

// The prefix every KDE tool invocation goes through: inside a Flatpak the
// tools are not in the runtime — `flatpak-spawn --host` runs the HOST's
// tool as the user (org.freedesktop.Flatpak is granted by the manifest).
std::string KdeToolPrefix() {
  return InFlatpakSandbox() ? "flatpak-spawn --host " : std::string();
}

bool KdeWrite(const std::string& key, const std::string& value) {
  const std::string prefix = ElevatedHomePrefix() + KdeToolPrefix();
  const std::string k = SanitizeProxyValue(key);
  const std::string v = SanitizeProxyValue(value);
  bool ok = false;
  for (const char* tool : {"kwriteconfig6", "kwriteconfig5"}) {
    RunCapture(prefix + tool +
                   " --file kioslaverc --group 'Proxy Settings' --key '" + k +
                   "' '" + v + "'",
               &ok);
    if (ok) return true;
  }
  return false;
}

std::string KdeRead(const std::string& key, const std::string& fallback) {
  const std::string prefix = ElevatedHomePrefix() + KdeToolPrefix();
  const std::string k = SanitizeProxyValue(key);
  bool ok = false;
  for (const char* tool : {"kreadconfig6", "kreadconfig5"}) {
    std::string out =
        RunCapture(prefix + tool +
                       " --file kioslaverc --group 'Proxy Settings' --key '" + k +
                       "' --default '" + SanitizeProxyValue(fallback) + "'",
                   &ok);
    if (ok) {
      while (!out.empty() && (out.back() == '\n' || out.back() == '\r')) {
        out.pop_back();
      }
      return out;
    }
  }
  return fallback;
}

// KDE reads kioslaverc only under a Plasma session — on any other desktop
// the file would sit unread forever, so the backend is gated on the session
// hint (and on the tool actually resolving, locally or on the host).
bool KdeBackendAvailable() {
  const char* const desktop = getenv("XDG_CURRENT_DESKTOP");
  const char* const session = getenv("DESKTOP_SESSION");
  const std::string d = desktop != nullptr ? desktop : "";
  const std::string s = session != nullptr ? session : "";
  const bool plasma = d.find("KDE") != std::string::npos ||
                      d.find("Plasma") != std::string::npos ||
                      s.find("plasma") != std::string::npos ||
                      getenv("KDE_SESSION_VERSION") != nullptr;
  if (!plasma) return false;
  const std::string prefix = KdeToolPrefix();
  bool ok = false;
  for (const char* tool : {"kreadconfig6", "kreadconfig5"}) {
    RunCapture(prefix + tool +
                   " --file kioslaverc --group 'Proxy Settings' --key "
                   "ProxyType --default 0",
               &ok);
    if (ok) return true;
  }
  return false;
}

#endif  // !_WIN32

}  // namespace

std::string SetSystemProxy(int port) {
  if (port <= 0 || port > 65535) return "invalid port";
#ifdef _WIN32
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kInetSettingsKey, 0, KEY_READ | KEY_WRITE,
                    &key) != ERROR_SUCCESS) {
    return "cannot open the Internet Settings registry key";
  }
  std::string err;
  do {
    if (!WinProxySaveBackupV2(key)) {
      err = "cannot write the proxy backup file";
      break;
    }
    // r32 (items 10 + 12) — the OS proxy points at the FRONT, not at the
    // core's SOCKS5 listener: WinHTTP (and every Qt app on it — Telegram
    // Desktop's "system proxy") has no SOCKS at all, so the r31 PAC's lone
    // `SOCKS5` entry left them unproxied. The front speaks HTTP CONNECT /
    // absolute-form AND SOCKS5, and counts what it carries.
    std::string front_err;
    const int front = winnet::ProxyFrontStart(port, &front_err);
    if (front <= 0) {
      err = "the system-proxy front did not start: " + front_err;
      break;
    }
    std::string pac_err;
    const int pac_port = winnet::PacServerStart(front, &pac_err);
    if (pac_port <= 0) {
      err = "the PAC server did not start: " + pac_err;
      break;
    }
    // r31 — an auto-config URL (Chromium reads a manual `socks=` as SOCKS4).
    // The query string changes with the port AND with every re-apply so
    // every PAC cache (Chromium keeps one per URL) re-fetches.
    const std::string url = "http://127.0.0.1:" + std::to_string(pac_port) +
                            "/aethone.pac?front=" + std::to_string(front) +
                            "&v=" + std::to_string(++g_pac_version);
    const std::vector<std::string> direct = winnet::PacDirectSuffixes();
    WinProxyState st;
    st.flags = PROXY_TYPE_DIRECT | PROXY_TYPE_PROXY | PROXY_TYPE_AUTO_PROXY_URL;
    st.autoconfig = url;
    // r32 — the manual entries too (the PAC wins wherever it is read;
    // apps that only read ProxyServer get the front's HTTP side), with the
    // local ranges + the [direct] suffixes bypassed.
    st.server = FrontServerString(front);
    st.bypass = BuildProxyBypassList(direct, 256);
    const bool api_ok = WinProxyApply(st);
    // Mirror into the registry values Firefox's / the manual readers use.
    const bool reg_ok = RegWriteString(key, L"AutoConfigURL", url) &&
                        RegWriteString(key, L"ProxyServer", st.server) &&
                        RegWriteString(key, L"ProxyOverride", st.bypass) &&
                        RegWriteDword(key, L"ProxyEnable", 1);
    NotifyWininetSettingsChanged();
    if (!api_ok && !reg_ok) {
      err = "cannot write the proxy settings";
      break;
    }
  } while (false);
  RegCloseKey(key);
  // Phase 2 — a System Proxy session (no routed TUN) meters at the front.
  if (err.empty() && !g_routing_on_tun.load()) {
    if (const auto policy = routing::Current()) {
      TrafficSessionBegin(*policy, true, false);
    }
  }
  return err;
#else
  // v1.0.1 — save EVERY available backend, then set them all: gsettings
  // (GNOME family + Firefox wherever the schema exists) and kioslaverc
  // (KDE Plasma — Firefox/Chromium parse it under Plasma). The backup
  // carries a backend= header per section; a v1 file (no header) restores
  // as gsettings.
  const bool have_gsettings = GSettingsAvailable();
  const bool have_kde = KdeBackendAvailable();
  if (!have_gsettings && !have_kde) {
    return "no supported system-proxy backend on this desktop (neither "
           "gsettings nor KDE's kwriteconfig is usable)";
  }
  std::string backup;
  bool ok = false;
  if (have_gsettings) {
    const std::string mode =
        GSettingsTrim(GSettings("get org.gnome.system.proxy mode", &ok));
    const std::string host =
        GSettingsTrim(GSettings("get org.gnome.system.proxy.socks host", &ok));
    const std::string port_s =
        GSettingsTrim(GSettings("get org.gnome.system.proxy.socks port", &ok));
    backup += "backend=gsettings\nmode=" + mode + "\nsocks-host=" + host +
              "\nsocks-port=" + port_s + "\n";
  }
  if (have_kde) {
    backup += "backend=kde\nkde-proxy-type=" + KdeRead("ProxyType", "0") +
              "\nkde-socks-proxy=" + KdeRead("socksProxy", "") + "\n";
  }
  if (!ProxyFileWrite(ProxyBackupPath(), backup)) {
    return "cannot write the proxy backup file";
  }
  const std::string p = std::to_string(port);
  bool all = true;
  std::string detail;
  if (have_gsettings) {
    GSettings("set org.gnome.system.proxy mode 'manual'", &ok); all = all && ok;
    GSettings("set org.gnome.system.proxy.socks host '127.0.0.1'", &ok); all = all && ok;
    GSettings("set org.gnome.system.proxy.socks port " + p, &ok); all = all && ok;
    GSettings("set org.gnome.system.proxy ignore-hosts \"['localhost', '127.0.0.0/8', '::1']\"", &ok); all = all && ok;
    if (all) {
      // v1.0.2 — the silent-drop guard (the Flatpak lesson): a dconf write
      // can vanish WITHOUT an exit status, so the set is only trusted once
      // a fresh read-back sees it on the desktop that owns the proxy.
      const std::string rb_mode =
          GSettingsTrim(GSettings("get org.gnome.system.proxy mode", &ok));
      const std::string rb_port =
          GSettingsTrim(GSettings("get org.gnome.system.proxy.socks port", &ok));
      if (rb_mode != "manual" || rb_port != p) {
        all = false;
        detail = " — the gsettings writes did not stick (read back mode='" +
                 rb_mode + "' socks-port=" + rb_port + ", expected manual/" +
                 p + ")";
      }
    }
  }
  if (have_kde) {
    // Plasma's manual mode: ProxyType=1 + the "socks://<host> <port>"
    // value Firefox/Chromium parse under a Plasma session.
    all = all && KdeWrite("ProxyType", "1");
    all = all && KdeWrite("socksProxy", "socks://127.0.0.1 " + p);
  }
  if (!all) return "one of the system-proxy writes failed" + detail +
                   " (see the core log)";
  return std::string();
#endif
}

std::string ClearSystemProxy() {
#ifdef _WIN32
  std::string saved;
  const bool had = ProxyFileRead(ProxyBackupPath(), &saved);
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kInetSettingsKey, 0, KEY_READ | KEY_WRITE,
                    &key) != ERROR_SUCCESS) {
    winnet::PacServerStop();
    winnet::ProxyFrontStop();
    return "cannot open the Internet Settings registry key";
  }
  std::string err;
  if (had && BackupField(saved, "format") == "2") {
    WinProxyState st;
    st.flags = static_cast<DWORD>(
        strtoul(BackupField(saved, "flags").c_str(), nullptr, 10));
    if (st.flags == 0) st.flags = PROXY_TYPE_DIRECT;
    st.server = BackupField(saved, "server");
    st.bypass = BackupField(saved, "bypass");
    st.autoconfig = BackupField(saved, "autoconfig");
    if (IsOurAutoConfig(st.autoconfig)) {
      // A crashed earlier session's value can never be the user's own.
      st.autoconfig.clear();
      st.flags &= ~static_cast<DWORD>(PROXY_TYPE_AUTO_PROXY_URL);
    }
    if (!WinProxyApply(st)) err = "cannot restore the saved proxy options";
    RegWriteDword(key, L"ProxyEnable",
                  static_cast<DWORD>(atoi(BackupField(saved, "enable").c_str())));
    const std::string reg_server = BackupField(saved, "regserver");
    if (!reg_server.empty()) {
      RegWriteString(key, L"ProxyServer", reg_server);
    } else {
      // r32 — the user had none: drop the front's manual entry.
      std::string cur;
      if (RegReadString(key, L"ProxyServer", &cur) && IsOurServerString(cur)) {
        RegDeleteValueW(key, L"ProxyServer");
      }
    }
    if (BackupField(saved, "hasoverride") == "1") {
      RegWriteString(key, L"ProxyOverride", BackupField(saved, "regoverride"));
    } else if (BackupField(saved, "hasoverride") == "0") {
      RegDeleteValueW(key, L"ProxyOverride");
    }
    const std::string reg_auto = BackupField(saved, "regautoconfig");
    if (reg_auto.empty() || IsOurAutoConfig(reg_auto)) {
      RegDeleteValueW(key, L"AutoConfigURL");
    } else {
      RegWriteString(key, L"AutoConfigURL", reg_auto);
    }
  } else if (had) {
    // A v4.40 (v1) backup: restore it, and drop any auto-config URL of ours.
    if (!WinProxyApplySavedV1(key, saved)) err = "cannot restore the saved proxy values";
    std::string current;
    if (RegReadString(key, L"AutoConfigURL", &current) && IsOurAutoConfig(current)) {
      RegDeleteValueW(key, L"AutoConfigURL");
    }
  } else {
    // Nothing saved: only undo what is visibly OURS — never touch a proxy
    // the user configured (the v4.40 code disabled ProxyEnable here).
    WinProxyState st;
    if (WinProxyQuery(&st) && IsOurAutoConfig(st.autoconfig)) {
      st.autoconfig.clear();
      st.flags &= ~static_cast<DWORD>(PROXY_TYPE_AUTO_PROXY_URL);
      st.flags |= PROXY_TYPE_DIRECT;
      WinProxyApply(st);
    }
    std::string current;
    if (RegReadString(key, L"AutoConfigURL", &current) && IsOurAutoConfig(current)) {
      RegDeleteValueW(key, L"AutoConfigURL");
    }
  }
  NotifyWininetSettingsChanged();
  RegCloseKey(key);
  // A stale manual entry of ours (an older/crashed session) never survives.
  {
    WinProxyState now;
    if (WinProxyQuery(&now) && IsOurServerString(now.server)) {
      now.server.clear();
      now.flags &= ~static_cast<DWORD>(PROXY_TYPE_PROXY);
      now.flags |= PROXY_TYPE_DIRECT;
      WinProxyApply(now);
    }
    std::string cur;
    if (RegReadString(key, L"ProxyServer", &cur) && IsOurServerString(cur)) {
      RegDeleteValueW(key, L"ProxyServer");
      RegWriteDword(key, L"ProxyEnable", 0);
    }
  }
  FileRemove(ProxyBackupPath());
  winnet::PacServerStop();
  winnet::ProxyFrontStop();
  // Windows parity — a System Proxy session (no TUN) ends here: its routing
  // state goes with it. A TUN session keeps its policy until StopTunnel.
  if (!g_routing_on_tun.load()) {
    routing::Clear();
    if (!g_traffic_on_tun.load()) TrafficSessionEnd();
  }
  return err;
#else
  std::string saved;
  const bool had = ProxyFileRead(ProxyBackupPath(), &saved);
  bool ok = false;
  if (had) {
    // v1.0.1 — restore per backend= section (a file without one is a v1
    // gsettings backup; its keys restore exactly as before). Values are
    // sanitized before they reach a shell argument — the backup file is
    // NOT trusted input.
    std::string backend = "gsettings";
    size_t pos = 0;
    while (pos < saved.size()) {
      size_t nl = saved.find('\n', pos);
      if (nl == std::string::npos) nl = saved.size();
      std::string line = saved.substr(pos, nl - pos);
      pos = nl + 1;
      if (line.rfind("backend=", 0) == 0) {
        backend = SanitizeProxyValue(line.substr(8));
        continue;
      }
      if (backend == "gsettings") {
        if (line.rfind("mode=", 0) == 0) {
          GSettings("set org.gnome.system.proxy mode '" +
                    SanitizeProxyValue(line.substr(5)) + "'", &ok);
        } else if (line.rfind("socks-host=", 0) == 0) {
          GSettings("set org.gnome.system.proxy.socks host '" +
                    SanitizeProxyValue(line.substr(11)) + "'", &ok);
        } else if (line.rfind("socks-port=", 0) == 0) {
          GSettings("set org.gnome.system.proxy.socks port " +
                    SanitizeProxyValue(line.substr(11)), &ok);
        }
      } else if (backend == "kde") {
        if (line.rfind("kde-proxy-type=", 0) == 0) {
          KdeWrite("ProxyType", SanitizeProxyValue(line.substr(16)));
        } else if (line.rfind("kde-socks-proxy=", 0) == 0) {
          KdeWrite("socksProxy", SanitizeProxyValue(line.substr(17)));
        }
      }
    }
  } else {
    // Nothing was saved: put every available backend back to 'no proxy'.
    bool any = false;
    if (GSettingsAvailable()) {
      GSettings("set org.gnome.system.proxy mode 'none'", &ok);
      any = any || ok;
    }
    if (KdeBackendAvailable()) {
      any = KdeWrite("ProxyType", "0") || any;
    }
    if (!any) return "no supported system-proxy backend on this desktop";
  }
  FileRemove(ProxyBackupPath());
  return std::string();
#endif
}

bool SystemProxyBackupExists() {
  std::string saved;
  return ProxyFileRead(ProxyBackupPath(), &saved);
}

std::string SystemProxyHygiene() {
#ifdef _WIN32
  // r32 (item 15) — runs at EVERY process start: an orphaned child core of
  // a crashed/killed earlier instance must not hold the Psiphon/Tor ports
  // and data directory hostage. TGP: an orphaned proxy too (this runs
  // before TgProxyStartup, so there is no supervised one yet).
  ReapChildCores(/*includeTgProxy=*/true);
#endif
  std::string saved;
  if (!ProxyFileRead(ProxyBackupPath(), &saved)) return std::string();
  // A backup file at boot = a previous session died with the proxy set —
  // restore the user's own state right now.
  const std::string err = ClearSystemProxy();
  fprintf(stderr,
          "system-proxy: restored the pre-session OS proxy state at startup "
          "(a previous session left it set; err=\"%s\")\n",
          err.c_str());
  return err;
}

// ---- v4.40: the login auto-start (general settings, desktop only) ---------

#ifdef _WIN32

// r31 — the login auto-start moved from the HKCU Run key to a SCHEDULED
// TASK. aethone.exe carries requireAdministrator (Wintun + WFP), and
// Windows silently skips elevation-requiring Run-key entries at logon
// (no UAC prompt is ever shown for them) — the v4.40 toggle could never
// work. A logon task with RunLevel=HighestAvailable starts the app
// elevated without a prompt. The task XML also clears the battery
// conditions schtasks.exe would otherwise default to (no start on battery)
// and the 72-hour execution limit, and runs at normal priority.
constexpr wchar_t kAutoStartTask[] = L"AETHONE";
constexpr wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";

// Runs `cmdline` hidden and waits (bounded); returns the exit code or -1.
int RunHidden(const std::wstring& cmdline, DWORD timeout_ms = 20000) {
  std::wstring mutable_cmd = cmdline;
  STARTUPINFOW si = {};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi = {};
  if (!CreateProcessW(nullptr, &mutable_cmd[0], nullptr, nullptr, FALSE,
                      CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    return -1;
  }
  DWORD code = static_cast<DWORD>(-1);
  if (WaitForSingleObject(pi.hProcess, timeout_ms) == WAIT_OBJECT_0) {
    GetExitCodeProcess(pi.hProcess, &code);
  } else {
    TerminateProcess(pi.hProcess, 1);
  }
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return static_cast<int>(code);
}

std::wstring SystemTool(const wchar_t* exe) {
  wchar_t dir[MAX_PATH] = {};
  const UINT n = GetSystemDirectoryW(dir, MAX_PATH);
  std::wstring out = n > 0 ? std::wstring(dir, n) : std::wstring(L"C:\\Windows\\System32");
  return L"\"" + out + L"\\" + exe + L"\"";
}

std::wstring XmlEscape(const std::wstring& raw) {
  std::wstring out;
  for (const wchar_t c : raw) {
    switch (c) {
      case L'&': out += L"&amp;"; break;
      case L'<': out += L"&lt;"; break;
      case L'>': out += L"&gt;"; break;
      case L'"': out += L"&quot;"; break;
      case L'\'': out += L"&apos;"; break;
      default: out += c;
    }
  }
  return out;
}

std::wstring EnvW(const wchar_t* name) {
  wchar_t buf[512] = {};
  const DWORD n = GetEnvironmentVariableW(name, buf, 512);
  return (n > 0 && n < 512) ? std::wstring(buf, n) : std::wstring();
}

void RemoveLegacyRunEntry() {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kRunKey, 0, KEY_SET_VALUE, &key) ==
      ERROR_SUCCESS) {
    RegDeleteValueW(key, L"AETHONE");
    RegCloseKey(key);
  }
}

bool AutoStartIsEnabled() {
  return RunHidden(SystemTool(L"schtasks.exe") + L" /Query /TN \"" +
                   kAutoStartTask + L"\"") == 0;
}

std::string SetAutoStart(bool enabled) {
  RemoveLegacyRunEntry();  // the v4.40 entry never worked elevated
  if (!enabled) {
    const int rc = RunHidden(SystemTool(L"schtasks.exe") + L" /Delete /TN \"" +
                             kAutoStartTask + L"\" /F");
    return (rc == 0 || !AutoStartIsEnabled())
               ? std::string()
               : "cannot delete the logon task (schtasks rc=" +
                     std::to_string(rc) + ")";
  }
  wchar_t self[32768] = {};
  const DWORD len = GetModuleFileNameW(nullptr, self, 32767);
  if (len == 0) return "cannot resolve the executable path";
  const std::wstring exe(self, len);
  const std::wstring dir = exe.substr(0, exe.find_last_of(L"\\/"));
  std::wstring user = EnvW(L"USERNAME");
  const std::wstring domain = EnvW(L"USERDOMAIN");
  if (!domain.empty() && !user.empty()) user = domain + L"\\" + user;
  if (user.empty()) return "cannot resolve the current user name";
  const std::wstring xml =
      L"<?xml version=\"1.0\" encoding=\"UTF-16\"?>\r\n"
      L"<Task version=\"1.2\" "
      L"xmlns=\"http://schemas.microsoft.com/windows/2004/02/mit/task\">\r\n"
      L"  <RegistrationInfo><Description>AETHONE login start</Description>"
      L"</RegistrationInfo>\r\n"
      L"  <Triggers><LogonTrigger><Enabled>true</Enabled><UserId>" +
      XmlEscape(user) +
      L"</UserId><Delay>PT10S</Delay></LogonTrigger></Triggers>\r\n"
      L"  <Principals><Principal id=\"Author\"><UserId>" + XmlEscape(user) +
      L"</UserId><LogonType>InteractiveToken</LogonType>"
      L"<RunLevel>HighestAvailable</RunLevel></Principal></Principals>\r\n"
      L"  <Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>"
      L"<DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>"
      L"<StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>"
      L"<AllowHardTerminate>true</AllowHardTerminate>"
      L"<StartWhenAvailable>false</StartWhenAvailable>"
      L"<ExecutionTimeLimit>PT0S</ExecutionTimeLimit>"
      L"<Priority>5</Priority></Settings>\r\n"
      L"  <Actions Context=\"Author\"><Exec><Command>" + XmlEscape(exe) +
      L"</Command><Arguments>--autostart</Arguments><WorkingDirectory>" +
      XmlEscape(dir) + L"</WorkingDirectory></Exec></Actions>\r\n"
      L"</Task>\r\n";
  wchar_t tmp_dir[MAX_PATH] = {};
  if (GetTempPathW(MAX_PATH, tmp_dir) == 0) return "no temp directory";
  const std::wstring xml_path = std::wstring(tmp_dir) + L"aethone-logon-task.xml";
  FILE* f = _wfopen(xml_path.c_str(), L"wb");
  if (f == nullptr) return "cannot write the task definition";
  const unsigned char bom[2] = {0xFF, 0xFE};  // UTF-16LE, as declared
  fwrite(bom, 1, 2, f);
  fwrite(xml.data(), sizeof(wchar_t), xml.size(), f);
  fclose(f);
  const int rc = RunHidden(SystemTool(L"schtasks.exe") + L" /Create /F /TN \"" +
                           kAutoStartTask + L"\" /XML \"" + xml_path + L"\"");
  DeleteFileW(xml_path.c_str());
  return rc == 0 ? std::string()
                 : "cannot register the logon task (schtasks rc=" +
                       std::to_string(rc) + ")";
}

#else  // Linux: the freedesktop autostart .desktop

std::string AutoStartDesktopPath() {
  // v4.40 — the app runs ELEVATED on Linux (the v4.39 root-from-start
  // model), so $HOME is root's — the login autostart must land in the
  // DESKTOP session user's config. Polkit hands the original user over in
  // SUDO_USER; without it we fall back to $HOME (a normal-user run).
  const char* sudo_user = getenv("SUDO_USER");
  std::string base;
  if (sudo_user != nullptr && sudo_user[0] != '\0') {
    const passwd* pw = getpwnam(sudo_user);
    if (pw != nullptr && pw->pw_dir != nullptr) {
      base = std::string(pw->pw_dir) + "/.config";
    }
  }
  if (base.empty()) {
    const char* config = getenv("XDG_CONFIG_HOME");
    base = (config != nullptr && config[0] != '\0')
               ? std::string(config)
               : std::string(getenv("HOME") ? getenv("HOME") : "/root") +
                     "/.config";
  }
  return base + "/autostart/aethone.desktop";
}

bool AutoStartIsEnabled() {
  std::string data;
  return ProxyFileRead(AutoStartDesktopPath(), &data);
}

std::string SetAutoStart(bool enabled) {
  const std::string path = AutoStartDesktopPath();
  if (!enabled) {
    FileRemove(path);
    return std::string();
  }
  const DesktopPaths& p = Paths();
  const std::string entry =
      "[Desktop Entry]\n"
      "Type=Application\n"
      "Name=AETHONE\n"
      "Exec=" + p.exeDir + "/aethone\n"
      "Icon=com.chakcaad.aethone\n"
      "Terminal=false\n"
      "X-GNOME-Autostart-enabled=true\n";
  std::string dir = path;
  const size_t slash = dir.rfind('/');
  if (slash != std::string::npos) {
    dir.resize(slash);
    MkDirAll(dir);
  }
  return ProxyFileWrite(path, entry) ? std::string()
                                     : "cannot write " + path;
}

#endif  // !_WIN32


// ---- Windows parity: the routing engine surface --------------------------

void SetRoutingConfig(const std::string& hybridJson, const std::string& appMode,
                      const std::vector<std::string>& apps, int defaultPort) {
#ifdef _WIN32
  routing::RoutingConfig cfg;
  cfg.hybridJson = hybridJson;
  cfg.appMode = routing::AppModeFromName(appMode);
  cfg.apps = apps;
  cfg.defaultPort = defaultPort;
  {
    std::lock_guard<std::mutex> lock(g_routes_text_mutex);
    cfg.routesText = g_routes_text;
  }
  routing::Install(cfg);
  const auto p = routing::Current();
  fprintf(stderr,
          "routing: policy installed (profile=%s, tunnels=%zu, rules=%zu, "
          "rejected=%zu, apps=%s/%zu)\n",
          p->profile().empty() ? "-" : p->profile().c_str(), p->tunnels().size(),
          p->activeRules(), p->rejected().size(), appMode.c_str(), apps.size());
#else
  (void)hybridJson;
  (void)appMode;
  (void)apps;
  (void)defaultPort;
#endif
}

std::string HybridRoutingUpdate(const std::string& policyJson) {
#ifdef _WIN32
  routing::Json probe;
  if (!routing::ParseJson(policyJson, &probe) || probe.type != routing::Json::Type::kObject) {
    return "invalid-policy";
  }
  return routing::UpdateHybrid(policyJson);
#else
  (void)policyJson;
  return "unsupported";
#endif
}

std::string RoutingStatusJson() {
#ifdef _WIN32
  bool live = false;
  {
    std::lock_guard<std::mutex> lock(g_tunnel_mutex);
    live = g_tunnel.up && g_routing_on_tun.load();
  }
  live = live || (winnet::ProxyFrontPort() > 0 && SystemProxyBackupExists());
  return routing::StatusJson(live);
#else
  return "{\"live\":false,\"appRoutingSupported\":false}";
#endif
}

// ---- Phase 2: Traffic Analytics + environment surface ----------------------

#ifdef _WIN32
namespace {  // the sampler's forward-declared helper (same unnamed namespace)
void TunUpstream(int64_t* up, int64_t* down) {
  *up = *down = -1;
  // try_lock: StopTunnel holds the tunnel lock while it joins the sampler.
  std::unique_lock<std::mutex> lock(g_tunnel_mutex, std::try_to_lock);
  if (!lock.owns_lock()) return;
  if (!g_tunnel.up || g_tunnel.engine == nullptr || !g_zeptun.stats) return;
  ZeptunStats st{};
  if (g_zeptun.stats(g_tunnel.engine, &st) != ZEPTUN_OK) return;
  *up = static_cast<int64_t>(st.upstream_tx_bytes);
  *down = static_cast<int64_t>(st.upstream_rx_bytes);
}
}  // namespace
#endif

void SetAnalyticsProfile(const std::string& profile) {
#ifdef _WIN32
  std::lock_guard<std::mutex> lock(g_traffic_thread_mutex);
  g_analytics_profile = profile;
#else
  (void)profile;
#endif
}

std::string TrafficQueryJson(const std::string& query) {
#ifdef _WIN32
  TrafficLoadOnce();
  return g_traffic.QueryJson(query);
#else
  (void)query;
  return "";
#endif
}

std::string TrafficLiveJson() {
#ifdef _WIN32
  TrafficLoadOnce();
  return g_traffic.LiveJson();
#else
  return "{\"running\":false,\"enabled\":false}";
#endif
}

std::string TrafficConfigure(int enabled, int domains, int retentionDays) {
#ifdef _WIN32
  TrafficLoadOnce();
  if (enabled >= 0) g_traffic.enabled = enabled != 0;
  if (domains >= 0) g_traffic.domains = domains != 0;
  if (retentionDays >= 0) g_traffic.retentionDays = retentionDays > 3650 ? 3650 : retentionDays;
  if (enabled >= 0 || domains >= 0 || retentionDays >= 0) {
    g_traffic.Prune(NowMs());
    // The config lives in the same file: write it now.
    const std::string text = g_traffic.Serialize();
    const std::wstring tmp = TrafficPathW(".tmp");
    if (FILE* f = _wfopen(tmp.c_str(), L"wb")) {
      const bool ok = fwrite(text.data(), 1, text.size(), f) == text.size();
      fclose(f);
      if (ok) MoveFileExW(tmp.c_str(), TrafficPathW("").c_str(), MOVEFILE_REPLACE_EXISTING);
    }
  }
  return g_traffic.ConfigJson();
#else
  (void)enabled;
  (void)domains;
  (void)retentionDays;
  return "{\"enabled\":false,\"domains\":false,\"retentionDays\":0,\"appAttribution\":false}";
#endif
}

void TrafficClear() {
#ifdef _WIN32
  TrafficLoadOnce();
  g_traffic.Clear();
  TrafficSave();
#endif
}

std::string TrafficExport(const std::string& format) {
#ifdef _WIN32
  TrafficLoadOnce();
  return format == "json" ? g_traffic.ExportJson() : g_traffic.ExportCsv();
#else
  (void)format;
  return "";
#endif
}

std::string AppLabelOf(const std::string& path) {
#ifdef _WIN32
  return winnet::AppLabel(path);
#else
  return path;
#endif
}

std::vector<DesktopAppInfo> ListInstalledApps() {
  std::vector<DesktopAppInfo> out;
#ifdef _WIN32
  for (const auto& a : winnet::ListDesktopApps()) {
    out.push_back(DesktopAppInfo{a.path, a.label, a.system, a.running});
  }
#endif
  return out;
}

// ---- Kill Switch stage 2 — the protection surface -----------------------

void SetGuardCores(const std::vector<std::string>& names, bool declared) {
#ifdef _WIN32
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  g_guard_cores = names;
  g_guard_cores_declared = declared;
#else
  (void)names;
  (void)declared;
#endif
}

std::string SetKillSwitch(bool on) {
#ifdef _WIN32
  std::lock_guard<std::mutex> tunnel_lock(g_tunnel_mutex);
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  g_kill_switch_stored = true;
  const bool up = g_tunnel.up;
  const uint64_t luid = up ? winnet::TunAdapterLuid() : 0;
  const guardlife::Step step = g_guard_life.OnKillSwitch(on, up, luid);
  fprintf(stderr, "guard: kill switch %s -> %s\n", on ? "on" : "off",
          guardlife::StepName(step));
  std::string err;
  if (!RunGuardStep(step, &err)) return err;
  if (step == guardlife::Step::kArm) {
    // Armed for a live session: its TUN permit was part of the arm.
    g_guard_life.TunResult(true, luid, "");
  }
  return g_guard_life.lastError();
#else
  (void)on;
  return "the Kill Switch guard is Windows-only on desktop";
#endif
}

void GuardTerminalFailure() {
#ifdef _WIN32
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  g_guard_life.OnTerminalFailure();
#endif
}

void GuardSystemProxySession() {
#ifdef _WIN32
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  const guardlife::Step step = g_guard_life.OnSystemProxySession();
  if (step != guardlife::Step::kNone) {
    fprintf(stderr, "guard: System Proxy session — the Kill Switch is Tunnel-only, guard released\n");
  }
  RunGuardStep(step, nullptr);
#endif
}

ProtectionInfo ReadProtection() {
  ProtectionInfo out;
#ifdef _WIN32
  bool running = false;
  {
    std::lock_guard<std::mutex> lock(g_tunnel_mutex);
    running = g_tunnel.up && g_tunnel.engine != nullptr;
  }
  guardlife::GuardReport g;
  winguard::Snapshot(&g.installed, &g.lost, &g.lastError);
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  const guardlife::Status st = g_guard_life.Derive(g, running);
  out.state = st.state;
  out.level = st.level;
  out.killSwitch = st.killSwitch;
  out.killSwitchSource = g_kill_switch_stored ? "stored" : "default";
  out.guard = st.guard;
  out.holdReason = st.holdReason;
  out.error = st.error;
  out.tunSession = running;
  out.tunHold = st.tunHold;
  out.blocking = st.blocking;
  out.lost = st.guard == "lost";
#endif
  return out;
}

// S3.6: the channel's error answer, {"error":reason} (reason JSON-escaped)
static std::string SdmErrorJson(const std::string& reason) {
  std::string o = "{\"error\":\"";
  for (const char ch : reason) {
    const unsigned char c = static_cast<unsigned char>(ch);
    if (c == '"' || c == '\\') {
      o += '\\';
      o += ch;
    } else if (c < 0x20) {
      o += '?';
    } else {
      o += ch;
    }
  }
  return o + "\"}";
}

// ---- r31: lifecycle hygiene + the Windows bypass relay ------------------

#ifdef _WIN32
namespace {
// ---- SDM S3.5 — the planner thread ----------------------------------------
// Every kSdmCycleMs (and at once after a user change): read the session
// path / network / measurement health, run one controller cycle (S1
// evaluate + S3 plan, published as an immutable snapshot the hooks read),
// save the configuration when it changed, and — D6, when switched on — ask
// zeptun to re-check the open flows of a newly blocked app. All file I/O of
// the quota feature happens here, never on the engine / front threads.
constexpr int kSdmCycleMs = 5000;
std::thread g_sdm_planner;
std::mutex g_sdm_wake_mutex;
std::condition_variable g_sdm_wake;
bool g_sdm_wake_flag = false;           // guarded by g_sdm_wake_mutex
std::atomic<bool> g_sdm_planner_stop{false};
std::atomic<int64_t> g_sdm_proxy_seen_since{0};
std::atomic<int64_t> g_sdm_last_cycle_us{0};
std::atomic<int64_t> g_sdm_max_cycle_us{0};
std::atomic<uint64_t> g_sdm_save_failures{0};

void SdmWake() {
  {
    std::lock_guard<std::mutex> lk(g_sdm_wake_mutex);
    g_sdm_wake_flag = true;
  }
  g_sdm_wake.notify_all();
}

uint64_t g_sdm_seen_flushes = 0;   // guarded by g_sdm_mutex
int g_sdm_seen_path_key = -1;       // guarded by g_sdm_mutex
int64_t g_sdm_last_full_at = 0;     // guarded by g_sdm_mutex
std::atomic<uint64_t> g_sdm_cycles_skipped{0};

// one cycle; the caller holds g_sdm_mutex (the service cannot go away).
// Without `force` a full pass runs only when its inputs can have changed:
// a new service flush (the figures move only then), a path / hook change,
// or 30 s since the last pass (grants ending, window roll-over). Otherwise
// only the network of the moment is re-published (cheap).
bool SdmCycleLocked(bool force) {
  if (!g_sdm || !g_sdm_ctl_active.load()) return false;
  const auto t0 = std::chrono::steady_clock::now();
  sdm::CycleInput in;
  in.now = sdm::win::NowMs();
  bool tunUp = g_sdm_tun_hook.load();
  {
    std::unique_lock<std::mutex> tl(g_tunnel_mutex, std::try_to_lock);
    if (tl.owns_lock()) tunUp = tunUp || g_tunnel.up;
  }
  const bool proxyOn = winnet::ProxyFrontPort() > 0;
  in.path = tunUp ? sdm::Path::kTun : proxyOn ? sdm::Path::kProxy : sdm::Path::kOff;
  in.tunCallbackInstalled = g_sdm_tun_hook.load();
  in.tunOwnerIpv6 = true;  // FlowOwnerPathStrict covers family 6 (the D5 switch decides use)
  in.revalidateBound = g_sdm_reval_bound.load();
  const sdm::win::ServiceStats st = g_sdm->Stats();
  in.net = st.net;
  const int pathKey = static_cast<int>(in.path) * 4 + (in.tunCallbackInstalled ? 2 : 0) + (in.revalidateBound ? 1 : 0);
  if (!force && st.flushes == g_sdm_seen_flushes && pathKey == g_sdm_seen_path_key &&
      in.now - g_sdm_last_full_at < 30000 && in.now >= g_sdm_last_full_at) {
    SdmCtl().PublishNet(in.net);
    g_sdm_cycles_skipped.fetch_add(1);
    return false;
  }
  g_sdm_seen_flushes = st.flushes;
  g_sdm_seen_path_key = pathKey;
  g_sdm_last_full_at = in.now;
  in.figuresSeq = st.flushes + 1;  // S3.6 adaptive flush: growth only from a new flush
  in.health.etwRunning = st.etwRunning;
  in.health.ledgerRunning = g_traffic_on_tun.load();
  in.health.storeDegraded = st.storeDegraded;
  in.health.coveredUntil = g_sdm->CoveredUntil();
  // apps ETW saw going around the System Proxy this session (partial coverage)
  if (in.path == sdm::Path::kProxy) {
    int64_t since = g_sdm_proxy_since.load();
    if (since <= 0) {
      int64_t expected = 0;
      g_sdm_proxy_seen_since.compare_exchange_strong(expected, in.now);
      since = g_sdm_proxy_seen_since.load();
    }
    if (st.etwRunning) {
      for (const auto& a : g_sdm->DirectApps(since, 64 * 1024)) in.proxyBypassers.insert(a.first);
    }
  } else {
    g_sdm_proxy_seen_since.store(0);
  }
  sdm::Controller& c = SdmCtl();
  c.PublishNet(in.net);
  sdm::win::OsTz tz;
  sdm::win::Service* svc = g_sdm.get();
  const sdm::CycleOutcome out =
      c.RunCycle(in, [svc](const sdm::Rule& r, int64_t now) { return svc->Query(r, now); }, tz);
  std::string err;
  if (!c.Save(&err)) {
    g_sdm_save_failures.fetch_add(1);
    fprintf(stderr, "sdm: quota config not saved (%s)\n", err.c_str());
  }
  const int64_t us =
      std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - t0).count();
  g_sdm_last_cycle_us.store(us);
  if (us > g_sdm_max_cycle_us.load()) g_sdm_max_cycle_us.store(us);
  // TGP: the supervisor re-reads the proxy's verdict now (stop + hold on a
  // new block, restart on a release) — a wake only, never blocking here
  tgproxy::OnQuotaCycle();
  return out.newBlocks;
}

// D6: end the open flows of a newly blocked app (owner-certain only). Never
// waits on the tunnel lock (a bring-up can hold it for seconds): retried at
// the next cycle instead.
void SdmRevalidateIfNeeded(bool newBlocks) {
  if (newBlocks) g_sdm_reval_pending.store(true);
  if (!g_sdm_reval_pending.load()) return;
  if (!SdmCtl().EndOpenFlowsWanted() || !g_sdm_reval_bound.load() || !g_zeptun.revalidate_flows) {
    g_sdm_reval_pending.store(false);
    return;
  }
  std::unique_lock<std::mutex> tl(g_tunnel_mutex, std::try_to_lock);
  if (!tl.owns_lock()) return;
  if (g_tunnel.engine != nullptr && g_tunnel.up) g_zeptun.revalidate_flows(g_tunnel.engine);
  g_sdm_reval_pending.store(false);
}

// S3.6 adaptive flush: 15 s normally, kSdmNearCapFlushSeconds while an
// enforced BLOCK rule is near its cap (Controller::NearCap). Only the
// measuring cadence changes — never the decision (D3). The service wakes
// the planner after each flush, so a fresh figure is planned at once.
constexpr int kSdmFlushSeconds = 15;
constexpr int kSdmNearCapFlushSeconds = 5;
void SdmAdaptFlushLocked() {
  if (!g_sdm) return;
  const bool nearCap = g_sdm_ctl_active.load() && SdmCtl().NearCap();
  if (nearCap) g_sdm_fast_flush_cycles.fetch_add(1, std::memory_order_relaxed);
  const int f = nearCap ? kSdmNearCapFlushSeconds : kSdmFlushSeconds;
  g_sdm->SetFlushSeconds(f);
  g_sdm_flush_seconds_now.store(f);
  // S3.9 cap watch: record as soon as a scoped app's unrecorded bytes reach
  // what is left to its cap (only WHEN figures are recorded changes — D3)
  const std::map<std::string, int64_t> headroom =
      g_sdm_ctl_active.load() ? SdmCtl().CapHeadroom() : std::map<std::string, int64_t>();
  g_sdm->SetCapWatch(headroom);
  g_sdm_watched_apps.store(static_cast<int>(headroom.size()));
}

void SdmPlannerLoop() {
  for (;;) {
    {
      std::unique_lock<std::mutex> lk(g_sdm_wake_mutex);
      g_sdm_wake.wait_for(lk, std::chrono::milliseconds(kSdmCycleMs),
                          [] { return g_sdm_wake_flag || g_sdm_planner_stop.load(); });
      g_sdm_wake_flag = false;
    }
    if (g_sdm_planner_stop.load()) break;
    bool newBlocks = false;
    {
      std::lock_guard<std::mutex> lock(g_sdm_mutex);
      newBlocks = SdmCycleLocked(false);
      SdmAdaptFlushLocked();
    }
    SdmRevalidateIfNeeded(newBlocks);
  }
}

// S3.6 — one user change, serialized with SdmStart / SdmStop and the
// planner: under g_sdm_mutex the service is checked to be running, the
// change applied, one forced cycle run (so the answer already reflects
// it) and the state read — all before SdmStop can clear the hooks and save.
// A change that finds the service stopped is refused ("not-running") and
// touches nothing; a change can never land after the final save.
// `apply` returns "" when done, else the reason. Returns the channel answer:
// the new state JSON, or {"error":reason}.
template <typename F>
std::string SdmMutate(F apply) {
  std::string answer;
  bool newBlocks = false;
  {
    std::lock_guard<std::mutex> lock(g_sdm_mutex);
    if (!g_sdm || !g_sdm_ctl_active.load()) return SdmErrorJson("not-running");
    const std::string err = apply();
    if (!err.empty()) return SdmErrorJson(err);
    newBlocks = SdmCycleLocked(true);
    SdmAdaptFlushLocked();
    answer = SdmQuotaStateJson();
  }
  if (newBlocks) g_sdm_reval_pending.store(true);
  SdmWake();
  return answer;
}

std::string LowerAscii(std::string v) {
  for (char& ch : v) {
    if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
  }
  return v;
}
}  // namespace
#endif

void SdmStart() {
#ifdef _WIN32
  std::lock_guard<std::mutex> lock(g_sdm_mutex);
  if (g_sdm) return;
  sdm::win::ServiceConfig cfg;
  cfg.storePath = Paths().filesDir + "\\sdm_usage.tsv";
  cfg.tunAliasPrefix = "";  // Wintun is a software adapter: never an uplink
  // S3.5: a quota decision is only as fresh as the last flush — 15 s keeps
  // the overshoot past a cap small (was 60 s; the flush is in-memory)
  cfg.flushSeconds = kSdmFlushSeconds;  // S3.6: 5 s near a cap (SdmAdaptFlushLocked)
  // AETHONE's own processes: this exe and every bundled exe beside it (the
  // cores). Their upstream bytes carry other apps' traffic: overhead.
  wchar_t self[MAX_PATH];
  const DWORD n = GetModuleFileNameW(nullptr, self, MAX_PATH);
  if (n > 0 && n < MAX_PATH) cfg.overheadApps.insert(sdm::NormalizeAppId(WideToUtf8(self, n)));
  WIN32_FIND_DATAW fd;
  const std::wstring pattern = Utf8ToWide(Paths().exeDir + "\\*.exe");
  HANDLE h = FindFirstFileW(pattern.c_str(), &fd);
  if (h != INVALID_HANDLE_VALUE) {
    do {
      const std::string id = sdm::NormalizeAppId(Paths().exeDir + "\\" + WideToUtf8(fd.cFileName, wcslen(fd.cFileName)));
      if (!id.empty()) cfg.overheadApps.insert(id);
    } while (FindNextFileW(h, &fd));
    FindClose(h);
  }
  // TGP: the Telegram Proxy is NOT overhead and NOT protected — its own
  // upstream bytes are its identity (it lives in a subfolder the glob does
  // not reach; excluded explicitly so a later glob change cannot regress)
  const std::string tgpId = sdm::NormalizeAppId(Paths().tgProxyBin);
  if (!tgpId.empty()) cfg.overheadApps.erase(tgpId);
  g_sdm.reset(new sdm::win::Service());
  std::string err;
  g_sdm->Start(cfg, &err);
  if (!err.empty()) fprintf(stderr, "sdm: measuring without ETW (%s): Ledger lower bound only\n", err.c_str());
  g_traffic.sdmTap = &SdmLedgerTap;
  g_sdm_live.store(g_sdm.get());
  if (g_traffic_on_tun.load()) g_sdm->SetLedgerRunning(true);
  // ---- S3.5: quotas ----
  wchar_t win[MAX_PATH];
  const UINT wn = GetWindowsDirectoryW(win, MAX_PATH);
  std::string winDir = (wn > 0 && wn < MAX_PATH) ? LowerAscii(WideToUtf8(win, wn)) : std::string("c:\\windows");
  if (winDir.empty() || winDir.back() != '\\') winDir += "\\";
  SdmCtl().Init(Paths().filesDir + "\\sdm_config.tsv", cfg.overheadApps, sdm::CriticalApps(winDir), sdm::win::NowMs());
  // S3.8: D5 / D6 written ON by an S3.5 / S3.6 build are switched off here
  // (not approved in this build; the history records it)
  if (SdmCtl().ClearUnapproved(sdm::win::NowMs())) fprintf(stderr, "sdm: D5/D6 not approved: switched off\n");
  // TGP: the proxy's quota block is path-independent (sdm_policy kSidecar)
  if (!tgpId.empty()) SdmCtl().SetSidecars({tgpId});
  winnet::SetFrontQuota(&SdmFrontQuota);
  g_sdm_ctl_active.store(true);
  g_sdm_planner_stop.store(false);
  SdmCycleLocked(true);  // the first plan (a held verdict is back before any flow)
  SdmAdaptFlushLocked();
  g_sdm->SetFlushListener(&SdmWake);  // plan each fresh flush at once (S3.6)
  g_sdm_planner = std::thread(SdmPlannerLoop);
#endif
}

void SdmStop() {
#ifdef _WIN32
  {
    std::lock_guard<std::mutex> lock(g_sdm_mutex);
    if (!g_sdm) return;
    // hooks first: nothing is refused once the service is going away
    g_sdm_ctl_active.store(false);
    winnet::SetFrontQuota(nullptr);
    g_sdm_live.store(nullptr);
  }
  // S3.6: no thread may still be inside the service when it is destroyed
  while (g_sdm_live_users.load() != 0) std::this_thread::yield();
  if (g_sdm_planner.joinable()) {
    g_sdm_planner_stop.store(true);
    SdmWake();
    g_sdm_planner.join();
  }
  std::lock_guard<std::mutex> lock(g_sdm_mutex);
  std::string err;
  SdmCtl().Save(&err);
  // the tap stays set: it reads g_sdm_live (now null) inside SdmWithLive,
  // and every user that saw the old pointer has drained above
  g_sdm->SetFlushListener(nullptr);
  g_sdm->Stop();
  g_sdm.reset();
#endif
}

// ---- SDM S3.5 — the quota surface (sdm* channel methods) --------------------
std::string SdmQuotaStateJson() {
#ifdef _WIN32
  if (!g_sdm_ctl_active.load()) return "{\"ready\":false}";
  std::string j = SdmCtl().StateJson();
  if (j.size() < 2 || j.back() != '}') return j;
  j.pop_back();
  char buf[512];
  snprintf(buf, sizeof(buf),
           ",\"engine\":{\"tunRefused\":%llu,\"frontRefused\":%llu,\"openFlowsEnded\":%llu,\"ownerUnknown\":%llu,"
           "\"revalidateBound\":%s,\"tunHook\":%s,\"cycleUs\":%lld,\"maxCycleUs\":%lld,\"cycles\":%llu,"
           "\"saveFailures\":%llu,\"skipped\":%llu,\"flushSeconds\":%d,\"fastFlushCycles\":%llu,\"watchedApps\":%d}}",
           static_cast<unsigned long long>(g_sdm_tun_refused.load()),
           static_cast<unsigned long long>(g_sdm_front_refused.load()),
           static_cast<unsigned long long>(g_sdm_reval_killed.load()),
           static_cast<unsigned long long>(g_sdm_owner_unknown.load()), g_sdm_reval_bound.load() ? "true" : "false",
           g_sdm_tun_hook.load() ? "true" : "false", static_cast<long long>(g_sdm_last_cycle_us.load()),
           static_cast<long long>(g_sdm_max_cycle_us.load()), static_cast<unsigned long long>(SdmCtl().cycles()),
           static_cast<unsigned long long>(g_sdm_save_failures.load()),
           static_cast<unsigned long long>(g_sdm_cycles_skipped.load()), g_sdm_flush_seconds_now.load(),
           static_cast<unsigned long long>(g_sdm_fast_flush_cycles.load()), g_sdm_watched_apps.load());
  // TGP: the proxy's app entries carry "kind":"telegram-proxy"
  return tgproxy::TagAppKind(j + buf, tgproxy::AppId(), tgproxy::kKind);
#else
  return "{\"ready\":false}";
#endif
}

std::string SdmOverviewJson(const std::string& period, int weekStart, int days) {
#ifdef _WIN32
  std::lock_guard<std::mutex> lock(g_sdm_mutex);
  if (!g_sdm) return "{\"running\":false}";
  return tgproxy::TagAppKind(g_sdm->OverviewJson(period, weekStart, days, sdm::win::NowMs()), tgproxy::AppId(),
                             tgproxy::kKind);
#else
  (void)period;
  (void)weekStart;
  (void)days;
  return "{\"running\":false}";
#endif
}

std::string SdmQuotaHistoryJson(const std::string& app, int limit) {
#ifdef _WIN32
  if (!g_sdm_ctl_active.load()) return "[]";
  return SdmCtl().HistoryJson(app, static_cast<size_t>(limit > 0 && limit <= 500 ? limit : 100));
#else
  (void)app;
  (void)limit;
  return "[]";
#endif
}

std::string SdmUpsertRuleJson(const SdmRuleInput& in) {
#ifdef _WIN32
  sdm::Rule r;
  r.id = in.id;
  r.app = in.app;
  r.limitBytes = in.limitBytes;
  if (in.id.empty()) return SdmErrorJson("id");
  if (in.app.empty()) return SdmErrorJson("app");
  if (in.limitBytes <= 0) return SdmErrorJson("limit");
  if (!sdm::ParsePeriod(in.period, &r.period)) return SdmErrorJson("period");
  if (!sdm::ParseNet(in.net.empty() ? "ANY" : in.net, &r.net)) return SdmErrorJson("net");
  if (!sdm::ParseCost(in.cost.empty() ? "ANY" : in.cost, &r.cost)) return SdmErrorJson("cost");
  if (!sdm::ParseAction(in.action, &r.action)) return SdmErrorJson("action");
  r.enabled = in.enabled;
  r.startDay = in.startDay;
  r.weekStart = in.weekStart;
  r.customFrom = in.customFrom;
  r.customTo = in.customTo;
  if (!in.thresholds.empty()) r.thresholds = in.thresholds;
  return SdmMutate([&r]() { return SdmCtl().UpsertRule(r, sdm::win::NowMs()); });
#else
  (void)in;
  return SdmErrorJson("unsupported");
#endif
}

std::string SdmRuleOpJson(const std::string& op, const std::string& id, int64_t value) {
#ifdef _WIN32
  if (op != "delete" && op != "enable" && op != "pause" && op != "cancelGrant") return SdmErrorJson("op");
  return SdmMutate([&]() -> std::string {
    const int64_t now = sdm::win::NowMs();
    bool ok = false;
    if (op == "delete") ok = SdmCtl().DeleteRule(id, now);
    else if (op == "enable") ok = SdmCtl().SetEnabled(id, value != 0, now);
    else if (op == "pause") ok = SdmCtl().Pause(id, value, now);
    else ok = SdmCtl().CancelGrant(value, now);
    return ok ? "" : (op == "cancelGrant" ? "no-such-grant" : "no-such-rule");
  });
#else
  (void)op;
  (void)id;
  (void)value;
  return SdmErrorJson("unsupported");
#endif
}

std::string SdmGrantJson(const std::string& ruleId, const std::string& kind, int64_t extraBytes) {
#ifdef _WIN32
  return SdmMutate([&]() -> std::string {
    sdm::win::OsTz tz;
    return SdmCtl().AddGrant(ruleId, kind, extraBytes, sdm::win::NowMs(), tz) != 0 ? "" : "grant-refused";
  });
#else
  (void)ruleId;
  (void)kind;
  (void)extraBytes;
  return SdmErrorJson("unsupported");
#endif
}

std::string SdmSetExemptJson(const std::vector<std::string>& apps) {
#ifdef _WIN32
  return SdmMutate([&]() -> std::string {
    SdmCtl().SetExempt(std::set<std::string>(apps.begin(), apps.end()), sdm::win::NowMs());
    return "";
  });
#else
  (void)apps;
  return SdmErrorJson("unsupported");
#endif
}

std::string SdmSetScopeJson(const std::vector<std::string>& apps) {
#ifdef _WIN32
  return SdmMutate([&]() -> std::string {
    return SdmCtl().SetScope(std::set<std::string>(apps.begin(), apps.end()), sdm::win::NowMs());
  });
#else
  (void)apps;
  return SdmErrorJson("unsupported");
#endif
}

std::string SdmSetSwitchesJson(int enforce, int atLeastMayBlock, int holdVerified, int ipv6Owner, int endOpenFlows) {
#ifdef _WIN32
  return SdmMutate([&]() -> std::string {
    // a switch the caller did not name (-1) keeps its current value
    sdm::EnforceSwitches s = SdmCtl().Switches();
    if (enforce >= 0) s.enforce = enforce != 0;
    if (atLeastMayBlock >= 0) s.lowerBoundMayBlock = atLeastMayBlock != 0;
    if (holdVerified >= 0) s.holdVerifiedVerdicts = holdVerified != 0;
    if (ipv6Owner >= 0) s.ipv6Owner = ipv6Owner != 0;
    if (endOpenFlows >= 0) s.endOpenFlows = endOpenFlows != 0;
    // S3.8: D5 / D6 are not approved — refused as a whole, nothing changed
    const std::string refused = sdm::UnapprovedSwitch(s);
    if (!refused.empty()) return refused;
    SdmCtl().SetSwitches(s, sdm::win::NowMs());
    return "";
  });
#else
  (void)enforce;
  (void)atLeastMayBlock;
  (void)holdVerified;
  (void)ipv6Owner;
  (void)endOpenFlows;
  return SdmErrorJson("unsupported");
#endif
}

#ifdef _WIN32
namespace {
std::string SdmJs(const std::string& s) {
  std::string o = "\"";
  for (const char ch : s) {
    const unsigned char c = static_cast<unsigned char>(ch);
    if (c == '"' || c == '\\') { o += '\\'; o += static_cast<char>(c); }
    else if (c < 0x20) { char b[8]; snprintf(b, sizeof(b), "\\u%04x", c); o += b; }
    else o += static_cast<char>(c);
  }
  return o + "\"";
}
}  // namespace
#endif

ProxyCounters ReadProxyCounters() {
  ProxyCounters out;
#ifdef _WIN32
  if (winnet::ProxyFrontPort() > 0) {
    out.front = true;
    winnet::ProxyFrontCounters(&out.frontUp, &out.frontDown);
  }
  std::lock_guard<std::mutex> lock(g_sdm_mutex);
  if (g_sdm) {
    const sdm::win::ServiceStats s = g_sdm->Stats();
    if (s.etwRunning) {
      out.meter = true;
      out.overheadUp = static_cast<int64_t>(s.meter.overheadUp);
      out.overheadDown = static_cast<int64_t>(s.meter.overheadDown);
    }
  }
#endif
  return out;
}

std::string SdmStatusJson() {
#ifdef _WIN32
  std::lock_guard<std::mutex> lock(g_sdm_mutex);
  if (!g_sdm) return "{\"running\":false}";
  const sdm::win::ServiceStats s = g_sdm->Stats();
  FILETIME c, e, k, u;
  GetProcessTimes(GetCurrentProcess(), &c, &e, &k, &u);
  auto sec = [](const FILETIME& t) {
    return static_cast<double>((static_cast<uint64_t>(t.dwHighDateTime) << 32) | t.dwLowDateTime) / 1e7;
  };
  PROCESS_MEMORY_COUNTERS pmc{};
  GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof(pmc));
  std::string j = "{\"running\":true";
  j += ",\"etw\":" + std::string(s.etwRunning ? "true" : "false");
  j += ",\"etwReason\":" + SdmJs(s.etwRunning ? "" : (s.etwReason.empty() ? "stopped" : s.etwReason));
  // what the figures are without ETW: never exact
  j += ",\"quality\":" + SdmJs(s.etwRunning ? "per-window" : "lower-bound");
  j += ",\"net\":{\"known\":" + std::string(s.net.known ? "true" : "false") + ",\"kind\":" +
       SdmJs(s.net.known ? sdm::ToString(s.net.kind) : "UNKNOWN") + ",\"metered\":" +
       SdmJs(!s.net.costKnown ? "unknown" : s.net.metered ? "yes" : "no") + ",\"why\":" +
       SdmJs(s.netKindWhy.empty() ? s.netCostWhy : s.netKindWhy) + "}";
  j += ",\"tz\":" + SdmJs(s.tzKey);
  j += ",\"store\":{\"buckets\":" + std::to_string(s.storeBuckets) + ",\"degraded\":" +
       (s.storeDegraded ? "true" : "false") + ",\"load\":" + SdmJs(s.loadReason) + ",\"saves\":" +
       std::to_string(s.saves) + ",\"saveFailures\":" + std::to_string(s.saveFailures) + "}";
  j += ",\"meter\":{\"events\":" + std::to_string(s.meter.events) + ",\"local\":" + std::to_string(s.meter.local) +
       ",\"decodeFail\":" + std::to_string(s.meter.decodeFail) + ",\"attributed\":" +
       std::to_string(s.meter.attributedBytes) + ",\"unattributed\":" + std::to_string(s.meter.unattributedBytes) +
       ",\"overhead\":" + std::to_string(s.meter.overheadBytes) + ",\"eventsLost\":" + std::to_string(s.eventsLost) +
       ",\"buffersLost\":" + std::to_string(s.rtBuffersLost) + ",\"clockJumps\":" + std::to_string(s.clockJumps) +
       ",\"tzChanges\":" + std::to_string(s.tzChanges) + "}";
  // S3.9.1 cap-watch diagnostics (set on a crossing / a flush, never per event)
  j += ",\"capWatch\":{\"watchedApps\":" + std::to_string(g_sdm_watched_apps.load()) + ",\"hits\":" +
       std::to_string(s.watchHits) + ",\"earlyFlushes\":" + std::to_string(s.earlyFlushes) + ",\"flushes\":" +
       std::to_string(s.flushes) + ",\"saves\":" + std::to_string(s.saves) + ",\"hitEventMs\":" +
       std::to_string(s.watchHitEventMs) + ",\"hitSeenMs\":" + std::to_string(s.watchHitSeenMs) +
       ",\"earlyFlushMs\":" + std::to_string(s.lastEarlyFlushMs) + ",\"lastFlushMs\":" +
       std::to_string(s.lastFlushMs) + ",\"attributed\":" + std::to_string(s.meter.attributedBytes) + "}";
  char perf[96];
  snprintf(perf, sizeof(perf), ",\"process\":{\"cpuSec\":%.3f,\"workingSetKB\":%llu}", sec(k) + sec(u),
           static_cast<unsigned long long>(pmc.WorkingSetSize / 1024));
  j += perf;
  j += ",\"directApps\":[";
  const int64_t since = g_sdm_proxy_since.load();
  if (since > 0 && s.etwRunning) {
    bool first = true;
    for (const auto& a : g_sdm->DirectApps(since, 256 * 1024)) {
      if (!first) j += ",";
      first = false;
      j += "{\"app\":" + SdmJs(a.first) + ",\"bytes\":" + std::to_string(a.second) + "}";
    }
  }
  return j + "]}";
#else
  return "{\"running\":false}";
#endif
}

// ---- Telegram Proxy (TGP) — the engine side of the subsystem ----------------
#ifdef _WIN32
namespace {
std::mutex g_tgp_sink_mutex;
std::function<void(const std::string&)> g_tgp_sink;

// enabled / disabled (and once at startup): the forced-direct route and the
// Kill Switch own-image permit follow at once (an armed guard is reconfigured
// in place: its TUN permit or hold stays exactly as it is).
void TgProxyEnabledChanged(bool on) {
  g_tgp_enabled.store(on);
  routing::SetForcedDirect(on ? std::vector<std::string>{Paths().tgProxyBin} : std::vector<std::string>());
  std::lock_guard<std::mutex> lock(g_guard_mutex);
  const guardlife::ConfigResult cfg = GuardConfigLocked();
  if (!cfg.error.empty()) return;  // the next connect reports it, as before
  const guardlife::Step step = g_guard_life.OnSidecarChange(cfg.config);
  if (step != guardlife::Step::kNone && step != guardlife::Step::kKeep) {
    fprintf(stderr, "guard: telegram-proxy %s -> %s\n", on ? "enabled" : "disabled", guardlife::StepName(step));
  }
  RunGuardStep(step, nullptr);
}
}  // namespace
#endif

void TgProxyStartup() {
#ifdef _WIN32
  tgproxy::EngineHooks hooks;
  const std::string id = tgproxy::AppId();
  hooks.quotaRefused = [id]() { return g_sdm_ctl_active.load() && SdmCtl().SidecarRefused(id); };
  hooks.enabledChanged = &TgProxyEnabledChanged;
  hooks.stateChanged = [](const std::string& json) {
    std::function<void(const std::string&)> sink;
    {
      std::lock_guard<std::mutex> lock(g_tgp_sink_mutex);
      sink = g_tgp_sink;
    }
    if (sink) sink(json);
  };
  tgproxy::SetHooks(hooks);
  tgproxy::Init();
#endif
}

void SetTgProxyStateSink(std::function<void(const std::string&)> sink) {
#ifdef _WIN32
  std::lock_guard<std::mutex> lock(g_tgp_sink_mutex);
  g_tgp_sink = std::move(sink);
#else
  (void)sink;
#endif
}

void TgProxyNetworkChanged() {
#ifdef _WIN32
  tgproxy::OnNetworkChange();
#endif
}

void ShutdownCleanup() {
#ifdef _WIN32
  // TGP — the Telegram Proxy first (SHUTDOWN, 2 s, TerminateProcess; its
  // WFP quota block removed): it is independent of the tunnel and must not
  // ask the SDM controller anything while SdmStop tears it down.
  tgproxy::Shutdown();
#endif
  // The tunnel (routes, the adapter's DNS, the WFP filters) and the OS proxy
  // go down BEFORE the process does: a quit while connected used to leave
  // the proxy pointing at a dead listener until the next launch.
  StopTunnel("destroy");
  // the session's last bytes are booked by StopTunnel's ledger end; the
  // measurement service saves and ends its ETW session last
  SdmStop();
#ifdef _WIN32
  // Kill Switch stage 2 — the guard never outlives a clean quit (and a
  // crash removes it anyway: the WFP session is dynamic).
  {
    std::lock_guard<std::mutex> lock(g_guard_mutex);
    RunGuardStep(g_guard_life.OnShutdown(), nullptr);
  }
#endif
  if (SystemProxyBackupExists()) ClearSystemProxy();
#ifdef _WIN32
  winnet::BypassRelayStop();
  winnet::PacServerStop();
  winnet::ProxyFrontStop();
  // r32 Lantern — the sidecar goes down cleanly (control /shutdown, then
  // TerminateProcess) before the reaper sweeps.
  lantern::Stop();
  // TGP: tgproxy::Shutdown ran first (above), so a proxy left now is an
  // orphan; the supervised pid is skipped anyway.
  ReapChildCores(/*includeTgProxy=*/true);
#endif
}

void SetDirectRoutes(const std::string& routesText) {
#ifdef _WIN32
  // Round 32 routing (Iran profile). The [direct] decision for proxied
  // apps moves into the FRONT, which dials those targets over the physical
  // uplink. The PAC / manual bypass list no longer return DIRECT for the
  // [direct] suffixes: a browser's own DIRECT resolves through the system
  // resolver, i.e. zeptun's fake-ip table, so its "direct" connection went
  // into Wintun and on to the core (the reported Firefox reset), never to
  // the physical network.
  const std::vector<std::string> cidrs = ParseRouteCidrs(routesText);
  const RouteRules rules = ParseRouteRules(routesText);
  const std::vector<std::string> excludes =
      SelectTunExcludes(cidrs, DirectExcludeBudget(), rules.direct.privateRanges);
  {
    std::lock_guard<std::mutex> lock(g_direct_mutex);
    g_direct_cidrs = excludes;
  }
  winnet::SetPacDirectSuffixes(std::vector<std::string>());
  winnet::SetFrontDirectRoutes(routesText);
  {
    std::lock_guard<std::mutex> lock(g_routes_text_mutex);
    g_routes_text = routesText;
  }
  // Windows parity — the routing engine sees the same text (live: the next
  // flow / request already decides with it, the TUN included).
  routing::UpdateRoutes(routesText);
  fprintf(stderr,
          "routing: %zu direct ranges (%zu TUN excludes, zeptun slots left "
          "%zu), %zu name rules -> front dials them over the physical uplink\n",
          cidrs.size(), excludes.size(), DirectExcludeBudget(),
          rules.direct.suffixes.size() + rules.direct.fulls.size() +
              rules.direct.keywords.size());
#else
  (void)routesText;  // Linux: the app uid is excluded; the core routes.
#endif
}

std::string ApplyDirectRoutesLive() {
#ifdef _WIN32
  // The PAC is served live (the next fetch sees the new suffixes); the URL
  // and the manual bypass list are re-published so every reader re-reads
  // now. The TUN excludes follow at the next tunnel start.
  if (!SystemProxyBackupExists() || winnet::ProxyFrontPort() <= 0) {
    return std::string();
  }
  int port = 0;
  {
    std::lock_guard<std::mutex> lock(g_tunnel_mutex);
    port = g_tunnel.port;
  }
  if (port <= 0) return std::string();
  return SetSystemProxy(port);
#else
  return std::string();
#endif
}

#ifdef _WIN32
int ReapChildCores(bool includeTgProxy) {
  // r32 (item 15) — a child core (psiphon.exe / lyrebird.exe beside
  // aethone.exe) that outlived its session — a core stop that timed out, a
  // crashed earlier instance whose job object did not exist or did not
  // nest — keeps its SOCKS/HTTP ports bound and its data directory locked,
  // and the next Psiphon/Tor start then fails, whatever protocol follows.
  // Only processes whose IMAGE PATH is one of OUR bundled binaries are
  // touched (never a user's own psiphon/tor install).
  const DesktopPaths& p = Paths();
  // «Tor over WARP» — tor.exe joins the list: an orphan keeps 127.0.0.1:1820
  // and its DataDirectory lock, and the next Tor over WARP start fails.
  // TGP — the Telegram Proxy sidecar (its subfolder image) joins the list:
  // an orphan keeps 127.0.0.1:1443 and the next start sees port-conflict.
  // VPN isolation (2026-12-26): ONLY in the process-level sweeps. The VPN
  // session cleanup (_hardCleanup -> reapChildCores, at the start of EVERY
  // connect walk, after every failed candidate and on disconnect) used to
  // TerminateProcess the LIVE, supervised proxy: the supervisor saw a crash
  // and respawned it after 1 s — every Telegram connection dropped, and in
  // TUN mode the new process had to re-resolve its CF names under zeptun's
  // port-53 block. tgproxy::ReapMayKillTgProxy decides.
  const tgproxy::ReapScope scope = includeTgProxy ? tgproxy::ReapScope::kProcess : tgproxy::ReapScope::kSession;
  const uint32_t supervised = tgproxy::SupervisedPid();
  const std::wstring ours[5] = {Utf8ToWide(p.psiphonBin),
                                Utf8ToWide(p.lyrebirdBin),
                                Utf8ToWide(p.lanternBin),
                                Utf8ToWide(p.torBin),
                                Utf8ToWide(p.tgProxyBin)};
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap == INVALID_HANDLE_VALUE) return 0;
  int killed = 0;
  PROCESSENTRY32W pe;
  pe.dwSize = sizeof(pe);
  const DWORD self = GetCurrentProcessId();
  for (BOOL more = Process32FirstW(snap, &pe); more;
       more = Process32NextW(snap, &pe)) {
    if (pe.th32ProcessID == self || pe.th32ProcessID == 0) continue;
    const std::wstring exe = pe.szExeFile;
    if (_wcsicmp(exe.c_str(), L"psiphon.exe") != 0 &&
        _wcsicmp(exe.c_str(), L"lyrebird.exe") != 0 &&
        _wcsicmp(exe.c_str(), L"lantern.exe") != 0 &&
        _wcsicmp(exe.c_str(), L"tor.exe") != 0 &&
        _wcsicmp(exe.c_str(), L"aethone-tgproxy.exe") != 0) {
      continue;
    }
    HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE |
                               SYNCHRONIZE,
                           FALSE, pe.th32ProcessID);
    if (h == nullptr) continue;
    wchar_t path[MAX_PATH * 2] = {};
    DWORD len = static_cast<DWORD>(sizeof(path) / sizeof(path[0]));
    bool mine = false;
    if (QueryFullProcessImageNameW(h, 0, path, &len)) {
      for (const std::wstring& o : ours) {
        if (!o.empty() && _wcsicmp(path, o.c_str()) == 0) mine = true;
      }
    }
    if (mine && _wcsicmp(exe.c_str(), L"aethone-tgproxy.exe") == 0 &&
        !tgproxy::ReapMayKillTgProxy(scope, static_cast<uint32_t>(pe.th32ProcessID), supervised)) {
      mine = false;  // the Telegram Proxy is not a VPN session core
    }
    if (mine && TerminateProcess(h, 1)) {
      WaitForSingleObject(h, 3000);
      ++killed;
    }
    CloseHandle(h);
  }
  CloseHandle(snap);
  if (killed > 0) {
    fprintf(stderr, "lifecycle: reaped %d orphaned child core(s)\n", killed);
  }
  return killed;
}
#endif  // _WIN32

int StartBypassRelay(std::string* err) {
#ifdef _WIN32
  return winnet::BypassRelayStart(err);
#else
  *err = "the bypass relay is Windows-only (Linux exempts the app uid)";
  return 0;
#endif
}

void StopBypassRelay() {
#ifdef _WIN32
  winnet::BypassRelayStop();
#endif
}

#ifdef _WIN32
int RunUninstallCleanup() {
  // 1. the OS proxy, if a session died with it set;
  SystemProxyHygiene();
  // 2. the logon task (and the legacy Run entry);
  SetAutoStart(false);
  // 3. the Wintun driver, when no adapter uses it any more (wintun.dll's
  //    own WintunDeleteDriver; absent on old wintun builds — skipped).
  const std::wstring wintun = Utf8ToWide(Paths().exeDir + "\\wintun.dll");
  HMODULE lib = LoadLibraryExW(wintun.c_str(), nullptr,
                               LOAD_WITH_ALTERED_SEARCH_PATH);
  if (lib != nullptr) {
    using DeleteDriverFn = BOOL(WINAPI*)();
    auto del = reinterpret_cast<DeleteDriverFn>(
        reinterpret_cast<void*>(GetProcAddress(lib, "WintunDeleteDriver")));
    if (del != nullptr) del();
    FreeLibrary(lib);
  }
  return 0;
}
#endif  // _WIN32

}  // namespace aethone
