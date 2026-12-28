# AETHONE landing page

Static, dependency-free bilingual (فارسی RTL / English LTR) page. No build step, no CDN, no analytics, no network calls.

- `index.html` — markup; Persian text is the no-JS default. Icon sprite (Hicon set from `design/آیکون های اپ`) and the brand mark are inlined.
- `js/site.js` — English strings, language / theme / accent toggles (stored in `localStorage` only), effects, scroll story, looks switcher, slide-to-download.
- `css/site.css` — tokens mirror `lib/core/accent.dart`, `lib/core/app_theme.dart`, `lib/core/design_tokens.dart`; then a spacing / type scale and the sections.
- `assets/` — Vazirmatn variable font (SIL OFL, licence beside it; subset to Basic Latin, Latin-1, Arabic and punctuation), protocol logos (`assets/protocols`), app icon, dot world map (`assets/img/world-dots.svg`, generated from `assets/map/world_50m.bin`), app screenshots (`assets/shots`, English UI in `assets/shots/en`).

## Layout rules (v3)
- Spacing scale 4 · 8 · 12 · 16 · 24 · 32 · 48 · 64 · 96; type scale 13 · 14.5 · 16 · 17.5 · 20 · h3 · h2 28→44 · h1 34→64; max 1200 px, gutters 20 / 32 / 48; body text capped at ~36em.
- Text runs from the start edge (right in Persian, left in English, mirrored by `dir`). Only the two showcase sections — «Looks» and the final «Get it» card — are centred, and they hold short lines only. No section mixes centred and side-aligned text.
- Every section header is the same kicker + h2 + lead. One primary CTA style (slide-to-download), one secondary (outlined button).
- Tap targets ≥ 44 px (header tiles, nav, swatches, tabs, footer links); visible `:focus-visible` rings; text contrast ≥ 4.5:1 in both themes for all eight accents (light theme uses a darkened accent for small accent text).

## Sections
Hero (word blur-in title, gradient sheen, aurora + dot map, tilt phones) → Protocols (decrypting names, combined-protocol marquee) → Story (sticky phone: disconnected → connecting → connected; on phones the step cards slide up over it, on ≥768 px it is a two-column sticky scroll with a progress rail; a «dynamic island» pill shows the state) → Looks (animated tabs, 3D carousel, swipe) → Features (bento grid with small decorative visuals) → Platforms + project status → Install (4 steps) → Get it (border beam card) → footer.

## Screenshots follow theme, accent and language
`assets/shots/<look>-<theme>-<state>-<accent>.webp` — looks `l1`, `l2`, `l3` («سایفون»), themes `light`/`night`, states `disconnected`/`connected` (+ `connecting` for `l3`), all 8 accent presets: 112 real renders of the app's widgets in Persian (540×1174, WebP q80). `assets/shots/en/` holds the same 112 with the English UI (432×939, WebP q70). The page picks the file for the current theme + accent + language (`aethShot()` in `index.html`). Below-the-fold shots are fetched only when they come near the viewport.

Regenerate: `SITE_SHOTS=1 SHOT_DIR=/tmp/site_shots flutter test test/zz_site_shots_test.dart` (add `SITE_LOCALE=en` for the English set; skipped without `SITE_SHOTS`; unset proxy env vars first), then convert each `<look>_<theme>_<state>_<accent>.png` (`one`→`l1`, `two`→`l2`, `psiphon`→`l3`) with e.g. Pillow: `Image.open(p).convert('RGB').resize((540,1174), Image.LANCZOS).save(out, 'WEBP', quality=80, method=6)` (English: `(432,939)`, `quality=70`).

## Motion and performance
Only `transform` / `opacity` animate (plus a short blur on words entering). Looping effects pause while their section is off screen. Pointer-only effects (spotlight, tilt, magnetic buttons, dot-grid spotlight, parallax) need a ≥1024 px screen with a mouse. CSS scroll-driven animations are used where supported (`animation-timeline`), IntersectionObserver / a single passive scroll loop elsewhere. `prefers-reduced-motion: reduce` turns every animation, transition and effect off (the story still works as plain sticky scrolling). First load is about 300–330 KB uncompressed.

Text effects split Persian **by words only** (never letters), so letters stay joined; the scrambling effect is used only on Latin protocol names.

## Credits — effects adapted (re-implemented in vanilla CSS/JS; no source code copied)
| Idea | Source | Licence |
|---|---|---|
| Blur-in text, gradient/shiny text, decrypted text, rotating text, spotlight card | [React Bits](https://reactbits.dev) (github.com/DavidHDev/react-bits) | MIT + Commons Clause |
| Per-word text effect, magnetic, tilt, border trail, animated background (tabs) | [Motion-Primitives](https://motion-primitives.com) (github.com/ibelick/motion-primitives) | MIT |
| Sliding tab indicator | [Animate UI](https://animate-ui.com) (github.com/imskyleen/animate-ui) | MIT + Commons Clause |
| Dynamic-island status pill, border-beam card | [Cult UI](https://cult-ui.com) (github.com/nolly-studio/cult-ui) | MIT |
| Bento grid, sticky-scroll reveal, aurora / spotlight backgrounds (concepts only) | [Aceternity UI](https://ui.aceternity.com) | Aceternity licence |
| Border beam | [Libraries.dev](https://libraries.dev) (github.com/Jakubantalik/Libraries.dev) | MIT |

## Language
`?lang=fa` / `?lang=en`, otherwise the saved choice, otherwise the browser language (Persian → fa, else en).

## Font
IRANYekanX (the app font) is a commercial Fontiran font and is not shipped here. If a web licence is confirmed, add its `@font-face` in `css/site.css` and change `--font-main`.

## Preview locally
`python3 -m http.server -d site 8000` → http://localhost:8000

## Deploy
`.github/workflows/pages.yml` uploads `site/` to GitHub Pages on push to the default branch. For a Cloudflare Pages mirror, point it at this repo with build command empty and output directory `site`.
