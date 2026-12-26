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
//   * IPv4 and IPv6 rows never match each other directly. A dual-stack
//     socket carrying an IPv4 flow is listed in the IPv6 table with the
//     v4-mapped address (::ffff:a.b.c.d): MappedV4 builds that address and
//     the caller asks the v6 rows with allowWildcard=false (an exact mapped
//     row is as certain as a v4 row; a [::] wildcard could be a v6-only
//     socket and is never taken for a v4 flow).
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
                     uint16_t remotePort, bool allowWildcard = true);
// ::ffff:a.b.c.d for a 4-byte address
void MappedV4(const uint8_t v4[4], uint8_t out[16]);
// combines two strict answers: 0 when both answered differently
uint32_t CombineOwners(uint32_t a, uint32_t b);
// SDM S3.9.1: a strict lookup that found no owner in a cached table snapshot
// re-reads the table when the snapshot's read began BEFORE the question was
// asked (the socket asked about existed then, so an older snapshot may simply
// predate it). A snapshot read at or after the question already holds every
// socket that existed then: its miss is a true unknown (no re-read).
bool StrictRereadOnMiss(int64_t snapshotReadStartUs, int64_t askedAtUs);

}  // namespace winnet
}  // namespace aethone
