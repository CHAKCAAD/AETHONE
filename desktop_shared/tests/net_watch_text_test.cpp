// Host tests for desktop_shared/net_watch_text.cpp. Run: scripts/check_proxy_text.sh
#include "../net_watch_text.h"

#include <cstdio>

static int g_fail = 0, g_checks = 0;
#define CHECK(c)                                               \
  do {                                                         \
    ++g_checks;                                                \
    if (!(c)) {                                                \
      std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c); \
      ++g_fail;                                                \
    }                                                          \
  } while (0)

using namespace aethone::netwatch;

int main() {
  Snapshot none;
  Snapshot wifiA{true, "wifi", "aaaa", "12|x", true};
  Snapshot wifiA2 = wifiA;
  wifiA2.link = "12|y";  // DHCP renew: new address, same network
  Snapshot wifiB{true, "wifi", "bbbb", "12|z", true};
  Snapshot eth{true, "ethernet", "cccc", "7|q", true};
  Snapshot wifiAnoNet = wifiA;
  wifiAnoNet.validated = false;
  CHECK(Classify(none, none).empty());
  CHECK(Classify(wifiA, none) == "lost");
  CHECK(Classify(none, wifiA) == "available");
  CHECK(Classify(wifiA, wifiB) == "switched");
  CHECK(Classify(wifiA, eth) == "switched");
  CHECK(Classify(wifiA, wifiA2) == "link-changed");
  CHECK(Classify(wifiA, wifiA).empty());  // our own TUN flapping: no change
  CHECK(Classify(wifiAnoNet, wifiA) == "validated");
  CHECK(Classify(wifiA, wifiAnoNet).empty());  // losing NLM internet alone: probe decides
  // Unidentified networks fall back to the link digest.
  Snapshot u1{true, "wifi", "", "3|a", false}, u2{true, "wifi", "", "3|b", false};
  CHECK(Classify(u1, u2) == "switched");
  CHECK(EventJson("lost", none) ==
        "{\"change\":\"lost\",\"present\":false,\"captive\":false,\"validated\":false,\"transport\":\"unknown\"}");
  CHECK(EventJson("switched", eth).find("\"transport\":\"ethernet\"") != std::string::npos);
  RateGate g(3, 10000);
  CHECK(g.Allow(0) && g.Allow(10) && g.Allow(20));
  CHECK(!g.Allow(30));
  CHECK(g.Allow(10001));  // the first stamp aged out
  CHECK(!g.Allow(10002));
  CHECK(g.Allow(20100));
  if (g_fail == 0) std::printf("net_watch_text: %d checks, all passed\n", g_checks);
  return g_fail == 0 ? 0 : 1;
}
