// guard_plan.cpp — see guard_plan.h.
#include "guard_plan.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sstream>

namespace aethone {
namespace guard {

namespace {

bool ParseV4(const std::string& s, uint8_t out[4]) {
  int part = 0;
  long v = -1;
  for (size_t i = 0; i <= s.size(); ++i) {
    const char ch = i < s.size() ? s[i] : '.';
    if (ch >= '0' && ch <= '9') {
      v = (v < 0 ? 0 : v) * 10 + (ch - '0');
      if (v > 255) return false;
    } else if (ch == '.') {
      if (v < 0 || part > 3) return false;
      out[part++] = static_cast<uint8_t>(v);
      v = -1;
    } else {
      return false;
    }
  }
  return part == 4;
}

bool ParseV6(const std::string& s, uint8_t out[16]) {
  std::memset(out, 0, 16);
  if (s.empty()) return false;
  const size_t dbl = s.find("::");
  if (dbl != std::string::npos && s.find("::", dbl + 1) != std::string::npos) return false;
  auto groups = [](const std::string& part, std::vector<uint16_t>* g) {
    if (part.empty()) return true;
    size_t i = 0;
    while (i <= part.size()) {
      size_t j = part.find(':', i);
      if (j == std::string::npos) j = part.size();
      const std::string h = part.substr(i, j - i);
      if (h.empty() || h.size() > 4) return false;
      unsigned v = 0;
      for (char c : h) {
        v <<= 4;
        if (c >= '0' && c <= '9') v |= static_cast<unsigned>(c - '0');
        else if (c >= 'a' && c <= 'f') v |= static_cast<unsigned>(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') v |= static_cast<unsigned>(c - 'A' + 10);
        else return false;
      }
      g->push_back(static_cast<uint16_t>(v));
      i = j + 1;
      if (j == part.size()) break;
    }
    return true;
  };
  std::vector<uint16_t> head, tail;
  if (dbl == std::string::npos) {
    if (!groups(s, &head) || head.size() != 8) return false;
  } else {
    if (!groups(s.substr(0, dbl), &head) || !groups(s.substr(dbl + 2), &tail)) return false;
    if (head.size() + tail.size() > 7) return false;
  }
  for (size_t i = 0; i < head.size(); ++i) {
    out[2 * i] = static_cast<uint8_t>(head[i] >> 8);
    out[2 * i + 1] = static_cast<uint8_t>(head[i] & 0xff);
  }
  for (size_t i = 0; i < tail.size(); ++i) {
    const size_t k = 8 - tail.size() + i;
    out[2 * k] = static_cast<uint8_t>(tail[i] >> 8);
    out[2 * k + 1] = static_cast<uint8_t>(tail[i] & 0xff);
  }
  return true;
}

Condition Cond(Condition::Kind k) {
  Condition c;
  c.kind = k;
  return c;
}
Condition Num(Condition::Kind k, uint32_t n) {
  Condition c = Cond(k);
  c.number = n;
  return c;
}
Condition Remote(const Cidr& x) {
  Condition c = Cond(Condition::Kind::kRemoteCidr);
  c.cidr = x;
  return c;
}

bool IsAbsWinPath(const std::string& p) {
  return p.size() > 3 && ((p[0] >= 'A' && p[0] <= 'Z') || (p[0] >= 'a' && p[0] <= 'z')) &&
         p[1] == ':' && (p[2] == '\\' || p[2] == '/');
}

}  // namespace

bool ParseCidr(const std::string& text, Cidr* out) {
  *out = Cidr{};
  const size_t slash = text.find('/');
  const std::string a = text.substr(0, slash);
  if (a.find(':') != std::string::npos) {
    out->v6 = true;
    if (!ParseV6(a, out->addr)) return false;
    out->prefix = 128;
  } else {
    if (!ParseV4(a, out->addr)) return false;
    out->prefix = 32;
  }
  if (slash != std::string::npos) {
    const std::string p = text.substr(slash + 1);
    if (p.empty() || p.size() > 3) return false;
    int v = 0;
    for (char c : p) {
      if (c < '0' || c > '9') return false;
      v = v * 10 + (c - '0');
    }
    if (v > (out->v6 ? 128 : 32)) return false;
    out->prefix = v;
  }
  return true;
}

bool IsTunRow(const Row& r) { return r.tag.rfind("tun-", 0) == 0; }

Plan Build(const Config& c) {
  Plan p;
  using K = Condition::Kind;
  const Layer v4[] = {Layer::kConnectV4, Layer::kRecvAcceptV4};
  const Layer v6[] = {Layer::kConnectV6, Layer::kRecvAcceptV6};
  auto both = [&](const std::string& tag, Action a, uint8_t w,
                  const std::vector<Condition>& conds, bool with6) {
    for (Layer l : v4) p.rows.push_back(Row{tag + "-v4", l, a, w, conds});
    if (with6) {
      for (Layer l : v6) p.rows.push_back(Row{tag + "-v6", l, a, w, conds});
    }
  };
  if (c.ownImages.empty()) p.errors.push_back("no own image to permit (would cut AETHONE itself)");
  for (const auto& img : c.ownImages) {
    // A bare name would permit ANY executable with that name: refused.
    if (!IsAbsWinPath(img)) p.errors.push_back("own image is not an absolute path: " + img);
  }
  std::vector<Cidr> scope;
  for (const auto& s : c.testScope) {
    Cidr x;
    if (!ParseCidr(s, &x)) p.errors.push_back("bad test scope: " + s);
    else scope.push_back(x);
  }
  std::vector<Cidr> direct;
  for (const auto& s : c.directCidrs) {
    Cidr x;
    if (!ParseCidr(s, &x)) {
      p.errors.push_back("bad direct CIDR: " + s);
      continue;
    }
    // A /0 "direct" would turn the kill switch off silently: refused.
    if (x.prefix == 0) {
      p.errors.push_back("direct CIDR covers everything: " + s);
      continue;
    }
    direct.push_back(x);
  }
  if (!p.errors.empty()) {
    p.rows.clear();
    return p;
  }
  // 15 — loopback (the front, the relay, every core listener).
  both("loopback", Action::kPermit, 15, {Cond(K::kLoopback)}, true);
  // 14 — AETHONE's own images.
  for (size_t i = 0; i < c.ownImages.size(); ++i) {
    Condition a = Cond(K::kAppPath);
    a.path = c.ownImages[i];
    both("own" + std::to_string(i), Action::kPermit, 14, {a}, true);
  }
  // 13 — the TUN (only while one is up; a hold has no such row).
  if (c.tunLuid != 0) {
    Condition t = Cond(K::kInterfaceLuid);
    t.luid = c.tunLuid;
    both("tun", Action::kPermit, 13, {t}, c.ipv6);
  }
  // 12 — keep the physical link alive: DHCPv4 client, DHCPv6 client, NDP.
  p.rows.push_back(Row{"dhcp4", Layer::kConnectV4, Action::kPermit, 12,
                       {Num(K::kProtocol, 17), Num(K::kLocalPort, 68), Num(K::kRemotePort, 67)}});
  if (c.ipv6) {
    p.rows.push_back(Row{"dhcp6", Layer::kConnectV6, Action::kPermit, 12,
                         {Num(K::kProtocol, 17), Num(K::kLocalPort, 546), Num(K::kRemotePort, 547)}});
    Cidr ll;
    ParseCidr("fe80::/10", &ll);
    Cidr mc;
    ParseCidr("ff02::/16", &mc);
    for (Layer l : v6) {
      p.rows.push_back(Row{"ndp-ll", l, Action::kPermit, 12, {Num(K::kProtocol, 58), Remote(ll)}});
      p.rows.push_back(Row{"ndp-mc", l, Action::kPermit, 12, {Num(K::kProtocol, 58), Remote(mc)}});
    }
  }
  // 11 — the user's [direct] CIDRs: they are TUN route excludes, so their
  // packets leave the physical NIC from the app itself (not via the relay).
  for (size_t i = 0; i < direct.size(); ++i) {
    const Cidr& d = direct[i];
    if (d.v6 && !c.ipv6) continue;
    for (Layer l : d.v6 ? v6 : v4) {
      p.rows.push_back(Row{"direct" + std::to_string(i), l, Action::kPermit, 11, {Remote(d)}});
    }
  }
  // 10 — LAN (optional).
  if (c.allowLan) {
    const char* lan4[] = {"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16",
                          "224.0.0.0/4", "255.255.255.255/32"};
    for (const char* s : lan4) {
      Cidr x;
      ParseCidr(s, &x);
      for (Layer l : v4) p.rows.push_back(Row{std::string("lan-") + s, l, Action::kPermit, 10, {Remote(x)}});
    }
    if (c.ipv6) {
      const char* lan6[] = {"fe80::/10", "fc00::/7", "ff00::/8"};
      for (const char* s : lan6) {
        Cidr x;
        ParseCidr(s, &x);
        for (Layer l : v6) p.rows.push_back(Row{std::string("lan-") + s, l, Action::kPermit, 10, {Remote(x)}});
      }
    }
  }
  // 0 — block the rest (v4 + v6, connect + accept).
  if (scope.empty()) {
    for (Layer l : v4) p.rows.push_back(Row{"block-v4", l, Action::kBlock, 0, {}});
    for (Layer l : v6) p.rows.push_back(Row{"block-v6", l, Action::kBlock, 0, {}});
  } else {
    for (size_t i = 0; i < scope.size(); ++i) {
      for (Layer l : scope[i].v6 ? v6 : v4) {
        p.rows.push_back(Row{"block-scope" + std::to_string(i), l, Action::kBlock, 0, {Remote(scope[i])}});
      }
    }
  }
  return p;
}

std::string Describe(const Plan& p) {
  static const char* kLayer[] = {"connect4", "connect6", "accept4", "accept6"};
  std::ostringstream o;
  for (const auto& r : p.rows) {
    o << r.tag << ' ' << kLayer[static_cast<int>(r.layer)] << ' '
      << (r.action == Action::kPermit ? "permit" : "block") << " w" << int(r.weight)
      << " c" << r.conditions.size() << '\n';
  }
  for (const auto& e : p.errors) o << "error: " << e << '\n';
  return o.str();
}

}  // namespace guard
}  // namespace aethone
