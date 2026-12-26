// guard_plan.h — Windows Kill Switch (option D, docs/windows-killswitch.md):
// the PURE filter plan. Portable C++17, host-tested (tests/guard_plan_test.cpp);
// windows_guard.cpp only translates these rows into WFP objects.
//
// Policy (one sublayer, block wins over permit inside it by weight):
//   permit loopback | permit AETHONE's own images (by full path) |
//   permit the TUN interface (by LUID, while a TUN is up) |
//   permit DHCP/DHCPv6/NDP | permit user [direct] CIDRs (optional) |
//   permit LAN (optional) | BLOCK everything else (v4 + v6).
// Option D = a DYNAMIC session: no row is ever persistent or boot-time.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace aethone {
namespace guard {

enum class Layer { kConnectV4, kConnectV6, kRecvAcceptV4, kRecvAcceptV6 };
enum class Action { kPermit, kBlock };

struct Cidr {
  bool v6 = false;
  uint8_t addr[16] = {0};
  int prefix = 0;
};
bool ParseCidr(const std::string& text, Cidr* out);

struct Condition {
  enum class Kind {
    kLoopback,       // FWP_CONDITION_FLAG_IS_LOOPBACK
    kAppPath,        // FWPM_CONDITION_ALE_APP_ID (resolved from the path)
    kInterfaceLuid,  // FWPM_CONDITION_IP_LOCAL_INTERFACE
    kRemoteCidr,     // FWPM_CONDITION_IP_REMOTE_ADDRESS
    kProtocol,       // FWPM_CONDITION_IP_PROTOCOL
    kLocalPort,
    kRemotePort,
  } kind;
  std::string path;   // kAppPath
  uint64_t luid = 0;  // kInterfaceLuid
  Cidr cidr;          // kRemoteCidr
  uint32_t number = 0;  // protocol / port
};

struct Row {
  std::string tag;  // stable name, also the WFP display name suffix
  Layer layer;
  Action action;
  uint8_t weight;  // 0..15, higher wins
  std::vector<Condition> conditions;  // AND
};

struct Config {
  std::vector<std::string> ownImages;  // aethone.exe + child cores, full paths
  uint64_t tunLuid = 0;                // 0 = no TUN up (protection hold)
  bool allowLan = false;
  std::vector<std::string> directCidrs;  // the routing area's [direct] CIDRs
  bool ipv6 = true;                    // false = block all IPv6 (no permits)
  // TEST ONLY (CI scoped mode): when non-empty, the BLOCK rows only match
  // these remote CIDRs, so the runner's own connection is never cut.
  std::vector<std::string> testScope;
};

struct Plan {
  std::vector<Row> rows;
  std::vector<std::string> errors;  // invalid input (the plan is refused)
};

Plan Build(const Config& c);

// The rows that change when only the TUN changes (tag prefix "tun-").
bool IsTunRow(const Row& r);

std::string Describe(const Plan& p);  // one line per row (logs / tests)

}  // namespace guard
}  // namespace aethone
