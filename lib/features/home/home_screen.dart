/// The home screen — LOOK 1 keeps the v4.x four-band column; LOOK 2 is the
/// v5 «نمای 2» redesign (owner round 19), pixel-cut from the committed
/// mockups «نمای 2-متصل/قطع» (402×874 @3×) and the owner's own CSS:
///
///   top bar → status pill (y 198) → connect button (160dp @ 307) →
///   the CURVED WHITE SHEET (top edge y 470, U-dip to 500, shadow
///   0 −16 95 rgba(0,0,0,.09)) carrying the stats row (y 532: DOWN ·
///   speed-test · UP) → the flag wheel (y 636) → the country row
///   (y 703) → the protocol card (y 775).
///
/// The pill sits ABOVE the hero in look 2 (the v4.x order is reversed);
/// the hero is BOTTOM-anchored in the flex band so the button's white
/// base stays glued to the sheet's crown (the merged-blob look of the
/// mockups) on every device height.
///
/// v5.1 (owner round 20 — the merge + the geometry repair): the MOTION
/// LINE (feature/motion-phase3) is merged in — the ConnectHalo director,
/// the spark loader, the shimmer edge, the tap ripple, the smoke field and
/// the circles-selector all live here again — and the look-2 sheet is
/// re-anchored so its CONTENT is laid out crown-down with the design's own
/// rhythm (62 + 74 + 27 + 115 + 27 + 62 = 367; the card's bottom lands at
/// design y 837 with the FULL 37px margin below it) instead of riding the
/// live bottom inset: the card can no longer sink under the glass on any
/// device, and the DOWN/UP stat groups ride the 33px page margins like
/// the mockups (they no longer hug the screen edges). The hero halos are
/// OverflowBox-positioned so the button's box NEVER resizes when a halo
/// mounts — the connect button stays exactly where it is when tapped
/// (owner: «وقتی روی دکمه اتصال نمای 2 کلیک میکنی باید جایگاهش همونجا
/// بمونه و بالا نره»).
///
/// v5.2 (owner round 21 — the branch repair + the four decrees): the
/// round's work now rides THE LINE THAT OWNS THE APP (fix/owner-round-2,
/// which already carries the motion line via the round-20 merge) — the
/// old motion-line base still held the pre-retirement app and has no
/// place under the new changes. On top of it: the green/red gradient
/// pair is carried to EVERY other green/red element (the speed-page
/// start core, the look-1 FAB, the look-1 logo tint, the ping readout
/// and this file's failure caption), the dark↔light mode transition is
/// repaired (see core/fx/theme_reveal.dart + pattern_sides.dart — the
/// pattern-ink lerp, the ticker vendor, the double-tap race, the 420 ms
/// window), and the DOWN/UP readouts decode through the ping readout's
/// own [HyperText] walk (bottom_panel.dart).
///
/// v6 (owner round 23) — the look-1 re-cut lands on the MOTION LINE
/// (feature/motion-phase3, the branch that owns the app): the spark
/// loader owns look 1's walk again, the flutterfx ripple family owns
/// look 2's, the GitHub-spark burst owns the landing on both, look 1
/// grows its own three-layer status chip + its own pattern placement +
/// a real speed-button/pill gap, and the look-2 connect button rides
/// the re-cut three-layer «Group 45».
///
/// v4.45 (merged onto the round-23 line, 2026-11-24) — the protocol
/// selection BOTTOM SHEET: the home protocol card no longer pushes the
/// v4.19 protocol PAGE; it slides the redesigned flutterfx-style sheet up
/// over the scaling home (the 2×6 grid of 159×67 r17 protocol cards, the
/// green-gradient + 4px-ring selected state — the owner's «انتخاب
/// پروتکل» CSS, see protocol_sheet/protocol_sheet.dart).
///
/// State honesty: every visual (colors, ping, speed button, stats) derives
/// from the REAL [ConnectionStore] state — nothing shows "connected" before
/// the engine reports it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../connection/connection_state.dart';
import '../../connection/engine_failure.dart';
import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/fx/github_spark.dart';
import '../../core/fx/hero_bob.dart';
import '../../core/motion.dart';
import '../../core/motion_widgets.dart';
import '../../l10n/app_strings.dart';
import '../settings/settings_screen.dart';
import '../speedtest/speed_test_page.dart';
import 'map/home_map_controller.dart';
import 'map/home_map_layer.dart';
import 'map/ip_location_provider.dart';
import 'map/world_map_data.dart';
import 'protocol_sheet/protocol_sheet.dart';
import 'widgets/bottom_panel.dart';
import 'widgets/connect_core.dart';
import 'widgets/connection_timer.dart';
import 'widgets/glow_pill.dart';
import 'widgets/hero_logo.dart';
import 'widgets/location_header.dart';
import 'widgets/look_three.dart';
import 'widgets/pattern_sides.dart';
import 'widgets/proxy_address_chip.dart';
import 'widgets/top_bar.dart';
import '../../core/app_message.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.store,
    this.locationProvider = const GeoJsIpLocationProvider(),
    this.mapData,
  });

  final ConnectionStore store;

  /// Look 2 map — the disconnected-state, public-IP location seam (tests
  /// inject a fake; no GPS, no location permission).
  final IpLocationProvider locationProvider;

  /// Look 2 map — pre-parsed outlines (tests); null ⇒ the bundled asset.
  final WorldMapData? mapData;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// The widget's store, re-exposed under the old name so every method
  /// reads exactly like the stateless-era code.
  ConnectionStore get store => widget.store;

  /// v4.45 — the protocol bottom sheet's handle (the flutterfx
  /// controller pattern): the home protocol card opens the sheet over
  /// the scaling home instead of pushing the retired protocol page.
  final ProtocolSheetController _protocolSheet = ProtocolSheetController();

  /// Look 2 map — created the first time look 2 is shown (look 1 never
  /// pays for it), released with the screen.
  HomeMapController? _map;
  HomeMapController get _mapController => _map ??= HomeMapController(
    store: store,
    provider: widget.locationProvider,
    data: widget.mapData,
  );

  /// Audit D4 — whether the «applies on the next connection» notice is up
  /// for the current pending change (shown once per change, not per
  /// rebuild).
  bool _pendingNoticeShown = false;
  /// Connection details — the last [ConnectionStore.connectionDetailsSerial]
  /// this screen has seen, so the «show on connect» sheet opens once per
  /// session's details.
  int _seenDetailsSerial = 0;

  @override
  void initState() {
    super.initState();
    _seenDetailsSerial = store.connectionDetailsSerial;
    _lastLandState = store.state;
    store.addListener(_maybeShowDetailsOnConnect);
    widget.store.addListener(_onPendingChange);
  }

  /// Audit D4 — a protocol/base/transport/scope change made while a
  /// session runs applies on the NEXT connection: say so, and offer the
  /// explicit Reconnect (never automatic).
  void _onPendingChange() {
    final pending = store.hasPendingSessionChange;
    if (!pending) {
      _pendingNoticeShown = false;
      return;
    }
    if (_pendingNoticeShown || !mounted) return;
    _pendingNoticeShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !store.hasPendingSessionChange) return;
      _showPendingNotice();
    });
  }

  void _showPendingNotice() {
    final strings = AppStrings.of(context);
    AppMessage.show(
      context,
      strings.connPendingNext,
      key: const ValueKey('pending-session-change'),
      actionLabel: strings.connReconnectNow,
      onAction: () => unawaited(store.reconnectWithNewChoices()),
    );
  }


  /// S3.12 item 2 — the landing sequence: the spark burst FIRST, then the
  /// details sheet (only with «show on connect» ON).
  ///
  /// Root cause of the old protocol split: the sheet opened on the frame
  /// after the session's details arrived. Every core-log protocol has its
  /// details within milliseconds of Connected, so the sheet opened while
  /// the burst had just started — and opening it re-parents the home
  /// subtree (ProtocolSheetHost wraps it in Transform/ClipRRect once the
  /// slide leaves 0), which re-mounts [GitHubSparkBurst] already in
  /// `connected`: no edge, no sparks. Lantern looked right only because
  /// its first harvest finds no core-log entry and retries 2 s later,
  /// after most of the burst. UI sequencing only — the store, the engine
  /// and the details' timing are untouched.
  VpnState _lastLandState = VpnState.disconnected;

  /// Runs for the length of the landing burst; while it is active a
  /// details announcement waits ([_detailsPending]).
  Timer? _sparkTimer;
  bool _detailsPending = false;

  /// The burst [GitHubSparkBurst] plays on this landing (zero = none: the
  /// motion style is off or the OS asks for no animations).
  Duration _landingBurst() {
    final style = store.effectiveMotionStyle(context);
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return Duration.zero;
    }
    return GitHubSparkBurst.durationFor(style);
  }

  void _trackLanding() {
    final st = store.state;
    final prev = _lastLandState;
    if (st == prev) return;
    _lastLandState = st;
    if (st != VpnState.connected) {
      // Left the session (or never landed): nothing waits any more.
      _sparkTimer?.cancel();
      _sparkTimer = null;
      _detailsPending = false;
      return;
    }
    // The burst's own edge (github_spark.dart didUpdateWidget).
    final landed = prev == VpnState.connecting ||
        prev == VpnState.reconnecting ||
        prev == VpnState.starting ||
        prev == VpnState.waitingForPermissions;
    if (!landed || !mounted) return;
    final burst = _landingBurst();
    _sparkTimer?.cancel();
    _sparkTimer = null;
    if (burst <= Duration.zero) return;
    _sparkTimer = Timer(burst, () {
      _sparkTimer = null;
      if (!_detailsPending) return;
      _detailsPending = false;
      _openDetailsNow();
    });
  }

  void _maybeShowDetailsOnConnect() {
    _trackLanding();
    if (store.connectionDetailsSerial == _seenDetailsSerial) return;
    _seenDetailsSerial = store.connectionDetailsSerial;
    if (!store.showConnectionDetailsOnConnect || !mounted) return;
    if (_sparkTimer?.isActive ?? false) {
      // The burst is playing: the sheet follows it.
      _detailsPending = true;
      return;
    }
    _openDetailsNow();
  }

  void _openDetailsNow() {
    if (!mounted || !store.showConnectionDetailsOnConnect) return;
    if (store.state != VpnState.connected) return;
    // Only over the home screen itself, never over a page the user opened.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || store.connectionDetails == null) return;
      if (!store.showConnectionDetailsOnConnect) return;
      _protocolSheet.openDetails();
    });
  }

  @override
  void didUpdateWidget(HomeScreen old) {
    super.didUpdateWidget(old);
    if (old.store != widget.store) {
      old.store.removeListener(_onPendingChange);
      widget.store.addListener(_onPendingChange);
      old.store.removeListener(_maybeShowDetailsOnConnect);
      _seenDetailsSerial = widget.store.connectionDetailsSerial;
      _lastLandState = widget.store.state;
      _sparkTimer?.cancel();
      _sparkTimer = null;
      _detailsPending = false;
      widget.store.addListener(_maybeShowDetailsOnConnect);
    }
    if (old.store != widget.store ||
        old.locationProvider != widget.locationProvider ||
        old.mapData != widget.mapData) {
      _map?.dispose();
      _map = null;
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onPendingChange);
    store.removeListener(_maybeShowDetailsOnConnect);
    _sparkTimer?.cancel();
    _protocolSheet.detach();
    _map?.dispose();
    super.dispose();
  }

  /// v4.24 — the REAL speed test page (promoted from the v4.14
  /// placeholder sheet; pixel-faithful to the three committed frames).
  void _openSpeedTest(BuildContext context) {
    Navigator.of(context).push(
      speedTestPageRoute(
        store: store,
        style: store.effectiveMotionStyle(context),
      ),
    );
  }

  /// Step 2: the REAL settings main page (pixel-faithful to the design
  /// frame). v4.17 — owner settings round #4: «به صفحه و کارت ها انیمیشن
  /// ورود و خروج اضافه کن» — the route animates and the screen staggers
  /// its blocks on the route timeline (see [SettingsScreen._enter]).
  /// v4.25 — the push rides [aethPageRoute]: the page enters with the
  /// SELECTED STYLE'S own personality (SILK fade-rise / TIDE zoom-
  /// dissolve / SPRING pop / BLINK fade / OFF instant cut).
  void _openSettings(BuildContext context) {
    Navigator.of(context).push(
      aethPageRoute<void>(
        style: store.effectiveMotionStyle(context),
        builder: (_) => SettingsScreen(store: store),
      ),
    );
  }

  /// v4.45 — the protocol selection BOTTOM SHEET (the owner's redesign):
  /// the home protocol card slides the sheet up over the scaling home
  /// (the flutterfx bottom-sheet choreography — the 2×6 grid of 159×67
  /// protocol cards), replacing the retired v4.19 protocol page.
  /// Selecting a protocol still auto-returns (the sheet closes itself
  /// after the green crossfade lands).
  void _openProtocolSheet() {
    _protocolSheet.open();
  }

  /// Round 26 — the protocol card's tap: the «Button» picker style
  /// advances to the next protocol in place (the store's
  /// [ConnectionStore.cycleProtocol] commits through the SAME
  /// [ConnectionStore.selectProtocol] path the sheet uses, so a switch
  /// while connected behaves exactly like a sheet pick); the other styles
  /// open the sheet.
  void _onProtocolCardTap() {
    if (store.protocolPickerStyle == ProtocolPickerStyle.button) {
      AethHaptics.tap();
      store.cycleProtocol();
    } else {
      _openProtocolSheet();
    }
  }

  bool get _protocolCycleMode =>
      store.protocolPickerStyle == ProtocolPickerStyle.button;

  /// v4.19 (#3) — tap-to-cancel, owner device test: «حین اتصال کاربر باید
  /// بتونه اتصال رو کنسل کنه». Every connect surface (hero logo, look-2
  /// center button, bottom FAB) routes through THIS toggle: while the
  /// engine walk is in flight a tap CANCELS the pending connection (the
  /// store's canceling disconnect — legal edges starting/…/connecting →
  /// disconnecting), instead of being silently ignored by the old
  /// single-flight guard.
  void _toggleConnection() {
    switch (store.state) {
      case VpnState.starting:
      case VpnState.waitingForPermissions:
      case VpnState.connecting:
      case VpnState.connected:
        store.disconnect();
      case VpnState.failed:
      case VpnState.reconnecting:
      case VpnState.disconnected:
        store.connect();
      case VpnState.disconnecting:
        break; // one transition already in flight — ignore
    }
  }

  /// 2026-12-21 (owner) — the status control of every look opens the
  /// connection details while a session runs (null = inert otherwise).
  VoidCallback? get _detailsTap =>
      store.state == VpnState.connected || store.state == VpnState.reconnecting
          ? () {
              AethHaptics.tap();
              _protocolSheet.openDetails();
            }
          : null;

  /// Look 3 — the slide's two ends (a full slide LEFT connects, a full
  /// slide RIGHT stops the walk or disconnects).
  void _connectFromSlide() {
    switch (store.state) {
      case VpnState.failed:
      case VpnState.reconnecting:
      case VpnState.disconnected:
        store.connect();
      default:
        break;
    }
  }

  void _disconnectFromSlide() {
    switch (store.state) {
      case VpnState.starting:
      case VpnState.waitingForPermissions:
      case VpnState.connecting:
      case VpnState.reconnecting:
      case VpnState.connected:
        store.disconnect();
      default:
        break;
    }
  }

  /// Look 3 — the status orb with look 2's halo family behind it (the
  /// collapse / error ring and the landing spark stay).
  Widget _lookThreeOrb(BuildContext context, double s, MotionStyle style) {
    final side = AethGeometry.look3OrbSizeConnected * s;
    final halo = side * 1.25;
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        IgnorePointer(
          child: SizedBox.square(
            dimension: side,
            child: OverflowBox(
              maxWidth: halo,
              maxHeight: halo,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  ConnectHalo(
                    state: store.state,
                    style: style,
                    hideWalkStates: true,
                    hideConnectedAura: true,
                    size: halo,
                  ),
                  // S3.10 item 17 — the landing sparks are born UNDER the
                  // orb (birth 0.62 of the band ≈ ¾ of the orb's radius:
                  // hidden by the orb drawn on top) and stream out past
                  // its rim, well beyond the band.
                  GitHubSparkBurst(
                    key: const ValueKey('look3-spark'),
                    state: store.state,
                    style: style,
                    size: halo,
                    birth: 0.62,
                    reachMin: 1.25,
                    reachMax: 2.9,
                  ),
                ],
              ),
            ),
          ),
        ),
        ConnectShake(
          state: store.state,
          style: style,
          // Owner 2026-12-21: no session duration inside the orb.
          child: Look3StatusOrb(state: store.state, style: style),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final strings = AppStrings.of(context);
        final size = MediaQuery.sizeOf(context);
        final s = size.width / AethGeometry.refWidth;
        final style = store.effectiveMotionStyle(context);
        final connected = store.isConnected;
        final isLookOne = store.homeLook == HomeLook.one;
        // 2026-12-21 — «نمای ۳ (سایفون)»: look 2's map, top bar and pill,
        // with the owner's re-cut parts (look_three.dart).
        final isLookThree = store.homeLook == HomeLook.psiphon;
        // The scanning walk: starting → connecting (→ reconnecting).
        final showScan =
            !connected &&
            (store.state == VpnState.starting ||
                store.state == VpnState.connecting ||
                store.state == VpnState.reconnecting);
        // v6 (owner round 23: «انیمیشن دکمه اتصال وسط صفحه در نمای 1 حین
        // تلاش برای اتصال رو چرا حذف کردی؟ برشگردون به حالت قبل») — the
        // SPARK LOADER's walk flag is BACK: every state in which the
        // engine walks toward a session marches look 1's logo in quarter
        // turns ([SparkLoaderSpin]); round 24 — look 2's connecting story
        // rides the button's OWN layers ([ConnectButtonGlow]'s walk
        // breath), and the round-23 ripple family behind it is RETIRED.
        final walking = !connected &&
            (store.state == VpnState.starting ||
                store.state == VpnState.waitingForPermissions ||
                store.state == VpnState.connecting ||
                store.state == VpnState.reconnecting);

        final locationHeader = LocationHeader(
          connected: connected,
          // The motion personality — the circles-selector arrival pop on
          // the flag wheel rides its tempos and dies under its kill-switch.
          style: style,
          // v4.21 — the band rule follows the committed mode
          // (single-knob selection after the v4.20 revert).
          protocolIsTorOrPsiphon:
              store.effectiveProtocol.isTor ||
              store.effectiveProtocol.isPsiphon,
          // v4.21 — the wheel is a real, scrollable SELECTOR for the
          // whole psiphon + tor families while DISCONNECTED, and locks on
          // the connected location once connected (owner device-test
          // round 3). v5: non-family protocols keep the band VISIBLE but
          // GREYSCALE + locked while disconnected (round 19).
          selectable: store.wheelSelectable,
          allowedCodes: store.wheelAllowedCodes,
          autoEntry: store.wheelAutoEntry,
          anchorCode: store.wheelAnchorCode,
          pingMs: store.pingMs,
          // UI polish 12-11 — one automatic sample per session, then
          // tap-to-refresh only (see ConnectionStore.pingReadout).
          pingLoading: store.pingReadout == PingReadout.warming ||
              store.pingReadout == PingReadout.measuring,
          onPingTap: store.canRefreshPing ? store.refreshPing : null,
          exitCountryCode: store.exitCountryCode,
          onCountrySelected: store.selectLocation,
        );

        // v1.0.2 — the home tree reads the style through the scope too
        // (the theme tile's swap, the shared value-text fallbacks).
        return MotionScope(
          style: style,
          child: Scaffold(
            backgroundColor: AethColors.bgScreen,
            // v4.25 — `StackFit.expand` for uniformity with every other page
            // (the pattern-placement fix; home already fills via the Column
            // `Expanded`, but the body now pins itself explicitly).
            // v4.45 — the protocol BOTTOM SHEET host: the whole home is
            // the sheet's [mainContent] (it scales/slides/rounds while
            // the sheet opens — the flutterfx recipe); closed, it renders
            // untouched.
            body: ProtocolSheetHost(
              controller: _protocolSheet,
              store: store,
              mainContent: Stack(
              fit: StackFit.expand,
              children: [
                // v5.3 (the owner's decree: «انیمیشن حاله سبز در حالت اتصال
                // رو کلا حذف کن و فقط پترن ها باشن») — the connected SMOKE
                // FIELD and the pattern DRIFT are both RETIRED: the tunnel's
                // green state shows ONLY the static pattern artwork (the
                // green canvases), never a second of ambient motion. The
                // drift survives solely on the ENGINE WALK (the scan feel
                // while connecting) — see [ConnectionStore.patternsAlive].
                // Edge patterns (red ↔ green, animated crossfade). The
                // appearance switch can turn them off. v5: the look-2 curved
                // sheet COVERS them below its crown exactly like the
                // mockups (the sheet is painted above in z-order).
                // Owner round 25: «نمای 2 — پترن‌های چپ و راست پس‌زمینه را
                // کامل حذف کن». The side patterns now belong to LOOK 1 only;
                // look 2 shows the map alone.
                if (isLookOne)
                  Positioned.fill(
                    child: PatternSides(
                      connected: connected,
                      style: style,
                      active: store.patternsAlive,
                      // v6 (owner round 23: «در نمای 1 صفحه اصلی جایگاه
                      // پترن های چپ و راست باید متفاوت از نمای 2 باشه …
                      // پترن سمت چپ یک سوم پایین تر از وسط صفحه و پترن
                      // سمت راست باید یک سوم بالاتر از وسط صفحه») — the
                      // home's LOOK 1 carries its own placement: each
                      // art's ink centre a third of the screen away from
                      // the middle (left BELOW, right ABOVE), both states.
                      lookOne: isLookOne,
                    ),
                  ),
                // Look 2 — the minimalist live-location map in the upper
                // half of the background (BELOW the home column in
                // z-order: it can never cover the button or the sheet).
                if (!isLookOne)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: HomeMapLayer(
                      controller: _mapController,
                      // Look 3: the map fills the whole background.
                      height: isLookThree ? size.height : size.height * 0.56,
                      showCity: !isLookOne,
                      // Look 3 (owner): the city sits ABOVE the marker.
                      cityAbove: isLookThree,
                      // Look 3 (owner 2026-12-22): cover the whole screen
                      // in every state, connecting included.
                      fillHeight: isLookThree,
                      // S3.11 item 9 — proxy mode only (the address chip is
                      // on screen): the city tag rises clear of the orb,
                      // which itself rose to make room for the chip.
                      cityLift: isLookThree && store.visibleProxyAddress != null
                          ? look3ProxyCityLift * size.width / AethGeometry.refWidth
                          : 0,
                    ),
                  ),
                SafeArea(
                  // v5 — look 2's curved sheet bleeds to the PHYSICAL bottom
                  // edge (the mockups run it past the home indicator); only
                  // look 1 keeps the bottom inset inside the SafeArea.
                  bottom: isLookOne,
                  child: Column(
                    children: [
                      // v4.12: extra top gap so the app never crowds the
                      // status-bar / notch area.
                      SizedBox(height: AethGeometry.topSafeExtraGap * s),
                      HomeTopBar(
                        onSettings: () => _openSettings(context),
                        store: store,
                      ),
                      if (isLookOne) ...[
                        SizedBox(height: AethGeometry.gapTopbarToLocation * s),
                        locationHeader,
                        // Hero band: the logo centers in the flex region.
                        Expanded(
                          child: Center(
                            child: heroStack(
                              context, s, style, connected, walking),
                          ),
                        ),
                        // v5.3 (the owner's decrees) — the session TABLE
                        // (duration / latency / session data — the old
                        // [HomeWidgetDeck]) is REMOVED from the app
                        // entirely («جدولی که مدت اتصال، تاخیر و داده جلسه
                        // رو نمایش میده باید کلا از اپ حذف بشه»). The
                        // bottom DOWN/UP cards stay look-1's own surface,
                        // now recording KILOBYTES exactly like «نمای 2»'s
                        // readouts («کارت های نمایش دانلود و آپلود باید
                        // مثل کارت های نمای 2 حتی تغیرات مصرف کیلوبایتی رو
                        // هم باید ثبت کنن») — the same formatter, the same
                        // HyperText decode, the same KB ticks.
                        SpeedTestButton(
                          visible: connected,
                          connected: connected,
                          style: style,
                          onTap: () => _openSpeedTest(context),
                        ),
                        // v6 — the owner's «باید کمی فاصله داشته باشن»:
                        // the 1px kiss is gone; the speed button and the
                        // (now 38px-tall, three-layer) pill breathe apart.
                        SizedBox(height: AethGeometry.gapSpeedToPill * s),
                        // v6 — LOOK 1's own three-layer chip («Group 119»,
                        // 140×38): the layered composition + the
                        // «غیرفعال» label. Look 2 keeps the 126×30 gradient
                        // chip above the hero.
                        StatusPill(
                          state: store.state,
                          style: style,
                          layered: true,
                          onTap: _detailsTap,
                        ),
                        failureCaption(context, s),
                        // r33 (owner) — proxy mode: the local address
                        // (127.0.0.1:port) under the status pill, tap to
                        // copy.
                        ProxyAddressChip(
                          address: store.visibleProxyAddress,
                          style: style,
                        ),
                        SizedBox(height: AethGeometry.gapPillToPanel * s),
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: AethGeometry.pageHPadding * s,
                          ),
                          child: BottomPanel(
                            connected: connected,
                            style: style,
                            // v1.0.2 — the panel carries the REAL state now:
                            // the FAB's three-slot ride + the protocol label
                            // swap.
                            state: store.state,
                            selectedProtocol: store.smartDisplayProtocol,
                            protocolLabel: protocolLabel(strings, showScan),
                            downBytes: store.downBytes,
                            upBytes: store.upBytes,
                            showConnectButton: true,
                            onProtocolCardTap: _onProtocolCardTap,
                            protocolCycleMode: _protocolCycleMode,
                            onConnect: _toggleConnection,
                            onDisconnect: _toggleConnection,
                          ),
                        ),
                        SizedBox(height: AethGeometry.gapPanelToBottom * s),
                      ] else if (isLookThree) ...[
                        // Owner 2026-12-21: no status pill in look 3 — its
                        // icons live in the bottom row's status disc.
                        SizedBox(height: AethGeometry.gapTopbarToPill * s),
                        failureCaption(context, s),
                        // S3.11 item 7 — the orb and the proxy address
                        // share the flex band: the orb centres in it and the
                        // chip sits EXACTLY halfway between the orb's bottom
                        // and the speed-test button's top (layout-driven,
                        // [Look3OrbBandDelegate]); the orb rises only when
                        // the gap is too small for the chip.
                        Expanded(
                          child: CustomMultiChildLayout(
                            delegate: Look3OrbBandDelegate(
                              speedTopInset: Look3OrbBandDelegate.speedTopInsetFor(s),
                              minGap: 8 * s,
                            ),
                            children: [
                              LayoutId(
                                id: Look3OrbBandDelegate.orbId,
                                child: _lookThreeOrb(context, s, style),
                              ),
                              LayoutId(
                                id: Look3OrbBandDelegate.chipId,
                                child: ProxyAddressChip(
                                  address: store.visibleProxyAddress,
                                  style: style,
                                  padTop: false,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _LookThreeLower(
                          store: store,
                          style: style,
                          s: s,
                          connected: connected,
                          locationHeader: locationHeader,
                          protocolLabel: protocolLabel(strings, showScan),
                          onProtocolTap: _onProtocolCardTap,
                          onSpeedTap: () => _openSpeedTest(context),
                          onStatusTap: _detailsTap,
                          onConnect: _connectFromSlide,
                          onDisconnect: _disconnectFromSlide,
                        ),
                      ] else ...[
                        // v5 «نمای 2» — the pill rides ABOVE the hero.
                        // 2026-12-21 (owner): a little lower, clear of the
                        // exit-city tag under the map marker.
                        SizedBox(
                          height: (AethGeometry.gapTopbarToPill + 26) * s,
                        ),
                        StatusPill(
                          state: store.state,
                          style: style,
                          onTap: _detailsTap,
                        ),
                        failureCaption(context, s),
                        // r33 (owner) — proxy mode: the local address
                        // (127.0.0.1:port) under the status pill, tap to
                        // copy (the owner's later request; round 25 kept
                        // this spot empty).
                        ProxyAddressChip(
                          address: store.visibleProxyAddress,
                          style: style,
                        ),
                        // Owner round 25: NOTHING sits under the status
                        // pill on look 2 (the map caption chip and its
                        // permission action are gone; the map pin stays).
                        // The hero is BOTTOM-anchored: the connect button's
                        // white base stays glued to the sheet's crown. The
                        // band ABSORBS the device-height variance (the air
                        // between the pill and the button grows on taller
                        // screens) so the sheet's crown — and everything
                        // top-anchored inside it — keeps the design position.
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: heroStack(
                              context, s, style, connected, walking),
                          ),
                        ),
                        SizedBox(height: AethGeometry.gapHeroToPanel * s),
                        _LookTwoSheet(
                          store: store,
                          style: style,
                          strings: strings,
                          s: s,
                          connected: connected,
                          locationHeader: locationHeader,
                          protocolLabel: protocolLabel(strings, showScan),
                          onProtocolCardTap: _onProtocolCardTap,
                          protocolCycleMode: _protocolCycleMode,
                          onSpeedTap: () => _openSpeedTest(context),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// The hero band's constant Stack — v1.0.2: ONE state-driven [ConnectHalo]
  /// plays BEHIND the central element of BOTH looks (the v4.15 aurora + the
  /// v4.14 scan rings unified and extended to all EIGHT states: ignition /
  /// held / march / aurora+celebration / seek / collapse / error ring),
  /// wrapped by [ConnectShake] on the failed edge; v8a (owner round 18)
  /// retired the connected AURORA on both looks, and v5.3 retired the
  /// round-18 [ShimmerEdge] lap too.
  ///
  /// v6 (owner round 23) — the WALK and the LANDING are re-cut, one look
  /// each: the halo's own walk vocabulary sleeps on BOTH looks now —
  /// LOOK 1's walk is the RESTORED spark-loader march on the logo itself
  /// («برشگردون به حالت قبل»), and the walk's landing flourish — the
  /// connecting→connected edge — is the GITHUB SPARK burst
  /// ([GitHubSparkBurst]): sparks pour from BEHIND the button in every
  /// direction, once («وقتی اتصال شکل گرفت باید از انیمیشن GitHub Spark
  /// استفاده بشه و از پشت دکمه اتصال وسط صفحه به سرعت اسپارک به جهات
  /// مختلف بریزه»).
  ///
  /// Round 24 — TWO re-cuts land here:
  ///  * LOOK 2's walk story moves ONTO the button's own layers
  ///    ([ConnectButtonGlow]'s walk breath — the owner: «انیمیشن روی دکمه
  ///    اتصال نمای 2 باید روی لایه های خود دکمه اعمال بشه …») and the
  ///    round-23 [ConnectRipple] family that painted circles BEHIND the
  ///    button is RETIRED — nothing is created behind the button anymore;
  ///  * LOOK 1's CONNECTED state owns a quick vertical bob ([HeroBob] —
  ///    the owner: «آیکون اتصال وسط صفحه در نمای1 در حالت متصل یه
  ///    انیمیشن حرکت به بالا و پایین سریع داشته باشه که صفحه در حالت
  ///    متصل زیادی خشک نباشه … برای میزان سریع بودنش هم میتونی از
  ///    انیمیشن چرخش هنگام تلاش برای اتصال همین دکمه الهام بگیری») —
  ///    the spark-march cadence re-aimed at a vertical lift.
  ///
  /// v5.1 (owner round 20) — THE HALOS ARE LAYOUT-NEUTRAL: every layer
  /// bigger than the central element rides an [OverflowBox] pinned to the
  /// element's own box, so the Stack's size is the BUTTON's, in every
  /// state. The old build resized the Stack when the 270px scan ring
  /// mounted — and because look 2 anchors the hero to its BOTTOM, the
  /// centered button RODE UP ~35px the moment the walk started. The
  /// button's box is now constant: tap it and it stays exactly where it
  /// is (owner: «جایگاهش همونجا بمونه و بالا نره").
  Widget heroStack(
    BuildContext context,
    double s,
    MotionStyle style,
    bool connected,
    bool walking,
  ) {
    final isLookOne = store.homeLook == HomeLook.one;
    final elementSize = (isLookOne
            ? AethGeometry.heroSize
            : AethGeometry.connectGroupSize) *
        s;
    final haloSize = elementSize * 1.25;
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        // The state halo family — paints AROUND the element (up to ×1.25
        // of it) without ever resizing the Stack: IgnorePointer keeps it
        // pure decoration, the OverflowBox frees it from the element's
        // tight constraints, Clip.none lets it spill into the band's air.
        // v6: the walk story is per-look (the spark march on the logo for
        // look 1, the ripple family for look 2) and the landing flourish
        // is the GitHub-spark burst on both — the halo keeps the collapse
        // and the error ring.
        IgnorePointer(
          child: SizedBox.square(
            dimension: elementSize,
            child: OverflowBox(
              maxWidth: haloSize,
              maxHeight: haloSize,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  ConnectHalo(
                    state: store.state,
                    style: style,
                    hideWalkStates: true,
                    hideConnectedAura: true,
                    size: haloSize,
                  ),
                  // The landing flourish, both looks — the GitHub-spark
                  // one-shot on the connecting→connected edge.
                  GitHubSparkBurst(
                    state: store.state,
                    style: style,
                    size: haloSize,
                  ),
                  // (Round 24 — LOOK 2's walk story moved ONTO the button's
                  // own layers (ConnectButtonGlow's walk breath): the
                  // round-23 ConnectRipple family that painted circles
                  // BEHIND the button is RETIRED — nothing mounts here.)
                ],
              ),
            ),
          ),
        ),
        ConnectShake(
          state: store.state,
          style: style,
          child: isLookOne
              ? HeroBob(
                  // Round 24 — the connected-state vertical lift (the
                  // spark-march cadence re-aimed at a quick up-down).
                  active: store.state == VpnState.connected,
                  style: style,
                  child: PressSpring(
                    style: style,
                    onTap: _toggleConnection,
                    // v6 — the spark march is BACK for the walk (owner
                    // round 23); the 58° pose + the gradient tint stay the
                    // state APPEARANCE, never looping motion.
                    child: HeroLogo(
                      connected: connected,
                      style: style,
                      sparking: walking,
                    ),
                  ),
                )
              : _CenterConnectButton(
                  store: store,
                  style: style,
                  onTap: _toggleConnection,
                ),
        ),
      ],
    );
  }

  /// The failed state's honest caption under the status pill (v4.20),
  /// shared by both looks — it eats into the flex band in look 2.
  Widget failureCaption(BuildContext context, double s) {
    return AnimatedSize(
      duration: motionDuration(
        store.effectiveMotionStyle(context),
        MotionDurations.quick,
      ),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: store.state == VpnState.failed && store.lastErrorCode != null
          ? Padding(
              padding: EdgeInsets.only(top: 8 * s),
              child: _FailureCaption(
                code: store.lastErrorCode!,
                message: store.lastErrorMessage,
                onTap: () => _openFailureDetails(
                  context,
                  store.lastErrorCode!,
                  store.lastErrorMessage,
                ),
              ),
            )
          : const SizedBox(width: double.infinity),
    );
  }


  /// The panel's protocol label (v4.32/v4.35 rule): the SMART session's
  /// own display — the carrying protocol while resolved, the in-flight
  /// candidate + attempt while the walk runs.
  String protocolLabel(AppStrings strings, bool showScan) {
    return store.smartAttempt != null && showScan
        ? (store.smartAttempt!.measuring
              ? strings.smartMeasuringLabel(
                  strings.protocolName(store.smartAttempt!.candidate),
                )
              : strings.smartAttemptLabel(
                  strings.protocolName(store.smartAttempt!.candidate),
                  store.smartAttempt!.attempt,
                  store.smartAttempt!.total,
                ))
        // Owner decision 2026-12-19: a combined session is labelled by the
        // combined protocol alone (the running session's, never a pick made
        // since); its WARP base is not shown.
        : strings.protocolName(store.smartDisplayProtocol);
  }

  /// v4.20 — the failure details sheet: the engine's own error code + full
  /// message, with a copy button so the owner can hand the exact stage over
  /// (the tunnel failure was previously an anonymous miss: «اپ هنوز هم در
  /// حالت تونل مشکل داره و وصل نمیشه»).
  void _openFailureDetails(
    BuildContext context,
    String code,
    String? message,
  ) {
    final strings = AppStrings.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AethColors.cardDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      // decision 2: the localized vpnConsentLost explanation can make the
      // sheet taller than the default 9/16 cap on a small phone — it
      // scrolls instead of overflowing.
      builder: (sheetContext) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AethColors.textSecondary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              strings.failureDetailsTitle,
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                fontWeight: FontWeight.w600,
                fontSize: 16,
                color: AethColors.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            if (strings.failureDetail(engineFailureKind(code))
                case final detail?) ...[
              Text(
                detail,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w500,
                  fontSize: 14,
                  height: 1.6,
                  color: AethColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              code,
              style: const TextStyle(
                fontFamily: 'IRANYekanX',
                fontWeight: FontWeight.w600,
                fontSize: 14,
                color: AethColors.statusDisconnected,
              ),
            ),
            if (message != null && message.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w400,
                  fontSize: 12,
                  height: 1.6,
                  color: AethColors.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 20),
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(
                  ClipboardData(text: '$code\n${message ?? ''}'),
                );
                Navigator.of(sheetContext).pop();
              },
              icon: Icon(
                Icons.copy_rounded,
                size: 18,
                color: AethColors.accentConnected,
              ),
              label: Text(
                strings.failureDetailsCopy,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w500,
                  fontSize: 14,
                  color: AethColors.accentConnected,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// v4.20 — the failed state's honest caption under the status pill: the
/// engine's own error code («کد خطا: tunnelStartFailed»), tappable for the
/// full details sheet. Rendered ONLY in the failed state; AnimatedSize in
/// [HomeScreen] keeps the layout shift soft.
class _FailureCaption extends StatelessWidget {
  const _FailureCaption({
    required this.code,
    this.message,
    this.onTap,
  });

  final String code;
  final String? message;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      // v5.2 (owner round 21) — the failure caption carries the
      // redesign's own RED gradient sweep («گردینت سبز و قرمز … برای
      // المان های سبز و قرمز رنگ دیگه هم اعمال کن»): a ShaderMask in
      // srcIn mode over the glyphs, with a matching alpha on both stops
      // (the old flat .85 pose preserved).
      child: ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AethColors.redStops[0].withValues(alpha: 0.85),
            AethColors.redStops[1].withValues(alpha: 0.85),
          ],
        ).createShader(bounds),
        child: Text(
          // decision 2: a lost VPN ownership / a denied consent has its own
          // localized words, never the generic «error code: …» caption
          strings.failureHint(engineFailureKind(code)) ??
              '${strings.failureCodeLabel}: $code',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'IRANYekanX',
            fontWeight: FontWeight.w500,
            fontSize: 11 * s,
            height: 1.4,
            color: AethColors.statusDisconnected.withValues(alpha: 0.85),
          ),
        ),
      ),
    );
  }
}

/// Look 2: the hero IS the connect button — v5 (owner round 19): the
/// owner's new CSS composition «Group 45» ([ConnectButtonGlow] — the WHITE
/// 160² r60 base + the 108.17² r41 gradient core + the Off glyph), the
/// v4.33 glow stack retired by the redesign. Owner v4.12: plain tap
/// toggles; v4.19 (#3): the toggle logic lives in
/// [HomeScreen._toggleConnection] (tap-to-cancel during the walk); v1.0.2:
/// the REAL state drives the disconnecting tap lock, the press rides the
/// shared [PressSpring] and the tap burst rides [TapRipple].
class _CenterConnectButton extends StatelessWidget {
  const _CenterConnectButton({
    required this.store,
    required this.style,
    required this.onTap,
  });

  final ConnectionStore store;
  final MotionStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Look 2 — while the session is GENUINELY connected, the live duration
    // replaces the power glyph (only this look mounts this button).
    final start = store.sessionStartedAt;
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return ConnectButtonGlow(
      connected: store.isConnected,
      state: store.state,
      style: style,
      center: store.state == VpnState.connected && start != null
          ? ConnectionTimerFace(
              key: const ValueKey('look2-connection-timer'),
              start: start,
              now: store.sessionClock.now,
              size: AethGeometry.connectCoreSize * s,
              // Round 27 (item 13) — the duration is ALWAYS white, on every
              // accent (a light custom accent's on-accent ink is dark).
              color: const Color(0xFFFFFFFF),
            )
          : null,
      duration: motionDuration(style, MotionDurations.state),
      curve: style.curve,
      onTap: onTap, // tap-to-toggle (owner v4.12) + cancel (v4.19 #3)
    );
  }
}

/// «نمای ۳ (سایفون)» — the lower half: NO curved sheet under it (the
/// owner: «بخش زیر المان های نیمه پایینی تو نمای3 باید حذف بشه»); the
/// stats row, the flag wheel + country row (look 2's own [LocationHeader],
/// its flags fully round under look 3) and the bottom row. The vertical
/// rhythm and the bottom margin are look 2's.
/// S3.11 item 9 — how far (design px, × the width scale) look 3's city tag
/// rises while the proxy address chip is shown.
const double look3ProxyCityLift = 18;

/// S3.11 item 7 — look 3's flex band: the status orb centred in it, the
/// proxy address chip centred (both axes) in the gap between the orb's
/// bottom and the speed-test button's top. The button sits in the stats row
/// right below the band, vertically centred in it, so its top is
/// [speedTopInset] below the band's bottom (negative = above it). Nothing
/// here is a magic offset: every position comes from the measured children
/// and the band's own height.
class Look3OrbBandDelegate extends MultiChildLayoutDelegate {
  Look3OrbBandDelegate({required this.speedTopInset, required this.minGap});

  static const String orbId = 'orb';
  static const String chipId = 'chip';

  /// The speed button's top below the band's bottom: the stats row is
  /// [AethGeometry.look3StatChip] tall and centres the button in it; a
  /// button taller than the row is held to the row's height (its box then
  /// starts at the row's top: inset 0).
  static double speedTopInsetFor(double s) {
    final d = (AethGeometry.look3StatChip - AethGeometry.speedGroupSize) * s / 2;
    return d > 0 ? d : 0;
  }

  final double speedTopInset;

  /// The least air above and below the chip.
  final double minGap;

  @override
  void performLayout(Size size) {
    final chip = hasChild(chipId)
        ? layoutChild(chipId, BoxConstraints(minWidth: size.width, maxWidth: size.width, maxHeight: size.height))
        : Size.zero;
    final speedTop = size.height + speedTopInset;
    // a short window: the orb gives way (a smaller circle, still square)
    // so the chip keeps its air instead of sitting on the orb
    final room = chip.height > 0 ? speedTop - chip.height - 2 * minGap : size.height;
    final side = [size.width, size.height, room].reduce((a, b) => a < b ? a : b);
    final orb = layoutChild(orbId, BoxConstraints.loose(Size.square(side < 0 ? 0 : side)));
    var orbTop = (size.height - orb.height) / 2;
    if (chip.height > 0) {
      // the orb rises (never above the band) when the gap cannot hold the
      // chip with [minGap] of air on each side
      final need = chip.height + 2 * minGap;
      final maxTop = speedTop - need - orb.height;
      if (orbTop > maxTop) orbTop = maxTop < 0 ? 0 : maxTop;
    }
    positionChild(orbId, Offset((size.width - orb.width) / 2, orbTop));
    if (hasChild(chipId)) {
      final orbBottom = orbTop + orb.height;
      final chipTop = orbBottom + (speedTop - orbBottom - chip.height) / 2;
      positionChild(chipId, Offset(0, chipTop));
    }
  }

  @override
  bool shouldRelayout(Look3OrbBandDelegate old) => old.speedTopInset != speedTopInset || old.minGap != minGap;
}

class _LookThreeLower extends StatelessWidget {
  const _LookThreeLower({
    required this.store,
    required this.style,
    required this.s,
    required this.connected,
    required this.locationHeader,
    required this.protocolLabel,
    required this.onProtocolTap,
    required this.onSpeedTap,
    required this.onStatusTap,
    required this.onConnect,
    required this.onDisconnect,
  });

  final VoidCallback? onStatusTap;
  final ConnectionStore store;
  final MotionStyle style;
  final double s;
  final bool connected;
  final Widget locationHeader;
  final String protocolLabel;
  final VoidCallback onProtocolTap;
  final VoidCallback onSpeedTap;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final bottomPad = bottomInset > 29
        ? bottomInset + 8 * s
        : AethGeometry.gapCardToBottom * s;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Look3StatsRow(
          connected: connected,
          style: style,
          downBytes: store.downBytes,
          upBytes: store.upBytes,
          onSpeedTap: onSpeedTap,
        ),
        SizedBox(height: AethGeometry.gapStatsToFlags * s),
        locationHeader,
        SizedBox(height: AethGeometry.gapRowToCard * s),
        Look3BottomRow(
          state: store.state,
          style: style,
          protocol: store.smartDisplayProtocol,
          protocolLabel: protocolLabel,
          onProtocolTap: onProtocolTap,
          onStatusTap: onStatusTap,
          onConnect: onConnect,
          onDisconnect: onDisconnect,
        ),
        SizedBox(height: bottomPad),
      ],
    );
  }
}

/// v5 («نمای 2») — the curved white bottom sheet: the owner's «Rectangle
/// 87» + SVG crown (flat rim, a U-dip to +30 across the centre) with the
/// committed shadow (`0 −16 95 rgba(0,0,0,0.09)`), carrying the stats row,
/// the flag wheel + country row and the protocol card.
///
/// v5.1 (owner round 20) — CROWN-DOWN ANCHORING. The sheet's height is its
/// OWN content (62 crown pad + 74 stats + 27 + 115 band + 27 + 62 card +
/// the 37px design margin = 402 ref px), pinned to the screen's bottom by
/// the column; the hero band above absorbs every device-height delta. The
/// content is laid out TOP-DOWN from the crown, so on the 402×874
/// reference the stats land at y 532, the ring at 633, the row at 703 and
/// the card at 775–837 — design-exact — and the card keeps its FULL 37px
/// margin above the physical bottom on EVERY device (the old build drew
/// `3px + live inset` under the card, which sank it to the glass edge
/// whenever the inset read 0 and pushed it off-screen on inset-heavy
/// devices: owner round 20, «کارت انتخاب پروتکل از صفحه بیرون زده»).
/// A 3-BUTTON nav bar (inset > 29) lifts the card above the bar instead.
class _LookTwoSheet extends StatelessWidget {
  const _LookTwoSheet({
    required this.store,
    required this.style,
    required this.strings,
    required this.s,
    required this.connected,
    required this.locationHeader,
    required this.protocolLabel,
    required this.onProtocolCardTap,
    this.protocolCycleMode = false,
    required this.onSpeedTap,
  });

  final ConnectionStore store;
  final MotionStyle style;
  final AppStrings strings;
  final double s;
  final bool connected;
  final Widget locationHeader;
  final String protocolLabel;
  final VoidCallback onProtocolCardTap;
  final bool protocolCycleMode;
  final VoidCallback onSpeedTap;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    // The design's full 37px margin under the card (the reference's
    // home-indicator zone rides inside it); only a genuinely TALLER nav
    // inset (a 3-button bar, > 29) lifts the card above the bar — a
    // gesture inset (≈34) is exactly what the design's own margin
    // already clears, so the card keeps its design y 837 on every
    // gesture device too.
    final bottomPad = bottomInset > 29
        ? bottomInset + 8 * s
        : AethGeometry.gapCardToBottom * s;
    return CustomPaint(
      // The crown paints UNDER the content — the sheet's own fill must
      // never cover the stats row / flags / card riding on it. v5.3: the
      // inks are passed in (palette-read at build time) so the 420 ms
      // mode tween repaints them — see the painter's shouldRepaint.
      painter: _SheetCrownPainter(
        s,
        AethColors.panelShadowInk,
        AethColors.bgScreen,
      ),
      child: Padding(
        // The sheet's empty crown between its top edge and the stats row
        // (design y 470 → 532).
        padding: EdgeInsets.only(top: AethGeometry.panelTopPad * s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            HomeStatsRow(
              connected: connected,
              style: style,
              downBytes: store.downBytes,
              upBytes: store.upBytes,
              onSpeedTap: onSpeedTap,
            ),
            SizedBox(height: AethGeometry.gapStatsToFlags * s),
            locationHeader,
            SizedBox(height: AethGeometry.gapRowToCard * s),
            Padding(
              // The card spans x 33–369 on the 402-wide frame.
              padding: EdgeInsets.symmetric(
                horizontal: AethGeometry.pageHPadding * s,
              ),
              child: BottomPanel(
                connected: connected,
                style: style,
                selectedProtocol: store.smartDisplayProtocol,
                protocolLabel: protocolLabel,
                downBytes: store.downBytes,
                upBytes: store.upBytes,
                showConnectButton: false,
                onProtocolCardTap: onProtocolCardTap,
                protocolCycleMode: protocolCycleMode,
                onConnect: () {},
                onDisconnect: () {},
              ),
            ),
            // The design's full bottom margin (see the class doc).
            SizedBox(height: bottomPad),
          ],
        ),
      ),
    );
  }
}

/// Paints the sheet's crown: the blurred shadow ABOVE the top edge + the
/// bg-coloured fill whose top line follows the owner's SVG path (flat rim
/// 0–96 · U-dip to +30 across the centre · flat rim 301–402, design px).
///
/// v5.3 — the shadow ink rides the PALETTE now (light rgba(0,0,0,0.09) /
/// night rgba(255,255,255,0.09), the owner's dark CSS «Rectangle 87»), and
/// [shouldRepaint] compares BOTH inks — the old `s`-only test left the
/// crown painted in the PREVIOUS mode's colors through the whole 420 ms
/// theme tween (the painter instance changes, but s does not).
class _SheetCrownPainter extends CustomPainter {
  _SheetCrownPainter(this.s, this.shadowInk, this.fill);

  final double s;
  final Color shadowInk;
  final Color fill;

  Path _crownPath(Size size) {
    final k = s;
    Path path = Path()..moveTo(0, 0);
    path = path
      ..lineTo(AethGeometry.panelDipX1 * k, 0)
      ..cubicTo(
        114.511 * k,
        0,
        132.325 * k,
        6.208 * k,
        AethGeometry.panelDipCx1 * k,
        17.616 * k,
      )
      ..cubicTo(
        156.933 * k,
        25.731 * k,
        169.606 * k,
        AethGeometry.panelDipDepth * k,
        AethGeometry.panelDipX2 * k,
        AethGeometry.panelDipDepth * k,
      )
      ..lineTo(AethGeometry.panelDipX3 * k, AethGeometry.panelDipDepth * k)
      ..cubicTo(
        227.894 * k,
        AethGeometry.panelDipDepth * k,
        240.567 * k,
        25.731 * k,
        AethGeometry.panelDipCx2 * k,
        17.616 * k,
      )
      ..cubicTo(
        265.175 * k,
        6.208 * k,
        282.989 * k,
        0,
        AethGeometry.panelDipX4 * k,
        0,
      )
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _crownPath(size);
    // The committed shadow — the SVG filter: feOffset dy −16, feGaussian
    // σ47.5 — in the palette's own ink (α 0.09 rides inside the color).
    // Painted FIRST so the fill covers its lower half.
    canvas.save();
    canvas.translate(0, AethGeometry.panelShadowDy * s);
    canvas.drawPath(
      path,
      Paint()
        ..color = shadowInk
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          AethGeometry.panelShadowSigma * s,
        ),
    );
    canvas.restore();
    canvas.drawPath(path, Paint()..color = fill);
  }

  @override
  bool shouldRepaint(_SheetCrownPainter oldDelegate) =>
      oldDelegate.s != s ||
      oldDelegate.shadowInk != shadowInk ||
      oldDelegate.fill != fill;
}
