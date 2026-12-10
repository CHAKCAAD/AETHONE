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

#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <variant>

#include "desktop_shared/desktop_engine.h"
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

// r31 — string args arrive as UTF-8 std::string; the tray draws UTF-16.
std::string ArgString(const flutter::EncodableMap& args, const char* key) {
  const flutter::EncodableValue* v = ArgValue(args, key);
  if (v == nullptr || !std::holds_alternative<std::string>(*v)) return "";
  return std::get<std::string>(*v);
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
    result->Success(flutter::EncodableValue(out));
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
        result->Error("tunnelStartFailed", res.reason);
        return;
    }
    return;
  }
  if (name == "stopVpn") {
    const int session = aethone::StopTunnel();
    result->Success();
    Emit("down", 0, "destroy", session);
    return;
  }
  if (name == "vpnStatus") {
    const aethone::TunnelCounters c = aethone::ReadTunnelCounters();
    flutter::EncodableMap out;
    SetBool(out, "running", c.running);
    if (c.running) {
      SetInt(out, "port", c.port);
    } else {
      out[flutter::EncodableValue("port")] = flutter::EncodableValue();
    }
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
    result->Success(flutter::EncodableValue(out));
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
    SetInt(out, "killed", aethone::ReapChildCores());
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
  // v4.40 — the tray menu's «قطع و وصل اتصال» entry forwards into Dart
  // (the connection state machine lives there).
  TrayController::Instance()->SetToggleConnectionCallback(&EmitTrayToggle);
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
  g_channel = nullptr;
}

}  // namespace aethone
