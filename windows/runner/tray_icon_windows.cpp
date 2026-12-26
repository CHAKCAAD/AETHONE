// tray_icon_windows.cc — see tray_icon_windows.h for the contract.
#include "tray_icon_windows.h"

#include "resource.h"

#include <cstring>

namespace aethone {
namespace {

constexpr UINT kTrayCallbackMsg = WM_APP + 101;
constexpr int kMenuShowId = 100;
constexpr int kMenuQuitId = 101;
constexpr int kMenuToggleId = 102;
constexpr int kMenuSep1Id = 110;
constexpr int kMenuSep2Id = 111;
constexpr wchar_t kSinkClass[] = L"AETHONE_TRAY_SINK";

// Persian menu labels as explicit UTF-16 code units — the runner compiles
// without /utf-8 (windows/CMakeLists.txt applies /W4 /WX but no source
// codepage flag), so raw UTF-8 literals in the source would be misread on
// any non-Persian system codepage. The escapes are codepage-proof. These
// are only the DEFAULTS until the Dart layer pushes the localized labels
// (r31: `tray.configure`, from lib/l10n/app_strings.dart in fa/en/ru/zh/tk):
//   نمایش = U+0646 U+0645 U+0627 U+06CC U+0634   (show)
//   خروج  = U+062E U+0631 U+0648 U+062C          (exit)
//   قطع و وصل اتصال (v4.40, the owner's round-15 decree — toggle):
//     قطع = U+0642 U+0637 U+0639 · و = U+0648 · وصل = U+0648 U+0635 U+0644
//     اتصال = U+0627 U+062A U+0635 U+0627 U+0644
constexpr wchar_t kMenuShow[] = L"\x0646\x0645\x0627\x06CC\x0634 AETHONE";
constexpr wchar_t kMenuQuit[] = L"\x062E\x0631\x0648\x062C";
constexpr wchar_t kMenuToggle[] =
    L"\x0642\x0637\x0639 \x0648 \x0648\x0635\x0644 "
    L"\x0627\x062A\x0635\x0627\x0644";
constexpr wchar_t kTrayTip[] = L"AETHONE";

// ---- the shell's own dark/light menu frame (uxtheme, by ordinal) --------
// SetPreferredAppMode (#135, Windows 10 1903+) + FlushMenuThemes (#136):
// undocumented but stable since 1903 and used by Explorer, Notepad++ and
// most dark-mode Win32 apps. Without it the owner-drawn menu still wears
// the app palette inside; only the 1-px frame would stay light. Guarded:
// missing exports (older builds) are simply skipped.
enum class PreferredAppMode { kDefault = 0, kAllowDark = 1, kForceDark = 2,
                              kForceLight = 3 };
using SetPreferredAppModeFn = PreferredAppMode(WINAPI*)(PreferredAppMode);
using FlushMenuThemesFn = void(WINAPI*)();

DWORD WindowsBuild() {
  using RtlGetVersionFn = LONG(WINAPI*)(OSVERSIONINFOW*);
  HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
  if (ntdll == nullptr) return 0;
  auto get = reinterpret_cast<RtlGetVersionFn>(
      reinterpret_cast<void*>(GetProcAddress(ntdll, "RtlGetVersion")));
  if (get == nullptr) return 0;
  OSVERSIONINFOW v = {};
  v.dwOSVersionInfoSize = sizeof(v);
  return get(&v) == 0 ? v.dwBuildNumber : 0;
}

COLORREF Blend(COLORREF under, COLORREF over, int alpha_255) {
  const int a = alpha_255;
  const int r = (GetRValue(over) * a + GetRValue(under) * (255 - a)) / 255;
  const int g = (GetGValue(over) * a + GetGValue(under) * (255 - a)) / 255;
  const int b = (GetBValue(over) * a + GetBValue(under) * (255 - a)) / 255;
  return RGB(r, g, b);
}

// The system light/dark choice — the default look before Dart speaks.
bool SystemPrefersDark() {
  DWORD light = 1;
  DWORD size = sizeof(light);
  if (RegGetValueW(HKEY_CURRENT_USER,
                   L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\"
                   L"Personalize",
                   L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light,
                   &size) != ERROR_SUCCESS) {
    return false;
  }
  return light == 0;
}

HFONT MenuFont(UINT dpi) {
  NONCLIENTMETRICSW m = {};
  m.cbSize = sizeof(m);
  if (!SystemParametersInfoW(SPI_GETNONCLIENTMETRICS, sizeof(m), &m, 0)) {
    return nullptr;
  }
  // SPI answers at the SYSTEM dpi; rescale to the window's own.
  const UINT system_dpi = GetDpiForSystem();
  if (system_dpi != 0 && dpi != 0 && system_dpi != dpi) {
    m.lfMenuFont.lfHeight = MulDiv(m.lfMenuFont.lfHeight,
                                   static_cast<int>(dpi),
                                   static_cast<int>(system_dpi));
  }
  return CreateFontIndirectW(&m.lfMenuFont);
}

}  // namespace

TrayController* TrayController::Instance() {
  static TrayController instance;
  return &instance;
}

void TrayController::Configure(const TrayLook& look) {
  look_ = look;
  look_from_app_ = true;
  ApplyShellTheme();
  if (icon_added_) {
    const std::wstring& tip = look_.tip.empty() ? std::wstring(kTrayTip)
                                                : look_.tip;
    wcsncpy_s(nid_.szTip, sizeof(nid_.szTip) / sizeof(nid_.szTip[0]),
              tip.c_str(), _TRUNCATE);
    nid_.uFlags = NIF_TIP;
    Shell_NotifyIconW(NIM_MODIFY, &nid_);
    nid_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  }
}

bool TrayController::ShowBalloon(const std::wstring& title,
                                 const std::wstring& body) {
  if (!icon_added_) return false;
  NOTIFYICONDATAW n = nid_;
  n.uFlags = NIF_INFO;
  n.dwInfoFlags = NIIF_WARNING;
  wcsncpy_s(n.szInfoTitle, sizeof(n.szInfoTitle) / sizeof(n.szInfoTitle[0]),
            title.c_str(), _TRUNCATE);
  wcsncpy_s(n.szInfo, sizeof(n.szInfo) / sizeof(n.szInfo[0]), body.c_str(),
            _TRUNCATE);
  return Shell_NotifyIconW(NIM_MODIFY, &n) != FALSE;
}

void TrayController::ApplyShellTheme() {
  if (WindowsBuild() < 18362) return;
  HMODULE ux = LoadLibraryExW(L"uxtheme.dll", nullptr,
                              LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (ux == nullptr) return;
  auto set_mode = reinterpret_cast<SetPreferredAppModeFn>(
      reinterpret_cast<void*>(GetProcAddress(ux, MAKEINTRESOURCEA(135))));
  auto flush = reinterpret_cast<FlushMenuThemesFn>(
      reinterpret_cast<void*>(GetProcAddress(ux, MAKEINTRESOURCEA(136))));
  const bool dark = look_from_app_ ? look_.dark : SystemPrefersDark();
  if (set_mode != nullptr) {
    set_mode(dark ? PreferredAppMode::kForceDark
                  : PreferredAppMode::kForceLight);
  }
  if (flush != nullptr) flush();
  // uxtheme stays loaded for the process (the mode is process-wide state).
}

bool TrayController::EnsureAdded(HWND main) {
  main_ = main;
  if (sink_ == nullptr) {
    const HINSTANCE instance = GetModuleHandle(nullptr);
    taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
    WNDCLASS wc{};
    wc.lpfnWndProc = &TrayController::WndProc;
    wc.hInstance = instance;
    wc.lpszClassName = kSinkClass;
    if (RegisterClassW(&wc) == 0) return false;
    sink_ = CreateWindowExW(0, kSinkClass, L"", WS_POPUP, 0, 0, 0, 0,
                            nullptr, nullptr, instance, this);
    if (sink_ == nullptr) return false;
  }
  if (icon_added_) return true;

  ZeroMemory(&nid_, sizeof(nid_));
  nid_.cbSize = sizeof(nid_);
  nid_.hWnd = sink_;
  nid_.uID = 1;
  nid_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  nid_.uCallbackMessage = kTrayCallbackMsg;
  nid_.hIcon = static_cast<HICON>(LoadImageW(
      GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_TRAY_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON),
      LR_DEFAULTCOLOR));
  if (nid_.hIcon == nullptr) return false;
  const std::wstring tip =
      look_.tip.empty() ? std::wstring(kTrayTip) : look_.tip;
  wcsncpy_s(nid_.szTip, sizeof(nid_.szTip) / sizeof(nid_.szTip[0]),
            tip.c_str(), _TRUNCATE);

  if (!Shell_NotifyIconW(NIM_ADD, &nid_)) {
    DestroyIcon(nid_.hIcon);
    nid_.hIcon = nullptr;
    return false;
  }
  icon_added_ = true;
  return true;
}

void TrayController::Remove() {
  if (!icon_added_) return;
  Shell_NotifyIconW(NIM_DELETE, &nid_);
  if (nid_.hIcon != nullptr) {
    DestroyIcon(nid_.hIcon);
    nid_.hIcon = nullptr;
  }
  icon_added_ = false;
}

void TrayController::RestoreMain() {
  if (main_ == nullptr) return;
  ShowWindow(main_, IsIconic(main_) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(main_);
}

void TrayController::ShowMenu() {
  POINT pt;
  GetCursorPos(&pt);
  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) return;
  if (!look_from_app_) {
    look_.dark = SystemPrefersDark();
    if (!look_.dark) {
      look_.background = RGB(0xFF, 0xFF, 0xFF);
      look_.text = RGB(0x1A, 0x1D, 0x24);
      look_.separator = RGB(0xE4, 0xE7, 0xEC);
    }
  }
  ApplyShellTheme();
  // v4.40 — the owner's round-15 menu, verbatim order: show the app,
  // disconnect/reconnect the connection, fully close the program.
  // r31 — owner-drawn (the app palette, both themes); the item data is the
  // command id, read back in WM_MEASUREITEM / WM_DRAWITEM.
  auto add = [&](int id, UINT extra) {
    AppendMenuW(menu, MF_OWNERDRAW | extra, static_cast<UINT_PTR>(id),
                reinterpret_cast<LPCWSTR>(static_cast<ULONG_PTR>(id)));
  };
  add(kMenuShowId, 0);
  add(kMenuSep1Id, MF_DISABLED);
  add(kMenuToggleId, 0);
  add(kMenuSep2Id, MF_DISABLED);
  add(kMenuQuitId, 0);
  HBRUSH bg = CreateSolidBrush(look_.background);
  MENUINFO mi = {};
  mi.cbSize = sizeof(mi);
  mi.fMask = MIM_BACKGROUND;
  mi.hbrBack = bg;
  SetMenuInfo(menu, &mi);
  // The classic tray quirk: without foreground + the trailing WM_NULL the
  // menu can refuse to dismiss on the first outside click.
  SetForegroundWindow(sink_);
  UINT flags = TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN;
  flags |= look_.rtl ? TPM_RIGHTALIGN : TPM_LEFTALIGN;
  const int picked = TrackPopupMenu(menu, flags, pt.x, pt.y, 0, sink_, nullptr);
  PostMessageW(sink_, WM_NULL, 0, 0);
  DestroyMenu(menu);
  DeleteObject(bg);
  if (picked == kMenuShowId) {
    RestoreMain();
  } else if (picked == kMenuToggleId) {
    // The Dart layer owns the state machine — it toggles connect/disconnect
    // from whatever the session currently is.
    if (toggle_cb_ != nullptr) toggle_cb_();
  } else if (picked == kMenuQuitId) {
    QuitFromTray();
  }
}

bool TrayController::HideToTray(HWND main) {
  if (!EnsureAdded(main)) {
    return false;  // the caller keeps the default close path
  }
  ShowWindow(main_, SW_HIDE);
  return true;
}

void TrayController::QuitFromTray() {
  Remove();
  if (main_ != nullptr) {
    DestroyWindow(main_);
  }
}

bool TrayController::HandleSinkMessage(HWND sink, UINT message, WPARAM,
                                       LPARAM lparam, LRESULT* out) {
  if (message == kTrayCallbackMsg) {
    const UINT mouse = static_cast<UINT>(lparam);
    if (mouse == WM_LBUTTONUP || mouse == WM_LBUTTONDBLCLK) {
      RestoreMain();
    } else if (mouse == WM_RBUTTONUP || mouse == WM_CONTEXTMENU) {
      ShowMenu();
    }
    *out = 0;
    return true;
  }
  if (message == WM_MEASUREITEM) {
    auto* mis = reinterpret_cast<MEASUREITEMSTRUCT*>(lparam);
    if (mis == nullptr || mis->CtlType != ODT_MENU) return false;
    const UINT dpi = GetDpiForWindow(sink);
    const int id = static_cast<int>(mis->itemData);
    if (id == kMenuSep1Id || id == kMenuSep2Id) {
      mis->itemHeight = static_cast<UINT>(MulDiv(9, static_cast<int>(dpi), 96));
      mis->itemWidth = 0;
      *out = TRUE;
      return true;
    }
    const std::wstring& label = id == kMenuShowId     ? look_.show
                                : id == kMenuToggleId ? look_.toggle
                                                      : look_.quit;
    const std::wstring text =
        !label.empty() ? label
                       : std::wstring(id == kMenuShowId     ? kMenuShow
                                      : id == kMenuToggleId ? kMenuToggle
                                                            : kMenuQuit);
    HDC dc = GetDC(sink);
    HFONT font = MenuFont(dpi);
    HGDIOBJ old = font != nullptr ? SelectObject(dc, font) : nullptr;
    SIZE extent = {};
    GetTextExtentPoint32W(dc, text.c_str(), static_cast<int>(text.size()),
                          &extent);
    if (old != nullptr) SelectObject(dc, old);
    if (font != nullptr) DeleteObject(font);
    ReleaseDC(sink, dc);
    // 16 px side padding + the 8 px status dot gap, minus the check-mark
    // column Windows adds on its own.
    mis->itemWidth = static_cast<UINT>(
        extent.cx + MulDiv(40, static_cast<int>(dpi), 96) -
        GetSystemMetrics(SM_CXMENUCHECK));
    mis->itemHeight = static_cast<UINT>(MulDiv(34, static_cast<int>(dpi), 96));
    *out = TRUE;
    return true;
  }
  if (message == WM_DRAWITEM) {
    auto* dis = reinterpret_cast<DRAWITEMSTRUCT*>(lparam);
    if (dis == nullptr || dis->CtlType != ODT_MENU) return false;
    const UINT dpi = GetDpiForWindow(sink);
    const int id = static_cast<int>(dis->itemData);
    HDC dc = dis->hDC;
    RECT r = dis->rcItem;
    HBRUSH bg = CreateSolidBrush(look_.background);
    FillRect(dc, &r, bg);
    DeleteObject(bg);
    const int pad = MulDiv(10, static_cast<int>(dpi), 96);
    if (id == kMenuSep1Id || id == kMenuSep2Id) {
      RECT line = {r.left + pad, (r.top + r.bottom) / 2, r.right - pad,
                   (r.top + r.bottom) / 2 + 1};
      HBRUSH sep = CreateSolidBrush(look_.separator);
      FillRect(dc, &line, sep);
      DeleteObject(sep);
      *out = TRUE;
      return true;
    }
    if ((dis->itemState & ODS_SELECTED) != 0) {
      // The hover wash: the app accent at ~22% over the card surface, in
      // the app's rounded-pill shape (no shadow — the owner's rule).
      const COLORREF wash = Blend(look_.background, look_.accent, 56);
      HBRUSH b = CreateSolidBrush(wash);
      HGDIOBJ old_brush = SelectObject(dc, b);
      HGDIOBJ old_pen = SelectObject(dc, GetStockObject(NULL_PEN));
      const int inset = MulDiv(4, static_cast<int>(dpi), 96);
      const int radius = MulDiv(10, static_cast<int>(dpi), 96);
      RoundRect(dc, r.left + inset, r.top + inset / 2, r.right - inset,
                r.bottom - inset / 2, radius, radius);
      SelectObject(dc, old_pen);
      SelectObject(dc, old_brush);
      DeleteObject(b);
    }
    const std::wstring& label = id == kMenuShowId     ? look_.show
                                : id == kMenuToggleId ? look_.toggle
                                                      : look_.quit;
    const std::wstring text =
        !label.empty() ? label
                       : std::wstring(id == kMenuShowId     ? kMenuShow
                                      : id == kMenuToggleId ? kMenuToggle
                                                            : kMenuQuit);
    // The connection item carries a status dot: the accent while
    // connected, the separator tone while not.
    const int dot = MulDiv(8, static_cast<int>(dpi), 96);
    const int gap = MulDiv(8, static_cast<int>(dpi), 96);
    const int side = MulDiv(16, static_cast<int>(dpi), 96);
    RECT text_rect = r;
    if (id == kMenuToggleId) {
      const int cy = (r.top + r.bottom) / 2;
      const int x0 = look_.rtl ? r.right - side - dot : r.left + side;
      HBRUSH d = CreateSolidBrush(look_.connected ? look_.accent
                                                  : look_.separator);
      HGDIOBJ old_brush = SelectObject(dc, d);
      HGDIOBJ old_pen = SelectObject(dc, GetStockObject(NULL_PEN));
      Ellipse(dc, x0, cy - dot / 2, x0 + dot + 1, cy + dot / 2 + 1);
      SelectObject(dc, old_pen);
      SelectObject(dc, old_brush);
      DeleteObject(d);
      if (look_.rtl) {
        text_rect.right -= side + dot + gap;
        text_rect.left += side;
      } else {
        text_rect.left += side + dot + gap;
        text_rect.right -= side;
      }
    } else {
      text_rect.left += side;
      text_rect.right -= side;
    }
    HFONT font = MenuFont(dpi);
    HGDIOBJ old = font != nullptr ? SelectObject(dc, font) : nullptr;
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, look_.text);
    UINT format = DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX;
    format |= look_.rtl ? (DT_RIGHT | DT_RTLREADING) : DT_LEFT;
    DrawTextW(dc, text.c_str(), static_cast<int>(text.size()), &text_rect,
              format);
    if (old != nullptr) SelectObject(dc, old);
    if (font != nullptr) DeleteObject(font);
    *out = TRUE;
    return true;
  }
  if (message == taskbar_created_ && taskbar_created_ != 0) {
    // Explorer restarted: put the icon back (the owner's mark stays in the
    // tray across shell crashes).
    if (icon_added_) {
      Shell_NotifyIconW(NIM_ADD, &nid_);
    }
    *out = 0;
    return true;
  }
  return false;
}

LRESULT CALLBACK TrayController::WndProc(HWND window, UINT message,
                                         WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return DefWindowProc(window, message, wparam, lparam);
  }
  TrayController* that =
      reinterpret_cast<TrayController*>(GetWindowLongPtr(window, GWLP_USERDATA));
  if (that != nullptr) {
    LRESULT out = 0;
    if (that->HandleSinkMessage(window, message, wparam, lparam, &out)) {
      return out;
    }
  }
  return DefWindowProc(window, message, wparam, lparam);
}

}  // namespace aethone
