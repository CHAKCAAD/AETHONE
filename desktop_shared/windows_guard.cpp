// windows_guard.cpp — see windows_guard.h.
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <fwpmu.h>
#include <iphlpapi.h>
#include <netioapi.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "windows_guard.h"

namespace aethone {
namespace winguard {

namespace {

// {8f2b6e3a-5c1d-4b7e-9a41-AE7400000001} — the guard sublayer (fixed, so a
// second arm is refused and tests can prove the cleanup).
const GUID kSubLayer = {0x8f2b6e3a, 0x5c1d, 0x4b7e, {0x9a, 0x41, 0xae, 0x74, 0x00, 0x00, 0x00, 0x01}};

// The WFP layer / condition keys (fwpmu.h values; declared here because
// MinGW's fwpmu.h lacks them and MSVC's need initguid in one TU).
constexpr GUID kLayerConnectV4 = {0xc38d57d1, 0x05a7, 0x4c33, {0x90, 0x4f, 0x7f, 0xbc, 0xee, 0xe6, 0x0e, 0x82}};
constexpr GUID kLayerConnectV6 = {0x4a72393b, 0x319f, 0x44bc, {0x84, 0xc3, 0xba, 0x54, 0xdc, 0xb3, 0xb6, 0xb4}};
constexpr GUID kLayerAcceptV4 = {0xe1cd9fe7, 0xf4b5, 0x4273, {0x96, 0xc0, 0x59, 0x2e, 0x48, 0x7b, 0x86, 0x50}};
constexpr GUID kLayerAcceptV6 = {0xa3b42c97, 0x9f04, 0x4672, {0xb8, 0x7e, 0xce, 0xe9, 0xc4, 0x83, 0x25, 0x7f}};
constexpr GUID kCondFlags = {0x632ce23b, 0x5167, 0x435c, {0x86, 0xd7, 0xe9, 0x03, 0x68, 0x4a, 0xa8, 0x0c}};
constexpr GUID kCondAppId = {0xd78e1e87, 0x8644, 0x4ea5, {0x94, 0x37, 0xd8, 0x09, 0xec, 0xef, 0xc9, 0x71}};
constexpr GUID kCondLocalInterface = {0x4cd62a49, 0x59c3, 0x4969, {0xb7, 0xf3, 0xbd, 0xa5, 0xd3, 0x28, 0x90, 0xa4}};
constexpr GUID kCondRemoteAddress = {0xb235ae9a, 0x1d64, 0x49b8, {0xa4, 0x4c, 0x5f, 0xf3, 0xd9, 0x09, 0x50, 0x45}};
constexpr GUID kCondProtocol = {0x3971ef2b, 0x623e, 0x4f9a, {0x8c, 0xb1, 0x6e, 0x79, 0xb8, 0x06, 0xb9, 0xa7}};
constexpr GUID kCondLocalPort = {0x0c1ba1af, 0x5765, 0x453f, {0xaf, 0x22, 0xa8, 0xf7, 0x91, 0xac, 0x77, 0x5b}};
constexpr GUID kCondRemotePort = {0xc35a604d, 0xd22b, 0x4e1a, {0x91, 0xb4, 0x68, 0xf6, 0x74, 0xee, 0x67, 0x4b}};
constexpr UINT32 kSessionDynamic = 0x00000001;  // kSessionDynamic

std::mutex g_mu;
HANDLE g_engine = nullptr;
guard::Config g_config;
bool g_want = false;   // the caller wants a guard (survives a BFE loss)
bool g_lost = false;
int g_rearms = 0;
std::string g_last_error;
std::vector<UINT64> g_tun_ids;
std::vector<UINT64> g_all_ids;
std::thread g_watch;
std::condition_variable g_cv;
bool g_stop_watch = false;

std::wstring Wide(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), &w[0], n);
  return w;
}

std::string Hex(DWORD rc) {
  char b[16];
  std::snprintf(b, sizeof(b), "0x%08lx", static_cast<unsigned long>(rc));
  return b;
}

const GUID& LayerKey(guard::Layer l) {
  switch (l) {
    case guard::Layer::kConnectV4: return kLayerConnectV4;
    case guard::Layer::kConnectV6: return kLayerConnectV6;
    case guard::Layer::kRecvAcceptV4: return kLayerAcceptV4;
    default: return kLayerAcceptV6;
  }
}

// Storage that must outlive FwpmFilterAdd0 for one row.
struct RowStore {
  std::vector<FWPM_FILTER_CONDITION0> conds;
  std::vector<FWP_BYTE_BLOB*> appIds;  // FwpmFreeMemory0
  std::vector<UINT64> u64;
  std::vector<FWP_V4_ADDR_AND_MASK> v4;
  std::vector<FWP_V6_ADDR_AND_MASK> v6;
  std::wstring name;
  RowStore() {
    // Reserve so pointers into the vectors stay valid.
    u64.reserve(8);
    v4.reserve(8);
    v6.reserve(8);
  }
  ~RowStore() {
    for (auto* b : appIds) {
      void* p = b;
      FwpmFreeMemory0(&p);
    }
  }
};

DWORD AddRow(HANDLE engine, const guard::Row& r, UINT64* id, std::string* why) {
  RowStore st;
  for (const auto& c : r.conditions) {
    FWPM_FILTER_CONDITION0 fc{};
    fc.matchType = FWP_MATCH_EQUAL;
    switch (c.kind) {
      case guard::Condition::Kind::kLoopback:
        fc.fieldKey = kCondFlags;
        fc.matchType = FWP_MATCH_FLAGS_ALL_SET;
        fc.conditionValue.type = FWP_UINT32;
        fc.conditionValue.uint32 = FWP_CONDITION_FLAG_IS_LOOPBACK;
        break;
      case guard::Condition::Kind::kAppPath: {
        FWP_BYTE_BLOB* blob = nullptr;
        const DWORD rc = FwpmGetAppIdFromFileName0(Wide(c.path).c_str(), &blob);
        if (rc != ERROR_SUCCESS || blob == nullptr) {
          *why = "app id of " + c.path + " (" + Hex(rc) + ")";
          return rc != ERROR_SUCCESS ? rc : ERROR_FILE_NOT_FOUND;
        }
        st.appIds.push_back(blob);
        fc.fieldKey = kCondAppId;
        fc.conditionValue.type = FWP_BYTE_BLOB_TYPE;
        fc.conditionValue.byteBlob = blob;
        break;
      }
      case guard::Condition::Kind::kInterfaceLuid:
        st.u64.push_back(c.luid);
        fc.fieldKey = kCondLocalInterface;
        fc.conditionValue.type = FWP_UINT64;
        fc.conditionValue.uint64 = &st.u64.back();
        break;
      case guard::Condition::Kind::kRemoteCidr:
        fc.fieldKey = kCondRemoteAddress;
        if (!c.cidr.v6) {
          FWP_V4_ADDR_AND_MASK m{};
          m.addr = (UINT32(c.cidr.addr[0]) << 24) | (UINT32(c.cidr.addr[1]) << 16) |
                   (UINT32(c.cidr.addr[2]) << 8) | UINT32(c.cidr.addr[3]);
          m.mask = c.cidr.prefix == 0 ? 0 : (0xffffffffu << (32 - c.cidr.prefix));
          m.addr &= m.mask;
          st.v4.push_back(m);
          fc.conditionValue.type = FWP_V4_ADDR_MASK;
          fc.conditionValue.v4AddrMask = &st.v4.back();
        } else {
          FWP_V6_ADDR_AND_MASK m{};
          std::memcpy(m.addr, c.cidr.addr, 16);
          m.prefixLength = static_cast<UINT8>(c.cidr.prefix);
          st.v6.push_back(m);
          fc.conditionValue.type = FWP_V6_ADDR_MASK;
          fc.conditionValue.v6AddrMask = &st.v6.back();
        }
        break;
      case guard::Condition::Kind::kProtocol:
        fc.fieldKey = kCondProtocol;
        fc.conditionValue.type = FWP_UINT8;
        fc.conditionValue.uint8 = static_cast<UINT8>(c.number);
        break;
      case guard::Condition::Kind::kLocalPort:
        fc.fieldKey = kCondLocalPort;
        fc.conditionValue.type = FWP_UINT16;
        fc.conditionValue.uint16 = static_cast<UINT16>(c.number);
        break;
      case guard::Condition::Kind::kRemotePort:
        fc.fieldKey = kCondRemotePort;
        fc.conditionValue.type = FWP_UINT16;
        fc.conditionValue.uint16 = static_cast<UINT16>(c.number);
        break;
    }
    st.conds.push_back(fc);
  }
  st.name = L"AETHONE guard " + Wide(r.tag);
  FWPM_FILTER0 f{};
  f.displayData.name = &st.name[0];
  f.layerKey = LayerKey(r.layer);
  f.subLayerKey = kSubLayer;
  f.weight.type = FWP_UINT8;
  f.weight.uint8 = r.weight;
  f.action.type = r.action == guard::Action::kPermit ? FWP_ACTION_PERMIT : FWP_ACTION_BLOCK;
  f.numFilterConditions = static_cast<UINT32>(st.conds.size());
  f.filterCondition = st.conds.empty() ? nullptr : st.conds.data();
  // Never FWPM_FILTER_FLAG_PERSISTENT / _BOOTTIME (option D).
  const DWORD rc = FwpmFilterAdd0(engine, &f, nullptr, id);
  if (rc != ERROR_SUCCESS) *why = "filter " + r.tag + " (" + Hex(rc) + ")";
  return rc;
}

HANDLE OpenDynamic(DWORD* rc) {
  FWPM_SESSION0 s{};
  s.flags = kSessionDynamic;
  wchar_t name[] = L"AETHONE kill switch";
  s.displayData.name = name;
  s.txnWaitTimeoutInMSec = 5000;
  HANDLE h = nullptr;
  *rc = FwpmEngineOpen0(nullptr, RPC_C_AUTHN_WINNT, nullptr, &s, &h);
  return *rc == ERROR_SUCCESS ? h : nullptr;
}

// Caller holds g_mu. Builds + applies the whole plan in one transaction.
bool ApplyLocked(std::string* err) {
  const guard::Plan plan = guard::Build(g_config);
  if (!plan.errors.empty()) {
    *err = "plan: " + plan.errors.front();
    return false;
  }
  DWORD rc = 0;
  HANDLE h = OpenDynamic(&rc);
  if (h == nullptr) {
    *err = "FwpmEngineOpen0 " + Hex(rc) + " (is the Base Filtering Engine running?)";
    return false;
  }
  std::string why;
  std::vector<UINT64> all, tun;
  rc = FwpmTransactionBegin0(h, 0);
  if (rc == ERROR_SUCCESS) {
    FWPM_SUBLAYER0 sl{};
    sl.subLayerKey = kSubLayer;
    wchar_t sname[] = L"AETHONE kill switch";
    sl.displayData.name = sname;
    sl.weight = 0xFFFF;
    rc = FwpmSubLayerAdd0(h, &sl, nullptr);
    if (rc != ERROR_SUCCESS) {
      why = rc == static_cast<DWORD>(FWP_E_ALREADY_EXISTS) ? std::string("another AETHONE guard is already active")
                                       : "sublayer (" + Hex(rc) + ")";
    }
    for (size_t i = 0; rc == ERROR_SUCCESS && i < plan.rows.size(); ++i) {
      UINT64 id = 0;
      rc = AddRow(h, plan.rows[i], &id, &why);
      if (rc == ERROR_SUCCESS) {
        all.push_back(id);
        if (guard::IsTunRow(plan.rows[i])) tun.push_back(id);
      }
    }
    if (rc == ERROR_SUCCESS) {
      rc = FwpmTransactionCommit0(h);
      if (rc != ERROR_SUCCESS) why = "commit (" + Hex(rc) + ")";
    } else {
      FwpmTransactionAbort0(h);
    }
  } else {
    why = "transaction (" + Hex(rc) + ")";
  }
  if (rc != ERROR_SUCCESS) {
    FwpmEngineClose0(h);  // dynamic: anything left is removed with it
    *err = why;
    return false;
  }
  g_engine = h;
  g_all_ids = all;
  g_tun_ids = tun;
  g_lost = false;
  return true;
}

bool SublayerAlive(HANDLE h) {
  FWPM_SUBLAYER0* sl = nullptr;
  const DWORD rc = FwpmSubLayerGetByKey0(h, &kSubLayer, &sl);
  if (sl != nullptr) {
    void* p = sl;
    FwpmFreeMemory0(&p);
  }
  return rc == ERROR_SUCCESS;
}

// The Base Filtering Engine service state, from the service manager.
bool BfeRunning() {
  SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (scm == nullptr) return false;
  bool up = false;
  if (SC_HANDLE svc = OpenServiceW(scm, L"BFE", SERVICE_QUERY_STATUS)) {
    SERVICE_STATUS st{};
    up = QueryServiceStatus(svc, &st) && st.dwCurrentState == SERVICE_RUNNING;
    CloseServiceHandle(svc);
  }
  CloseServiceHandle(scm);
  return up;
}

void Watch() {
  std::unique_lock<std::mutex> lock(g_mu);
  while (!g_stop_watch) {
    g_cv.wait_for(lock, std::chrono::seconds(2));
    if (g_stop_watch || !g_want) continue;
    if (g_engine != nullptr && SublayerAlive(g_engine)) continue;
    // The session died (BFE restarted / stopped): the guard is gone.
    if (!g_lost) {
      g_lost = true;
      g_last_error = "guard lost: the Base Filtering Engine dropped the session";
      std::fprintf(stderr, "guard: LOST (BFE) — traffic is NOT protected until re-armed\n");
    }
    if (g_engine != nullptr) {
      FwpmEngineClose0(g_engine);
      g_engine = nullptr;
    }
    std::string err;
    if (ApplyLocked(&err)) {
      ++g_rearms;
      g_last_error.clear();
      std::fprintf(stderr, "guard: re-armed after a BFE loss (%d)\n", g_rearms);
    }
  }
}

}  // namespace

bool Arm(const guard::Config& config, std::string* err) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (g_engine != nullptr) {
    FwpmEngineClose0(g_engine);
    g_engine = nullptr;
  }
  g_config = config;
  std::string e;
  if (!ApplyLocked(&e)) {
    g_want = false;
    g_last_error = e;
    if (err) *err = e;
    return false;
  }
  g_want = true;
  g_last_error.clear();
  if (!g_watch.joinable()) {
    g_stop_watch = false;
    g_watch = std::thread(Watch);
  }
  return true;
}

bool SetTun(uint64_t luid, std::string* err) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_want || g_engine == nullptr) {
    if (err) *err = "guard not armed";
    return false;
  }
  guard::Config next = g_config;
  next.tunLuid = luid;
  const guard::Plan plan = guard::Build(next);
  if (!plan.errors.empty()) {
    if (err) *err = plan.errors.front();
    return false;
  }
  DWORD rc = FwpmTransactionBegin0(g_engine, 0);
  std::string why;
  std::vector<UINT64> fresh;
  // Add the new TUN rows BEFORE deleting the old ones (no gap either way:
  // inside one transaction nothing is visible until the commit).
  for (size_t i = 0; rc == ERROR_SUCCESS && i < plan.rows.size(); ++i) {
    if (!guard::IsTunRow(plan.rows[i])) continue;
    UINT64 id = 0;
    rc = AddRow(g_engine, plan.rows[i], &id, &why);
    if (rc == ERROR_SUCCESS) fresh.push_back(id);
  }
  for (size_t i = 0; rc == ERROR_SUCCESS && i < g_tun_ids.size(); ++i) {
    rc = FwpmFilterDeleteById0(g_engine, g_tun_ids[i]);
    if (rc != ERROR_SUCCESS) why = "delete tun row (" + Hex(rc) + ")";
  }
  if (rc == ERROR_SUCCESS) rc = FwpmTransactionCommit0(g_engine);
  else FwpmTransactionAbort0(g_engine);
  if (rc != ERROR_SUCCESS) {
    if (why.empty()) why = "commit (" + Hex(rc) + ")";
    g_last_error = why;
    if (err) *err = why;
    return false;  // the previous rows stay (the hold is intact)
  }
  g_config = next;
  // Keep the full id list exact (Reconfigure deletes by it; the status
  // counts it): the old TUN rows are gone, the fresh ones are live.
  std::vector<UINT64> kept;
  for (UINT64 id : g_all_ids) {
    if (std::find(g_tun_ids.begin(), g_tun_ids.end(), id) == g_tun_ids.end()) kept.push_back(id);
  }
  kept.insert(kept.end(), fresh.begin(), fresh.end());
  g_all_ids = kept;
  g_tun_ids = fresh;
  return true;
}

bool Reconfigure(const guard::Config& config, std::string* err) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (!g_want || g_engine == nullptr) {
    if (err) *err = "guard not armed";
    return false;
  }
  const guard::Plan plan = guard::Build(config);
  if (!plan.errors.empty()) {
    if (err) *err = "plan: " + plan.errors.front();
    return false;
  }
  DWORD rc = FwpmTransactionBegin0(g_engine, 0);
  std::string why = rc == ERROR_SUCCESS ? std::string() : "transaction (" + Hex(rc) + ")";
  std::vector<UINT64> all, tun;
  for (size_t i = 0; rc == ERROR_SUCCESS && i < plan.rows.size(); ++i) {
    UINT64 id = 0;
    rc = AddRow(g_engine, plan.rows[i], &id, &why);
    if (rc == ERROR_SUCCESS) {
      all.push_back(id);
      if (guard::IsTunRow(plan.rows[i])) tun.push_back(id);
    }
  }
  for (size_t i = 0; rc == ERROR_SUCCESS && i < g_all_ids.size(); ++i) {
    rc = FwpmFilterDeleteById0(g_engine, g_all_ids[i]);
    if (rc != ERROR_SUCCESS) why = "delete old row (" + Hex(rc) + ")";
  }
  if (rc == ERROR_SUCCESS) {
    rc = FwpmTransactionCommit0(g_engine);
    if (rc != ERROR_SUCCESS) why = "commit (" + Hex(rc) + ")";
  } else {
    FwpmTransactionAbort0(g_engine);
  }
  if (rc != ERROR_SUCCESS) {
    g_last_error = why;
    if (err) *err = why;
    return false;  // the previous rows stay (an existing hold is intact)
  }
  g_config = config;
  g_all_ids = all;
  g_tun_ids = tun;
  return true;
}

void Release() {
  std::thread w;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    g_want = false;
    g_stop_watch = true;
    if (g_engine != nullptr) {
      FwpmEngineClose0(g_engine);  // dynamic: BFE deletes every object
      g_engine = nullptr;
    }
    g_tun_ids.clear();
    g_all_ids.clear();
    g_lost = false;
    w = std::move(g_watch);
  }
  g_cv.notify_all();
  if (w.joinable()) w.join();
}

bool Armed() {
  std::lock_guard<std::mutex> lock(g_mu);
  return g_want && g_engine != nullptr && !g_lost;
}

void Snapshot(bool* installed, bool* lost, std::string* lastError) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (installed) *installed = g_want && g_engine != nullptr && !g_lost;
  if (lost) *lost = g_want && g_lost;
  if (lastError) *lastError = g_last_error;
}

std::string StatusJson() {
  std::lock_guard<std::mutex> lock(g_mu);
  const bool bfeRunning = BfeRunning();
  std::string e;
  for (char c : g_last_error) {
    if (c == '"' || c == '\\') e += '\\';
    if (static_cast<unsigned char>(c) >= 0x20) e += c;
  }
  return std::string("{\"armed\":") + (g_want && g_engine && !g_lost ? "true" : "false") +
         ",\"lost\":" + (g_lost ? "true" : "false") + ",\"tun\":" +
         (g_config.tunLuid != 0 && g_want ? "true" : "false") +
         ",\"filters\":" + std::to_string(g_all_ids.size()) +
         ",\"rearms\":" + std::to_string(g_rearms) + ",\"lastError\":\"" + e +
         "\",\"bfe\":\"" + (bfeRunning ? "running" : "not-running") + "\"}";
}

int CountOwnFilters(bool* sublayerExists) {
  FWPM_SESSION0 s{};
  s.flags = kSessionDynamic;
  HANDLE h = nullptr;
  if (FwpmEngineOpen0(nullptr, RPC_C_AUTHN_WINNT, nullptr, &s, &h) != ERROR_SUCCESS) {
    if (sublayerExists) *sublayerExists = false;
    return -1;
  }
  if (sublayerExists) *sublayerExists = SublayerAlive(h);
  int n = 0;
  HANDLE en = nullptr;
  if (FwpmFilterCreateEnumHandle0(h, nullptr, &en) == ERROR_SUCCESS) {
    for (;;) {
      FWPM_FILTER0** items = nullptr;
      UINT32 got = 0;
      if (FwpmFilterEnum0(h, en, 512, &items, &got) != ERROR_SUCCESS || got == 0) {
        if (items) {
          void* p = items;
          FwpmFreeMemory0(&p);
        }
        break;
      }
      for (UINT32 i = 0; i < got; ++i) {
        if (IsEqualGUID(items[i]->subLayerKey, kSubLayer)) ++n;
      }
      void* p = items;
      FwpmFreeMemory0(&p);
    }
    FwpmFilterDestroyEnumHandle0(h, en);
  }
  FwpmEngineClose0(h);
  return n;
}

uint64_t LuidOfIndex(uint32_t ifIndex) {
  NET_LUID luid{};
  if (ConvertInterfaceIndexToLuid(ifIndex, &luid) != NO_ERROR) return 0;
  return luid.Value;
}

}  // namespace winguard
}  // namespace aethone
