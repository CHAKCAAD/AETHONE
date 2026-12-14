// proxy_text.h — r32: the PURE text helpers of the Windows system-proxy
// path (portable C++17, no OS headers), kept apart from windows_net.cpp so
// they compile and are unit-tested on any host (desktop_shared/tests).
//
//  * ParseProxyRequestHead — one HTTP proxy request head (CONNECT or an
//    absolute-form request) into its target + the head to forward upstream;
//  * BuildPacScript        — the auto-config script the OS proxy points at;
//  * BuildProxyBypassList  — the WinINet/WinHTTP manual bypass list;
//  * ParseRouteCidrs       — the IPv4 CIDRs of a routes file's [direct]
//                            section (the country profile + the user's list),
//                            for the TUN exclusions.
#pragma once

#include <string>
#include <unordered_set>
#include <utility>
#include <vector>

namespace aethone {

struct ProxyRequest {
  bool ok = false;
  bool connect = false;  // CONNECT host:port (a tunnel)
  std::string host;      // a name or an IP literal (IPv6 without brackets)
  int port = 0;
  // Absolute-form only: the head to send upstream — origin-form request
  // line, hop-by-hop / proxy headers dropped, `Connection: close` added
  // (one request per upstream connection), ending with the blank line.
  std::string forward;
};

// `head` = the request line + headers, each line ending in CRLF, WITHOUT
// the final blank line.
ProxyRequest ParseProxyRequestHead(const std::string& head);

// The PAC script: loopback, plain names, private ranges and the [direct]
// domain-suffix rules stay DIRECT; everything else goes to the front's HTTP
// side first (`PROXY`, understood by every PAC engine including WinHTTP,
// which has no SOCKS) and to its SOCKS5 side second, then DIRECT.
std::string BuildPacScript(int frontPort,
                           const std::vector<std::string>& directSuffixes);

// The manual-proxy bypass list (`ProxyOverride` / per-connection bypass).
std::string BuildProxyBypassList();
// The same list plus `<d>;*.<d>` for each [direct] suffix (at most
// `maxSuffixes` of them — the manual-proxy readers that cannot run a PAC).
std::string BuildProxyBypassList(const std::vector<std::string>& directSuffixes,
                                 size_t maxSuffixes);

// The domain-suffix rules of a routes file's [direct] section (bare names,
// lower-cased, no wildcards, `private` and CIDRs skipped).
std::vector<std::string> ParseRouteDirectSuffixes(const std::string& text);

// The IPv4 CIDRs ("a.b.c.d/n", n in 1..32; a bare address becomes /32) of a
// routes file's [direct] section. Private/loopback ranges are skipped (they
// never enter the TUN anyway).
std::vector<std::string> ParseRouteCidrs(const std::string& text);

// ---- Round 32 routing (Iran profile) ----
//
// On a Windows TUNNEL the core must never dial a [direct] target itself:
// Windows has no per-process route, so the core's direct socket (and the
// system resolver it uses, which answers from zeptun's fake-ip table) goes
// straight back into Wintun -> zeptun -> the core -> direct again: an
// unbounded local loop that ends in a reset (Firefox:
// PR_CONNECT_RESET_ERROR) and inflates the TUN counters. The front now
// takes the [direct] decision for proxied apps and dials those targets
// itself over the physical uplink (physical DNS + IP_UNICAST_IF), while the
// core gets no [direct] rules on a Windows tunnel (Dart strips them).

// One section's rules in the core's language (routing.rs Matcher):
// bare names / domain: / suffix: = suffix, full: / exact: = exact,
// keyword:, IPv4 CIDR / ip: / cidr:, port:lo-hi, private (geoip:private).
// regexp: and IPv6 ranges are counted in `unsupported` (left to the core).
struct RouteRuleSet {
  struct Net {
    unsigned addr;  // host order, already masked
    unsigned mask;
  };
  std::vector<std::string> suffixes;
  std::vector<std::string> fulls;
  // Round 33 — the same suffix / exact rules as hash sets (filled by the
  // parser beside the vectors), so a country profile of ~60k names costs a
  // few lookups per connection instead of a linear scan.
  std::unordered_set<std::string> suffixIndex;
  std::unordered_set<std::string> fullIndex;
  std::vector<std::string> keywords;
  std::vector<Net> nets;
  std::vector<std::pair<int, int>> ports;
  bool privateRanges = false;
  size_t unsupported = 0;
  bool empty() const;
};

struct RouteRules {
  RouteRuleSet direct;
  RouteRuleSet block;
};

RouteRules ParseRouteRules(const std::string& text);

// True when any rule of `set` matches `host` (a name, an IPv4 literal or an
// IPv6 literal, brackets allowed) on `port`.
bool RouteRuleSetMatches(const RouteRuleSet& set, const std::string& host, int port);

// The front's decision: dial `host:port` itself over the physical uplink
// (a [direct] match that no [block] rule overrides) instead of the core.
bool FrontDialsDirect(const RouteRules& rules, const std::string& host, int port);

// The [direct] IPv4 ranges that fit zeptun's exclude slots. zeptun (pin
// 08a1ab05) holds at most 32 excludes in its fixed list and its Windows
// route code installs ONLY that list (route/windows.zig applyRoutes reads
// cfg.route.exclude, never exclude_extra), so anything past the 32nd was
// silently dropped. `budget` = the slots left after the WARP pool; the
// private ranges come first when `withPrivate`, then the widest ranges.
std::vector<std::string> SelectTunExcludes(const std::vector<std::string>& cidrs,
                                           size_t budget, bool withPrivate);

}  // namespace aethone
