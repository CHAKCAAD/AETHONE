// flow_owner_windows.cpp — see flow_owner_windows.h.
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <tlhelp32.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstring>
#include <map>
#include <mutex>
#include <set>
#include <unordered_map>

#include "flow_owner_windows.h"
#include "owner_match.h"

namespace aethone {
namespace winnet {

namespace {

constexpr int64_t kTableTtlMs = 40;     // re-read a table at most this often
constexpr int64_t kPathTtlMs = 60000;   // image path cache life

std::atomic<int64_t> g_lookups{0};
std::atomic<int64_t> g_hits{0};
std::atomic<int64_t> g_reads{0};

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

std::string Utf8Lower(std::wstring w) {
  if (w.empty()) return "";
  CharLowerBuffW(&w[0], static_cast<DWORD>(w.size()));
  const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                                    nullptr, 0, nullptr, nullptr);
  if (n <= 0) return "";
  std::string out(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), &out[0], n,
                      nullptr, nullptr);
  return out;
}

std::string Utf8(const std::wstring& w) {
  if (w.empty()) return "";
  const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                                    nullptr, 0, nullptr, nullptr);
  if (n <= 0) return "";
  std::string out(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), &out[0], n,
                      nullptr, nullptr);
  return out;
}

// One snapshot of an owner table, keyed for the lookups we make.
struct TcpRow {
  DWORD localAddr;
  uint16_t localPort;   // host order
  uint16_t remotePort;  // host order
  DWORD state;
  DWORD pid;
};
struct UdpRow {
  DWORD localAddr;
  uint16_t localPort;
  DWORD pid;
};

std::mutex g_table_mutex;
std::vector<TcpRow> g_tcp;
std::vector<UdpRow> g_udp;
int64_t g_tcp_at = -1000000;
int64_t g_udp_at = -1000000;

bool ReadTcp(std::vector<TcpRow>* out) {
  ULONG size = 0;
  std::vector<unsigned char> buf;
  for (int attempt = 0; attempt < 4; ++attempt) {
    DWORD rc = GetExtendedTcpTable(buf.empty() ? nullptr : buf.data(), &size, FALSE,
                                   AF_INET, TCP_TABLE_OWNER_PID_ALL, 0);
    if (rc == ERROR_INSUFFICIENT_BUFFER) {
      buf.resize(size + 4096);
      size = static_cast<ULONG>(buf.size());
      continue;
    }
    if (rc != NO_ERROR || buf.empty()) return false;
    const auto* t = reinterpret_cast<const MIB_TCPTABLE_OWNER_PID*>(buf.data());
    out->clear();
    out->reserve(t->dwNumEntries);
    for (DWORD i = 0; i < t->dwNumEntries; ++i) {
      const MIB_TCPROW_OWNER_PID& r = t->table[i];
      out->push_back({r.dwLocalAddr, ntohs(static_cast<u_short>(r.dwLocalPort)),
                      ntohs(static_cast<u_short>(r.dwRemotePort)), r.dwState,
                      r.dwOwningPid});
    }
    g_reads.fetch_add(1);
    return true;
  }
  return false;
}

bool ReadUdp(std::vector<UdpRow>* out) {
  ULONG size = 0;
  std::vector<unsigned char> buf;
  for (int attempt = 0; attempt < 4; ++attempt) {
    DWORD rc = GetExtendedUdpTable(buf.empty() ? nullptr : buf.data(), &size, FALSE,
                                   AF_INET, UDP_TABLE_OWNER_PID, 0);
    if (rc == ERROR_INSUFFICIENT_BUFFER) {
      buf.resize(size + 4096);
      size = static_cast<ULONG>(buf.size());
      continue;
    }
    if (rc != NO_ERROR || buf.empty()) return false;
    const auto* t = reinterpret_cast<const MIB_UDPTABLE_OWNER_PID*>(buf.data());
    out->clear();
    out->reserve(t->dwNumEntries);
    for (DWORD i = 0; i < t->dwNumEntries; ++i) {
      const MIB_UDPROW_OWNER_PID& r = t->table[i];
      out->push_back({r.dwLocalAddr, ntohs(static_cast<u_short>(r.dwLocalPort)),
                      r.dwOwningPid});
    }
    g_reads.fetch_add(1);
    return true;
  }
  return false;
}

DWORD FindTcp(DWORD addr, uint16_t port, uint16_t remotePort) {
  for (const TcpRow& r : g_tcp) {
    if (r.localPort != port || r.state == MIB_TCP_STATE_LISTEN) continue;
    if (r.localAddr != addr) continue;
    if (remotePort != 0 && r.remotePort != remotePort) continue;
    return r.pid;
  }
  return 0;
}

DWORD FindUdp(DWORD addr, uint16_t port) {
  DWORD wildcard = 0;
  for (const UdpRow& r : g_udp) {
    if (r.localPort != port) continue;
    if (r.localAddr == addr) return r.pid;
    if (r.localAddr == 0) wildcard = r.pid;
  }
  return wildcard;
}

DWORD OwnerPid(bool tcp, DWORD addr, uint16_t port, uint16_t remotePort) {
  g_lookups.fetch_add(1);
  std::lock_guard<std::mutex> lock(g_table_mutex);
  const int64_t now = NowMs();
  for (int pass = 0; pass < 2; ++pass) {
    const DWORD pid = tcp ? FindTcp(addr, port, remotePort) : FindUdp(addr, port);
    if (pid != 0) {
      g_hits.fetch_add(1);
      return pid;
    }
    // A miss: the socket is newer than the snapshot. Re-read (rate limited
    // so a flood of unattributable flows cannot spin the table reader).
    int64_t& at = tcp ? g_tcp_at : g_udp_at;
    if (pass == 1 || now - at < kTableTtlMs) break;
    at = now;
    const bool ok = tcp ? ReadTcp(&g_tcp) : ReadUdp(&g_udp);
    if (!ok) break;
  }
  return 0;
}

struct PathEntry {
  std::string path;
  uint64_t created = 0;
  int64_t at = 0;
};
std::mutex g_path_mutex;
std::unordered_map<DWORD, PathEntry> g_paths;

uint64_t CreationTime(HANDLE h) {
  FILETIME c{}, e{}, k{}, u{};
  if (!GetProcessTimes(h, &c, &e, &k, &u)) return 0;
  return (static_cast<uint64_t>(c.dwHighDateTime) << 32) | c.dwLowDateTime;
}

}  // namespace

std::string ProcessPath(uint32_t pid) {
  if (pid == 0) return "";
  if (pid == 4) return "system";
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (h == nullptr) return "";
  const uint64_t created = CreationTime(h);
  const int64_t now = NowMs();
  {
    std::lock_guard<std::mutex> lock(g_path_mutex);
    auto it = g_paths.find(pid);
    if (it != g_paths.end() && it->second.created == created &&
        now - it->second.at < kPathTtlMs) {
      CloseHandle(h);
      return it->second.path;
    }
  }
  std::wstring buf(32768, L'\0');
  DWORD n = static_cast<DWORD>(buf.size());
  std::string path;
  if (QueryFullProcessImageNameW(h, 0, &buf[0], &n)) {
    buf.resize(n);
    path = Utf8Lower(buf);
  }
  CloseHandle(h);
  std::lock_guard<std::mutex> lock(g_path_mutex);
  if (g_paths.size() > 4096) g_paths.clear();
  g_paths[pid] = {path, created, now};
  return path;
}

std::string FlowOwnerPath(bool tcp, const uint8_t localAddr[4], uint16_t localPort,
                          uint16_t remotePort) {
  DWORD addr = 0;
  std::memcpy(&addr, localAddr, 4);  // already network order
  const DWORD pid = OwnerPid(tcp, addr, localPort, remotePort);
  return ProcessPath(pid);
}

std::string LoopbackClientOwnerPath(uint16_t clientPort, uint16_t serverPort) {
  const DWORD loop = htonl(INADDR_LOOPBACK);
  const DWORD pid = OwnerPid(true, loop, clientPort, serverPort);
  if (pid == GetCurrentProcessId()) return "";  // our own probes
  return ProcessPath(pid);
}

// ---- SDM S3.5: the strict owner (quota decisions) --------------------------
// Separate snapshots of the four owner tables as OwnerRow (v4 + v6), read
// only when a quota decision asks (AnyRefuse) — the routing lookup above is
// untouched. UniqueOwner (owner_match.h) answers only an unambiguous PID.
namespace {

struct StrictTable {
  std::vector<OwnerRow> rows;
  // steady clock, microseconds: when the read behind rows BEGAN
  int64_t atUs = INT64_MIN / 2;
};
std::mutex g_strict_mutex;
StrictTable g_strict[4];  // [tcp4, udp4, tcp6, udp6]
std::atomic<int64_t> g_strict_lookups{0};
std::atomic<int64_t> g_strict_hits{0};

bool ReadStrict(bool tcp, int family, std::vector<OwnerRow>* out) {
  const ULONG af = family == 6 ? AF_INET6 : AF_INET;
  ULONG size = 0;
  std::vector<unsigned char> buf;
  for (int attempt = 0; attempt < 4; ++attempt) {
    const DWORD rc = tcp ? GetExtendedTcpTable(buf.empty() ? nullptr : buf.data(), &size, FALSE, af,
                                               TCP_TABLE_OWNER_PID_ALL, 0)
                         : GetExtendedUdpTable(buf.empty() ? nullptr : buf.data(), &size, FALSE, af,
                                               UDP_TABLE_OWNER_PID, 0);
    if (rc == ERROR_INSUFFICIENT_BUFFER) {
      buf.resize(size + 4096);
      size = static_cast<ULONG>(buf.size());
      continue;
    }
    if (rc != NO_ERROR || buf.empty()) return false;
    out->clear();
    auto port = [](DWORD p) { return static_cast<uint16_t>(ntohs(static_cast<u_short>(p))); };
    if (tcp && family == 4) {
      const auto* t = reinterpret_cast<const MIB_TCPTABLE_OWNER_PID*>(buf.data());
      for (DWORD i = 0; i < t->dwNumEntries; ++i) {
        const MIB_TCPROW_OWNER_PID& r = t->table[i];
        OwnerRow o;
        o.family = 4;
        std::memcpy(o.addr, &r.dwLocalAddr, 4);
        o.localPort = port(r.dwLocalPort);
        o.remotePort = port(r.dwRemotePort);
        o.listen = r.dwState == MIB_TCP_STATE_LISTEN;
        o.pid = r.dwOwningPid;
        out->push_back(o);
      }
    } else if (!tcp && family == 4) {
      const auto* t = reinterpret_cast<const MIB_UDPTABLE_OWNER_PID*>(buf.data());
      for (DWORD i = 0; i < t->dwNumEntries; ++i) {
        const MIB_UDPROW_OWNER_PID& r = t->table[i];
        OwnerRow o;
        o.family = 4;
        std::memcpy(o.addr, &r.dwLocalAddr, 4);
        o.localPort = port(r.dwLocalPort);
        o.pid = r.dwOwningPid;
        out->push_back(o);
      }
    } else if (tcp) {
      const auto* t = reinterpret_cast<const MIB_TCP6TABLE_OWNER_PID*>(buf.data());
      for (DWORD i = 0; i < t->dwNumEntries; ++i) {
        const MIB_TCP6ROW_OWNER_PID& r = t->table[i];
        OwnerRow o;
        o.family = 6;
        std::memcpy(o.addr, r.ucLocalAddr, 16);
        o.localPort = port(r.dwLocalPort);
        o.remotePort = port(r.dwRemotePort);
        o.listen = r.dwState == MIB_TCP_STATE_LISTEN;
        o.pid = r.dwOwningPid;
        out->push_back(o);
      }
    } else {
      const auto* t = reinterpret_cast<const MIB_UDP6TABLE_OWNER_PID*>(buf.data());
      for (DWORD i = 0; i < t->dwNumEntries; ++i) {
        const MIB_UDP6ROW_OWNER_PID& r = t->table[i];
        OwnerRow o;
        o.family = 6;
        std::memcpy(o.addr, r.ucLocalAddr, 16);
        o.localPort = port(r.dwLocalPort);
        o.pid = r.dwOwningPid;
        out->push_back(o);
      }
    }
    g_reads.fetch_add(1);
    return true;
  }
  return false;
}

int64_t NowUs() {
  return std::chrono::duration_cast<std::chrono::microseconds>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

// askedAtUs == 0: the cheap pass — a miss re-reads the table only when the
// snapshot is older than kTableTtlMs. askedAtUs != 0 (the time the caller's
// question was asked, its socket already existed): a miss re-reads unless
// the snapshot's read began at or after that moment (StrictRereadOnMiss).
// Concurrent askers coalesce on the mutex: the first one re-reads, the
// others find a snapshot newer than their question.
uint32_t StrictPid(int family, bool tcp, const uint8_t* addr, uint16_t localPort, uint16_t remotePort,
                   bool allowWildcard, int64_t askedAtUs) {
  if (family != 4 && family != 6) return 0;
  g_strict_lookups.fetch_add(1);
  StrictTable& t = g_strict[(tcp ? 0 : 1) + (family == 6 ? 2 : 0)];
  std::lock_guard<std::mutex> lock(g_strict_mutex);
  for (int pass = 0; pass < 2; ++pass) {
    const uint32_t pid = UniqueOwner(t.rows, tcp, family, addr, localPort, remotePort, allowWildcard);
    if (pid != 0) {
      g_strict_hits.fetch_add(1);
      return pid;
    }
    if (pass == 1) break;
    const int64_t readStart = NowUs();
    const bool reread = askedAtUs != 0 ? StrictRereadOnMiss(t.atUs, askedAtUs)
                                       : readStart - t.atUs >= kTableTtlMs * 1000;
    if (!reread) break;
    t.atUs = readStart;
    if (!ReadStrict(tcp, family, &t.rows)) break;
  }
  return 0;
}

uint32_t StrictPidV4OrMapped(int family, bool tcp, const uint8_t* localAddr, uint16_t localPort,
                             uint16_t remotePort, int64_t askedAtUs) {
  uint32_t pid = StrictPid(family, tcp, localAddr, localPort, remotePort, true, askedAtUs);
  if (family == 4 && localAddr != nullptr) {
    // a dual-stack socket lists its IPv4 connection in the v6 table as
    // ::ffff:a.b.c.d — exact mapped rows only; both answers must agree
    uint8_t mapped[16];
    MappedV4(localAddr, mapped);
    pid = CombineOwners(pid, StrictPid(6, tcp, mapped, localPort, remotePort, false, askedAtUs));
  }
  return pid;
}

}  // namespace

std::string FlowOwnerPathStrict(int family, bool tcp, const uint8_t* localAddr, uint16_t localPort,
                                uint16_t remotePort) {
  // SDM S3.9.1: the question is about a socket that exists NOW (the front
  // accepted it, the TUN saw its packet). The cheap pass answers from the
  // cached tables; when it finds no owner, the tables are read again unless
  // a read already began after this moment — a socket opened within
  // kTableTtlMs of the last read was otherwise "unknown" (fail-open) and an
  // app connecting every ~20 ms got about every other request past a quota.
  // A true unknown stays unknown (fail-open), only now from a fresh table.
  const int64_t askedAt = NowUs();
  uint32_t pid = StrictPidV4OrMapped(family, tcp, localAddr, localPort, remotePort, 0);
  if (pid == 0) pid = StrictPidV4OrMapped(family, tcp, localAddr, localPort, remotePort, askedAt);
  if (pid == 0 || pid == GetCurrentProcessId()) return "";
  return ProcessPath(pid);
}

std::string LoopbackClientOwnerPathStrict(uint16_t clientPort, uint16_t serverPort) {
  const uint8_t loop[4] = {127, 0, 0, 1};
  return FlowOwnerPathStrict(4, true, loop, clientPort, serverPort);
}

OwnerStats ReadOwnerStats() {
  return OwnerStats{g_lookups.load(), g_hits.load(), g_reads.load()};
}

// ------------------------------------------------------------ app picker --

namespace {

std::string FileDescription(const std::wstring& path) {
  DWORD handle = 0;
  const DWORD size = GetFileVersionInfoSizeW(path.c_str(), &handle);
  if (size == 0) return "";
  std::vector<unsigned char> data(size);
  if (!GetFileVersionInfoW(path.c_str(), 0, size, data.data())) return "";
  struct Lang {
    WORD lang;
    WORD cp;
  };
  Lang* langs = nullptr;
  UINT len = 0;
  if (!VerQueryValueW(data.data(), L"\\VarFileInfo\\Translation",
                      reinterpret_cast<void**>(&langs), &len) ||
      len < sizeof(Lang)) {
    return "";
  }
  wchar_t key[64];
  swprintf(key, 64, L"\\StringFileInfo\\%04x%04x\\FileDescription", langs[0].lang,
           langs[0].cp);
  wchar_t* value = nullptr;
  UINT vlen = 0;
  if (!VerQueryValueW(data.data(), key, reinterpret_cast<void**>(&value), &vlen) ||
      vlen <= 1 || value == nullptr) {
    return "";
  }
  std::wstring v(value, vlen);
  while (!v.empty() && (v.back() == L'\0' || v.back() == L' ')) v.pop_back();
  return Utf8(v);
}

std::wstring Expand(const std::wstring& in) {
  wchar_t out[MAX_PATH * 2];
  const DWORD n = ExpandEnvironmentStringsW(in.c_str(), out, MAX_PATH * 2);
  return (n > 0 && n <= MAX_PATH * 2) ? std::wstring(out) : in;
}

// "C:\x\y.exe",0  ->  C:\x\y.exe  (DisplayIcon / App Paths shapes)
std::wstring CleanExe(std::wstring v) {
  while (!v.empty() && (v.front() == L' ' || v.front() == L'"')) v.erase(v.begin());
  const size_t comma = v.find(L",");
  if (comma != std::wstring::npos) v.resize(comma);
  while (!v.empty() && (v.back() == L' ' || v.back() == L'"')) v.pop_back();
  std::wstring lower = v;
  CharLowerBuffW(lower.empty() ? nullptr : &lower[0], static_cast<DWORD>(lower.size()));
  if (lower.size() < 5 || lower.compare(lower.size() - 4, 4, L".exe") != 0) return L"";
  return Expand(v);
}

void AddRegistryExes(HKEY root, const wchar_t* path, const wchar_t* valueName,
                     bool subkeyValue, std::set<std::wstring>* out) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(root, path, 0, KEY_READ, &key) != ERROR_SUCCESS) return;
  wchar_t name[256];
  for (DWORD i = 0;; ++i) {
    DWORD nlen = 256;
    if (RegEnumKeyExW(key, i, name, &nlen, nullptr, nullptr, nullptr, nullptr) !=
        ERROR_SUCCESS) {
      break;
    }
    HKEY sub = nullptr;
    if (RegOpenKeyExW(key, name, 0, KEY_READ, &sub) != ERROR_SUCCESS) continue;
    wchar_t data[MAX_PATH * 2];
    DWORD dlen = sizeof(data);
    DWORD type = 0;
    if (RegQueryValueExW(sub, subkeyValue ? valueName : nullptr, nullptr, &type,
                         reinterpret_cast<BYTE*>(data), &dlen) == ERROR_SUCCESS &&
        (type == REG_SZ || type == REG_EXPAND_SZ)) {
      data[(sizeof(data) / sizeof(wchar_t)) - 1] = 0;
      const std::wstring exe = CleanExe(data);
      if (!exe.empty() && GetFileAttributesW(exe.c_str()) != INVALID_FILE_ATTRIBUTES) {
        out->insert(exe);
      }
    }
    RegCloseKey(sub);
  }
  RegCloseKey(key);
}

}  // namespace

std::vector<DesktopApp> ListDesktopApps() {
  std::map<std::string, DesktopApp> byPath;
  std::wstring sysroot = Expand(L"%SystemRoot%\\");
  const std::string sys = Utf8Lower(sysroot);
  auto add = [&](const std::wstring& wpath, bool running) {
    const std::string path = Utf8Lower(wpath);
    if (path.empty()) return;
    auto it = byPath.find(path);
    if (it != byPath.end()) {
      it->second.running = it->second.running || running;
      return;
    }
    DesktopApp a;
    a.path = path;
    a.running = running;
    a.system = !sys.empty() && path.compare(0, sys.size(), sys) == 0;
    a.label = FileDescription(wpath);
    if (a.label.empty()) {
      const size_t slash = wpath.find_last_of(L"\\/");
      a.label = Utf8(slash == std::wstring::npos ? wpath : wpath.substr(slash + 1));
    }
    byPath.emplace(path, std::move(a));
  };
  // 1. running processes (the apps the user is looking at right now)
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32W pe{};
    pe.dwSize = sizeof(pe);
    const DWORD self = GetCurrentProcessId();
    for (BOOL ok = Process32FirstW(snap, &pe); ok; ok = Process32NextW(snap, &pe)) {
      if (pe.th32ProcessID == 0 || pe.th32ProcessID == 4 || pe.th32ProcessID == self) continue;
      HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID);
      if (h == nullptr) continue;
      std::wstring buf(32768, L'\0');
      DWORD n = static_cast<DWORD>(buf.size());
      if (QueryFullProcessImageNameW(h, 0, &buf[0], &n)) {
        buf.resize(n);
        add(buf, true);
      }
      CloseHandle(h);
    }
    CloseHandle(snap);
  }
  // 2. installed apps: App Paths (default value) + uninstall DisplayIcon
  std::set<std::wstring> installed;
  const wchar_t* appPaths = L"Software\\Microsoft\\Windows\\CurrentVersion\\App Paths";
  const wchar_t* uninst = L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall";
  const wchar_t* uninst32 = L"Software\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall";
  for (HKEY root : {HKEY_LOCAL_MACHINE, HKEY_CURRENT_USER}) {
    AddRegistryExes(root, appPaths, nullptr, false, &installed);
    AddRegistryExes(root, uninst, L"DisplayIcon", true, &installed);
  }
  AddRegistryExes(HKEY_LOCAL_MACHINE, uninst32, L"DisplayIcon", true, &installed);
  for (const auto& w : installed) add(w, false);

  std::vector<DesktopApp> out;
  out.reserve(byPath.size());
  for (auto& kv : byPath) out.push_back(std::move(kv.second));
  std::sort(out.begin(), out.end(), [](const DesktopApp& a, const DesktopApp& b) {
    if (a.system != b.system) return !a.system;
    return a.label < b.label;
  });
  return out;
}

// Phase 2 — the Traffic Analytics label of one executable path (its
// FileDescription, else the file name without .exe).
std::string AppLabel(const std::string& path) {
  const int n = MultiByteToWideChar(CP_UTF8, 0, path.c_str(), -1, nullptr, 0);
  std::wstring w(n > 0 ? static_cast<size_t>(n - 1) : 0, L'\0');
  if (n > 1) MultiByteToWideChar(CP_UTF8, 0, path.c_str(), -1, &w[0], n);
  std::string label = FileDescription(w);
  if (!label.empty()) return label;
  std::string base = path.substr(path.find_last_of("\\/") == std::string::npos
                                     ? 0
                                     : path.find_last_of("\\/") + 1);
  if (base.size() > 4 && base.compare(base.size() - 4, 4, ".exe") == 0) {
    base.resize(base.size() - 4);
  }
  return base.empty() ? path : base;
}

}  // namespace winnet
}  // namespace aethone
