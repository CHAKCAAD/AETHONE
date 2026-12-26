// S3.10 (items 5 + 6) — real application icons and the «Add app…» picker on
// Windows.
//  * ExeIconPng: the icon an executable carries (its first icon group, at
//    the asked size) as PNG bytes; empty when it has none / cannot be read.
//    An SDM app id (lower-case, version folders folded to `*` / `app-*`) is
//    resolved back to a real path first (the newest matching folder).
//  * PickExecutable: the system «Open» dialog filtered to programs (.exe).
#pragma once

#ifdef _WIN32

#include <cstdint>
#include <string>
#include <vector>

namespace aethone {
namespace appicon {

std::vector<uint8_t> ExeIconPng(const std::string& utf8Path, int sizePx);

// A path with `*` segments (SDM app id form) -> an existing path, else "".
std::string ResolveAppPath(const std::string& utf8Path);

// UTF-8 path of the chosen .exe, "" when cancelled. Runs the modal dialog on
// the calling (platform) thread.
std::string PickExecutable(void* ownerHwnd);

}  // namespace appicon
}  // namespace aethone

#endif  // _WIN32
