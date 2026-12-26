// sdm_config.h — Smart Data Manager (Windows) stage S3: the user's quota
// configuration and its history, persisted.
//
// Holds what the user decided (rules, grants, exemptions, the profile, the
// enforcement switches) and what the planner must remember across restarts
// (threshold marks, verified verdicts) plus a bounded event history. Usage
// itself stays in usage_store (sdm_usage.tsv); this is sdm_config.tsv.
//
//   * a rule is validated (Rule::Problem) before it is stored; two rules for
//     the same app × period × network × cost are refused (one limit each);
//   * a change of network / cost / period restarts counting (countFrom =
//     now, base unknown until the caller supplies the bucket base) — the old
//     window's bytes never count against the new scope;
//   * a rule line this build cannot read (an enum from a newer build) is NOT
//     dropped: it is kept verbatim and written back, and reported as
//     "unloaded" — never widened to ANY, never silently lost;
//   * the file is versioned with a checksum line and replaced atomically
//     (usage_store's WriteFileAtomic). A corrupt file is set aside and the
//     store starts EMPTY with lostReason set: no rule = nothing blocks (the
//     UI must say the configuration was lost; nothing is guessed back).
//
// Privacy: app ids, limits and times only. Host-tested in
// tests/sdm_config_test.cpp.
#pragma once

#include <cstdint>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "sdm_model.h"
#include "sdm_policy.h"

namespace aethone {
namespace sdm {

constexpr int kConfigVersion = 1;
constexpr size_t kHistoryMax = 500;
constexpr int64_t kMaxExtraBytes = 1024 * kGB;

struct HistoryEvent {
  int64_t at = 0;
  std::string kind;  // block-start | block-end | alert | unenforced | verdict-held | grant | rule-...
  std::string ruleId, app, detail;
};

struct EnforceSwitches {
  bool enforce = false;              // D1
  bool lowerBoundMayBlock = true;    // D3
  bool holdVerifiedVerdicts = true;  // D2
  // S3.5 — each OFF by default, each a separate owner decision:
  // D5: refuse IPv6 TUN flows per app (IPv6 owner tables; needs a real
  //     Windows confirmation of the owner match before it is trusted)
  bool ipv6Owner = false;
  // D6: when an app becomes blocked, end its OPEN TUN flows
  //     (zeptun_revalidate_flows; owner-certain flows only)
  bool endOpenFlows = false;
};

// S3.8 — D5 and D6 are NOT approved for use (owner decision; no real
// Windows / dual-stack validation exists). The code paths stay (tested,
// default off), but the product surface refuses to switch them on and a
// configuration that has them on is switched off at start. Flip only with
// an owner decision AND the field evidence docs/windows-sdm-s38.md names.
constexpr bool kD5Approved = false;  // ipv6Owner
constexpr bool kD6Approved = false;  // endOpenFlows
// "" when `want` may be applied, else d5-not-approved | d6-not-approved
std::string UnapprovedSwitch(const EnforceSwitches& want);
// `s` with every unapproved switch off
EnforceSwitches WithoutUnapproved(EnforceSwitches s);

class ConfigStore {
 public:
  // ---- rules ----
  // stores r (new or replacing the same id); "" on success, else the reason
  // (the rule's Problem(), "duplicate-scope", "reserved-app")
  std::string Upsert(Rule r, int64_t now);
  bool Delete(const std::string& id);
  bool SetEnabled(const std::string& id, bool on, int64_t now);
  bool Pause(const std::string& id, int64_t until, int64_t now);
  // fills the countFrom base the caller read from the usage store
  bool SetBase(const std::string& id, int64_t up, int64_t down);
  const std::vector<Rule>& rules() const { return rules_; }
  const Rule* Find(const std::string& id) const;
  size_t unloadedCount() const { return unknownLines_.size(); }

  // ---- grants ----
  // kind: release-15m | release-1h | release-day | release-reset | extra
  // (extra lasts to the end of the rule's current window); 0 = refused
  int64_t AddGrant(const std::string& ruleId, const std::string& kind, int64_t extraBytes, int64_t now, const Tz& tz);
  bool CancelGrant(int64_t grantId);
  void PruneGrants(int64_t now);
  const std::vector<Grant>& grants() const { return grants_; }

  // ---- planner memory ----
  void MergeMarks(const std::map<std::string, int64_t>& marks);
  const std::map<std::string, int64_t>& marks() const { return marks_; }
  void SetVerdicts(const std::vector<Verdict>& v) { verdicts_ = v; }
  const std::vector<Verdict>& verdicts() const { return verdicts_; }

  // ---- user settings ----
  void SetExempt(const std::set<std::string>& apps);
  const std::set<std::string>& exempt() const { return exempt_; }
  // S3.8 selective enforcement: the apps the user explicitly allowed AETHONE
  // to block (sdm_policy PlanInput::enforceScope). Empty by default; only
  // ever filled by the user's own choice (never from installed / detected
  // apps); reserved / non-normalized ids are dropped. Persisted as "E" lines.
  void SetScope(const std::set<std::string>& apps);
  const std::set<std::string>& scope() const { return scope_; }
  void SetProfile(const Profile& p) { profile_ = p; }
  const Profile& profile() const { return profile_; }
  void SetSwitches(const EnforceSwitches& s) { switches_ = s; }
  const EnforceSwitches& switches() const { return switches_; }

  // ---- history ----
  void AddEvent(const HistoryEvent& e);
  // newest first; app "" = all
  std::vector<HistoryEvent> History(const std::string& app, size_t limit) const;

  // ---- persistence ----
  std::string Serialize() const;
  bool Deserialize(const std::string& text, bool* newer);
  bool SaveAtomic(const std::string& path, std::string* err) const;
  // false never: a bad file is set aside and the store starts empty
  void Load(const std::string& path, int64_t now);
  const std::string& lostReason() const { return lostReason_; }

 private:
  std::vector<Rule> rules_;
  std::vector<std::string> unknownLines_;
  std::vector<Grant> grants_;
  int64_t nextGrant_ = 1;
  std::map<std::string, int64_t> marks_;
  std::vector<Verdict> verdicts_;
  std::set<std::string> exempt_;
  std::set<std::string> scope_;
  Profile profile_;
  EnforceSwitches switches_;
  std::vector<HistoryEvent> history_;  // oldest first
  std::string lostReason_;
};

}  // namespace sdm
}  // namespace aethone
