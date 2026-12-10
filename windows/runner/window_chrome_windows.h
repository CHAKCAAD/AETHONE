// window_chrome_windows.h — r32: the frameless window chrome (owner request:
// the native Windows title bar is gone; the app draws its own bar in its own
// design language — lib/core/window_chrome.dart).
//
// What stays native (nothing re-implemented in Dart):
//  * the frame: WS_OVERLAPPEDWINDOW is kept, so Aero snap, the taskbar
//    button, Alt+F4, Alt+Space (the system menu), minimise/restore
//    animations and multi-monitor PerMonitorV2 DPI all keep working;
//    WM_NCCALCSIZE only hands the whole window rect to the client area;
//  * the hit test: WM_NCHITTEST answers the resize edges and the caption
//    (HTCAPTION → the OS move loop, snap, the right-click system menu,
//    double-click) from the caption geometry Dart reports. The Flutter view
//    child is subclassed so those points fall through to the top-level
//    window (HTTRANSPARENT) instead of being swallowed by the view;
//  * the corners: Windows 11 rounds them through DWM
//    (DWMWA_WINDOW_CORNER_PREFERENCE = DWMWCP_ROUND); Windows 10 (where
//    that attribute is refused) gets a rounded window region, recomputed on
//    every size and DPI change and dropped while maximised.
#pragma once

#include <windows.h>

#include <flutter_plugin_registrar.h>  // FlutterDesktopPluginRegistrarRef

namespace aethone {
namespace chrome {

// The Dart bar's height in logical px — MUST equal
// WindowChromeBar.height (lib/core/window_chrome.dart). The default window
// size and the minimum size add it on top of the design-aspect content, so
// the app content keeps the 402:874 frame with no letterbox at the default.
constexpr int kCaptionHeightLogical = 32;

// The resize band along each edge, inside the window (logical px).
constexpr int kResizeBorderLogical = 6;

// The default window rect for |monitor|: |box_w| x |box_h| logical px is
// the largest outer box allowed (capped at 88 % of the work-area height);
// the content below the caption is fitted to the design aspect and the
// window is centred in the work area. Shared by Win32Window::Create and the
// caption double-click ("back to the design size").
RECT DefaultWindowRect(HMONITOR monitor, int box_w, int box_h);

// The minimum outer size (physical px) at |dpi|: a 300x560 logical content
// area (the r31-verified layout floor) plus the caption.
SIZE MinimumWindowSize(UINT dpi);

// Win32Window::MessageHandler calls this first. Returns true when the
// message is fully handled (|result| holds the answer); false lets the
// normal handling continue (WM_SIZE still resizes the child, etc.).
bool HandleFrameMessage(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam,
                        LRESULT* result);

// Right after CreateWindow: corners, the DWM shadow margin, and a
// SWP_FRAMECHANGED so the new client rect applies before the first show.
void OnWindowCreated(HWND hwnd);

// Subclasses the Flutter view so resize edges and the caption hit-test
// through to |top|.
void AttachContent(HWND top, HWND content);

// The `aethone/window_chrome` MethodChannel (minimize / hideToTray / quit /
// close / setCaption / setDark / state; emits onWindowState {active, maximized}).
void RegisterChannel(FlutterDesktopPluginRegistrarRef registrar, HWND top);

// The app's own resolved theme (−1 = not told yet → follow the system
// registry value, the stock template behaviour).
int AppDarkOverride();

}  // namespace chrome
}  // namespace aethone
