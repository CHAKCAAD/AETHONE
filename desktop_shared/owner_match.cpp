// owner_match.cpp — see owner_match.h.
#include "owner_match.h"

#include <cstring>

namespace aethone {
namespace winnet {

namespace {

size_t Len(int family) { return family == 6 ? 16u : 4u; }

bool IsZero(const uint8_t* a, size_t n) {
  for (size_t i = 0; i < n; ++i) {
    if (a[i] != 0) return false;
  }
  return true;
}

// folds one more candidate PID: 0 = none yet, UINT32_MAX = ambiguous
void Fold(uint32_t* acc, uint32_t pid) {
  if (*acc == 0) *acc = pid;
  else if (*acc != pid) *acc = UINT32_MAX;
}

}  // namespace

uint32_t UniqueOwner(const std::vector<OwnerRow>& rows, bool tcp, int family, const uint8_t* addr, uint16_t localPort,
                     uint16_t remotePort, bool allowWildcard) {
  if (addr == nullptr || (family != 4 && family != 6)) return 0;
  const size_t n = Len(family);
  uint32_t exact = 0, wildcard = 0;
  for (const OwnerRow& r : rows) {
    if (r.family != family || r.localPort != localPort || r.pid == 0) continue;
    if (tcp) {
      if (r.listen) continue;
      if (remotePort != 0 && r.remotePort != remotePort) continue;
      if (std::memcmp(r.addr, addr, n) != 0) continue;
      Fold(&exact, r.pid);
    } else if (std::memcmp(r.addr, addr, n) == 0) {
      Fold(&exact, r.pid);
    } else if (IsZero(r.addr, n)) {
      Fold(&wildcard, r.pid);
    }
  }
  if (exact != 0) return exact == UINT32_MAX ? 0 : exact;
  if (tcp || !allowWildcard) return 0;
  return wildcard == UINT32_MAX ? 0 : wildcard;
}

void MappedV4(const uint8_t v4[4], uint8_t out[16]) {
  std::memset(out, 0, 16);
  out[10] = 0xff;
  out[11] = 0xff;
  std::memcpy(out + 12, v4, 4);
}

uint32_t CombineOwners(uint32_t a, uint32_t b) {
  if (a == 0) return b;
  if (b == 0 || a == b) return a;
  return 0;
}

bool StrictRereadOnMiss(int64_t snapshotReadStartUs, int64_t askedAtUs) {
  return snapshotReadStartUs < askedAtUs;
}

}  // namespace winnet
}  // namespace aethone
