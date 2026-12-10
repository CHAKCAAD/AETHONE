#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

#include "engine_channel_windows.h"
#include "tray_icon_windows.h"
#include "window_chrome_windows.h"

#include "desktop_shared/desktop_engine.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

UINT FlutterWindow::ShowInstanceMessage() {
  static const UINT message = RegisterWindowMessageW(L"AETHONE_SHOW_INSTANCE");
  return message;
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // v4.36 — the aethone/engine channel (the MainActivity twin): registered
  // after the plugins, exactly like Android's configureFlutterEngine order.
  // v4.36h: 3.47 embedding — the registrar ref comes from the engine's
  // PluginRegistry surface (engine()->registrar() no longer exists).
  aethone::RegisterEngineChannel(
      flutter_controller_->engine()->GetRegistrarForPlugin("aethone_engine"));
  // v4.40 — the window/tray surface: the main window handle for
  // window.hide / window.quit, and WM_CLOSE below routes into Dart.
  aethone::RegisterMainWindowForChannel(GetHandle());
  // r32 — the frameless chrome's own channel (aethone/window_chrome): the
  // Dart title bar's minimise / tray / close buttons and its caption
  // geometry for the native hit test (windows/runner/window_chrome_windows).
  aethone::chrome::RegisterChannel(
      flutter_controller_->engine()->GetRegistrarForPlugin(
          "aethone_window_chrome"),
      GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    // r31 — a logon-task start goes straight to the tray (the app is
    // running, the window is not in the user's face); without a tray the
    // window shows as usual.
    if (start_hidden_ &&
        aethone::TrayController::Instance()->HideToTray(GetHandle())) {
      return;
    }
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (message == ShowInstanceMessage() && message != 0) {
    // r31 — a second launch (Start menu, desktop shortcut) surfaces this
    // instance instead of starting another one (two instances would fight
    // over the Wintun adapter, the core ports and the OS proxy).
    aethone::TrayController::Instance()->ShowMain();
    return 0;
  }

  switch (message) {
    case WM_ENDSESSION:
      // r31 — log-off / shutdown / restart: the process is about to be
      // killed without WM_DESTROY — take the tunnel and the OS proxy down
      // while we still can (the next boot would otherwise inherit a proxy
      // pointing at a dead PAC server until the app starts again).
      if (wparam != FALSE) aethone::ShutdownCleanup();
      return 0;
    case WM_CLOSE:
      // v4.40 — the owner's round-15 decree: the close button never quits
      // directly anymore. The decision moved to the DART layer, which shows
      // the ask-dialog («بستن کامل / رفتن به سینی» + the remember checkbox)
      // and answers with window.quit / window.hide. Only in the split
      // second before the channel exists does the default close proceed.
      if (aethone::NotifyWindowCloseRequested()) {
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
