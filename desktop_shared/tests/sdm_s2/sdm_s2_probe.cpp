// sdm_s2_probe.cpp — Smart Data Manager S2 end-to-end checks on a real
// Windows machine (GitHub windows-latest, admin). Test-only; never shipped.
//
// It runs the REAL measurement service (sdm_windows.cpp: ETW session,
// process identity, network state, time zone, usage store) and checks what
// lands in the store against ground truth:
//   E1  TCP/IPv4 download by a child (curl.exe), app attribution
//   E2  UDP/IPv4 (DNS) from this process
//   E3  IPv6 (TCP + UDP) — BLOCKED when the machine has no IPv6 path
//   E4  loopback traffic is never usage
//   E5  AETHONE overhead: a "core" process's bytes never reach an app
//   E6  many short-lived processes: no bytes on the wrong app
//   E7  ETW loss (starved session) -> «at least», never exact
//   E8  Ledger tap: TUN reports never add to ETW; front reports add
//   E9  the network verdict on this machine
//   E10 every Windows zone: WinTz offsets == SystemTimeToTzSpecificLocalTimeEx
//   E11 crash (TerminateProcess) + restart: saved data intact, gap flagged
//   E12 CPU / RAM under normal and heavy load
//   E13 wall clock set back (admin): future buckets quarantined
//   E17 (S3.9) cap watch: a watched app's unrecorded bytes reaching its
//       headroom are recorded at once (early flush); nothing watched => none
// Output: one line per check "RESULT <id> <PASS|FAILED|BLOCKED|NOT TESTED> ..."
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <psapi.h>

#include <algorithm>
#include <atomic>
#include <initializer_list>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#include "../../sdm_windows.h"

#ifdef _MSC_VER
#pragma comment(lib, "ws2_32.lib")
#pragma comment(lib, "psapi.lib")
#endif

using namespace aethone::sdm;
using namespace aethone::sdm::win;

namespace {

int g_failed = 0;
std::atomic<int64_t> g_watchFlushAt{0};  // E17: first flush after arming
void OnWatchFlush() {
  int64_t z = 0;
  g_watchFlushAt.compare_exchange_strong(z, NowMs());
}
void Report(const char* id, const char* verdict, const std::string& detail) {
  std::printf("RESULT %s %s %s\n", id, verdict, detail.c_str());
  std::fflush(stdout);
  if (std::string(verdict) == "FAILED") ++g_failed;
}

std::string TempDir() {
  char b[MAX_PATH];
  GetTempPathA(MAX_PATH, b);
  return b;
}
std::string SelfPath() {
  char b[MAX_PATH];
  GetModuleFileNameA(nullptr, b, MAX_PATH);
  return b;
}
std::string SysCurl() {
  char b[MAX_PATH];
  GetSystemDirectoryA(b, MAX_PATH);
  return std::string(b) + "\\curl.exe";
}

struct Child {
  PROCESS_INFORMATION pi{};
  bool ok = false;
  std::string out;
};
Child Run(const std::string& cmd, DWORD waitMs, bool capture = true) {
  Child c;
  SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
  HANDLE r = nullptr, w = nullptr;
  STARTUPINFOA si{};
  si.cb = sizeof(si);
  if (capture) {
    CreatePipe(&r, &w, &sa, 0);
    SetHandleInformation(r, HANDLE_FLAG_INHERIT, 0);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdOutput = w;
    si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
  }
  std::vector<char> line(cmd.begin(), cmd.end());
  line.push_back('\0');
  c.ok = CreateProcessA(nullptr, line.data(), nullptr, nullptr, capture, 0, nullptr, nullptr, &si, &c.pi) != 0;
  if (w) CloseHandle(w);
  if (!c.ok) return c;
  if (capture) {
    char b[512];
    DWORD n = 0;
    while (ReadFile(r, b, sizeof(b), &n, nullptr) && n > 0) c.out.append(b, n);
    CloseHandle(r);
  }
  if (waitMs) WaitForSingleObject(c.pi.hProcess, waitMs);
  return c;
}

Rule AppRule(const std::string& app, int64_t from, int64_t to) {
  Rule r;
  r.id = "probe";
  r.app = app;
  r.limitBytes = kGB;
  r.period = Period::kCustom;
  r.customFrom = from;
  r.customTo = to;
  return r;
}

int64_t FloorB(int64_t t) { return t / kBucketMs * kBucketMs; }
// everything since the bucket of `a` (bucket-aligned: no partial bucket)
Usage Q(Service& s, const std::string& app, int64_t a) { return s.Query(AppRule(app, FloorB(a), NowMs() + kDayMs), NowMs()); }
Usage Minus(Usage x, const Usage& b) {
  x.up -= b.up;
  x.down -= b.down;
  return x;
}
// no reason other than the gap before the service started (or an expected one)
bool OnlyReasons(const Usage& u, std::initializer_list<const char*> ok) {
  for (const auto& r : u.reasons) {
    bool fine = false;
    for (const char* o : ok) fine = fine || r == o;
    if (!fine) return false;
  }
  return true;
}

std::string Fmt(const Usage& u) {
  std::string s = "up=" + std::to_string(u.up) + " down=" + std::to_string(u.down) + " q=" + ToString(u.quality) +
                  " src=" + u.source + " reasons=";
  for (const auto& r : u.reasons) s += r + ",";
  return s;
}

const char* kHost4 = "ipv4.download.thinkbroadband.com";
const char* kHost6 = "ipv6.download.thinkbroadband.com";

uint64_t CurlDownload(const std::string& curl, const std::string& url, bool* ok, DWORD* pid) {
  Child c = Run("\"" + curl + "\" -s -o NUL -w \"%{size_download} %{size_header}\" " + url, 180000);
  unsigned long long dl = 0, hdr = 0;
  *ok = c.ok && std::sscanf(c.out.c_str(), "%llu %llu", &dl, &hdr) == 2 && dl > 0;
  if (pid) *pid = c.pi.dwProcessId;
  if (c.ok) { CloseHandle(c.pi.hProcess); CloseHandle(c.pi.hThread); }
  return dl + hdr;
}

double Pct(int64_t got, uint64_t truth) {
  return truth == 0 ? 0 : 100.0 * (static_cast<double>(got) - static_cast<double>(truth)) / static_cast<double>(truth);
}

// UDP DNS queries from this process; returns bytes sent / received
bool Dns(int family, int n, uint64_t* sent, uint64_t* got) {
  *sent = *got = 0;
  SOCKET s = socket(family, SOCK_DGRAM, IPPROTO_UDP);
  if (s == INVALID_SOCKET) return false;
  DWORD tmo = 2000;
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&tmo), sizeof(tmo));
  sockaddr_storage ss{};
  int len;
  if (family == AF_INET) {
    auto* a = reinterpret_cast<sockaddr_in*>(&ss);
    a->sin_family = AF_INET;
    a->sin_port = htons(53);
    inet_pton(AF_INET, "1.1.1.1", &a->sin_addr);
    len = sizeof(sockaddr_in);
  } else {
    auto* a = reinterpret_cast<sockaddr_in6*>(&ss);
    a->sin6_family = AF_INET6;
    a->sin6_port = htons(53);
    inet_pton(AF_INET6, "2606:4700:4700::1111", &a->sin6_addr);
    len = sizeof(sockaddr_in6);
  }
  // query example.com A
  const unsigned char q[] = {0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 7, 'e', 'x', 'a', 'm', 'p', 'l', 'e', 3, 'c',
                             'o', 'm', 0, 0, 1, 0, 1};
  int okCount = 0;
  for (int i = 0; i < n; ++i) {
    if (sendto(s, reinterpret_cast<const char*>(q), sizeof(q), 0, reinterpret_cast<sockaddr*>(&ss), len) ==
        static_cast<int>(sizeof(q)))
      *sent += sizeof(q);
    else
      break;
    char b[1500];
    const int g = recv(s, b, sizeof(b), 0);
    if (g > 0) { *got += static_cast<uint64_t>(g); ++okCount; }
  }
  // S3 (E2 flake): an answer that arrives after its recv timed out is still
  // received by the stack (and counted by ETW). Drain late answers before
  // closing so the app-side truth matches what the stack delivered.
  DWORD drainTmo = 1500;
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&drainTmo), sizeof(drainTmo));
  for (;;) {
    char b[1500];
    const int g = recv(s, b, sizeof(b), 0);
    if (g <= 0) break;
    *got += static_cast<uint64_t>(g);
  }
  closesocket(s);
  return okCount > 0;
}

// a loopback blaster: N bytes over 127.0.0.1 TCP inside this process
uint64_t Loopback(uint64_t total) {
  SOCKET l = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  inet_pton(AF_INET, "127.0.0.1", &a.sin_addr);
  bind(l, reinterpret_cast<sockaddr*>(&a), sizeof(a));
  int al = sizeof(a);
  getsockname(l, reinterpret_cast<sockaddr*>(&a), &al);
  listen(l, 1);
  std::atomic<uint64_t> got{0};
  std::thread rx([&] {
    SOCKET c = accept(l, nullptr, nullptr);
    std::vector<char> b(256 * 1024);
    for (;;) {
      const int n = recv(c, b.data(), static_cast<int>(b.size()), 0);
      if (n <= 0) break;
      got += static_cast<uint64_t>(n);
    }
    closesocket(c);
  });
  SOCKET c = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  connect(c, reinterpret_cast<sockaddr*>(&a), sizeof(a));
  std::vector<char> b(256 * 1024, 'x');
  uint64_t sent = 0;
  while (sent < total) {
    const int n = send(c, b.data(), static_cast<int>(b.size()), 0);
    if (n <= 0) break;
    sent += static_cast<uint64_t>(n);
  }
  shutdown(c, SD_SEND);
  rx.join();
  closesocket(c);
  closesocket(l);
  return got;
}

double CpuSec() {
  FILETIME c, e, k, u;
  GetProcessTimes(GetCurrentProcess(), &c, &e, &k, &u);
  auto f = [](const FILETIME& t) { return static_cast<double>((static_cast<uint64_t>(t.dwHighDateTime) << 32) | t.dwLowDateTime) / 1e7; };
  return f(k) + f(u);
}
size_t PeakWs() {
  PROCESS_MEMORY_COUNTERS pmc{};
  GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof(pmc));
  return pmc.PeakWorkingSetSize;
}
size_t Ws() {
  PROCESS_MEMORY_COUNTERS pmc{};
  GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof(pmc));
  return pmc.WorkingSetSize;
}

// ---- child mode for E11: measure, save once, keep measuring, then die ----
int CrashChild(const std::string& store) {
  Service svc;
  ServiceConfig cfg;
  cfg.storePath = store;
  cfg.sessionName = "AETHONE-SDM-S2-CHILD";
  cfg.flushSeconds = 3600;
  cfg.saveSeconds = 3600;
  std::string err;
  svc.Start(cfg, &err);
  Sleep(1500);
  bool ok = false;
  CurlDownload(SysCurl(), std::string("http://") + kHost4 + "/5MB.zip", &ok, nullptr);
  // S3 (E11 flake): curl exits before its packets' events are processed; the
  // bytes then wait (Meter::kPendingMs = 10 s) for the late Kernel-Process
  // start event. A save after 2 s could miss them. Wait past the pending
  // window so the save holds every byte that CAN be attributed.
  Sleep(static_cast<DWORD>(Meter::kPendingMs + 1500));
  svc.FlushNow();
  svc.SaveNow();
  const ServiceStats cs = svc.Stats();
  std::printf("CHILD saved ok=%d pendingResolved=%llu pendingExpired=%llu unattributed=%llu\n", ok ? 1 : 0,
              static_cast<unsigned long long>(cs.meter.pendingResolved),
              static_cast<unsigned long long>(cs.meter.pendingExpired),
              static_cast<unsigned long long>(cs.meter.unattributedBytes));
  std::fflush(stdout);
  CurlDownload(SysCurl(), std::string("http://") + kHost4 + "/5MB.zip", &ok, nullptr);
  Sleep(1500);
  TerminateProcess(GetCurrentProcess(), 9);  // no Stop, no save: a crash
  return 0;
}

// ---- child mode for E15: a STANDARD user (no admin) runs the service ----
int LimitedChild(const std::string& out) {
  const std::string dir = "C:\\Users\\Public\\";
  Service svc;
  ServiceConfig cfg;
  cfg.storePath = dir + "sdm_limited_store.tsv";
  cfg.sessionName = "AETHONE-SDM-S2-LIMITED";
  cfg.flushSeconds = 3600;
  std::string err;
  svc.Start(cfg, &err);
  Sleep(1000);
  const std::string curlApp = NormalizeAppId(SysCurl());
  const int64_t a = NowMs();
  svc.SetLedgerRunning(true);
  bool ok = false;
  const uint64_t truth = CurlDownload(SysCurl(), std::string("http://") + kHost4 + "/5MB.zip", &ok, nullptr);
  svc.LedgerTap(false, SysCurl(), 0, truth, NowMs());  // what the TUN meter would report
  Sleep(2500);
  svc.FlushNow();
  const Usage u = Q(svc, curlApp, a);
  const ServiceStats st = svc.Stats();
  svc.Stop();
  FILE* f = std::fopen(out.c_str(), "wb");
  if (f) {
    std::fprintf(f, "etw=%d reason=%s err=%s truth=%llu %s\n", st.etwRunning ? 1 : 0, st.etwReason.c_str(),
                 st.etwError.c_str(), static_cast<unsigned long long>(truth), Fmt(u).c_str());
    std::fclose(f);
  }
  DeleteFileA(cfg.storePath.c_str());
  return 0;
}

std::string ReadText(const std::string& p) {
  std::string t;
  if (FILE* f = std::fopen(p.c_str(), "rb")) {
    char b[1024];
    size_t n;
    while ((n = std::fread(b, 1, sizeof(b), f)) > 0) t.append(b, n);
    std::fclose(f);
  }
  return t;
}

}  // namespace

int main(int argc, char** argv) {
  WSADATA wsa;
  WSAStartup(MAKEWORD(2, 2), &wsa);
  if (argc == 3 && std::string(argv[1]) == "--crash-child") return CrashChild(argv[2]);
  if (argc == 3 && std::string(argv[1]) == "--limited-child") return LimitedChild(argv[2]);

  const std::string dir = TempDir();
  const std::string storePath = dir + "aethone_sdm_s2_store.tsv";
  DeleteFileA(storePath.c_str());
  const std::string curl = SysCurl();
  const std::string curlApp = NormalizeAppId(curl);
  const std::string selfApp = NormalizeAppId(SelfPath());
  // a copy of curl that plays an AETHONE core (overhead)
  const std::string coreExe = dir + "aethone-core-probe.exe";
  CopyFileA(curl.c_str(), coreExe.c_str(), FALSE);
  const std::string coreApp = NormalizeAppId(coreExe);

  Service svc;
  ServiceConfig cfg;
  cfg.storePath = storePath;
  cfg.sessionName = "AETHONE-SDM-S2";
  cfg.overheadApps = {coreApp};
  cfg.flushSeconds = 3600;  // the probe flushes itself
  std::string err;
  svc.Start(cfg, &err);
  ServiceStats st = svc.Stats();
  std::printf("INFO etw=%d err=%s tz=%s net.known=%d kind=%s costKnown=%d metered=%d why=%s/%s load=%s\n",
              st.etwRunning ? 1 : 0, st.etwError.c_str(), st.tzKey.c_str(), st.net.known ? 1 : 0,
              ToString(st.net.kind), st.net.costKnown ? 1 : 0, st.net.metered ? 1 : 0, st.netKindWhy.c_str(),
              st.netCostWhy.c_str(), st.loadReason.c_str());
  if (!st.etwRunning) {
    Report("E0", "FAILED", "ETW did not start: " + st.etwError);
    return 1;
  }
  Sleep(1500);
  const double cpu0 = CpuSec();
  const int64_t t0 = NowMs();

  // ---- E1 TCP/IPv4 child ----
  {
    bool ok = false;
    DWORD pid = 0;
    const int64_t a = NowMs();
    const Usage bc = Q(svc, curlApp, a), bs = Q(svc, selfApp, a), bo = Q(svc, coreApp, a);
    const uint64_t truth = CurlDownload(curl, std::string("http://") + kHost4 + "/10MB.zip", &ok, &pid);
    Sleep(2500);
    svc.FlushNow();
    const Usage u = Minus(Q(svc, curlApp, a), bc);
    if (!ok) Report("E1", "BLOCKED", "curl failed");
    else {
      const double p = Pct(u.down, truth);
      // ETW counts TCP payload: body + headers, no TLS (http)
      const bool pass = p > -0.5 && p < 0.5 && u.up > 0 && OnlyReasons(u, {"coverage-gap"});
      Report("E1", pass ? "PASS" : "FAILED", "truth=" + std::to_string(truth) + " " + Fmt(u) + " delta%=" + std::to_string(p));
    }
  }
  // ---- E2 UDP/IPv4 ----
  {
    const int64_t a = NowMs();
    const Usage bc = Q(svc, curlApp, a), bs = Q(svc, selfApp, a), bo = Q(svc, coreApp, a);
    uint64_t s = 0, r = 0;
    const bool ok = Dns(AF_INET, 200, &s, &r);
    Sleep(2500);
    svc.FlushNow();
    const Usage u = Minus(Q(svc, selfApp, a), bs);
    if (!ok) Report("E2", "BLOCKED", "no DNS answer");
    else {
      const bool pass = static_cast<uint64_t>(u.up) == s && static_cast<uint64_t>(u.down) == r && OnlyReasons(u, {"coverage-gap"});
      Report("E2", pass ? "PASS" : "FAILED", "sent=" + std::to_string(s) + " recv=" + std::to_string(r) + " " + Fmt(u));
    }
  }
  // ---- E3 IPv6 ----
  {
    uint64_t s = 0, r = 0;
    const int64_t a = NowMs();
    const Usage bc = Q(svc, curlApp, a), bs = Q(svc, selfApp, a), bo = Q(svc, coreApp, a);
    const bool udp = Dns(AF_INET6, 20, &s, &r);
    bool ok = false;
    const uint64_t truth = CurlDownload(curl, std::string("-6 http://") + kHost6 + "/5MB.zip", &ok, nullptr);
    Sleep(2500);
    svc.FlushNow();
    if (!udp && !ok) {
      Report("E3", "BLOCKED", "no IPv6 path on this machine (udp and tcp both failed)");
    } else {
      const Usage uu = Minus(Q(svc, selfApp, a), bs);
      const Usage tu = Minus(Q(svc, curlApp, a), bc);
      const bool pu = !udp || (static_cast<uint64_t>(uu.up) == s && static_cast<uint64_t>(uu.down) == r);
      const double p = Pct(tu.down, truth);
      const bool pt = !ok || (p > -0.5 && p < 0.5);
      Report("E3", pu && pt ? "PASS" : "FAILED",
             std::string("udp=") + (udp ? "ok" : "none") + " tcp=" + (ok ? "ok" : "none") + " " + Fmt(uu) + " | " + Fmt(tu));
    }
  }
  // ---- E4 loopback ----
  {
    const int64_t a = NowMs();
    const Usage bc = Q(svc, curlApp, a), bs = Q(svc, selfApp, a), bo = Q(svc, coreApp, a);
    const uint64_t moved = Loopback(200ull * kMB);
    Sleep(2500);
    svc.FlushNow();
    const Usage u = Minus(Q(svc, selfApp, a), bs);
    Report("E4", u.total() < 65536 && moved >= 200ull * kMB ? "PASS" : "FAILED",
           "moved=" + std::to_string(moved) + " " + Fmt(u));
  }
  // ---- E5 overhead ----
  {
    bool ok = false;
    const int64_t a = NowMs();
    const Usage bc = Q(svc, curlApp, a), bs = Q(svc, selfApp, a), bo = Q(svc, coreApp, a);
    const uint64_t truth = CurlDownload(coreExe, std::string("http://") + kHost4 + "/5MB.zip", &ok, nullptr);
    Sleep(2500);
    svc.FlushNow();
    const Usage app = Minus(Q(svc, coreApp, a), bo);
    const ServiceStats s = svc.Stats();
    if (!ok) Report("E5", "BLOCKED", "curl copy failed");
    else
      Report("E5", app.total() == 0 && s.meter.overheadBytes >= truth ? "PASS" : "FAILED",
             "truth=" + std::to_string(truth) + " overheadBytes=" + std::to_string(s.meter.overheadBytes) + " app " + Fmt(app));
  }
  // ---- E6 short-lived processes ----
  {
    const ServiceStats before = svc.Stats();
    const int64_t a = NowMs();
    const Usage bc = Q(svc, curlApp, a), bs = Q(svc, selfApp, a), bo = Q(svc, coreApp, a);
    uint64_t truth = 0;
    int okRuns = 0;
    for (int i = 0; i < 25; ++i) {
      bool ok = false;
      truth += CurlDownload(curl, std::string("http://") + kHost4 + "/5MB.zip --max-filesize 200000 -r 0-99999", &ok, nullptr);
      if (ok) ++okRuns;
      Run("cmd.exe /c exit 0", 10000, false);
    }
    Sleep(2500);
    svc.FlushNow();
    const Usage u = Minus(Q(svc, curlApp, a), bc);
    const ServiceStats after = svc.Stats();
    const uint64_t unattr = after.meter.unattributedBytes - before.meter.unattributedBytes;
    const double p = Pct(u.down, truth);
    Report("E6", okRuns > 0 && p > -1.0 && p < 1.0 ? "PASS" : okRuns == 0 ? "BLOCKED" : "FAILED",
           "runs=" + std::to_string(okRuns) + " truth=" + std::to_string(truth) + " " + Fmt(u) +
               " unattributedDelta=" + std::to_string(unattr) + " reuseRejected=" + std::to_string(after.reuseRejected) +
               " unknownPid=" + std::to_string(after.unknownPid) + " procInstances=" + std::to_string(after.procInstances));
    Report("E6b-real-pid-reuse", "NOT TESTED", "a real PID collision cannot be forced on the runner; host-simulated in sdm_s2_test");
  }
  // ---- E8 Ledger tap ----
  {
    const int64_t a = NowMs();
    const Usage bc = Q(svc, curlApp, a), bs = Q(svc, selfApp, a), bo = Q(svc, coreApp, a);
    bool ok = false;
    const uint64_t truth = CurlDownload(curl, std::string("http://") + kHost4 + "/5MB.zip", &ok, nullptr);
    svc.LedgerTap(false, curl, 0, truth, NowMs());          // the TUN meter saw the same flow
    svc.LedgerTap(true, curl, 100, 4096, NowMs());          // a proxied flow (local in ETW)
    svc.LedgerTap(true, "", 1, 1, NowMs());                 // an unknown app: never charged
    Sleep(2500);
    svc.FlushNow();
    const Usage u = Minus(Q(svc, curlApp, a), bc);
    const double p = Pct(u.down - 4096, truth);
    Report("E8", ok && p > -0.5 && p < 0.5 && u.up >= 100 && u.source.find("+front") != std::string::npos ? "PASS" : ok ? "FAILED" : "BLOCKED",
           "truth=" + std::to_string(truth) + " " + Fmt(u));
  }
  // ---- E9 network ----
  {
    const ServiceStats s = svc.Stats();
    Report("E9", s.net.known ? "PASS" : "FAILED",
           std::string("kind=") + ToString(s.net.kind) + " costKnown=" + (s.net.costKnown ? "1" : "0") + " metered=" +
               (s.net.metered ? "1" : "0") + " why=" + s.netKindWhy + "/" + s.netCostWhy);
    Report("E9b-wifi-cellular-multiuplink", "NOT TESTED", "runner has one wired uplink; covered by host tests only");
  }
  // ---- E12 normal-load cost so far, then heavy ----
  {
    const double cpuNormal = CpuSec() - cpu0;
    const double secs = static_cast<double>(NowMs() - t0) / 1000.0;
    std::printf("INFO normal cpu=%.3fs over %.1fs ws=%zuKB peak=%zuKB\n", cpuNormal, secs, Ws() / 1024, PeakWs() / 1024);
    const ServiceStats s0 = svc.Stats();
    const double c0 = CpuSec();
    const int64_t a = NowMs();
    const Usage bc = Q(svc, curlApp, a), bs = Q(svc, selfApp, a), bo = Q(svc, coreApp, a);
    std::vector<std::thread> th;
    std::atomic<uint64_t> truth{0};
    for (int i = 0; i < 4; ++i)
      th.emplace_back([&] {
        bool ok = false;
        truth += CurlDownload(curl, std::string("http://") + kHost4 + "/50MB.zip", &ok, nullptr);
      });
    const uint64_t loop = Loopback(3ull * kGB);
    for (auto& t : th) t.join();
    Sleep(3000);
    svc.FlushNow();
    const double cpu = CpuSec() - c0;
    const double dur = static_cast<double>(NowMs() - a) / 1000.0;
    const ServiceStats s1 = svc.Stats();
    const uint64_t ev = s1.meter.events - s0.meter.events;
    const Usage u = Minus(Q(svc, curlApp, a), bc);
    const double p = Pct(u.down, truth);
    const bool lossFree = s1.eventsLost == s0.eventsLost && s1.rtBuffersLost == s0.rtBuffersLost;
    // the probe's CPU includes the loopback blaster itself; the store figure must be exact or flagged
    const bool honest = lossFree ? (OnlyReasons(u, {"coverage-gap"}) && p > -0.5 && p < 0.5)
                                  : std::find(u.reasons.begin(), u.reasons.end(), "etw-loss") != u.reasons.end();
    Report("E12", honest ? "PASS" : "FAILED",
           "events=" + std::to_string(ev) + " ev/s=" + std::to_string(static_cast<uint64_t>(ev / dur)) + " cpu=" +
               std::to_string(cpu) + "s/" + std::to_string(dur) + "s (incl. blaster) peakWS=" + std::to_string(PeakWs() / 1024) +
               "KB loop=" + std::to_string(loop) + " lost=" + std::to_string(s1.eventsLost - s0.eventsLost) + "/" +
               std::to_string(s1.rtBuffersLost - s0.rtBuffersLost) + " truth=" + std::to_string(truth) + " " + Fmt(u) +
               " delta%=" + std::to_string(p));
  }
  svc.Stop();

  // ---- E7 starved session: loss must turn into «at least» ----
  {
    const std::string p2 = dir + "aethone_sdm_s2_tiny.tsv";
    DeleteFileA(p2.c_str());
    Service tiny;
    ServiceConfig c2;
    c2.storePath = p2;
    c2.sessionName = "AETHONE-SDM-S2-TINY";
    c2.bufferKB = 4;
    c2.minBuffers = 2;
    c2.maxBuffers = 2;
    c2.testSlowConsumer = true;
    c2.flushSeconds = 3600;
    tiny.Start(c2, &err);
    Sleep(1000);
    const int64_t a = NowMs();
    std::vector<std::thread> th;
    for (int i = 0; i < 3; ++i) th.emplace_back([] { Loopback(1ull * kGB); });
    bool ok = false;
    CurlDownload(curl, std::string("http://") + kHost4 + "/10MB.zip", &ok, nullptr);
    for (auto& t : th) t.join();
    Sleep(2000);
    tiny.FlushNow();
    const Usage u = Q(tiny, curlApp, a);
    const ServiceStats s = tiny.Stats();
    tiny.Stop();
    const bool lost = s.eventsLost + s.rtBuffersLost > 0;
    Report("E7", !lost ? "BLOCKED" : (u.quality == Quality::kLowerBound && std::find(u.reasons.begin(), u.reasons.end(), "etw-loss") != u.reasons.end() ? "PASS" : "FAILED"),
           "lost=" + std::to_string(s.eventsLost) + "/" + std::to_string(s.rtBuffersLost) + " " + Fmt(u));
    DeleteFileA(p2.c_str());
  }

  // ---- E10 every zone ----
  {
    int zones = 0, checked = 0, bad = 0;
    std::string firstBad;
    DYNAMIC_TIME_ZONE_INFORMATION dz{};
    for (DWORD i = 0; EnumDynamicTimeZoneInformation(i, &dz) == ERROR_SUCCESS; ++i) {
      ++zones;
      char key[128];
      WideCharToMultiByte(CP_UTF8, 0, dz.TimeZoneKeyName, -1, key, sizeof(key), nullptr, nullptr);
      TIME_ZONE_INFORMATION cur{};
      GetTimeZoneInformationForYear(2026, &dz, &cur);
      TzYear fb;
      WinTz tz(key, fb);
      for (int y = 2019; y <= 2031; ++y) {
        TIME_ZONE_INFORMATION t{};
        if (!GetTimeZoneInformationForYear(static_cast<USHORT>(y), &dz, &t)) continue;
        TzYear r;
        r.bias = static_cast<int>(t.Bias);
        r.standardBias = static_cast<int>(t.StandardBias);
        r.daylightBias = static_cast<int>(t.DaylightBias);
        auto cv = [](const SYSTEMTIME& s) {
          TzDate d;
          d.year = s.wYear; d.month = s.wMonth; d.dayOfWeek = s.wDayOfWeek; d.day = s.wDay;
          d.hour = s.wHour; d.minute = s.wMinute; d.second = s.wSecond; d.millis = s.wMilliseconds;
          return d;
        };
        r.standardDate = cv(t.StandardDate);
        r.daylightDate = cv(t.DaylightDate);
        tz.SetYear(y, r);
      }
      // every 3 h over 2020..2030 (plus the minute after each found switch)
      const int64_t from = LocalToUtc(FixedTz(0), 2020, 1, 1, 0, 0), to = LocalToUtc(FixedTz(0), 2030, 12, 31, 0, 0);
      int64_t prevOff = INT64_MIN;
      for (int64_t t = from; t < to; t += 3 * kHourMs) {
        auto check = [&](int64_t at) {
          const int64_t ft = at * 10000 + 116444736000000000LL;
          FILETIME f{static_cast<DWORD>(ft & 0xffffffff), static_cast<DWORD>(ft >> 32)};
          SYSTEMTIME su, sl;
          FileTimeToSystemTime(&f, &su);
          if (!SystemTimeToTzSpecificLocalTimeEx(&dz, &su, &sl)) return;
          FILETIME lf;
          SystemTimeToFileTime(&sl, &lf);
          const int64_t lms = ((static_cast<int64_t>(lf.dwHighDateTime) << 32 | lf.dwLowDateTime) - 116444736000000000LL) / 10000;
          ++checked;
          const int64_t want = lms - at;
          const int64_t got = tz.OffsetMs(at);
          if (want != got) {
            ++bad;
            if (firstBad.empty()) firstBad = std::string(key) + " at " + std::to_string(at) + " want " + std::to_string(want) + " got " + std::to_string(got);
          }
          return;
        };
        check(t);
        const int64_t off = tz.OffsetMs(t);
        if (prevOff != INT64_MIN && off != prevOff) {
          for (int64_t m = t - 3 * kHourMs; m <= t; m += 15 * kMinuteMs) check(m);
        }
        prevOff = off;
      }
    }
    std::printf("INFO E10 pure WinTz vs Windows: zones=%d checks=%d mismatches=%d %s\n", zones, checked, bad, firstBad.c_str());
    // what the service really uses: OsTz (Windows' own conversion); its
    // local days must tile 2020..2030 in every zone and start at (or, when a
    // zone springs forward at midnight, just after) local midnight
    int tzones = 0, days = 0, badDays = 0;
    std::string firstBadDay;
    DYNAMIC_TIME_ZONE_INFORMATION z{};
    for (DWORD i = 0; EnumDynamicTimeZoneInformation(i, &z) == ERROR_SUCCESS; ++i) {
      ++tzones;
      const OsTz otz(&z);
      Window d = periods::Day(LocalToUtc(FixedTz(0), 2020, 1, 2, 0, 0), otz);
      for (int k = 0; k < 3650; ++k) {
        const Window n = periods::Day(d.end, otz);
        ++days;
        const int64_t localStart = n.start + otz.OffsetMs(n.start);
        const int64_t intoDay = ((localStart % kDayMs) + kDayMs) % kDayMs;
        const bool ok = n.start == d.end && n.length() >= 22 * kHourMs && n.length() <= 26 * kHourMs && intoDay <= kHourMs &&
                        n.start % kBucketMs == 0;
        if (!ok) {
          ++badDays;
          if (firstBadDay.empty()) {
            char key[128];
            WideCharToMultiByte(CP_UTF8, 0, z.TimeZoneKeyName, -1, key, sizeof(key), nullptr, nullptr);
            firstBadDay = std::string(key) + " start=" + std::to_string(n.start) + " len=" + std::to_string(n.length());
          }
        }
        d = n;
      }
    }
    Report("E10", tzones > 50 && badDays == 0 ? "PASS" : "FAILED",
           "zones=" + std::to_string(tzones) + " days=" + std::to_string(days) + " badDays=" + std::to_string(badDays) + " " + firstBadDay);

    const WinTz sys = ReadSystemTz(NowMs());
    std::printf("INFO system tz=%s offset_now=%lld\n", sys.key().c_str(), static_cast<long long>(sys.OffsetMs(NowMs())));
  }

  // ---- E11 crash + restart ----
  {
    const std::string p3 = dir + "aethone_sdm_s2_crash.tsv";
    DeleteFileA(p3.c_str());
    const int64_t a = NowMs();
    Child c = Run("\"" + SelfPath() + "\" --crash-child \"" + p3 + "\"", 300000);
    DWORD code = 0;
    if (c.ok) GetExitCodeProcess(c.pi.hProcess, &code);
    Service again;
    ServiceConfig c3;
    c3.storePath = p3;
    c3.sessionName = "AETHONE-SDM-S2-CHILD";  // the crashed child's session is still there
    c3.flushSeconds = 3600;
    again.Start(c3, &err);
    Sleep(1000);
    again.FlushNow();
    const Usage u = Q(again, curlApp, a);
    const ServiceStats s = again.Stats();
    again.Stop();
    const bool saved = c.out.find("CHILD saved ok=1") != std::string::npos;
    // the first 5 MB were saved; the second never reached disk; the span is not exact
    const bool pass = saved && code == 9 && s.loadReason.empty() && u.down > 5000000 && u.down < 5500000 &&
                      u.quality == Quality::kLowerBound && s.etwError.empty();
    Report("E11", !saved ? "BLOCKED" : pass ? "PASS" : "FAILED",
           "exit=" + std::to_string(code) + " load=" + (s.loadReason.empty() ? std::string("ok") : s.loadReason) + " restartedEtw=" +
               (s.etwError.empty() ? "ok" : s.etwError) + " " + Fmt(u));
    DeleteFileA(p3.c_str());
  }

  // ---- E13 wall clock set back ----
  {
    const std::string p4 = dir + "aethone_sdm_s2_clock.tsv";
    DeleteFileA(p4.c_str());
    Service ck;
    ServiceConfig c4;
    c4.storePath = p4;
    c4.sessionName = "AETHONE-SDM-S2-CLOCK";
    c4.flushSeconds = 3600;
    ck.Start(c4, &err);
    Sleep(1000);
    SYSTEMTIME orig;
    GetSystemTime(&orig);
    FILETIME f;
    SystemTimeToFileTime(&orig, &f);
    ULARGE_INTEGER x;
    x.LowPart = f.dwLowDateTime;
    x.HighPart = f.dwHighDateTime;
    x.QuadPart += 2ull * 86400ull * 10000000ull;  // +2 days
    FILETIME f2{x.LowPart, x.HighPart};
    SYSTEMTIME fwd;
    FileTimeToSystemTime(&f2, &fwd);
    const DWORD tick0 = GetTickCount();
    if (!SetSystemTime(&fwd)) {
      Report("E13", "BLOCKED", "SetSystemTime refused: " + std::to_string(GetLastError()));
      ck.Stop();
    } else {
      Sleep(3000);  // the service sees +2 days
      bool ok = false;
      CurlDownload(curl, std::string("http://") + kHost4 + "/5MB.zip", &ok, nullptr);
      Sleep(2500);
      ck.FlushNow();
      // back to the real time (plus what elapsed)
      SYSTEMTIME now0;
      SystemTimeToFileTime(&orig, &f);
      x.LowPart = f.dwLowDateTime;
      x.HighPart = f.dwHighDateTime;
      x.QuadPart += static_cast<ULONGLONG>(GetTickCount() - tick0) * 10000ull;
      FILETIME f3{x.LowPart, x.HighPart};
      FileTimeToSystemTime(&f3, &now0);
      const bool back = SetSystemTime(&now0) != 0;
      Sleep(3000);
      ck.FlushNow();
      const ServiceStats s = ck.Stats();
      const int64_t n = NowMs();
      const Usage u = ck.Query(AppRule(curlApp, n - kDayMs, n + 3 * kDayMs), n);
      ck.Stop();
      Report("E13", back && s.clockJumps >= 2 && u.down == 0 ? "PASS" : "FAILED",
             "restored=" + std::to_string(back ? 1 : 0) + " jumps=" + std::to_string(s.clockJumps) + " curl=" + (ok ? "ok" : "fail") +
                 " queryAfterBack " + Fmt(u));
    }
    DeleteFileA(p4.c_str());
  }

  // ---- E15 least privilege: a standard user, then + Performance Log Users ----
  {
    // the probe binary must be readable by the test user
    const std::string pub = "C:\\Users\\Public\\sdm_s2_probe.exe";
    CopyFileA(SelfPath().c_str(), pub.c_str(), FALSE);
    char pw[64];
    std::snprintf(pw, sizeof(pw), "Sdm!%08lxaA9", static_cast<unsigned long>(GetTickCount() ^ GetCurrentProcessId()));
    Run(std::string("net user sdmtest ") + pw + " /add /y", 30000, true);
    const std::wstring wpw(pw, pw + std::strlen(pw));
    auto runOnce = [&](const char* tag) {
      const std::string out = std::string("C:\\Users\\Public\\sdm_limited_") + tag + ".txt";
      DeleteFileA(out.c_str());
      // run the copy as the test user
      STARTUPINFOW si{};
      si.cb = sizeof(si);
      PROCESS_INFORMATION pi{};
      std::wstring cmd = L"\"C:\\Users\\Public\\sdm_s2_probe.exe\" --limited-child " + std::wstring(out.begin(), out.end());
      if (!CreateProcessWithLogonW(L"sdmtest", L".", wpw.c_str(), LOGON_WITH_PROFILE, nullptr, &cmd[0], 0, nullptr,
                                   L"C:\\Users\\Public", &si, &pi)) {
        return std::string("RunAs failed ") + std::to_string(GetLastError());
      }
      WaitForSingleObject(pi.hProcess, 240000);
      CloseHandle(pi.hProcess);
      CloseHandle(pi.hThread);
      return ReadText(out);
    };
    const std::string plain = runOnce("plain");
    Run("net localgroup \"Performance Log Users\" sdmtest /add", 30000, true);
    const std::string group = runOnce("group");
    Run("net user sdmtest /delete", 30000, true);
    DeleteFileA(pub.c_str());
    std::printf("INFO E15 standard user: %s", plain.c_str());
    std::printf("INFO E15 + Performance Log Users: %s", group.c_str());
    const bool deniedHonest = plain.find("etw=0 reason=access-denied") != std::string::npos &&
                              plain.find("q=at-least") != std::string::npos && plain.find("ledger-fallback") != std::string::npos;
    const bool groupWorks = group.find("etw=1") != std::string::npos && group.find("src=etw") != std::string::npos;
    Report("E15a-standard-user", plain.empty() ? "BLOCKED" : deniedHonest ? "PASS" : "FAILED", "expect access-denied + Ledger lower bound");
    // a hypothesis check, not a code check: S2.5 run 1 showed StartTrace
    // succeeds for the group but EnableTraceEx2(Kernel-Network) is denied
    const bool groupDeniedHonest = group.find("etw=0") != std::string::npos && group.find("q=at-least") != std::string::npos;
    Report("E15b-perf-log-users", group.empty() ? "BLOCKED" : groupWorks ? "PASS" : groupDeniedHonest ? "PASS" : "FAILED",
           groupWorks ? "the group is enough for ETW" : "the group is NOT enough (Kernel-Network enable denied); degraded honestly");
  }

  // ---- E16 apps that go around a System Proxy (suggestion list) ----
  {
    Service px;
    ServiceConfig c5;
    c5.storePath = dir + "aethone_sdm_s2_direct.tsv";
    DeleteFileA(c5.storePath.c_str());
    c5.sessionName = "AETHONE-SDM-S2-DIRECT";
    c5.flushSeconds = 3600;
    px.Start(c5, &err);
    Sleep(1000);
    const int64_t since = NowMs();
    bool ok = false;
    CurlDownload(curl, std::string("http://") + kHost4 + "/5MB.zip", &ok, nullptr);  // direct, not via any proxy
    Sleep(2500);
    px.FlushNow();
    const auto apps = px.DirectApps(since, 256 * 1024);
    px.Stop();
    bool found = false;
    for (const auto& a : apps) found = found || a.first == curlApp;
    Report("E16-direct-apps", ok ? (found ? "PASS" : "FAILED") : "BLOCKED", "apps=" + std::to_string(apps.size()));
    DeleteFileA(c5.storePath.c_str());
  }

  // ---- E17 (S3.9) cap watch on real ETW: timed flush 1 h, so only the
  // watch can record during the download; a control download unwatched ----
  {
    Service cw;
    ServiceConfig c6;
    c6.storePath = dir + "aethone_sdm_s2_watch.tsv";
    DeleteFileA(c6.storePath.c_str());
    c6.sessionName = "AETHONE-SDM-S2-WATCH";
    c6.flushSeconds = 3600;
    cw.Start(c6, &err);
    Sleep(1000);
    cw.SetFlushListener(&OnWatchFlush);
    const ServiceStats s0 = cw.Stats();
    bool ok1 = false;
    CurlDownload(curl, std::string("http://") + kHost4 + "/5MB.zip", &ok1, nullptr);  // nothing watched
    Sleep(2500);
    const ServiceStats s1 = cw.Stats();
    const int64_t headroom = 1024 * 1024;
    g_watchFlushAt.store(0);
    cw.SetCapWatch({{curlApp, headroom}});
    const int64_t w0 = NowMs();
    bool ok2 = false;
    const uint64_t truth = CurlDownload(curl, std::string("http://") + kHost4 + "/10MB.zip", &ok2, nullptr);
    const int64_t w1 = NowMs();
    Sleep(2500);
    const ServiceStats s2 = cw.Stats();
    cw.SetCapWatch({});
    cw.FlushNow();
    const Usage wu = Q(cw, curlApp, w0 - kMinuteMs);
    cw.Stop();
    const int64_t at = g_watchFlushAt.load();
    const bool controlQuiet = s1.flushes == s0.flushes && s1.earlyFlushes == s0.earlyFlushes;
    const bool early = s2.earlyFlushes > s1.earlyFlushes && at > 0;
    // rough crossing estimate: start + duration x headroom / bytes (includes connect time: an estimate only)
    const double wdur = static_cast<double>(w1 - w0);
    const double crossEst = truth > 0 ? static_cast<double>(w0) + wdur * static_cast<double>(headroom) / static_cast<double>(truth) : 0;
    char info[256];
    std::snprintf(info, sizeof(info),
                  "control(flushes+%llu early+%llu) early=%llu first_early_after_start_ms=%lld download_ms=%.0f "
                  "bytes=%llu est_latency_after_crossing_ms=%.0f recorded_down=%lld",
                  static_cast<unsigned long long>(s1.flushes - s0.flushes),
                  static_cast<unsigned long long>(s1.earlyFlushes - s0.earlyFlushes),
                  static_cast<unsigned long long>(s2.earlyFlushes - s1.earlyFlushes),
                  static_cast<long long>(at > 0 ? at - w0 : -1), wdur, static_cast<unsigned long long>(truth),
                  at > 0 && crossEst > 0 ? static_cast<double>(at) - crossEst : -1.0, static_cast<long long>(wu.down));
    Report("E17-cap-watch", ok1 && ok2 ? (controlQuiet && early ? "PASS" : "FAILED") : "BLOCKED", info);
    DeleteFileA(c6.storePath.c_str());
  }

  // leftover sessions
  {
    Child q = Run("logman query -ets", 30000);
    const bool left = q.out.find("AETHONE-SDM") != std::string::npos;
    Report("E14-cleanup", left ? "FAILED" : "PASS", left ? q.out : "no AETHONE-SDM session left");
  }
  DeleteFileA(storePath.c_str());
  DeleteFileA(coreExe.c_str());
  std::printf("SUMMARY failed=%d\n", g_failed);
  return g_failed == 0 ? 0 : 1;
}
