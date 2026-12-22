// etw_probe.cpp — Smart Data Manager (Windows) stage S0: validate the
// Microsoft-Windows-Kernel-Network ETW provider as the per-app usage source.
//
// TEST TOOL ONLY (runs on the throwaway GitHub windows-latest runner, admin).
// Not linked into the product. It never installs a filter, never changes a
// route, and stops every ETW session it starts (also on Ctrl+C / failure).
//
// What it measures (each test: bytes moved with a known ground truth vs what
// ETW booked, per PID, per protocol / family / direction, local vs remote):
//   T1 tcp4-download (own socket, plain HTTP, exact app byte count)
//   T2 tcp4-upload   (own socket, plain HTTP POST)
//   T3 tcp6-download (own socket over IPv6; BLOCKED when the runner has none)
//   T4 udp4-dns      (own socket, exact datagram sizes)
//   T5 udp6-dns      (BLOCKED when no IPv6)
//   T6 child-attribution (curl.exe child, PID from CreateProcess)
//   T7 loopback      (127.0.0.1, ::1, own NIC address, UDP loopback: must all
//                     classify as local and never as real traffic)
//   T8 overhead      (curl -> a CONNECT relay child = a stand-in for an
//                     AETHONE core: bytes must land on the relay PID only)
//   T9 heavy         (loopback blaster child + 4 parallel curl downloads while
//                     a ground-truth download runs; CPU / RAM / losses)
//   T10 tiny-buffers (a deliberately starved session: loss MUST be detected)
//   IF  GetIfTable2 snapshot around T1: every interface, flags, deltas, and
//       the selection rule (physical, non-filter, non-tunnel, up).
//
// Output: a JSON report (argv[2]) + a human summary on stdout.
// Modes:  etw_probe run <report.json>
//         etw_probe proxy <port>            (CONNECT relay child)
//         etw_probe blast <bytes> <chunk>   (loopback TCP blaster child)

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <evntrace.h>
#include <evntcons.h>
#include <tdh.h>
#include <psapi.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <mutex>
#include <set>
#include <sstream>
#include <string>
#include <thread>
#include <tuple>
#include <vector>

#ifdef _MSC_VER
#pragma comment(lib, "ws2_32.lib")
#pragma comment(lib, "iphlpapi.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "tdh.lib")
#pragma comment(lib, "psapi.lib")
#endif

namespace {

// Microsoft-Windows-Kernel-Network {7DD42A49-5329-4832-8DFD-43D979153A88}
const GUID kKernelNetwork = {0x7dd42a49, 0x5329, 0x4832, {0x8d, 0xfd, 0x43, 0xd9, 0x79, 0x15, 0x3a, 0x88}};
const wchar_t* const kSessionMain = L"AETHONE-SDM-S0";
const wchar_t* const kSessionTiny = L"AETHONE-SDM-S0-TINY";

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}
void SleepMs(int ms) { std::this_thread::sleep_for(std::chrono::milliseconds(ms)); }

std::string JsonEsc(const std::string& s) {
  std::string o;
  for (char c : s) {
    if (c == '"' || c == '\\') { o += '\\'; o += c; }
    else if (static_cast<unsigned char>(c) < 0x20) o += ' ';
    else o += c;
  }
  return o;
}

// ---------------------------------------------------------------------------
// Local addresses (loopback + every unicast address of this machine)
// ---------------------------------------------------------------------------
std::mutex g_local_mu;
std::set<std::string> g_local;  // raw 4 / 16 byte strings

void LoadLocalAddresses() {
  std::lock_guard<std::mutex> lock(g_local_mu);
  g_local.clear();
  PMIB_UNICASTIPADDRESS_TABLE t = nullptr;
  if (GetUnicastIpAddressTable(AF_UNSPEC, &t) == NO_ERROR && t != nullptr) {
    for (ULONG i = 0; i < t->NumEntries; ++i) {
      const SOCKADDR_INET& a = t->Table[i].Address;
      if (a.si_family == AF_INET) {
        g_local.insert(std::string(reinterpret_cast<const char*>(&a.Ipv4.sin_addr), 4));
      } else if (a.si_family == AF_INET6) {
        g_local.insert(std::string(reinterpret_cast<const char*>(&a.Ipv6.sin6_addr), 16));
      }
    }
    FreeMibTable(t);
  }
}

bool IsLoopbackRaw(const uint8_t* a, int len) {
  if (len == 4) return a[0] == 127;
  static const uint8_t v6lo[16] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
  if (len == 16) {
    if (memcmp(a, v6lo, 16) == 0) return true;
    // ::ffff:127.x.x.x
    static const uint8_t mapped[12] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff};
    if (memcmp(a, mapped, 12) == 0 && a[12] == 127) return true;
  }
  return false;
}
bool IsLocalRaw(const uint8_t* a, int len) {
  if (IsLoopbackRaw(a, len)) return true;
  std::lock_guard<std::mutex> lock(g_local_mu);
  return g_local.count(std::string(reinterpret_cast<const char*>(a), static_cast<size_t>(len))) != 0;
}

// ---------------------------------------------------------------------------
// Aggregation
// ---------------------------------------------------------------------------
struct Key {
  uint32_t pid;
  int proto;   // 6 / 17
  int family;  // 4 / 6
  int dir;     // 0 send, 1 recv
  int local;   // 1 = both ends on this machine (loopback / own address)
  bool operator<(const Key& o) const {
    return std::tie(pid, proto, family, dir, local) < std::tie(o.pid, o.proto, o.family, o.dir, o.local);
  }
};
struct Val {
  uint64_t bytes = 0, events = 0;
};

std::mutex g_agg_mu;
std::map<Key, Val> g_agg;
std::atomic<uint64_t> g_events_total{0}, g_events_net{0}, g_decode_fail{0}, g_hdr_pid_differs{0},
    g_retransmit{0};
std::atomic<int> g_decode_mode{0};  // 1 = cached offsets, 2 = TdhGetProperty fallback

struct Offsets {
  bool ok = false;
  bool tried = false;
  int pid = -1, size = -1, daddr = -1, saddr = -1, alen = 0;
};
std::mutex g_off_mu;
std::map<int, Offsets> g_offsets;

// id -> (proto, family, dir)
bool Classify(int id, int* proto, int* fam, int* dir) {
  switch (id) {
    case 10: *proto = 6; *fam = 4; *dir = 0; return true;   // TCPv4 send
    case 11: *proto = 6; *fam = 4; *dir = 1; return true;   // TCPv4 recv
    case 26: *proto = 6; *fam = 6; *dir = 0; return true;   // TCPv6 send
    case 27: *proto = 6; *fam = 6; *dir = 1; return true;   // TCPv6 recv
    case 42: *proto = 17; *fam = 4; *dir = 0; return true;  // UDPv4 send
    case 43: *proto = 17; *fam = 4; *dir = 1; return true;  // UDPv4 recv
    case 58: *proto = 17; *fam = 6; *dir = 0; return true;  // UDPv6 send
    case 59: *proto = 17; *fam = 6; *dir = 1; return true;  // UDPv6 recv
    default: return false;
  }
}

Offsets ComputeOffsets(PEVENT_RECORD ev, int family) {
  Offsets o;
  o.tried = true;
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
  const int want = family == 4 ? 4 : 16;
  o.ok = o.pid >= 0 && o.size >= 0 && o.daddr >= 0 && o.saddr >= 0 && o.alen == want;
  return o;
}

bool TdhU32(PEVENT_RECORD ev, const wchar_t* name, uint32_t* out) {
  PROPERTY_DATA_DESCRIPTOR d{};
  d.PropertyName = reinterpret_cast<ULONGLONG>(name);
  d.ArrayIndex = ULONG_MAX;
  return TdhGetProperty(ev, 0, nullptr, 1, &d, sizeof(*out), reinterpret_cast<PBYTE>(out)) == ERROR_SUCCESS;
}
bool TdhBytes(PEVENT_RECORD ev, const wchar_t* name, uint8_t* out, ULONG len) {
  PROPERTY_DATA_DESCRIPTOR d{};
  d.PropertyName = reinterpret_cast<ULONGLONG>(name);
  d.ArrayIndex = ULONG_MAX;
  return TdhGetProperty(ev, 0, nullptr, 1, &d, len, out) == ERROR_SUCCESS;
}

void WINAPI OnEvent(PEVENT_RECORD ev) {
  g_events_total.fetch_add(1, std::memory_order_relaxed);
  if (!IsEqualGUID(ev->EventHeader.ProviderId, kKernelNetwork)) return;
  const int id = ev->EventHeader.EventDescriptor.Id;
  if (id == 14 || id == 30) g_retransmit.fetch_add(1, std::memory_order_relaxed);
  int proto = 0, fam = 0, dir = 0;
  if (!Classify(id, &proto, &fam, &dir)) return;
  g_events_net.fetch_add(1, std::memory_order_relaxed);

  Offsets o;
  {
    std::lock_guard<std::mutex> lock(g_off_mu);
    Offsets& c = g_offsets[id];
    if (!c.tried) c = ComputeOffsets(ev, fam);
    o = c;
  }
  uint32_t pid = 0, size = 0;
  uint8_t da[16] = {}, sa[16] = {};
  const int alen = fam == 4 ? 4 : 16;
  const auto* data = static_cast<const uint8_t*>(ev->UserData);
  const int dlen = ev->UserDataLength;
  if (o.ok && o.pid + 4 <= dlen && o.size + 4 <= dlen && o.daddr + alen <= dlen && o.saddr + alen <= dlen) {
    memcpy(&pid, data + o.pid, 4);
    memcpy(&size, data + o.size, 4);
    memcpy(da, data + o.daddr, static_cast<size_t>(alen));
    memcpy(sa, data + o.saddr, static_cast<size_t>(alen));
    g_decode_mode.store(1, std::memory_order_relaxed);
  } else {
    if (!TdhU32(ev, L"PID", &pid) || !TdhU32(ev, L"size", &size) ||
        !TdhBytes(ev, L"daddr", da, static_cast<ULONG>(alen)) ||
        !TdhBytes(ev, L"saddr", sa, static_cast<ULONG>(alen))) {
      g_decode_fail.fetch_add(1, std::memory_order_relaxed);
      return;
    }
    g_decode_mode.store(2, std::memory_order_relaxed);
  }
  if (ev->EventHeader.ProcessId != pid) g_hdr_pid_differs.fetch_add(1, std::memory_order_relaxed);
  const int local = (IsLocalRaw(da, alen) && IsLocalRaw(sa, alen)) ? 1 : 0;
  Key k{pid, proto, fam, dir, local};
  std::lock_guard<std::mutex> lock(g_agg_mu);
  Val& v = g_agg[k];
  v.bytes += size;
  v.events += 1;
}

std::map<Key, Val> Snapshot() {
  std::lock_guard<std::mutex> lock(g_agg_mu);
  return g_agg;
}

// ---------------------------------------------------------------------------
// ETW session
// ---------------------------------------------------------------------------
struct LossStats {
  bool ok = false;
  uint64_t eventsLost = 0, rtBuffersLost = 0, buffersWritten = 0, logBuffersLost = 0;
  ULONG bufferKB = 0, minBuffers = 0, maxBuffers = 0, numBuffers = 0, freeBuffers = 0;
};

struct PropsBuf {
  std::vector<uint8_t> mem;
  EVENT_TRACE_PROPERTIES* p() { return reinterpret_cast<EVENT_TRACE_PROPERTIES*>(mem.data()); }
  explicit PropsBuf(const wchar_t* name) {
    const size_t nameBytes = (wcslen(name) + 1) * sizeof(wchar_t);
    mem.assign(sizeof(EVENT_TRACE_PROPERTIES) + nameBytes + 2 * sizeof(wchar_t), 0);
    p()->Wnode.BufferSize = static_cast<ULONG>(mem.size());
    p()->LoggerNameOffset = sizeof(EVENT_TRACE_PROPERTIES);
  }
};

bool StopSessionByName(const wchar_t* name) {
  PropsBuf b(name);
  const ULONG rc = ControlTraceW(0, name, b.p(), EVENT_TRACE_CONTROL_STOP);
  return rc == ERROR_SUCCESS;
}

LossStats QuerySession(const wchar_t* name) {
  LossStats s;
  PropsBuf b(name);
  if (ControlTraceW(0, name, b.p(), EVENT_TRACE_CONTROL_QUERY) != ERROR_SUCCESS) return s;
  s.ok = true;
  s.eventsLost = b.p()->EventsLost;
  s.rtBuffersLost = b.p()->RealTimeBuffersLost;
  s.buffersWritten = b.p()->BuffersWritten;
  s.logBuffersLost = b.p()->LogBuffersLost;
  s.bufferKB = b.p()->BufferSize;
  s.minBuffers = b.p()->MinimumBuffers;
  s.maxBuffers = b.p()->MaximumBuffers;
  s.numBuffers = b.p()->NumberOfBuffers;
  s.freeBuffers = b.p()->FreeBuffers;
  return s;
}

class Session {
 public:
  bool Start(const wchar_t* name, ULONG bufferKB, ULONG minBuf, ULONG maxBuf, std::string* err) {
    name_ = name;
    StopSessionByName(name);  // a stale session from an earlier crash
    PropsBuf b(name);
    b.p()->Wnode.Flags = WNODE_FLAG_TRACED_GUID;
    b.p()->Wnode.ClientContext = 1;  // QPC
    b.p()->LogFileMode = EVENT_TRACE_REAL_TIME_MODE;
    b.p()->BufferSize = bufferKB;
    b.p()->MinimumBuffers = minBuf;
    b.p()->MaximumBuffers = maxBuf;
    b.p()->FlushTimer = 1;
    ULONG rc = StartTraceW(&handle_, name, b.p());
    if (rc != ERROR_SUCCESS) { *err = "StartTrace " + std::to_string(rc); return false; }
    started_ = true;
    rc = EnableTraceEx2(handle_, &kKernelNetwork, EVENT_CONTROL_CODE_ENABLE_PROVIDER,
                        TRACE_LEVEL_VERBOSE, ~0ull /* every keyword (IPv4, IPv6, ...) */, 0, 0, nullptr);
    if (rc != ERROR_SUCCESS) { *err = "EnableTraceEx2 " + std::to_string(rc); Stop(); return false; }
    EVENT_TRACE_LOGFILEW lf{};
    lf.LoggerName = const_cast<wchar_t*>(name);
    lf.ProcessTraceMode = PROCESS_TRACE_MODE_REAL_TIME | PROCESS_TRACE_MODE_EVENT_RECORD;
    lf.EventRecordCallback = OnEvent;
    trace_ = OpenTraceW(&lf);
    if (trace_ == INVALID_PROCESSTRACE_HANDLE) { *err = "OpenTrace " + std::to_string(GetLastError()); Stop(); return false; }
    consumer_ = std::thread([this] { ProcessTrace(&trace_, 1, nullptr, nullptr); });
    SleepMs(1500);  // let the provider attach
    return true;
  }
  LossStats Query() const { return QuerySession(name_); }
  void Stop() {
    if (started_) {
      EnableTraceEx2(handle_, &kKernelNetwork, EVENT_CONTROL_CODE_DISABLE_PROVIDER, 0, 0, 0, 0, nullptr);
      StopSessionByName(name_);
      started_ = false;
    }
    if (trace_ != INVALID_PROCESSTRACE_HANDLE) {
      CloseTrace(trace_);
      trace_ = INVALID_PROCESSTRACE_HANDLE;
    }
    if (consumer_.joinable()) consumer_.join();
  }
  ~Session() { Stop(); }

 private:
  const wchar_t* name_ = L"";
  TRACEHANDLE handle_ = 0;
  TRACEHANDLE trace_ = INVALID_PROCESSTRACE_HANDLE;
  bool started_ = false;
  std::thread consumer_;
};

BOOL WINAPI CtrlHandler(DWORD) {
  StopSessionByName(kSessionMain);
  StopSessionByName(kSessionTiny);
  return FALSE;
}

// ---------------------------------------------------------------------------
// Sockets helpers
// ---------------------------------------------------------------------------
SOCKET ConnectHost(const std::string& host, int port, int family, std::string* err) {
  addrinfo hints{};
  hints.ai_family = family;
  hints.ai_socktype = SOCK_STREAM;
  addrinfo* res = nullptr;
  if (getaddrinfo(host.c_str(), std::to_string(port).c_str(), &hints, &res) != 0 || res == nullptr) {
    *err = "resolve failed";
    return INVALID_SOCKET;
  }
  SOCKET s = INVALID_SOCKET;
  for (addrinfo* a = res; a != nullptr; a = a->ai_next) {
    s = socket(a->ai_family, a->ai_socktype, a->ai_protocol);
    if (s == INVALID_SOCKET) continue;
    DWORD to = 15000;
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&to), sizeof(to));
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, reinterpret_cast<const char*>(&to), sizeof(to));
    if (connect(s, a->ai_addr, static_cast<int>(a->ai_addrlen)) == 0) break;
    closesocket(s);
    s = INVALID_SOCKET;
  }
  freeaddrinfo(res);
  if (s == INVALID_SOCKET) *err = "connect failed (" + std::to_string(WSAGetLastError()) + ")";
  return s;
}

bool SendAll(SOCKET s, const char* p, size_t n, uint64_t* sent) {
  while (n > 0) {
    const int k = send(s, p, static_cast<int>(std::min<size_t>(n, 1 << 16)), 0);
    if (k <= 0) return false;
    *sent += static_cast<uint64_t>(k);
    p += k;
    n -= static_cast<size_t>(k);
  }
  return true;
}

struct HttpResult {
  bool ok = false;
  std::string err;
  uint64_t sent = 0, recvd = 0;
  int status = 0;
};

// One plain-HTTP request with Connection: close; counts every byte the app
// sent and received (headers included) — the ground truth for ETW.
HttpResult Http(const std::string& host, const std::string& path, int family, const std::string& method,
                uint64_t bodyBytes) {
  HttpResult r;
  SOCKET s = ConnectHost(host, 80, family, &r.err);
  if (s == INVALID_SOCKET) return r;
  std::string req = method + " " + path + " HTTP/1.1\r\nHost: " + host +
                    "\r\nUser-Agent: aethone-sdm-s0\r\nAccept: */*\r\nConnection: close\r\n";
  if (bodyBytes > 0) {
    req += "Content-Type: application/octet-stream\r\nContent-Length: " + std::to_string(bodyBytes) + "\r\n";
  }
  req += "\r\n";
  if (!SendAll(s, req.data(), req.size(), &r.sent)) { r.err = "send headers"; closesocket(s); return r; }
  std::vector<char> chunk(1 << 16, 'a');
  uint64_t left = bodyBytes;
  while (left > 0) {
    const size_t n = static_cast<size_t>(std::min<uint64_t>(left, chunk.size()));
    if (!SendAll(s, chunk.data(), n, &r.sent)) { r.err = "send body"; closesocket(s); return r; }
    left -= n;
  }
  std::vector<char> buf(1 << 16);
  std::string head;
  for (;;) {
    const int k = recv(s, buf.data(), static_cast<int>(buf.size()), 0);
    if (k <= 0) break;
    if (head.size() < 64) head.append(buf.data(), static_cast<size_t>(std::min(k, 64)));
    r.recvd += static_cast<uint64_t>(k);
  }
  closesocket(s);
  if (head.rfind("HTTP/1.", 0) == 0 && head.size() > 12) r.status = atoi(head.c_str() + 9);
  r.ok = r.status >= 200 && r.status < 400 && r.recvd > 0;
  if (!r.ok && r.err.empty()) r.err = "status " + std::to_string(r.status);
  return r;
}

struct DnsResult {
  bool ok = false;
  std::string err;
  uint64_t sent = 0, recvd = 0;
  int queries = 0, answers = 0;
};

DnsResult DnsBurst(const char* server, int family, int queries) {
  DnsResult r;
  SOCKET s = socket(family, SOCK_DGRAM, IPPROTO_UDP);
  if (s == INVALID_SOCKET) { r.err = "socket"; return r; }
  DWORD to = 1500;
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&to), sizeof(to));
  sockaddr_storage ss{};
  int slen = 0;
  if (family == AF_INET) {
    auto* a = reinterpret_cast<sockaddr_in*>(&ss);
    a->sin_family = AF_INET;
    a->sin_port = htons(53);
    inet_pton(AF_INET, server, &a->sin_addr);
    slen = sizeof(sockaddr_in);
  } else {
    auto* a = reinterpret_cast<sockaddr_in6*>(&ss);
    a->sin6_family = AF_INET6;
    a->sin6_port = htons(53);
    inet_pton(AF_INET6, server, &a->sin6_addr);
    slen = sizeof(sockaddr_in6);
  }
  const char* names[] = {"example.com", "wikipedia.org", "github.com", "microsoft.com", "cloudflare.com"};
  char buf[1500];
  for (int i = 0; i < queries; ++i) {
    std::string q;
    const uint16_t id = static_cast<uint16_t>(0x5000 + i);
    q += static_cast<char>(id >> 8); q += static_cast<char>(id & 0xff);
    q += '\x01'; q += '\x00';  // RD
    q += std::string("\x00\x01\x00\x00\x00\x00\x00\x00", 8);
    std::string n = names[i % 5];
    size_t st = 0;
    while (st < n.size()) {
      size_t dot = n.find('.', st);
      if (dot == std::string::npos) dot = n.size();
      q += static_cast<char>(dot - st);
      q += n.substr(st, dot - st);
      st = dot + 1;
    }
    q += '\x00';
    q += std::string("\x00\x01\x00\x01", 4);
    const int k = sendto(s, q.data(), static_cast<int>(q.size()), 0, reinterpret_cast<sockaddr*>(&ss), slen);
    if (k <= 0) { r.err = "sendto " + std::to_string(WSAGetLastError()); break; }
    r.sent += static_cast<uint64_t>(k);
    r.queries++;
    const int g = recvfrom(s, buf, sizeof(buf), 0, nullptr, nullptr);
    if (g > 0) { r.recvd += static_cast<uint64_t>(g); r.answers++; }
  }
  closesocket(s);
  r.ok = r.queries == queries && r.answers > 0;
  if (!r.ok && r.err.empty()) r.err = "answers " + std::to_string(r.answers) + "/" + std::to_string(r.queries);
  return r;
}

// Loopback TCP transfer inside this process: server thread + client.
uint64_t LoopTcp(int family, const char* addr, uint64_t bytes, int chunk, std::string* err) {
  SOCKET ls = socket(family, SOCK_STREAM, IPPROTO_TCP);
  sockaddr_storage ss{};
  int slen = 0;
  if (family == AF_INET) {
    auto* a = reinterpret_cast<sockaddr_in*>(&ss);
    a->sin_family = AF_INET;
    inet_pton(AF_INET, addr, &a->sin_addr);
    slen = sizeof(sockaddr_in);
  } else {
    auto* a = reinterpret_cast<sockaddr_in6*>(&ss);
    a->sin6_family = AF_INET6;
    inet_pton(AF_INET6, addr, &a->sin6_addr);
    slen = sizeof(sockaddr_in6);
  }
  if (bind(ls, reinterpret_cast<sockaddr*>(&ss), slen) != 0 || listen(ls, 1) != 0) {
    *err = "bind/listen " + std::to_string(WSAGetLastError());
    closesocket(ls);
    return 0;
  }
  getsockname(ls, reinterpret_cast<sockaddr*>(&ss), &slen);
  std::atomic<uint64_t> got{0};
  std::thread srv([&] {
    SOCKET c = accept(ls, nullptr, nullptr);
    if (c == INVALID_SOCKET) return;
    std::vector<char> b(1 << 16);
    for (;;) {
      const int k = recv(c, b.data(), static_cast<int>(b.size()), 0);
      if (k <= 0) break;
      got += static_cast<uint64_t>(k);
    }
    closesocket(c);
  });
  SOCKET c = socket(family, SOCK_STREAM, IPPROTO_TCP);
  uint64_t sent = 0;
  if (connect(c, reinterpret_cast<sockaddr*>(&ss), slen) == 0) {
    std::vector<char> b(static_cast<size_t>(chunk), 'x');
    while (sent < bytes) {
      const int n = static_cast<int>(std::min<uint64_t>(bytes - sent, static_cast<uint64_t>(chunk)));
      const int k = send(c, b.data(), n, 0);
      if (k <= 0) break;
      sent += static_cast<uint64_t>(k);
    }
  } else {
    *err = "connect " + std::to_string(WSAGetLastError());
  }
  shutdown(c, SD_SEND);
  closesocket(c);
  srv.join();
  closesocket(ls);
  return sent;
}

uint64_t LoopUdp(uint64_t bytes, int dgram) {
  SOCKET r = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  inet_pton(AF_INET, "127.0.0.1", &a.sin_addr);
  int alen = sizeof(a);
  bind(r, reinterpret_cast<sockaddr*>(&a), alen);
  getsockname(r, reinterpret_cast<sockaddr*>(&a), &alen);
  int rcvbuf = 8 << 20;
  setsockopt(r, SOL_SOCKET, SO_RCVBUF, reinterpret_cast<const char*>(&rcvbuf), sizeof(rcvbuf));
  DWORD to = 300;
  setsockopt(r, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&to), sizeof(to));
  std::atomic<bool> stop{false};
  std::thread rx([&] {
    std::vector<char> b(65536);
    while (!stop) recvfrom(r, b.data(), static_cast<int>(b.size()), 0, nullptr, nullptr);
  });
  SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  std::vector<char> b(static_cast<size_t>(dgram), 'u');
  uint64_t sent = 0;
  while (sent < bytes) {
    const int k = sendto(s, b.data(), dgram, 0, reinterpret_cast<sockaddr*>(&a), alen);
    if (k <= 0) break;
    sent += static_cast<uint64_t>(k);
  }
  SleepMs(500);
  stop = true;
  rx.join();
  closesocket(s);
  closesocket(r);
  return sent;
}

std::string FirstNicV4() {
  std::string out;
  PMIB_UNICASTIPADDRESS_TABLE t = nullptr;
  if (GetUnicastIpAddressTable(AF_INET, &t) == NO_ERROR && t != nullptr) {
    for (ULONG i = 0; i < t->NumEntries && out.empty(); ++i) {
      const auto& a = t->Table[i].Address.Ipv4.sin_addr;
      const uint8_t* b = reinterpret_cast<const uint8_t*>(&a);
      if (b[0] == 127 || (b[0] == 169 && b[1] == 254)) continue;
      char s[32];
      inet_ntop(AF_INET, &a, s, sizeof(s));
      out = s;
    }
    FreeMibTable(t);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Child processes
// ---------------------------------------------------------------------------
struct Child {
  PROCESS_INFORMATION pi{};
  HANDLE outRead = nullptr;
  bool ok = false;
  std::string output;
};

Child Spawn(const std::string& cmd, bool capture) {
  Child c;
  SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
  HANDLE outWrite = nullptr;
  STARTUPINFOA si{};
  si.cb = sizeof(si);
  if (capture) {
    CreatePipe(&c.outRead, &outWrite, &sa, 0);
    SetHandleInformation(c.outRead, HANDLE_FLAG_INHERIT, 0);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdOutput = outWrite;
    si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
    si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
  }
  std::vector<char> line(cmd.begin(), cmd.end());
  line.push_back('\0');
  c.ok = CreateProcessA(nullptr, line.data(), nullptr, nullptr, capture ? TRUE : FALSE, 0, nullptr,
                        nullptr, &si, &c.pi) != 0;
  if (outWrite) CloseHandle(outWrite);
  return c;
}

void Wait(Child& c, DWORD ms) {
  if (!c.ok) return;
  if (c.outRead) {
    char b[512];
    DWORD n = 0;
    while (ReadFile(c.outRead, b, sizeof(b), &n, nullptr) && n > 0) c.output.append(b, n);
    CloseHandle(c.outRead);
    c.outRead = nullptr;
  }
  if (WaitForSingleObject(c.pi.hProcess, ms) != WAIT_OBJECT_0) TerminateProcess(c.pi.hProcess, 9);
  CloseHandle(c.pi.hProcess);
  CloseHandle(c.pi.hThread);
}

std::string SelfPath() {
  char p[MAX_PATH * 2];
  GetModuleFileNameA(nullptr, p, sizeof(p));
  return p;
}

// ---------------------------------------------------------------------------
// Child modes
// ---------------------------------------------------------------------------
void Relay(SOCKET a, SOCKET b) {
  std::vector<char> buf(1 << 16);
  for (;;) {
    const int k = recv(a, buf.data(), static_cast<int>(buf.size()), 0);
    if (k <= 0) break;
    uint64_t s = 0;
    if (!SendAll(b, buf.data(), static_cast<size_t>(k), &s)) break;
  }
  shutdown(b, SD_SEND);
}

int ProxyMain(int port) {
  SOCKET ls = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_port = htons(static_cast<u_short>(port));
  inet_pton(AF_INET, "127.0.0.1", &a.sin_addr);
  if (bind(ls, reinterpret_cast<sockaddr*>(&a), sizeof(a)) != 0 || listen(ls, 8) != 0) return 2;
  for (;;) {  // serves until killed
    SOCKET c = accept(ls, nullptr, nullptr);
    if (c == INVALID_SOCKET) return 3;
    std::thread([c] {
      std::string req;
      char b[4096];
      while (req.find("\r\n\r\n") == std::string::npos) {
        const int k = recv(c, b, sizeof(b), 0);
        if (k <= 0) { closesocket(c); return; }
        req.append(b, static_cast<size_t>(k));
      }
      // CONNECT host:port HTTP/1.1
      std::string target;
      if (req.rfind("CONNECT ", 0) == 0) target = req.substr(8, req.find(' ', 8) - 8);
      const size_t colon = target.rfind(':');
      std::string err;
      SOCKET u = colon == std::string::npos
                     ? INVALID_SOCKET
                     : ConnectHost(target.substr(0, colon), atoi(target.c_str() + colon + 1), AF_INET, &err);
      if (u == INVALID_SOCKET) { closesocket(c); return; }
      const char ok[] = "HTTP/1.1 200 Connection established\r\n\r\n";
      uint64_t s = 0;
      SendAll(c, ok, sizeof(ok) - 1, &s);
      std::thread t([c, u] { Relay(c, u); });
      Relay(u, c);
      t.join();
      closesocket(u);
      closesocket(c);
    }).detach();
  }
}

int BlastMain(uint64_t bytes, int chunk) {
  std::string err;
  const uint64_t n = LoopTcp(AF_INET, "127.0.0.1", bytes, chunk, &err);
  printf("%llu\n", static_cast<unsigned long long>(n));
  return n == bytes ? 0 : 1;
}

// ---------------------------------------------------------------------------
// Reporting
// ---------------------------------------------------------------------------
struct Sum {
  uint64_t send = 0, recv = 0, events = 0;
};

// Sum of a window for one pid (or every pid when pid == 0) filtered.
Sum Diff(const std::map<Key, Val>& a, const std::map<Key, Val>& b, uint32_t pid, int proto, int family,
         int local) {
  Sum s;
  for (const auto& kv : b) {
    const Key& k = kv.first;
    if (pid != 0 && k.pid != pid) continue;
    if (proto != 0 && k.proto != proto) continue;
    if (family != 0 && k.family != family) continue;
    if (local >= 0 && k.local != local) continue;
    Val before;
    auto it = a.find(k);
    if (it != a.end()) before = it->second;
    const uint64_t db = kv.second.bytes - before.bytes;
    (k.dir == 0 ? s.send : s.recv) += db;
    s.events += kv.second.events - before.events;
  }
  return s;
}

// Every pid with >= minBytes non-local bytes in the window.
std::string TopPids(const std::map<Key, Val>& a, const std::map<Key, Val>& b, uint64_t minBytes) {
  std::map<uint32_t, uint64_t> per;
  for (const auto& kv : b) {
    if (kv.first.local) continue;
    uint64_t before = 0;
    auto it = a.find(kv.first);
    if (it != a.end()) before = it->second.bytes;
    per[kv.first.pid] += kv.second.bytes - before;
  }
  std::string o = "[";
  bool first = true;
  for (const auto& kv : per) {
    if (kv.second < minBytes) continue;
    if (!first) o += ",";
    first = false;
    o += "{\"pid\":" + std::to_string(kv.first) + ",\"bytes\":" + std::to_string(kv.second) + "}";
  }
  return o + "]";
}

std::string PctStr(uint64_t got, uint64_t truth) {
  if (truth == 0) return "null";
  const double d = (static_cast<double>(got) - static_cast<double>(truth)) * 100.0 / static_cast<double>(truth);
  char b[32];
  snprintf(b, sizeof(b), "%.3f", d);
  return b;
}
double Pct(uint64_t got, uint64_t truth) {
  if (truth == 0) return 1e9;
  return (static_cast<double>(got) - static_cast<double>(truth)) * 100.0 / static_cast<double>(truth);
}

std::vector<std::string> g_results;
std::vector<std::string> g_summary;

void Record(const std::string& name, const std::string& verdict, const std::string& json,
            const std::string& line) {
  g_results.push_back("{\"test\":\"" + name + "\",\"verdict\":\"" + verdict + "\"," + json + "}");
  g_summary.push_back(verdict + "  " + name + "  " + line);
  printf("%s  %s  %s\n", verdict.c_str(), name.c_str(), line.c_str());
  fflush(stdout);
}

std::string LossJson(const LossStats& a, const LossStats& b) {
  return "\"etwLoss\":{\"eventsLost\":" + std::to_string(b.eventsLost - a.eventsLost) +
         ",\"realTimeBuffersLost\":" + std::to_string(b.rtBuffersLost - a.rtBuffersLost) +
         ",\"logBuffersLost\":" + std::to_string(b.logBuffersLost - a.logBuffersLost) + "}";
}
uint64_t LostIn(const LossStats& a, const LossStats& b) {
  return (b.eventsLost - a.eventsLost) + (b.rtBuffersLost - a.rtBuffersLost) + (b.logBuffersLost - a.logBuffersLost);
}

// Compare a measured window with a ground truth. Tolerance in percent.
std::string Judge(uint64_t lost, double dSend, double dRecv, double tol) {
  if (lost > 0) return "INCOMPLETE";
  return (std::fabs(dSend) <= tol && std::fabs(dRecv) <= tol) ? "PASS" : "FAILED";
}

const int kSettleMs = 3000;  // > FlushTimer + consumer latency

// ---------------------------------------------------------------------------
// GetIfTable2
// ---------------------------------------------------------------------------
struct IfRow {
  NET_LUID luid;
  NET_IFINDEX index;
  std::string desc, alias;
  ULONG type;
  bool hw, filter, endpoint, connector, up;
  ULONG64 inOct, outOct;
};

std::vector<IfRow> ReadIfs() {
  std::vector<IfRow> v;
  PMIB_IF_TABLE2 t = nullptr;
  if (GetIfTable2(&t) != NO_ERROR || t == nullptr) return v;
  for (ULONG i = 0; i < t->NumEntries; ++i) {
    const MIB_IF_ROW2& r = t->Table[i];
    IfRow x{};
    x.luid = r.InterfaceLuid;
    x.index = r.InterfaceIndex;
    char d[512];
    WideCharToMultiByte(CP_UTF8, 0, r.Description, -1, d, sizeof(d), nullptr, nullptr);
    x.desc = d;
    WideCharToMultiByte(CP_UTF8, 0, r.Alias, -1, d, sizeof(d), nullptr, nullptr);
    x.alias = d;
    x.type = r.Type;
    x.hw = r.InterfaceAndOperStatusFlags.HardwareInterface != 0;
    x.filter = r.InterfaceAndOperStatusFlags.FilterInterface != 0;
    x.endpoint = r.InterfaceAndOperStatusFlags.EndPointInterface != 0;
    x.connector = r.InterfaceAndOperStatusFlags.ConnectorPresent != 0;
    x.up = r.OperStatus == IfOperStatusUp;
    x.inOct = r.InOctets;
    x.outOct = r.OutOctets;
    v.push_back(x);
  }
  FreeMibTable(t);
  return v;
}

// Interfaces that carry a default route (IPv4 or IPv6).
std::set<NET_IFINDEX> DefaultRouteIfs() {
  std::set<NET_IFINDEX> out;
  PMIB_IPFORWARD_TABLE2 t = nullptr;
  if (GetIpForwardTable2(AF_UNSPEC, &t) == NO_ERROR && t != nullptr) {
    for (ULONG i = 0; i < t->NumEntries; ++i) {
      if (t->Table[i].DestinationPrefix.PrefixLength == 0) out.insert(t->Table[i].InterfaceIndex);
    }
    FreeMibTable(t);
  }
  return out;
}
// Interfaces that sit BELOW another interface in the NDIS stack (an SR-IOV
// VF under its synthetic NIC, a LWF's lower miniport, ...): never counted.
// Filter modules (LWFs) sit ABOVE their miniport in the stack table: a
// miniport under only filters is still the real interface (run 51011441953
// excluded the Hyper-V NIC that way), so a row counts only when its higher
// layer is not a filter.
std::set<NET_IFINDEX> LowerLayerIfs(const std::set<NET_IFINDEX>& filters) {
  std::set<NET_IFINDEX> out;
  PMIB_IFSTACK_TABLE t = nullptr;
  if (GetIfStackTable(&t) == NO_ERROR && t != nullptr) {
    for (ULONG i = 0; i < t->NumEntries; ++i) {
      if (t->Table[i].HigherLayerInterfaceIndex != 0 && t->Table[i].LowerLayerInterfaceIndex != 0 &&
          filters.count(t->Table[i].HigherLayerInterfaceIndex) == 0) {
        out.insert(t->Table[i].LowerLayerInterfaceIndex);
      }
    }
    FreeMibTable(t);
  }
  return out;
}

// v2 rule (after run 51010224459 double-counted the Azure accelerated-
// networking VF + its Hyper-V NIC): v1 AND carries a default route AND is
// not a lower layer of another interface.
bool SelectedV2(const IfRow& r, bool v1, const std::set<NET_IFINDEX>& defaults,
                const std::set<NET_IFINDEX>& lowers) {
  return v1 && defaults.count(r.index) != 0 && lowers.count(r.index) == 0;
}

// The first proposed rule for whole-network budgets: a real uplink only.
bool Selected(const IfRow& r) {
  const bool kind = r.type == IF_TYPE_ETHERNET_CSMACD || r.type == IF_TYPE_IEEE80211 ||
                    r.type == 243 /* WWANPP */ || r.type == 244 /* WWANPP2 */;
  const bool wintun = r.desc.find("Wintun") != std::string::npos;
  return kind && r.up && !r.filter && r.connector && !wintun && !r.endpoint;
}

// ---------------------------------------------------------------------------
// The suite
// ---------------------------------------------------------------------------
int RunMain(const std::string& reportPath) {
  SetConsoleCtrlHandler(CtrlHandler, TRUE);
  LoadLocalAddresses();
  const uint32_t self = GetCurrentProcessId();
  const std::string me = SelfPath();
  const char* host4 = "ipv4.download.thinkbroadband.com";
  const char* host6 = "ipv6.download.thinkbroadband.com";

  Session main;
  std::string err;
  const ULONG kBufKB = 64, kMin = 4, kMax = 64;  // the configuration a product would ship
  if (!main.Start(kSessionMain, kBufKB, kMin, kMax, &err)) {
    printf("BLOCKED  etw-session  %s\n", err.c_str());
    FILE* f = fopen(reportPath.c_str(), "wb");
    if (f) { fprintf(f, "{\"sessionError\":\"%s\"}\n", JsonEsc(err).c_str()); fclose(f); }
    return 2;
  }
  printf("ETW session %ls up (buffer %lu KB, %lu..%lu buffers)\n", kSessionMain, kBufKB, kMin, kMax);

  auto window = [&](const char* name, auto&& body) {
    (void)name;
    const auto a = Snapshot();
    const LossStats la = main.Query();
    body();
    SleepMs(kSettleMs);
    const auto b = Snapshot();
    const LossStats lb = main.Query();
    return std::make_tuple(a, b, la, lb);
  };

  // ---- IF + T1 tcp4 download (own socket) ----
  {
    const auto ifA = ReadIfs();
    HttpResult h;
    auto w = window("t1", [&] { h = Http(host4, "/20MB.zip", AF_INET, "GET", 0); });
    const auto ifB = ReadIfs();
    const auto& [a, b, la, lb] = w;
    const Sum s = Diff(a, b, self, 6, 4, 0);
    const Sum all = Diff(a, b, 0, 0, 0, 0);
    const uint64_t lost = LostIn(la, lb);
    if (!h.ok) {
      Record("T1 tcp4-download", "BLOCKED", "\"error\":\"" + JsonEsc(h.err) + "\"", h.err);
    } else {
      const std::string v = Judge(lost, Pct(s.send, h.sent), Pct(s.recv, h.recvd), 0.5);
      Record("T1 tcp4-download", v,
             "\"truthSent\":" + std::to_string(h.sent) + ",\"truthRecv\":" + std::to_string(h.recvd) +
                 ",\"etwSend\":" + std::to_string(s.send) + ",\"etwRecv\":" + std::to_string(s.recv) +
                 ",\"etwEvents\":" + std::to_string(s.events) + ",\"diffSendPct\":" + PctStr(s.send, h.sent) +
                 ",\"diffRecvPct\":" + PctStr(s.recv, h.recvd) + ",\"allNonLocalRecv\":" + std::to_string(all.recv) +
                 ",\"pids\":" + TopPids(a, b, 65536) + "," + LossJson(la, lb),
             "truth recv " + std::to_string(h.recvd) + " / etw " + std::to_string(s.recv) + " (" +
                 PctStr(s.recv, h.recvd) + "%), sent " + std::to_string(h.sent) + " / " + std::to_string(s.send));
      // interfaces
      std::string rows = "[";
      uint64_t selIn = 0, selOut = 0, sel2In = 0, sel2Out = 0;
      int nsel = 0, nsel2 = 0;
      const auto defaults = DefaultRouteIfs();
      std::set<NET_IFINDEX> filters;
      for (const auto& r : ifB) {
        if (r.filter) filters.insert(r.index);
      }
      const auto lowers = LowerLayerIfs(filters);
      for (size_t i = 0; i < ifB.size(); ++i) {
        const IfRow& r = ifB[i];
        uint64_t din = 0, dout = 0;
        for (const auto& p : ifA) {
          if (p.luid.Value == r.luid.Value) { din = r.inOct - p.inOct; dout = r.outOct - p.outOct; }
        }
        const bool sel = Selected(r);
        if (sel) { selIn += din; selOut += dout; nsel++; }
        const bool sel2 = SelectedV2(r, sel, defaults, lowers);
        if (sel2) { sel2In += din; sel2Out += dout; nsel2++; }
        if (i) rows += ",";
        rows += "{\"desc\":\"" + JsonEsc(r.desc) + "\",\"alias\":\"" + JsonEsc(r.alias) + "\",\"type\":" +
                std::to_string(r.type) + ",\"hw\":" + (r.hw ? "true" : "false") + ",\"filter\":" +
                (r.filter ? "true" : "false") + ",\"endpoint\":" + (r.endpoint ? "true" : "false") +
                ",\"connector\":" + (r.connector ? "true" : "false") + ",\"up\":" + (r.up ? "true" : "false") +
                ",\"dIn\":" + std::to_string(din) + ",\"dOut\":" + std::to_string(dout) + ",\"selected\":" +
                (sel ? "true" : "false") + ",\"defaultRoute\":" + (defaults.count(r.index) ? "true" : "false") +
                ",\"lowerLayer\":" + (lowers.count(r.index) ? "true" : "false") + ",\"selectedV2\":" +
                (sel2 ? "true" : "false") + "}";
      }
      rows += "]";
      // wire bytes >= payload; header overhead for a bulk TCP download is ~2-6 %
      const double over = Pct(selIn, h.recvd);
      const std::string iv = nsel == 1 && over >= 0.0 && over <= 8.0 ? "PASS" : "FAILED";
      const double over2 = Pct(sel2In, h.recvd);
      const std::string iv2 = nsel2 == 1 && over2 >= 0.0 && over2 <= 8.0 ? "PASS" : "FAILED";
      Record("IF2 getiftable2-stack-aware", iv2,
             "\"selectedCount\":" + std::to_string(nsel2) + ",\"selectedIn\":" + std::to_string(sel2In) +
                 ",\"selectedOut\":" + std::to_string(sel2Out) + ",\"truthRecv\":" + std::to_string(h.recvd) +
                 ",\"wireOverPayloadPct\":" + PctStr(sel2In, h.recvd),
             std::to_string(nsel2) + " selected, wire in " + std::to_string(sel2In) + " vs payload " +
                 std::to_string(h.recvd) + " (+" + PctStr(sel2In, h.recvd) + "%)");
      Record("IF getiftable2", iv,
             "\"selectedCount\":" + std::to_string(nsel) + ",\"selectedIn\":" + std::to_string(selIn) +
                 ",\"selectedOut\":" + std::to_string(selOut) + ",\"truthRecv\":" + std::to_string(h.recvd) +
                 ",\"wireOverPayloadPct\":" + PctStr(selIn, h.recvd) + ",\"interfaces\":" + rows,
             std::to_string(nsel) + " selected, wire in " + std::to_string(selIn) + " vs payload " +
                 std::to_string(h.recvd) + " (+" + PctStr(selIn, h.recvd) + "%)");
    }
  }

  // ---- T2 tcp4 upload ----
  {
    HttpResult h;
    const char* upHost = "speed.cloudflare.com";  // httpbin.org refused 5 MB (run 51010224459)
    auto w = window("t2", [&] { h = Http(upHost, "/__up", AF_INET, "POST", 10ull << 20); });
    const auto& [a, b, la, lb] = w;
    const Sum s = Diff(a, b, self, 6, 4, 0);
    if (!h.ok && h.sent < (10ull << 20)) {
      Record("T2 tcp4-upload", "BLOCKED", "\"error\":\"" + JsonEsc(h.err) + "\"", h.err);
    } else {
      const std::string v = Judge(LostIn(la, lb), Pct(s.send, h.sent), Pct(s.recv, h.recvd), 0.5);
      Record("T2 tcp4-upload", v,
             "\"truthSent\":" + std::to_string(h.sent) + ",\"truthRecv\":" + std::to_string(h.recvd) +
                 ",\"etwSend\":" + std::to_string(s.send) + ",\"etwRecv\":" + std::to_string(s.recv) +
                 ",\"diffSendPct\":" + PctStr(s.send, h.sent) + ",\"diffRecvPct\":" + PctStr(s.recv, h.recvd) +
                 ",\"httpStatus\":" + std::to_string(h.status) + "," + LossJson(la, lb),
             "truth sent " + std::to_string(h.sent) + " / etw " + std::to_string(s.send) + " (" +
                 PctStr(s.send, h.sent) + "%)");
    }
  }

  // ---- T3 tcp6 download ----
  {
    HttpResult h;
    auto w = window("t3", [&] { h = Http(host6, "/10MB.zip", AF_INET6, "GET", 0); });
    const auto& [a, b, la, lb] = w;
    const Sum s = Diff(a, b, self, 6, 6, 0);
    if (!h.ok) {
      Record("T3 tcp6-download", "BLOCKED", "\"error\":\"" + JsonEsc(h.err) + "\"",
             "no IPv6 path on this runner: " + h.err);
    } else {
      const std::string v = Judge(LostIn(la, lb), Pct(s.send, h.sent), Pct(s.recv, h.recvd), 0.5);
      Record("T3 tcp6-download", v,
             "\"truthRecv\":" + std::to_string(h.recvd) + ",\"etwRecv\":" + std::to_string(s.recv) +
                 ",\"diffRecvPct\":" + PctStr(s.recv, h.recvd) + "," + LossJson(la, lb),
             "truth " + std::to_string(h.recvd) + " / etw " + std::to_string(s.recv));
    }
  }

  // ---- T4 / T5 UDP DNS ----
  for (int v6 = 0; v6 <= 1; ++v6) {
    DnsResult d;
    auto w = window("dns", [&] {
      d = v6 ? DnsBurst("2606:4700:4700::1111", AF_INET6, 200) : DnsBurst("1.1.1.1", AF_INET, 200);
    });
    const auto& [a, b, la, lb] = w;
    const Sum s = Diff(a, b, self, 17, v6 ? 6 : 4, 0);
    const char* name = v6 ? "T5 udp6-dns" : "T4 udp4-dns";
    if (!d.ok) {
      Record(name, "BLOCKED",
             "\"error\":\"" + JsonEsc(d.err) + "\",\"etwSend\":" + std::to_string(s.send) + ",\"truthSent\":" +
                 std::to_string(d.sent),
             d.err);
    } else {
      // UDP payloads are exact: no tolerance
      const std::string v = Judge(LostIn(la, lb), Pct(s.send, d.sent), Pct(s.recv, d.recvd), 0.0);
      Record(name, v,
             "\"queries\":" + std::to_string(d.queries) + ",\"answers\":" + std::to_string(d.answers) +
                 ",\"truthSent\":" + std::to_string(d.sent) + ",\"truthRecv\":" + std::to_string(d.recvd) +
                 ",\"etwSend\":" + std::to_string(s.send) + ",\"etwRecv\":" + std::to_string(s.recv) +
                 ",\"etwEvents\":" + std::to_string(s.events) + "," + LossJson(la, lb),
             "sent " + std::to_string(d.sent) + "/" + std::to_string(s.send) + ", recv " + std::to_string(d.recvd) +
                 "/" + std::to_string(s.recv));
    }
  }

  // ---- T6 child attribution (curl.exe) ----
  {
    Child c;
    auto w = window("t6", [&] {
      c = Spawn(std::string("curl.exe -s -o NUL -w \"%{size_download} %{size_header} %{size_request}\" http://") +
                    host4 + "/10MB.zip",
                true);
      Wait(c, 120000);
    });
    const auto& [a, b, la, lb] = w;
    const uint32_t cpid = c.pi.dwProcessId;
    const Sum s = Diff(a, b, cpid, 6, 4, 0);
    const Sum mine = Diff(a, b, self, 0, 0, 0);
    unsigned long long dl = 0, hdr = 0, rq = 0;
    if (!c.ok || sscanf(c.output.c_str(), "%llu %llu %llu", &dl, &hdr, &rq) != 3 || dl == 0) {
      Record("T6 child-attribution", "BLOCKED", "\"error\":\"curl failed\"", "curl.exe failed: " + c.output);
    } else {
      const uint64_t truth = dl + hdr;
      const std::string v = Judge(LostIn(la, lb), 0.0, Pct(s.recv, truth), 0.5);
      const std::string v2 = (v == "PASS" && mine.recv + mine.send < 65536) ? "PASS" : v == "PASS" ? "FAILED" : v;
      Record("T6 child-attribution", v2,
             "\"childPid\":" + std::to_string(cpid) + ",\"curlBody\":" + std::to_string(dl) + ",\"curlHeaders\":" +
                 std::to_string(hdr) + ",\"curlRequest\":" + std::to_string(rq) + ",\"etwRecvChild\":" +
                 std::to_string(s.recv) + ",\"etwSendChild\":" + std::to_string(s.send) + ",\"diffRecvPct\":" +
                 PctStr(s.recv, truth) + ",\"probeOwnBytes\":" + std::to_string(mine.recv + mine.send) +
                 ",\"pids\":" + TopPids(a, b, 65536) + "," + LossJson(la, lb),
             "curl pid " + std::to_string(cpid) + ": truth " + std::to_string(truth) + " / etw " +
                 std::to_string(s.recv) + " (" + PctStr(s.recv, truth) + "%), probe itself " +
                 std::to_string(mine.recv + mine.send) + " B");
    }
  }

  // ---- T7 loopback classification ----
  {
    const std::string nic = FirstNicV4();
    std::string e1, e2, e3;
    uint64_t lo4 = 0, lo6 = 0, nicb = 0, udpb = 0;
    auto w = window("t7", [&] {
      lo4 = LoopTcp(AF_INET, "127.0.0.1", 200ull << 20, 65536, &e1);
      lo6 = LoopTcp(AF_INET6, "::1", 50ull << 20, 65536, &e2);
      if (!nic.empty()) nicb = LoopTcp(AF_INET, nic.c_str(), 50ull << 20, 65536, &e3);
      udpb = LoopUdp(10ull << 20, 1200);
    });
    const auto& [a, b, la, lb] = w;
    const Sum loc = Diff(a, b, self, 0, 0, 1);
    const Sum rem = Diff(a, b, self, 0, 0, 0);
    const uint64_t moved = lo4 + lo6 + nicb + udpb;
    // local side sees each byte twice (send + recv) when both ends are here
    const bool clean = rem.send + rem.recv < 65536;
    const std::string v = LostIn(la, lb) > 0 ? "INCOMPLETE" : clean ? "PASS" : "FAILED";
    Record("T7 loopback", v,
           "\"tcp127\":" + std::to_string(lo4) + ",\"tcp6lo\":" + std::to_string(lo6) + ",\"tcpOwnNic\":" +
               std::to_string(nicb) + ",\"ownNic\":\"" + nic + "\",\"udp127\":" + std::to_string(udpb) +
               ",\"etwLocalSend\":" + std::to_string(loc.send) + ",\"etwLocalRecv\":" + std::to_string(loc.recv) +
               ",\"etwNonLocal\":" + std::to_string(rem.send + rem.recv) + ",\"moved\":" + std::to_string(moved) +
               ",\"errors\":\"" + JsonEsc(e1 + " " + e2 + " " + e3) + "\"," + LossJson(la, lb),
           "moved " + std::to_string(moved) + " B locally; booked local send " + std::to_string(loc.send) +
               ", non-local " + std::to_string(rem.send + rem.recv) + " B");
  }

  // ---- T8 overhead separation (CONNECT relay child = core stand-in) ----
  {
    const int port = 18931;
    Child relay = Spawn("\"" + me + "\" proxy " + std::to_string(port), false);
    SleepMs(800);
    Child c;
    auto w = window("t8", [&] {
      c = Spawn(std::string("curl.exe -s -p -x http://127.0.0.1:") + std::to_string(port) +
                    " -o NUL -w \"%{size_download} %{size_header}\" http://" + host4 + "/10MB.zip",
                true);
      Wait(c, 120000);
    });
    const auto& [a, b, la, lb] = w;
    const uint32_t rpid = relay.pi.dwProcessId, cpid = c.pi.dwProcessId;
    TerminateProcess(relay.pi.hProcess, 0);
    Wait(relay, 5000);
    const Sum rel = Diff(a, b, rpid, 0, 0, 0);
    const Sum app = Diff(a, b, cpid, 0, 0, 0);
    const Sum appLocal = Diff(a, b, cpid, 0, 0, 1);
    unsigned long long dl = 0, hdr = 0;
    if (!relay.ok || !c.ok || sscanf(c.output.c_str(), "%llu %llu", &dl, &hdr) != 2 || dl == 0) {
      Record("T8 overhead", "BLOCKED", "\"error\":\"relay/curl failed\"", "relay or curl failed: " + c.output);
    } else {
      const uint64_t truth = dl;  // + tunnel headers: relay recv >= body
      const bool ok = app.send + app.recv < 65536 && rel.recv >= truth && Pct(rel.recv, truth) < 1.0;
      const std::string v = LostIn(la, lb) > 0 ? "INCOMPLETE" : ok ? "PASS" : "FAILED";
      Record("T8 overhead", v,
             "\"relayPid\":" + std::to_string(rpid) + ",\"appPid\":" + std::to_string(cpid) + ",\"body\":" +
                 std::to_string(dl) + ",\"relayNonLocalRecv\":" + std::to_string(rel.recv) +
                 ",\"relayNonLocalSend\":" + std::to_string(rel.send) + ",\"appNonLocal\":" +
                 std::to_string(app.send + app.recv) + ",\"appLocalRecv\":" + std::to_string(appLocal.recv) + "," +
                 LossJson(la, lb),
             "relay(core) non-local recv " + std::to_string(rel.recv) + " for body " + std::to_string(dl) +
                 "; app non-local " + std::to_string(app.send + app.recv) + " B (local " +
                 std::to_string(appLocal.recv) + ")");
    }
  }

  // ---- T9 heavy load ----
  {
    FILETIME c0, e0, k0, u0, c1, e1, k1, u1;
    GetProcessTimes(GetCurrentProcess(), &c0, &e0, &k0, &u0);
    PROCESS_MEMORY_COUNTERS pm0{};
    GetProcessMemoryInfo(GetCurrentProcess(), &pm0, sizeof(pm0));
    const uint64_t ev0 = g_events_net.load();
    const int64_t t0 = NowMs();
    HttpResult h;
    std::vector<Child> curls;
    Child blaster;
    auto w = window("t9", [&] {
      blaster = Spawn("\"" + me + "\" blast " + std::to_string(3ull << 30) + " 1024", false);
      for (int i = 0; i < 4; ++i) {
        curls.push_back(Spawn(std::string("curl.exe -s -o NUL http://") + host4 + "/50MB.zip", false));
      }
      SleepMs(500);
      h = Http(host4, "/20MB.zip", AF_INET, "GET", 0);
      for (auto& c : curls) Wait(c, 180000);
      Wait(blaster, 180000);
    });
    const int64_t t1 = NowMs();
    GetProcessTimes(GetCurrentProcess(), &c1, &e1, &k1, &u1);
    PROCESS_MEMORY_COUNTERS pm1{};
    GetProcessMemoryInfo(GetCurrentProcess(), &pm1, sizeof(pm1));
    auto ft = [](const FILETIME& f) {
      return (static_cast<uint64_t>(f.dwHighDateTime) << 32) | f.dwLowDateTime;
    };
    const double cpuMs = static_cast<double>((ft(k1) - ft(k0)) + (ft(u1) - ft(u0))) / 10000.0;
    const double wallMs = static_cast<double>(t1 - t0);
    SYSTEM_INFO si;
    GetSystemInfo(&si);
    const double cpuPctOneCore = cpuMs * 100.0 / wallMs;
    const uint64_t evs = g_events_net.load() - ev0;
    const auto& [a, b, la, lb] = w;
    const Sum s = Diff(a, b, self, 6, 4, 0);
    const uint64_t lost = LostIn(la, lb);
    std::string v;
    if (!h.ok) v = "BLOCKED";
    else if (lost > 0) v = "INCOMPLETE";
    else v = std::fabs(Pct(s.recv, h.recvd)) <= 0.5 ? "PASS" : "FAILED";
    char cpu[64];
    snprintf(cpu, sizeof(cpu), "%.1f", cpuPctOneCore);
    Record("T9 heavy", v,
           "\"truthRecv\":" + std::to_string(h.recvd) + ",\"etwRecv\":" + std::to_string(s.recv) +
               ",\"diffRecvPct\":" + PctStr(s.recv, h.recvd) + ",\"netEvents\":" + std::to_string(evs) +
               ",\"eventsPerSec\":" + std::to_string(static_cast<uint64_t>(evs * 1000.0 / wallMs)) +
               ",\"probeCpuPctOfOneCore\":" + cpu + ",\"cores\":" + std::to_string(si.dwNumberOfProcessors) +
               ",\"wallMs\":" + std::to_string(static_cast<int64_t>(wallMs)) + ",\"peakWorkingSetMB\":" +
               std::to_string(pm1.PeakWorkingSetSize >> 20) + ",\"workingSetBeforeMB\":" +
               std::to_string(pm0.WorkingSetSize >> 20) + ",\"workingSetAfterMB\":" +
               std::to_string(pm1.WorkingSetSize >> 20) + "," + LossJson(la, lb),
           std::to_string(evs) + " events (" + std::to_string(static_cast<uint64_t>(evs * 1000.0 / wallMs)) +
               "/s), probe CPU " + cpu + "% of one core, peak WS " + std::to_string(pm1.PeakWorkingSetSize >> 20) +
               " MB, lost " + std::to_string(lost) + ", ground truth diff " + PctStr(s.recv, h.recvd) + "%");
  }

  const LossStats finalMain = main.Query();
  main.Stop();

  // ---- T10 tiny buffers: loss must be DETECTED ----
  {
    Session tiny;
    std::string terr;
    if (!tiny.Start(kSessionTiny, 4, 2, 2, &terr)) {
      Record("T10 tiny-buffers", "BLOCKED", "\"error\":\"" + JsonEsc(terr) + "\"", terr);
    } else {
      const LossStats la = tiny.Query();
      Child blaster = Spawn("\"" + me + "\" blast " + std::to_string(1ull << 30) + " 64", false);
      Wait(blaster, 180000);
      SleepMs(kSettleMs);
      const LossStats lb = tiny.Query();
      tiny.Stop();
      const uint64_t lost = LostIn(la, lb);
      Record("T10 tiny-buffers", lost > 0 ? "PASS" : "FAILED",
             "\"bufferKB\":" + std::to_string(lb.bufferKB) + ",\"buffers\":" + std::to_string(lb.maxBuffers) + "," +
                 LossJson(la, lb),
             lost > 0 ? "starved session reported " + std::to_string(lost) + " lost (detection works)"
                      : "starved session reported NO loss (detection not proven)");
    }
  }

  // ---- cleanup audit ----
  const bool mainGone = !QuerySession(kSessionMain).ok;
  const bool tinyGone = !QuerySession(kSessionTiny).ok;
  Record("cleanup", mainGone && tinyGone ? "PASS" : "FAILED",
         std::string("\"mainSessionGone\":") + (mainGone ? "true" : "false") + ",\"tinySessionGone\":" +
             (tinyGone ? "true" : "false"),
         mainGone && tinyGone ? "no AETHONE ETW session left" : "a session is still running");

  // ---- report ----
  std::ostringstream o;
  o << "{\"probe\":\"aethone-sdm-s0\",\"decodeMode\":" << g_decode_mode.load()
    << ",\"eventsTotal\":" << g_events_total.load() << ",\"netEvents\":" << g_events_net.load()
    << ",\"decodeFailures\":" << g_decode_fail.load() << ",\"headerPidDiffers\":" << g_hdr_pid_differs.load()
    << ",\"retransmitEvents\":" << g_retransmit.load() << ",\"session\":{\"bufferKB\":" << finalMain.bufferKB
    << ",\"min\":" << finalMain.minBuffers << ",\"max\":" << finalMain.maxBuffers
    << ",\"buffersWritten\":" << finalMain.buffersWritten << ",\"eventsLost\":" << finalMain.eventsLost
    << ",\"realTimeBuffersLost\":" << finalMain.rtBuffersLost << "},\"results\":[";
  for (size_t i = 0; i < g_results.size(); ++i) o << (i ? "," : "") << g_results[i];
  o << "]}\n";
  FILE* f = fopen(reportPath.c_str(), "wb");
  if (f) {
    fputs(o.str().c_str(), f);
    fclose(f);
  }
  printf("\n==== S0 summary ====\n");
  for (const auto& l : g_summary) printf("%s\n", l.c_str());
  printf("decode mode %d, decode failures %llu, header pid differs %llu\n", g_decode_mode.load(),
         static_cast<unsigned long long>(g_decode_fail.load()),
         static_cast<unsigned long long>(g_hdr_pid_differs.load()));
  return mainGone && tinyGone ? 0 : 1;
}

}  // namespace

int main(int argc, char** argv) {
  WSADATA wsa;
  WSAStartup(MAKEWORD(2, 2), &wsa);
  if (argc >= 3 && strcmp(argv[1], "proxy") == 0) return ProxyMain(atoi(argv[2]));
  if (argc >= 4 && strcmp(argv[1], "blast") == 0) {
    return BlastMain(strtoull(argv[2], nullptr, 10), atoi(argv[3]));
  }
  if (argc >= 3 && strcmp(argv[1], "run") == 0) return RunMain(argv[2]);
  fprintf(stderr, "usage: etw_probe run <report.json> | proxy <port> | blast <bytes> <chunk>\n");
  return 64;
}
