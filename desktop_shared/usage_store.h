// usage_store.h — Smart Data Manager (Windows) stage S1: the per-app usage
// store the quota model reads.
//
// Unlike Android (which re-reads NetworkStatsManager for every window), the
// Windows sources (ETW Kernel-Network, the Traffic Ledger fallback) are live
// only, so AETHONE keeps its own record:
//   * buckets of 15 minutes (every real time-zone offset is a multiple of
//     15 min, so local midnights / week / cycle starts fall on a bucket
//     edge) keyed by (bucket, source, app, network kind, cost) -> up / down;
//   * COVERAGE segments: when each source was really watching and whether
//     it saw everything (an ETW loss marks its span incomplete). A span no
//     source covered (AETHONE closed, crashed before a flush, store reset)
//     is a GAP, and a window with a gap is reported «at least», never exact;
//   * ETW and Ledger are NEVER summed: each bucket is read from one source
//     (ETW when it covered that bucket, else the Ledger as a lower bound);
//   * nothing is charged to an unknown app: an empty / non-normalised app is
//     refused, and the reserved "~..." ids are kept only for totals;
//   * a byte on an unknown network (or unknown cost) is not counted for a
//     network-scoped rule; it turns that rule's figure into «at least»;
//   * a clock moved back leaves buckets «in the future»: they are moved to
//     a quarantine (their time is unknown) and never counted in a window.
//
// Privacy: app id, network kind, metered flag, byte counts and coverage
// times only — no address, domain, SSID or network id.
//
// Persistence: one text document, versioned, with a checksum line; written
// to <path>.tmp and renamed over (MoveFileEx WRITE_THROUGH on Windows). A
// torn / corrupt file is set aside (<path>.corrupt-<ms>) and a newer schema
// (<path>.newer-<ms>); the store then starts empty and DEGRADED — the lost
// past is a coverage gap (so nothing shows as exact) and the caller reports
// «store-degraded» as a capability (nothing blocks on it).
#pragma once

#include <cstdint>
#include <map>
#include <string>
#include <tuple>
#include <vector>

#include "sdm_model.h"

namespace aethone {
namespace sdm {

constexpr int64_t kBucketMs = 15 * kMinuteMs;
constexpr int kStoreVersion = 2;  // 2: + the proxy-front source (v1 files load)

// kEtw: Kernel-Network, every process, non-local traffic.
// kLedger: AETHONE's TUN meter — the SAME traffic ETW sees on the TUN path,
//   so it is a fallback only (a bucket ETW covered never reads it).
// kProxyFront: the System Proxy front — app -> 127.0.0.1 hops that ETW
//   rightly drops as local; DISJOINT from ETW, so it is added, never
//   instead (the front's upstream is AETHONE overhead in ETW).
enum class Source { kEtw = 0, kLedger = 1, kProxyFront = 2 };

// a flow's network as the meter saw it (S2 fills this from the net watcher)
struct NetTag {
  int kind = 0;  // 0 unknown, 1 WIFI, 2 ETHERNET, 3 CELLULAR
  int cost = 0;  // 0 unknown, 1 metered, 2 unmetered
  static NetTag Of(const NetState& s);
};

struct CoverageSeg {
  int64_t start = 0, end = 0;
  Source source = Source::kEtw;
  bool complete = true;
  std::string why;  // e.g. "etw-loss" for an incomplete span
};

struct LoadReport {
  bool ok = true;           // a usable store (possibly empty / degraded)
  bool degraded = false;
  std::string reason;       // corrupt | newer-version | unreadable | ""
  std::string setAside;     // where the bad file was moved, "" if none
  bool removedTmp = false;  // a leftover <path>.tmp (crash before rename)
};

class UsageStore {
 public:
  // ---- the meter side (wired in S2) ----
  // false (nothing stored) for an invalid app / negative bytes / bad time
  bool Add(Source src, const std::string& app, int64_t atMs, const NetTag& net, int64_t up, int64_t down);
  // the source watched [from, to); complete=false when it may have missed
  // bytes (ETW EventsLost / RealTimeBuffersLost grew in that span)
  void Cover(Source src, int64_t from, int64_t to, bool complete, const std::string& why = "");

  // ---- reads ----
  // usage of rule r over the counted window w, as known at now
  Usage Query(const Rule& r, const Window& w, int64_t now) const;
  // what one bucket holds for (app, network filter) — the countFrom base
  std::pair<int64_t, int64_t> BucketBytes(Source src, const std::string& app, int64_t atMs, Net net,
                                          Cost cost) const;

  // ---- clock ----
  // moves buckets / coverage beyond now + 1 bucket into quarantine; returns
  // the number of buckets moved
  int QuarantineFuture(int64_t now);
  int64_t QuarantinedBytes(const std::string& app) const;

  // apps with any bytes of any source in [w.start, w.end) (reserved ids
  // included, so totals stay honest)
  std::vector<std::string> AppsIn(const Window& w) const;
  // bytes per app of one source over the buckets that START in [from, to)
  std::map<std::string, int64_t> SourceTotals(Source src, int64_t from, int64_t to) const;

  // ---- housekeeping ----
  void Prune(int64_t now, int retentionDays);
  void MarkDegraded(int64_t since, const std::string& reason);
  bool degraded() const { return degradedSince_ > 0; }
  int64_t degradedSince() const { return degradedSince_; }
  const std::string& degradedReason() const { return degradedReason_; }
  size_t bucketCount() const { return buckets_.size(); }
  const std::vector<CoverageSeg>& coverage() const { return coverage_; }

  // ---- persistence ----
  std::string Serialize() const;
  // false: not a store document / corrupt / checksum; *newer = true when
  // it is a store of a newer schema
  bool Deserialize(const std::string& text, bool* newer);
  bool SaveAtomic(const std::string& path, std::string* err) const;
  LoadReport Load(const std::string& path, int64_t now);

 private:
  using Key = std::tuple<int64_t, int, std::string, int, int>;  // bucket, src, app, kind, cost
  struct Bytes {
    int64_t up = 0, down = 0;
  };
  struct Quarantine {
    int64_t up = 0, down = 0, detectedAt = 0;
  };
  int64_t Covered(Source src, int64_t from, int64_t to, bool* allComplete) const;
  void MergeCoverage();

  std::map<Key, Bytes> buckets_;
  std::vector<CoverageSeg> coverage_;
  std::map<std::string, Quarantine> quarantine_;
  int64_t degradedSince_ = 0;
  std::string degradedReason_;
};

// file helpers (atomic replace; exposed for the crash tests)
bool WriteFileAtomic(const std::string& path, const std::string& data, std::string* err);
bool ReadWholeFile(const std::string& path, std::string* out);
bool FileExists(const std::string& path);

}  // namespace sdm
}  // namespace aethone
