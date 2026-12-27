// telegram_proxy_windows.cpp — see telegram_proxy_windows.h.
#ifdef _WIN32

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <bcrypt.h>
#include <fwpmu.h>
#include <shellapi.h>
#include <wincrypt.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "desktop_engine.h"
#include "lantern_text.h"
#include "sdm_model.h"
#include "telegram_proxy_text.h"
#include "telegram_proxy_windows.h"
#include "windows_net.h"

#ifndef BCRYPT_SUCCESS
#define BCRYPT_SUCCESS(s) (((NTSTATUS)(s)) >= 0)
#endif

namespace aethone {
namespace tgproxy {
namespace {

// ---- small Win32 helpers ---------------------------------------------------
std::wstring Wide(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int need = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  if (need <= 0) return std::wstring();
  std::wstring w(static_cast<size_t>(need), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0], need);
  return w;
}

bool FileExists(const std::string& path) {
  if (path.empty()) return false;
  const DWORD a = GetFileAttributesW(Wide(path).c_str());
  return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

void MakeDirs(const std::string& path) {
  std::wstring w = Wide(path);
  for (wchar_t& c : w) {
    if (c == L'/') c = L'\\';
  }
  for (size_t i = 1; i <= w.size(); ++i) {
    if (i == w.size() || w[i] == L'\\') {
      const std::wstring part = w.substr(0, i);
      if (part.size() == 2 && part[1] == L':') continue;
      CreateDirectoryW(part.c_str(), nullptr);
    }
  }
}

bool ReadWhole(const std::string& path, std::string* out, size_t cap = 4 * 1024 * 1024) {
  HANDLE h = CreateFileW(Wide(path).c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                         nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  out->clear();
  char buf[8192];
  for (;;) {
    DWORD n = 0;
    if (!ReadFile(h, buf, sizeof(buf), &n, nullptr) || n == 0) break;
    out->append(buf, n);
    if (out->size() > cap) break;
  }
  CloseHandle(h);
  return true;
}

// temp + MoveFileEx(REPLACE_EXISTING | WRITE_THROUGH): never a torn file.
bool WriteAtomic(const std::string& path, const std::string& data, std::string* err) {
  const std::string tmp = path + ".tmp";
  HANDLE h = CreateFileW(Wide(tmp).c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) {
    *err = "cannot create " + tmp + " (error " + std::to_string(GetLastError()) + ")";
    return false;
  }
  DWORD w = 0;
  const BOOL ok = WriteFile(h, data.data(), static_cast<DWORD>(data.size()), &w, nullptr) && w == data.size() &&
                  FlushFileBuffers(h);
  CloseHandle(h);
  if (!ok || !MoveFileExW(Wide(tmp).c_str(), Wide(path).c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    *err = "cannot write " + path + " (error " + std::to_string(GetLastError()) + ")";
    DeleteFileW(Wide(tmp).c_str());
    return false;
  }
  return true;
}

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

int64_t WallMs() {
  FILETIME ft;
  GetSystemTimeAsFileTime(&ft);
  ULARGE_INTEGER u;
  u.LowPart = ft.dwLowDateTime;
  u.HighPart = ft.dwHighDateTime;
  return static_cast<int64_t>((u.QuadPart - 116444736000000000ULL) / 10000ULL);
}

std::string Hex(DWORD rc) {
  char b[16];
  std::snprintf(b, sizeof(b), "0x%08lx", static_cast<unsigned long>(rc));
  return b;
}

// ---- DPAPI (user scope; CRYPTPROTECT_LOCAL_MACHINE off) ---------------------
std::string ToHex(const unsigned char* p, size_t n) { return lantern::HexToken(p, n); }

bool FromHex(const std::string& h, std::vector<unsigned char>* out) {
  if (h.size() % 2 != 0) return false;
  out->clear();
  for (size_t i = 0; i < h.size(); i += 2) {
    unsigned v = 0;
    for (size_t k = 0; k < 2; ++k) {
      const char c = h[i + k];
      v <<= 4;
      if (c >= '0' && c <= '9') v |= static_cast<unsigned>(c - '0');
      else if (c >= 'a' && c <= 'f') v |= static_cast<unsigned>(c - 'a' + 10);
      else if (c >= 'A' && c <= 'F') v |= static_cast<unsigned>(c - 'A' + 10);
      else return false;
    }
    out->push_back(static_cast<unsigned char>(v));
  }
  return true;
}

bool Protect(const std::string& plain, std::string* blobHex) {
  DATA_BLOB in;
  in.pbData = reinterpret_cast<BYTE*>(const_cast<char*>(plain.data()));
  in.cbData = static_cast<DWORD>(plain.size());
  DATA_BLOB out = {};
  if (!CryptProtectData(&in, L"AETHONE Telegram Proxy secret", nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN,
                        &out)) {
    return false;
  }
  *blobHex = ToHex(out.pbData, out.cbData);
  LocalFree(out.pbData);
  return true;
}

bool Unprotect(const std::string& blobHex, std::string* plain) {
  std::vector<unsigned char> raw;
  if (!FromHex(blobHex, &raw) || raw.empty()) return false;
  DATA_BLOB in;
  in.pbData = raw.data();
  in.cbData = static_cast<DWORD>(raw.size());
  DATA_BLOB out = {};
  if (!CryptUnprotectData(&in, nullptr, nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out)) return false;
  plain->assign(reinterpret_cast<const char*>(out.pbData), out.cbData);
  SecureZeroMemory(out.pbData, out.cbData);
  LocalFree(out.pbData);
  return true;
}

std::string NewSecret() {
  unsigned char bytes[16] = {};
  if (!BCRYPT_SUCCESS(BCryptGenRandom(nullptr, bytes, sizeof(bytes), BCRYPT_USE_SYSTEM_PREFERRED_RNG))) {
    return std::string();
  }
  return ToHex(bytes, sizeof(bytes));
}

// ---- loopback ports --------------------------------------------------------
bool EnsureWinsock() {
  static std::once_flag once;
  static bool ok = false;
  std::call_once(once, [] {
    WSADATA data;
    ok = WSAStartup(MAKEWORD(2, 2), &data) == 0;
  });
  return ok;
}

// bind 127.0.0.1:port exclusively (0 = any): the bound port, 0 when busy.
int TryBindLoopback(int port) {
  if (!EnsureWinsock()) return 0;
  SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) return 0;
  BOOL excl = TRUE;
  setsockopt(s, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, reinterpret_cast<const char*>(&excl), sizeof(excl));
  sockaddr_in a = {};
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  a.sin_port = htons(static_cast<u_short>(port));
  int got = 0;
  if (bind(s, reinterpret_cast<sockaddr*>(&a), sizeof(a)) == 0) {
    int len = sizeof(a);
    if (getsockname(s, reinterpret_cast<sockaddr*>(&a), &len) == 0) got = ntohs(a.sin_port);
  }
  closesocket(s);
  return got;
}

// ---- the dynamic WFP block (own session + sublayer; dies with the process) --
// {8f2b6e3a-5c1d-4b7e-9a41-AE7400000002} — next to the guard's ...0001.
const GUID kTgpSubLayer = {0x8f2b6e3a, 0x5c1d, 0x4b7e, {0x9a, 0x41, 0xae, 0x74, 0x00, 0x00, 0x00, 0x02}};
// fwpmu.h keys (declared here like windows_guard.cpp: MinGW's header lacks
// them and MSVC's need initguid in one TU).
constexpr GUID kLayerConnectV4 = {0xc38d57d1, 0x05a7, 0x4c33, {0x90, 0x4f, 0x7f, 0xbc, 0xee, 0xe6, 0x0e, 0x82}};
constexpr GUID kLayerConnectV6 = {0x4a72393b, 0x319f, 0x44bc, {0x84, 0xc3, 0xba, 0x54, 0xdc, 0xb3, 0xb6, 0xb4}};
constexpr GUID kLayerAcceptV4 = {0xe1cd9fe7, 0xf4b5, 0x4273, {0x96, 0xc0, 0x59, 0x2e, 0x48, 0x7b, 0x86, 0x50}};
constexpr GUID kLayerAcceptV6 = {0xa3b42c97, 0x9f04, 0x4672, {0xb8, 0x7e, 0xce, 0xe9, 0xc4, 0x83, 0x25, 0x7f}};
constexpr GUID kCondAppId = {0xd78e1e87, 0x8644, 0x4ea5, {0x94, 0x37, 0xd8, 0x09, 0xec, 0xef, 0xc9, 0x71}};
constexpr UINT32 kSessionDynamic = 0x00000001;

std::mutex g_wfp_mu;
HANDLE g_wfp = nullptr;  // the open dynamic session while the block is installed

const GUID& WfpLayerKey(WfpLayer l) {
  switch (l) {
    case WfpLayer::kConnectV4: return kLayerConnectV4;
    case WfpLayer::kConnectV6: return kLayerConnectV6;
    case WfpLayer::kRecvAcceptV4: return kLayerAcceptV4;
    default: return kLayerAcceptV6;
  }
}

// Installs (on) or removes (off) the block. "" on success.
std::string WfpBlock(bool on, const std::string& appPath) {
  std::lock_guard<std::mutex> lock(g_wfp_mu);
  if (!on) {
    if (g_wfp != nullptr) {
      FwpmEngineClose0(g_wfp);  // dynamic: the sublayer and every filter go with it
      g_wfp = nullptr;
    }
    return std::string();
  }
  if (g_wfp != nullptr) return std::string();  // already installed
  const std::vector<WfpBlockRow> rows = BlockPlan(appPath);
  if (rows.empty()) return "no absolute image path to block";
  FWPM_SESSION0 s{};
  s.flags = kSessionDynamic;
  wchar_t sname[] = L"AETHONE Telegram Proxy quota block";
  s.displayData.name = sname;
  s.txnWaitTimeoutInMSec = 5000;
  HANDLE h = nullptr;
  DWORD rc = FwpmEngineOpen0(nullptr, RPC_C_AUTHN_WINNT, nullptr, &s, &h);
  if (rc != ERROR_SUCCESS || h == nullptr) return "FwpmEngineOpen0 " + Hex(rc);
  FWP_BYTE_BLOB* blob = nullptr;
  rc = FwpmGetAppIdFromFileName0(Wide(appPath).c_str(), &blob);
  if (rc != ERROR_SUCCESS || blob == nullptr) {
    FwpmEngineClose0(h);
    return "app id of " + appPath + " (" + Hex(rc) + ")";
  }
  std::string why;
  rc = FwpmTransactionBegin0(h, 0);
  if (rc == ERROR_SUCCESS) {
    FWPM_SUBLAYER0 sl{};
    sl.subLayerKey = kTgpSubLayer;
    wchar_t slname[] = L"AETHONE Telegram Proxy quota block";
    sl.displayData.name = slname;
    sl.weight = 0xFFFE;
    rc = FwpmSubLayerAdd0(h, &sl, nullptr);
    if (rc != ERROR_SUCCESS) why = "sublayer (" + Hex(rc) + ")";
    for (size_t i = 0; rc == ERROR_SUCCESS && i < rows.size(); ++i) {
      FWPM_FILTER_CONDITION0 cond{};
      cond.fieldKey = kCondAppId;
      cond.matchType = FWP_MATCH_EQUAL;
      cond.conditionValue.type = FWP_BYTE_BLOB_TYPE;
      cond.conditionValue.byteBlob = blob;
      std::wstring name = L"AETHONE Telegram Proxy quota block " + std::to_wstring(i);
      FWPM_FILTER0 f{};
      f.displayData.name = &name[0];
      f.layerKey = WfpLayerKey(rows[i].layer);
      f.subLayerKey = kTgpSubLayer;
      f.weight.type = FWP_UINT8;
      f.weight.uint8 = 15;
      f.action.type = FWP_ACTION_BLOCK;
      // ONE condition, always: the proxy's own app id (never an
      // unconditioned block — telegram_proxy_text BlockPlan, tested)
      f.numFilterConditions = 1;
      f.filterCondition = &cond;
      UINT64 id = 0;
      rc = FwpmFilterAdd0(h, &f, nullptr, &id);
      if (rc != ERROR_SUCCESS) why = "filter (" + Hex(rc) + ")";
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
  void* p = blob;
  FwpmFreeMemory0(&p);
  if (rc != ERROR_SUCCESS) {
    FwpmEngineClose0(h);
    return why;
  }
  g_wfp = h;
  return std::string();
}

// ---- state (g_mu guards everything below) ----------------------------------
std::mutex g_mu;
EngineHooks g_hooks;
bool g_inited = false;
std::thread g_thread;
HANDLE g_wake = nullptr;  // auto-reset event
bool g_stop = false;
Supervisor g_sup;
Config g_cfg;
std::string g_secret;         // plaintext, in memory only
std::string g_config_error;   // a config that could not be used (set aside)
int g_port = 0;               // the port of the running / last process
int64_t g_pid = 0;
std::string g_last_line;
std::string g_version;
int64_t g_stats_up = 0, g_stats_down = 0;
uint32_t g_ifindex = 0;       // last sent
bool g_wfp_on = false;
std::string g_wfp_error;
uint64_t g_generation = 0;    // per spawn: a stale reader stays silent
bool g_net_nudge = false;
// the running process (touched by the supervisor thread only; pid mirrored)
HANDLE g_proc = nullptr;
HANDLE g_job = nullptr;
HANDLE g_stdin = nullptr;

// ---- the log file (its own lock: the reader writes while g_mu is free) ------
std::mutex g_log_mu;
HANDLE g_log = INVALID_HANDLE_VALUE;
int64_t g_log_size = 0;

std::string DataDir() { return Paths().filesDir + "\\tgproxy"; }
std::string LogDir() { return DataDir() + "\\logs"; }
std::string LogPath() { return LogDir() + "\\tgproxy.log"; }
std::string ConfigPath() { return DataDir() + "\\config.tsv"; }

void LogOpenLocked() {
  if (g_log != INVALID_HANDLE_VALUE) return;
  MakeDirs(LogDir());
  g_log = CreateFileW(Wide(LogPath()).c_str(), FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr,
                      OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  LARGE_INTEGER sz = {};
  g_log_size = (g_log != INVALID_HANDLE_VALUE && GetFileSizeEx(g_log, &sz)) ? static_cast<int64_t>(sz.QuadPart) : 0;
}

// One already-redacted line, timestamped.
void LogLine(const std::string& redacted) {
  SYSTEMTIME t;
  GetLocalTime(&t);
  char ts[40];
  std::snprintf(ts, sizeof(ts), "%04u-%02u-%02u %02u:%02u:%02u.%03u ", static_cast<unsigned>(t.wYear),
                static_cast<unsigned>(t.wMonth), static_cast<unsigned>(t.wDay), static_cast<unsigned>(t.wHour),
                static_cast<unsigned>(t.wMinute), static_cast<unsigned>(t.wSecond),
                static_cast<unsigned>(t.wMilliseconds));
  std::string line = ts + (redacted.size() > 2000 ? redacted.substr(0, 2000) : redacted) + "\r\n";
  std::lock_guard<std::mutex> lock(g_log_mu);
  LogOpenLocked();
  if (ShouldRotate(g_log_size, line.size())) {
    if (g_log != INVALID_HANDLE_VALUE) CloseHandle(g_log);
    g_log = INVALID_HANDLE_VALUE;
    for (const auto& rn : RotationRenames(LogPath())) {
      MoveFileExW(Wide(rn.first).c_str(), Wide(rn.second).c_str(), MOVEFILE_REPLACE_EXISTING);
    }
    LogOpenLocked();
  }
  if (g_log == INVALID_HANDLE_VALUE) return;
  DWORD w = 0;
  if (WriteFile(g_log, line.data(), static_cast<DWORD>(line.size()), &w, nullptr)) g_log_size += w;
}

// A line of our own (lifecycle) into the TGP log AND the core log.
void Note(const std::string& text) {
  std::string secret;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    secret = g_secret;
  }
  const std::string r = Redact(text, secret);
  LogLine("[aethone] " + r);
  std::fprintf(stderr, "tgproxy: %s\n", r.c_str());
  std::fflush(stderr);
}

// ---- config ----------------------------------------------------------------
// caller holds g_mu
bool SaveConfigLocked(std::string* err) {
  MakeDirs(DataDir());
  return WriteAtomic(ConfigPath(), SerializeConfig(g_cfg), err);
}

// caller holds g_mu. A missing / unusable secret is (re)generated.
void EnsureSecretLocked(bool regenerate) {
  if (!regenerate && ValidSecret(g_secret)) return;
  const std::string s = NewSecret();
  if (s.empty()) return;
  std::string blob;
  if (!Protect(s, &blob)) {
    g_config_error = "CryptProtectData failed (error " + std::to_string(GetLastError()) + "): secret not persisted";
    g_secret = s;  // still usable this run; a new one next run
    return;
  }
  g_secret = s;
  g_cfg.secretBlob = blob;
}

// caller holds g_mu
void LoadConfigLocked() {
  g_cfg = Config();
  g_secret.clear();
  g_config_error.clear();
  std::string text;
  const std::string path = ConfigPath();
  if (FileExists(path) && ReadWhole(path, &text)) {
    std::string why;
    if (!DeserializeConfig(text, &g_cfg, &why)) {
      // set aside, never deleted (the sdm_config rule)
      const std::string aside = path + (why == "newer-version" ? ".newer-" : ".corrupt-") + std::to_string(WallMs());
      std::string err;
      WriteAtomic(aside, text, &err);
      g_cfg = Config();
      g_config_error = "config " + why + " (set aside; defaults in use)";
    }
  }
  if (!g_cfg.secretBlob.empty()) {
    std::string plain;
    if (Unprotect(g_cfg.secretBlob, &plain) && ValidSecret(plain)) {
      g_secret = LowerHex(plain);
    } else {
      g_config_error = "the saved secret could not be unprotected (another user / machine): a new one was made";
      g_cfg.secretBlob.clear();
    }
    SecureZeroMemory(&plain[0], plain.size());
  }
  const bool had = ValidSecret(g_secret);
  EnsureSecretLocked(false);
  if (!had) {
    std::string err;
    SaveConfigLocked(&err);
  }
}

// ---- status ----------------------------------------------------------------
// caller holds g_mu
int DisplayPortLocked() {
  if (g_sup.processAlive() && g_port > 0) return g_port;
  if (g_cfg.port > 0) return g_cfg.port;
  if (g_cfg.lastAutoPort > 0) return g_cfg.lastAutoPort;
  return g_port > 0 ? g_port : kPreferredPort;
}

std::string StatusLocked() {
  StatusView v;
  v.enabled = g_cfg.enabled;
  v.state = g_sup.state();
  v.port = DisplayPortLocked();
  v.link = TgLink(v.port, g_secret);
  v.linkHttps = HttpsLink(v.port, g_secret);
  v.pid = g_sup.processAlive() ? g_pid : 0;
  v.lastError = g_sup.lastError();
  if (v.lastError.empty()) v.lastError = g_wfp_error;
  if (v.lastError.empty()) v.lastError = g_config_error;
  v.lastLine = g_last_line;
  v.upstream = g_sup.upstream();
  v.client = g_sup.client();
  v.statsUp = g_stats_up;
  v.statsDown = g_stats_down;
  v.restarts = g_sup.restarts();
  v.ifIndex = g_ifindex;
  v.quotaBlocked = g_sup.quotaBlocked();
  v.appId = sdm::NormalizeAppId(Paths().tgProxyBin);
  v.version = g_version;
  v.crashLoop = g_sup.crashLoop();
  v.retryAt = g_sup.retryAt() > 0 ? WallMs() + std::max<int64_t>(0, g_sup.retryAt() - NowMs()) : 0;
  v.binaryPresent = FileExists(Paths().tgProxyBin);
  v.configPort = g_cfg.port;
  return tgproxy::StatusJson(v);
}

// the parts of the status whose change is an onTgProxyState event (not the
// 10-s stats tick)
std::string StateKeyLocked() {
  return std::string(ToString(g_sup.state())) + "|" + std::to_string(DisplayPortLocked()) + "|" +
         (g_sup.quotaBlocked() ? "1" : "0") + "|" + g_sup.upstream() + "|" + g_sup.client() + "|" +
         std::to_string(g_sup.processAlive() ? g_pid : 0) + "|" + g_sup.lastError() + "|" + std::to_string(g_ifindex) +
         "|" + (g_cfg.enabled ? "1" : "0") + "|" + std::to_string(g_sup.restarts()) + "|" + g_wfp_error;
}

void Wake() {
  if (g_wake != nullptr) SetEvent(g_wake);
}

// ---- the process -----------------------------------------------------------
void ReaderLoop(HANDLE pipe, uint64_t generation) {
  std::string pending;
  char buf[4096];
  for (;;) {
    DWORD n = 0;
    if (!ReadFile(pipe, buf, sizeof(buf), &n, nullptr) || n == 0) break;
    pending.append(buf, n);
    size_t nl;
    while ((nl = pending.find('\n')) != std::string::npos) {
      std::string line = pending.substr(0, nl);
      pending.erase(0, nl + 1);
      while (!line.empty() && (line.back() == '\r' || line.back() == ' ')) line.pop_back();
      if (line.empty()) continue;
      const Event ev = ParseEventLine(line);
      std::string secret;
      bool changed = false;
      {
        std::lock_guard<std::mutex> lock(g_mu);
        if (generation != g_generation) continue;  // a stale process
        secret = g_secret;
        const std::string red = Redact(line, secret);
        if (ev.kind == EventKind::kNone) g_last_line = red.size() > 400 ? red.substr(0, 400) : red;
        if (ev.kind == EventKind::kStats) {
          g_stats_up = ev.up;
          g_stats_down = ev.down;
        } else if (ev.kind == EventKind::kReady) {
          g_port = ev.port;
          g_version = ev.version;
        }
        if (ev.kind != EventKind::kNone && ev.kind != EventKind::kStats) {
          const std::string before = StateKeyLocked();
          g_sup.OnEvent(ev, NowMs());
          changed = StateKeyLocked() != before;
        }
      }
      LogLine(Redact(line, secret));
      if (changed) Wake();  // the supervisor emits the state
    }
    if (pending.size() > 64 * 1024) pending.clear();  // no newline: drop
  }
  CloseHandle(pipe);
}

struct SpawnParams {
  std::string exe;
  StartArgs args;
};

// supervisor thread. "" on success; *missing when the binary is not there.
std::string SpawnProcess(const SpawnParams& sp, uint64_t generation, bool* missing) {
  *missing = false;
  if (!FileExists(sp.exe)) {
    *missing = true;
    return std::string(kExeName) + " is not packaged in this build (" + sp.exe + ")";
  }
  SECURITY_ATTRIBUTES sa = {sizeof(sa), nullptr, TRUE};
  HANDLE outRd = nullptr, outWr = nullptr, inRd = nullptr, inWr = nullptr;
  if (!CreatePipe(&outRd, &outWr, &sa, 64 * 1024)) return "CreatePipe(stdout) failed";
  if (!CreatePipe(&inRd, &inWr, &sa, 4096)) {
    CloseHandle(outRd);
    CloseHandle(outWr);
    return "CreatePipe(stdin) failed";
  }
  // the parent's ends are never inherited
  SetHandleInformation(outRd, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(inWr, HANDLE_FLAG_INHERIT, 0);
  auto closeAll = [&]() {
    CloseHandle(outRd);
    CloseHandle(outWr);
    CloseHandle(inRd);
    CloseHandle(inWr);
  };
  SIZE_T attrSize = 0;
  InitializeProcThreadAttributeList(nullptr, 1, 0, &attrSize);
  std::vector<unsigned char> attrBuf(attrSize);
  auto* attrs = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(attrBuf.data());
  if (!InitializeProcThreadAttributeList(attrs, 1, 0, &attrSize)) {
    closeAll();
    return "InitializeProcThreadAttributeList failed";
  }
  // exactly two inherited handles: the child's stdout/stderr write end and
  // its stdin read end
  HANDLE inherit[2] = {outWr, inRd};
  if (!UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherit, sizeof(inherit), nullptr,
                                 nullptr)) {
    DeleteProcThreadAttributeList(attrs);
    closeAll();
    return "UpdateProcThreadAttribute failed";
  }
  STARTUPINFOEXW si = {};
  si.StartupInfo.cb = sizeof(si);
  si.StartupInfo.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.StartupInfo.wShowWindow = SW_HIDE;
  si.StartupInfo.hStdInput = inRd;
  si.StartupInfo.hStdOutput = outWr;
  si.StartupInfo.hStdError = outWr;
  si.lpAttributeList = attrs;

  std::wstring cmd = Wide(BuildCommandLine(sp.args));
  const std::wstring wexe = Wide(sp.exe);
  const std::wstring wdir = Wide(DataDir());
  PROCESS_INFORMATION pi = {};
  const BOOL ok = CreateProcessW(wexe.c_str(), &cmd[0], nullptr, nullptr, TRUE,
                                 CREATE_NO_WINDOW | CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT |
                                     CREATE_UNICODE_ENVIRONMENT,
                                 nullptr, wdir.c_str(), &si.StartupInfo, &pi);
  const DWORD createErr = ok ? 0 : GetLastError();
  SecureZeroMemory(&cmd[0], cmd.size() * sizeof(wchar_t));  // the secret was on it
  DeleteProcThreadAttributeList(attrs);
  CloseHandle(outWr);  // the child holds the only write end now
  CloseHandle(inRd);   // ... and the only read end of its stdin
  if (!ok) {
    CloseHandle(outRd);
    CloseHandle(inWr);
    return "CreateProcessW(" + sp.exe + ") failed: error " + std::to_string(createErr);
  }
  // its own kill-on-close job BEFORE it runs a single instruction (nested
  // under main.cpp's process-wide job; best effort where nesting fails)
  HANDLE job = CreateJobObjectW(nullptr, nullptr);
  if (job != nullptr) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION info = {};
    info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &info, sizeof(info)) ||
        !AssignProcessToJobObject(job, pi.hProcess)) {
      CloseHandle(job);
      job = nullptr;
    }
  }
  g_proc = pi.hProcess;
  g_job = job;
  g_stdin = inWr;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    g_pid = static_cast<int64_t>(pi.dwProcessId);
  }
  std::thread(ReaderLoop, outRd, generation).detach();
  ResumeThread(pi.hThread);
  CloseHandle(pi.hThread);
  return std::string();
}

// supervisor thread
bool SendControl(const std::string& line) {
  if (g_stdin == nullptr) return false;
  DWORD w = 0;
  return WriteFile(g_stdin, line.data(), static_cast<DWORD>(line.size()), &w, nullptr) && w == line.size();
}

// supervisor thread: SHUTDOWN, grace, TerminateProcess; the exit code.
int64_t StopProcess(int64_t graceMs) {
  if (g_proc == nullptr) return 0;
  if (WaitForSingleObject(g_proc, 0) == WAIT_TIMEOUT) {
    SendControl(ShutdownCommand());
    if (WaitForSingleObject(g_proc, static_cast<DWORD>(graceMs)) != WAIT_OBJECT_0) {
      TerminateProcess(g_proc, 1);
      WaitForSingleObject(g_proc, 2000);
    }
  }
  DWORD code = 0;
  GetExitCodeProcess(g_proc, &code);
  return static_cast<int64_t>(code);
}

// supervisor thread: after the process ended (any way)
void ReleaseProcess() {
  if (g_stdin != nullptr) CloseHandle(g_stdin);  // EOF: orphan protection
  if (g_proc != nullptr) CloseHandle(g_proc);
  if (g_job != nullptr) CloseHandle(g_job);  // kill-on-close reaps anything left
  g_stdin = g_proc = g_job = nullptr;
}

// Unbiased interrupt time excludes sleep, the tick count includes it: their
// difference grows by the time spent asleep.
int64_t SleepDriftMs() {
  ULONGLONG unbiased = 0;
  if (!QueryUnbiasedInterruptTime(&unbiased)) return 0;
  return static_cast<int64_t>(GetTickCount64()) - static_cast<int64_t>(unbiased / 10000ULL);
}

// CF DNS addendum: the physical interface's IPv4 DNS servers for the
// launcher's own CF-name resolver (pinned UDP 53, then DoH). Never the TUN's
// addresses / fake-ip resolver, never loopback, 198.18/15 or link-local.
std::vector<std::string> PhysicalDnsServers(uint32_t ifIndex) {
  return FilterDnsServers(winnet::DnsServersV4Of(ifIndex), winnet::TunAdapterAddressesV4());
}

std::string JoinSpace(const std::vector<std::string>& v) {
  std::string out;
  for (const auto& x : v) out += (out.empty() ? "" : " ") + x;
  return out.empty() ? std::string("(none)") : out;
}

void SupervisorLoop() {
  constexpr int64_t kTickMs = 2000;
  std::string lastKey;
  int64_t lastDrift = SleepDriftMs();
  bool lastBlocked = false;
  // what the CURRENT process was told (IFINDEX / DNS); reset per spawn
  PinState pin;
  bool keepLogged = false;
  for (;;) {
    const int64_t now = NowMs();
    Action act = Action::kNone;
    SpawnParams sp;
    uint64_t generation = 0;
    bool blocked = false;
    std::function<bool()> quota;
    {
      std::lock_guard<std::mutex> lock(g_mu);
      if (g_stop) break;
      quota = g_hooks.quotaRefused;
    }
    // the SDM verdict BEFORE every decision (lock-free read of the snapshot)
    blocked = quota ? quota() : false;
    {
      std::lock_guard<std::mutex> lock(g_mu);
      g_sup.SetQuotaBlocked(blocked, now);
      act = g_sup.Next(now);
      if (act == Action::kSpawn) {
        sp.exe = Paths().tgProxyBin;
        sp.args.exe = sp.exe;
        sp.args.secret = g_secret;
        sp.args.dcIps = g_cfg.dcIps;
        sp.args.verbose = g_cfg.verbose;
        int port = ChoosePort(
            g_cfg.port, g_cfg.lastAutoPort, [](int p) { return TryBindLoopback(p) == p; },
            []() { return TryBindLoopback(0); });
        sp.args.port = port;
        g_port = port;
        if (g_cfg.port == 0 && port > 0 && port != g_cfg.lastAutoPort) {
          g_cfg.lastAutoPort = port;  // the link stays the same next time
          std::string err;
          SaveConfigLocked(&err);
        }
        generation = ++g_generation;
        g_last_line.clear();
        g_stats_up = g_stats_down = 0;
        g_version.clear();
      }
    }
    // belt-and-braces: the WFP block follows the verdict
    if (blocked != lastBlocked) {
      const std::string e = WfpBlock(blocked, Paths().tgProxyBin);
      {
        std::lock_guard<std::mutex> lock(g_mu);
        g_wfp_on = blocked && e.empty();
        g_wfp_error = e.empty() ? std::string() : "WFP block: " + e;
      }
      Note(std::string("quota ") + (blocked ? "BLOCKED: proxy held down" : "released") +
           (e.empty() ? "" : " (WFP block failed: " + e + ")"));
      lastBlocked = blocked;
    }
    if (act == Action::kSpawn) {
      if (sp.args.port <= 0) {
        std::lock_guard<std::mutex> lock(g_mu);
        g_sup.OnSpawnFailed(false, "no free loopback port", now);
      } else {
        bool missing = false;
        sp.args.dnsServers = PhysicalDnsServers(winnet::PhysicalIfIndexV4());
        const std::string err = SpawnProcess(sp, generation, &missing);
        int64_t pid = 0;
        {
          std::lock_guard<std::mutex> lock(g_mu);
          if (err.empty()) {
            g_sup.OnSpawned(NowMs());
            pid = g_pid;
          } else {
            g_sup.OnSpawnFailed(missing, err, NowMs());
          }
        }
        if (err.empty()) {
          Note("started (pid " + std::to_string(pid) + ", 127.0.0.1:" + std::to_string(sp.args.port) + ") " +
               Redact(BuildCommandLine(sp.args), sp.args.secret));
          // the new process gets the pin at once (its --dns already
          // carries the servers; IFINDEX + DNS follow below)
          pin = PinState();
        } else {
          Note("start failed: " + err);
        }
      }
    } else if (act == Action::kStop) {
      const int64_t code = StopProcess(SupervisorConfig().stopGraceMs);
      ReleaseProcess();
      {
        std::lock_guard<std::mutex> lock(g_mu);
        ++g_generation;  // silence the old reader
        g_sup.OnExit(code, true, NowMs());
      }
      Note("stopped (exit " + std::to_string(code) + ")");
    }
    // the physical interface pin: on start, on a REAL change, after a
    // resume. VPN isolation (2026-12-26): a network-watch nudge (a VPN
    // connect / disconnect / mode switch, the Wintun adapter coming and
    // going) only makes the loop re-read NOW; identical values are never
    // re-sent, and a transient index 0 never unpins a known interface.
    // The launcher applies IFINDEX / DNS to new dials only: established
    // Telegram connections are never touched by any of this.
    const int64_t drift = SleepDriftMs();
    bool resumed = drift - lastDrift > 3000;
    lastDrift = drift;
    {
      std::lock_guard<std::mutex> lock(g_mu);
      g_net_nudge = false;  // the wake itself was the point
    }
    if (g_proc != nullptr) {
      const uint32_t idx = winnet::PhysicalIfIndexV4();
      const std::vector<std::string> dns = idx != 0 ? PhysicalDnsServers(idx) : std::vector<std::string>();
      const PinUpdate u = PlanPinUpdate(pin, idx, dns, resumed);
      if (u.any()) {
        PinUpdate sent = u;
        sent.sendIfIndex = u.sendIfIndex && SendControl(IfIndexCommand(u.ifIndex));
        // the physical interface's DNS servers travel with its index
        sent.sendDns = u.sendDns && SendControl(DnsCommand(u.dns));
        if (sent.sendIfIndex) {
          Note("IFINDEX " + std::to_string(u.ifIndex) + (resumed ? " (resume)" : ""));
          std::lock_guard<std::mutex> lock(g_mu);
          g_ifindex = u.ifIndex;
        }
        if (sent.sendDns) Note("DNS " + JoinSpace(u.dns));
        pin = ApplyPinUpdate(pin, sent);
      }
      if (idx != 0) {
        keepLogged = false;
      } else if (pin.ifIndex != 0 && !keepLogged) {
        // logged once per transient, not per tick
        keepLogged = true;
        Note("no physical default route right now: keeping IFINDEX " + std::to_string(pin.ifIndex));
      }
    }
    // emit the state when it changed
    std::string json, key;
    std::function<void(const std::string&)> sink;
    {
      std::lock_guard<std::mutex> lock(g_mu);
      key = StateKeyLocked();
      if (key != lastKey) {
        json = StatusLocked();
        sink = g_hooks.stateChanged;
      }
    }
    if (key != lastKey) {
      lastKey = key;
      if (sink) sink(json);
    }
    // wait: a wake, the process ending, or the next deadline / tick
    int64_t wakeAt = 0;
    {
      std::lock_guard<std::mutex> lock(g_mu);
      wakeAt = g_sup.NextWakeAt(NowMs());
    }
    int64_t waitMs = std::min<int64_t>(kTickMs, std::max<int64_t>(0, wakeAt - NowMs()));
    HANDLE hs[2] = {g_wake, g_proc};
    const DWORD n = g_proc != nullptr ? 2 : 1;
    const DWORD r = WaitForMultipleObjects(n, hs, FALSE, static_cast<DWORD>(waitMs));
    if (n == 2 && r == WAIT_OBJECT_0 + 1) {
      // the process ended by itself
      DWORD code = 0;
      GetExitCodeProcess(g_proc, &code);
      ReleaseProcess();
      std::string lastLine;
      {
        std::lock_guard<std::mutex> lock(g_mu);
        g_sup.OnExit(static_cast<int64_t>(code), false, NowMs());
        lastLine = g_sup.lastError();
      }
      Note("exited by itself (" + std::string(ToString(ClassifyExit(code))) + ", code " + std::to_string(code) +
           "): " + lastLine);
    }
  }
  // shutting down: the process goes, the block goes
  if (g_proc != nullptr) {
    const int64_t code = StopProcess(SupervisorConfig().stopGraceMs);
    ReleaseProcess();
    Note("stopped at shutdown (exit " + std::to_string(code) + ")");
  }
  WfpBlock(false, std::string());
}

void NotifyEnabled(bool on) {
  std::function<void(bool)> f;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    f = g_hooks.enabledChanged;
  }
  if (f) f(on);
}

}  // namespace

void SetHooks(const EngineHooks& hooks) {
  std::lock_guard<std::mutex> lock(g_mu);
  g_hooks = hooks;
}

std::string ImagePath() { return Paths().tgProxyBin; }
std::string AppId() { return sdm::NormalizeAppId(Paths().tgProxyBin); }

bool Enabled() {
  std::lock_guard<std::mutex> lock(g_mu);
  return g_cfg.enabled;
}

void Init() {
  bool enabled = false;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    if (g_inited) return;
    g_inited = true;
    g_stop = false;
    LoadConfigLocked();
    enabled = g_cfg.enabled;
    g_sup.SetEnabled(enabled, NowMs());
    if (g_wake == nullptr) g_wake = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  }
  NotifyEnabled(enabled);
  Note(std::string("subsystem ") + (enabled ? "enabled: auto-start" : "disabled") + " (image " + ImagePath() + ")");
  g_thread = std::thread(SupervisorLoop);
}

void Shutdown() {
  {
    std::lock_guard<std::mutex> lock(g_mu);
    if (!g_inited) return;
    g_stop = true;
  }
  Wake();
  if (g_thread.joinable()) g_thread.join();
  std::lock_guard<std::mutex> lock(g_mu);
  // g_wake stays open: a detached reader thread may still Wake() it
  g_inited = false;
  std::lock_guard<std::mutex> ll(g_log_mu);
  if (g_log != INVALID_HANDLE_VALUE) CloseHandle(g_log);
  g_log = INVALID_HANDLE_VALUE;
}

std::string StatusJson() {
  std::lock_guard<std::mutex> lock(g_mu);
  return StatusLocked();
}

std::string SetEnabled(bool on) {
  bool changed = false;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    changed = g_cfg.enabled != on;
    g_cfg.enabled = on;
    g_sup.SetEnabled(on, NowMs());
    if (changed) {
      std::string err;
      if (!SaveConfigLocked(&err)) g_config_error = err;
    }
  }
  if (changed) {
    NotifyEnabled(on);
    Note(on ? "enabled by the user" : "disabled by the user");
  }
  Wake();
  return StatusJson();
}

std::string Restart() {
  {
    std::lock_guard<std::mutex> lock(g_mu);
    g_sup.RequestRestart(NowMs());
  }
  Note("restart requested");
  Wake();
  return StatusJson();
}

std::string Configure(int port, bool regenerateSecret, std::string* err) {
  err->clear();
  if (port < -1 || port > 65535) {
    *err = "port must be 0 (auto) or 1..65535";
    return StatusJson();
  }
  bool restart = false;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    if (port >= 0 && port != g_cfg.port) {
      g_cfg.port = port;
      restart = true;
    }
    if (regenerateSecret) {
      const std::string before = g_secret;
      EnsureSecretLocked(true);
      if (g_secret == before) {
        *err = "a new secret could not be generated";
        return StatusLocked();
      }
      restart = true;
    }
    if (restart) {
      std::string e;
      if (!SaveConfigLocked(&e)) g_config_error = e;
      if (g_cfg.enabled) g_sup.RequestRestart(NowMs());
    }
  }
  if (restart) {
    Note(std::string("configured (port ") + (port < 0 ? "kept" : port == 0 ? "auto" : std::to_string(port)) +
         (regenerateSecret ? ", new secret" : "") + ")");
  }
  Wake();
  return StatusJson();
}

std::string Secret() {
  std::lock_guard<std::mutex> lock(g_mu);
  return g_secret;
}

std::string OpenTelegram() {
  std::string link;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    link = TgLink(DisplayPortLocked(), g_secret);
  }
  if (link.empty()) return "no valid proxy link (port / secret)";
  const HINSTANCE r = ShellExecuteW(nullptr, L"open", Wide(link).c_str(), nullptr, nullptr, SW_SHOWNORMAL);
  const INT_PTR code = reinterpret_cast<INT_PTR>(r);
  if (code <= 32) {
    return code == SE_ERR_NOASSOC ? std::string("no app handles tg:// links (is Telegram Desktop installed?)")
                                  : "ShellExecute failed (" + std::to_string(static_cast<long long>(code)) + ")";
  }
  return std::string();
}

std::vector<std::string> ReadLog(size_t maxLines) {
  if (maxLines == 0) return {};
  if (maxLines > 5000) maxLines = 5000;
  std::string secret;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    secret = g_secret;
  }
  std::string text, older;
  {
    std::lock_guard<std::mutex> lock(g_log_mu);
    ReadWhole(LogPath(), &text);
    if (TailLines(text, maxLines).size() < maxLines) {
      ReadWhole(LogPath() + ".1", &older);
    }
  }
  std::vector<std::string> lines = TailLines(older + "\n" + text, maxLines);
  // redacted again on the way out (a line written before a regenerate)
  for (auto& l : lines) l = Redact(l, secret);
  return lines;
}

void OnQuotaCycle() { Wake(); }

uint32_t SupervisedPid() {
  std::lock_guard<std::mutex> lock(g_mu);
  return static_cast<uint32_t>(g_pid);
}

void OnNetworkChange() {
  {
    std::lock_guard<std::mutex> lock(g_mu);
    g_net_nudge = true;
  }
  Wake();
}

}  // namespace tgproxy
}  // namespace aethone

#endif  // _WIN32
