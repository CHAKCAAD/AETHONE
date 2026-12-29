/// Typed asset manifest — single source of truth for every asset the UI
/// uses. r31: every BUNDLED asset lives under `assets/` with a short ASCII
/// path (assets/icons, assets/protocols, assets/logo, assets/flags, ...).
/// Flutter percent-encodes non-ASCII asset paths inside flutter_assets; the
/// owner's Persian folder/file names reached ~280-char paths on Windows
/// (beyond MAX_PATH), which broke the Inno Setup build and would break an
/// install under Program Files. The owner's original files stay committed,
/// byte-identical and UNRENAMED, under `design/` as the design record (not
/// bundled); docs/ASSET_PATHS.md maps every shipped name to its original.
/// See `test/app_assets_test.dart` — it fails CI if any referenced file is
/// missing.
library;

/// Protocol identifiers — the 11 transport modes of the evidence table
/// (phase-1 report table 11) plus the AUTO/SMART selector.
enum ProtocolId {
  auto,
  masque,
  wireguard,
  gool,
  goolClassic,
  mim,
  torChain,
  torReverse,
  torOnly,
  psiphonChain,
  psiphonReverse,
  psiphonOnly,

  /// Lantern (getlantern/radiance) — a standalone core run as a sidecar
  /// process (native/lanternbridge), serving SOCKS on 127.0.0.1:1822.
  /// Not an Aether mode: it never starts the in-process Aether core.
  lantern,

  /// v1.2 «Lantern over WARP» (LOW) — Device → zeptun → Lantern → WARP →
  /// Internet: the Aether core brings WARP up FIRST on 1819, then the
  /// Lantern sidecar starts with `--upstream-socks 127.0.0.1:1819` and every
  /// Radiance dial (server protocols, DNS, config fetch) is chained through
  /// WARP. zeptun's default target is Lantern's 1822; the exit is Lantern.
  /// Same naming as [psiphonChain] («Psiphon over WARP»).
  lanternChain,

  /// v1.2 «WARP over Lantern» (WOL) — Device → zeptun → WARP → Lantern →
  /// Internet: the Lantern sidecar comes up FIRST (1822, proven end to
  /// end), then the Aether core starts with AETHER_UPSTREAM pointing at
  /// it — the WARP leg (MASQUE over HTTP/2) is dialled through Lantern.
  /// zeptun's default target is Aether's 1819; the exit is WARP. Same
  /// naming as [psiphonReverse] («WARP over Psiphon»).
  lanternReverse,

  /// M4.4 — Fox (EXPERIMENTAL, docs/M4.4-FOX-ENGINE-WIRING.md): the bundled
  /// Mozilla Guardian core in the `:fox` process, SOCKS on 127.0.0.1:1824
  /// (TCP-only). Selectable only while the native gate (`aethone/fox`
  /// `gate`) says visible — never in a release build, never part of AUTO,
  /// SMART, AHRE, hybrids or the button cycle, and never restored at launch.
  fox,
}

extension ProtocolIdX on ProtocolId {
  /// Tor/Psiphon families replace the flag carousel with protocol selection
  /// (owner: the top area acts as the protocol selector in these modes).
  bool get isTor =>
      this == ProtocolId.torChain ||
      this == ProtocolId.torReverse ||
      this == ProtocolId.torOnly;

  bool get isPsiphon =>
      this == ProtocolId.psiphonChain ||
      this == ProtocolId.psiphonReverse ||
      this == ProtocolId.psiphonOnly;

  /// The STANDALONE Lantern sidecar core (no Aether job, no WARP leg).
  bool get isLantern => this == ProtocolId.lantern;

  /// v1.2 — the two Lantern ⇄ WARP hybrids (sidecar AND Aether core).
  bool get isLanternHybrid =>
      this == ProtocolId.lanternChain || this == ProtocolId.lanternReverse;

  /// v1.2 — every mode that runs the Lantern sidecar.
  bool get usesLantern => isLantern || isLanternHybrid;

  /// v1.2 — the modes whose EXIT is a Lantern server (the Lantern location
  /// pick is the exit country): standalone Lantern and «Lantern over WARP».
  /// «WARP over Lantern» exits through WARP.
  bool get isLanternExit =>
      this == ProtocolId.lantern || this == ProtocolId.lanternChain;

  /// v1.2.1 — the modes whose home wheel picks the Lantern location: every
  /// sidecar mode. Under «WARP over Lantern» the pick is the Lantern
  /// server that CARRIES WARP (the exit stays WARP), so it applies on the
  /// next connect there, never as a live server switch.
  bool get usesLanternLocation => usesLantern;
}

abstract final class AppAssets {
  static const String _icons = 'assets/icons';
  static const String _protocols = 'assets/protocols';
  static const String _patterns = 'assets/patterns';
  static const String _logo = 'assets/logo';
  static const String _flags = 'assets/flags';

  // --- app logo: 1 = green (connected artwork, rotated), 3 = clean white
  // (tintable — used for BOTH hero states with the owner's rotation
  // animation). 2 = the retired silver-gradient facets (superseded by the
  // owner's round-11 mark below; the file stays committed untouched).
  //
  // v4.35 (owner round 11, item 3: «لوگوی زیرش در هر دو حالت باید رنگ سبز
  // داشته باشه که فایل svg اون رو میزارم برات») — the mark behind the
  // wordmark is the owner's own «آیکون بالای اپ» artwork: the same facet
  // composition on a #1AD995→transparent GREEN gradient, committed under
  // its owner-given name. It renders with its OWN colors in BOTH modes
  // (theme-independent by construction — green at night AND in light).
  static const String appLogoConnected = '$_logo/1.svg';
  static const String brandMark = '$_logo/mark.svg';
  static const String appLogoNeutralWhite = '$_logo/3.svg';

  // --- background patterns (red when disconnected, green when connected).
  // v4.10: pre-rendered PNGs (headless Chromium, filters intact) — the raw
  // SVGs carry feGaussianBlur which flutter_svg cannot rasterize (the
  // blurred edge circles rendered SOLID on device — the "giant blobs").
  static const String patternDisconnectedLeft = '$_patterns/pattern_disconnected_left.png';
  static const String patternDisconnectedRight = '$_patterns/pattern_disconnected_right.png';
  static const String patternConnectedLeft = '$_patterns/pattern_connected_left.png';
  static const String patternConnectedRight = '$_patterns/pattern_connected_right.png';

  // --- linear icon set (subset actually used; owner forbids other icon
  // sources — no Material icons, no emoji, no online images).
  static const String iconShieldTick = '$_icons/shield-tick.svg';
  static const String iconShieldCross = '$_icons/shield-cross.svg';
  static const String iconGraphDown = '$_icons/graph-down.svg';
  static const String iconGraphUp = '$_icons/graph-up.svg';
  static const String iconDownload = '$_icons/download.svg';
  static const String iconUpload = '$_icons/upload.svg';
  // v1.1.0 — the settings search field.
  static const String iconSearch = '$_icons/search-1.svg';
  static const String iconSetting = '$_icons/setting.svg';
  static const String iconInformationCircle = '$_icons/information-circle.svg';
  static const String iconMap = '$_icons/map.svg';

  /// v4.41 (round 17, item 4) — the per-app tunneling section's heading
  /// (the launchable-apps grid) + the selected-row check.
  static const String iconCategory = '$_icons/category.svg';
  static const String iconTick = '$_icons/tick.svg';

  /// v4.41 (round 17, item 12) — the notifications section's heading (the
  /// owner's icon-set glyph).
  static const String iconNotification = '$_icons/notification-1.svg';
  static const String iconSend = '$_icons/send-1.svg';

  /// v1.0.0 (round 18) — the About-card link rows' glyphs, the owner's
  /// own picks: «برای تلگرام از آیکون: Send 3 استفاده کن و برای
  /// اینستاگرام از Instagram.svg استفاده کن که توی پوشه آیکون های اپ
  /// هست». The repo row rides the committed GitHub logo (logoGithub).
  static const String iconSend3 = '$_icons/send-3.svg';
  static const String iconInstagram = '$_icons/instagram.svg';

  // --- v4.34 light mode (owner round 10): the theme-toggle icons the
  // owner named — «آیکون با نام Sun 1 برای حالت لایت و آیکون با نام Moon
  // برای حالت نایت مود که هردو در پوشه آیکون های اپ موجود هستند».
  static const String iconSun1 = '$_icons/sun-1.svg';
  static const String iconMoon = '$_icons/moon.svg';

  // --- owner-mandated assets for the connect/speed/chevron surfaces
  // (v4.11 defect reports #2/#4/#12):
  static const String iconOff = '$_icons/off.svg';
  static const String iconActivity4 = '$_icons/activity-4.svg';
  static const String iconRight2 = '$_icons/right-2.svg';

  // --- Family Shield phase 3 — glyphs from the same committed linear set
  // (owner rule: only icons already in the project folder; no emoji).
  static const String iconShield1 = '$_icons/shield-1.svg';
  static const String iconShieldPlus = '$_icons/shield-plus.svg';
  static const String iconDangerTriangle = '$_icons/danger-triangle.svg';
  static const String iconProfile1 = '$_icons/profile-1.svg';
  static const String iconUnlock1 = '$_icons/unlock-1.svg';
  static const String iconChart = '$_icons/chart.svg';
  static const String iconDelete1 = '$_icons/delete-1.svg';
  static const String iconTickCircle = '$_icons/tick-circle.svg';
  static const String iconWarning = '$_icons/warning.svg';
  static const String iconTimeCircle1 = '$_icons/time-circle-1.svg';

  /// v5 («نمای 2») — the country-row expander chevron («Hicon / Linear /
  /// Down 2», rotated −180° so it points UP at the flags wheel above).
  static const String iconDown2 = '$_icons/down-2.svg';

  // --- step 2 (settings main page): pixel-matched against the design
  // frame — the six card icons, the status-card icons, the section
  // heading icon, and the owner's GitHub logo for the server cards.
  // The routing / Kill-Switch / routing-area cards all use the set's
  // single curved arrow (Redo) — 9× zoom verification against the frame.
  static const String iconRedo = '$_icons/redo.svg';
  static const String iconFilter5 = '$_icons/filter-5.svg';
  static const String iconLock1 = '$_icons/lock-1.svg';
  static const String iconWebsite = '$_icons/website.svg';
  static const String iconPalette = '$_icons/palette.svg';
  static const String iconShieldStar = '$_icons/shield-star.svg';
  static const String iconScan1 = '$_icons/scan-1.svg';
  static const String iconMenuHamburger = '$_icons/menu-hamburger.svg';
  static const String logoGithub = 'assets/brand/github.svg';

  /// UI polish 12-11 r2 — the app's own launcher icon artwork (the
  /// splash centre; same pixels as design/brand/app-icon-blue.png, from
  /// which the mipmap ic_launcher PNGs and the native splash are cut).
  static const String appIcon = 'assets/brand/app_icon.png';

  // --- v4.15 (owner settings round #1/#7/#8): the three real set icons the
  // owner named for the settings page — «Security Safe.svg» for the
  // security card, «Menu Fries.svg» for the وضعیت پیکربندی heading,
  // «Situation 1.svg» for the آدرس هسته ها heading (the v4.14 stand-ins
  // Shield Star / Menu Hamburger / the drawn CrosshairIcon are retired
  // from the UI; the constants above stay for reference). [iconSend]
  // (Send 1.svg) gains its first real use: the status pill's connecting
  // icon (owner home round #6).
  static const String iconSecuritySafe = '$_icons/security-safe.svg';
  static const String iconMenuFries = '$_icons/menu-fries.svg';
  static const String iconSituation1 = '$_icons/situation-1.svg';

  // --- v4.16 protocol sheet: the two heading badges measured on the sheet
  // frame — «حالت اتصال» carries the key-in-frame glyph (Password 1.svg —
  // pixel-verified identical on both headings).
  // v4.17 — owner: «آیکون پروتکل باید Swap 1.svg» and «آیکون سرعت اسکن باید
  // Scan 1.svg» — the protocol heading swaps to [iconSwap1] (both on the
  // protocol page and on the settings status card) and the scan-speed
  // heading takes [iconScan1] (already declared).
  static const String iconPassword1 = '$_icons/password-1.svg';
  static const String iconSwap1 = '$_icons/swap-1.svg';

  // v4.16 descriptions popup: the × close glyph (the set's own Close.svg).
  static const String iconClose = '$_icons/close.svg';

  // --- v4.22 (owner round: «تنظیمات جزیی»): the settings sub-page icons —
  // every glyph from the app's own icon pack ONLY (owner: «از آیکون های
  // پوشه آیکون های اپ برای بخش تنظیمات استفاده کن و از آیکون دیگه ای
  // استفاده نکن»). Names the owner has not personally blessed yet are
  // stopgaps the owner swaps by editing THIS table (one-line change each,
  // owner: «اگه نمیدونستی چه آیکونی بزاری یه آیکون رندوم بزار بعدا توی
  // اصلاح میگم تغیرش بدی»):
  //   fragment (TLS shard)      -> Crop 1
  //   TLS / core handshake      -> Shield Tick (iconShieldTick above)
  //   H2/H3 transport switch    -> Arrow Swap Horizontal
  //   DNS                       -> Website (iconWebsite, globe glyph)
  //   log level / diagnostics   -> Activity 4 (iconActivity4 above)
  //   performance               -> Graph Up (iconGraphUp above)
  //   keepalive (WG)            -> Watch 1
  //   expert-section chevron    -> Down 1 / Up 1
  //   location (family pages)   -> Location
  //   tor bridges               -> Discovery 1
  //   psiphon cdn fronting      -> Shuffle 1
  //   kill-switch row           -> Off (iconOff above)
  //   stepper +/-               -> Add / Minus
  static const String iconCrop1 = '$_icons/crop-1.svg';
  static const String iconArrowSwapHorizontal =
      '$_icons/arrow-swap-horizontal.svg';
  static const String iconDown1 = '$_icons/down-1.svg';
  static const String iconUp1 = '$_icons/up-1.svg';
  static const String iconWatch1 = '$_icons/watch-1.svg';
  static const String iconLocation = '$_icons/location.svg';
  static const String iconDiscovery1 = '$_icons/discovery-1.svg';
  static const String iconShuffle1 = '$_icons/shuffle-1.svg';
  static const String iconAdd = '$_icons/add.svg';
  static const String iconMinus = '$_icons/minus.svg';

  // v4.22 — the settings sub-page set, second batch: the in-page nav
  // chevron (Left 2 = the mirror sibling of the back chevron Right 2;
  // in this RTL app a LEFT-pointing chevron reads “deeper”) and the
  // home-look section glyph.
  static const String iconLeft2 = '$_icons/left-2.svg';
  static const String iconHome1 = '$_icons/home-1.svg';

  // --- v4.23 onboarding («صفحه شروع»), RETIRED by the v6 «صفحه ورود»
  // redesign below: the four-page wizard and its glyph table are gone;
  // [iconCloseCircle] stays (the settings animations kill-switch row's own
  // glyph). ---
  static const String iconCloseCircle = '$_icons/close-circle.svg';

  // --- v6 (the «صفحه ورود» redesign — the owner's five committed frames
  // ورود1..ورود5, every glyph pixel-matched against them):
  //   welcome/done step (dot-dash)  -> Filter 1 (the ●—/—● glyph, matched
  //                                     blob-for-blob against ورود1/ورود5)
  //   language step (globe)          -> Website (iconWebsite above)
  //   routing step (curved arrow)    -> Redo (iconRedo above)
  //   look step (palette)            -> Palette (iconPalette above)
  //   «بعدی» chevron                 -> Right 2 (iconRight2 above, points
  //                                     RIGHT — measured on the frames)
  //   «قبلی» chevron                 -> Left 2 (iconLeft2 above)
  // (owner-swappable table — a one-line edit here.) ---
  static const String iconFilter1 = '$_icons/filter-1.svg';

  // --- v6 login assets: the owner's own 6-second loop video (its committed
  // filename, never renamed), its first-frame poster (shown instantly while
  // the player warms up — and forever wherever the codec is unavailable,
  // the widget tests included), and the five pre-rendered GRAYSCALE flag
  // faces — the frames' unselected state is a SOFT gray no linear ColorFilter
  // matrix can express (a gamma ≈ 0.75 lift), so the gray faces are baked
  // once the flags_png way and shipped as assets.
  //
  // v6.1 — THE VIDEO LIVES UNDER THE ASCII `assets/login/` PATH, not beside
  // the frames in «صفحه ورود»: the build pipeline percent-encodes non-ASCII
  // asset paths inside the APK (the zip entry reads
  // `design/%D8%B5%D9%81%D8%AD%D9%87%20%D9%88%D8%B1%D9%88%D8%AF/…`), and
  // while the ENGINE's own asset loader compensates for that (the poster and
  // every Persian-named SVG load fine), video_player's media3
  // `AssetDataSource` opens the asset with the RAW path via
  // `AssetManager.open()` — a byte-for-byte match against the encoded entry
  // that can never hit, so the loop died on the owner's device and only the
  // poster showed («به جای عکسی که الان وجود داره…»). An ASCII path ships
  // as a raw zip entry both sides agree on. The FILENAME stays the owner's
  // own, byte-identical — only the folder moved. ---
  static const String _loginAssets = 'assets/login';
  static const String loginVideo =
      'assets/login/app-icon-mockup-1080x1350-6s.mp4';
  static const String loginPoster = '$_loginAssets/poster.png';

  /// The grayscale face of a login flag by ISO code (lowercase) —
  /// `us` → gray-us.png. Only the five faces the frames ship are baked.
  static String loginFlagGray(String code) => '$_loginAssets/gray-$code.png';

  // --- v4.24 speed test («صفحه تست سرعت»): the stat-card glyphs. The ping
  // arcs and the DOWN/UP trend squares come from the app's own pack
  // (iconGraphDown/iconGraphUp are declared above; owner-swappable table,
  // the page's doc lists the mapping). Two glyphs are NOT in the pack and
  // are traced as vectors from the committed design frames themselves
  // (the patterns_png precedent — the design package is the source of
  // truth):
  //   jitter (drop + rain)  -> drop-rain (assets/speed)
  //   badge + button core   -> Hex Wave (the brand hexagon+wave mark)
  static const String iconWifi = '$_icons/wifi.svg';
  static const String _speedGlyphs = 'assets/speed';
  static const String iconDropRain = '$_speedGlyphs/drop-rain.svg';
  static const String iconHexWave = '$_speedGlyphs/hex-wave.svg';

  /// v4.33 (owner round 9) — the dial needle: the owner's own SVG «عقربه
  /// صفحه تست سرعت» (15×52, #1AD995→transparent gradient), committed under
  /// its owner-given name. It sweeps with the measured download speed.
  static const String speedNeedle = '$_speedGlyphs/needle.svg';

  // --- protocol logos. v4.40 (owner round 16) — THE OWNER'S OWN ICON
  // FILES, verbatim: «رنگ و شکل آیکون ها باید دقیقا همین فایل هایی باشه که
  // برات ارسال شده». Dark/light PAIRS (the owner's file names, «دارک» /
  // «لایت» suffixes): ماسک، میم، وایرگارد، گول. IDENTICAL in both modes
  // («هر دو حالت» — the owner's own naming): تور، سایفون، گول کلاسیک، and
  // the four combined-mode logos (no variant files were sent — one face for
  // both themes). The old v4.10/v4.35 tinting and shadow-rebuild rules are
  // RETIRED: these render with their OWN colors, no colorFilter ever.
  static const String _protoTorBoth = '$_protocols/tor.svg';
  static const String _protoPsiphonBoth =
      '$_protocols/psiphon.svg';
  static const String _protoGoolClassicBoth =
      '$_protocols/gool-classic.svg';
  static const String _protoPsiphonOverWarp = '$_protocols/psiphon-over-warp.svg';
  static const String _protoWarpOverPsiphon = '$_protocols/warp-over-psiphon.svg';
  static const String _protoTorOverWarp = '$_protocols/tor-over-warp.svg';
  static const String _protoWarpOverTor = '$_protocols/warp-over-tor.svg';

  /// Lantern — v1.0.2: the owner's three faces («آیکون لنترن رو هم تو مود
  /// های رنگی مختلف آپلود کردم»): light (yellow body, dark cap), night
  /// mode (all white) and the selected green tile (white + yellow), each
  /// rendered exactly as delivered.
  static const String _protoLanternLight = '$_protocols/lantern-light.svg';
  static const String _protoLanternDark = '$_protocols/lantern-dark.svg';
  static const String protocolLanternSelected = '$_protocols/lantern-selected.svg';

  /// Public protocol-logo paths (the settings Psiphon/Tor pills render the
  /// REAL logos — v4.40: the owner's own «هر دو حالت» files, own colors).
  static const String protocolTorLogo = _protoTorBoth;
  static const String protocolPsiphonLogo = _protoPsiphonBoth;
  static String protocolLanternLogo({required bool light}) =>
      light ? _protoLanternLight : _protoLanternDark;

  /// v4.45 — the owner's own AUTO protocol mark (the uploaded
  /// «آیکون پروتکل auto.png», a white-on-transparent 96×92 crown-like
  /// glyph), committed under the set's single-face naming. The artwork
  /// is WHITE; ProtocolGlyph tints it with the surface ink (white on the
  /// selected green card — the file's native face) so it reads on every
  /// surface in both themes.
  static const String protocolAutoLogo =
      '$_protocols/auto.png';

  /// Logo for a transport mode. AUTO/SMART has NO dedicated file in the
  /// owner's round-16 set — pending design decision D-pending (report §6.9
  /// suggests Shield Tick with gold accent); until decided it maps to Shield
  /// Tick (documented stopgap).
  ///
  /// v4.40 — THEME-AWARE: the four protocols the owner sent in TWO faces
  /// (ماسک/میم/وایرگارد/گول) pick the «لایت» file when [light] is true, the
  /// «دارک» file otherwise; tor/psiphon/gool-classic and the combined modes
  /// carry one face for both themes (the owner's own «هر دو حالت" naming).
  /// Colors and shapes are EXACTLY the owner's files — the caller never
  /// tints them (decree: «رنگ و شکل آیکون ها باید دقیقا همین فایل هایی باشه
  /// که برات ارسال شده»).
  static String protocolIcon(ProtocolId id, {required bool light}) =>
      switch (id) {
        ProtocolId.auto => iconShieldTick,
        ProtocolId.masque =>
          '$_protocols/masque-${light ? 'light' : 'dark'}.svg',
        ProtocolId.wireguard =>
          '$_protocols/wireguard-${light ? 'light' : 'dark'}.svg',
        ProtocolId.gool => '$_protocols/gool-${light ? 'light' : 'dark'}.svg',
        ProtocolId.goolClassic => _protoGoolClassicBoth,
        ProtocolId.mim => '$_protocols/mim-${light ? 'light' : 'dark'}.svg',
        ProtocolId.torChain => _protoTorOverWarp,
        ProtocolId.torReverse => _protoWarpOverTor,
        ProtocolId.torOnly => _protoTorBoth,
        ProtocolId.psiphonChain => _protoPsiphonOverWarp,
        ProtocolId.psiphonReverse => _protoWarpOverPsiphon,
        ProtocolId.psiphonOnly => _protoPsiphonBoth,
        ProtocolId.lantern => protocolLanternLogo(light: light),
        // v1.2.2 — the owner's own combined artwork (2026-12-20), one file
        // per theme, rendered exactly as delivered: «لنترن اور وارپ»
        // (لایت مود / نایت مود) and «وارپ اور لنترن» (لایت مود / نایت مود).
        ProtocolId.lanternChain =>
          '$_protocols/lantern-over-warp-${light ? 'light' : 'dark'}.svg',
        ProtocolId.lanternReverse =>
          '$_protocols/warp-over-lantern-${light ? 'light' : 'dark'}.svg',
        // M4.4 — no Fox artwork exists (and no Mozilla/Firefox branding is
        // shipped): the neutral shield glyph stands in.
        ProtocolId.fox => iconShieldTick,
      };

  /// Country flag by ISO code (lowercase), e.g. `ir` → ir.png.
  /// v4.10: 265 of the 266 flag SVGs embed the artwork as a raster
  /// `<image>` inside a `<pattern>` — unsupported by flutter_svg (renders
  /// BLANK on device; only vector ir.svg worked). All flags are therefore
  /// shipped as pre-rendered 256×256 PNGs extracted from the owner's own
  /// embedded artwork (no redesign, byte-faithful to the SVG).
  ///
  /// v4.41 (round 17): `flag('auto')` is the OWNER'S OWN artwork — the
  /// delivered «آیکون لوکیشن خودکار» tile (design/brand/auto-location.svg,
  /// the green rounded square with the white globe mark), rendered 256×256
  /// like every other flag. The v4.21 placeholder globe is retired.
  static String flag(String code) => '$_flags/$code.png';

  /// True when the asset is a pre-rendered PNG (rendered via Image.asset);
  /// false for vector SVGs (rendered via flutter_svg).
  static bool isRasterAsset(String path) => path.endsWith('.png');

  /// All asset paths referenced above (used by the existence test).
  static List<String> get allReferenced => [
        appLogoConnected,
        appIcon,
        appLogoNeutralWhite,
        patternDisconnectedLeft,
        patternDisconnectedRight,
        patternConnectedLeft,
        patternConnectedRight,
        iconShieldTick,
        iconShieldCross,
        iconGraphDown,
        iconGraphUp,
        iconDownload,
        iconUpload,
        iconSetting,
        iconInformationCircle,
        iconMap,
        iconCategory,
        iconTick,
        iconNotification,
        iconSend,
        // v1.0.0 — the About-card link rows (Send 3 / Instagram).
        iconSend3,
        iconInstagram,
        iconOff,
        iconActivity4,
        iconRight2,
        // Family Shield phase 3
        iconShield1,
        iconShieldPlus,
        iconDangerTriangle,
        iconProfile1,
        iconUnlock1,
        iconChart,
        iconDelete1,
        iconTickCircle,
        iconWarning,
        iconTimeCircle1,
        iconDown2,
        iconRedo,
        iconFilter5,
        iconLock1,
        iconWebsite,
        iconPalette,
        iconShieldStar,
        iconScan1,
        iconMenuHamburger,
        logoGithub,
        brandMark,
        iconSecuritySafe,
        iconMenuFries,
        iconSituation1,
        iconPassword1,
        iconSwap1,
        iconClose,
        // v4.22 — the settings sub-page set (owner-swappable table above).
        iconCrop1,
        iconArrowSwapHorizontal,
        iconDown1,
        iconUp1,
        iconWatch1,
        iconLocation,
        iconDiscovery1,
        iconShuffle1,
        iconAdd,
        iconMinus,
        iconLeft2,
        iconHome1,
        // v4.23 — the onboarding set (owner-swappable table above).
        iconCloseCircle,
        iconShieldStar,
        // v4.34 — the theme-toggle pair.
        iconSun1,
        iconMoon,
        // v6 — the «صفحه ورود» set: the wizard glyph + the video, its poster
        // and every baked grayscale flag face.
        iconFilter1,
        loginVideo,
        loginPoster,
        loginFlagGray('us'),
        loginFlagGray('tm'),
        loginFlagGray('ir'),
        loginFlagGray('ru'),
        loginFlagGray('cn'),
        // v4.40 — the owner's round-16 protocol icons: every referenced
        // face of every protocol (both dark and light variants where the
        // owner sent a pair).
        _protoTorBoth,
        _protoPsiphonBoth,
        _protoGoolClassicBoth,
        protocolLanternSelected,
        ...ProtocolId.values.expand(
          (id) => [protocolIcon(id, light: true), protocolIcon(id, light: false)],
        ),
        flag('ir'),
        flag('tm'),
        flag('ru'),
        flag('cn'),
        flag('de'),
        flag('us'),
        // v4.21 — the AUTO placeholder globe (family location selectors).
        flag('auto'),
        // v4.24 — the speed-test stat-card glyphs.
        iconWifi,
        iconDropRain,
        iconHexWave,
        // v4.33 — the dial needle (the owner's own SVG).
        speedNeedle,
      ];
}
