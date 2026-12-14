/// v4.34 — LIGHT MODE (owner round 10: «میخوایم برای اپ حالت لایت مود اضافه
/// کنیم … تغیر بین دوحالت باید با انیمیشن و به نرمی اتفاق بیفته»).
///
/// The owner's own light-mode CSS (the two committed home frames) maps the
/// app's night palette onto a light one:
///   * page background      #141C16 → #EDEDED  («background: #EDEDED»)
///   * every card           #0F1510 → #FFFFFF  («background: #FFFFFF»)
///   * card text + icons    #FFFFFF → #141C16
///   * secondary text       #8E8E93 → #A3A3A3  («UP:» / «DOWN:» labels)
///   * status-pill text     #123E2B/#75160F → #141C16 («مــتـصـل»/«غیرفعال»)
///   * DOWN icon box        #0A4F33 → rgba(0,213,137,0.30)  (Rectangle 11)
///   * UP icon box          #3A1C1C → rgba(230,57,70,0.20)  (Rectangle 12)
///   * the green/red/gold accents stay EXACTLY as they are.
///
/// Everything the CSS does not name is DERIVED by the same rule (cards
/// white / ink #141C16 / tinted translucent icon boxes) and documented at
/// each field below.
///
/// Mechanics — the whole app reads colors through the `AethColors` getters
/// (design_tokens.dart); each getter delegates to [AethThemeSync.palette],
/// a process-wide mutable slot. The app shell owns a 420 ms tween that
/// lerps [AethPal.night] ↔ [AethPal.light] into that slot every frame and
/// rebuilds the tree — so EVERY surface (Flutter widgets and CustomPaint
/// canvases alike) cross-fades together, which a MaterialApp theme swap
/// alone can never reach.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'accent.dart';

/// The two app themes. The mode itself is a user preference owned by the
/// ConnectionStore (persisted like every other setting); the palette slot
/// below is the RENDER truth the tokens read.
enum AethThemeMode { night, light }

/// v4.40 — the APPEARANCE PICK (owner round 15: «یه مکانیزم میخوام برای
/// حالت دارک و لایت اضافه کنی به اسم حالت خودکار … از ساعت 6 صبح تا 6
/// عصر حالت بایت لایت مود باشه و از ساعت 6 عصر تا 6 صبح فردا هم نایت
/// مود»): the persisted preference now has three faces — the two fixed
/// modes plus AUTO, which resolves by the local clock: 06:00–18:00 light,
/// 18:00–06:00 night. [ConnectionStore.themeMode] stays the RESOLVED mode
/// the shell's tween reads (never `auto` itself).
enum AethThemePick { night, light, auto }

/// The AUTO schedule's resolver: light between 06:00 and 18:00 local time,
/// night otherwise (the owner's own boundaries, on the minute).
AethThemeMode resolveAutoTheme(DateTime localNow) {
  final int minutes = localNow.hour * 60 + localNow.minute;
  return (minutes >= 6 * 60 && minutes < 18 * 60)
      ? AethThemeMode.light
      : AethThemeMode.night;
}

/// One resolved palette. Field-for-field the themed half of `AethColors`.
/// Since the blue-identity redesign the BRAND ACCENT family rides the
/// palette too (built per accent by [AethPal.nightFor]/[AethPal.lightFor]);
/// the semantic reds/golds stay const in the tokens file.
class AethPal {
  const AethPal({
    required this.bgScreen,
    required this.cardDark,
    required this.topTile,
    required this.connectBaseIdle,
    required this.connectBaseLiveTop,
    required this.connectBaseLiveBottom,
    required this.flagRing,
    required this.patternInk,
    required this.textPrimary,
    required this.textSecondary,
    required this.statLabel,
    required this.onPillConnected,
    required this.onPillDisconnected,
    required this.statDownBg,
    required this.statUpBg,
    required this.statUpBorder,
    required this.cardIconBg,
    required this.sheetSubtile,
    required this.sheetDescCard,
    required this.protoSheetChip,
    required this.protoSheetBg,
    required this.speedTrack,
    required this.speedTrackLive,
    required this.speedCoreRest,
    required this.speedIdleLayer,
    required this.homeIdleLayer,
    required this.homeIdleCore,
    required this.panelShadowInk,
    required this.speedIconDown,
    required this.speedIconUp,
    required this.speedTileJitter,
    required this.speedIconJitter,
    required this.speedTilePing,
    required this.speedIconPing,
    required this.stepDim,
    required this.obCtaBg,
    required this.tileShadow,
    required this.accent,
    required this.accentLight,
    required this.accentDeep,
    required this.accentContainer,
    required this.accentBorder,
    required this.accentGlow,
    required this.onAccent,
    required this.accentGradFrom,
    required this.accentGradTo,
    required this.accentDisabled,
    required this.accentArt,
    required this.accentInk,
    required this.surfaceFloating,
    required this.hairline,
  });

  /// Screen background — night `#000000` (the owner's dark-mode round:
  /// «بکگراند کل صفحه باید کد رنگی 000000 داشته باشه») / light `#FFFFFF`
  /// (the «نمای 2» light frames, pixel-sampled).
  final Color bgScreen;

  /// Dark cards (protocol / stats / FAB column) — night `#1C1C1C` (the
  /// owner's dark-mode round: «بکگراند کارت ها باید رنگ 1C1C1C داشته
  /// باشه») / light `#F4F4F4` (owner CSS «Rectangle 13»).
  final Color cardDark;

  /// Top-bar icon tiles (Rectangle 9/17) — night `#1C1C1C` (the owner's
  /// dark-mode CSS «Group 127»/«Rectangle 9») / light `#F4F4F4`.
  final Color topTile;

  /// v5.3 — the look-2 connect button's BASE squircle («3»: 160×160 r60),
  /// now a STATE-tinted TRANSLUCENT layer (the owner's new CSS — the old
  /// solid white squircle is retired):
  ///   disconnected  light rgba(54,54,54,0.10) · night rgba(66,66,66,0.19)
  /// The alpha rides INSIDE the color so the mode tween lerps it too.
  final Color connectBaseIdle;

  /// v5.3 — the CONNECTED base: light the vertical pair
  /// rgba(26,217,149,0.10) → rgba(47,248,177,0.10) (the CSS «گرادینت سبز»
  /// at 10 %), night the flat rgba(26,217,149,0.05) (equal stops = the
  /// flat solid, so ONE two-stop shader covers every state and mode).
  final Color connectBaseLiveTop;
  final Color connectBaseLiveBottom;

  /// v5 — the selected-flag ring («Ellipse 74»: 4px `#F4F4F4` in light,
  /// `#1C1C1C` in the owner's new dark CSS).
  final Color flagRing;

  /// v5.2 — the DISCONNECTED pattern artwork's ink: the committed PNG's
  /// own `#110000` by day, WHITE at night (owner round 20: «پترن های کناری
  /// در حالت قطع اتصال دارک مود رنگشون باید سفید باشه»). A LERPED palette
  /// member by design: the ink rides the shell's own 420 ms mode tween
  /// (the round-21 fix — the first cut read the binary `AethThemeSync.light`
  /// slot through a second `Tween<Color>`, which cannot lerp and threw on
  /// every mid-transition rebuild, glitching the whole mode switch).
  final Color patternInk;

  /// Primary text / icon ink — night `#FFFFFF` / light `#141C16` (owner:
  /// «متن ها و آیکون های روی کارت … باید به رنگ 141C16 در لایت مود»).
  final Color textPrimary;

  /// Secondary/muted text — night `#8E8E93` / light `#A3A3A3` (the CSS
  /// «UP:»/«DOWN:» label color).
  final Color textSecondary;

  /// v5.3 — the look-2 «UP:»/«DOWN:» LABEL ink: the owner's new dark CSS
  /// pins it `#FFFFFF` («UP: … color: #FFFFFF»); light keeps the committed
  /// light CSS's muted `#A3A3A3`.
  final Color statLabel;

  /// Status-pill ink on the GREEN core — night `#123E2B` / light `#141C16`
  /// (CSS «مــتـصـل» color).
  final Color onPillConnected;

  /// Status-pill ink on the RED core — night `#75160F` / light `#141C16`
  /// (CSS «غیرفعال» color).
  final Color onPillDisconnected;

  /// DOWN stat icon box — night solid `#0A4F33` / light translucent
  /// rgba(0,213,137,0.30) (CSS Rectangle 11).
  final Color statDownBg;

  /// UP stat icon box — night solid `#3A1C1C` / light translucent
  /// rgba(230,57,70,0.20) (CSS Rectangle 12).
  final Color statUpBg;

  /// UP stat icon box border — night `#652325` / light a 35 % tint of the
  /// CSS red family (derived; the light CSS shows no border on the box,
  /// so it fades toward the tint, not away).
  final Color statUpBorder;

  /// Protocol-logo box inside the protocol card — night `#2D323D` (crop
  /// read) / light `#E8ECEA` (derived: a gray-green paper chip on white).
  final Color cardIconBg;

  /// The 66×66 subtile insets inside the sheet family cards — night
  /// `#1A261C` (raised) / light `#EFEFEF` (derived: an inset chip on
  /// white).
  final Color sheetSubtile;

  /// The unselected track fill (pill tracks, switches) — night `#0C120F`
  /// (the old descriptions-card fill) / light `#E4E7E5` (derived).
  final Color sheetDescCard;

  /// v4.45 — the protocol BOTTOM SHEET's chip family: the unselected
  /// protocol cards + the drag handle. Light is the owner's own CSS
  /// `#F4F4F4` (Rectangle 89 / Rectangle 13 on the `#FFFFFF` sheet);
  /// night (round 24: «رنگ بندی بخش انتخاب پروتکل در حالت دارک مود …
  /// باید از رنگ های دارک مود صفحه اصلی استفاده کنی») rides the HOME
  /// dark-mode card family `#1C1C1C` (the same bg-panel→card-chip
  /// relation the light mode carries).
  final Color protoSheetChip;

  /// v4.45-fixed — the protocol BOTTOM SHEET's own PANEL surface. This is
  /// a DEDICATED slot, deliberately NOT the home-card family: on the
  /// round-22 line `cardDark` became the home cards (`#F4F4F4` light /
  /// `#1C1C1C` night), which would leave the sheet panel the SAME color
  /// as its own chips. Light is the owner's own CSS `#FFFFFF` (Rectangle
  /// 88); night (round 24) rides the HOME dark-mode PAGE BG `#000000`
  /// (the owner: the sheet uses the home screen's own dark colors —
  /// black panel, `#1C1C1C` chips — mirroring the light mode's
  /// bg-panel/card-chip pair).
  final Color protoSheetBg;

  /// Speed gauge track at rest — night `#0A0F0B` (a shade darker than the
  /// bg) / light `#E0E0E0` (derived by the same relation against #EDEDED).
  final Color speedTrack;

  /// The gauge track while a phase runs — night `#16543B` / light
  /// `#C8E9DA` (derived: the pale green of the same family).
  final Color speedTrackLive;

  /// The speed button's rest core — night `#080C09` (owner CSS Rectangle
  /// 13) / light `#FFFFFF` (derived: the card family).
  final Color speedCoreRest;

  /// The speed PAGE button's idle halo/mid layers — night `#110000` (owner
  /// CSS rgba(17,0,0,α)) / light `#141C16` (the ink tint of the same α
  /// layers). The PAGE start button keeps its own previous family (owner:
  /// «دکمه تست سرعت باید به رنگ قبلیش برگرده»).
  final Color speedIdleLayer;

  /// v5.3 — the HOME speed-test button's disconnected family (the owner's
  /// new CSS «Group 13»): the α layers — light rgba(17,0,0,α) → night
  /// rgba(66,66,66,α) → and the flat core — light `#363636` / night
  /// `#424242`. Split from the page button's own [speedIdleLayer] by the
  /// same decree.
  final Color homeIdleLayer;
  final Color homeIdleCore;

  /// v5.3 — the look-2 sheet's committed shadow ink: light
  /// rgba(0,0,0,0.09) / night rgba(255,255,255,0.09) (the owner's dark
  /// CSS «box-shadow: 0px -16px 95px rgba(255,255,255,0.09)»). The alpha
  /// rides inside the color so the mode tween lerps it.
  final Color panelShadowInk;

  /// DOWN stat icon — night `#01D589` / light `#00D589` (CSS Graph Down).
  final Color speedIconDown;

  /// UP stat icon — night `#E83946` / light `#E63946` (CSS Graph Up).
  final Color speedIconUp;

  /// Jitter tile bg — night `#0A394B` / light rgba(0,143,213,0.15)
  /// (derived: the CSS icon-box tint pattern applied to the jitter blue).
  final Color speedTileJitter;

  /// Jitter tile icon — `#008FD5` both modes.
  final Color speedIconJitter;

  /// Ping tile bg — night `#3A3C17` / light rgba(230,216,58,0.18)
  /// (derived: the same tint pattern on the ping yellow).
  final Color speedTilePing;

  /// Ping tile icon — `#E6D83A` both modes.
  final Color speedIconPing;

  /// The wizard's dim stepper state — night `#15553B` / light `#CBE9DC`
  /// (derived: the pale green of that family).
  final Color stepDim;

  /// The wizard CTA fill — night `#0F1510` (owner CSS Rectangle 13) /
  /// light `#FFFFFF` (the CTA is a card; its label rides [textPrimary]).
  final Color obCtaBg;

  /// The «Rectangle 9» top-tile drop shadow — night rgba(0,0,0,0.25)
  /// 0 4 4 (the evidence-locked value), light FULLY TRANSPARENT (v4.35,
  /// owner round 11, item 1: «دو دکمه بالای تمام صفحات در حالت لایت مود
  /// نباید سایه‌ای داشته باشن»). During the mode tween the alpha lerps
  /// 64 → 0, so the shadow fades out with the same 420 ms cross-fade as
  /// every other surface.
  final Color tileShadow;

  // ---- The ACCENT family (dynamic accent system). Mode-specific
  // derivations of the user's [AccentTones]; lerped like every other
  // member, so an accent change cross-fades exactly like a mode change. ----

  /// The brand accent (fills, active indicators, selected states).
  final Color accent;

  /// The bright accent tone (glows, highlights, night readouts).
  final Color accentLight;

  /// The deep accent tone (pressed states, chart tails).
  final Color accentDeep;

  /// Accent-tinted container surface (selected cards / chips) — night a
  /// 16 % accent mix into the card surface, light the accent's pale tone.
  final Color accentContainer;

  /// Subtle accent border for selected controls.
  final Color accentBorder;

  /// The soft glow (alpha baked in).
  final Color accentGlow;

  /// Foreground on an accent fill (contrast-picked white / deep ink).
  final Color onAccent;

  /// The brand gradient pair, top → bottom.
  final Color accentGradFrom;
  final Color accentGradTo;

  /// Disabled accent (desaturated, translucent).
  final Color accentDisabled;

  /// The accent ink for BRAND ARTWORK (the connected home patterns, the
  /// brand mark facets, decor): night the bright tone (reads on navy),
  /// light the primary. Lerped, so artwork cross-fades with the mode.
  final Color accentArt;

  /// Accent used as TEXT / GLYPH ink on neutral or accent-tinted surfaces
  /// (selected labels, heading glyphs, links): night the bright tone
  /// (≥ 4.5:1 on the navy cards), light the primary.
  final Color accentInk;

  /// The neutral surface ladder's floating tier (sheets, popovers).
  final Color surfaceFloating;

  /// Hairline separators / card borders.
  final Color hairline;

  /// The NIGHT palette for [tones] — the blue-identity redesign: a deep
  /// navy / blue-black family instead of pure black or the old evergreen
  /// slate. Surface ladder (darkest → lightest): inset #0E1526 · page
  /// #0A101D · cards #131C2E · tiles/elevated #172238 · chips #1D2942 ·
  /// floating #18233A. Text: cool white #EEF2FA, secondary #8D99B0
  /// (≈ 7:1 on the page). Accent-derived members follow [tones].
  static AethPal nightFor(AccentTones tones) {
    const bg = Color(0xFF0A101D);
    const card = Color(0xFF131C2E);
    return AethPal(
      bgScreen: bg,
      cardDark: card,
      topTile: const Color(0xFF172238),
      connectBaseIdle: const Color(0x305A6782),
      connectBaseLiveTop: tones.light.withValues(alpha: 0.07),
      connectBaseLiveBottom: tones.primary.withValues(alpha: 0.07),
      flagRing: card,
      patternInk: const Color(0xFFE6ECF7),
      textPrimary: const Color(0xFFEEF2FA),
      textSecondary: const Color(0xFF8D99B0),
      statLabel: const Color(0xFFEEF2FA),
      onPillConnected: tones.onAccent,
      onPillDisconnected: const Color(0xFF75160F),
      statDownBg: Color.lerp(card, tones.primary, 0.30)!,
      statUpBg: const Color(0xFF3A1C24),
      statUpBorder: const Color(0xFF652330),
      cardIconBg: const Color(0xFF1D2942),
      sheetSubtile: const Color(0xFF1B263C),
      sheetDescCard: const Color(0xFF0E1526),
      protoSheetChip: card,
      protoSheetBg: bg,
      speedTrack: const Color(0xFF141D30),
      speedTrackLive: Color.lerp(bg, tones.primary, 0.38)!,
      speedCoreRest: const Color(0xFF0E1526),
      speedIdleLayer: const Color(0xFF0B1020),
      homeIdleLayer: const Color(0xFF36435E),
      homeIdleCore: const Color(0xFF36435E),
      panelShadowInk: const Color(0x14A9C4FF),
      speedIconDown: tones.light,
      speedIconUp: const Color(0xFFE83946),
      speedTileJitter: const Color(0xFF0A394B),
      speedIconJitter: const Color(0xFF008FD5),
      speedTilePing: const Color(0xFF3A3C17),
      speedIconPing: const Color(0xFFE6D83A),
      stepDim: Color.lerp(bg, tones.primary, 0.36)!,
      obCtaBg: card,
      tileShadow: const Color(0x40000000),
      accent: tones.primary,
      accentLight: tones.light,
      accentDeep: tones.deep,
      accentContainer: Color.lerp(card, tones.primary, 0.16)!,
      accentBorder: tones.light.withValues(alpha: 0.55),
      accentGlow: tones.primary.withValues(alpha: 0.42),
      onAccent: tones.onAccent,
      accentGradFrom: tones.gradientFrom,
      accentGradTo: tones.gradientTo,
      accentDisabled: tones.disabled,
      accentArt: tones.light,
      accentInk: tones.light,
      surfaceFloating: const Color(0xFF18233A),
      hairline: const Color(0xFF223050),
    );
  }

  /// The LIGHT palette for [tones] — soft cool-neutral page (#F3F5F9, not
  /// pure white), white elevated cards, #EDF1F7 insets, slate ink
  /// (#0F172A / #5F6B80 ≈ 5.2:1 on the page), delicate navy-tinted shadows.
  static AethPal lightFor(AccentTones tones) {
    const bg = Color(0xFFF3F5F9);
    const card = Color(0xFFFFFFFF);
    // Owner round 2: text on a filled accent (blue) button is WHITE in the
    // light theme; only a very light accent (yellow / mint) keeps the dark
    // contrast ink, where white would be unreadable.
    final onFill = tones.primary.computeLuminance() > 0.55 ? tones.onAccent : const Color(0xFFFFFFFF);
    return AethPal(
      bgScreen: bg,
      cardDark: card,
      topTile: card,
      connectBaseIdle: const Color(0x1A33415C),
      connectBaseLiveTop: tones.light.withValues(alpha: 0.12),
      connectBaseLiveBottom: tones.primary.withValues(alpha: 0.10),
      flagRing: card,
      patternInk: const Color(0xFF0F172A),
      textPrimary: const Color(0xFF0F172A),
      textSecondary: const Color(0xFF5F6B80),
      statLabel: const Color(0xFF5F6B80),
      onPillConnected: onFill,
      onPillDisconnected: const Color(0xFFFFFFFF),
      statDownBg: tones.primary.withValues(alpha: 0.14),
      statUpBg: const Color(0x24E63946),
      statUpBorder: const Color(0x4DE63946),
      cardIconBg: const Color(0xFFEAEFF7),
      sheetSubtile: const Color(0xFFEEF2F8),
      sheetDescCard: const Color(0xFFE3E8F1),
      protoSheetChip: const Color(0xFFF1F4F9),
      protoSheetBg: card,
      speedTrack: const Color(0xFFE2E7EF),
      speedTrackLive: Color.lerp(card, tones.primary, 0.22)!,
      speedCoreRest: const Color(0xFF334155),
      speedIdleLayer: const Color(0xFF0F172A),
      homeIdleLayer: const Color(0xFF1E293B),
      homeIdleCore: const Color(0xFF334155),
      panelShadowInk: const Color(0x140F172A),
      speedIconDown: tones.primary,
      speedIconUp: const Color(0xFFE63946),
      speedTileJitter: const Color(0x26008FD5),
      speedIconJitter: const Color(0xFF008FD5),
      speedTilePing: const Color(0x2EE6D83A),
      speedIconPing: const Color(0xFFE6D83A),
      stepDim: Color.lerp(card, tones.primary, 0.24)!,
      obCtaBg: card,
      tileShadow: const Color(0x120F172A),
      accent: tones.primary,
      accentLight: tones.light,
      accentDeep: tones.deep,
      accentContainer: Color.lerp(card, tones.pale, 0.85)!,
      accentBorder: tones.primary.withValues(alpha: 0.45),
      accentGlow: tones.primary.withValues(alpha: 0.28),
      onAccent: onFill,
      accentGradFrom: tones.gradientFrom,
      accentGradTo: tones.gradientTo,
      accentDisabled: tones.disabled,
      accentArt: tones.primary,
      accentInk: Color.lerp(tones.primary, tones.deep, 0.35)!,
      surfaceFloating: card,
      hairline: const Color(0xFFE2E7EF),
    );
  }

  /// Builds the palette for one mode + accent.
  static AethPal build({required bool light, required AccentTones tones}) =>
      light ? lightFor(tones) : nightFor(tones);

  /// The standing night palette with the brand-default (blue) accent.
  static final AethPal night = nightFor(AccentTones.blue);

  /// The standing light palette with the brand-default (blue) accent.
  static final AethPal light = lightFor(AccentTones.blue);

  /// Field-for-field interpolation (the animation's per-frame work).
  static AethPal lerp(AethPal a, AethPal b, double t) => AethPal(
        bgScreen: Color.lerp(a.bgScreen, b.bgScreen, t)!,
        cardDark: Color.lerp(a.cardDark, b.cardDark, t)!,
        topTile: Color.lerp(a.topTile, b.topTile, t)!,
        connectBaseIdle: Color.lerp(a.connectBaseIdle, b.connectBaseIdle, t)!,
        connectBaseLiveTop:
            Color.lerp(a.connectBaseLiveTop, b.connectBaseLiveTop, t)!,
        connectBaseLiveBottom:
            Color.lerp(a.connectBaseLiveBottom, b.connectBaseLiveBottom, t)!,
        flagRing: Color.lerp(a.flagRing, b.flagRing, t)!,
        patternInk: Color.lerp(a.patternInk, b.patternInk, t)!,
        textPrimary: Color.lerp(a.textPrimary, b.textPrimary, t)!,
        textSecondary: Color.lerp(a.textSecondary, b.textSecondary, t)!,
        statLabel: Color.lerp(a.statLabel, b.statLabel, t)!,
        onPillConnected: Color.lerp(a.onPillConnected, b.onPillConnected, t)!,
        onPillDisconnected:
            Color.lerp(a.onPillDisconnected, b.onPillDisconnected, t)!,
        statDownBg: Color.lerp(a.statDownBg, b.statDownBg, t)!,
        statUpBg: Color.lerp(a.statUpBg, b.statUpBg, t)!,
        statUpBorder: Color.lerp(a.statUpBorder, b.statUpBorder, t)!,
        cardIconBg: Color.lerp(a.cardIconBg, b.cardIconBg, t)!,
        sheetSubtile: Color.lerp(a.sheetSubtile, b.sheetSubtile, t)!,
        sheetDescCard: Color.lerp(a.sheetDescCard, b.sheetDescCard, t)!,
        protoSheetChip: Color.lerp(a.protoSheetChip, b.protoSheetChip, t)!,
        protoSheetBg: Color.lerp(a.protoSheetBg, b.protoSheetBg, t)!,
        speedTrack: Color.lerp(a.speedTrack, b.speedTrack, t)!,
        speedTrackLive: Color.lerp(a.speedTrackLive, b.speedTrackLive, t)!,
        speedCoreRest: Color.lerp(a.speedCoreRest, b.speedCoreRest, t)!,
        speedIdleLayer: Color.lerp(a.speedIdleLayer, b.speedIdleLayer, t)!,
        homeIdleLayer: Color.lerp(a.homeIdleLayer, b.homeIdleLayer, t)!,
        homeIdleCore: Color.lerp(a.homeIdleCore, b.homeIdleCore, t)!,
        panelShadowInk: Color.lerp(a.panelShadowInk, b.panelShadowInk, t)!,
        speedIconDown: Color.lerp(a.speedIconDown, b.speedIconDown, t)!,
        speedIconUp: Color.lerp(a.speedIconUp, b.speedIconUp, t)!,
        speedTileJitter: Color.lerp(a.speedTileJitter, b.speedTileJitter, t)!,
        speedIconJitter: Color.lerp(a.speedIconJitter, b.speedIconJitter, t)!,
        speedTilePing: Color.lerp(a.speedTilePing, b.speedTilePing, t)!,
        speedIconPing: Color.lerp(a.speedIconPing, b.speedIconPing, t)!,
        stepDim: Color.lerp(a.stepDim, b.stepDim, t)!,
        obCtaBg: Color.lerp(a.obCtaBg, b.obCtaBg, t)!,
        tileShadow: Color.lerp(a.tileShadow, b.tileShadow, t)!,
        accent: Color.lerp(a.accent, b.accent, t)!,
        accentLight: Color.lerp(a.accentLight, b.accentLight, t)!,
        accentDeep: Color.lerp(a.accentDeep, b.accentDeep, t)!,
        accentContainer: Color.lerp(a.accentContainer, b.accentContainer, t)!,
        accentBorder: Color.lerp(a.accentBorder, b.accentBorder, t)!,
        accentGlow: Color.lerp(a.accentGlow, b.accentGlow, t)!,
        onAccent: Color.lerp(a.onAccent, b.onAccent, t)!,
        accentGradFrom: Color.lerp(a.accentGradFrom, b.accentGradFrom, t)!,
        accentGradTo: Color.lerp(a.accentGradTo, b.accentGradTo, t)!,
        accentDisabled: Color.lerp(a.accentDisabled, b.accentDisabled, t)!,
        accentArt: Color.lerp(a.accentArt, b.accentArt, t)!,
        accentInk: Color.lerp(a.accentInk, b.accentInk, t)!,
        surfaceFloating: Color.lerp(a.surfaceFloating, b.surfaceFloating, t)!,
        hairline: Color.lerp(a.hairline, b.hairline, t)!,
      );
}

/// The process-wide palette slot every `AethColors` getter reads. The app
/// shell sets it before the first frame (the persisted mode, no animation)
/// and re-lerps it on every frame of the 420 ms mode tween.
abstract final class AethThemeSync {
  static AethPal palette = AethPal.night;

  /// v4.40 — the RESOLVED light-ness (the theme clock past its midpoint):
  /// the protocol-icon variants (owner round 16) and any other binary
  /// theme pick read this. Set by the shell's `_applyPalette`, so it
  /// cross-fades with the same tween and follows the AUTO schedule.
  static bool light = false;

  /// The TARGET accent family (the user's pick, not mid-fade). Binary
  /// consumers that cannot lerp (SVG color mapping caches) key on this;
  /// painters read the lerped `palette.accent*` members instead.
  static AccentTones accent = AccentTones.blue;

  /// Owner round 25 (item 8) — ticks whenever the shell writes a NEW
  /// palette (every frame of a mode / accent cross-fade, the motion-off
  /// jump, an AUTO boundary). The palette slot is a plain static, so a
  /// widget that read it on an already-built route (a pushed settings
  /// page) never learned it changed: the page rebuilt once on the store's
  /// notify — BEFORE the lerp moved — and froze on the old colours.
  /// `AethPaletteRebuildScope` (lib/core/palette_scope.dart) listens here
  /// and re-builds every mounted route.
  static final PaletteChanges changes = PaletteChanges._();
}

/// The [AethThemeSync.changes] notifier (public `notify` for the shell).
class PaletteChanges extends ChangeNotifier {
  PaletteChanges._();

  /// Called by the shell after it stored a different palette.
  void notify() => notifyListeners();
}
