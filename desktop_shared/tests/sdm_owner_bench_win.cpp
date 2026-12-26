// SDM S3.6 — Windows-only micro-benchmark + check of the strict owner lookup
// the quota hooks call per new flow while some app is refused
// (flow_owner_windows.cpp FlowOwnerPathStrict). Runs on a Windows runner;
// not a host test. Prints RESULT lines:
//   * a loopback TCP connection owned by ANOTHER process (a child copy of
//     this exe): the owner must be that image path (exact);
//   * the same connection seen from our own accepted socket: "" — the strict
//     lookup never names AETHONE itself (the calling process);
//   * a port nobody owns: "" (unknown — never refused);
//   * the cost per lookup (cold, and warm on real hits) — the engine-thread
//     cost of RouteTunFlow / the front with a quota refusing some app.
// Exit code 0 only when all three ownership checks hold.
//
// The first runner run (51583555991) looked up a connection owned by the bench
// itself; FlowOwnerPathStrict deliberately answers "" for the calling
// process, so that run measured the self-exclusion path (hits=0/2000), not
// an exact owner. The client socket now lives in a child process.
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <string>

#include "../flow_owner_windows.h"

namespace w = aethone::winnet;

static std::string Lower(std::string s) {
  for (char& c : s) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return s;
}

// child: connect to 127.0.0.1:<port>, hold the connection until the parent
// closes it, then exit
static int Child(uint16_t port) {
  SOCKET cs = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  a.sin_port = htons(port);
  if (connect(cs, reinterpret_cast<sockaddr*>(&a), sizeof(a)) != 0) return 3;
  char b[16];
  while (recv(cs, b, sizeof(b), 0) > 0) {
  }
  closesocket(cs);
  return 0;
}

int main(int argc, char** argv) {
  WSADATA wsa;
  if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
    std::printf("RESULT owner-bench BLOCKED wsastartup\n");
    return 2;
  }
  if (argc == 3 && std::string(argv[1]) == "--child") {
    const int rc = Child(static_cast<uint16_t>(std::atoi(argv[2])));
    WSACleanup();
    return rc;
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

  wchar_t self[MAX_PATH];
  const DWORD n = GetModuleFileNameW(nullptr, self, MAX_PATH);
  char buf[MAX_PATH * 3];
  const int m = WideCharToMultiByte(CP_UTF8, 0, self, static_cast<int>(n), buf, sizeof(buf), nullptr, nullptr);
  const std::string me = Lower(std::string(buf, m > 0 ? static_cast<size_t>(m) : 0));

  // the client socket belongs to a child copy of this exe (another PID)
  wchar_t cmd[MAX_PATH + 64];
  swprintf(cmd, MAX_PATH + 64, L"\"%ls\" --child %u", self, static_cast<unsigned>(serverPort));
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  if (!CreateProcessW(nullptr, cmd, nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi)) {
    std::printf("RESULT owner-bench BLOCKED createprocess err=%lu\n", GetLastError());
    return 2;
  }
  sockaddr_in c{};
  len = sizeof(c);
  SOCKET as = accept(ls, reinterpret_cast<sockaddr*>(&c), &len);
  if (as == INVALID_SOCKET) {
    std::printf("RESULT owner-bench BLOCKED accept\n");
    TerminateProcess(pi.hProcess, 1);
    return 2;
  }
  const uint16_t clientPort = ntohs(c.sin_port);
  const uint8_t loop[4] = {127, 0, 0, 1};

  const auto t0 = std::chrono::steady_clock::now();
  const std::string owner = w::FlowOwnerPathStrict(4, true, loop, clientPort, serverPort);
  const double coldUs =
      std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t0).count();
  const bool exact = Lower(owner) == me;
  std::printf("RESULT owner-exact %s owner=\"%s\" expected=\"%s\" child_pid=%lu\n", exact ? "PASS" : "FAILED",
              owner.c_str(), me.c_str(), pi.dwProcessId);
  // our own accepted socket: the strict lookup never names the caller
  const std::string mine = w::FlowOwnerPathStrict(4, true, loop, serverPort, clientPort);
  std::printf("RESULT owner-self-excluded %s owner=\"%s\"\n", mine.empty() ? "PASS" : "FAILED", mine.c_str());
  // a port nobody uses: unknown, never another app
  const std::string none = w::FlowOwnerPathStrict(4, true, loop, 1, 2);
  std::printf("RESULT owner-unknown %s owner=\"%s\"\n", none.empty() ? "PASS" : "FAILED", none.c_str());

  const int runs = 2000;
  const auto t1 = std::chrono::steady_clock::now();
  size_t hits = 0;
  for (int i = 0; i < runs; ++i) hits += w::FlowOwnerPathStrict(4, true, loop, clientPort, serverPort).empty() ? 0 : 1;
  const double warmUs =
      std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t1).count() / runs;
  const auto t2 = std::chrono::steady_clock::now();
  for (int i = 0; i < runs; ++i) (void)w::FlowOwnerPathStrict(4, true, loop, 1, 2);
  const double missUs =
      std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - t2).count() / runs;
  std::printf("INFO owner-lookup cold_us=%.1f warm_hit_us=%.2f hits=%zu/%d miss_us=%.2f\n", coldUs, warmUs, hits,
              runs, missUs);

  closesocket(as);
  closesocket(ls);
  if (WaitForSingleObject(pi.hProcess, 5000) != WAIT_OBJECT_0) TerminateProcess(pi.hProcess, 1);
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  WSACleanup();
  return exact && mine.empty() && none.empty() ? 0 : 1;
}
