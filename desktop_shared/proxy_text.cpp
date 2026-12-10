// proxy_text.cpp — see proxy_text.h (r32). Pure ASCII, portable C++17.
#include "proxy_text.h"

#include <cctype>
#include <cstdlib>
#include <string>
#include <vector>

namespace aethone {

namespace {

std::string Lower(std::string s) {
  for (char& c : s) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  return s;
}

std::string Trim(const std::string& s) {
  size_t a = 0;
  size_t b = s.size();
  while (a < b && std::isspace(static_cast<unsigned char>(s[a]))) ++a;
  while (b > a && std::isspace(static_cast<unsigned char>(s[b - 1]))) --b;
  return s.substr(a, b - a);
}

bool ParsePort(const std::string& text, int* out) {
  if (text.empty() || text.size() > 5) return false;
  int v = 0;
  for (const char c : text) {
    if (c < '0' || c > '9') return false;
    v = v * 10 + (c - '0');
  }
  if (v <= 0 || v > 65535) return false;
  *out = v;
  return true;
}

// "host", "host:port", "[v6]", "[v6]:port" -> host (brackets stripped) + port.
bool SplitAuthority(const std::string& auth, int default_port, std::string* host,
                    int* port) {
  if (auth.empty()) return false;
  *port = default_port;
  if (auth[0] == '[') {
    const size_t close = auth.find(']');
    if (close == std::string::npos || close == 1) return false;
    *host = auth.substr(1, close - 1);
    if (close + 1 < auth.size()) {
      if (auth[close + 1] != ':') return false;
      if (!ParsePort(auth.substr(close + 2), port)) return false;
    }
  } else {
    const size_t colon = auth.rfind(':');
    if (colon != std::string::npos && auth.find(':') == colon) {
      *host = auth.substr(0, colon);
      if (!ParsePort(auth.substr(colon + 1), port)) return false;
    } else if (colon != std::string::npos) {
      return false;  // a bare IPv6 literal needs brackets
    } else {
      *host = auth;
    }
  }
  if (host->empty() || host->size() > 255) return false;
  for (const char c : *host) {
    if (static_cast<unsigned char>(c) <= 0x20 || c == '/' || c == '@') return false;
  }
  return *port > 0;
}

// Section-aware walk over a routes file: calls `each` for every entry of the
// [direct] section (entries split on newline, ',' and ';' like the core).
template <typename F>
void ForEachDirectEntry(const std::string& text, F each) {
  bool direct = false;
  bool sectioned = text.find('[') != std::string::npos;
  if (!sectioned) direct = true;  // a bare list (the user's own field)
  size_t pos = 0;
  while (pos <= text.size()) {
    size_t nl = text.find('\n', pos);
    if (nl == std::string::npos) nl = text.size();
    const std::string line = Trim(text.substr(pos, nl - pos));
    pos = nl + 1;
    if (line.empty() || line[0] == '#') continue;
    const std::string low = Lower(line);
    if (low == "[direct]") {
      direct = true;
      continue;
    }
    if (!low.empty() && low[0] == '[') {
      direct = false;
      continue;
    }
    if (!direct) continue;
    size_t a = 0;
    while (a <= low.size()) {
      size_t b = low.find_first_of(",;", a);
      if (b == std::string::npos) b = low.size();
      const std::string e = Trim(low.substr(a, b - a));
      if (!e.empty() && e[0] != '#') each(e);
      a = b + 1;
    }
    if (nl == text.size()) break;
  }
}

// "kind:value" when kind has no '.' or '/' (the core's Matcher::parse).
void SplitKind(const std::string& e, std::string* kind, std::string* value) {
  const size_t colon = e.find(':');
  if (colon != std::string::npos) {
    const std::string k = e.substr(0, colon);
    if (k.find('.') == std::string::npos && k.find('/') == std::string::npos) {
      *kind = Trim(k);
      *value = Trim(e.substr(colon + 1));
      return;
    }
  }
  kind->clear();
  *value = e;
}

bool ParseV4(const std::string& s, unsigned* out) {
  unsigned v = 0;
  int parts = 0;
  size_t i = 0;
  while (parts < 4) {
    if (i >= s.size() || !std::isdigit(static_cast<unsigned char>(s[i]))) return false;
    unsigned octet = 0;
    int digits = 0;
    while (i < s.size() && std::isdigit(static_cast<unsigned char>(s[i]))) {
      octet = octet * 10 + static_cast<unsigned>(s[i] - '0');
      if (++digits > 3 || octet > 255) return false;
      ++i;
    }
    v = (v << 8) | octet;
    ++parts;
    if (parts < 4) {
      if (i >= s.size() || s[i] != '.') return false;
      ++i;
    }
  }
  if (i != s.size()) return false;
  *out = v;
  return true;
}

bool IsPrivateV4(unsigned v) {
  const unsigned a = v >> 24;
  const unsigned b = (v >> 16) & 0xFF;
  return a == 0 || a == 10 || a == 127 || (a == 169 && b == 254) ||
         (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168) ||
         (a == 100 && b >= 64 && b <= 127) || a >= 224;
}

bool IsDomainish(const std::string& d) {
  if (d.empty() || d.size() > 253) return false;
  for (const char c : d) {
    if (!(std::isalnum(static_cast<unsigned char>(c)) || c == '-' || c == '.')) {
      return false;
    }
  }
  return true;
}

std::string NormalizeDomain(std::string v) {
  if (v.rfind("*.", 0) == 0) v = v.substr(2);
  while (!v.empty() && v[0] == '.') v = v.substr(1);
  while (!v.empty() && v.back() == '.') v.pop_back();
  return v;
}

}  // namespace

ProxyRequest ParseProxyRequestHead(const std::string& head) {
  ProxyRequest r;
  const size_t eol = head.find("\r\n");
  if (eol == std::string::npos) return r;
  const std::string line = head.substr(0, eol);
  const size_t sp1 = line.find(' ');
  const size_t sp2 = line.rfind(' ');
  if (sp1 == std::string::npos || sp2 == sp1) return r;
  const std::string method = line.substr(0, sp1);
  const std::string target = line.substr(sp1 + 1, sp2 - sp1 - 1);
  const std::string version = line.substr(sp2 + 1);
  if (method.empty() || target.empty() || version.rfind("HTTP/", 0) != 0) return r;
  for (const char c : method) {
    if (!std::isupper(static_cast<unsigned char>(c))) return r;
  }
  if (method == "CONNECT") {
    // CONNECT host:port — raw IPs included (Telegram's DCs, any port).
    if (!SplitAuthority(target, 0, &r.host, &r.port)) return r;
    if (r.port <= 0) return r;
    r.connect = true;
    r.ok = true;
    return r;
  }
  // Absolute form only: "http://authority/path?query".
  const std::string low = Lower(target.substr(0, 7));
  if (low != "http://") return r;  // https:// arrives as CONNECT
  const size_t auth_end = target.find_first_of("/?#", 7);
  const std::string auth =
      target.substr(7, auth_end == std::string::npos ? std::string::npos : auth_end - 7);
  if (auth.find('@') != std::string::npos) return r;  // no userinfo
  if (!SplitAuthority(auth, 80, &r.host, &r.port)) return r;
  std::string path = auth_end == std::string::npos ? "/" : target.substr(auth_end);
  if (path[0] != '/') path = "/" + path;
  r.forward = method + " " + path + " " + version + "\r\n";
  bool have_host = false;
  size_t pos = eol + 2;
  while (pos < head.size()) {
    size_t e = head.find("\r\n", pos);
    if (e == std::string::npos) e = head.size();
    const std::string h = head.substr(pos, e - pos);
    pos = e + 2;
    if (h.empty()) continue;
    const size_t colon = h.find(':');
    const std::string name = Lower(Trim(colon == std::string::npos ? h : h.substr(0, colon)));
    if (name == "proxy-connection" || name == "proxy-authorization" ||
        name == "connection" || name == "keep-alive" || name == "te" ||
        name == "upgrade" || name == "proxy-authenticate") {
      continue;
    }
    if (name == "host") have_host = true;
    r.forward += h + "\r\n";
  }
  if (!have_host) {
    const bool v6 = r.host.find(':') != std::string::npos;
    std::string host_value = v6 ? "[" + r.host + "]" : r.host;
    if (r.port != 80) host_value += ":" + std::to_string(r.port);
    r.forward += "Host: " + host_value + "\r\n";
  }
  r.forward += "Connection: close\r\n\r\n";
  r.ok = true;
  return r;
}

std::string BuildPacScript(int frontPort,
                           const std::vector<std::string>& directSuffixes) {
  const std::string p = std::to_string(frontPort);
  std::string direct;
  for (const std::string& raw : directSuffixes) {
    const std::string d = NormalizeDomain(Lower(Trim(raw)));
    if (!IsDomainish(d)) continue;
    direct += "  if (host == \"" + d + "\" || dnsDomainIs(host, \"." + d +
              "\")) return \"DIRECT\";\n";
  }
  return "function FindProxyForURL(url, host) {\n"
         "  host = host.toLowerCase();\n"
         "  if (isPlainHostName(host) || host == \"localhost\" ||\n"
         "      shExpMatch(host, \"127.*\") || host == \"::1\" ||\n"
         "      host == \"[::1]\" || shExpMatch(host, \"10.*\") ||\n"
         "      shExpMatch(host, \"192.168.*\") ||\n"
         "      shExpMatch(host, \"169.254.*\") ||\n"
         "      /^172\\.(1[6-9]|2[0-9]|3[01])\\./.test(host) ||\n"
         "      shExpMatch(host, \"*.local\")) {\n"
         "    return \"DIRECT\";\n"
         "  }\n" +
         direct +
         "  return \"PROXY 127.0.0.1:" + p + "; SOCKS5 127.0.0.1:" + p +
         "; DIRECT\";\n"
         "}\n";
}

std::string BuildProxyBypassList() {
  return "<local>;localhost;127.*;10.*;192.168.*;169.254.*;172.16.*;172.17.*;"
         "172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;"
         "172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;"
         "*.local";
}

std::string BuildProxyBypassList(const std::vector<std::string>& directSuffixes,
                                 size_t maxSuffixes) {
  std::string out = BuildProxyBypassList();
  size_t taken = 0;
  for (const std::string& raw : directSuffixes) {
    if (taken >= maxSuffixes) break;
    const std::string d = NormalizeDomain(Lower(Trim(raw)));
    if (!IsDomainish(d)) continue;
    out += ";" + d + ";*." + d;
    ++taken;
  }
  return out;
}

std::vector<std::string> ParseRouteDirectSuffixes(const std::string& text) {
  std::vector<std::string> out;
  ForEachDirectEntry(text, [&](const std::string& e) {
    std::string kind, value;
    SplitKind(e, &kind, &value);
    if (!(kind.empty() || kind == "domain" || kind == "suffix" ||
          kind == "full" || kind == "exact")) {
      return;
    }
    if (value == "private") return;
    unsigned v4 = 0;
    const size_t slash = value.find('/');
    if (ParseV4(slash == std::string::npos ? value : value.substr(0, slash), &v4)) {
      return;  // an address rule, not a name
    }
    if (value.find(':') != std::string::npos) return;  // IPv6 literal
    const std::string d = NormalizeDomain(value);
    if (IsDomainish(d)) out.push_back(d);  // a TLD rule ("ir") included
  });
  return out;
}

std::vector<std::string> ParseRouteCidrs(const std::string& text) {
  std::vector<std::string> out;
  ForEachDirectEntry(text, [&](const std::string& e) {
    std::string kind, value;
    SplitKind(e, &kind, &value);
    if (!(kind.empty() || kind == "ip" || kind == "cidr")) return;
    const size_t slash = value.find('/');
    unsigned addr = 0;
    if (!ParseV4(slash == std::string::npos ? value : value.substr(0, slash), &addr)) {
      return;
    }
    int bits = 32;
    if (slash != std::string::npos) {
      const std::string b = value.substr(slash + 1);
      if (b.empty() || b.size() > 2) return;
      bits = 0;
      for (const char c : b) {
        if (c < '0' || c > '9') return;
        bits = bits * 10 + (c - '0');
      }
      if (bits < 1 || bits > 32) return;
    }
    const unsigned mask = bits == 32 ? 0xFFFFFFFFu : ~(0xFFFFFFFFu >> bits);
    addr &= mask;
    if (IsPrivateV4(addr)) return;
    out.push_back(std::to_string(addr >> 24) + "." +
                  std::to_string((addr >> 16) & 0xFF) + "." +
                  std::to_string((addr >> 8) & 0xFF) + "." +
                  std::to_string(addr & 0xFF) + "/" + std::to_string(bits));
  });
  return out;
}

}  // namespace aethone
