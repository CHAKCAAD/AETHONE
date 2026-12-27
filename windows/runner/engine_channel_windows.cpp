// engine_channel_windows.cpp — the `aethone/engine` MethodChannel for the
// Win32 runner (v4.36 desktop round). One thin adapter over desktop_shared:
// the exact surface MainActivity.kt hosts on Android, method for method, so
// lib/connection/platform_engine_adapter.dart runs unchanged.
//
// Registered from FlutterWindow::OnCreate right after RegisterPlugins() —
// the same ordering as Android's configureFlutterEngine.
//
// v4.36h: rewritten for the 3.47 C++ embedding. The old convenience accessors
// (IsInt/IntValue/IsBool/BoolValue/IsMap) are gone from EncodableValue, and
// the local `EncodableMap = std::map<std::string, …>` alias never matched the
// engine's `EncodableMap = std::map<EncodableValue, EncodableValue>` — so the
// file had never actually compiled on a hosted runner. The engine headers
// bless exactly one access pattern (see encodable_value.h):
//   std::holds_alternative<T>(value) / std::get<T>(value)
// LongValue() covers both int32_t and int64_t (Dart ints arrive as either).
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <commdlg.h>

#include <cstdint>
#include <cstdio>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <thread>
#include <utility>
#include <variant>
#include <vector>

#include "desktop_shared/app_icon_windows.h"
#include "desktop_shared/desktop_engine.h"
#include "desktop_shared/route_policy.h"
#include "desktop_shared/windows_env.h"
#include "desktop_shared/windows_net_watch.h"
#include "desktop_shared/lantern_windows.h"
#include "desktop_shared/telegram_proxy_windows.h"
#include "engine_channel_windows.h"
#include "tray_icon_windows.h"

namespace {

flutter::MethodChannel<flutter::EncodableValue>* g_channel = nullptr;

// Map lookup by string key — EncodableMap keys are EncodableValue, so the
// key is constructed rather than converted.
const flutter::EncodableValue* ArgValue(const flutter::EncodableMap& args,
                                        const char* key) {
  const auto it = args.find(flutter::EncodableValue(key));
  return it == args.end() ? nullptr : &it->second;
}

int ArgInt(const flutter::EncodableMap& args, const char* key, int fallback) {
  const flutter::EncodableValue* v = ArgValue(args, key);
  if (v == nullptr) return fallback;
  if (std::holds_alternative<int32_t>(*v) ||
      std::holds_alternative<int64_t>(*v)) {
    return static_cast<int>(v->LongValue());
  }
  return fallback;
}

bool ArgBool(const flutter::EncodableMap& args, const char* key,
             bool fallback) {
  const flutter::EncodableValue* v = ArgValue(args, key);
  if (v == nullptr) return fallback;
  if (std::holds_alternative<bool>(*v)) return std::get<bool>(*v);
  return fallback;
}

// Outgoing map setters (EncodableValue's conversion constructors are
// explicit in 3.47 — every value is direct-initialized with its exact type).
void SetStr(flutter::EncodableMap& m, const char* key, std::string value) {
  m[flutter::EncodableValue(key)] =
      flutter::EncodableValue(std::move(value));
}
void SetInt(flutter::EncodableMap& m, const char* key, int64_t value) {
  m[flutter::EncodableValue(key)] = flutter::EncodableValue(value);
}
void SetBool(flutter::EncodableMap& m, const char* key, bool value) {
  m[flutter::EncodableValue(key)] = flutter::EncodableValue(value);
}

// SDM S3.5 — byte counts and epoch-ms times need the full 64 bits.
int64_t ArgInt64(const flutter::EncodableMap& args, const char* key, int64_t fallback) {
  const flutter::EncodableValue* v = ArgValue(args, key);
  if (v == nullptr) return fallback;
  if (std::holds_alternative<int32_t>(*v) || std::holds_alternative<int64_t>(*v)) return v->LongValue();
  return fallback;
}

// r31 — string args arrive as UTF-8 std::string; the tray draws UTF-16.
std::string ArgString(const flutter::EncodableMap& args, const char* key) {
  const flutter::EncodableValue* v = ArgValue(args, key);
  if (v == nullptr || !std::holds_alternative<std::string>(*v)) return "";
  return std::get<std::string>(*v);
}


// Windows parity — a list of strings argument (appTunnelApps).
std::vector<std::string> ArgStringList(const flutter::EncodableMap& args,
                                       const char* key) {
  std::vector<std::string> out;
  const flutter::EncodableValue* v = ArgValue(args, key);
  if (v == nullptr || !std::holds_alternative<flutter::EncodableList>(*v)) {
    return out;
  }
  for (const auto& item : std::get<flutter::EncodableList>(*v)) {
    if (std::holds_alternative<std::string>(item)) {
      out.push_back(std::get<std::string>(item));
    }
  }
  return out;
}

// Windows parity — the routing status (JSON from the engine layer) as the
// channel map the Dart side already reads on Android.
flutter::EncodableValue JsonToEncodable(const aethone::routing::Json& j) {
  using aethone::routing::Json;
  switch (j.type) {
    case Json::Type::kNull:
      return flutter::EncodableValue();
    case Json::Type::kBool:
      return flutter::EncodableValue(j.b);
    case Json::Type::kNumber:
      return flutter::EncodableValue(static_cast<int64_t>(j.n));
    case Json::Type::kString:
      return flutter::EncodableValue(j.s);
    case Json::Type::kArray: {
      flutter::EncodableList list;
      for (const auto& e : j.arr) list.push_back(JsonToEncodable(e));
      return flutter::EncodableValue(list);
    }
    case Json::Type::kObject: {
      flutter::EncodableMap map;
      for (const auto& kv : j.obj) {
        map[flutter::EncodableValue(kv.first)] = JsonToEncodable(kv.second);
      }
      return flutter::EncodableValue(map);
    }
  }
  return flutter::EncodableValue();
}

// A JSON object from the engine layer as a channel map ({} on failure).
flutter::EncodableMap JsonMap(const std::string& json) {
  aethone::routing::Json j;
  if (aethone::routing::ParseJson(json, &j)) {
    const flutter::EncodableValue v = JsonToEncodable(j);
    if (std::holds_alternative<flutter::EncodableMap>(v)) {
      return std::get<flutter::EncodableMap>(v);
    }
  }
  return flutter::EncodableMap();
}

flutter::EncodableMap RoutingStatusMap() {
  aethone::routing::Json j;
  if (aethone::routing::ParseJson(aethone::RoutingStatusJson(), &j)) {
    const flutter::EncodableValue v = JsonToEncodable(j);
    if (std::holds_alternative<flutter::EncodableMap>(v)) {
      return std::get<flutter::EncodableMap>(v);
    }
  }
  return flutter::EncodableMap();
}

// The session's routing policy from a start's args (startVpn and the
// System Proxy mode's setSystemProxy carry the same keys as Android).
void ApplyRoutingArgs(const flutter::EncodableMap& args, int defaultPort) {
  aethone::SetRoutingConfig(ArgString(args, "hybridRouting"),
                            ArgString(args, "appTunnelMode"),
                            ArgStringList(args, "appTunnelApps"), defaultPort);
}

std::wstring Widen(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int need = MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                       static_cast<int>(s.size()), nullptr, 0);
  if (need <= 0) return std::wstring();
  std::wstring w(static_cast<size_t>(need), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0],
                      need);
  return w;
}

// 0xAARRGGBB (Dart Color.toARGB32) -> COLORREF (0x00BBGGRR).
COLORREF ArgColor(const flutter::EncodableMap& args, const char* key,
                  COLORREF fallback) {
  const flutter::EncodableValue* v = ArgValue(args, key);
  if (v == nullptr || !(std::holds_alternative<int32_t>(*v) ||
                        std::holds_alternative<int64_t>(*v))) {
    return fallback;
  }
  const uint32_t argb = static_cast<uint32_t>(v->LongValue());
  return RGB((argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF);
}

// Emits one tunnel event (the EngineBridge.emit twin). All handlers run on
// the Win32 message loop thread — the same single-thread discipline.
void Emit(const char* event, int port, const char* reason, int session) {
  if (g_channel == nullptr) return;
  flutter::EncodableMap args;
  SetStr(args, "event", event);
  SetInt(args, "port", port);
  if (reason != nullptr) {
    SetStr(args, "reason", reason);
  }
  SetInt(args, "session", session);
  g_channel->InvokeMethod(
      "onTunnelEvent",
      std::make_unique<flutter::EncodableValue>(args));
}

// v4.40 — the window/tray events (no payload; the Dart layer owns the
// decision logic). onWindowCloseRequested: the close button was clicked —
// Dart shows the owner's ask-dialog (close vs tray, with the remember
// checkbox) and answers with window.hide / window.quit. onTrayToggle-
// Connection: the «قطع و وصل اتصال» tray entry was picked — Dart toggles
// the connection from whatever the session state is.
bool EmitWindowEvent(const char* method) {
  if (g_channel == nullptr) return false;
  g_channel->InvokeMethod(method, nullptr);
  return true;
}

HWND g_main_window = nullptr;

void EmitTrayToggle() { EmitWindowEvent("onTrayToggleConnection"); }

// ---- r32 Lantern: blocking work off the platform thread ------------------
// The Lantern sidecar's start/stop/control block for seconds (a graceful
// stop waits up to 5 s, /ping up to ~60 s). They run on a worker thread;
// the reply hops back to the platform thread through a message-only window
// (the runner's message loop dispatches it), because a MethodResult must
// be answered on the platform thread — the Kotlin runOnUiThread twin.
constexpr UINT kRunOnPlatformThread = WM_APP + 0x4C;
HWND g_dispatch_window = nullptr;

LRESULT CALLBACK DispatchWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                 LPARAM lparam) {
  if (msg == kRunOnPlatformThread) {
    std::unique_ptr<std::function<void()>> task(
        reinterpret_cast<std::function<void()>*>(lparam));
    if (task && *task) (*task)();
    return 0;
  }
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

void EnsureDispatchWindow() {
  if (g_dispatch_window != nullptr) return;
  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = DispatchWndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = L"AethoneEngineDispatch";
  RegisterClassExW(&wc);  // a second registration fails harmlessly
  g_dispatch_window =
      CreateWindowExW(0, L"AethoneEngineDispatch", L"", 0, 0, 0, 0, 0,
                      HWND_MESSAGE, nullptr, wc.hInstance, nullptr);
}

using SharedResult =
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>;

// Runs `work` on a worker thread; `work` returns the function that answers
// on the platform thread. Without a dispatch window (never expected) the
// work runs inline so the call is still answered.
void RunOffPlatformThread(std::function<std::function<void()>()> work) {
  if (g_dispatch_window == nullptr) {
    work()();
    return;
  }
  const HWND target = g_dispatch_window;
  std::thread([target, work = std::move(work)]() {
    auto* answer = new std::function<void()>(work());
    if (!PostMessageW(target, kRunOnPlatformThread, 0,
                      reinterpret_cast<LPARAM>(answer))) {
      delete answer;  // the window is gone: the process is exiting
    }
  }).detach();
}

// Kill Switch stage 2 — the protectionStatus map (the Android
// AethoneVpnService.protection() keys; lib/connection/protection_channel.dart
// ProtectionStatus.fromMap). alwaysOn / lockdown do not exist on Windows:
// null = unknown, never guessed.
flutter::EncodableValue ProtectionMap() {
  const aethone::ProtectionInfo p = aethone::ReadProtection();
  flutter::EncodableMap out;
  SetStr(out, "state", p.state);
  SetBool(out, "killSwitch", p.killSwitch);
  SetStr(out, "killSwitchSource", p.killSwitchSource);
  SetBool(out, "tunSession", p.tunSession);
  SetBool(out, "tunHold", p.tunHold);
  SetBool(out, "tunHoldUnverified", false);
  SetBool(out, "consentLost", false);
  SetInt(out, "holdAdoptions", 0);
  SetStr(out, "systemExclusions", "off");
  out[flutter::EncodableValue("alwaysOn")] = flutter::EncodableValue();
  out[flutter::EncodableValue("lockdown")] = flutter::EncodableValue();
  SetStr(out, "level", p.level);
  if (p.holdReason.empty()) {
    out[flutter::EncodableValue("holdReason")] = flutter::EncodableValue();
  } else {
    SetStr(out, "holdReason", p.holdReason);
  }
  // Windows-only extras: the guard's own state and the honest error.
  SetStr(out, "guard", p.guard);
  SetBool(out, "guardLost", p.lost);
  if (!p.error.empty()) SetStr(out, "error", p.error);
  SetStr(out, "platform", "windows");
  return flutter::EncodableValue(out);
}

void HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& name = call.method_name();
  const flutter::EncodableValue* raw_args = call.arguments();
  flutter::EncodableMap args;
  if (raw_args != nullptr &&
      std::holds_alternative<flutter::EncodableMap>(*raw_args)) {
    args = std::get<flutter::EncodableMap>(*raw_args);
  }

  if (name == "paths") {
    const aethone::DesktopPaths& p = aethone::Paths();
    flutter::EncodableMap out;
    SetStr(out, "filesDir", p.filesDir);
    // The Dart layer builds `<nativeLibraryDir>/liblyrebird.so` when the
    // explicit paths are absent — keep pointing it somewhere honest even
    // though the desktop always answers the explicit fields below.
    SetStr(out, "nativeLibraryDir", p.exeDir);
    SetStr(out, "lyrebirdPath", p.lyrebirdBin);
    SetStr(out, "psiphonPath", p.psiphonBin);
    SetStr(out, "lanternPath", p.lanternBin);
    // «Tor over WARP» — the bundled tor.exe the Dart side supervises.
    SetStr(out, "torPath", p.torBin);
    result->Success(flutter::EncodableValue(out));
    return;
  }
  // ---- r32: the Lantern sidecar (MainActivity.kt "lantern*" twins) ----
  if (name == "lanternStart") {
    aethone::lantern::WinStartOptions o;
    o.port = ArgInt(args, "port", 1822);
    o.dataDir = ArgString(args, "dataDir");
    o.locale = ArgString(args, "locale");
    o.connectTimeout = ArgInt(args, "connectTimeout", 180);
    o.location = ArgString(args, "location");
    o.routesFile = ArgString(args, "routesFile");
    o.socksAuthFile = ArgString(args, "socksAuthFile");
    // S3.10 (item 16) — «Lantern over WARP» on Windows (was ignored).
    o.upstreamSocks = ArgString(args, "upstream");
    SharedResult shared(std::move(result));
    RunOffPlatformThread([o, shared]() -> std::function<void()> {
      const std::string err = aethone::lantern::Start(o);
      return [err, shared]() {
        if (err.empty()) {
          shared->Success();
        } else {
          shared->Error("lanternStartFailed", err);
        }
      };
    });
    return;
  }
  if (name == "lanternStop") {
    SharedResult shared(std::move(result));
    RunOffPlatformThread([shared]() -> std::function<void()> {
      aethone::lantern::Stop();
      return [shared]() { shared->Success(); };
    });
    return;
  }
  if (name == "lanternStatus") {
    const aethone::lantern::WinStatus st = aethone::lantern::GetStatus();
    flutter::EncodableMap out;
    SetBool(out, "running", st.running);
    if (!st.running && st.hasExitCode) {
      SetInt(out, "exitCode", st.exitCode);
    } else {
      out[flutter::EncodableValue("exitCode")] = flutter::EncodableValue();
    }
    SetStr(out, "state", st.state);
    // The walk prints it with the exit code (the sidecar's own reason).
    SetStr(out, "lastLine", st.error.empty() ? st.lastLine : st.error);
    if (st.running) SetInt(out, "port", st.port);
    result->Success(flutter::EncodableValue(out));
    return;
  }
  if (name == "lanternControl") {
    std::string method = ArgString(args, "method");
    std::string path = ArgString(args, "path");
    const std::string body = ArgString(args, "body");
    if (method.empty()) method = "GET";
    if (path.empty()) path = "/status";
    SharedResult shared(std::move(result));
    RunOffPlatformThread(
        [method, path, body, shared]() -> std::function<void()> {
          std::string reply, err;
          const bool ok =
              aethone::lantern::Control(method, path, body, &reply, &err);
          return [ok, reply, err, shared]() {
            if (ok) {
              shared->Success(flutter::EncodableValue(reply));
            } else {
              shared->Error("lanternControlFailed", err);
            }
          };
        });
    return;
  }
  // ---- Telegram Proxy (TGP; notes/tgproxy-contract.md "Native API") ----
  // A separate subsystem: every call runs off the platform thread (they
  // read / write <filesDir>\tgproxy\config.tsv); the spawn / stop itself
  // runs on the native supervisor thread. Each change answers the status map.
  if (name == "tgProxyStatus" || name == "tgProxySetEnabled" || name == "tgProxyRestart" ||
      name == "tgProxyConfig") {
    SharedResult shared(std::move(result));
    const std::string method = name;
    const bool enabled = ArgBool(args, "enabled", false);
    const bool hasEnabled = ArgValue(args, "enabled") != nullptr;
    // port: absent = keep (-1), 0 = auto, 1..65535 fixed
    const int port = ArgValue(args, "port") != nullptr ? ArgInt(args, "port", -2) : -1;
    const bool regenerate = ArgBool(args, "regenerateSecret", false);
    RunOffPlatformThread([shared, method, enabled, hasEnabled, port, regenerate]() -> std::function<void()> {
      std::string json, err;
      if (method == "tgProxySetEnabled") {
        if (!hasEnabled) {
          err = "enabled (bool) is required";
          json = aethone::tgproxy::StatusJson();
        } else {
          json = aethone::tgproxy::SetEnabled(enabled);
        }
      } else if (method == "tgProxyRestart") {
        json = aethone::tgproxy::Restart();
      } else if (method == "tgProxyConfig") {
        json = aethone::tgproxy::Configure(port, regenerate, &err);
      } else {
        json = aethone::tgproxy::StatusJson();
      }
      return [shared, json, err]() {
        flutter::EncodableMap m = JsonMap(json);
        if (!err.empty()) SetStr(m, "error", err);
        shared->Success(flutter::EncodableValue(m));
      };
    });
    return;
  }
  if (name == "tgProxySecret") {
    // only on an explicit copy / link request; never logged
    SharedResult shared(std::move(result));
    RunOffPlatformThread([shared]() -> std::function<void()> {
      const std::string secret = aethone::tgproxy::Secret();
      return [shared, secret]() {
        flutter::EncodableMap m;
        SetStr(m, "secret", secret);
        shared->Success(flutter::EncodableValue(m));
      };
    });
    return;
  }
  if (name == "tgProxyOpenTelegram") {
    SharedResult shared(std::move(result));
    RunOffPlatformThread([shared]() -> std::function<void()> {
      const std::string err = aethone::tgproxy::OpenTelegram();
      return [shared, err]() {
        flutter::EncodableMap m;
        SetBool(m, "ok", err.empty());
        if (!err.empty()) SetStr(m, "error", err);
        shared->Success(flutter::EncodableValue(m));
      };
    });
    return;
  }
  if (name == "tgProxyReadLog") {
    SharedResult shared(std::move(result));
    const int maxLines = ArgInt(args, "maxLines", 200);
    RunOffPlatformThread([shared, maxLines]() -> std::function<void()> {
      const std::vector<std::string> lines =
          aethone::tgproxy::ReadLog(static_cast<size_t>(maxLines > 0 ? maxLines : 0));
      return [shared, lines]() {
        flutter::EncodableList list;
        for (const std::string& l : lines) list.push_back(flutter::EncodableValue(l));
        flutter::EncodableMap m;
        m[flutter::EncodableValue("lines")] = flutter::EncodableValue(list);
        shared->Success(flutter::EncodableValue(m));
      };
    });
    return;
  }
  if (name == "sdmTgProxyAppId") {
    // the proxy's SDM identity (normalized image path) for sdmUpsertRule /
    // sdmGrant / sdmSetScope; resolved natively, never from Dart
    flutter::EncodableMap m;
    SetStr(m, "appId", aethone::tgproxy::AppId());
    result->Success(flutter::EncodableValue(m));
    return;
  }
  if (name == "prepareVpn") {
    // Desktop: no OS consent dialog — privilege is enforced at TUN open and
    // surfaces as the honest zeptun error when elevated rights are missing.
    flutter::EncodableMap out;
    SetBool(out, "needsPermission", false);
    result->Success(flutter::EncodableValue(out));
    return;
  }
  if (name == "startVpn") {
    const int port = ArgInt(args, "port", 1819);
    const int session = ArgInt(args, "session", 0);
    const bool tcpOnly = ArgBool(args, "tcpOnly", false);
    // v4.38 — the psiphon family's strict-socks handshake (pipeline=false +
    // optimistic_data=false): its goptlib listener rejects pipelined bytes,
    // which killed every TCP flow of the psiphon tunnel while the sequential
    // probe passed (the round-13 addendum defect). Same key as the Linux
    // runner and AethoneVpnService.kt.
    const bool socksStrict = ArgBool(args, "socksStrict", false);
    // r32 (item 13) — the routing area's composed routes text: its [direct]
    // CIDRs become TUN excludes, its suffixes stay DIRECT in the PAC.
    aethone::SetDirectRoutes(ArgString(args, "directRoutes"));
    // Windows parity — the per-flow routing policy of this session (hybrid
    // routes, per-app tunneling, the routing area) joins the TUN before its
    // first packet; the same policy serves the system-proxy companion.
    ApplyRoutingArgs(args, port);
    // Phase 2 — Traffic Analytics books this session under its protocol.
    aethone::SetAnalyticsProfile(ArgString(args, "analyticsProfile"));
    // Kill Switch stage 2 — the child cores this session really runs (fixed
    // names; the engine resolves them to the bundled binaries). Absent = an
    // older Dart half: every bundled core on disk is permitted.
    aethone::SetGuardCores(ArgStringList(args, "guardCores"),
                           ArgValue(args, "guardCores") != nullptr);
    const aethone::TunnelStartResult res =
        aethone::StartTunnel(port, session, tcpOnly, socksStrict);
    switch (res.kind) {
      case aethone::TunnelStartKind::kOk:
        result->Success();
        Emit("up", port, nullptr, session);
        return;
      case aethone::TunnelStartKind::kStaleSession:
        // The straggler gate: a start superseded by a newer stop refuses to
        // establish (the Kotlin twin) — reported as a down event, never up.
        result->Success();
        Emit("down", 0, res.reason.c_str(), session);
        return;
      case aethone::TunnelStartKind::kError:
        // Kill Switch stage 2 — a guard that could not be armed (or could
        // not permit the TUN) refuses the connection with its own code.
        result->Error(res.reason.rfind("kill-switch-", 0) == 0
                          ? "killSwitchArmFailed"
                          : "tunnelStartFailed",
                      res.reason);
        return;
    }
    return;
  }
  if (name == "stopVpn") {
    // Kill Switch stage 2 — the Dart `_stopArgs` reason decides: reconnect /
    // failure (absent = reconnect, the Android StopKind.parse rule) HOLD an
    // armed guard; user / revoked / destroy release it.
    const std::string reason = ArgString(args, "reason");
    const int session =
        aethone::StopTunnel(reason.empty() ? std::string("reconnect") : reason);
    const aethone::ProtectionInfo p = aethone::ReadProtection();
    flutter::EncodableMap out;
    SetStr(out, "outcome", "stopped");
    SetStr(out, "guard", p.guard);
    result->Success(flutter::EncodableValue(out));
    Emit("down", 0, "destroy", session);
    return;
  }
  if (name == "vpnStatus") {
    const aethone::TunnelCounters c = aethone::ReadTunnelCounters();
    const aethone::ProtectionInfo p = aethone::ReadProtection();
    flutter::EncodableMap out;
    SetBool(out, "running", c.running);
    if (c.running) {
      SetInt(out, "port", c.port);
    } else {
      out[flutter::EncodableValue("port")] = flutter::EncodableValue();
    }
    // Kill Switch stage 2 — the Android statusOf() fields: a protection
    // hold is NOT a session (running=false, blocking=true + holdReason).
    // A lost guard (BFE dropped it) is an error: never blocking, and never
    // a protected connection.
    SetBool(out, "blocking", p.blocking);
    if (p.blocking) SetStr(out, "holdReason", p.holdReason);
    if (p.state == "error") {
      SetStr(out, "error", p.error);
      SetBool(out, "guardLost", p.lost);
    }
    result->Success(flutter::EncodableValue(out));
    return;
  }
  // ---- Kill Switch stage 2: the Android protection contract ----
  if (name == "protectionStatus") {
    result->Success(ProtectionMap());
    return;
  }
  if (name == "setProtectionConfig") {
    // Only the kill switch exists on Windows (systemExclusions is an
    // Android VpnService concept and is ignored). The answer carries the
    // AUTHORITATIVE native state, as on Android.
    std::string err;
    const flutter::EncodableValue* ks = ArgValue(args, "killSwitch");
    if (ks != nullptr && std::holds_alternative<bool>(*ks)) {
      err = aethone::SetKillSwitch(std::get<bool>(*ks));
    }
    flutter::EncodableValue status = ProtectionMap();
    auto& m = std::get<flutter::EncodableMap>(status);
    SetBool(m, "saved", true);
    if (!err.empty()) SetStr(m, "applyError", err);
    result->Success(status);
    return;
  }
  if (name == "vpnTerminalFailure") {
    aethone::GuardTerminalFailure();
    result->Success();
    return;
  }
  // S3.10 (item 2) — the home counters of the proxy modes (no TUN): the
  // System Proxy front's session bytes and the measured overhead of
  // AETHONE's own processes (plain Proxy; the Dart side keeps a baseline).
  if (name == "proxyCounters") {
    const aethone::ProxyCounters c = aethone::ReadProxyCounters();
    flutter::EncodableMap out;
    SetBool(out, "front", c.front);
    SetInt(out, "frontUp", c.frontUp);
    SetInt(out, "frontDown", c.frontDown);
    SetBool(out, "meter", c.meter);
    SetInt(out, "overheadUp", c.overheadUp);
    SetInt(out, "overheadDown", c.overheadDown);
    result->Success(flutter::EncodableValue(out));
    return;
  }
  if (name == "zeptunCounters") {
    const aethone::TunnelCounters c = aethone::ReadTunnelCounters();
    flutter::EncodableMap out;
    SetInt(out, "rxBytes", static_cast<int64_t>(c.rxBytes));
    SetInt(out, "txBytes", static_cast<int64_t>(c.txBytes));
    result->Success(flutter::EncodableValue(out));
    return;
  }
  if (name == "setCoreJob") {
    aethone::SetCoreJob(ArgInt(args, "job", 0));
    result->Success();
    return;
  }
  if (name == "getCoreJob") {
    flutter::EncodableMap out;
    SetInt(out, "job", aethone::GetCoreJob());
    result->Success(flutter::EncodableValue(out));
    return;
  }
  if (name == "clearCoreJob") {
    aethone::ClearCoreJob();
    result->Success();
    return;
  }
  if (name == "startCoreHold") {
    // Desktop: the Flutter window IS the process — while it stays open the
    // in-process core keeps serving (the Android CoreHoldService exists only
    // because Android may kill the backgrounded process). Honest no-op.
    result->Success();
    return;
  }
  if (name == "stopCoreHold") {
    result->Success();
    return;
  }
  if (name == "coreHoldStatus") {
    flutter::EncodableMap out;
    SetBool(out, "running", false);
    out[flutter::EncodableValue("port")] = flutter::EncodableValue();
    result->Success(flutter::EncodableValue(out));
    return;
  }
  if (name == "readCoreLog") {
    const int tail = ArgInt(args, "tail", 64 * 1024);
    int64_t total = 0;
    const std::string text = aethone::ReadCoreLogTail(tail, &total);
    flutter::EncodableMap out;
    SetStr(out, "text", text);
    SetInt(out, "totalBytes", total);
    SetBool(out, "capture", aethone::CoreLogCaptureEnabled());
    SetStr(out, "egress", aethone::CoreLogEgressLine());
    result->Success(flutter::EncodableValue(out));
    return;
  }
  // 2026-12-19 — the core-log capture switch (default off; no restart).
  if (name == "setCoreLogCapture") {
    const bool on = aethone::SetCoreLogCapture(ArgBool(args, "enabled", false));
    result->Success(flutter::EncodableValue(on));
    return;
  }
  // «Tor over WARP» — a line from the Dart-supervised tor.exe into the core
  // log: the runner's stderr IS the capture pipe (InstallCoreLogCapture),
  // so the owner reads tor's bootstrap progress beside the core's lines.
  // r33 — ONE write per line (line + '\n' in a single fwrite) so a tor
  // line can never be split by a core record landing in the same pipe, and
  // stdout is flushed first (the zeptun bridge's order) so the two FILE
  // streams on the capture pipe never reorder around it. Embedded CR/LF
  // are folded so one tor line stays one log line.
  if (name == "appendCoreLog") {
    std::string line = ArgString(args, "line");
    for (char& ch : line) {
      if (ch == '\r' || ch == '\n') ch = ' ';
    }
    if (!line.empty()) {
      line.push_back('\n');
      fflush(stdout);
      fwrite(line.data(), 1, line.size(), stderr);
      fflush(stderr);
    }
    result->Success();
    return;
  }
  if (name == "clearCoreLog") {
    aethone::ClearCoreLog();
    result->Success();
    return;
  }
  // ---- v4.40: the window/tray surface (the close-to-tray ask-dialog) ----
  if (name == "window.hide") {
    if (g_main_window == nullptr) {
      result->Error("windowMissing", "the main window is not registered");
      return;
    }
    if (!aethone::TrayController::Instance()->HideToTray(g_main_window)) {
      result->Error("trayUnavailable",
                    "the notification area rejected the tray icon");
      return;
    }
    result->Success();
    return;
  }
  // S3.11 item 1 — a quota alert balloon while the window sits in the tray
  // (answers false when there is no tray icon: nothing is shown natively).
  if (name == "window.notify") {
    const bool shown = aethone::TrayController::Instance()->ShowBalloon(
        Widen(ArgString(args, "title")), Widen(ArgString(args, "body")));
    result->Success(flutter::EncodableValue(shown));
    return;
  }
  if (name == "window.quit") {
    // The real quit: tray icon away + DestroyWindow → the message loop
    // ends → the process exits (the kill-on-close job object reaps every
    // child core). r31 — the tunnel, the OS proxy and the relay go down
    // FIRST, so nothing points at a dead listener after the exit.
    aethone::ShutdownCleanup();
    aethone::TrayController::Instance()->QuitFromTray();
    result->Success();
    return;
  }
  // ---- r31: the tray menu look (theme, labels, direction, state) ----
  if (name == "tray.configure") {
    aethone::TrayLook look;
    look.dark = ArgBool(args, "dark", true);
    look.rtl = ArgBool(args, "rtl", false);
    look.connected = ArgBool(args, "connected", false);
    look.show = Widen(ArgString(args, "show"));
    look.toggle = Widen(ArgString(args, "toggle"));
    look.quit = Widen(ArgString(args, "quit"));
    look.tip = Widen(ArgString(args, "tip"));
    look.background = ArgColor(args, "background", look.background);
    look.text = ArgColor(args, "text", look.text);
    look.accent = ArgColor(args, "accent", look.accent);
    look.separator = ArgColor(args, "separator", look.separator);
    aethone::TrayController::Instance()->Configure(look);
    result->Success();
    return;
  }
  // ---- r31: the bypass relay (the tor-only / psiphon-only tunnel leg) ----
  if (name == "startBypassRelay") {
    std::string err;
    const int port = aethone::StartBypassRelay(&err);
    if (port <= 0) {
      result->Error("bypassRelayFailed", err);
      return;
    }
    flutter::EncodableMap out;
    SetInt(out, "port", port);
    result->Success(flutter::EncodableValue(out));
    return;
  }
  // ---- r32: the routing area while connected + the child-core reaper ----
  if (name == "setDirectRoutes") {
    aethone::SetDirectRoutes(ArgString(args, "directRoutes"));
    const std::string err = aethone::ApplyDirectRoutesLive();
    if (!err.empty()) {
      result->Error("systemProxyFailed", err);
    } else {
      result->Success();
    }
    return;
  }
  if (name == "reapChildCores") {
    flutter::EncodableMap out;
    // the VPN session cleanup: never the Telegram Proxy (it is not a
    // session core and must survive every VPN connect / disconnect)
    SetInt(out, "killed", aethone::ReapChildCores(/*includeTgProxy=*/false));
    result->Success(flutter::EncodableValue(out));
    return;
  }
  if (name == "stopBypassRelay") {
    aethone::StopBypassRelay();
    result->Success();
    return;
  }
  // ---- v4.40: the system-proxy companion of the tunnel mode ----
  if (name == "setSystemProxy") {
    // Windows parity — the System Proxy MODE (no TUN): the OS proxy points
    // at the front (never the raw core port) and the front routes every
    // request through the same policy engine as the tunnel. The mode's
    // start carries the routing keys; a bare call (the v4.40 companion
    // shape) keeps whatever policy is live.
    if (ArgBool(args, "routing", false)) {
      // Kill Switch stage 2 — the System Proxy MODE is not covered by the
      // Kill Switch (it would cut every app that ignores the proxy), and
      // that mode never stops through stopVpn: a guard still held from a
      // Tunnel session is released here.
      aethone::GuardSystemProxySession();
      if (ArgValue(args, "directRoutes") != nullptr) {
        aethone::SetDirectRoutes(ArgString(args, "directRoutes"));
      }
      ApplyRoutingArgs(args, ArgInt(args, "port", 0));
    }
    const std::string err = aethone::SetSystemProxy(ArgInt(args, "port", 0));
    if (!err.empty()) {
      result->Error("systemProxyFailed", err);
    } else {
      result->Success();
    }
    return;
  }
  if (name == "clearSystemProxy") {
    const std::string err = aethone::ClearSystemProxy();
    if (!err.empty()) {
      result->Error("systemProxyFailed", err);
    } else {
      result->Success();
    }
    return;
  }
  // ---- Windows parity: hybrid routing, per-app picker, status ----
  if (name == "hybridRoutingUpdate") {
    const std::string err = aethone::HybridRoutingUpdate(ArgString(args, "policy"));
    flutter::EncodableMap out = RoutingStatusMap();
    SetBool(out, "ok", err.empty());
    if (err.empty()) {
      out[flutter::EncodableValue("error")] = flutter::EncodableValue();
    } else {
      SetStr(out, "error", err);
    }
    result->Success(flutter::EncodableValue(out));
    return;
  }
  if (name == "hybridRoutingStatus") {
    result->Success(flutter::EncodableValue(RoutingStatusMap()));
    return;
  }
  // S3.10 (item 5) — the real icons of executables (the Android
  // appIcons / appIcon contract: path -> PNG bytes; a path without an icon is
  // simply absent). Extracted off the platform thread; the Dart AppCatalog
  // caches every answer.
  if (name == "appIcons" || name == "appIcon") {
    const bool batch = name == "appIcons";
    std::vector<std::string> paths =
        batch ? ArgStringList(args, "packages") : std::vector<std::string>{ArgString(args, "package")};
    const int size = ArgInt(args, "size", 96);
    SharedResult shared(std::move(result));
    RunOffPlatformThread([shared, paths, size, batch]() -> std::function<void()> {
      flutter::EncodableMap out;
      std::vector<uint8_t> single;
      for (const auto& p : paths) {
        if (p.empty()) continue;
        std::vector<uint8_t> png = aethone::appicon::ExeIconPng(p, size);
        if (png.empty()) continue;
        if (batch) {
          out[flutter::EncodableValue(p)] = flutter::EncodableValue(std::move(png));
        } else {
          single = std::move(png);
        }
      }
      return [shared, out, single, batch]() {
        if (batch) {
          shared->Success(flutter::EncodableValue(out));
        } else if (single.empty()) {
          shared->Success();
        } else {
          shared->Success(flutter::EncodableValue(single));
        }
      };
    });
    return;
  }
  // S3.10 (item 6) — «Add app…»: the system Open dialog filtered to
  // programs. Answers {path, label} or null when cancelled.
  if (name == "pickExecutable") {
    const std::string path = aethone::appicon::PickExecutable(GetActiveWindow());
    if (path.empty()) {
      result->Success();
      return;
    }
    flutter::EncodableMap m;
    SetStr(m, "package", path);
    SetStr(m, "label", aethone::AppLabelOf(path));
    result->Success(flutter::EncodableValue(m));
    return;
  }
  if (name == "installedApps") {
    // Enumerating processes + reading version resources can take a moment
    // on a busy machine: done off the platform thread, answered back on it.
    SharedResult shared(std::move(result));
    RunOffPlatformThread([shared]() -> std::function<void()> {
      flutter::EncodableList list;
      for (const auto& a : aethone::ListInstalledApps()) {
        flutter::EncodableMap m;
        SetStr(m, "package", a.path);
        SetStr(m, "label", a.label);
        SetBool(m, "system", a.system);
        SetBool(m, "running", a.running);
        list.push_back(flutter::EncodableValue(m));
      }
      return [shared, list]() { shared->Success(flutter::EncodableValue(list)); };
    });
    return;
  }
  // ---- Windows parity phase 2: Traffic Analytics (docs/traffic-analytics.md §5) ----
  if (name == "trafficQuery") {
    SharedResult shared(std::move(result));
    const std::string q = ArgString(args, "query");
    RunOffPlatformThread([shared, q]() -> std::function<void()> {
      const std::string out = aethone::TrafficQueryJson(q.empty() ? "{}" : q);
      return [shared, out]() {
        if (out.empty()) {
          shared->Success();
        } else {
          shared->Success(flutter::EncodableValue(out));
        }
      };
    });
    return;
  }
  if (name == "sdmStatus") {  // read-only diagnostics (SDM S2.5)
    result->Success(flutter::EncodableValue(JsonMap(aethone::SdmStatusJson())));
    return;
  }
  // ---- SDM S3.5 — quotas (desktop_engine.h). Reads answer at once from the
  // published snapshot; a change runs one planner cycle off the platform
  // thread and answers the new state (or {"error":reason}).
  if (name == "sdmQuotaState") {
    result->Success(flutter::EncodableValue(aethone::SdmQuotaStateJson()));
    return;
  }
  if (name == "sdmOverview") {
    SharedResult shared(std::move(result));
    const std::string period = ArgString(args, "period");
    const int weekStart = ArgInt(args, "weekStart", 7);
    const int days = ArgInt(args, "days", 30);
    RunOffPlatformThread([shared, period, weekStart, days]() -> std::function<void()> {
      const std::string out = aethone::SdmOverviewJson(period.empty() ? "day" : period, weekStart, days);
      return [shared, out]() { shared->Success(flutter::EncodableValue(out)); };
    });
    return;
  }
  if (name == "sdmQuotaHistory") {
    result->Success(flutter::EncodableValue(
        aethone::SdmQuotaHistoryJson(ArgString(args, "app"), ArgInt(args, "limit", 100))));
    return;
  }
  if (name == "sdmUpsertRule" || name == "sdmRuleOp" || name == "sdmGrant" || name == "sdmSetExempt" ||
      name == "sdmSetScope" || name == "sdmSetSwitches") {
    SharedResult shared(std::move(result));
    const std::string method = name;
    aethone::SdmRuleInput rule;
    rule.id = ArgString(args, "id");
    rule.app = ArgString(args, "app");
    rule.limitBytes = ArgInt64(args, "limit", 0);
    rule.period = ArgString(args, "period");
    rule.net = ArgString(args, "net");
    rule.cost = ArgString(args, "cost");
    rule.action = ArgString(args, "action");
    rule.enabled = ArgBool(args, "enabled", true);
    rule.startDay = ArgInt(args, "startDay", 1);
    rule.weekStart = ArgInt(args, "weekStart", 7);
    rule.customFrom = ArgInt64(args, "customFrom", 0);
    rule.customTo = ArgInt64(args, "customTo", 0);
    if (const flutter::EncodableValue* tl = ArgValue(args, "thresholds")) {
      if (std::holds_alternative<flutter::EncodableList>(*tl)) {
        for (const flutter::EncodableValue& t : std::get<flutter::EncodableList>(*tl)) {
          if (std::holds_alternative<int32_t>(t) || std::holds_alternative<int64_t>(t)) {
            rule.thresholds.push_back(static_cast<int>(t.LongValue()));
          }
        }
      }
    }
    const std::string op = ArgString(args, "op");
    const std::string kind = ArgString(args, "kind");
    const int64_t value = ArgInt64(args, "value", 0);
    const int64_t bytes = ArgInt64(args, "bytes", 0);
    const std::vector<std::string> apps = ArgStringList(args, "apps");
    // S3.6: a switch the request does not carry (or carries with another
    // type) is -1 = keep; a partial request never resets the others
    auto tri = [&](const char* key) {
      const flutter::EncodableValue* v = ArgValue(args, key);
      if (v == nullptr || !std::holds_alternative<bool>(*v)) return -1;
      return std::get<bool>(*v) ? 1 : 0;
    };
    const int sw[5] = {tri("enforce"), tri("atLeastMayBlock"), tri("holdVerified"), tri("ipv6Owner"),
                       tri("endOpenFlows")};
    RunOffPlatformThread([shared, method, rule, op, kind, value, bytes, apps, sw]() -> std::function<void()> {
      // every change answers the engine's own result: the new state, or
      // {"error":reason} (desktop_engine.h) — never a success it did not get
      std::string out;
      if (method == "sdmUpsertRule") {
        out = aethone::SdmUpsertRuleJson(rule);
      } else if (method == "sdmRuleOp") {
        out = aethone::SdmRuleOpJson(op, rule.id, value);
      } else if (method == "sdmGrant") {
        out = aethone::SdmGrantJson(rule.id, kind, bytes);
      } else if (method == "sdmSetExempt") {
        out = aethone::SdmSetExemptJson(apps);
      } else if (method == "sdmSetScope") {
        out = aethone::SdmSetScopeJson(apps);
      } else {
        out = aethone::SdmSetSwitchesJson(sw[0], sw[1], sw[2], sw[3], sw[4]);
      }
      return [shared, out]() { shared->Success(flutter::EncodableValue(out)); };
    });
    return;
  }
  if (name == "trafficLive") {
    result->Success(flutter::EncodableValue(JsonMap(aethone::TrafficLiveJson())));
    return;
  }
  if (name == "trafficConfig") {
    auto tri = [&](const char* key) {
      const flutter::EncodableValue* v = ArgValue(args, key);
      if (v == nullptr || !std::holds_alternative<bool>(*v)) return -1;
      return std::get<bool>(*v) ? 1 : 0;
    };
    const int retention = ArgInt(args, "retentionDays", -1);
    result->Success(flutter::EncodableValue(JsonMap(
        aethone::TrafficConfigure(tri("enabled"), tri("domains"), retention))));
    return;
  }
  if (name == "trafficClear") {
    aethone::TrafficClear();
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (name == "trafficLabels") {
    SharedResult shared(std::move(result));
    const std::vector<std::string> apps = ArgStringList(args, "apps");
    RunOffPlatformThread([shared, apps]() -> std::function<void()> {
      flutter::EncodableMap m;
      for (const auto& a : apps) {
        if (a.empty() || a[0] == '~') continue;
        SetStr(m, a.c_str(), aethone::AppLabelOf(a));
      }
      return [shared, m]() { shared->Success(flutter::EncodableValue(m)); };
    });
    return;
  }
  if (name == "trafficExport") {
    // The system «Save as» picker (comdlg32) on the platform thread, then
    // the export written as UTF-8. Cancel = {ok:false}, never an error.
    const std::string format = ArgString(args, "format") == "json" ? "json" : "csv";
    wchar_t file[MAX_PATH] = L"";
    wcscpy_s(file, format == "json" ? L"aethone-traffic.json" : L"aethone-traffic.csv");
    OPENFILENAMEW ofn{};
    ofn.lStructSize = sizeof(ofn);
    ofn.hwndOwner = GetActiveWindow();
    ofn.lpstrFilter = format == "json" ? L"JSON\0*.json\0" : L"CSV\0*.csv\0";
    ofn.lpstrFile = file;
    ofn.nMaxFile = MAX_PATH;
    ofn.lpstrDefExt = format == "json" ? L"json" : L"csv";
    ofn.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
    flutter::EncodableMap out;
    bool ok = false;
    if (GetSaveFileNameW(&ofn)) {
      const std::string text = aethone::TrafficExport(format);
      FILE* f = _wfopen(file, L"wb");
      if (f != nullptr) {
        ok = fwrite(text.data(), 1, text.size(), f) == text.size();
        fclose(f);
      }
    }
    SetBool(out, "ok", ok);
    result->Success(flutter::EncodableValue(out));
    return;
  }
  // ---- Windows parity phase 2: IAPE / AHRE environment signals ----
  if (name == "networkContext") {
    SharedResult shared(std::move(result));
    const std::string files = aethone::Paths().filesDir;
    RunOffPlatformThread([shared, files]() -> std::function<void()> {
      flutter::EncodableMap m = JsonMap(aethone::winenv::NetworkContextJson(files));
      return [shared, m]() { shared->Success(flutter::EncodableValue(m)); };
    });
    return;
  }
  if (name == "powerState") {
    result->Success(flutter::EncodableValue(JsonMap(aethone::winenv::PowerStateJson())));
    return;
  }
  if (name == "processCpuMs") {
    const int64_t ms = aethone::winenv::ProcessCpuMs();
    if (ms < 0) {
      result->Success();
    } else {
      result->Success(flutter::EncodableValue(ms));
    }
    return;
  }
  // ---- v4.40: the login auto-start (general settings) ----
  if (name == "setAutoStart") {
    const std::string err = aethone::SetAutoStart(ArgBool(args, "enabled", false));
    if (!err.empty()) {
      result->Error("autoStartFailed", err);
    } else {
      result->Success();
    }
    return;
  }
  if (name == "autoStartStatus") {
    flutter::EncodableMap out;
    SetBool(out, "enabled", aethone::AutoStartIsEnabled());
    result->Success(flutter::EncodableValue(out));
    return;
  }
  result->NotImplemented();
}

}  // namespace

namespace aethone {

void RegisterEngineChannel(FlutterDesktopPluginRegistrarRef registrar) {
  if (registrar == nullptr) return;
  // v4.36h: the 3.47 embedding vends typed registrars through the manager —
  // the exact pattern the pinned url_launcher_windows plugin uses
  // (engine()->registrar() was removed from the embedding).
  flutter::PluginRegistrar* plugin_registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrar>(registrar);
  // A static unique_ptr parks the channel for the life of the process (the
  // runner never tears it down before exit — Unregister only nulls the
  // emitting pointer).
  static std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      parked;
  parked = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      plugin_registrar->messenger(), "aethone/engine",
      &flutter::StandardMethodCodec::GetInstance());
  parked->SetMethodCallHandler(
      [](const auto& call, auto result) {
        HandleMethodCall(call, std::move(result));
      });
  g_channel = parked.get();
  // r32 Lantern — the platform-thread hop for the blocking sidecar calls.
  EnsureDispatchWindow();
  // v4.40 — the tray menu's «قطع و وصل اتصال» entry forwards into Dart
  // (the connection state machine lives there).
  TrayController::Instance()->SetToggleConnectionCallback(&EmitTrayToggle);
  // Windows parity phase 3 — the settled physical-network changes reach
  // network_recovery.dart exactly like Android's NetworkWatch events
  // (onNetworkEvent: change / present / captive / validated / transport).
  std::string watch_err;
  const HWND target = g_dispatch_window;
  // TGP — onTgProxyState: the supervisor's status map on every visible change
  aethone::SetTgProxyStateSink([target](const std::string& json) {
    if (target == nullptr) return;
    auto* task = new std::function<void()>([json]() {
      if (g_channel == nullptr) return;
      g_channel->InvokeMethod("onTgProxyState", std::make_unique<flutter::EncodableValue>(JsonMap(json)));
    });
    if (!PostMessageW(target, kRunOnPlatformThread, 0, reinterpret_cast<LPARAM>(task))) {
      delete task;
    }
  });
  if (!aethone::winnetwatch::Start(
          aethone::Paths().filesDir,
          [target](const std::string& json) {
            // TGP: re-pin the Telegram Proxy to the new physical interface
            aethone::TgProxyNetworkChanged();
            if (target == nullptr) return;
            auto* task = new std::function<void()>([json]() {
              if (g_channel == nullptr) return;
              g_channel->InvokeMethod(
                  "onNetworkEvent",
                  std::make_unique<flutter::EncodableValue>(JsonMap(json)));
            });
            if (!PostMessageW(target, kRunOnPlatformThread, 0,
                              reinterpret_cast<LPARAM>(task))) {
              delete task;
            }
          },
          &watch_err)) {
    fprintf(stderr, "net-watch: not started (%s)\n", watch_err.c_str());
  }
}

void RegisterMainWindowForChannel(HWND window) {
  g_main_window = window;
  // The tray controller must know the window even before the first hide.
  TrayController::Instance()->RememberMain(window);
}

bool NotifyWindowCloseRequested() {
  // WM_CLOSE → the DART layer (the owner's round-15 ask-dialog). False =
  // the channel is not up yet (the split second before the first frame) —
  // the caller then keeps the default close semantics.
  return EmitWindowEvent("onWindowCloseRequested");
}

void UnregisterEngineChannel() {
  // The channel lives with the process; only the emitting pointer is nulled.
  aethone::SetTgProxyStateSink(nullptr);
  aethone::winnetwatch::Stop();
  g_channel = nullptr;
}

}  // namespace aethone
