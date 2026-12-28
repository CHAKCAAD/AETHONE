# AETHONE landing page

Static, dependency-free bilingual (فارسی RTL / English LTR) page. No build step, no CDN, no analytics.

- `index.html` — markup; Persian text is the no-JS default. Icon sprite (Hicon set from `design/آیکون های اپ`) and the brand mark are inlined.
- `js/site.js` — English strings, language / theme / accent toggles (stored in `localStorage` only), slide-to-download (spring), looks switcher, scroll story, reveals.
- `css/site.css` — tokens mirror `lib/core/accent.dart`, `lib/core/app_theme.dart`, `lib/core/design_tokens.dart`.
- `assets/` — Vazirmatn variable font (SIL OFL, licence beside it), protocol logos (`assets/protocols`), app icon, dot world map (`assets/img/world-dots.svg`, generated from `assets/map/world_50m.bin`), app screenshots (`assets/shots`).

## Screenshots follow the accent
`assets/shots/<look>-<theme>-<state>-<accent>.webp` — looks `l1`, `l2`, `l3` («سایفون»), themes `light`/`night`, states `disconnected`/`connected` (+ `connecting` for `l3`), all 8 accent presets: 112 real renders of the app's widgets (540×1174, WebP q80, ~10–30 KB each). The page picks the file for the current theme + accent (`aethShot()` in `index.html`) and lazy-loads everything below the fold.

Regenerate: `SITE_SHOTS=1 SHOT_DIR=/tmp/site_shots flutter test test/zz_site_shots_test.dart` (skipped without `SITE_SHOTS`; unset proxy env vars first), then convert each `<look>_<theme>_<state>_<accent>.png` (`one`→`l1`, `two`→`l2`, `psiphon`→`l3`) with e.g. Pillow: `Image.open(p).convert('RGB').resize((540,1174), Image.LANCZOS).save(out, 'WEBP', quality=80, method=6)`.

## Motion
Desktop (≥1024 px with a mouse) gets the scroll story (sticky phone: disconnected → connecting → connected), parallax map, phone tilt and card spotlight. CSS scroll-driven animations where supported (`animation-timeline`), IntersectionObserver / scroll fallback elsewhere. `prefers-reduced-motion: reduce` turns all of it off.

Language: `?lang=fa` / `?lang=en`, otherwise the saved choice, otherwise the browser language (Persian → fa, else en).

## Font
IRANYekanX (the app font) is a commercial Fontiran font and is not shipped here. If a web licence is confirmed, add its `@font-face` in `css/site.css` and change `--font-main`.

## Preview locally
`python3 -m http.server -d site 8000` → http://localhost:8000

## Deploy
`.github/workflows/pages.yml` uploads `site/` to GitHub Pages (enable Pages → Source: GitHub Actions). For a Cloudflare Pages mirror, point it at this repo with build command empty and output directory `site`.
