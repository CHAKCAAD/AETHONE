// route_policy.h — the DESKTOP routing policy engine (portable C++17, no OS
// headers; host unit tests in desktop_shared/tests/route_policy_test.cpp).
//
// The Windows twin of android/.../routing/HybridPolicy.kt plus the per-app
// tunneling pick (AppTunnelMode) and the routing area's [direct] rules,
// folded into ONE decision so the two Windows data paths decide alike:
//
//   * the TUN      — the patched zeptun asks per new flow (route callback);
//   * the FRONT    — the system-proxy endpoint asks per proxied request.
//
// Decision order (first match wins, deterministic):
//   0. Built-in forced-direct images (Telegram Proxy, TGP): a NATIVE,
//      non-user-editable list of exact image paths (never a bare name, never
//      a Dart-supplied path) whose flows go DIRECT (the bypass relay, pinned
//      to the physical NIC), whatever the user's rules say. A safety net for
//      a sidecar that pins its own sockets anyway; touches no other app.
//   1. Per-app tunneling (all / allow / disallow): an app kept OUT of the
//      tunnel goes DIRECT (the Android addDisallowedApplication effect).
//   2. Routing area: a [block] match → REFUSE; a [direct] match (country
//      profile + the user's list) that no [block] rule overrides → DIRECT.
//      On Android the core applies these on every listener AFTER zeptun
//      picked one, so they beat the hybrid destination rules; same here.
//   3. Hybrid rules, in the HybridPolicy.kt order: app → exact domain →
//      wildcard (longest suffix) → IP/CIDR (longest prefix) → default.
//      A rule naming a tunnel the profile does not have REFUSES its flow
//      (fail-closed; never re-routed, never direct).
//   4. Default — tunnel 0 (the protocol's own route).
//
// "Direct" is never a dial by the core: on Windows the core's own socket
// would re-enter Wintun (see proxy_text.h, Round 32). The caller turns it
// into a dial pinned to the physical uplink (the front) or into the
// loopback bypass relay as an extra zeptun route server (the TUN).
//
// The policy document is the same JSON Dart already builds for Android
// (HybridRouting.policyJson): {"profile", "tunnels":[{id,endpoint}],
// "rules":[{id,kind,value,tunnel,enabled}]}. On Windows an `app` rule's
// value is an executable: a bare image name ("telegram.exe") or a full
// path ("c:\\program files\\...\\telegram.exe"), matched case-insensitively.
#pragma once

#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

#include "proxy_text.h"

namespace aethone {
namespace routing {

enum class AppMode { kAll, kAllow, kDisallow };
AppMode AppModeFromName(const std::string& name);

enum class RuleKind { kApp, kDomain, kWildcard, kCidr };

struct Rule {
  std::string id;
  RuleKind kind = RuleKind::kDomain;
  std::string value;   // canonical
  std::string tunnel;
  bool enabled = true;
};

struct Cidr {
  std::vector<uint8_t> bytes;  // 4 or 16
  int prefix = 0;
  bool Contains(const uint8_t* addr, size_t len) const;
  bool operator==(const Cidr& o) const {
    return prefix == o.prefix && bytes == o.bytes;
  }
};

struct Decision {
  enum class Kind { kTunnel, kDirect, kRefuse };
  Kind kind = Kind::kTunnel;
  int tunnel = 0;        // kTunnel: index into Policy::tunnels (0 = default)
  std::string ruleId;    // the hybrid rule that decided ("" otherwise)
  const char* reason = "default";  // static text for logs/status
};

// What the data path knows about one new flow / request.
struct FlowQuery {
  // Lower-cased full image path of the owning process ("" = unknown).
  std::string appPath;
  // The destination name (fake-IP name in the TUN, the client's target in
  // the front); "" for a bare address.
  std::string domain;
  // The destination address bytes (4 or 16; empty when only a name is known).
  std::vector<uint8_t> dst;
  int port = 0;
};

struct Tunnel {
  std::string id;
  std::string host;   // "127.0.0.1"
  int port = 0;
};

class Policy {
 public:
  // Builds the policy. `hybridJson` may be empty (single-tunnel protocol:
  // one implicit default tunnel at `defaultPort`). `appApps` are the user's
  // picked executables. `routesText` is the routing area text ([direct] /
  // [block] sections, proxy_text.h ParseRouteRules) — may be empty.
  // Never fails: invalid rules land in rejected() with their reason.
  static std::shared_ptr<const Policy> Build(const std::string& hybridJson,
                                             int defaultPort,
                                             AppMode appMode,
                                             const std::vector<std::string>& appApps,
                                             const std::string& routesText,
                                             const std::vector<std::string>& forcedDirect =
                                                 std::vector<std::string>());

  Decision Decide(const FlowQuery& q) const;

  // True when Decide() needs FlowQuery::appPath (attribution costs a
  // table lookup on Windows — skipped when no rule reads it).
  bool NeedsApp() const { return appMode_ != AppMode::kAll || !apps_.empty() || !forcedDirect_.empty(); }
  // The built-in forced-direct images (canonical absolute paths).
  const std::vector<std::string>& forcedDirect() const { return forcedDirect_; }
  bool HasDirectRules() const { return !routes_.direct.empty(); }
  bool HasBlockRules() const { return !routes_.block.empty(); }

  const std::string& profile() const { return profile_; }
  const std::vector<Tunnel>& tunnels() const { return tunnels_; }
  const std::vector<std::pair<Rule, std::string>>& rejected() const {
    return rejected_;
  }
  size_t activeRules() const {
    return apps_.size() + exact_.size() + wildcards_.size() + nets_.size();
  }
  AppMode appMode() const { return appMode_; }

  // ---- helpers (public for the tests) ----
  static std::string NormalizeName(const std::string& in);
  static bool ParseCidr(const std::string& in, Cidr* out);
  static bool ParseAddress(const std::string& host, std::vector<uint8_t>* out);
  // Windows executable rule value: "name.exe" or an absolute path, lower-
  // cased, forward slashes turned into backslashes. "" when invalid.
  static std::string CanonicalApp(const std::string& in);
  static std::string Canonical(RuleKind kind, const std::string& value);
  static bool AppMatches(const std::string& ruleValue, const std::string& appPath);

 private:
  std::string profile_;
  std::vector<Tunnel> tunnels_;
  std::vector<std::pair<std::string, Rule>> apps_;   // in rule order
  std::unordered_map<std::string, Rule> exact_;
  std::vector<std::pair<std::string, Rule>> wildcards_;  // longest first
  std::vector<std::pair<Cidr, Rule>> nets_;              // longest prefix first
  std::vector<std::pair<Rule, std::string>> rejected_;
  AppMode appMode_ = AppMode::kAll;
  std::vector<std::string> appApps_;  // canonical
  std::vector<std::string> forcedDirect_;  // canonical ABSOLUTE paths only
  RouteRules routes_;

  Decision Resolve(const Rule& r) const;
};

// ---- a tiny JSON reader (objects, arrays, strings, numbers, bools, null) --
// Enough for the policy document; exposed for the tests.
struct Json {
  enum class Type { kNull, kBool, kNumber, kString, kArray, kObject };
  Type type = Type::kNull;
  bool b = false;
  double n = 0;
  std::string s;
  std::vector<Json> arr;
  std::vector<std::pair<std::string, Json>> obj;
  const Json* Get(const std::string& key) const;
  std::string Str(const std::string& key, const std::string& def = "") const;
  bool Bool(const std::string& key, bool def) const;
};
bool ParseJson(const std::string& text, Json* out);
std::string JsonEscape(const std::string& s);

}  // namespace routing
}  // namespace aethone
