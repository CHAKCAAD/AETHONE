// sdm_e2e_win.cpp — S3.9.1 Windows end-to-end test of the Smart Data Manager
// quota chain on a REAL Windows machine (CI runner, admin). TEST ONLY.
//
// It drives the PRODUCTION engine entry points — the same functions the
// Flutter channel calls (desktop_engine.h: SdmStart / SdmStop /
// SdmUpsertRuleJson / SdmSetScopeJson / SdmSetSwitchesJson /
// SdmRuleOpJson / SdmQuotaStateJson / SdmStatusJson) — and the production
// System Proxy front + bypass relay (windows_net.h). Nothing in the chain is
// re-implemented here:
//
//   real traffic of a test app ─► Kernel-Network ETW ─► Service (sdm_windows)
//   ─► Meter / CapWatch ─► service wake ─► early flush ─► UsageStore ─►
//   flush listener (SdmWake) ─► planner thread (SdmCycleLocked: Controller::
//   RunCycle) ─► published plan ─► front quota hook (SdmFrontQuota: strict
//   loopback owner lookup + Controller::Refuse) ─► the app's NEW connection
//   through the front is refused.
//
// Safety (the hard boundaries hold in the test too):
//   * no system setting changes: the System Proxy is NOT set (the test apps
//     name the front explicitly), no route / firewall / WFP / adapter change;
//   * the enforcement scope holds only this test's own copies of the
//     generator under C:\sdm-e2e (an app nobody else runs); D5 / D6 stay off;
//   * the user files (%APPDATA%\aethone\sdm_config.tsv / sdm_usage.tsv) are
//     moved aside first and put back at the end; C:\sdm-e2e is removed.
//
// Output: RESULT <id> <PASS|FAILED|BLOCKED|NOT TESTED> <detail>,
//         SAMPLE <scenario> ... (one line per E17 sample, all stage times),
//         STAT <name> ... (latency / cost summaries).
//
// usage: sdm_e2e_win.exe <path-of-sdm_e2e_tgen.exe> [samplesPerScenario]
//        sdm_e2e_win.exe child <readyFile> <stopFile>   (the crash test's engine)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <windows.h>
#include <psapi.h>
#include <shlobj.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <thread>
#include <vector>

#include "desktop_shared/desktop_engine.h"
#include "desktop_shared/sdm_model.h"
#include "desktop_shared/sdm_windows.h"
#include "desktop_shared/windows_net.h"

using namespace aethone;

namespace {

int g_failed = 0;
const char* kHost = "ipv4.download.thinkbroadband.com";
const std::string kBase = "C:\\sdm-e2e";

void Report(const char* id, const char* verdict, const std::string& detail) {
  std::printf("RESULT %s %s %s\n", id, verdict, detail.c_str());
  std::fflush(stdout);
  if (std::strcmp(verdict, "FAILED") == 0) ++g_failed;
}

int64_t Now() { return sdm::win::NowMs(); }

std::string Lower(std::string s) {
  for (char& c : s) c = (c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : c;
  return s;
}
std::string JsonEsc(const std::string& s) {
  std::string o;
  for (char c : s) {
    if (c == '\\' || c == '"') o += '\\';
    o += c;
  }
  return o;
}
// the number after "key": at or after pos
double NumAfter(const std::string& j, size_t pos, const std::string& key, bool* found = nullptr) {
  if (found) *found = false;
  if (pos == std::string::npos) return 0;
  const size_t k = j.find("\"" + key + "\":", pos);
  if (k == std::string::npos) return 0;
  if (found) *found = true;
  return std::atof(j.c_str() + k + key.size() + 3);
}
std::string StrAfter(const std::string& j, size_t pos, const std::string& key) {
  if (pos == std::string::npos) return "";
  const size_t k = j.find("\"" + key + "\":\"", pos);
  if (k == std::string::npos) return "";
  const size_t b = k + key.size() + 4;
  const size_t e = j.find('"', b);
  return e == std::string::npos ? "" : j.substr(b, e - b);
}
// quota state: the plan entry of an app — 1 block, 0 not, -1 absent
int AppBlock(const std::string& state, const std::string& app) {
  const std::string l = Lower(state);
  const std::string needle = "{\"app\":\"" + JsonEsc(Lower(app)) + "\",\"block\":";
  const size_t p = l.find(needle);
  if (p == std::string::npos) return -1;
  return l.compare(p + needle.size(), 4, "true") == 0 ? 1 : 0;
}
size_t RulePos(const std::string& state, const std::string& id) { return state.find("{\"id\":\"" + id + "\""); }

// ---- processes ----
struct Proc {
  HANDLE h = nullptr;
  DWORD pid = 0;
};
Proc Spawn(const std::string& exe, const std::string& args) {
  std::string cmd = "\"" + exe + "\" " + args;
  STARTUPINFOA si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  Proc p;
  std::vector<char> buf(cmd.begin(), cmd.end());
  buf.push_back(0);
  if (!CreateProcessA(exe.c_str(), buf.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    return p;
  }
  CloseHandle(pi.hThread);
  p.h = pi.hProcess;
  p.pid = pi.dwProcessId;
  return p;
}
int Wait(Proc& p, DWORD ms) {
  if (p.h == nullptr) return -1;
  if (WaitForSingleObject(p.h, ms) != WAIT_OBJECT_0) {
    TerminateProcess(p.h, 99);
    WaitForSingleObject(p.h, 5000);
  }
  DWORD rc = 0;
  GetExitCodeProcess(p.h, &rc);
  CloseHandle(p.h);
  p.h = nullptr;
  return static_cast<int>(rc);
}
bool Running(const Proc& p) { return p.h != nullptr && WaitForSingleObject(p.h, 0) == WAIT_TIMEOUT; }
std::string ReadFileStr(const std::string& path) {
  FILE* f = std::fopen(path.c_str(), "rb");
  if (f == nullptr) return "";
  std::string s;
  char b[4096];
  size_t n;
  while ((n = std::fread(b, 1, sizeof(b), f)) > 0) s.append(b, n);
  std::fclose(f);
  return s;
}
double KV(const std::string& s, const std::string& key) {
  const size_t p = s.find(key + "=");
  return p == std::string::npos ? 0 : std::atof(s.c_str() + p + key.size() + 1);
}

std::string g_tgen;  // source exe
std::string AppDir(const std::string& name) { return kBase + "\\" + name; }
std::string AppExe(const std::string& name) { return AppDir(name) + "\\tgen.exe"; }
bool MakeApp(const std::string& name) {
  CreateDirectoryA(AppDir(name).c_str(), nullptr);
  return CopyFileA(g_tgen.c_str(), AppExe(name).c_str(), FALSE) != 0;
}
int Probe1(const std::string& app, int port) {
  Proc p = Spawn(AppExe(app), "probe1 " + std::to_string(port));
  return Wait(p, 20000);
}

double FrontQuotaRefusals() {
  const std::string st = SdmQuotaStateJson();
  return NumAfter(st, st.find("\"engine\":"), "frontRefused");
}
// one CONNECT through the front: true only when the QUOTA hook refused it
// (the front's quota counter moved), not when a dial failed
bool QuotaRefused(const std::string& app, int port) {
  const double a = FrontQuotaRefusals();
  const int rc = Probe1(app, port);
  return rc == 3 && FrontQuotaRefusals() > a;
}

// CPU of this process by cycle count (QueryProcessCycleTime: exact, unlike
// GetProcessTimes' ~15.6 ms tick); converted to ms with the cycle rate a
// busy spin of this thread measured (g_cyclesPerMs)
double g_cyclesPerMs = 0;
double Cycles() {
  ULONG64 c = 0;
  QueryProcessCycleTime(GetCurrentProcess(), &c);
  return static_cast<double>(c);
}
void CalibrateCycles() {
  ULONG64 a = 0, b = 0;
  QueryThreadCycleTime(GetCurrentThread(), &a);
  LARGE_INTEGER f, t0, t1;
  QueryPerformanceFrequency(&f);
  QueryPerformanceCounter(&t0);
  volatile double x = 1;
  do {
    for (int i = 0; i < 10000; ++i) x = std::sqrt(x + 1.0);
    QueryPerformanceCounter(&t1);
  } while (t1.QuadPart - t0.QuadPart < f.QuadPart / 4);
  QueryThreadCycleTime(GetCurrentThread(), &b);
  const double ms = static_cast<double>(t1.QuadPart - t0.QuadPart) * 1000.0 / static_cast<double>(f.QuadPart);
  g_cyclesPerMs = ms > 0 ? static_cast<double>(b - a) / ms : 0;
}
size_t PeakWsKB() {
  PROCESS_MEMORY_COUNTERS pmc{};
  GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof(pmc));
  return pmc.PeakWorkingSetSize / 1024;
}

std::string Upsert(const std::string& id, const std::string& app, int64_t limit, const std::string& period,
                   const std::string& action, int64_t from = 0, int64_t to = 0);
// S3.9.1: a rule counts from its creation and the 15-min bucket it was
// created in is left out (SetBase is not wired in production): until the
// next bucket boundary it has NO figure. So every rule of the test is created
// BEFORE a bucket boundary g_B and the samples run after it: DAILY rules then
// read «at-least» (the creation bucket is left out), CUSTOM windows from g_B
// read «exact» (created before their window: nothing left out).
int64_t g_B = 0;
struct PreRule {
  std::string id, app, exe;
  bool exact = false;
};
PreRule Pre(const std::string& app, int64_t cap, bool exact, const std::string& action = "BLOCK") {
  PreRule p;
  MakeApp(app);
  p.app = app;
  p.exe = AppExe(app);
  p.id = "e2e-" + app;
  p.exact = exact;
  const std::string st = exact ? Upsert(p.id, p.exe, cap, "CUSTOM", action, g_B, g_B + 4 * 3600 * 1000LL)
                               : Upsert(p.id, p.exe, cap, "DAILY", action);
  if (st.find("\"error\"") != std::string::npos) {
    Report("E2E-setup", "FAILED", "upsert " + p.id + " " + st.substr(0, 120));
    p.id.clear();
  }
  return p;
}
std::string Upsert(const std::string& id, const std::string& app, int64_t limit, const std::string& period,
                   const std::string& action, int64_t from, int64_t to) {
  SdmRuleInput r;
  r.id = id;
  r.app = app;
  r.limitBytes = limit;
  r.period = period;
  r.action = action;
  r.customFrom = from;
  r.customTo = to;
  return SdmUpsertRuleJson(r);
}

struct Cw {
  double watched = 0, hits = 0, early = 0, flushes = 0, saves = 0, hitEv = 0, hitSeen = 0, earlyMs = 0, lastFlush = 0;
  double events = 0, lost = 0, buffersLost = 0, cpu = 0, ws = 0, attributed = 0, unattributed = 0, overhead = 0;
  bool etw = false;
};
Cw ReadCw() {
  const std::string s = SdmStatusJson();
  Cw c;
  c.etw = s.find("\"etw\":true") != std::string::npos;
  const size_t p = s.find("\"capWatch\":");
  c.watched = NumAfter(s, p, "watchedApps");
  c.hits = NumAfter(s, p, "hits");
  c.early = NumAfter(s, p, "earlyFlushes");
  c.flushes = NumAfter(s, p, "flushes");
  c.saves = NumAfter(s, p, "saves");
  c.hitEv = NumAfter(s, p, "hitEventMs");
  c.hitSeen = NumAfter(s, p, "hitSeenMs");
  c.earlyMs = NumAfter(s, p, "earlyFlushMs");
  c.lastFlush = NumAfter(s, p, "lastFlushMs");
  const size_t m = s.find("\"meter\":");
  c.events = NumAfter(s, m, "events");
  c.attributed = NumAfter(s, m, "attributed");
  c.unattributed = NumAfter(s, m, "unattributed");
  c.overhead = NumAfter(s, m, "overhead");
  c.lost = NumAfter(s, m, "eventsLost");
  c.buffersLost = NumAfter(s, m, "buffersLost");
  const size_t q = s.find("\"process\":");
  c.cpu = NumAfter(s, q, "cpuSec");
  c.ws = NumAfter(s, q, "workingSetKB");
  return c;
}
bool WaitWatched(double n, int ms) {
  const int64_t end = Now() + ms;
  while (Now() < end) {
    if (ReadCw().watched == n) return true;
    Sleep(20);
  }
  return false;
}

// ---- E17 samples ----
struct Scenario {
  const char* name;
  int64_t cap;
  const char* path;  // file on kHost
  int rateKBps, conns;
  int64_t stopAfter;
  int burstOn, burstOff;
  bool cpuLoad, outConcurrent;
};
struct Sample {
  std::string scen;
  bool ok = false, blocked = false, refused = false, early = false, outBlocked = false, outRefusedAfter = false;
  bool preAllowed = false, recAtLeastCap = false, qualityKept = false;
  double start = 0, conn = 0, cross = 0, hitEv = 0, hitSeen = 0, record = 0, planPoll = 0, planBuilt = 0,
         refusedAt = 0, refusedStart = 0, lastAllowed = 0, end = 0;
  bool d3Violation = false;  // a quota refusal answered before the blocking plan was built
  double total = 0, usedAtBlock = 0, cap = 0, allowedAfterRefused = 0, frontRefused = 0, ownerUnknown = 0;
  bool exact = false;
  std::string quality;
  std::string endState;  // the rule's figure after the sample (diagnostics)
};
std::vector<Sample> g_samples;
int g_appSeq = 0;
int g_front = 0;

// one E17 sample on a rule created before g_B (DAILY: «at-least»; CUSTOM
// from g_B: «exact»); the rule enters the enforcement scope only now
std::string RuleDiag(const std::string& state, const std::string& id) {
  const size_t rp = RulePos(state, id);
  if (rp == std::string::npos) return "absent";
  const size_t sp = state.find("\"status\":", rp);
  const size_t next = state.find("{\"id\":", rp + 1);
  if (sp == std::string::npos || (next != std::string::npos && sp > next)) return "no-status";
  char b[256];
  std::snprintf(b, sizeof(b), "used=%.0f quality=%s source=%s", NumAfter(state, sp, "used"),
                StrAfter(state, sp, "quality").c_str(), StrAfter(state, sp, "source").c_str());
  const size_t r0 = state.find("\"qualityReasons\":[", sp);
  const size_t r1 = r0 == std::string::npos ? r0 : state.find(']', r0);
  return std::string(b) + " reasons=" + (r1 == std::string::npos ? "" : state.substr(r0 + 18, r1 - r0 - 18));
}
Sample RunSample(const Scenario& sc, int rep, const PreRule& pr) {
  Sample s;
  s.scen = sc.name;
  s.cap = static_cast<double>(sc.cap);
  if (pr.id.empty()) return s;
  const std::string app = pr.app;
  const std::string exe = pr.exe;
  const std::string id = pr.id;
  s.exact = pr.exact;
  std::string st = SdmSetScopeJson({exe});
  if (st.find("\"error\"") != std::string::npos) {
    Report("E2E-setup", "FAILED", "scope " + st.substr(0, 120));
    return s;
  }
  const bool watched = WaitWatched(1, 20000);
  // D3: nothing is refused before a recorded figure reaches the cap
  s.preAllowed = Probe1(app, g_front) == 0 && AppBlock(SdmQuotaStateJson(), exe) != 1;
  std::vector<std::thread> load;
  std::atomic<bool> loadStop{false};
  if (sc.cpuLoad) {
    const unsigned n = std::max(2u, std::thread::hardware_concurrency()) * 2;
    for (unsigned i = 0; i < n; ++i) {
      load.emplace_back([&loadStop] {
        volatile double x = 1;
        while (!loadStop.load()) x = std::sqrt(x + 1.0);
      });
    }
  }
  const Cw c0 = ReadCw();
  const std::string sq0 = SdmQuotaStateJson();
  const double fr0 = NumAfter(sq0, sq0.find("\"engine\":"), "frontRefused");
  const double ou0 = NumAfter(sq0, sq0.find("\"engine\":"), "ownerUnknown");
  const std::string dir = AppDir(app);
  Proc probe = Spawn(exe, "probe " + std::to_string(g_front) + " 20 40000 \"" + dir + "\\probe.txt\"");
  Sleep(100);
  Proc out;
  if (sc.outConcurrent) {
    out = Spawn(AppExe("out"), std::string("dl ") + kHost + " /5MB.zip 0 0 1 0 0 0 \"" + AppDir("out") + "\\dl.txt\"");
  }
  char args[512];
  std::snprintf(args, sizeof(args), "dl %s %s %lld %d %d %lld %d %d \"%s\\dl.txt\"", kHost, sc.path,
                static_cast<long long>(sc.cap), sc.rateKBps, sc.conns, static_cast<long long>(sc.stopAfter), sc.burstOn,
                sc.burstOff, dir.c_str());
  Proc dl = Spawn(exe, args);
  // poll the engine's published state (10 ms) for the stage times
  const int64_t deadline = Now() + 60000;
  bool outSeenBlocked = false;
  const double hitsSeen = c0.hits;
  int64_t dlEndAt = 0;
  while (Now() < deadline) {
    const double t = static_cast<double>(Now());
    const Cw c = ReadCw();
    if (s.hitEv == 0 && c.hits > hitsSeen) {
      s.hitEv = c.hitEv;
      s.hitSeen = c.hitSeen;
    }
    const std::string state = SdmQuotaStateJson();
    if (!s.blocked && AppBlock(state, exe) == 1) {
      s.blocked = true;
      // the record behind the block: the last flush before the blocking
      // plan; early when that flush was a cap-watch flush
      const Cw cb = ReadCw();
      if (cb.flushes > c0.flushes) {
        s.record = cb.lastFlush;
        s.early = cb.early > c0.early && cb.earlyMs == cb.lastFlush;
      }
      s.planPoll = t;
      s.planBuilt = NumAfter(state, 0, "builtAt");
      const size_t rp = RulePos(state, id);
      s.usedAtBlock = NumAfter(state, rp, "used");
      s.quality = StrAfter(state, rp, "quality");
    }
    if (AppBlock(state, AppExe("out")) == 1) outSeenBlocked = true;
    if (s.blocked && !Running(dl) && !Running(probe) && !Running(out)) break;
    if (!Running(dl) && dlEndAt == 0) dlEndAt = Now();
    // download over and still no block: give the engine 20 s more (a timed flush), then stop
    if (!s.blocked && dlEndAt != 0 && Now() - dlEndAt > 20000) break;
    Sleep(10);
  }
  loadStop = true;
  for (auto& th : load) th.join();
  Wait(dl, 60000);
  Wait(probe, 45000);
  if (out.h != nullptr) Wait(out, 60000);
  const std::string d = ReadFileStr(dir + "\\dl.txt");
  const std::string p = ReadFileStr(dir + "\\probe.txt");
  s.ok = KV(d, "ok") == 1 && watched;
  s.start = KV(d, "start");
  s.conn = KV(d, "first_conn");
  s.cross = KV(d, "cross");
  s.end = KV(d, "end");
  s.total = KV(d, "total");
  s.refusedAt = KV(p, "first_refused_done");  // the first refusal's ANSWER (the hook decided at or before it)
  s.refusedStart = KV(p, "first_refused");
  s.lastAllowed = KV(p, "last_allowed_start");
  s.allowedAfterRefused = KV(p, "allowed_after_refused_answer");
  s.refused = s.refusedAt > 0;
  s.outBlocked = outSeenBlocked;
  s.recAtLeastCap = s.usedAtBlock >= s.cap;
  s.qualityKept = s.exact ? s.quality == "exact" : s.quality == "at-least";
  const std::string sq1 = SdmQuotaStateJson();
  s.frontRefused = NumAfter(sq1, sq1.find("\"engine\":"), "frontRefused") - fr0;
  // quota decisions whose owner lookup answered nothing (fail-open) during the sample
  s.ownerUnknown = NumAfter(sq1, sq1.find("\"engine\":"), "ownerUnknown") - ou0;
  // a refusal counts only when the front's QUOTA hook refused (its counter)
  // after the plan blocked — a failed dial also answers 502
  // (one clock: both sides read GetSystemTimePreciseAsFileTime)
  s.d3Violation = s.refused && s.frontRefused > 0 && (!s.blocked || s.refusedAt < s.planBuilt);
  s.refused = s.refused && s.blocked && s.frontRefused > 0 && s.refusedAt >= s.planBuilt;
  if (sc.outConcurrent) {
    const std::string od = ReadFileStr(AppDir("out") + "\\dl.txt");
    // the out-of-scope app still reaches the network through the front
    s.outRefusedAfter = Probe1("out", g_front) != 0;
    if (KV(od, "ok") != 1) s.ok = false;
  }
  s.endState = RuleDiag(SdmQuotaStateJson(), id);
  const double z = s.cross;
  auto rel = [z](double v) { return v > 0 && z > 0 ? v - z : -1.0; };
  std::printf(
      "SAMPLE %s%s rep=%d app=%s cap=%lld ok=%d watched=%d pre_allowed=%d blocked=%d refused=%d early=%d "
      "out_blocked=%d out_refused_after=%d quality=%s used_at_block=%.0f total=%.0f "
      "connect_ms=%.1f cross_after_start_ms=%.1f | after_cross_ms: etw_event=%.1f consumer=%.1f record=%.1f "
      "plan_built=%.1f plan_seen=%.1f refused_answer=%.1f refused_attempt_start=%.1f last_allowed_start=%.1f "
      "allowed_after_refused_answer=%.0f d3_violation=%d "
      "front_quota_refusals=%.0f owner_unknown=%.0f | rule_after: %s\n",
      sc.name, s.exact ? "+exact" : "+atleast", rep, app.c_str(), static_cast<long long>(sc.cap), s.ok, watched, s.preAllowed, s.blocked, s.refused,
      s.early, s.outBlocked, s.outRefusedAfter, s.quality.c_str(), s.usedAtBlock, s.total, s.conn - s.start,
      s.cross - s.start, rel(s.hitEv), rel(s.hitSeen), rel(s.record), rel(s.planBuilt), rel(s.planPoll),
      rel(s.refusedAt), rel(s.refusedStart), rel(s.lastAllowed), s.allowedAfterRefused, s.d3Violation, s.frontRefused,
      s.ownerUnknown, s.endState.c_str());
  std::fflush(stdout);
  SdmRuleOpJson("delete", id, 0);
  SdmSetScopeJson({});
  return s;
}

void Stat(const char* name, std::vector<double> v) {
  v.erase(std::remove_if(v.begin(), v.end(), [](double x) { return x < -1e8 || std::isnan(x); }), v.end());
  if (v.empty()) {
    std::printf("STAT %s n=0\n", name);
    return;
  }
  std::sort(v.begin(), v.end());
  double sum = 0;
  for (double x : v) sum += x;
  const size_t i95 = static_cast<size_t>(std::ceil(0.95 * static_cast<double>(v.size()))) - 1;
  std::printf("STAT %s n=%zu mean=%.1f p95=%.1f min=%.1f max=%.1f spread=%.1f\n", name, v.size(),
              sum / static_cast<double>(v.size()), v[std::min(i95, v.size() - 1)], v.front(), v.back(),
              v.back() - v.front());
  std::fflush(stdout);
}

// ---- stress: the mu / wakeMu hand-off of the real Service (LedgerTap,
// SetCapWatch, FlushNow, Stats from several threads at once) ----
void StressService() {
  sdm::win::Service svc;
  sdm::win::ServiceConfig cfg;
  cfg.storePath = kBase + "\\stress_usage.tsv";
  cfg.sessionName = "AETHONE-SDM-E2E-STRESS";
  cfg.flushSeconds = 300;  // only the watch (or FlushNow) records
  std::string err;
  svc.Start(cfg, &err);
  const std::string app = "C:\\sdm-e2e\\stress\\a.exe";
  const std::string id = sdm::NormalizeAppId(app);
  // (a) wake-up latency: crossing -> early flush, 15 rounds
  std::vector<double> lat;
  int missed = 0;
  for (int i = 0; i < 15; ++i) {
    Sleep(1100);  // past kMinEarlyFlushMs since the previous flush
    const uint64_t e0 = svc.Stats().earlyFlushes;
    svc.SetCapWatch({{id, 100000}});
    const int64_t t0 = Now();
    svc.LedgerTap(false, app, 60000, 60000, t0);  // 120000 >= 100000: crossing
    int64_t t1 = 0;
    while (Now() - t0 < 3000) {
      if (svc.Stats().earlyFlushes > e0) {
        t1 = Now();
        break;
      }
      Sleep(1);
    }
    if (t1 == 0) ++missed;
    else lat.push_back(static_cast<double>(t1 - t0));
  }
  Stat("stress_wake_to_early_flush_ms", lat);
  // (b) hammer: 4 tap threads + watch changes + FlushNow + Stats, 5 s
  std::atomic<bool> stop{false};
  std::atomic<uint64_t> taps{0};
  std::vector<std::thread> th;
  for (int k = 0; k < 4; ++k) {
    th.emplace_back([&] {
      while (!stop) {
        svc.LedgerTap(false, app, 1000, 3000, Now());
        ++taps;
      }
    });
  }
  th.emplace_back([&] {
    int64_t h = 1;
    while (!stop) {
      svc.SetCapWatch({{id, h}});
      h = h * 7 % 1000003 + 1;
      Sleep(1);
    }
  });
  th.emplace_back([&] {
    while (!stop) {
      svc.FlushNow();
      Sleep(37);
    }
  });
  th.emplace_back([&] {
    while (!stop) {
      (void)svc.Stats();
      Sleep(3);
    }
  });
  const sdm::win::ServiceStats h0 = svc.Stats();
  const int64_t t0 = Now();
  Sleep(5000);
  stop = true;
  for (auto& t : th) t.join();
  const int64_t joined = Now() - t0;
  const sdm::win::ServiceStats h1 = svc.Stats();
  svc.SetCapWatch({});
  svc.Stop();
  DeleteFileA(cfg.storePath.c_str());
  char info[320];
  std::snprintf(info, sizeof(info),
                "wake_rounds=15 missed=%d hammer_ms=%lld taps=%llu hits=%llu early_flushes=%llu flushes=%llu",
                missed, static_cast<long long>(joined), static_cast<unsigned long long>(taps.load()),
                static_cast<unsigned long long>(h1.watchHits - h0.watchHits),
                static_cast<unsigned long long>(h1.earlyFlushes - h0.earlyFlushes),
                static_cast<unsigned long long>(h1.flushes - h0.flushes));
  const bool ok = missed == 0 && joined < 8000 && h1.earlyFlushes > h0.earlyFlushes;
  Report("E2E-wake-stress", ok ? "PASS" : "FAILED", info);
}

// ---- crash / stop persistence (a child process runs the engine) ----
// what the usage STORE holds for an app today (the store's own figure, not a
// rule's): -1 when it has no figure
double StoreBytes(const std::string& exe) {
  const std::string ov = SdmOverviewJson("day", 7, 1);
  const std::string l = Lower(ov);
  const size_t p = l.find("{\"app\":\"" + JsonEsc(Lower(exe)) + "\"");
  if (p == std::string::npos) return 0;  // nothing recorded for the app
  const size_t u = ov.find("\"usage\":", p);
  if (StrAfter(ov, u, "quality") == "none") return -1;
  return NumAfter(ov, u, "total");
}
int Child(const std::string& ready, const std::string& stopFile, const std::string& exe, const std::string& memFile) {
  SdmStart();
  Sleep(1500);
  // the meter's attributed bytes (all apps) from here on: what ETW delivered
  // and the meter charged, flushed or not (runner background traffic can
  // only make it larger, so "metered" is an upper bound for the test app)
  const double attributed0 = ReadCw().attributed;
  FILE* f = std::fopen(ready.c_str(), "w");
  if (f) std::fclose(f);
  for (int i = 0; i < 1200; ++i) {
    if (GetFileAttributesA(stopFile.c_str()) != INVALID_FILE_ATTRIBUTES) {
      SdmStop();  // controlled stop: final flush + save
      return 0;
    }
    // what this engine's store holds in memory (flushed, maybe not saved)
    const double mem = StoreBytes(exe);
    const std::string tmp = memFile + ".tmp";
    if (FILE* m = std::fopen(tmp.c_str(), "w")) {
      std::fprintf(m, "mem=%.0f metered=%.0f at=%lld\n", mem, ReadCw().attributed - attributed0,
                   static_cast<long long>(Now()));
      std::fclose(m);
      MoveFileExA(tmp.c_str(), memFile.c_str(), MOVEFILE_REPLACE_EXISTING);
    }
    Sleep(100);
  }
  return 0;
}

double RuleUsed(const std::string& id, std::string* quality) {
  const std::string st = SdmQuotaStateJson();
  const size_t rp = RulePos(st, id);
  const size_t sp = rp == std::string::npos ? rp : st.find("\"status\":", rp);
  if (quality) *quality = StrAfter(st, sp, "quality");
  return NumAfter(st, sp, "used");
}

// variant: "kill-unwatched" (no cap watched: saved every 300 s), "kill-watched"
// (a BLOCK rule in scope far from its cap: saved at least every 30 s),
// "stop" (SdmStop: final flush + save). The figures are split into:
//   persisted      — in the store file the next start loads,
//   flushed_unsaved — in the killed engine's store (memory) but not on disk,
//   not_in_store    — the app's own count minus what the store held at the
//                     end: bytes metered but not yet flushed + bytes ETW
//                     never delivered + the HTTP/TCP framing difference
//                     (not separable here; the "stop" variant, which flushes
//                     everything, shows the last two alone).
// A test with nothing recorded (mem <= 0) is FAILED, never a PASS on zeros.
void Persistence(const std::string& self, const std::string& variant, const PreRule& pr, int waitAfterMs) {
  const std::string app = pr.app;
  const std::string exe = pr.exe;
  const std::string id = pr.id;
  const bool watched = variant == "kill-watched";
  SdmSetScopeJson(watched ? std::vector<std::string>{exe} : std::vector<std::string>{});
  SdmStop();
  const std::string ready = AppDir(app) + "\\ready", stopF = AppDir(app) + "\\stop", memF = AppDir(app) + "\\mem.txt";
  Proc child = Spawn(self, "child \"" + ready + "\" \"" + stopF + "\" \"" + exe + "\" \"" + memF + "\"");
  for (int i = 0; i < 150 && GetFileAttributesA(ready.c_str()) == INVALID_FILE_ATTRIBUTES; ++i) Sleep(100);
  const bool up = GetFileAttributesA(ready.c_str()) != INVALID_FILE_ATTRIBUTES;
  Proc dl = Spawn(exe, std::string("dl ") + kHost + " /5MB.zip 0 0 1 0 0 0 \"" + AppDir(app) + "\\dl.txt\"");
  Wait(dl, 120000);
  const double truth = KV(ReadFileStr(AppDir(app) + "\\dl.txt"), "total");
  Sleep(static_cast<DWORD>(waitAfterMs));
  const std::string memS = ReadFileStr(memF);
  const double mem = KV(memS, "mem");          // the child's store just before the kill / stop
  const double metered = KV(memS, "metered");  // the child's meter (flushed or not), all apps
  if (variant == "stop") {
    FILE* f = std::fopen(stopF.c_str(), "w");
    if (f) std::fclose(f);
    Wait(child, 30000);
  } else {
    TerminateProcess(child.h, 137);  // a crash / kill: no flush, no save
    Wait(child, 10000);
  }
  SdmStart();
  Sleep(500);
  SdmSetSwitchesJson(-1, -1, -1, -1, -1);  // a forced planner pass on the loaded store
  const double persisted = std::max(0.0, StoreBytes(exe));
  std::string q;
  const double ruleUsed = RuleUsed(id, &q);
  const double flushedUnsaved = mem > persisted ? mem - persisted : 0;
  const double notInStore = truth - std::max(mem, persisted);
  // S3.9.1: not_in_store split by the child's meter: metered but not flushed
  // (lost on a kill whatever the save interval) vs never received from ETW
  // (or framing) — "metered" spans all apps, so metered_unflushed is an
  // upper bound and never_received a lower bound
  const double meteredUnflushed = metered > mem ? metered - mem : 0;
  const double neverReceived = truth > metered ? truth - metered : 0;
  char info[640];
  std::snprintf(info, sizeof(info),
                "variant=%s child_up=%d wait_after_download_ms=%d truth_bytes=%.0f metered_all_apps=%.0f "
                "store_mem_before_end=%.0f persisted=%.0f flushed_unsaved=%.0f metered_unflushed=%.0f "
                "never_received=%.0f not_in_store=%.0f lost_vs_truth_pct=%.1f rule_used_after=%.0f "
                "rule_quality_after=%s",
                variant.c_str(), up, waitAfterMs, truth, metered, mem, persisted, flushedUnsaved, meteredUnflushed,
                neverReceived, notInStore, truth > 0 ? 100.0 * (truth - persisted) / truth : -1.0, ruleUsed,
                q.c_str());
  // verdicts: a figure is never inflated past the truth (+5 % framing slack);
  // a figure that lost data is never shown as "exact"; the watched kill (saved
  // at least every 30 s; >= 45 s waited after the download) and the stop
  // keep >= 90 % of what the store held; a run that recorded nothing fails
  const bool inflated = persisted > truth * 1.05 + 65536 || ruleUsed > truth * 1.05 + 65536;
  const bool exactAfterLoss = persisted < std::max(mem, truth * 0.95) && q == "exact";
  // what each variant must show (a run that recorded nothing never passes):
  //  kill-unflushed (killed before any flush): the meter HAD >= 90 % of the
  //                 app's bytes, the store none of it, nothing persisted
  //                 (the loss is real, measured, non-zero: metered_unflushed)
  //  kill-unwatched (a flush, no save yet):    the store HAD it (mem > 0), nothing persisted
  //  kill-watched   (>= 45 s: flush + 30 s save): >= 90 % of mem persisted
  //  stop           (final flush + save):       >= 90 % of the app's bytes persisted
  bool shape = true;
  if (variant == "kill-unflushed") shape = metered >= truth * 0.9 && mem <= 0 && persisted <= 0;
  if (variant == "kill-unwatched") shape = mem > 0 && persisted < mem;
  if (variant == "kill-watched") shape = mem > 0 && persisted >= mem * 0.9;
  if (variant == "stop") shape = persisted >= truth * 0.9;
  const char* v = !up || truth <= 0 ? "BLOCKED" : (inflated || exactAfterLoss || !shape ? "FAILED" : "PASS");
  Report(("E2E-persist-" + variant).c_str(), v, info);
  SdmRuleOpJson("delete", id, 0);
  SdmSetScopeJson({});
}

// ---- runtime cost of the measuring side (no polling during the run) ----
// The rules (cost-app / cost-near / 49 dummies) are created before g_B; a
// case only sets the scope. CPU is this process (engine + an idle harness
// waiting on the download) by cycle count; wall-clock windows of one 10 MB
// (or 8 x 20 MB) download.
void Cost(const char* name, const std::string& app, int dummies, const char* path, int conns) {
  std::vector<std::string> scope;
  for (int i = 0; i < dummies; ++i) scope.push_back(AppExe("dummy" + std::to_string(i)));
  if (!app.empty()) scope.push_back(AppExe(app));
  SdmSetScopeJson(scope);
  const bool w = WaitWatched(static_cast<double>(scope.size()), 20000);
  const std::string st0 = SdmQuotaStateJson();
  const Cw a = ReadCw();
  const double cy0 = Cycles();
  const int64_t t0 = Now();
  const std::string runApp = app.empty() ? "cost" : app;
  char args[300];
  std::snprintf(args, sizeof(args), "dl %s %s 0 0 %d 0 0 0 \"%s\\cost.txt\"", kHost, path, conns,
                AppDir(runApp).c_str());
  Proc dl = Spawn(AppExe(runApp), args);
  Wait(dl, 120000);
  Sleep(1500);
  const double cy1 = Cycles();
  const int64_t t1 = Now();
  const Cw b = ReadCw();
  const std::string st1 = SdmQuotaStateJson();
  const std::string d = ReadFileStr(AppDir(runApp) + "\\cost.txt");
  const size_t e0 = st0.find("\"engine\":"), e1 = st1.find("\"engine\":");
  const double cpuMs = g_cyclesPerMs > 0 ? (cy1 - cy0) / g_cyclesPerMs : -1;
  const double mb = KV(d, "total") / 1048576.0;
  const double ev = b.events - a.events;
  std::printf(
      "STAT cost_%s watched=%.0f watch_ok=%d wall_ms=%lld bytes=%.0f events=%.0f mcycles=%.1f cpu_ms=%.1f "
      "cpu_pct_of_one_core=%.2f cpu_ms_per_MiB=%.3f us_per_event=%.2f hits=%.0f early=%.0f flushes=%.0f saves=%.0f "
      "planner_cycles=%.0f "
      "planner_last_us=%.0f planner_max_us=%.0f blocked=%d ws_kb=%.0f lost=%.0f\n",
      name, b.watched, w, static_cast<long long>(t1 - t0), KV(d, "total"), ev, (cy1 - cy0) / 1e6, cpuMs,
      t1 > t0 && cpuMs >= 0 ? 100.0 * cpuMs / static_cast<double>(t1 - t0) : -1.0, mb > 0 ? cpuMs / mb : -1.0,
      ev > 0 && cpuMs >= 0 ? cpuMs * 1000.0 / ev : -1.0, b.hits - a.hits, b.early - a.early, b.flushes - a.flushes, b.saves - a.saves,
      NumAfter(st1, e1, "cycles") - NumAfter(st0, e0, "cycles"), NumAfter(st1, e1, "cycleUs"),
      NumAfter(st1, e1, "maxCycleUs"), app.empty() ? 0 : AppBlock(st1, AppExe(app)) == 1, b.ws, b.lost - a.lost);
  std::fflush(stdout);
  if (!app.empty()) std::printf("INFO cost_%s rule_after: %s\n", name, RuleDiag(st1, "e2e-" + app).c_str());
  SdmSetScopeJson({});
}

void RemoveTree(const std::string& dir) {
  WIN32_FIND_DATAA fd;
  HANDLE h = FindFirstFileA((dir + "\\*").c_str(), &fd);
  if (h != INVALID_HANDLE_VALUE) {
    do {
      const std::string n = fd.cFileName;
      if (n == "." || n == "..") continue;
      const std::string p = dir + "\\" + n;
      if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) RemoveTree(p);
      else DeleteFileA(p.c_str());
    } while (FindNextFileA(h, &fd));
    FindClose(h);
  }
  RemoveDirectoryA(dir.c_str());
}

}  // namespace

int main(int argc, char** argv) {
  if (argc >= 6 && std::strcmp(argv[1], "child") == 0) return Child(argv[2], argv[3], argv[4], argv[5]);
  if (argc < 2) {
    std::printf("usage: sdm_e2e_win <tgen.exe> [samplesPerScenario]\n");
    return 64;
  }
  char full[MAX_PATH];
  GetFullPathNameA(argv[1], MAX_PATH, full, nullptr);
  g_tgen = full;
  const int reps = argc >= 3 ? std::max(1, std::atoi(argv[2])) : 3;
  char self[MAX_PATH];
  GetModuleFileNameA(nullptr, self, MAX_PATH);
  WSADATA w;
  WSAStartup(MAKEWORD(2, 2), &w);
  CalibrateCycles();

  // ---- isolation: the user's SDM files are moved aside, put back at the end ----
  const std::string files = Paths().filesDir;
  const std::string cfgF = files + "\\sdm_config.tsv", useF = files + "\\sdm_usage.tsv";
  const bool hadCfg = MoveFileExA(cfgF.c_str(), (cfgF + ".e2e-bak").c_str(), MOVEFILE_REPLACE_EXISTING) != 0;
  const bool hadUse = MoveFileExA(useF.c_str(), (useF + ".e2e-bak").c_str(), MOVEFILE_REPLACE_EXISTING) != 0;
  RemoveTree(kBase);
  CreateDirectoryA(kBase.c_str(), nullptr);
  CreateDirectoryA((kBase + "\\dummy").c_str(), nullptr);
  MakeApp("out");
  MakeApp("cost");
  std::printf("INFO harness=%s tgen=%s filesDir=%s reps=%d\n", self, g_tgen.c_str(), files.c_str(), reps);

  SdmStart();
  Sleep(2000);
  const Cw c0 = ReadCw();
  std::string err;
  const int relay = winnet::BypassRelayStart(&err);
  g_front = relay > 0 ? winnet::ProxyFrontStart(relay, &err) : 0;
  std::string sw = SdmSetSwitchesJson(1, -1, -1, 0, 0);  // D1 on for the test; D5 / D6 off
  const bool d56off = sw.find("\"ipv6Owner\":false") != std::string::npos &&
                      sw.find("\"endOpenFlows\":false") != std::string::npos;
  std::printf("INFO etw=%d relay=%d front=%d d5d6_off=%d err=%s\n", c0.etw, relay, g_front, d56off, err.c_str());
  if (!c0.etw || g_front <= 0) {
    Report("E2E-chain", "BLOCKED", c0.etw ? "front did not start: " + err : "ETW not running (admin needed)");
    SdmStop();
    return 0;
  }
  // D5 / D6 cannot be switched on in this build (engine lock)
  const std::string d5 = SdmSetSwitchesJson(-1, -1, -1, 1, -1), d6 = SdmSetSwitchesJson(-1, -1, -1, -1, 1);
  Report("E2E-d5d6-locked",
         d56off && d5.find("d5-not-approved") != std::string::npos && d6.find("d6-not-approved") != std::string::npos
             ? "PASS"
             : "FAILED",
         "d5=" + d5.substr(0, 40) + " d6=" + d6.substr(0, 40));
  const int64_t M = 1024 * 1024;
  const Scenario scen[] = {
      // name, cap, file, rateKBps, conns, stopAfter, burstOn, burstOff, cpuLoad, outConcurrent
      {"fast_near", 2 * M, "/10MB.zip", 0, 1, 0, 0, 0, false, true},
      {"fast_far", 8 * M, "/10MB.zip", 0, 1, 0, 0, 0, false, false},
      {"slow_2mbit", 1 * M, "/5MB.zip", 256, 1, 3 * M, 0, 0, false, false},
      {"multi_4conn", 4 * M, "/10MB.zip", 0, 4, 0, 0, 0, false, false},
      {"burst", 2 * M, "/10MB.zip", 2048, 1, 6 * M, 300, 700, false, false},
      {"cpu_load", 2 * M, "/10MB.zip", 0, 1, 0, 0, 0, true, false},
  };
  // ---- every rule of the test, created BEFORE the bucket boundary g_B ----
  const int64_t kBucket = 15 * 60000LL;
  g_B = (Now() / kBucket + 1) * kBucket;
  if (g_B - Now() < 30000) g_B += kBucket;  // room to create the rules first
  const PreRule outR = Pre("out", 512 * 1024, false);  // out of scope: a tiny cap, never in scope
  struct Planned {
    const Scenario* sc;
    int rep;
    PreRule pr;
  };
  std::vector<Planned> plan;
  for (const Scenario& sc : scen) {  // phase A: DAILY («at-least»)
    const int n = std::strcmp(sc.name, "slow_2mbit") == 0 ? 2 : reps;
    for (int r = 1; r <= n; ++r) plan.push_back({&sc, r, Pre("in" + std::to_string(++g_appSeq), sc.cap, false)});
  }
  for (int r = 1; r <= reps; ++r)  // phase B: CUSTOM from g_B («exact»)
    plan.push_back({&scen[0], r, Pre("in" + std::to_string(++g_appSeq), scen[0].cap, true)});
  for (int r = 1; r <= 2; ++r)
    plan.push_back({&scen[1], r, Pre("in" + std::to_string(++g_appSeq), scen[1].cap, true)});
  const PreRule tR = Pre("t1", 1LL << 40, false);
  const PreRule rR = Pre("r1", 1 * M, false);
  const PreRule pU = Pre("pu", 1LL << 40, true, "NOTIFY");
  const PreRule pW = Pre("pw", 1LL << 40, true);
  const PreRule pS = Pre("ps", 1LL << 40, true, "NOTIFY");
  const PreRule pF = Pre("pf", 1LL << 40, true, "NOTIFY");
  {
    MakeApp("cost");
    const std::string cst = Upsert("e2e-cost", AppExe("cost"), 1LL << 40, "DAILY", "BLOCK");
    (void)cst;
  }
  const PreRule nearR = Pre("costn", 6 * M, true);  // near-cap cost case: crossed by a 10 MB download
  for (int i = 0; i < 49; ++i) (void)Pre("dummy" + std::to_string(i), 1LL << 40, false);
  // first planner pass after g_B needs a flush covering the new bucket (15 s cadence)
  std::printf("INFO rules created; bucket boundary g_B=%lld, waiting %lld ms (+20 s for the first flush after it)\n",
              static_cast<long long>(g_B), static_cast<long long>(std::max<int64_t>(0, g_B - Now())));
  std::fflush(stdout);
  {
    const bool outAllowedPre = Probe1("out", g_front) == 0;
    Report("E2E-front-reachable", outAllowedPre ? "PASS" : "BLOCKED", "out-of-scope CONNECT through the front answered 200");
  }
  while (Now() < g_B + 20000) Sleep(500);
  const bool outAllowed0 = Probe1("out", g_front) == 0;
  for (const Planned& pl : plan) g_samples.push_back(RunSample(*pl.sc, pl.rep, pl.pr));
  // ---- verdicts over the samples ----
  int okN = 0, chainN = 0, preN = 0, outN = 0, outRefN = 0, d3N = 0, qN = 0, reAllowN = 0, earlyN = 0, d3vN = 0,
      slowRecN = 0;
  std::vector<double> lCross, lEv, lCons, lRec, lBuilt, lPlan, lRef, lEvToCons, lConsToRec, lRecToBuilt, lRecToPlan,
      lPlanToRef, over, overTruth;
  for (const Sample& s : g_samples) {
    if (!s.ok) continue;
    ++okN;
    if (s.blocked && s.refused) ++chainN;
    if (s.early) ++earlyN;
    if (s.preAllowed) ++preN;
    if (s.outBlocked) ++outN;
    if (s.outRefusedAfter) ++outRefN;
    if (s.recAtLeastCap) ++d3N;
    if (s.qualityKept) ++qN;
    if (s.allowedAfterRefused > 0) ++reAllowN;
    if (s.d3Violation) ++d3vN;
    // the crossing must be recorded within the 1 s early-flush spacing of
    // the consumer seeing it (by a watch flush or an earlier timed one)
    if (s.blocked && s.hitSeen > 0 && s.record > 0 && s.record - s.hitSeen > 1100) ++slowRecN;
    if (s.blocked && s.hitSeen <= 0) ++slowRecN;  // blocked without the watch seeing the crossing
    // E17 stage times only from samples whose whole chain was proven
    if (s.blocked && s.refused && s.cross > 0) {
      lEv.push_back(s.hitEv - s.cross);
      lCons.push_back(s.hitSeen - s.cross);
      if (s.record > 0) lRec.push_back(s.record - s.cross);
      lBuilt.push_back(s.planBuilt - s.cross);
      if (s.record > 0) lRecToBuilt.push_back(s.planBuilt - s.record);
      lPlan.push_back(s.planPoll - s.cross);
      lRef.push_back(s.refusedAt - s.cross);
      lEvToCons.push_back(s.hitSeen - s.hitEv);
      if (s.record > 0) lConsToRec.push_back(s.record - s.hitSeen);
      if (s.record > 0) lRecToPlan.push_back(s.planPoll - s.record);
      lPlanToRef.push_back(s.refusedAt - s.planPoll);
      over.push_back((s.usedAtBlock - s.cap) / 1048576.0);
      overTruth.push_back((s.total - s.cap) / 1048576.0);
    }
  }
  Stat("lat_cross_to_etw_event_ms", lEv);
  Stat("lat_cross_to_consumer_ms", lCons);
  Stat("lat_cross_to_record_ms", lRec);
  Stat("lat_cross_to_plan_built_ms", lBuilt);
  Stat("lat_cross_to_plan_seen_ms", lPlan);
  Stat("lat_cross_to_refused_ms", lRef);
  Stat("seg_etw_event_to_consumer_ms", lEvToCons);
  Stat("seg_consumer_to_record_ms", lConsToRec);
  Stat("seg_record_to_plan_built_ms", lRecToBuilt);
  Stat("seg_record_to_plan_seen_ms", lRecToPlan);
  Stat("seg_plan_seen_to_refused_ms", lPlanToRef);
  Stat("recorded_overshoot_at_block_MiB", over);
  Stat("app_total_minus_cap_MiB", overTruth);
  const int total = static_cast<int>(g_samples.size());
  char info[400];
  std::snprintf(info, sizeof(info),
                "samples=%d valid=%d chain_complete=%d early_flush=%d (ETW->CapWatch->wake->early flush->store->"
                "listener->planner->plan->front hook refused)",
                total, okN, chainN, earlyN);
  Report("E2E-chain", okN == 0 ? "BLOCKED" : (chainN == okN ? "PASS" : "FAILED"), info);
  std::snprintf(info, sizeof(info), "valid=%d record_by_cap_watch_early_flush=%d record_later_than_1100ms_after_consumer"
                "_or_unseen=%d (a timed flush that came first also counts as on time)", okN, earlyN, slowRecN);
  Report("E2E-early-flush", okN == 0 ? "BLOCKED" : (slowRecN == 0 && earlyN > 0 ? "PASS" : "FAILED"), info);
  std::snprintf(info, sizeof(info), "valid=%d allowed_before_usage=%d recorded_at_block>=cap=%d "
                "refusal_answered_before_blocking_plan=%d", okN, preN, d3N, d3vN);
  Report("E2E-d3-no-refuse-before-record",
         okN && preN == okN && d3N == okN && d3vN == 0 ? "PASS" : (okN ? "FAILED" : "BLOCKED"), info);
  std::snprintf(info, sizeof(info), "valid=%d quality_as_expected=%d (exact for the covered CUSTOM window, at-least for DAILY)",
                okN, qN);
  Report("E2E-quality-kept", okN && qN == okN ? "PASS" : (okN ? "FAILED" : "BLOCKED"), info);
  std::snprintf(info, sizeof(info), "valid=%d samples_with_an_attempt_allowed_that_started_after_the_first_refusal_"
                "answer=%d", okN, reAllowN);
  Report("E2E-refusal-holds", okN && reAllowN == 0 ? "PASS" : (okN ? "FAILED" : "BLOCKED"), info);
  const std::string outDiag = RuleDiag(SdmQuotaStateJson(), outR.id);
  const bool outAllowedEnd = Probe1("out", g_front) == 0;
  std::snprintf(info, sizeof(info), "out-of-scope app (BLOCK rule, 0.5 MiB cap, not in scope): plan_block=%d "
                "refused_after=%d allowed_at_end=%d its_rule: %s", outN, outRefN, outAllowedEnd, outDiag.c_str());
  Report("E2E-out-of-scope-unaffected", outN == 0 && outRefN == 0 && outAllowed0 && outAllowedEnd ? "PASS" : "FAILED", info);

  // ---- enforcement toggle / rule disable / pause while watched ----
  {
    const std::string exe = tR.exe;
    SdmSetScopeJson({exe});
    const bool w1 = WaitWatched(1, 20000);
    SdmRuleOpJson("enable", tR.id, 0);
    const bool w0 = WaitWatched(0, 3000);
    SdmRuleOpJson("enable", tR.id, 1);
    const bool w2 = WaitWatched(1, 3000);
    SdmRuleOpJson("pause", tR.id, Now() + 600000);
    const bool w3 = WaitWatched(0, 3000);
    SdmRuleOpJson("pause", tR.id, 0);
    const bool w4 = WaitWatched(1, 3000);
    SdmSetSwitchesJson(0, -1, -1, -1, -1);
    const bool w5 = WaitWatched(0, 3000);
    SdmSetSwitchesJson(1, -1, -1, -1, -1);
    const bool w6 = WaitWatched(1, 3000);
    SdmSetScopeJson({});
    const bool w7 = WaitWatched(0, 3000);
    SdmRuleOpJson("delete", tR.id, 0);
    std::snprintf(info, sizeof(info), "watched=%d disable->0=%d enable->1=%d pause->0=%d resume->1=%d enforce_off->0=%d "
                  "enforce_on->1=%d scope_empty->0=%d", w1, w0, w2, w3, w4, w5, w6, w7);
    Report("E2E-watch-follows-config", w1 && w0 && w2 && w3 && w4 && w5 && w6 && w7 ? "PASS" : "FAILED", info);
  }
  // ---- a block survives enforcement off/on and a controlled engine restart ----
  {
    const std::string app = rR.app;
    const std::string exe = rR.exe;
    SdmSetScopeJson({exe});
    WaitWatched(1, 20000);
    Proc dl = Spawn(exe, std::string("dl ") + kHost + " /5MB.zip 0 0 1 0 0 0 \"" + AppDir(app) + "\\dl.txt\"");
    Wait(dl, 120000);
    bool blocked = false;
    for (int i = 0; i < 200 && !blocked; ++i) {
      blocked = AppBlock(SdmQuotaStateJson(), exe) == 1;
      Sleep(100);
    }
    const bool ref1 = QuotaRefused(app, g_front);
    SdmSetSwitchesJson(0, -1, -1, -1, -1);
    const bool offAllowed = Probe1(app, g_front) == 0;
    SdmSetSwitchesJson(1, -1, -1, -1, -1);
    const bool ref2 = QuotaRefused(app, g_front);
    SdmStop();
    SdmStart();  // the first plan is built synchronously from the persisted store
    const bool ref3 = QuotaRefused(app, g_front);
    std::string q;
    const double used = RuleUsed(rR.id, &q);
    std::snprintf(info, sizeof(info), "blocked=%d refused=%d enforce_off_allowed=%d enforce_on_refused=%d "
                  "after_restart_refused=%d used_after_restart=%.0f quality=%s", blocked, ref1, offAllowed, ref2, ref3,
                  used, q.c_str());
    Report("E2E-toggle-restart", blocked && ref1 && offAllowed && ref2 && ref3 && used >= M ? "PASS" : "FAILED", info);
    SdmRuleOpJson("delete", rR.id, 0);
    SdmSetScopeJson({});
  }
  // ---- runtime cost ----
  for (int k = 0; k < 3; ++k) {
    Cost("no_watch", "", 0, "/10MB.zip", 1);
    Cost("one_watched", "cost", 0, "/10MB.zip", 1);
    Cost("fifty_watched", "cost", 49, "/10MB.zip", 1);
    Cost("one_watched_8conn", "cost", 0, "/20MB.zip", 8);
  }
  Cost("near_cap_exact_6MiB", nearR.app, 0, "/10MB.zip", 1);
  // ---- persistence: what a kill / a controlled stop loses ----
  Persistence(self, "kill-unflushed", pF, 3000);
  Persistence(self, "kill-unwatched", pU, 20000);
  Persistence(self, "kill-watched", pW, 50000);
  Persistence(self, "stop", pS, 3000);
  // ---- the service's mu / wakeMu hand-off under load ----
  SdmStop();
  StressService();

  // ---- cleanup: nothing of the test is left behind ----
  SdmStart();
  SdmRuleOpJson("delete", "e2e-out", 0);
  SdmRuleOpJson("delete", "e2e-cost", 0);
  SdmRuleOpJson("delete", nearR.id, 0);
  for (int i = 0; i < 49; ++i) SdmRuleOpJson("delete", "e2e-dummy" + std::to_string(i), 0);
  SdmSetScopeJson({});
  SdmSetSwitchesJson(0, -1, -1, 0, 0);
  SdmStop();
  winnet::ProxyFrontStop();
  winnet::BypassRelayStop();
  RemoveTree(kBase);
  DeleteFileA(cfgF.c_str());
  DeleteFileA(useF.c_str());
  if (hadCfg) MoveFileExA((cfgF + ".e2e-bak").c_str(), cfgF.c_str(), MOVEFILE_REPLACE_EXISTING);
  if (hadUse) MoveFileExA((useF + ".e2e-bak").c_str(), useF.c_str(), MOVEFILE_REPLACE_EXISTING);
  const bool clean = GetFileAttributesA(kBase.c_str()) == INVALID_FILE_ATTRIBUTES;
  Report("E2E-cleanup", clean ? "PASS" : "FAILED", "C:\\sdm-e2e removed, user SDM files restored");
  std::printf("SUMMARY failed=%d peak_ws_kb=%zu\n", g_failed, PeakWsKB());
  WSACleanup();
  return g_failed == 0 ? 0 : 1;
}
