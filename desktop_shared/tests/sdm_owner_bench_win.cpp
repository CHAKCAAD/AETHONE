// SDM S3.6 — Windows-only micro-benchmark + check of the strict owner lookup
// the quota hooks call per new flow while some app is refused
// (flow_owner_windows.cpp FlowOwnerPathStrict). Runs on a Windows runner;
// not a host test. Prints RESULT lines:
//   * an own loopback TCP connection: the owner must be THIS exe (exact);
//   * a port nobody owns: "" (unknown — never refused);
//   * the cost per lookup (cold and warm) — the engine-thread cost of
//     RouteTunFlow / the front with a quota refusing some app.
// Exit code 0 only when both ownership checks hold.
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>

#include <chrono>
#include <cstdio>
#include <string>

#include "../flow_owner_windows.h"

namespace w = aethone::winnet;

static std::string Lower(std::string s) {
  for (char& c : s) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return s;
}

int main() {
  WSADATA wsa;
  if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
    std::printf("RESULT owner-bench BLOCKED wsastartup\n");
    return 2;
  }
  SOCKET ls = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  a.sin_port = 0;
  bind(ls, reinterpret_cast<sockaddr*>(&a), sizeof(a));
  listen(ls, 4);
  int len = sizeof(a);
  getsockname(ls, reinterpret_cast<sockaddr*>(&a), &len);
  const uint16_t serverPort = ntohs(a.sin_port);
  SOCKET cs = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (connect(cs, reinterpret_cast<sockaddr*>(&a), sizeof(a)) != 0) {
    std::printf("RESULT owner-bench BLOCKED connect\n");
    return 2;
  }
  SOCKET as = accept(ls, nullptr, nullptr);
  sockaddr_in c{};
  len = sizeof(c);
  getsockname(cs, reinterpret_cast<sockaddr*>(&c), &len);
  const uint16_t clientPort = ntohs(c.sin_port);
  wchar_t self[MAX_PATH];
  const DWORD n = GetModuleFileNameW(nullptr, self, MAX_PATH);
  char buf[MAX_PATH * 3];
  const int m = WideCharToMultiByte(CP_UTF8, 0, self, static_cast<int>(n), buf, sizeof(buf), nullptr, nullptr);
  const std::string me = Lower(std::string(buf, m > 0 ? static_cast<size_t>(m) : 0));

  const uint8_t loop[4] = {127, 0, 0, 1};
  const auto t0 = std::chrono::steady_clock::now();
  const std::string owner = w::FlowOwnerPathStrict(4, true, loop, clientPort, serverPort);
  const double coldUs =
      std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t0).count();
  const bool exact = Lower(owner) == me;
  std::printf("RESULT owner-exact %s owner=\"%s\" self=\"%s\"\n", exact ? "PASS" : "FAILED", owner.c_str(), me.c_str());
  // a port nobody uses: unknown, never another app
  const std::string none = w::FlowOwnerPathStrict(4, true, loop, 1, 2);
  std::printf("RESULT owner-unknown %s owner=\"%s\"\n", none.empty() ? "PASS" : "FAILED", none.c_str());
  const int runs = 2000;
  const auto t1 = std::chrono::steady_clock::now();
  size_t hits = 0;
  for (int i = 0; i < runs; ++i) hits += w::FlowOwnerPathStrict(4, true, loop, clientPort, serverPort).empty() ? 0 : 1;
  const double warmUs =
      std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t1).count() / runs;
  std::printf("INFO owner-lookup cold_us=%.1f warm_us=%.2f hits=%zu/%d\n", coldUs, warmUs, hits, runs);
  closesocket(as);
  closesocket(cs);
  closesocket(ls);
  WSACleanup();
  return exact && none.empty() ? 0 : 1;
}
