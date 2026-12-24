// socks_udp.h — Windows parity phase 2: the pure SOCKS5 UDP datagram codec
// (RFC 1928 §7) used by the bypass relay's UDP ASSOCIATE (portable C++17;
// host tests in desktop_shared/tests/socks_udp_test.cpp).
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

namespace aethone {
namespace socksudp {

struct Datagram {
  bool ok = false;
  int atyp = 0;           // 1 = IPv4, 3 = name, 4 = IPv6
  uint8_t v4[4] = {0, 0, 0, 0};
  uint8_t v6[16] = {0};
  std::string name;       // atyp 3
  uint16_t port = 0;
  size_t payload = 0;     // offset of the payload in the datagram
};

// Parses one client datagram: RSV(2)=0, FRAG(1)=0 (fragments are refused,
// as most servers do), ATYP, DST.ADDR, DST.PORT, DATA. A malformed or
// fragmented datagram → ok = false (dropped by the caller).
Datagram Parse(const uint8_t* data, size_t len);

// The 10-byte reply header for a datagram that came FROM v4:port.
std::string HeaderV4(const uint8_t v4[4], uint16_t port);

}  // namespace socksudp
}  // namespace aethone
