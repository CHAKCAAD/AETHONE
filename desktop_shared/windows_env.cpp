// windows_env.cpp — see windows_env.h.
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
#include <iphlpapi.h>
#include <netlistmgr.h>
#include <objbase.h>

#include <cstdio>
#include <mutex>
#include <string>
#include <vector>

#include "env_text.h"
#include "windows_env.h"
#include "net_watch_text.h"

namespace aethone {
namespace winenv {

namespace {

std::string AddrText(const SOCKADDR* sa) {
  char buf[INET6_ADDRSTRLEN] = {};
  if (sa->sa_family == AF_INET) {
    inet_ntop(AF_INET, &reinterpret_cast<const sockaddr_in*>(sa)->sin_addr, buf, sizeof(buf));
  } else if (sa->sa_family == AF_INET6) {
    inet_ntop(AF_INET6, &reinterpret_cast<const sockaddr_in6*>(sa)->sin6_addr, buf, sizeof(buf));
  }
  return buf;
}

std::string Narrow(const wchar_t* w) {
  if (w == nullptr || *w == 0) return "";
  const int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  if (n <= 1) return "";
  std::string out(static_cast<size_t>(n - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w, -1, &out[0], n, nullptr, nullptr);
  return out;
}

bool IsOurTun(const IP_ADAPTER_ADDRESSES* a) {
  // The Wintun adapter zeptun creates (name aethone0, description Wintun…)
  // and any other tunnel: never the "underlying" network.
  const std::wstring desc = a->Description ? a->Description : L"";
  const std::wstring name = a->FriendlyName ? a->FriendlyName : L"";
  return a->IfType == IF_TYPE_PROP_VIRTUAL || a->IfType == IF_TYPE_TUNNEL ||
         desc.find(L"Wintun") != std::wstring::npos || name == L"aethone0";
}

std::mutex g_salt_mutex;

std::string SaltOf(const std::string& filesDir) {
  std::lock_guard<std::mutex> lock(g_salt_mutex);
  const std::string path = filesDir + "\\iape-salt";
  std::string salt;
  if (FILE* f = std::fopen(path.c_str(), "rb")) {
    char buf[128];
    const size_t n = std::fread(buf, 1, sizeof(buf), f);
    std::fclose(f);
    salt.assign(buf, n);
  }
  if (salt.size() >= 32) return salt;
  unsigned char raw[32];
  if (BCryptGenRandom(nullptr, raw, sizeof(raw), BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) {
    return "";
  }
  static const char* hex = "0123456789abcdef";
  salt.clear();
  for (unsigned char c : raw) {
    salt.push_back(hex[c >> 4]);
    salt.push_back(hex[c & 0xF]);
  }
  if (FILE* f = std::fopen(path.c_str(), "wb")) {
    std::fwrite(salt.data(), 1, salt.size(), f);
    std::fclose(f);
  }
  return salt;
}

// Windows' connection cost: anything but UNRESTRICTED is metered.
bool Metered() {
  const HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  bool metered = false;
  INetworkCostManager* mgr = nullptr;
  if (SUCCEEDED(CoCreateInstance(CLSID_NetworkListManager, nullptr, CLSCTX_ALL,
                                 IID_INetworkCostManager, reinterpret_cast<void**>(&mgr))) &&
      mgr != nullptr) {
    DWORD cost = 0;
    if (SUCCEEDED(mgr->GetCost(&cost, nullptr))) {
      metered = (cost & NLM_CONNECTION_COST_UNRESTRICTED) == 0 &&
                cost != NLM_CONNECTION_COST_UNKNOWN;
    }
    mgr->Release();
  }
  if (init == S_OK || init == S_FALSE) CoUninitialize();
  return metered;
}


// The underlying network, read once: present / transport / material /
// IPv4+global-IPv6 presence / a link digest (ifindex + addresses).
struct Underlying {
  bool present = false;
  env::NetMaterial m;
  bool v4 = false, v6 = false;
  std::string link;
};

Underlying ReadUnderlying() {
  Underlying out;
  ULONG size = 32 * 1024;
  std::vector<unsigned char> buf(size);
  ULONG rc = ERROR_BUFFER_OVERFLOW;
  for (int i = 0; i < 3 && rc == ERROR_BUFFER_OVERFLOW; ++i) {
    buf.resize(size);
    rc = GetAdaptersAddresses(AF_UNSPEC,
                              GAA_FLAG_INCLUDE_GATEWAYS | GAA_FLAG_SKIP_ANYCAST |
                                  GAA_FLAG_SKIP_MULTICAST,
                              nullptr, reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buf.data()), &size);
  }
  if (rc != NO_ERROR) return out;
  const IP_ADAPTER_ADDRESSES* best = nullptr;
  for (auto* a = reinterpret_cast<const IP_ADAPTER_ADDRESSES*>(buf.data()); a; a = a->Next) {
    if (a->OperStatus != IfOperStatusUp || a->IfType == IF_TYPE_SOFTWARE_LOOPBACK) continue;
    if (IsOurTun(a) || a->FirstGatewayAddress == nullptr) continue;
    if (best == nullptr || a->Ipv4Metric < best->Ipv4Metric) best = a;
  }
  if (best == nullptr) return out;
  out.present = true;
  out.m.transport = env::TransportOf(best->IfType);
  out.link = std::to_string(best->IfIndex);
  for (auto* u = best->FirstUnicastAddress; u; u = u->Next) {
    const SOCKADDR* sa = u->Address.lpSockaddr;
    if (sa->sa_family == AF_INET) out.v4 = true;
    if (sa->sa_family == AF_INET6) {
      const auto& a6 = reinterpret_cast<const sockaddr_in6*>(sa)->sin6_addr;
      const bool linkLocal = a6.s6_addr[0] == 0xfe && (a6.s6_addr[1] & 0xc0) == 0x80;
      const bool ula = (a6.s6_addr[0] & 0xfe) == 0xfc;
      if (!linkLocal && !ula) out.v6 = true;
      if (linkLocal) continue;  // privacy addresses rotate; not a link change
    }
    out.link += "|" + AddrText(sa);
  }
  for (auto* g = best->FirstGatewayAddress; g; g = g->Next) {
    out.m.gateways.push_back(AddrText(g->Address.lpSockaddr));
  }
  for (auto* d = best->FirstDnsServerAddress; d; d = d->Next) {
    out.m.dns.push_back(AddrText(d->Address.lpSockaddr));
  }
  out.m.suffix = Narrow(best->DnsSuffix);
  return out;
}

// Windows' own Internet check (NCSI) through the Network List Manager.
bool InternetValidated() {
  const HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  bool ok = false;
  INetworkListManager* nlm = nullptr;
  if (SUCCEEDED(CoCreateInstance(CLSID_NetworkListManager, nullptr, CLSCTX_ALL,
                                 IID_INetworkListManager, reinterpret_cast<void**>(&nlm))) &&
      nlm != nullptr) {
    NLM_CONNECTIVITY c = NLM_CONNECTIVITY_DISCONNECTED;
    if (SUCCEEDED(nlm->GetConnectivity(&c))) {
      ok = (c & (NLM_CONNECTIVITY_IPV4_INTERNET | NLM_CONNECTIVITY_IPV6_INTERNET)) != 0;
    }
    nlm->Release();
  }
  if (init == S_OK || init == S_FALSE) CoUninitialize();
  return ok;
}

}  // namespace

std::string NetworkContextJson(const std::string& filesDir) {
  const Underlying u = ReadUnderlying();
  if (!u.present) return "{\"transport\":\"unknown\"}";
  std::string id = "null";
  if (env::Identified(u.m)) {
    const std::string salt = SaltOf(filesDir);
    if (!salt.empty()) id = "\"" + env::OpaqueId(salt, env::BuildMaterial(u.m)) + "\"";
  }
  return std::string("{\"transport\":\"") + u.m.transport + "\",\"id\":" + id +
         ",\"ipv4\":" + (u.v4 ? "true" : "false") + ",\"ipv6\":" + (u.v6 ? "true" : "false") +
         ",\"metered\":" + (Metered() ? "true" : "false") + "}";
}

bool ReadSnapshot(const std::string& filesDir, netwatch::Snapshot* out) {
  const Underlying u = ReadUnderlying();
  *out = netwatch::Snapshot{};
  out->present = u.present;
  if (!u.present) return true;
  out->transport = u.m.transport;
  out->link = u.link;
  if (env::Identified(u.m)) {
    const std::string salt = SaltOf(filesDir);
    if (!salt.empty()) out->identity = env::OpaqueId(salt, env::BuildMaterial(u.m));
  }
  out->validated = InternetValidated();
  return true;
}

std::string PowerStateJson() {
  SYSTEM_POWER_STATUS st{};
  if (!GetSystemPowerStatus(&st)) return "{}";
  // SystemStatusFlag bit 0 = battery saver on (Windows 10+; 0 before).
  const bool saver = (st.SystemStatusFlag & 1) != 0;
  // ACLineStatus 1 = on AC; no battery (BatteryFlag 128) = a desktop on AC.
  const bool charging = st.ACLineStatus == 1 || st.BatteryFlag == 128;
  return std::string("{\"saver\":") + (saver ? "true" : "false") +
         ",\"charging\":" + (charging ? "true" : "false") + "}";
}

int64_t ProcessCpuMs() {
  FILETIME c{}, e{}, k{}, u{};
  if (!GetProcessTimes(GetCurrentProcess(), &c, &e, &k, &u)) return -1;
  const auto ticks = [](const FILETIME& f) {
    return (static_cast<uint64_t>(f.dwHighDateTime) << 32) | f.dwLowDateTime;
  };
  return static_cast<int64_t>((ticks(k) + ticks(u)) / 10000ULL);  // 100 ns -> ms
}

}  // namespace winenv
}  // namespace aethone
