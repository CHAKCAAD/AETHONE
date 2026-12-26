// socks_udp.cpp — see socks_udp.h.
#include "socks_udp.h"

#include <cstring>

namespace aethone {
namespace socksudp {

Datagram Parse(const uint8_t* d, size_t len) {
  Datagram g;
  if (d == nullptr || len < 4 || d[0] != 0 || d[1] != 0 || d[2] != 0) return g;
  size_t off = 4;
  g.atyp = d[3];
  if (g.atyp == 1) {
    if (len < off + 4 + 2) return g;
    std::memcpy(g.v4, d + off, 4);
    off += 4;
  } else if (g.atyp == 4) {
    if (len < off + 16 + 2) return g;
    std::memcpy(g.v6, d + off, 16);
    off += 16;
  } else if (g.atyp == 3) {
    if (len < off + 1) return g;
    const size_t n = d[off++];
    if (n == 0 || len < off + n + 2) return g;
    g.name.assign(reinterpret_cast<const char*>(d + off), n);
    for (char c : g.name) {
      if (static_cast<unsigned char>(c) <= 0x20 || c == 0x7f) return g;
    }
    off += n;
  } else {
    return g;
  }
  g.port = static_cast<uint16_t>((d[off] << 8) | d[off + 1]);
  off += 2;
  if (g.port == 0) return g;
  g.payload = off;
  g.ok = true;
  return g;
}

std::string HeaderV4(const uint8_t v4[4], uint16_t port) {
  std::string h(10, '\0');
  h[3] = 1;
  std::memcpy(&h[4], v4, 4);
  h[8] = static_cast<char>(port >> 8);
  h[9] = static_cast<char>(port & 0xFF);
  return h;
}

}  // namespace socksudp
}  // namespace aethone
