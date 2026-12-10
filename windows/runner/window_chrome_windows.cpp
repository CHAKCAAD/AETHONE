// window_chrome_windows.cpp — r32: the frameless window chrome. See
// window_chrome_windows.h for the design; the Dart half is
// lib/core/window_chrome.dart (WindowChromeBar).
#include "window_chrome_windows.h"

#include <dwmapi.h>
#include <shellapi.h>  // SHAppBarMessage (auto-hide taskbar while maximised)
#include <windowsx.h>  // GET_X_LPARAM / GET_Y_LPARAM

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>  // FlutterDesktopGetDpiForMonitor

#include <algorithm>
#include <cmath>
#include <memory>
#include <string>
#include <variant>
#include <vector>

#include "desktop_shared/desktop_engine.h"  // ShutdownCleanup
#include "tray_icon_windows.h"

// Redefined for Windows SDKs older than 10.0.22000.0.
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

namespace {

// The design frame's aspect (402x874, AethGeometry.refWidth/Height): the
// CONTENT below the caption opens at exactly this aspect, so the Dart
// DesktopFrame has nothing to letterbox at the default size.
constexpr double kDesignAspect = 402.0 / 874.0;
// The share of the monitor work area the window may take by default (r31).
constexpr double kMaxWorkShare = 0.88;
// The smallest CONTENT area (logical px) the layout is verified at
// (test/round31_windows_test.dart); the caption comes on top.
constexpr int kMinContentWidth = 300;
constexpr int kMinContentHeight = 560;
// The Windows 10 fallback corner radius (logical px) — the Windows 11 DWM
// radius, so both systems read the same.
constexpr int kCornerRadiusLogical = 8;

HWND g_top = nullptr;
WNDPROC g_content_proc = nullptr;

// The caption geometry Dart reports (physical px, client coordinates):
// the bar's height and the rects of its own buttons (excluded from the
// drag area so they stay clickable). 0 = no bar reported → no drag area
// (the resize edges still work).
int g_caption_px = 0;
std::vector<RECT> g_caption_excludes;

// Windows 11 rounds through DWM; false = the Windows 10 region fallback.
bool g_dwm_corners = false;
SIZE g_region_size = {0, 0};
bool g_region_zoomed = false;

int g_app_dark = -1;

flutter::MethodChannel<flutter::EncodableValue>* g_channel = nullptr;
int g_last_active = -1;
int g_last_zoomed = -1;

int Scale(int logical, UINT dpi) {
  return MulDiv(logical, static_cast<int>(dpi), 96);
}

UINT DpiOf(HWND hwnd) {
  const UINT dpi = GetDpiForWindow(hwnd);
  return dpi == 0 ? 96 : dpi;
}

// --- hit testing -----------------------------------------------------------

LRESULT Classify(HWND top, POINT screen) {
  RECT wr;
  if (!GetWindowRect(top, &wr)) return HTCLIENT;
  const UINT dpi = DpiOf(top);
  if (!IsZoomed(top)) {
    const int b = Scale(aethone::chrome::kResizeBorderLogical, dpi);
    // The corners take a wider band (two borders) so a diagonal resize is
    // easy to catch on the rounded corners.
    const int c = 2 * b;
    const bool left = screen.x < wr.left + b;
    const bool right = screen.x >= wr.right - b;
    const bool top_edge = screen.y < wr.top + b;
    const bool bottom = screen.y >= wr.bottom - b;
    const bool near_left = screen.x < wr.left + c;
    const bool near_right = screen.x >= wr.right - c;
    const bool near_top = screen.y < wr.top + c;
    const bool near_bottom = screen.y >= wr.bottom - c;
    if ((top_edge && near_left) || (left && near_top)) return HTTOPLEFT;
    if ((top_edge && near_right) || (right && near_top)) return HTTOPRIGHT;
    if ((bottom && near_left) || (left && near_bottom)) return HTBOTTOMLEFT;
    if ((bottom && near_right) || (right && near_bottom)) return HTBOTTOMRIGHT;
    if (left) return HTLEFT;
    if (right) return HTRIGHT;
    if (top_edge) return HTTOP;
    if (bottom) return HTBOTTOM;
  }
  if (g_caption_px > 0) {
    POINT client = screen;
    ScreenToClient(top, &client);
    if (client.y >= 0 && client.y < g_caption_px) {
      for (const RECT& r : g_caption_excludes) {
        if (PtInRect(&r, client)) return HTCLIENT;
      }
      return HTCAPTION;
    }
  }
  return HTCLIENT;
}

// The Flutter view covers the whole client area, so the OS asks IT first.
// Edge and caption points fall through to the top-level window, whose
// WM_NCHITTEST then answers HTLEFT / HTCAPTION / … (same thread, so
// HTTRANSPARENT routes the mouse to the window beneath: our frame).
LRESULT CALLBACK ContentProc(HWND hwnd, UINT message, WPARAM wparam,
                             LPARAM lparam) {
  if (message == WM_NCHITTEST && g_top != nullptr) {
    const POINT p = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    if (Classify(g_top, p) != HTCLIENT) return HTTRANSPARENT;
  }
  return CallWindowProc(g_content_proc, hwnd, message, wparam, lparam);
}

// --- corners ---------------------------------------------------------------

void ApplyCorners(HWND hwnd) {
  if (g_dwm_corners) return;  // Windows 11: DWM does it
  RECT wr;
  if (!GetWindowRect(hwnd, &wr)) return;
  const SIZE size = {wr.right - wr.left, wr.bottom - wr.top};
  const bool zoomed = IsZoomed(hwnd) != FALSE;
  if (size.cx == g_region_size.cx && size.cy == g_region_size.cy &&
      zoomed == g_region_zoomed) {
    return;
  }
  g_region_size = size;
  g_region_zoomed = zoomed;
  if (zoomed) {
    // Maximised: square, edge to edge (a region would also clip the frame
    // overhang the maximised window hangs off the monitor with).
    SetWindowRgn(hwnd, nullptr, TRUE);
    return;
  }
  const int d = 2 * Scale(kCornerRadiusLogical, DpiOf(hwnd));
  HRGN rgn = CreateRoundRectRgn(0, 0, size.cx + 1, size.cy + 1, d, d);
  // The system owns the region after a successful SetWindowRgn.
  if (rgn != nullptr && !SetWindowRgn(hwnd, rgn, TRUE)) DeleteObject(rgn);
}

// --- Dart events -----------------------------------------------------------

void EmitState(HWND hwnd, bool active) {
  const int a = active ? 1 : 0;
  const int z = IsZoomed(hwnd) ? 1 : 0;
  if (a == g_last_active && z == g_last_zoomed) return;
  g_last_active = a;
  g_last_zoomed = z;
  if (g_channel == nullptr) return;
  flutter::EncodableMap args;
  args[flutter::EncodableValue("active")] = flutter::EncodableValue(a == 1);
  args[flutter::EncodableValue("maximized")] = flutter::EncodableValue(z == 1);
  g_channel->InvokeMethod("onWindowState",
                          std::make_unique<flutter::EncodableValue>(args));
}

// --- the channel -----------------------------------------------------------

bool NumberOf(const flutter::EncodableValue& v, double* out) {
  if (std::holds_alternative<int32_t>(v) || std::holds_alternative<int64_t>(v)) {
    *out = static_cast<double>(v.LongValue());
    return true;
  }
  if (std::holds_alternative<double>(v)) {
    *out = std::get<double>(v);
    return true;
  }
  return false;
}

const flutter::EncodableValue* Arg(const flutter::EncodableMap& m,
                                   const char* key) {
  const auto it = m.find(flutter::EncodableValue(key));
  return it == m.end() ? nullptr : &it->second;
}

void HandleCall(const flutter::MethodCall<flutter::EncodableValue>& call,
                std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                    result) {
  const std::string& name = call.method_name();
  if (g_top == nullptr) {
    result->Error("windowMissing", "the main window is not registered");
    return;
  }
  if (name == "minimize") {
    ShowWindow(g_top, SW_MINIMIZE);
    result->Success();
    return;
  }
  if (name == "hideToTray") {
    // The explicit tray button: no ask-dialog (the user picked the tray).
    // No notification area → minimise instead (never strand, never quit).
    if (!aethone::TrayController::Instance()->HideToTray(g_top)) {
      ShowWindow(g_top, SW_MINIMIZE);
      result->Success(flutter::EncodableValue(false));
      return;
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (name == "close") {
    // Exactly the old caption X / Alt+F4: WM_CLOSE → FlutterWindow routes
    // it into Dart → the owner's close dialog (or the remembered pick).
    PostMessageW(g_top, WM_CLOSE, 0, 0);
    result->Success();
    return;
  }
  if (name == "quit") {
    // The bar's explicit quit: the same real exit as window.quit on the
    // engine channel (tunnel, OS proxy and relay down FIRST, then the tray
    // icon away + DestroyWindow → the loop ends → the job object reaps every
    // core). No dialog: the user picked quit, not the ambiguous X.
    result->Success();
    aethone::ShutdownCleanup();
    aethone::TrayController::Instance()->QuitFromTray();
    // The tray controller only knows the window once the icon was added;
    // never leave a quit half done.
    if (g_top != nullptr && IsWindow(g_top)) DestroyWindow(g_top);
    return;
  }
  if (name == "setCaption") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args == nullptr) {
      result->Error("badArgs", "setCaption expects a map");
      return;
    }
    double height = 0;
    const flutter::EncodableValue* h = Arg(*args, "height");
    if (h == nullptr || !NumberOf(*h, &height) || height < 0) {
      result->Error("badArgs", "setCaption.height");
      return;
    }
    std::vector<RECT> excludes;
    if (const flutter::EncodableValue* ex = Arg(*args, "exclude")) {
      if (const auto* list = std::get_if<flutter::EncodableList>(ex)) {
        for (const auto& item : *list) {
          const auto* r = std::get_if<flutter::EncodableList>(&item);
          if (r == nullptr || r->size() != 4) continue;
          double v[4];
          bool ok = true;
          for (size_t i = 0; i < 4 && ok; ++i) ok = NumberOf((*r)[i], &v[i]);
          if (!ok) continue;
          excludes.push_back({static_cast<LONG>(std::floor(v[0])),
                              static_cast<LONG>(std::floor(v[1])),
                              static_cast<LONG>(std::ceil(v[2])),
                              static_cast<LONG>(std::ceil(v[3]))});
        }
      }
    }
    g_caption_px = static_cast<int>(std::lround(height));
    g_caption_excludes = std::move(excludes);
    result->Success();
    return;
  }
  if (name == "setDark") {
    const auto* dark = std::get_if<bool>(call.arguments());
    if (dark == nullptr) {
      result->Error("badArgs", "setDark expects a bool");
      return;
    }
    g_app_dark = *dark ? 1 : 0;
    // The Windows 11 border / the system menu follow the APP theme (the
    // app may be dark on a light system and vice versa).
    BOOL enable = *dark ? TRUE : FALSE;
    DwmSetWindowAttribute(g_top, DWMWA_USE_IMMERSIVE_DARK_MODE, &enable,
                          sizeof(enable));
    result->Success();
    return;
  }
  if (name == "state") {
    flutter::EncodableMap out;
    out[flutter::EncodableValue("active")] =
        flutter::EncodableValue(GetActiveWindow() == g_top);
    out[flutter::EncodableValue("maximized")] =
        flutter::EncodableValue(IsZoomed(g_top) != FALSE);
    result->Success(flutter::EncodableValue(out));
    return;
  }
  result->NotImplemented();
}

// A maximised borderless window covering the whole monitor hides an
// auto-hide taskbar for good (the shell treats it as full-screen): leave
// one pixel on the taskbar's edge so the taskbar can still pop up.
void LeaveRoomForAutoHideTaskbar(HWND hwnd, RECT* rect) {
  APPBARDATA abd{};
  abd.cbSize = sizeof(abd);
  if ((SHAppBarMessage(ABM_GETSTATE, &abd) & ABS_AUTOHIDE) == 0) return;
  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (!GetMonitorInfoW(monitor, &mi)) return;
  const UINT edges[] = {ABE_BOTTOM, ABE_LEFT, ABE_TOP, ABE_RIGHT};
  for (UINT edge : edges) {
    APPBARDATA probe{};
    probe.cbSize = sizeof(probe);
    probe.uEdge = edge;
    probe.rc = mi.rcMonitor;
    if (SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &probe) == 0) continue;
    switch (edge) {
      case ABE_BOTTOM: rect->bottom -= 1; break;
      case ABE_LEFT: rect->left += 1; break;
      case ABE_TOP: rect->top += 1; break;
      case ABE_RIGHT: rect->right -= 1; break;
    }
    return;
  }
}

}  // namespace

namespace aethone {
namespace chrome {

RECT DefaultWindowRect(HMONITOR monitor, int box_w, int box_h) {
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const int caption = Scale(kCaptionHeightLogical, dpi);
  int ph = Scale(box_h, dpi);
  const int pw_cap = Scale(box_w, dpi);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  RECT work = {0, 0, pw_cap, ph};
  if (GetMonitorInfoW(monitor, &mi)) work = mi.rcWork;
  const int work_w = work.right - work.left;
  const int work_h = work.bottom - work.top;
  ph = std::min(ph, static_cast<int>(work_h * kMaxWorkShare));
  int content_h = std::max(1, ph - caption);
  int content_w = static_cast<int>(std::lround(content_h * kDesignAspect));
  // The width follows the design aspect inside the allowed box; a narrow
  // box (or a narrow work area) fits the width instead.
  const int max_w = std::min(pw_cap, work_w);
  if (content_w > max_w) {
    content_w = max_w;
    content_h = static_cast<int>(std::lround(content_w / kDesignAspect));
  }
  const int pw = content_w;
  ph = content_h + caption;
  const int px = work.left + (work_w - pw) / 2;
  const int py = work.top + std::max(0, (work_h - ph) / 2);
  return {px, py, px + pw, py + ph};
}

SIZE MinimumWindowSize(UINT dpi) {
  return {Scale(kMinContentWidth, dpi),
          Scale(kMinContentHeight + kCaptionHeightLogical, dpi)};
}

bool HandleFrameMessage(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam,
                        LRESULT* result) {
  switch (message) {
    case WM_NCCALCSIZE: {
      if (wparam != TRUE) return false;
      // The whole window is client: the caption AND the visible frame are
      // gone. (Returning 0 with rgrc[0] untouched = client == window.)
      auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
      if (IsZoomed(hwnd)) {
        // Maximised windows hang off the monitor by the frame thickness on
        // every side; pull the client back onto the work area.
        const UINT dpi = DpiOf(hwnd);
        const int pad = GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
        const int fx = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + pad;
        const int fy = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + pad;
        params->rgrc[0].left += fx;
        params->rgrc[0].right -= fx;
        params->rgrc[0].top += fy;
        params->rgrc[0].bottom -= fy;
        LeaveRoomForAutoHideTaskbar(hwnd, &params->rgrc[0]);
      }
      *result = 0;
      return true;
    }
    case WM_NCHITTEST: {
      const POINT p = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      *result = Classify(hwnd, p);
      return true;
    }
    case WM_NCACTIVATE:
      // −1: DefWindowProc must not paint a (stock) caption over ours —
      // the brief title-bar flash frameless windows otherwise show on
      // Windows 10 when focus moves.
      EmitState(hwnd, wparam != FALSE);
      *result = DefWindowProcW(hwnd, message, wparam, -1);
      return true;
    case WM_NCLBUTTONDBLCLK:
      if (wparam != HTCAPTION) return false;
      // The window is a letterboxed phone frame: maximising only adds
      // gutters. A caption double-click restores a maximised window and
      // otherwise snaps the window back to the design size, centred on its
      // current monitor (a no-op look when it is already there).
      if (IsZoomed(hwnd)) {
        ShowWindow(hwnd, SW_RESTORE);
      } else {
        const RECT r = DefaultWindowRect(
            MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), 420, 820);
        SetWindowPos(hwnd, nullptr, r.left, r.top, r.right - r.left,
                     r.bottom - r.top, SWP_NOZORDER | SWP_NOACTIVATE);
      }
      *result = 0;
      return true;
    case WM_SIZE:
      // A minimised window's rect is the parking spot, not a shape to round.
      if (wparam != SIZE_MINIMIZED) ApplyCorners(hwnd);
      EmitState(hwnd, GetActiveWindow() == hwnd);
      return false;  // the base still resizes the Flutter view
    case WM_DPICHANGED:
      g_region_size = {0, 0};  // the radius scales with the DPI
      return false;
  }
  return false;
}

void OnWindowCreated(HWND hwnd) {
  g_top = hwnd;
  // Windows 11 (build 22000+) accepts the corner preference; Windows 10
  // refuses the unknown attribute (E_INVALIDARG) → the region fallback.
  const int preference = DWMWCP_ROUND;
  g_dwm_corners = SUCCEEDED(DwmSetWindowAttribute(
      hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &preference, sizeof(preference)));
  if (g_dwm_corners) {
    // With no non-client area left, DWM draws the window shadow (and the
    // Windows 11 1-px border) only for a window whose frame reaches into the
    // client; one pixel is enough and stays under the opaque Flutter view.
    const MARGINS margins = {0, 0, 1, 0};
    DwmExtendFrameIntoClientArea(hwnd, &margins);
  }
  // Apply the client = window rect now, before the first show.
  SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOACTIVATE);
  ApplyCorners(hwnd);
}

void AttachContent(HWND top, HWND content) {
  g_top = top;
  if (content == nullptr || g_content_proc != nullptr) return;
  g_content_proc = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
      content, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(&ContentProc)));
}

void RegisterChannel(FlutterDesktopPluginRegistrarRef registrar, HWND top) {
  g_top = top;
  if (registrar == nullptr) return;
  flutter::PluginRegistrar* plugin_registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrar>(registrar);
  // Parked for the life of the process, like the aethone/engine channel.
  static std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      parked;
  parked = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      plugin_registrar->messenger(), "aethone/window_chrome",
      &flutter::StandardMethodCodec::GetInstance());
  parked->SetMethodCallHandler([](const auto& call, auto result) {
    HandleCall(call, std::move(result));
  });
  g_channel = parked.get();
}

int AppDarkOverride() { return g_app_dark; }

}  // namespace chrome
}  // namespace aethone
