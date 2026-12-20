// Core-log capture policy — the pure half (owner decision 2026-12-19,
// docs/core-logs.md). Shared by the desktop reader thread
// (desktop_engine.cpp) and the host unit test (tests/core_log_text_test.cpp);
// the same vectors drive the Dart and Kotlin tests
// (test/fixtures/core_log_redaction_vectors.tsv).
#ifndef AETHONE_CORE_LOG_TEXT_H_
#define AETHONE_CORE_LOG_TEXT_H_

#include <cstdint>
#include <string>

namespace aethone_log {

// One capture file rotates at this size; one previous rotation is kept.
constexpr int64_t kFileMaxBytes = 1LL << 20;
constexpr int64_t kCaptureMaxBytes = 2LL << 20;
// The Lantern sidecar's own log dir (Radiance) share of the budget.
constexpr int64_t kSideLogMaxBytes = 6LL << 20;
// The Linux privilege helper's log, truncated at each helper start.
constexpr int64_t kHelperLogMaxBytes = 1LL << 20;
// Side logs older than this are deleted at start.
constexpr int64_t kMaxAgeSeconds = 7LL * 24 * 3600;

// Removes credentials (URL user:pass, Tor Socks5Proxy creds, key=value
// secrets, Bearer tokens, PEM private keys) from one log line.
std::string Redact(const std::string& line);

// True when [line] is the Psiphon egress-region line the app needs even
// with capture off.
bool IsEgressLine(const std::string& line);

}  // namespace aethone_log

#endif  // AETHONE_CORE_LOG_TEXT_H_
