// sdm_model.cpp — see sdm_model.h. Pure; host-tested.
#include "sdm_model.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <limits>

namespace aethone {
namespace sdm {

const char* const kUnattributedApp = "~unattributed";
const char* const kUnmeasuredApp = "~unmeasured";

namespace {
constexpr int64_t kMax = std::numeric_limits<int64_t>::max();
int64_t Sat(int64_t a, int64_t b) { return kMax - a < b ? kMax : a + b; }
int64_t FloorDiv(int64_t a, int64_t b) {
  int64_t q = a / b;
  if ((a % b != 0) && ((a < 0) != (b < 0))) --q;
  return q;
}
}  // namespace

int64_t BytesOf(double value, const std::string& unit) {
  if (std::isnan(value) || value < 0) return -1;
  std::string u;
  for (char c : unit) u += static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
  int64_t mult = 0;
  if (u == "B") mult = 1;
  else if (u == "KB") mult = kKB;
  else if (u == "MB") mult = kMB;
  else if (u == "GB") mult = kGB;
  else return -1;
  const double milliD = std::round(value * 1000.0);
  if (!(milliD < 9.2e18)) return -1;
  const int64_t milli = static_cast<int64_t>(milliD);
  if (milli > kMax / mult) return -1;
  return milli * mult / 1000;
}

// ---- enums ----------------------------------------------------------------
const char* ToString(Period p) {
  switch (p) {
    case Period::kDaily: return "DAILY";
    case Period::kWeekly: return "WEEKLY";
    case Period::kMonthly: return "MONTHLY";
    case Period::kBilling: return "BILLING";
    case Period::kCustom: return "CUSTOM";
  }
  return "?";
}
const char* ToString(Net n) {
  switch (n) {
    case Net::kAny: return "ANY";
    case Net::kWifi: return "WIFI";
    case Net::kEthernet: return "ETHERNET";
    case Net::kCellular: return "CELLULAR";
  }
  return "?";
}
const char* ToString(Cost c) {
  switch (c) {
    case Cost::kAny: return "ANY";
    case Cost::kMetered: return "METERED";
    case Cost::kUnmetered: return "UNMETERED";
  }
  return "?";
}
const char* ToString(Action a) {
  switch (a) {
    case Action::kNotify: return "NOTIFY";
    case Action::kBlock: return "BLOCK";
    case Action::kGuide: return "GUIDE";
  }
  return "?";
}
const char* ToString(Quality q) {
  switch (q) {
    case Quality::kExact: return "exact";
    case Quality::kLowerBound: return "at-least";
    case Quality::kNone: return "none";
  }
  return "?";
}
const char* ToString(State s) {
  switch (s) {
    case State::kDisabled: return "DISABLED";
    case State::kPaused: return "PAUSED";
    case State::kExpired: return "EXPIRED";
    case State::kUnmeasured: return "UNMEASURED";
    case State::kOk: return "OK";
    case State::kWarn: return "WARN";
    case State::kNear: return "NEAR";
    case State::kOver: return "OVER";
    case State::kReleased: return "RELEASED";
    case State::kBlocked: return "BLOCKED";
  }
  return "?";
}

bool ParsePeriod(const std::string& s, Period* out) {
  static const Period all[] = {Period::kDaily, Period::kWeekly, Period::kMonthly, Period::kBilling, Period::kCustom};
  for (Period p : all) {
    if (s == ToString(p)) { *out = p; return true; }
  }
  return false;
}
bool ParseNet(const std::string& s, Net* out) {
  static const Net all[] = {Net::kAny, Net::kWifi, Net::kEthernet, Net::kCellular};
  for (Net n : all) {
    if (s == ToString(n)) { *out = n; return true; }
  }
  return false;  // MOBILE / ROAMING (Android) and anything newer: refused
}
bool ParseCost(const std::string& s, Cost* out) {
  static const Cost all[] = {Cost::kAny, Cost::kMetered, Cost::kUnmetered};
  for (Cost c : all) {
    if (s == ToString(c)) { *out = c; return true; }
  }
  return false;
}
bool ParseAction(const std::string& s, Action* out) {
  static const Action all[] = {Action::kNotify, Action::kBlock, Action::kGuide};
  for (Action a : all) {
    if (s == ToString(a)) { *out = a; return true; }
  }
  return false;
}

// ---- app identity -----------------------------------------------------------
bool IsReservedApp(const std::string& app) { return !app.empty() && app[0] == '~'; }

namespace {
bool AllDigitsDots(const std::string& s, size_t from) {
  if (from >= s.size()) return false;
  bool digit = false, dot = false;
  char prev = '.';
  for (size_t i = from; i < s.size(); ++i) {
    const char c = s[i];
    if (c >= '0' && c <= '9') { digit = true; }
    else if (c == '.') { if (prev == '.') return false; dot = true; }
    else return false;
    prev = c;
  }
  return digit && dot && prev != '.';
}
}  // namespace

std::string NormalizeAppId(const std::string& exePath) {
  if (exePath.empty() || IsReservedApp(exePath)) return "";
  std::string p;
  p.reserve(exePath.size());
  for (char c : exePath) {
    const char d = c == '/' ? '\\' : c;
    p += (d >= 'A' && d <= 'Z') ? static_cast<char>(d - 'A' + 'a') : d;
  }
  if (p.rfind("\\\\?\\", 0) == 0) p = p.substr(4);
  const bool drive = p.size() >= 3 && p[0] >= 'a' && p[0] <= 'z' && p[1] == ':' && p[2] == '\\';
  const bool unc = p.size() >= 3 && p[0] == '\\' && p[1] == '\\' && p[2] != '\\';
  if (!drive && !unc) return "";
  std::string out;
  size_t i = 0;
  while (i <= p.size()) {
    size_t j = p.find('\\', i);
    if (j == std::string::npos) j = p.size();
    std::string seg = p.substr(i, j - i);
    const bool last = j == p.size();
    if (!last) {
      if (AllDigitsDots(seg, 0)) seg = "*";
      else if (seg.rfind("app-", 0) == 0 && AllDigitsDots(seg, 4)) seg = "app-*";
    }
    out += seg;
    if (!last) out += '\\';
    i = j + 1;
  }
  return out;
}

// ---- civil / tz ---------------------------------------------------------------
int64_t DaysFromCivil(int y, int m, int d) {
  if (m <= 2) --y;
  const int64_t era = (y >= 0 ? y : y - 399) / 400;
  const int64_t yoe = y - era * 400;
  const int64_t doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  const int64_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  return era * 146097 + doe - 719468;
}
void CivilFromDays(int64_t z, int* y, int* m, int* d) {
  z += 719468;
  const int64_t era = (z >= 0 ? z : z - 146096) / 146097;
  const int64_t doe = z - era * 146097;
  const int64_t yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
  const int64_t yy = yoe + era * 400;
  const int64_t doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
  const int64_t mp = (5 * doy + 2) / 153;
  *d = static_cast<int>(doy - (153 * mp + 2) / 5 + 1);
  *m = static_cast<int>(mp < 10 ? mp + 3 : mp - 9);
  *y = static_cast<int>(*m <= 2 ? yy + 1 : yy);
}
int DaysInMonth(int y, int m) {
  static const int dm[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
  if (m == 2) return ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0) ? 29 : 28;
  return dm[m - 1];
}
int64_t LocalToUtc(const Tz& tz, int y, int m, int d, int hour, int minute) {
  // normalise month / day overflow the way Calendar.add does
  while (m > 12) { m -= 12; ++y; }
  while (m < 1) { m += 12; --y; }
  const int64_t local = DaysFromCivil(y, m, 1) * kDayMs + static_cast<int64_t>(d - 1) * kDayMs +
                        static_cast<int64_t>(hour) * kHourMs + static_cast<int64_t>(minute) * kMinuteMs;
  const int64_t o1 = tz.OffsetMs(local - tz.OffsetMs(local));
  const int64_t u = local - o1;
  if (tz.OffsetMs(u) == o1) return u;
  // a wall time inside a gap: read with the offset before the switch,
  // which lands after it (Calendar's lenient behaviour)
  const int64_t o2 = tz.OffsetMs(u);
  const int64_t u2 = local - o2;
  return std::max(u, u2);
}

int64_t DstRuleTz::EdgeUtc(int year, const Edge& e, int64_t offsetBefore) const {
  int day;
  const int64_t first = DaysFromCivil(year, e.month, 1);
  const int dowFirst = static_cast<int>(((first + 4) % 7 + 7) % 7);  // 0 = Sunday
  const int firstMatch = 1 + (e.weekday - dowFirst + 7) % 7;
  if (e.week >= 5) {
    day = firstMatch + 28 <= DaysInMonth(year, e.month) ? firstMatch + 28 : firstMatch + 21;
  } else {
    day = firstMatch + 7 * (e.week - 1);
  }
  const int64_t local = DaysFromCivil(year, e.month, day) * kDayMs + static_cast<int64_t>(e.minute) * kMinuteMs;
  return local - offsetBefore;
}
int64_t DstRuleTz::OffsetMs(int64_t utcMs) const {
  int y, m, d;
  CivilFromDays(FloorDiv(utcMs + std_, kDayMs), &y, &m, &d);
  const int64_t s = EdgeUtc(y, start_, std_);
  const int64_t e = EdgeUtc(y, end_, std_ + dst_);
  return (utcMs >= s && utcMs < e) ? std_ + dst_ : std_;
}
DstRuleTz DstRuleTz::UsEastern() {
  // 2nd Sunday of March 02:00 EST .. 1st Sunday of November 02:00 EDT
  return DstRuleTz(-5 * kHourMs, kHourMs, Edge{3, 2, 0, 120}, Edge{11, 1, 0, 120});
}
DstRuleTz DstRuleTz::CentralEurope() {
  // last Sunday of March 02:00 CET .. last Sunday of October 03:00 CEST
  return DstRuleTz(kHourMs, kHourMs, Edge{3, 5, 0, 120}, Edge{10, 5, 0, 180});
}

// ---- rules ------------------------------------------------------------------
std::string Rule::Problem() const {
  if (id.empty()) return "id";
  if (app.empty() || IsReservedApp(app) || NormalizeAppId(app) != app) return "app";
  if (limitBytes <= 0) return "limit";
  if (period == Period::kBilling && (startDay < 1 || startDay > 31)) return "startDay";
  if (period == Period::kWeekly && (weekStart < 1 || weekStart > 7)) return "weekStart";
  if (period == Period::kCustom && (customFrom <= 0 || customTo <= customFrom)) return "custom";
  for (int t : thresholds) {
    if (t < 1 || t > 100) return "thresholds";
  }
  if (countFrom < 0 || baseUp < 0 || baseDown < 0) return "countFrom";
  return "";
}
Window Rule::Counted(const Window& w) const {
  if (countFrom > w.start && countFrom < w.end) return Window{countFrom, w.end};
  return w;
}

namespace periods {
namespace {
void LocalDate(int64_t now, const Tz& tz, int* y, int* m, int* d) {
  CivilFromDays(FloorDiv(now + tz.OffsetMs(now), kDayMs), y, m, d);
}
int64_t CycleStart(int y, int m, int day, const Tz& tz) {
  while (m > 12) { m -= 12; ++y; }
  while (m < 1) { m += 12; --y; }
  return LocalToUtc(tz, y, m, std::min(day, DaysInMonth(y, m)), 0, 0);
}
}  // namespace

Window Day(int64_t now, const Tz& tz) {
  int y, m, d;
  LocalDate(now, tz, &y, &m, &d);
  return Window{LocalToUtc(tz, y, m, d, 0, 0), LocalToUtc(tz, y, m, d + 1, 0, 0)};
}
Window Week(int64_t now, int weekStart, const Tz& tz) {
  int y, m, d;
  LocalDate(now, tz, &y, &m, &d);
  const int64_t days = DaysFromCivil(y, m, d);
  const int dow = static_cast<int>(((days + 4) % 7 + 7) % 7) + 1;  // 1 = Sunday
  const int back = (dow - weekStart + 7) % 7;
  int sy, sm, sd;
  CivilFromDays(days - back, &sy, &sm, &sd);
  return Window{LocalToUtc(tz, sy, sm, sd, 0, 0), LocalToUtc(tz, sy, sm, sd + 7, 0, 0)};
}
Window Cycle(int64_t now, int startDay, const Tz& tz) {
  const int day = std::max(1, std::min(31, startDay));
  int y, m, d;
  LocalDate(now, tz, &y, &m, &d);
  int sy = y, sm = m;
  int64_t start = CycleStart(sy, sm, day, tz);
  if (start > now) {
    sm -= 1;
    if (sm < 1) { sm = 12; --sy; }
    start = CycleStart(sy, sm, day, tz);
  }
  return Window{start, CycleStart(sy, sm + 1, day, tz)};
}
Window ForRule(const Rule& r, int64_t now, const Tz& tz) {
  switch (r.period) {
    case Period::kDaily: return Day(now, tz);
    case Period::kWeekly: return Week(now, r.weekStart, tz);
    case Period::kMonthly: return Cycle(now, 1, tz);
    case Period::kBilling: return Cycle(now, r.startDay, tz);
    case Period::kCustom: return Window{r.customFrom, r.customTo};
  }
  return Day(now, tz);
}
Window Previous(const Rule& r, const Window& w, const Tz& tz) {
  if (r.period == Period::kCustom) return Window{w.start - w.length(), w.start};
  return ForRule(r, w.start - 1, tz);
}
}  // namespace periods

// ---- networks -------------------------------------------------------------------
Match NetMatches(Net net, Cost cost, const NetState& s) {
  Match kind = Match::kYes;
  if (net != Net::kAny) {
    if (!s.known) kind = Match::kUnknown;
    else kind = s.kind == net ? Match::kYes : Match::kNo;
  }
  Match c = Match::kYes;
  if (cost != Cost::kAny) {
    if (!s.known || !s.costKnown) c = Match::kUnknown;
    else c = (s.metered == (cost == Cost::kMetered)) ? Match::kYes : Match::kNo;
  }
  if (kind == Match::kNo || c == Match::kNo) return Match::kNo;
  if (kind == Match::kUnknown || c == Match::kUnknown) return Match::kUnknown;
  return Match::kYes;
}

Usage Usage::None(const std::string& reason) {
  Usage u;
  u.quality = Quality::kNone;
  u.source = "none";
  if (!reason.empty()) u.reasons.push_back(reason);
  return u;
}

// ---- evaluation ---------------------------------------------------------------
int64_t Scale(int64_t limit, int pct) {
  const int64_t p = std::max(1, std::min(100, pct));
  return limit > kMax / p ? limit / 100 * p : limit * p / 100;
}

std::optional<int64_t> ReleaseUntil(const std::string& kind, const Rule& rule, int64_t now, const Tz& tz) {
  if (kind == "release-15m") return now + 15 * kMinuteMs;
  if (kind == "release-1h") return now + kHourMs;
  if (kind == "release-day") return periods::Day(now, tz).end;
  if (kind == "release-reset") return periods::ForRule(rule, now, tz).end;
  return std::nullopt;
}

namespace {
constexpr int64_t kMinElapsedMs = kHourMs;

std::string BlockNote(const Rule& r, const Usage& u, const Capability& cap, const Profile& p,
                      const NetState& net) {
  if (!p.enforce) return "profile-unlimited";
  if (u.quality == Quality::kNone) return "usage-unreliable";
  if (!cap.blockable) return cap.reason.empty() ? "not-blockable" : cap.reason;
  const Match m = NetMatches(r.net, r.cost, net);
  if (m == Match::kUnknown) return "network-unknown";
  if (m == Match::kNo) return "other-network";
  return "";
}
}  // namespace

Result Evaluate(const std::vector<Rule>& rules, const std::map<std::string, Usage>& usage,
                const std::vector<Grant>& grants, const std::map<std::string, int64_t>& alertLog,
                const std::function<Capability(const std::string&)>& capability, const Profile& profile,
                const NetState& current, int64_t now, const Tz& tz) {
  Result res;
  for (const Rule& r : rules) {
    const Window w = periods::ForRule(r, now, tz);
    const auto uit = usage.find(r.id);
    const Usage u = uit == usage.end() ? Usage::None("unmeasured") : uit->second;
    const int64_t used = u.quality == Quality::kNone ? 0 : u.total();
    int64_t extra = 0;
    for (const Grant& g : grants) {
      if (g.ruleId == r.id && g.kind == "extra" && g.until > now && g.createdAt >= w.start) {
        extra = Sat(extra, std::max<int64_t>(0, g.extraBytes));
      }
    }
    const int64_t eff = Sat(Scale(r.limitBytes, profile.scalePct), extra);
    std::optional<int64_t> release;
    for (const Grant& g : grants) {
      if (g.ruleId == r.id && g.kind.rfind("release", 0) == 0 && g.until > now &&
          now >= g.createdAt - kClockSlackMs) {
        if (!release || g.until > *release) release = g.until;
      }
    }
    const double pct = eff > 0 ? static_cast<double>(used) * 100.0 / static_cast<double>(eff) : 0.0;
    const int64_t elapsed = std::max(kMinElapsedMs, now - w.start);
    const double rate = static_cast<double>(used) / static_cast<double>(elapsed);
    const int64_t remaining = std::max<int64_t>(0, w.end - now);
    const double fc = static_cast<double>(used) + rate * static_cast<double>(remaining);
    const int64_t forecast = fc >= 9.2e18 ? kMax : static_cast<int64_t>(fc);
    std::optional<int64_t> depletion;
    if (rate > 0 && used < eff) {
      const double dt = static_cast<double>(eff - used) / rate;
      if (dt < 9.2e18) {
        const int64_t at = now + static_cast<int64_t>(dt);
        if (at < w.end) depletion = at;
      }
    }
    const Capability cap = capability ? capability(r.app) : Capability{false, "no-capability"};
    std::string note;
    bool blocking = false, candidate = false, noteSet = false;
    State state;
    if (!r.enabled) state = State::kDisabled;
    else if (r.period == Period::kCustom && now >= r.customTo) state = State::kExpired;
    else if (r.period == Period::kCustom && now < r.customFrom) state = State::kOk;
    else if (r.pausedUntil > now) state = State::kPaused;
    else if (u.quality == Quality::kNone) state = State::kUnmeasured;
    else if (release) state = State::kReleased;
    else if (used >= eff) {
      if (r.action == Action::kBlock) {
        note = BlockNote(r, u, cap, profile, current);
        noteSet = true;
        blocking = note.empty();
        candidate = note.empty() || note == "other-network" || note == "network-unknown";
      }
      state = blocking ? State::kBlocked : State::kOver;
    } else if (pct >= 90.0) state = State::kNear;
    else {
      int minT = 50;
      if (!r.thresholds.empty()) minT = *std::min_element(r.thresholds.begin(), r.thresholds.end());
      state = pct >= static_cast<double>(minT) ? State::kWarn : State::kOk;
    }
    if (r.action == Action::kBlock && !noteSet && !blocking) note = BlockNote(r, u, cap, profile, current);
    if (blocking) res.blockedApps.insert(r.app);
    if (candidate) res.blockScopes[r.app].insert(Scope{r.net, r.cost});

    if (state == State::kOk || state == State::kWarn || state == State::kNear || state == State::kOver ||
        state == State::kBlocked) {
      if (u.quality != Quality::kNone) {
        std::vector<int> crossed;
        for (int t : r.thresholds) {
          if (pct >= static_cast<double>(t)) crossed.push_back(t);
        }
        std::sort(crossed.begin(), crossed.end());
        std::vector<int> pending;
        for (int t : crossed) {
          const auto it = alertLog.find(r.id + "|" + std::to_string(t));
          const int64_t mark = it == alertLog.end() ? std::numeric_limits<int64_t>::min() : it->second;
          if (mark < w.start || mark >= w.end) pending.push_back(t);
        }
        if (!pending.empty()) {
          const int top = pending.back();
          for (int t : pending) res.marks[r.id + "|" + std::to_string(t)] = now;
          if (profile.earlyAlerts || top >= 100) {
            res.alerts.push_back(Alert{r.id, r.app, top, used, eff, blocking, u.quality == Quality::kLowerBound});
          }
        }
      }
    }
    Status s;
    s.ruleId = r.id;
    s.app = r.app;
    s.window = w;
    s.used = used;
    s.up = u.quality == Quality::kNone ? 0 : u.up;
    s.down = u.quality == Quality::kNone ? 0 : u.down;
    s.quality = u.quality;
    s.source = u.source;
    s.qualityReasons = u.reasons;
    s.effLimit = eff;
    s.extraBytes = extra;
    s.percent = pct;
    s.state = state;
    s.enforcementNote = note;
    s.releasedUntil = release;
    s.forecastEnd = forecast;
    s.depletionAt = depletion;
    s.blocking = blocking;
    if (state == State::kUnmeasured) s.unmeasuredReason = u.reasons.empty() ? "unmeasured" : u.reasons.front();
    s.blockCandidate = candidate && !blocking;
    res.statuses.push_back(s);
  }
  return res;
}

}  // namespace sdm
}  // namespace aethone
