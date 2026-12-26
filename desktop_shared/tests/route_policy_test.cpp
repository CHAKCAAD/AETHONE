// Host unit tests for desktop_shared/route_policy.cpp (portable C++17).
// Mirrors android/app/src/test/.../routing/HybridPolicyTest.kt case-for-case
// where the semantics are shared, plus the desktop-only parts (Windows
// executables, per-app tunneling, the routing area, the JSON reader).
// Build + run: scripts/check_proxy_text.sh
#include "../desktop_routing.h"
#include "../route_policy.h"

#include <cstdio>
#include <string>
#include <vector>

static int g_fail = 0;
static int g_checks = 0;
#define CHECK(c)                                               \
  do {                                                         \
    ++g_checks;                                                \
    if (!(c)) {                                                \
      std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c); \
      ++g_fail;                                                \
    }                                                          \
  } while (0)

using namespace aethone::routing;

namespace {

std::string R(const std::string& id, const std::string& kind, const std::string& value,
              const std::string& tunnel, bool enabled = true) {
  return "{\"id\":\"" + id + "\",\"kind\":\"" + kind + "\",\"value\":\"" + JsonEscape(value) +
         "\",\"tunnel\":\"" + tunnel + "\",\"enabled\":" + (enabled ? "true" : "false") + "}";
}

std::string Doc(const std::vector<std::string>& rules) {
  std::string s =
      "{\"profile\":\"psiphonChain\",\"tunnels\":["
      "{\"id\":\"warpPsiphon\",\"endpoint\":\"127.0.0.1:1821\"},"
      "{\"id\":\"warp\",\"endpoint\":\"127.0.0.1:1819\"}],\"rules\":[";
  for (size_t i = 0; i < rules.size(); ++i) s += (i ? "," : "") + rules[i];
  return s + "]}";
}

std::shared_ptr<const Policy> P(const std::vector<std::string>& rules,
                                AppMode mode = AppMode::kAll,
                                const std::vector<std::string>& apps = {},
                                const std::string& routes = "") {
  return Policy::Build(Doc(rules), 1819, mode, apps, routes);
}

FlowQuery App(const std::string& path) {
  FlowQuery q;
  q.appPath = path;
  q.dst = {1, 1, 1, 1};
  q.port = 443;
  return q;
}
FlowQuery Name(const std::string& n) {
  FlowQuery q;
  q.domain = n;
  q.port = 443;
  return q;
}
FlowQuery Ip(std::vector<uint8_t> b) {
  FlowQuery q;
  q.dst = std::move(b);
  q.port = 443;
  return q;
}
std::vector<uint8_t> V6(const std::string& s) {
  std::vector<uint8_t> b;
  Policy::ParseAddress(s, &b);
  return b;
}
int Route(const Decision& d) {
  return d.kind == Decision::Kind::kTunnel ? d.tunnel : -1;
}

}  // namespace

int main() {
  // ---- app rules (Windows executables) ----
  {
    auto p = P({R("1", "app", "Telegram.exe", "warp")});
    CHECK(Route(p->Decide(App("c:\\users\\a\\appdata\\roaming\\telegram desktop\\telegram.exe"))) == 1);
    CHECK(Route(p->Decide(App("c:\\program files\\chrome\\chrome.exe"))) == 0);
    CHECK(Route(p->Decide(App(""))) == 0);
    CHECK(p->NeedsApp());
  }
  {
    auto p = P({R("1", "app", "C:/Program Files/Mozilla Firefox/firefox.exe", "warp")});
    CHECK(Route(p->Decide(App("c:\\program files\\mozilla firefox\\firefox.exe"))) == 1);
    CHECK(Route(p->Decide(App("d:\\portable\\firefox.exe"))) == 0);  // full path = exact
  }
  CHECK(Policy::CanonicalApp("telegram").empty());
  CHECK(Policy::CanonicalApp("dir\\telegram.exe").empty());
  CHECK(Policy::CanonicalApp("a*.exe").empty());
  CHECK(Policy::CanonicalApp(" Code.EXE ") == "code.exe");
  CHECK(Policy::CanonicalApp("\\\\srv\\share\\x.exe") == "\\\\srv\\share\\x.exe");

  // ---- exact / wildcard ----
  {
    auto p = P({R("1", "domain", "example.com", "warp")});
    CHECK(Route(p->Decide(Name("example.com"))) == 1);
    CHECK(Route(p->Decide(Name("EXAMPLE.com."))) == 1);
    CHECK(Route(p->Decide(Name("notexample.com"))) == 0);
    CHECK(Route(p->Decide(Name("www.example.com"))) == 0);
    CHECK(!p->NeedsApp());
  }
  {
    auto p = P({R("1", "wildcard", "*.example.com", "warp")});
    CHECK(Route(p->Decide(Name("www.example.com"))) == 1);
    CHECK(Route(p->Decide(Name("a.b.example.com"))) == 1);
    CHECK(Route(p->Decide(Name("example.com"))) == 0);
    CHECK(Route(p->Decide(Name("badexample.com"))) == 0);
  }
  {  // longest suffix wins
    auto p = P({R("g", "wildcard", "*.google.com", "warp"),
                R("m", "wildcard", "*.mail.google.com", "warpPsiphon")});
    CHECK(Route(p->Decide(Name("x.mail.google.com"))) == 0);
    CHECK(Route(p->Decide(Name("drive.google.com"))) == 1);
  }
  // punycode names pass; raw non-ASCII is refused here (Dart stores IDNA)
  CHECK(Policy::NormalizeName("xn--mgba3a4f16a.ir") == "xn--mgba3a4f16a.ir");
  CHECK(Policy::NormalizeName("\xd8\xa7.ir").empty());

  // ---- CIDR ----
  {
    auto p = P({R("1", "cidr", "1.1.1.1", "warp"), R("2", "cidr", "1.1.1.1/32", "warp")});
    CHECK(Route(p->Decide(Ip({1, 1, 1, 1}))) == 1);
    CHECK(Route(p->Decide(Ip({1, 1, 1, 2}))) == 0);
    CHECK(p->rejected().size() == 1 && p->rejected()[0].second == "duplicate");
  }
  {
    auto p = P({R("1", "cidr", "2606:4700:4700::1111", "warp"), R("2", "cidr", "2001:db8::/32", "warp")});
    CHECK(Route(p->Decide(Ip(V6("2606:4700:4700::1111")))) == 1);
    CHECK(Route(p->Decide(Ip(V6("2001:db8:1::5")))) == 1);
    CHECK(Route(p->Decide(Ip(V6("2001:db9::1")))) == 0);
    auto all4 = P({R("3", "cidr", "0.0.0.0/0", "warp")});
    CHECK(Route(all4->Decide(Ip(V6("::1")))) == 0);
  }
  {  // longest prefix first, ties to the earlier rule
    auto p = P({R("wide", "cidr", "10.0.0.0/8", "warp"), R("narrow", "cidr", "10.1.0.0/16", "warpPsiphon")});
    CHECK(p->Decide(Ip({10, 1, 2, 3})).ruleId == "narrow");
    CHECK(p->Decide(Ip({10, 2, 2, 3})).ruleId == "wide");
  }
  {  // a literal given in name form (proxy clients) hits the CIDR rules
    auto p = P({R("1", "cidr", "149.154.160.0/20", "warp")});
    CHECK(Route(p->Decide(Name("149.154.167.51"))) == 1);
  }

  // ---- priority ----
  {
    auto p = P({R("ip", "cidr", "157.240.0.0/16", "warp"), R("wild", "wildcard", "*.instagram.com", "warp"),
                R("exact", "domain", "instagram.com", "warp"), R("app", "app", "telegram.exe", "warp")});
    FlowQuery q = Name("instagram.com");
    q.appPath = "c:\\x\\telegram.exe";
    CHECK(p->Decide(q).ruleId == "app");
    CHECK(p->Decide(Name("instagram.com")).ruleId == "exact");
    CHECK(p->Decide(Name("www.instagram.com")).ruleId == "wild");
    CHECK(p->Decide(Ip({157, 240, 1, 1})).ruleId == "ip");
    CHECK(p->Decide(Name("other.org")).ruleId.empty());
  }
  {  // disabled rules are ignored
    auto p = P({R("1", "domain", "example.com", "warp", false)});
    CHECK(Route(p->Decide(Name("example.com"))) == 0);
  }
  {  // a tunnel this profile lacks refuses (fail-closed)
    auto p = P({R("1", "app", "telegram.exe", "tor")});
    const Decision d = p->Decide(App("c:\\t\\telegram.exe"));
    CHECK(d.kind == Decision::Kind::kRefuse && d.ruleId == "1");
    bool seen = false;
    for (const auto& r : p->rejected()) seen = seen || r.second == "tunnel-unavailable";
    CHECK(seen);
  }
  // canonical forms
  for (const char* bad : {"1.1.1.1/33", "192.168.1.5/24", "300.1.1.1", "01.1.1.1", "1.1.1", "::g", "1::2::3"}) {
    CHECK(Policy::Canonical(RuleKind::kCidr, bad).empty());
  }
  for (const char* bad : {"localhost", "-a.com", "a_b.com", "*.a.com", ""}) {
    CHECK(Policy::Canonical(RuleKind::kDomain, bad).empty());
  }
  CHECK(Policy::Canonical(RuleKind::kWildcard, "example.com").empty());
  CHECK(Policy::Canonical(RuleKind::kCidr, " 192.168.1.0/24 ") == "192.168.1.0/24");
  CHECK(Policy::Canonical(RuleKind::kCidr, "2001:DB8:0:0::/64") == "2001:db8::/64");
  CHECK(Policy::Canonical(RuleKind::kCidr, "::ffff:1.2.3.4") == "::ffff:102:304/128");
  CHECK(Policy::Canonical(RuleKind::kWildcard, "*.Example.COM") == "*.example.com");

  // ---- single-tunnel protocol (no hybrid document) ----
  {
    auto p = Policy::Build("", 1819, AppMode::kAll, {}, "");
    CHECK(p->tunnels().size() == 1 && p->tunnels()[0].port == 1819);
    CHECK(Route(p->Decide(Name("example.com"))) == 0);
  }
  {  // malformed document never throws, falls back to the default tunnel
    auto p = Policy::Build("{\"tunnels\":[", 1900, AppMode::kAll, {}, "");
    CHECK(p->tunnels().size() == 1 && p->tunnels()[0].port == 1900);
  }

  // ---- per-app tunneling ----
  {
    auto p = Policy::Build("", 1819, AppMode::kDisallow, {"steam.exe"}, "");
    CHECK(p->Decide(App("c:\\steam\\steam.exe")).kind == Decision::Kind::kDirect);
    CHECK(Route(p->Decide(App("c:\\x\\chrome.exe"))) == 0);
    CHECK(Route(p->Decide(App(""))) == 0);  // unknown owner stays tunneled
  }
  {
    auto p = Policy::Build("", 1819, AppMode::kAllow, {"chrome.exe"}, "");
    CHECK(Route(p->Decide(App("c:\\x\\chrome.exe"))) == 0);
    CHECK(p->Decide(App("c:\\x\\other.exe")).kind == Decision::Kind::kDirect);
    CHECK(Route(p->Decide(App(""))) == 0);
  }
  {  // degenerate allow-list = whole device
    auto p = Policy::Build("", 1819, AppMode::kAllow, {}, "");
    CHECK(!p->NeedsApp());
    CHECK(Route(p->Decide(App("c:\\x\\other.exe"))) == 0);
  }
  {  // per-app exclusion beats a hybrid app rule
    auto p = P({R("1", "app", "steam.exe", "warp")}, AppMode::kDisallow, {"steam.exe"});
    CHECK(p->Decide(App("c:\\s\\steam.exe")).kind == Decision::Kind::kDirect);
  }

  // ---- routing area ----
  {
    const std::string routes = "[direct]\nir\ndigikala.com\n5.0.0.0/8\n[block]\nads.digikala.com\n";
    auto p = P({R("1", "wildcard", "*.digikala.com", "warp")}, AppMode::kAll, {}, routes);
    CHECK(p->Decide(Name("shaparak.ir")).kind == Decision::Kind::kDirect);
    CHECK(p->Decide(Name("www.digikala.com")).kind == Decision::Kind::kDirect);
    CHECK(p->Decide(Name("ads.digikala.com")).kind == Decision::Kind::kRefuse);
    CHECK(p->Decide(Ip({5, 1, 2, 3})).kind == Decision::Kind::kDirect);
    CHECK(Route(p->Decide(Name("example.com"))) == 0);
  }

  // ---- JSON reader ----
  {
    Json j;
    CHECK(ParseJson("{\"a\":[1,2,{\"b\":\"x\\u00e9\\n\"}],\"t\":true,\"n\":null}", &j));
    CHECK(j.Get("a") && j.Get("a")->arr.size() == 3);
    CHECK(j.Get("a")->arr[2].Str("b") == "x\xc3\xa9\n");
    CHECK(j.Bool("t", false));
    CHECK(!ParseJson("{\"a\":1,}", &j));
    CHECK(!ParseJson("[1 2]", &j));
    CHECK(!ParseJson("\"\\ud800\"", &j));
    std::string deep(200, '[');
    CHECK(!ParseJson(deep, &j));
    CHECK(JsonEscape("a\"b\\\x01") == "a\\\"b\\\\\\u0001");
  }


  // ---- live state + zeptun answers (desktop_routing) ----
  {
    RoutingConfig cfg;
    cfg.hybridJson = Doc({R("1", "domain", "example.com", "warp")});
    cfg.defaultPort = 1821;
    CHECK(UpdateHybrid(cfg.hybridJson) == "not-running");
    Install(cfg);
    auto p = Current();
    Layout l;
    CHECK(RouteServersText(*p, 50123, &l) == "127.0.0.1:1819,127.0.0.1:50123");
    CHECK(l.tunnels == 2 && l.relay);
    Decision def;
    CHECK(ZeptunAnswer(def, l, false) == 0);
    const Decision r1 = p->Decide(Name("example.com"));
    CHECK(ZeptunAnswer(r1, l, false) == 16);
    Decision dir;
    dir.kind = Decision::Kind::kDirect;
    CHECK(ZeptunAnswer(dir, l, false) == 17);
    // Phase 2: UDP direct rides the relay's UDP ASSOCIATE (same index as TCP).
    CHECK(ZeptunAnswer(dir, l, true) == ZeptunAnswer(dir, l, false));
    CHECK(ZeptunAnswer(dir, l, true) != 3);
    Layout norelay;
    RouteServersText(*p, 0, &norelay);
    CHECK(ZeptunAnswer(dir, norelay, false) == 3);  // fail-closed
    Decision far;
    far.tunnel = 5;
    CHECK(ZeptunAnswer(far, l, false) == 3);
    Decision ref;
    ref.kind = Decision::Kind::kRefuse;
    CHECK(ZeptunAnswer(ref, l, false) == 3);
    // live update: same profile ok, another profile refused
    CHECK(UpdateHybrid(Doc({R("1", "domain", "example.org", "warp")})).empty());
    CHECK(Route(Current()->Decide(Name("example.org"))) == 1);
    CHECK(Route(Current()->Decide(Name("example.com"))) == 0);
    CHECK(UpdateHybrid("{\"profile\":\"torChain\",\"tunnels\":[{\"id\":\"a\",\"endpoint\":\"127.0.0.1:1820\"},"
                       "{\"id\":\"b\",\"endpoint\":\"127.0.0.1:1819\"}],\"rules\":[]}") == "profile-mismatch");
    UpdateRoutes("[direct]\nir\n");
    CHECK(Current()->Decide(Name("a.ir")).kind == Decision::Kind::kDirect);
    CountDecision(*Current(), Current()->Decide(Name("example.org")));
    CountDecision(*Current(), Current()->Decide(Name("a.ir")));
    CountUnattributed();
    const std::string st = StatusJson(true);
    Json js;
    CHECK(ParseJson(st, &js));
    CHECK(js.Bool("live", false) && js.Str("profile") == "psiphonChain");
    CHECK(js.Get("routed") && js.Get("routed")->Get("warp") && js.Get("routed")->Get("warp")->n == 1);
    CHECK(js.Get("hits") && js.Get("hits")->Get("1"));
    CHECK(js.Get("direct") && js.Get("direct")->n == 1);
    CHECK(js.Get("unattributed") && js.Get("unattributed")->n == 1);
    Clear();
    CHECK(!Current());
    Json js2;
    CHECK(ParseJson(StatusJson(true), &js2) && !js2.Bool("live", true));
  }
  {  // single-tunnel: no extra routes, the relay is route 16
    RoutingConfig cfg;
    cfg.defaultPort = 1819;
    cfg.appMode = AppMode::kDisallow;
    cfg.apps = {"steam.exe"};
    Install(cfg);
    Layout l;
    CHECK(RouteServersText(*Current(), 40000, &l) == "127.0.0.1:40000");
    CHECK(ZeptunAnswer(Current()->Decide(App("c:\\s\\steam.exe")), l, false) == 16);
    Clear();
  }

  // ---- TGP: the built-in forced-direct images (evaluated FIRST) ----
  {
    const std::string tgp = "C:\\Program Files\\AETHONE\\tgproxy\\aethone-tgproxy.exe";
    const std::string tgpLow = "c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe";
    const std::string tg = "c:\\program files\\telegram desktop\\telegram.exe";
    const std::string routes = "[block]\n1.1.1.1\n[direct]\n";
    // every user rule that would catch the proxy: an app rule to a tunnel, a
    // [block] on its destination, per-app "allow" mode not listing it
    const std::vector<std::string> rules = {R("1", "app", tgpLow, "warp"), R("2", "app", "aethone-tgproxy.exe", "warp"),
                                            R("3", "cidr", "1.1.1.0/24", "warp"), R("4", "app", tg, "warp")};
    auto p = Policy::Build(Doc(rules), 1819, AppMode::kAllow, {"telegram.exe"}, routes, {tgp, "", "bare.exe", tgp});
    CHECK(p->forcedDirect().size() == 1 && p->forcedDirect()[0] == tgpLow);
    CHECK(p->NeedsApp());
    const Decision d = p->Decide(App(tgpLow));
    CHECK(d.kind == Decision::Kind::kDirect && std::string(d.reason) == "forced-direct");
    // name / CIDR destinations as well
    FlowQuery qn = Name("kws2.web.telegram.org");
    qn.appPath = tgpLow;
    CHECK(p->Decide(qn).kind == Decision::Kind::kDirect);
    // a forced-direct flow goes to the relay route, or is rejected without one
    Layout withRelay;
    withRelay.tunnels = 2;
    withRelay.relay = true;
    CHECK(ZeptunAnswer(d, withRelay, false) == 17);
    CHECK(ZeptunAnswer(d, Layout{}, false) == kRouteReject);
    // the SAME rules decide every other app exactly as without the list
    auto base = Policy::Build(Doc(rules), 1819, AppMode::kAllow, {"telegram.exe"}, routes);
    for (const std::string& other : {tg, std::string("c:\\games\\steam.exe"),
                                     std::string("c:\\elsewhere\\aethone-tgproxy.exe"), std::string("")}) {
      const Decision a = p->Decide(App(other));
      const Decision b = base->Decide(App(other));
      CHECK(a.kind == b.kind && a.tunnel == b.tunnel && std::string(a.reason) == std::string(b.reason));
      CHECK(std::string(a.reason) != "forced-direct");
    }
    // a same-named binary elsewhere is NOT forced direct (exact path only)
    CHECK(std::string(p->Decide(App("c:\\elsewhere\\aethone-tgproxy.exe")).reason) != "forced-direct");
    // an unattributed flow is never forced direct
    CHECK(std::string(p->Decide(Ip({1, 1, 1, 1})).reason) != "forced-direct");
    // bare names / relative paths are refused for the list
    auto q = Policy::Build("", 1819, AppMode::kAll, {}, "", {"aethone-tgproxy.exe", "tgproxy\\aethone-tgproxy.exe"});
    CHECK(q->forcedDirect().empty() && !q->NeedsApp());
    // without the list nothing changes (default argument)
    CHECK(base->forcedDirect().empty());

    // live: SetForcedDirect rebuilds the installed policy at once, keeps the
    // user's config, survives Clear() and applies to the next Install
    RoutingConfig cfg;
    cfg.defaultPort = 1819;
    cfg.hybridJson = Doc(rules);
    Install(cfg);
    CHECK(Current()->Decide(App(tgpLow)).kind == Decision::Kind::kTunnel);
    SetForcedDirect({tgp});
    CHECK(ForcedDirect().size() == 1);
    CHECK(Current()->Decide(App(tgpLow)).kind == Decision::Kind::kDirect);
    CHECK(Current()->Decide(App(tg)).kind == Decision::Kind::kTunnel && Current()->Decide(App(tg)).tunnel == 1);
    CHECK(UpdateHybrid(Doc(rules)).empty());
    CHECK(Current()->Decide(App(tgpLow)).kind == Decision::Kind::kDirect);
    UpdateRoutes("[block]\n1.1.1.1\n");
    CHECK(Current()->Decide(App(tgpLow)).kind == Decision::Kind::kDirect);
    Clear();
    CHECK(!Current());
    SetForcedDirect({tgp});  // no live policy: remembered only
    Install(cfg);
    CHECK(Current()->Decide(App(tgpLow)).kind == Decision::Kind::kDirect);
    SetForcedDirect({});
    CHECK(Current()->Decide(App(tgpLow)).kind == Decision::Kind::kTunnel);
    CHECK(!Current()->forcedDirect().size());
    Clear();
  }

  if (g_fail == 0) std::printf("route_policy: %d checks, all passed\n", g_checks);
  return g_fail == 0 ? 0 : 1;
}
