// tray_icon_windows.h — v4.39 close-to-tray for the Windows runner,
// v4.40 the owner's round-15 menu (show / toggle connection / quit).
//
// The owner's decree (delivered in Persian, 2026-11-07): when the user
// clicks the window's close button, the app must not quit — it shrinks
// into the system tray instead. The tunnel and every engine keep running
// in the background; the tray icon carries the owner's mark EXACTLY as
// delivered (the transparent face of design/brand/aethone-logo.svg,
// embedded as the IDI_TRAY_ICON resource). The v4.40 decree adds the menu
// the owner asked for verbatim («بستن کلی برنامه» / «نمایش اپ» / «قطع و
// وصل اتصال») and moves the CLOSE DECISION to the Dart layer: WM_CLOSE now
// asks the app (which shows the owner's ask-dialog with the remember
// checkbox) instead of hiding unconditionally. This file compiles under
// MSVC without /utf-8, so the sources here stay pure ASCII; the decree's
// own wording lives verbatim in the Linux twin (tray_controller_linux.h).
//
// Main-thread only (it owns a hidden message window driven by the same
// pump aethone.exe already runs).
#pragma once

#include <windows.h>

#include <shellapi.h>  // NOTIFYICONDATAW / Shell_NotifyIconW

#include <string>

namespace aethone {

// r31 — the tray menu's look, pushed by the Dart layer (`tray.configure`)
// whenever the theme, the language or the connection state changes. The
// v4.40 menu was a stock Win32 popup: always the classic light face (even
// in dark mode, with the app's dark palette) and Persian-only labels in an
// LTR layout. The r31 menu is owner-drawn in the app's own palette (the
// card surface, the text tone, the accent as the hover wash), localized,
// right-aligned under RTL locales, and asks the shell for the matching
// dark/light menu frame.
struct TrayLook {
  bool dark = true;
  bool rtl = true;
  std::wstring show;
  std::wstring toggle;
  std::wstring quit;
  std::wstring tip;
  COLORREF background = RGB(0x1C, 0x1F, 0x26);
  COLORREF text = RGB(0xF2, 0xF4, 0xF7);
  COLORREF accent = RGB(0x3D, 0x8B, 0xFF);
  COLORREF separator = RGB(0x33, 0x37, 0x40);
  bool connected = false;
};

// The tray-side callbacks the engine channel registers (main thread).
// toggle_connection: the «قطع و وصل اتصال» menu entry — the DART side owns
// the connection state machine, so the pick is forwarded there.
using TrayToggleConnectionCallback = void (*)();

class TrayController {
 public:
  // The process-wide instance (never null after first call).
  static TrayController* Instance();

  // Adds the tray icon and hides `main`. Returns false when the
  // notification area rejected the icon — the caller then keeps the
  // default close (destroy) semantics. Idempotent on further calls.
  bool HideToTray(HWND main);

  // Remembers the main window without hiding (the Dart layer's
  // window.hide lands here after its own ask-dialog).
  void RememberMain(HWND main) { main_ = main; }

  // The tray menu's خروج entry: removes the icon and destroys the window
  // (the app exits through the normal WM_DESTROY path).
  void QuitFromTray();

  // v4.40 — the «قطع و وصل اتصال» menu entry's sink (set by the engine
  // channel; the Dart layer decides connect vs disconnect).
  void SetToggleConnectionCallback(TrayToggleConnectionCallback cb) {
    toggle_cb_ = cb;
  }

  bool added() const { return icon_added_; }

  // r31 — the Dart-driven look (labels, palette, direction, tooltip).
  void Configure(const TrayLook& look);

  // S3.11 item 1 — a quota alert as a notification-area balloon. Shown only
  // while the tray icon exists (the window hidden to the tray); false = no
  // icon (the in-app message covers the visible window) or the shell
  // refused it. Never adds an icon by itself.
  bool ShowBalloon(const std::wstring& title, const std::wstring& body);

  // r31 — show + focus the main window (the single-instance hand-off and
  // the tray's own Show entry).
  void ShowMain() { RestoreMain(); }

 private:
  TrayController() = default;

  bool EnsureAdded(HWND main);
  void Remove();
  void RestoreMain();
  void ShowMenu();
  // Returns true when the message was handled (owner-draw measure/draw).
  bool HandleSinkMessage(HWND sink, UINT message, WPARAM wparam,
                         LPARAM lparam, LRESULT* out);
  void ApplyShellTheme();

  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam);

  HWND main_ = nullptr;        // the app window we hide/restore
  HWND sink_ = nullptr;        // the hidden callback window
  UINT taskbar_created_ = 0;   // RegisterWindowMessage("TaskbarCreated")
  bool icon_added_ = false;
  TrayToggleConnectionCallback toggle_cb_ = nullptr;
  NOTIFYICONDATAW nid_ = {};
  TrayLook look_;
  bool look_from_app_ = false;
};

}  // namespace aethone
