// Host tests of the S3 configuration store (sdm_config.cpp): validation,
// one limit per scope, rescoping restarts counting, grants, history bound,
// round trip, unknown enums kept verbatim, corrupt / newer files set aside.
#include <cstdio>
#include <cstdlib>
#include <string>

#include "../sdm_config.h"
#include "../usage_store.h"

using namespace aethone::sdm;

namespace {
int g_fail = 0, g_pass = 0;
void Check(bool ok, const std::string& what) {
  if (ok) ++g_pass;
  else { ++g_fail; std::printf("FAIL %s\n", what.c_str()); }
}
#define CHECK(c) Check((c), #c)

const FixedTz kTz(3 * kHourMs + 30 * kMinuteMs);
const char* kTg = "c:\\program files\\telegram desktop\\telegram.exe";
const int64_t kNow = LocalToUtc(kTz, 2026, 12, 23, 12, 0);

Rule Mk(const std::string& id, Period p = Period::kDaily, Net n = Net::kAny) {
  Rule r;
  r.id = id;
  r.app = kTg;
  r.limitBytes = 100 * kMB;
  r.period = p;
  r.net = n;
  r.action = Action::kBlock;
  return r;
}

void TestRules() {
  ConfigStore c;
  CHECK(c.Upsert(Mk("a"), kNow).empty());
  CHECK(c.Find("a")->countFrom == kNow && !c.Find("a")->baseKnown);
  CHECK(c.Upsert(Mk("b"), kNow) == "duplicate-scope");
  CHECK(c.Upsert(Mk("b", Period::kMonthly), kNow).empty());
  CHECK(c.Upsert(Mk("c", Period::kDaily, Net::kWifi), kNow).empty());
  Rule bad = Mk("d", Period::kWeekly);
  bad.limitBytes = 0;
  CHECK(c.Upsert(bad, kNow) == "limit");
  Rule res = Mk("e", Period::kWeekly);
  res.app = kUnattributedApp;
  CHECK(c.Upsert(res, kNow) == "reserved-app");
  Rule tab = Mk("x\ty", Period::kWeekly);
  CHECK(c.Upsert(tab, kNow) == "id");
  CHECK(c.rules().size() == 3);
  CHECK(c.SetBase("a", 10, 20) && c.Find("a")->baseKnown);
  // a limit change keeps the counting start; a network change restarts it
  Rule a2 = Mk("a");
  a2.limitBytes = 200 * kMB;
  CHECK(c.Upsert(a2, kNow + kHourMs).empty());
  CHECK(c.Find("a")->countFrom == kNow && c.Find("a")->baseKnown && c.Find("a")->updatedAt == kNow + kHourMs);
  CHECK(c.Find("a")->createdAt == kNow);
  Rule a3 = Mk("a", Period::kDaily, Net::kEthernet);
  CHECK(c.Upsert(a3, kNow + 2 * kHourMs).empty());
  CHECK(c.Find("a")->countFrom == kNow + 2 * kHourMs && !c.Find("a")->baseKnown);
  c.MergeMarks({{"a|80", kNow}, {"b|80", kNow}});
  CHECK(c.Upsert(Mk("a", Period::kDaily, Net::kCellular), kNow + 3 * kHourMs).empty());
  CHECK(c.marks().count("a|80") == 0 && c.marks().count("b|80") == 1);
  CHECK(c.Delete("b") && !c.Delete("b") && c.marks().count("b|80") == 0);
  CHECK(c.SetEnabled("a", false, kNow) && !c.Find("a")->enabled);
  CHECK(c.Pause("a", kNow + kHourMs, kNow) && c.Find("a")->pausedUntil == kNow + kHourMs);
}

void TestGrants() {
  ConfigStore c;
  CHECK(c.Upsert(Mk("a"), kNow).empty());
  const int64_t g1 = c.AddGrant("a", "release-1h", 0, kNow, kTz);
  CHECK(g1 > 0 && c.grants()[0].until == kNow + kHourMs);
  const int64_t g2 = c.AddGrant("a", "extra", 50 * kMB, kNow, kTz);
  CHECK(g2 > g1 && c.grants()[1].until == periods::ForRule(*c.Find("a"), kNow, kTz).end);
  CHECK(c.AddGrant("a", "extra", 0, kNow, kTz) == 0);
  CHECK(c.AddGrant("a", "extra", kMaxExtraBytes + 1, kNow, kTz) == 0);
  CHECK(c.AddGrant("a", "release-forever", 0, kNow, kTz) == 0);
  CHECK(c.AddGrant("zz", "release-1h", 0, kNow, kTz) == 0);
  c.PruneGrants(kNow + 2 * kHourMs);
  CHECK(c.grants().size() == 1 && c.grants()[0].id == g2);
  CHECK(c.CancelGrant(g2) && c.grants().empty());
  CHECK(c.Delete("a"));
}

void TestHistory() {
  ConfigStore c;
  for (int i = 0; i < 600; ++i) c.AddEvent({kNow + i, "alert", "a", i % 2 ? kTg : "c:\\x\\y.exe", "80"});
  CHECK(c.History("", 1000).size() == kHistoryMax);
  auto h = c.History(kTg, 3);
  CHECK(h.size() == 3 && h[0].at == kNow + 599 && h[0].app == kTg);
}

void TestRoundTrip() {
  ConfigStore c;
  CHECK(c.Upsert(Mk("a"), kNow).empty());
  Rule w = Mk("w", Period::kBilling, Net::kWifi);
  w.cost = Cost::kMetered;
  w.startDay = 31;
  w.thresholds = {50, 80, 100};
  CHECK(c.Upsert(w, kNow).empty());
  c.AddGrant("a", "extra", kMB, kNow, kTz);
  c.MergeMarks({{"a|80", kNow}});
  Verdict v;
  v.ruleId = "a";
  v.app = kTg;
  v.windowStart = 1;
  v.windowEnd = 2;
  v.used = 3;
  v.limit = 2;
  v.quality = Quality::kLowerBound;
  c.SetVerdicts({v});
  c.SetExempt({"c:\\x\\y.exe", kUnmeasuredApp, "Not\\Normal"});
  EnforceSwitches s;
  s.enforce = true;
  s.holdVerifiedVerdicts = false;
  c.SetSwitches(s);
  c.AddEvent({kNow, "block-start", "a", kTg, "verified\texact"});
  const std::string text = c.Serialize();
  ConfigStore d;
  bool newer = true;
  CHECK(d.Deserialize(text, &newer) && !newer);
  CHECK(d.Serialize() == text);
  CHECK(d.rules().size() == 2 && d.Find("w")->startDay == 31 && d.Find("w")->cost == Cost::kMetered);
  CHECK(d.Find("w")->thresholds.size() == 3);
  CHECK(d.verdicts().size() == 1 && d.verdicts()[0].quality == Quality::kLowerBound);
  CHECK(d.exempt().size() == 1);
  CHECK(d.switches().enforce && !d.switches().holdVerifiedVerdicts && d.switches().lowerBoundMayBlock);
  CHECK(!d.switches().ipv6Owner && !d.switches().endOpenFlows);  // S3.5 switches default OFF
  {
    // S3.5: D5 / D6 round-trip; an S3 file (4-field S line) still loads
    // with both OFF
    ConfigStore x;
    EnforceSwitches t;
    t.ipv6Owner = true;
    t.endOpenFlows = true;
    x.SetSwitches(t);
    ConfigStore y;
    bool nw = true;
    CHECK(y.Deserialize(x.Serialize(), &nw) && y.switches().ipv6Owner && y.switches().endOpenFlows);
    std::string old = x.Serialize();
    const size_t sp = old.find("\nS\t") + 1;
    const size_t se = old.find('\n', sp);
    old.replace(sp, se - sp, "S\t1\t1\t1");
    const size_t end = old.rfind("END\t");
    old.resize(end);
    uint64_t h = 1469598103934665603ull;
    for (char ch : old) { h ^= static_cast<unsigned char>(ch); h *= 1099511628211ull; }
    char sum[40];
    std::snprintf(sum, sizeof(sum), "END\t%016llx\n", static_cast<unsigned long long>(h));
    old += sum;
    ConfigStore z;
    CHECK(z.Deserialize(old, &nw) && z.switches().enforce && !z.switches().ipv6Owner && !z.switches().endOpenFlows);
  }
  CHECK(d.History("", 10)[0].detail == "verified exact");
  CHECK(d.AddGrant("a", "release-15m", 0, kNow, kTz) == 2);  // ids continue
  // a flipped byte: refused
  std::string bad = text;
  bad[bad.size() / 2] ^= 1;
  ConfigStore e;
  CHECK(!e.Deserialize(bad, &newer));
  // newer schema
  std::string nv = text;
  nv.replace(nv.find("\t1\n"), 3, "\t9\n");
  CHECK(!e.Deserialize(nv, &newer) && newer);
}

std::string Resum(const std::string& body) {
  // recompute the END line for a hand-edited body
  uint64_t h = 1469598103934665603ull;
  for (char ch : body) {
    h ^= static_cast<unsigned char>(ch);
    h *= 1099511628211ull;
  }
  char sum[40];
  std::snprintf(sum, sizeof(sum), "END\t%016llx\n", static_cast<unsigned long long>(h));
  return body + sum;
}

void TestUnknownEnumKept() {
  ConfigStore c;
  CHECK(c.Upsert(Mk("a"), kNow).empty());
  std::string text = c.Serialize();
  std::string body = text.substr(0, text.rfind("END\t"));
  const size_t p = body.find("\tDAILY\tANY\t");
  body.replace(p, 11, "\tDAILY\tSATELLITE\t");
  ConfigStore d;
  bool newer = false;
  CHECK(d.Deserialize(Resum(body), &newer));
  CHECK(d.rules().empty() && d.unloadedCount() == 1);  // not widened to ANY
  CHECK(d.Serialize().find("SATELLITE") != std::string::npos);  // not lost
}

void TestLoadFiles() {
#ifdef _WIN32
  const char* tmp = std::getenv("TEMP");
  const std::string path = std::string(tmp ? tmp : ".") + "\\sdm_config_test.tsv";
#else
  const std::string path = "/tmp/sdm_config_test.tsv";
#endif
  std::remove(path.c_str());
  ConfigStore c;
  c.Load(path, kNow);
  CHECK(c.lostReason().empty() && c.rules().empty());
  CHECK(c.Upsert(Mk("a"), kNow).empty());
  std::string err;
  CHECK(c.SaveAtomic(path, &err));
  ConfigStore d;
  d.Load(path, kNow);
  CHECK(d.rules().size() == 1 && d.lostReason().empty());
  std::string err2;
  WriteFileAtomic(path, "garbage", &err2);
  ConfigStore e;
  e.Load(path, kNow);
  CHECK(e.rules().empty() && e.lostReason() == "corrupt");
  CHECK(FileExists(path + ".corrupt-" + std::to_string(kNow)));
  std::remove((path + ".corrupt-" + std::to_string(kNow)).c_str());
  std::remove(path.c_str());
}
}  // namespace

// S3.8: the enforcement scope round-trips, starts empty, drops reserved /
// non-normalized ids, and a file without "E" lines (S3.x) loads with an
// empty scope; D5 / D6 are refused by this build's approval gate
void TestScopeAndApproval() {
  ConfigStore c;
  CHECK(c.scope().empty());  // default: nobody may be blocked
  c.SetScope({kTg, kUnmeasuredApp, "Not\\Normal", ""});
  CHECK(c.scope().size() == 1 && c.scope().count(kTg));
  const std::string text = c.Serialize();
  CHECK(text.find("\nE\t") != std::string::npos);
  ConfigStore d;
  bool newer = true;
  CHECK(d.Deserialize(text, &newer) && d.scope().size() == 1 && d.scope().count(kTg));
  CHECK(d.Serialize() == text);
  ConfigStore e;  // an S3.6 file: no E lines
  CHECK(e.Deserialize(ConfigStore().Serialize(), &newer) && e.scope().empty());
  // the scope is independent of exemptions and rules
  c.SetExempt({kTg});
  CHECK(c.scope().count(kTg) && c.exempt().count(kTg) && c.rules().empty());
  EnforceSwitches w;
  CHECK(UnapprovedSwitch(w).empty());
  w.enforce = true;
  CHECK(UnapprovedSwitch(w).empty());
  w.ipv6Owner = true;
  CHECK(UnapprovedSwitch(w) == (kD5Approved ? "" : "d5-not-approved"));
  w.ipv6Owner = false;
  w.endOpenFlows = true;
  CHECK(UnapprovedSwitch(w) == (kD6Approved ? "" : "d6-not-approved"));
  w.ipv6Owner = true;
  const EnforceSwitches k = WithoutUnapproved(w);
  CHECK(k.enforce && k.ipv6Owner == kD5Approved && k.endOpenFlows == kD6Approved);
  CHECK(!kD5Approved && !kD6Approved);  // S3.8: neither is approved in this build
}

int main() {
  TestRules();
  TestGrants();
  TestHistory();
  TestRoundTrip();
  TestUnknownEnumKept();
  TestLoadFiles();
  TestScopeAndApproval();
  std::printf("sdm_config_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
