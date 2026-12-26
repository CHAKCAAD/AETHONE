// sdm_meter.h — Smart Data Manager (Windows) S2: from Kernel-Network events
// to usage_store rows. Pure (no Win32); the session / callback shim is
// sdm_windows.cpp. Host-tested in tests/sdm_meter_test.cpp.
//
// What it decides:
//   * which event is traffic (TCP/UDP x IPv4/IPv6 x send/recv) and which is
//     LOCAL (both ends on this machine: loopback, own addresses) — local
//     traffic is never usage (the System Proxy hop app -> front is local);
//   * WHO: the PAYLOAD pid (S0: the header pid differs in ~1 % of events),
//     resolved to a stable app id through the ProcessTable, which keys a
//     process by (pid, creation time). A pid with no live instance at the
//     event's time, or one whose current owner was created AFTER the event
//     (pid reuse), is NOT guessed: the bytes go to "~unattributed";
//   * AETHONE's own processes (UI / front / cores) are OVERHEAD
//     ("~aethone-overhead"): their upstream bytes carry other apps' traffic
//     and are never charged to an app or summed into one;
//   * aggregation: in memory per (15-min bucket, app, network tag) only —
//     no event is kept; Flush hands the rows and the span's coverage (with
//     its ETW loss verdict) to the UsageStore.
#pragma once

#include <cstdint>
#include <functional>
#include <map>
#include <set>
#include <string>
#include <tuple>
#include <vector>

#include "usage_store.h"

namespace aethone {
namespace sdm {

extern const char* const kOverheadApp;  // "~aethone-overhead"

// ---- event decode ------------------------------------------------------
struct NetKind {
  int proto = 0;   // 6 TCP, 17 UDP
  int family = 0;  // 4, 6
  bool send = false;
};
// Microsoft-Windows-Kernel-Network event ids 10/11 26/27 42/43 58/59
bool KernelNetworkKind(int eventId, NetKind* out);

// field offsets of one event id (from the TDH schema, read once)
struct NetLayout {
  bool ok = false;
  int pid = -1, size = -1, daddr = -1, saddr = -1, alen = 0;
};
struct NetEvent {
  uint32_t pid = 0;
  uint32_t bytes = 0;
  NetKind kind;
  uint8_t saddr[16] = {}, daddr[16] = {};
};
// false: short / inconsistent payload (counted as a decode failure)
bool DecodeNetEvent(int eventId, const uint8_t* data, size_t len, const NetLayout& l, NetEvent* out);

// own addresses (the shim refreshes them on every address change)
class LocalAddrs {
 public:
  void Set(const std::vector<std::vector<uint8_t>>& addrs);  // 4- or 16-byte entries
  bool IsLocal(int family, const uint8_t* a) const;

 private:
  std::set<std::vector<uint8_t>> own_;
};

// ---- process identity --------------------------------------------------
struct ProcInfo {
  int64_t createMs = 0;  // creation time (epoch ms)
  std::string app;       // NormalizeAppId form, "" = no usable path
};
class ProcessTable {
 public:
  // slack for clock granularity between event and process timestamps
  static constexpr int64_t kSlackMs = 50;
  // how long an exited instance is kept for late events
  static constexpr int64_t kKeepExitedMs = 120000;
  static constexpr size_t kMaxInstances = 8192;

  void Started(uint32_t pid, int64_t createMs, const std::string& app);
  void Stopped(uint32_t pid, int64_t createMs, int64_t exitMs);
  // the app that owned pid at tsMs, "" when it cannot be known. lookup asks
  // the OS about the pid NOW (OpenProcess: creation time + image path);
  // false = no such process (exited, access denied)
  // *final (optional) = false when the answer may still change: no
  // instance is known yet and the OS lookup failed (the process start event
  // can arrive after the process's first packets, and a short-lived process
  // may already be gone when the lookup runs)
  std::string Resolve(uint32_t pid, int64_t tsMs, const std::function<bool(uint32_t, ProcInfo*)>& lookup,
                      bool* final = nullptr);
  void Prune(int64_t nowMs);
  size_t size() const { return count_; }
  uint64_t reuseRejected() const { return reuseRejected_; }
  uint64_t unknownPid() const { return unknownPid_; }

 private:
  struct Inst {
    int64_t start = 0, end = INT64_MAX;
    std::string app;
  };
  std::map<uint32_t, std::vector<Inst>> by_;
  size_t count_ = 0;
  uint64_t reuseRejected_ = 0, unknownPid_ = 0;
};

// ---- aggregation -------------------------------------------------------
struct MeterStats {
  uint64_t events = 0, local = 0, decodeFail = 0;
  uint64_t unattributedBytes = 0, overheadBytes = 0, attributedBytes = 0;
  // S3.10 (item 2) — the overhead split per direction (overheadBytes is
  // their sum): AETHONE's own processes' non-local bytes, read by the home
  // counters of the plain Proxy mode. Diagnostics only, never charged.
  uint64_t overheadUp = 0, overheadDown = 0;
  uint64_t pendingResolved = 0, pendingExpired = 0;
};

// S3.9 cap watch — cheap in-memory running count of the bytes seen but not
// yet recorded (flushed) for the few apps whose enforced BLOCK rule is below
// its cap. The planner gives each app's headroom (limit - recorded use); when
// an app's unrecorded bytes reach it, hit() turns true and the service records
// at once instead of at the next timed flush. It never decides anything: the
// block still needs the RECORDED figure to reach the cap (D3). Up + down are
// counted (a rule counting less only makes the record come early — one extra
// flush, never a late or wrong block). Not thread-safe: the owner's lock.
class CapWatch {
 public:
  // replaces the headroom (app -> bytes left, > 0); counts of apps still
  // watched are kept (they are relative to the same last record)
  void Set(const std::map<std::string, int64_t>& headroom);
  // true only on the transition to hit (one wake per crossing)
  bool Add(const std::string& app, int64_t bytes);
  bool hit() const { return hit_; }
  bool empty() const { return headroom_.empty(); }
  size_t size() const { return headroom_.size(); }
  // the figures were recorded: counts restart from zero, hit clears
  void Recorded();
  uint64_t hits() const { return hits_; }

 private:
  std::map<std::string, std::pair<int64_t, int64_t>> headroom_;  // app -> {left, seen}
  bool hit_ = false;
  uint64_t hits_ = 0;
};

class Meter {
 public:
  explicit Meter(ProcessTable* procs) : procs_(procs) {}
  // the AETHONE processes' app ids (overhead, never charged to an app)
  void SetOverheadApps(const std::set<std::string>& apps) { overhead_ = apps; }
  void OnEvent(const NetEvent& e, int64_t tsMs, const NetTag& tag, const LocalAddrs& local,
               const std::function<bool(uint32_t, ProcInfo*)>& lookup);
  void CountDecodeFailure() { ++stats_.decodeFail; }
  // bytes whose owner is not known YET wait here (per pid / bucket / tag,
  // not per event) until a process start event names the owner or
  // kPendingMs passes; then they are "~unattributed". Flush calls it too.
  static constexpr int64_t kPendingMs = 10000;
  void RetryPending(int64_t nowMs, const std::function<bool(uint32_t, ProcInfo*)>& lookup, bool forceAll = false);
  size_t pendingCount() const { return pending_.size(); }
  // hand everything to the store; [from, to) is the span this meter watched
  // and complete=false when ETW reported lost events / buffers in it
  void Flush(UsageStore* store, int64_t from, int64_t to, bool complete, const std::string& why);
  size_t pendingRows() const { return rows_.size(); }
  const MeterStats& stats() const { return stats_; }
  // S3.9: the cap watch fed by Book (attributed bytes only); Flush calls Recorded()
  CapWatch& watch() { return watch_; }
  const CapWatch& watch() const { return watch_; }

 private:
  using Key = std::tuple<int64_t, std::string, int, int>;  // ms, app, kind, cost
  ProcessTable* procs_;
  std::set<std::string> overhead_;
  std::map<Key, std::pair<int64_t, int64_t>> rows_;
  struct Pending {
    int64_t up = 0, down = 0, firstTs = 0, lastTs = 0, seenAt = 0;
  };
  using PKey = std::tuple<uint32_t, int64_t, int, int>;  // pid, bucket, kind, cost
  std::map<PKey, Pending> pending_;
  void Book(const std::string& app, int64_t bucket, int kind, int cost, int64_t up, int64_t down);
  MeterStats stats_;
  CapWatch watch_;
};

// ETW loss between two session queries: complete when neither counter grew
// and the session was the same one (a restarted session starts at 0)
struct LossSample {
  bool ok = false;
  uint64_t eventsLost = 0, rtBuffersLost = 0;
};
bool SpanComplete(const LossSample& before, const LossSample& after, std::string* why);

}  // namespace sdm
}  // namespace aethone
