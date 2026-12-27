// route_policy.cpp — see route_policy.h. Portable C++17, no OS headers.
#include "route_policy.h"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <cstring>

namespace aethone {
namespace routing {

namespace {

std::string Lower(std::string s) {
  for (char& c : s) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  return s;
}

std::string Trim(const std::string& s) {
  size_t a = 0, b = s.size();
  while (a < b && std::isspace(static_cast<unsigned char>(s[a]))) ++a;
  while (b > a && std::isspace(static_cast<unsigned char>(s[b - 1]))) --b;
  return s.substr(a, b - a);
}

bool ValidLabel(const std::string& l) {
  if (l.empty() || l.size() > 63) return false;
  for (size_t i = 0; i < l.size(); ++i) {
    const char c = l[i];
    const bool alnum = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
    if (alnum) continue;
    if (c == '-' && i != 0 && i + 1 != l.size()) continue;
    return false;
  }
  return true;
}

bool ParseV4(const std::string& s, uint8_t out[4]) {
  int part = 0;
  size_t i = 0;
  while (part < 4) {
    if (i >= s.size() || !std::isdigit(static_cast<unsigned char>(s[i]))) return false;
    int v = 0, digits = 0;
    const size_t start = i;
    while (i < s.size() && std::isdigit(static_cast<unsigned char>(s[i]))) {
      v = v * 10 + (s[i] - '0');
      ++i;
      if (++digits > 3) return false;
    }
    if (digits > 1 && s[start] == '0') return false;  // no octal-looking parts
    if (v > 255) return false;
    out[part++] = static_cast<uint8_t>(v);
    if (part < 4) {
      if (i >= s.size() || s[i] != '.') return false;
      ++i;
    }
  }
  return i == s.size();
}

int HexVal(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

// RFC 4291 text form (with "::" and an optional dotted IPv4 tail).
bool ParseV6(const std::string& s, uint8_t out[16]) {
  if (s.empty() || s.size() > 45) return false;
  uint16_t words[8] = {0};
  int n = 0, gap = -1;
  size_t i = 0;
  if (s.compare(0, 2, "::") == 0) {
    gap = 0;
    i = 2;
    if (i == s.size()) {
      std::memset(out, 0, 16);
      return true;
    }
  } else if (s[0] == ':') {
    return false;
  }
  while (i < s.size()) {
    if (n >= 8) return false;
    // dotted IPv4 tail?
    const size_t colon = s.find(':', i);
    const std::string tok = s.substr(i, colon == std::string::npos ? std::string::npos : colon - i);
    if (tok.find('.') != std::string::npos) {
      if (colon != std::string::npos || n > 6) return false;
      uint8_t v4[4];
      if (!ParseV4(tok, v4)) return false;
      words[n++] = static_cast<uint16_t>((v4[0] << 8) | v4[1]);
      words[n++] = static_cast<uint16_t>((v4[2] << 8) | v4[3]);
      i = s.size();
      break;
    }
    if (tok.empty() || tok.size() > 4) return false;
    int v = 0;
    for (char c : tok) {
      const int h = HexVal(c);
      if (h < 0) return false;
      v = v * 16 + h;
    }
    words[n++] = static_cast<uint16_t>(v);
    if (colon == std::string::npos) {
      i = s.size();
      break;
    }
    i = colon + 1;
    if (i < s.size() && s[i] == ':') {
      if (gap >= 0) return false;
      gap = n;
      ++i;
      if (i == s.size()) break;
    } else if (i == s.size()) {
      return false;  // trailing single colon
    }
  }
  if (gap < 0 && n != 8) return false;
  if (gap >= 0 && n > 7) return false;
  uint16_t full[8] = {0};
  if (gap < 0) {
    std::memcpy(full, words, sizeof(full));
  } else {
    const int tail = n - gap;
    for (int k = 0; k < gap; ++k) full[k] = words[k];
    for (int k = 0; k < tail; ++k) full[8 - tail + k] = words[gap + k];
  }
  for (int k = 0; k < 8; ++k) {
    out[2 * k] = static_cast<uint8_t>(full[k] >> 8);
    out[2 * k + 1] = static_cast<uint8_t>(full[k] & 0xFF);
  }
  return true;
}

std::string FormatAddress(const std::vector<uint8_t>& b) {
  if (b.size() == 4) {
    return std::to_string(b[0]) + "." + std::to_string(b[1]) + "." +
           std::to_string(b[2]) + "." + std::to_string(b[3]);
  }
  // RFC 5952: lower-case, longest zero run (>= 2) compressed.
  uint16_t w[8];
  for (int k = 0; k < 8; ++k) w[k] = static_cast<uint16_t>((b[static_cast<size_t>(2 * k)] << 8) | b[static_cast<size_t>(2 * k + 1)]);
  int best = -1, bestLen = 0;
  for (int k = 0; k < 8;) {
    if (w[k] != 0) {
      ++k;
      continue;
    }
    int j = k;
    while (j < 8 && w[j] == 0) ++j;
    if (j - k > bestLen && j - k >= 2) {
      best = k;
      bestLen = j - k;
    }
    k = j;
  }
  static const char* hex = "0123456789abcdef";
  std::string out;
  for (int k = 0; k < 8; ++k) {
    if (k == best) {
      out += "::";
      k += bestLen - 1;
      continue;
    }
    if (!out.empty() && out.back() != ':') out += ':';
    std::string word;
    uint16_t v = w[k];
    do {
      word.insert(word.begin(), hex[v & 0xF]);
      v >>= 4;
    } while (v);
    out += word;
  }
  return out;
}

std::string Basename(const std::string& path) {
  const size_t slash = path.find_last_of("\\/");
  return slash == std::string::npos ? path : path.substr(slash + 1);
}

}  // namespace

AppMode AppModeFromName(const std::string& name) {
  if (name == "allow") return AppMode::kAllow;
  if (name == "disallow") return AppMode::kDisallow;
  return AppMode::kAll;
}

bool Cidr::Contains(const uint8_t* addr, size_t len) const {
  if (len != bytes.size()) return false;
  int bits = prefix;
  size_t i = 0;
  while (bits > 0) {
    const uint8_t mask = bits >= 8 ? 0xFF : static_cast<uint8_t>((0xFF << (8 - bits)) & 0xFF);
    if ((addr[i] & mask) != (bytes[i] & mask)) return false;
    bits -= 8;
    ++i;
  }
  return true;
}

// Lower-case ASCII host name (labels 1..63, total <= 253, at least two
// labels). Non-ASCII input is refused here — the Dart editor stores names in
// their IDNA (punycode) form already, exactly like HybridPolicy.kt.
std::string Policy::NormalizeName(const std::string& in) {
  std::string s = Lower(Trim(in));
  while (!s.empty() && s.back() == '.') s.pop_back();
  if (s.empty() || s.size() > 253) return "";
  for (unsigned char c : s) {
    if (c >= 0x80) return "";
  }
  size_t start = 0, labels = 0;
  for (;;) {
    const size_t dot = s.find('.', start);
    const std::string label = s.substr(start, dot == std::string::npos ? std::string::npos : dot - start);
    if (!ValidLabel(label)) return "";
    ++labels;
    if (dot == std::string::npos) break;
    start = dot + 1;
  }
  return labels >= 2 ? s : "";
}

bool Policy::ParseAddress(const std::string& host, std::vector<uint8_t>* out) {
  uint8_t v4[4];
  if (ParseV4(host, v4)) {
    out->assign(v4, v4 + 4);
    return true;
  }
  if (host.find(':') != std::string::npos) {
    uint8_t v6[16];
    if (ParseV6(host, v6)) {
      out->assign(v6, v6 + 16);
      return true;
    }
  }
  return false;
}

bool Policy::ParseCidr(const std::string& in, Cidr* out) {
  const std::string text = Trim(in);
  const size_t slash = text.find('/');
  const std::string host = slash == std::string::npos ? text : text.substr(0, slash);
  std::vector<uint8_t> bytes;
  if (!ParseAddress(host, &bytes)) return false;
  const int max = static_cast<int>(bytes.size() * 8);
  int prefix = max;
  if (slash != std::string::npos) {
    const std::string p = text.substr(slash + 1);
    if (p.empty() || p.size() > 3) return false;
    for (char c : p) {
      if (!std::isdigit(static_cast<unsigned char>(c))) return false;
    }
    prefix = std::atoi(p.c_str());
  }
  if (prefix < 0 || prefix > max) return false;
  for (int bit = prefix; bit < max; ++bit) {
    if ((bytes[static_cast<size_t>(bit / 8)] >> (7 - bit % 8)) & 1) return false;  // host bits set
  }
  out->bytes = bytes;
  out->prefix = prefix;
  return true;
}

std::string Policy::CanonicalApp(const std::string& in) {
  std::string s = Lower(Trim(in));
  std::replace(s.begin(), s.end(), '/', '\\');
  if (s.size() < 5 || s.size() > 1024) return "";
  if (s.compare(s.size() - 4, 4, ".exe") != 0) return "";
  for (char c : s) {
    if (static_cast<unsigned char>(c) < 0x20 || c == '"' || c == '*' || c == '?' ||
        c == '<' || c == '>' || c == '|') {
      return "";
    }
  }
  const bool absolute = (s.size() > 3 && std::isalpha(static_cast<unsigned char>(s[0])) &&
                         s[1] == ':' && s[2] == '\\') ||
                        s.compare(0, 2, "\\\\") == 0;
  if (absolute) return s;
  // A bare image name: no separators, no drive.
  if (s.find('\\') != std::string::npos || s.find(':') != std::string::npos) return "";
  return s;
}

std::string Policy::Canonical(RuleKind kind, const std::string& value) {
  switch (kind) {
    case RuleKind::kApp:
      return CanonicalApp(value);
    case RuleKind::kDomain:
      return NormalizeName(value);
    case RuleKind::kWildcard: {
      const std::string v = Trim(value);
      if (v.compare(0, 2, "*.") != 0) return "";
      const std::string n = NormalizeName(v.substr(2));
      return n.empty() ? "" : "*." + n;
    }
    case RuleKind::kCidr: {
      Cidr c;
      if (!ParseCidr(value, &c)) return "";
      return FormatAddress(c.bytes) + "/" + std::to_string(c.prefix);
    }
  }
  return "";
}

bool Policy::AppMatches(const std::string& ruleValue, const std::string& appPath) {
  if (ruleValue.empty() || appPath.empty()) return false;
  if (ruleValue.find('\\') != std::string::npos) return ruleValue == appPath;
  return Basename(appPath) == ruleValue;
}

std::shared_ptr<const Policy> Policy::Build(const std::string& hybridJson,
                                            int defaultPort, AppMode appMode,
                                            const std::vector<std::string>& appApps,
                                            const std::string& routesText,
                                            const std::vector<std::string>& forcedDirect) {
  auto p = std::make_shared<Policy>();
  p->appMode_ = appMode;
  // TGP: exact absolute image paths only — a bare name would also match a
  // user's own program of the same name elsewhere on disk
  for (const auto& f : forcedDirect) {
    const std::string c = CanonicalApp(f);
    if (c.empty() || c.find('\\') == std::string::npos) continue;
    if (std::find(p->forcedDirect_.begin(), p->forcedDirect_.end(), c) == p->forcedDirect_.end()) {
      p->forcedDirect_.push_back(c);
    }
  }
  for (const auto& a : appApps) {
    const std::string c = CanonicalApp(a);
    if (!c.empty() && std::find(p->appApps_.begin(), p->appApps_.end(), c) == p->appApps_.end()) {
      p->appApps_.push_back(c);
    }
  }
  // A degenerate allow-list (nothing picked) falls back to whole-device, as
  // on Android (AppScopePlanner): never "nothing tunnels" by accident.
  if (p->appMode_ == AppMode::kAllow && p->appApps_.empty()) p->appMode_ = AppMode::kAll;
  if (p->appMode_ == AppMode::kDisallow && p->appApps_.empty()) p->appMode_ = AppMode::kAll;
  if (!routesText.empty()) p->routes_ = ParseRouteRules(routesText);

  Json doc;
  const bool hybrid = !hybridJson.empty() && ParseJson(hybridJson, &doc) &&
                      doc.type == Json::Type::kObject;
  if (hybrid) {
    p->profile_ = doc.Str("profile");
    if (const Json* ts = doc.Get("tunnels")) {
      for (const Json& t : ts->arr) {
        Tunnel tun;
        tun.id = t.Str("id");
        const std::string ep = t.Str("endpoint");
        const size_t colon = ep.rfind(':');
        if (tun.id.empty() || colon == std::string::npos) continue;
        tun.host = ep.substr(0, colon);
        tun.port = std::atoi(ep.c_str() + colon + 1);
        if (tun.port <= 0 || tun.port > 65535) continue;
        p->tunnels_.push_back(tun);
      }
    }
  }
  if (p->tunnels_.empty()) {
    Tunnel t;
    t.id = "default";
    t.host = "127.0.0.1";
    t.port = defaultPort;
    p->tunnels_.push_back(t);
    return p;
  }
  std::vector<std::pair<std::pair<Cidr, Rule>, int>> nets;
  int order = 0;
  if (const Json* rs = doc.Get("rules")) {
    for (const Json& j : rs->arr) {
      Rule r;
      r.id = j.Str("id");
      const std::string kind = j.Str("kind");
      r.value = j.Str("value");
      r.tunnel = j.Str("tunnel");
      r.enabled = j.Bool("enabled", true);
      if (kind == "app") r.kind = RuleKind::kApp;
      else if (kind == "domain") r.kind = RuleKind::kDomain;
      else if (kind == "wildcard") r.kind = RuleKind::kWildcard;
      else if (kind == "cidr") r.kind = RuleKind::kCidr;
      else {
        p->rejected_.push_back({r, "invalid-kind"});
        ++order;
        continue;
      }
      if (!r.enabled) {
        ++order;
        continue;
      }
      bool known = false;
      for (const auto& t : p->tunnels_) known = known || t.id == r.tunnel;
      if (!known) p->rejected_.push_back({r, "tunnel-unavailable"});
      const std::string v = Canonical(r.kind, r.value);
      if (v.empty()) {
        p->rejected_.push_back({r, "invalid-value"});
        ++order;
        continue;
      }
      r.value = v;
      bool dup = false;
      switch (r.kind) {
        case RuleKind::kApp:
          for (const auto& a : p->apps_) dup = dup || a.first == v;
          if (!dup) p->apps_.push_back({v, r});
          break;
        case RuleKind::kDomain:
          dup = !p->exact_.emplace(v, r).second;
          break;
        case RuleKind::kWildcard: {
          const std::string s = v.substr(2);
          for (const auto& w : p->wildcards_) dup = dup || w.first == s;
          if (!dup) p->wildcards_.push_back({s, r});
          break;
        }
        case RuleKind::kCidr: {
          Cidr c;
          ParseCidr(v, &c);
          for (const auto& n : nets) dup = dup || n.first.first == c;
          if (!dup) nets.push_back({{c, r}, order});
          break;
        }
      }
      if (dup) p->rejected_.push_back({r, "duplicate"});
      ++order;
    }
  }
  std::stable_sort(p->wildcards_.begin(), p->wildcards_.end(),
                   [](const auto& a, const auto& b) { return a.first.size() > b.first.size(); });
  std::stable_sort(nets.begin(), nets.end(), [](const auto& a, const auto& b) {
    if (a.first.first.prefix != b.first.first.prefix) return a.first.first.prefix > b.first.first.prefix;
    return a.second < b.second;
  });
  for (auto& n : nets) p->nets_.push_back(n.first);
  return p;
}

Decision Policy::Resolve(const Rule& r) const {
  Decision d;
  for (size_t i = 0; i < tunnels_.size(); ++i) {
    if (tunnels_[i].id == r.tunnel) {
      d.kind = Decision::Kind::kTunnel;
      d.tunnel = static_cast<int>(i);
      d.ruleId = r.id;
      d.reason = "rule";
      return d;
    }
  }
  d.kind = Decision::Kind::kRefuse;
  d.ruleId = r.id;
  d.reason = "tunnel-unavailable";
  return d;
}

Decision Policy::Decide(const FlowQuery& q) const {
  // 0. built-in forced-direct images (TGP): first, before every user rule
  if (!q.appPath.empty()) {
    for (const auto& f : forcedDirect_) {
      if (f == q.appPath) {
        Decision d;
        d.kind = Decision::Kind::kDirect;
        d.reason = "forced-direct";
        return d;
      }
    }
  }
  // 1. per-app tunneling
  if (appMode_ != AppMode::kAll) {
    bool picked = false;
    for (const auto& a : appApps_) picked = picked || AppMatches(a, q.appPath);
    // An unattributed flow stays in the tunnel in BOTH modes: leaking an
    // unknown owner direct is worse than tunneling it (fail-closed).
    const bool out = q.appPath.empty()
                         ? false
                         : (appMode_ == AppMode::kAllow ? !picked : picked);
    if (out) {
      Decision d;
      d.kind = Decision::Kind::kDirect;
      d.reason = "app-excluded";
      return d;
    }
  }
  // 2. routing area ([block] / [direct]) — the Android core applies these
  //    on EVERY listener after zeptun picked one, so they beat the hybrid
  //    destination rules there; the desktop keeps that order.
  if (!routes_.direct.empty() || !routes_.block.empty()) {
    std::string host = q.domain;
    if (host.empty() && !q.dst.empty()) host = FormatAddress(q.dst);
    if (!host.empty()) {
      if (!routes_.block.empty() && RouteRuleSetMatches(routes_.block, host, q.port)) {
        Decision d;
        d.kind = Decision::Kind::kRefuse;
        d.reason = "blocked";
        return d;
      }
      if (FrontDialsDirect(routes_, host, q.port)) {
        Decision d;
        d.kind = Decision::Kind::kDirect;
        d.reason = "direct-route";
        return d;
      }
    }
  }
  // 3. hybrid rules
  for (const auto& a : apps_) {
    if (AppMatches(a.first, q.appPath)) return Resolve(a.second);
  }
  std::string name;
  if (!q.domain.empty()) {
    std::vector<uint8_t> lit;
    if (ParseAddress(q.domain, &lit)) {
      // a literal given in name form
      for (const auto& n : nets_) {
        if (n.first.Contains(lit.data(), lit.size())) return Resolve(n.second);
      }
    } else {
      name = NormalizeName(q.domain);
      if (!name.empty()) {
        auto it = exact_.find(name);
        if (it != exact_.end()) return Resolve(it->second);
        for (const auto& w : wildcards_) {
          if (name.size() > w.first.size() + 1 &&
              name.compare(name.size() - w.first.size(), w.first.size(), w.first) == 0 &&
              name[name.size() - w.first.size() - 1] == '.') {
            return Resolve(w.second);
          }
        }
      }
    }
  } else if (!q.dst.empty()) {
    for (const auto& n : nets_) {
      if (n.first.Contains(q.dst.data(), q.dst.size())) return Resolve(n.second);
    }
  }
  return Decision{};
}

// ------------------------------------------------------------------ JSON --

namespace {

struct Reader {
  const std::string& t;
  size_t i = 0;
  int depth = 0;
  explicit Reader(const std::string& text) : t(text) {}
  void Ws() {
    while (i < t.size() && std::isspace(static_cast<unsigned char>(t[i]))) ++i;
  }
  bool Lit(const char* w) {
    const size_t n = std::strlen(w);
    if (t.compare(i, n, w) != 0) return false;
    i += n;
    return true;
  }
  static void PutUtf8(std::string* out, unsigned cp) {
    if (cp < 0x80) {
      out->push_back(static_cast<char>(cp));
    } else if (cp < 0x800) {
      out->push_back(static_cast<char>(0xC0 | (cp >> 6)));
      out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp < 0x10000) {
      out->push_back(static_cast<char>(0xE0 | (cp >> 12)));
      out->push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
      out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else {
      out->push_back(static_cast<char>(0xF0 | (cp >> 18)));
      out->push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
      out->push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
      out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
  }
  bool Hex4(unsigned* v) {
    if (i + 4 > t.size()) return false;
    *v = 0;
    for (int k = 0; k < 4; ++k) {
      const int h = HexVal(t[i++]);
      if (h < 0) return false;
      *v = *v * 16 + static_cast<unsigned>(h);
    }
    return true;
  }
  bool Str(std::string* out) {
    if (i >= t.size() || t[i] != '"') return false;
    ++i;
    while (i < t.size()) {
      const char c = t[i++];
      if (c == '"') return true;
      if (static_cast<unsigned char>(c) < 0x20) return false;
      if (c != '\\') {
        out->push_back(c);
        continue;
      }
      if (i >= t.size()) return false;
      const char e = t[i++];
      switch (e) {
        case '"': out->push_back('"'); break;
        case '\\': out->push_back('\\'); break;
        case '/': out->push_back('/'); break;
        case 'b': out->push_back('\b'); break;
        case 'f': out->push_back('\f'); break;
        case 'n': out->push_back('\n'); break;
        case 'r': out->push_back('\r'); break;
        case 't': out->push_back('\t'); break;
        case 'u': {
          unsigned cp;
          if (!Hex4(&cp)) return false;
          if (cp >= 0xD800 && cp < 0xDC00) {
            unsigned lo;
            if (!Lit("\\u") || !Hex4(&lo) || lo < 0xDC00 || lo > 0xDFFF) return false;
            cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
          } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
            return false;
          }
          PutUtf8(out, cp);
          break;
        }
        default:
          return false;
      }
    }
    return false;
  }
  bool Value(Json* v) {
    if (++depth > 64) return false;
    Ws();
    if (i >= t.size()) return false;
    const char c = t[i];
    bool ok = false;
    if (c == '{') {
      v->type = Json::Type::kObject;
      ++i;
      Ws();
      if (i < t.size() && t[i] == '}') {
        ++i;
        ok = true;
      } else {
        for (;;) {
          Ws();
          std::string key;
          if (!Str(&key)) break;
          Ws();
          if (i >= t.size() || t[i] != ':') break;
          ++i;
          Json child;
          if (!Value(&child)) break;
          v->obj.emplace_back(std::move(key), std::move(child));
          Ws();
          if (i < t.size() && t[i] == ',') {
            ++i;
            continue;
          }
          if (i < t.size() && t[i] == '}') {
            ++i;
            ok = true;
          }
          break;
        }
      }
    } else if (c == '[') {
      v->type = Json::Type::kArray;
      ++i;
      Ws();
      if (i < t.size() && t[i] == ']') {
        ++i;
        ok = true;
      } else {
        for (;;) {
          Json child;
          if (!Value(&child)) break;
          v->arr.push_back(std::move(child));
          Ws();
          if (i < t.size() && t[i] == ',') {
            ++i;
            continue;
          }
          if (i < t.size() && t[i] == ']') {
            ++i;
            ok = true;
          }
          break;
        }
      }
    } else if (c == '"') {
      v->type = Json::Type::kString;
      ok = Str(&v->s);
    } else if (Lit("true")) {
      v->type = Json::Type::kBool;
      v->b = true;
      ok = true;
    } else if (Lit("false")) {
      v->type = Json::Type::kBool;
      ok = true;
    } else if (Lit("null")) {
      ok = true;
    } else if (c == '-' || std::isdigit(static_cast<unsigned char>(c))) {
      const size_t s = i;
      ++i;
      while (i < t.size() && (std::isdigit(static_cast<unsigned char>(t[i])) || t[i] == '.' ||
                              t[i] == 'e' || t[i] == 'E' || t[i] == '+' || t[i] == '-')) {
        ++i;
      }
      v->type = Json::Type::kNumber;
      char* end = nullptr;
      const std::string num = t.substr(s, i - s);
      v->n = std::strtod(num.c_str(), &end);
      ok = end != nullptr && *end == '\0';
    }
    --depth;
    return ok;
  }
};

}  // namespace

const Json* Json::Get(const std::string& key) const {
  if (type != Type::kObject) return nullptr;
  for (const auto& kv : obj) {
    if (kv.first == key) return &kv.second;
  }
  return nullptr;
}

std::string Json::Str(const std::string& key, const std::string& def) const {
  const Json* v = Get(key);
  return v && v->type == Type::kString ? v->s : def;
}

bool Json::Bool(const std::string& key, bool def) const {
  const Json* v = Get(key);
  return v && v->type == Type::kBool ? v->b : def;
}

bool ParseJson(const std::string& text, Json* out) {
  Reader r(text);
  Json v;
  if (!r.Value(&v)) return false;
  r.Ws();
  if (r.i != text.size()) return false;
  *out = std::move(v);
  return true;
}

std::string JsonEscape(const std::string& s) {
  std::string out;
  out.reserve(s.size() + 2);
  for (unsigned char c : s) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          static const char* hex = "0123456789abcdef";
          out += "\\u00";
          out.push_back(hex[c >> 4]);
          out.push_back(hex[c & 0xF]);
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
  return out;
}

}  // namespace routing
}  // namespace aethone
