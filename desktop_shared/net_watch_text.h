// net_watch_text.h — Windows parity phase 3: the PURE half of the Windows
// network watcher (portable C++17; tests in tests/net_watch_text_test.cpp).
//
// The Android NetworkWatch.kt twin: the runner turns raw Windows
// notifications (NotifyIpInterfaceChange / NotifyRouteChange2 — they fire
// for every address, metric and adapter flap, ours included) into the
// SETTLED changes network_recovery.dart understands:
//   available | lost | switched | validated | link-changed
// by comparing two snapshots of the UNDERLYING (physical) network taken
// after a quiet period. No addresses ever reach Dart: the identity is the
// salted opaque id of env_text.h.
#pragma once

#include <string>

namespace aethone {
namespace netwatch {

struct Snapshot {
  bool present = false;       // a physical adapter with a default gateway
  std::string transport;      // wifi | ethernet | cellular | other | unknown
  std::string identity;       // opaque network id ("" = unidentified)
  std::string link;           // interface index + address set digest
  bool validated = false;     // Windows NLM: IPv4/IPv6 Internet connectivity
};

// "" when nothing that matters changed.
std::string Classify(const Snapshot& before, const Snapshot& after);

// The event arguments for onNetworkEvent (JSON object text).
std::string EventJson(const std::string& change, const Snapshot& s);

// Flap guard for the native side: true when this change may be emitted
// (at most `burst` events per `windowMs`; the Dart policy has its own,
// stricter flap logic — this only stops a notification storm).
class RateGate {
 public:
  RateGate(int burst, long long windowMs) : burst_(burst), windowMs_(windowMs) {}
  bool Allow(long long nowMs);

 private:
  int burst_;
  long long windowMs_;
  long long stamps_[16] = {0};
  int count_ = 0;
  int head_ = 0;
};

}  // namespace netwatch
}  // namespace aethone
