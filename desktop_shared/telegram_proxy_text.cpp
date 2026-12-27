// telegram_proxy_text.cpp — see telegram_proxy_text.h. Portable C++17.
#include "telegram_proxy_text.h"

#include <algorithm>
#include <cctype>
#include <climits>
#include <cstdio>
#include <sstream>
#include <utility>

#include "lantern_text.h"  // QuoteWindowsArg / JsonEscape (same helpers as the Lantern sidecar)

namespace aethone {
namespace tgproxy {

const char kSubDir[] = "tgproxy";
const char kExeName[] = "aethone-tgproxy.exe";
const char kKind[] = "telegram-proxy";
const char kHost[] = "127.0.0.1";
const char kEventPrefix[] = "AETHONE-TGP ";

const std::vector<std::string>& FixedFlags() {
  // Empty since the CF fallback addendum (2026-12-26): the launcher's
  // Cloudflare-fronted fallback and its H2 media path are ON by default.
  // Where Telegram's IPs are blocked they are the only route that works. The
  // launcher's DialGuard still keeps them to upstream's baked CF domains,
  // resolved to Cloudflare IPv4 only, on IP_UNICAST_IF-pinned sockets.
  // `--no-cfproxy` / `--no-h2` remain real launcher switches (not passed).
  static const std::vector<std::string> kFlags;
  return kFlags;
}

namespace {

bool IsHex(char c) { return std::isxdigit(static_cast<unsigned char>(c)) != 0; }

bool AllDigits(const std::string& s) {
  if (s.empty()) return false;
  for (const char c : s) {
    if (c < '0' || c > '9') return false;
  }
  return true;
}

// Non-negative decimal without overflow (no exceptions: /D_HAS_EXCEPTIONS=0).
bool ParseI64(const std::string& s, int64_t* out) {
  if (s.empty() || s.size() > 18) return false;
  size_t i = 0;
  bool neg = false;
  if (s[0] == '-') {
    neg = true;
    i = 1;
    if (s.size() == 1) return false;
  }
  int64_t v = 0;
  for (; i < s.size(); ++i) {
    if (s[i] < '0' || s[i] > '9') return false;
    v = v * 10 + (s[i] - '0');
  }
  *out = neg ? -v : v;
  return true;
}

bool ParseInt(const std::string& s, int* out) {
  int64_t v = 0;
  if (!ParseI64(s, &v) || v < INT_MIN || v > INT_MAX) return false;
  *out = static_cast<int>(v);
  return true;
}

std::string I64(int64_t v) { return std::to_string(v); }

uint64_t Fnv(const std::string& s) {
  uint64_t h = 1469598103934665603ull;
  for (const char c : s) {
    h ^= static_cast<unsigned char>(c);
    h *= 1099511628211ull;
  }
  return h;
}

std::vector<std::string> Split(const std::string& s, char sep) {
  std::vector<std::string> out;
  std::string cur;
  for (const char c : s) {
    if (c == sep) {
      out.push_back(cur);
      cur.clear();
    } else {
      cur += c;
    }
  }
  out.push_back(cur);
  return out;
}

std::string Js(const std::string& s) { return "\"" + lantern::JsonEscape(s) + "\""; }
const char* B(bool b) { return b ? "true" : "false"; }

// ---- a flat JSON object reader (the event lines are flat objects) ----------
struct Flat {
  std::vector<std::pair<std::string, std::string>> str;  // strings
  std::vector<std::pair<std::string, int64_t>> num;      // integers
  bool Str(const std::string& k, std::string* v) const {
    for (const auto& p : str) {
      if (p.first == k) {
        *v = p.second;
        return true;
      }
    }
    return false;
  }
  int64_t Num(const std::string& k, int64_t def = 0) const {
    for (const auto& p : num) {
      if (p.first == k) return p.second;
    }
    return def;
  }
};

void SkipWs(const std::string& t, size_t* i) {
  while (*i < t.size() && std::isspace(static_cast<unsigned char>(t[*i]))) ++*i;
}

bool ReadString(const std::string& t, size_t* i, std::string* out) {
  if (*i >= t.size() || t[*i] != '"') return false;
  ++*i;
  out->clear();
  while (*i < t.size()) {
    const char c = t[*i];
    if (c == '"') {
      ++*i;
      return true;
    }
    if (c == '\\') {
      if (*i + 1 >= t.size()) return false;
      const char e = t[*i + 1];
      *i += 2;
      switch (e) {
        case 'n': *out += '\n'; break;
        case 'r': *out += '\r'; break;
        case 't': *out += '\t'; break;
        case 'b': *out += '\b'; break;
        case 'f': *out += '\f'; break;
        case 'u': {
          if (*i + 4 > t.size()) return false;
          unsigned v = 0;
          for (size_t k = 0; k < 4; ++k) {
            const char h = t[*i + k];
            if (!IsHex(h)) return false;
            v = v * 16 + static_cast<unsigned>(std::isdigit(static_cast<unsigned char>(h))
                                                   ? h - '0'
                                                   : (std::tolower(static_cast<unsigned char>(h)) - 'a' + 10));
          }
          *i += 4;
          // the events are ASCII; anything else becomes '?' (diagnostics only)
          *out += v < 0x80 ? static_cast<char>(v) : '?';
          break;
        }
        default: *out += e;
      }
      continue;
    }
    *out += c;
    ++*i;
  }
  return false;
}

// Skips one value of any kind (nested objects / arrays included).
bool SkipValue(const std::string& t, size_t* i) {
  SkipWs(t, i);
  if (*i >= t.size()) return false;
  const char c = t[*i];
  if (c == '"') {
    std::string s;
    return ReadString(t, i, &s);
  }
  if (c == '{' || c == '[') {
    int depth = 0;
    while (*i < t.size()) {
      const char d = t[*i];
      if (d == '"') {
        std::string s;
        if (!ReadString(t, i, &s)) return false;
        continue;
      }
      if (d == '{' || d == '[') ++depth;
      if (d == '}' || d == ']') {
        --depth;
        if (depth == 0) {
          ++*i;
          return true;
        }
      }
      ++*i;
    }
    return false;
  }
  while (*i < t.size() && t[*i] != ',' && t[*i] != '}') ++*i;
  return true;
}

bool ParseFlat(const std::string& t, Flat* out) {
  size_t i = 0;
  SkipWs(t, &i);
  if (i >= t.size() || t[i] != '{') return false;
  ++i;
  SkipWs(t, &i);
  if (i < t.size() && t[i] == '}') return true;
  while (i < t.size()) {
    SkipWs(t, &i);
    std::string key;
    if (!ReadString(t, &i, &key)) return false;
    SkipWs(t, &i);
    if (i >= t.size() || t[i] != ':') return false;
    ++i;
    SkipWs(t, &i);
    if (i >= t.size()) return false;
    if (t[i] == '"') {
      std::string v;
      if (!ReadString(t, &i, &v)) return false;
      out->str.push_back({key, v});
    } else if (t[i] == '-' || std::isdigit(static_cast<unsigned char>(t[i]))) {
      size_t j = i;
      if (t[j] == '-') ++j;
      while (j < t.size() && std::isdigit(static_cast<unsigned char>(t[j]))) ++j;
      int64_t v = 0;
      const std::string digits = t.substr(i, j - i);
      // a fraction / exponent is skipped; an over-long number reads as 0
      if (!ParseI64(digits, &v)) v = 0;
      out->num.push_back({key, v});
      i = j;
      while (i < t.size() && t[i] != ',' && t[i] != '}' && !std::isspace(static_cast<unsigned char>(t[i]))) ++i;
    } else {
      if (!SkipValue(t, &i)) return false;
    }
    SkipWs(t, &i);
    if (i >= t.size()) return false;
    if (t[i] == ',') {
      ++i;
      continue;
    }
    if (t[i] == '}') return true;
    return false;
  }
  return false;
}

}  // namespace

// ---- the command line ----------------------------------------------------
bool ValidSecret(const std::string& s) {
  if (s.size() != 32) return false;
  for (const char c : s) {
    if (!IsHex(c)) return false;
  }
  return true;
}

std::string LowerHex(const std::string& s) {
  std::string o = s;
  for (char& c : o) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  return o;
}

bool ValidPort(int port) { return port >= 1 && port <= 65535; }

bool ValidDcIp(const std::string& s) {
  const size_t colon = s.find(':');
  if (colon == std::string::npos || colon == 0) return false;
  const std::string dc = s.substr(0, colon);
  int n = 0;
  if (!AllDigits(dc) || !ParseInt(dc, &n) || n < 1 || n > 5) return false;
  const auto parts = Split(s.substr(colon + 1), '.');
  if (parts.size() != 4) return false;
  for (const auto& p : parts) {
    int v = 0;
    if (!AllDigits(p) || p.size() > 3 || !ParseInt(p, &v) || v > 255) return false;
  }
  return true;
}

namespace {
// Canonical dotted quad: 4 parts, 1..3 digits each, no leading zero, <= 255.
bool ParseV4(const std::string& s, int out[4]) {
  const auto parts = Split(s, '.');
  if (parts.size() != 4) return false;
  for (size_t i = 0; i < 4; ++i) {
    const std::string& p = parts[i];
    int v = 0;
    if (!AllDigits(p) || p.size() > 3 || (p.size() > 1 && p[0] == '0') || !ParseInt(p, &v) || v > 255) {
      return false;
    }
    out[i] = v;
  }
  return true;
}
}  // namespace

bool ValidDnsServer(const std::string& ip) {
  int b[4] = {0, 0, 0, 0};
  if (!ParseV4(ip, b)) return false;
  if (b[0] == 0) return false;                       // 0.0.0.0/8
  if (b[0] == 127) return false;                     // loopback
  if (b[0] == 169 && b[1] == 254) return false;      // link-local
  if (b[0] == 198 && (b[1] & 0xFE) == 18) return false;  // fake-ip 198.18/15
  if (b[0] >= 224) return false;                     // multicast, reserved, broadcast
  return true;
}

std::vector<std::string> FilterDnsServers(const std::vector<std::string>& candidates,
                                          const std::vector<std::string>& exclude) {
  std::vector<std::string> out;
  for (const auto& c : candidates) {
    if (out.size() >= kMaxDnsServers) break;
    if (!ValidDnsServer(c)) continue;
    bool skip = false;
    for (const auto& e : exclude) skip = skip || e == c;
    for (const auto& o : out) skip = skip || o == c;
    if (!skip) out.push_back(c);
  }
  return out;
}

std::vector<std::string> BuildArgs(const StartArgs& a) {
  std::vector<std::string> v = {"--host", kHost, "--port", std::to_string(a.port), "--secret", LowerHex(a.secret),
                                "--aethone-control", "stdin"};
  for (const auto& d : a.dcIps) {
    if (!ValidDcIp(d)) continue;
    v.push_back("--dc-ip");
    v.push_back(d);
  }
  for (const auto& d : FilterDnsServers(a.dnsServers)) {
    v.push_back("--dns");
    v.push_back(d);
  }
  for (const auto& f : FixedFlags()) v.push_back(f);
  if (a.verbose) v.push_back("--verbose");
  return v;
}

std::string BuildCommandLine(const StartArgs& a) {
  std::string line = lantern::QuoteWindowsArg(a.exe);
  for (const std::string& arg : BuildArgs(a)) {
    line += ' ';
    line += lantern::QuoteWindowsArg(arg);
  }
  return line;
}

std::string IfIndexCommand(uint32_t ifIndex) { return "IFINDEX " + std::to_string(ifIndex) + "\n"; }
std::string ShutdownCommand() { return "SHUTDOWN\n"; }

std::string DnsCommand(const std::vector<std::string>& servers) {
  std::string line = "DNS";
  for (const auto& s : FilterDnsServers(servers)) line += " " + s;
  return line + "\n";
}

bool ParseDnsCommand(const std::string& line, std::vector<std::string>* servers) {
  std::string l = line;
  while (!l.empty() && (l.back() == '\n' || l.back() == '\r' || l.back() == ' ' || l.back() == '\t')) l.pop_back();
  std::vector<std::string> tokens;
  std::string cur;
  for (const char c : l) {
    if (c == ' ' || c == '\t') {
      if (!cur.empty()) tokens.push_back(cur);
      cur.clear();
    } else {
      cur += c;
    }
  }
  if (!cur.empty()) tokens.push_back(cur);
  if (tokens.empty()) return false;
  std::string cmd = tokens[0];
  for (auto& c : cmd) c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
  if (cmd != "DNS") return false;
  std::vector<std::string> ips;
  for (size_t i = 1; i < tokens.size(); ++i) {
    int b[4];
    if (!ParseV4(tokens[i], b)) return false;  // garbage voids the whole line
    ips.push_back(tokens[i]);
  }
  *servers = FilterDnsServers(ips);
  return true;
}

// ---- redaction -----------------------------------------------------------
std::string Redact(const std::string& line, const std::string& secret) {
  std::string out = line;
  // 1. the known secret, case-insensitive, with an MTProto dd / ee prefix
  if (secret.size() >= 8) {
    const std::string needle = LowerHex(secret);
    std::string low = LowerHex(out);
    size_t at = 0;
    while ((at = low.find(needle, at)) != std::string::npos) {
      size_t from = at;
      if (from >= 2 && (low.compare(from - 2, 2, "dd") == 0 || low.compare(from - 2, 2, "ee") == 0)) from -= 2;
      out.replace(from, at + needle.size() - from, "<secret>");
      low.replace(from, at + needle.size() - from, "<secret>");
      at = from + 8;
    }
  }
  // 2. any `secret=<value>` / `secret: <value>` / `--secret <value>`
  static const char* const kKeys[] = {"secret=", "secret:", "--secret ", "\"secret\":\""};
  for (const char* k : kKeys) {
    const std::string key = k;
    size_t at = 0;
    for (;;) {
      std::string low = LowerHex(out);
      at = low.find(key, at);
      if (at == std::string::npos) break;
      size_t v = at + key.size();
      while (v < out.size() && out[v] == ' ') ++v;
      size_t e = v;
      while (e < out.size() && (std::isalnum(static_cast<unsigned char>(out[e])) || out[e] == '-' || out[e] == '_'))
        ++e;
      if (e > v && out.compare(v, e - v, "secret") != 0) {
        out.replace(v, e - v, "<secret>");
        e = v + 8;
      }
      at = e > at + key.size() ? e : at + key.size();
    }
  }
  return out;
}

// ---- links ---------------------------------------------------------------
namespace {
std::string LinkQuery(int port, const std::string& secret) {
  if (!ValidPort(port) || !ValidSecret(secret)) return std::string();
  return std::string("server=") + kHost + "&port=" + std::to_string(port) + "&secret=dd" + LowerHex(secret);
}
}  // namespace

std::string TgLink(int port, const std::string& secret) {
  const std::string q = LinkQuery(port, secret);
  return q.empty() ? q : "tg://proxy?" + q;
}

std::string HttpsLink(int port, const std::string& secret) {
  const std::string q = LinkQuery(port, secret);
  return q.empty() ? q : "https://t.me/proxy?" + q;
}

// ---- events --------------------------------------------------------------
const char* ToString(EventKind k) {
  switch (k) {
    case EventKind::kNone: return "none";
    case EventKind::kReady: return "ready";
    case EventKind::kStats: return "stats";
    case EventKind::kUpstream: return "upstream";
    case EventKind::kClient: return "client";
    case EventKind::kError: return "error";
    case EventKind::kUnknown: return "unknown";
  }
  return "unknown";
}

Event ParseEventLine(const std::string& raw) {
  Event e;
  std::string line = raw;
  while (!line.empty() && (line.back() == '\r' || line.back() == '\n' || line.back() == ' ')) line.pop_back();
  const std::string prefix = kEventPrefix;
  if (line.compare(0, prefix.size(), prefix) != 0) return e;  // kNone: a log line
  e.kind = EventKind::kUnknown;
  Flat f;
  if (!ParseFlat(line.substr(prefix.size()), &f)) return e;
  std::string ev;
  if (!f.Str("ev", &ev)) return e;
  f.Str("detail", &e.detail);
  if (ev == "ready") {
    const int64_t p = f.Num("port", 0);
    if (p < 1 || p > 65535) return e;
    e.kind = EventKind::kReady;
    e.port = static_cast<int>(p);
    f.Str("version", &e.version);
  } else if (ev == "stats") {
    e.kind = EventKind::kStats;
    e.clients = f.Num("clients");
    e.wsActive = f.Num("ws_active");
    e.up = f.Num("up");
    e.down = f.Num("down");
    e.errors = f.Num("errors");
  } else if (ev == "upstream") {
    if (!f.Str("state", &e.state) || (e.state != "ok" && e.state != "failing")) return e;
    e.kind = EventKind::kUpstream;
    const int64_t dc = f.Num("dc", 0);
    e.dc = dc >= 0 && dc < 1000 ? static_cast<int>(dc) : 0;
  } else if (ev == "client") {
    if (!f.Str("state", &e.state) || (e.state != "connected" && e.state != "idle")) return e;
    e.kind = EventKind::kClient;
  } else if (ev == "error") {
    if (!f.Str("code", &e.code)) return e;
    e.kind = EventKind::kError;
  }
  return e;
}

ExitClass ClassifyExit(int64_t code) {
  switch (code) {
    case 0: return ExitClass::kClean;
    case 2: return ExitClass::kBadArgs;
    case 3: return ExitClass::kPortInUse;
    case 4: return ExitClass::kFatal;
    default: return ExitClass::kCrash;
  }
}

const char* ToString(ExitClass c) {
  switch (c) {
    case ExitClass::kClean: return "clean";
    case ExitClass::kBadArgs: return "bad-args";
    case ExitClass::kPortInUse: return "port-in-use";
    case ExitClass::kFatal: return "fatal";
    case ExitClass::kCrash: return "crash";
  }
  return "crash";
}

// ---- supervisor ------------------------------------------------------------
const char* ToString(State s) {
  switch (s) {
    case State::kOff: return "off";
    case State::kStarting: return "starting";
    case State::kRunning: return "running";
    case State::kDegraded: return "degraded";
    case State::kCrashed: return "crashed";
    case State::kBlocked: return "blocked";
    case State::kPortConflict: return "port-conflict";
    case State::kMissingBinary: return "missing-binary";
  }
  return "off";
}

const char* ToString(Action a) {
  switch (a) {
    case Action::kNone: return "none";
    case Action::kSpawn: return "spawn";
    case Action::kStop: return "stop";
  }
  return "none";
}

int64_t Supervisor::BackoffMs(int failures) const {
  if (failures <= 0) return 0;
  int64_t d = cfg_.backoffBaseMs;
  for (int i = 1; i < failures && d < cfg_.backoffCapMs; ++i) d *= 2;
  return d < cfg_.backoffCapMs ? d : cfg_.backoffCapMs;
}

void Supervisor::SetEnabled(bool on, int64_t now) {
  (void)now;
  if (on && !enabled_) {
    // a fresh start: every earlier failure is forgiven
    failures_ = 0;
    crashLoop_ = missing_ = badArgs_ = portConflict_ = everFailed_ = false;
    retryAt_ = 0;
    lastError_.clear();
  }
  enabled_ = on;
}

void Supervisor::SetQuotaBlocked(bool blocked, int64_t now) {
  (void)now;
  if (blocked == blocked_) return;
  blocked_ = blocked;
  // released: start again at once (not a failure, no back-off owed)
  if (!blocked) retryAt_ = 0;
}

void Supervisor::RequestRestart(int64_t now) {
  (void)now;
  failures_ = 0;
  crashLoop_ = missing_ = badArgs_ = portConflict_ = everFailed_ = false;
  retryAt_ = 0;
  lastError_.clear();
  if (alive_) restartPending_ = true;
}

void Supervisor::OnSpawned(int64_t now) {
  pendingSpawn_ = false;
  if (failures_ > 0) ++restarts_;
  alive_ = true;
  stopping_ = false;
  ready_ = false;
  upstreamFailing_ = false;
  upstream_.clear();
  client_.clear();
  spawnedAt_ = now;
  readyAt_ = 0;
}

void Supervisor::OnSpawnFailed(bool binaryMissing, const std::string& why, int64_t now) {
  pendingSpawn_ = false;
  alive_ = false;
  if (binaryMissing) {
    missing_ = true;
    lastError_ = why;
    return;
  }
  Failure(why, now);
}

void Supervisor::OnEvent(const Event& e, int64_t now) {
  if (!alive_) return;
  switch (e.kind) {
    case EventKind::kReady:
      ready_ = true;
      readyAt_ = now;
      portConflict_ = false;
      lastError_.clear();
      break;
    case EventKind::kUpstream:
      upstream_ = e.state;
      upstreamFailing_ = e.state == "failing";
      break;
    case EventKind::kClient:
      client_ = e.state;
      break;
    case EventKind::kError:
      lastError_ = e.code + (e.detail.empty() ? std::string() : ": " + e.detail);
      if (e.code == "port-in-use") portConflict_ = true;
      break;
    default:
      break;
  }
}

void Supervisor::Failure(const std::string& why, int64_t now) {
  everFailed_ = true;
  ++failures_;
  lastError_ = why;
  if (failures_ >= cfg_.crashLoopMax) crashLoop_ = true;
  retryAt_ = now + BackoffMs(failures_);
}

void Supervisor::OnExit(int64_t code, bool requested, int64_t now) {
  alive_ = false;
  stopping_ = false;
  ready_ = false;
  upstreamFailing_ = false;
  upstream_.clear();
  client_.clear();
  if (requested) return;  // we stopped it: not a failure
  const ExitClass c = ClassifyExit(code);
  std::string why = std::string("exited (") + ToString(c) + ", code " + I64(code) + ")";
  // keep the process's own error text when it said why before exiting
  if (!lastError_.empty() && c != ExitClass::kCrash && c != ExitClass::kClean) why = lastError_;
  switch (c) {
    case ExitClass::kBadArgs:
      badArgs_ = true;  // the same arguments fail the same way: no retry
      break;
    case ExitClass::kPortInUse:
      portConflict_ = true;
      break;
    default:
      break;
  }
  Failure(why, now);
}

Action Supervisor::Next(int64_t now) {
  if (pendingSpawn_) return Action::kNone;
  if (alive_) {
    if (stopping_) return Action::kNone;
    if (!Wanted()) {
      stopping_ = true;
      return Action::kStop;
    }
    if (restartPending_) {
      restartPending_ = false;
      stopping_ = true;
      return Action::kStop;
    }
    if (!ready_ && now - spawnedAt_ >= cfg_.readyTimeoutMs) {
      Failure("no ready event within " + I64(cfg_.readyTimeoutMs / 1000) + " s", now);
      stopping_ = true;
      return Action::kStop;
    }
    if (ready_ && failures_ > 0 && now - readyAt_ >= cfg_.stableResetMs) {
      failures_ = 0;  // stable for long enough: the back-off starts over
      everFailed_ = false;
    }
    return Action::kNone;
  }
  restartPending_ = false;
  if (!Wanted()) return Action::kNone;
  if (now < retryAt_) return Action::kNone;
  pendingSpawn_ = true;
  return Action::kSpawn;
}

int64_t Supervisor::NextWakeAt(int64_t now) const {
  if (pendingSpawn_) return now;
  if (alive_) {
    if (stopping_) return now;
    if (!Wanted() || restartPending_) return now;
    if (!ready_) return spawnedAt_ + cfg_.readyTimeoutMs;
    if (failures_ > 0) return readyAt_ + cfg_.stableResetMs;
    return INT64_MAX;
  }
  if (!Wanted()) return INT64_MAX;
  return retryAt_ > now ? retryAt_ : now;
}

State Supervisor::state() const {
  if (!enabled_) return State::kOff;
  if (missing_) return State::kMissingBinary;
  if (blocked_) return State::kBlocked;
  if (alive_) {
    if (!ready_) return State::kStarting;
    return upstreamFailing_ ? State::kDegraded : State::kRunning;
  }
  if (portConflict_) return State::kPortConflict;
  if (badArgs_ || crashLoop_ || everFailed_) return State::kCrashed;
  return State::kStarting;  // about to spawn
}

// ---- config ----------------------------------------------------------------
namespace {
const char* const kConfigHead = "AETHONE-TGP-CONFIG\t";

bool CleanField(const std::string& s) { return s.find_first_of("\t\r\n") == std::string::npos; }

bool HexBlob(const std::string& s) {
  if (s.size() % 2 != 0) return false;
  for (const char c : s) {
    if (!IsHex(c)) return false;
  }
  return true;
}
}  // namespace

std::string SerializeConfig(const Config& c) {
  std::ostringstream o;
  o << kConfigHead << kConfigVersion << "\n";
  o << "E\t" << (c.enabled ? 1 : 0) << "\n";
  o << "P\t" << (ValidPort(c.port) ? c.port : 0) << "\n";
  o << "A\t" << (ValidPort(c.lastAutoPort) ? c.lastAutoPort : 0) << "\n";
  o << "M\t" << kPortModeFixedDefault << "\n";
  if (!c.secretBlob.empty() && HexBlob(c.secretBlob)) o << "S\t" << LowerHex(c.secretBlob) << "\n";
  for (const auto& d : c.dcIps) {
    if (ValidDcIp(d)) o << "D\t" << d << "\n";
  }
  o << "L\t" << (c.verbose ? 1 : 0) << "\n";
  for (const auto& l : c.unknownLines) {
    if (!l.empty() && CleanField(l.substr(0, l.find('\t'))) && l.find_first_of("\r\n") == std::string::npos &&
        l.rfind("END\t", 0) != 0)
      o << l << "\n";
  }
  const std::string body = o.str();
  char sum[40];
  std::snprintf(sum, sizeof(sum), "END\t%016llx\n", static_cast<unsigned long long>(Fnv(body)));
  return body + sum;
}

bool DeserializeConfig(const std::string& text, Config* c, std::string* why) {
  const std::string head = kConfigHead;
  if (text.compare(0, head.size(), head) != 0) {
    *why = "bad-header";
    return false;
  }
  const size_t nl = text.find('\n');
  int ver = 0;
  if (nl == std::string::npos || !ParseInt(text.substr(head.size(), nl - head.size()), &ver) || ver < 1) {
    *why = "bad-header";
    return false;
  }
  if (ver > kConfigVersion) {
    *why = "newer-version";
    return false;
  }
  const size_t endPos = text.rfind("END\t");
  if (endPos == std::string::npos || endPos == 0 || text[endPos - 1] != '\n') {
    *why = "checksum";
    return false;
  }
  const std::string body = text.substr(0, endPos);
  std::string sumLine = text.substr(endPos + 4);
  while (!sumLine.empty() && (sumLine.back() == '\n' || sumLine.back() == '\r')) sumLine.pop_back();
  char want[20];
  std::snprintf(want, sizeof(want), "%016llx", static_cast<unsigned long long>(Fnv(body)));
  if (sumLine != want) {
    *why = "checksum";
    return false;
  }
  Config n;
  n.port = 0;        // a file always carries P; an absent P means 0 (legacy: auto)
  int portMode = 0;  // 0 = file written before the fixed-port default (no M line)
  std::istringstream in(body.substr(nl + 1));
  std::string line;
  while (std::getline(in, line)) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (line.empty()) continue;
    const auto f = Split(line, '\t');
    const std::string& t = f[0];
    int v = 0;
    if (t == "E" && f.size() == 2) {
      if (f[1] != "0" && f[1] != "1") { *why = "bad-line"; return false; }
      n.enabled = f[1] == "1";
    } else if (t == "P" && f.size() == 2) {
      if (!ParseInt(f[1], &v) || (v != 0 && !ValidPort(v))) { *why = "bad-line"; return false; }
      n.port = v;
    } else if (t == "A" && f.size() == 2) {
      if (!ParseInt(f[1], &v) || (v != 0 && !ValidPort(v))) { *why = "bad-line"; return false; }
      n.lastAutoPort = v;
    } else if (t == "S" && f.size() == 2) {
      if (!HexBlob(f[1])) { *why = "bad-line"; return false; }
      n.secretBlob = LowerHex(f[1]);
    } else if (t == "D" && f.size() == 2) {
      if (ValidDcIp(f[1])) n.dcIps.push_back(f[1]);  // an invalid one is dropped, never fatal
    } else if (t == "L" && f.size() == 2) {
      n.verbose = f[1] == "1";
    } else if (t == "M" && f.size() == 2) {
      if (!ParseInt(f[1], &v) || v < 1) { *why = "bad-line"; return false; }
      portMode = v;
    } else if (t == "E" || t == "P" || t == "A" || t == "S" || t == "D" || t == "L" || t == "M") {
      *why = "bad-line";  // a known line with the wrong shape
      return false;
    } else {
      n.unknownLines.push_back(line);  // a newer minor build's line: kept and written back
    }
  }
  // Fixed-port migration (2026-12-26): files written before the M line had
  // "automatic" (P 0) as the untouched default, so P 0 there means "never
  // chose" and becomes the new fixed default 1443. With an M line, P 0 is an
  // explicit choice of automatic and is kept.
  if (portMode < kPortModeFixedDefault && n.port == 0) n.port = kPreferredPort;
  *c = n;
  why->clear();
  return true;
}

// ---- ports -----------------------------------------------------------------
int ChoosePort(int configured, int lastAutoPort, const std::function<bool(int)>& isFree,
               const std::function<int()>& ephemeral) {
  if (configured != 0) return ValidPort(configured) ? configured : 0;
  if (ValidPort(lastAutoPort) && isFree && isFree(lastAutoPort)) return lastAutoPort;
  if (lastAutoPort != kPreferredPort && isFree && isFree(kPreferredPort)) return kPreferredPort;
  const int e = ephemeral ? ephemeral() : 0;
  return ValidPort(e) ? e : 0;
}

// ---- logs ------------------------------------------------------------------
bool ShouldRotate(int64_t currentSize, size_t incoming, int64_t maxBytes) {
  if (maxBytes <= 0) return false;
  return currentSize > 0 && currentSize + static_cast<int64_t>(incoming) > maxBytes;
}

std::vector<std::pair<std::string, std::string>> RotationRenames(const std::string& base, int files) {
  std::vector<std::pair<std::string, std::string>> out;
  if (files < 2 || base.empty()) return out;
  for (int i = files - 1; i >= 1; --i) {
    const std::string from = i == 1 ? base : base + "." + std::to_string(i - 1);
    out.push_back({from, base + "." + std::to_string(i)});
  }
  return out;
}

std::vector<std::string> TailLines(const std::string& text, size_t maxLines) {
  std::vector<std::string> all;
  std::string cur;
  for (const char c : text) {
    if (c == '\n') {
      if (!cur.empty() && cur.back() == '\r') cur.pop_back();
      if (!cur.empty()) all.push_back(cur);
      cur.clear();
    } else {
      cur += c;
    }
  }
  if (!cur.empty() && cur.back() == '\r') cur.pop_back();
  if (!cur.empty()) all.push_back(cur);
  if (all.size() <= maxLines) return all;
  return std::vector<std::string>(all.end() - static_cast<std::ptrdiff_t>(maxLines), all.end());
}

// ---- status ----------------------------------------------------------------
std::string StatusJson(const StatusView& v) {
  std::string j = "{";
  j += "\"enabled\":" + std::string(B(v.enabled));
  j += ",\"state\":" + Js(ToString(v.state));
  j += ",\"port\":" + std::to_string(v.port);
  j += ",\"link\":" + Js(v.link);
  j += ",\"linkHttps\":" + Js(v.linkHttps);
  j += ",\"pid\":" + I64(v.pid);
  j += ",\"lastError\":" + Js(v.lastError);
  j += ",\"lastLine\":" + Js(v.lastLine);
  j += ",\"upstream\":" + Js(v.upstream);
  j += ",\"client\":" + Js(v.client);
  j += ",\"statsUp\":" + I64(v.statsUp);
  j += ",\"statsDown\":" + I64(v.statsDown);
  j += ",\"restarts\":" + std::to_string(v.restarts);
  j += ",\"ifIndex\":" + std::to_string(v.ifIndex);
  j += ",\"quotaBlocked\":" + std::string(B(v.quotaBlocked));
  j += ",\"appId\":" + Js(v.appId);
  j += ",\"version\":" + Js(v.version);
  j += ",\"crashLoop\":" + std::string(B(v.crashLoop));
  j += ",\"retryAt\":" + I64(v.retryAt);
  j += ",\"binaryPresent\":" + std::string(B(v.binaryPresent));
  j += ",\"configPort\":" + std::to_string(v.configPort);
  return j + "}";
}

// ---- SDM -------------------------------------------------------------------
std::string TagAppKind(const std::string& json, const std::string& appId, const std::string& kind) {
  if (appId.empty() || kind.empty()) return json;
  const std::string needle = "\"app\":" + Js(appId);
  const std::string tag = ",\"kind\":" + Js(kind);
  std::string out;
  out.reserve(json.size() + 64);
  size_t from = 0;
  for (;;) {
    const size_t at = json.find(needle, from);
    if (at == std::string::npos) break;
    const size_t end = at + needle.size();
    out.append(json, from, end - from);
    // only a whole member (the next char closes it), never a prefix of a longer id
    if (end < json.size() && (json[end] == ',' || json[end] == '}')) out += tag;
    from = end;
  }
  out.append(json, from, std::string::npos);
  return out;
}

// ---- WFP -------------------------------------------------------------------
std::vector<WfpBlockRow> BlockPlan(const std::string& appPath) {
  std::vector<WfpBlockRow> rows;
  const bool drive = appPath.size() > 3 && std::isalpha(static_cast<unsigned char>(appPath[0])) &&
                     appPath[1] == ':' && (appPath[2] == '\\' || appPath[2] == '/');
  const bool unc = appPath.size() > 2 && appPath[0] == '\\' && appPath[1] == '\\';
  if (!drive && !unc) return rows;
  for (const WfpLayer l : {WfpLayer::kConnectV4, WfpLayer::kConnectV6, WfpLayer::kRecvAcceptV4,
                           WfpLayer::kRecvAcceptV6}) {
    rows.push_back(WfpBlockRow{l, appPath});
  }
  return rows;
}

// ---- VPN isolation ------------------------------------------------------------
bool ReapMayKillTgProxy(ReapScope scope, uint32_t pid, uint32_t supervisedPid) {
  if (scope == ReapScope::kSession) return false;  // never a VPN-session reap
  return pid != 0 && pid != supervisedPid;         // never the live, supervised one
}

PinUpdate PlanPinUpdate(const PinState& last, uint32_t observedIdx, const std::vector<std::string>& observedDns,
                        bool resumed) {
  PinUpdate u;
  // a transient "no physical default route" keeps the known pin
  const bool transientZero = last.sent && observedIdx == 0 && last.ifIndex != 0;
  if (!last.sent || resumed) {
    u.sendIfIndex = u.sendDns = true;
    u.ifIndex = transientZero ? last.ifIndex : observedIdx;
    u.dns = transientZero ? last.dns : observedDns;
    return u;
  }
  if (transientZero) return u;
  if (observedIdx != last.ifIndex) {
    u.sendIfIndex = u.sendDns = true;  // the DNS servers travel with the index
    u.ifIndex = observedIdx;
    u.dns = observedDns;
  } else if (observedDns != last.dns) {
    u.sendDns = true;
    u.dns = observedDns;
  }
  return u;
}

PinState ApplyPinUpdate(const PinState& last, const PinUpdate& u) {
  PinState s = last;
  if (!u.any()) return s;
  s.sent = true;
  if (u.sendIfIndex) s.ifIndex = u.ifIndex;
  if (u.sendDns) s.dns = u.dns;
  return s;
}

bool WfpArbitrate(const std::vector<WfpSublayerDecision>& sublayers) {
  std::vector<WfpSublayerDecision> order = sublayers;
  std::stable_sort(order.begin(), order.end(),
                   [](const WfpSublayerDecision& a, const WfpSublayerDecision& b) { return a.weight > b.weight; });
  bool permit = true;     // no matching filter anywhere = permitted
  bool writable = true;   // FWPS_RIGHT_ACTION_WRITE
  for (const WfpSublayerDecision& s : order) {
    switch (s.decision) {
      case WfpDecision::kNone:
        break;
      case WfpDecision::kBlock:
        // a block is final while the action is writable; below a hard
        // permit only a CALLOUT veto would win (none here: conservative)
        if (writable) return false;
        break;
      case WfpDecision::kSoftPermit:
        if (writable) permit = true;
        break;
      case WfpDecision::kHardPermit:
        if (writable) {
          permit = true;
          writable = false;
        }
        break;
    }
  }
  return permit;
}

std::vector<WfpSublayerDecision> TgpWfpSublayers(const TgpFlow& f, const TgpWfpEnv& env) {
  std::vector<WfpSublayerDecision> out;
  // zeptun's strict-route sublayer (ALE connect only; filters by weight:
  // 13 hard permit aethone.exe + allow_app / soft permit soft_allow_app,
  // 12 block IPv6 when the TUN has none, 11 permit the TUN interface,
  // 10 block remote port 53 when [dns] hijack is on).
  if (env.zeptunStrict && !f.loopback) {
    WfpDecision d = WfpDecision::kNone;
    if (f.aethoneImage || (f.proxyImage && env.zeptunHardAllowProxy)) {
      d = WfpDecision::kHardPermit;
    } else if (f.proxyImage && env.zeptunSoftAllowProxy) {
      d = WfpDecision::kSoftPermit;
    } else if (f.v6 && !env.zeptunIpv6) {
      d = WfpDecision::kBlock;
    } else if (f.onTun && (f.v6 ? env.zeptunIpv6 : env.zeptunIpv4)) {
      d = WfpDecision::kSoftPermit;
    } else if (env.zeptunBlockDns && f.remotePort == 53) {
      d = WfpDecision::kBlock;
    }
    out.push_back(WfpSublayerDecision{0xFFFF, d, "zeptun"});
  }
  // the Kill Switch guard (guard_plan.cpp: 15 loopback, 14 own images incl.
  // the telegram-proxy row, 13 the TUN, ..., 0 block everything else)
  if (env.guardArmed) {
    WfpDecision d = WfpDecision::kBlock;
    if (f.loopback || f.aethoneImage || (f.proxyImage && env.guardTgpPermit) || (f.onTun && env.guardTunUp)) {
      d = WfpDecision::kSoftPermit;
    }
    out.push_back(WfpSublayerDecision{0xFFFF, d, "guard"});
  }
  // the TGP quota block: one BLOCK per layer, ALE_APP_ID = the proxy only
  out.push_back(WfpSublayerDecision{
      0xFFFE, (env.quotaBlock && f.proxyImage) ? WfpDecision::kBlock : WfpDecision::kNone, "tgp-quota"});
  return out;
}

}  // namespace tgproxy
}  // namespace aethone
