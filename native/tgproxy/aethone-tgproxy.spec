# -*- mode: python ; coding: utf-8 -*-
# PyInstaller spec for aethone-tgproxy.exe: ONEDIR, console subsystem, no UPX.
#
#   * ONEDIR (not onefile): one stable PID/path (the SDM identity and the WFP
#     ALE_APP_ID permit key on <exeDir>\tgproxy\aethone-tgproxy.exe), no
#     %TEMP%\_MEI extraction on every start, fewer AV heuristics.
#   * console=True: stdout/stdin pipes are the control protocol; the native
#     supervisor starts it with CREATE_NO_WINDOW, so no window ever shows.
#   * upx=False everywhere: packed PEs are the #1 AV false-positive trigger.
#   * The entry point is aethone_tgproxy.py; the pinned upstream core comes
#     from TGPROXY_UPSTREAM (default build/upstream, written and verified by
#     fetch_upstream.py). Nothing from upstream's tray (utils/, ui/,
#     windows.py) is reachable or collected.
#
# Build (from native/tgproxy/, inside the hash-pinned venv):
#   python -m PyInstaller --noconfirm --clean aethone-tgproxy.spec
# or simply scripts/build_tgproxy_windows.ps1.

import os
import sys

from PyInstaller.utils.hooks import collect_submodules

sys.path.insert(0, SPECPATH)
import version_info  # noqa: E402

UPSTREAM = os.path.abspath(os.environ.get("TGPROXY_UPSTREAM",
                                          os.path.join(SPECPATH, "build", "upstream")))
if not os.path.isfile(os.path.join(UPSTREAM, "proxy", "tg_ws_proxy.py")):
    raise SystemExit("upstream core missing at %s - run fetch_upstream.py" % UPSTREAM)

VERSION_FILE = version_info.write(os.path.join(workpath, "version_info.txt"))  # noqa: F821
ICON = os.path.normpath(os.path.join(SPECPATH, "..", "..", "windows", "runner",
                                     "resources", "app_icon.ico"))

sys.path.insert(0, UPSTREAM)
hidden = collect_submodules("proxy")

a = Analysis(
    [os.path.join(SPECPATH, "aethone_tgproxy.py")],
    pathex=[UPSTREAM],
    binaries=[],
    datas=[],
    hiddenimports=hidden,
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    excludes=[
        # nothing of upstream's tray / GUI / updater
        "utils", "windows", "ui", "tkinter", "_tkinter", "customtkinter",
        "pystray", "PIL", "psutil", "pyperclip",
        # stdlib parts the core never uses
        "test", "lib2to3", "idlelib", "pydoc_data", "ensurepip", "venv",
        "distutils", "setuptools", "pkg_resources", "xmlrpc",
    ],
    noarchive=False,
    optimize=0,
)

pyz = PYZ(a.pure)

exe = EXE(
    pyz,
    a.scripts,
    [],
    exclude_binaries=True,
    name="aethone-tgproxy",
    debug=False,
    bootloader_ignore_signals=False,
    strip=False,
    upx=False,
    console=True,
    disable_windowed_traceback=True,
    argv_emulation=False,
    target_arch=None,
    codesign_identity=None,
    entitlements_file=None,
    version=VERSION_FILE,
    icon=ICON if os.path.isfile(ICON) else None,
    uac_admin=False,
)

coll = COLLECT(
    exe,
    a.binaries,
    a.datas,
    strip=False,
    upx=False,
    upx_exclude=[],
    name="aethone-tgproxy",
)
