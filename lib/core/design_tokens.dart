/// AETHONE design tokens — extracted with three-layer evidence
/// (VLM image reads + programmatic pixel measurement + Figma CSS / asset XML)
/// in the phase-1 analysis report (tables 7 & 8). Do NOT change these values
/// ad hoc: where the owner-declared value and pixel measurement differ by ±1
/// (JPEG drift), the OWNER-DECLARED value wins (report §4 rule).
library;

import 'package:flutter/painting.dart';

import 'app_theme.dart';

/// Colors (report table 7). Every value cites its evidence.
///
/// v4.34 — LIGHT MODE: the theme-dependent half of this table reads the
/// process-wide [AethThemeSync.palette] (night ↔ light, owner round 10);
/// the accent family below stays identical in BOTH modes. The night
/// values are the evidence-locked ones this file always carried.
abstract final class AethColors {
  /// Screen background — night `#141C16` (owner-declared) / light `#EDEDED`
  /// (the owner's light-mode CSS). Theme-dependent (v4.34).
  static Color get bgScreen => AethThemeSync.palette.bgScreen;

  /// The BRAND ACCENT (connected / active / selected). Was the const green
  /// `#1AD995`; since the blue-identity redesign it is the user's dynamic
  /// accent (default Blue `#2563EB`) — read from the lerped palette so
  /// widgets and CustomPainters follow accent and mode changes alike.
  static Color get accentConnected => AethThemeSync.palette.accent;

  /// Alias with the redesign's vocabulary.
  static Color get accent => AethThemeSync.palette.accent;

  /// Bright accent tone (highlights, glows, night readouts).
  static Color get accentLight => AethThemeSync.palette.accentLight;

  /// Deep accent tone (pressed states, gradient tails, chart fills).
  static Color get accentDeep => AethThemeSync.palette.accentDeep;

  /// Accent-tinted container (selected cards, chips, icon boxes).
  static Color get accentContainer => AethThemeSync.palette.accentContainer;

  /// Accent border for selected controls.
  static Color get accentBorder => AethThemeSync.palette.accentBorder;

  /// Soft accent glow (alpha baked in).
  static Color get accentGlow => AethThemeSync.palette.accentGlow;

  /// Foreground on accent fills (contrast-picked).
  static Color get onAccent => AethThemeSync.palette.onAccent;

  /// Accent ink for brand artwork (patterns, brand-mark facets, decor).
  static Color get accentArt => AethThemeSync.palette.accentArt;

  /// Accent as text/glyph ink on neutral or tinted surfaces.
  static Color get accentInk => AethThemeSync.palette.accentInk;

  /// Disabled accent.
  static Color get accentDisabled => AethThemeSync.palette.accentDisabled;

  /// Floating surface tier (sheets / popovers / pickers).
  static Color get surfaceFloating => AethThemeSync.palette.surfaceFloating;

  /// Hairline separators / card outlines.
  static Color get hairline => AethThemeSync.palette.hairline;

  /// v4.45 — the owner's standing GREEN gradient (the new protocol-sheet
  /// selected card): 180° `#2FF8B1 0% → #1AD995 100%` (the owner's own
  /// Figma CSS).
  /// Since the redesign: the ACCENT gradient (lerped palette pair).
  static LinearGradient get accentConnectedGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: accentStops,
      );

  /// SNI Manager 2.0 — SEMANTIC result colours (never the accent): a pass,
  /// a warning (timeout / stale / reachability-only) and a failure. Each
  /// has a night and a light tone with readable contrast on [cardDark];
  /// they follow the resolved theme, never the accent pick.
  static Color get semanticSuccess =>
      AethThemeSync.light ? const Color(0xFF15803D) : const Color(0xFF34D399);
  static Color get semanticWarning =>
      AethThemeSync.light ? const Color(0xFFB45309) : const Color(0xFFFBBF24);
  static Color get semanticError =>
      AethThemeSync.light ? const Color(0xFFDC2626) : const Color(0xFFF87171);

  /// Disconnected / error accent — owner + pattern XML `#EA2323`.
  static const Color statusDisconnected = Color(0xFFEA2323);

  /// Text/icon color on the red status pill — night `#75160F` (Figma CSS)
  /// / light `#141C16` (the owner's light CSS «غیرفعال»). Theme-dependent.
  static Color get onPillDisconnected => AethThemeSync.palette.onPillDisconnected;

  /// Text/icon color on the green status pill — night `#123E2B` (Figma CSS
  /// + owner) / light `#141C16` (the owner's light CSS «مــتـصـل»).
  /// Theme-dependent.
  static Color get onPillConnected => AethThemeSync.palette.onPillConnected;

  /// 4-layer pill opacities (Figma CSS Rectangle 26 / 22 / 21 / 20).
  static const double pillGlowOpacity = 0.53;
  static const double pillHaloOpacity = 0.19;
  static const double pillMidOpacity = 0.45;

  // ---- v5 (owner round 19, «نمای 2» redesign) — the new home CSS. ----

  /// The pill gradient's LIGHT end — owner CSS «لایه 1»:
  /// `linear-gradient(266.14deg, #2FF8B1 -4.82%, #1AD995 100%)` (the
  /// connected pill). The dark end is [accentConnected] itself.
  /// Since the redesign: the accent gradient's light end.
  static Color get accentGradientFrom => AethThemeSync.palette.accentGradFrom;

  /// The DISCONNECTED pill gradient — owner CSS «گرادینت قرمز»:
  /// `linear-gradient(180deg, #FF5B5E 0%, #FF383C 100%)`. The deep end
  /// is the pill's own [statusDisconnected] family anchor.
  static const Color pillRedFrom = Color(0xFFFF5B5E);
  static const Color pillRedTo = Color(0xFFFF383C);

  /// v5.2 (owner round 21: «گردینت سبز و قرمزی که توی تغیرات جدید داریم
  /// رو برای المان های سبز و قرمز رنگ دیگه هم اعمال کن») — the new
  /// changes' own gradient pair, carried to EVERY other green/red element
  /// in the app: the home + speed-page Speed Test cores, the look-1 FAB,
  /// the look-1 hero logo tint, the ping readout and the failure caption.
  /// Vertical 180° stops (equal stops = the flat solid at either end of a
  /// crossfade — see [lerpGradientStops]).
  /// Since the redesign: the ACCENT stops (light end → accent end).
  static List<Color> get accentStops => [
        AethThemeSync.palette.accentGradFrom,
        AethThemeSync.palette.accentGradTo,
      ];
  static const List<Color> redStops = [pillRedFrom, pillRedTo];

  /// Crossfades a gradient's stops toward a flat [solid] (t = 0 → the
  /// solid, 1 → the full gradient): a two-stop LinearGradient with EQUAL
  /// colors paints the flat solid, so ONE shader covers the whole tween —
  /// the same trick the pill's own gradient crossfade uses.
  /// Round 32 (owner: «همه چیزهایی که در حالت قطع قرمز هستند باید
  /// طوسی بشن — همون طوسی دکمه تست سرعت نمای ۲») — the plain
  /// DISCONNECTED family is the look-2 home Speed Test button's own idle
  /// grey, reused token-for-token so the two can never drift:
  /// [statusIdle] = [homeIdleCore] (the flat core: light `#334155` /
  /// night `#36435E`) and [statusIdleHalo] = [homeIdleLayer] (the α
  /// layers' ink: light `#1E293B` / night `#36435E`). Both ride the
  /// palette lerp, so a theme switch recolors them in lockstep. RED
  /// ([statusDisconnected] / [redStops]) is now reserved for genuine
  /// errors (the failed state, failure captions, destructive confirms).
  static Color get statusIdle => AethThemeSync.palette.homeIdleCore;
  static Color get statusIdleHalo => AethThemeSync.palette.homeIdleLayer;

  /// The idle family as gradient stops — FLAT (equal stops), exactly like
  /// the speed button's flat core («گرادینت روش اعمال نشه»).
  static List<Color> get idleStops => [statusIdle, statusIdle];

  /// The "off" (not connected) stops for a failure blend [failT]: 0 = the
  /// plain grey idle family, 1 = the red error family.
  static List<Color> offStops(double failT) => [
        Color.lerp(statusIdle, redStops[0], failT)!,
        Color.lerp(statusIdle, redStops[1], failT)!,
      ];

  static List<Color> lerpGradientStops(
          List<Color> stops, Color solid, double t) =>
      [Color.lerp(solid, stops[0], t)!, Color.lerp(solid, stops[1], t)!];

  /// v5.3 — the look-2 connect button's BASE («3»: 160×160, r60) is now a
  /// STATE-tinted TRANSLUCENT layer (the owner's new CSS):
  ///   disconnected  light rgba(54,54,54,0.10) · night rgba(66,66,66,0.19)
  ///   connected     light rgba(26,217,149,.10)→rgba(47,248,177,.10)
  ///                 night rgba(26,217,149,0.05)
  /// The alphas ride inside the palette colors, so the 420 ms mode tween
  /// lerps them in lockstep. [ConnectButtonGlow] composes the two stops
  /// into ONE vertical shader (equal stops = the flat solid).
  static Color get connectBaseIdle => AethThemeSync.palette.connectBaseIdle;
  static Color get connectBaseLiveTop =>
      AethThemeSync.palette.connectBaseLiveTop;
  static Color get connectBaseLiveBottom =>
      AethThemeSync.palette.connectBaseLiveBottom;

  /// v5 — the selected-flag ring («Ellipse 74»: 4px `#F4F4F4` in light,
  /// `#1C1C1C` at night — the owner's dark CSS).
  static Color get flagRing => AethThemeSync.palette.flagRing;

  /// v5.2 — the DISCONNECTED pattern artwork's ink (the round-21
  /// theme-transition fix): the art's own `#110000` by day, WHITE at
  /// night, LERPED by the shell's own 420 ms mode tween so the patterns
  /// recolor in lockstep with every other surface (never a binary snap,
  /// never a second, offset tween).
  static Color get patternInk => AethThemeSync.palette.patternInk;

  /// Protocol-sheet tile chip bg — light `#F4F4F4` (owner CSS «انتخاب
  /// پروتکل»); night rides the HOME dark-mode card family `#1C1C1C`
  /// (round 24: «رنگ بندی بخش انتخاب پروتکل در حالت دارک مود … باید از
  /// رنگ های دارک مود صفحه اصلی استفاده کنی»). Theme-dependent.
  static Color get protoSheetChip => AethThemeSync.palette.protoSheetChip;

  /// Protocol-sheet PANEL surface — light `#FFFFFF` (owner CSS Rectangle
  /// 88); night rides the HOME dark-mode page bg `#000000` (round 24:
  /// the sheet follows the home screen's own dark family — bg panel,
  /// card chips — instead of the old standalone `#0F1511`). A DEDICATED
  /// slot, deliberately NOT [cardDark]: the round-22 re-cut made that
  /// the home-card family (`#F4F4F4` light), which would render the
  /// panel the SAME color as its own chips. Theme-dependent.
  static Color get protoSheetBg => AethThemeSync.palette.protoSheetBg;

  /// v5.3 — the HOME speed-test button's DISCONNECTED family (the owner's
  /// new CSS «Group 13»): the α layers — light rgba(17,0,0,α) → night
  /// rgba(66,66,66,α) — and the flat core — light `#363636` / night
  /// `#424242`. Split from the speed PAGE's own [speedIdleLayer] by the
  /// decree «دکمه تست سرعت باید به رنگ قبلیش برگرده و گرادینت روش اعمال
  /// نشه»: the PAGE button keeps its previous family, the HOME button
  /// carries the new dark one.
  static Color get homeIdleLayer => AethThemeSync.palette.homeIdleLayer;
  static Color get homeIdleCore => AethThemeSync.palette.homeIdleCore;

  /// v5.3 — the look-2 sheet's committed shadow ink (light
  /// rgba(0,0,0,0.09) / night rgba(255,255,255,0.09), the owner's dark
  /// CSS «Rectangle 87»); the alpha rides inside the palette color.
  static Color get panelShadowInk => AethThemeSync.palette.panelShadowInk;

  /// Gold accent on mim / gool-classic protocol icons (asset XML `#997A35`).
  static const Color goldAccent = Color(0xFF997A35);

  /// DOWN stat icon box (pixel, connected-look1 @ y=800) — night `#0A4F33` /
  /// light rgba(0,213,137,0.30) (owner CSS Rectangle 11). Theme-dependent.
  static Color get statDownBg => AethThemeSync.palette.statDownBg;

  /// UP stat icon box (pixel) — night `#3A1C1C` / light rgba(230,57,70,
  /// 0.20) (owner CSS Rectangle 12). Theme-dependent (v4.34).
  static Color get statUpBg => AethThemeSync.palette.statUpBg;
  /// v4.34 — theme-dependent: night `#652325` / light a 35 % tint of the
  /// CSS red (the light frames show no border on the UP box).
  static Color get statUpBorder => AethThemeSync.palette.statUpBorder;

  /// Dark cards (protocol / stats / FAB column) — night: pixel-measured on
  /// the four reference frames at y 706–845 (samples #0F1511/#0e1410/
  /// #101511; JPEG drift ±2), DARKER than the screen bg; light: `#FFFFFF`
  /// (owner CSS «بکگراند بخش انتخاب پروتکل»). Theme-dependent (v4.34).
  static Color get cardDark => AethThemeSync.palette.cardDark;

  /// Top-bar icon tiles — owner Figma CSS «Rectangle 9»: 50x50, radius 16,
  /// shadow 0 4 4 rgba(0,0,0,0.25); night fill `#0F1510`, light `#FFFFFF`
  /// (v4.11 + v4.34). Theme-dependent.
  static Color get topTile => AethThemeSync.palette.topTile;

  /// The «Rectangle 9» top-tile drop shadow — night rgba(0,0,0,0.25)
  /// 0 4 4 / light transparent (v4.35, owner round 11 item 1: the two top
  /// buttons carry NO shadow in light mode). Theme-dependent.
  static Color get tileShadow => AethThemeSync.palette.tileShadow;

  /// Dark stroke of the on-core icons per the owner Figma CSS
  /// (Activity 4 vector: border 1.5px #0D4D36).
  /// Since the redesign: the ink on accent fills (contrast-picked).
  static Color get onCoreDark => AethThemeSync.palette.onAccent;

  /// v4.35 (owner round 11, item 9): the speed-test start button's REST
  /// glyph — WHITE in BOTH modes (the owner's light-mode CSS «border: 1.5px
  /// solid #FFFFFF»; night was already white). Const by decree: it never
  /// rides the palette lerp, the running glyph stays [onCoreDark].
  static const Color speedIconRest = Color(0xFFFFFFFF);

  /// Protocol-logo box inside the protocol card — night `#2D323D` (crop
  /// read) / light `#E8ECEA`. Theme-dependent (v4.34).
  static Color get cardIconBg => AethThemeSync.palette.cardIconBg;

  // ---- v4.16 protocol sheet (measured on the sheet frame) ----
  /// The 66×66 subtile insets inside the family cards — night #1A261C
  /// measured, LIGHTER than the card (a raised inner square); light
  /// `#EFEFEF` (derived). Theme-dependent (v4.34).
  static Color get sheetSubtile => AethThemeSync.palette.sheetSubtile;

  /// The grab handle (#D9D9D9 measured, lum 218).
  static const Color sheetHandle = Color(0xFFD9D9D9);

  /// The unselected TRACK fill (pill tracks, switches; originally the
  /// v4.16 descriptions-card fill, #0C120F measured). Night `#0C120F` /
  /// light `#E4E7E5` (derived). Theme-dependent (v4.34).
  static Color get sheetDescCard => AethThemeSync.palette.sheetDescCard;

  /// Chevron on the protocol card (crop read coral-red `#E74C5B`).
  static const Color chevronRed = Color(0xFFE74C5B);

  /// Three tiny chevrons under the FAB column slot (crop read #C1303C-ish
  /// red, measured on حالت متصل-ضاهر1 at x 334–346, y 800–820).
  static const Color fabChevrons = Color(0xFFC1303C);

  /// Primary text/icon ink — night `#FFFFFF` / light `#141C16` (owner:
  /// «متن ها و آیکون های روی کارت … باید به رنگ 141C16 در لایت مود»).
  /// Theme-dependent (v4.34).
  static Color get textPrimary => AethThemeSync.palette.textPrimary;

  /// v4.41 (owner round 17, item 10): the AETHONE lockup's TEXT — pinned
  /// PURE WHITE at night («متن AETHONE بالای صفحه اصلی باید در حالت نایت
  /// مود سفید باشه»); light keeps the theme ink. Reads the RESOLVED
  /// binary slot ([AethThemeSync.light]), not the lerped palette, so no
  /// cross-fade frame, restore seed or stale-palette edge can ever render
  /// the wordmark dark at night.
  ///
  /// v1.0.0 (round 18): light mode pins PURE BLACK («متن aethone بالای
  /// صفحه اصلی … در حالت لایت مود باید مشکی رنگ باشه») — the symmetric
  /// decree: white at night, black in light, both resolved slots, never
  /// the lerped palette.
  static Color get wordmarkInk => AethThemeSync.light
      ? const Color(0xFF000000)
      : const Color(0xFFFFFFFF);

  /// Secondary/muted text — night `#8E8E93` (VLM read) / light `#A3A3A3`
  /// (the light CSS «UP:»/«DOWN:» label color). Theme-dependent (v4.34).
  static Color get textSecondary => AethThemeSync.palette.textSecondary;

  /// v5.3 — the look-2 «UP:»/«DOWN:» LABEL ink: the owner's new dark CSS
  /// pins it `#FFFFFF`; light keeps the committed light CSS's muted
  /// `#A3A3A3`.
  static Color get statLabel => AethThemeSync.palette.statLabel;

  // ---- v4.23 onboarding («صفحه شروع» frames) ----

  /// The dim stepper state — bars + icons of the INACTIVE steps, measured
  /// on all four wizard frames (night #15553B; the bright state is the
  /// accent). Light: `#CBE9DC` (derived). Theme-dependent (v4.34).
  static Color get stepDim => AethThemeSync.palette.stepDim;

  /// The two light-gray tiles (system-language gear, routing «none» ✕) —
  /// fill #D9D9D9 measured on both frames.
  static const Color tileGray = Color(0xFFD9D9D9);

  /// Glyph ink on the gray tiles (dark indigo #353051/#363152 measured).
  static const Color tileGrayInk = Color(0xFF353051);

  /// The amber Shield Star on the selected «اتوماتیک» card (#DFC62F
  /// measured on the step-4 frame; brighter than [goldAccent]).
  static const Color autoShieldAmber = Color(0xFFDFC62F);

  /// The edge patterns render at low opacity on the wizard frames (the
  /// art peaks ≈24% over the background — measured on all five frames).
  static const double obPatternOpacity = 0.24;

  // ---- v6 login («صفحه ورود») — the five frames' OWN light palette,
  // pinned const by construction: the login only ever runs BEFORE a theme
  // pick exists (the wizard itself owns no theme step — that pick lives in
  // settings), so following the app palette would render the committed
  // white design in the night default instead. Every value measured on
  // the frames. ----

  /// The white bottom sheet (`#FFFFFF`, Rectangle 90).
  static const Color loginSheet = Color(0xFFFFFFFF);

  /// Titles, labels and chevrons (`#141C16`).
  static const Color loginInk = Color(0xFF141C16);

  /// The glyph tile + the nav pills' fill (`#F4F4F4`).
  static const Color loginBox = Color(0xFFF4F4F4);

  /// The welcome/done descriptions (`#000000`, w300).
  static const Color loginDescInk = Color(0xFF000000);

  /// The INACTIVE indicator dots — white at 60% over the dark notch
  /// video (rgba(255,255,255,0.6), Rectangle 92–95).
  static const Color loginDot = Color(0x99FFFFFF);

  /// The unselected look-1 logo tint — the frames' flat gray
  /// (`#787878`, Group 144's two vectors).
  static const Color loginLookGray = Color(0xFF787878);

  // ---- UI polish 12-11 — THE ONE-STAGE SPLASH (owner: «اسپلش دو مرحله
  // داره … رنگ‌ها قشنگ نیست»; reference: splash.svg, 402×874) ----

  /// The splash field's FLAT colour — the native launch window's
  /// `@color/splash_bg` and the first Flutter frame. It is the centre of
  /// [splashGradient], which SplashGate fades in from it. UI polish
  /// 12-11 r2 (owner): ONE splash — the day one — in BOTH modes, native
  /// (no `-night` resources) and Flutter (night mode ignored), so the
  /// native frame and the first Flutter frame can never disagree.
  static const Color splashBg = Color(0xFF185ED4);

  /// The splash field's gradient (reference: #2E86FF → #0236A8, the
  /// diagonal top-left → bottom-right).
  static const List<Color> splashGradient = [
    Color(0xFF2E86FF),
    Color(0xFF0236A8),
  ];

  /// The cyan glow of the splash field (top-end).
  static const Color splashSpark = Color(0xFF22D3EE);


  // ---- v4.24 speed test («صفحه تست سرعت») — measured programmatically on
  // the three committed frames (قبل از شروع / در حال تست سرعت / اتمام
  // تست سرعت): tile-box corner grids + polar midline sampling. ----

  /// The gauge track at rest — a shade DARKER than the bg (night #0A0F0B
  /// read at all 19 midline angles on the idle + done frames; light
  /// `#E0E0E0`, the same relation against #EDEDED). Theme-dependent.
  static Color get speedTrack => AethThemeSync.palette.speedTrack;

  /// The gauge track while a phase runs (night #16543B on the running
  /// frame — the step-dim green family; light `#C8E9DA`, derived).
  /// Theme-dependent (v4.34).
  static Color get speedTrackLive => AethThemeSync.palette.speedTrackLive;

  /// The progress fill's tail at the 180° end (#0C7650, running frame).
  static Color get speedFillTail => AethThemeSync.palette.accentDeep;

  /// The progress fill's head at the leading edge (#1ACE8D, running frame;
  /// within JPEG drift of [accentConnected] — kept distinct, evidence rule).
  static Color get speedFillHead => AethThemeSync.palette.accentLight;

  /// The rest-state core of the page's start button — v4.33: the owner's
  /// own CSS (Rectangle 13) says `#080C09`; it flips to [accentConnected]
  /// while running. v4.34 light: `#FFFFFF` (the card family).
  /// Theme-dependent.
  static Color get speedCoreRest => AethThemeSync.palette.speedCoreRest;

  /// v4.33 (owner CSS, «در حالت قبل از استارت تست»): the start button's
  /// inner layers are BLACK at rest — rgba(17,0,0,0.19) halo and
  /// rgba(17,0,0,0.45) mid — under the permanent green glow; the pair
  /// flips to the accent family while running. v4.34 light: the ink tint
  /// `#141C16` under the same opacities. Theme-dependent.
  static Color get speedIdleLayer => AethThemeSync.palette.speedIdleLayer;

  /// v4.33 (owner CSS, the look-2 connect button «Hicon / Linear / Off»):
  /// the power glyph's stroke on the GREEN core = `#0D5138`.
  static Color get onConnectCore => AethThemeSync.palette.onAccent;

  /// v4.33 (owner CSS, Rectangle 13 — the wizard CTA): the continue /
  /// «برو بریم» button's fill `#0F1510` (the dark-card family). v4.34
  /// light: `#FFFFFF` (the CTA is a card; its label is [textPrimary]).
  /// Theme-dependent.
  static Color get obCtaBg => AethThemeSync.palette.obCtaBg;

  /// Jitter tile bg (night #0A394B / light rgba(0,143,213,0.15) — the CSS
  /// icon-box tint pattern); its icon #008FD5 both modes. Theme-dependent
  /// bg (v4.34).
  static Color get speedTileJitter => AethThemeSync.palette.speedTileJitter;
  static const Color speedIconJitter = Color(0xFF008FD5);

  /// Ping tile bg (night #3A3C17 / light rgba(230,216,58,0.18)); its icon
  /// #E6D83A both modes. Theme-dependent bg (v4.34).
  static Color get speedTilePing => AethThemeSync.palette.speedTilePing;
  static const Color speedIconPing = Color(0xFFE6D83A);

  /// The DOWN tile bg is the home panel's own [statDownBg]; its icon —
  /// night #01D589 measured EXACT / light #00D589 (owner CSS Graph Down).
  /// Theme-dependent (v4.34).
  static Color get speedIconDown => AethThemeSync.palette.speedIconDown;

  /// The UP tile bg is the home panel's own [statUpBg]; its icon — night
  /// #E83946 measured EXACT / light #E63946 (owner CSS Graph Up).
  /// Theme-dependent (v4.34).
  static Color get speedIconUp => AethThemeSync.palette.speedIconUp;
}

/// Shape & effect tokens (report table 8, Figma CSS + owner CSS v4.11).
abstract final class AethRadius {
  /// v5 («نمای 2») — the status pill is ONE solid gradient layer: 126×30,
  /// `border-radius: 9px` (owner CSS «لایه 1»). The v4.11 three-layer
  /// halo/mid stack and the soft under-shadow are RETIRED by the redesign.
  static const double pillCore = 9;

  /// v6 (owner round 23) — the LOOK-1 pill's three radii («Group 119»):
  /// the halo 140×38 r13 · the mid 132.88×32 r11 · the core 125.76×26 r9.
  static const double pillL1Halo = 13;
  static const double pillL1Mid = 11;
  static const double pillL1Core = 9;

  /// Speed Test button radii — v5 owner CSS (Group 13): 74 r32 / 62 r27 /
  /// 44 r17 (the home button's three crisp layers; the blurred 96 glow
  /// is gone from HOME — the speed PAGE's own start button keeps it as
  /// [speedStartGlow]).
  static const double speedHalo = 32;
  static const double speedMid = 27;
  static const double speedCore = 17;

  /// The speed-test PAGE's start button — its outer glow layer radius
  /// (the v4.33 «Group 11» composition the page still renders).
  static const double speedStartGlow = 32;

  /// v5 — the look-2 CONNECT button (owner CSS «Group 45», re-cut round
  /// 23): the THREE-layer composition — the outer squircle 160×160 r62
  /// («3», state-tinted α .16) · the mid 132×132 r46 («4», state-tinted
  /// α .45) · the gradient core 108.17² r41 («1») with the Off glyph
  /// 48×48 in WHITE on top.
  static const double connectBase = 62;
  static const double connectMid = 46;
  static const double connectCore = 41;

  /// Dark cards — corner radius pixel-measured on the reference frames:
  /// protocol card (62 tall) and stat cards (65 tall) both ≈16.
  static const double card = 16;

  /// v5 — the redesigned protocol card: 336×62, `border-radius: 17px`
  /// (owner CSS «Rectangle 13»).
  static const double protocolCard = 17;

  /// FAB column container radius (65×138 squircle column, ≈20).
  static const double fabColumn = 20;

  /// FAB squircle radius (48×48, ≈14).
  static const double fab = 14;
}

/// Geometry tokens. The reference frame is iPhone 17 Pro **402×874**; all
/// component sizes below are expressed in reference pixels and scaled by
/// `screenWidth / 402` at render time (report §4.2).
abstract final class AethGeometry {
  static const double refWidth = 402;
  static const double refHeight = 874;

  /// Hero logo: 164dp, top 292.7 (Figma XML) → horizontal center.
  static const double heroSize = 164;

  /// v8a — the hero's ShimmerEdge frame: the rounded-rect that reads
  /// as the connect button's own edge in look 1. The ratio mirrors the
  /// app's squircle language (the Group-45 core is r41 on 108.17 ≈ 0.38).
  static const double heroEdgeRadius = 62;

  /// Bottom connect button (look 1): ~48×48 at (312,784)–(360,832);
  /// moves UP by 72px when connected (pixel-verified 784 → 712).
  static const double connectButtonSize = 48;
  static const double connectButtonRise = 72;

  /// Edge patterns — v5 («نمای 2»): the owner's new artwork pair (ZIP
  /// «پترن سمت چپ/راست», canvases 534×1593 left / 594×1848 right at 3×).
  /// The canvases render at their OWN design scale (44 % / 49 % of the
  /// 402 reference width), hugging their screen edges exactly like the
  /// committed mockups (template-matched: the LEFT art's centre rides at
  /// ≈27 % of the screen height, the RIGHT art's ink ends ≈48–49 % —
  /// both measured on «نمای 2-متصل/قطع»).
  static const double patternLeftCanvasW = 178; // 534 / 3
  static const double patternRightCanvasW = 198; // 594 / 3
  static const double patternLeftAspect = 1593 / 534; // h/w of the canvas
  static const double patternRightAspect = 1848 / 594;

  /// Art bounds inside the new canvases (PIL alpha>30 profile): the LEFT
  /// art occupies canvas rows 372–1011 (hugging the canvas's LEFT edge,
  /// cols 0–267), the RIGHT art rows 656–1147 (hugging its RIGHT edge,
  /// cols 324–593).
  static const double patternLeftArtTopRow = 372;
  static const double patternLeftArtRows = 639; // 372..1011
  static const double patternRightArtTopRow = 656;
  static const double patternRightArtBottomRow = 1147; // art rows 656..1147

  /// v5 placement anchors (fractions of the LIVE screen height, from the
  /// mockup measurement): the LEFT art's CENTRE sits at 27 %, the RIGHT
  /// art's BOTTOM ink edge at 48.5 %.
  static const double patternLeftAnchor = 0.27;
  static const double patternRightAnchor = 0.485;

  /// v6 (owner round 23, RE-CUT round 24: «در نمای 1 صفحه اصلی پترن سمت
  /// راست رو کمی پایین تر بیار و پترن سمت چپ رو کمی بالاتر ببر در حدی
  /// که هر دو از وسط صفحه فاصله کمی داشته باشن») — LOOK 1's own
  /// placement, both connection states: the round-23 third-of-the-screen
  /// throw is retired — each art's INK CENTRE now rides only a LITTLE off
  /// the middle: the LEFT art slightly BELOW it (58 % of the live
  /// height), the RIGHT art slightly ABOVE it (42 %), so the pair frames
  /// the central connect element instead of leaving the middle empty.
  static const double patternLeftAnchorLookOne = 0.58;
  static const double patternRightAnchorLookOne = 0.42;

  /// v4.12 — owner «کمی از بالا کل اپ رو فاصله بده تا اپ وارد فرورفتگی
  /// نمایش درصد شارژ و ... گوشی نشه»: extra top gap UNDER the SafeArea so
  /// the content never crowds the status bar / notch on any device.
  static const double topSafeExtraGap = 12;

  /// v5 — the look-2 CONNECT button composition (the owner's round-23 CSS
  /// «Group 45», 160×160 at the hero position left:121 top:307): the outer
  /// squircle 160² r62 («3») + the mid 132² r46 («4») + the gradient core
  /// 108.17² r41 («1») + the Off glyph 48×48 in WHITE. The whole group IS
  /// the button's layout box.
  static const double connectGroupSize = 160;
  static const double connectMidSize = 132;
  static const double connectCoreSize = 108.17;
  static const double connectIconSize = 48;

  /// v4.33 — the look page's look-2 preview renders the FULL composition
  /// (ConnectButtonGlow) scaled to this group size (the frame's preview
  /// measures ≈150 total / ≈66 core).
  static const double obPreviewGroupSize = 150;

  /// Status pill group — v5 owner CSS («Group 8»/«لایه 1"): ONE gradient
  /// layer 126×30 (r9) centered on the frame (x 136–262, y 198–228); the
  /// Shield Tick glyph 20×20 and the 16px/600 label ride it in WHITE.
  static const double pillWidth = 126;
  static const double pillHeight = 30;
  static const double pillIconSize = 20;

  /// v6 (owner round 23, the look-1 CSS «Group 119»/«Group 8») — the LOOK-1
  /// status pill is the THREE-LAYER chip 140×38 at (131, 605): the halo
  /// 140×38 r13 · the mid 132.88×32 r11 · the core 125.76×26 r9, with the
  /// Shield glyph 20×20 and the 16px/600 label. Look 2 keeps the single
  /// 126×30 gradient chip above.
  static const double pillL1Width = 140;
  static const double pillL1Height = 38;
  static const double pillL1MidWidth = 132.88;
  static const double pillL1MidHeight = 32;
  static const double pillL1CoreWidth = 125.76;
  static const double pillL1CoreHeight = 26;
  static const double pillL1IconSize = 20;

  /// Top-bar icon tile (owner CSS Rectangle 9): 50×50; v5 («نمای 2»): the
  /// glyph ink measures ≈28–30 on the committed frames → glyph ≈32.
  static const double topTileSize = 50;
  static const double topTileIcon = 32;
  static const double topTileRadius = 16;

  // -------------------------------------------------------------------
  // 2026-12-21 — «نمای ۳ (سایفون)», the owner's wireframes (402×874):
  // the status orb Ø192 (Ø224 connected) centred at y 370; the stats row
  // 53 tall at y 548 (the speed circle 53², the stat chips 53²); the flag
  // wheel as look 2; the bottom row 62 tall at y 775 (protocol disc 62²
  // at x 33 · status disc 62² at x 110 · the slide track 259 → 182 wide,
  // its knob 62²) with the 37px bottom margin.
  // -------------------------------------------------------------------
  static const double look3OrbSize = 192;
  static const double look3OrbSizeConnected = 224;
  static const double look3SpeedSize = 53;
  static const double look3StatChip = 53;
  static const double look3RowHeight = 62;
  static const double look3RowGap = 15;
  static const double look3OrbShadowBlur = 34;

  /// Brand mark behind the wordmark (آیکون اپ/2.svg) — measured on the
  /// reference frames: 37×39 px centered on the wordmark center.
  static const double brandMarkSize = 38;
  static const double wordmarkFontSize = 15;

  /// v5.3 — the HOME wordmark: the owner's new dark CSS pins it 18px/800
  /// («AETHONE … font-weight: 800; font-size: 18px»); the other pages
  /// keep the standing 15px lockup above.
  static const double homeWordmarkFontSize = 18;
  static const double wordmarkLetterSpacing = 1.1;

  // (v5 «نمای 2»: the pill's v4.10 tuned blur + Figma box-shadow pair are
  // RETIRED with the three-layer pill — the redesign is one crisp gradient
  // layer with no shadow, per the owner's new CSS.)

  /// Page horizontal padding — pixel-measured v4.10: bottom-panel cards span
  /// x 33–370 and the top-bar icons start at x 45 (= 33 + 12 IconButton
  /// padding) on the 402-wide reference frame.
  static const double pageHPadding = 33;

  /// Flags: 42×42 tiles, selected 52 (pixel-measured on the reference flags
  /// row y 161–212); carousel pitch 72. Assets are 256×256 PNGs.
  /// v5: the clips are CIRCULAR (radius ≈ 0.47·size — owner CSS image
  /// radii 60/70px at 3×) and the selected centre flag rides a 4px ring
  /// («Ellipse 74», 58×58 #F4F4F4).
  static const double flagSize = 42;
  static const double flagSizeSelected = 52;
  static const double flagPitch = 72;
  /// Round 27 (item 5) — the flags are no longer near-circles: their
  /// corner follows the app's general element rounding (the settings icon
  /// chip 11/36, the top tiles 16/50 ≈ 0.30 of the side), on the home
  /// wheel and in the settings location pickers alike.
  static const double flagRadiusFactor = 0.30;

  /// The selection ring's corner, concentric with the selected flag's
  /// (the ring's inner edge sits (ring − flag) / 2 outside the flag).
  static const double flagRingRadius =
      flagSizeSelected * flagRadiusFactor +
      (flagRingSize - flagSizeSelected) / 2;
  static const double flagRingSize = 58;
  static const double flagRingBorder = 4;

  // -------------------------------------------------------------------
  // v5 («نمای 2» redesign) — the look-2 vertical rhythm, measured on the
  // committed mockups «نمای 2-متصل/قطع» (402×874 @3×). All values in
  // reference pixels BELOW the top bar (which itself sits at design y 34
  // under the status area — the app keeps its SafeArea+12 convention).
  // -------------------------------------------------------------------

  /// Top-bar bottom → status pill top: design y 84 → 198.
  static const double gapTopbarToPill = 114;

  /// The connect button's bottom → the panel's top edge: design y 467 →
  /// 470 — the white base all but TOUCHES the panel (the merged-blob look).
  static const double gapHeroToPanel = 3;

  /// The panel's top edge → the speed-test row: design y 470 → 532 (the
  /// curved sheet's empty crown above the stats row).
  static const double panelTopPad = 62;

  /// The speed row (74 tall: button 164–238 × 532–606) → the flags band's
  /// RING top (the Ellipse-74 ring starts at design y 633, 3px above the
  /// 52px flags it centres): design y 606 → 633.
  static const double gapStatsToFlags = 27;

  /// The flags band (the 58-tall ring, y 633–691) → the country row block
  /// («Group 115», 45 tall, y 703–748): design y 691 → 703.
  static const double gapFlagsToRow = 12;
  static const double countryRowHeight = 45;

  /// The country row block → the protocol card: design y 748 → 775.
  static const double gapRowToCard = 27;

  /// The protocol card (62 tall, y 775–837) → the screen bottom (874):
  /// the FULL 37px design margin, measured crown-down on the mockup —
  /// the sheet's content is TOP-anchored from its crown, so the card
  /// lands at design y 837 on every device and this margin is what
  /// remains below it (the reference's ~34px home-indicator zone rides
  /// INSIDE it). A taller live nav inset (3-button bar) lifts the card
  /// above the bar via the max() in the sheet.
  static const double gapCardToBottom = 37;

  /// v5.3 (the owner's new CSS «Group 124»/«Group 4»/«Group 5»): the stat
  /// groups' Graph glyph 30×30 at x 32 (DOWN) / x 280 (UP), 17px
  /// icon→text gap (icon 32–62, label 79), the label 13px/w200 over the
  /// value 14px/w400, both 18px line-height. The groups sit 6px BELOW
  /// the speed band's centre (the icon's centre rides at y 575, the
  /// band's at 569) — [statGroupNudge]. Owner: the row is SYMMETRIC —
  /// DOWN hugs x 32 on the left, UP mirrors it hugging x 370 on the right
  /// (the same 32px inset) — [statRowPadLeft]/[statRowPadRight].
  static const double statGlyphSize = 36;
  static const double statGlyphTextGap = 17;
  static const double statGroupNudge = 6;
  static const double statRowPadLeft = 32;
  static const double statRowPadRight = 32;

  /// Speed Test button group — v5 owner CSS (Group 13): 74×74 at
  /// (164,532); layers 74 r32 / 62 r27 / 44 r17; icon 28×28 in WHITE.
  static const double speedGroupSize = 74;
  static const double speedMidSize = 62;
  static const double speedCoreSize = 44;
  static const double speedIconSize = 28;

  /// The SPEED-TEST PAGE's own start button keeps the v4.33 «Group 11»
  /// composition (untouched by the home redesign): 96×96 blurred glow +
  /// the 74/62/44 stack under it.
  static const double speedStartGroupSize = 96;
  static const double speedStartGlowOpacity = 0.53;
  static const double speedStartGlowBlur = 57;

  /// v5 — the curved bottom-sheet's shadow (owner CSS «Rectangle 87» + the
  /// committed SVG filter): `0 -16 95 rgba(0,0,0,0.09)` = σ 47.5, dy −16.
  static const double panelShadowSigma = 47.5;
  static const double panelShadowDy = -16;
  static const double panelShadowAlpha = 0.09;

  /// v5 — the panel's curved crown, normalized to the panel's own top edge
  /// (owner SVG path, design px): flat rim 0–96, the U-dip sinks to +30 in
  /// the centre (x 182–215), rim again from 301. X values are fractions of
  /// the LIVE width so the curve reflows on every device.
  static const double panelDipX1 = 96.157;
  static const double panelDipCx1 = 146.704;
  static const double panelDipX2 = 182.664;
  static const double panelDipX3 = 214.836;
  static const double panelDipCx2 = 250.796;
  static const double panelDipX4 = 301.343;
  static const double panelDipDepth = 30.0; // 141.148 − 111

  /// Bottom panel rows (pixel-measured v4.10, ref frame 402×874):
  /// protocol card y 706–768 (62), stat cards y 776–841 (65),
  /// FAB column x 305–370 (65×138), gap protocol→stats 8, cards→column 7.
  static const double protocolCardHeight = 62;
  static const double statCardHeight = 65;
  static const double statIconBoxSize = 48;
  static const double fabColumnWidth = 65;
  static const double fabColumnHeight = 138;
  static const double protocolLogoSize = 30;

  /// Vertical rhythm gaps (ref frame): topbar→location 21,
  /// speed-group(96)→pill 1 (design y604→605), pill(38)→panel 63
  /// (design y643→706), panel→bottom 30. (v4.11 — owner CSS Group 8/11.
  /// v5: the old location→flags gap is retired with the v4.13 band order
  /// — the new band owns [gapFlagsToRow] instead.)
  static const double gapTopbarToLocation = 21;
  /// v6 (owner round 23: «در نمای 1 دکمه تست سرعت به دکمه نمای وضعیت
  /// اتصال چسبیده … باید کمی فاصله داشته باشن») — the v4.11 1px kiss is
  /// retired; the speed button and the (now 38px-tall) look-1 pill breathe
  /// 14 design px apart.
  static const double gapSpeedToPill = 14;
  static const double gapPillToPanel = 63;
  static const double gapPanelToBottom = 30;

  /// Location header (v4.13 — owner round-4 re-clarification): the map icon
  /// sits at the EXACT screen centre, the country name renders in the LEFT
  /// slot and the ping/آفلاین in the RIGHT slot. [locationSideGap] is the
  /// gap between each text and the icon box (measured 65/60 on
  /// حالت متصل-ضاهر1 — symmetrized to 62 so both texts breathe alike and
  /// the centre can never drift).
  static const double locationSideGap = 62;

  // -------------------------------------------------------------------
  // Settings main page (step 2) — pixel-measured on the owner's design
  // frame «صفحه تنظیمات.jpg» (402×874, 3× source). All values in
  // reference pixels; scaled by `screenWidth / 402` at render time.
  // -------------------------------------------------------------------

  /// Six-card grid: cards 102×106 at x 33/150/267 (h-gap 15), rows at
  /// y 106/224 (v-gap 12), page inset 33 = [pageHPadding].
  static const double settingsCardW = 102;
  static const double settingsCardH = 106;
  static const double settingsCardGap = 15;
  static const double settingsRowGap = 12;

  /// Card corner radius (measured ≈21–22 on the frame's top-left corner).
  static const double settingsCardRadius = 21;

  /// Card internals: icon 28 centered 31 from the card top, title 13px
  /// centered at 65, subtitle centered at 79.
  /// v4.15 — owner settings round #2: «متن توضیحات کارت ها باید کمی کوچک تر
  /// باشد» — the description line drops 10 → 9 (title/value sizes stay).
  static const double settingsCardIconSize = 28;
  static const double settingsCardIconTop = 31;
  static const double settingsCardTitleSize = 13;
  static const double settingsCardTitleCenter = 65;
  static const double settingsCardSubSize = 9;
  static const double settingsCardSubCenter = 79;

  /// Wide Psiphon/Tor pills: 155.5×87 at y 353 (gap 24 after the grid),
  /// pill-to-pill gap 24; logo at the leading (visual right) edge with 16
  /// inset, texts stacked beside it. The logos are the REAL protocol PNGs —
  /// their canvases carry different artwork fills, so each logo gets its
  /// own BOX size such that the final GLYPH matches the frame (Psiphon
  /// glyph ≈26×35 ⇒ box 56; Tor glyph ≈24×36 ⇒ box 42).
  ///
  /// v4.15 — owner settings round #3: «پس زمینه کارت های تنظیمات سایفون و
  /// تور و کارت های آدرس گیت هاب هسته ها گوشه های مناسبی نداره و باید
  /// گوشه های کمتر گردی داشته باشه» + owner CSS «Rectangle 79»
  /// (155×84, #0F1510, border-radius 24px): the stadium (h/2 = 43.5) is
  /// REPLACED by the owner's r24. Sub line 10 → 9 with the cards (round
  /// #2 — «متن توضیحات کارت ها باید کمی کوچک تر باشد»).
  static const double settingsPillH = 87;
  static const double settingsPillGap = 24;
  // v4.41 (owner round 17, item 2): «آیکون تور و سایفون صفحه تنطیمات هم
  // حداکثر ارتفاع 35 داشته باشن در حال حاضر زیادی بزرگ هستن» — the v4.40
  // 56/42 boxes were too big; both logos cap at 35 ink-height now (the
  // psiphon 27×36 art prints 26×35, the tor 32×32 art prints 35×35).
  static const double settingsPillLogoPsiphon = 35;
  static const double settingsPillLogoTor = 35;
  static const double settingsPillInset = 16;
  static const double settingsPillTitleSize = 13;
  static const double settingsPillSubSize = 9;

  /// Owner CSS Rectangle 79 radius for the two wide pills (r24 on the
  /// 155×84 card — applied flat in reference px).
  static const double settingsPillRadius = 24;

  /// Lantern round — the protocol pills become THREE cards (Psiphon · Tor ·
  /// Lantern) on the six-card grid's own columns (102 wide, 15 apart), so
  /// the row lines up with the grid above. Same 87 height and r24 as the
  /// two wide pills they replace (nothing below moves); inside, the card
  /// stacks like the grid cards: the protocol's own logo (own colors,
  /// 28 ink box) over the title and the subtitle.
  ///
  /// v1.0.2 (owner): «ارتفاع 3 کارت لنترن تور و سایفون در صفحه تنظیمات رو
  /// به اندازه ارتفاع سایر کارت ها بکن» — the three cards now stand at the
  /// grid cards' own [settingsCardH] (106), not the old pill's 87.
  static const double settingsProtoCardH = settingsCardH;
  static const double settingsProtoCardLogo = 28;
  static const double settingsProtoCardLogoGap = 7;

  /// Section headings («وضعیت پیشرفته» / «آدرس سرور اصلی»): 15px w700
  /// white, icon 20 to the leading side, right-aligned to the page inset,
  /// first heading 36 below the pills.
  static const double settingsHeadingSize = 15;
  static const double settingsHeadingIconSize = 20;
  static const double settingsHeadingGapFromPills = 36;
  static const double settingsHeadingGapToCards = 24;

  /// Bottom server pills: 155.5×70, GitHub logo ≈34 at the TRAILING
  /// (visual left) edge with 15 inset, single-line title 13.
  /// v4.15 — owner settings round #3 (CSS Rectangle 79, r24 on 84 tall):
  /// the stadium (h/2 = 35) is replaced by the proportional r20
  /// (24 × 70/84) — same look as the wide pills, never a full round.
  static const double settingsServerPillH = 70;
  static const double settingsServerPillRadius = 20;
  static const double settingsServerLogoSize = 34;
  static const double settingsServerInset = 15;
  static const double settingsHeading2GapToServer = 24;

  /// Status-card values (green): 11px w600, centered 79 from the card top
  /// (the subtitle slot of the shared card template).
  static const double settingsStatusValueSize = 11;

  // -----------------------------------------------------------------
  // v4.16 — PROTOCOL SELECTION, measured on the design frame «صفحه شناور
  // انتخاب پروتکل صفحه اصلی.jpg» (402×874, 1:1 ref) and the companion
  // «صفحه شناور توضیحات پروتکل ها.jpg» (the ⓘ popup).
  // v4.17 — owner: the floating sheet is PROMOTED to a full PAGE «مثل صفحه
  // اصلی تنظیمات» (top bar + patterns + back/info tiles). All v4.16
  // measurement values are preserved and re-anchored to the page: the
  // sheet's y-coordinates shifted up by the reclaimed sheet-chrome zone and
  // the family cards grew (owner round: «نمایش زیرمجموعه‌ها فشرده‌ست»).
  // -----------------------------------------------------------------

  /// The home TOP BAR band height the page content sits under — the page
  /// content starts below [topSafeExtraGap] + top tile (50) + 34 gap.
  static const double protoPageContentTop = 96;

  /// Section headings: text 16 w700 white; the text's right edge sits
  /// [protoHeadingTextRightInset] from the screen right, then the
  /// [protoHeadingBadgeGap] gap, then the badge at the content inset
  /// (right edge x374 → 28 inset).
  /// v4.17 — owner: the badges were «کمی کوچیکه» → 20 → 26, and the text
  /// sat «خیلی زیاد از آیکونشون فاصله داره» → gap 26 → 12 (inset follows:
  /// 28 + 26 + 12 = 66).
  static const double protoHeadingTextRightInset = 66;
  static const double protoHeadingBadgeGap = 12;
  static const double protoBadgeSize = 26;
  static const double protoRightInset = 28;
  static const double protoHeadingTextSize = 16;

  /// Heading row tops on the page: حالت اتصال 96, پروتکل 194, سرعت اسکن 736.
  /// v2.1.0 — the scan-speed section is BACK on the protocol page (the
  /// owner's decree, replacing the retired Firefox card); the tokens are
  /// the pre-PHASE-2 values, restored verbatim.
  static const double protoPageHeadingModeTop = 96;
  static const double protoPageHeadingProtocolTop = 194;
  static const double protoPageHeadingScanTop = 736;

  /// Segments (تونل | پروکسی): h35 r14, x28..374, gap 21 — RTL order: تونل
  /// (right, first) then پروکسی; the frame ships پروکسی SELECTED (green
  /// #1AD995 fill, WHITE text on both states; dark = #0F1511).
  /// Page top: 37 below its heading top (the sheet's 164→201 rhythm).
  static const double protoSegmentTop = 133;
  static const double protoSegmentH = 35;
  static const double protoSegmentRadius = 14;
  static const double protoSegmentGap = 21;
  static const double protoSegmentTextSize = 16;

  /// Tile grid: 3 per row, w103 gap 21 (x27..374), row1 y233 h100, row2 y349
  /// h94 (the sheet's internal gaps kept: heading→row1 39, row1→row2 16).
  /// v4.33 — the ⓘ badge tokens are gone (the descriptions are gone).
  static const double protoTileW = 103;
  static const double protoTileGap = 21;
  static const double protoTileRadius = 21;
  static const double protoTileRow1Top = 233;
  static const double protoTileRow1H = 100;
  static const double protoTileRow2Top = 349;
  static const double protoTileRow2H = 94;
  static const double protoTileIconCenter = 41;
  static const double protoTileLabelCenter = 66;
  static const double protoTileLabelSize = 12;

  /// Family cards (سایفون / تور): v4.17 breathing — the owner called the
  /// sub-protocol display «جالب نیست و یکم فشردهست»: card h 100 → 116, the
  /// subtiles stay 66 (the stack-glyph calibration is evidence-locked) but
  /// gain air (gap 16 → 20) and vertical centering (inset 25), and the main
  /// block narrows 103 → 95 so everything fits the 346 card: 95 + 3×66 +
  /// 2×20 + 13 inset = 346. Main block: logo center top+43, label top+80.
  static const double protoCardTopPsiphon = 463;
  static const double protoCardTopTor = 594;
  static const double protoCardH = 116;

  static const double protoCardRadius = 21;
  static const double protoSubtile = 66;
  static const double protoSubtileRadius = 14;
  static const double protoSubtileGap = 20;
  static const double protoSubtileInsetTop = 25;
  static const double protoMainBlockW = 95;
  static const double protoMainLogoCenterY = 43;
  static const double protoMainLabelCenterY = 80;

  /// v4.33 (owner round 9) — the combined-mode subtile glyphs: the owner's
  /// own SVGs (38×41 «X اور وارپ» / 24×35 «وارپ اور X»), rendered 48 tall
  /// inside the 66 subtile (the retired aether+chevron stack measured ≈59
  /// ink-height; the owner's art carries its own breathing room). The
  /// plain ONLY subtiles keep the family logos at the old stack's own
  /// calibrated boxes (psiphon 31.2 / tor 26.3 — the _StackGlyph evidence).
  // v4.41 (owner round 17, item 1): «حداکثر ارتفاع 35 کافیه … آیکون های
  // اصلی سایفون و تور هم ارتفاعشون اندازه آیکون سمت چپ باشه» — EVERY
  // family-card glyph (the combined modes AND the plain family logos inside
  // the three right subtiles) caps at 35 ink-height, matching the
  // main-block logo on the visual left; the v4.40 48/31.2/26.3 frame
  // calibration is retired by the decree.
  static const double protoCombinedGlyphH = 35;
  static const double protoPsiphonGlyphBox = 35;
  static const double protoTorGlyphBox = 35;

  /// Scan pills: h36 r8 gap8, CENTERED (row spans x33..367). Widths increase
  /// toward the right; the widest (rightmost, 87) is the fastest depth.
  /// Page top: 40 below its heading top (the sheet's 765→805 rhythm).
  /// v2.1.0 — the section is BACK on the protocol page (the owner's
  /// decree, replacing the retired Firefox card); the position token is
  /// the pre-PHASE-2 value, restored verbatim.
  static const double protoPillTop = 776;
  static const double protoPillH = 36;

  // -------------------------------------------------------------------
  // v2.1.0 (the owner's decree, 2026-11-17) — THE HOME WIDGET DECK: the
  // three creative widget cards under the hero band («برای صفحه اصلی
  // چندتا ویجت خلاقانه اضافه کن»). The card rides the settings-card
  // grammar (cardDark, r21) at the bottom-panel's own width.
  // -------------------------------------------------------------------

  /// The deck card's height: tall enough for the glyph+label row, the
  /// value line and the sparkline (the bottom panel's 65-high stat cards
  /// + breathing room).
  static const double homeDeckCardH = 76;

  /// The ping sparkline's paint box inside its card.
  static const double homeDeckSparkH = 22;

  static const double protoPillRadius = 8;
  static const double protoPillGap = 8;
  static const double protoPillW1 = 28;
  static const double protoPillW2 = 47;
  static const double protoPillW3 = 64;
  static const double protoPillW4 = 77;
  static const double protoPillW5 = 87;

  // -------------------------------------------------------------------
  // v4.23 — ONBOARDING («صفحه شروع», the four wizard frames + «لودینگ
  // اسکن»), all measured programmatically on the 402×874 sources:
  // logo lockup, 4-segment stepper, question headings, the flag/gear
  // tile grids, the two look previews, the step-4 sections and the
  // scanning modal. Reference pixels, scaled by screenWidth/402.
  // -------------------------------------------------------------------

  /// Logo lockup: brand mark 38 (same canvas as the home wordmark mark)
  /// with a LARGER 17px wordmark; bars start 34 below the lockup.
  static const double obWordmarkSize = 17;
  static const double obLockupToStepper = 34;

  /// Stepper: 4 bars 70×7 (r3.5) with 19 gaps spanning the page inset,
  /// icons 22 centered under each bar 12 below; the ACTIVE step's bar +
  /// icon render in the accent, the rest in [AethColors.stepDim].
  static const double obBarW = 70;
  static const double obBarH = 7;
  static const double obBarGap = 19;
  static const double obBarToIcon = 12;
  static const double obStepIcon = 22;

  /// The question headings («زبان برنامه چی باشه؟» family): 20 w700 white,
  /// a 22 white glyph at the page's right inset, 8 gap to the text.
  static const double obHeadingSize = 20;
  static const double obHeadingIcon = 22;
  static const double obHeadingIconGap = 8;
  static const double obHeadingToTiles = 34;

  /// The wizard's flexible vertical rhythm (steps 1–3): the heading+tiles
  /// block floats between the stepper and the CTA with spacer flexes
  /// 179:223 (measured on the frames) so every screen height lands close.
  static const int obFlexAbove = 179;
  static const int obFlexBelow = 223;

  /// Tiles: 65×65 r20 (flags AND the gray glyphs), selection = a 2.5 accent
  /// ring 1px off the tile edge (overflow 3.5) + a soft green glow.
  static const double obTileSize = 65;
  static const double obTileRadius = 20;
  static const double obTileGapX = 43;
  static const double obTileGapY = 30;
  static const double obRingStroke = 2.5;
  static const double obRingGap = 1;
  static const double obRingRadius = 23.5;
  static const double obGrayGlyph = 26;

  /// Step-2's staggered routing grid: same 3 columns × 95 pitch, the gray
  /// «none» tile vertically centered in the LEFT column (top 47.5).
  static const double obRowPitch = 95;
  static const double obMidTileTop = 47.5;

  /// CTA — v4.33 (owner CSS Rectangle 13): full-width 62-tall box, the
  /// app's own card corner language (r17 — «گردی گوشه‌ها باید اندازه بقیه
  /// باکس‌های اپ باشه»), ink #0F1510 (AethColors.obCtaBg), the CSS shadow
  /// rgba(0,0,0,0.25) 0 4 4; 18 w700 white label + the white Left-2
  /// chevron from the leading (visual left) edge; 39 of glass below it.
  static const double obCtaH = 62;
  static const double obCtaRadius = 17;
  static const double obCtaTextSize = 18;
  static const double obCtaChevron = 18;
  static const double obCtaChevronInset = 20;
  static const double obCtaToBottom = 39;

  /// Step-3 look previews — v4.33 (owner round 9): the look-1 slot is an
  /// EXACT copy of the home screen's own [FabColumn] (65×138 r20, the
  /// sliding 48×48 r14 power FAB, NO chevrons — they were removed from
  /// the real column by the v4.15 decree), and the look-2 slot renders
  /// the REAL [ConnectButtonGlow] composition scaled to
  /// [obPreviewGroupSize]; the 24×24 r8 Tick-Circle check badge rides 20
  /// under the SELECTED preview.
  static const double obCheckBadge = 24;
  static const double obCheckBadgeRadius = 8;
  static const double obCheckGap = 20;

  /// Step-4 (mode + protocol + scan): 77 below the stepper icons, section
  /// headings — v4.33: the SAME 20 w700 size as steps 1–3 (owner: «سایز
  /// متن سرتیترها توی هر ۴ صفحه باید یکسان باشه») — with the 26 badge
  /// (the protocol page's own family), segments 36 r14 gap 21, option
  /// cards 101 r24 gap 12 with a 56-wide icon+label column 24 from the
  /// card's right edge, body text 12/1.25.
  static const double obStep4TopGap = 77;
  static const double obHeadingToSegments = 16;
  static const double obSegmentsToHeading = 38;
  static const double obHeadingToCard = 14;
  static const double obCardGap = 12;
  static const double obCardToHeading = 28;
  static const double obHeadingToPills = 17;
  static const double obCardH = 101;
  static const double obCardRadius = 24;
  static const double obCardColumnW = 56;
  static const double obCardColumnInset = 24;
  static const double obCardBodyGap = 16;
  static const double obCardIcon = 26;
  static const double obCardLabelSize = 12;
  static const double obCardBodySize = 12;
  static const double obCardBodyHeight = 1.25;

  /// The scanning modal: 216×133 #0F1511 r16, brand mark 38, 21 gap,
  /// 16 w600 title — over the blurred step-4 page.
  static const double obModalW = 216;
  static const double obModalH = 133;
  static const double obModalRadius = 16;
  static const double obModalMark = 38;
  static const double obModalGap = 21;
  static const double obModalTextSize = 16;

  // -------------------------------------------------------------------
  // v4.24 — SPEED TEST («صفحه تست سرعت»), measured programmatically on the
  // three committed frames (402×874 ref px): run-extraction of the dial
  // band (center (200,376), outer r108 / inner r87 — stroke 21 — 180° top
  // semicircle with round caps), the 12-o'clock tick (x197.5–207.5,
  // y308–360, gradient fading down), the value block («0.0» x183–221
  // y365–384 + «Mbs» x228–253 y366–378, baseline-aligned — the NUMBER's
  // right edge is pinned at x221 and the unit hangs at x228 in BOTH the
  // idle («0.0») and running («50.4») frames, i.e. the number grows
  // LEFTWARD), the «دانلود» phase label (x174–234, ink y415–438 — running
  // only), the 2×2 stat grid (cards 160 wide at x33/210 with the page's
  // own 33 inset, rows y510/588; 48px r14 tiles at 8 inset, label 12 over
  // value 14, the frame's own glyphs 26px inside the tiles) and the button
  // group (the home Group 11: glow 96 σ24 / halo 74 / mid 62 / core 44
  // r17, the label «شروع» 16px w500, ink y787–801).
  //
  // v4.24.1 — the second measurement round (status-bar inset 24 simulated
  // in the shots test, every element re-probed): the title is the frame's
  // 26px/24-ink («تست سرعت» x116–259), the badge is the hexagon+wave BRAND
  // glyph at 24 (x273–296, gap 14 after the text), the phase label 25
  // (61 wide), the card row gap 16 (row2 y588 − row1 y510 − card 62), the
  // button glow box top at y692 (cards bottom 650 + 42) and the label
  // under the group.
  // -------------------------------------------------------------------

  /// Title row + dial rhythm (all ref px, frame coords).
  static const double speedTitleSize = 28;
  static const double speedTitleBadge = 27;
  static const double speedTitleBadgeGap = 14; // text x259 → badge x273
  static const double speedGapTopbarToTitle = 52; // tile bottom y86 → title ink y146
  static const double speedGapTitleToDial = 89; // title row → dial zone top y267

  /// The dial itself (the painter box is 216×118.5, center (108,108)).
  static const double speedDialOuterR = 108;
  static const double speedDialInnerR = 87;

  /// v4.33 — the gauge NEEDLE (the owner's own SVG «عقربه صفحه تست سرعت»,
  /// 15×52, a green→transparent gradient): pivots at the dial's centre
  /// (108,108 in the painter box), points at the scale's start (WEST) at
  /// zero and sweeps with the measured download speed to EAST at 100 Mbs.
  /// The frames measure the same 52px length (ink y308–360, pivot y≈362).
  static const double speedNeedleW = 15;
  static const double speedNeedleH = 52;
  static const double speedNeedleCx = 108;
  static const double speedNeedleCy = 108;

  /// The whole dial zone: the arc + the value slot + the phase-label slot
  /// as ONE FIXED 176 box — the cards below never move between states.
  static const double speedDialZoneH = 176;
  static const double speedValueSize = 28; // «0.0» / «50.4» (ink 20 tall, 40/55 wide)
  static const double speedUnitSize = 14; // «Mbs» (25 wide, 10 tall on the frame)
  static const double speedValueRightInset = 117; // group right x252 (zone x369−252)
  static const double speedValueGap = 3.5; // number right x221 → unit x228
  static const double speedPhaseLabelSize = 25; // «دانلود» 61 wide, ink 24 tall
  static const double speedGapDialToCards = 67; // zone bottom y443 → cards y510

  /// The 2×2 stat grid.
  static const double speedCardH = 62;
  static const double speedCardGapX = 17;
  static const double speedCardGapY = 16; // row1 y510+62 → row2 y588
  static const double speedTileSize = 48; // == statIconBoxSize
  static const double speedTileRadius = 14;
  static const double speedTileInset = 8;
  static const double speedTileGap = 9; // tile → label run (measured)
  static const double speedCardLabelSize = 12;
  static const double speedCardValueSize = 14;

  /// The frame's own tile glyphs — per-icon sizes (the graphs' rounded
  /// square is 26px on the frames; the SVG's square is 25/30 of its box).
  static const double speedIconJitterSize = 22;
  static const double speedIconPingSize = 22;
  static const double speedIconGraphSize = 31; // 26px square at 25/30 fill

  /// The button + its label zone. v4.33: the core glyph is the set's own
  /// Activity 4 waveform (the owner's CSS «Hicon / Linear / Activity 4»
  /// — 28×28, white on the dark rest core, #0D4D36 on the green one).
  static const double speedGapCardsToButton = 41; // cards y650 → glow box y692
  static const double speedButtonIcon = 28; // the Activity 4 waveform
  static const double speedButtonLabelSize = 16; // «شروع» ink y787–801
  static const double speedGapButtonToLabel = -6; // glow bottom y785 → ink y787

  // -------------------------------------------------------------------
  // v4.45 — THE PROTOCOL BOTTOM SHEET (owner CSS «انتخاب پروتکل», the
  // flutterfx bottom-sheet choreography): the 402×565 panel over the
  // scaling home, the 2×6 grid of 159×67 r17 protocol cards. All values
  // from the owner's own frame (Rectangle 88/89/13).
  // -------------------------------------------------------------------

  /// The sheet panel: 402×565 anchored to the screen bottom (top edge
  /// y302 on the 874 reference), [AethColors.protoSheetBg] (`#FFFFFF`
  /// light / `#0F1511` night), top corners r38 (pixel-measured on the
  /// committed frame), shadow `0 -6 64 rgba(0,0,0,0.09)` (owner CSS
  /// Rectangle 88).
  /// Lantern round — the owner's frame adds ONE full-width Lantern card
  /// under the 2×6 grid (one more 67 card + 17 gap = 84): 565 → 649, the
  /// sheet's top rises from y309 to y225 on the 874 reference.
  static const double protoSheetLanternRow =
      protoSheetCardH + protoSheetCardGap;
  /// v1.2 — the Lantern ⇄ WARP hybrids (wol | low) add one more pair row
  /// under the Lantern card (67 + 17 = 84): 649 → 733. On a squat
  /// viewport the existing clamp lets the grid scroll, as before.
  static const double protoSheetLanternHybridRow =
      protoSheetCardH + protoSheetCardGap;
  /// v1.2.1 — the same 8 rows (Auto full width + 7 pair rows), so 733.
  static const double protoSheetH =
      565 + protoSheetLanternRow + protoSheetLanternHybridRow;
  static const double protoSheetRadius = 38;
  static const double protoSheetShadowDy = -6;
  static const double protoSheetShadowBlur = 64;
  static const double protoSheetShadowAlpha = 0.09;

  /// The drag handle: 97×8 fully-rounded pill, horizontally centred,
  /// 17 below the sheet's top edge (owner CSS Rectangle 89: top 319 −
  /// sheet top 302), `#F4F4F4` light / [AethColors.protoSheetChip] night.
  static const double protoSheetHandleW = 97;
  static const double protoSheetHandleH = 8;
  static const double protoSheetHandleTop = 17;

  /// The 2×6 protocol grid: cards 159×67 r17, 17 gaps on BOTH axes, page
  /// inset 33 (33+159+17+159+17 = 385 ≈ 402 − 33 ✓); the first row's top
  /// sits 53 below the sheet's top edge (frame y355 − 302), the last row
  /// ends 25 above the sheet's bottom (867 − 842).
  static const double protoSheetCardW = 159;
  static const double protoSheetCardH = 67;
  static const double protoSheetCardRadius = 17;
  static const double protoSheetCardGap = 17;
  static const double protoSheetInset = 33;
  static const double protoSheetGridTop = 53;

  /// The SELECTED card: the standing green gradient under a 4px
  /// rgba(26,217,149,0.4) ring, white icon + white label (owner CSS
  /// «Rectangle 13»).
  static const double protoSheetCardBorder = 4;
  static const double protoSheetCardRingAlpha = 0.4;

  /// The tile label: IRANYekanX 400, 16/18 — the frame's own text style
  /// (the frame's Latin labels, restored round 25).
  static const double protoSheetLabelSize = 16;

  /// Round 25 — the [icon ⇒ label] group packs to the tile's LEFT edge
  /// (the owner: «لوگو ها به سمت چپ تراز بشن» — the round-24 uniform
  /// 24 ref-px icon box is retired, the per-tile calibrated heights are
  /// back): a Container with BOTH the 4 px ring and this pad MERGES them
  /// (_paddingIncludingDecoration), so every logo in a column leads from
  /// the same x (tile edge + 4 + 16) and the grid reads as two tidy
  /// aligned logo columns.
  static const double protoSheetTilePadLeft = 16;

  /// The icon⇒label gap inside a tile (the frame's icon+label group,
  /// left-packed since round 25; measured 18–20 on the wireguard card).
  static const double protoSheetIconGap = 18;

  /// The flutterfx entrance: while the sheet slides up, the home behind
  /// it scales to 0.85, rises 24 ref px and rounds its top corners to
  /// r16 — the repo's own bottom-sheet recipe
  /// (flutterfx_widgets/lib/bottom-sheet).
  static const double protoSheetMainScale = 0.85;
  static const double protoSheetMainRise = 24;
  static const double protoSheetMainRadius = 16;

  /// The dimming barrier's peak alpha (the flutterfx recipe: black54
  /// × 0.7).
  static const double protoSheetBarrierAlpha = 0.38;

  // -------------------------------------------------------------------
  // v6 — THE LOGIN FLOW («صفحه ورود», the owner's five committed frames
  // ورود1..ورود5, 402×874 @3×): every value below measured
  // programmatically on the frames (sheet-edge scan per column, blob
  // detection on the flags/buttons, run-length on the indicator row).
  // Reference pixels, scaled by screenWidth/402.
  // -------------------------------------------------------------------

  /// The video band: the owner's 1080×1350 mockup renders ASPECT-TRUE
  /// (no crop — 402 × 1350/1080), pinned to the screen's top edge; the
  /// sheet's notch (below) reaches 24 px into it at the centre.
  static const double loginVideoH = 502.5;

  /// The white sheet's flat top edge (the notch cut spans 109→293,
  /// sinking to [loginNotchBottom]); the sheet's top corners round at
  /// [loginSheetCorner] (edge scan: y(0)=495 → r 27).
  static const double loginSheetTop = 468;
  static const double loginSheetCorner = 27;
  static const double loginNotchBottom = 492;
  static const double loginNotchLeft = 109;
  static const double loginNotchFlatLeft = 148;
  static const double loginNotchFlatRight = 254;
  static const double loginNotchRight = 293;

  /// The step indicator — the row inside the notch (y 474, 9 tall): the
  /// ACTIVE step renders a 55-wide fully-rounded pill, the rest 9-wide
  /// dots, 7 px gaps; the whole row is 119 wide, centred (x 142–260).
  static const double loginIndicatorTop = 474;
  static const double loginIndicatorH = 9;
  static const double loginIndicatorActiveW = 55;
  static const double loginIndicatorDotW = 9;
  static const double loginIndicatorGap = 7;

  /// The glyph tile: 44×44 #F4F4F4 r16 at y 519, centred; the title
  /// 19/w500 sits at y 574.
  static const double loginIconBoxSize = 44;
  static const double loginIconBoxRadius = 16;
  static const double loginIconBoxTop = 519;
  static const double loginTitleTop = 574;
  static const double loginTitleSize = 19;

  /// The per-step glyph boxes (calibrated ink-for-ink against the
  /// frames' blobs): Filter 1 ink 23×20 → box 32 · Website globe 26×26
  /// → box 29 · Redo 20×19 → box 30 · Palette 21×21 → box 24.
  static const double loginGlyphFilter1 = 32;
  static const double loginGlyphWebsite = 29;
  static const double loginGlyphRedo = 30;
  static const double loginGlyphPalette = 24;

  /// The welcome/done description: 256 wide, 15/w300, 20 line-height,
  /// justified, centred (the frames' own block, top 635/636).
  static const double loginDescTop = 635;
  static const double loginDescW = 256;
  static const double loginDescSize = 15;
  static const double loginDescLineH = 20 / 15;

  /// The flag circles: 48 px, two rows (top y 626, bottom y 706). The
  /// LANGUAGE step's five circles — row 1 centres 120/201/282 (pitch 81),
  /// row 2 centres 159/244 (pitch 85); the ROUTING step's four — row 1
  /// centres 161/242, row 2 centres 157/242.
  static const double loginFlagSize = 48;
  static const double loginLangRow1Top = 626;
  static const double loginLangRow2Top = 706;
  static const double loginLangRow1Pitch = 81;
  static const double loginLangRow2Pitch = 85;

  /// The look step's two previews: the look-2 GLOW button composition at
  /// the 0.75 scale (the 160 group → 120, centred at x 120 — the frame's
  /// «Group 45» at (60,624)), and the look-1 HERO logo artwork (3.svg,
  /// ink 91×101 → box 102) centred at x 272, both centred on y 684.
  static const double loginLookGroupSize = 120;
  static const double loginLookGlyphBox = 102;
  static const double loginLook2CenterX = 120;
  static const double loginLook1CenterX = 272;
  static const double loginLookCenterY = 684;

  /// The nav pills: 156×44 r16 at y 795 — steps 2–4 ship the PAIR
  /// («قبلی» at x 33, «بعدی» at x 213), the first/last steps centre a
  /// single pill. Labels 16/w400; the chevron rides the pill's OUTER end
  /// (measured: «بعدی»'s Right-2 at x≈226 single / x≈347 pair, «قبلی»'s
  /// Left-2 at x≈52.5).
  static const double loginBtnTop = 795;
  static const double loginBtnH = 44;
  static const double loginBtnW = 156;
  static const double loginBtnRadius = 16;
  static const double loginBtnPrevLeft = 33;
  static const double loginBtnNextLeft = 213;
  static const double loginBtnTextSize = 16;
  static const double loginBtnChevron = 26;

  // -------------------------------------------------------------------
  // UI polish 12-11 — THE SPLASH ICON: the app's OWN launcher icon
  // (assets/brand/app_icon.png = design/brand/app-icon-blue.png, the
  // artwork the mipmap ic_launcher PNGs are cut from) at a FIXED dp
  // (never width-scaled) because the native launch layers draw it in dp
  // too — scripts/brand/build_splash_icon.py renders splash_logo
  // (pre-12) and splash_icon_12 (API 31+) from that very PNG at exactly
  // this size, so the native → Flutter handoff has no jump.
  // -------------------------------------------------------------------

  static const double splashTileSize = 120;

  /// The icon artwork's own corner (measured on the PNG: the rounded
  /// square meets the diagonal 18/256 in → r ≈ 24 % of the side) — only
  /// shapes the soft shadow under it.
  static const double splashTileRadius = 28.8;
}

/// UI polish 12-11 — the home ping readout's skeleton / refresh language
/// (see lib/features/home/widgets/ping_readout.dart). Sizes are reference
/// px (scaled by screenWidth / 402 at the call site).
abstract final class AethPing {
  /// The skeleton capsule standing in for «146 ms» while the one sample
  /// is pending.
  static const double skeletonW = 54;
  static const double skeletonH = 12;
  static const double skeletonBaseAlpha = 0.14;
  static const double skeletonGlowAlpha = 0.38;

  /// The refresh arc beside the value during a tap re-measure.
  static const double arcSize = 11;

  /// One shimmer lap / one refresh breath (repeats while loading).
  static const int loopMs = 1300;

  /// The loop's lap cap (~15.6 s — longer than the warm-up + the probe's
  /// own 10 s budget, so a real sample always lands while it still
  /// moves; the connected home then rests still).
  static const int maxLaps = 12;

  /// Skeleton ↔ value cross-fade (style-scaled).
  static const int fadeMs = 260;
}

/// UI polish 12-11 (round 2) — THE SHADOW SPEC, value for value from the
/// owner's design CSS (light theme). CSS `box-shadow: x y blur rgba(...)`
/// maps 1:1 onto `BoxShadow(offset: (x, y), blurRadius: blur,
/// spreadRadius: 0, color: rgba)`:
///
///  * card            0 6 20  rgba(4,52,160,0.05)   #FFFFFF, r24
///  * list row/tile   0 4 12  rgba(4,52,160,0.04)   #FFFFFF, r20
///  * selected row    0 8 20  rgba(4,99,251,0.12)   + 2px #0463FB border
///  * icon button     0 4 12  rgba(4,52,160,0.06)   #FFFFFF, r22 (44)
///  * primary button  0 10 24 rgba(4,99,251,0.28)   #0463FB, r32
///
/// The accent-coloured shadows (selected row, primary button) take the
/// user's CURRENT accent at the spec's alpha (the spec's #0463FB is the
/// design's blue; a teal or violet accent casts its own glow).
///
/// NIGHT (no spec — chosen to match): the same offsets and blurs with a
/// near-black navy ink (#000614) at 0.30–0.34, which reads as depth on
/// the #0A101D page where a blue tint would vanish; the accent shadows
/// keep the accent at a little more alpha. Cards carry NO stroke in
/// either theme — the night card (#131C2E) sits one surface step above
/// the page ([AethSurface.card]) so the lift reads without a rim.
///
/// The light ↔ night blend rides the page luminance, so a theme
/// cross-fade has no shadow jump.
abstract final class AethShadows {
  /// The spec's neutral shadow ink, rgba(4,52,160,·).
  static const Color ink = Color(0xFF0434A0);

  /// The night shadow ink (a near-black navy).
  static const Color nightInk = Color(0xFF000614);

  /// 0 on the night page → 1 on the light page (continuous).
  static double get lightness {
    final l = AethThemeSync.palette.bgScreen.computeLuminance();
    return ((l - 0.02) / 0.85).clamp(0.0, 1.0);
  }

  static Color _neutral(double lightAlpha, double nightAlpha, double t) =>
      Color.lerp(
        nightInk.withValues(alpha: nightAlpha),
        ink.withValues(alpha: lightAlpha),
        t,
      )!;

  static Color _accent(double lightAlpha, double nightAlpha, double t,
          Color? accent) =>
      (accent ?? AethThemeSync.palette.accent).withValues(
        alpha: nightAlpha + (lightAlpha - nightAlpha) * t,
      );

  static List<BoxShadow> _one(Color c, double dy, double blur) => [
    BoxShadow(color: c, offset: Offset(0, dy), blurRadius: blur),
  ];

  /// Cards (settings groups, protocol tiles, sub-page sections):
  /// light 0 6 20 rgba(4,52,160,0.05) · night 0 6 20 rgba(0,6,20,0.32).
  static List<BoxShadow> get card => cardAt(lightness);
  static List<BoxShadow> cardAt(double t) =>
      _one(_neutral(0.05, 0.32, t), 6, 20);

  /// List rows / tiles (option tiles, inset chips):
  /// light 0 4 12 rgba(4,52,160,0.04) · night 0 4 12 rgba(0,6,20,0.28).
  static List<BoxShadow> get row => rowAt(lightness);
  static List<BoxShadow> rowAt(double t) =>
      _one(_neutral(0.04, 0.28, t), 4, 12);

  /// The selected row (with a 2px accent border, [selectedBorderWidth]):
  /// light 0 8 20 accent@0.12 · night 0 8 20 accent@0.22.
  static List<BoxShadow> selected([Color? accent]) =>
      selectedAt(lightness, accent);
  static List<BoxShadow> selectedAt(double t, [Color? accent]) =>
      _one(_accent(0.12, 0.22, t, accent), 8, 20);

  /// The selected row's border width (spec: 2px).
  static const double selectedBorderWidth = 2;

  /// Round icon buttons (the top-bar tiles):
  /// light 0 4 12 rgba(4,52,160,0.06) · night 0 4 12 rgba(0,6,20,0.30).
  static List<BoxShadow> get iconButton => iconButtonAt(lightness);
  static List<BoxShadow> iconButtonAt(double t) =>
      _one(_neutral(0.06, 0.30, t), 4, 12);

  /// The primary button: light 0 10 24 accent@0.28 · night 0 10 24
  /// accent@0.36.
  static List<BoxShadow> primary([Color? accent]) =>
      primaryAt(lightness, accent);
  static List<BoxShadow> primaryAt(double t, [Color? accent]) =>
      _one(_accent(0.28, 0.36, t, accent), 10, 24);

  /// The splash app icon, on the brand-blue field (one splash for both
  /// modes): a soft deep-blue shadow 0 10 24 rgba(4,52,160,0.22) — the
  /// primary-button geometry with the neutral ink, a touch stronger than
  /// a card's because the field is mid-blue.
  static const List<BoxShadow> splashIcon = [
    BoxShadow(color: Color(0x380434A0), offset: Offset(0, 10), blurRadius: 24),
  ];
}

/// UI polish 12-11 (round 2) — THE SETTINGS PALETTE, from the owner's
/// design CSS (light) with a matching night family. Every settings
/// section (main page + each sub-page) reads its neutrals here; the page
/// ground itself is the app-wide [AethColors.bgScreen] (light #F4F7FD /
/// night #0A101D — the home screen shares it).
///
/// | token        | light     | night     |
/// |--------------|-----------|-----------|
/// | card         | #FFFFFF   | #131C2E   |
/// | ink          | #0B1530   | #EEF2FA   |
/// | inkSecondary | #77819A   | #8D99B0   |
/// | label        | #5A6580   | #A7B2C7   |
/// | inputBorder  | #DDE3EE   | #26324D   |
/// | radioBorder  | #C9D3E6   | #3A4868   |
/// | track        | #E6EFFF   | #1A2740   |
/// | divider      | #EDF1F8   | #1E2A44   |
/// | inset        | #F4F7FD   | #0F1729   |
///
/// The icon tile is the accent's pale container: card ⟶ accent at 10 %
/// by day (= exactly #E6EFFF for the spec's #0463FB), 18 % at night.
abstract final class AethSurface {
  static double get _t => AethShadows.lightness;

  static Color _pick(Color night, Color light) =>
      Color.lerp(night, light, _t)!;

  /// The card surface — the app's own card tier (light #FFFFFF / night
  /// #131C2E, one surface step above the #0A101D page, so the night lift
  /// reads without a rim).
  static Color get card => AethThemeSync.palette.cardDark;
  static Color get ink =>
      _pick(const Color(0xFFEEF2FA), const Color(0xFF0B1530));
  static Color get inkSecondary =>
      _pick(const Color(0xFF8D99B0), const Color(0xFF77819A));
  static Color get label =>
      _pick(const Color(0xFFA7B2C7), const Color(0xFF5A6580));
  static Color get inputBorder =>
      _pick(const Color(0xFF26324D), const Color(0xFFDDE3EE));
  static Color get radioBorder =>
      _pick(const Color(0xFF3A4868), const Color(0xFFC9D3E6));
  static Color get track =>
      _pick(const Color(0xFF1A2740), const Color(0xFFE6EFFF));
  static Color get divider =>
      _pick(const Color(0xFF1E2A44), const Color(0xFFEDF1F8));

  /// Inset controls inside a card (segmented tracks, chips, fields).
  static Color get inset =>
      _pick(const Color(0xFF0F1729), const Color(0xFFF4F7FD));

  /// The tinted icon tile (40 r14 / 34 r12 in the spec).
  static Color get iconTile => Color.lerp(
    card,
    AethThemeSync.palette.accent,
    0.18 + (0.10 - 0.18) * _t,
  )!;
}

/// 2026-12-21 (owner) — «نمای ۳ (سایفون)»: the shape language follows the
/// home look. While look 3 is picked, the small round controls (the top
/// tiles, the settings search field) reach their FULL rounding (a circle /
/// a pill) and the cards only get a little rounder — the owner's rule:
/// «اگه گرد کردن گوشه های یک کارت باعث زشتی اون میشه نباید … به گرد ترین
/// حالت برسه». [ConnectionStore.homeLook] keeps [rounder] in sync; every
/// reader runs at build time, so the next rebuild (the store notifies)
/// picks the new shape up.
abstract final class AethShape {
  static bool rounder = false;

  /// A square control of side [side] (already scaled): a circle under look
  /// 3, else the standing [baseRadius] (already scaled).
  static double tile(double side, double baseRadius) =>
      rounder ? side / 2 : baseRadius;

  /// A single-line field / bar of height [height] (already scaled): a pill
  /// under look 3, else [baseRadius].
  static double field(double height, double baseRadius) =>
      rounder ? height / 2 : baseRadius;

  /// A card: a little rounder under look 3 (×1.3, never a pill).
  static double card(double baseRadius) =>
      rounder ? baseRadius * 1.3 : baseRadius;

  /// The flag clip's corner as a fraction of its side: circles under look
  /// 3 (the owner: «گردی گوشه ها به بیشترین حالت»), else the round-27 0.30.
  static double get flagRadiusFactor =>
      rounder ? 0.5 : AethGeometry.flagRadiusFactor;
}
