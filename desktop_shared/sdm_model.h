// sdm_model.h — Smart Data Manager (Windows) stage S1: the pure quota model.
//
// A C++17 port of the Android pure layer (android/.../datamanager/
// QuotaModel.kt + QuotaEvaluator.kt, docs/data-manager.md) with the Windows
// decisions of docs/windows-data-manager.md:
//   * networks: ANY / WIFI / ETHERNET / CELLULAR, and METERED as an
//     independent cost attribute (ANY / METERED / UNMETERED) that combines
//     with any network kind;
//   * an unknown enum value is REFUSED (the rule is not loaded), never
//     widened to ANY;
//   * usage carries its quality: exact, at-least (lower bound: ETW loss,
//     coverage gaps while AETHONE was closed, fallback ledger, unknown
//     network), or unmeasured. Nothing unmeasured alerts or blocks; a lower
//     bound can only make a block LATE, never early;
//   * no app is ever "unknown": a rule must name a real app id, and the
//     reserved "~..." ids (unattributed / unmeasured traffic) never match.
//
// No I/O, no OS calls, no clock reads: every input is a parameter, so all of
// it is host-tested (desktop_shared/tests/sdm_model_test.cpp, ASan/UBSan).
// Enforcement, ETW integration and UI are later stages (S2..S4).
#pragma once

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace aethone {
namespace sdm {

// ---- byte basis (the same as Android / Traffic Analytics) ----------------
constexpr int64_t kKB = 1024;
constexpr int64_t kMB = 1048576;
constexpr int64_t kGB = 1073741824;
constexpr int64_t kMinuteMs = 60000;
constexpr int64_t kHourMs = 3600000;
constexpr int64_t kDayMs = 86400000;

// Exact bytes of a user value in B / KB / MB / GB (taken as thousandths, no
// float drift). Negative, NaN, overflow or an unknown unit -> -1.
int64_t BytesOf(double value, const std::string& unit);

// ---- enums (string forms are the JSON contract) ---------------------------
enum class Period { kDaily, kWeekly, kMonthly, kBilling, kCustom };
enum class Net { kAny, kWifi, kEthernet, kCellular };
enum class Cost { kAny, kMetered, kUnmetered };
enum class Action { kNotify, kBlock, kGuide };

const char* ToString(Period p);
const char* ToString(Net n);
const char* ToString(Cost c);
const char* ToString(Action a);
// false for anything this build does not know (never a silent default)
bool ParsePeriod(const std::string& s, Period* out);
bool ParseNet(const std::string& s, Net* out);
bool ParseCost(const std::string& s, Cost* out);
bool ParseAction(const std::string& s, Action* out);

// ---- app identity ----------------------------------------------------------
// Reserved ids that hold traffic no app may be charged with.
extern const char* const kUnattributedApp;  // "~unattributed"
extern const char* const kUnmeasuredApp;    // "~unmeasured"
bool IsReservedApp(const std::string& app);
// A stable per-app key from an executable path: lower-case, '\\' separators,
// and version folders collapsed ("\app-1.2.3\" -> "\app-*\",
// "\1.2.3.4\" -> "\*\") so an update does not restart the quota. "" for
// an empty / relative / reserved input (never "some app").
std::string NormalizeAppId(const std::string& exePath);

// ---- time zones (no OS: the product passes the Windows zone in S2) --------
class Tz {
 public:
  virtual ~Tz() = default;
  // local = utc + OffsetMs(utc)
  virtual int64_t OffsetMs(int64_t utcMs) const = 0;
};
class FixedTz : public Tz {
 public:
  explicit FixedTz(int64_t offsetMs) : off_(offsetMs) {}
  int64_t OffsetMs(int64_t) const override { return off_; }

 private:
  int64_t off_;
};
// A yearly DST rule: std offset all year, std+dst between two transitions
// given as (month 1..12, week 1..4 or 5 = last, weekday 0=Sun..6, local
// minute of day in the time that is in force before the switch).
class DstRuleTz : public Tz {
 public:
  struct Edge {
    int month, week, weekday, minute;
  };
  DstRuleTz(int64_t stdOffsetMs, int64_t dstDeltaMs, Edge start, Edge end)
      : std_(stdOffsetMs), dst_(dstDeltaMs), start_(start), end_(end) {}
  int64_t OffsetMs(int64_t utcMs) const override;
  static DstRuleTz UsEastern();   // America/New_York (2007+)
  static DstRuleTz CentralEurope();  // Europe/Berlin

 private:
  int64_t EdgeUtc(int year, const Edge& e, int64_t offsetBefore) const;
  int64_t std_, dst_;
  Edge start_, end_;
};

// civil helpers (proleptic Gregorian, UTC)
int64_t DaysFromCivil(int y, int m, int d);
void CivilFromDays(int64_t z, int* y, int* m, int* d);
int DaysInMonth(int y, int m);
// utc ms of a local wall-clock time (a time inside a DST gap moves forward)
int64_t LocalToUtc(const Tz& tz, int y, int m, int d, int hour, int minute);

// ---- windows --------------------------------------------------------------
struct Window {
  int64_t start = 0, end = 0;  // [start, end) epoch ms
  int64_t length() const { return end - start; }
  bool contains(int64_t t) const { return t >= start && t < end; }
  bool operator==(const Window& o) const { return start == o.start && end == o.end; }
};

// ---- rules ----------------------------------------------------------------
struct Rule {
  std::string id;
  std::string app;  // NormalizeAppId form
  int64_t limitBytes = 0;
  Period period = Period::kDaily;
  Net net = Net::kAny;
  Cost cost = Cost::kAny;
  Action action = Action::kNotify;
  bool enabled = true;
  int startDay = 1;   // 1..31 for BILLING (missing day = month's last day)
  int weekStart = 7;  // 1 = Sunday .. 7 = Saturday (java.util.Calendar)
  int64_t customFrom = 0, customTo = 0;
  std::vector<int> thresholds{80, 100};  // the Windows default (owner round)
  int64_t pausedUntil = 0;
  int64_t createdAt = 0, updatedAt = 0;
  // counting starts here (creation, or the last change of network / cost /
  // period); 0 = the window start. baseUp/baseDown: what the 15-minute
  // bucket of countFrom already held at countFrom (subtracted once).
  int64_t countFrom = 0, baseUp = 0, baseDown = 0;
  // baseUp/baseDown were really recorded at countFrom; without it the
  // first (partial) bucket is left out and the figure is «at least»
  bool baseKnown = false;

  // why the rule is invalid, "" when valid; the store refuses invalid rules
  std::string Problem() const;
  // the counted part of a window
  Window Counted(const Window& w) const;
};

namespace periods {
Window ForRule(const Rule& r, int64_t now, const Tz& tz);
Window Previous(const Rule& r, const Window& w, const Tz& tz);
Window Day(int64_t now, const Tz& tz);
Window Week(int64_t now, int weekStart, const Tz& tz);
Window Cycle(int64_t now, int startDay, const Tz& tz);
}  // namespace periods

// ---- the network a flow / a moment is on ----------------------------------
struct NetState {
  bool known = false;      // false: between networks / not readable
  Net kind = Net::kAny;    // WIFI / ETHERNET / CELLULAR when known
  bool costKnown = false;  // Windows connection cost was readable
  bool metered = false;
};
enum class Match { kYes, kNo, kUnknown };
// rule (net, cost) against a network; unknown parts answer kUnknown unless
// the rule does not care about them
Match NetMatches(Net net, Cost cost, const NetState& s);

// ---- measured usage -------------------------------------------------------
enum class Quality {
  kExact,       // every byte of the counted window seen by a complete source
  kLowerBound,  // the real usage is AT LEAST this (shown «at least»)
  kNone,        // nothing measured: never alerts, never blocks
};
const char* ToString(Quality q);

struct Usage {
  int64_t up = 0, down = 0;
  Quality quality = Quality::kNone;
  std::string source;  // etw | ledger | mixed | none
  // why it is a lower bound / unmeasured: etw-loss, coverage-gap,
  // ledger-fallback, network-unknown, cost-unknown, partial-bucket,
  // store-degraded, no-coverage, ...
  std::vector<std::string> reasons;
  int64_t coveredMs = 0, windowMs = 0;
  int64_t total() const { return up + down; }
  static Usage None(const std::string& reason);
};

// ---- what AETHONE can enforce for one app now ------------------------------
struct Capability {
  bool blockable = false;
  // vpn-off, proxy-bypass, unrouted-session, own-app, critical-app,
  // reserved-app, exempt, store-degraded, ...
  std::string reason;
};

struct Grant {
  int64_t id = 0;
  std::string ruleId;
  std::string kind;  // release-15m | release-1h | release-day | release-reset | extra
  int64_t until = 0;
  int64_t extraBytes = 0;
  int64_t createdAt = 0;
};

struct Profile {
  std::string id = "balanced";
  int scalePct = 100;
  bool enforce = true;
  bool earlyAlerts = true;
};

enum class State { kDisabled, kPaused, kExpired, kUnmeasured, kOk, kWarn, kNear, kOver, kReleased, kBlocked };
const char* ToString(State s);

struct Status {
  std::string ruleId, app;
  Window window;
  int64_t used = 0, up = 0, down = 0;
  Quality quality = Quality::kNone;
  std::string source;
  std::vector<std::string> qualityReasons;
  int64_t effLimit = 0, extraBytes = 0;
  double percent = 0;
  State state = State::kOk;
  std::string enforcementNote;  // why a BLOCK rule cannot block here ("" = it can / n.a.)
  std::optional<int64_t> releasedUntil;
  int64_t forecastEnd = 0;
  std::optional<int64_t> depletionAt;
  bool blocking = false;
  std::string unmeasuredReason;
  bool blockCandidate = false;  // over + blockable, waiting for its network
};

struct Alert {
  std::string ruleId, app;
  int threshold = 0;
  int64_t used = 0, limit = 0;
  bool blocked = false;
  bool atLeast = false;  // the figure is a lower bound
};

struct Scope {
  Net net;
  Cost cost;
  bool operator<(const Scope& o) const {
    return std::make_pair(static_cast<int>(net), static_cast<int>(cost)) <
           std::make_pair(static_cast<int>(o.net), static_cast<int>(o.cost));
  }
};

struct Result {
  std::vector<Status> statuses;
  std::vector<Alert> alerts;
  std::map<std::string, int64_t> marks;  // "ruleId|threshold" -> fired at
  std::set<std::string> blockedApps;
  std::map<std::string, std::set<Scope>> blockScopes;
};

constexpr int64_t kClockSlackMs = 5 * kMinuteMs;

// One evaluation pass (the QuotaEvaluator.evaluate twin). usage is keyed by
// rule id; a missing entry is unmeasured.
Result Evaluate(const std::vector<Rule>& rules, const std::map<std::string, Usage>& usage,
                const std::vector<Grant>& grants, const std::map<std::string, int64_t>& alertLog,
                const std::function<Capability(const std::string&)>& capability, const Profile& profile,
                const NetState& current, int64_t now, const Tz& tz);

int64_t Scale(int64_t limit, int pct);
// end of a release kind; nullopt for an unknown kind
std::optional<int64_t> ReleaseUntil(const std::string& kind, const Rule& rule, int64_t now, const Tz& tz);

}  // namespace sdm
}  // namespace aethone
