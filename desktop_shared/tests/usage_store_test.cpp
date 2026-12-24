// Host tests of the Windows Smart Data Manager usage store (usage_store.cpp):
// exact vs «at least» vs unmeasured, ETW and Ledger never summed, coverage
// gaps (AETHONE closed / crash before a flush), ETW loss, unknown network /
// cost, reserved apps, countFrom inside a bucket, 15-minute alignment in
// +03:30 / +05:45 zones, the clock moved back (quarantine), retention,
// persistence (round trip, checksum, truncation, newer schema, leftover tmp)
// and the hand-off into Evaluate.
#include <cstdio>
#include <cstdlib>
#include <string>

#include "../sdm_model.h"
#include "../usage_store.h"

using namespace aethone::sdm;

namespace {

int g_fail = 0, g_pass = 0;
void Check(bool ok, const std::string& what) {
  if (ok) ++g_pass;
  else { ++g_fail; std::printf("FAIL %s\n", what.c_str()); }
}
#define CHECK(c) Check((c), #c)

const FixedTz kUtc(0);
const FixedTz kTehran(3 * kHourMs + 30 * kMinuteMs);
int64_t T(const Tz& tz, int y, int m, int d, int h = 0, int min = 0) { return LocalToUtc(tz, y, m, d, h, min); }

const char* kApp = "c:\\apps\\telegram.exe";
const char* kOther = "c:\\apps\\chrome.exe";
const NetTag kWifi{1, 2}, kEth{2, 2}, kCell{3, 1}, kWifiMetered{1, 1}, kUnknownNet{0, 0}, kWifiCostUnknown{1, 0};

Rule DailyRule(Net net = Net::kAny, Cost cost = Cost::kAny) {
  Rule r;
  r.id = "d";
  r.app = kApp;
  r.limitBytes = 100 * kMB;
  r.period = Period::kDaily;
  r.net = net;
  r.cost = cost;
  r.action = Action::kBlock;
  return r;
}
bool Has(const Usage& u, const std::string& r) {
  for (const auto& x : u.reasons)
    if (x == r) return true;
  return false;
}

const int64_t kDay0 = T(kUtc, 2026, 12, 14);
const int64_t kNow = kDay0 + 12 * kHourMs;

void Core() {
  {  // exact: complete ETW coverage of the elapsed day
    UsageStore s;
    s.Cover(Source::kEtw, kDay0, kNow, true);
    CHECK(s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifi, 100, 1000));
    CHECK(s.Add(Source::kEtw, kApp, kDay0 + 5 * kHourMs, kEth, 10, 90));
    CHECK(s.Add(Source::kEtw, kOther, kDay0 + 5 * kHourMs, kEth, 7, 7));
    const Rule r = DailyRule();
    const Usage u = s.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(u.quality == Quality::kExact && u.up == 110 && u.down == 1090 && u.source == "etw" && u.reasons.empty());
    CHECK(u.coveredMs == 12 * kHourMs && u.windowMs == 12 * kHourMs);
  }
  {  // ETW and Ledger are never summed: ETW wins where it covered
    UsageStore s;
    s.Cover(Source::kEtw, kDay0, kNow, true);
    s.Cover(Source::kLedger, kDay0, kNow, true);
    s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifi, 0, 5000);
    s.Add(Source::kLedger, kApp, kDay0 + kHourMs, kWifi, 0, 4000);  // the same traffic, TCP only
    const Rule r = DailyRule();
    const Usage u = s.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(u.total() == 5000 && u.quality == Quality::kExact && u.source == "etw");
  }
  {  // Ledger fallback is a lower bound; mixed hours say so
    UsageStore s;
    s.Cover(Source::kLedger, kDay0, kDay0 + 6 * kHourMs, true);
    s.Cover(Source::kEtw, kDay0 + 6 * kHourMs, kNow, true);
    s.Add(Source::kLedger, kApp, kDay0 + kHourMs, kWifi, 0, 4000);
    s.Add(Source::kEtw, kApp, kDay0 + 7 * kHourMs, kWifi, 0, 6000);
    const Rule r = DailyRule();
    const Usage u = s.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(u.total() == 10000 && u.quality == Quality::kLowerBound && u.source == "mixed" &&
          Has(u, "ledger-fallback"));
  }
  {  // a gap (AETHONE closed) -> «at least»; nothing at all -> unmeasured
    UsageStore s;
    s.Cover(Source::kEtw, kDay0, kDay0 + 3 * kHourMs, true);
    s.Cover(Source::kEtw, kDay0 + 8 * kHourMs, kNow, true);
    s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifi, 0, 1000);
    const Rule r = DailyRule();
    const Usage u = s.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(u.quality == Quality::kLowerBound && Has(u, "coverage-gap") && u.total() == 1000);
    CHECK(u.coveredMs == 7 * kHourMs);
    UsageStore empty;
    const Usage n = empty.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(n.quality == Quality::kNone && Has(n, "no-coverage") && n.total() == 0);
  }
  {  // a gap of minutes INSIDE one bucket (a crash + quick restart) is still a gap
    UsageStore s;
    s.Cover(Source::kEtw, kDay0, kDay0 + 3 * kHourMs + 5 * kMinuteMs, true);
    s.Cover(Source::kEtw, kDay0 + 3 * kHourMs + 10 * kMinuteMs, kNow, true);
    s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifi, 0, 1000);
    const Rule r = DailyRule();
    const Usage u = s.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(u.quality == Quality::kLowerBound && Has(u, "coverage-gap"));
    CHECK(u.coveredMs == 12 * kHourMs - 5 * kMinuteMs);
  }
  {  // the Ledger covering only part of a bucket is a gap as well
    UsageStore s;
    s.Cover(Source::kLedger, kDay0 + 5 * kMinuteMs, kNow, true);
    const Rule r = DailyRule();
    const Usage u = s.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(Has(u, "coverage-gap") && Has(u, "ledger-fallback"));
  }
  {  // ETW loss marks its span «at least»
    UsageStore s;
    s.Cover(Source::kEtw, kDay0, kDay0 + 6 * kHourMs, true);
    s.Cover(Source::kEtw, kDay0 + 6 * kHourMs, kDay0 + 7 * kHourMs, false, "etw-loss");
    s.Cover(Source::kEtw, kDay0 + 7 * kHourMs, kNow, true);
    s.Add(Source::kEtw, kApp, kDay0 + 6 * kHourMs + 1, kWifi, 0, 1000);
    const Rule r = DailyRule();
    const Usage u = s.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(u.quality == Quality::kLowerBound && Has(u, "etw-loss") && !Has(u, "coverage-gap"));
  }
  {  // networks: only matching bytes; unknown network / cost -> «at least», not counted
    UsageStore s;
    s.Cover(Source::kEtw, kDay0, kNow, true);
    s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifi, 0, 100);
    s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifiMetered, 0, 20);
    s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kEth, 0, 300);
    s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kCell, 0, 50);
    const Rule wifi = DailyRule(Net::kWifi);
    Usage u = s.Query(wifi, periods::ForRule(wifi, kNow, kUtc), kNow);
    CHECK(u.total() == 120 && u.quality == Quality::kExact);
    const Rule metered = DailyRule(Net::kAny, Cost::kMetered);
    u = s.Query(metered, periods::ForRule(metered, kNow, kUtc), kNow);
    CHECK(u.total() == 70 && u.quality == Quality::kExact);  // metered Wi-Fi + metered cellular
    const Rule wifiMetered = DailyRule(Net::kWifi, Cost::kMetered);
    u = s.Query(wifiMetered, periods::ForRule(wifiMetered, kNow, kUtc), kNow);
    CHECK(u.total() == 20);
    const Rule eth = DailyRule(Net::kEthernet);
    u = s.Query(eth, periods::ForRule(eth, kNow, kUtc), kNow);
    CHECK(u.total() == 300);
    const Rule any = DailyRule();
    CHECK(s.Query(any, periods::ForRule(any, kNow, kUtc), kNow).total() == 470);

    s.Add(Source::kEtw, kApp, kDay0 + 2 * kHourMs, kUnknownNet, 0, 999);
    s.Add(Source::kEtw, kApp, kDay0 + 2 * kHourMs, kWifiCostUnknown, 0, 888);
    u = s.Query(wifi, periods::ForRule(wifi, kNow, kUtc), kNow);
    CHECK(u.total() == 120 + 888 && u.quality == Quality::kLowerBound && Has(u, "network-unknown"));
    u = s.Query(wifiMetered, periods::ForRule(wifiMetered, kNow, kUtc), kNow);
    CHECK(u.total() == 20 && Has(u, "cost-unknown") && Has(u, "network-unknown"));
    u = s.Query(any, periods::ForRule(any, kNow, kUtc), kNow);
    CHECK(u.total() == 470 + 999 + 888 && u.quality == Quality::kExact);  // ANY cares about neither
  }
  {  // apps: nothing charged to an unknown / non-normalised app
    UsageStore s;
    CHECK(!s.Add(Source::kEtw, "", kNow, kWifi, 1, 1));
    CHECK(!s.Add(Source::kEtw, "C:\\Apps\\Telegram.exe", kNow, kWifi, 1, 1));
    CHECK(!s.Add(Source::kEtw, "telegram.exe", kNow, kWifi, 1, 1));
    CHECK(!s.Add(Source::kEtw, "~someone", kNow, kWifi, 1, 1));
    CHECK(!s.Add(Source::kEtw, kApp, kNow, kWifi, -1, 1));
    CHECK(!s.Add(Source::kEtw, kApp, kNow, NetTag{7, 0}, 1, 1));
    CHECK(s.Add(Source::kEtw, kUnattributedApp, kNow, kWifi, 5, 5));  // kept for totals only
    Rule r = DailyRule();
    r.app = kUnattributedApp;
    CHECK(s.Query(r, periods::ForRule(r, kNow, kUtc), kNow).quality == Quality::kNone);
  }
  {  // countFrom inside a bucket: without a recorded base the bucket is left out («at least»)
    UsageStore s;
    s.Cover(Source::kEtw, kDay0, kNow, true);
    const int64_t cf = kDay0 + 3 * kHourMs + 7 * kMinuteMs;
    s.Add(Source::kEtw, kApp, cf - 2 * kMinuteMs, kWifi, 0, 700);  // before the rule existed
    Rule r = DailyRule();
    r.countFrom = cf;
    Usage u = s.Query(r, r.Counted(periods::ForRule(r, kNow, kUtc)), kNow);
    CHECK(u.total() == 0 && u.quality == Quality::kLowerBound && Has(u, "partial-bucket"));
    // with the base recorded at countFrom, the bytes after it are exact
    const auto base = s.BucketBytes(Source::kEtw, kApp, cf, Net::kAny, Cost::kAny);
    r.baseUp = base.first;
    r.baseDown = base.second;
    r.baseKnown = true;
    s.Add(Source::kEtw, kApp, cf + kMinuteMs, kWifi, 0, 300);   // same bucket, after countFrom
    s.Add(Source::kEtw, kApp, cf + kHourMs, kWifi, 0, 1000);    // a later bucket
    u = s.Query(r, r.Counted(periods::ForRule(r, kNow, kUtc)), kNow);
    CHECK(u.total() == 1300 && u.quality == Quality::kExact);
  }
  {  // +03:30: the local day starts on a bucket edge — no partial bucket
    UsageStore s;
    const int64_t now = T(kTehran, 2026, 12, 14, 9);
    const Window w = periods::Day(now, kTehran);
    s.Cover(Source::kEtw, w.start - kHourMs, now, true);
    s.Add(Source::kEtw, kApp, w.start - kMinuteMs, kWifi, 0, 500);  // yesterday, local
    s.Add(Source::kEtw, kApp, w.start + kMinuteMs, kWifi, 0, 600);
    const Rule r = DailyRule();
    const Usage u = s.Query(r, w, now);
    CHECK(u.total() == 600 && u.quality == Quality::kExact);
  }
  {  // a closed custom window ending mid-bucket: the tail bucket is left out
    UsageStore s;
    s.Cover(Source::kEtw, kDay0, kNow, true);
    s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifi, 0, 100);
    s.Add(Source::kEtw, kApp, kDay0 + 2 * kHourMs + 2 * kMinuteMs, kWifi, 0, 900);
    Rule r = DailyRule();
    r.period = Period::kCustom;
    r.customFrom = kDay0;
    r.customTo = kDay0 + 2 * kHourMs + 5 * kMinuteMs;
    const Usage u = s.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(u.total() == 100 && u.quality == Quality::kLowerBound && Has(u, "partial-bucket"));
  }
  {  // the clock moved back: future buckets go to quarantine, never into a window
    UsageStore s;
    s.Cover(Source::kEtw, kDay0, kNow + 3 * kDayMs, true);  // the clock ran 3 days ahead
    s.Add(Source::kEtw, kApp, kNow + 3 * kDayMs - kHourMs, kWifi, 0, 4000);
    s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifi, 0, 100);
    CHECK(s.QuarantineFuture(kNow) == 1);
    CHECK(s.QuarantinedBytes(kApp) == 4000);
    const Rule r = DailyRule();
    Usage u = s.Query(r, periods::ForRule(r, kNow, kUtc), kNow);
    CHECK(u.total() == 100 && Has(u, "clock-skew-data") && u.quality == Quality::kLowerBound);
    // three days later (real time catches up) the quarantined bytes still never count
    const int64_t later = kNow + 3 * kDayMs;
    s.Cover(Source::kEtw, kNow, later, true);
    u = s.Query(r, periods::ForRule(r, later, kUtc), later);
    CHECK(u.total() == 0 && u.quality == Quality::kExact);
    for (const auto& c : s.coverage()) CHECK(c.end <= later);
  }
  {  // retention
    UsageStore s;
    s.Cover(Source::kEtw, kDay0 - 100 * kDayMs, kNow, true);
    s.Add(Source::kEtw, kApp, kDay0 - 90 * kDayMs, kWifi, 0, 1);
    s.Add(Source::kEtw, kApp, kDay0 - 10 * kDayMs, kWifi, 0, 1);
    s.Prune(kNow, 70);
    CHECK(s.bucketCount() == 1);
    CHECK(s.coverage().size() == 1 && s.coverage()[0].start == kNow - 70 * kDayMs);
  }
  {  // nothing elapsed yet: an honest zero
    UsageStore s;
    const Rule r = DailyRule();
    const Usage u = s.Query(r, periods::ForRule(r, kDay0, kUtc), kDay0);
    CHECK(u.quality == Quality::kExact && u.total() == 0);
  }
}

std::string TmpPath(const char* name) {
  const char* dir = std::getenv("TMPDIR");
  std::string d = dir ? dir : "/tmp";
#ifdef _WIN32
  const char* t = std::getenv("TEMP");
  if (t) d = t;
  return d + "\\" + name;
#else
  return d + "/" + name;
#endif
}

void Persistence() {
  UsageStore s;
  s.Cover(Source::kEtw, kDay0, kDay0 + 6 * kHourMs, true);
  s.Cover(Source::kEtw, kDay0 + 6 * kHourMs, kDay0 + 7 * kHourMs, false, "etw-loss");
  s.Cover(Source::kLedger, kDay0, kNow, true);
  s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifiMetered, 12, 34);
  s.Add(Source::kLedger, kOther, kDay0 + 2 * kHourMs, kUnknownNet, 5, 6);
  s.Add(Source::kEtw, kUnattributedApp, kDay0 + kHourMs, kEth, 1, 2);
  s.Add(Source::kEtw, kApp, kNow + 5 * kDayMs, kWifi, 0, 77);
  s.QuarantineFuture(kNow);
  const std::string text = s.Serialize();
  {  // round trip is lossless
    UsageStore b;
    bool newer = true;
    CHECK(b.Deserialize(text, &newer) && !newer);
    CHECK(b.Serialize() == text);
    CHECK(b.QuarantinedBytes(kApp) == 77);
  }
  {  // a flipped byte / truncation / garbage fails the checksum or the parse
    std::string bad = text;
    bad[bad.find("\t34\t") + 2] = '9';
    UsageStore b;
    bool newer = false;
    CHECK(!b.Deserialize(bad, &newer) && !newer);
    CHECK(!b.Deserialize(text.substr(0, text.size() / 2), &newer));
    CHECK(!b.Deserialize("hello", &newer));
    CHECK(!b.Deserialize("", &newer));
  }
  {  // a newer schema is recognised as such
    std::string nv = text;
    nv.replace(nv.find("\t2\n"), 3, "\t3\n");
    UsageStore b;
    bool newer = false;
    CHECK(!b.Deserialize(nv, &newer) && newer);
  }
  const std::string path = TmpPath("aethone_sdm_usage_test.tsv");
  std::remove(path.c_str());
  std::remove((path + ".tmp").c_str());
  {  // atomic save + load
    std::string err;
    CHECK(s.SaveAtomic(path, &err));
    CHECK(!FileExists(path + ".tmp"));
    UsageStore b;
    const LoadReport rep = b.Load(path, kNow);
    CHECK(rep.ok && !rep.degraded && b.Serialize() == text);
  }
  {  // a crash between write and rename: the old file wins, the tmp goes
    FILE* f = std::fopen((path + ".tmp").c_str(), "wb");
    std::fputs("AETHONE-SDM-USAGE\t2\nB\t0\t0", f);
    std::fclose(f);
    UsageStore b;
    const LoadReport rep = b.Load(path, kNow);
    CHECK(rep.ok && !rep.degraded && rep.removedTmp && !FileExists(path + ".tmp"));
    CHECK(b.Serialize() == text);
  }
  {  // first run: no file -> empty, not degraded
    UsageStore b;
    const LoadReport rep = b.Load(path + ".none", kNow);
    CHECK(rep.ok && !rep.degraded && b.bucketCount() == 0);
  }
  {  // a torn main file: set aside, empty, degraded; the past is not exact
    FILE* f = std::fopen(path.c_str(), "wb");
    std::fwrite(text.data(), 1, text.size() / 3, f);
    std::fclose(f);
    UsageStore b;
    const LoadReport rep = b.Load(path, kNow);
    CHECK(rep.degraded && rep.reason == "corrupt" && !rep.setAside.empty() && FileExists(rep.setAside));
    CHECK(b.degraded() && b.bucketCount() == 0);
    const Rule r = DailyRule();
    b.Cover(Source::kEtw, kNow, kNow + kHourMs, true);
    const Usage u = b.Query(r, periods::ForRule(r, kNow + kHourMs, kUtc), kNow + kHourMs);
    CHECK(u.quality == Quality::kLowerBound && Has(u, "store-degraded") && Has(u, "coverage-gap"));
    // the degraded mark survives a save / load
    std::string err;
    CHECK(b.SaveAtomic(path, &err));
    UsageStore c;
    CHECK(c.Load(path, kNow + 2 * kHourMs).ok && c.degraded() && c.degradedSince() == kNow);
    std::remove(rep.setAside.c_str());
  }
  {  // a newer schema on disk is kept intact (set aside), never overwritten in place
    std::string nv = text;
    nv.replace(nv.find("\t2\n"), 3, "\t3\n");
    FILE* f = std::fopen(path.c_str(), "wb");
    std::fwrite(nv.data(), 1, nv.size(), f);
    std::fclose(f);
    UsageStore b;
    const LoadReport rep = b.Load(path, kNow);
    std::string kept;
    CHECK(rep.degraded && rep.reason == "newer-version" && ReadWholeFile(rep.setAside, &kept) && kept == nv);
    std::remove(rep.setAside.c_str());
  }
  {  // crash between flushes: coverage persisted only to the last flush -> a gap
    UsageStore live;
    live.Cover(Source::kEtw, kDay0, kDay0 + 2 * kHourMs, true);
    live.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifi, 0, 1000);
    std::string err;
    CHECK(live.SaveAtomic(path, &err));
    // (bytes and coverage after this point never reached the disk: crash)
    UsageStore after;
    CHECK(after.Load(path, kDay0 + 5 * kHourMs).ok);
    after.Cover(Source::kEtw, kDay0 + 5 * kHourMs, kDay0 + 6 * kHourMs, true);  // restarted
    const Rule r = DailyRule();
    const Usage u = after.Query(r, periods::ForRule(r, kDay0 + 6 * kHourMs, kUtc), kDay0 + 6 * kHourMs);
    CHECK(u.total() == 1000 && u.quality == Quality::kLowerBound && Has(u, "coverage-gap"));
  }
  std::remove(path.c_str());
}

void IntoEvaluate() {
  UsageStore s;
  s.Cover(Source::kEtw, kDay0, kDay0 + 4 * kHourMs, true);  // then AETHONE was closed
  s.Add(Source::kEtw, kApp, kDay0 + kHourMs, kWifi, 0, 100 * kMB);
  const Rule r = DailyRule();
  const Usage u = s.Query(r, r.Counted(periods::ForRule(r, kNow, kUtc)), kNow);
  const Result res = Evaluate({r}, {{"d", u}}, {}, {}, [](const std::string&) { return Capability{true, ""}; },
                              Profile(), NetState(), kNow, kUtc);
  CHECK(res.statuses[0].quality == Quality::kLowerBound && res.statuses[0].blocking);
  CHECK(!res.alerts.empty() && res.alerts.back().atLeast);
  UsageStore none;
  const Result r2 = Evaluate({r}, {{"d", none.Query(r, periods::ForRule(r, kNow, kUtc), kNow)}}, {}, {},
                             [](const std::string&) { return Capability{true, ""}; }, Profile(), NetState(), kNow,
                             kUtc);
  CHECK(r2.statuses[0].state == State::kUnmeasured && r2.blockedApps.empty() && r2.alerts.empty());
}

}  // namespace

int main() {
  Core();
  Persistence();
  IntoEvaluate();
  std::printf("usage_store_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
