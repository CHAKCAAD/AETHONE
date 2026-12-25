// sdm_meter.cpp — see sdm_meter.h.
#include "sdm_meter.h"

#include <algorithm>
#include <cstring>

namespace aethone {
namespace sdm {

const char* const kOverheadApp = "~aethone-overhead";

bool KernelNetworkKind(int id, NetKind* k) {
  switch (id) {
    case 10: *k = NetKind{6, 4, true}; return true;
    case 11: *k = NetKind{6, 4, false}; return true;
    case 26: *k = NetKind{6, 6, true}; return true;
    case 27: *k = NetKind{6, 6, false}; return true;
    case 42: *k = NetKind{17, 4, true}; return true;
    case 43: *k = NetKind{17, 4, false}; return true;
    case 58: *k = NetKind{17, 6, true}; return true;
    case 59: *k = NetKind{17, 6, false}; return true;
    default: return false;
  }
}

bool DecodeNetEvent(int id, const uint8_t* data, size_t len, const NetLayout& l, NetEvent* out) {
  NetKind k;
  if (!KernelNetworkKind(id, &k) || data == nullptr || !l.ok) return false;
  const int alen = k.family == 4 ? 4 : 16;
  if (l.alen != alen) return false;
  auto fits = [&](int off, int n) { return off >= 0 && static_cast<size_t>(off) + static_cast<size_t>(n) <= len; };
  if (!fits(l.pid, 4) || !fits(l.size, 4) || !fits(l.daddr, alen) || !fits(l.saddr, alen)) return false;
  NetEvent e;
  e.kind = k;
  std::memcpy(&e.pid, data + l.pid, 4);
  std::memcpy(&e.bytes, data + l.size, 4);
  std::memcpy(e.daddr, data + l.daddr, static_cast<size_t>(alen));
  std::memcpy(e.saddr, data + l.saddr, static_cast<size_t>(alen));
  *out = e;
  return true;
}

void LocalAddrs::Set(const std::vector<std::vector<uint8_t>>& addrs) {
  own_.clear();
  for (const auto& a : addrs) {
    if (a.size() == 4 || a.size() == 16) own_.insert(a);
  }
}

bool LocalAddrs::IsLocal(int family, const uint8_t* a) const {
  if (family == 4) {
    if (a[0] == 127) return true;
    if (a[0] == 0 && a[1] == 0 && a[2] == 0 && a[3] == 0) return true;
    return own_.count(std::vector<uint8_t>(a, a + 4)) != 0;
  }
  static const uint8_t kLoop6[16] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
  static const uint8_t kZero6[16] = {};
  if (std::memcmp(a, kLoop6, 16) == 0 || std::memcmp(a, kZero6, 16) == 0) return true;
  // ::ffff:127.x.x.x
  bool mapped = true;
  for (int i = 0; i < 10; ++i) mapped = mapped && a[i] == 0;
  if (mapped && a[10] == 0xff && a[11] == 0xff) return IsLocal(4, a + 12);
  return own_.count(std::vector<uint8_t>(a, a + 16)) != 0;
}

// ---- processes ---------------------------------------------------------------
void ProcessTable::Started(uint32_t pid, int64_t createMs, const std::string& app) {
  auto& v = by_[pid];
  for (auto& i : v) {
    if (i.start == createMs) {  // already known (lookup raced the start event)
      if (i.app.empty()) i.app = app;
      return;
    }
  }
  // an older instance still marked open: its pid was reused, so it ended
  for (auto& i : v) {
    if (i.end == INT64_MAX && i.start < createMs) i.end = createMs;
  }
  if (count_ >= kMaxInstances) return;  // bounded; Resolve then says unknown
  v.push_back(Inst{createMs, INT64_MAX, app});
  std::sort(v.begin(), v.end(), [](const Inst& a, const Inst& b) { return a.start < b.start; });
  ++count_;
}

void ProcessTable::Stopped(uint32_t pid, int64_t createMs, int64_t exitMs) {
  auto it = by_.find(pid);
  if (it == by_.end()) return;
  for (auto& i : it->second) {
    if (i.start == createMs || (createMs == 0 && i.end == INT64_MAX)) i.end = std::max(exitMs, i.start);
  }
}

std::string ProcessTable::Resolve(uint32_t pid, int64_t ts, const std::function<bool(uint32_t, ProcInfo*)>& lookup,
                                  bool* final) {
  if (final) *final = true;
  if (pid == 0 || pid == 4) return "";  // idle / System: not an app
  auto find = [&]() -> const Inst* {
    const auto it = by_.find(pid);
    if (it == by_.end()) return nullptr;
    const Inst* hit = nullptr;
    for (const auto& i : it->second) {
      if (ts + kSlackMs >= i.start && (i.end == INT64_MAX || ts <= i.end + kSlackMs)) hit = &i;
    }
    return hit;
  };
  if (const Inst* i = find()) return i->app;
  ProcInfo info;
  if (!lookup || !lookup(pid, &info)) {
    ++unknownPid_;
    if (final) *final = false;
    return "";
  }
  if (info.createMs > ts + kSlackMs) {
    // the pid now belongs to a process created AFTER this event: reuse
    ++reuseRejected_;
    Started(pid, info.createMs, info.app);  // learn the new owner anyway
    return "";
  }
  Started(pid, info.createMs, info.app);
  if (const Inst* i = find()) return i->app;
  return "";
}

void ProcessTable::Prune(int64_t now) {
  for (auto it = by_.begin(); it != by_.end();) {
    auto& v = it->second;
    const size_t before = v.size();
    v.erase(std::remove_if(v.begin(), v.end(),
                           [&](const Inst& i) { return i.end != INT64_MAX && i.end + kKeepExitedMs < now; }),
            v.end());
    count_ -= before - v.size();
    if (v.empty()) it = by_.erase(it);
    else ++it;
  }
}

// ---- meter ---------------------------------------------------------------------
void Meter::Book(const std::string& resolved, int64_t bucket, int kind, int cost, int64_t up, int64_t down) {
  std::string app = resolved;
  const uint64_t n = static_cast<uint64_t>(up + down);
  if (app.empty() || IsReservedApp(app) || NormalizeAppId(app) != app) {
    app = kUnattributedApp;
    stats_.unattributedBytes += n;
  } else if (overhead_.count(app)) {
    app = kOverheadApp;
    stats_.overheadBytes += n;
    stats_.overheadUp += static_cast<uint64_t>(up);
    stats_.overheadDown += static_cast<uint64_t>(down);
  } else {
    stats_.attributedBytes += n;
    if (!watch_.empty()) watch_.Add(app, static_cast<int64_t>(n));  // S3.9
  }
  auto& r = rows_[Key{bucket, app, kind, cost}];
  r.first += up;
  r.second += down;
}

void Meter::OnEvent(const NetEvent& e, int64_t ts, const NetTag& tag, const LocalAddrs& local,
                    const std::function<bool(uint32_t, ProcInfo*)>& lookup) {
  ++stats_.events;
  if (local.IsLocal(e.kind.family, e.saddr) && local.IsLocal(e.kind.family, e.daddr)) {
    ++stats_.local;
    return;
  }
  bool final = true;
  const std::string app = procs_ ? procs_->Resolve(e.pid, ts, lookup, &final) : "";
  const int64_t bucket = (ts / kBucketMs) * kBucketMs;
  const int64_t up = e.kind.send ? e.bytes : 0, down = e.kind.send ? 0 : e.bytes;
  if (app.empty() && !final) {
    Pending& p = pending_[PKey{e.pid, bucket, tag.kind, tag.cost}];
    if (p.seenAt == 0) { p.firstTs = ts; p.seenAt = ts; }
    p.firstTs = std::min(p.firstTs, ts);
    p.lastTs = std::max(p.lastTs, ts);
    p.up += up;
    p.down += down;
    return;
  }
  Book(app, bucket, tag.kind, tag.cost, up, down);
}

void Meter::RetryPending(int64_t now, const std::function<bool(uint32_t, ProcInfo*)>& lookup, bool forceAll) {
  for (auto it = pending_.begin(); it != pending_.end();) {
    const uint32_t pid = std::get<0>(it->first);
    const Pending& p = it->second;
    bool f1 = true, f2 = true;
    const std::string a = procs_ ? procs_->Resolve(pid, p.firstTs, lookup, &f1) : "";
    const std::string b = procs_ ? procs_->Resolve(pid, p.lastTs, lookup, &f2) : "";
    const bool known = !a.empty() && a == b;
    const bool expired = forceAll || now - p.seenAt >= kPendingMs || (f1 && f2 && !known);
    if (known || expired) {
      if (known) ++stats_.pendingResolved;
      else ++stats_.pendingExpired;
      // two owners inside one aggregate (a reuse inside it) is never split
      // by guess: the whole aggregate is unattributed
      Book(known ? a : std::string(), std::get<1>(it->first), std::get<2>(it->first), std::get<3>(it->first), p.up,
           p.down);
      it = pending_.erase(it);
    } else {
      ++it;
    }
  }
}

void Meter::Flush(UsageStore* store, int64_t from, int64_t to, bool complete, const std::string& why) {
  RetryPending(to, nullptr);
  for (const auto& kv : rows_) {
    const NetTag tag{std::get<2>(kv.first), std::get<3>(kv.first)};
    // a row a store refuses (it should not happen: ids are checked above) is
    // dropped rather than charged elsewhere
    store->Add(Source::kEtw, std::get<1>(kv.first), std::get<0>(kv.first), tag, kv.second.first, kv.second.second);
  }
  rows_.clear();
  store->Cover(Source::kEtw, from, to, complete, why);
  watch_.Recorded();
}

void CapWatch::Set(const std::map<std::string, int64_t>& headroom) {
  std::map<std::string, std::pair<int64_t, int64_t>> next;
  bool hit = false;
  for (const auto& kv : headroom) {
    if (kv.second <= 0) continue;
    const auto it = headroom_.find(kv.first);
    const int64_t seen = it == headroom_.end() ? 0 : it->second.second;
    next.emplace(kv.first, std::make_pair(kv.second, seen));
    if (seen >= kv.second) hit = true;
  }
  headroom_.swap(next);
  if (hit && !hit_) ++hits_;
  hit_ = hit;
}

bool CapWatch::Add(const std::string& app, int64_t bytes) {
  if (bytes <= 0) return false;
  const auto it = headroom_.find(app);
  if (it == headroom_.end()) return false;
  it->second.second += bytes;
  if (hit_ || it->second.second < it->second.first) return false;
  hit_ = true;
  ++hits_;
  return true;
}

void CapWatch::Recorded() {
  for (auto& kv : headroom_) kv.second.second = 0;
  hit_ = false;
}

bool SpanComplete(const LossSample& a, const LossSample& b, std::string* why) {
  if (!a.ok || !b.ok) {
    *why = "etw-unqueried";
    return false;
  }
  if (b.eventsLost < a.eventsLost || b.rtBuffersLost < a.rtBuffersLost) {
    *why = "etw-restarted";  // counters went back: another session
    return false;
  }
  if (b.eventsLost != a.eventsLost || b.rtBuffersLost != a.rtBuffersLost) {
    *why = "etw-loss";
    return false;
  }
  why->clear();
  return true;
}

}  // namespace sdm
}  // namespace aethone
