// env_text.h — Windows parity phase 2: the PURE half of the Windows
// environment probes for IAPE / AHRE (portable C++17; host tests in
// desktop_shared/tests/env_text_test.cpp).
//
// The NetworkContextProbe.kt twin: the opaque network id is
// SHA-256(per-install salt || material) truncated to 16 hex, where the
// material is the transport class + the default gateways + the DNS servers
// (sorted) + the DNS suffix. A network with no gateway AND no DNS server
// has no identity (id = "" → Dart falls back to the network class), exactly
// the Android IAPE phase-2 rule. Nothing here leaves the device in clear.
#pragma once

#include <string>
#include <vector>

namespace aethone {
namespace env {

struct NetMaterial {
  std::string transport;              // wifi | ethernet | cellular | other | unknown
  std::vector<std::string> gateways;  // textual addresses
  std::vector<std::string> dns;       // textual addresses
  std::string suffix;                 // the adapter's DNS suffix
};

// The material string ("wifi|gw=…|dns=…|dom=…"); DNS sorted, empty skipped.
std::string BuildMaterial(const NetMaterial& m);
// True when the material names a gateway or a DNS server (cellular: an
// operator code — not read on Windows, so a WWAN adapter needs a gw/dns too).
bool Identified(const NetMaterial& m);
// The IfType → transport class map (IF_TYPE_* values from ipifcons.h).
std::string TransportOf(unsigned long ifType);

// SHA-256 (FIPS 180-4), portable — used for the id and tested against the
// standard vectors. Returns 64 lower-case hex characters.
std::string Sha256Hex(const std::string& data);
// The opaque id: first 16 hex of SHA-256(salt || material).
std::string OpaqueId(const std::string& salt, const std::string& material);

}  // namespace env
}  // namespace aethone
