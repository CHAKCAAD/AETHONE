// Host tests of the Windows Smart Data Manager S2 pure layer:
//   sdm_net   (uplink selection, kind, metered as a separate cost)
//   sdm_tz    (Windows TIME_ZONE_INFORMATION rules -> offsets, DST both
//              hemispheres, dynamic per-year rules, zone change)
//   sdm_meter (decode, local traffic, payload pid, pid reuse, exited
//              processes, overhead, loss -> coverage, flush)
//   usage_store additions (proxy front added, Ledger never summed with ETW,
//              v1 documents still load, AppsIn)
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>

#include "../sdm_meter.h"
#include "../sdm_model.h"
#include "../sdm_net.h"
#include "../sdm_tz.h"
#include "../usage_store.h"

using namespace aethone::sdm;

namespace {

int g_fail = 0, g_pass = 0;
void Check(bool ok, const std::string& what) {
  if (ok) ++g_pass;
  else { ++g_fail; std::printf("FAIL %s\n", what.c_str()); }
}
#define CHECK(c) Check((c), #c)

const FixedTz kUtc(0);
int64_t U(int y, int m, int d, int h = 0, int mi = 0) { return LocalToUtc(kUtc, y, m, d, h, mi); }

// ------------------------------------------------------------------- net --
IfRow Row(uint32_t idx, uint32_t type, bool def, uint32_t cost = kNlmUnrestricted) {
  IfRow r;
  r.index = idx;
  r.ifType = type;
  r.up = true;
  r.hardware = true;
  r.defaultRoute = def;
  r.nlmCost = cost;
  return r;
}

void NetTests() {
  {  // one Ethernet uplink, unmetered
    const NetVerdict v = Classify({Row(5, 6, true)});
    CHECK(v.state.known && v.state.kind == Net::kEthernet && v.state.costKnown && !v.state.metered);
  }
  {  // S0's Azure topology: VF (lower) + Hyper-V NIC + LWF filter layers -> one uplink
    IfRow vf = Row(7, 6, true), nic = Row(5, 6, true), lwf = Row(9, 6, false);
    lwf.filter = true;
    vf.lowerOf = {5};
    nic.lowerOf = {9};  // a filter layer above: ignored
    const NetVerdict v = Classify({vf, nic, lwf});
    CHECK(v.uplinks.size() == 1 && v.uplinks[0] == 5 && v.state.kind == Net::kEthernet);
  }
  {  // Wi-Fi metered: the kind stays Wi-Fi, metered is the separate cost
    const NetVerdict v = Classify({Row(3, 71, true, kNlmVariable)});
    CHECK(v.state.kind == Net::kWifi && v.state.costKnown && v.state.metered);
    CHECK(Classify({Row(3, 71, true, kNlmFixed | kNlmUnrestricted)}).state.metered);
  }
  {  // cellular (WWAN 243 / 244)
    CHECK(Classify({Row(4, 243, true, kNlmFixed)}).state.kind == Net::kCellular);
    CHECK(Classify({Row(4, 244, true, kNlmFixed)}).state.kind == Net::kCellular);
  }
  {  // Wi-Fi + Ethernet both with a default route: never forced onto one
    const NetVerdict v = Classify({Row(3, 71, true), Row(5, 6, true)});
    CHECK(!v.state.known && v.kindWhy == "mixed-kinds" && !v.state.costKnown && v.uplinks.size() == 2);
    // the Wi-Fi without a default route does not count
    const NetVerdict w = Classify({Row(3, 71, false), Row(5, 6, true)});
    CHECK(w.state.known && w.state.kind == Net::kEthernet);
  }
  {  // two Ethernet uplinks agree on the kind; their costs must agree too
    const NetVerdict v = Classify({Row(5, 6, true, kNlmUnrestricted), Row(6, 6, true, kNlmFixed)});
    CHECK(v.state.known && v.state.kind == Net::kEthernet && !v.state.costKnown && v.costWhy == "mixed-cost");
  }
  {  // cost not readable: kind known, cost unknown
    const NetVerdict v = Classify({Row(3, 71, true, 0)});
    CHECK(v.state.known && !v.state.costKnown && v.costWhy == "cost-unread");
  }
  {  // AETHONE's TUN, tunnels, filters, down / software interfaces never count
    IfRow tun = Row(20, 53, true);
    tun.aethoneTun = true;
    IfRow t2 = Row(21, 131, true);
    t2.tunnel = true;
    IfRow down = Row(22, 6, true);
    down.up = false;
    IfRow soft = Row(23, 6, true);
    soft.hardware = false;
    const NetVerdict v = Classify({tun, t2, down, soft});
    CHECK(!v.state.known && v.kindWhy == "no-uplink");
  }
  {  // an uplink of another type (e.g. 1394 / PPP) is not guessed
    const NetVerdict v = Classify({Row(8, 23, true)});
    CHECK(!v.state.known && v.kindWhy == "other-kind");
  }
  {  // NetTag from the verdict, and back through NetMatches
    const NetTag t = NetTag::Of(Classify({Row(3, 71, true, kNlmFixed)}).state);
    CHECK(t.kind == 1 && t.cost == 1);
    const NetTag u = NetTag::Of(Classify({Row(3, 71, true), Row(5, 6, true)}).state);
    CHECK(u.kind == 0 && u.cost == 0);
  }
}

// -------------------------------------------------------------------- tz --
TzDate Rel(int month, int dow, int week, int hour, int minute = 0) {
  TzDate d;
  d.month = month;
  d.dayOfWeek = dow;
  d.day = week;
  d.hour = hour;
  d.minute = minute;
  return d;
}
WinTz Eastern() {  // registry "Eastern Standard Time"
  TzYear y;
  y.bias = 300;
  y.daylightBias = -60;
  y.standardDate = Rel(11, 0, 1, 2);
  y.daylightDate = Rel(3, 0, 2, 2);
  return WinTz("Eastern Standard Time", y);
}
WinTz WEurope() {  // "W. Europe Standard Time"
  TzYear y;
  y.bias = -60;
  y.daylightBias = -60;
  y.standardDate = Rel(10, 0, 5, 3);
  y.daylightDate = Rel(3, 0, 5, 2);
  return WinTz("W. Europe Standard Time", y);
}
WinTz Sydney() {  // "AUS Eastern Standard Time"
  TzYear y;
  y.bias = -600;
  y.daylightBias = -60;
  y.standardDate = Rel(4, 0, 1, 3);
  y.daylightDate = Rel(10, 0, 1, 2);
  return WinTz("AUS Eastern Standard Time", y);
}
WinTz Iran() {  // "Iran Standard Time": DST until 2022, none after (dynamic DST)
  TzYear none;
  none.bias = -210;
  WinTz tz("Iran Standard Time", none);
  TzYear y2021 = none;
  y2021.daylightBias = -60;
  y2021.daylightDate.year = 2021;
  y2021.daylightDate.month = 3;
  y2021.daylightDate.day = 22;
  y2021.standardDate.year = 2021;
  y2021.standardDate.month = 9;
  y2021.standardDate.day = 22;
  tz.SetYear(2021, y2021);
  tz.SetYear(2022, none);
  tz.SetYear(2023, none);
  return tz;
}

void TzTests() {
  {  // Windows' rules give the same offsets as the reference DST rules, hourly, 3 years
    const WinTz e = Eastern(), w = WEurope();
    const DstRuleTz ny = DstRuleTz::UsEastern(), be = DstRuleTz::CentralEurope();
    bool same = true;
    for (int64_t t = U(2025, 1, 1); t < U(2028, 1, 1); t += kHourMs) {
      if (e.OffsetMs(t) != ny.OffsetMs(t) || w.OffsetMs(t) != be.OffsetMs(t)) same = false;
      // around each switch, minute by minute
    }
    for (int64_t t = U(2026, 3, 8, 6); t < U(2026, 3, 8, 8); t += kMinuteMs) same = same && e.OffsetMs(t) == ny.OffsetMs(t);
    for (int64_t t = U(2026, 11, 1, 5); t < U(2026, 11, 1, 7); t += kMinuteMs) same = same && e.OffsetMs(t) == ny.OffsetMs(t);
    for (int64_t t = U(2026, 10, 25, 0); t < U(2026, 10, 25, 2); t += kMinuteMs) same = same && w.OffsetMs(t) == be.OffsetMs(t);
    CHECK(same);
    CHECK(e.OffsetMs(U(2026, 3, 8, 6, 59)) == -5 * kHourMs);  // 01:59 EST
    CHECK(e.OffsetMs(U(2026, 3, 8, 7)) == -4 * kHourMs);      // 03:00 EDT
    CHECK(e.OffsetMs(U(2026, 11, 1, 5, 59)) == -4 * kHourMs);
    CHECK(e.OffsetMs(U(2026, 11, 1, 6)) == -5 * kHourMs);
  }
  {  // southern hemisphere: DST across the new year
    const WinTz s = Sydney();
    CHECK(s.OffsetMs(U(2026, 1, 15)) == 11 * kHourMs);
    CHECK(s.OffsetMs(U(2026, 7, 15)) == 10 * kHourMs);
    CHECK(s.OffsetMs(U(2026, 4, 4, 15, 59)) == 11 * kHourMs);  // 02:59 AEDT Apr 5
    CHECK(s.OffsetMs(U(2026, 4, 4, 16)) == 10 * kHourMs);
    CHECK(s.OffsetMs(U(2026, 10, 3, 15, 59)) == 10 * kHourMs);
    CHECK(s.OffsetMs(U(2026, 10, 3, 16)) == 11 * kHourMs);
    CHECK(periods::Day(U(2026, 4, 5, 3), s).length() == 25 * kHourMs);
    CHECK(periods::Day(U(2026, 10, 4, 3), s).length() == 23 * kHourMs);
    CHECK(s.OffsetMs(U(2026, 12, 31, 23)) == 11 * kHourMs);
  }
  {  // dynamic DST: the same zone had DST in 2021 and none in 2023 / later
    const WinTz i = Iran();
    CHECK(i.OffsetMs(U(2021, 6, 1)) == 4 * kHourMs + 30 * kMinuteMs);
    CHECK(i.OffsetMs(U(2021, 12, 1)) == 3 * kHourMs + 30 * kMinuteMs);
    CHECK(i.OffsetMs(U(2023, 6, 1)) == 3 * kHourMs + 30 * kMinuteMs);
    CHECK(i.OffsetMs(U(2030, 6, 1)) == 3 * kHourMs + 30 * kMinuteMs);  // the last rule repeats
    // Tehran midnights stay on 15-min bucket edges
    const Window d = periods::Day(U(2026, 12, 22, 12), i);
    CHECK(d.length() == kDayMs && d.start % kBucketMs == 0 && d.start == U(2026, 12, 21, 20, 30));
  }
  {  // a billing cycle across a DST switch follows the wall clock
    const WinTz e = Eastern();
    const Window w = periods::Cycle(U(2026, 3, 20), 1, e);
    CHECK(w.start == U(2026, 3, 1, 5) && w.end == U(2026, 4, 1, 4));
  }
  {  // a zone change only moves the window; SameAs detects a real change
    const WinTz a = Eastern(), b = WEurope(), a2 = Eastern();
    CHECK(a.SameAs(a2) && !a.SameAs(b));
    const int64_t now = U(2026, 12, 22, 12);
    CHECK(periods::Day(now, a).contains(now) && periods::Day(now, b).contains(now));
    CHECK(periods::Day(now, a).start != periods::Day(now, b).start);
  }
  {  // no DST at all (month 0)
    TzYear y;
    y.bias = -345;  // Nepal +05:45
    const WinTz n("Nepal Standard Time", y);
    CHECK(n.OffsetMs(U(2026, 6, 1)) == 5 * kHourMs + 45 * kMinuteMs);
    CHECK(periods::Day(U(2026, 6, 1, 12), n).start % kBucketMs == 0);
  }
}

// ----------------------------------------------------------------- meter --
const char* kCurl = "c:\\windows\\system32\\curl.exe";
const char* kChrome = "c:\\program files\\google\\chrome\\application\\chrome.exe";
const char* kAethone = "c:\\program files\\aethone\\aethone.exe";

NetEvent Ev(uint32_t pid, uint32_t bytes, bool send, const uint8_t* src, const uint8_t* dst, int fam = 4) {
  NetEvent e;
  e.pid = pid;
  e.bytes = bytes;
  e.kind = NetKind{6, fam, send};
  std::memcpy(e.saddr, src, fam == 4 ? 4 : 16);
  std::memcpy(e.daddr, dst, fam == 4 ? 4 : 16);
  return e;
}
const uint8_t kMe[4] = {10, 0, 0, 5}, kRemote[4] = {1, 1, 1, 1}, kLoop[4] = {127, 0, 0, 1};

bool NoLookup(uint32_t, ProcInfo*) { return false; }

void MeterTests() {
  {  // decode
    NetLayout l;
    l.ok = true;
    l.pid = 0;
    l.size = 4;
    l.daddr = 8;
    l.saddr = 12;
    l.alen = 4;
    uint8_t buf[20] = {};
    const uint32_t pid = 4242, size = 1460;
    std::memcpy(buf, &pid, 4);
    std::memcpy(buf + 4, &size, 4);
    std::memcpy(buf + 8, kRemote, 4);
    std::memcpy(buf + 12, kMe, 4);
    NetEvent e;
    CHECK(DecodeNetEvent(11, buf, sizeof(buf), l, &e) && e.pid == 4242 && e.bytes == 1460 && !e.kind.send);
    CHECK(e.daddr[0] == 1 && e.saddr[3] == 5 && e.kind.proto == 6 && e.kind.family == 4);
    CHECK(!DecodeNetEvent(11, buf, 15, l, &e));       // short
    CHECK(!DecodeNetEvent(26, buf, sizeof(buf), l, &e));  // v6 id with a v4 layout
    CHECK(!DecodeNetEvent(12, buf, sizeof(buf), l, &e));  // not a traffic id (connect)
    NetKind k;
    CHECK(KernelNetworkKind(58, &k) && k.proto == 17 && k.family == 6 && k.send);
    CHECK(!KernelNetworkKind(14, &k));  // retransmit: not counted (no double)
  }
  LocalAddrs local;
  local.Set({{10, 0, 0, 5}, {0x20, 0x01, 0xd, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5}});
  {  // locality
    CHECK(local.IsLocal(4, kLoop) && local.IsLocal(4, kMe) && !local.IsLocal(4, kRemote));
    uint8_t mapped[16] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 127, 0, 0, 1};
    uint8_t loop6[16] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
    uint8_t remote6[16] = {0x26, 0x06, 0x47, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x11};
    CHECK(local.IsLocal(6, mapped) && local.IsLocal(6, loop6) && !local.IsLocal(6, remote6));
  }
  const int64_t t0 = U(2026, 12, 22, 10);
  {  // attribution by payload pid, local excluded, overhead separated, flush -> exact
    ProcessTable procs;
    procs.Started(100, t0 - kHourMs, kCurl);
    procs.Started(200, t0 - kHourMs, kAethone);
    Meter m(&procs);
    m.SetOverheadApps({kAethone});
    const NetTag wifi{1, 2};
    m.OnEvent(Ev(100, 5000, false, kRemote, kMe), t0, wifi, local, NoLookup);
    m.OnEvent(Ev(100, 300, true, kMe, kRemote), t0 + 1, wifi, local, NoLookup);
    m.OnEvent(Ev(100, 9999, false, kLoop, kLoop), t0 + 2, wifi, local, NoLookup);  // to the proxy front
    m.OnEvent(Ev(100, 7777, false, kMe, kMe), t0 + 3, wifi, local, NoLookup);      // own address both ends
    m.OnEvent(Ev(200, 8000, false, kRemote, kMe), t0 + 4, wifi, local, NoLookup);  // core upstream
    CHECK(m.stats().local == 2 && m.stats().overheadBytes == 8000 && m.stats().attributedBytes == 5300);
    UsageStore s;
    m.Flush(&s, t0 - kHourMs, t0 + kMinuteMs, true, "");
    CHECK(m.pendingRows() == 0);
    Rule r;
    r.id = "c";
    r.app = kCurl;
    r.limitBytes = kMB;
    r.period = Period::kCustom;
    r.customFrom = t0 - kHourMs;
    r.customTo = t0 + 2 * kHourMs;
    Usage u = s.Query(r, Window{t0 - kHourMs, t0 + kMinuteMs}, t0 + kMinuteMs);
    CHECK(u.up == 300 && u.down == 5000 && u.source == "etw");
    r.app = kAethone;
    CHECK(s.Query(r, Window{t0 - kHourMs, t0 + kMinuteMs}, t0 + kMinuteMs).total() == 0);  // never the app
    const auto apps = s.AppsIn(Window{t0 - kHourMs, t0 + kHourMs});
    bool hasOverhead = false;
    for (const auto& a : apps) hasOverhead = hasOverhead || a == kOverheadApp;
    CHECK(hasOverhead);
  }
  {  // pid reuse: two processes on one pid never mix; the gap between them is nobody's
    ProcessTable procs;
    procs.Started(300, t0, kCurl);
    procs.Stopped(300, t0, t0 + 10000);
    procs.Started(300, t0 + 20000, kChrome);
    CHECK(procs.Resolve(300, t0 + 5000, NoLookup) == kCurl);
    CHECK(procs.Resolve(300, t0 + 25000, NoLookup) == kChrome);
    CHECK(procs.Resolve(300, t0 + 15000, NoLookup).empty());
    CHECK(procs.Resolve(300, t0 + 10000 + ProcessTable::kSlackMs, NoLookup) == kCurl);  // a late event
  }
  {  // a start never seen: the OS lookup decides, and a NEWER owner is rejected
    ProcessTable procs;
    auto newer = [&](uint32_t, ProcInfo* p) { p->createMs = t0 + 60000; p->app = kChrome; return true; };
    CHECK(procs.Resolve(400, t0, newer).empty() && procs.reuseRejected() == 1);
    CHECK(procs.Resolve(400, t0 + 61000, newer) == kChrome);  // learned for its own events
    auto older = [&](uint32_t, ProcInfo* p) { p->createMs = t0 - 60000; p->app = kCurl; return true; };
    CHECK(procs.Resolve(401, t0, older) == kCurl);
    CHECK(procs.Resolve(402, t0, NoLookup).empty() && procs.unknownPid() == 1);
    CHECK(procs.Resolve(4, t0, older).empty() && procs.Resolve(0, t0, older).empty());  // System / Idle
  }
  {  // a start without a stop: the next start on that pid closes it
    ProcessTable procs;
    procs.Started(500, t0, kCurl);
    procs.Started(500, t0 + 1000, kChrome);
    CHECK(procs.Resolve(500, t0 + 500, NoLookup) == kCurl);
    CHECK(procs.Resolve(500, t0 + 2000, NoLookup) == kChrome);
  }
  {  // unknown owner / unusable path -> "~unattributed", never an app
    ProcessTable procs;
    procs.Started(600, t0 - 1000, "");                  // path not readable
    procs.Started(601, t0 - 1000, "C:\\Odd\\Path.exe");  // not normalised
    Meter m(&procs);
    m.OnEvent(Ev(600, 100, false, kRemote, kMe), t0, NetTag{2, 2}, local, NoLookup);
    m.OnEvent(Ev(601, 100, false, kRemote, kMe), t0, NetTag{2, 2}, local, NoLookup);
    m.OnEvent(Ev(602, 100, false, kRemote, kMe), t0, NetTag{2, 2}, local, NoLookup);
    m.RetryPending(t0 + Meter::kPendingMs, NoLookup);
    CHECK(m.stats().unattributedBytes == 300 && m.stats().attributedBytes == 0);
    UsageStore s;
    m.Flush(&s, t0 - kMinuteMs, t0 + kMinuteMs, true, "");
    const auto apps = s.AppsIn(Window{t0 - kHourMs, t0 + kHourMs});
    CHECK(apps.size() == 1 && apps[0] == kUnattributedApp);
  }
  {  // the start event after the first packets: bytes wait, then go to the right app
    ProcessTable procs;
    Meter m(&procs);
    m.OnEvent(Ev(800, 1000, false, kRemote, kMe), t0, NetTag{2, 2}, local, NoLookup);
    m.OnEvent(Ev(800, 500, true, kMe, kRemote), t0 + 10, NetTag{2, 2}, local, NoLookup);
    CHECK(m.pendingCount() == 1 && m.stats().attributedBytes == 0 && m.stats().unattributedBytes == 0);
    m.RetryPending(t0 + 100, NoLookup);  // still unknown, not expired
    CHECK(m.pendingCount() == 1);
    procs.Started(800, t0 - 30, kCurl);  // the (late) process start event
    m.RetryPending(t0 + 200, NoLookup);
    CHECK(m.pendingCount() == 0 && m.stats().pendingResolved == 1 && m.stats().attributedBytes == 1500);
    UsageStore s;
    m.Flush(&s, t0 - kMinuteMs, t0 + kMinuteMs, true, "");
    Rule r;
    r.id = "c";
    r.app = kCurl;
    r.limitBytes = kMB;
    const Usage u = s.Query(r, Window{(t0 / kBucketMs) * kBucketMs, t0 + kMinuteMs}, t0 + kMinuteMs);
    CHECK(u.up == 500 && u.down == 1000);
  }
  {  // never named: expires to ~unattributed; a pending aggregate spanning two owners is not split
    ProcessTable procs;
    Meter m(&procs);
    m.OnEvent(Ev(801, 700, false, kRemote, kMe), t0, NetTag{2, 2}, local, NoLookup);
    m.RetryPending(t0 + Meter::kPendingMs - 1, NoLookup);
    CHECK(m.pendingCount() == 1);
    m.RetryPending(t0 + Meter::kPendingMs, NoLookup);
    CHECK(m.pendingCount() == 0 && m.stats().unattributedBytes == 700 && m.stats().pendingExpired == 1);
    m.OnEvent(Ev(802, 100, false, kRemote, kMe), t0, NetTag{2, 2}, local, NoLookup);
    m.OnEvent(Ev(802, 100, false, kRemote, kMe), t0 + 5000, NetTag{2, 2}, local, NoLookup);
    procs.Started(802, t0 - 10, kCurl);
    procs.Stopped(802, t0 - 10, t0 + 1000);
    procs.Started(802, t0 + 2000, kChrome);
    m.RetryPending(t0 + 6000, NoLookup);
    CHECK(m.pendingCount() == 0 && m.stats().unattributedBytes == 900 && m.stats().attributedBytes == 0);
  }
  {  // a flush keeps young pending bytes waiting (they keep their own bucket)
    ProcessTable procs;
    Meter m(&procs);
    m.OnEvent(Ev(803, 100, false, kRemote, kMe), t0, NetTag{2, 2}, local, NoLookup);
    UsageStore s;
    m.Flush(&s, t0 - kMinuteMs, t0 + 1000, true, "");
    CHECK(m.pendingCount() == 1 && s.bucketCount() == 0);
  }
  {  // prune keeps live and recent instances only
    ProcessTable procs;
    procs.Started(700, t0, kCurl);
    procs.Stopped(700, t0, t0 + 1000);
    procs.Started(701, t0, kChrome);
    procs.Prune(t0 + 1000 + ProcessTable::kKeepExitedMs + 1);
    CHECK(procs.size() == 1 && procs.Resolve(701, t0 + 5, NoLookup) == kChrome);
  }
  {  // loss: the span is «at least»; a restarted session too
    LossSample a{true, 10, 2}, b{true, 10, 2}, c{true, 11, 2}, d{true, 0, 0}, x{false, 0, 0};
    std::string why;
    CHECK(SpanComplete(a, b, &why) && why.empty());
    CHECK(!SpanComplete(a, c, &why) && why == "etw-loss");
    CHECK(!SpanComplete(a, d, &why) && why == "etw-restarted");
    CHECK(!SpanComplete(x, b, &why) && why == "etw-unqueried");
    ProcessTable procs;
    procs.Started(100, t0 - kHourMs, kCurl);
    Meter m(&procs);
    m.OnEvent(Ev(100, 5000, false, kRemote, kMe), t0, NetTag{2, 2}, local, NoLookup);
    UsageStore s;
    m.Flush(&s, t0 - kHourMs, t0 + kMinuteMs, false, "etw-loss");
    Rule r;
    r.id = "c";
    r.app = kCurl;
    r.limitBytes = kMB;
    const Usage u = s.Query(r, Window{t0 - kHourMs, t0 + kMinuteMs}, t0 + kMinuteMs);
    CHECK(u.total() == 5000 && u.quality == Quality::kLowerBound);
  }
}

// ---------------------------------------------------------- store sources --
void SourceTests() {
  const int64_t d0 = U(2026, 12, 22);
  const int64_t now = d0 + 6 * kHourMs;
  Rule r;
  r.id = "r";
  r.app = kChrome;
  r.limitBytes = kGB;
  r.period = Period::kDaily;
  const Window w = periods::Day(now, kUtc);
  const NetTag eth{2, 2};
  {  // TUN path: ETW and the Ledger saw the SAME flow — counted once
    UsageStore s;
    s.Cover(Source::kEtw, d0, now, true);
    s.Cover(Source::kLedger, d0, now, true);
    s.Add(Source::kEtw, kChrome, d0 + kHourMs, eth, 100, 9000);
    s.Add(Source::kLedger, kChrome, d0 + kHourMs, eth, 90, 8800);
    const Usage u = s.Query(r, w, now);
    CHECK(u.total() == 9100 && u.quality == Quality::kExact && u.source == "etw");
  }
  {  // System Proxy: the app's proxied flows are local in ETW; the front adds them
    UsageStore s;
    s.Cover(Source::kEtw, d0, now, true);
    s.Cover(Source::kProxyFront, d0, now, true);
    s.Add(Source::kProxyFront, kChrome, d0 + kHourMs, eth, 50, 4000);  // via the proxy
    s.Add(Source::kEtw, kChrome, d0 + kHourMs, eth, 10, 1000);        // its UDP / direct flows
    const Usage u = s.Query(r, w, now);
    CHECK(u.total() == 5060 && u.quality == Quality::kExact && u.source == "etw+front");
  }
  {  // ETW off: the Ledger is a fallback lower bound, the front still adds
    UsageStore s;
    s.Cover(Source::kLedger, d0, now, true);
    s.Add(Source::kLedger, kChrome, d0 + kHourMs, eth, 0, 700);
    s.Add(Source::kProxyFront, kChrome, d0 + kHourMs, eth, 0, 300);
    const Usage u = s.Query(r, w, now);
    CHECK(u.total() == 1000 && u.quality == Quality::kLowerBound && u.source == "ledger+front");
  }
  {  // a v1 document (S1) still loads into v2
    UsageStore v1;
    v1.Cover(Source::kEtw, d0, now, true);
    v1.Add(Source::kEtw, kChrome, d0 + kHourMs, eth, 1, 2);
    std::string text = v1.Serialize();
    // rewrite the header to v1 and recompute the checksum the way a v1 build wrote it
    text = text.substr(0, text.rfind("END\t"));
    text.replace(text.find("\t2\n"), 3, "\t1\n");
    uint64_t h = 1469598103934665603ull;
    for (unsigned char ch : text) { h ^= ch; h *= 1099511628211ull; }
    char sum[40];
    std::snprintf(sum, sizeof(sum), "END\t%016llx\n", static_cast<unsigned long long>(h));
    text += sum;
    UsageStore b;
    bool newer = true;
    CHECK(b.Deserialize(text, &newer) && !newer && b.Query(r, w, now).total() == 3);
  }
}

}  // namespace

// S3.9 cap watch: a running count of unrecorded attributed bytes per watched
// app; one hit per crossing; a flush (record) restarts the counts
void CapWatchTests() {
  {
    CapWatch w;
    CHECK(w.empty() && !w.Add("c:\\a.exe", 100));
    w.Set({{"c:\\a.exe", 1000}, {"c:\\b.exe", 0}});
    CHECK(w.size() == 1);  // a zero headroom is not watched (already at the cap)
    CHECK(!w.Add("c:\\a.exe", 600) && !w.hit());
    CHECK(!w.Add("c:\\z.exe", 5000) && !w.hit());  // unwatched app
    CHECK(w.Add("c:\\a.exe", 400) && w.hit());     // the crossing: one wake
    CHECK(!w.Add("c:\\a.exe", 400) && w.hit());    // no second wake
    w.Recorded();
    CHECK(!w.hit() && !w.Add("c:\\a.exe", 999));
    // a smaller headroom from the planner, counts kept since the same record
    w.Set({{"c:\\a.exe", 500}});
    CHECK(w.hit() && w.hits() == 2);
    w.Set({});
    CHECK(w.empty() && !w.hit());
  }
  {  // fed by the meter: attributed bytes only; overhead / unattributed never
    const int64_t t0 = U(2026, 12, 22, 10);
    LocalAddrs local;
    local.Set({{10, 0, 0, 5}});
    ProcessTable procs;
    procs.Started(100, t0 - kHourMs, kCurl);
    procs.Started(200, t0 - kHourMs, kAethone);
    Meter m(&procs);
    m.SetOverheadApps({kAethone});
    m.watch().Set({{kCurl, 10000}, {kAethone, 10}});
    const NetTag wifi{1, 2};
    m.OnEvent(Ev(200, 8000, false, kRemote, kMe), t0, wifi, local, NoLookup);  // overhead: not counted
    m.OnEvent(Ev(300, 50000, false, kRemote, kMe), t0, wifi, local, NoLookup);  // unknown pid: pending, not counted
    m.OnEvent(Ev(100, 9999, false, kLoop, kLoop), t0, wifi, local, NoLookup);  // local: not counted
    CHECK(!m.watch().hit());
    m.OnEvent(Ev(100, 6000, false, kRemote, kMe), t0 + 1, wifi, local, NoLookup);
    CHECK(!m.watch().hit());
    m.OnEvent(Ev(100, 300, true, kMe, kRemote), t0 + 2, wifi, local, NoLookup);
    m.OnEvent(Ev(100, 3700, false, kRemote, kMe), t0 + 3, wifi, local, NoLookup);
    CHECK(m.watch().hit());  // 6000 + 300 + 3700 = 10000 unrecorded bytes
    UsageStore s;
    m.Flush(&s, t0 - kHourMs, t0 + kMinuteMs, true, "");
    CHECK(!m.watch().hit() && m.watch().size() == 2);  // recorded: counts restart
  }
  // ---- S3.9.1 edge cases ----
  {  // a tiny headroom: the first byte is the crossing; a negative one is ignored
    CapWatch w;
    w.Set({{"c:\\a.exe", 1}, {"c:\\b.exe", -5}});
    CHECK(w.size() == 1 && !w.Add("c:\\a.exe", 0) && w.Add("c:\\a.exe", 1) && w.hit() && w.hits() == 1);
  }
  {  // several crossings (several apps / thresholds) before one record: one wake
    CapWatch w;
    w.Set({{"c:\\a.exe", 100}, {"c:\\b.exe", 100}});
    CHECK(w.Add("c:\\a.exe", 150) && !w.Add("c:\\b.exe", 150) && !w.Add("c:\\a.exe", 500));
    CHECK(w.hits() == 1);
    w.Recorded();
    CHECK(!w.hit() && w.Add("c:\\b.exe", 100) && w.hits() == 2);
  }
  {  // the headroom changes while a hit is pending: a larger headroom clears it,
     // dropping the app clears it, a smaller one (re)sets it — counts are kept
    CapWatch w;
    w.Set({{"c:\\a.exe", 100}});
    CHECK(w.Add("c:\\a.exe", 120) && w.hit());
    w.Set({{"c:\\a.exe", 1000}});
    CHECK(!w.hit());
    CHECK(!w.Add("c:\\a.exe", 800) && w.Add("c:\\a.exe", 80) && w.hit());  // 120 + 800 + 80 = 1000
    w.Set({{"c:\\z.exe", 10}});
    CHECK(!w.hit() && !w.Add("c:\\a.exe", 5000));  // no longer watched
    w.Set({{"c:\\a.exe", 10}});
    CHECK(!w.hit());  // its count restarted when it left the watch (never over-counted)
  }
  {  // late process info: bytes of a pid not known yet wait (not counted); once
     // the start event names the owner they are booked AND counted then
    const int64_t t0 = U(2026, 12, 22, 10);
    LocalAddrs local;
    local.Set({{10, 0, 0, 5}});
    ProcessTable procs;
    Meter m(&procs);
    m.watch().Set({{kCurl, 10000}});
    const NetTag wifi{1, 2};
    m.OnEvent(Ev(300, 12000, false, kRemote, kMe), t0, wifi, local, NoLookup);
    CHECK(!m.watch().hit() && m.pendingCount() == 1);
    procs.Started(300, t0 - 100, kCurl);
    m.RetryPending(t0 + 50, NoLookup);
    CHECK(m.watch().hit() && m.pendingCount() == 0);
  }
  {  // pid reuse: the pid's current owner started AFTER the bytes — never
     // charged to it, never counted toward its cap; unknown owners expire to
     // "~unattributed", which is never watched
    const int64_t t0 = U(2026, 12, 22, 10);
    LocalAddrs local;
    local.Set({{10, 0, 0, 5}});
    ProcessTable procs;
    procs.Started(400, t0 + 5000, kCurl);  // created after the event below
    Meter m(&procs);
    m.watch().Set({{kCurl, 1000}, {kUnattributedApp, 1}});
    const NetTag wifi{1, 2};
    m.OnEvent(Ev(400, 9000, false, kRemote, kMe), t0, wifi, local, NoLookup);
    m.OnEvent(Ev(401, 9000, false, kRemote, kMe), t0, wifi, local, NoLookup);
    m.RetryPending(t0 + Meter::kPendingMs + 1, NoLookup);
    CHECK(!m.watch().hit());
    CHECK(m.stats().attributedBytes == 0 && m.stats().unattributedBytes == 18000);
  }
}

int main() {
  CapWatchTests();
  NetTests();
  TzTests();
  MeterTests();
  SourceTests();
  std::printf("sdm_s2_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
