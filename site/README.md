# AETHONE landing page

Static, dependency-free bilingual (فارسی RTL / English LTR) page. No build step, no CDN, no analytics.

- `index.html` — markup; Persian text is the no-JS default. Icon sprite (Hicon set from `design/آیکون های اپ`) and the brand mark are inlined.
- `js/site.js` — English strings, language / theme / accent toggles (stored in `localStorage` only), slide-to-download.
- `css/site.css` — tokens mirror `lib/core/accent.dart`, `lib/core/app_theme.dart`, `lib/core/design_tokens.dart`.
- `assets/` — Vazirmatn variable font (SIL OFL, licence beside it), protocol logos (`assets/protocols`), app icon, look-3 screenshots (WebP).

Language: `?lang=fa` / `?lang=en`, otherwise the saved choice, otherwise the browser language (Persian → fa, else en).

## Font
IRANYekanX (the app font) is a commercial Fontiran font and is not shipped here. If a web licence is confirmed, add its `@font-face` in `css/site.css` and change `--font-main`.

## Preview locally
`python3 -m http.server -d site 8000` → http://localhost:8000

## Deploy
`.github/workflows/pages.yml` uploads `site/` to GitHub Pages (enable Pages → Source: GitHub Actions). For a Cloudflare Pages mirror, point it at this repo with build command empty and output directory `site`.
