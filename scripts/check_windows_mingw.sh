#!/usr/bin/env sh
# Kill Switch stage 2 — compile-only gate of every Windows translation unit
# with mingw-w64 g++ at -Wall -Wextra -Werror (MSVC is not available
# locally; CI builds with MSVC /W4 /WX). The runner's channel file needs the
# Flutter C++ client-wrapper headers of the pinned SDK (3.47.9): point
# FLUTTER_WRAPPER_INCLUDE at a directory holding flutter/*.h plus
# flutter_export.h / flutter_messenger.h / flutter_plugin_registrar.h /
# flutter_texture_registrar.h / flutter_windows.h (taken -isystem: the
# engine's own headers are not ours to fix). Without it the channel file is
# reported SKIPPED, never PASS.
set -u
cd "$(dirname "$0")/.."
CXX="${CXX:-x86_64-w64-mingw32-g++}"
FLAGS="-std=c++17 -Wall -Wextra -Werror -DUNICODE -D_UNICODE -DNOMINMAX -D_WIN32_WINNT=0x0A00 -I. -Iwindows/runner -Idesktop_shared -Inative/zeptun/include"
rc=0
for f in desktop_shared/desktop_engine.cpp desktop_shared/windows_net.cpp \
         desktop_shared/windows_guard.cpp desktop_shared/guard_plan.cpp \
         desktop_shared/guard_lifecycle.cpp desktop_shared/flow_owner_windows.cpp \
         desktop_shared/windows_env.cpp desktop_shared/windows_net_watch.cpp \
         desktop_shared/lantern_windows.cpp desktop_shared/traffic_ledger.cpp \
         desktop_shared/route_policy.cpp desktop_shared/desktop_routing.cpp \
         desktop_shared/proxy_text.cpp windows/runner/tray_icon_windows.cpp \
         desktop_shared/tests/guard_win_test.cpp windows/runner/engine_channel_windows.cpp; do
  extra=""
  if [ "$f" = windows/runner/engine_channel_windows.cpp ]; then
    if [ -z "${FLUTTER_WRAPPER_INCLUDE:-}" ]; then echo "SKIPPED $f (FLUTTER_WRAPPER_INCLUDE unset)"; continue; fi
    extra="-isystem $FLUTTER_WRAPPER_INCLUDE"
  fi
  # shellcheck disable=SC2086
  if $CXX $FLAGS $extra -c "$f" -o /tmp/aethone_mingw.o 2>/tmp/aethone_mingw_err.txt; then
    echo "PASS $f"
  else
    echo "FAIL $f"; cat /tmp/aethone_mingw_err.txt; rc=1
  fi
done
exit $rc
