// Host tests of the Windows Smart Data Manager pure model (sdm_model.cpp):
// the ports of android PeriodsTest + QuotaEvaluatorTest, plus the Windows
// decisions — networks (ANY / WIFI / ETHERNET / CELLULAR) with METERED as an
// independent cost, unknown enums refused (never widened), reserved /
// unknown apps never charged, «at least» usage, 15-minute-aligned windows.
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>

#include "../sdm_model.h"

using namespace aethone::sdm;

namespace {

int g_fail = 0, g_pass = 0;
void Check(bool ok, const std::string& what) {
  if (ok) ++g_pass;
  else { ++g_fail; std::printf("FAIL %s\n", what.c_str()); }
}
#define CHECK(c) Check((c), #c)
#define CHECK_EQ(a, b) Check((a) == (b), std::string(#a " == " #b " (") + std::to_string(a) + " vs " + std::to_string(b) + ")")

const FixedTz kUtc(0);
const FixedTz kTehran(3 * kHourMs + 30 * kMinuteMs);
const FixedTz kNepal(5 * kHourMs + 45 * kMinuteMs);
const DstRuleTz kNy = DstRuleTz::UsEastern();
const DstRuleTz kBerlin = DstRuleTz::CentralEurope();

int64_t T(const Tz& tz, int y, int m, int d, int h = 0, int min = 0) { return LocalToUtc(tz, y, m, d, h, min); }

const char* kApp = "c:\\program files\\telegram desktop\\telegram.exe";

Rule R(Period p, int day = 1, int week = 7) {
  Rule r;
  r.id = "r";
  r.app = kApp;
  r.limitBytes = kMB;
  r.period = p;
  r.startDay = day;
  r.weekStart = week;
  return r;
}

// ---------------------------------------------------------------- periods --
void PeriodsTests() {
  {  // daily is local midnight to midnight (Tehran)
    const Window w = periods::ForRule(R(Period::kDaily), T(kTehran, 2026, 12, 14, 10, 42), kTehran);
    CHECK_EQ(w.start, T(kTehran, 2026, 12, 14));
    CHECK_EQ(w.end, T(kTehran, 2026, 12, 15));
    CHECK(w.start % (15 * kMinuteMs) == 0);  // +03:30 midnight sits on a bucket edge
  }
  {  // exact midnight belongs to the new day
    const int64_t now = T(kUtc, 2026, 3, 1);
    CHECK_EQ(periods::ForRule(R(Period::kDaily), now, kUtc).start, now);
    CHECK_EQ(periods::ForRule(R(Period::kDaily), now - 1, kUtc).end, now);
  }
  {  // DST days are 23 / 25 h
    CHECK_EQ(periods::Day(T(kNy, 2026, 3, 8, 12), kNy).length(), 23 * kHourMs);
    CHECK_EQ(periods::Day(T(kNy, 2026, 11, 1, 12), kNy).length(), 25 * kHourMs);
    CHECK_EQ(periods::Day(T(kBerlin, 2026, 3, 29, 12), kBerlin).length(), 23 * kHourMs);
    CHECK_EQ(periods::Day(T(kBerlin, 2026, 10, 25, 12), kBerlin).length(), 25 * kHourMs);
    CHECK_EQ(periods::Day(T(kNy, 2026, 7, 1, 12), kNy).length(), 24 * kHourMs);
  }
  {  // weekly honours the start day (Monday 2026-12-14)
    const int64_t now = T(kUtc, 2026, 12, 14, 9);
    const Window sat = periods::ForRule(R(Period::kWeekly, 1, 7), now, kUtc);
    CHECK_EQ(sat.start, T(kUtc, 2026, 12, 12));
    CHECK_EQ(sat.end, T(kUtc, 2026, 12, 19));
    CHECK_EQ(periods::ForRule(R(Period::kWeekly, 1, 2), now, kUtc).start, T(kUtc, 2026, 12, 14));
    CHECK_EQ(periods::ForRule(R(Period::kWeekly, 1, 3), now, kUtc).start, T(kUtc, 2026, 12, 8));
  }
  {  // monthly = calendar month
    const Window w = periods::ForRule(R(Period::kMonthly), T(kUtc, 2026, 2, 28, 23, 59), kUtc);
    CHECK_EQ(w.start, T(kUtc, 2026, 2, 1));
    CHECK_EQ(w.end, T(kUtc, 2026, 3, 1));
  }
  {  // billing day 31 clamps to the month's last day
    const Window mid = periods::ForRule(R(Period::kBilling, 31), T(kUtc, 2026, 4, 15), kUtc);
    CHECK_EQ(mid.start, T(kUtc, 2026, 3, 31));
    CHECK_EQ(mid.end, T(kUtc, 2026, 4, 30));
    const Window next = periods::ForRule(R(Period::kBilling, 31), T(kUtc, 2026, 5, 1), kUtc);
    CHECK_EQ(next.start, T(kUtc, 2026, 4, 30));
    CHECK_EQ(next.end, T(kUtc, 2026, 5, 31));
  }
  {  // billing day 30 in February, leap year
    const Window w = periods::ForRule(R(Period::kBilling, 30), T(kUtc, 2028, 2, 29, 12), kUtc);
    CHECK_EQ(w.start, T(kUtc, 2028, 2, 29));
    CHECK_EQ(w.end, T(kUtc, 2028, 3, 30));
    const Window w2 = periods::ForRule(R(Period::kBilling, 30), T(kUtc, 2027, 2, 27), kUtc);
    CHECK_EQ(w2.start, T(kUtc, 2027, 1, 30));
    CHECK_EQ(w2.end, T(kUtc, 2027, 2, 28));
  }
  {  // year rollover
    const Window w = periods::ForRule(R(Period::kBilling, 15), T(kUtc, 2027, 1, 3), kUtc);
    CHECK_EQ(w.start, T(kUtc, 2026, 12, 15));
    CHECK_EQ(w.end, T(kUtc, 2027, 1, 15));
  }
  {  // cycles tile without gap or overlap over a year, every zone
    const Tz* zones[] = {&kUtc, &kTehran, &kNy, &kBerlin, &kNepal};
    bool ok = true;
    for (const Tz* tz : zones) {
      for (int day : {1, 15, 28, 29, 30, 31}) {
        Window w = periods::Cycle(T(*tz, 2026, 1, 20), day, *tz);
        for (int i = 0; i < 14; ++i) {
          const Window n = periods::Cycle(w.end, day, *tz);
          if (n.start != w.end || n.length() <= 0 || n.start % (15 * kMinuteMs) != 0) ok = false;
          w = n;
        }
      }
      Window d = periods::Day(T(*tz, 2026, 1, 1, 5), *tz);
      for (int i = 0; i < 400; ++i) {
        const Window n = periods::Day(d.end, *tz);
        if (n.start != d.end || n.start % (15 * kMinuteMs) != 0) ok = false;
        d = n;
      }
    }
    CHECK(ok);
  }
  {  // a time-zone change only moves the window
    const int64_t now = T(kUtc, 2026, 12, 14, 12);
    const Window a = periods::Day(now, kTehran), b = periods::Day(now, kNy);
    CHECK(a.contains(now) && b.contains(now));
    CHECK_EQ(a.length(), 24 * kHourMs);
  }
  {  // custom and previous
    Rule c = R(Period::kCustom);
    c.customFrom = 1000;
    c.customTo = 5000;
    const Window w = periods::ForRule(c, 2000, kUtc);
    CHECK(w == (Window{1000, 5000}));
    CHECK(periods::Previous(c, w, kUtc) == (Window{-3000, 1000}));
    const Rule m = R(Period::kMonthly);
    const Window cur = periods::ForRule(m, T(kUtc, 2026, 3, 10), kUtc);
    CHECK(periods::Previous(m, cur, kUtc) == (Window{T(kUtc, 2026, 2, 1), T(kUtc, 2026, 3, 1)}));
  }
  {  // byte basis
    CHECK_EQ(BytesOf(1.0, "MB"), 1048576LL);
    CHECK_EQ(BytesOf(1.0, "GB"), 1073741824LL);
    CHECK_EQ(BytesOf(1.5, "GB"), 1610612736LL);
    CHECK_EQ(BytesOf(50.0, "mb"), 52428800LL);
    CHECK_EQ(BytesOf(-1.0, "MB"), -1LL);
    CHECK_EQ(BytesOf(1.0, "XB"), -1LL);
    CHECK_EQ(BytesOf(NAN, "MB"), -1LL);
    CHECK_EQ(BytesOf(1e30, "GB"), -1LL);
  }
  {  // validation
    CHECK(R(Period::kBilling, 31).Problem().empty());
    CHECK(R(Period::kBilling, 32).Problem() == "startDay");
    Rule z = R(Period::kDaily);
    z.limitBytes = 0;
    CHECK(z.Problem() == "limit");
    Rule c = R(Period::kCustom);
    c.customFrom = 5;
    c.customTo = 5;
    CHECK(c.Problem() == "custom");
    Rule th = R(Period::kDaily);
    th.thresholds = {0};
    CHECK(th.Problem() == "thresholds");
    Rule wk = R(Period::kWeekly, 1, 8);
    CHECK(wk.Problem() == "weekStart");
    Rule a1 = R(Period::kDaily);
    a1.app = kUnattributedApp;
    CHECK(a1.Problem() == "app");
    a1.app = "";
    CHECK(a1.Problem() == "app");
    a1.app = "C:\\Program Files\\X.exe";  // not normalised
    CHECK(a1.Problem() == "app");
    a1.app = "x.exe";  // relative
    CHECK(a1.Problem() == "app");
    Rule cf = R(Period::kDaily);
    cf.countFrom = -1;
    CHECK(cf.Problem() == "countFrom");
  }
}

// ------------------------------------------------------- enums / identity --
void EnumTests() {
  Net n = Net::kWifi;
  CHECK(ParseNet("ETHERNET", &n) && n == Net::kEthernet);
  CHECK(ParseNet("CELLULAR", &n) && n == Net::kCellular);
  n = Net::kWifi;
  CHECK(!ParseNet("MOBILE", &n) && n == Net::kWifi);  // Android value: refused, untouched
  CHECK(!ParseNet("ROAMING", &n) && n == Net::kWifi);
  CHECK(!ParseNet("ethernet", &n) && n == Net::kWifi);
  CHECK(!ParseNet("", &n) && n == Net::kWifi);
  CHECK(!ParseNet("SATELLITE", &n) && n == Net::kWifi);
  Cost c = Cost::kMetered;
  CHECK(ParseCost("UNMETERED", &c) && c == Cost::kUnmetered);
  c = Cost::kMetered;
  CHECK(!ParseCost("FREE", &c) && c == Cost::kMetered);
  Period p = Period::kWeekly;
  CHECK(!ParsePeriod("FORTNIGHT", &p) && p == Period::kWeekly);
  Action a = Action::kNotify;
  CHECK(!ParseAction("THROTTLE", &a) && a == Action::kNotify);
  for (Net x : {Net::kAny, Net::kWifi, Net::kEthernet, Net::kCellular}) {
    Net y;
    CHECK(ParseNet(ToString(x), &y) && y == x);
  }

  CHECK(NormalizeAppId("C:\\Program Files\\Telegram Desktop\\Telegram.exe") == kApp);
  CHECK(NormalizeAppId("C:/Program Files/Telegram Desktop/Telegram.exe") == kApp);
  CHECK(NormalizeAppId("\\\\?\\C:\\Program Files\\Telegram Desktop\\Telegram.exe") == kApp);
  CHECK(NormalizeAppId("C:\\Users\\u\\AppData\\Local\\Discord\\app-1.0.9213\\Discord.exe") ==
        "c:\\users\\u\\appdata\\local\\discord\\app-*\\discord.exe");
  CHECK(NormalizeAppId("C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\131.0.2903.70\\msedge.exe") ==
        "c:\\program files (x86)\\microsoft\\edge\\application\\*\\msedge.exe");
  CHECK(NormalizeAppId("C:\\tools\\1.2\\") == "c:\\tools\\*\\");
  CHECK(NormalizeAppId("C:\\x\\v1.2\\a.exe") == "c:\\x\\v1.2\\a.exe");  // not a pure version folder
  CHECK(NormalizeAppId("C:\\x\\1.2.exe") == "c:\\x\\1.2.exe");          // the file name is kept
  CHECK(NormalizeAppId("telegram.exe").empty());
  CHECK(NormalizeAppId("").empty());
  CHECK(NormalizeAppId(kUnattributedApp).empty());
  CHECK(NormalizeAppId("\\\\server\\share\\a.exe") == "\\\\server\\share\\a.exe");
}

// ----------------------------------------------------------------- networks --
NetState Net_(Net k, bool costKnown = true, bool metered = false) {
  NetState s;
  s.known = true;
  s.kind = k;
  s.costKnown = costKnown;
  s.metered = metered;
  return s;
}

void NetTests() {
  const NetState unknown;
  CHECK(NetMatches(Net::kAny, Cost::kAny, unknown) == Match::kYes);
  CHECK(NetMatches(Net::kWifi, Cost::kAny, unknown) == Match::kUnknown);
  CHECK(NetMatches(Net::kAny, Cost::kMetered, unknown) == Match::kUnknown);
  CHECK(NetMatches(Net::kWifi, Cost::kAny, Net_(Net::kWifi)) == Match::kYes);
  CHECK(NetMatches(Net::kWifi, Cost::kAny, Net_(Net::kEthernet)) == Match::kNo);
  // METERED is independent and combines with the kind
  CHECK(NetMatches(Net::kAny, Cost::kMetered, Net_(Net::kWifi, true, true)) == Match::kYes);
  CHECK(NetMatches(Net::kAny, Cost::kMetered, Net_(Net::kEthernet, true, true)) == Match::kYes);
  CHECK(NetMatches(Net::kWifi, Cost::kMetered, Net_(Net::kWifi, true, true)) == Match::kYes);
  CHECK(NetMatches(Net::kWifi, Cost::kMetered, Net_(Net::kWifi, true, false)) == Match::kNo);
  CHECK(NetMatches(Net::kWifi, Cost::kMetered, Net_(Net::kCellular, true, true)) == Match::kNo);
  CHECK(NetMatches(Net::kCellular, Cost::kUnmetered, Net_(Net::kCellular, true, false)) == Match::kYes);
  CHECK(NetMatches(Net::kWifi, Cost::kMetered, Net_(Net::kWifi, false)) == Match::kUnknown);
  // a definite «no» on the kind wins over an unknown cost
  CHECK(NetMatches(Net::kWifi, Cost::kMetered, Net_(Net::kEthernet, false)) == Match::kNo);
}

// ---------------------------------------------------------------- evaluator --
const int64_t kNow = T(kUtc, 2026, 12, 14, 12);

Capability Ok(const std::string&) { return Capability{true, ""}; }

struct Ev {
  std::vector<Grant> grants;
  std::map<std::string, int64_t> log;
  std::function<Capability(const std::string&)> cap = Ok;
  Profile profile;
  NetState net = Net_(Net::kCellular);
  int64_t at = kNow;
};
Result Eval(const std::vector<Rule>& rules, const std::map<std::string, Usage>& usage, const Ev& e = Ev()) {
  return Evaluate(rules, usage, e.grants, e.log, e.cap, e.profile, e.net, e.at, kUtc);
}
Rule Daily(const std::string& id = "d", int64_t limit = 100 * kMB, Action a = Action::kBlock, Net net = Net::kAny,
           Cost cost = Cost::kAny) {
  Rule r;
  r.id = id;
  r.app = kApp;
  r.limitBytes = limit;
  r.period = Period::kDaily;
  r.net = net;
  r.cost = cost;
  r.action = a;
  r.thresholds = {50, 75, 90, 100};  // the Android model default, as its tests use
  return r;
}
Usage U(int64_t total, Quality q = Quality::kExact) {
  Usage u;
  u.up = total / 4;
  u.down = total - u.up;
  u.quality = q;
  u.source = "etw";
  if (q == Quality::kLowerBound) u.reasons = {"coverage-gap"};
  return u;
}

void EvaluatorTests() {
  {  // below the limit
    const Result r = Eval({Daily()}, {{"d", U(10 * kMB)}});
    CHECK(r.statuses[0].state == State::kOk && r.blockedApps.empty() && r.alerts.empty());
  }
  {  // exact cap blocks, one byte less does not
    const int64_t lim = 100 * kMB;
    CHECK(Eval({Daily()}, {{"d", U(lim - 1)}}).statuses[0].state == State::kNear);
    const Result r = Eval({Daily()}, {{"d", U(lim)}});
    CHECK(r.statuses[0].state == State::kBlocked);
    CHECK(r.blockedApps.count(kApp) == 1);
    CHECK(r.alerts.size() == 1 && r.alerts[0].threshold == 100 && r.alerts[0].blocked);
  }
  {  // up + down summed once
    Usage u;
    u.up = 30;
    u.down = 70;
    u.quality = Quality::kExact;
    u.source = "etw";
    const Status s = Eval({Daily()}, {{"d", u}}).statuses[0];
    CHECK(s.used == 100 && s.up == 30 && s.down == 70);
  }
  {  // thresholds fire once per period, highest only
    const Result r1 = Eval({Daily()}, {{"d", U(80 * kMB)}});
    CHECK(r1.alerts.size() == 1 && r1.alerts[0].threshold == 75);
    CHECK(r1.marks.size() == 2 && r1.marks.count("d|50") && r1.marks.count("d|75"));
    Ev e;
    e.log = r1.marks;
    CHECK(Eval({Daily()}, {{"d", U(80 * kMB)}}, e).alerts.empty());
    const Result r3 = Eval({Daily()}, {{"d", U(91 * kMB)}}, e);
    CHECK(r3.alerts.size() == 1 && r3.alerts[0].threshold == 90);
    Ev e4;
    e4.log = r1.marks;
    for (const auto& kv : r3.marks) e4.log[kv.first] = kv.second;
    e4.at = kNow + kDayMs;
    const Result r4 = Eval({Daily()}, {{"d", U(60 * kMB)}}, e4);
    CHECK(r4.alerts.size() == 1 && r4.alerts[0].threshold == 50);
  }
  {  // clock moved back inside the same day: no refire
    const Result r1 = Eval({Daily()}, {{"d", U(60 * kMB)}});
    Ev e;
    e.log = r1.marks;
    e.at = kNow - 3 * kHourMs;
    CHECK(Eval({Daily()}, {{"d", U(60 * kMB)}}, e).alerts.empty());
  }
  {  // a mark AFTER the window end (clock moved back a day) re-arms
    Ev e;
    e.log["d|50"] = kNow + 2 * kDayMs;
    const Result r = Eval({Daily()}, {{"d", U(60 * kMB)}}, e);
    CHECK(r.alerts.size() == 1 && r.alerts[0].threshold == 50);
  }
  {  // custom thresholds; and the Windows default 80 / 100
    Rule c = Daily();
    c.thresholds = {20, 100};
    const Result r = Eval({c}, {{"d", U(25 * kMB)}});
    CHECK(r.alerts.size() == 1 && r.alerts[0].threshold == 20 && r.statuses[0].state == State::kWarn);
    Rule w = Daily();
    w.thresholds = Rule().thresholds;
    CHECK(Rule().thresholds == (std::vector<int>{80, 100}));
    CHECK(Eval({w}, {{"d", U(79 * kMB)}}).alerts.empty());
    const Result w80 = Eval({w}, {{"d", U(80 * kMB)}});
    CHECK(w80.alerts.size() == 1 && w80.alerts[0].threshold == 80);
  }
  {  // daily and monthly independent
    Rule d = Daily("d", 100 * kMB);
    Rule m = Daily("m", 2 * kGB);
    m.period = Period::kMonthly;
    const Result r = Eval({d, m}, {{"d", U(10 * kMB)}, {"m", U(2 * kGB)}});
    CHECK(r.statuses[0].state == State::kOk && r.statuses[1].state == State::kBlocked);
    const Result r2 = Eval({d, m}, {{"d", U(100 * kMB)}, {"m", U(1 * kGB)}});
    CHECK(r2.statuses[0].blocking && !r2.statuses[1].blocking);
  }
  {  // a cellular rule blocks only on cellular; unknown network never blocks
    const Rule r = Daily("d", 100 * kMB, Action::kBlock, Net::kCellular);
    const std::map<std::string, Usage> use{{"d", U(200 * kMB)}};
    Ev e;
    e.net = Net_(Net::kCellular);
    CHECK(Eval({r}, use, e).statuses[0].blocking);
    e.net = Net_(Net::kWifi);
    const Status wifi = Eval({r}, use, e).statuses[0];
    CHECK(!wifi.blocking && wifi.enforcementNote == "other-network" && wifi.blockCandidate);
    e.net = NetState();
    const Result unk = Eval({r}, use, e);
    CHECK(!unk.statuses[0].blocking && unk.statuses[0].enforcementNote == "network-unknown");
    CHECK(unk.blockScopes.at(kApp).count(Scope{Net::kCellular, Cost::kAny}) == 1);
    CHECK(Eval({Daily()}, use, e).statuses[0].blocking);  // ANY does not care
  }
  {  // METERED: combined with the kind, unknown cost never blocks
    const Rule r = Daily("d", 100 * kMB, Action::kBlock, Net::kWifi, Cost::kMetered);
    const std::map<std::string, Usage> use{{"d", U(200 * kMB)}};
    Ev e;
    e.net = Net_(Net::kWifi, true, true);
    CHECK(Eval({r}, use, e).statuses[0].blocking);
    e.net = Net_(Net::kWifi, true, false);
    CHECK(Eval({r}, use, e).statuses[0].enforcementNote == "other-network");
    e.net = Net_(Net::kWifi, false);
    const Result u = Eval({r}, use, e);
    CHECK(!u.statuses[0].blocking && u.statuses[0].enforcementNote == "network-unknown");
    CHECK(u.blockScopes.at(kApp).count(Scope{Net::kWifi, Cost::kMetered}) == 1);
    const Rule anyMetered = Daily("d", 100 * kMB, Action::kBlock, Net::kAny, Cost::kMetered);
    e.net = Net_(Net::kEthernet, true, true);
    CHECK(Eval({anyMetered}, use, e).statuses[0].blocking);
  }
  {  // wifi and ethernet rules independent
    Rule eth = Daily("eth", 100, Action::kBlock, Net::kEthernet);
    Rule wifi = Daily("wifi", 1000, Action::kBlock, Net::kWifi);
    Ev e;
    e.net = Net_(Net::kEthernet);
    const Result r = Eval({eth, wifi}, {{"eth", U(50)}, {"wifi", U(1000)}}, e);
    CHECK(!r.statuses[0].blocking && !r.statuses[1].blocking && r.statuses[1].state == State::kOver);
    e.net = Net_(Net::kWifi);
    CHECK(Eval({eth, wifi}, {{"eth", U(50)}, {"wifi", U(1000)}}, e).statuses[1].blocking);
  }
  {  // not blockable degrades to notify
    Ev e;
    e.cap = [](const std::string&) { return Capability{false, "proxy-bypass"}; };
    const Result r = Eval({Daily()}, {{"d", U(200 * kMB)}}, e);
    CHECK(r.statuses[0].state == State::kOver && !r.statuses[0].blocking);
    CHECK(r.statuses[0].enforcementNote == "proxy-bypass" && r.blockedApps.empty() && !r.alerts[0].blocked);
    e.cap = [](const std::string&) { return Capability{false, "store-degraded"}; };
    CHECK(Eval({Daily()}, {{"d", U(200 * kMB)}}, e).blockedApps.empty());
  }
  {  // unmeasured never alerts or blocks, and shows 0 — not a made-up figure
    Usage ghost = Usage::None("no-coverage");
    ghost.down = 999 * kMB;  // must be ignored
    const Result r = Eval({Daily()}, {{"d", ghost}});
    CHECK(r.statuses[0].state == State::kUnmeasured && r.statuses[0].used == 0);
    CHECK(r.statuses[0].unmeasuredReason == "no-coverage");
    CHECK(r.blockedApps.empty() && r.alerts.empty() && r.marks.empty());
    const Result none = Eval({Daily()}, {});
    CHECK(none.statuses[0].state == State::kUnmeasured && none.blockedApps.empty());
  }
  {  // a lower bound blocks (late, never early) and the alert says «at least»
    const Result r = Eval({Daily()}, {{"d", U(100 * kMB, Quality::kLowerBound)}});
    CHECK(r.statuses[0].blocking && r.statuses[0].quality == Quality::kLowerBound);
    CHECK(r.alerts[0].atLeast);
    CHECK(r.statuses[0].qualityReasons.size() == 1);
    CHECK(!Eval({Daily()}, {{"d", U(100 * kMB)}}).alerts[0].atLeast);
  }
  {  // notify rules never block
    const Result r = Eval({Daily("d", 100 * kMB, Action::kNotify)}, {{"d", U(999 * kMB)}});
    CHECK(r.statuses[0].state == State::kOver && r.blockedApps.empty());
    const Result g = Eval({Daily("d", 100 * kMB, Action::kGuide)}, {{"d", U(999 * kMB)}});
    CHECK(g.blockedApps.empty());
  }
  {  // release suspends, restores after expiry; a release «from the future» is ignored
    const Grant g{1, "d", "release-15m", kNow + 15 * kMinuteMs, 0, kNow};
    Ev e;
    e.grants = {g};
    const Result r = Eval({Daily()}, {{"d", U(150 * kMB)}}, e);
    CHECK(r.statuses[0].state == State::kReleased && r.blockedApps.empty());
    CHECK(r.statuses[0].releasedUntil && *r.statuses[0].releasedUntil == g.until);
    e.at = kNow + 16 * kMinuteMs;
    CHECK(Eval({Daily()}, {{"d", U(150 * kMB)}}, e).statuses[0].state == State::kBlocked);
    Ev f;
    f.grants = {Grant{2, "d", "release-1h", kNow + 2 * kDayMs, 0, kNow + kDayMs}};
    CHECK(Eval({Daily()}, {{"d", U(150 * kMB)}}, f).statuses[0].state == State::kBlocked);
  }
  {  // release kinds
    Rule m = Daily();
    m.period = Period::kMonthly;
    CHECK(*ReleaseUntil("release-15m", m, kNow, kUtc) == kNow + 900000);
    CHECK(*ReleaseUntil("release-1h", m, kNow, kUtc) == kNow + 3600000);
    CHECK(*ReleaseUntil("release-day", m, kNow, kUtc) == T(kUtc, 2026, 12, 15));
    CHECK(*ReleaseUntil("release-reset", m, kNow, kUtc) == T(kUtc, 2027, 1, 1));
    CHECK(!ReleaseUntil("bogus", m, kNow, kUtc));
  }
  {  // extra raises this period only
    const Grant x{2, "d", "extra", periods::Day(kNow, kUtc).end, 50 * kMB, kNow};
    Ev e;
    e.grants = {x};
    const Result r = Eval({Daily()}, {{"d", U(120 * kMB)}}, e);
    CHECK(r.statuses[0].effLimit == 150 * kMB && !r.statuses[0].blocking);
    Grant old = x;
    old.createdAt = kNow - 2 * kDayMs;
    e.grants = {old};
    CHECK(Eval({Daily()}, {{"d", U(120 * kMB)}}, e).statuses[0].blocking);
    Grant neg = x;
    neg.extraBytes = -5 * kGB;  // a corrupt grant never lowers the limit
    e.grants = {neg};
    CHECK(Eval({Daily()}, {{"d", U(10 * kMB)}}, e).statuses[0].effLimit == 100 * kMB);
  }
  {  // paused / disabled do nothing
    Rule p = Daily();
    p.pausedUntil = kNow + 1;
    const Result rp = Eval({p}, {{"d", U(999 * kMB)}});
    CHECK(rp.statuses[0].state == State::kPaused && rp.blockedApps.empty() && rp.alerts.empty());
    Rule d = Daily();
    d.enabled = false;
    const Result rd = Eval({d}, {{"d", U(999 * kMB)}});
    CHECK(rd.statuses[0].state == State::kDisabled && rd.blockedApps.empty() && rd.alerts.empty());
  }
  {  // custom range expires
    Rule c = Daily("c", 100);
    c.period = Period::kCustom;
    c.customFrom = kNow - 1000;
    c.customTo = kNow + 1000;
    CHECK(Eval({c}, {{"c", U(100)}}).statuses[0].blocking);
    Ev e;
    e.at = kNow + 1000;
    const Result a = Eval({c}, {{"c", U(100)}}, e);
    CHECK(a.statuses[0].state == State::kExpired && a.blockedApps.empty());
  }
  {  // profiles
    Ev e;
    e.profile = Profile{"economy", 80, true, true};
    const Result r = Eval({Daily()}, {{"d", U(80 * kMB)}}, e);
    CHECK(r.statuses[0].effLimit == 80 * kMB && r.statuses[0].blocking);
    e.profile = Profile{"unlimited", 100, false, false};
    const Result u2 = Eval({Daily()}, {{"d", U(500 * kMB)}}, e);
    CHECK(!u2.statuses[0].blocking && u2.statuses[0].enforcementNote == "profile-unlimited");
    CHECK(u2.alerts.size() == 1 && u2.alerts[0].threshold == 100);
    const Result u3 = Eval({Daily()}, {{"d", U(60 * kMB)}}, e);
    CHECK(u3.alerts.empty() && !u3.marks.empty());
  }
  {  // forecast and depletion
    const Status s = Eval({Daily("d", 100 * kMB, Action::kNotify)}, {{"d", U(50 * kMB)}}).statuses[0];
    CHECK(std::llabs(s.forecastEnd - 100 * kMB) <= kMB);
    CHECK(!s.depletionAt);
    const Status s2 = Eval({Daily("d", 100 * kMB, Action::kNotify)}, {{"d", U(75 * kMB)}}).statuses[0];
    CHECK(s2.depletionAt && std::llabs(*s2.depletionAt - (kNow + 4 * kHourMs)) <= 60000);
  }
  {  // overflow safe
    Rule big = Daily("b", INT64_MAX);
    Ev e;
    e.grants = {Grant{1, "b", "extra", kNow + 1000, INT64_MAX, kNow}};
    const Result r = Eval({big}, {{"b", U(INT64_MAX / 2)}}, e);
    CHECK(r.statuses[0].effLimit == INT64_MAX);
    CHECK(Scale(INT64_MAX, 80) == INT64_MAX / 100 * 80);
  }
  {  // no capability callback: never blocks
    const Result r = Evaluate({Daily()}, {{"d", U(200 * kMB)}}, {}, {}, nullptr, Profile(), Net_(Net::kCellular),
                              kNow, kUtc);
    CHECK(r.blockedApps.empty() && r.statuses[0].enforcementNote == "no-capability");
  }
}

}  // namespace

int main() {
  PeriodsTests();
  EnumTests();
  NetTests();
  EvaluatorTests();
  std::printf("sdm_model_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
