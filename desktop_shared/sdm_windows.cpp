// sdm_windows.cpp — see sdm_windows.h. Windows only.
#ifdef _WIN32

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2ipdef.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <evntrace.h>
#include <evntcons.h>
#include <tdh.h>
#include <objbase.h>
#include <netlistmgr.h>

#include "sdm_windows.h"
#include "sdm_insights.h"

#include <algorithm>
#include <atomic>
#include <cstring>
#include <chrono>
#include <condition_variable>
#include <map>
#include <mutex>
#include <thread>
#include <vector>

#ifdef _MSC_VER
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "tdh.lib")
#pragma comment(lib, "iphlpapi.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "oleaut32.lib")
#pragma comment(lib, "ws2_32.lib")
#endif

namespace aethone {
namespace sdm {
namespace win {

namespace {

const GUID kKernelNetwork = {0x7dd42a49, 0x5329, 0x4832, {0x8d, 0xfd, 0x43, 0xd9, 0x79, 0x15, 0x3a, 0x88}};
const GUID kKernelProcess = {0x22fb2cd6, 0x0e7b, 0x422b, {0xa0, 0xc7, 0x2f, 0xad, 0x1f, 0xd0, 0xe7, 0x16}};
constexpr ULONGLONG kProcessKeyword = 0x10;  // WINEVENT_KEYWORD_PROCESS
constexpr int64_t kEpochFt = 116444736000000000LL;
constexpr int64_t kClockJumpMs = 2 * kMinuteMs;

std::wstring Wide(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0], n);
  return w;
}
std::string Utf8(const wchar_t* w) {
  if (w == nullptr || *w == 0) return std::string();
  const int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  if (n <= 1) return std::string();
  std::string s(static_cast<size_t>(n - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], n, nullptr, nullptr);
  return s;
}
int64_t FtToMs(int64_t ft) { return (ft - kEpochFt) / 10000; }
int64_t FtToMs(const FILETIME& f) {
  return FtToMs(static_cast<int64_t>((static_cast<uint64_t>(f.dwHighDateTime) << 32) | f.dwLowDateTime));
}
int64_t SteadyMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

TzDate FromSys(const SYSTEMTIME& s) {
  TzDate d;
  d.year = s.wYear;
  d.month = s.wMonth;
  d.dayOfWeek = s.wDayOfWeek;
  d.day = s.wDay;
  d.hour = s.wHour;
  d.minute = s.wMinute;
  d.second = s.wSecond;
  d.millis = s.wMilliseconds;
  return d;
}
TzYear FromTzi(const TIME_ZONE_INFORMATION& t, bool dstDisabled) {
  TzYear y;
  y.bias = static_cast<int>(t.Bias);
  y.standardBias = static_cast<int>(t.StandardBias);
  y.daylightBias = static_cast<int>(t.DaylightBias);
  y.standardDate = FromSys(t.StandardDate);
  y.daylightDate = FromSys(t.DaylightDate);
  if (dstDisabled) {  // «Adjust for daylight saving time automatically» off
    y.standardDate.month = 0;
    y.daylightDate.month = 0;
  }
  return y;
}

// ---- TDH helpers ----
bool TdhU32(PEVENT_RECORD ev, const wchar_t* name, uint32_t* out) {
  PROPERTY_DATA_DESCRIPTOR d{};
  d.PropertyName = reinterpret_cast<ULONGLONG>(name);
  d.ArrayIndex = ULONG_MAX;
  return TdhGetProperty(ev, 0, nullptr, 1, &d, sizeof(*out), reinterpret_cast<PBYTE>(out)) == ERROR_SUCCESS;
}
bool TdhU64(PEVENT_RECORD ev, const wchar_t* name, uint64_t* out) {
  PROPERTY_DATA_DESCRIPTOR d{};
  d.PropertyName = reinterpret_cast<ULONGLONG>(name);
  d.ArrayIndex = ULONG_MAX;
  return TdhGetProperty(ev, 0, nullptr, 1, &d, sizeof(*out), reinterpret_cast<PBYTE>(out)) == ERROR_SUCCESS;
}
NetLayout LayoutOf(PEVENT_RECORD ev, int family) {
  NetLayout o;
  ULONG sz = 0;
  if (TdhGetEventInformation(ev, 0, nullptr, nullptr, &sz) != ERROR_INSUFFICIENT_BUFFER) return o;
  std::vector<uint8_t> buf(sz);
  auto* info = reinterpret_cast<PTRACE_EVENT_INFO>(buf.data());
  if (TdhGetEventInformation(ev, 0, nullptr, info, &sz) != ERROR_SUCCESS) return o;
  int off = 0;
  for (ULONG i = 0; i < info->TopLevelPropertyCount; ++i) {
    const EVENT_PROPERTY_INFO& p = info->EventPropertyInfoArray[i];
    if ((p.Flags & (PropertyStruct | PropertyParamLength | PropertyParamCount)) != 0) break;
    const wchar_t* name = reinterpret_cast<const wchar_t*>(buf.data() + p.NameOffset);
    const int len = p.length;
    if (len <= 0) break;
    if (wcscmp(name, L"PID") == 0) o.pid = off;
    else if (wcscmp(name, L"size") == 0) o.size = off;
    else if (wcscmp(name, L"daddr") == 0) { o.daddr = off; o.alen = len; }
    else if (wcscmp(name, L"saddr") == 0) o.saddr = off;
    off += len;
  }
  o.ok = o.pid >= 0 && o.size >= 0 && o.daddr >= 0 && o.saddr >= 0 && o.alen == (family == 4 ? 4 : 16);
  return o;
}

struct PropsBuf {
  std::vector<uint8_t> mem;
  EVENT_TRACE_PROPERTIES* p() { return reinterpret_cast<EVENT_TRACE_PROPERTIES*>(mem.data()); }
  explicit PropsBuf(const std::wstring& name) {
    mem.assign(sizeof(EVENT_TRACE_PROPERTIES) + (name.size() + 1) * sizeof(wchar_t) + 16, 0);
    p()->Wnode.BufferSize = static_cast<ULONG>(mem.size());
    p()->LoggerNameOffset = sizeof(EVENT_TRACE_PROPERTIES);
  }
};

}  // namespace

int64_t NowMs() {
  FILETIME f;
  GetSystemTimePreciseAsFileTime(&f);
  return FtToMs(f);
}

bool LookupProcess(uint32_t pid, ProcInfo* out) {
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (h == nullptr) return false;
  FILETIME c, e, k, u;
  bool ok = GetProcessTimes(h, &c, &e, &k, &u) != 0;
  wchar_t path[32768];
  DWORD n = static_cast<DWORD>(sizeof(path) / sizeof(path[0]));
  std::string app;
  if (QueryFullProcessImageNameW(h, 0, path, &n)) app = NormalizeAppId(Utf8(path));
  CloseHandle(h);
  if (!ok) return false;
  out->createMs = FtToMs(c);
  out->app = app;
  return true;
}

WinTz ReadSystemTz(int64_t nowMs) {
  DYNAMIC_TIME_ZONE_INFORMATION dz{};
  TIME_ZONE_INFORMATION cur{};
  GetDynamicTimeZoneInformation(&dz);
  GetTimeZoneInformation(&cur);
  const bool off = dz.DynamicDaylightTimeDisabled != 0;
  int y, m, dd;
  CivilFromDays(nowMs / kDayMs, &y, &m, &dd);
  WinTz tz(Utf8(dz.TimeZoneKeyName), FromTzi(cur, off));
  for (int year = y - 1; year <= y + 2; ++year) {
    TIME_ZONE_INFORMATION t{};
    if (GetTimeZoneInformationForYear(static_cast<USHORT>(year), &dz, &t)) tz.SetYear(year, FromTzi(t, off));
  }
  return tz;
}

OsTz::OsTz() {
  static_assert(sizeof(DYNAMIC_TIME_ZONE_INFORMATION) <= sizeof(dz_), "dz_ too small");
  DYNAMIC_TIME_ZONE_INFORMATION d{};
  GetDynamicTimeZoneInformation(&d);
  std::memcpy(dz_, &d, sizeof(d));
}
OsTz::OsTz(const void* p) {
  std::memcpy(dz_, p, sizeof(DYNAMIC_TIME_ZONE_INFORMATION));
}
int64_t OsTz::OffsetMs(int64_t utcMs) const {
  const int64_t ft = utcMs * 10000 + kEpochFt;
  FILETIME f{static_cast<DWORD>(ft & 0xffffffff), static_cast<DWORD>(static_cast<uint64_t>(ft) >> 32)};
  SYSTEMTIME su, sl;
  if (!FileTimeToSystemTime(&f, &su)) return 0;
  if (!SystemTimeToTzSpecificLocalTimeEx(reinterpret_cast<const DYNAMIC_TIME_ZONE_INFORMATION*>(dz_), &su, &sl))
    return 0;
  FILETIME lf;
  if (!SystemTimeToFileTime(&sl, &lf)) return 0;
  return FtToMs(lf) - FtToMs(f);
}

std::string DosPathFromDevice(const std::wstring& dev) {
  static std::mutex mu;
  static std::map<std::wstring, std::wstring> map;  // "\Device\HarddiskVolume3" -> "C:"
  auto find = [&]() -> std::string {
    for (const auto& kv : map) {
      const size_t n = kv.first.size();
      if (dev.size() > n && dev.compare(0, n, kv.first) == 0 && dev[n] == L'\\')
        return Utf8((kv.second + dev.substr(n)).c_str());
    }
    return std::string();
  };
  std::lock_guard<std::mutex> l(mu);
  std::string s = find();
  if (!s.empty()) return s;
  map.clear();
  for (wchar_t d = L'A'; d <= L'Z'; ++d) {
    const wchar_t drive[3] = {d, L':', 0};
    wchar_t target[1024];
    if (QueryDosDeviceW(drive, target, 1024)) map[target] = drive;
  }
  return find();
}

namespace {
bool TdhString(PEVENT_RECORD ev, const wchar_t* name, std::wstring* out) {
  PROPERTY_DATA_DESCRIPTOR d{};
  d.PropertyName = reinterpret_cast<ULONGLONG>(name);
  d.ArrayIndex = ULONG_MAX;
  ULONG sz = 0;
  if (TdhGetPropertySize(ev, 0, nullptr, 1, &d, &sz) != ERROR_SUCCESS || sz < 2 || sz > 65536) return false;
  std::vector<wchar_t> b(sz / sizeof(wchar_t) + 1, 0);
  if (TdhGetProperty(ev, 0, nullptr, 1, &d, sz, reinterpret_cast<PBYTE>(b.data())) != ERROR_SUCCESS) return false;
  out->assign(b.data());
  return true;
}
std::string GuidKey(const GUID& g) {
  char k[64];
  snprintf(k, sizeof(k), "%08lx-%04x-%04x", static_cast<unsigned long>(g.Data1), g.Data2, g.Data3);
  std::string key(k);
  for (int i = 0; i < 8; ++i) {
    snprintf(k, sizeof(k), "%02x", g.Data4[i]);
    key += k;
  }
  return key;
}

// NLM cost per adapter GUID (COM, on the calling thread)
std::map<std::string, uint32_t> ReadCosts() {
  std::map<std::string, uint32_t> out;
  INetworkListManager* nlm = nullptr;
  if (FAILED(CoCreateInstance(CLSID_NetworkListManager, nullptr, CLSCTX_ALL, IID_INetworkListManager,
                              reinterpret_cast<void**>(&nlm))) ||
      nlm == nullptr)
    return out;
  IEnumNetworkConnections* en = nullptr;
  if (SUCCEEDED(nlm->GetNetworkConnections(&en)) && en != nullptr) {
    for (;;) {
      INetworkConnection* c = nullptr;
      ULONG got = 0;
      if (en->Next(1, &c, &got) != S_OK || got == 0 || c == nullptr) break;
      GUID g{};
      INetworkConnectionCost* cc = nullptr;
      DWORD cost = 0;
      if (SUCCEEDED(c->GetAdapterId(&g)) &&
          SUCCEEDED(c->QueryInterface(IID_INetworkConnectionCost, reinterpret_cast<void**>(&cc))) && cc != nullptr) {
        if (SUCCEEDED(cc->GetCost(&cost))) {
          const std::string key = GuidKey(g);
          out[key] = static_cast<uint32_t>(cost);
        }
        cc->Release();
      }
      c->Release();
    }
    en->Release();
  }
  nlm->Release();
  return out;
}
}  // namespace

std::vector<IfRow> ReadInterfaces(const std::string& tunAliasPrefix, std::vector<std::vector<uint8_t>>* own) {
  std::vector<IfRow> rows;
  std::map<uint32_t, size_t> at;
  std::map<std::string, uint32_t> guidToIndex;
  PMIB_IF_TABLE2 t = nullptr;
  if (GetIfTable2(&t) == NO_ERROR && t != nullptr) {
    const std::wstring pfx = Wide(tunAliasPrefix);
    for (ULONG i = 0; i < t->NumEntries; ++i) {
      const MIB_IF_ROW2& r = t->Table[i];
      IfRow x;
      x.index = r.InterfaceIndex;
      x.ifType = r.Type;
      x.up = r.OperStatus == IfOperStatusUp;
      x.hardware = r.InterfaceAndOperStatusFlags.HardwareInterface != 0;
      x.filter = r.InterfaceAndOperStatusFlags.FilterInterface != 0;
      x.tunnel = r.Type == IF_TYPE_TUNNEL;
      x.aethoneTun = !pfx.empty() && wcsncmp(r.Alias, pfx.c_str(), pfx.size()) == 0;
      at[x.index] = rows.size();
      guidToIndex[GuidKey(r.InterfaceGuid)] = x.index;
      rows.push_back(x);
    }
    FreeMibTable(t);
  }
  PMIB_IPFORWARD_TABLE2 rt = nullptr;
  if (GetIpForwardTable2(AF_UNSPEC, &rt) == NO_ERROR && rt != nullptr) {
    for (ULONG i = 0; i < rt->NumEntries; ++i) {
      const MIB_IPFORWARD_ROW2& r = rt->Table[i];
      if (r.DestinationPrefix.PrefixLength != 0) continue;
      const auto it = at.find(r.InterfaceIndex);
      if (it != at.end()) rows[it->second].defaultRoute = true;
    }
    FreeMibTable(rt);
  }
  PMIB_IFSTACK_TABLE st = nullptr;
  if (GetIfStackTable(&st) == NO_ERROR && st != nullptr) {
    for (ULONG i = 0; i < st->NumEntries; ++i) {
      const MIB_IFSTACK_ROW& r = st->Table[i];
      if (r.HigherLayerInterfaceIndex == 0 || r.LowerLayerInterfaceIndex == 0) continue;
      const auto it = at.find(r.LowerLayerInterfaceIndex);
      if (it != at.end()) rows[it->second].lowerOf.push_back(r.HigherLayerInterfaceIndex);
    }
    FreeMibTable(st);
  }
  for (const auto& kv : ReadCosts()) {
    const auto g = guidToIndex.find(kv.first);
    if (g == guidToIndex.end()) continue;
    const auto it = at.find(g->second);
    if (it != at.end()) rows[it->second].nlmCost = kv.second;
  }
  if (own != nullptr) {
    own->clear();
    PMIB_UNICASTIPADDRESS_TABLE ut = nullptr;
    if (GetUnicastIpAddressTable(AF_UNSPEC, &ut) == NO_ERROR && ut != nullptr) {
      for (ULONG i = 0; i < ut->NumEntries; ++i) {
        const SOCKADDR_INET& a = ut->Table[i].Address;
        if (a.si_family == AF_INET) {
          const auto* b = reinterpret_cast<const uint8_t*>(&a.Ipv4.sin_addr);
          own->emplace_back(b, b + 4);
        } else if (a.si_family == AF_INET6) {
          const auto* b = reinterpret_cast<const uint8_t*>(&a.Ipv6.sin6_addr);
          own->emplace_back(b, b + 16);
        }
      }
      FreeMibTable(ut);
    }
  }
  return rows;
}

// ============================================================================
struct Service::Impl {
  ServiceConfig cfg;
  std::mutex mu;  // guards everything below that is not atomic
  UsageStore store;
  ProcessTable procs;
  Meter meter{&procs};
  LocalAddrs local;
  NetVerdict net;
  NetTag tag;
  WinTz tz;     // the rules (change detection)
  OsTz ostz;    // the conversion periods use
  std::map<int, NetLayout> layouts;
  LossSample loss;
  int64_t lastCover = 0;        // wall ms the store's ETW coverage reaches
  int64_t lastLedgerCover = 0;  // same for the Ledger
  bool ledgerRunning = false;
  ServiceStats stats;

  std::wstring session;
  TRACEHANDLE ctl = 0;
  TRACEHANDLE consumer = INVALID_PROCESSTRACE_HANDLE;
  std::thread etwThread, workThread;
  std::atomic<bool> etwRunning{false}, stop{false}, netDirty{true};
  // S3.6 adaptive flush (0 = cfg.flushSeconds) and the after-flush listener
  std::atomic<int> flushSecondsNow{0};
  std::atomic<void (*)()> flushListener{nullptr};
  std::mutex wakeMu;
  std::condition_variable wake;
  // S3.9 cap watch: an app's unrecorded bytes reached its headroom — record
  // now (at most one early flush per kMinEarlyFlushMs). watchWake guarded by
  // wakeMu (no lost wake-up); watchSignalled by mu (one wake per crossing).
  static constexpr int64_t kMinEarlyFlushMs = 1000;
  static constexpr int64_t kWatchSaveMs = 30000;
  bool watchWake = false;
  bool watchSignalled = false;
  // evMs: the source time of the bytes that may have crossed (S3.9.1 diagnostics)
  void SignalWatchLocked(int64_t evMs) {  // mu held
    if (watchSignalled || !meter.watch().hit()) return;
    watchSignalled = true;
    ++stats.watchHits;
    stats.watchHitEventMs = evMs;
    stats.watchHitSeenMs = NowMs();
    {
      std::lock_guard<std::mutex> wl(wakeMu);
      watchWake = true;
    }
    wake.notify_all();
  }
  HANDLE ifNotify = nullptr, addrNotify = nullptr;

  static void WINAPI OnEvent(PEVENT_RECORD ev) {
    auto* self = static_cast<Impl*>(ev->UserContext);
    if (self != nullptr) self->Handle(ev);
  }

  void Handle(PEVENT_RECORD ev) {
    const int64_t ts = FtToMs(ev->EventHeader.TimeStamp.QuadPart);  // ClientContext 2 = system time
    const int id = ev->EventHeader.EventDescriptor.Id;
    if (IsEqualGUID(ev->EventHeader.ProviderId, kKernelNetwork)) {
      NetKind k;
      if (!KernelNetworkKind(id, &k)) return;
      std::lock_guard<std::mutex> l(mu);
      auto it = layouts.find(id);
      if (it == layouts.end()) it = layouts.emplace(id, LayoutOf(ev, k.family)).first;
      if (cfg.testSlowConsumer) Sleep(1);
      NetEvent e;
      if (!DecodeNetEvent(id, static_cast<const uint8_t*>(ev->UserData), ev->UserDataLength, it->second, &e)) {
        meter.CountDecodeFailure();
        return;
      }
      meter.OnEvent(e, ts, tag, local, LookupProcess);
      SignalWatchLocked(ts);
      return;
    }
    if (IsEqualGUID(ev->EventHeader.ProviderId, kKernelProcess)) {
      uint32_t pid = 0;
      uint64_t create = 0, exitT = 0;
      if (!TdhU32(ev, L"ProcessID", &pid)) return;
      const bool hasCreate = TdhU64(ev, L"CreateTime", &create);
      if (id == 1) {
        ProcInfo info;
        const int64_t createMs = hasCreate ? FtToMs(static_cast<int64_t>(create)) : ts;
        std::string app;
        if (LookupProcess(pid, &info) && (info.createMs - createMs < 1000 && createMs - info.createMs < 1000)) {
          app = info.app;
        }
        // a short-lived process may be gone already: the event's own image path
        std::wstring image;
        if (app.empty() && TdhString(ev, L"ImageName", &image)) app = NormalizeAppId(DosPathFromDevice(image));
        std::lock_guard<std::mutex> l(mu);
        procs.Started(pid, createMs, app);
      } else if (id == 2) {
        const int64_t exitMs = TdhU64(ev, L"ExitTime", &exitT) && exitT != 0 ? FtToMs(static_cast<int64_t>(exitT)) : ts;
        std::lock_guard<std::mutex> l(mu);
        procs.Stopped(pid, hasCreate ? FtToMs(static_cast<int64_t>(create)) : 0, exitMs);
      }
    }
  }

  LossSample QueryLoss() {
    LossSample s;
    PropsBuf b(session);
    if (ControlTraceW(0, session.c_str(), b.p(), EVENT_TRACE_CONTROL_QUERY) != ERROR_SUCCESS) return s;
    s.ok = true;
    s.eventsLost = b.p()->EventsLost;
    s.rtBuffersLost = b.p()->RealTimeBuffersLost;
    return s;
  }

  bool StartEtw(std::string* err) {
    {
      PropsBuf old(session);
      ControlTraceW(0, session.c_str(), old.p(), EVENT_TRACE_CONTROL_STOP);  // a session left by a crash
    }
    PropsBuf b(session);
    b.p()->Wnode.Flags = WNODE_FLAG_TRACED_GUID;
    b.p()->Wnode.ClientContext = 2;  // system time stamps (FILETIME)
    b.p()->LogFileMode = EVENT_TRACE_REAL_TIME_MODE;
    b.p()->BufferSize = cfg.bufferKB;
    b.p()->MinimumBuffers = cfg.minBuffers;
    b.p()->MaximumBuffers = cfg.maxBuffers;
    b.p()->FlushTimer = 1;
    ULONG rc = StartTraceW(&ctl, session.c_str(), b.p());
    if (rc != ERROR_SUCCESS) {
      *err = "StartTrace " + std::to_string(rc);
      return false;
    }
    rc = EnableTraceEx2(ctl, &kKernelNetwork, EVENT_CONTROL_CODE_ENABLE_PROVIDER, TRACE_LEVEL_VERBOSE, ~0ull, 0, 0,
                        nullptr);
    if (rc == ERROR_SUCCESS) {
      rc = EnableTraceEx2(ctl, &kKernelProcess, EVENT_CONTROL_CODE_ENABLE_PROVIDER, TRACE_LEVEL_INFORMATION,
                          kProcessKeyword, 0, 0, nullptr);
    }
    if (rc != ERROR_SUCCESS) {
      *err = "EnableTraceEx2 " + std::to_string(rc);
      StopEtw();
      return false;
    }
    EVENT_TRACE_LOGFILEW lf{};
    lf.LoggerName = const_cast<wchar_t*>(session.c_str());
    lf.ProcessTraceMode = PROCESS_TRACE_MODE_REAL_TIME | PROCESS_TRACE_MODE_EVENT_RECORD;
    lf.EventRecordCallback = &Impl::OnEvent;
    lf.Context = this;
    consumer = OpenTraceW(&lf);
    if (consumer == INVALID_PROCESSTRACE_HANDLE) {
      *err = "OpenTrace " + std::to_string(GetLastError());
      StopEtw();
      return false;
    }
    etwRunning = true;
    etwThread = std::thread([this] {
      ProcessTrace(&consumer, 1, nullptr, nullptr);
      etwRunning = false;
    });
    return true;
  }

  void StopEtw() {
    if (ctl != 0) {
      PropsBuf b(session);
      ControlTraceW(ctl, session.c_str(), b.p(), EVENT_TRACE_CONTROL_STOP);
      ctl = 0;
    }
    if (consumer != INVALID_PROCESSTRACE_HANDLE) {
      CloseTrace(consumer);
      consumer = INVALID_PROCESSTRACE_HANDLE;
    }
    if (etwThread.joinable()) etwThread.join();
    etwRunning = false;
  }

  void RefreshNet() {
    std::vector<std::vector<uint8_t>> own;
    const std::vector<IfRow> rows = ReadInterfaces(cfg.tunAliasPrefix, &own);
    const NetVerdict v = Classify(rows);
    std::lock_guard<std::mutex> l(mu);
    local.Set(own);
    net = v;
    tag = NetTag::Of(v.state);
  }

  // under mu
  void FlushLocked(int64_t to) {
    if (to > lastCover) {
      if (etwRunning) {
        const LossSample now = QueryLoss();
        std::string why;
        const bool complete = SpanComplete(loss, now, &why);
        meter.Flush(&store, lastCover, to, complete, why);
        if (now.ok) loss = now;
      } else {
        // rows already decoded before ETW stopped still belong to the store;
        // the span after it is NOT covered (a gap, never «exact»)
        // book rows decoded before ETW stopped, but add NO ETW coverage: a
        // span ETW did not watch must fall to the Ledger / stay a gap
        meter.Flush(&store, lastCover, lastCover, false, "etw-stopped");
      }
      lastCover = to;
    }
    if (ledgerRunning && to > lastLedgerCover) store.Cover(Source::kLedger, lastLedgerCover, to, true);
    lastLedgerCover = to;
    procs.Prune(to);
    watchSignalled = false;  // S3.9: Meter::Flush restarted the watch counts
    ++stats.flushes;
    stats.lastFlushMs = NowMs();
  }

  bool SaveLocked(int64_t now) {
    store.Prune(now, cfg.retentionDays);
    std::string err;
    const bool ok = store.SaveAtomic(cfg.storePath, &err);
    if (ok) ++stats.saves;
    else ++stats.saveFailures;
    return ok;
  }

  void Work() {
    HRESULT co = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    int64_t wallBase = NowMs() - SteadyMs();
    int64_t lastWall = NowMs();
    auto flushMs = [this]() -> int64_t {
      const int f = flushSecondsNow.load();
      return (f > 0 ? f : cfg.flushSeconds) * 1000LL;
    };
    int64_t lastFlush = SteadyMs();
    int64_t nextFlush = lastFlush + flushMs();
    int64_t nextSave = SteadyMs() + cfg.saveSeconds * 1000LL;
    int64_t nextNet = 0;
    // S3.9.1: a crossing seen inside kMinEarlyFlushMs of the last flush is
    // taken the moment that spacing has passed, not at the next 1 s tick
    int64_t earlyDue = 0;
    while (!stop) {
      bool watchHit = false, watching = false;
      {
        std::unique_lock<std::mutex> lk(wakeMu);
        int64_t waitMs = 1000;
        if (earlyDue > 0) waitMs = std::max<int64_t>(1, std::min<int64_t>(1000, earlyDue - SteadyMs()));
        if (!watchWake) wake.wait_for(lk, std::chrono::milliseconds(waitMs));
        watchHit = watchWake;
        watchWake = false;
      }
      if (stop) break;
      const int64_t steady = SteadyMs();
      const int64_t wall = NowMs();
      // ---- clock jump: the wall clock moved against the steady clock ----
      const int64_t base = wall - steady;
      if (base - wallBase > kClockJumpMs || wallBase - base > kClockJumpMs) {
        std::lock_guard<std::mutex> l(mu);
        ++stats.clockJumps;
        FlushLocked(lastWall);                 // coverage ends where the old clock was
        if (base < wallBase) store.QuarantineFuture(wall);  // moved back: later rows have no true time
        lastCover = wall;                      // the jump itself is not covered
        lastLedgerCover = wall;
        loss = QueryLoss();
      }
      wallBase = base;
      lastWall = wall;
      {
        std::lock_guard<std::mutex> l(mu);
        meter.RetryPending(wall, LookupProcess);
        watchHit = watchHit || meter.watch().hit();
        // S3.9: while a cap is watched, save at least every kWatchSaveMs — a
        // crash then loses at most that much recorded use, not cfg.saveSeconds
        watching = !meter.watch().empty();
      }
      if (watching && nextSave > steady + kWatchSaveMs) nextSave = steady + kWatchSaveMs;
      if (netDirty.exchange(false) || steady >= nextNet) {
        RefreshNet();
        nextNet = steady + 30000;
      }
      // a shorter interval set meanwhile applies from the last flush
      if (lastFlush + flushMs() < nextFlush) nextFlush = lastFlush + flushMs();
      // S3.9: a watched app's unrecorded bytes reached its headroom — record
      // now (the planner runs on the fresh figure via the listener)
      bool early = false;
      // (a hit inside kMinEarlyFlushMs stays set in the meter: the next tick,
      // <= 1 s away, takes it)
      if (watchHit && steady < nextFlush && steady - lastFlush >= kMinEarlyFlushMs) early = true;
      earlyDue = watchHit && !early && steady < nextFlush ? lastFlush + kMinEarlyFlushMs : 0;
      if (steady >= nextFlush || early) {
        if (early) {
          std::lock_guard<std::mutex> l(mu);
          ++stats.earlyFlushes;
        }
        const WinTz fresh = ReadSystemTz(wall);
        {
          std::lock_guard<std::mutex> l(mu);
          if (!fresh.SameAs(tz)) {
            if (!tz.key().empty()) ++stats.tzChanges;
            tz = fresh;
            ostz = OsTz();
          }
          FlushLocked(wall);
          if (early) stats.lastEarlyFlushMs = stats.lastFlushMs;
        }
        lastFlush = steady;
        nextFlush = steady + flushMs();
        if (void (*fn)() = flushListener.load()) fn();  // no lock held
      }
      if (steady >= nextSave) {
        std::lock_guard<std::mutex> l(mu);
        SaveLocked(wall);
        nextSave = steady + cfg.saveSeconds * 1000LL;
      }
    }
    if (SUCCEEDED(co)) CoUninitialize();
  }

  static void WINAPI OnIfChange(PVOID ctx, PMIB_IPINTERFACE_ROW, MIB_NOTIFICATION_TYPE) {
    auto* self = static_cast<Impl*>(ctx);
    self->netDirty = true;
    self->wake.notify_all();
  }
  static void WINAPI OnAddrChange(PVOID ctx, PMIB_UNICASTIPADDRESS_ROW, MIB_NOTIFICATION_TYPE) {
    auto* self = static_cast<Impl*>(ctx);
    self->netDirty = true;
    self->wake.notify_all();
  }
};

Service::Service() : d_(new Impl) {}
Service::~Service() { Stop(); }

bool Service::Start(const ServiceConfig& cfg, std::string* err) {
  Impl& d = *d_;
  d.cfg = cfg;
  d.session = Wide(cfg.sessionName);
  d.stop = false;
  const int64_t now = NowMs();
  {
    std::lock_guard<std::mutex> l(d.mu);
    const LoadReport rep = d.store.Load(cfg.storePath, now);
    d.stats.loadReason = rep.reason;
    d.store.QuarantineFuture(now);  // the clock went back while AETHONE was closed
    d.meter.SetOverheadApps(cfg.overheadApps);
    d.tz = ReadSystemTz(now);
    d.ostz = OsTz();
    d.lastCover = now;  // the closed time before this is a gap
    d.lastLedgerCover = now;
  }
  d.RefreshNet();
  std::string etwErr;
  if (!d.StartEtw(&etwErr)) {
    d.stats.etwError = etwErr;
    // StartTrace 5: not an administrator and not in Performance Log Users.
    // The service keeps running on the Ledger (lower bound) + front.
    d.stats.etwReason = etwErr == "StartTrace 5" ? "access-denied" : "etw-error";
  } else {
    std::lock_guard<std::mutex> l(d.mu);
    d.loss = d.QueryLoss();
    d.lastCover = NowMs();
  }
  NotifyIpInterfaceChange(AF_UNSPEC, &Impl::OnIfChange, &d, FALSE, &d.ifNotify);
  NotifyUnicastIpAddressChange(AF_UNSPEC, &Impl::OnAddrChange, &d, FALSE, &d.addrNotify);
  d.workThread = std::thread([&d] { d.Work(); });
  if (err != nullptr) *err = etwErr;
  return true;
}

void Service::Stop() {
  Impl& d = *d_;
  if (!d.workThread.joinable() && !d.etwThread.joinable()) return;
  d.stop = true;
  d.wake.notify_all();
  if (d.workThread.joinable()) d.workThread.join();
  if (d.ifNotify) { CancelMibChangeNotify2(d.ifNotify); d.ifNotify = nullptr; }
  if (d.addrNotify) { CancelMibChangeNotify2(d.addrNotify); d.addrNotify = nullptr; }
  const int64_t now = NowMs();
  {
    std::lock_guard<std::mutex> l(d.mu);
    d.FlushLocked(now);  // with ETW still up: the loss verdict of the last span
  }
  d.StopEtw();
  std::lock_guard<std::mutex> l(d.mu);
  d.meter.RetryPending(now, LookupProcess, true);  // nothing waits past the end
  d.meter.Flush(&d.store, now, now, false, "etw-stopped");  // rows delivered during the stop; no coverage
  d.SaveLocked(NowMs());
}

void Service::LedgerTap(bool front, const std::string& app, uint64_t up, uint64_t down, int64_t nowMs) {
  std::string id = NormalizeAppId(app);
  if (id.empty()) id = kUnattributedApp;
  std::lock_guard<std::mutex> l(d_->mu);
  if (!front && d_->cfg.overheadApps.count(id)) id = kOverheadApp;
  d_->store.Add(front ? Source::kProxyFront : Source::kLedger, id, nowMs, d_->tag, static_cast<int64_t>(up),
                static_cast<int64_t>(down));
  // S3.9: these bytes are in the store already, but the planner plans on a
  // new flush — count them toward the watch too (a byte ETW also sees is
  // counted twice: an early flush, never a late or wrong block)
  if (!d_->meter.watch().empty() && !IsReservedApp(id)) {
    d_->meter.watch().Add(id, static_cast<int64_t>(up + down));
    d_->SignalWatchLocked(nowMs);
  }
}

void Service::SetCapWatch(const std::map<std::string, int64_t>& headroom) {
  std::lock_guard<std::mutex> l(d_->mu);
  d_->meter.watch().Set(headroom);
  // S3.9.1: a new headroom can clear a pending hit (a larger headroom, the
  // app no longer watched); the next crossing must wake the service again
  // instead of waiting for the 1 s tick
  if (!d_->meter.watch().hit()) d_->watchSignalled = false;
  d_->SignalWatchLocked(NowMs());
}

void Service::SetLedgerRunning(bool on) {
  std::lock_guard<std::mutex> l(d_->mu);
  if (on && !d_->ledgerRunning) d_->lastLedgerCover = NowMs();
  d_->ledgerRunning = on;
}

Window Service::WindowFor(const Rule& r, int64_t nowMs) {
  std::lock_guard<std::mutex> l(d_->mu);
  return r.Counted(periods::ForRule(r, nowMs, d_->ostz));
}

Usage Service::Query(const Rule& r, int64_t nowMs) {
  std::lock_guard<std::mutex> l(d_->mu);
  // figures are as of the last flush: the unflushed tail is neither a gap
  // nor counted yet
  const int64_t asOf = std::min(nowMs, std::max(d_->lastCover, d_->lastLedgerCover));
  return d_->store.Query(r, r.Counted(periods::ForRule(r, asOf, d_->ostz)), asOf);
}

std::vector<std::pair<std::string, int64_t>> Service::DirectApps(int64_t since, int64_t minBytes) {
  std::lock_guard<std::mutex> l(d_->mu);
  std::vector<std::pair<std::string, int64_t>> out;
  for (const auto& kv : d_->store.SourceTotals(Source::kEtw, since - since % kBucketMs, INT64_MAX)) {
    if (IsReservedApp(kv.first) || kv.second < minBytes) continue;
    out.emplace_back(kv.first, kv.second);
  }
  std::sort(out.begin(), out.end(), [](const auto& a, const auto& b) { return a.second > b.second; });
  return out;
}

std::string Service::OverviewJson(const std::string& period, int weekStart, int days, int64_t nowMs) {
  std::lock_guard<std::mutex> l(d_->mu);
  const Tz& tz = d_->ostz;
  Window w = periods::Day(nowMs, tz);
  const int ws = weekStart >= 1 && weekStart <= 7 ? weekStart : 7;
  if (period == "week") w = periods::Week(nowMs, ws, tz);
  if (period == "month") w = periods::Cycle(nowMs, 1, tz);
  Window prev = periods::Day(w.start - 1, tz);
  if (period == "week") prev = periods::Week(w.start - 1, ws, tz);
  if (period == "month") prev = periods::Cycle(w.start - 1, 1, tz);
  const Overview o = BuildOverview(d_->store, w, prev, nowMs, 50);
  const int n = days < 1 ? 1 : days > 70 ? 70 : days;
  return "{\"period\":" + JsonString(period) + ",\"overview\":" + ToJson(o) +
         ",\"daily\":" + ToJson(DailySeries(d_->store, n, nowMs, tz)) + "}";
}

int64_t Service::CoveredUntil() {
  std::lock_guard<std::mutex> l(d_->mu);
  return std::max(d_->lastCover, d_->lastLedgerCover);
}

ServiceStats Service::Stats() {
  std::lock_guard<std::mutex> l(d_->mu);
  ServiceStats s = d_->stats;
  s.etwRunning = d_->etwRunning;
  s.meter = d_->meter.stats();
  s.eventsLost = d_->loss.eventsLost;
  s.rtBuffersLost = d_->loss.rtBuffersLost;
  s.procInstances = d_->procs.size();
  s.reuseRejected = d_->procs.reuseRejected();
  s.unknownPid = d_->procs.unknownPid();
  s.net = d_->net.state;
  s.netKindWhy = d_->net.kindWhy;
  s.netCostWhy = d_->net.costWhy;
  s.tzKey = d_->tz.key();
  s.storeBuckets = d_->store.bucketCount();
  s.storeDegraded = d_->store.degraded();
  return s;
}

void Service::FlushNow() {
  const WinTz fresh = ReadSystemTz(NowMs());
  std::lock_guard<std::mutex> l(d_->mu);
  if (!fresh.SameAs(d_->tz)) {
    d_->tz = fresh;
    d_->ostz = OsTz();
  }
  d_->meter.RetryPending(NowMs(), LookupProcess);
  d_->FlushLocked(NowMs());
}

void Service::SetFlushSeconds(int seconds) {
  const int v = seconds < 2 ? 2 : (seconds > 300 ? 300 : seconds);
  if (d_->flushSecondsNow.exchange(v) != v) d_->wake.notify_all();
}

int Service::FlushSeconds() const {
  const int f = d_->flushSecondsNow.load();
  return f > 0 ? f : d_->cfg.flushSeconds;
}

void Service::SetFlushListener(void (*fn)()) { d_->flushListener.store(fn); }

bool Service::SaveNow() {
  std::lock_guard<std::mutex> l(d_->mu);
  return d_->SaveLocked(NowMs());
}

}  // namespace win
}  // namespace sdm
}  // namespace aethone

#endif  // _WIN32
