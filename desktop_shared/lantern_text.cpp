// AETHONE round 32 — see lantern_text.h.
#include "lantern_text.h"

#include <cctype>
#include <cstdio>

namespace aethone {
namespace lantern {

const char kLanternExe[] = "lantern.exe";

int ClampConnectTimeout(int seconds) {
  if (seconds < 30) return 30;
  if (seconds > 300) return 300;
  return seconds;
}

std::string NormalizeLocation(const std::string& raw) {
  if (raw.size() != 2) return std::string();
  std::string out;
  for (const char c : raw) {
    const unsigned char u = static_cast<unsigned char>(c);
    if (!((u >= 'a' && u <= 'z') || (u >= 'A' && u <= 'Z'))) {
      return std::string();
    }
    out += static_cast<char>(std::toupper(u));
  }
  return out;
}

std::vector<std::string> BuildArgs(const StartArgs& a) {
  std::vector<std::string> v = {
      "--data-dir",       a.dataDir,
      "--log-dir",        a.logDir,
      "--socks-address",  "127.0.0.1:" + std::to_string(a.socksPort),
      "--control-socket", "127.0.0.1:" + std::to_string(a.controlPort),
      "--control-token",  a.controlToken,
      "--locale",         a.locale,
      "--autoconnect",
      "--connect-timeout", std::to_string(ClampConnectTimeout(a.connectTimeout)),
  };
  const std::string loc = NormalizeLocation(a.location);
  if (!loc.empty()) {
    v.push_back("--location");
    v.push_back(loc);
  }
  if (!a.routesFile.empty()) {
    v.push_back("--routes-file");
    v.push_back(a.routesFile);
  }
  // Family Shield 2.1: the secret FILE, never the secret itself.
  if (!a.socksAuthFile.empty()) {
    v.push_back("--socks-auth-file");
    v.push_back(a.socksAuthFile);
  }
  const std::string up = NormalizeUpstream(a.upstreamSocks);
  if (!up.empty()) {
    v.push_back("--upstream-socks");
    v.push_back(up);
  } else if (a.bypassPhysical) {
    v.push_back("--bypass-physical");
  }
  return v;
}

std::string NormalizeUpstream(const std::string& raw) {
  static const std::string kHost = "127.0.0.1:";
  if (raw.size() <= kHost.size() || raw.compare(0, kHost.size(), kHost) != 0) return std::string();
  const std::string port = raw.substr(kHost.size());
  if (port.size() > 5) return std::string();
  long value = 0;
  for (const char c : port) {
    if (c < '0' || c > '9') return std::string();
    value = value * 10 + (c - '0');
  }
  if (value < 1 || value > 65535) return std::string();
  return raw;
}

std::string QuoteWindowsArg(const std::string& arg) {
  if (!arg.empty() && arg.find_first_of(" \t\n\v\"") == std::string::npos) {
    return arg;
  }
  std::string out = "\"";
  for (size_t i = 0;; ++i) {
    size_t backslashes = 0;
    while (i < arg.size() && arg[i] == '\\') {
      ++i;
      ++backslashes;
    }
    if (i == arg.size()) {
      // Trailing backslashes precede the closing quote: double them.
      out.append(backslashes * 2, '\\');
      break;
    }
    if (arg[i] == '"') {
      out.append(backslashes * 2 + 1, '\\');
      out += '"';
    } else {
      out.append(backslashes, '\\');
      out += arg[i];
    }
  }
  out += '"';
  return out;
}

std::string BuildCommandLine(const StartArgs& a) {
  std::string line = QuoteWindowsArg(a.exe);
  for (const std::string& arg : BuildArgs(a)) {
    line += ' ';
    line += QuoteWindowsArg(arg);
  }
  return line;
}

std::string JsonEscape(const std::string& raw) {
  std::string out;
  out.reserve(raw.size() + 8);
  for (const char c : raw) {
    const unsigned char u = static_cast<unsigned char>(c);
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (u < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", u);
          out += buf;
        } else {
          out += c;
        }
    }
  }
  return out;
}

namespace {
std::string Trim(const std::string& s) {
  size_t b = 0, e = s.size();
  while (b < e && std::isspace(static_cast<unsigned char>(s[b]))) ++b;
  while (e > b && std::isspace(static_cast<unsigned char>(s[e - 1]))) --e;
  return s.substr(b, e - b);
}
}  // namespace

std::string BuildControlRequest(const std::string& token,
                                const std::string& method,
                                const std::string& path,
                                const std::string& bodyJson) {
  std::string out = "{\"token\":\"" + JsonEscape(token) + "\",\"method\":\"" +
                    JsonEscape(method) + "\",\"path\":\"" + JsonEscape(path) +
                    "\"";
  const std::string body = Trim(bodyJson);
  if (body.size() >= 2 && body.front() == '{' && body.back() == '}' &&
      body.find('\n') == std::string::npos) {
    out += ",\"body\":" + body;
  }
  out += "}\n";
  return out;
}

std::string ParseStateLine(const std::string& line, std::string* error) {
  static const char kMarker[] = "LANTERN_STATE=";
  const size_t at = line.find(kMarker);
  if (at == std::string::npos) return std::string();
  size_t i = at + sizeof(kMarker) - 1;
  std::string state;
  while (i < line.size() &&
         std::isalpha(static_cast<unsigned char>(line[i]))) {
    state += line[i++];
  }
  if (state != "connecting" && state != "connected" && state != "failed") {
    return std::string();
  }
  if (state == "failed" && error != nullptr) {
    // main.go: LANTERN_STATE=failed error="<%q-quoted text>"
    const size_t e = line.find("error=\"", i);
    if (e != std::string::npos) {
      std::string text;
      for (size_t j = e + 7; j < line.size(); ++j) {
        if (line[j] == '\\' && j + 1 < line.size()) {
          text += line[++j];
          continue;
        }
        if (line[j] == '"') break;
        text += line[j];
      }
      *error = text;
    }
  }
  return state;
}

std::string HexToken(const unsigned char* bytes, size_t n) {
  static const char kHex[] = "0123456789abcdef";
  std::string out;
  out.reserve(n * 2);
  for (size_t i = 0; i < n; ++i) {
    out += kHex[bytes[i] >> 4];
    out += kHex[bytes[i] & 0x0F];
  }
  return out;
}

}  // namespace lantern
}  // namespace aethone
