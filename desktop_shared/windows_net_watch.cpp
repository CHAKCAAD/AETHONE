// windows_net_watch.cpp — see windows_net_watch.h.
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>

#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>

#include "net_watch_text.h"
#include "windows_env.h"
#include "windows_net_watch.h"

namespace aethone {
namespace winnetwatch {

namespace {

std::mutex g_mu;
std::condition_variable g_cv;
bool g_running = false;
bool g_dirty = false;
std::chrono::steady_clock::time_point g_last_poke;
std::thread g_worker;
HANDLE g_if_handle = nullptr;
HANDLE g_route_handle = nullptr;
Sink g_sink;
std::string g_files;

constexpr auto kSettle = std::chrono::milliseconds(1500);

void Poke() {
  {
    std::lock_guard<std::mutex> lock(g_mu);
    g_dirty = true;
    g_last_poke = std::chrono::steady_clock::now();
  }
  g_cv.notify_all();
}

VOID WINAPI OnIf(PVOID, PMIB_IPINTERFACE_ROW, MIB_NOTIFICATION_TYPE) { Poke(); }
VOID WINAPI OnRoute(PVOID, PMIB_IPFORWARD_ROW2 row, MIB_NOTIFICATION_TYPE) {
  // Only default-route changes matter (zeptun's 0/1 + 128/1 split routes
  // are /1, never /0).
  if (row == nullptr || row->DestinationPrefix.PrefixLength == 0) Poke();
}

void Worker() {
  netwatch::Snapshot prev;
  winenv::ReadSnapshot(g_files, &prev);
  netwatch::RateGate gate(6, 10000);
  std::unique_lock<std::mutex> lock(g_mu);
  while (g_running) {
    g_cv.wait(lock, [] { return !g_running || g_dirty; });
    if (!g_running) break;
    // Settle: wait until no notification arrived for kSettle.
    while (g_running) {
      const auto due = g_last_poke + kSettle;
      if (g_cv.wait_until(lock, due, [&] { return !g_running || g_last_poke + kSettle > due; })) {
        if (!g_running) break;
        continue;  // a newer poke moved the deadline
      }
      break;
    }
    if (!g_running) break;
    g_dirty = false;
    lock.unlock();
    netwatch::Snapshot cur;
    winenv::ReadSnapshot(g_files, &cur);
    const std::string change = netwatch::Classify(prev, cur);
    prev = cur;
    const long long now = static_cast<long long>(GetTickCount64());
    if (!change.empty() && gate.Allow(now) && g_sink) {
      g_sink(netwatch::EventJson(change, cur));
    }
    lock.lock();
  }
}

}  // namespace

bool Start(const std::string& filesDir, Sink sink, std::string* err) {
  std::lock_guard<std::mutex> lock(g_mu);
  if (g_running) return true;
  g_files = filesDir;
  g_sink = std::move(sink);
  if (NotifyIpInterfaceChange(AF_UNSPEC, &OnIf, nullptr, FALSE, &g_if_handle) != NO_ERROR) {
    g_if_handle = nullptr;
    if (err) *err = "NotifyIpInterfaceChange failed";
    return false;
  }
  if (NotifyRouteChange2(AF_UNSPEC, &OnRoute, nullptr, FALSE, &g_route_handle) != NO_ERROR) {
    g_route_handle = nullptr;  // interface changes alone still cover most cases
  }
  g_running = true;
  g_dirty = false;
  g_worker = std::thread(Worker);
  return true;
}

void Stop() {
  HANDLE ifh = nullptr, rh = nullptr;
  {
    std::lock_guard<std::mutex> lock(g_mu);
    if (!g_running) return;
    g_running = false;
    ifh = g_if_handle;
    rh = g_route_handle;
    g_if_handle = g_route_handle = nullptr;
  }
  // Cancel BEFORE joining: CancelMibChangeNotify2 waits for running
  // callbacks, which only take g_mu briefly (never while it is held here).
  if (ifh) CancelMibChangeNotify2(ifh);
  if (rh) CancelMibChangeNotify2(rh);
  g_cv.notify_all();
  if (g_worker.joinable()) g_worker.join();
  std::lock_guard<std::mutex> lock(g_mu);
  g_sink = nullptr;
}

}  // namespace winnetwatch
}  // namespace aethone
