#include "core_log_text.h"

#include <regex>
#include <utility>
#include <vector>

namespace aethone_log {

namespace {

const std::vector<std::pair<std::regex, std::string>>& Rules() {
  static const std::vector<std::pair<std::regex, std::string>> rules = {
      {std::regex(R"(([a-zA-Z][a-zA-Z0-9+.-]*://)[^\s/@:]+:[^\s/@]*@)"),
       "$1***@"},
      {std::regex(R"((Socks5ProxyPassword|Socks5ProxyUsername)\s+\S+)",
                  std::regex::icase),
       "$1 ***"},
      {std::regex(
           R"(\b(password|passwd|token|secret|api[_-]?key|private[_-]?key|license|auth)(["']?\s*[=:]\s*["']?)[^\s"',;&]+)",
           std::regex::icase),
       "$1$2***"},
      {std::regex(R"(\bBearer\s+[A-Za-z0-9._~+/=-]+)", std::regex::icase),
       "Bearer ***"},
      {std::regex(
           R"(-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$))"),
       "[private key redacted]"},
  };
  return rules;
}

}  // namespace

std::string Redact(const std::string& line) {
  std::string s = line;
  for (const auto& rule : Rules()) {
    s = std::regex_replace(s, rule.first, rule.second);
  }
  return s;
}

bool IsEgressLine(const std::string& line) {
  return line.find("psiphon can leave from") != std::string::npos;
}

}  // namespace aethone_log
