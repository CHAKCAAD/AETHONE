#!/usr/bin/env python3
"""UI polish 12-11 (round 2) — the ONE-STAGE splash centre is the app's
OWN icon: the launcher artwork design/brand/app-icon-blue.png (the PNG
the mipmap ic_launcher files are cut from; bundled for Flutter as
assets/brand/app_icon.png). This script cuts it, per density, for BOTH
native launch paths, so the native frame and the first Flutter frame
(lib/features/shared/splash_gate.dart, SplashTile — the same PNG at the
same fixed dp) are identical:

  drawable-<dpi>/splash_logo.png     pre-12 windowBackground bitmap
                                     (layer-list over @color/splash_bg),
                                     144 dp square, icon 120 dp centred
  drawable-<dpi>/splash_icon_12.png  API 31+ windowSplashScreenAnimatedIcon,
                                     288 dp square, icon 120 dp centred
                                     (its corners reach 84.9 dp from the
                                     centre — inside the 96 dp safe circle)

The field behind it is @color/splash_bg (#185ED4 — one day splash for
both modes, no values-night variant). The soft shadow under the icon is
Flutter-only (it fades in after the handoff), so the PNGs carry none.

Run: python3 scripts/brand/build_splash_icon.py   (needs Pillow)
"""
import os

from PIL import Image

ROOT = os.path.join(os.path.dirname(__file__), '../..')
RES = os.path.join(ROOT, 'android/app/src/main/res')
SRC = os.path.join(ROOT, 'design/brand/app-icon-blue.png')
DPI = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}

ICON_DP = 120  # AethGeometry.splashTileSize


def main():
    icon = Image.open(SRC).convert('RGBA')
    for name, canvas_dp in (('splash_logo', 144), ('splash_icon_12', 288)):
        for dpi, scale in DPI.items():
            px = int(round(canvas_dp * scale))
            ip = int(round(ICON_DP * scale))
            canvas = Image.new('RGBA', (px, px), (0, 0, 0, 0))
            art = icon.resize((ip, ip), Image.LANCZOS)
            off = (px - ip) // 2
            canvas.alpha_composite(art, (off, off))
            folder = os.path.join(RES, f'drawable-{dpi}')
            os.makedirs(folder, exist_ok=True)
            canvas.save(os.path.join(folder, f'{name}.png'), optimize=True)
    print('ok')


if __name__ == '__main__':
    main()
