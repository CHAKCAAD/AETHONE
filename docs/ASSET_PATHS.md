# Bundled asset paths (r31)

Every asset the app ships lives under `assets/` with a short ASCII path. Flutter
percent-encodes non-ASCII asset names inside `flutter_assets`, and the owner's
Persian folder and file names produced paths of ~280 characters in the Windows
bundle (beyond MAX_PATH): Inno Setup could not read them, and an install under
Program Files would hit the same limit. The Windows installer workflow now fails
if any bundle path (relative to the Release folder) exceeds 150 characters.

The owner's original files are still committed, byte-identical and unrenamed,
under `design/` as the design record. They are not bundled. When the owner
replaces an artwork, update the copy under `assets/` too.

Moved (generated or ASCII files, `git mv`): `design/flags_png/` -> `assets/flags/`,
`design/patterns_png/` -> `assets/patterns/`, `design/routing/` -> `assets/routing/`,
`design/map/` -> `assets/map/`, `design/login/*.mp4`, `design/صفحه ورود/{poster,gray-*}.png` -> `assets/login/`,
`design/speed_glyphs/{Drop Rain,Hex Wave}.svg` -> `assets/speed/{drop-rain,hex-wave}.svg`.

Fonts stay under `design/fonts/` (already short ASCII; only the six wired `.ttf` files ship).

`design/آیکون اپ/2.svg` is no longer bundled (no code references it).

| Shipped path | Original (design record) |
|---|---|
| `assets/brand/github.svg` | `design/صفحه تنظیمات/لوگو گیت هاب.svg` |
| `assets/icons/activity-4.svg` | `design/آیکون های اپ/Activity 4.svg` |
| `assets/icons/add.svg` | `design/آیکون های اپ/Add.svg` |
| `assets/icons/arrow-swap-horizontal.svg` | `design/آیکون های اپ/Arrow Swap Horizontal.svg` |
| `assets/icons/category.svg` | `design/آیکون های اپ/Category.svg` |
| `assets/icons/chart.svg` | `design/آیکون های اپ/Chart.svg` |
| `assets/icons/close-circle.svg` | `design/آیکون های اپ/Close Circle.svg` |
| `assets/icons/close.svg` | `design/آیکون های اپ/Close.svg` |
| `assets/icons/crop-1.svg` | `design/آیکون های اپ/Crop 1.svg` |
| `assets/icons/danger-triangle.svg` | `design/آیکون های اپ/Danger Triangle.svg` |
| `assets/icons/delete-1.svg` | `design/آیکون های اپ/Delete 1.svg` |
| `assets/icons/discovery-1.svg` | `design/آیکون های اپ/Discovery 1.svg` |
| `assets/icons/down-1.svg` | `design/آیکون های اپ/Down 1.svg` |
| `assets/icons/down-2.svg` | `design/آیکون های اپ/Down 2.svg` |
| `assets/icons/download.svg` | `design/آیکون های اپ/Download.svg` |
| `assets/icons/filter-1.svg` | `design/آیکون های اپ/Filter 1.svg` |
| `assets/icons/filter-5.svg` | `design/آیکون های اپ/Filter 5.svg` |
| `assets/icons/graph-down.svg` | `design/آیکون های اپ/Graph Down.svg` |
| `assets/icons/graph-up.svg` | `design/آیکون های اپ/Graph Up.svg` |
| `assets/icons/home-1.svg` | `design/آیکون های اپ/Home 1.svg` |
| `assets/icons/information-circle.svg` | `design/آیکون های اپ/Information Circle.svg` |
| `assets/icons/instagram.svg` | `design/آیکون های اپ/Instagram.svg` |
| `assets/icons/left-2.svg` | `design/آیکون های اپ/Left 2.svg` |
| `assets/icons/location.svg` | `design/آیکون های اپ/Location.svg` |
| `assets/icons/lock-1.svg` | `design/آیکون های اپ/Lock 1.svg` |
| `assets/icons/map.svg` | `design/آیکون های اپ/Map.svg` |
| `assets/icons/menu-fries.svg` | `design/آیکون های اپ/Menu Fries.svg` |
| `assets/icons/menu-hamburger.svg` | `design/آیکون های اپ/Menu Hamburger.svg` |
| `assets/icons/minus.svg` | `design/آیکون های اپ/Minus.svg` |
| `assets/icons/moon.svg` | `design/آیکون های اپ/Moon.svg` |
| `assets/icons/notification-1.svg` | `design/آیکون های اپ/Notification 1.svg` |
| `assets/icons/off.svg` | `design/آیکون های اپ/Off.svg` |
| `assets/icons/palette.svg` | `design/آیکون های اپ/Palette.svg` |
| `assets/icons/password-1.svg` | `design/آیکون های اپ/Password 1.svg` |
| `assets/icons/profile-1.svg` | `design/آیکون های اپ/Profile 1.svg` |
| `assets/icons/redo.svg` | `design/آیکون های اپ/Redo.svg` |
| `assets/icons/right-2.svg` | `design/آیکون های اپ/Right 2.svg` |
| `assets/icons/scan-1.svg` | `design/آیکون های اپ/Scan 1.svg` |
| `assets/icons/search-1.svg` | `design/آیکون های اپ/Search 1.svg` |
| `assets/icons/security-safe.svg` | `design/آیکون های اپ/Security Safe.svg` |
| `assets/icons/send-1.svg` | `design/آیکون های اپ/Send 1.svg` |
| `assets/icons/send-3.svg` | `design/آیکون های اپ/Send 3.svg` |
| `assets/icons/setting.svg` | `design/آیکون های اپ/Setting.svg` |
| `assets/icons/shield-1.svg` | `design/آیکون های اپ/Shield 1.svg` |
| `assets/icons/shield-cross.svg` | `design/آیکون های اپ/Shield Cross.svg` |
| `assets/icons/shield-plus.svg` | `design/آیکون های اپ/Shield Plus.svg` |
| `assets/icons/shield-star.svg` | `design/آیکون های اپ/Shield Star.svg` |
| `assets/icons/shield-tick.svg` | `design/آیکون های اپ/Shield Tick.svg` |
| `assets/icons/shuffle-1.svg` | `design/آیکون های اپ/Shuffle 1.svg` |
| `assets/icons/situation-1.svg` | `design/آیکون های اپ/Situation 1.svg` |
| `assets/icons/sun-1.svg` | `design/آیکون های اپ/Sun 1.svg` |
| `assets/icons/swap-1.svg` | `design/آیکون های اپ/Swap 1.svg` |
| `assets/icons/tick-circle.svg` | `design/آیکون های اپ/Tick Circle.svg` |
| `assets/icons/tick.svg` | `design/آیکون های اپ/Tick.svg` |
| `assets/icons/time-circle-1.svg` | `design/آیکون های اپ/Time Circle 1.svg` |
| `assets/icons/unlock-1.svg` | `design/آیکون های اپ/Unlock 1.svg` |
| `assets/icons/up-1.svg` | `design/آیکون های اپ/Up 1.svg` |
| `assets/icons/upload.svg` | `design/آیکون های اپ/Upload.svg` |
| `assets/icons/warning.svg` | `design/آیکون های اپ/Warning.svg` |
| `assets/icons/watch-1.svg` | `design/آیکون های اپ/Watch 1.svg` |
| `assets/icons/website.svg` | `design/آیکون های اپ/Website.svg` |
| `assets/icons/wifi.svg` | `design/آیکون های اپ/Wifi.svg` |
| `assets/login/app-icon-mockup-1080x1350-6s.mp4` | `design/login/app-icon-mockup-1080x1350-6s.mp4` |
| `assets/login/gray-cn.png` | `design/صفحه ورود/gray-cn.png` |
| `assets/login/gray-ir.png` | `design/صفحه ورود/gray-ir.png` |
| `assets/login/gray-ru.png` | `design/صفحه ورود/gray-ru.png` |
| `assets/login/gray-tm.png` | `design/صفحه ورود/gray-tm.png` |
| `assets/login/gray-us.png` | `design/صفحه ورود/gray-us.png` |
| `assets/login/poster.png` | `design/صفحه ورود/poster.png` |
| `assets/logo/1.svg` | `design/آیکون اپ/1.svg` |
| `assets/logo/3.svg` | `design/آیکون اپ/3.svg` |
| `assets/logo/mark.svg` | `design/آیکون اپ/آیکون بالای اپ.svg` |
| `assets/map/world_50m.bin` | `design/map/world_50m.bin` |
| `assets/protocols/auto.png` | `design/آیکون پروتکل ها/auto هر دو حالت.png` |
| `assets/protocols/gool-classic.svg` | `design/آیکون پروتکل ها/گول کلاسیک هردو حالت.svg` |
| `assets/protocols/gool-dark.svg` | `design/آیکون پروتکل ها/گول دارک.svg` |
| `assets/protocols/gool-light.svg` | `design/آیکون پروتکل ها/گول لایت.svg` |
| `assets/protocols/lantern-dark.svg` | `design/آیکون پروتکل ها/لنترن دارک.svg` |
| `assets/protocols/lantern-light.svg` | `design/آیکون پروتکل ها/لنترن لایت.svg` |
| `assets/protocols/lantern-selected.svg` | `design/آیکون پروتکل ها/لنترن انتخاب.svg` |
| `assets/protocols/masque-dark.svg` | `design/آیکون پروتکل ها/ماسک دارک.svg` |
| `assets/protocols/masque-light.svg` | `design/آیکون پروتکل ها/ماسک لایت.svg` |
| `assets/protocols/mim-dark.svg` | `design/آیکون پروتکل ها/میم دارک.svg` |
| `assets/protocols/mim-light.svg` | `design/آیکون پروتکل ها/میم لایت.svg` |
| `assets/protocols/psiphon-over-warp.svg` | `design/آیکون پروتکل ها/سایفون اور وارپ.svg` |
| `assets/protocols/psiphon.svg` | `design/آیکون پروتکل ها/سایفون هر دو حالت.svg` |
| `assets/protocols/tor-over-warp.svg` | `design/آیکون پروتکل ها/تور اور وارپ.svg` |
| `assets/protocols/tor.svg` | `design/آیکون پروتکل ها/تور هر دو حالت.svg` |
| `assets/protocols/warp-over-psiphon.svg` | `design/آیکون پروتکل ها/وارپ اور سایفون.svg` |
| `assets/protocols/warp-over-tor.svg` | `design/آیکون پروتکل ها/وارپ اور تور.svg` |
| `assets/protocols/wireguard-dark.svg` | `design/آیکون پروتکل ها/وایرگارد دارک.svg` |
| `assets/protocols/wireguard-light.svg` | `design/آیکون پروتکل ها/وایرگارد لایت.svg` |
| `assets/speed/drop-rain.svg` | `design/speed_glyphs/Drop Rain.svg` |
| `assets/speed/hex-wave.svg` | `design/speed_glyphs/Hex Wave.svg` |
| `assets/speed/needle.svg` | `design/speed_glyphs/عقربه صفحه تست سرعت.svg` |
