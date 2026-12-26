// telegram_proxy_text.h — Windows Telegram Proxy (TGP): the PURE half of the
// aethone-tgproxy.exe sidecar (contract: notes/tgproxy-contract.md v1,
// docs/windows-telegram-proxy.md). Portable C++17, no OS headers, no clock,
// no exceptions (the runner builds with /D_HAS_EXCEPTIONS=0): host-tested in
// tests/telegram_proxy_text_test.cpp under ASan/UBSan with the SDM CI flags.
//
// What lives here (everything the Win32 half only executes):
//   * the command line (Windows quoting = lantern_text's QuoteWindowsArg) and
//     the stdin control lines (IFINDEX <n> / SHUTDOWN);
//   * the `AETHONE-TGP {json}` stdout events (ready / stats / upstream /
//     client / error) and the exit-code classes (0 / 2 / 3 / 4);
//   * secret redaction (the secret never reaches a log, a status, an event);
//   * the tg:// and https://t.me proxy links;
//   * the supervisor state machine (off / starting / running / degraded /
//     crashed / blocked / port-conflict / missing-binary): restart back-off,
//     crash-loop cap, quota gating (never a spawn while blocked);
//   * config.tsv (versioned header + FNV checksum, unknown lines kept);
//   * the log-rotation decision and the log tail;
//   * the status JSON (tgProxyStatus / onTgProxyState);
//   * the dynamic WFP block plan for the proxy image (rows bound to ONE app id);
//   * the SDM `"kind":"telegram-proxy"` tag for JSON app entries.
#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <utility>
#include <vector>

namespace aethone {
namespace tgproxy {

// ---- the binary ----------------------------------------------------------
// <exeDir>\tgproxy\aethone-tgproxy.exe — a SUBFOLDER on purpose: SdmStart's
// "<exeDir>\*.exe" overhead glob does not reach it (and SdmStart excludes it
// explicitly as well, so a later glob change cannot regress).
extern const char kSubDir[];   // "tgproxy"
extern const char kExeName[];  // "aethone-tgproxy.exe"
// The fixed guard / SDM kind name ("telegram-proxy").
extern const char kKind[];
extern const char kHost[];          // "127.0.0.1" — loopback only, always
// The default port, FIXED (2026-12-26): a fresh config listens on 1443; if it
// is busy the state is port-conflict and the user picks another port. Port 0
// ("automatic") is still accepted, but only as an explicit choice; it then
// prefers the last automatic port, then 1443.
constexpr int kPreferredPort = 1443;
extern const char kEventPrefix[];   // "AETHONE-TGP "

// Extra launcher flags native always passes after the contract args. Empty
// since the CF fallback addendum: CF fallback + H2 media are the launcher's
// default, and update / GitHub-refresh paths are killed inside the launcher.
const std::vector<std::string>& FixedFlags();

// ---- the command line ----------------------------------------------------
struct StartArgs {
  std::string exe;                 // absolute path
  int port = kPreferredPort;       // the resolved port (never 0 here)
  std::string secret;              // 32 lowercase hex chars
  std::vector<std::string> dcIps;  // "<dc>:<ipv4>" (validated, else dropped)
  // CF DNS addendum: the physical adapter's IPv4 DNS servers (the interface
  // whose index goes out as IFINDEX). Passed as repeated --dns; filtered by
  // FilterDnsServers (invalid / excluded dropped, at most kMaxDnsServers).
  std::vector<std::string> dnsServers;
  bool verbose = false;
};

// 32 hex chars (case-insensitive). The canonical form is lowercase.
bool ValidSecret(const std::string& s);
std::string LowerHex(const std::string& s);
// "<dc>:<dotted ipv4>", dc 1..5 (203 test DCs are not used here).
bool ValidDcIp(const std::string& s);
// 1..65535.
bool ValidPort(int port);

// ---- CF-fallback DNS servers (CF DNS addendum) ------------------------------
// The launcher resolves the CF fallback names itself over sockets pinned to
// the physical interface: these servers first (UDP 53), then DoH to
// 1.1.1.1 / 1.0.0.1. At most this many servers are passed.
constexpr size_t kMaxDnsServers = 8;
// A canonical dotted IPv4 (no leading zeros, no spaces) usable as a physical
// DNS server: not 0/8, loopback 127/8, link-local 169.254/16, fake-ip
// 198.18/15, multicast 224/4, reserved 240/4 or broadcast.
bool ValidDnsServer(const std::string& ip);
// `candidates` in order, valid ones only, without duplicates, without any in
// `exclude` (the TUN/VPN adapter's own addresses and DNS servers), at most
// kMaxDnsServers.
std::vector<std::string> FilterDnsServers(const std::vector<std::string>& candidates,
                                          const std::vector<std::string>& exclude = {});

// argv[1..]: --host 127.0.0.1 --port P --secret S --aethone-control stdin
// [--dc-ip X ...] [--dns IPV4 ...] [fixed flags] [--verbose]
std::vector<std::string> BuildArgs(const StartArgs& a);
// "<exe>" arg ... (each quoted for CommandLineToArgvW / the MSVC CRT).
std::string BuildCommandLine(const StartArgs& a);

// stdin control lines (UTF-8, '\n'-terminated).
std::string IfIndexCommand(uint32_t ifIndex);
// "DNS <ip> [<ip>...]\n" (FilterDnsServers applied); "DNS\n" = none known
// (the launcher then uses DoH only). Sent with IFINDEX when the physical
// interface or its DNS servers change.
std::string DnsCommand(const std::vector<std::string>& servers);
// The launcher's reading of a DNS line (for round-trip tests and the
// contract): false when it is not a DNS line or a token is not a dotted
// IPv4 (the whole line is ignored); excluded ranges are dropped.
bool ParseDnsCommand(const std::string& line, std::vector<std::string>* servers);
std::string ShutdownCommand();

// ---- secret redaction ----------------------------------------------------
// Replaces every occurrence of `secret` (any case, with or without the "dd"
// / "ee" MTProto prefixes) by "<secret>", and any `secret=<hex>` /
// `--secret <x>` value whatever it is (a stale secret after a regenerate).
std::string Redact(const std::string& line, const std::string& secret);

// ---- links ---------------------------------------------------------------
// tg://proxy?server=127.0.0.1&port=P&secret=dd<hex> ("" when invalid).
std::string TgLink(int port, const std::string& secret);
// https://t.me/proxy?server=127.0.0.1&port=P&secret=dd<hex>
std::string HttpsLink(int port, const std::string& secret);

// ---- stdout events ---------------------------------------------------------
enum class EventKind { kNone, kReady, kStats, kUpstream, kClient, kError, kUnknown };
const char* ToString(EventKind k);

struct Event {
  EventKind kind = EventKind::kNone;
  // ready
  int port = 0;
  std::string version;
  // stats
  int64_t clients = 0, wsActive = 0, up = 0, down = 0, errors = 0;
  // upstream: state ok|failing, dc; client: state connected|idle; error: code
  std::string state;
  int dc = 0;
  std::string code;
  std::string detail;
};
// kNone: not an event line (a plain log line). kUnknown: the prefix with a
// JSON object this build does not know (an "ev" it does not read) or a
// malformed one — never fatal.
Event ParseEventLine(const std::string& line);

// Exit codes (contract): 0 clean, 2 bad args, 3 port in use, 4 fatal; any
// other value (a crash, TerminateProcess(1), an access violation) = kCrash.
enum class ExitClass { kClean, kBadArgs, kPortInUse, kFatal, kCrash };
ExitClass ClassifyExit(int64_t code);
const char* ToString(ExitClass c);

// ---- the supervisor (pure state machine) -----------------------------------
enum class State { kOff, kStarting, kRunning, kDegraded, kCrashed, kBlocked, kPortConflict, kMissingBinary };
const char* ToString(State s);

struct SupervisorConfig {
  int64_t backoffBaseMs = 1000;      // 1 s, 2 s, 4 s, ...
  int64_t backoffCapMs = 60000;      // ... capped at 60 s
  int64_t stableResetMs = 120000;    // 2 min running resets the back-off
  int crashLoopMax = 8;              // consecutive failures before giving up
  int64_t readyTimeoutMs = 20000;    // no "ready" by then = a failed start
  int64_t stopGraceMs = 2000;        // SHUTDOWN, then TerminateProcess
};

enum class Action {
  kNone,
  kSpawn,  // start the process now (the executor reports OnSpawned / OnSpawnFailed)
  kStop,   // stop it now: SHUTDOWN, grace, TerminateProcess (then OnExit(requested))
};
const char* ToString(Action a);

class Supervisor {
 public:
  explicit Supervisor(const SupervisorConfig& c = SupervisorConfig()) : cfg_(c) {}

  // ---- inputs ----
  void SetEnabled(bool on, int64_t now);
  // the SDM quota verdict for the proxy id (Controller snapshot)
  void SetQuotaBlocked(bool blocked, int64_t now);
  // an explicit restart (channel tgProxyRestart / a config change): clears a
  // crash loop / missing binary / port conflict and starts over
  void RequestRestart(int64_t now);
  void OnSpawned(int64_t now);
  // binaryMissing = the exe is not there (state missing-binary, no retry)
  void OnSpawnFailed(bool binaryMissing, const std::string& why, int64_t now);
  void OnEvent(const Event& e, int64_t now);
  // the process ended; requested = the executor stopped it on kStop
  void OnExit(int64_t code, bool requested, int64_t now);

  // ---- what to do now (the executor calls it after every input / wake) ----
  Action Next(int64_t now);
  // when the executor should call Next again at the latest (INT64_MAX = idle)
  int64_t NextWakeAt(int64_t now) const;

  // ---- state ----
  State state() const;
  bool enabled() const { return enabled_; }
  bool quotaBlocked() const { return blocked_; }
  bool processAlive() const { return alive_; }
  bool crashLoop() const { return crashLoop_; }
  int restarts() const { return restarts_; }
  int consecutiveFailures() const { return failures_; }
  const std::string& lastError() const { return lastError_; }
  int64_t retryAt() const { return retryAt_; }
  bool ready() const { return ready_; }
  bool upstreamFailing() const { return upstreamFailing_; }
  const std::string& upstream() const { return upstream_; }  // "" | ok | failing
  const std::string& client() const { return client_; }      // "" | connected | idle
  int64_t BackoffMs(int failures) const;

 private:
  bool Wanted() const { return enabled_ && !blocked_ && !crashLoop_ && !missing_ && !badArgs_; }
  void Failure(const std::string& why, int64_t now);

  SupervisorConfig cfg_;
  bool enabled_ = false;
  bool blocked_ = false;
  bool alive_ = false;
  bool stopping_ = false;   // kStop handed out, OnExit pending
  bool pendingSpawn_ = false;  // kSpawn handed out, OnSpawned / OnSpawnFailed pending
  bool ready_ = false;
  bool upstreamFailing_ = false;
  bool crashLoop_ = false;
  bool missing_ = false;
  bool badArgs_ = false;
  bool portConflict_ = false;
  bool everFailed_ = false;
  int failures_ = 0;
  int restarts_ = 0;
  bool restartPending_ = false;  // a running process must be cycled
  int64_t spawnedAt_ = 0;
  int64_t readyAt_ = 0;
  int64_t retryAt_ = 0;  // 0 = now
  std::string lastError_;
  std::string upstream_, client_;
};

// ---- config.tsv ----------------------------------------------------------
constexpr int kConfigVersion = 1;
// "M" line value: P is authoritative (P 0 = explicitly automatic). A v1 file
// without it predates the fixed default, and its P 0 loads as 1443. Older
// builds keep the M line as an unknown line, so a round trip through them is
// harmless.
constexpr int kPortModeFixedDefault = 1;

struct Config {
  bool enabled = false;
  int port = kPreferredPort;  // fixed 1443 by default; 0 = automatic (explicit only)
  int lastAutoPort = 0;     // the port auto chose last time (link stays stable)
  std::string secretBlob;   // hex of the DPAPI blob (opaque here); "" = none
  std::vector<std::string> dcIps;
  bool verbose = false;
  std::vector<std::string> unknownLines;  // a newer minor build's lines: kept
};

std::string SerializeConfig(const Config& c);
// false + *why ("bad-header" | "newer-version" | "checksum" | "bad-line")
// when the text cannot be used; *c is then untouched.
bool DeserializeConfig(const std::string& text, Config* c, std::string* why);

// ---- ports -----------------------------------------------------------------
// configured > 0: exactly that port (a busy fixed port = port-conflict, never
// another one). 0: the last auto port, then 1443, then whatever `ephemeral`
// returns (an OS-chosen free loopback port). 0 = none found.
int ChoosePort(int configured, int lastAutoPort, const std::function<bool(int)>& isFree,
               const std::function<int()>& ephemeral);

// ---- logs ----------------------------------------------------------------
constexpr int64_t kLogMaxBytes = 1024 * 1024;  // 1 MiB per file
constexpr int kLogFiles = 3;                    // tgproxy.log + .1 + .2
bool ShouldRotate(int64_t currentSize, size_t incoming, int64_t maxBytes = kLogMaxBytes);
// The renames, in order, for one rotation: {from, to}; the oldest file is
// replaced (MoveFileEx REPLACE_EXISTING). base = "...\\tgproxy.log".
std::vector<std::pair<std::string, std::string>> RotationRenames(const std::string& base, int files = kLogFiles);
// The last `maxLines` non-empty lines of `text` (oldest first).
std::vector<std::string> TailLines(const std::string& text, size_t maxLines);

// ---- status ----------------------------------------------------------------
struct StatusView {
  bool enabled = false;
  State state = State::kOff;
  int port = 0;
  std::string link, linkHttps;
  int64_t pid = 0;
  std::string lastError, lastLine, upstream, client;
  int64_t statsUp = 0, statsDown = 0;
  int restarts = 0;
  uint32_t ifIndex = 0;
  bool quotaBlocked = false;
  std::string appId, version;
  bool crashLoop = false;
  int64_t retryAt = 0;
  bool binaryPresent = false;
  int configPort = 0;  // configured port; 0 = automatic
};
// The tgProxyStatus map as JSON (never carries the secret).
std::string StatusJson(const StatusView& v);

// ---- SDM -------------------------------------------------------------------
// Adds ,"kind":"<kind>" right after every `"app":"<appId>"` member of `json`
// (sdmOverview / sdmQuotaState app entries). appId is matched in its JSON-
// escaped form; other apps are untouched.
std::string TagAppKind(const std::string& json, const std::string& appId, const std::string& kind);

// ---- the dynamic WFP block (belt-and-braces while quota-blocked) ------------
enum class WfpLayer { kConnectV4, kConnectV6, kRecvAcceptV4, kRecvAcceptV6 };
struct WfpBlockRow {
  WfpLayer layer;
  std::string appPath;  // FWPM_CONDITION_ALE_APP_ID of exactly this image
};
// One BLOCK row per layer, each conditioned on the proxy image ONLY. Empty
// when appPath is not an absolute path (never an unconditioned block).
std::vector<WfpBlockRow> BlockPlan(const std::string& appPath);

}  // namespace tgproxy
}  // namespace aethone
