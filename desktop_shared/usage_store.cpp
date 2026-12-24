// usage_store.cpp — see usage_store.h. Portable C++17 (+ a Win32 rename).
#include "usage_store.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <set>
#include <sstream>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <io.h>
#else
#include <unistd.h>
#endif

namespace aethone {
namespace sdm {

namespace {
// paths are UTF-8; on Windows they go through the wide API so a user folder
// with non-ASCII letters works
#ifdef _WIN32
std::wstring W(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0], n);
  return w;
}
FILE* OpenU8(const std::string& p, const char* mode) { return _wfopen(W(p).c_str(), mode[0] == 'r' ? L"rb" : L"wb"); }
int RemoveU8(const std::string& p) { return _wremove(W(p).c_str()); }
int RenameU8(const std::string& a, const std::string& b) { return MoveFileExW(W(a).c_str(), W(b).c_str(), MOVEFILE_REPLACE_EXISTING) ? 0 : -1; }
#else
FILE* OpenU8(const std::string& p, const char* mode) { return std::fopen(p.c_str(), mode); }
int RemoveU8(const std::string& p) { return std::remove(p.c_str()); }
int RenameU8(const std::string& a, const std::string& b) { return std::rename(a.c_str(), b.c_str()); }
#endif
int64_t FloorBucket(int64_t t) {
  int64_t q = t / kBucketMs;
  if (t % kBucketMs != 0 && t < 0) --q;
  return q * kBucketMs;
}
uint64_t Fnv1a(const std::string& s) {
  uint64_t h = 1469598103934665603ull;
  for (unsigned char c : s) {
    h ^= c;
    h *= 1099511628211ull;
  }
  return h;
}
bool ValidApp(const std::string& app) {
  if (app.empty()) return false;
  if (app.find_first_of("\t\r\n") != std::string::npos) return false;
  if (IsReservedApp(app)) return app == kUnattributedApp || app == kUnmeasuredApp || app == "~aethone-overhead";
  return NormalizeAppId(app) == app;
}
Match TagMatches(const Rule& r, int kind, int cost) {
  NetState s;
  s.known = kind != 0;
  s.kind = kind == 1 ? Net::kWifi : kind == 2 ? Net::kEthernet : kind == 3 ? Net::kCellular : Net::kAny;
  s.costKnown = cost != 0;
  s.metered = cost == 1;
  return NetMatches(r.net, r.cost, s);
}
void AddReason(std::vector<std::string>* v, const std::string& r) {
  if (std::find(v->begin(), v->end(), r) == v->end()) v->push_back(r);
}
bool ParseI64(const std::string& s, int64_t* out) {
  if (s.empty() || s.size() > 20) return false;
  char* end = nullptr;
  const long long v = std::strtoll(s.c_str(), &end, 10);
  if (end == nullptr || *end != '\0') return false;
  *out = static_cast<int64_t>(v);
  return true;
}
std::vector<std::string> SplitTab(const std::string& line) {
  std::vector<std::string> out;
  size_t i = 0;
  for (;;) {
    const size_t j = line.find('\t', i);
    if (j == std::string::npos) { out.push_back(line.substr(i)); break; }
    out.push_back(line.substr(i, j - i));
    i = j + 1;
  }
  return out;
}
}  // namespace

NetTag NetTag::Of(const NetState& s) {
  NetTag t;
  if (s.known) {
    t.kind = s.kind == Net::kWifi ? 1 : s.kind == Net::kEthernet ? 2 : s.kind == Net::kCellular ? 3 : 0;
    if (s.costKnown) t.cost = s.metered ? 1 : 2;
  }
  return t;
}

bool UsageStore::Add(Source src, const std::string& app, int64_t atMs, const NetTag& net, int64_t up,
                     int64_t down) {
  if (!ValidApp(app) || atMs <= 0 || up < 0 || down < 0) return false;
  if (net.kind < 0 || net.kind > 3 || net.cost < 0 || net.cost > 2) return false;
  if (up == 0 && down == 0) return true;
  Bytes& b = buckets_[Key{FloorBucket(atMs), static_cast<int>(src), app, net.kind, net.cost}];
  b.up += up;
  b.down += down;
  return true;
}

void UsageStore::Cover(Source src, int64_t from, int64_t to, bool complete, const std::string& why) {
  if (to <= from || from <= 0) return;
  coverage_.push_back(CoverageSeg{from, to, src, complete, complete ? "" : (why.empty() ? "incomplete" : why)});
  MergeCoverage();
}

void UsageStore::MergeCoverage() {
  std::sort(coverage_.begin(), coverage_.end(), [](const CoverageSeg& a, const CoverageSeg& b) {
    if (a.source != b.source) return a.source < b.source;
    return a.start < b.start;
  });
  std::vector<CoverageSeg> out;
  for (const auto& s : coverage_) {
    if (!out.empty() && out.back().source == s.source && out.back().complete == s.complete &&
        out.back().why == s.why && s.start <= out.back().end) {
      out.back().end = std::max(out.back().end, s.end);
    } else {
      out.push_back(s);
    }
  }
  coverage_.swap(out);
}

// ms of [from, to) the source covered (union); allComplete = no incomplete
// segment touches the span
int64_t UsageStore::Covered(Source src, int64_t from, int64_t to, bool* allComplete) const {
  std::vector<std::pair<int64_t, int64_t>> iv;
  *allComplete = true;
  for (const auto& s : coverage_) {
    if (s.source != src || s.end <= from || s.start >= to) continue;
    iv.emplace_back(std::max(s.start, from), std::min(s.end, to));
    if (!s.complete) *allComplete = false;
  }
  std::sort(iv.begin(), iv.end());
  int64_t total = 0, curS = 0, curE = -1;
  for (const auto& p : iv) {
    if (curE < 0 || p.first > curE) {
      if (curE >= 0) total += curE - curS;
      curS = p.first;
      curE = p.second;
    } else {
      curE = std::max(curE, p.second);
    }
  }
  if (curE >= 0) total += curE - curS;
  return total;
}

Usage UsageStore::Query(const Rule& r, const Window& w, int64_t now) const {
  Usage u;
  u.quality = Quality::kExact;
  const int64_t start = w.start;
  const int64_t end = std::min(w.end, now);
  u.windowMs = std::max<int64_t>(0, end - start);
  if (r.app.empty() || IsReservedApp(r.app)) return Usage::None("no-app");
  if (end <= start) {  // nothing elapsed yet: 0 is the truth
    u.source = "none";
    return u;
  }
  bool usedEtw = false, usedLedger = false, usedFront = false, anyCovered = false;
  const int64_t firstBucket = FloorBucket(start);
  for (int64_t b = firstBucket; b < end; b += kBucketMs) {
    const int64_t bEnd = b + kBucketMs;
    const int64_t sS = std::max(b, start);
    const int64_t sE = std::min(bEnd, end);
    const bool leadingPartial = sS > b;
    const bool trailingPartial = sE < bEnd && sE < now;  // a closed window ending mid-bucket
    bool useBase = false;
    if (leadingPartial) {
      if (r.countFrom == start && r.baseKnown) {
        useBase = true;  // the caller recorded what the bucket held at countFrom
      } else {
        AddReason(&u.reasons, "partial-bucket");
        continue;
      }
    }
    if (trailingPartial) {
      AddReason(&u.reasons, "partial-bucket");
      continue;
    }
    // coverage measured over the part of the bucket that has elapsed
    const int64_t cS = useBase ? sS : b;
    const int64_t cE = std::min(bEnd, now);
    const int64_t span = cE - cS;
    bool etwComplete = true, ledgerComplete = true;
    const int64_t etwCov = Covered(Source::kEtw, cS, cE, &etwComplete);
    const int64_t ledCov = Covered(Source::kLedger, cS, cE, &ledgerComplete);
    Source pick;
    if (etwCov > 0) {
      pick = Source::kEtw;
      usedEtw = true;
      anyCovered = true;
      u.coveredMs += std::min(etwCov, sE - sS);
      if (etwCov < span) AddReason(&u.reasons, "coverage-gap");
      if (!etwComplete) AddReason(&u.reasons, "etw-loss");
    } else if (ledCov > 0) {
      pick = Source::kLedger;
      usedLedger = true;
      anyCovered = true;
      u.coveredMs += std::min(ledCov, sE - sS);
      AddReason(&u.reasons, "ledger-fallback");
      if (ledCov < span) AddReason(&u.reasons, "coverage-gap");
    } else {
      AddReason(&u.reasons, "coverage-gap");
      // bytes without coverage cannot happen in normal operation; if they
      // exist they still only count as «at least»
      pick = Source::kEtw;
    }
    int64_t bUp = 0, bDown = 0;
    for (auto it = buckets_.lower_bound(Key{b, static_cast<int>(pick), r.app, 0, 0});
         it != buckets_.end() && std::get<0>(it->first) == b && std::get<1>(it->first) == static_cast<int>(pick) &&
         std::get<2>(it->first) == r.app;
         ++it) {
      const Match m = TagMatches(r, std::get<3>(it->first), std::get<4>(it->first));
      if (m == Match::kYes) {
        bUp += it->second.up;
        bDown += it->second.down;
      } else if (m == Match::kUnknown && (it->second.up > 0 || it->second.down > 0)) {
        AddReason(&u.reasons, std::get<3>(it->first) == 0 ? "network-unknown" : "cost-unknown");
      }
    }
    // the proxy front's local hops: disjoint from ETW / Ledger, added
    for (auto it = buckets_.lower_bound(Key{b, static_cast<int>(Source::kProxyFront), r.app, 0, 0});
         it != buckets_.end() && std::get<0>(it->first) == b &&
         std::get<1>(it->first) == static_cast<int>(Source::kProxyFront) && std::get<2>(it->first) == r.app;
         ++it) {
      const Match m = TagMatches(r, std::get<3>(it->first), std::get<4>(it->first));
      if (m == Match::kYes) {
        bUp += it->second.up;
        bDown += it->second.down;
        usedFront = true;
      } else if (m == Match::kUnknown && (it->second.up > 0 || it->second.down > 0)) {
        AddReason(&u.reasons, std::get<3>(it->first) == 0 ? "network-unknown" : "cost-unknown");
      }
    }
    if (useBase) {
      bUp = std::max<int64_t>(0, bUp - r.baseUp);
      bDown = std::max<int64_t>(0, bDown - r.baseDown);
    }
    u.up += bUp;
    u.down += bDown;
  }
  const auto q = quarantine_.find(r.app);
  if (q != quarantine_.end() && q->second.detectedAt >= start && q->second.detectedAt < w.end) {
    AddReason(&u.reasons, "clock-skew-data");
  }
  if (degradedSince_ > start) AddReason(&u.reasons, "store-degraded");
  if (!anyCovered && u.total() == 0) {
    Usage none = Usage::None("no-coverage");
    none.windowMs = u.windowMs;
    for (const auto& reason : u.reasons) AddReason(&none.reasons, reason);
    return none;
  }
  u.source = usedEtw && usedLedger ? "mixed" : usedEtw ? "etw" : usedLedger ? "ledger" : "none";
  if (usedFront) u.source += "+front";
  if (!u.reasons.empty()) u.quality = Quality::kLowerBound;
  return u;
}

std::pair<int64_t, int64_t> UsageStore::BucketBytes(Source src, const std::string& app, int64_t atMs, Net net,
                                                    Cost cost) const {
  Rule probe;
  probe.app = app;
  probe.net = net;
  probe.cost = cost;
  const int64_t b = FloorBucket(atMs);
  int64_t up = 0, down = 0;
  for (auto it = buckets_.lower_bound(Key{b, static_cast<int>(src), app, 0, 0});
       it != buckets_.end() && std::get<0>(it->first) == b && std::get<1>(it->first) == static_cast<int>(src) &&
       std::get<2>(it->first) == app;
       ++it) {
    if (TagMatches(probe, std::get<3>(it->first), std::get<4>(it->first)) == Match::kYes) {
      up += it->second.up;
      down += it->second.down;
    }
  }
  return {up, down};
}

std::vector<std::string> UsageStore::AppsIn(const Window& w) const {
  std::set<std::string> apps;
  for (const auto& kv : buckets_) {
    const int64_t b = std::get<0>(kv.first);
    if (b + kBucketMs > w.start && b < w.end) apps.insert(std::get<2>(kv.first));
  }
  return std::vector<std::string>(apps.begin(), apps.end());
}

std::map<std::string, int64_t> UsageStore::SourceTotals(Source src, int64_t from, int64_t to) const {
  std::map<std::string, int64_t> out;
  for (const auto& kv : buckets_) {
    const int64_t b = std::get<0>(kv.first);
    if (std::get<1>(kv.first) != static_cast<int>(src) || b < from || b >= to) continue;
    out[std::get<2>(kv.first)] += kv.second.up + kv.second.down;
  }
  return out;
}

int UsageStore::QuarantineFuture(int64_t now) {
  const int64_t limit = FloorBucket(now) + kBucketMs;  // the current bucket is fine
  int moved = 0;
  for (auto it = buckets_.begin(); it != buckets_.end();) {
    if (std::get<0>(it->first) >= limit) {
      Quarantine& q = quarantine_[std::get<2>(it->first)];
      q.up += it->second.up;
      q.down += it->second.down;
      q.detectedAt = now;
      it = buckets_.erase(it);
      ++moved;
    } else {
      ++it;
    }
  }
  std::vector<CoverageSeg> keep;
  for (auto s : coverage_) {
    if (s.start >= now) continue;
    if (s.end > now) s.end = now;
    keep.push_back(s);
  }
  coverage_.swap(keep);
  return moved;
}

int64_t UsageStore::QuarantinedBytes(const std::string& app) const {
  const auto it = quarantine_.find(app);
  return it == quarantine_.end() ? 0 : it->second.up + it->second.down;
}

void UsageStore::Prune(int64_t now, int retentionDays) {
  const int64_t cut = now - static_cast<int64_t>(std::max(1, retentionDays)) * kDayMs;
  for (auto it = buckets_.begin(); it != buckets_.end();) {
    if (std::get<0>(it->first) + kBucketMs <= cut) it = buckets_.erase(it);
    else ++it;
  }
  std::vector<CoverageSeg> keep;
  for (auto s : coverage_) {
    if (s.end <= cut) continue;
    s.start = std::max(s.start, cut);
    keep.push_back(s);
  }
  coverage_.swap(keep);
}

void UsageStore::MarkDegraded(int64_t since, const std::string& reason) {
  degradedSince_ = since;
  degradedReason_ = reason;
}

// ---- persistence --------------------------------------------------------------
std::string UsageStore::Serialize() const {
  std::ostringstream o;
  o << "AETHONE-SDM-USAGE\t" << kStoreVersion << "\n";
  if (degradedSince_ > 0) o << "D\t" << degradedSince_ << "\t" << degradedReason_ << "\n";
  for (const auto& kv : buckets_) {
    o << "B\t" << std::get<0>(kv.first) << "\t" << std::get<1>(kv.first) << "\t" << std::get<3>(kv.first) << "\t"
      << std::get<4>(kv.first) << "\t" << kv.second.up << "\t" << kv.second.down << "\t" << std::get<2>(kv.first)
      << "\n";
  }
  for (const auto& s : coverage_) {
    o << "C\t" << s.start << "\t" << s.end << "\t" << static_cast<int>(s.source) << "\t" << (s.complete ? 1 : 0)
      << "\t" << s.why << "\n";
  }
  for (const auto& kv : quarantine_) {
    o << "Q\t" << kv.second.up << "\t" << kv.second.down << "\t" << kv.second.detectedAt << "\t" << kv.first << "\n";
  }
  std::string body = o.str();
  char sum[40];
  snprintf(sum, sizeof(sum), "END\t%016llx\n", static_cast<unsigned long long>(Fnv1a(body)));
  return body + sum;
}

bool UsageStore::Deserialize(const std::string& text, bool* newer) {
  *newer = false;
  const std::string head = "AETHONE-SDM-USAGE\t";
  if (text.rfind(head, 0) != 0) return false;
  const size_t nl = text.find('\n');
  if (nl == std::string::npos) return false;
  int64_t ver = 0;
  if (!ParseI64(text.substr(head.size(), nl - head.size()), &ver)) return false;
  if (ver > kStoreVersion) { *newer = true; return false; }
  if (ver < 1) return false;
  const size_t endPos = text.rfind("END\t");
  if (endPos == std::string::npos || endPos == 0 || text[endPos - 1] != '\n') return false;
  const std::string body = text.substr(0, endPos);
  std::string sumLine = text.substr(endPos + 4);
  while (!sumLine.empty() && (sumLine.back() == '\n' || sumLine.back() == '\r')) sumLine.pop_back();
  char want[20];
  snprintf(want, sizeof(want), "%016llx", static_cast<unsigned long long>(Fnv1a(body)));
  if (sumLine != want) return false;

  std::map<Key, Bytes> b;
  std::vector<CoverageSeg> c;
  std::map<std::string, Quarantine> q;
  int64_t dSince = 0;
  std::string dReason;
  std::istringstream in(body.substr(nl + 1));
  std::string line;
  while (std::getline(in, line)) {
    if (line.empty()) continue;
    const auto f = SplitTab(line);
    if (f[0] == "B" && f.size() == 8) {
      int64_t t, src, kind, cost, up, down;
      if (!ParseI64(f[1], &t) || !ParseI64(f[2], &src) || !ParseI64(f[3], &kind) || !ParseI64(f[4], &cost) ||
          !ParseI64(f[5], &up) || !ParseI64(f[6], &down))
        return false;
      if (src < 0 || src > 2 || kind < 0 || kind > 3 || cost < 0 || cost > 2 || up < 0 || down < 0 ||
          t % kBucketMs != 0 || !ValidApp(f[7]))
        return false;
      Bytes& x = b[Key{t, static_cast<int>(src), f[7], static_cast<int>(kind), static_cast<int>(cost)}];
      x.up += up;
      x.down += down;
    } else if (f[0] == "C" && f.size() == 6) {
      int64_t s, e, src, comp;
      if (!ParseI64(f[1], &s) || !ParseI64(f[2], &e) || !ParseI64(f[3], &src) || !ParseI64(f[4], &comp)) return false;
      if (e <= s || src < 0 || src > 2 || (comp != 0 && comp != 1)) return false;
      c.push_back(CoverageSeg{s, e, static_cast<Source>(src), comp == 1, f[5]});
    } else if (f[0] == "Q" && f.size() == 5) {
      int64_t up, down, at;
      if (!ParseI64(f[1], &up) || !ParseI64(f[2], &down) || !ParseI64(f[3], &at) || !ValidApp(f[4])) return false;
      q[f[4]] = Quarantine{up, down, at};
    } else if (f[0] == "D" && f.size() == 3) {
      if (!ParseI64(f[1], &dSince)) return false;
      dReason = f[2];
    } else {
      return false;  // an unknown record of THIS version: corrupt
    }
  }
  buckets_.swap(b);
  coverage_.swap(c);
  quarantine_.swap(q);
  degradedSince_ = dSince;
  degradedReason_ = dReason;
  MergeCoverage();
  return true;
}

bool UsageStore::SaveAtomic(const std::string& path, std::string* err) const {
  return WriteFileAtomic(path, Serialize(), err);
}

LoadReport UsageStore::Load(const std::string& path, int64_t now) {
  LoadReport rep;
  *this = UsageStore();
  const std::string tmp = path + ".tmp";
  if (FileExists(tmp)) {  // a crash between write and rename: the main file is intact
    RemoveU8(tmp);
    rep.removedTmp = true;
  }
  std::string text;
  if (!FileExists(path)) return rep;  // first run: empty, nothing lost
  if (!ReadWholeFile(path, &text)) {
    rep.degraded = true;
    rep.reason = "unreadable";
    MarkDegraded(now, rep.reason);
    return rep;
  }
  bool newer = false;
  if (Deserialize(text, &newer)) return rep;
  *this = UsageStore();
  rep.degraded = true;
  rep.reason = newer ? "newer-version" : "corrupt";
  rep.setAside = path + (newer ? ".newer-" : ".corrupt-") + std::to_string(now);
  if (RenameU8(path, rep.setAside) != 0) rep.setAside.clear();
  MarkDegraded(now, rep.reason);
  return rep;
}

// ---- files ------------------------------------------------------------------------
bool FileExists(const std::string& path) {
  FILE* f = OpenU8(path, "rb");
  if (f == nullptr) return false;
  std::fclose(f);
  return true;
}

bool ReadWholeFile(const std::string& path, std::string* out) {
  FILE* f = OpenU8(path, "rb");
  if (f == nullptr) return false;
  std::string s;
  char buf[65536];
  size_t n;
  while ((n = std::fread(buf, 1, sizeof(buf), f)) > 0) s.append(buf, n);
  const bool ok = std::ferror(f) == 0;
  std::fclose(f);
  if (ok) out->swap(s);
  return ok;
}

bool WriteFileAtomic(const std::string& path, const std::string& data, std::string* err) {
  const std::string tmp = path + ".tmp";
  FILE* f = OpenU8(tmp, "wb");
  if (f == nullptr) { *err = "open tmp"; return false; }
  const bool wrote = std::fwrite(data.data(), 1, data.size(), f) == data.size();
  bool flushed = std::fflush(f) == 0;
#ifdef _WIN32
  flushed = flushed && _commit(_fileno(f)) == 0;
#else
  flushed = flushed && fsync(fileno(f)) == 0;
#endif
  const bool closed = std::fclose(f) == 0;
  if (!wrote || !flushed || !closed) {
    RemoveU8(tmp);
    *err = "write tmp";
    return false;
  }
#ifdef _WIN32
  if (!MoveFileExW(W(tmp).c_str(), W(path).c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    RemoveU8(tmp);
    *err = "replace " + std::to_string(GetLastError());
    return false;
  }
#else
  if (std::rename(tmp.c_str(), path.c_str()) != 0) {
    RemoveU8(tmp);
    *err = "rename";
    return false;
  }
#endif
  return true;
}

}  // namespace sdm
}  // namespace aethone
