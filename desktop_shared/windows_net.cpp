// windows_net.cpp — see windows_net.h for the contract (r31).
//
// Pure ASCII (the runner compiles without /utf-8) and /W4 /WX clean by
// construction: every size_t -> int narrowing is an explicit cast, no
// exceptions (_HAS_EXCEPTIONS=0), no deprecated Winsock calls.
#include "windows_net.h"
#include "socks_udp.h"
#include "proxy_text.h"
#include "desktop_routing.h"     // Windows parity — the shared routing policy
#include "flow_owner_windows.h"  // Windows parity — who opened the connection

// Winsock before windows.h (otherwise windows.h drags the old winsock.h in).
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <map>
#include <functional>
#include <set>
#include <string>
#include <thread>
#include <vector>

#ifndef IP_UNICAST_IF
#define IP_UNICAST_IF 31
#endif
#ifndef IPV6_UNICAST_IF
#define IPV6_UNICAST_IF 31
#endif

namespace aethone {
namespace winnet {

const char kTunGuidText[] = "{6B9C1A4E-8F2D-4C37-9E61-2D0A5F3B7E88}";

namespace {

// {6B9C1A4E-8F2D-4C37-9E61-2D0A5F3B7E88} — keep in sync with kTunGuidText
// and BuildZeptunToml.
const GUID kTunGuid = {0x6B9C1A4E, 0x8F2D, 0x4C37,
                       {0x9E, 0x61, 0x2D, 0x0A, 0x5F, 0x3B, 0x7E, 0x88}};

void Log(const std::string& line) {
  // stderr is the captured core log (InstallCoreLogCapture).
  fprintf(stderr, "%s\n", line.c_str());
  fflush(stderr);
}

bool EnsureWinsock() {
  static std::once_flag once;
  static bool ok = false;
  std::call_once(once, [] {
    WSADATA data{};
    ok = WSAStartup(MAKEWORD(2, 2), &data) == 0;
  });
  return ok;
}

bool SendAll(SOCKET s, const char* data, int len) {
  int sent = 0;
  while (sent < len) {
    const int n = send(s, data + sent, len - sent, 0);
    if (n <= 0) return false;
    sent += n;
  }
  return true;
}

// Reads exactly `len` bytes (blocking with an overall timeout per call).
bool RecvExact(SOCKET s, char* out, int len, int timeout_ms) {
  int got = 0;
  while (got < len) {
    fd_set rd;
    FD_ZERO(&rd);
    FD_SET(s, &rd);
    timeval tv{timeout_ms / 1000, (timeout_ms % 1000) * 1000};
    if (select(0, &rd, nullptr, nullptr, &tv) <= 0) return false;
    const int n = recv(s, out + got, len - got, 0);
    if (n <= 0) return false;
    got += n;
  }
  return true;
}

// Listens on 127.0.0.1:0 and returns the socket (INVALID_SOCKET on error).
SOCKET ListenLoopback(int* port_out) {
  SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) return INVALID_SOCKET;
  // Exclusive: no other process may hijack the port while it is ours.
  BOOL excl = TRUE;
  setsockopt(s, SOL_SOCKET, SO_EXCLUSIVEADDRUSE,
             reinterpret_cast<const char*>(&excl), sizeof(excl));
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_port = 0;
  inet_pton(AF_INET, "127.0.0.1", &a.sin_addr);
  if (bind(s, reinterpret_cast<sockaddr*>(&a), sizeof(a)) != 0 ||
      listen(s, SOMAXCONN) != 0) {
    closesocket(s);
    return INVALID_SOCKET;
  }
  int alen = sizeof(a);
  if (getsockname(s, reinterpret_cast<sockaddr*>(&a), &alen) != 0) {
    closesocket(s);
    return INVALID_SOCKET;
  }
  *port_out = ntohs(a.sin_port);
  return s;
}

// ------------------------------------------------------- physical route --

// The interface of the best DEFAULT route (prefix length 0) that is not the
// TUN — zeptun installs 0/1 + 128/1 on the TUN and never a /0, so a /0 row
// is always a physical (or another, pre-existing) uplink. Lowest route
// metric + interface metric wins, exactly the order Windows itself uses.
NET_IFINDEX BestPhysicalIndex(ADDRESS_FAMILY family) {
  PMIB_IPFORWARD_TABLE2 table = nullptr;
  if (GetIpForwardTable2(family, &table) != NO_ERROR || table == nullptr) {
    return 0;
  }
  NET_LUID tun{};
  const bool have_tun = ConvertInterfaceGuidToLuid(&kTunGuid, &tun) == NO_ERROR;
  NET_IFINDEX best = 0;
  ULONG best_metric = 0xFFFFFFFFu;
  for (ULONG i = 0; i < table->NumEntries; ++i) {
    const MIB_IPFORWARD_ROW2& row = table->Table[i];
    if (row.DestinationPrefix.PrefixLength != 0) continue;
    if (have_tun && row.InterfaceLuid.Value == tun.Value) continue;
    MIB_IPINTERFACE_ROW ifr;
    InitializeIpInterfaceEntry(&ifr);
    ifr.Family = family;
    ifr.InterfaceLuid = row.InterfaceLuid;
    if (GetIpInterfaceEntry(&ifr) != NO_ERROR) continue;
    if (!ifr.Connected) continue;
    const ULONG metric = row.Metric + ifr.Metric;
    if (metric < best_metric) {
      best_metric = metric;
      best = row.InterfaceIndex;
    }
  }
  FreeMibTable(table);
  return best;
}

bool PinToInterface(SOCKET s, int family, NET_IFINDEX index) {
  if (family == AF_INET) {
    // IPv4 takes the index in NETWORK byte order (documented quirk).
    const DWORD v = htonl(index);
    return setsockopt(s, IPPROTO_IP, IP_UNICAST_IF,
                      reinterpret_cast<const char*>(&v), sizeof(v)) == 0;
  }
  const DWORD v = index;
  return setsockopt(s, IPPROTO_IPV6, IPV6_UNICAST_IF,
                    reinterpret_cast<const char*>(&v), sizeof(v)) == 0;
}

// ------------------------------------------------------- physical DNS ----

bool IsBadAnswer(const in_addr& a) {
  const unsigned char* b = reinterpret_cast<const unsigned char*>(&a);
  if (b[0] == 0) return true;                                // 0.0.0.0/8
  if (b[0] == 127) return true;                              // loopback
  if (b[0] == 198 && (b[1] & 0xFE) == 18) return true;       // fake-ip 198.18/15
  if (b[0] == 10 && b[1] == 10 && b[2] == 34) return true;   // the known
                                                             // poisoning sink
  return false;
}

std::vector<in_addr> DnsServersOf(NET_IFINDEX index) {
  std::vector<in_addr> out;
  ULONG size = 16 * 1024;
  std::vector<unsigned char> buf(size);
  ULONG rc = ERROR_BUFFER_OVERFLOW;
  for (int attempt = 0; attempt < 3 && rc == ERROR_BUFFER_OVERFLOW; ++attempt) {
    buf.resize(size);
    rc = GetAdaptersAddresses(
        AF_UNSPEC,
        GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
            GAA_FLAG_SKIP_FRIENDLY_NAME,
        nullptr, reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buf.data()), &size);
  }
  if (rc != NO_ERROR) return out;
  for (auto* a = reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buf.data());
       a != nullptr; a = a->Next) {
    if (a->IfIndex != index) continue;
    for (auto* d = a->FirstDnsServerAddress; d != nullptr; d = d->Next) {
      const sockaddr* sa = d->Address.lpSockaddr;
      if (sa != nullptr && sa->sa_family == AF_INET) {
        out.push_back(reinterpret_cast<const sockaddr_in*>(sa)->sin_addr);
      }
    }
  }
  return out;
}

// Skips one (possibly compressed) DNS name; returns the offset after it or
// -1 on a malformed packet.
int SkipName(const unsigned char* p, int len, int off) {
  for (int guard = 0; guard < 128; ++guard) {
    if (off >= len) return -1;
    const unsigned char c = p[off];
    if (c == 0) return off + 1;
    if ((c & 0xC0) == 0xC0) return off + 2 <= len ? off + 2 : -1;
    off += 1 + c;
  }
  return -1;
}

bool QueryA(const std::string& name, const in_addr& server, NET_IFINDEX index,
            std::vector<in_addr>* out) {
  if (name.empty() || name.size() > 253) return false;
  std::vector<unsigned char> q;
  const unsigned short id =
      static_cast<unsigned short>(GetTickCount64() ^ (GetCurrentThreadId() << 3));
  const unsigned char header[12] = {
      static_cast<unsigned char>(id >> 8), static_cast<unsigned char>(id & 0xFF),
      0x01, 0x00,  // RD
      0x00, 0x01,  // QDCOUNT 1
      0, 0, 0, 0, 0, 0};
  q.insert(q.end(), header, header + 12);
  size_t start = 0;
  while (start <= name.size()) {
    size_t dot = name.find('.', start);
    if (dot == std::string::npos) dot = name.size();
    const size_t label = dot - start;
    if (label == 0) {
      if (dot == name.size()) break;  // trailing dot
      return false;
    }
    if (label > 63) return false;
    q.push_back(static_cast<unsigned char>(label));
    q.insert(q.end(), name.begin() + static_cast<std::ptrdiff_t>(start),
             name.begin() + static_cast<std::ptrdiff_t>(dot));
    start = dot + 1;
  }
  const unsigned char tail[5] = {0, 0x00, 0x01, 0x00, 0x01};  // root, A, IN
  q.insert(q.end(), tail, tail + 5);

  SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  if (s == INVALID_SOCKET) return false;
  PinToInterface(s, AF_INET, index);
  sockaddr_in to{};
  to.sin_family = AF_INET;
  to.sin_port = htons(53);
  to.sin_addr = server;
  bool ok = false;
  if (sendto(s, reinterpret_cast<const char*>(q.data()),
             static_cast<int>(q.size()), 0,
             reinterpret_cast<const sockaddr*>(&to), sizeof(to)) > 0) {
    unsigned char resp[1500];
    for (int tries = 0; tries < 4 && !ok; ++tries) {
      fd_set rd;
      FD_ZERO(&rd);
      FD_SET(s, &rd);
      timeval tv{2, 500000};
      if (select(0, &rd, nullptr, nullptr, &tv) <= 0) break;
      const int n = recv(s, reinterpret_cast<char*>(resp), sizeof(resp), 0);
      if (n < 12) continue;
      if (resp[0] != header[0] || resp[1] != header[1]) continue;  // not ours
      if ((resp[3] & 0x0F) != 0) break;                             // rcode
      const int qd = (resp[4] << 8) | resp[5];
      const int an = (resp[6] << 8) | resp[7];
      int off = 12;
      for (int i = 0; i < qd && off >= 0; ++i) {
        off = SkipName(resp, n, off);
        if (off >= 0) off += 4;
      }
      for (int i = 0; i < an && off >= 0 && off < n; ++i) {
        off = SkipName(resp, n, off);
        if (off < 0 || off + 10 > n) break;
        const int type = (resp[off] << 8) | resp[off + 1];
        const int rdlen = (resp[off + 8] << 8) | resp[off + 9];
        off += 10;
        if (off + rdlen > n) break;
        if (type == 1 && rdlen == 4) {
          in_addr a{};
          memcpy(&a, resp + off, 4);
          if (!IsBadAnswer(a)) out->push_back(a);
        }
        off += rdlen;
      }
      ok = !out->empty();
      if (!ok) break;  // an answer without a usable A — try the next server
    }
  }
  closesocket(s);
  return ok;
}

bool ResolvePhysical(const std::string& name, NET_IFINDEX index,
                     std::vector<in_addr>* out) {
  std::vector<in_addr> servers = DnsServersOf(index);
  for (const char* fallback : {"1.1.1.1", "8.8.8.8", "9.9.9.9"}) {
    in_addr a{};
    inet_pton(AF_INET, fallback, &a);
    servers.push_back(a);
  }
  for (const in_addr& server : servers) {
    out->clear();
    if (QueryA(name, server, index, out)) return true;
  }
  return false;
}

// -------------------------------------------------------- PAC server -----

std::mutex g_pac_mutex;
SOCKET g_pac_listen = INVALID_SOCKET;
int g_pac_port = 0;
std::atomic<int> g_pac_front_port{0};
std::mutex g_pac_rules_mutex;
std::vector<std::string> g_pac_direct;  // r32 — the [direct] suffixes

int PacServerPortForGuard() {
  std::lock_guard<std::mutex> lock(g_pac_mutex);
  return g_pac_port;
}

void PacServe(SOCKET listener) {
  for (;;) {
    SOCKET c = accept(listener, nullptr, nullptr);
    if (c == INVALID_SOCKET) return;  // closed by PacServerStop
    // Drain the request head (bounded); the answer is the same for any path.
    char buf[2048];
    int got = 0;
    for (int i = 0; i < 16 && got < static_cast<int>(sizeof(buf)) - 1; ++i) {
      fd_set rd;
      FD_ZERO(&rd);
      FD_SET(c, &rd);
      timeval tv{2, 0};
      if (select(0, &rd, nullptr, nullptr, &tv) <= 0) break;
      const int n = recv(c, buf + got, static_cast<int>(sizeof(buf)) - 1 - got, 0);
      if (n <= 0) break;
      got += n;
      buf[got] = 0;
      if (strstr(buf, "\r\n\r\n") != nullptr) break;
    }
    std::vector<std::string> direct;
    {
      std::lock_guard<std::mutex> rules(g_pac_rules_mutex);
      direct = g_pac_direct;
    }
    const std::string body =
        aethone::BuildPacScript(g_pac_front_port.load(), direct);
    const std::string head =
        "HTTP/1.1 200 OK\r\n"
        "Content-Type: application/x-ns-proxy-autoconfig\r\n"
        "Cache-Control: no-store\r\n"
        "Connection: close\r\n"
        "Content-Length: " + std::to_string(body.size()) + "\r\n\r\n";
    const std::string all = head + body;
    SendAll(c, all.data(), static_cast<int>(all.size()));
    shutdown(c, SD_SEND);
    closesocket(c);
  }
}

// -------------------------------------------------------- relay ----------

std::mutex g_relay_mutex;
SOCKET g_relay_listen = INVALID_SOCKET;
int g_relay_port = 0;
std::set<SOCKET> g_relay_live;  // every open client/upstream socket

void TrackSocket(SOCKET s) {
  std::lock_guard<std::mutex> lock(g_relay_mutex);
  g_relay_live.insert(s);
}

// Closes `s` unless BypassRelayStop already did (a closed handle value can
// be reused by the OS — closing it twice could hit an unrelated socket).
void CloseTracked(SOCKET s) {
  bool mine = false;
  {
    std::lock_guard<std::mutex> lock(g_relay_mutex);
    mine = g_relay_live.erase(s) > 0;
  }
  if (mine) closesocket(s);
}

// Connects with a timeout to `to`, pinned to the physical uplink.
SOCKET DialPinned(const sockaddr* to, int tolen, std::string* why) {
  const int family = to->sa_family;
  const NET_IFINDEX index =
      BestPhysicalIndex(static_cast<ADDRESS_FAMILY>(family));
  if (index == 0) {
    *why = "no physical default route for this address family";
    return INVALID_SOCKET;
  }
  SOCKET s = socket(family, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) {
    *why = "socket() failed";
    return INVALID_SOCKET;
  }
  if (!PinToInterface(s, family, index)) {
    *why = "IP_UNICAST_IF refused (" + std::to_string(WSAGetLastError()) + ")";
    closesocket(s);
    return INVALID_SOCKET;
  }
  u_long nb = 1;
  ioctlsocket(s, static_cast<long>(FIONBIO), &nb);
  int rc = connect(s, to, tolen);
  if (rc != 0 && WSAGetLastError() == WSAEWOULDBLOCK) {
    fd_set wr, ex;
    FD_ZERO(&wr);
    FD_ZERO(&ex);
    FD_SET(s, &wr);
    FD_SET(s, &ex);
    timeval tv{12, 0};
    rc = select(0, nullptr, &wr, &ex, &tv);
    if (rc > 0 && FD_ISSET(s, &wr)) {
      rc = 0;
    } else {
      rc = -1;
    }
  }
  if (rc != 0) {
    *why = "connect failed or timed out";
    closesocket(s);
    return INVALID_SOCKET;
  }
  nb = 0;
  ioctlsocket(s, static_cast<long>(FIONBIO), &nb);
  BOOL nodelay = TRUE;
  setsockopt(s, IPPROTO_TCP, TCP_NODELAY,
             reinterpret_cast<const char*>(&nodelay), sizeof(nodelay));
  return s;
}

void Pump(SOCKET a, SOCKET b) {
  std::vector<char> buf(64 * 1024);
  for (;;) {
    fd_set rd;
    FD_ZERO(&rd);
    FD_SET(a, &rd);
    FD_SET(b, &rd);
    timeval tv{300, 0};  // idle ceiling: 5 minutes without a byte
    const int ready = select(0, &rd, nullptr, nullptr, &tv);
    if (ready <= 0) return;
    for (int side = 0; side < 2; ++side) {
      SOCKET from = side == 0 ? a : b;
      SOCKET to = side == 0 ? b : a;
      if (!FD_ISSET(from, &rd)) continue;
      const int n = recv(from, buf.data(), static_cast<int>(buf.size()), 0);
      if (n <= 0) return;
      if (!SendAll(to, buf.data(), n)) return;
    }
  }
}

// One SOCKS5 client: no-auth greeting, CONNECT only (the cores' upstream
// dials are TCP: arti's channel proxy and psiphon's UpstreamProxyURL).
// Phase 2 — SOCKS5 UDP ASSOCIATE for the bypass relay: the datagrams of a
// flow the routing engine sent DIRECT leave through a UDP socket pinned to
// the physical uplink (IP_UNICAST_IF), names resolved over the physical
// adapter's DNS. Only loopback clients are served, the association is
// locked to the first client endpoint, and it lives exactly as long as its
// TCP control connection (RFC 1928 §7) or 120 s without a datagram.
// IPv4 only (the TUN is IPv4; v6 is blocked by the strict WFP filters).
void RelayUdpAssociate(SOCKET c, const std::function<void(unsigned char, const sockaddr_in*)>& reply) {
  const NET_IFINDEX idx = BestPhysicalIndex(AF_INET);
  SOCKET local = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  SOCKET out = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  auto done = [&]() {
    if (local != INVALID_SOCKET) CloseTracked(local);
    if (out != INVALID_SOCKET) CloseTracked(out);
  };
  if (local != INVALID_SOCKET) TrackSocket(local);
  if (out != INVALID_SOCKET) TrackSocket(out);
  sockaddr_in bound{};
  bound.sin_family = AF_INET;
  bound.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  int blen = sizeof(bound);
  if (idx == 0 || local == INVALID_SOCKET || out == INVALID_SOCKET ||
      bind(local, reinterpret_cast<sockaddr*>(&bound), sizeof(bound)) != 0 ||
      getsockname(local, reinterpret_cast<sockaddr*>(&bound), &blen) != 0 ||
      !PinToInterface(out, AF_INET, idx)) {
    reply(0x01, nullptr);
    done();
    return;
  }
  sockaddr_in any{};
  any.sin_family = AF_INET;
  bind(out, reinterpret_cast<sockaddr*>(&any), sizeof(any));
  reply(0x00, &bound);
  sockaddr_in client{};
  bool locked = false;
  std::map<std::string, in_addr> names;  // per-association resolve cache
  std::vector<char> buf(64 * 1024 + 300);
  for (;;) {
    fd_set rd;
    FD_ZERO(&rd);
    FD_SET(c, &rd);
    FD_SET(local, &rd);
    FD_SET(out, &rd);
    timeval tv{120, 0};
    if (select(0, &rd, nullptr, nullptr, &tv) <= 0) break;
    if (FD_ISSET(c, &rd)) {
      char x;
      if (recv(c, &x, 1, 0) <= 0) break;  // control closed = association over
    }
    if (FD_ISSET(local, &rd)) {
      sockaddr_in from{};
      int flen = sizeof(from);
      const int n = recvfrom(local, buf.data(), static_cast<int>(buf.size()), 0,
                             reinterpret_cast<sockaddr*>(&from), &flen);
      if (n > 0 && from.sin_addr.s_addr == htonl(INADDR_LOOPBACK) &&
          (!locked || (from.sin_port == client.sin_port))) {
        if (!locked) {
          client = from;
          locked = true;
        }
        const auto g = socksudp::Parse(reinterpret_cast<const uint8_t*>(buf.data()),
                                       static_cast<size_t>(n));
        sockaddr_in to{};
        to.sin_family = AF_INET;
        bool have = false;
        if (g.ok && g.atyp == 1) {
          std::memcpy(&to.sin_addr, g.v4, 4);
          have = true;
        } else if (g.ok && g.atyp == 3) {
          auto it = names.find(g.name);
          if (it != names.end()) {
            to.sin_addr = it->second;
            have = true;
          } else {
            std::vector<in_addr> addrs;
            in_addr lit{};
            if (inet_pton(AF_INET, g.name.c_str(), &lit) == 1) {
              addrs.push_back(lit);
            } else {
              ResolvePhysical(g.name, idx, &addrs);
            }
            if (!addrs.empty() && names.size() < 256) {
              names[g.name] = addrs.front();
            }
            if (!addrs.empty()) {
              to.sin_addr = addrs.front();
              have = true;
            }
          }
        }
        if (have) {
          to.sin_port = htons(g.port);
          sendto(out, buf.data() + g.payload, n - static_cast<int>(g.payload), 0,
                 reinterpret_cast<sockaddr*>(&to), sizeof(to));
        }
      }
    }
    if (FD_ISSET(out, &rd) && locked) {
      sockaddr_in from{};
      int flen = sizeof(from);
      const int n = recvfrom(out, buf.data() + 10, static_cast<int>(buf.size()) - 10, 0,
                             reinterpret_cast<sockaddr*>(&from), &flen);
      if (n > 0 && from.sin_family == AF_INET) {
        uint8_t a[4];
        std::memcpy(a, &from.sin_addr, 4);
        const std::string h = socksudp::HeaderV4(a, ntohs(from.sin_port));
        std::memcpy(buf.data(), h.data(), 10);
        sendto(local, buf.data(), n + 10, 0, reinterpret_cast<sockaddr*>(&client),
               sizeof(client));
      }
    }
  }
  done();
}

void RelayClient(SOCKET c) {
  unsigned char hdr[2];
  SOCKET up = INVALID_SOCKET;
  do {
    if (!RecvExact(c, reinterpret_cast<char*>(hdr), 2, 10000) || hdr[0] != 5) break;
    unsigned char methods[255];
    if (hdr[1] == 0 ||
        !RecvExact(c, reinterpret_cast<char*>(methods), hdr[1], 10000)) {
      break;
    }
    bool no_auth = false;
    for (int i = 0; i < hdr[1]; ++i) no_auth = no_auth || methods[i] == 0;
    const char pick[2] = {5, static_cast<char>(no_auth ? 0x00 : 0xFF)};
    if (!SendAll(c, pick, 2) || !no_auth) break;
    unsigned char req[4];
    if (!RecvExact(c, reinterpret_cast<char*>(req), 4, 10000) || req[0] != 5) break;
    auto reply = [&](unsigned char code) {
      const char r[10] = {5, static_cast<char>(code), 0, 1, 0, 0, 0, 0, 0, 0};
      SendAll(c, r, 10);
    };
    if (req[1] == 3) {  // Phase 2: UDP ASSOCIATE
      // DST.ADDR / DST.PORT of the request: the client's hint, skipped.
      size_t skip = req[3] == 1 ? 6 : (req[3] == 4 ? 18 : 0);
      if (req[3] == 3) {
        unsigned char nlen = 0;
        if (!RecvExact(c, reinterpret_cast<char*>(&nlen), 1, 10000)) break;
        skip = static_cast<size_t>(nlen) + 2;
      }
      char junk[300];
      if (skip == 0 || !RecvExact(c, junk, static_cast<int>(skip), 10000)) break;
      RelayUdpAssociate(c, [&](unsigned char code, const sockaddr_in* at) {
        char r[10] = {5, static_cast<char>(code), 0, 1, 0, 0, 0, 0, 0, 0};
        if (at != nullptr) {
          std::memcpy(r + 4, &at->sin_addr, 4);
          std::memcpy(r + 8, &at->sin_port, 2);
        }
        SendAll(c, r, 10);
      });
      break;
    }
    if (req[1] != 1) {  // CONNECT or UDP ASSOCIATE only
      reply(0x07);
      break;
    }
    sockaddr_storage target{};
    int tlen = 0;
    std::string host;
    unsigned char port_raw[2];
    if (req[3] == 1) {
      auto* v4 = reinterpret_cast<sockaddr_in*>(&target);
      v4->sin_family = AF_INET;
      if (!RecvExact(c, reinterpret_cast<char*>(&v4->sin_addr), 4, 10000)) break;
      tlen = sizeof(sockaddr_in);
    } else if (req[3] == 4) {
      auto* v6 = reinterpret_cast<sockaddr_in6*>(&target);
      v6->sin6_family = AF_INET6;
      if (!RecvExact(c, reinterpret_cast<char*>(&v6->sin6_addr), 16, 10000)) break;
      tlen = sizeof(sockaddr_in6);
    } else if (req[3] == 3) {
      unsigned char nlen = 0;
      if (!RecvExact(c, reinterpret_cast<char*>(&nlen), 1, 10000) || nlen == 0) break;
      char name[256];
      if (!RecvExact(c, name, nlen, 10000)) break;
      host.assign(name, nlen);
    } else {
      reply(0x08);
      break;
    }
    if (!RecvExact(c, reinterpret_cast<char*>(port_raw), 2, 10000)) break;
    const u_short port_n =
        static_cast<u_short>((port_raw[0] << 8) | port_raw[1]);
    std::string why;
    if (!host.empty()) {
      // A literal in name form first (some clients always send names).
      in_addr lit{};
      std::vector<in_addr> addrs;
      if (inet_pton(AF_INET, host.c_str(), &lit) == 1) {
        addrs.push_back(lit);
      } else {
        const NET_IFINDEX idx = BestPhysicalIndex(AF_INET);
        if (idx == 0 || !ResolvePhysical(host, idx, &addrs)) {
          Log("bypass-relay: cannot resolve " + host +
              " over the physical interface");
          reply(0x04);
          break;
        }
      }
      for (const in_addr& a : addrs) {
        sockaddr_in to{};
        to.sin_family = AF_INET;
        to.sin_addr = a;
        to.sin_port = htons(port_n);
        up = DialPinned(reinterpret_cast<sockaddr*>(&to), sizeof(to), &why);
        if (up != INVALID_SOCKET) break;
      }
    } else {
      if (target.ss_family == AF_INET) {
        reinterpret_cast<sockaddr_in*>(&target)->sin_port = htons(port_n);
      } else {
        reinterpret_cast<sockaddr_in6*>(&target)->sin6_port = htons(port_n);
      }
      up = DialPinned(reinterpret_cast<sockaddr*>(&target), tlen, &why);
    }
    if (up == INVALID_SOCKET) {
      reply(0x05);
      break;
    }
    TrackSocket(up);
    reply(0x00);
    Pump(c, up);
  } while (false);
  if (up != INVALID_SOCKET) CloseTracked(up);
  CloseTracked(c);
}

// Kill Switch (option D): while the guard is armed the relay is the one
// path out of the machine that is not the tunnel (aethone.exe is permitted
// by the guard). It must then serve ONLY this process (zeptun's in-process
// dial for direct flows): any other local program could otherwise use the
// loopback SOCKS port to leave the physical NIC around the kill switch.
std::atomic<bool> g_relay_own_only{false};

bool RelayClientIsOwnProcess(SOCKET c) {
  sockaddr_in peer{};
  int len = sizeof(peer);
  if (getpeername(c, reinterpret_cast<sockaddr*>(&peer), &len) != 0) return false;
  const std::string owner = LoopbackClientOwnerPath(ntohs(peer.sin_port),
                                                    static_cast<uint16_t>(g_relay_port));
  if (owner.empty()) return false;  // unknown owner: refused (fail closed)
  wchar_t self[MAX_PATH];
  const DWORD n = GetModuleFileNameW(nullptr, self, MAX_PATH);
  std::string me;
  for (DWORD i = 0; i < n; ++i) {
    const wchar_t ch = self[i];
    me += static_cast<char>(ch < 0x80 ? towlower(ch) : '?');
  }
  // LoopbackClientOwnerPath answers the lower-cased image path.
  return owner.size() == me.size() &&
         std::equal(owner.begin(), owner.end(), me.begin(), [](char a, char b) {
           return b == '?' || a == b;
         });
}

void RelayServe(SOCKET listener) {
  for (;;) {
    SOCKET c = accept(listener, nullptr, nullptr);
    if (c == INVALID_SOCKET) return;  // closed by BypassRelayStop
    if (g_relay_own_only.load() && !RelayClientIsOwnProcess(c)) {
      closesocket(c);
      continue;
    }
    TrackSocket(c);
    std::thread(RelayClient, c).detach();
  }
}


// ------------------------------------------------- system-proxy front ----
//
// r32 — the ONE endpoint the OS proxy settings point at (see windows_net.h
// "4. THE SYSTEM-PROXY FRONT"). It speaks HTTP (CONNECT and absolute-form
// requests) AND SOCKS5 on the same port, sniffed from the first byte, and
// forwards every request to the core's SOCKS5 listener with the target as
// the client gave it (a NAME stays a name: remote resolution, no local DNS).
// It also counts the bytes it carries, so the home screen's DOWN/UP see the
// proxied apps (browsers, Telegram) that never touch the TUN.

std::mutex g_front_mutex;
SOCKET g_front_listen = INVALID_SOCKET;
int g_front_port = 0;
std::atomic<int> g_front_upstream{0};
std::atomic<long long> g_front_up{0};
std::atomic<long long> g_front_down{0};
std::set<SOCKET> g_front_live;

void FrontTrack(SOCKET s) {
  std::lock_guard<std::mutex> lock(g_front_mutex);
  g_front_live.insert(s);
}

void FrontClose(SOCKET s) {
  bool mine = false;
  {
    std::lock_guard<std::mutex> lock(g_front_mutex);
    mine = g_front_live.erase(s) > 0;
  }
  if (mine) closesocket(s);
}

// SOCKS5 CONNECT through the core's listener. `host` is a name or an IP
// literal (v4 or v6, brackets stripped). Returns the connected socket or
// INVALID_SOCKET.
SOCKET DialCore(const std::string& host, int port, int upstreamPort = 0) {
  const int core = upstreamPort > 0 ? upstreamPort : g_front_upstream.load();
  if (core <= 0 || host.empty() || host.size() > 255 || port <= 0 ||
      port > 65535) {
    return INVALID_SOCKET;
  }
  SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) return INVALID_SOCKET;
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_port = htons(static_cast<u_short>(core));
  inet_pton(AF_INET, "127.0.0.1", &a.sin_addr);
  if (connect(s, reinterpret_cast<sockaddr*>(&a), sizeof(a)) != 0) {
    closesocket(s);
    return INVALID_SOCKET;
  }
  BOOL nodelay = TRUE;
  setsockopt(s, IPPROTO_TCP, TCP_NODELAY,
             reinterpret_cast<const char*>(&nodelay), sizeof(nodelay));
  const char greet[3] = {5, 1, 0};
  char pick[2];
  if (!SendAll(s, greet, 3) || !RecvExact(s, pick, 2, 15000) || pick[0] != 5 ||
      pick[1] != 0) {
    closesocket(s);
    return INVALID_SOCKET;
  }
  std::string req;
  req.push_back(5);
  req.push_back(1);
  req.push_back(0);
  in_addr v4{};
  in6_addr v6{};
  if (inet_pton(AF_INET, host.c_str(), &v4) == 1) {
    req.push_back(1);
    req.append(reinterpret_cast<const char*>(&v4), 4);
  } else if (inet_pton(AF_INET6, host.c_str(), &v6) == 1) {
    req.push_back(4);
    req.append(reinterpret_cast<const char*>(&v6), 16);
  } else {
    req.push_back(3);
    req.push_back(static_cast<char>(host.size()));
    req += host;
  }
  req.push_back(static_cast<char>((port >> 8) & 0xFF));
  req.push_back(static_cast<char>(port & 0xFF));
  char rep[4];
  if (!SendAll(s, req.data(), static_cast<int>(req.size())) ||
      !RecvExact(s, rep, 4, 30000) || rep[0] != 5 || rep[1] != 0) {
    closesocket(s);
    return INVALID_SOCKET;
  }
  int skip = 0;
  if (rep[3] == 1) {
    skip = 4;
  } else if (rep[3] == 4) {
    skip = 16;
  } else if (rep[3] == 3) {
    char n = 0;
    if (!RecvExact(s, &n, 1, 10000)) {
      closesocket(s);
      return INVALID_SOCKET;
    }
    skip = static_cast<unsigned char>(n);
  } else {
    closesocket(s);
    return INVALID_SOCKET;
  }
  char tail[260];
  if (!RecvExact(s, tail, skip + 2, 10000)) {
    closesocket(s);
    return INVALID_SOCKET;
  }
  return s;
}

// Round 32 routing (Iran profile): the front's [direct] leg.
//
// ROOT CAUSE this replaces: on a Windows TUNNEL the core dialled [direct]
// targets itself, with a plain socket and the system resolver. Windows has
// no per-process route, so that socket took zeptun's 0/1 + 128/1 back into
// Wintun, and the system resolver answered from zeptun's fake-ip table
// (dns hijack), so ipmyp.ir became 198.18.x.y, which zeptun handed back to
// the core as "ipmyp.ir", which the core dialled direct again: a local loop
// with no exit that ended in a reset (Firefox PR_CONNECT_RESET_ERROR) and
// inflated the TUN + front counters. Dart now gives the core no [direct]
// rules on a Windows tunnel; the front takes that decision for the proxied
// apps and dials those targets itself, resolved over the PHYSICAL adapter's
// DNS (fake-ip answers rejected) and pinned to the physical uplink: the
// bypass relay's technique, the Android `addDisallowedApplication` effect.
std::mutex g_front_rules_mutex;
std::shared_ptr<const RouteRules> g_front_rules;

std::shared_ptr<const RouteRules> FrontRules() {
  std::lock_guard<std::mutex> lock(g_front_rules_mutex);
  return g_front_rules;
}

bool IsLoopbackTarget(const sockaddr* to) {
  if (to->sa_family == AF_INET) {
    const auto* v4 = reinterpret_cast<const sockaddr_in*>(to);
    return (ntohl(v4->sin_addr.s_addr) >> 24) == 127;
  }
  const auto* v6 = reinterpret_cast<const sockaddr_in6*>(to);
  return IN6_IS_ADDR_LOOPBACK(&v6->sin6_addr) != 0;
}

// Plain blocking connect (loopback only: never pinned, never tunneled).
SOCKET DialLoopback(const sockaddr* to, int tolen) {
  SOCKET s = socket(to->sa_family, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) return INVALID_SOCKET;
  if (connect(s, to, tolen) != 0) {
    closesocket(s);
    return INVALID_SOCKET;
  }
  return s;
}

enum class DirectDial { kOk, kResolveFailed, kConnectFailed };

// Dials host:port over the physical uplink. `host` is a name or an IP
// literal (v4 / v6, brackets stripped).
DirectDial DialDirectPhysical(const std::string& host, int port, SOCKET* out,
                              std::string* why) {
  *out = INVALID_SOCKET;
  const u_short port_n = static_cast<u_short>(port);
  sockaddr_in v4{};
  v4.sin_family = AF_INET;
  v4.sin_port = htons(port_n);
  sockaddr_in6 v6{};
  v6.sin6_family = AF_INET6;
  v6.sin6_port = htons(port_n);
  std::vector<in_addr> addrs;
  if (host == "localhost") {
    inet_pton(AF_INET, "127.0.0.1", &v4.sin_addr);
    addrs.push_back(v4.sin_addr);
  } else if (inet_pton(AF_INET, host.c_str(), &v4.sin_addr) == 1) {
    addrs.push_back(v4.sin_addr);
  } else if (inet_pton(AF_INET6, host.c_str(), &v6.sin6_addr) == 1) {
    const sockaddr* to = reinterpret_cast<const sockaddr*>(&v6);
    *out = IsLoopbackTarget(to) ? DialLoopback(to, sizeof(v6))
                                : DialPinned(to, sizeof(v6), why);
    return *out == INVALID_SOCKET ? DirectDial::kConnectFailed : DirectDial::kOk;
  } else {
    const NET_IFINDEX idx = BestPhysicalIndex(AF_INET);
    if (idx == 0 || !ResolvePhysical(host, idx, &addrs) || addrs.empty()) {
      *why = "cannot resolve " + host + " over the physical interface";
      return DirectDial::kResolveFailed;
    }
  }
  for (const in_addr& a : addrs) {
    v4.sin_addr = a;
    const sockaddr* to = reinterpret_cast<const sockaddr*>(&v4);
    *out = IsLoopbackTarget(to) ? DialLoopback(to, sizeof(v4))
                                : DialPinned(to, sizeof(v4), why);
    if (*out != INVALID_SOCKET) return DirectDial::kOk;
  }
  return DirectDial::kConnectFailed;
}

// Windows parity — the request as the routing engine sees it.
struct FrontRequestCtx {
  uint16_t clientPort = 0;  // the app's loopback source port (0 = unknown)
  // Phase 2 — Traffic Analytics: who / where this request went (filled by
  // FrontDial, reported by FrontPump through the meter hook).
  std::string app, route, domain;
  bool metered = false;
};

std::atomic<FrontMeterFn> g_front_meter{nullptr};
std::atomic<FrontQuotaFn> g_front_quota{nullptr};

// Our own loopback listeners are never a proxy TARGET: a request for the
// front / PAC / relay port would dial back into this process forever (the
// routing loop guard). Any other loopback target is the user's own local
// service and stays a plain loopback dial.
bool IsOwnListener(const std::string& host, int port) {
  if (host != "127.0.0.1" && host != "localhost" && host != "::1") return false;
  return port == ProxyFrontPort() || port == BypassRelayPort() ||
         port == PacServerPortForGuard();
}

SOCKET DialDirectOrFail(const std::string& host, int port, bool* resolveFailed) {
  SOCKET s = INVALID_SOCKET;
  std::string why;
  const DirectDial r = DialDirectPhysical(host, port, &s, &why);
  *resolveFailed = r == DirectDial::kResolveFailed;
  if (r == DirectDial::kOk) {
    BOOL nodelay = TRUE;
    setsockopt(s, IPPROTO_TCP, TCP_NODELAY, reinterpret_cast<const char*>(&nodelay),
               sizeof(nodelay));
    return s;
  }
  Log("proxy-front: direct " + host + ":" + std::to_string(port) + " failed (" + why + ")");
  return INVALID_SOCKET;
}

// The front's one dial. With a live routing policy (routing::Current —
// installed by the System Proxy mode and by every Windows tunnel) the
// SAME engine as the TUN decides: per-app tunneling, [block] / [direct],
// the hybrid app / domain / wildcard / CIDR rules and the default route;
// the chosen tunnel's own listener is dialled. Without one, the r32
// behaviour: [direct] matches over the physical uplink, the rest to the
// core. A refused request stays refused (fail-closed): never re-routed,
// never sent direct.
SOCKET FrontDial(const std::string& host, int port, FrontRequestCtx& ctx) {
  if (IsOwnListener(host, port)) {
    Log("proxy-front: refused a request for our own listener " + host + ":" +
        std::to_string(port) + " (loop guard)");
    return INVALID_SOCKET;
  }
  // SDM S3.5 (D1): a data quota refuses the app's request at the front —
  // before routing, whatever the route would have been. Unknown owner:
  // never refused (the check answers false).
  const FrontQuotaFn quota = g_front_quota.load();
  if (quota != nullptr && ctx.clientPort != 0 &&
      quota(ctx.clientPort, static_cast<uint16_t>(ProxyFrontPort()))) {
    Log("proxy-front: refused " + host + ":" + std::to_string(port) + " (data quota reached)");
    return INVALID_SOCKET;
  }
  const auto policy = routing::Current();
  if (policy) {
    routing::FlowQuery q;
    q.port = port;
    std::vector<uint8_t> lit;
    if (routing::Policy::ParseAddress(host, &lit)) {
      q.dst = lit;
    } else {
      q.domain = host;
    }
    const bool metering = g_front_meter.load() != nullptr;
    if ((policy->NeedsApp() || metering) && ctx.clientPort != 0) {
      q.appPath = LoopbackClientOwnerPath(ctx.clientPort,
                                          static_cast<uint16_t>(ProxyFrontPort()));
      if (q.appPath.empty() && policy->NeedsApp()) routing::CountUnattributed();
    }
    const routing::Decision d = policy->Decide(q);
    routing::CountDecision(*policy, d);
    if (metering && d.kind != routing::Decision::Kind::kRefuse) {
      ctx.metered = true;
      ctx.app = q.appPath;
      ctx.domain = q.domain;
      if (d.kind == routing::Decision::Kind::kDirect) {
        ctx.route = "direct";
      } else {
        const auto& tt = policy->tunnels();
        const size_t ti = static_cast<size_t>(d.tunnel);
        ctx.route = ti < tt.size() ? tt[ti].id : "";
      }
    }
    switch (d.kind) {
      case routing::Decision::Kind::kRefuse:
        Log(std::string("proxy-front: refused ") + host + ":" + std::to_string(port) +
            " (" + d.reason + ")");
        return INVALID_SOCKET;
      case routing::Decision::Kind::kDirect: {
        bool resolveFailed = false;
        // An app kept OUT of the tunnel never falls back into it.
        return DialDirectOrFail(host, port, &resolveFailed);
      }
      case routing::Decision::Kind::kTunnel: {
        const auto& ts = policy->tunnels();
        const size_t i = static_cast<size_t>(d.tunnel);
        const int upstream = (d.tunnel == 0 || i >= ts.size()) ? 0 : ts[i].port;
        return DialCore(host, port, upstream);
      }
    }
    return INVALID_SOCKET;
  }
  const std::shared_ptr<const RouteRules> rules = FrontRules();
  if (rules && FrontDialsDirect(*rules, host, port)) {
    bool resolveFailed = false;
    SOCKET s = DialDirectOrFail(host, port, &resolveFailed);
    if (s != INVALID_SOCKET) return s;
    // A name the physical DNS cannot resolve falls back to the core (the
    // tunnel still reaches it); a direct connect that fails stays failed.
    if (!resolveFailed) return INVALID_SOCKET;
    Log("proxy-front: " + host + " via the tunnel instead");
  }
  return DialCore(host, port);
}

// The counted pump: client -> core is UP, core -> client is DOWN.
// Phase 2 — reports the bytes of one proxied request to Traffic Analytics
// (deltas, like the zeptun meter): at most every 2 s / 256 KiB, and once
// more when the request ends. `pending_up` carries bytes sent before the
// pump (an HTTP request's first line + headers).
void FrontPump(SOCKET client, SOCKET core, FrontRequestCtx* ctx = nullptr,
               uint64_t pending_up = 0) {
  std::vector<char> buf(64 * 1024);
  uint64_t up = pending_up, down = 0;
  bool first = true;
  ULONGLONG last = GetTickCount64();
  auto report = [&](bool force) {
    if (ctx == nullptr || !ctx->metered) return;
    const FrontMeterFn fn = g_front_meter.load();
    if (fn == nullptr) return;
    if (!force && up + down < 256 * 1024 && GetTickCount64() - last < 2000) return;
    if (up == 0 && down == 0 && !first) return;
    fn(ctx->app, ctx->route, ctx->domain, up, down, first);
    first = false;
    up = down = 0;
    last = GetTickCount64();
  };
  for (;;) {
    fd_set rd;
    FD_ZERO(&rd);
    FD_SET(client, &rd);
    FD_SET(core, &rd);
    timeval tv{2, 0};
    const int ready = select(0, &rd, nullptr, nullptr, &tv);
    if (ready < 0) break;
    if (ready == 0) {
      report(false);
      if (GetTickCount64() - last > 300000) break;  // 5 min idle ceiling
      continue;
    }
    bool done = false;
    for (int side = 0; side < 2 && !done; ++side) {
      SOCKET from = side == 0 ? client : core;
      SOCKET to = side == 0 ? core : client;
      if (!FD_ISSET(from, &rd)) continue;
      const int n = recv(from, buf.data(), static_cast<int>(buf.size()), 0);
      if (n <= 0 || !SendAll(to, buf.data(), n)) {
        done = true;
        break;
      }
      (side == 0 ? g_front_up : g_front_down).fetch_add(n);
      (side == 0 ? up : down) += static_cast<uint64_t>(n);
    }
    if (done) break;
    report(false);
  }
  report(true);
}

void HttpError(SOCKET c, const char* status) {
  const std::string r = std::string("HTTP/1.1 ") + status +
                        "\r\nConnection: close\r\nContent-Length: 0\r\n\r\n";
  SendAll(c, r.data(), static_cast<int>(r.size()));
}

void FrontSocks(SOCKET c, FrontRequestCtx& ctx) {
  unsigned char hdr[2];
  if (!RecvExact(c, reinterpret_cast<char*>(hdr), 2, 10000) || hdr[0] != 5 ||
      hdr[1] == 0) {
    return;
  }
  unsigned char methods[255];
  if (!RecvExact(c, reinterpret_cast<char*>(methods), hdr[1], 10000)) return;
  bool no_auth = false;
  for (int i = 0; i < hdr[1]; ++i) no_auth = no_auth || methods[i] == 0;
  const char pick[2] = {5, static_cast<char>(no_auth ? 0x00 : 0xFF)};
  if (!SendAll(c, pick, 2) || !no_auth) return;
  unsigned char req[4];
  if (!RecvExact(c, reinterpret_cast<char*>(req), 4, 10000) || req[0] != 5) return;
  auto reply = [&](unsigned char code) {
    const char r[10] = {5, static_cast<char>(code), 0, 1, 0, 0, 0, 0, 0, 0};
    SendAll(c, r, 10);
  };
  if (req[1] != 1) {
    reply(0x07);
    return;
  }
  std::string host;
  char text[INET6_ADDRSTRLEN] = {};
  if (req[3] == 1) {
    in_addr a{};
    if (!RecvExact(c, reinterpret_cast<char*>(&a), 4, 10000)) return;
    inet_ntop(AF_INET, &a, text, sizeof(text));
    host = text;
  } else if (req[3] == 4) {
    in6_addr a{};
    if (!RecvExact(c, reinterpret_cast<char*>(&a), 16, 10000)) return;
    inet_ntop(AF_INET6, &a, text, sizeof(text));
    host = text;
  } else if (req[3] == 3) {
    unsigned char n = 0;
    char name[256];
    if (!RecvExact(c, reinterpret_cast<char*>(&n), 1, 10000) || n == 0 ||
        !RecvExact(c, name, n, 10000)) {
      return;
    }
    host.assign(name, n);
  } else {
    reply(0x08);
    return;
  }
  unsigned char pr[2];
  if (!RecvExact(c, reinterpret_cast<char*>(pr), 2, 10000)) return;
  const int port = (pr[0] << 8) | pr[1];
  SOCKET up = FrontDial(host, port, ctx);
  if (up == INVALID_SOCKET) {
    reply(0x05);
    return;
  }
  FrontTrack(up);
  reply(0x00);
  FrontPump(c, up, &ctx);
  FrontClose(up);
}

void FrontHttp(SOCKET c, FrontRequestCtx& ctx) {
  // Read the request head (bounded); keep whatever body bytes followed it.
  std::string head;
  char buf[4096];
  size_t end = std::string::npos;
  while (end == std::string::npos) {
    if (head.size() > 32 * 1024) {
      HttpError(c, "431 Request Header Fields Too Large");
      return;
    }
    fd_set rd;
    FD_ZERO(&rd);
    FD_SET(c, &rd);
    timeval tv{15, 0};
    if (select(0, &rd, nullptr, nullptr, &tv) <= 0) return;
    const int n = recv(c, buf, static_cast<int>(sizeof(buf)), 0);
    if (n <= 0) return;
    head.append(buf, static_cast<size_t>(n));
    end = head.find("\r\n\r\n");
  }
  std::string rest = head.substr(end + 4);
  head.resize(end + 2);  // keep the last header's CRLF
  const ProxyRequest r = ParseProxyRequestHead(head);
  if (!r.ok) {
    HttpError(c, "400 Bad Request");
    return;
  }
  SOCKET up = FrontDial(r.host, r.port, ctx);
  if (up == INVALID_SOCKET) {
    HttpError(c, "502 Bad Gateway");
    return;
  }
  FrontTrack(up);
  bool ok = true;
  uint64_t sent_first = 0;
  if (r.connect) {
    const char est[] = "HTTP/1.1 200 Connection Established\r\n\r\n";
    ok = SendAll(c, est, static_cast<int>(sizeof(est) - 1));
  } else {
    ok = SendAll(up, r.forward.data(), static_cast<int>(r.forward.size()));
    if (ok) g_front_up.fetch_add(static_cast<long long>(r.forward.size()));
    if (ok) sent_first += r.forward.size();
  }
  if (ok && !rest.empty()) {
    ok = SendAll(up, rest.data(), static_cast<int>(rest.size()));
    if (ok) g_front_up.fetch_add(static_cast<long long>(rest.size()));
    if (ok) sent_first += rest.size();
  }
  if (ok) FrontPump(c, up, &ctx, sent_first);
  FrontClose(up);
}

void FrontClient(SOCKET c) {
  FrontRequestCtx ctx;
  {
    sockaddr_in peer{};
    int plen = sizeof(peer);
    if (getpeername(c, reinterpret_cast<sockaddr*>(&peer), &plen) == 0 &&
        peer.sin_family == AF_INET) {
      ctx.clientPort = ntohs(peer.sin_port);
    }
  }
  char first = 0;
  fd_set rd;
  FD_ZERO(&rd);
  FD_SET(c, &rd);
  timeval tv{15, 0};
  if (select(0, &rd, nullptr, nullptr, &tv) > 0 &&
      recv(c, &first, 1, MSG_PEEK) == 1) {
    if (first == 5) {
      FrontSocks(c, ctx);
    } else {
      FrontHttp(c, ctx);
    }
  }
  FrontClose(c);
}

void FrontServe(SOCKET listener) {
  for (;;) {
    SOCKET c = accept(listener, nullptr, nullptr);
    if (c == INVALID_SOCKET) return;  // closed by ProxyFrontStop
    FrontTrack(c);
    std::thread(FrontClient, c).detach();
  }
}

}  // namespace

// ------------------------------------------------------------- public ----

void SetFrontMeter(FrontMeterFn fn) { g_front_meter.store(fn); }
void SetFrontQuota(FrontQuotaFn fn) { g_front_quota.store(fn); }

void SetPacDirectSuffixes(const std::vector<std::string>& suffixes) {
  std::lock_guard<std::mutex> lock(g_pac_rules_mutex);
  g_pac_direct = suffixes;
}

std::vector<std::string> PacDirectSuffixes() {
  std::lock_guard<std::mutex> lock(g_pac_rules_mutex);
  return g_pac_direct;
}

void SetFrontDirectRoutes(const std::string& routesText) {
  auto rules = std::make_shared<const RouteRules>(ParseRouteRules(routesText));
  std::lock_guard<std::mutex> lock(g_front_rules_mutex);
  if (rules->direct.empty()) {
    g_front_rules.reset();
  } else {
    g_front_rules = std::move(rules);
  }
}

int ProxyFrontStart(int corePort, std::string* err) {
  g_front_upstream.store(corePort);
  std::lock_guard<std::mutex> lock(g_front_mutex);
  if (g_front_listen != INVALID_SOCKET) return g_front_port;  // re-targeted
  if (!EnsureWinsock()) {
    *err = "WSAStartup failed";
    return 0;
  }
  int port = 0;
  SOCKET s = ListenLoopback(&port);
  if (s == INVALID_SOCKET) {
    *err = "cannot listen for the system-proxy front on 127.0.0.1";
    return 0;
  }
  g_front_listen = s;
  g_front_port = port;
  g_front_up.store(0);
  g_front_down.store(0);
  std::thread(FrontServe, s).detach();
  Log("proxy-front: http+socks5://127.0.0.1:" + std::to_string(port) +
      " -> core socks5://127.0.0.1:" + std::to_string(corePort));
  return port;
}

void ProxyFrontStop() {
  {
    std::lock_guard<std::mutex> lock(g_front_mutex);
    if (g_front_listen == INVALID_SOCKET) return;
    closesocket(g_front_listen);  // accept() fails -> the loop exits
    g_front_listen = INVALID_SOCKET;
    g_front_port = 0;
    // Every live leg closes: the pumps return and their threads finish.
    for (SOCKET live : g_front_live) closesocket(live);
    g_front_live.clear();
  }
  g_front_upstream.store(0);
  Log("proxy-front: stopped");
}

int ProxyFrontPort() {
  std::lock_guard<std::mutex> lock(g_front_mutex);
  return g_front_port;
}

void ProxyFrontCounters(int64_t* up, int64_t* down) {
  *up = static_cast<int64_t>(g_front_up.load());
  *down = static_cast<int64_t>(g_front_down.load());
}

int PacServerStart(int frontPort, std::string* err) {
  g_pac_front_port.store(frontPort);
  std::lock_guard<std::mutex> lock(g_pac_mutex);
  if (g_pac_listen != INVALID_SOCKET) return g_pac_port;  // re-targeted
  if (!EnsureWinsock()) {
    *err = "WSAStartup failed";
    return 0;
  }
  int port = 0;
  SOCKET s = ListenLoopback(&port);
  if (s == INVALID_SOCKET) {
    *err = "cannot listen for the PAC server on 127.0.0.1";
    return 0;
  }
  g_pac_listen = s;
  g_pac_port = port;
  // Detached: a joinable std::thread left at process exit would call
  // std::terminate; closing the listener ends the loop instead.
  std::thread(PacServe, s).detach();
  return port;
}

void PacServerStop() {
  std::lock_guard<std::mutex> lock(g_pac_mutex);
  if (g_pac_listen == INVALID_SOCKET) return;
  closesocket(g_pac_listen);  // accept() fails -> the serving thread exits
  g_pac_listen = INVALID_SOCKET;
  g_pac_port = 0;
}

void SetRelayOwnProcessOnly(bool on) { g_relay_own_only.store(on); }

int BypassRelayStart(std::string* err) {
  std::lock_guard<std::mutex> lock(g_relay_mutex);
  if (g_relay_listen != INVALID_SOCKET) return g_relay_port;
  if (!EnsureWinsock()) {
    *err = "WSAStartup failed";
    return 0;
  }
  int port = 0;
  SOCKET s = ListenLoopback(&port);
  if (s == INVALID_SOCKET) {
    *err = "cannot listen for the bypass relay on 127.0.0.1";
    return 0;
  }
  g_relay_listen = s;
  g_relay_port = port;
  std::thread(RelayServe, s).detach();
  const NET_IFINDEX v4 = BestPhysicalIndex(AF_INET);
  Log("bypass-relay: socks5://127.0.0.1:" + std::to_string(port) +
      " -> physical interface " + std::to_string(v4) +
      " (IP_UNICAST_IF; the core's direct leg skips the TUN)");
  return port;
}

void BypassRelayStop() {
  {
    std::lock_guard<std::mutex> lock(g_relay_mutex);
    if (g_relay_listen == INVALID_SOCKET) return;
    closesocket(g_relay_listen);  // accept() fails -> the loop exits
    g_relay_listen = INVALID_SOCKET;
    g_relay_port = 0;
    // Close every live leg: their Pump()/RecvExact() return and the
    // detached client threads finish on their own.
    for (SOCKET s : g_relay_live) closesocket(s);
    g_relay_live.clear();
  }
  Log("bypass-relay: stopped");
}

int BypassRelayPort() {
  std::lock_guard<std::mutex> lock(g_relay_mutex);
  return g_relay_port;
}

uint32_t PhysicalIfIndexV4() { return static_cast<uint32_t>(BestPhysicalIndex(AF_INET)); }

namespace {
std::string V4Text(const in_addr& a) {
  char text[INET_ADDRSTRLEN] = {};
  if (inet_ntop(AF_INET, &a, text, sizeof(text)) == nullptr) return std::string();
  return text;
}
}  // namespace

std::vector<std::string> DnsServersV4Of(uint32_t ifIndex) {
  std::vector<std::string> out;
  if (ifIndex == 0) return out;
  for (const in_addr& a : DnsServersOf(static_cast<NET_IFINDEX>(ifIndex))) {
    const std::string t = V4Text(a);
    if (!t.empty()) out.push_back(t);
  }
  return out;
}

std::vector<std::string> TunAdapterAddressesV4() {
  std::vector<std::string> out;
  NET_LUID tun{};
  if (ConvertInterfaceGuidToLuid(&kTunGuid, &tun) != NO_ERROR) return out;
  ULONG size = 16 * 1024;
  std::vector<unsigned char> buf(size);
  ULONG rc = ERROR_BUFFER_OVERFLOW;
  for (int attempt = 0; attempt < 3 && rc == ERROR_BUFFER_OVERFLOW; ++attempt) {
    buf.resize(size);
    rc = GetAdaptersAddresses(AF_INET,
                              GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_FRIENDLY_NAME,
                              nullptr, reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buf.data()), &size);
  }
  if (rc != NO_ERROR) return out;
  for (auto* a = reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buf.data()); a != nullptr; a = a->Next) {
    if (a->Luid.Value != tun.Value) continue;
    for (auto* u = a->FirstUnicastAddress; u != nullptr; u = u->Next) {
      const sockaddr* sa = u->Address.lpSockaddr;
      if (sa != nullptr && sa->sa_family == AF_INET) {
        out.push_back(V4Text(reinterpret_cast<const sockaddr_in*>(sa)->sin_addr));
      }
    }
    for (auto* d = a->FirstDnsServerAddress; d != nullptr; d = d->Next) {
      const sockaddr* sa = d->Address.lpSockaddr;
      if (sa != nullptr && sa->sa_family == AF_INET) {
        out.push_back(V4Text(reinterpret_cast<const sockaddr_in*>(sa)->sin_addr));
      }
    }
  }
  return out;
}

uint64_t TunAdapterLuid() {
  NET_LUID luid{};
  if (ConvertInterfaceGuidToLuid(&kTunGuid, &luid) != NO_ERROR) return 0;
  return luid.Value;
}

std::string SetTunInterfaceMetric() {
  NET_LUID luid{};
  if (ConvertInterfaceGuidToLuid(&kTunGuid, &luid) != NO_ERROR) {
    return "the TUN adapter is not present";
  }
  std::string err;
  for (const ADDRESS_FAMILY family : {static_cast<ADDRESS_FAMILY>(AF_INET),
                                      static_cast<ADDRESS_FAMILY>(AF_INET6)}) {
    MIB_IPINTERFACE_ROW row;
    InitializeIpInterfaceEntry(&row);
    row.Family = family;
    row.InterfaceLuid = luid;
    if (GetIpInterfaceEntry(&row) != NO_ERROR) continue;  // family absent
    row.UseAutomaticMetric = FALSE;
    row.Metric = 1;
    if (family == AF_INET) row.SitePrefixLength = 0;  // required by Set
    const DWORD rc = SetIpInterfaceEntry(&row);
    if (rc != NO_ERROR && family == AF_INET) {
      err = "SetIpInterfaceEntry failed (" + std::to_string(rc) + ")";
    }
  }
  return err;
}

}  // namespace winnet
}  // namespace aethone
