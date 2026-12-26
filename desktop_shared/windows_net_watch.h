// windows_net_watch.h — Windows parity phase 3: the settled network-change
// watcher (the Android NetworkWatch.kt twin) feeding onNetworkEvent.
//
// NotifyIpInterfaceChange + NotifyRouteChange2 (IPv4/IPv6) only WAKE a
// worker; after 1.5 s of quiet it snapshots the underlying network
// (windows_env ReadSnapshot), classifies against the previous snapshot
// (net_watch_text Classify) and calls the sink with the event JSON. Our
// own Wintun adapter is ignored by the snapshot, so a TUN start/stop never
// reads as a network change. A rate gate caps a notification storm at
// 6 events / 10 s. Event-driven: no polling, no thread when stopped.
#pragma once

#include <functional>
#include <string>

namespace aethone {
namespace winnetwatch {

using Sink = std::function<void(const std::string& eventJson)>;

// Idempotent; the sink runs on the watcher's worker thread.
bool Start(const std::string& filesDir, Sink sink, std::string* err);
void Stop();

}  // namespace winnetwatch
}  // namespace aethone
