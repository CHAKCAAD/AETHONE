# Brand artwork, splash & launcher icon (blue identity — phase 5)

## What follows the user's accent (live, no restart)
| Element | Mechanism |
|---|---|
| Home wordmark mark, speed-test mark, settings "Aether Core" tile/sub-page | `BrandSvg` / `SettingsIconBox` (same mapper) |
| Home Look 1 hero logo | neutral white SVG under a `ShaderMask` of `AethColors.accentStops` |
| Onboarding "look" previews | neutral SVG under `accentStops` shader |
| Pattern artwork, connect button, pills, charts, map | palette tokens (`AethPal` / `AethColors`) |

Third-party protocol logos (Tor, Psiphon, Lantern, Masque, WireGuard,
Mieru, Gool) are **not** recolored: `AccentColorMapper` only touches the
legacy brand-green band (hue 140–175°), which none of them use. The two
AETHONE-own combined-mode glyphs (`وارپ اور تور`, `وارپ اور سایفون`) carry
the app's own mark in brand green and therefore follow the accent.

## Static assets moved from green to the DEFAULT blue (#2563EB)
These cannot follow a runtime accent, so they now carry the default blue:
- the in-app splash icon (`SplashGate` → `SplashTile`, `assets/brand/app_icon.png`
  = `design/brand/app-icon-blue.png`, the launcher artwork itself — since UI
  polish 12-11 round 2 the splash centre is the app's own icon)
- `android/app/src/main/res/mipmap-*/ic_launcher.png` (launcher icon)
- `android/app/src/main/res/drawable-*/splash_logo.png`,
  `drawable-*/splash_icon_12.png` (native pre-Flutter splash / API 31+
  splash icon) — since UI polish 12-11 the app's OWN launcher icon (design/brand/app-icon-blue.png, one picture for
  day and night), cut by `scripts/brand/build_splash_icon.py`; the
  field is `@color/splash_bg` (#185ED4 — ONE day splash for both modes, no
  `-night` resources), the centre of
  the in-app splash gradient (lib/features/shared/splash_gate.dart)
- Home-screen widget (RemoteViews) colors: `values/widget_colors.xml`,
  `drawable/widget_*.xml`, `ic_widget_power_off.xml` (green accent → blue,
  green-tinted darks → navy). RemoteViews cannot read the Flutter theme.
- Onboarding loop video `assets/login/app-icon-mockup-1080x1350-6s.mp4` and
  its poster frame `design/صفحه ورود/poster.png` (the mockup shows the app
  icon on a phone dock).

Recolor method (reproducible): `scripts/recolor_brand_png.py` — HSV hue
rotation that maps #1AD995 exactly onto #2563EB, applied only to the green
hue band (red badges, neutrals and anti-aliasing untouched). The video used
the equivalent selective ffmpeg filter
`huesaturation=hue=63:colors=g+c:strength=40` (libx264, ~1.4 Mb/s, 60 fps,
no audio — same as the original).

## Launcher icon per accent — investigated, NOT implemented
The only legitimate Android mechanism is `<activity-alias>` entries (one per
preset, each with its own `android:icon`) toggled with
`PackageManager.setComponentEnabledSetting`. Rejected because:
1. **It can kill the running app.** Disabling the currently-enabled
   launcher component makes many launchers / Android versions stop the
   task, even with `DONT_KILL_APP`. AETHONE's VPN service lives in the app
   process, so an accent change could drop the tunnel — the spec forbids an
   accent change affecting connection state.
2. **Unreliable refresh.** Several OEM launchers (MIUI, One UI, some
   Pixel builds) take seconds to minutes to refresh, or remove the pinned
   home-screen shortcut entirely when the alias flips.
3. **Pinned shortcuts / widgets / Quick Settings tile** referencing the old
   component can break or duplicate.
4. A custom (arbitrary HEX) accent could never be represented anyway.

Therefore: the launcher icon is the **default blue** for every accent. The
in-app logo, splash artwork and brand graphics DO follow the selected
accent (presets and custom). This is the honest limitation; it is not
claimed anywhere in the UI that the launcher icon changes.
