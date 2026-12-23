// sdm_direct.h — Smart Data Manager (Windows) stage S3: explaining the apps
// that reach the network around the System Proxy.
//
// Service::DirectApps (S2) lists the apps whose own non-local bytes ETW saw
// during a System Proxy session. Taken raw, the list is mostly noise: Windows
// Update, Defender signatures, Delivery Optimization, time sync, the user's
// own [direct] routing rules — all of which are SUPPOSED to go direct. This
// pure classifier puts each entry into a category with a severity and a
// plain explanation key (the Dart layer owns the words), so the user sees
// "Telegram does not use the system proxy" and not "svchost.exe 40 MB".
//
// It only explains. It never re-routes, never changes a rule and never
// blocks: the suggestion it carries (use TUN, add an app rule) is a button
// the user may press. Host-tested in tests/sdm_direct_test.cpp.
#pragma once

#include <cstdint>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace aethone {
namespace sdm {

enum class DirectKind {
  kSystemUpdate,    // Windows Update / UsoClient / TiWorker / MoUSO
  kSecurity,        // Defender engine / signatures, SmartScreen
  kSystemService,   // svchost and other Windows components (shared host:
                    // the service is NOT knowable from the image path)
  kRoutedDirect,    // the user's own routing sends this app direct
  kExcluded,        // the user excluded the app from AETHONE (per-app)
  kBrowser,         // a proxy-aware browser: direct bytes = WebRTC / QUIC
  kUnaware,         // an ordinary app that ignores the system proxy
};
const char* ToString(DirectKind k);

enum class DirectSeverity {
  kExpected,   // by design; shown collapsed
  kInfo,       // usually fine; explained
  kAttention,  // the app's traffic leaves outside AETHONE: user decides
};
const char* ToString(DirectSeverity s);

struct DirectEntry {
  std::string app;  // NormalizeAppId form
  int64_t bytes = 0;
  DirectKind kind = DirectKind::kUnaware;
  DirectSeverity severity = DirectSeverity::kAttention;
  std::string explainKey;  // dmDirect.<key> in the Dart strings
  std::string suggestion;  // "" | use-tun | add-app-rule | none
};

struct DirectContext {
  // apps the live routing policy sends [direct] (NormalizeAppId form)
  std::set<std::string> routedDirect;
  // apps the per-app mode keeps outside AETHONE
  std::set<std::string> excluded;
  // the Windows directory as an app-id prefix, e.g. "c:\\windows\\"
  std::string windowsDir = "c:\\windows\\";
};

DirectKind ClassifyDirect(const std::string& app, const DirectContext& ctx);
// largest first; reserved ids ("~...") are dropped (never an app)
std::vector<DirectEntry> ExplainDirect(const std::vector<std::pair<std::string, int64_t>>& raw,
                                       const DirectContext& ctx);

// apps that must never be blocked by a quota (Windows would break): the
// planner's Protected::criticalApps. App ids under windowsDir.
std::set<std::string> CriticalApps(const std::string& windowsDir = "c:\\windows\\");

}  // namespace sdm
}  // namespace aethone
