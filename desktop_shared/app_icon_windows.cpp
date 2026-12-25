// S3.10 (items 5 + 6) — see app_icon_windows.h.
#ifdef _WIN32

#include "app_icon_windows.h"

#include <windows.h>
#include <commdlg.h>
#include <shellapi.h>
#include <shlobj.h>

#include <cstring>
#include <cwchar>
#include <string>
#include <vector>

#include "icon_png.h"

namespace aethone {
namespace appicon {

namespace {

std::wstring Wide(const std::string& s) {
  if (s.empty()) return L"";
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  if (n <= 0) return L"";
  std::wstring w(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0], n);
  return w;
}

std::string Narrow(const std::wstring& w) {
  if (w.empty()) return "";
  const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  if (n <= 0) return "";
  std::string s(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), &s[0], n, nullptr, nullptr);
  return s;
}

bool Exists(const std::wstring& p) {
  const DWORD a = GetFileAttributesW(p.c_str());
  return a != INVALID_FILE_ATTRIBUTES;
}

// The icon's pixels as straight-alpha RGBA (top-down), via its colour and
// mask bitmaps. False for a monochrome icon or a read failure.
bool IconRgba(HICON icon, int* w, int* h, std::vector<uint8_t>* rgba) {
  ICONINFO ii{};
  if (!GetIconInfo(icon, &ii)) return false;
  bool ok = false;
  if (ii.hbmColor != nullptr) {
    BITMAP bm{};
    if (GetObjectW(ii.hbmColor, sizeof(bm), &bm) == sizeof(bm) && bm.bmWidth > 0 && bm.bmHeight > 0 &&
        bm.bmWidth <= 512 && bm.bmHeight <= 512) {
      const int bw = bm.bmWidth, bh = bm.bmHeight;
      const size_t count = static_cast<size_t>(bw) * static_cast<size_t>(bh);
      BITMAPINFO bi{};
      bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
      bi.bmiHeader.biWidth = bw;
      bi.bmiHeader.biHeight = -bh;  // top-down
      bi.bmiHeader.biPlanes = 1;
      bi.bmiHeader.biBitCount = 32;
      bi.bmiHeader.biCompression = BI_RGB;
      std::vector<uint8_t> bgra(count * 4);
      HDC dc = GetDC(nullptr);
      if (dc != nullptr) {
        if (GetDIBits(dc, ii.hbmColor, 0, static_cast<UINT>(bh), bgra.data(), &bi, DIB_RGB_COLORS) == bh) {
          bool hasAlpha = false;
          for (size_t i = 0; i < count && !hasAlpha; ++i) hasAlpha = bgra[i * 4 + 3] != 0;
          std::vector<uint8_t> mask;
          if (!hasAlpha && ii.hbmMask != nullptr) {
            // an old 24-bit icon: the AND mask says what is transparent
            mask.resize(count * 4);
            BITMAPINFO mi = bi;
            if (GetDIBits(dc, ii.hbmMask, 0, static_cast<UINT>(bh), mask.data(), &mi, DIB_RGB_COLORS) != bh) {
              mask.clear();
            }
          }
          rgba->resize(count * 4);
          for (size_t i = 0; i < count; ++i) {
            uint8_t a = bgra[i * 4 + 3];
            if (!hasAlpha) a = mask.empty() ? 255 : (mask[i * 4] == 0 ? 255 : 0);
            (*rgba)[i * 4 + 0] = bgra[i * 4 + 2];
            (*rgba)[i * 4 + 1] = bgra[i * 4 + 1];
            (*rgba)[i * 4 + 2] = bgra[i * 4 + 0];
            (*rgba)[i * 4 + 3] = a;
          }
          *w = bw;
          *h = bh;
          ok = true;
        }
        ReleaseDC(nullptr, dc);
      }
    }
  }
  if (ii.hbmColor != nullptr) DeleteObject(ii.hbmColor);
  if (ii.hbmMask != nullptr) DeleteObject(ii.hbmMask);
  return ok;
}

}  // namespace

std::string ResolveAppPath(const std::string& utf8Path) {
  std::wstring p = Wide(utf8Path);
  for (auto& c : p) {
    if (c == L'/') c = L'\\';
  }
  if (p.find(L'*') == std::wstring::npos) return Exists(p) ? Narrow(p) : "";
  // walk segment by segment; a wildcard segment takes the newest (the
  // lexically greatest) matching folder
  std::wstring out;
  size_t i = 0;
  while (i <= p.size()) {
    size_t j = p.find(L'\\', i);
    if (j == std::wstring::npos) j = p.size();
    const std::wstring seg = p.substr(i, j - i);
    if (seg.find(L'*') != std::wstring::npos) {
      WIN32_FIND_DATAW fd{};
      HANDLE h = FindFirstFileW((out + seg).c_str(), &fd);
      if (h == INVALID_HANDLE_VALUE) return "";
      std::wstring best;
      do {
        const std::wstring name = fd.cFileName;
        if (name == L"." || name == L"..") continue;
        if (best.empty() || _wcsicmp(name.c_str(), best.c_str()) > 0) best = name;
      } while (FindNextFileW(h, &fd));
      FindClose(h);
      if (best.empty()) return "";
      out += best;
    } else {
      out += seg;
    }
    if (j < p.size()) out += L'\\';
    i = j + 1;
  }
  return Exists(out) ? Narrow(out) : "";
}

std::vector<uint8_t> ExeIconPng(const std::string& utf8Path, int sizePx) {
  const std::string real = ResolveAppPath(utf8Path);
  if (real.empty()) return {};
  const std::wstring w = Wide(real);
  const int px = sizePx < 16 ? 16 : (sizePx > 256 ? 256 : sizePx);
  HICON icon = nullptr;
  // the icon group's best image at the asked size
  if (FAILED(SHDefExtractIconW(w.c_str(), 0, 0, &icon, nullptr,
                               static_cast<UINT>(MAKELONG(px, px)))) ||
      icon == nullptr) {
    icon = nullptr;
    HICON large = nullptr;
    if (ExtractIconExW(w.c_str(), 0, &large, nullptr, 1) > 0 && large != nullptr) icon = large;
  }
  if (icon == nullptr) return {};
  int iw = 0, ih = 0;
  std::vector<uint8_t> rgba;
  const bool ok = IconRgba(icon, &iw, &ih, &rgba);
  DestroyIcon(icon);
  if (!ok) return {};
  return iconpng::EncodeRgba(iw, ih, rgba.data());
}

std::string PickExecutable(void* ownerHwnd) {
  wchar_t file[MAX_PATH * 4] = L"";
  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = static_cast<HWND>(ownerHwnd);
  ofn.lpstrFilter = L"Programs (*.exe)\0*.exe\0";
  ofn.lpstrFile = file;
  ofn.nMaxFile = static_cast<DWORD>(sizeof(file) / sizeof(file[0]));
  ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_HIDEREADONLY;
  if (!GetOpenFileNameW(&ofn)) return "";
  return Narrow(file);
}

}  // namespace appicon
}  // namespace aethone

#endif  // _WIN32
