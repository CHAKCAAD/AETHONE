// Host tests for guard_plan.cpp (Kill Switch option D). Run: scripts/check_proxy_text.sh
#include "../guard_plan.h"

#include <cstdio>
#include <set>
#include <string>

static int g_fail = 0, g_checks = 0;
#define CHECK(c)                                               \
  do {                                                         \
    ++g_checks;                                                \
    if (!(c)) {                                                \
      std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c); \
      ++g_fail;                                                \
    }                                                          \
  } while (0)

using namespace aethone::guard;

static int Count(const Plan& p, const std::string& prefix, Action a) {
  int n = 0;
  for (const auto& r : p.rows) n += (r.tag.rfind(prefix, 0) == 0 && r.action == a) ? 1 : 0;
  return n;
}

int main() {
  Config c;
  c.ownImages = {"C:\\Program Files\\AETHONE\\aethone.exe", "C:\\Program Files\\AETHONE\\cores\\psiphon.exe"};
  Plan p = Build(c);
  CHECK(p.errors.empty());
  // Hold (no TUN): no tun row, a full block on all four layers.
  CHECK(Count(p, "tun", Action::kPermit) == 0);
  CHECK(Count(p, "block-v4", Action::kBlock) == 2 && Count(p, "block-v6", Action::kBlock) == 2);
  for (const auto& r : p.rows) {
    if (r.action == Action::kBlock) CHECK(r.conditions.empty() && r.weight == 0);
    if (r.action == Action::kPermit) CHECK(r.weight > 0);
  }
  CHECK(Count(p, "own0", Action::kPermit) == 4 && Count(p, "own1", Action::kPermit) == 4);
  CHECK(Count(p, "loopback", Action::kPermit) == 4);
  CHECK(Count(p, "lan-", Action::kPermit) == 0);  // LAN off by default
  CHECK(Count(p, "dhcp4", Action::kPermit) == 1);
  // Every permit is narrow: no unconditioned permit row exists.
  for (const auto& r : p.rows) {
    if (r.action == Action::kPermit) CHECK(!r.conditions.empty());
  }
  // With a TUN.
  c.tunLuid = 0x1234;
  p = Build(c);
  CHECK(Count(p, "tun", Action::kPermit) == 4);
  int tunRows = 0;
  for (const auto& r : p.rows) tunRows += IsTunRow(r) ? 1 : 0;
  CHECK(tunRows == 4);
  // IPv6 off: no v6 permits at all, v6 still blocked.
  c.ipv6 = false;
  p = Build(c);
  for (const auto& r : p.rows) {
    const bool v6 = r.layer == Layer::kConnectV6 || r.layer == Layer::kRecvAcceptV6;
    if (v6 && r.action == Action::kPermit && r.tag.rfind("own", 0) != 0 &&
        r.tag.rfind("loopback", 0) != 0) {
      CHECK(false);
    }
  }
  CHECK(Count(p, "block-v6", Action::kBlock) == 2);
  c.ipv6 = true;
  // Direct CIDRs become narrow permits; a /0 is refused.
  c.directCidrs = {"203.0.113.0/24", "2001:db8::/32"};
  p = Build(c);
  CHECK(p.errors.empty() && Count(p, "direct0", Action::kPermit) == 2 &&
        Count(p, "direct1", Action::kPermit) == 2);
  c.directCidrs = {"0.0.0.0/0"};
  p = Build(c);
  CHECK(!p.errors.empty() && p.rows.empty());
  c.directCidrs = {"not-an-ip"};
  CHECK(!Build(c).errors.empty());
  c.directCidrs.clear();
  // Own images must be absolute (a bare name would permit any same-named exe).
  Config bad = c;
  bad.ownImages = {"aethone.exe"};
  CHECK(!Build(bad).errors.empty() && Build(bad).rows.empty());
  bad.ownImages.clear();
  CHECK(!Build(bad).errors.empty());
  // LAN on.
  c.allowLan = true;
  p = Build(c);
  CHECK(Count(p, "lan-", Action::kPermit) > 0);
  c.allowLan = false;
  // Scoped test mode: blocks only match the scope, nothing unconditioned.
  c.testScope = {"1.1.1.1/32", "1.0.0.1/32"};
  p = Build(c);
  CHECK(Count(p, "block-v", Action::kBlock) == 0);
  CHECK(Count(p, "block-scope", Action::kBlock) == 4);
  for (const auto& r : p.rows) {
    if (r.action == Action::kBlock) CHECK(r.conditions.size() == 1);
  }
  // CIDR parsing.
  Cidr x;
  CHECK(ParseCidr("10.1.2.3/8", &x) && !x.v6 && x.prefix == 8 && x.addr[1] == 1);
  CHECK(ParseCidr("2001:db8::1", &x) && x.v6 && x.prefix == 128 && x.addr[15] == 1 && x.addr[3] == 0xb8);
  CHECK(ParseCidr("::/0", &x) && x.prefix == 0);
  CHECK(!ParseCidr("1.2.3.4/33", &x) && !ParseCidr("256.1.1.1", &x) && !ParseCidr("1:2:3", &x));
  CHECK(!ParseCidr("1::2::3", &x));
  // Tags are unique per layer (WFP filter names are derived from them).
  std::set<std::string> seen;
  c.testScope.clear();
  c.directCidrs = {"203.0.113.0/24"};
  c.allowLan = true;
  p = Build(c);
  bool unique = true;
  for (const auto& r : p.rows) {
    unique = unique && seen.insert(r.tag + "/" + std::to_string(static_cast<int>(r.layer))).second;
  }
  CHECK(unique);
  if (g_fail == 0) std::printf("guard_plan: %d checks, all passed\n", g_checks);
  return g_fail == 0 ? 0 : 1;
}
