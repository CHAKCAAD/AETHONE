// telegram_proxy_text_test.cpp — host tests for desktop_shared/telegram_proxy_text.cpp
// (Windows Telegram Proxy, the pure half). Build + run with the SDM CI flags
// (-std=c++17 -Wall -Wextra -Wconversion -Wshadow -Werror -fsanitize=address,undefined
// -fno-sanitize-recover=all -I.. -pthread):
//   g++ $F telegram_proxy_text_test.cpp ../telegram_proxy_text.cpp ../lantern_text.cpp
#include "../telegram_proxy_text.h"

#include <climits>
#include <cstdio>
#include <string>
#include <vector>

static int g_pass = 0, g_fail = 0;
#define CHECK(c)                                                \
  do {                                                          \
    if (c) {                                                    \
      ++g_pass;                                                 \
    } else {                                                    \
      std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c);  \
      ++g_fail;                                                 \
    }                                                           \
  } while (0)

using namespace aethone::tgproxy;

// CommandLineToArgvW / MSVC CRT splitting (what the PyInstaller bootloader's
// CRT applies), for round trips.
static std::vector<std::string> SplitWindows(const std::string& line) {
  std::vector<std::string> out;
  size_t i = 0;
  while (i < line.size()) {
    while (i < line.size() && (line[i] == ' ' || line[i] == '\t')) ++i;
    if (i >= line.size()) break;
    std::string arg;
    bool quoted = false;
    while (i < line.size()) {
      size_t bs = 0;
      while (i < line.size() && line[i] == '\\') {
        ++bs;
        ++i;
      }
      if (i < line.size() && line[i] == '"') {
        arg.append(bs / 2, '\\');
        if (bs % 2 == 1) {
          arg += '"';
          ++i;
          continue;
        }
        if (quoted && i + 1 < line.size() && line[i + 1] == '"') {
          arg += '"';
          i += 2;
          continue;
        }
        quoted = !quoted;
        ++i;
        continue;
      }
      arg.append(bs, '\\');
      if (i >= line.size()) break;
      if (!quoted && (line[i] == ' ' || line[i] == '\t')) break;
      arg += line[i++];
    }
    out.push_back(arg);
  }
  return out;
}

static const std::string kSecret = "0123456789abcdef0123456789ABCDEF";
static const std::string kSecretLow = "0123456789abcdef0123456789abcdef";

static void TestArgs() {
  CHECK(ValidSecret(kSecret));
  CHECK(!ValidSecret("0123"));
  CHECK(!ValidSecret("0123456789abcdef0123456789abcdeg"));
  CHECK(!ValidSecret(""));
  CHECK(LowerHex(kSecret) == kSecretLow);
  CHECK(ValidDcIp("2:149.154.167.220"));
  CHECK(ValidDcIp("4:149.154.167.91"));
  CHECK(!ValidDcIp("0:1.2.3.4"));
  CHECK(!ValidDcIp("6:1.2.3.4"));
  CHECK(!ValidDcIp("2:1.2.3"));
  CHECK(!ValidDcIp("2:1.2.3.256"));
  CHECK(!ValidDcIp("2:example.org"));
  CHECK(!ValidDcIp(":1.2.3.4"));
  CHECK(!ValidDcIp("2:1.2.3.4 --verbose"));
  CHECK(ValidPort(1) && ValidPort(65535) && !ValidPort(0) && !ValidPort(65536) && !ValidPort(-1));

  StartArgs a;
  a.exe = "C:\\Program Files\\AETHONE\\tgproxy\\aethone-tgproxy.exe";
  a.port = 1443;
  a.secret = kSecret;
  a.dcIps = {"2:149.154.167.220", "bogus", "4:149.154.167.91"};
  const auto v = BuildArgs(a);
  const std::vector<std::string> want = {"--host", "127.0.0.1", "--port", "1443", "--secret", kSecretLow,
                                         "--aethone-control", "stdin", "--dc-ip", "2:149.154.167.220",
                                         "--dc-ip", "4:149.154.167.91"};
  CHECK(v == want);
  a.verbose = true;
  CHECK(BuildArgs(a).back() == "--verbose");
  // the listener is loopback only, always
  CHECK(BuildArgs(a)[1] == "127.0.0.1");
  // CF fallback addendum: no fixed flags; CF fallback / H2 are the launcher default
  CHECK(FixedFlags().empty());
  for (const auto& arg : v) CHECK(arg != "--no-cfproxy" && arg != "--no-h2");

  // Windows quoting round trip (spaces, unicode, trailing backslash)
  for (const std::string& exe : {std::string("C:\\Program Files\\AETHONE\\tgproxy\\aethone-tgproxy.exe"),
                                std::string("C:\\Users\\Ali Reza\\\xd9\x81\\tgproxy\\aethone-tgproxy.exe"),
                                std::string("C:\\x\\y.exe")}) {
    a.exe = exe;
    const auto back = SplitWindows(BuildCommandLine(a));
    std::vector<std::string> full = {exe};
    const auto args = BuildArgs(a);
    full.insert(full.end(), args.begin(), args.end());
    CHECK(back == full);
  }
  CHECK(IfIndexCommand(12) == "IFINDEX 12\n");
  CHECK(IfIndexCommand(0) == "IFINDEX 0\n");
  CHECK(IfIndexCommand(4294967295u) == "IFINDEX 4294967295\n");
  CHECK(ShutdownCommand() == "SHUTDOWN\n");
  CHECK(std::string(kSubDir) == "tgproxy" && std::string(kExeName) == "aethone-tgproxy.exe");
  CHECK(std::string(kKind) == "telegram-proxy");
}

// CF DNS addendum: --dns at spawn, DNS on stdin, and the server filter.
static void TestDnsServers() {
  CHECK(ValidDnsServer("192.168.1.1") && ValidDnsServer("8.8.8.8") && ValidDnsServer("10.10.34.34"));
  CHECK(ValidDnsServer("1.1.1.1") && ValidDnsServer("223.255.255.255") && ValidDnsServer("198.17.0.1") &&
        ValidDnsServer("198.20.0.1") && ValidDnsServer("169.253.1.1"));
  for (const char* bad : {"127.0.0.1", "127.53.0.1", "0.0.0.0", "0.1.2.3", "169.254.1.1", "198.18.0.2",
                          "198.19.255.254", "224.0.0.251", "239.1.1.1", "240.0.0.1", "255.255.255.255",
                          "", "1.2.3", "1.2.3.4.5", "01.2.3.4", "1.2.3.256", "1.2.3.-1", " 1.2.3.4",
                          "1.2.3.4 ", "fe80::1", "2001:4860::8888", "dns.google", "1.2.3.4\n"}) {
    CHECK(!ValidDnsServer(bad));
  }
  // order kept, duplicates / invalid / TUN addresses dropped
  const std::vector<std::string> tun = {"198.18.0.1", "10.66.0.2"};
  CHECK(FilterDnsServers({"192.168.1.1", "198.18.0.2", "10.66.0.2", "192.168.1.1", "127.0.0.1", "8.8.4.4",
                          "fe80::1"},
                         tun) == (std::vector<std::string>{"192.168.1.1", "8.8.4.4"}));
  std::vector<std::string> many;
  for (int i = 1; i <= 12; ++i) many.push_back("10.0.0." + std::to_string(i));
  const auto capped = FilterDnsServers(many);
  CHECK(capped.size() == kMaxDnsServers && capped.front() == "10.0.0.1" && capped.back() == "10.0.0.8");
  CHECK(FilterDnsServers({}).empty());

  // argv: --dns after --dc-ip, before fixed flags / --verbose
  StartArgs a;
  a.exe = "C:\\x\\aethone-tgproxy.exe";
  a.port = 1443;
  a.secret = kSecret;
  a.dcIps = {"2:149.154.167.220"};
  a.dnsServers = {"192.168.1.1", "198.18.0.2", "8.8.8.8", "192.168.1.1", "bogus"};
  a.verbose = true;
  const std::vector<std::string> want = {"--host", "127.0.0.1", "--port", "1443", "--secret", kSecretLow,
                                         "--aethone-control", "stdin", "--dc-ip", "2:149.154.167.220",
                                         "--dns", "192.168.1.1", "--dns", "8.8.8.8", "--verbose"};
  CHECK(BuildArgs(a) == want);
  {
    const auto back = SplitWindows(BuildCommandLine(a));
    std::vector<std::string> full = {a.exe};
    full.insert(full.end(), want.begin(), want.end());
    CHECK(back == full);
  }
  a.dnsServers = {"127.0.0.1"};
  int dnsFlags = 0;
  for (const auto& arg : BuildArgs(a)) dnsFlags += arg == "--dns" ? 1 : 0;
  CHECK(dnsFlags == 0);
  a.dnsServers = many;
  dnsFlags = 0;
  for (const auto& arg : BuildArgs(a)) dnsFlags += arg == "--dns" ? 1 : 0;
  CHECK(dnsFlags == static_cast<int>(kMaxDnsServers));

  // stdin line
  CHECK(DnsCommand({"192.168.1.1", "8.8.8.8"}) == "DNS 192.168.1.1 8.8.8.8\n");
  CHECK(DnsCommand({}) == "DNS\n");
  CHECK(DnsCommand({"198.18.0.2", "127.0.0.1"}) == "DNS\n");
  CHECK(DnsCommand({"1.1.1.1", "x; SHUTDOWN"}) == "DNS 1.1.1.1\n");  // never injects a command
  std::vector<std::string> got = {"stale"};
  CHECK(ParseDnsCommand(DnsCommand({"192.168.1.1", "8.8.8.8"}), &got) &&
        got == (std::vector<std::string>{"192.168.1.1", "8.8.8.8"}));
  CHECK(ParseDnsCommand("DNS\n", &got) && got.empty());
  CHECK(ParseDnsCommand("dns  10.0.0.1\r\n", &got) && got == std::vector<std::string>{"10.0.0.1"});
  CHECK(ParseDnsCommand("DNS 127.0.0.1 198.18.0.2 192.168.0.1", &got) &&
        got == std::vector<std::string>{"192.168.0.1"});
  got = {"keep"};
  CHECK(!ParseDnsCommand("DNS 192.168.1.1 not-an-ip", &got) && got == std::vector<std::string>{"keep"});
  CHECK(!ParseDnsCommand("DNS 01.2.3.4", &got));
  CHECK(!ParseDnsCommand("IFINDEX 12", &got) && !ParseDnsCommand("", &got) && !ParseDnsCommand("DNSX 1.1.1.1", &got));
}

static void TestRedact() {
  CHECK(Redact("plain line", kSecret) == "plain line");
  CHECK(Redact("using " + kSecretLow + " now", kSecret) == "using <secret> now");
  CHECK(Redact("using " + kSecret + " now", kSecretLow) == "using <secret> now");
  CHECK(Redact("link secret=dd" + kSecretLow + "&x=1", kSecret).find(kSecretLow) == std::string::npos);
  CHECK(Redact("dd" + kSecretLow, kSecret) == "<secret>");
  CHECK(Redact("ee" + kSecretLow + "6578", kSecret) == "<secret>6578");
  CHECK(Redact(kSecretLow + " and " + kSecretLow, kSecret) == "<secret> and <secret>");
  // a stale / unknown secret after a regenerate is still hidden by its key
  const std::string other = "ffffffffffffffffffffffffffffffff";
  CHECK(Redact("--secret " + other + " --port 1", kSecret) == "--secret <secret> --port 1");
  CHECK(Redact("secret=" + other, "") == "secret=<secret>");
  CHECK(Redact("Secret: " + other, "") == "Secret: <secret>");
  CHECK(Redact("{\"secret\":\"" + other + "\"}", "").find(other) == std::string::npos);
  // the whole command line
  StartArgs a;
  a.exe = "C:\\a b\\aethone-tgproxy.exe";
  a.port = 1443;
  a.secret = kSecret;
  const std::string red = Redact(BuildCommandLine(a), kSecret);
  CHECK(red.find(kSecretLow) == std::string::npos && red.find("<secret>") != std::string::npos);
  CHECK(red.find("--port 1443") != std::string::npos);
  // idempotent
  CHECK(Redact(red, kSecret) == red);
  // short secrets are not searched blindly (would shred ordinary text)
  CHECK(Redact("abc def", "abc") == "abc def");
}

static void TestLinks() {
  CHECK(TgLink(1443, kSecret) == "tg://proxy?server=127.0.0.1&port=1443&secret=dd" + kSecretLow);
  CHECK(HttpsLink(1443, kSecret) == "https://t.me/proxy?server=127.0.0.1&port=1443&secret=dd" + kSecretLow);
  CHECK(TgLink(0, kSecret).empty());
  CHECK(TgLink(1443, "nothex").empty());
  CHECK(HttpsLink(70000, kSecret).empty());
}

static void TestEvents() {
  Event e = ParseEventLine("plain log line");
  CHECK(e.kind == EventKind::kNone);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"ready\",\"port\":1443,\"version\":\"1.12.0+aethone.1\"}");
  CHECK(e.kind == EventKind::kReady && e.port == 1443 && e.version == "1.12.0+aethone.1");
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"ready\",\"port\":1443,\"version\":\"1.12.0+aethone.1\"}\r\n");
  CHECK(e.kind == EventKind::kReady);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"ready\",\"port\":0}");
  CHECK(e.kind == EventKind::kUnknown);
  e = ParseEventLine(
      "AETHONE-TGP { \"ev\" : \"stats\", \"clients\": 2, \"ws_active\":3, \"up\":123456789012, \"down\":42, "
      "\"errors\":1 }");
  CHECK(e.kind == EventKind::kStats && e.clients == 2 && e.wsActive == 3 && e.up == 123456789012LL &&
        e.down == 42 && e.errors == 1);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"upstream\",\"state\":\"failing\",\"dc\":2,\"detail\":\"ws 302\"}");
  CHECK(e.kind == EventKind::kUpstream && e.state == "failing" && e.dc == 2 && e.detail == "ws 302");
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"upstream\",\"state\":\"ok\",\"dc\":4}");
  CHECK(e.kind == EventKind::kUpstream && e.state == "ok" && e.dc == 4);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"upstream\",\"state\":\"weird\"}");
  CHECK(e.kind == EventKind::kUnknown);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"client\",\"state\":\"connected\"}");
  CHECK(e.kind == EventKind::kClient && e.state == "connected");
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"client\",\"state\":\"idle\"}");
  CHECK(e.kind == EventKind::kClient && e.state == "idle");
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"error\",\"code\":\"port-in-use\",\"detail\":\"127.0.0.1:1443 \\\"busy\\\"\"}");
  CHECK(e.kind == EventKind::kError && e.code == "port-in-use" && e.detail == "127.0.0.1:1443 \"busy\"");
  // unicode escapes, nested values, unknown members are survivable
  e = ParseEventLine(
      "AETHONE-TGP {\"ev\":\"error\",\"code\":\"fatal\",\"extra\":{\"a\":[1,{\"b\":\"}\"}]},\"detail\":\"x\\u0041\"}");
  CHECK(e.kind == EventKind::kError && e.code == "fatal" && e.detail == "xA");
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"future\",\"x\":1}");
  CHECK(e.kind == EventKind::kUnknown);
  e = ParseEventLine("AETHONE-TGP not json");
  CHECK(e.kind == EventKind::kUnknown);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"stats\",\"up\":1.5e3,\"down\":-1}");
  CHECK(e.kind == EventKind::kStats && e.up == 1 && e.down == -1);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"stats\",\"up\":99999999999999999999999}");
  CHECK(e.kind == EventKind::kStats && e.up == 0);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"stats\"");
  CHECK(e.kind == EventKind::kUnknown);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"ready\",\"port\":1443,\"version\":\"unterminated}");
  CHECK(e.kind == EventKind::kUnknown);
  e = ParseEventLine("AETHONE-TGP {}");
  CHECK(e.kind == EventKind::kUnknown);
  e = ParseEventLine("AETHONE-TGP {\"ev\":\"error\"}");
  CHECK(e.kind == EventKind::kUnknown);
  // an event-looking text later in a log line is a log line
  e = ParseEventLine("INFO AETHONE-TGP {\"ev\":\"ready\",\"port\":1}");
  CHECK(e.kind == EventKind::kNone);

  CHECK(ClassifyExit(0) == ExitClass::kClean);
  CHECK(ClassifyExit(2) == ExitClass::kBadArgs);
  CHECK(ClassifyExit(3) == ExitClass::kPortInUse);
  CHECK(ClassifyExit(4) == ExitClass::kFatal);
  CHECK(ClassifyExit(1) == ExitClass::kCrash);
  CHECK(ClassifyExit(0xC0000005LL) == ExitClass::kCrash);
  CHECK(std::string(ToString(ExitClass::kPortInUse)) == "port-in-use");
}

static void TestSupervisorBasics() {
  Supervisor s;
  int64_t t = 1000;
  CHECK(s.state() == State::kOff);
  CHECK(s.Next(t) == Action::kNone);
  CHECK(s.NextWakeAt(t) == INT64_MAX);
  s.SetEnabled(true, t);
  CHECK(s.state() == State::kStarting);
  CHECK(s.NextWakeAt(t) == t);
  CHECK(s.Next(t) == Action::kSpawn);
  CHECK(s.Next(t) == Action::kNone);  // no second spawn while one is pending
  s.OnSpawned(t);
  CHECK(s.processAlive() && s.state() == State::kStarting);
  CHECK(s.NextWakeAt(t) == t + 20000);
  Event r;
  r.kind = EventKind::kReady;
  r.port = 1443;
  s.OnEvent(r, t + 500);
  CHECK(s.state() == State::kRunning && s.ready());
  CHECK(s.Next(t + 600) == Action::kNone);
  CHECK(s.NextWakeAt(t + 600) == INT64_MAX);
  Event up;
  up.kind = EventKind::kUpstream;
  up.state = "failing";
  s.OnEvent(up, t + 700);
  CHECK(s.state() == State::kDegraded && s.upstream() == "failing");
  up.state = "ok";
  s.OnEvent(up, t + 800);
  CHECK(s.state() == State::kRunning);
  Event cl;
  cl.kind = EventKind::kClient;
  cl.state = "connected";
  s.OnEvent(cl, t + 900);
  CHECK(s.client() == "connected");
  // disable: stop once, then off
  s.SetEnabled(false, t + 1000);
  CHECK(s.state() == State::kOff);
  CHECK(s.Next(t + 1000) == Action::kStop);
  CHECK(s.Next(t + 1001) == Action::kNone);  // the stop is in progress
  s.OnExit(0, true, t + 1200);
  CHECK(!s.processAlive() && s.state() == State::kOff && s.consecutiveFailures() == 0);
  CHECK(s.Next(t + 2000) == Action::kNone);
  // an event after the exit is ignored
  s.OnEvent(r, t + 2100);
  CHECK(!s.ready());
}

static void TestSupervisorBackoff() {
  SupervisorConfig c;
  Supervisor s(c);
  CHECK(s.BackoffMs(0) == 0);
  CHECK(s.BackoffMs(1) == 1000);
  CHECK(s.BackoffMs(2) == 2000);
  CHECK(s.BackoffMs(3) == 4000);
  CHECK(s.BackoffMs(6) == 32000);
  CHECK(s.BackoffMs(7) == 60000);
  CHECK(s.BackoffMs(40) == 60000);  // capped, no overflow
  int64_t t = 0;
  s.SetEnabled(true, t);
  CHECK(s.Next(t) == Action::kSpawn);
  s.OnSpawned(t);
  s.OnExit(4, false, t + 100);  // fatal crash
  CHECK(s.state() == State::kCrashed && s.consecutiveFailures() == 1);
  CHECK(s.retryAt() == t + 100 + 1000);
  CHECK(s.Next(t + 500) == Action::kNone);
  CHECK(s.NextWakeAt(t + 500) == t + 1100);
  CHECK(s.Next(t + 1100) == Action::kSpawn);
  s.OnSpawned(t + 1100);
  CHECK(s.restarts() == 1);
  s.OnExit(1, false, t + 1200);
  CHECK(s.retryAt() == t + 1200 + 2000);
  CHECK(s.Next(t + 3200) == Action::kSpawn);
  s.OnSpawned(t + 3200);
  // ready + stable 2 min: the back-off starts over
  Event r;
  r.kind = EventKind::kReady;
  r.port = 1;
  s.OnEvent(r, t + 3300);
  CHECK(s.state() == State::kRunning);
  CHECK(s.NextWakeAt(t + 3300) == t + 3300 + 120000);
  CHECK(s.Next(t + 3300 + 119999) == Action::kNone && s.consecutiveFailures() == 2);
  CHECK(s.Next(t + 3300 + 120000) == Action::kNone && s.consecutiveFailures() == 0);
  // the next crash waits 1 s again
  s.OnExit(0, false, t + 200000);  // an unexpected clean exit is still a failure
  CHECK(s.consecutiveFailures() == 1 && s.retryAt() == t + 201000);
}

static void TestSupervisorCrashLoop() {
  SupervisorConfig c;
  c.crashLoopMax = 4;
  Supervisor s(c);
  int64_t t = 0;
  s.SetEnabled(true, t);
  for (int i = 0; i < 4; ++i) {
    t = s.NextWakeAt(t);
    CHECK(s.Next(t) == Action::kSpawn);
    s.OnSpawned(t);
    s.OnExit(0xC0000005LL, false, t + 10);
    t += 10;
  }
  CHECK(s.crashLoop() && s.state() == State::kCrashed);
  CHECK(s.Next(t + 10000000) == Action::kNone);
  CHECK(s.NextWakeAt(t) == INT64_MAX);
  // an explicit restart clears it
  s.RequestRestart(t);
  CHECK(!s.crashLoop() && s.Next(t) == Action::kSpawn);
  s.OnSpawned(t);
  // re-enabling also clears it
  for (int i = 0; i < 4; ++i) {
    s.OnExit(1, false, t);
    if (i < 3) {
      t = s.NextWakeAt(t);
      CHECK(s.Next(t) == Action::kSpawn);
      s.OnSpawned(t);
    }
  }
  CHECK(s.crashLoop());
  s.SetEnabled(false, t);
  s.SetEnabled(true, t);
  CHECK(!s.crashLoop() && s.Next(t) == Action::kSpawn);
}

static void TestSupervisorReadyTimeout() {
  Supervisor s;
  s.SetEnabled(true, 0);
  CHECK(s.Next(0) == Action::kSpawn);
  s.OnSpawned(0);
  CHECK(s.Next(19999) == Action::kNone);
  CHECK(s.Next(20000) == Action::kStop);
  CHECK(s.consecutiveFailures() == 1 && s.lastError().find("no ready") != std::string::npos);
  s.OnExit(1, true, 20100);  // requested: not counted twice
  CHECK(s.consecutiveFailures() == 1);
  CHECK(s.Next(20100) == Action::kNone);
  CHECK(s.Next(21000) == Action::kSpawn);
}

static void TestSupervisorExitCodes() {
  // bad args: no retry until the user acts
  Supervisor s;
  s.SetEnabled(true, 0);
  s.Next(0);
  s.OnSpawned(0);
  Event err;
  err.kind = EventKind::kError;
  err.code = "bad-args";
  err.detail = "--secret";
  s.OnEvent(err, 5);
  s.OnExit(2, false, 10);
  CHECK(s.state() == State::kCrashed && s.lastError() == "bad-args: --secret");
  CHECK(s.Next(10000000) == Action::kNone);
  s.RequestRestart(20);
  CHECK(s.Next(20) == Action::kSpawn);

  // port in use: state port-conflict, retried with back-off
  Supervisor p;
  p.SetEnabled(true, 0);
  p.Next(0);
  p.OnSpawned(0);
  err.code = "port-in-use";
  err.detail = "127.0.0.1:1443";
  p.OnEvent(err, 5);
  p.OnExit(3, false, 10);
  CHECK(p.state() == State::kPortConflict);
  CHECK(p.lastError() == "port-in-use: 127.0.0.1:1443");
  CHECK(p.Next(1010) == Action::kSpawn);
  p.OnSpawned(1010);
  CHECK(p.state() == State::kStarting);
  Event r;
  r.kind = EventKind::kReady;
  r.port = 1443;
  p.OnEvent(r, 1100);
  CHECK(p.state() == State::kRunning && p.lastError().empty());

  // a crash without an error event names the class and code
  Supervisor q;
  q.SetEnabled(true, 0);
  q.Next(0);
  q.OnSpawned(0);
  q.OnExit(0xC0000005LL, false, 1);
  CHECK(q.lastError().find("crash") != std::string::npos);

  // missing binary: its own state, no retry loop
  Supervisor m;
  m.SetEnabled(true, 0);
  CHECK(m.Next(0) == Action::kSpawn);
  m.OnSpawnFailed(true, "aethone-tgproxy.exe is not packaged", 0);
  CHECK(m.state() == State::kMissingBinary);
  CHECK(m.Next(100000) == Action::kNone);
  CHECK(m.NextWakeAt(0) == INT64_MAX);
  m.RequestRestart(1);
  CHECK(m.Next(1) == Action::kSpawn);
  // a CreateProcess failure (not missing) is a normal failure with back-off
  m.OnSpawnFailed(false, "CreateProcessW failed: error 5", 1);
  CHECK(m.state() == State::kCrashed && m.retryAt() == 1001);
}

static void TestSupervisorQuota() {
  Supervisor s;
  // blocked before anything: never spawned
  s.SetQuotaBlocked(true, 0);
  s.SetEnabled(true, 0);
  CHECK(s.state() == State::kBlocked && s.quotaBlocked());
  CHECK(s.Next(0) == Action::kNone);
  CHECK(s.Next(99999999) == Action::kNone);
  CHECK(s.NextWakeAt(0) == INT64_MAX);
  // a restart request does not override the block
  s.RequestRestart(10);
  CHECK(s.Next(10) == Action::kNone && s.state() == State::kBlocked);
  // release: started at once
  s.SetQuotaBlocked(false, 20);
  CHECK(s.state() == State::kStarting && s.Next(20) == Action::kSpawn);
  s.OnSpawned(20);
  Event r;
  r.kind = EventKind::kReady;
  r.port = 1;
  s.OnEvent(r, 30);
  CHECK(s.state() == State::kRunning);
  // blocked while running: stopped (not a failure), held
  s.SetQuotaBlocked(true, 40);
  CHECK(s.state() == State::kBlocked);
  CHECK(s.Next(40) == Action::kStop);
  s.OnExit(0, true, 50);
  CHECK(s.consecutiveFailures() == 0 && s.state() == State::kBlocked);
  CHECK(s.Next(60) == Action::kNone);
  // the process dying on its own while blocked is not respawned
  // disabled while blocked: off, and a release does not start it
  s.SetEnabled(false, 70);
  CHECK(s.state() == State::kOff);
  s.SetQuotaBlocked(false, 80);
  CHECK(s.Next(80) == Action::kNone && s.state() == State::kOff);
  // a release during a back-off wait starts at once
  Supervisor b;
  b.SetEnabled(true, 0);
  b.Next(0);
  b.OnSpawned(0);
  b.OnExit(4, false, 0);
  for (int i = 0; i < 5; ++i) {
    b.Next(b.NextWakeAt(0));
    b.OnSpawned(b.retryAt());
    b.OnExit(4, false, b.retryAt());
  }
  CHECK(b.retryAt() > 30000);
  b.SetQuotaBlocked(true, 100);
  b.SetQuotaBlocked(false, 101);
  CHECK(b.Next(101) == Action::kSpawn);
}

static void TestSupervisorRestart() {
  Supervisor s;
  s.SetEnabled(true, 0);
  s.Next(0);
  s.OnSpawned(0);
  Event r;
  r.kind = EventKind::kReady;
  r.port = 1;
  s.OnEvent(r, 1);
  // a config change cycles the running process exactly once
  s.RequestRestart(10);
  CHECK(s.NextWakeAt(10) == 10);
  CHECK(s.Next(10) == Action::kStop);
  CHECK(s.Next(11) == Action::kNone);
  s.OnExit(0, true, 12);
  CHECK(s.Next(12) == Action::kSpawn);
  s.OnSpawned(12);
  CHECK(s.Next(13) == Action::kNone);
  CHECK(s.restarts() == 0);  // a requested restart is not an automatic one
}

static void TestConfig() {
  Config c;
  CHECK(!c.enabled && c.port == 1443 && c.port == kPreferredPort);  // fixed default
  CHECK(SerializeConfig(c).find("\nP\t1443\n") != std::string::npos);
  CHECK(SerializeConfig(c).find("\nM\t1\n") != std::string::npos);
  c.enabled = true;
  c.port = 1443;
  c.lastAutoPort = 1444;
  c.secretBlob = "01000000D08C9DDF0115D1118C7A00C04FC297EB";
  c.dcIps = {"2:149.154.167.220", "bad"};
  c.verbose = true;
  const std::string text = SerializeConfig(c);
  CHECK(text.rfind("AETHONE-TGP-CONFIG\t1\n", 0) == 0);
  CHECK(text.find("bad") == std::string::npos);
  Config d;
  std::string why;
  CHECK(DeserializeConfig(text, &d, &why) && why.empty());
  CHECK(d.enabled && d.port == 1443 && d.lastAutoPort == 1444 && d.verbose);
  CHECK(d.secretBlob == "01000000d08c9ddf0115d1118c7a00c04fc297eb");
  CHECK(d.dcIps.size() == 1 && d.dcIps[0] == "2:149.154.167.220");
  CHECK(SerializeConfig(d) == SerializeConfig(c));
  // the secret is never in the file as plain text: only the opaque blob
  Config raw;
  raw.secretBlob = "not-hex";
  CHECK(SerializeConfig(raw).find("S\t") == std::string::npos);
  // checksum
  std::string bad = text;
  bad.replace(bad.find("P\t1443"), 6, "P\t1444");
  Config e;
  e.port = 7;
  CHECK(!DeserializeConfig(bad, &e, &why) && why == "checksum" && e.port == 7);
  CHECK(!DeserializeConfig("garbage", &e, &why) && why == "bad-header");
  CHECK(!DeserializeConfig("", &e, &why) && why == "bad-header");
  CHECK(!DeserializeConfig("AETHONE-TGP-CONFIG\tx\n", &e, &why) && why == "bad-header");
  // a newer version is refused (set aside by the caller), never half-read
  std::string newer = "AETHONE-TGP-CONFIG\t2\nE\t1\n";
  CHECK(!DeserializeConfig(newer, &e, &why) && why == "newer-version");
  // forward compat: an unknown line of a newer minor build is kept
  Config f;
  f.unknownLines = {"Z\tfuture\tvalue"};
  const std::string withUnknown = SerializeConfig(f);
  Config g;
  CHECK(DeserializeConfig(withUnknown, &g, &why));
  CHECK(g.unknownLines.size() == 1 && g.unknownLines[0] == "Z\tfuture\tvalue");
  CHECK(SerializeConfig(g) == withUnknown);
  // an END line smuggled into unknownLines cannot forge a checksum
  f.unknownLines = {"END\tdeadbeef"};
  CHECK(DeserializeConfig(SerializeConfig(f), &g, &why) && g.unknownLines.empty());
  // a known line with the wrong shape / value is corrupt
  auto Sealed = [](const std::string& body) {
    // build a correctly checksummed text for `body` via a round trip
    Config k;
    std::string t = SerializeConfig(k);
    const size_t at = t.find('\n') + 1;
    std::string b = t.substr(0, at) + body;
    // recompute the checksum the way the file does (FNV-1a 64)
    uint64_t h = 1469598103934665603ull;
    for (const char ch : b) {
      h ^= static_cast<unsigned char>(ch);
      h *= 1099511628211ull;
    }
    char sum[40];
    std::snprintf(sum, sizeof(sum), "END\t%016llx\n", static_cast<unsigned long long>(h));
    return b + sum;
  };
  // fixed-port migration: a legacy file (no M line) with P 0 = the old
  // untouched "automatic" default -> the new fixed default 1443
  CHECK(DeserializeConfig(Sealed("E\t1\nP\t0\n"), &g, &why) && g.enabled && g.port == 1443);
  CHECK(DeserializeConfig(Sealed("E\t1\nP\t0\nA\t1555\n"), &g, &why) && g.port == 1443 && g.lastAutoPort == 1555);
  CHECK(DeserializeConfig(Sealed("E\t1\n"), &g, &why) && g.port == 1443);       // no P line at all
  CHECK(DeserializeConfig(Sealed("P\t2000\n"), &g, &why) && g.port == 2000);    // a legacy fixed port is kept
  // with the M line, P 0 is an explicit "automatic" and is kept
  CHECK(DeserializeConfig(Sealed("P\t0\nM\t1\n"), &g, &why) && g.port == 0 && g.unknownLines.empty());
  CHECK(DeserializeConfig(Sealed("M\t1\nP\t0\n"), &g, &why) && g.port == 0);
  CHECK(DeserializeConfig(Sealed("P\t1444\nM\t1\n"), &g, &why) && g.port == 1444);
  CHECK(DeserializeConfig(Sealed("P\t0\nM\t7\n"), &g, &why) && g.port == 0);  // a newer mode: still authoritative
  CHECK(!DeserializeConfig(Sealed("M\tx\n"), &g, &why) && why == "bad-line");
  CHECK(!DeserializeConfig(Sealed("M\t0\n"), &g, &why) && why == "bad-line");
  CHECK(!DeserializeConfig(Sealed("M\t1\t2\n"), &g, &why) && why == "bad-line");
  {
    // an explicit automatic survives a save/load round trip
    Config autoCfg;
    autoCfg.port = 0;
    Config back;
    CHECK(DeserializeConfig(SerializeConfig(autoCfg), &back, &why) && back.port == 0);
    CHECK(SerializeConfig(back) == SerializeConfig(autoCfg));
    // and the fixed default survives too
    Config fixedCfg;
    CHECK(DeserializeConfig(SerializeConfig(fixedCfg), &back, &why) && back.port == 1443);
  }
  CHECK(!DeserializeConfig(Sealed("P\t70000\n"), &g, &why) && why == "bad-line");
  CHECK(!DeserializeConfig(Sealed("P\tabc\n"), &g, &why) && why == "bad-line");
  CHECK(!DeserializeConfig(Sealed("E\tyes\n"), &g, &why) && why == "bad-line");
  CHECK(!DeserializeConfig(Sealed("S\tzz\n"), &g, &why) && why == "bad-line");
  CHECK(!DeserializeConfig(Sealed("E\t1\t2\n"), &g, &why) && why == "bad-line");
  // an older file without A / L / D lines loads with defaults
  CHECK(DeserializeConfig(Sealed("E\t1\nP\t1443\nS\tab\n"), &g, &why) && g.lastAutoPort == 0 && !g.verbose &&
        g.secretBlob == "ab");
  // CRLF tolerated (a hand-edited file)
  CHECK(DeserializeConfig(Sealed("E\t1\r\n"), &g, &why) && g.enabled);
  // an invalid dc-ip is dropped, not fatal
  CHECK(DeserializeConfig(Sealed("D\t9:1.2.3.4\nD\t2:1.2.3.4\n"), &g, &why) && g.dcIps.size() == 1);
}

static void TestPorts() {
  auto freeAll = [](int) { return true; };
  auto freeNone = [](int) { return false; };
  auto eph = []() { return 50123; };
  auto noEph = []() { return 0; };
  CHECK(ChoosePort(1500, 0, freeNone, eph) == 1500);  // fixed: exactly it (a conflict is reported later)
  CHECK(ChoosePort(70000, 0, freeAll, eph) == 0);
  CHECK(ChoosePort(0, 0, freeAll, eph) == kPreferredPort);
  CHECK(ChoosePort(0, 1555, freeAll, eph) == 1555);  // the link stays stable
  CHECK(ChoosePort(0, 1555, [](int p) { return p == 1443; }, eph) == 1443);
  CHECK(ChoosePort(0, 0, freeNone, eph) == 50123);
  CHECK(ChoosePort(0, 0, freeNone, noEph) == 0);
  CHECK(ChoosePort(0, 0, nullptr, nullptr) == 0);
}

static void TestLogs() {
  CHECK(!ShouldRotate(0, 5000000));  // an empty file always takes the first line
  CHECK(!ShouldRotate(100, 100));
  CHECK(!ShouldRotate(kLogMaxBytes - 10, 10));
  CHECK(ShouldRotate(kLogMaxBytes - 10, 11));
  CHECK(ShouldRotate(kLogMaxBytes + 5, 0));
  CHECK(!ShouldRotate(100, 100, 0));
  const auto rn = RotationRenames("C:\\d\\tgproxy.log");
  CHECK(rn.size() == 2);
  CHECK(rn[0].first == "C:\\d\\tgproxy.log.1" && rn[0].second == "C:\\d\\tgproxy.log.2");
  CHECK(rn[1].first == "C:\\d\\tgproxy.log" && rn[1].second == "C:\\d\\tgproxy.log.1");
  CHECK(RotationRenames("x", 1).empty());
  CHECK(RotationRenames("x", 4).size() == 3);
  const auto t = TailLines("a\r\nb\n\nc\nd", 3);
  CHECK(t.size() == 3 && t[0] == "b" && t[1] == "c" && t[2] == "d");
  CHECK(TailLines("", 5).empty());
  CHECK(TailLines("x\ny\n", 0).empty());
  CHECK(TailLines("x\ny\n", 10).size() == 2);
}

static void TestStatus() {
  StatusView v;
  v.enabled = true;
  v.state = State::kRunning;
  v.port = 1443;
  v.link = TgLink(1443, kSecret);
  v.linkHttps = HttpsLink(1443, kSecret);
  v.pid = 4242;
  v.lastLine = "he said \"hi\"\\";
  v.statsUp = 10;
  v.statsDown = 20;
  v.ifIndex = 7;
  v.appId = "c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe";
  v.version = "1.12.0+aethone.1";
  const std::string j = StatusJson(v);
  CHECK(j.find("\"state\":\"running\"") != std::string::npos);
  CHECK(j.find("\"enabled\":true") != std::string::npos);
  CHECK(j.find("\"port\":1443") != std::string::npos);
  CHECK(j.find("\"pid\":4242") != std::string::npos);
  CHECK(j.find("\"ifIndex\":7") != std::string::npos);
  CHECK(j.find("\"quotaBlocked\":false") != std::string::npos);
  CHECK(j.find("\"lastLine\":\"he said \\\"hi\\\"\\\\\"") != std::string::npos);
  CHECK(j.find("c:\\\\program files") != std::string::npos);
  CHECK(j.find("\"secret\"") == std::string::npos);  // never a secret member
  CHECK(j.front() == '{' && j.back() == '}');
  for (const State s : {State::kOff, State::kStarting, State::kRunning, State::kDegraded, State::kCrashed,
                        State::kBlocked, State::kPortConflict, State::kMissingBinary}) {
    v.state = s;
    CHECK(StatusJson(v).find(std::string("\"state\":\"") + ToString(s) + "\"") != std::string::npos);
  }
  CHECK(std::string(ToString(State::kPortConflict)) == "port-conflict");
  CHECK(std::string(ToString(State::kMissingBinary)) == "missing-binary");
}

static void TestTagKind() {
  const std::string id = "c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe";
  const std::string esc = "c:\\\\program files\\\\aethone\\\\tgproxy\\\\aethone-tgproxy.exe";
  const std::string json = "{\"apps\":[{\"app\":\"" + esc + "\",\"usage\":{}},{\"app\":\"c:\\\\x.exe\",\"usage\":{}}," +
                           "{\"app\":\"" + esc + "x\",\"usage\":{}}],\"rules\":[{\"id\":\"r\",\"app\":\"" + esc +
                           "\"}]}";
  const std::string out = TagAppKind(json, id, kKind);
  CHECK(out == "{\"apps\":[{\"app\":\"" + esc + "\",\"kind\":\"telegram-proxy\",\"usage\":{}},{\"app\":\"c:\\\\x.exe\"," +
                   "\"usage\":{}},{\"app\":\"" + esc + "x\",\"usage\":{}}],\"rules\":[{\"id\":\"r\",\"app\":\"" + esc +
                   "\",\"kind\":\"telegram-proxy\"}]}");
  CHECK(TagAppKind(json, "", kKind) == json);
  CHECK(TagAppKind(json, "c:\\nothere.exe", kKind) == json);
  CHECK(TagAppKind("", id, kKind).empty());
}

static void TestBlockPlan() {
  const std::string p = "C:\\Program Files\\AETHONE\\tgproxy\\aethone-tgproxy.exe";
  const auto rows = BlockPlan(p);
  CHECK(rows.size() == 4);
  bool v4c = false, v6c = false, v4a = false, v6a = false;
  for (const auto& r : rows) {
    // every row is bound to exactly the proxy image: no other app id is ever blocked
    CHECK(r.appPath == p);
    v4c = v4c || r.layer == WfpLayer::kConnectV4;
    v6c = v6c || r.layer == WfpLayer::kConnectV6;
    v4a = v4a || r.layer == WfpLayer::kRecvAcceptV4;
    v6a = v6a || r.layer == WfpLayer::kRecvAcceptV6;
  }
  CHECK(v4c && v6c && v4a && v6a);
  // never an unconditioned (block-everything) plan
  CHECK(BlockPlan("").empty());
  CHECK(BlockPlan("aethone-tgproxy.exe").empty());
  CHECK(BlockPlan("tgproxy\\aethone-tgproxy.exe").empty());
  CHECK(BlockPlan("C:").empty());
  CHECK(BlockPlan("\\\\server\\share\\aethone-tgproxy.exe").size() == 4);
}

// ---- VPN isolation (2026-12-26) ----------------------------------------------

static void TestReapScope() {
  // a VPN session's cleanup never terminates the Telegram Proxy, live or not
  CHECK(!ReapMayKillTgProxy(ReapScope::kSession, 4242, 4242));
  CHECK(!ReapMayKillTgProxy(ReapScope::kSession, 4242, 0));
  CHECK(!ReapMayKillTgProxy(ReapScope::kSession, 4242, 7));
  // app start / quit: an orphan goes, the supervised process never
  CHECK(ReapMayKillTgProxy(ReapScope::kProcess, 4242, 0));
  CHECK(ReapMayKillTgProxy(ReapScope::kProcess, 4242, 7));
  CHECK(!ReapMayKillTgProxy(ReapScope::kProcess, 4242, 4242));
  CHECK(!ReapMayKillTgProxy(ReapScope::kProcess, 0, 0));
}

// The reported drop, as the supervisor saw it: a session reap's
// TerminateProcess(1) is an unrequested exit = a crash, so the proxy came
// back after the 1 s back-off with every Telegram connection lost.
static void TestSupervisorExternalKillWasARestart() {
  Supervisor s;
  s.SetEnabled(true, 0);
  CHECK(s.Next(0) == Action::kSpawn);
  s.OnSpawned(0);
  Event r;
  r.kind = EventKind::kReady;
  r.port = 1443;
  s.OnEvent(r, 100);
  s.OnExit(1, false, 5000);  // the old reaper's TerminateProcess(h, 1)
  CHECK(s.state() == State::kCrashed && !s.processAlive());
  CHECK(s.Next(5000) == Action::kNone);
  CHECK(s.Next(6000) == Action::kSpawn);  // back after 1 s: a new process
  s.OnSpawned(6000);
  CHECK(s.restarts() == 1);
  // ... which the session reap scope now forbids outright
  CHECK(!ReapMayKillTgProxy(ReapScope::kSession, 1234, 1234));
}

// VPN off -> on (system proxy) -> mode switch to TUN -> off: the supervisor
// sees only network nudges and unchanged quota verdicts; the process stays
// (no stop, no spawn, no restart).
static void TestSupervisorVpnLifecycleKeepsProcess() {
  Supervisor s;
  s.SetEnabled(true, 0);
  CHECK(s.Next(0) == Action::kSpawn);
  s.OnSpawned(0);
  Event r;
  r.kind = EventKind::kReady;
  r.port = 1443;
  s.OnEvent(r, 50);
  PinState pin;
  const std::vector<std::string> dns = {"192.168.1.1"};
  PinUpdate u = PlanPinUpdate(pin, 7, dns, false);
  CHECK(u.sendIfIndex && u.ifIndex == 7 && u.sendDns && u.dns == dns);
  pin = ApplyPinUpdate(pin, u);
  int sends = 0;
  for (int64_t t = 100; t < 600000; t += 2000) {
    // every tick: the quota verdict (no limit) and the physical pin; a VPN
    // event every 20 s (connect / mode switch / disconnect nudges); the
    // TUN-up phase reads index 0 for one tick (transient)
    s.SetQuotaBlocked(false, t);
    const uint32_t seen = (t % 40000 == 100) ? 0u : 7u;
    const PinUpdate p = PlanPinUpdate(pin, seen, seen == 0 ? std::vector<std::string>() : dns, false);
    if (p.any()) ++sends;
    pin = ApplyPinUpdate(pin, p);
    CHECK(s.Next(t) == Action::kNone);
  }
  CHECK(sends == 0);
  CHECK(pin.ifIndex == 7 && pin.dns == dns);
  CHECK(s.processAlive() && s.state() == State::kRunning && s.restarts() == 0 && s.consecutiveFailures() == 0);
}

static void TestPinUpdate() {
  const std::vector<std::string> a = {"192.168.1.1"}, b = {"192.168.1.1", "8.8.8.8"}, none;
  PinState st;
  // the first read is always sent (even 0 = unpinned: no network at start)
  PinUpdate u = PlanPinUpdate(st, 0, none, false);
  CHECK(u.sendIfIndex && u.ifIndex == 0 && u.sendDns && u.dns.empty());
  st = ApplyPinUpdate(st, u);
  CHECK(st.sent && st.ifIndex == 0);
  // 0 -> 5: a real change
  u = PlanPinUpdate(st, 5, a, false);
  CHECK(u.sendIfIndex && u.ifIndex == 5 && u.sendDns && u.dns == a);
  st = ApplyPinUpdate(st, u);
  // a nudge with nothing changed sends nothing (VPN connect / disconnect)
  u = PlanPinUpdate(st, 5, a, false);
  CHECK(!u.any());
  CHECK(ApplyPinUpdate(st, u).ifIndex == 5);
  // only the DNS servers changed: DNS only, the pin stays
  u = PlanPinUpdate(st, 5, b, false);
  CHECK(!u.sendIfIndex && u.sendDns && u.dns == b);
  st = ApplyPinUpdate(st, u);
  CHECK(st.ifIndex == 5 && st.dns == b);
  // transient index 0 (tunnel bring-up / link flap): the known pin is kept
  u = PlanPinUpdate(st, 0, none, false);
  CHECK(!u.any());
  st = ApplyPinUpdate(st, u);
  CHECK(st.ifIndex == 5 && st.dns == b);
  // ... a resume while it reads 0 re-sends the KNOWN values
  u = PlanPinUpdate(st, 0, none, true);
  CHECK(u.sendIfIndex && u.ifIndex == 5 && u.sendDns && u.dns == b);
  // a real interface change (Wi-Fi -> Ethernet): new index + its DNS
  u = PlanPinUpdate(st, 9, a, false);
  CHECK(u.sendIfIndex && u.ifIndex == 9 && u.sendDns && u.dns == a);
  st = ApplyPinUpdate(st, u);
  CHECK(st.ifIndex == 9 && st.dns == a);
  // resume with the same values: re-sent once (the launcher re-tries UDP DNS)
  u = PlanPinUpdate(st, 9, a, true);
  CHECK(u.sendIfIndex && u.sendDns && u.ifIndex == 9);
  // a fresh process (new PinState) gets everything again
  u = PlanPinUpdate(PinState(), 9, a, false);
  CHECK(u.sendIfIndex && u.sendDns);
}

static void TestWfpArbitration() {
  using D = WfpDecision;
  // the documented basics
  CHECK(WfpArbitrate({}));
  CHECK(WfpArbitrate({{0xFFFF, D::kNone, "a"}}));
  CHECK(!WfpArbitrate({{0xFFFF, D::kBlock, "a"}}));
  CHECK(!WfpArbitrate({{0xFFFF, D::kSoftPermit, "a"}, {0x10, D::kBlock, "b"}}));  // block beats a soft permit
  CHECK(!WfpArbitrate({{0x10, D::kSoftPermit, "a"}, {0xFFFF, D::kBlock, "b"}}));  // order by weight
  CHECK(WfpArbitrate({{0xFFFF, D::kHardPermit, "a"}, {0x10, D::kBlock, "b"}}));   // static block cannot veto
  CHECK(!WfpArbitrate({{0x10, D::kHardPermit, "a"}, {0xFFFF, D::kBlock, "b"}}));  // a higher block wins
  CHECK(!WfpArbitrate({{0xFFFF, D::kBlock, "a"}, {0x10, D::kHardPermit, "b"}}));  // block is final
}

static void TestTgpWfpIsolation() {
  TgpFlow cf;  // the proxy -> a Cloudflare IP, TCP 443, pinned to the NIC
  TgpFlow dns;  // the proxy -> the physical DNS server, UDP 53, pinned
  dns.remotePort = 53;
  TgpWfpEnv off;  // VPN off, no guard
  CHECK(TgpWfpPermits(cf, off) && TgpWfpPermits(dns, off));
  // the TUN session BEFORE the fix: zeptun's port-53 block hit the proxy's
  // own pinned DNS (the CF fallback lost its resolver; DoH alone left)
  TgpWfpEnv tun;
  tun.zeptunStrict = true;
  CHECK(TgpWfpPermits(cf, tun));    // TCP 443 off the TUN was never blocked
  CHECK(!TgpWfpPermits(dns, tun));  // UDP/TCP 53 was
  TgpFlow dns6 = dns;
  dns6.v6 = true;
  CHECK(!TgpWfpPermits(dns6, tun));
  // AFTER: soft_allow_app = [the proxy image]
  TgpWfpEnv fixed = tun;
  fixed.zeptunSoftAllowProxy = true;
  CHECK(TgpWfpPermits(cf, fixed) && TgpWfpPermits(dns, fixed));
  // every other app still meets the port-53 block and the IPv6 block
  TgpFlow other = dns;
  other.proxyImage = false;
  CHECK(!TgpWfpPermits(other, fixed));
  TgpFlow other6 = cf;
  other6.proxyImage = false;
  other6.v6 = true;
  CHECK(!TgpWfpPermits(other6, fixed));
  TgpFlow otherTun = cf;
  otherTun.proxyImage = false;
  otherTun.onTun = true;
  CHECK(TgpWfpPermits(otherTun, fixed));
  TgpFlow self = dns;
  self.proxyImage = false;
  self.aethoneImage = true;
  CHECK(TgpWfpPermits(self, fixed));
  // the quota block still wins over the SOFT permit — any sublayer order
  TgpWfpEnv blocked = fixed;
  blocked.quotaBlock = true;
  CHECK(!TgpWfpPermits(cf, blocked) && !TgpWfpPermits(dns, blocked));
  std::vector<WfpSublayerDecision> v = TgpWfpSublayers(dns, blocked);
  std::vector<WfpSublayerDecision> rev(v.rbegin(), v.rend());
  CHECK(!WfpArbitrate(rev));
  // ... and only the proxy: another app is untouched by the quota block
  CHECK(TgpWfpPermits(otherTun, blocked));
  // why NOT allow_app: zeptun's permit is a HARD permit (CLEAR_ACTION_RIGHT)
  // in a sublayer that outranks the quota sublayer (0xFFFF > 0xFFFE): the
  // quota block would silently lose
  TgpWfpEnv hard = tun;
  hard.zeptunHardAllowProxy = true;
  hard.quotaBlock = true;
  CHECK(TgpWfpPermits(cf, hard) && TgpWfpPermits(dns, hard));
  // the Kill Switch: armed with the TUN up, and a hold (no TUN, no zeptun)
  TgpWfpEnv ks = fixed;
  ks.guardArmed = true;
  ks.guardTgpPermit = true;
  ks.guardTunUp = true;
  CHECK(TgpWfpPermits(cf, ks) && TgpWfpPermits(dns, ks));
  std::vector<WfpSublayerDecision> k = TgpWfpSublayers(dns, ks);  // guard before zeptun (equal weights)
  std::swap(k[0], k[1]);
  CHECK(WfpArbitrate(k));
  ks.quotaBlock = true;
  CHECK(!TgpWfpPermits(cf, ks) && !TgpWfpPermits(dns, ks));
  TgpWfpEnv hold;
  hold.guardArmed = true;
  hold.guardTgpPermit = true;
  CHECK(TgpWfpPermits(cf, hold) && TgpWfpPermits(dns, hold));
  TgpFlow otherHold = cf;
  otherHold.proxyImage = false;
  CHECK(!TgpWfpPermits(otherHold, hold));  // the hold still holds everyone else
  hold.guardTgpPermit = false;              // subsystem disabled: no exemption
  CHECK(!TgpWfpPermits(cf, hold));
  // Telegram -> 127.0.0.1:1443 (loopback) is never filtered by any of them
  TgpFlow tg;
  tg.proxyImage = false;
  tg.loopback = true;
  tg.remotePort = 1443;
  TgpWfpEnv all = ks;
  all.quotaBlock = false;
  CHECK(TgpWfpPermits(tg, all));
}

int main() {
  TestArgs();
  TestDnsServers();
  TestRedact();
  TestLinks();
  TestEvents();
  TestSupervisorBasics();
  TestSupervisorBackoff();
  TestSupervisorCrashLoop();
  TestSupervisorReadyTimeout();
  TestSupervisorExitCodes();
  TestSupervisorQuota();
  TestSupervisorRestart();
  TestConfig();
  TestPorts();
  TestLogs();
  TestStatus();
  TestTagKind();
  TestBlockPlan();
  TestReapScope();
  TestSupervisorExternalKillWasARestart();
  TestSupervisorVpnLifecycleKeepsProcess();
  TestPinUpdate();
  TestWfpArbitration();
  TestTgpWfpIsolation();
  std::printf("telegram_proxy_text_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
