// winrt_probe.cpp — Smart Data Manager (Windows) stage S0: can an
// UNPACKAGED desktop exe (no package identity, no manifest capability) read
// Windows' own usage numbers through WinRT?
//   * ConnectionProfile.GetNetworkUsageAsync        (per profile)
//   * ConnectionProfile.GetAttributedNetworkUsageAsync (per app)
// TEST TOOL ONLY — the product takes no dependency on these (decision 2).
// Every call reports its HRESULT; nothing is assumed to work.
#include <windows.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Networking.Connectivity.h>

#include <chrono>
#include <cstdio>
#include <string>

#pragma comment(lib, "windowsapp.lib")

using namespace winrt;
using namespace winrt::Windows::Networking::Connectivity;

static std::string U8(const hstring& h) { return to_string(h); }

int main() {
  init_apartment(apartment_type::multi_threaded);
  printf("{\"probe\":\"winrt\"");
  ConnectionProfile p{nullptr};
  try {
    p = NetworkInformation::GetInternetConnectionProfile();
  } catch (const hresult_error& e) {
    printf(",\"profileError\":\"0x%08X\"}\n", static_cast<unsigned>(e.code()));
    return 0;
  }
  if (!p) {
    printf(",\"profile\":null}\n");
    return 0;
  }
  try {
    printf(",\"profileName\":\"%s\",\"wlan\":%s,\"wwan\":%s,\"costType\":%d", U8(p.ProfileName()).c_str(),
           p.IsWlanConnectionProfile() ? "true" : "false", p.IsWwanConnectionProfile() ? "true" : "false",
           static_cast<int>(p.GetConnectionCost().NetworkCostType()));
  } catch (const hresult_error& e) {
    printf(",\"profileInfoError\":\"0x%08X\"", static_cast<unsigned>(e.code()));
  }
  const auto end = winrt::clock::now();
  const auto start = end - std::chrono::hours(24);
  NetworkUsageStates states{};
  states.Roaming = TriStates::DoNotCare;
  states.Shared = TriStates::DoNotCare;
  try {
    auto usage = p.GetNetworkUsageAsync(start, end, DataUsageGranularity::Total, states).get();
    unsigned long long tx = 0, rx = 0;
    for (const auto& u : usage) {
      tx += u.BytesSent();
      rx += u.BytesReceived();
    }
    printf(",\"networkUsage\":{\"ok\":true,\"rows\":%u,\"sent\":%llu,\"received\":%llu}", usage.Size(), tx, rx);
  } catch (const hresult_error& e) {
    printf(",\"networkUsage\":{\"ok\":false,\"hresult\":\"0x%08X\",\"message\":\"%s\"}",
           static_cast<unsigned>(e.code()), U8(e.message()).c_str());
  }
  try {
    auto attr = p.GetAttributedNetworkUsageAsync(start, end, states).get();
    printf(",\"attributedUsage\":{\"ok\":true,\"apps\":%u,\"top\":[", attr.Size());
    unsigned shown = 0;
    for (const auto& a : attr) {
      if (shown >= 10) break;
      printf("%s{\"id\":\"%s\",\"name\":\"%s\",\"sent\":%llu,\"received\":%llu}", shown ? "," : "",
             U8(a.AttributionId()).c_str(), U8(a.AttributionName()).c_str(),
             static_cast<unsigned long long>(a.BytesSent()), static_cast<unsigned long long>(a.BytesReceived()));
      ++shown;
    }
    printf("]}");
  } catch (const hresult_error& e) {
    printf(",\"attributedUsage\":{\"ok\":false,\"hresult\":\"0x%08X\",\"message\":\"%s\"}",
           static_cast<unsigned>(e.code()), U8(e.message()).c_str());
  }
  printf("}\n");
  return 0;
}
