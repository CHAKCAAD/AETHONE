// SDM S3.6 — host simulation of the overshoot past a cap (not a pass/fail
// test; numbers for docs/windows-sdm-s36.md §6). The REAL controller
// (S1 evaluate + S3 plan + Refuse) is driven by a simulated clock:
//   * one app downloads at a constant rate; the cap is reached at some moment;
//   * the measuring service books bytes only at a flush, and only the bytes
//     ETW delivered by then (delivery delay kEtwDelayMs);
//   * S3.5: flush every 15 s; planner on its own 5 s timer (random phase);
//   * S3.6: flush every 15 s, 5 s while Controller::NearCap(); the planner
//     runs right after each flush (flush listener) and on its 5 s timer.
// Both stages skip a planner pass when no flush moved the figures (30 s max).
// Overshoot = bytes the app moved between the moment it reached the cap and
// the moment Refuse() first answered true. Also: flushes per hour and
// planner passes per hour (the CPU side), for a rule far from / near its cap.
#include <algorithm>
#include <cstdio>
#include <map>
#include <random>
#include <string>
#include <vector>

#include "../sdm_controller.h"

using namespace aethone::sdm;

namespace {

const FixedTz kTz(3 * kHourMs + 30 * kMinuteMs);
const int64_t kT0 = LocalToUtc(kTz, 2026, 12, 24, 0, 30);
constexpr int64_t kEtwDelayMs = 1000;  // ETW real-time buffer FlushTimer = 1 s
constexpr int64_t kStepMs = 100;
const std::string kApp = "c:\\apps\\dl.exe";

struct SimResult {
  double overshootBytes = 0;
  double secondsToBlock = 0;
  int flushes = 0, passes = 0;
};

SimResult Run(bool adaptive, double bytesPerSec, int64_t cap, int64_t flushPhaseMs, int64_t plannerPhaseMs,
           int64_t startUsed) {
  Controller c;
  c.Init("", {}, {}, kT0);
  EnforceSwitches sw;
  sw.enforce = true;
  c.SetSwitches(sw, kT0);
  Rule r;
  r.id = "r";
  r.app = kApp;
  r.limitBytes = cap;
  r.action = Action::kBlock;
  r.period = Period::kDaily;
  c.UpsertRule(r, kT0);
  (void)c.SetScope({kApp}, kT0);  // S3.8: the simulated app is in the user's scope
  NetState wifi;
  wifi.known = true;
  wifi.kind = Net::kWifi;
  wifi.costKnown = true;
  c.PublishNet(wifi);
  CycleInput in;
  in.path = Path::kTun;
  in.tunCallbackInstalled = true;
  in.net = wifi;
  in.health.etwRunning = true;
  int64_t booked = startUsed;  // what the store holds (as of the last flush)
  auto usage = [&](const Rule&, int64_t) {
    Usage u;
    u.down = booked;
    u.quality = Quality::kExact;
    u.source = "etw";
    return u;
  };
  uint64_t flushSeq = 0, seenSeq = ~0ULL;
  int64_t lastFull = 0;
  // the engine's planner: a full pass only when a flush moved the figures,
  // or 30 s since the last one (SdmCycleLocked; both stages alike)
  auto pass = [&](int64_t now, SimResult* res) {
    if (flushSeq == seenSeq && now - lastFull < 30000) return;
    seenSeq = flushSeq;
    lastFull = now;
    in.now = now;
    in.health.coveredUntil = now;
    in.figuresSeq = adaptive ? flushSeq + 1 : 0;
    c.RunCycle(in, usage, kTz);
    ++res->passes;
  };
  SimResult res;
  int64_t now = kT0 + 1000;
  pass(now, &res);
  int64_t nextFlush = now + flushPhaseMs;
  int64_t lastFlush = nextFlush - 15000;
  int64_t nextPlanner = now + plannerPhaseMs;
  const double perStep = bytesPerSec * kStepMs / 1000.0;
  double moved = static_cast<double>(startUsed);
  double capAt = -1;  // moment the real usage reached the cap
  double movedAtCap = 0;
  for (int64_t i = 0; i < 24 * 3600 * 1000 / kStepMs; ++i) {
    now += kStepMs;
    if (!c.Refuse(kApp)) moved += perStep;  // a refused app moves nothing new
    if (capAt < 0 && moved >= static_cast<double>(cap)) {
      capAt = static_cast<double>(now);
      movedAtCap = moved;
    }
    // adaptive: a shorter interval applies from the last flush
    const int64_t interval = adaptive && c.NearCap() ? 5000 : 15000;
    if (lastFlush + interval < nextFlush) nextFlush = lastFlush + interval;
    bool flushed = false;
    if (now >= nextFlush) {
      // the bytes ETW delivered by now (moved kEtwDelayMs ago)
      const double delivered = moved - bytesPerSec * kEtwDelayMs / 1000.0;
      booked = std::max(booked, static_cast<int64_t>(std::max(0.0, delivered)));
      ++res.flushes;
      ++flushSeq;
      lastFlush = now;
      nextFlush = now + interval;
      flushed = true;
    }
    if (adaptive && flushed) pass(now, &res);  // the flush listener wakes the planner
    if (now >= nextPlanner) {
      // S3.5 / S3.6 timer pass (S3.6: skipped when nothing moved — like the engine)
      pass(now, &res);
      nextPlanner = now + 5000;
    }
    if (capAt >= 0 && c.Refuse(kApp)) {
      res.overshootBytes = moved - movedAtCap;
      res.secondsToBlock = (static_cast<double>(now) - capAt) / 1000.0;
      return res;
    }
  }
  res.overshootBytes = -1;
  return res;
}

// cadence cost: flushes / passes per hour for a rule far from or near its cap
void Cadence(bool adaptive, bool near) {
  const int64_t cap = 10LL * 1024 * 1024 * 1024;
  // far: 10 % used, trickle; near: 85 % used, trickle (never reaches the cap)
  const int64_t used = near ? cap / 100 * 85 : cap / 10;
  SimResult r = Run(adaptive, 1.0, cap, 3000, 1000, used);
  std::printf("cadence %-6s %-4s : flushes/h=%d passes/h=%d\n", adaptive ? "S3.6" : "S3.5", near ? "near" : "far",
              r.flushes / 24, r.passes / 24);
}

}  // namespace

int main() {
  std::mt19937 rng(36);
  std::uniform_int_distribution<int64_t> phase(0, 14999), pphase(0, 4999);
  const double mbit = 1e6 / 8;
  const struct {
    const char* name;
    double bps;
  } rates[] = {{"1 Mbit/s", 1 * mbit}, {"10 Mbit/s", 10 * mbit}, {"100 Mbit/s", 100 * mbit}, {"1 Gbit/s", 1000 * mbit}};
  const int64_t caps[] = {100LL * 1024 * 1024, 1024LL * 1024 * 1024};
  std::printf("%-10s %-7s | %-28s | %-28s\n", "rate", "cap", "S3.5 overshoot MB avg/max (s)", "S3.6 overshoot MB avg/max (s)");
  for (const auto& rt : rates) {
    for (const int64_t cap : caps) {
      double sum[2] = {0, 0}, mx[2] = {0, 0}, ssum[2] = {0, 0}, smx[2] = {0, 0};
      const int n = 40;
      for (int k = 0; k < n; ++k) {
        const int64_t fp = phase(rng), pp = pphase(rng);
        for (int a = 0; a < 2; ++a) {
          const SimResult r = Run(a == 1, rt.bps, cap, fp, pp, 0);
          const double mb = r.overshootBytes / (1024.0 * 1024.0);
          sum[a] += mb;
          mx[a] = std::max(mx[a], mb);
          ssum[a] += r.secondsToBlock;
          smx[a] = std::max(smx[a], r.secondsToBlock);
        }
      }
      std::printf("%-10s %-7s | %8.1f / %8.1f (%4.1f/%4.1f s) | %8.1f / %8.1f (%4.1f/%4.1f s)\n", rt.name,
                  cap >= 1024LL * 1024 * 1024 ? "1 GB" : "100 MB", sum[0] / n, mx[0], ssum[0] / n, smx[0], sum[1] / n,
                  mx[1], ssum[1] / n, smx[1]);
    }
  }
  Cadence(false, false);
  Cadence(false, true);
  Cadence(true, false);
  Cadence(true, true);
  return 0;
}
