// sdm_e2e_tgen.cpp — S3.9.1 traffic generator for the Windows end-to-end
// test (sdm_e2e_win.cpp). TEST ONLY: never shipped. The harness copies this
// one exe into separate folders so each copy is a distinct app (the SDM app
// id is the executable's path): an in-scope app and an out-of-scope app.
//
//   dl <host> <path> <crossBytes> <rateKBps|0> <conns> <stopAfterBytes|0> <burstOnMs|0> <burstOffMs> <out>
//       HTTP GET of <path> over <conns> parallel plain-HTTP connections. It
//       counts its own TCP payload (request + response bytes = what
//       Kernel-Network reports for this process) and writes the precise wall
//       time (GetSystemTimePreciseAsFileTime, epoch ms) of: start, first
//       connection established, the moment its own bytes reached
//       <crossBytes> (the true cap crossing as the app sees it), and end.
//   probe <frontPort> <everyMs> <maxMs> <out>
//       every <everyMs> a NEW connection (own thread) asks the System Proxy
//       front for CONNECT; records each attempt's start and answer. Stops
//       at the first refused answer (+ 300 ms) or after <maxMs>.
//   probe1 <frontPort>
//       one CONNECT through the front: exit 0 = allowed (200), 3 = refused /
//       failed, 2 = could not reach the front.
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#ifdef _MSC_VER
#pragma comment(lib, "ws2_32.lib")
#endif

namespace {

double WallMs() {
  FILETIME ft;
  GetSystemTimePreciseAsFileTime(&ft);
  const unsigned long long t = (static_cast<unsigned long long>(ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
  return static_cast<double>(t - 116444736000000000ULL) / 10000.0;
}

SOCKET Dial(const char* host, const char* port, int rcvBuf = 0) {
  addrinfo hints{};
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  addrinfo* res = nullptr;
  if (getaddrinfo(host, port, &hints, &res) != 0 || res == nullptr) return INVALID_SOCKET;
  SOCKET s = INVALID_SOCKET;
  for (addrinfo* a = res; a != nullptr; a = a->ai_next) {
    s = socket(a->ai_family, a->ai_socktype, a->ai_protocol);
    if (s == INVALID_SOCKET) continue;
    // a paced reader: a small fixed receive buffer (set before connect, so
    // no window auto-tuning) keeps the WIRE paced by the reads — else the
    // kernel receives megabytes ahead of the app and the app's own byte
    // count is no longer the true crossing time
    if (rcvBuf > 0) setsockopt(s, SOL_SOCKET, SO_RCVBUF, reinterpret_cast<const char*>(&rcvBuf), sizeof(rcvBuf));
    if (connect(s, a->ai_addr, static_cast<int>(a->ai_addrlen)) == 0) break;
    closesocket(s);
    s = INVALID_SOCKET;
  }
  freeaddrinfo(res);
  return s;
}

void SetTimeout(SOCKET s, DWORD ms) {
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&ms), sizeof(ms));
  setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, reinterpret_cast<const char*>(&ms), sizeof(ms));
}

// ---- dl ----
std::atomic<long long> g_total{0};
std::atomic<long long> g_body{0};
std::atomic<bool> g_stop{false};
std::mutex g_mu;
double g_cross = 0, g_firstConn = 0;
long long g_crossBytes = 0;

void Account(long long n) {
  const long long t = g_total.fetch_add(n) + n;
  if (g_crossBytes > 0 && t >= g_crossBytes && t - n < g_crossBytes) {
    const double w = WallMs();
    std::lock_guard<std::mutex> l(g_mu);
    if (g_cross == 0) g_cross = w;
  }
}

void DlOne(const char* host, const char* path, double rateBps, long long stopAfter, int onMs, int offMs, bool* ok) {
  SOCKET s = Dial(host, "80", rateBps > 0 || onMs > 0 ? 32768 : 0);
  if (s == INVALID_SOCKET) return;
  {
    const double w = WallMs();
    std::lock_guard<std::mutex> l(g_mu);
    if (g_firstConn == 0) g_firstConn = w;
  }
  SetTimeout(s, 30000);
  const std::string req = std::string("GET ") + path + " HTTP/1.1\r\nHost: " + host +
                          "\r\nUser-Agent: aethone-sdm-e2e\r\nConnection: close\r\n\r\n";
  if (send(s, req.data(), static_cast<int>(req.size()), 0) != static_cast<int>(req.size())) {
    closesocket(s);
    return;
  }
  Account(static_cast<long long>(req.size()));
  std::vector<char> buf(16384);
  const double t0 = WallMs();
  long long mine = 0;
  for (;;) {
    if (g_stop.load()) break;
    if (onMs > 0) {  // burst: on for onMs, then silent for offMs
      const double ph = std::fmod(WallMs() - t0, static_cast<double>(onMs + offMs));
      if (ph >= onMs) {
        Sleep(static_cast<DWORD>(static_cast<double>(onMs + offMs) - ph) + 1);
        continue;
      }
    }
    const int n = recv(s, buf.data(), static_cast<int>(buf.size()), 0);
    if (n <= 0) break;
    mine += n;
    g_body.fetch_add(n);
    Account(n);
    if (stopAfter > 0 && g_total.load() >= stopAfter) {
      g_stop = true;
      break;
    }
    if (rateBps > 0) {  // pace this connection to its share of the rate
      const double due = t0 + static_cast<double>(mine) * 1000.0 / rateBps;
      const double w = WallMs();
      if (due > w) Sleep(static_cast<DWORD>(due - w));
    }
  }
  *ok = mine > 0;
  closesocket(s);
}

int Dl(int argc, char** argv) {
  if (argc < 11) return 64;
  const char* host = argv[2];
  const char* path = argv[3];
  g_crossBytes = _atoi64(argv[4]);
  const double rateKBps = std::atof(argv[5]);
  const int conns = std::max(1, std::atoi(argv[6]));
  const long long stopAfter = _atoi64(argv[7]);
  const int onMs = std::atoi(argv[8]), offMs = std::atoi(argv[9]);
  const double start = WallMs();
  std::vector<std::thread> th;
  std::vector<char> oks(static_cast<size_t>(conns), 0);
  for (int i = 0; i < conns; ++i) {
    th.emplace_back([&, i] {
      bool ok = false;
      DlOne(host, path, rateKBps > 0 ? rateKBps * 1024.0 / conns : 0, stopAfter, onMs, offMs, &ok);
      oks[static_cast<size_t>(i)] = ok ? 1 : 0;
    });
  }
  for (auto& t : th) t.join();
  const double end = WallMs();
  int okc = 0;
  for (char c : oks) okc += c;
  FILE* f = std::fopen(argv[10], "w");
  if (f == nullptr) return 65;
  std::fprintf(f, "ok=%d conns_ok=%d start=%.1f first_conn=%.1f cross=%.1f end=%.1f total=%lld body=%lld pid=%lu\n",
               okc == conns ? 1 : 0, okc, start, g_firstConn, g_cross, end, g_total.load(), g_body.load(),
               GetCurrentProcessId());
  std::fclose(f);
  return okc == conns ? 0 : 1;
}

// ---- probe ----
// 1 allowed, 0 refused / failed, -1 front unreachable
int ConnectOnce(int port) {
  SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) return -1;
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_port = htons(static_cast<u_short>(port));
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (connect(s, reinterpret_cast<sockaddr*>(&a), sizeof(a)) != 0) {
    closesocket(s);
    return -1;
  }
  SetTimeout(s, 8000);
  const char req[] =
      "CONNECT ipv4.download.thinkbroadband.com:80 HTTP/1.1\r\nHost: ipv4.download.thinkbroadband.com:80\r\n\r\n";
  send(s, req, static_cast<int>(sizeof(req) - 1), 0);
  char buf[256] = {};
  const int n = recv(s, buf, sizeof(buf) - 1, 0);
  closesocket(s);
  if (n <= 0) return 0;
  return std::strstr(buf, " 200") != nullptr ? 1 : 0;
}

int Probe(int argc, char** argv) {
  if (argc < 6) return 64;
  const int port = std::atoi(argv[2]);
  const int every = std::max(5, std::atoi(argv[3]));
  const double maxMs = std::atof(argv[4]);
  struct Att {
    double start = 0, done = 0;
    std::atomic<int> r{-2};
  };
  std::vector<Att> atts(4096);
  std::atomic<int> n{0};
  std::vector<std::thread> th;
  const double t0 = WallMs();
  double stopAt = t0 + maxMs;
  while (WallMs() < stopAt && n.load() < 4000) {
    const int i = n.fetch_add(1);
    atts[static_cast<size_t>(i)].start = WallMs();
    th.emplace_back([&, i] {
      const int r = ConnectOnce(port);
      atts[static_cast<size_t>(i)].done = WallMs();
      atts[static_cast<size_t>(i)].r = r;
    });
    Sleep(static_cast<DWORD>(every));
    // stop shortly after the first refused answer
    for (int k = 0; k < n.load(); ++k) {
      if (atts[static_cast<size_t>(k)].r == 0) {
        const double e = WallMs() + 300;
        if (e < stopAt) stopAt = e;
        break;
      }
    }
  }
  for (auto& t : th) t.join();
  double firstRef = 0, firstRefDone = 0, lastAllowedStart = 0;
  int allowed = 0, refused = 0, unreachable = 0;
  for (int k = 0; k < n.load(); ++k) {
    const Att& a = atts[static_cast<size_t>(k)];
    if (a.r == 1) {
      ++allowed;
    } else if (a.r == 0) {
      ++refused;
      if (firstRef == 0 || a.start < firstRef) firstRef = a.start;
      if (firstRefDone == 0 || a.done < firstRefDone) firstRefDone = a.done;
    } else {
      ++unreachable;
    }
  }
  // allowed attempts that STARTED after the first refused one (must be 0
  // while the block holds: a refusal never flips back by itself)
  // Attempts run concurrently and a slow one can be answered long after it
  // started, so start order is not the front's decision order. The sound
  // check: an attempt that STARTED after the first refusal was ANSWERED
  // (allowed_after_refused_answer) must never be allowed.
  int allowedAfter = 0, allowedAfterAnswer = 0;
  for (int k = 0; k < n.load(); ++k) {
    const Att& a = atts[static_cast<size_t>(k)];
    if (firstRef > 0 && a.r == 1 && a.start > firstRef) ++allowedAfter;
    if (firstRefDone > 0 && a.r == 1 && a.start > firstRefDone) ++allowedAfterAnswer;
    if (a.r == 1 && (firstRef == 0 || a.start < firstRef)) lastAllowedStart = std::max(lastAllowedStart, a.start);
  }
  FILE* f = std::fopen(argv[5], "w");
  if (f == nullptr) return 65;
  std::fprintf(f, "attempts=%d allowed=%d refused=%d unreachable=%d first_refused=%.1f last_allowed_start=%.1f "
               "allowed_after_refused=%d first_refused_done=%.1f allowed_after_refused_answer=%d start=%.1f pid=%lu\n",
               n.load(), allowed, refused, unreachable, firstRef, lastAllowedStart, allowedAfter, firstRefDone,
               allowedAfterAnswer, t0,
               GetCurrentProcessId());
  std::fclose(f);
  return 0;
}

}  // namespace

int main(int argc, char** argv) {
  WSADATA w;
  if (WSAStartup(MAKEWORD(2, 2), &w) != 0) return 70;
  int rc = 64;
  if (argc >= 2 && std::strcmp(argv[1], "dl") == 0) rc = Dl(argc, argv);
  if (argc >= 2 && std::strcmp(argv[1], "probe") == 0) rc = Probe(argc, argv);
  if (argc >= 3 && std::strcmp(argv[1], "probe1") == 0) {
    const int r = ConnectOnce(std::atoi(argv[2]));
    rc = r == 1 ? 0 : (r == 0 ? 3 : 2);
  }
  WSACleanup();
  return rc;
}
