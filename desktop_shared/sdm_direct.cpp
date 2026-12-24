// sdm_direct.cpp — see sdm_direct.h.
#include "sdm_direct.h"

#include <algorithm>

#include "sdm_model.h"

namespace aethone {
namespace sdm {

const char* ToString(DirectKind k) {
  switch (k) {
    case DirectKind::kSystemUpdate: return "system-update";
    case DirectKind::kSecurity: return "security";
    case DirectKind::kSystemService: return "system-service";
    case DirectKind::kRoutedDirect: return "routed-direct";
    case DirectKind::kExcluded: return "excluded";
    case DirectKind::kBrowser: return "browser";
    case DirectKind::kUnaware: return "proxy-unaware";
  }
  return "proxy-unaware";
}
const char* ToString(DirectSeverity s) {
  switch (s) {
    case DirectSeverity::kExpected: return "expected";
    case DirectSeverity::kInfo: return "info";
    case DirectSeverity::kAttention: return "attention";
  }
  return "attention";
}

namespace {

std::string Base(const std::string& app) {
  const size_t p = app.find_last_of('\\');
  return p == std::string::npos ? app : app.substr(p + 1);
}
bool Under(const std::string& app, const std::string& dir) { return !dir.empty() && app.rfind(dir, 0) == 0; }
bool In(const std::string& s, std::initializer_list<const char*> list) {
  for (const char* x : list) {
    if (s == x) return true;
  }
  return false;
}

}  // namespace

DirectKind ClassifyDirect(const std::string& app, const DirectContext& ctx) {
  // the user's own decisions first: they explain the traffic exactly
  if (ctx.routedDirect.count(app)) return DirectKind::kRoutedDirect;
  if (ctx.excluded.count(app)) return DirectKind::kExcluded;
  const std::string b = Base(app);
  const bool win = Under(app, ctx.windowsDir);
  // Defender lives under ProgramData\Microsoft\Windows Defender\Platform\<ver>
  // (version folder collapsed by NormalizeAppId) or Program Files
  if (In(b, {"msmpeng.exe", "mpcmdrun.exe", "nissrv.exe", "mpdefendercoreservice.exe"}) &&
      (app.find("\\windows defender\\") != std::string::npos || win)) {
    return DirectKind::kSecurity;
  }
  if (win && In(b, {"smartscreen.exe", "securityhealthservice.exe"})) return DirectKind::kSecurity;
  if (win && In(b, {"wuauclt.exe", "usoclient.exe", "mousocoreworker.exe", "tiworker.exe", "trustedinstaller.exe",
                    "musnotification.exe", "wudfhost.exe", "sihclient.exe", "waasmedicagent.exe"})) {
    return DirectKind::kSystemUpdate;
  }
  if (win && app.find("\\softwaredistribution\\") != std::string::npos) return DirectKind::kSystemUpdate;
  if (win) return DirectKind::kSystemService;  // svchost and every other component
  if (In(b, {"chrome.exe", "msedge.exe", "firefox.exe", "brave.exe", "opera.exe", "vivaldi.exe"})) {
    return DirectKind::kBrowser;
  }
  return DirectKind::kUnaware;
}

std::vector<DirectEntry> ExplainDirect(const std::vector<std::pair<std::string, int64_t>>& raw,
                                       const DirectContext& ctx) {
  std::vector<DirectEntry> out;
  for (const auto& kv : raw) {
    if (kv.first.empty() || IsReservedApp(kv.first) || kv.second <= 0) continue;
    DirectEntry e;
    e.app = kv.first;
    e.bytes = kv.second;
    e.kind = ClassifyDirect(kv.first, ctx);
    switch (e.kind) {
      case DirectKind::kSystemUpdate:
        e.severity = DirectSeverity::kExpected;
        e.explainKey = "systemUpdate";
        e.suggestion = "none";
        break;
      case DirectKind::kSecurity:
        e.severity = DirectSeverity::kExpected;
        e.explainKey = "security";
        e.suggestion = "none";
        break;
      case DirectKind::kSystemService:
        e.severity = DirectSeverity::kInfo;
        e.explainKey = "systemService";
        e.suggestion = "none";
        break;
      case DirectKind::kRoutedDirect:
        e.severity = DirectSeverity::kExpected;
        e.explainKey = "routedDirect";
        e.suggestion = "none";
        break;
      case DirectKind::kExcluded:
        e.severity = DirectSeverity::kExpected;
        e.explainKey = "excluded";
        e.suggestion = "none";
        break;
      case DirectKind::kBrowser:
        e.severity = DirectSeverity::kInfo;
        e.explainKey = "browser";
        e.suggestion = "use-tun";
        break;
      case DirectKind::kUnaware:
        e.severity = DirectSeverity::kAttention;
        e.explainKey = "unaware";
        e.suggestion = "use-tun";
        break;
    }
    out.push_back(e);
  }
  std::stable_sort(out.begin(), out.end(), [](const DirectEntry& a, const DirectEntry& b) {
    if (a.severity != b.severity) return static_cast<int>(a.severity) > static_cast<int>(b.severity);
    return a.bytes > b.bytes;
  });
  return out;
}

std::set<std::string> CriticalApps(const std::string& windowsDir) {
  std::set<std::string> s;
  for (const char* rel : {"system32\\svchost.exe", "system32\\lsass.exe", "system32\\services.exe",
                          "system32\\wininit.exe", "system32\\csrss.exe", "system32\\smss.exe",
                          "system32\\winlogon.exe", "system32\\dwm.exe", "system32\\spoolsv.exe",
                          "system32\\wudfhost.exe", "system32\\dashost.exe", "explorer.exe"}) {
    s.insert(windowsDir + rel);
  }
  return s;
}

}  // namespace sdm
}  // namespace aethone
