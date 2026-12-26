// SDM S3.9 — overshoot benchmark (host simulation; NOT a measurement of a
// real network, NOT a pass/fail test). Replaces the single S3.6/S3.8 figure
// (sdm_flush_sim.cpp, kept unchanged for reference) with a reproducible,
// decomposed definition. See docs/windows-sdm-s39.md §2 for the definition.
//
// What is REAL here: the Controller (S1 evaluate + S3 plan + NearCap + the
// S3.9 CapHeadroom), the Meter's CapWatch, the engine's cadence rules (15 s
// flush, 5 s near a cap, flush listener wakes the planner, a timer pass every
// 5 s that is skipped without a new flush, one early flush >= 1 s after the
// last one when the watch hits). What is MODELED: the traffic (constant rate
// or bursts over N flows of a given lifetime), ETW delivery (batches every
// kEtwBatchMs at a random phase — the real-time session FlushTimer is 1 s),
// ETW loss (a fraction of bytes never delivered; the figure is «at least»),
// the planner pass duration (CPU pressure / store size), the service tick
// (1 s), a network change, a service restart and a crash (store back to its
// last save). TUN and System Proxy are the same model here: both consult the
// lock-free Refuse() at a NEW flow / request (hook cost ~60 ns, ignored);
// open flows continue (D6 off, as shipped).
//
// Times (all from the moment the app's TRUE use reaches the cap, t_cap):
//   deliv  ETW has delivered bytes worth the cap      (ETW delivery delay)
//   rec    a flush recorded a figure >= the cap       (recording / flush delay)
//   plan   a planner pass published Refuse(app)=true  (planner decision delay)
//   stop   the last flow open at `plan` ended         (enforcement on open flows)
// Bytes after t_cap: O_dec = moved in [t_cap, plan] (what S3.6/S3.8 called
// «overshoot»), split into the three intervals above; O_tot = moved in
// [t_cap, stop] (adds the open-flow tail). Units: MiB (2^20 bytes) — the
// S3.6/S3.8 tables said «MB» for the same MiB; caps are MiB too.
//
// Usage: sdm_overshoot_sim [runs=40] [csv]   (deterministic: fixed seeds)
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>
#include <vector>

#include "../sdm_controller.h"
#include "../sdm_meter.h"

using namespace aethone::sdm;

namespace {

const FixedTz kTz(3 * kHourMs + 30 * kMinuteMs);
const int64_t kT0 = LocalToUtc(kTz, 2026, 12, 24, 0, 30);
constexpr int64_t kStepMs = 10;
constexpr int64_t kEtwBatchMs = 1000;   // ETW real-time buffer FlushTimer
constexpr int64_t kTickMs = 1000;       // service Work loop wait
constexpr int64_t kMinEarlyMs = 1000;   // Service::Impl::kMinEarlyFlushMs
constexpr int64_t kSaveMs = 300000;     // ServiceConfig::saveSeconds
constexpr int64_t kWatchSaveMs = 30000; // Service::Impl::kWatchSaveMs (S3.9)
constexpr double kMiB = 1024.0 * 1024.0;
const std::string kApp = "c:\\apps\\dl.exe";
const std::string kApp2 = "c:\\apps\\other.exe";

enum class Mode { kS38, kS39 };
enum class Event { kNone, kNetChange, kRestart, kCrash };

struct Scenario {
  const char* name;
  double bps;              // the app's rate while active
  int64_t cap;             // bytes
  int flows = 64;          // concurrent flows (each carries bps / flows)
  int64_t lifeMs = 2000;   // flow lifetime; 0 = every request is new (stops at once)
  int64_t burstOn = 0, burstOff = 0;  // 0 = continuous
  int64_t passMs = 5;      // planner pass duration (heavy store ~110 ms on the runner)
  double etwLoss = 0;      // fraction of bytes ETW never delivers (figure «at least»)
  Event ev = Event::kNone;
  bool secondApp = false;  // a second scoped app with its own cap, same rate
  const char* path = "TUN";  // TUN | Proxy (same model; label only)
  int64_t startUsed = 0;     // recorded use at the start (cadence runs)
  int64_t horizonMs = 2 * 3600 * 1000;
};

struct SimRes {
  bool blocked = false;
  double dDeliv = 0, dRec = 0, dPlan = 0, dStop = 0;  // seconds after t_cap
  double oDeliv = 0, oRec = 0, oPlan = 0, oTot = 0;   // MiB moved after t_cap by each moment
  int flushes = 0, early = 0, passes = 0;
  double recordedOverTrue = 0;  // recorded / true use at `rec` (measurement side)
};

struct Flow {
  int64_t endsAt = 0;
  bool open = false;
};

struct Sim {
  const Scenario& s;
  Mode mode;
  std::mt19937_64 rng;
  Controller c;
  CapWatch watch;
  CycleInput in;
  NetState wifi;
  // the world
  int64_t now = kT0;
  double moved = 0, moved2 = 0;              // true bytes of app / app2
  double delivered = 0, delivered2 = 0;      // ETW delivered (after loss)
  double etwSeen = 0, etwSeen2 = 0;          // true bytes up to the last batch
  double booked = 0, booked2 = 0;            // recorded (flushed) — what the planner reads
  double saved = 0, saved2 = 0;              // as of the last save (crash restores this)
  bool atLeast = false;                      // the figure is a lower bound (loss / gap)
  std::vector<Flow> flows, flows2;
  // the service
  int64_t nextBatch = 0, nextTick = 0, lastFlush = 0, nextFlush = 0, nextSave = 0;
  int64_t flushMs = 15000;
  bool wake = false;
  uint64_t flushSeq = 0, seenSeq = ~0ULL;
  int64_t lastFull = 0, nextTimer = 0;
  int64_t passDoneAt = -1;                   // a pass in progress publishes then
  double passBooked = 0, passBooked2 = 0;    // the figures that pass read
  bool down = false;
  int64_t downUntil = 0;
  bool netUnknown = false;

  Sim(const Scenario& sc, Mode m, uint64_t seed) : s(sc), mode(m), rng(seed) {}

  int64_t Rand(int64_t n) { return n <= 0 ? 0 : static_cast<int64_t>(rng() % static_cast<uint64_t>(n)); }

  void InitController() {
    c.Init("", {}, {}, now);
    EnforceSwitches sw;
    sw.enforce = true;
    c.SetSwitches(sw, now);
    Rule r;
    r.id = "r";
    r.app = kApp;
    r.limitBytes = s.cap;
    r.action = Action::kBlock;
    r.period = Period::kDaily;
    c.UpsertRule(r, now);
    std::set<std::string> scope = {kApp};
    if (s.secondApp) {
      r.id = "r2";
      r.app = kApp2;
      c.UpsertRule(r, now);
      scope.insert(kApp2);
    }
    (void)c.SetScope(scope, now);
    c.PublishNet(wifi);
  }

  void Pass(bool force) {  // starts a planner pass (the engine's SdmCycleLocked)
    if (passDoneAt >= 0) return;  // one at a time (g_sdm_mutex)
    if (!force && flushSeq == seenSeq && now - lastFull < 30000) return;
    seenSeq = flushSeq;
    lastFull = now;
    passBooked = booked;
    passBooked2 = booked2;
    passDoneAt = now + s.passMs;
  }
  void FinishPass(SimRes* res) {
    in.now = now;
    in.health.coveredUntil = now;
    in.figuresSeq = flushSeq + 1;
    in.net = netUnknown ? NetState() : wifi;
    c.PublishNet(in.net);
    const double b1 = passBooked, b2 = passBooked2;
    const bool lb = atLeast;
    c.RunCycle(in, [b1, b2, lb](const Rule& r, int64_t) {
      Usage u;
      u.down = static_cast<int64_t>(r.app == kApp ? b1 : b2);
      u.quality = lb ? Quality::kLowerBound : Quality::kExact;
      u.source = "etw";
      if (lb) u.reasons = {"etw-loss"};
      return u;
    }, kTz);
    ++res->passes;
    passDoneAt = -1;
    // SdmAdaptFlushLocked
    const int64_t f = c.NearCap() ? 5000 : 15000;
    flushMs = f;
    if (lastFlush + flushMs < nextFlush) nextFlush = lastFlush + flushMs;
    if (mode == Mode::kS39) {
      watch.Set(c.CapHeadroom());
      if (watch.hit()) wake = true;
    }
  }
  void Flush(SimRes* res, bool early) {
    booked = std::max(booked, delivered);
    booked2 = std::max(booked2, delivered2);
    watch.Recorded();
    ++res->flushes;
    if (early) ++res->early;
    ++flushSeq;
    lastFlush = now;
    nextFlush = now + flushMs;
    Pass(false);  // the flush listener wakes the planner
  }

  void OpenFlows(std::vector<Flow>& fs, const std::string& app, bool initial) {
    for (Flow& f : fs) {
      if (f.open && (s.lifeMs == 0 || now < f.endsAt)) continue;
      f.open = false;
      if (c.Refuse(app)) continue;  // a NEW flow / request consults the plan
      f.open = true;
      f.endsAt = now + (initial && s.lifeMs > 0 ? Rand(s.lifeMs) + 1 : s.lifeMs);
    }
  }
  int OpenCount(const std::vector<Flow>& fs) const {
    int n = 0;
    for (const Flow& f : fs) n += f.open ? 1 : 0;
    return n;
  }

  SimRes Run() {
    SimRes res;
    wifi.known = true;
    wifi.kind = Net::kWifi;
    wifi.costKnown = true;
    in.path = std::strcmp(s.path, "Proxy") == 0 ? Path::kProxy : Path::kTun;
    in.tunCallbackInstalled = true;
    in.health.etwRunning = true;
    now = kT0 + 1000;
    moved = delivered = booked = saved = etwSeen = static_cast<double>(s.startUsed);
    InitController();
    flows.assign(static_cast<size_t>(s.lifeMs == 0 ? 1 : s.flows), Flow{});
    flows2.assign(s.secondApp ? flows.size() : 0, Flow{});
    nextBatch = now + Rand(kEtwBatchMs);
    nextTick = now + Rand(kTickMs);
    lastFlush = now - Rand(15000);  // random phase of the timed flush
    nextFlush = lastFlush + 15000;
    nextSave = now + Rand(kSaveMs);
    nextTimer = now + Rand(5000);
    Pass(true);
    const double perStep = s.bps * kStepMs / 1000.0;
    const int64_t burstCycle = s.burstOn + s.burstOff;
    const int64_t burstPhase = burstCycle > 0 ? Rand(burstCycle) : 0;
    const double capTime = static_cast<double>(s.cap - s.startUsed) / s.bps * 1000.0;  // ms of continuous traffic
    const int64_t evAt = now + static_cast<int64_t>(capTime) - 300;  // the event: just before the cap
    bool evDone = s.ev == Event::kNone;
    double capAt = -1, movedAtCap = 0;
    double tDeliv = -1, tRec = -1, tPlan = -1;
    const int64_t horizon = now + s.horizonMs;
    while (now < horizon) {
      now += kStepMs;
      // ---- events ----
      if (!evDone && now >= evAt) {
        evDone = true;
        if (s.ev == Event::kNetChange) {  // 2 s outage, network unknown, every flow re-opens after
          down = true;
          netUnknown = true;
          downUntil = now + 2000;
          for (Flow& f : flows) f.open = false;
          for (Flow& f : flows2) f.open = false;
        } else {  // service restart / crash: 3 s without measuring or a plan; traffic goes on
          down = true;
          downUntil = now + 3000;
          if (s.ev == Event::kRestart) {
            booked = std::max(booked, delivered);  // SdmStop: final flush + save
            booked2 = std::max(booked2, delivered2);
            saved = booked;
            saved2 = booked2;
          } else {
            booked = saved;  // crash: the store comes back from its last save
            booked2 = saved2;
          }
          atLeast = true;  // the down span is a gap: the figure is a lower bound from now on
          c.Init("", {}, {}, now);  // a re-Init: nothing refused until the first new pass
        }
      }
      if (down && now >= downUntil) {
        down = false;
        if (s.ev == Event::kNetChange) {
          netUnknown = false;
        } else {
          InitController();  // SdmStart (config from file: rule + scope + switches)
          delivered = booked;  // unflushed (crash: unsaved) bytes are gone
          delivered2 = booked2;
          etwSeen = moved;     // bytes moved while down were never seen
          etwSeen2 = moved2;
          watch.Set({});
          passDoneAt = -1;
          lastFlush = now;
          nextFlush = now + 15000;
          Pass(true);  // the first plan before any flow
        }
      }
      // ---- traffic ----
      const bool active = burstCycle == 0 || (now + burstPhase) % burstCycle < s.burstOn;
      if (!(down && s.ev == Event::kNetChange)) {
        OpenFlows(flows, kApp, now <= kT0 + 1000 + kStepMs);
        if (s.secondApp) OpenFlows(flows2, kApp2, now <= kT0 + 1000 + kStepMs);
      }
      if (active) {
        const double n = static_cast<double>(flows.size());
        moved += perStep * OpenCount(flows) / n;
        if (s.secondApp) moved2 += perStep * OpenCount(flows2) / n;
      }
      if (capAt < 0 && moved >= static_cast<double>(s.cap)) {
        capAt = static_cast<double>(now);
        movedAtCap = moved;
      }
      // ---- the service (stopped while down for a restart / crash) ----
      const bool svcUp = !(down && s.ev != Event::kNetChange);
      if (svcUp && now >= nextBatch) {  // ETW delivers a batch
        // the bytes moved since the last batch ETW watched, less the lost share
        const double newDel = delivered + (moved - etwSeen) * (1.0 - s.etwLoss);
        const double newDel2 = delivered2 + (moved2 - etwSeen2) * (1.0 - s.etwLoss);
        etwSeen = moved;
        etwSeen2 = moved2;
        if (s.etwLoss > 0) atLeast = true;
        if (mode == Mode::kS39) {
          if (watch.Add(kApp, static_cast<int64_t>(std::max(0.0, newDel - delivered)))) wake = true;
          if (s.secondApp && watch.Add(kApp2, static_cast<int64_t>(std::max(0.0, newDel2 - delivered2)))) wake = true;
        }
        delivered = std::max(delivered, newDel);
        delivered2 = std::max(delivered2, newDel2);
        nextBatch = now + kEtwBatchMs;
      }
      if (svcUp && (now >= nextTick || wake)) {
        const bool hit = mode == Mode::kS39 && (wake || watch.hit());
        wake = false;
        if (now >= nextFlush) Flush(&res, false);
        else if (hit && now - lastFlush >= kMinEarlyMs) Flush(&res, true);
        // S3.9: while a cap is watched the service saves at least every 30 s
        if (mode == Mode::kS39 && !watch.empty() && nextSave > now + kWatchSaveMs) nextSave = now + kWatchSaveMs;
        if (now >= nextSave) {
          saved = booked;
          saved2 = booked2;
          nextSave = now + kSaveMs;
        }
        nextTick = now + kTickMs;
      }
      if (svcUp && now >= nextTimer) {  // the planner's own 5 s timer
        Pass(false);
        nextTimer = now + 5000;
      }
      if (svcUp && passDoneAt >= 0 && now >= passDoneAt) FinishPass(&res);
      // ---- the decomposition ----
      if (capAt >= 0) {
        const double cap = static_cast<double>(s.cap);
        if (tDeliv < 0 && delivered >= cap) {
          tDeliv = static_cast<double>(now);
          res.oDeliv = (moved - movedAtCap) / kMiB;
        }
        if (tRec < 0 && booked >= cap) {
          tRec = static_cast<double>(now);
          res.oRec = (moved - movedAtCap) / kMiB;
          res.recordedOverTrue = booked / moved;
        }
        if (tPlan < 0 && c.Refuse(kApp)) {
          tPlan = static_cast<double>(now);
          res.oPlan = (moved - movedAtCap) / kMiB;
          res.blocked = true;
        }
        if (tPlan >= 0 && OpenCount(flows) == 0) {
          res.dStop = (static_cast<double>(now) - capAt) / 1000.0;
          res.oTot = (moved - movedAtCap) / kMiB;
          break;
        }
      }
    }
    if (capAt >= 0) {
      res.dDeliv = tDeliv < 0 ? -1 : (tDeliv - capAt) / 1000.0;
      res.dRec = tRec < 0 ? -1 : (tRec - capAt) / 1000.0;
      res.dPlan = tPlan < 0 ? -1 : (tPlan - capAt) / 1000.0;
      if (tPlan < 0) res.oTot = (moved - movedAtCap) / kMiB;
    }
    return res;
  }
};

struct Agg {
  std::vector<double> v;
  void Add(double x) { v.push_back(x); }
  double Avg() const {
    double t = 0;
    for (double x : v) t += x;
    return v.empty() ? 0 : t / static_cast<double>(v.size());
  }
  double Pct(double p) const {
    if (v.empty()) return 0;
    std::vector<double> w = v;
    std::sort(w.begin(), w.end());
    const size_t i = static_cast<size_t>(std::ceil(p * static_cast<double>(w.size()))) - 1;
    return w[std::min(i, w.size() - 1)];
  }
};

}  // namespace

int main(int argc, char** argv) {
  const int runs = argc > 1 ? std::max(1, std::atoi(argv[1])) : 40;
  const bool csv = argc > 2 && std::strcmp(argv[2], "csv") == 0;
  const double mbit = 1e6 / 8;
  const int64_t MiB = 1024 * 1024;
  std::vector<Scenario> sc = {
      // the S3.8 headline case, then rate x cap
      {"1G-100M-many", 1000 * mbit, 100 * MiB},
      {"1G-1G-many", 1000 * mbit, 1024 * MiB},
      {"100M-100M-many", 100 * mbit, 100 * MiB},
      {"100M-1G-many", 100 * mbit, 1024 * MiB},
      {"10M-100M-many", 10 * mbit, 100 * MiB},
      {"1M-100M-many", 1 * mbit, 100 * MiB},
      {"1G-10G-many", 1000 * mbit, 10240 * MiB},
      {"10M-10M-many", 10 * mbit, 10 * MiB},
      // S3.8-equivalent traffic (every request new: stops at the decision)
      {"1G-100M-instant", 1000 * mbit, 100 * MiB, 1, 0},
      // few long connections (open flows continue: D6 off)
      {"1G-100M-few", 1000 * mbit, 100 * MiB, 2, 30000},
      {"100M-1G-few", 100 * mbit, 1024 * MiB, 2, 30000},
      // bursts (2 s on, 3 s off)
      {"1G-100M-burst", 1000 * mbit, 100 * MiB, 64, 2000, 2000, 3000},
      {"100M-100M-burst", 100 * mbit, 100 * MiB, 64, 2000, 2000, 3000},
      // CPU pressure / heavy store: a 110 ms (runner heavy) and a 500 ms pass
      {"1G-100M-pass110", 1000 * mbit, 100 * MiB, 64, 2000, 0, 0, 110},
      {"1G-100M-pass500", 1000 * mbit, 100 * MiB, 64, 2000, 0, 0, 500},
      // ETW degraded: 20 % of bytes lost (figure «at least»)
      {"1G-100M-etwloss20", 1000 * mbit, 100 * MiB, 64, 2000, 0, 0, 5, 0.2},
      {"100M-100M-etwloss20", 100 * mbit, 100 * MiB, 64, 2000, 0, 0, 5, 0.2},
      // two scoped apps at once
      {"1G-100M-2apps", 1000 * mbit, 100 * MiB, 64, 2000, 0, 0, 5, 0, Event::kNone, true},
      // System Proxy label (same model)
      {"100M-100M-proxy", 100 * mbit, 100 * MiB, 64, 2000, 0, 0, 5, 0, Event::kNone, false, "Proxy"},
      // network change / restart / crash just before the cap
      {"100M-1G-netchange", 100 * mbit, 1024 * MiB, 64, 2000, 0, 0, 5, 0, Event::kNetChange},
      {"100M-1G-restart", 100 * mbit, 1024 * MiB, 64, 2000, 0, 0, 5, 0, Event::kRestart},
      {"100M-1G-crash", 100 * mbit, 1024 * MiB, 64, 2000, 0, 0, 5, 0, Event::kCrash},
  };
  if (csv) {
    std::printf("scenario,mode,run,blocked,d_deliv_s,d_rec_s,d_plan_s,d_stop_s,o_deliv_mib,o_rec_mib,o_plan_mib,o_tot_mib,flushes,early,passes\n");
  } else {
    std::printf("runs=%d per row; MiB moved after the TRUE cap crossing; times in s after it (avg / p95 / max)\n", runs);
    std::printf("%-20s %-4s | %-24s | %-22s | %-22s | %-7s | %s\n", "scenario", "mode", "O_dec MiB avg/p95/max",
                "O_tot MiB avg/max", "t_plan s avg/p95/max", "blocked", "split avg s: deliv/rec/plan");
  }
  for (const Scenario& s : sc) {
    for (int m = 0; m < 2; ++m) {
      const Mode mode = m == 0 ? Mode::kS38 : Mode::kS39;
      Agg od, ot, tp, dd, dr;
      int blocked = 0;
      for (int k = 0; k < runs; ++k) {
        Sim sim(s, mode, 39000u + static_cast<uint64_t>(k));  // same seed for both modes
        const SimRes r = sim.Run();
        if (csv) {
          std::printf("%s,%s,%d,%d,%.3f,%.3f,%.3f,%.3f,%.2f,%.2f,%.2f,%.2f,%d,%d,%d\n", s.name, m ? "S3.9" : "S3.8", k,
                      r.blocked ? 1 : 0, r.dDeliv, r.dRec, r.dPlan, r.dStop, r.oDeliv, r.oRec, r.oPlan, r.oTot,
                      r.flushes, r.early, r.passes);
          continue;
        }
        if (!r.blocked) continue;
        ++blocked;
        od.Add(r.oPlan);
        ot.Add(r.oTot);
        tp.Add(r.dPlan);
        dd.Add(r.dDeliv);
        dr.Add(r.dRec);
      }
      if (csv) continue;
      std::printf("%-20s %-4s | %7.1f / %7.1f / %7.1f | %8.1f / %9.1f | %5.2f / %5.2f / %5.2f | %3d/%-3d | %.2f / %.2f / %.2f\n",
                  s.name, m ? "S3.9" : "S3.8", od.Avg(), od.Pct(0.95), od.Pct(1.0), ot.Avg(), ot.Pct(1.0), tp.Avg(),
                  tp.Pct(0.95), tp.Pct(1.0), blocked, runs, dd.Avg(), dr.Avg(), tp.Avg());
    }
  }
  // cadence cost (the CPU side): flushes / early flushes / planner passes per
  // hour, one hour of a trickle that never reaches the cap
  if (!csv) {
    std::printf("\ncadence (1 h, 1 kB/s trickle, cap 10 GiB): flushes/h early/h passes/h\n");
    for (int near = 0; near < 2; ++near) {
      for (int m = 0; m < 2; ++m) {
        Scenario c{near ? "near(85%)" : "far(10%)", 1000.0, 10240 * MiB};
        c.startUsed = near ? 10240 * MiB / 100 * 85 : 10240 * MiB / 10;
        c.horizonMs = 3600 * 1000;
        Sim sim(c, m ? Mode::kS39 : Mode::kS38, 39000u);
        const SimRes r = sim.Run();
        std::printf("  %-10s %-4s : %4d %4d %4d\n", c.name, m ? "S3.9" : "S3.8", r.flushes, r.early, r.passes);
      }
    }
    // a fast download far below a big cap: early flushes only near the end
    for (int m = 0; m < 2; ++m) {
      Scenario c{"1G-10G", 1000 * mbit, 10240 * MiB};
      Sim sim(c, m ? Mode::kS39 : Mode::kS38, 39000u);
      const SimRes r = sim.Run();
      std::printf("  %-10s %-4s : %4d %4d %4d (until the block, %.0f s)\n", c.name, m ? "S3.9" : "S3.8", r.flushes, r.early,
                  r.passes, static_cast<double>(10240 * MiB) / (1000 * mbit) + r.dPlan);
    }
  }
  return 0;
}
