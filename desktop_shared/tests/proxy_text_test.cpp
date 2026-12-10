// r32 — host unit tests for desktop_shared/proxy_text.cpp (portable).
// Build + run:  c++ -std=c++17 -Wall -Wextra -Werror -I.. proxy_text_test.cpp ../proxy_text.cpp && ./a.out
// (scripts/check_proxy_text.sh does exactly that; CI runs it on Linux.)
#include "../proxy_text.h"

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

static bool Has(const std::string& s, const std::string& needle) {
  return s.find(needle) != std::string::npos;
}

int main() {
  using aethone::ParseProxyRequestHead;
  // CONNECT to a Telegram DC raw IP on 443, 80 and 5222.
  for (const char* port : {"443", "80", "5222"}) {
    const auto r = ParseProxyRequestHead(std::string("CONNECT 149.154.167.51:") +
                                         port + " HTTP/1.1\r\nHost: x\r\n");
    CHECK(r.ok && r.connect && r.host == "149.154.167.51" &&
          r.port == std::stoi(port));
  }
  // CONNECT by name and to a bracketed IPv6 literal.
  {
    const auto r = ParseProxyRequestHead("CONNECT web.telegram.org:443 HTTP/1.1\r\n");
    CHECK(r.ok && r.connect && r.host == "web.telegram.org" && r.port == 443);
    const auto v6 = ParseProxyRequestHead("CONNECT [2001:b28:f23d:f001::a]:443 HTTP/1.1\r\n");
    CHECK(v6.ok && v6.host == "2001:b28:f23d:f001::a" && v6.port == 443);
  }
  // CONNECT without a port / bad port / garbage.
  CHECK(!ParseProxyRequestHead("CONNECT example.com HTTP/1.1\r\n").ok);
  CHECK(!ParseProxyRequestHead("CONNECT example.com:99999 HTTP/1.1\r\n").ok);
  CHECK(!ParseProxyRequestHead("hello\r\n").ok);
  CHECK(!ParseProxyRequestHead("GET /relative HTTP/1.1\r\nHost: a\r\n").ok);
  CHECK(!ParseProxyRequestHead("GET http://u:p@a.com/ HTTP/1.1\r\n").ok);
  // Absolute-form GET: origin-form line, proxy headers dropped, close added.
  {
    const auto r = ParseProxyRequestHead(
        "GET http://Example.com:8080/a/b?q=1 HTTP/1.1\r\n"
        "Host: Example.com:8080\r\nProxy-Connection: keep-alive\r\n"
        "Connection: keep-alive\r\nAccept: */*\r\n");
    CHECK(r.ok && !r.connect && r.host == "Example.com" && r.port == 8080);
    CHECK(r.forward.rfind("GET /a/b?q=1 HTTP/1.1\r\n", 0) == 0);
    CHECK(Has(r.forward, "Host: Example.com:8080\r\n"));
    CHECK(Has(r.forward, "Accept: */*\r\n"));
    CHECK(!Has(r.forward, "Proxy-Connection"));
    CHECK(!Has(r.forward, "keep-alive"));
    CHECK(r.forward.size() > 4 &&
          r.forward.size() >= 21 && r.forward.substr(r.forward.size() - 21) == "Connection: close\r\n\r\n");
  }
  {
    const auto r = ParseProxyRequestHead("GET http://example.com HTTP/1.0\r\n");
    CHECK(r.ok && r.port == 80 && r.forward.rfind("GET / HTTP/1.0\r\n", 0) == 0);
    CHECK(Has(r.forward, "Host: example.com\r\n"));
  }
  // PAC: PROXY first (WinHTTP/Qt understand it), SOCKS5 second, both on the
  // front; the direct suffixes stay DIRECT; private ranges stay DIRECT.
  {
    const std::string pac = aethone::BuildPacScript(4242, {"ir", "*.digikala.com", "bad host"});
    CHECK(Has(pac, "return \"PROXY 127.0.0.1:4242; SOCKS5 127.0.0.1:4242; DIRECT\";"));
    CHECK(Has(pac, "dnsDomainIs(host, \".ir\")"));
    CHECK(Has(pac, "host == \"digikala.com\""));
    CHECK(!Has(pac, "bad host"));
    CHECK(Has(pac, "isPlainHostName(host)"));
    CHECK(!Has(pac, "isInNet"));  // never a local DNS lookup from the PAC
  }
  CHECK(Has(aethone::BuildProxyBypassList(), "<local>"));
  // Routes file parsing: sections, kinds, private skip, CIDR normalisation.
  {
    const std::string file =
        "# header\n[block]\nads.example\n10.9.9.9/32\n[direct]\nprivate\nir\n"
        "xn--mgba3a4fra\ndomain:aparat.com\nfull:exact.example\n"
        "keyword:bank\n2.144.0.0/14, 5.22.0.0/17; 192.168.1.0/24\n"
        "ip:91.98.1.7\n5.22.10.9/12\n[other]\nnot.this\n";
    const auto sfx = aethone::ParseRouteDirectSuffixes(file);
    CHECK(sfx.size() == 4);
    CHECK(sfx.size() == 4 && sfx[0] == "ir" && sfx[1] == "xn--mgba3a4fra" &&
          sfx[2] == "aparat.com" && sfx[3] == "exact.example");
    const auto cidr = aethone::ParseRouteCidrs(file);
    CHECK(cidr.size() == 4);
    CHECK(cidr.size() == 4 && cidr[0] == "2.144.0.0/14" && cidr[1] == "5.22.0.0/17" &&
          cidr[2] == "91.98.1.7/32" && cidr[3] == "5.16.0.0/12");
    // A bare user list (no sections) is all [direct].
    const auto user = aethone::ParseRouteCidrs("1.2.3.0/24\nexample.org");
    CHECK(user.size() == 1 && user[0] == "1.2.3.0/24");
    CHECK(aethone::ParseRouteDirectSuffixes("1.2.3.0/24\nexample.org").size() == 1);
  }
  if (g_fail == 0) std::printf("proxy_text: all checks passed\n");
  return g_fail == 0 ? 0 : 1;
}
