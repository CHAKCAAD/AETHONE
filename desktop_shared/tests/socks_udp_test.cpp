// Host tests for desktop_shared/socks_udp.cpp. Run: scripts/check_proxy_text.sh
#include "../socks_udp.h"

#include <cstdio>
#include <string>
#include <vector>

static int g_fail = 0, g_checks = 0;
#define CHECK(c)                                               \
  do {                                                         \
    ++g_checks;                                                \
    if (!(c)) {                                                \
      std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c); \
      ++g_fail;                                                \
    }                                                          \
  } while (0)

using namespace aethone::socksudp;

static Datagram P(const std::vector<uint8_t>& v) { return Parse(v.data(), v.size()); }

int main() {
  // IPv4 1.1.1.1:53 + payload "ab"
  auto g = P({0, 0, 0, 1, 1, 1, 1, 1, 0, 53, 'a', 'b'});
  CHECK(g.ok && g.atyp == 1 && g.v4[3] == 1 && g.port == 53 && g.payload == 10);
  // name "x.io":443, empty payload is fine
  g = P({0, 0, 0, 3, 4, 'x', '.', 'i', 'o', 1, 187});
  CHECK(g.ok && g.atyp == 3 && g.name == "x.io" && g.port == 443 && g.payload == 11);
  // IPv6 ::1:8000
  std::vector<uint8_t> v6(4 + 16 + 2, 0);
  v6[3] = 4;
  v6[19] = 1;
  v6[20] = 0x1f;
  v6[21] = 0x40;
  g = P(v6);
  CHECK(g.ok && g.atyp == 4 && g.v6[15] == 1 && g.port == 8000);
  // refusals: fragment, bad RSV, short, bad atyp, zero port, name with space
  CHECK(!P({0, 0, 1, 1, 1, 1, 1, 1, 0, 53}).ok);
  CHECK(!P({1, 0, 0, 1, 1, 1, 1, 1, 0, 53}).ok);
  CHECK(!P({0, 0, 0, 1, 1, 1, 1}).ok);
  CHECK(!P({0, 0, 0, 9, 1, 1, 1, 1, 0, 53}).ok);
  CHECK(!P({0, 0, 0, 1, 1, 1, 1, 1, 0, 0}).ok);
  CHECK(!P({0, 0, 0, 3, 3, 'a', ' ', 'b', 0, 53}).ok);
  CHECK(!P({0, 0, 0, 3, 0, 0, 53}).ok);
  CHECK(!P({0, 0, 0, 3, 10, 'a', 0, 53}).ok);
  CHECK(!Parse(nullptr, 0).ok);
  const uint8_t a[4] = {8, 8, 4, 4};
  const std::string h = HeaderV4(a, 53);
  CHECK(h.size() == 10 && h[3] == 1 && static_cast<uint8_t>(h[4]) == 8 && h[9] == 53);
  if (g_fail == 0) std::printf("socks_udp: %d checks, all passed\n", g_checks);
  return g_fail == 0 ? 0 : 1;
}
