// Host tests for desktop_shared/env_text.cpp. Run: scripts/check_proxy_text.sh
#include "../env_text.h"

#include <cstdio>
#include <string>

static int g_fail = 0, g_checks = 0;
#define CHECK(c)                                               \
  do {                                                         \
    ++g_checks;                                                \
    if (!(c)) {                                                \
      std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c); \
      ++g_fail;                                                \
    }                                                          \
  } while (0)

using namespace aethone::env;

int main() {
  // FIPS 180-4 vectors.
  CHECK(Sha256Hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
  CHECK(Sha256Hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
  CHECK(Sha256Hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") ==
        "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
  CHECK(Sha256Hex(std::string(1000, 'a')).size() == 64);

  NetMaterial m;
  m.transport = "wifi";
  m.gateways = {"192.168.1.1"};
  m.dns = {"8.8.8.8", "1.1.1.1", ""};
  m.suffix = "home";
  CHECK(BuildMaterial(m) == "wifi|gw=192.168.1.1|dns=1.1.1.1|dns=8.8.8.8|dom=home");
  CHECK(Identified(m));
  NetMaterial bare;
  bare.transport = "wifi";
  CHECK(BuildMaterial(bare) == "wifi|dom=");
  CHECK(!Identified(bare));
  // Same network, same salt -> same id; another salt -> unlinkable.
  CHECK(OpaqueId("s1", BuildMaterial(m)) == OpaqueId("s1", BuildMaterial(m)));
  CHECK(OpaqueId("s1", BuildMaterial(m)) != OpaqueId("s2", BuildMaterial(m)));
  CHECK(OpaqueId("s1", BuildMaterial(m)).size() == 16);
  // DNS order never changes the id.
  NetMaterial m2 = m;
  m2.dns = {"1.1.1.1", "8.8.8.8"};
  CHECK(OpaqueId("s", BuildMaterial(m)) == OpaqueId("s", BuildMaterial(m2)));
  CHECK(TransportOf(71) == "wifi" && TransportOf(6) == "ethernet" &&
        TransportOf(243) == "cellular" && TransportOf(53) == "other");
  if (g_fail == 0) std::printf("env_text: %d checks, all passed\n", g_checks);
  return g_fail == 0 ? 0 : 1;
}
