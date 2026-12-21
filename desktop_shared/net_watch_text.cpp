// net_watch_text.cpp — see net_watch_text.h.
#include "net_watch_text.h"

namespace aethone {
namespace netwatch {

std::string Classify(const Snapshot& a, const Snapshot& b) {
  if (!a.present && !b.present) return "";
  if (a.present && !b.present) return "lost";
  if (!a.present && b.present) return "available";
  // Both present.
  const bool sameNet = a.transport == b.transport &&
                       (a.identity.empty() || b.identity.empty()
                            ? a.link == b.link
                            : a.identity == b.identity);
  if (!sameNet) return "switched";
  if (!a.validated && b.validated) return "validated";
  if (a.link != b.link) return "link-changed";
  return "";
}

std::string EventJson(const std::string& change, const Snapshot& s) {
  // captive: Windows does not expose a reliable captive-portal flag to a
  // desktop app (NLM reports "no internet" for both a portal and a dead
  // uplink) — reported false, never guessed. Dart treats present+!captive
  // as usable and probes; a portal then fails the probe honestly.
  return std::string("{\"change\":\"") + change + "\",\"present\":" +
         (s.present ? "true" : "false") + ",\"captive\":false,\"validated\":" +
         (s.validated ? "true" : "false") + ",\"transport\":\"" +
         (s.transport.empty() ? "unknown" : s.transport) + "\"}";
}

bool RateGate::Allow(long long now) {
  if (burst_ <= 0) return false;
  const int cap = burst_ > 16 ? 16 : burst_;
  // drop stamps older than the window
  while (count_ > 0) {
    const int oldest = (head_ - count_ + 16) % 16;
    if (now - stamps_[oldest] < windowMs_) break;
    --count_;
  }
  if (count_ >= cap) return false;
  stamps_[head_] = now;
  head_ = (head_ + 1) % 16;
  ++count_;
  return true;
}

}  // namespace netwatch
}  // namespace aethone
