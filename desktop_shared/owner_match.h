// owner_match.h — SDM S3.5: the STRICT socket-owner match a quota decision
// may rely on (pure, host-tested in tests/owner_match_test.cpp).
//
// flow_owner_windows' routing lookup answers the first matching row; that
// is fine for choosing a route, but a quota REFUSE must never hit the wrong
// app. The strict match answers a PID only when exactly ONE process owns a
// socket matching the flow:
//   * TCP: same family, local address and port (and remote port when
//     given); LISTEN rows and PID 0 (TIME_WAIT / closing) never answer;
//   * UDP: an exact local-address row wins over a wildcard (0.0.0.0 / ::)
//     one; two processes sharing the port (SO_REUSEADDR) = ambiguous = 0;
//   * IPv4 and IPv6 rows never match each other (a dual-stack [::] socket
//     carrying an IPv4 flow is not resolved: 0, i.e. "unknown owner", which
//     a quota never refuses).
#pragma once

#include <cstdint>
#include <vector>

namespace aethone {
namespace winnet {

struct OwnerRow {
  uint8_t family = 4;     // 4 | 6
  uint8_t addr[16] = {};  // local address, network order (v4 uses 4 bytes)
  uint16_t localPort = 0;   // host order
  uint16_t remotePort = 0;  // host order (TCP; 0 for UDP)
  bool listen = false;
  uint32_t pid = 0;
};

// 0 = no unique owner
uint32_t UniqueOwner(const std::vector<OwnerRow>& rows, bool tcp, int family, const uint8_t* addr, uint16_t localPort,
                     uint16_t remotePort);

}  // namespace winnet
}  // namespace aethone
