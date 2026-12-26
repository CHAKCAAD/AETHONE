// r32 Lantern — host unit tests for desktop_shared/lantern_text.cpp.
// Build + run (scripts/check_proxy_text.sh does it):
//   c++ -std=c++17 -Wall -Wextra -Werror -I.. lantern_text_test.cpp ../lantern_text.cpp
#include "../lantern_text.h"

#include <cstdio>
#include <string>
#include <vector>

static int g_fail = 0;
#define CHECK(c)                                                    \
  do {                                                              \
    if (!(c)) {                                                     \
      std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c);      \
      ++g_fail;                                                     \
    }                                                               \
  } while (0)

// The MSVC CRT / CommandLineToArgvW splitting rules (what lantern.exe's Go
// runtime applies to its command line), for round-trip checks.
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

int main() {
  using namespace aethone::lantern;
  CHECK(ClampConnectTimeout(5) == 30);
  CHECK(ClampConnectTimeout(180) == 180);
  CHECK(ClampConnectTimeout(9999) == 300);
  CHECK(NormalizeLocation("de") == "DE");
  CHECK(NormalizeLocation("US") == "US");
  CHECK(NormalizeLocation("auto").empty());
  CHECK(NormalizeLocation("d1").empty());
  CHECK(NormalizeLocation("").empty());

  // Quoting round trips through the Windows splitter.
  for (const std::string& s :
       {std::string("plain"), std::string("C:\\Program Files\\AETHONE\\lantern.exe"),
        std::string("C:\\Users\\Ali Reza\\AppData\\Roaming\\aethone\\lantern\\"),
        std::string("say \"hi\""), std::string("tail\\\\"), std::string(""),
        std::string("a\\\"b"), std::string("\xd9\x81\xd8\xa7 fa")}) {
    const std::string q = QuoteWindowsArg(s);
    const auto back = SplitWindows("x.exe " + q);
    CHECK(back.size() == 2 && back[1] == s);
  }
  CHECK(QuoteWindowsArg("plain") == "plain");
  CHECK(QuoteWindowsArg("") == "\"\"");

  StartArgs a;
  a.exe = "C:\\Program Files\\AETHONE\\lantern.exe";
  a.dataDir = "C:\\Users\\Ali Reza\\AppData\\Roaming\\aethone\\lantern";
  a.logDir = a.dataDir + "\\logs";
  a.socksPort = 1822;
  a.controlPort = 50123;
  a.controlToken = std::string(48, 'a');
  a.locale = "fa-IR";
  a.connectTimeout = 10;   // clamped to 30
  a.location = "de";
  a.routesFile = "C:\\x y\\routes.txt";
  a.socksAuthFile = "";
  const auto args = BuildArgs(a);
  const std::vector<std::string> want = {
      "--data-dir", a.dataDir, "--log-dir", a.logDir,
      "--socks-address", "127.0.0.1:1822",
      "--control-socket", "127.0.0.1:50123",
      "--control-token", a.controlToken,
      "--locale", "fa-IR", "--autoconnect", "--connect-timeout", "30",
      "--location", "DE", "--routes-file", "C:\\x y\\routes.txt",
      "--bypass-physical"};
  CHECK(args == want);
  // The secret itself never rides argv — only its file.
  a.socksAuthFile = "C:\\g\\gate.secret";
  a.location = "";
  a.routesFile = "";
  a.bypassPhysical = false;
  const auto args2 = BuildArgs(a);
  CHECK(args2.size() == 17);
  CHECK(args2[15] == "--socks-auth-file" && args2[16] == "C:\\g\\gate.secret");
  const auto line = SplitWindows(BuildCommandLine(a));
  CHECK(line.size() == 18 && line[0] == a.exe && line[2] == a.dataDir);

  // S3.10 (item 16) — «Lantern over WARP»: the loopback upstream replaces
  // --bypass-physical (the sidecar refuses both); only 127.0.0.1:<port>.
  CHECK(NormalizeUpstream("127.0.0.1:1819") == "127.0.0.1:1819");
  CHECK(NormalizeUpstream("127.0.0.1:0").empty());
  CHECK(NormalizeUpstream("127.0.0.1:65536").empty());
  CHECK(NormalizeUpstream("127.0.0.1:18a").empty());
  CHECK(NormalizeUpstream("10.0.0.1:1819").empty());
  CHECK(NormalizeUpstream("127.0.0.1:").empty());
  CHECK(NormalizeUpstream("").empty());
  a.bypassPhysical = true;
  a.upstreamSocks = "127.0.0.1:1819";
  const auto args3 = BuildArgs(a);
  CHECK(args3.size() == 19);
  CHECK(args3[17] == "--upstream-socks" && args3[18] == "127.0.0.1:1819");
  for (const auto& s : args3) CHECK(s != "--bypass-physical");
  a.upstreamSocks = "8.8.8.8:53";  // never passed
  const auto args4 = BuildArgs(a);
  CHECK(args4.back() == "--bypass-physical");
  a.upstreamSocks = "";

  // Control request lines.
  CHECK(BuildControlRequest("t0k", "GET", "/servers", "") ==
        "{\"token\":\"t0k\",\"method\":\"GET\",\"path\":\"/servers\"}\n");
  CHECK(BuildControlRequest("t", "POST", "/select-country",
                            " {\"country\":\"DE\"} ") ==
        "{\"token\":\"t\",\"method\":\"POST\",\"path\":\"/select-country\","
        "\"body\":{\"country\":\"DE\"}}\n");
  // Not an object / multi-line: dropped (never breaks the one-line frame).
  CHECK(BuildControlRequest("t", "POST", "/x", "[1]").find("body") ==
        std::string::npos);
  CHECK(BuildControlRequest("t", "POST", "/x", "{\n}").find("body") ==
        std::string::npos);
  CHECK(JsonEscape("a\"b\\c\n\x01") == "a\\\"b\\\\c\\n\\u0001");

  // State markers (main.go log lines).
  std::string err;
  CHECK(ParseStateLine("2026/12/10 13:00:00 LANTERN_STATE=connecting", &err) ==
        "connecting");
  CHECK(ParseStateLine("x LANTERN_STATE=connected socks=127.0.0.1:1822", &err) ==
        "connected");
  CHECK(ParseStateLine(
            "LANTERN_STATE=failed error=\"no servers: \\\"timeout\\\"\"",
            &err) == "failed");
  CHECK(err == "no servers: \"timeout\"");
  CHECK(ParseStateLine("LANTERN_STATE=bogus", &err).empty());
  CHECK(ParseStateLine("LANTERN_ROUTES front on 127.0.0.1:1822", &err).empty());

  const unsigned char bytes[3] = {0x00, 0xab, 0xff};
  CHECK(HexToken(bytes, 3) == "00abff");

  if (g_fail == 0) std::printf("lantern_text: all checks passed\n");
  return g_fail == 0 ? 0 : 1;
}
