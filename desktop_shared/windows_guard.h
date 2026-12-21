// windows_guard.h — Windows Kill Switch, option D (docs/windows-killswitch.md):
// the guard_plan rows applied as WFP filters in ONE DYNAMIC session owned by
// this process. Dynamic = the Base Filtering Engine deletes every object the
// moment the session handle closes OR the process dies (crash, kill): the
// guard can never outlive AETHONE, so it cannot lock a machine out.
//
// * Arm: one transaction (sublayer + every row) — all or nothing. A failure
//   leaves NO object behind and returns the reason; callers must then refuse
//   to report a protected connection.
// * SetTun: swaps the TUN permit rows in one transaction (reconnect /
//   failover keep the guard; between TUNs the plan is a full hold).
// * A watcher thread verifies the sublayer every 2 s. If BFE restarted (the
//   dynamic session died with it) the guard is LOST: reported as such
//   (`lost` + reason) and re-armed as soon as BFE answers again.
// * Release: closes the session (BFE removes everything).
#pragma once

#include <cstdint>
#include <string>

#include "guard_plan.h"

namespace aethone {
namespace winguard {

bool Arm(const guard::Config& config, std::string* err);
bool SetTun(uint64_t luid, std::string* err);  // 0 = hold (no TUN permit)
void Release();
bool Armed();
// {"armed","lost","tun","filters","rearms","lastError","bfe"}
std::string StatusJson();

// Test / diagnostics: how many WFP filters in the system belong to the
// AETHONE guard sublayer, and whether the sublayer exists (fresh session).
int CountOwnFilters(bool* sublayerExists);

// The LUID of an interface index (0 when unknown).
uint64_t LuidOfIndex(uint32_t ifIndex);

}  // namespace winguard
}  // namespace aethone
