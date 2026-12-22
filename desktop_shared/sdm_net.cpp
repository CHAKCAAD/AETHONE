// sdm_net.cpp — see sdm_net.h.
#include "sdm_net.h"

#include <algorithm>
#include <set>

namespace aethone {
namespace sdm {

int CostOf(uint32_t c) {
  if (c == 0) return 0;
  if (c & (kNlmFixed | kNlmVariable)) return 1;
  if (c & kNlmUnrestricted) return 2;
  return 0;
}

Net KindOf(uint32_t t) {
  switch (t) {
    case 71: return Net::kWifi;
    case 6: return Net::kEthernet;
    case 243:
    case 244: return Net::kCellular;
    default: return Net::kAny;
  }
}

std::vector<uint32_t> SelectUplinks(const std::vector<IfRow>& rows) {
  std::set<uint32_t> candidates;
  for (const IfRow& r : rows) {
    if (r.up && r.hardware && !r.filter && !r.tunnel && !r.aethoneTun && r.defaultRoute) candidates.insert(r.index);
  }
  // a candidate that is a lower layer of another NON-filter interface is
  // carried by that interface (Azure VF under the Hyper-V NIC, a team member):
  // counting both doubles the traffic (S0 v1: +105 %)
  std::vector<uint32_t> out;
  for (const IfRow& r : rows) {
    if (!candidates.count(r.index)) continue;
    bool lower = false;
    for (uint32_t upper : r.lowerOf) {
      for (const IfRow& u : rows) {
        if (u.index == upper && !u.filter) lower = true;
      }
    }
    if (!lower) out.push_back(r.index);
  }
  std::sort(out.begin(), out.end());
  return out;
}

NetVerdict Classify(const std::vector<IfRow>& rows) {
  NetVerdict v;
  v.uplinks = SelectUplinks(rows);
  if (v.uplinks.empty()) {
    v.kindWhy = "no-uplink";
    v.costWhy = "no-uplink";
    return v;
  }
  std::set<int> kinds, costs;
  for (uint32_t i : v.uplinks) {
    for (const IfRow& r : rows) {
      if (r.index != i) continue;
      kinds.insert(static_cast<int>(KindOf(r.ifType)));
      costs.insert(CostOf(r.nlmCost));
    }
  }
  if (kinds.size() > 1) {
    v.kindWhy = "mixed-kinds";
  } else if (static_cast<Net>(*kinds.begin()) == Net::kAny) {
    v.kindWhy = "other-kind";
  } else {
    v.state.known = true;
    v.state.kind = static_cast<Net>(*kinds.begin());
  }
  if (!v.state.known) {
    v.costWhy = v.kindWhy;  // a NetState without a kind carries no cost
    return v;
  }
  if (costs.count(0)) {
    v.costWhy = "cost-unread";
  } else if (costs.size() > 1) {
    v.costWhy = "mixed-cost";
  } else {
    v.state.costKnown = true;
    v.state.metered = *costs.begin() == 1;
  }
  return v;
}

}  // namespace sdm
}  // namespace aethone
