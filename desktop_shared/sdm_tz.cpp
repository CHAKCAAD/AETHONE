// sdm_tz.cpp — see sdm_tz.h.
#include "sdm_tz.h"

#include <iterator>
#include <limits>

namespace aethone {
namespace sdm {

namespace {
int64_t FloorDiv(int64_t a, int64_t b) {
  int64_t q = a / b;
  if ((a % b != 0) && ((a < 0) != (b < 0))) --q;
  return q;
}
bool SameDate(const TzDate& a, const TzDate& b) {
  return a.year == b.year && a.month == b.month && a.dayOfWeek == b.dayOfWeek && a.day == b.day &&
         a.hour == b.hour && a.minute == b.minute && a.second == b.second && a.millis == b.millis;
}
bool SameYear(const TzYear& a, const TzYear& b) {
  return a.bias == b.bias && a.standardBias == b.standardBias && a.daylightBias == b.daylightBias &&
         SameDate(a.standardDate, b.standardDate) && SameDate(a.daylightDate, b.daylightDate);
}
}  // namespace

int64_t TzDateUtc(const TzDate& d, int year, int biasMin) {
  if (d.month < 1 || d.month > 12) return std::numeric_limits<int64_t>::min();
  int day;
  if (d.year != 0) {
    if (d.year != year) return std::numeric_limits<int64_t>::min();
    day = d.day;
  } else {
    const int64_t first = DaysFromCivil(year, d.month, 1);
    const int dowFirst = static_cast<int>(((first + 4) % 7 + 7) % 7);
    const int firstMatch = 1 + (d.dayOfWeek - dowFirst + 7) % 7;
    const int week = d.day < 1 ? 1 : d.day > 5 ? 5 : d.day;
    day = firstMatch + 7 * (week - 1);
    while (day > DaysInMonth(year, d.month)) day -= 7;
  }
  const int64_t local = DaysFromCivil(year, d.month, day) * kDayMs + static_cast<int64_t>(d.hour) * kHourMs +
                        static_cast<int64_t>(d.minute) * kMinuteMs + static_cast<int64_t>(d.second) * 1000 + d.millis;
  return local + static_cast<int64_t>(biasMin) * kMinuteMs;
}

const TzYear& WinTz::RuleFor(int year) const {
  const auto it = years_.find(year);
  if (it != years_.end()) return it->second;
  // a year Windows was not asked about: the nearest known one (dynamic DST
  // tables repeat their last entry for later years), else the current rule
  if (!years_.empty()) {
    const auto up = years_.lower_bound(year);
    if (up == years_.end()) return std::prev(up)->second;
    if (up == years_.begin()) return up->second;
  }
  return fallback_;
}

int64_t WinTz::OffsetMs(int64_t utcMs) const {
  // the year: read the UTC instant with the standard offset of a nearby rule
  int y, m, d;
  CivilFromDays(FloorDiv(utcMs, kDayMs), &y, &m, &d);
  const TzYear* r = &RuleFor(y);
  CivilFromDays(FloorDiv(utcMs - static_cast<int64_t>(r->bias) * kMinuteMs, kDayMs), &y, &m, &d);
  r = &RuleFor(y);
  const int stdBias = r->bias + r->standardBias;
  const int dstBias = r->bias + r->daylightBias;
  const bool hasDst = r->standardDate.month != 0 && r->daylightDate.month != 0;
  bool dst = false;
  if (hasDst) {
    const int64_t s = TzDateUtc(r->daylightDate, y, stdBias);  // into DST, read in standard time
    const int64_t e = TzDateUtc(r->standardDate, y, dstBias);  // out of DST, read in daylight time
    if (s != std::numeric_limits<int64_t>::min() && e != std::numeric_limits<int64_t>::min()) {
      dst = s < e ? (utcMs >= s && utcMs < e) : (utcMs >= s || utcMs < e);  // southern hemisphere
    }
  }
  return -static_cast<int64_t>(dst ? dstBias : stdBias) * kMinuteMs;
}

bool WinTz::SameAs(const WinTz& o) const {
  if (key_ != o.key_ || !SameYear(fallback_, o.fallback_) || years_.size() != o.years_.size()) return false;
  for (const auto& kv : years_) {
    const auto it = o.years_.find(kv.first);
    if (it == o.years_.end() || !SameYear(kv.second, it->second)) return false;
  }
  return true;
}

}  // namespace sdm
}  // namespace aethone
