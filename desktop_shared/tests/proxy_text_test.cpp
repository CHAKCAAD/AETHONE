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
  // Round 32 routing (Iran profile): the front's own direct decision.
  {
    const std::string file =
        "[block]\nads.ir\nport:25\n[direct]\nprivate\nir\nxn--mgba3a4fra\n"
        "digikala.com\nfull:exact.example\nkeyword:bank\n2.144.0.0/14\n"
        "ip:91.98.1.7\nregexp:^foo\n2a01::/16\nport:6000-6001\n";
    const aethone::RouteRules r = aethone::ParseRouteRules(file);
    CHECK(r.direct.suffixes.size() == 3);
    CHECK(r.direct.nets.size() == 2);
    CHECK(r.direct.unsupported == 2);  // regexp + IPv6 range
    CHECK(r.direct.privateRanges);
    CHECK(r.block.suffixes.size() == 1 && r.block.ports.size() == 1);
    // The owner's case: ipmyp.ir goes DIRECT from the front.
    CHECK(aethone::FrontDialsDirect(r, "ipmyp.ir", 443));
    CHECK(aethone::FrontDialsDirect(r, "WWW.IPMYP.IR.", 443));
    CHECK(aethone::FrontDialsDirect(r, "ir", 443));
    CHECK(aethone::FrontDialsDirect(r, "www.digikala.com", 443));
    CHECK(!aethone::FrontDialsDirect(r, "notdigikala.com", 443));
    CHECK(!aethone::FrontDialsDirect(r, "example.com", 443));
    CHECK(!aethone::FrontDialsDirect(r, "iran.com", 443));
    CHECK(aethone::FrontDialsDirect(r, "exact.example", 80));
    CHECK(!aethone::FrontDialsDirect(r, "a.exact.example", 80));
    CHECK(aethone::FrontDialsDirect(r, "mybank.example", 443));
    CHECK(aethone::FrontDialsDirect(r, "2.145.3.4", 443));
    CHECK(!aethone::FrontDialsDirect(r, "2.148.0.1", 443));
    CHECK(aethone::FrontDialsDirect(r, "91.98.1.7", 443));
    CHECK(aethone::FrontDialsDirect(r, "192.168.1.10", 80));
    CHECK(aethone::FrontDialsDirect(r, "100.64.0.1", 80));
    CHECK(aethone::FrontDialsDirect(r, "localhost", 80));
    CHECK(aethone::FrontDialsDirect(r, "[fd00::1]", 80));
    CHECK(!aethone::FrontDialsDirect(r, "2a01::1", 80));  // v6 ranges: core
    CHECK(aethone::FrontDialsDirect(r, "example.com", 6001));
    // Block wins over direct (the core then refuses it).
    CHECK(!aethone::FrontDialsDirect(r, "ads.ir", 443));
    CHECK(!aethone::FrontDialsDirect(r, "x.ads.ir", 443));
    CHECK(!aethone::FrontDialsDirect(r, "mail.ir", 25));
    // A bare user list is all [direct]; no rules -> never direct.
    const aethone::RouteRules user = aethone::ParseRouteRules("example.org\n1.2.3.0/24");
    CHECK(aethone::FrontDialsDirect(user, "a.example.org", 443));
    CHECK(aethone::FrontDialsDirect(user, "1.2.3.9", 443));
    CHECK(user.block.empty());
    const aethone::RouteRules none = aethone::ParseRouteRules("");
    CHECK(none.direct.empty() && !aethone::FrontDialsDirect(none, "ipmyp.ir", 443));
  }
  // zeptun's 32-slot exclude list: private first, then the widest ranges.
  {
    const std::vector<std::string> cidrs = {"2.57.3.0/24", "2.144.0.0/14",
                                            "2.176.0.0/12", "5.22.0.0/17",
                                            "5.52.0.0/16", "2.176.0.0/12"};
    const auto picked = aethone::SelectTunExcludes(cidrs, 7, true);
    CHECK(picked.size() == 7);
    CHECK(picked.size() == 7 && picked[0] == "10.0.0.0/8" &&
          picked[3] == "100.64.0.0/10" && picked[4] == "2.176.0.0/12" &&
          picked[5] == "2.144.0.0/14" && picked[6] == "5.52.0.0/16");
    const auto noPriv = aethone::SelectTunExcludes(cidrs, 100, false);
    CHECK(noPriv.size() == 5);  // the duplicate /12 dropped
    CHECK(aethone::SelectTunExcludes(cidrs, 0, true).empty());
  }
  // The real Iran profile: the parser sees every range, and the front
  // matches the ccTLD rule.
  {
    std::FILE* f = std::fopen("../../assets/routing/direct-ir.txt", "rb");
    CHECK(f != nullptr);
    if (f != nullptr) {
      std::string text;
      char buf[4096];
      size_t n = 0;
      while ((n = std::fread(buf, 1, sizeof(buf), f)) > 0) text.append(buf, n);
      std::fclose(f);
      const aethone::RouteRules ir = aethone::ParseRouteRules(text);
      // Round 33 — geoip:ir + geosite:ir (scripts/update_routing_ir.py):
      // well over 1500 IPv4 ranges and 20000 names; the IPv6 ranges are
      // counted as unsupported here (the core routes those).
      CHECK(ir.direct.nets.size() > 1500);
      CHECK(ir.direct.suffixes.size() > 20000);
      CHECK(ir.direct.unsupported > 0);
      CHECK(aethone::FrontDialsDirect(ir, "ipmyp.ir", 443));
      CHECK(aethone::FrontDialsDirect(ir, "www.aparat.com", 443));
      CHECK(aethone::FrontDialsDirect(ir, "snapp.taxi", 443));
      CHECK(aethone::FrontDialsDirect(ir, "api.snapp.taxi", 443));
      CHECK(!aethone::FrontDialsDirect(ir, "www.google.com", 443));
      CHECK(!aethone::FrontDialsDirect(ir, "telegram.org", 443));
      CHECK(!aethone::FrontDialsDirect(ir, "taxi", 443));
      const auto ex = aethone::SelectTunExcludes(aethone::ParseRouteCidrs(text), 8, true);
      CHECK(ex.size() == 8);
    }
  }
  if (g_fail == 0) std::printf("proxy_text: all checks passed\n");
  return g_fail == 0 ? 0 : 1;
}
