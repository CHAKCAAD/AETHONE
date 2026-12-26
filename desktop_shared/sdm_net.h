// sdm_net.h — Smart Data Manager (Windows) S2: which network the machine's
// traffic leaves on, as a NetState (sdm_model.h). Pure; host-tested.
//
// Input is the interface table (GetIfTable2 + the routing table + the
// stack table + the NLM connection cost), already read by the Windows shim
// (sdm_windows.cpp). Rules:
//   * UPLINK selection is the S0-validated v2 rule: up, hardware, not a
//     filter (LWF) layer, not a tunnel, has a default route, and not a lower
//     layer of another selected-kind interface (Azure VF under a Hyper-V
//     NIC, a team member under its team). AETHONE's own TUN never counts.
//   * KIND from the interface type: 71 = WIFI, 6 = ETHERNET, 243/244 =
//     CELLULAR (WWAN). Anything else is not guessed.
//   * Several uplinks of DIFFERENT kinds (Wi-Fi + Ethernet with default
//     routes) = the kind is UNKNOWN: Kernel-Network events do not say which
//     interface carried a packet, so nothing is forced onto one of them.
//   * COST is separate from the kind: NLM_CONNECTION_COST flags ->
//     metered / unmetered / unknown. Several uplinks must agree, else the
//     cost is unknown.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "sdm_model.h"

namespace aethone {
namespace sdm {

struct IfRow {
  uint32_t index = 0;
  uint32_t ifType = 0;        // IANA ifType (MIB_IF_ROW2.Type)
  bool up = false;            // OperStatus == IfOperStatusUp
  bool hardware = false;      // InterfaceAndOperStatusFlags.HardwareInterface
  bool filter = false;        // InterfaceAndOperStatusFlags.FilterInterface
  bool tunnel = false;        // ifType 131 or a tunnel type
  bool defaultRoute = false;  // a 0.0.0.0/0 or ::/0 route on this index
  bool aethoneTun = false;    // AETHONE's own TUN adapter
  std::vector<uint32_t> lowerOf;  // indexes this one is a lower layer of
  // NLM connection cost of the network on this interface:
  // 0 = unknown / not read, else the NLM_CONNECTION_COST bit set
  uint32_t nlmCost = 0;
};

// NLM_CONNECTION_COST bits (netlistmgr.h), kept here so this file is pure
constexpr uint32_t kNlmUnrestricted = 0x1;
constexpr uint32_t kNlmFixed = 0x2;
constexpr uint32_t kNlmVariable = 0x4;

// cost of one interface: 0 unknown, 1 metered, 2 unmetered
int CostOf(uint32_t nlmCost);
// kind of one interface: kAny when it is not one of the three kinds
Net KindOf(uint32_t ifType);

// the indexes the v2 rule selects as uplinks
std::vector<uint32_t> SelectUplinks(const std::vector<IfRow>& rows);

struct NetVerdict {
  NetState state;
  std::vector<uint32_t> uplinks;
  // why the kind / cost is unknown: no-uplink, mixed-kinds, other-kind,
  // cost-unread, mixed-cost
  std::string kindWhy, costWhy;
};
NetVerdict Classify(const std::vector<IfRow>& rows);

}  // namespace sdm
}  // namespace aethone
