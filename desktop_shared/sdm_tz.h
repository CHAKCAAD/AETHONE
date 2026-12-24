// sdm_tz.h — Smart Data Manager (Windows) S2: the system time zone as an
// sdm::Tz, built from what Windows itself reports
// (GetDynamicTimeZoneInformation + GetTimeZoneInformationForYear for each
// year asked), so periods follow the real zone, its DST rules and their
// per-year changes (dynamic DST; e.g. Tehran dropped DST in 2022).
// Pure; the shim that reads the OS lives in sdm_windows.cpp.
//
// A zone change (the user picks another zone, or Windows' automatic zone
// moves) only builds a new WinTz: windows are recomputed from the clock at
// every evaluation, so the period moves and no counter is reset.
#pragma once

#include <cstdint>
#include <map>
#include <string>

#include "sdm_model.h"

namespace aethone {
namespace sdm {

// SYSTEMTIME as TIME_ZONE_INFORMATION uses it
struct TzDate {
  int year = 0;  // 0 = recurring rule ("day" is the week 1..5, 5 = last)
  int month = 0;  // 0 = this zone has no DST
  int dayOfWeek = 0;  // 0 = Sunday
  int day = 0;
  int hour = 0, minute = 0, second = 0, millis = 0;
};

struct TzYear {
  int bias = 0;          // minutes; UTC = local + bias
  int standardBias = 0;  // added in standard time
  int daylightBias = 0;  // added in daylight time (usually -60)
  TzDate standardDate;   // switch to standard, in local DAYLIGHT time
  TzDate daylightDate;   // switch to daylight, in local STANDARD time
};

class WinTz : public Tz {
 public:
  WinTz() = default;
  WinTz(std::string keyName, TzYear fallback) : key_(std::move(keyName)), fallback_(fallback) {}
  // the rule Windows gave for one year (dynamic DST)
  void SetYear(int year, const TzYear& r) { years_[year] = r; }
  int64_t OffsetMs(int64_t utcMs) const override;
  const std::string& key() const { return key_; }
  // same zone and same rules: a re-read that changed nothing
  bool SameAs(const WinTz& o) const;

 private:
  const TzYear& RuleFor(int year) const;
  std::string key_;
  TzYear fallback_;
  std::map<int, TzYear> years_;
};

// utc ms of the moment a TzDate happens in [year], read in a local time
// whose bias (UTC = local + biasMin) is given; INT64_MIN when the rule is
// empty (no DST)
int64_t TzDateUtc(const TzDate& d, int year, int biasMin);

}  // namespace sdm
}  // namespace aethone
