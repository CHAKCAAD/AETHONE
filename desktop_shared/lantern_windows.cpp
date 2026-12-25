// AETHONE round 32 — Lantern on Windows (see lantern_windows.h).
#ifdef _WIN32

#include "lantern_windows.h"

#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <bcrypt.h>

#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "desktop_engine.h"
#include "lantern_text.h"

#ifndef BCRYPT_SUCCESS
#define BCRYPT_SUCCESS(s) (((NTSTATUS)(s)) >= 0)
#endif

namespace aethone {
namespace lantern {
namespace {

std::wstring Wide(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int need = MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                       static_cast<int>(s.size()), nullptr, 0);
  if (need <= 0) return std::wstring();
  std::wstring w(static_cast<size_t>(need), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0],
                      need);
  return w;
}

bool FileExists(const std::string& path) {
  if (path.empty()) return false;
  const DWORD a = GetFileAttributesW(Wide(path).c_str());
  return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

// mkdir -p (UTF-8 path, '\\' or '/').
void MakeDirs(const std::string& path) {
  std::wstring w = Wide(path);
  for (wchar_t& c : w) {
    if (c == L'/') c = L'\\';
  }
  for (size_t i = 1; i <= w.size(); ++i) {
    if (i == w.size() || w[i] == L'\\') {
      const std::wstring part = w.substr(0, i);
      if (part.size() == 2 && part[1] == L':') continue;  // "C:"
      CreateDirectoryW(part.c_str(), nullptr);
    }
  }
}

bool EnsureWinsock() {
  static std::once_flag once;
  static bool ok = false;
  std::call_once(once, [] {
    WSADATA data;
    ok = WSAStartup(MAKEWORD(2, 2), &data) == 0;
  });
  return ok;
}

// A free loopback port (the sidecar binds it a moment later; the token
// still guards every request — the Kotlin freeLoopbackPort twin).
int FreeLoopbackPort() {
  if (!EnsureWinsock()) return 0;
  SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) return 0;
  sockaddr_in a = {};
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  a.sin_port = 0;
  int port = 0;
  if (bind(s, reinterpret_cast<sockaddr*>(&a), sizeof(a)) == 0) {
    int len = sizeof(a);
    if (getsockname(s, reinterpret_cast<sockaddr*>(&a), &len) == 0) {
      port = ntohs(a.sin_port);
    }
  }
  closesocket(s);
  return port;
}

std::string RandomToken() {
  unsigned char bytes[24] = {};
  if (!BCRYPT_SUCCESS(BCryptGenRandom(nullptr, bytes, sizeof(bytes),
                                      BCRYPT_USE_SYSTEM_PREFERRED_RNG))) {
    return std::string();
  }
  return HexToken(bytes, sizeof(bytes));
}

// ---- the running sidecar ---------------------------------------------------

std::mutex g_lifecycle;  // serializes Start/Stop (held for seconds)
std::mutex g_mu;         // guards the fields below (held briefly)
HANDLE g_proc = nullptr;
HANDLE g_job = nullptr;
int g_port = 0;
int g_ctl_port = 0;
std::string g_token;
uint64_t g_generation = 0;  // bumps per start: a stale reader stays silent
bool g_has_exit = false;
DWORD g_last_exit = 0;
std::string g_state;
std::string g_last_line;
std::string g_error;

// Forwards the sidecar's output into the core log and follows its markers.
void ReaderLoop(HANDLE pipe, uint64_t generation) {
  std::string pending;
  char buf[4096];
  for (;;) {
    DWORD n = 0;
    if (!ReadFile(pipe, buf, sizeof(buf), &n, nullptr) || n == 0) break;
    fwrite(buf, 1, n, stderr);
    fflush(stderr);
    pending.append(buf, n);
    size_t nl;
    while ((nl = pending.find('\n')) != std::string::npos) {
      std::string line = pending.substr(0, nl);
      pending.erase(0, nl + 1);
      while (!line.empty() && (line.back() == '\r' || line.back() == ' ')) {
        line.pop_back();
      }
      if (line.empty()) continue;
      std::string err;
      const std::string state = ParseStateLine(line, &err);
      std::lock_guard<std::mutex> lock(g_mu);
      if (generation != g_generation) continue;
      if (line.size() > 400) line = line.substr(0, 400);
      g_last_line = line;
      if (!state.empty()) {
        g_state = state;
        if (state == "failed") g_error = err;
      }
    }
    if (pending.size() > 64 * 1024) pending.clear();  // no newline: drop
  }
  CloseHandle(pipe);
}

// One control round trip against an explicit port/token (Stop() uses it
// after it has already detached the process from the globals).
bool ControlAt(int port, const std::string& token, const std::string& method,
               const std::string& path, const std::string& body,
               DWORD timeoutMs, std::string* reply, std::string* err) {
  if (!EnsureWinsock()) {
    *err = "WSAStartup failed";
    return false;
  }
  SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) {
    *err = "socket() failed";
    return false;
  }
  sockaddr_in a = {};
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  a.sin_port = htons(static_cast<u_short>(port));
  // Bounded connect (3 s, the Kotlin connect timeout).
  u_long nb = 1;
  ioctlsocket(s, static_cast<long>(FIONBIO), &nb);
  connect(s, reinterpret_cast<sockaddr*>(&a), sizeof(a));
  fd_set wr, ex;
  FD_ZERO(&wr);
  FD_ZERO(&ex);
  FD_SET(s, &wr);
  FD_SET(s, &ex);
  timeval tv = {3, 0};
  const int ready = select(0, nullptr, &wr, &ex, &tv);
  if (ready <= 0 || FD_ISSET(s, &ex)) {
    closesocket(s);
    *err = "the Lantern control socket did not answer";
    return false;
  }
  nb = 0;
  ioctlsocket(s, static_cast<long>(FIONBIO), &nb);
  const DWORD to = timeoutMs;
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&to),
             sizeof(to));
  setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, reinterpret_cast<const char*>(&to),
             sizeof(to));
  const std::string line = BuildControlRequest(token, method, path, body);
  size_t sent = 0;
  while (sent < line.size()) {
    const int k = send(s, line.data() + sent,
                       static_cast<int>(line.size() - sent), 0);
    if (k <= 0) {
      closesocket(s);
      *err = "the Lantern control request could not be sent";
      return false;
    }
    sent += static_cast<size_t>(k);
  }
  std::string in;
  char buf[4096];
  for (;;) {
    const int k = recv(s, buf, sizeof(buf), 0);
    if (k <= 0) break;
    in.append(buf, static_cast<size_t>(k));
    if (in.find('\n') != std::string::npos) break;
    if (in.size() > 4 * 1024 * 1024) break;
  }
  closesocket(s);
  const size_t nl = in.find('\n');
  if (nl != std::string::npos) in.resize(nl);
  if (in.empty()) {
    *err = "empty Lantern control reply";
    return false;
  }
  *reply = in;
  return true;
}

void StopLocked() {
  HANDLE proc = nullptr;
  HANDLE job = nullptr;
  int ctl = 0;
  std::string token;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    proc = g_proc;
    job = g_job;
    ctl = g_ctl_port;
    token = g_token;
    g_proc = nullptr;
    g_job = nullptr;
    g_port = 0;
    g_ctl_port = 0;
    g_token.clear();
  }
  if (proc == nullptr) {
    if (job != nullptr) CloseHandle(job);
    return;
  }
  if (WaitForSingleObject(proc, 0) == WAIT_TIMEOUT) {
    // Graceful: the sidecar shuts Radiance down cleanly (SIGTERM twin).
    std::string reply, err;
    if (ctl > 0) {
      ControlAt(ctl, token, "POST", "/shutdown", "", 2000, &reply, &err);
    }
    if (WaitForSingleObject(proc, 3000) != WAIT_OBJECT_0) {
      TerminateProcess(proc, 1);
      WaitForSingleObject(proc, 2000);
    }
  }
  DWORD code = 0;
  const bool got = GetExitCodeProcess(proc, &code) != 0 && code != STILL_ACTIVE;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    g_has_exit = got;
    g_last_exit = code;
  }
  CloseHandle(proc);
  // Kill-on-close: anything the sidecar left behind dies with the handle.
  if (job != nullptr) CloseHandle(job);
  fprintf(stderr, "lantern: sidecar stopped (exit %lu)\n",
          static_cast<unsigned long>(code));
}

}  // namespace

std::string Start(const WinStartOptions& o) {
  std::lock_guard<std::mutex> life(g_lifecycle);
  StopLocked();
  const std::string exe = Paths().lanternBin;
  if (!FileExists(exe)) {
    return std::string(kLanternExe) + " is not packaged in this build (" +
           exe + ")";
  }
  StartArgs a;
  a.exe = exe;
  a.dataDir = o.dataDir.empty() ? Paths().filesDir + "\\lantern" : o.dataDir;
  a.logDir = a.dataDir + "\\logs";
  MakeDirs(a.dataDir);
  MakeDirs(a.logDir);
  a.socksPort = o.port > 0 ? o.port : kDefaultSocksPort;
  a.controlPort = FreeLoopbackPort();
  if (a.controlPort <= 0) return "no free loopback port for the Lantern control socket";
  a.controlToken = RandomToken();
  if (a.controlToken.empty()) return "BCryptGenRandom failed (control token)";
  a.locale = o.locale;
  a.connectTimeout = o.connectTimeout;
  a.location = o.location;
  if (FileExists(o.routesFile)) a.routesFile = o.routesFile;
  if (FileExists(o.socksAuthFile)) a.socksAuthFile = o.socksAuthFile;
  // S3.10 (item 16) — «Lantern over WARP»: the sidecar's only dials go to
  // the loopback WARP listener (never the TUN), so the physical bypass is
  // not used (the sidecar refuses the two together).
  a.upstreamSocks = NormalizeUpstream(o.upstreamSocks);
  if (!o.upstreamSocks.empty() && a.upstreamSocks.empty()) {
    return "the Lantern upstream must be a 127.0.0.1:<port> listener";
  }
  a.bypassPhysical = a.upstreamSocks.empty();

  // The stdout/stderr pipe: the read end stays private, the write end is
  // the ONLY handle the child inherits.
  SECURITY_ATTRIBUTES sa = {sizeof(sa), nullptr, TRUE};
  HANDLE rd = nullptr, wr = nullptr;
  if (!CreatePipe(&rd, &wr, &sa, 64 * 1024)) return "CreatePipe failed";
  SetHandleInformation(rd, HANDLE_FLAG_INHERIT, 0);

  SIZE_T attr_size = 0;
  InitializeProcThreadAttributeList(nullptr, 1, 0, &attr_size);
  std::vector<unsigned char> attr_buf(attr_size);
  auto* attrs =
      reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(attr_buf.data());
  if (!InitializeProcThreadAttributeList(attrs, 1, 0, &attr_size)) {
    CloseHandle(rd);
    CloseHandle(wr);
    return "InitializeProcThreadAttributeList failed";
  }
  HANDLE inherit[1] = {wr};
  UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                            inherit, sizeof(inherit), nullptr, nullptr);
  STARTUPINFOEXW si = {};
  si.StartupInfo.cb = sizeof(si);
  si.StartupInfo.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.StartupInfo.wShowWindow = SW_HIDE;
  si.StartupInfo.hStdInput = nullptr;
  si.StartupInfo.hStdOutput = wr;
  si.StartupInfo.hStdError = wr;
  si.lpAttributeList = attrs;

  std::wstring cmd = Wide(BuildCommandLine(a));
  const std::wstring wexe = Wide(exe);
  const std::wstring wdir = Wide(a.dataDir);
  PROCESS_INFORMATION pi = {};
  const BOOL ok = CreateProcessW(
      wexe.c_str(), &cmd[0], nullptr, nullptr, TRUE,
      CREATE_NO_WINDOW | CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT |
          CREATE_UNICODE_ENVIRONMENT,
      nullptr, wdir.c_str(), &si.StartupInfo, &pi);
  const DWORD create_err = ok ? 0 : GetLastError();
  DeleteProcThreadAttributeList(attrs);
  CloseHandle(wr);  // the child holds the only write end now
  if (!ok) {
    CloseHandle(rd);
    return "CreateProcessW(" + exe + ") failed: error " +
           std::to_string(create_err);
  }
  // Its own kill-on-close job BEFORE it runs (nested under main.cpp's
  // process-wide job on Windows 8+; best effort where nesting fails — the
  // outer job and ReapChildCores still cover it).
  HANDLE job = CreateJobObjectW(nullptr, nullptr);
  if (job != nullptr) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION info = {};
    info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation,
                                 &info, sizeof(info)) ||
        !AssignProcessToJobObject(job, pi.hProcess)) {
      fprintf(stderr, "lantern: own job object not applied (error %lu)\n",
              static_cast<unsigned long>(GetLastError()));
      CloseHandle(job);
      job = nullptr;
    }
  }
  uint64_t generation = 0;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    generation = ++g_generation;
    g_proc = pi.hProcess;
    g_job = job;
    g_port = a.socksPort;
    g_ctl_port = a.controlPort;
    g_token = a.controlToken;
    g_has_exit = false;
    g_last_exit = 0;
    g_state = "starting";
    g_last_line.clear();
    g_error.clear();
  }
  std::thread(ReaderLoop, rd, generation).detach();
  ResumeThread(pi.hThread);
  CloseHandle(pi.hThread);
  fprintf(stderr,
          "lantern: sidecar started (pid %lu, socks 127.0.0.1:%d, session auth "
          "%s, routes=%s)\n",
          static_cast<unsigned long>(pi.dwProcessId), a.socksPort,
          a.socksAuthFile.empty() ? "off" : "required",
          a.routesFile.empty() ? "off" : a.routesFile.c_str());
  return std::string();
}

void Stop() {
  std::lock_guard<std::mutex> life(g_lifecycle);
  StopLocked();
}

WinStatus GetStatus() {
  WinStatus st;
  std::lock_guard<std::mutex> lock(g_mu);
  st.state = g_state;
  st.lastLine = g_last_line;
  st.error = g_error;
  if (g_proc != nullptr) {
    if (WaitForSingleObject(g_proc, 0) == WAIT_TIMEOUT) {
      st.running = true;
      st.port = g_port;
      return st;
    }
    DWORD code = 0;
    if (GetExitCodeProcess(g_proc, &code)) {
      st.hasExitCode = true;
      st.exitCode = static_cast<int64_t>(code);
    }
    return st;
  }
  st.hasExitCode = g_has_exit;
  st.exitCode = static_cast<int64_t>(g_last_exit);
  return st;
}

bool Control(const std::string& method, const std::string& path,
             const std::string& bodyJson, std::string* reply,
             std::string* err) {
  int port = 0;
  std::string token;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    if (g_proc == nullptr || WaitForSingleObject(g_proc, 0) != WAIT_TIMEOUT ||
        g_ctl_port == 0) {
      *err = "the Lantern sidecar is not running";
      return false;
    }
    port = g_ctl_port;
    token = g_token;
  }
  // /ping can block up to ~60 s inside Radiance (the Kotlin 90 s budget).
  return ControlAt(port, token, method, path, bodyJson, 90000, reply, err);
}

}  // namespace lantern
}  // namespace aethone

#endif  // _WIN32
