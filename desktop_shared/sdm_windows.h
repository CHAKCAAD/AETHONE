// sdm_windows.h — Smart Data Manager (Windows) S2: the measurement service.
//
// One object owns the whole measuring side:
//   * a real-time ETW session (Microsoft-Windows-Kernel-Network for bytes,
//     Microsoft-Windows-Kernel-Process for process starts / exits) whose
//     callback only decodes and aggregates (sdm_meter) — no event is kept;
//   * the network state (GetIfTable2 + routes + interface stack + NLM cost,
//     sdm_net) and own-address set, re-read on every interface / address
//     change notification and every 30 s;
//   * the system time zone (GetDynamicTimeZoneInformation +
//     GetTimeZoneInformationForYear, sdm_tz), re-read at every flush;
//   * the usage store (usage_store): a flush every 60 s (rows + coverage +
//     the ETW loss verdict of that span), an atomic save every 5 min and on
//     Stop, prune to the retention, quarantine on a backwards clock jump;
//   * the Traffic Ledger tap: TUN reports are kept as the fallback source,
//     System Proxy front reports are added (sdm_meter.h explains why).
//
// It measures only. Nothing here blocks, routes or changes a connection,
// and S2 does not start it from the app (no UI / Dart wiring yet).
#pragma once

#ifdef _WIN32

#include <cstdint>
#include <map>
#include <memory>
#include <set>
#include <string>

#include "sdm_meter.h"
#include "sdm_net.h"
#include "sdm_tz.h"
#include "usage_store.h"

namespace aethone {
namespace sdm {
namespace win {

struct ServiceConfig {
  std::string storePath;            // UTF-8
  std::string sessionName = "AETHONE-SDM";
  std::set<std::string> overheadApps;  // NormalizeAppId form
  std::string tunAliasPrefix = "AETHONE";  // our TUN adapter's alias prefix
  int flushSeconds = 60;
  int saveSeconds = 300;
  int retentionDays = 70;
  unsigned bufferKB = 64, minBuffers = 8, maxBuffers = 64;
  // test only: the event callback sleeps 1 ms per traffic event (starves
  // the session so ETW loss can be proven)
  bool testSlowConsumer = false;
};

struct ServiceStats {
  bool etwRunning = false;
  std::string etwError;
  // why ETW is not measuring: "" | access-denied | etw-error
  std::string etwReason;
  MeterStats meter;
  uint64_t eventsLost = 0, rtBuffersLost = 0;
  uint64_t procInstances = 0, reuseRejected = 0, unknownPid = 0;
  uint64_t flushes = 0, saves = 0, saveFailures = 0, clockJumps = 0, tzChanges = 0;
  uint64_t earlyFlushes = 0;  // S3.9: flushes the cap watch brought forward
  // S3.9.1 diagnostics (set only on a cap-watch crossing / an early flush —
  // never per event): the newest crossing's source time (the ETW event's own
  // kernel timestamp, or the Ledger report's time), the wall time the
  // service saw it, and the wall time of the newest early flush (the record)
  uint64_t watchHits = 0;
  int64_t watchHitEventMs = 0, watchHitSeenMs = 0, lastEarlyFlushMs = 0, lastFlushMs = 0;
  std::string netKindWhy, netCostWhy;
  NetState net;
  std::string tzKey;
  size_t storeBuckets = 0;
  bool storeDegraded = false;
  std::string loadReason;
};

class Service {
 public:
  Service();
  ~Service();
  Service(const Service&) = delete;
  Service& operator=(const Service&) = delete;

  // loads the store, reads tz / network, starts ETW (needs admin or the
  // Performance Log Users group). Without ETW the service still runs: the
  // Ledger fallback and the front keep booking (lower bound / additive).
  bool Start(const ServiceConfig& cfg, std::string* err);
  void Stop();  // final flush + save; ends the ETW session

  // Traffic Ledger tap (any thread)
  void LedgerTap(bool proxyFront, const std::string& app, uint64_t up, uint64_t down, int64_t nowMs);
  // whether the Ledger is metering now (its coverage is booked while true)
  void SetLedgerRunning(bool on);

  // apps whose OWN non-local bytes (ETW, not overhead, not unattributed)
  // reached the network since sinceMs, >= minBytes, largest first. During a
  // System Proxy session these went around the proxy (direct TCP / QUIC);
  // a suggestion only — nothing is re-routed.
  std::vector<std::pair<std::string, int64_t>> DirectApps(int64_t sinceMs, int64_t minBytes);

  // reads (any thread)
  Usage Query(const Rule& r, int64_t nowMs);
  Window WindowFor(const Rule& r, int64_t nowMs);
  ServiceStats Stats();
  // S3.5: the newest moment a source's coverage reaches (the last flush of
  // ETW or of the Ledger fallback), 0 = none yet — the planner's gap test
  int64_t CoveredUntil();
  // S3.5: the usage overview for the Windows page (sdm_insights): period
  // day | week (weekStart 1 = Sunday .. 7 = Saturday) | month (calendar month), per app and network, with quality,
  // trend vs the same elapsed part of the previous period, projection, and
  // `days` daily points. JSON.
  std::string OverviewJson(const std::string& period, int weekStart, int days, int64_t nowMs);

  // S3.6 adaptive flush: the flush interval from now on (clamped 2..300 s;
  // a shorter one takes effect at once, counted from the last flush), and a
  // function called after every periodic flush (the service's own thread,
  // no lock held) so the planner can run on fresh figures at once.
  void SetFlushSeconds(int seconds);
  int FlushSeconds() const;
  void SetFlushListener(void (*fn)());
  // S3.9 cap watch (Controller::CapHeadroom): record as soon as a watched
  // app's unrecorded bytes reach its headroom (>= 1 s after the last flush)
  // instead of at the next timed flush. Changes only WHEN figures are
  // recorded — never a decision (D3). Empty map: nothing watched.
  void SetCapWatch(const std::map<std::string, int64_t>& headroom);

  // test hooks: run a flush / a save now
  void FlushNow();
  bool SaveNow();

  struct Impl;

 private:
  std::unique_ptr<Impl> d_;
};

// the OS lookup the ProcessTable uses (OpenProcess + GetProcessTimes +
// QueryFullProcessImageNameW), exposed for the probe
bool LookupProcess(uint32_t pid, ProcInfo* out);
// the system zone as a WinTz (years y-1 .. y+2 asked from Windows): the
// pure model of the rules, used to notice a zone / rule change
WinTz ReadSystemTz(int64_t nowMs);
// the zone the service computes periods with: Windows' own conversion
// (SystemTimeToTzSpecificLocalTimeEx) for one dynamic zone, so every quirk
// of a zone (e.g. Morocco's Ramadan rules) is exactly the OS's
class OsTz : public Tz {
 public:
  OsTz();                    // the current system zone
  explicit OsTz(const void* dynamicTzInfo);  // a DYNAMIC_TIME_ZONE_INFORMATION*
  int64_t OffsetMs(int64_t utcMs) const override;

 private:
  unsigned char dz_[512];
};
// own image path from a Kernel-Process "\Device\HarddiskVolumeN\..." path
std::string DosPathFromDevice(const std::wstring& devicePath);
// the interface table as sdm_net rows (+ own addresses)
std::vector<IfRow> ReadInterfaces(const std::string& tunAliasPrefix, std::vector<std::vector<uint8_t>>* own);
int64_t NowMs();

}  // namespace win
}  // namespace sdm
}  // namespace aethone

#endif  // _WIN32
