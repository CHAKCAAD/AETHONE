// Host tests of the strict owner match (owner_match.cpp).
#include <cstdio>
#include <cstring>
#include <string>

#include "../owner_match.h"

using namespace aethone::winnet;

namespace {
int g_fail = 0, g_pass = 0;
void Check(bool ok, const char* what, int line) {
  if (ok) ++g_pass;
  else { ++g_fail; std::printf("FAIL line %d: %s\n", line, what); }
}
#define CHECK(c) Check((c), #c, __LINE__)

OwnerRow R(int fam, const uint8_t* a, uint16_t lp, uint16_t rp, uint32_t pid, bool listen = false) {
  OwnerRow r;
  r.family = static_cast<uint8_t>(fam);
  std::memcpy(r.addr, a, fam == 6 ? 16 : 4);
  r.localPort = lp;
  r.remotePort = rp;
  r.pid = pid;
  r.listen = listen;
  return r;
}
const uint8_t kTun4[4] = {172, 19, 0, 1};
const uint8_t kAny4[4] = {0, 0, 0, 0};
const uint8_t kTun6[16] = {0xfd, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
const uint8_t kOther6[16] = {0xfd, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2};
const uint8_t kAny6[16] = {};
}  // namespace

int main() {
  // TCP v4: unique row
  std::vector<OwnerRow> t = {R(4, kTun4, 50000, 443, 100), R(4, kTun4, 50001, 443, 200)};
  CHECK(UniqueOwner(t, true, 4, kTun4, 50000, 443) == 100);
  CHECK(UniqueOwner(t, true, 4, kTun4, 50000, 0) == 100);
  CHECK(UniqueOwner(t, true, 4, kTun4, 50000, 80) == 0);  // remote port mismatch
  // TIME_WAIT (pid 0) row next to the live one: the live one answers
  t.push_back(R(4, kTun4, 50000, 443, 0));
  CHECK(UniqueOwner(t, true, 4, kTun4, 50000, 443) == 100);
  // LISTEN never answers
  std::vector<OwnerRow> l = {R(4, kTun4, 8080, 0, 300, true)};
  CHECK(UniqueOwner(l, true, 4, kTun4, 8080, 0) == 0);
  // two processes on the same tuple (handle inheritance): ambiguous
  t.push_back(R(4, kTun4, 50000, 443, 101));
  CHECK(UniqueOwner(t, true, 4, kTun4, 50000, 443) == 0);
  // the same pid twice is still unique
  std::vector<OwnerRow> d = {R(4, kTun4, 1, 2, 5), R(4, kTun4, 1, 2, 5)};
  CHECK(UniqueOwner(d, true, 4, kTun4, 1, 2) == 5);
  // UDP: exact beats wildcard; shared wildcard = ambiguous
  std::vector<OwnerRow> u = {R(4, kAny4, 5353, 0, 10), R(4, kTun4, 5353, 0, 11)};
  CHECK(UniqueOwner(u, false, 4, kTun4, 5353, 0) == 11);
  std::vector<OwnerRow> u2 = {R(4, kAny4, 5353, 0, 10)};
  CHECK(UniqueOwner(u2, false, 4, kTun4, 5353, 0) == 10);
  u2.push_back(R(4, kAny4, 5353, 0, 12));  // SO_REUSEADDR
  CHECK(UniqueOwner(u2, false, 4, kTun4, 5353, 0) == 0);
  // TCP never takes a wildcard row
  std::vector<OwnerRow> tw = {R(4, kAny4, 7000, 443, 10)};
  CHECK(UniqueOwner(tw, true, 4, kTun4, 7000, 443) == 0);
  // IPv6
  std::vector<OwnerRow> s6 = {R(6, kTun6, 40000, 443, 70), R(6, kOther6, 40000, 443, 71)};
  CHECK(UniqueOwner(s6, true, 6, kTun6, 40000, 443) == 70);
  CHECK(UniqueOwner(s6, true, 6, kOther6, 40000, 443) == 71);
  std::vector<OwnerRow> u6 = {R(6, kAny6, 3478, 0, 80)};
  CHECK(UniqueOwner(u6, false, 6, kTun6, 3478, 0) == 80);
  // families never cross: a v6 [::] socket does not answer a v4 flow
  CHECK(UniqueOwner(u6, false, 4, kTun4, 3478, 0) == 0);
  std::vector<OwnerRow> v4only = {R(4, kTun4, 40000, 443, 90)};
  CHECK(UniqueOwner(v4only, true, 6, kTun6, 40000, 443) == 0);
  // dual-stack: an IPv4 flow owned by a v6 socket (v4-mapped row)
  uint8_t mapped[16];
  MappedV4(kTun4, mapped);
  CHECK(mapped[10] == 0xff && mapped[11] == 0xff && mapped[12] == 172 && mapped[15] == 1);
  std::vector<OwnerRow> ds = {R(6, mapped, 51000, 443, 55)};
  CHECK(UniqueOwner(ds, true, 6, mapped, 51000, 443, false) == 55);
  // a [::] wildcard (could be v6-only) never answers a mapped v4 query
  std::vector<OwnerRow> ws = {R(6, kAny6, 5000, 0, 56)};
  CHECK(UniqueOwner(ws, false, 6, mapped, 5000, 0, false) == 0);
  CHECK(UniqueOwner(ws, false, 6, mapped, 5000, 0, true) == 56);
  CHECK(CombineOwners(0, 7) == 7 && CombineOwners(7, 0) == 7 && CombineOwners(7, 7) == 7);
  CHECK(CombineOwners(7, 8) == 0);  // v4 row and mapped row disagree: unknown
  // S3.9.1: a miss in a snapshot older than the question re-reads (the
  // socket may postdate it); a snapshot read at / after the question does not
  CHECK(StrictRereadOnMiss(1000, 1001));
  CHECK(StrictRereadOnMiss(INT64_MIN / 2, 5));  // never read yet
  CHECK(!StrictRereadOnMiss(1001, 1001));
  CHECK(!StrictRereadOnMiss(1002, 1001));
  // 10 us after the last read is still a re-read (the old 40 ms TTL answered
  // "unknown" here, fail-open, for a socket opened after the read)
  CHECK(StrictRereadOnMiss(1000, 1010));
  // bad input
  CHECK(UniqueOwner(s6, true, 5, kTun6, 40000, 443) == 0);
  CHECK(UniqueOwner(s6, true, 6, nullptr, 40000, 443) == 0);
  std::printf("owner_match_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
