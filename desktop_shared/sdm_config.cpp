// sdm_config.cpp — see sdm_config.h.
#include "sdm_config.h"

#include <algorithm>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <sstream>

#include "usage_store.h"  // WriteFileAtomic / ReadWholeFile / FileExists

namespace aethone {
namespace sdm {

namespace {

const char* const kHead = "AETHONE-SDM-CONFIG\t";

uint64_t Fnv(const std::string& s) {
  uint64_t h = 1469598103934665603ull;
  for (char c : s) {
    h ^= static_cast<unsigned char>(c);
    h *= 1099511628211ull;
  }
  return h;
}
std::vector<std::string> Split(const std::string& line, char sep) {
  std::vector<std::string> out;
  size_t i = 0;
  for (;;) {
    const size_t j = line.find(sep, i);
    if (j == std::string::npos) { out.push_back(line.substr(i)); break; }
    out.push_back(line.substr(i, j - i));
    i = j + 1;
  }
  return out;
}
bool I64(const std::string& s, int64_t* out) {
  if (s.empty() || s.size() > 20) return false;
  char* end = nullptr;
  const long long v = std::strtoll(s.c_str(), &end, 10);
  if (end == nullptr || *end != '\0') return false;
  *out = static_cast<int64_t>(v);
  return true;
}
bool Int(const std::string& s, int* out) {
  int64_t v = 0;
  if (!I64(s, &v) || v < -1000000 || v > 1000000) return false;
  *out = static_cast<int>(v);
  return true;
}
// free text in a field: no tab / newline (replaced by a space)
std::string Clean(const std::string& s) {
  std::string o = s;
  for (char& c : o) {
    if (c == '\t' || c == '\n' || c == '\r') c = ' ';
  }
  return o;
}
bool SameScope(const Rule& a, const Rule& b) {
  return a.app == b.app && a.period == b.period && a.net == b.net && a.cost == b.cost;
}
std::string Thresholds(const std::vector<int>& t) {
  std::string s;
  for (size_t i = 0; i < t.size(); ++i) s += (i ? "," : "") + std::to_string(t[i]);
  return s;
}
bool ParseQuality(const std::string& s, Quality* q) {
  if (s == "exact") { *q = Quality::kExact; return true; }
  if (s == "at-least") { *q = Quality::kLowerBound; return true; }
  return false;  // a verdict is never "none"
}

std::string RuleLine(const Rule& r) {
  std::ostringstream o;
  o << "R\t" << r.id << "\t" << r.limitBytes << "\t" << ToString(r.period) << "\t" << ToString(r.net) << "\t"
    << ToString(r.cost) << "\t" << ToString(r.action) << "\t" << (r.enabled ? 1 : 0) << "\t" << r.startDay << "\t"
    << r.weekStart << "\t" << r.customFrom << "\t" << r.customTo << "\t" << Thresholds(r.thresholds) << "\t"
    << r.pausedUntil << "\t" << r.createdAt << "\t" << r.updatedAt << "\t" << r.countFrom << "\t" << r.baseUp << "\t"
    << r.baseDown << "\t" << (r.baseKnown ? 1 : 0) << "\t" << r.app;
  return o.str();
}
// 0 ok, 1 malformed (whole file refused), 2 unknown enum (kept verbatim)
int ParseRule(const std::vector<std::string>& f, Rule* r) {
  if (f.size() != 21) return 1;
  r->id = f[1];
  int64_t en = 0, bk = 0;
  if (!I64(f[2], &r->limitBytes) || !I64(f[7], &en) || !Int(f[8], &r->startDay) || !Int(f[9], &r->weekStart) ||
      !I64(f[10], &r->customFrom) || !I64(f[11], &r->customTo) || !I64(f[13], &r->pausedUntil) ||
      !I64(f[14], &r->createdAt) || !I64(f[15], &r->updatedAt) || !I64(f[16], &r->countFrom) ||
      !I64(f[17], &r->baseUp) || !I64(f[18], &r->baseDown) || !I64(f[19], &bk))
    return 1;
  r->enabled = en != 0;
  r->baseKnown = bk != 0;
  r->thresholds.clear();
  if (!f[12].empty()) {
    for (const auto& t : Split(f[12], ',')) {
      int v = 0;
      if (!Int(t, &v)) return 1;
      r->thresholds.push_back(v);
    }
  }
  r->app = f[20];
  if (!ParsePeriod(f[3], &r->period) || !ParseNet(f[4], &r->net) || !ParseCost(f[5], &r->cost) ||
      !ParseAction(f[6], &r->action))
    return 2;
  return 0;
}

}  // namespace

// ---- rules ---------------------------------------------------------------------
const Rule* ConfigStore::Find(const std::string& id) const {
  for (const Rule& r : rules_) {
    if (r.id == id) return &r;
  }
  return nullptr;
}

std::string ConfigStore::Upsert(Rule r, int64_t now) {
  if (r.id.find_first_of("\t\r\n|") != std::string::npos) return "id";
  if (!r.app.empty() && IsReservedApp(r.app)) return "reserved-app";
  const Rule* old = Find(r.id);
  for (const Rule& o : rules_) {
    if (o.id != r.id && SameScope(o, r)) return "duplicate-scope";
  }
  if (old == nullptr) {
    r.createdAt = now;
    r.countFrom = now;
    r.baseUp = r.baseDown = 0;
    r.baseKnown = false;
  } else {
    r.createdAt = old->createdAt;
    const bool rescoped = old->net != r.net || old->cost != r.cost || old->period != r.period || old->app != r.app ||
                          old->startDay != r.startDay || old->weekStart != r.weekStart ||
                          old->customFrom != r.customFrom || old->customTo != r.customTo;
    if (rescoped) {
      r.countFrom = now;
      r.baseUp = r.baseDown = 0;
      r.baseKnown = false;
    } else {
      r.countFrom = old->countFrom;
      r.baseUp = old->baseUp;
      r.baseDown = old->baseDown;
      r.baseKnown = old->baseKnown;
    }
  }
  r.updatedAt = now;
  const std::string p = r.Problem();
  if (!p.empty()) return p;
  if (old != nullptr) {
    for (Rule& o : rules_) {
      if (o.id == r.id) o = r;
    }
    // a changed rule restarts its marks (the verdict is dropped by the
    // planner on the version change)
    for (auto it = marks_.begin(); it != marks_.end();) {
      if (it->first.rfind(r.id + "|", 0) == 0) it = marks_.erase(it);
      else ++it;
    }
  } else {
    rules_.push_back(r);
  }
  return "";
}

bool ConfigStore::Delete(const std::string& id) {
  const size_t before = rules_.size();
  rules_.erase(std::remove_if(rules_.begin(), rules_.end(), [&](const Rule& r) { return r.id == id; }), rules_.end());
  if (rules_.size() == before) return false;
  grants_.erase(std::remove_if(grants_.begin(), grants_.end(), [&](const Grant& g) { return g.ruleId == id; }),
                grants_.end());
  verdicts_.erase(std::remove_if(verdicts_.begin(), verdicts_.end(), [&](const Verdict& v) { return v.ruleId == id; }),
                  verdicts_.end());
  for (auto it = marks_.begin(); it != marks_.end();) {
    if (it->first.rfind(id + "|", 0) == 0) it = marks_.erase(it);
    else ++it;
  }
  return true;
}

bool ConfigStore::SetEnabled(const std::string& id, bool on, int64_t now) {
  for (Rule& r : rules_) {
    if (r.id == id) {
      r.enabled = on;
      r.updatedAt = now;
      return true;
    }
  }
  return false;
}

bool ConfigStore::Pause(const std::string& id, int64_t until, int64_t now) {
  if (until < 0) return false;
  for (Rule& r : rules_) {
    if (r.id == id) {
      r.pausedUntil = until;
      (void)now;  // a pause is not a rule change: the verdict and marks stay
      return true;
    }
  }
  return false;
}

bool ConfigStore::SetBase(const std::string& id, int64_t up, int64_t down) {
  if (up < 0 || down < 0) return false;
  for (Rule& r : rules_) {
    if (r.id == id) {
      r.baseUp = up;
      r.baseDown = down;
      r.baseKnown = true;
      return true;
    }
  }
  return false;
}

// ---- grants --------------------------------------------------------------------
int64_t ConfigStore::AddGrant(const std::string& ruleId, const std::string& kind, int64_t extraBytes, int64_t now,
                              const Tz& tz) {
  const Rule* r = Find(ruleId);
  if (r == nullptr) return 0;
  Grant g;
  g.ruleId = ruleId;
  g.kind = kind;
  g.createdAt = now;
  if (kind == "extra") {
    if (extraBytes <= 0 || extraBytes > kMaxExtraBytes) return 0;
    g.extraBytes = extraBytes;
    g.until = periods::ForRule(*r, now, tz).end;
  } else {
    const auto until = ReleaseUntil(kind, *r, now, tz);
    if (!until || *until <= now) return 0;
    g.until = *until;
  }
  g.id = nextGrant_++;
  grants_.push_back(g);
  return g.id;
}

bool ConfigStore::CancelGrant(int64_t grantId) {
  const size_t before = grants_.size();
  grants_.erase(std::remove_if(grants_.begin(), grants_.end(), [&](const Grant& g) { return g.id == grantId; }),
                grants_.end());
  return grants_.size() != before;
}

void ConfigStore::PruneGrants(int64_t now) {
  grants_.erase(std::remove_if(grants_.begin(), grants_.end(), [&](const Grant& g) { return g.until <= now; }),
                grants_.end());
}

void ConfigStore::MergeMarks(const std::map<std::string, int64_t>& marks) {
  for (const auto& kv : marks) marks_[kv.first] = kv.second;
}

void ConfigStore::SetExempt(const std::set<std::string>& apps) {
  exempt_.clear();
  for (const auto& a : apps) {
    if (!a.empty() && !IsReservedApp(a) && NormalizeAppId(a) == a) exempt_.insert(a);
  }
}

void ConfigStore::SetScope(const std::set<std::string>& apps) {
  scope_.clear();
  for (const auto& a : apps) {
    if (!a.empty() && !IsReservedApp(a) && NormalizeAppId(a) == a) scope_.insert(a);
  }
}

std::string UnapprovedSwitch(const EnforceSwitches& want) {
  if (want.ipv6Owner && !kD5Approved) return "d5-not-approved";
  if (want.endOpenFlows && !kD6Approved) return "d6-not-approved";
  return "";
}

EnforceSwitches WithoutUnapproved(EnforceSwitches s) {
  if constexpr (!kD5Approved) s.ipv6Owner = false;  // constexpr: no MSVC C4127
  if constexpr (!kD6Approved) s.endOpenFlows = false;
  return s;
}

// ---- history -------------------------------------------------------------------
void ConfigStore::AddEvent(const HistoryEvent& e) {
  history_.push_back(e);
  if (history_.size() > kHistoryMax) history_.erase(history_.begin(), history_.begin() + static_cast<std::ptrdiff_t>(history_.size() - kHistoryMax));
}

std::vector<HistoryEvent> ConfigStore::History(const std::string& app, size_t limit) const {
  std::vector<HistoryEvent> out;
  for (auto it = history_.rbegin(); it != history_.rend() && out.size() < limit; ++it) {
    if (app.empty() || it->app == app) out.push_back(*it);
  }
  return out;
}

// ---- persistence ---------------------------------------------------------------
std::string ConfigStore::Serialize() const {
  std::ostringstream o;
  o << kHead << kConfigVersion << "\n";
  o << "S\t" << (switches_.enforce ? 1 : 0) << "\t" << (switches_.lowerBoundMayBlock ? 1 : 0) << "\t"
    << (switches_.holdVerifiedVerdicts ? 1 : 0) << "\t" << (switches_.ipv6Owner ? 1 : 0) << "\t"
    << (switches_.endOpenFlows ? 1 : 0) << "\n";
  o << "P\t" << profile_.scalePct << "\t" << (profile_.enforce ? 1 : 0) << "\t" << (profile_.earlyAlerts ? 1 : 0) << "\t"
    << Clean(profile_.id) << "\n";
  o << "N\t" << nextGrant_ << "\n";
  for (const Rule& r : rules_) o << RuleLine(r) << "\n";
  for (const auto& l : unknownLines_) o << l << "\n";
  for (const Grant& g : grants_) {
    o << "G\t" << g.id << "\t" << g.kind << "\t" << g.until << "\t" << g.extraBytes << "\t" << g.createdAt << "\t"
      << g.ruleId << "\n";
  }
  for (const auto& kv : marks_) o << "M\t" << kv.second << "\t" << kv.first << "\n";
  for (const Verdict& v : verdicts_) {
    o << "V\t" << v.ruleId << "\t" << v.windowStart << "\t" << v.windowEnd << "\t" << v.used << "\t" << v.limit << "\t"
      << ToString(v.quality) << "\t" << v.ruleUpdatedAt << "\t" << v.verifiedAt << "\t" << ToString(v.net) << "\t"
      << ToString(v.cost) << "\t" << v.app << "\n";
  }
  for (const auto& a : exempt_) o << "X\t" << a << "\n";
  for (const auto& a : scope_) o << "E\t" << a << "\n";
  for (const auto& h : history_) {
    o << "H\t" << h.at << "\t" << Clean(h.kind) << "\t" << Clean(h.ruleId) << "\t" << Clean(h.detail) << "\t"
      << Clean(h.app) << "\n";
  }
  const std::string body = o.str();
  char sum[40];
  std::snprintf(sum, sizeof(sum), "END\t%016llx\n", static_cast<unsigned long long>(Fnv(body)));
  return body + sum;
}

bool ConfigStore::Deserialize(const std::string& text, bool* newer) {
  *newer = false;
  const std::string head = kHead;
  if (text.rfind(head, 0) != 0) return false;
  const size_t nl = text.find('\n');
  if (nl == std::string::npos) return false;
  int64_t ver = 0;
  if (!I64(text.substr(head.size(), nl - head.size()), &ver)) return false;
  if (ver > kConfigVersion) { *newer = true; return false; }
  if (ver < 1) return false;
  const size_t endPos = text.rfind("END\t");
  if (endPos == std::string::npos || endPos == 0 || text[endPos - 1] != '\n') return false;
  const std::string body = text.substr(0, endPos);
  std::string sumLine = text.substr(endPos + 4);
  while (!sumLine.empty() && (sumLine.back() == '\n' || sumLine.back() == '\r')) sumLine.pop_back();
  char want[20];
  std::snprintf(want, sizeof(want), "%016llx", static_cast<unsigned long long>(Fnv(body)));
  if (sumLine != want) return false;

  ConfigStore n;
  std::istringstream in(body.substr(nl + 1));
  std::string line;
  while (std::getline(in, line)) {
    if (line.empty()) continue;
    const auto f = Split(line, '\t');
    const std::string& t = f[0];
    if (t == "S" && (f.size() == 4 || f.size() == 6)) {
      // 4 fields: an S3 file (D5 / D6 absent = off)
      n.switches_.enforce = f[1] == "1";
      n.switches_.lowerBoundMayBlock = f[2] == "1";
      n.switches_.holdVerifiedVerdicts = f[3] == "1";
      n.switches_.ipv6Owner = f.size() == 6 && f[4] == "1";
      n.switches_.endOpenFlows = f.size() == 6 && f[5] == "1";
    } else if (t == "P" && f.size() == 5) {
      if (!Int(f[1], &n.profile_.scalePct)) return false;
      n.profile_.enforce = f[2] == "1";
      n.profile_.earlyAlerts = f[3] == "1";
      n.profile_.id = f[4];
    } else if (t == "N" && f.size() == 2) {
      if (!I64(f[1], &n.nextGrant_) || n.nextGrant_ < 1) return false;
    } else if (t == "R") {
      Rule r;
      const int pr = ParseRule(f, &r);
      if (pr == 1) return false;
      if (pr == 2 || !r.Problem().empty()) n.unknownLines_.push_back(line);  // kept, not loaded
      else n.rules_.push_back(r);
    } else if (t == "G" && f.size() == 7) {
      Grant g;
      if (!I64(f[1], &g.id) || !I64(f[3], &g.until) || !I64(f[4], &g.extraBytes) || !I64(f[5], &g.createdAt))
        return false;
      g.kind = f[2];
      g.ruleId = f[6];
      n.grants_.push_back(g);
    } else if (t == "M" && f.size() == 3) {
      int64_t at = 0;
      if (!I64(f[1], &at)) return false;
      n.marks_[f[2]] = at;
    } else if (t == "V" && f.size() == 12) {
      Verdict v;
      v.ruleId = f[1];
      if (!I64(f[2], &v.windowStart) || !I64(f[3], &v.windowEnd) || !I64(f[4], &v.used) || !I64(f[5], &v.limit) ||
          !I64(f[7], &v.ruleUpdatedAt) || !I64(f[8], &v.verifiedAt))
        return false;
      // a verdict this build cannot read is dropped (it can only un-block)
      if (!ParseQuality(f[6], &v.quality) || !ParseNet(f[9], &v.net) || !ParseCost(f[10], &v.cost)) continue;
      v.app = f[11];
      n.verdicts_.push_back(v);
    } else if (t == "X" && f.size() == 2) {
      if (!f[1].empty() && !IsReservedApp(f[1]) && NormalizeAppId(f[1]) == f[1]) n.exempt_.insert(f[1]);
    } else if (t == "E" && f.size() == 2) {
      // S3.8: an older S3.x build ignores this line type (it has no scope)
      if (!f[1].empty() && !IsReservedApp(f[1]) && NormalizeAppId(f[1]) == f[1]) n.scope_.insert(f[1]);
    } else if (t == "H" && f.size() == 6) {
      HistoryEvent h;
      if (!I64(f[1], &h.at)) return false;
      h.kind = f[2];
      h.ruleId = f[3];
      h.detail = f[4];
      h.app = f[5];
      n.history_.push_back(h);
    }
    // an unknown line type from a newer minor build is ignored
  }
  // grants / verdicts of rules that are not loaded stay (they belong to a
  // kept line); ids stay unique
  for (const Grant& g : n.grants_) n.nextGrant_ = std::max(n.nextGrant_, g.id + 1);
  if (n.history_.size() > kHistoryMax)
    n.history_.erase(n.history_.begin(), n.history_.begin() + static_cast<std::ptrdiff_t>(n.history_.size() - kHistoryMax));
  *this = n;
  return true;
}

bool ConfigStore::SaveAtomic(const std::string& path, std::string* err) const {
  return WriteFileAtomic(path, Serialize(), err);
}

void ConfigStore::Load(const std::string& path, int64_t now) {
  *this = ConfigStore();
  std::string text;
  if (!FileExists(path)) return;  // first run: empty, nothing lost
  if (!ReadWholeFile(path, &text)) {
    lostReason_ = "unreadable";
    return;
  }
  bool newer = false;
  if (Deserialize(text, &newer)) return;
  const std::string aside = path + (newer ? ".newer-" : ".corrupt-") + std::to_string(now);
  std::string err;
  // set aside, never deleted: the user's limits can be recovered by hand
  WriteFileAtomic(aside, text, &err);
  *this = ConfigStore();
  lostReason_ = newer ? "newer-version" : "corrupt";
}

}  // namespace sdm
}  // namespace aethone
