import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart' show CupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_localizations/flutter_localizations.dart';

import 'analytics/traffic_client.dart';
import 'connection/ahre/ahre_build_config.dart';
import 'connection/connection_store.dart';
import 'connection/desktop_window.dart';
import 'connection/platform_engine_adapter.dart';
import 'connection/quick_connect.dart';
import 'connection/shadow/shadow_lifecycle.dart';
import 'core/accent.dart';
import 'datamanager/sdm_alert_watcher.dart';
import 'datamanager/sdm_win_client.dart';
import 'core/app_activity.dart';
import 'core/app_message.dart';
import 'core/app_theme.dart';
import 'core/palette_scope.dart';
import 'core/design_tokens.dart';
import 'core/desktop_frame.dart';
import 'core/fx/theme_reveal.dart';
import 'core/motion.dart';
import 'features/home/home_screen.dart';
import 'features/settings/updates_page.dart';
import 'features/onboarding/login_flow.dart';
import 'features/shared/splash_gate.dart';
import 'l10n/app_strings.dart';
import 'updater/update_controller.dart';

/// The AETHONE app shell. Locale: device locale when supported, else Persian
/// (the design language). The first-run login (v6, «صفحه ورود» — the five
/// frame login that replaced the v4.23 four-page wizard) takes over until
/// [ConnectionStore.onboardingComplete].
///
/// v4.34 — LIGHT MODE (owner round 10): the shell owns a 420 ms tween that
/// lerps [AethPal.night] ↔ [AethPal.light] into the process-wide
/// [AethThemeSync.palette] every frame and rebuilds the whole tree, so every
/// surface — Flutter widgets and CustomPaint canvases alike — cross-fades
/// together («تغیر بین دوحالت باید با انیمیشن و به نرمی اتفاق بیفته»).
/// The master animation kill-switch collapses the tween to a jump.
/// AHRE Device Acceptance «Build B» — a test build can never be mistaken
/// for the stable app: a permanent NOT-A-RELEASE ribbon with its flag set.
/// [AhreBuildConfig.testBuild] is a compile-time false in release mode and
/// in every build without AHRE_TEST_BUILD, so this is the identity there.
Widget _ahreTestBanner(Widget child) {
  if (!AhreBuildConfig.testBuild) return child;
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(
      children: [
        child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            child: Material(
              color: const Color(0xCCB00020),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    AhreBuildConfig.label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFFFFFFF),
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class AethoneApp extends StatefulWidget {
  AethoneApp({super.key, ConnectionStore? store})
      : store = store ?? ConnectionStore();

  final ConnectionStore store;

  static const supportedLocales = [
    Locale('fa'),
    Locale('en'),
    Locale('ru'),
    Locale('zh', 'CN'),
    // v4.42 — tk (Turkmen) is a FIRST-CLASS locale now: the v4.41
    // approach (mapping tk → the English Material locale) silently
    // killed the whole Turkmen table — AppStrings resolves through the
    // MATERIAL locale, so it read 'en' and rendered English no matter
    // what the store held (the owner's report: «زبان ترکمنی اپ کار
    // نمیکنه و به جاش زبان انگلیسی نمایش داده میشه»). tk now rides
    // its own Locale with the three fallback delegates below feeding
    // the framework widgets their English strings.
    Locale('tk'),
  ];

  @override
  State<AethoneApp> createState() => _AethoneAppState();
}

class _AethoneAppState extends State<AethoneApp>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  /// The mode tween: 0.0 = night, 1.0 = light. Driven linearly; the easing
  /// curve is applied when the palette is read (the curve shapes the COLORS,
  /// the controller stays a plain clock — a mid-flight reversal simply
  /// retargets `animateTo` from wherever it is, no snapping).
  late final AnimationController _themeClock;

  /// The mode the clock is currently aimed at (the last one the store
  /// handed us) — a store notification that does not move it is ignored.
  AethThemeMode? _clockTarget;

  /// v4.40 — the AUTO schedule tick (owner round 15: «از ساعت 6 صبح تا 6
  /// عصر حالت بایت لایت مود باشه و از ساعت 6 عصر تا 6 صبح فردا هم نایت
  /// مود»): while the pick is AUTO, one check per 30 s moves the mode at
  /// the 06:00/18:00 boundary through the SAME 420 ms cross-fade a manual
  /// flip takes. A fixed pick keeps the timer idle.
  Timer? _autoThemeTick;
  AethThemePick? _armedForPick;

  static const Duration _themeFade =
      Duration(milliseconds: MotionDurations.themeFade);

  @override
  void initState() {
    super.initState();
    _themeClock = AnimationController(
      vsync: this,
      value: widget.store.themeMode == AethThemeMode.light ? 1 : 0,
      duration: _themeFade,
    );
    // The cold start renders the persisted mode with NO animation (the
    // restore ran before the first frame — the palette is right from the
    // very first paint, never a flash of the default).
    // The persisted accent is already restored (SettingsPersistence runs
    // before runApp), so the very first frame paints the user's accent —
    // no default-blue flash.
    _accentTarget = widget.store.accent;
    _accentFrom = _accentTo = AethThemeSync.accent = _accentTarget!.tones;
    _accentClock = AnimationController(vsync: this, value: 1, duration: _themeFade);
    _rebuildAccentPalettes(1);
    _accentClock.addListener(() {
      _rebuildAccentPalettes(_accentClock.value);
      _applyPalette(_themeClock.value);
    });
    _applyPalette(_themeClock.value);
    _themeClock.addListener(() => _applyPalette(_themeClock.value));
    widget.store.addListener(_onStoreChanged);
    _clockTarget = widget.store.themeMode;
    _armAutoThemeTick();
    // v1.0.1 — the phone surfaces' quick-connect ask (home-screen widget
    // «اتصال» button / QS tile): the launch intent parked it on the
    // activity; pull it now and again on every resume (the singleTop
    // re-launch path while the app sat in the background).
    WidgetsBinding.instance.addObserver(this);
    // r33 — a start already hidden (the --autostart tray launch) begins
    // with the loops parked.
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null) AppActivity.onLifecycle(life);
    // The live activity's poke (singleTop relaunch from the tile/widget)
    // runs the SAME pull — the native test-and-clear lets one pull win.
    _quickConnect = QuickConnectConsumer(
      store: widget.store,
      take: PlatformEngineAdapter.takeQuickConnect,
    );
    PlatformEngineAdapter.onQuickConnect = _onQuickConnectPoke;
    unawaited(_consumeQuickConnect());
    // Issue #16 item 3 — the optional start-up update prompt: Android
    // only, at most once per 24 h (UpdateService.autoCheckDue), one small
    // ETag-cached GET; no background service, no WorkManager.
    // S3.11 item 5 — Windows too: the same once-a-day prompt, and after the
    // installer starts the app quits (window.quit: tunnel + OS proxy down
    // first) so the installer can replace its files.
    if (Platform.isAndroid || Platform.isWindows) unawaited(_maybePromptUpdate());
    if (Platform.isWindows) {
      UpdateController.instance.onInstallerStarted = () async {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        try {
          await const MethodChannel('aethone/engine').invokeMethod<void>('window.quit');
        } on Object catch (e) {
          debugPrint('updater: quit after installer start failed: $e');
        }
      };
    }
    // S3.11 item 1 — Windows: a «Notify» limit really notifies (the
    // engine's alert events were never read). In-app message, plus a
    // notification-area balloon while the window sits in the tray.
    if (SdmWinClient.instance.supported) {
      _sdmAlerts = SdmAlertWatcher(onAlert: _onSdmAlert)..start();
    }
  }

  SdmAlertWatcher? _sdmAlerts;

  void _onSdmAlert(SdmAlert a) {
    final ctx = appNavigatorKey.currentContext;
    final code = (ctx != null && ctx.mounted
            ? Localizations.maybeLocaleOf(ctx)?.languageCode
            : null) ??
        WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    final label = TrafficClient.instance.labelOf(a.app) ?? a.app.split(r'\').last;
    final (title, body) = sdmAlertText(code, a, label);
    if (ctx != null && ctx.mounted) {
      AppMessage.show(ctx, '$title\n$body', key: const ValueKey('sdm-alert'), tone: AppMessageTone.warning);
    }
    unawaited(const MethodChannel('aethone/engine')
        .invokeMethod<bool>('window.notify', {'title': title, 'body': body})
        .catchError((Object _) => false));
  }

  Future<void> _maybePromptUpdate() async {
    // Let the splash and the first screen settle before any network.
    await Future<void>.delayed(const Duration(seconds: 6));
    if (!mounted || !widget.store.onboardingComplete) return;
    final r = await UpdateController.instance.autoCheckOnStart();
    final latest = r?.release?.version?.core;
    if (latest == null || !mounted) return;
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final t = AppStrings.of(ctx);
    final style = widget.store.effectiveMotionStyle(ctx);
    final open = await showAethDialog<bool>(
      context: ctx,
      style: style,
      builder: (dctx) => AlertDialog(
        backgroundColor: AethColors.surfaceFloating,
        title: Text(
          t.updDialogTitle,
          style: TextStyle(fontFamily: 'IRANYekanX', color: AethColors.textPrimary),
        ),
        content: Text(
          t.updDialogBody(latest, r!.installedVersion.core),
          style: TextStyle(fontFamily: 'IRANYekanX', color: AethColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(false),
            child: Text(t.updLater),
          ),
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(true),
            child: Text(t.updView),
          ),
        ],
      ),
    );
    if (open != true || !mounted) return;
    unawaited(
      appNavigatorKey.currentState?.push(
        aethPageRoute<void>(
          style: style,
          builder: (_) => UpdatesSettingsPage(store: widget.store),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _sdmAlerts?.stop();
    if (PlatformEngineAdapter.onQuickConnect == _onQuickConnectPoke) {
      PlatformEngineAdapter.onQuickConnect = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _autoThemeTick?.cancel();
    widget.store.removeListener(_onStoreChanged);
    _themeClock.dispose();
    _accentClock.dispose();
    super.dispose();
  }

  /// v1.0.1 — the widget/tile connect delegation. The flag is CONSUMED
  /// unconditionally (a wizard-owned first run must not leave an armed
  /// surprise for the next resume); the connect itself runs the store's
  /// normal single-flight path — exactly the in-app button's flow — and
  /// only from disconnected/failed (never a second walk). The single
  /// consumer of the cold start, every resume and the live poke.
  late final QuickConnectConsumer _quickConnect;

  Future<void> _consumeQuickConnect() => _quickConnect.consume();

  void _onQuickConnectPoke() => unawaited(_consumeQuickConnect());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // r33 — the desktop foreground truth (decorative loops + the steady-
    // state trace cadence follow it; a no-op on Android).
    AppActivity.onLifecycle(state);
    // docs/shadow-mode.md §17.9 — write what Shadow/IAPE learned before
    // the OS may kill the process (it used to wait up to 5 min / 3 s).
    if (ShadowLifecycle.isExitEdge(state)) {
      unawaited(ShadowLifecycle.flushAll());
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_consumeQuickConnect());
      if (widget.store.themePick == AethThemePick.auto) {
        widget.store.applyAutoThemeSchedule(DateTime.now());
      }
    }
  }

  /// (Re-)arms the per-minute AUTO check. Armed ONLY on a pick CHANGE —
  /// the store notifies every stats tick (5 s) and a re-arm-per-notify
  /// would reset the 30 s interval forever (the boundary would never
  /// fire).
  void _armAutoThemeTick() {
    final pick = widget.store.themePick;
    if (pick == _armedForPick) return;
    _armedForPick = pick;
    _autoThemeTick?.cancel();
    _autoThemeTick = null;
    if (pick != AethThemePick.auto) return;
    _autoThemeTick = Timer.periodic(const Duration(seconds: 30), (_) {
      // Battery audit — nothing to repaint while the UI is off screen;
      // the resume hook below catches a boundary crossed meanwhile.
      if (!AppActivity.uiOnScreen) return;
      widget.store.applyAutoThemeSchedule(DateTime.now());
    });
    // The boundary may have crossed while nobody watched (a suspended
    // laptop, a fresh restore): resolve RIGHT NOW too.
    widget.store.applyAutoThemeSchedule(DateTime.now());
  }

  void _onStoreChanged() {
    final target = widget.store.themeMode;
    // v4.40 — a pick change re-arms the AUTO schedule timer.
    _armAutoThemeTick();
    _onAccentChanged();
    if (target == _clockTarget) return;
    _clockTarget = target;
    // The master animation kill-switch collapses the cross-fade to a jump
    // (the same decree that freezes every other animated surface).
    if (!widget.store.animationsEnabled) {
      _themeClock
        ..stop()
        ..value = target == AethThemeMode.light ? 1 : 0;
      _applyPalette(_themeClock.value);
      // A value-only move does not tick the listener — apply explicitly.
      setState(() {});
      return;
    }
    // v4.46 — the cross-fade rides the SELECTED STYLE'S OWN tempo (owner
    // report: the theme switch played differently across the motion modes —
    // the fixed 420 ms clock while the reveal wipe and every other
    // animated surface scaled). The master kill-switch gate above already
    // collapsed the OFF case to the instant jump.
    final style = widget.store.effectiveMotionStyle(context);
    _themeClock.duration = motionDuration(style, MotionDurations.themeFade);
    _themeClock.animateTo(
      target == AethThemeMode.light ? 1 : 0,
      curve: Curves.linear,
    );
  }

  // ---- the dynamic accent (blue-identity redesign) ----
  //
  // A second clock cross-fades the ACCENT family exactly like [_themeClock]
  // cross-fades the mode: the tones lerp from the previous accent to the
  // new one, the night/light palettes are rebuilt for the in-between
  // tones, and the mode lerp runs on top. Idle (no fade running) the two
  // built palettes are cached, so a steady frame costs one AethPal.lerp —
  // the same work the shell always did.
  late final AnimationController _accentClock;
  AccentTones _accentFrom = AethThemeSync.accent;
  AccentTones _accentTo = AethThemeSync.accent;
  AethPal _nightPal = AethPal.night;
  AethPal _lightPal = AethPal.light;
  AethAccent? _accentTarget;

  void _rebuildAccentPalettes(double t) {
    final tones = t >= 1
        ? _accentTo
        : AccentTones.lerp(_accentFrom, _accentTo,
            Curves.easeInOut.transform(t));
    _nightPal = AethPal.nightFor(tones);
    _lightPal = AethPal.lightFor(tones);
  }

  void _onAccentChanged() {
    final target = widget.store.accent;
    if (target == _accentTarget) return;
    _accentTarget = target;
    final tones = target.tones;
    AethThemeSync.accent = tones;
    // Start the fade from what is ON SCREEN right now (a mid-fade re-pick
    // continues smoothly instead of jumping).
    _accentFrom = AccentTones(
      primary: AethThemeSync.palette.accent,
      light: AethThemeSync.palette.accentLight,
      deep: AethThemeSync.palette.accentDeep,
      pale: AccentTones.lerp(_accentFrom, _accentTo, _accentClock.value).pale,
    );
    _accentTo = tones;
    if (!widget.store.animationsEnabled) {
      _accentClock.value = 1;
      _rebuildAccentPalettes(1);
      _applyPalette(_themeClock.value);
      setState(() {});
      return;
    }
    final style = widget.store.effectiveMotionStyle(context);
    _accentClock.duration =
        motionDuration(style, MotionDurations.themeFade);
    _accentClock.forward(from: 0);
  }

  void _applyPalette(double t) {
    final before = AethThemeSync.palette;
    final wasLight = AethThemeSync.light;
    AethThemeSync.palette =
        AethPal.lerp(_nightPal, _lightPal, Curves.easeInOut.transform(t));
    // v4.40 — the binary light-ness the protocol-icon variants read: the
    // clock's midpoint is the same moment the colors cross.
    AethThemeSync.light = t > 0.5;
    // Round 25 (item 8): tell every mounted route (AethPaletteRebuildScope).
    if (before.bgScreen != AethThemeSync.palette.bgScreen ||
        before.accent != AethThemeSync.palette.accent ||
        before.cardDark != AethThemeSync.palette.cardDark ||
        wasLight != AethThemeSync.light) {
      AethThemeSync.changes.notify();
    }
  }

  @override
  Widget build(BuildContext context) {
    // v4.22 — the language sub-page writes store.appLocale; the shell
    // listens so a change rebuilds MaterialApp with the new locale (null =
    // follow the system, the default). v4.34 — the theme clock is merged in
    // so every cross-fade frame rebuilds the tree with the fresh palette.
    return AnimatedBuilder(
      animation: Listenable.merge([widget.store, _themeClock, _accentClock]),
      builder: (context, _) {
        return MaterialApp(
          title: 'AETHONE',
          debugShowCheckedModeBanner: false,
          // v4.40 — the root navigator the close-dialog needs (a context
          // that survives every route; see DesktopWindowBridge).
          navigatorKey: appNavigatorKey,
          theme: _theme(),
          locale: _locale(widget.store.appLocale),
          supportedLocales: AethoneApp.supportedLocales,
          // v4.43 — the flutterfx circular-reveal host: the whole navigator
          // sits under a capture boundary so a theme-tile tap can wipe the
          // OLD frame away in a growing circle while the palette lerps
          // underneath. No host on cold start cost — the boundary itself is
          // free; the capture only runs on an actual tap.
          // r31 — the desktop phone frame: any window size the user drags
          // to is letterboxed to the design aspect (no page overflows);
          // inert on Android, on the test hosts and at the default window.
          builder: (context, child) => _ahreTestBanner(DesktopFrame(
            // r32 — the Windows title bar's hover washes follow the
            // animations-off switch (and the platform reduce-motion).
            motionStyleOf: () => widget.store.effectiveMotionStyle(context),
            child: AethPaletteRebuildScope(
              child: ThemeRevealHost(
                styleOf: () => widget.store.effectiveMotionStyle(context),
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          )),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            // v4.42 — the Turkmen seam: each fallback claims ONLY the tk
            // locale and loads the matching English Global* resources,
            // so every framework-owned string keeps rendering while
            // AppStrings resolves the real tk table from the locale.
            _TkMaterialLocalizationsDelegate(),
            _TkWidgetsLocalizationsDelegate(),
            _TkCupertinoLocalizationsDelegate(),
          ],
          home: SplashGate(
            // v6.1 — the splash beat («اسپلش اسکرین») over whichever first
            // screen this cold start owes: the home screen or the login.
            // White under the factory light face, the app's own dark face
            // under a night/auto pick — see SplashGate.
            store: widget.store,
            child: widget.store.onboardingComplete
                ? HomeScreen(store: widget.store)
                : LoginFlow(store: widget.store),
          ),
        );
      },
    );
  }

  /// The user override → a supported Locale (zh carries the CN script);
  /// null keeps the device locale (MaterialApp resolves it against
  /// [AethoneApp.supportedLocales], else Persian — the design language).
  /// v4.42 — 'tk' maps onto ITSELF (the v4.23 English mapping was the
  /// Turkmen bug: AppStrings reads the Material locale, saw 'en', and
  /// rendered English forever). The framework's own widgets (tooltips,
  /// text-selection handles) get their English strings from the
  /// [_tkFallbackDelegates] below — flutter_localizations ships no
  /// Turkmen coverage, so the fallback delegates load the English
  /// Global* resources for exactly the tk locale.
  Locale? _locale(String? code) => switch (code) {
        'fa' => const Locale('fa'),
        'en' => const Locale('en'),
        'ru' => const Locale('ru'),
        'zh' => const Locale('zh', 'CN'),
        'tk' => const Locale('tk'),
        _ => null,
      };

  ThemeData _theme() {
    // The Material scheme mirrors the AETHONE tokens (the lerped palette),
    // so stock Material widgets (progress indicators, text selection,
    // dialogs, focus rings) wear the same accent and surfaces as the
    // custom design system.
    final light = _themeClock.value > 0.5;
    final p = AethThemeSync.palette;
    final scheme = ColorScheme(
      brightness: light ? Brightness.light : Brightness.dark,
      primary: p.accent,
      onPrimary: p.onAccent,
      primaryContainer: p.accentContainer,
      onPrimaryContainer: p.textPrimary,
      secondary: p.accentLight,
      onSecondary: p.onAccent,
      tertiary: p.accentDeep,
      onTertiary: p.onAccent,
      error: AethColors.statusDisconnected,
      onError: const Color(0xFFFFFFFF),
      surface: p.bgScreen,
      onSurface: p.textPrimary,
      onSurfaceVariant: p.textSecondary,
      surfaceContainerLowest: p.sheetDescCard,
      surfaceContainerLow: p.bgScreen,
      surfaceContainer: p.cardDark,
      surfaceContainerHigh: p.topTile,
      surfaceContainerHighest: p.cardIconBg,
      outline: p.accentBorder,
      outlineVariant: p.hairline,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: light ? Brightness.light : Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: AethColors.bgScreen,
      fontFamily: 'IRANYekanX',
      progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: p.accent,
        selectionColor: p.accent.withValues(alpha: 0.3),
        selectionHandleColor: p.accent,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// v4.42 — the Turkmen fallback delegates: flutter_localizations ships no
// 'tk' coverage, and the v4.41 "map tk → the English Material locale"
// workaround silently killed the whole app-owned Turkmen table (AppStrings
// resolves through the MATERIAL locale, so it read 'en'). With tk as a
// real locale, these three delegates claim exactly the tk locale and load
// the matching ENGLISH Global* resources for the framework widgets — the
// standard recipe for locales the ecosystem does not cover yet.
// ---------------------------------------------------------------------------

class _TkMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _TkMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'tk';

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      GlobalMaterialLocalizations.delegate.load(const Locale('en'));

  @override
  bool shouldReload(_TkMaterialLocalizationsDelegate old) => false;
}

class _TkWidgetsLocalizationsDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const _TkWidgetsLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'tk';

  @override
  Future<WidgetsLocalizations> load(Locale locale) =>
      GlobalWidgetsLocalizations.delegate.load(const Locale('en'));

  @override
  bool shouldReload(_TkWidgetsLocalizationsDelegate old) => false;
}

class _TkCupertinoLocalizationsDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _TkCupertinoLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'tk';

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      GlobalCupertinoLocalizations.delegate.load(const Locale('en'));

  @override
  bool shouldReload(_TkCupertinoLocalizationsDelegate old) => false;
}
