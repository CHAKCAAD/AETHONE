/// v6 — THE LOGIN STEP BODIES («صفحه ورود», the owner's five committed
/// frames ورود1..ورود5, 402×874 @3× — every value measured on them):
///
///  * the WELCOME and DONE steps carry the frames' centred title (19/w500
///    #141C16 at y 574) over the justified description block (256 wide,
///    15/w300, 20 line-height, at y 635);
///
///  * the LANGUAGE step is the five flag circles — us/tm/ir on the top
///    row (centres 120/201/282), ru/cn below (159/244) — and the ROUTING
///    step the four (tm/ir at 161/242, ru/cn at 157/242). The owner's
///    selection rule rides every option: «گزینه هایی که انتخاب میشن رنگی
///    هستن اما گزینه هایی که حالت انتخاب ندارند سیاه و سفید هستند» —
///    SELECTED renders the full-color flag face, UNSELECTED the baked
///    grayscale one (the frames' own soft grays);
///
///  * the LOOK step («ضاهر برنامه») is the two home previews: the look-2
///    GLOW composition (the frame's «Group 45» at the 0.75 scale — 120/99
///    r43/32 green rings + the 81 r27 gradient core with the white Off
///    glyph) at x 120, and the look-1 HERO logo artwork (3.svg, ink
///    91×101) at x 272 — gray when unselected, the standing green
///    gradient when picked;
///
///  * every block enters with the app's own cascade (the recipe's rise/
///    curve/zoom, the onboarding flavor's boosted rise), replayed on each
///    step change — «جابه جایی بین مراحل باید انیمیشن ایجاد کنه».
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../settings/preview_picker.dart';

// ---------------------------------------------------------------------------
// The staggered entrance every step body shares.
// ---------------------------------------------------------------------------

/// One block of a step body's cascade: rises, fades and (per the ambient
/// style's recipe) zooms in on its own slice of a one-shot timeline —
/// [motionCascade]'s choreography re-cut for a step change (no route
/// involved), with the onboarding flavor's boosted rise.
class _StepBlock extends StatefulWidget {
  const _StepBlock({required this.index, required this.child});

  /// The cascade slot (0 = the title, then each content row).
  final int index;
  final Widget child;

  @override
  State<_StepBlock> createState() => _StepBlockState();
}

class _StepBlockState extends State<_StepBlock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: MotionDurations.onboardingStep),
  );
  bool _armed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_armed) return;
    _armed = true;
    final style = MotionScope.of(context);
    _c.duration = motionDuration(style, MotionDurations.onboardingStep);
    if (style == MotionStyle.off) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = MotionScope.of(context);
    if (style == MotionStyle.off || _c.isCompleted) return widget.child;
    final r = style.recipe;
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final start = (widget.index * 0.11).clamp(0.0, 0.45);
        final end = math.min(1.0, start + 0.55);
        final t =
            r.blockCurve.transform(Interval(start, end).transform(_c.value));
        if (t >= 0.999) return child!;
        Widget node = child!;
        // EntranceFlavor.onboarding's rise boost (recipe rise ×1.3 + 6).
        if (r.blockRise > 0) {
          node = Transform.translate(
            offset: Offset(0, (1 - t) * (r.blockRise * 1.3 + 6) * s),
            child: node,
          );
        }
        if (r.blockScaleFrom < 1) {
          node = Transform.scale(
            scale: r.blockScaleFrom + (1 - r.blockScaleFrom) * t,
            child: node,
          );
        }
        return Opacity(opacity: t, child: node);
      },
      child: widget.child,
    );
  }
}

/// The shared title block — 19/w500 [AethColors.loginInk], centred at the
/// frames' y 574, following the app locale's own bidi direction.
class _LoginTitle extends StatelessWidget {
  const _LoginTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Text(
      text,
      textAlign: TextAlign.center,
      textDirection: appContentDirection(context),
      style: TextStyle(
        fontFamily: 'IRANYekanX',
        fontWeight: FontWeight.w500,
        fontSize: AethGeometry.loginTitleSize * s,
        color: AethColors.loginInk,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The welcome / done steps — the title over the justified description.
// ---------------------------------------------------------------------------

class LoginDescriptionBody extends StatelessWidget {
  const LoginDescriptionBody({
    super.key,
    required this.title,
    required this.description,
  });

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: AethGeometry.loginTitleTop * s,
          left: 0,
          right: 0,
          child: _StepBlock(index: 0, child: Center(child: _LoginTitle(title))),
        ),
        Positioned(
          top: AethGeometry.loginDescTop * s,
          left: 0,
          right: 0,
          child: _StepBlock(
            index: 1,
            child: Center(
              child: SizedBox(
                width: AethGeometry.loginDescW * s,
                child: Text(
                  description,
                  textAlign: TextAlign.justify,
                  textDirection: appContentDirection(context),
                  style: TextStyle(
                    fontFamily: 'IRANYekanX',
                    fontWeight: FontWeight.w300,
                    fontSize: AethGeometry.loginDescSize * s,
                    height: AethGeometry.loginDescLineH,
                    color: AethColors.loginDescInk,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// The flag circles — the owner's colored/gray selection rule.
// ---------------------------------------------------------------------------

/// One 48 px flag circle: the full-color face when selected, the baked
/// grayscale face when not (a soft crossfade + a one-shot scale bump on
/// the pick — «به حالت انتخاب گزینه ها دقت کن»).
class LoginFlagButton extends StatefulWidget {
  const LoginFlagButton({
    super.key,
    required this.keyId,
    required this.code,
    required this.selected,
    required this.onTap,
  });

  final String keyId;

  /// The flag ASSET code (e.g. `us` — the language it stands for is the
  /// caller's business, the key carries it).
  final String code;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<LoginFlagButton> createState() => _LoginFlagButtonState();
}

class _LoginFlagButtonState extends State<LoginFlagButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: MotionDurations.onboardingPulse),
  );
  MotionStyle? _style;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _style ??= MotionScope.of(context);
  }

  @override
  void didUpdateWidget(LoginFlagButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      final style = _style ?? MotionStyle.standard;
      _pulse.duration = motionDuration(style, MotionDurations.onboardingPulse);
      if (style != MotionStyle.off) _pulse.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = _style ?? MotionScope.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final size = AethGeometry.loginFlagSize * s;
    final fade = motionDuration(style, MotionDurations.quick);
    final curve = style == MotionStyle.off ? Curves.linear : Curves.easeOutCubic;
    return Semantics(
      label: widget.keyId,
      button: true,
      selected: widget.selected,
      child: GestureDetector(
        key: ValueKey(widget.keyId),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          AethHaptics.tap();
          widget.onTap();
        },
        child: SizedBox(
          width: size,
          height: size,
          child: AnimatedBuilder(
            animation: _pulse,
            builder: (context, child) {
              final bump = 0.07 * math.sin(math.pi * _pulse.value);
              return bump == 0
                  ? child!
                  : Transform.scale(scale: 1 + bump, child: child!);
            },
            child: ClipOval(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // The B&W face (the frames' unselected state).
                  AnimatedOpacity(
                    duration: fade,
                    curve: curve,
                    opacity: widget.selected ? 0 : 1,
                    child: Image.asset(
                      AppAssets.loginFlagGray(widget.code),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                  ),
                  // The colored face — selected = رنگی.
                  AnimatedOpacity(
                    duration: fade,
                    curve: curve,
                    opacity: widget.selected ? 1 : 0,
                    child: Image.asset(
                      AppAssets.flag(widget.code),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                  ),
                  // Round 27 — a hairline rim keeps the circle's edge on a
                  // white card (a white flag band — Russia's — otherwise
                  // dissolved into the card and read as a half disc).
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: AethColors.hairline),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The app-owned language code MaterialApp is rendering right now ('fa',
/// 'en', 'ru', 'zh', 'tk') — the same resolution [AppStrings.of] uses: no
/// locale reads as Persian, an unknown one as English.
String appliedLocaleCode(BuildContext context) {
  final code = Localizations.maybeLocaleOf(context)?.languageCode;
  if (code == null) return 'fa';
  return ConnectionStore.supportedLocaleCodes.contains(code) ? code : 'en';
}

/// The language step's five circles — us/tm/ir (row 1, pitch 81), ru/cn
/// (row 2, pitch 85), bound LIVE to [ConnectionStore.appLocale] (the
/// factory default is 'fa'; null = the applied system locale).
class LoginLanguageBody extends StatelessWidget {
  const LoginLanguageBody({super.key, required this.store, required this.title});

  final ConnectionStore store;
  final String title;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    // r33 (owner) — the circle shown picked is ALWAYS the language the
    // app is actually rendering: the store's pick, else (null = follow
    // the system) the locale MaterialApp resolved. The old `?? 'fa'`
    // fallback highlighted Iran while an English UI was applied, and the
    // user had to tap Iran again to get Persian.
    final current = store.appLocale ?? appliedLocaleCode(context);
    LoginFlagButton flag(String code, String locale) => LoginFlagButton(
          keyId: 'login-lang-$locale',
          code: code,
          selected: current == locale,
          onTap: () => store.setAppLocale(locale),
        );
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: AethGeometry.loginTitleTop * s,
          left: 0,
          right: 0,
          child: _StepBlock(index: 0, child: Center(child: _LoginTitle(title))),
        ),
        Positioned(
          top: AethGeometry.loginLangRow1Top * s,
          left: 0,
          right: 0,
          child: _StepBlock(
            index: 1,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  flag('us', 'en'),
                  SizedBox(
                    width:
                        (AethGeometry.loginLangRow1Pitch -
                            AethGeometry.loginFlagSize) *
                        s,
                  ),
                  flag('tm', 'tk'),
                  SizedBox(
                    width:
                        (AethGeometry.loginLangRow1Pitch -
                            AethGeometry.loginFlagSize) *
                        s,
                  ),
                  flag('ir', 'fa'),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          top: AethGeometry.loginLangRow2Top * s,
          left: 0,
          right: 0,
          child: _StepBlock(
            index: 2,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  flag('ru', 'ru'),
                  SizedBox(
                    width:
                        (AethGeometry.loginLangRow2Pitch -
                            AethGeometry.loginFlagSize) *
                        s,
                  ),
                  flag('cn', 'zh'),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The routing step's four circles — tm/ir (row 1), ru/cn (row 2) —
/// bound LIVE to [ConnectionStore.routingRegion] (the store's own
/// default is 'ir').
class LoginRoutingBody extends StatelessWidget {
  const LoginRoutingBody({super.key, required this.store, required this.title});

  final ConnectionStore store;
  final String title;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    // Round 27 — the circle shows the store's REAL value (no display-only
    // fallback): the fresh-install default 'ir' now lives in the store
    // and survives restore, so what is ringed is what gets applied.
    final current = store.routingRegion;
    LoginFlagButton flag(String code) => LoginFlagButton(
          keyId: 'login-route-$code',
          code: code,
          selected: current == code,
          onTap: () => store.setRoutingRegion(code),
        );
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: AethGeometry.loginTitleTop * s,
          left: 0,
          right: 0,
          child: _StepBlock(index: 0, child: Center(child: _LoginTitle(title))),
        ),
        Positioned(
          top: AethGeometry.loginLangRow1Top * s,
          left: 0,
          right: 0,
          child: _StepBlock(
            index: 1,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  flag('tm'),
                  SizedBox(
                    width:
                        (AethGeometry.loginLangRow1Pitch -
                            AethGeometry.loginFlagSize) *
                        s,
                  ),
                  flag('ir'),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          top: AethGeometry.loginLangRow2Top * s,
          left: 0,
          right: 0,
          child: _StepBlock(
            index: 2,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  flag('ru'),
                  SizedBox(
                    width:
                        (AethGeometry.loginLangRow2Pitch -
                            AethGeometry.loginFlagSize) *
                        s,
                  ),
                  flag('cn'),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// The look step — the home-look picker.
// ---------------------------------------------------------------------------

/// The look step («ضاهر برنامه»). 2026-12-22 (owner) — the step offers
/// the SAME home-look picker as Settings → Appearance & language (all
/// three looks, look 3 «سایفون» included: the old two-preview row did not
/// have it), bound LIVE to [ConnectionStore.homeLook]. The picker sits in
/// the band between the title (y 574) and the nav pills (y 795).
class LoginLookBody extends StatelessWidget {
  const LoginLookBody({super.key, required this.store, required this.title});

  final ConnectionStore store;
  final String title;

  /// The picker's band on the 402×874 frame.
  static const double _pickerTop = 612;
  static const double _pickerH = 170;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final strings = AppStrings.of(context);
    // The picker's own art box is 902 × 542 units (see preview_picker).
    final pickerW = math.min(
      (AethGeometry.refWidth - 2 * AethGeometry.pageHPadding),
      _pickerH * 902 / 542,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: AethGeometry.loginTitleTop * s,
          left: 0,
          right: 0,
          child: _StepBlock(index: 0, child: Center(child: _LoginTitle(title))),
        ),
        Positioned(
          top: _pickerTop * s,
          left: 0,
          right: 0,
          height: _pickerH * s,
          child: _StepBlock(
            index: 1,
            child: Center(
              child: SizedBox(
                width: pickerW * s,
                child: ListenableBuilder(
                  listenable: store,
                  builder: (context, _) => SettingPreviewPicker<HomeLook>(
                    keyId: 'login-look',
                    options: [
                      for (final l in HomeLook.values)
                        PreviewOption(
                          value: l,
                          label: switch (l) {
                            HomeLook.one => strings.lookOne,
                            HomeLook.two => strings.lookTwo,
                            HomeLook.psiphon => strings.lookThree,
                          },
                          preview: (u) => HomeLookStylePreview(look: l, u: u),
                        ),
                    ],
                    selected: store.homeLook,
                    onSelect: store.setHomeLook,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
