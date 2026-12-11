/// Motion tokens — the ONE source every animation in the app reads.
///
/// ROUND 26 — the four personalities were rewritten as clearly different
/// motion characters (curves, tempos and transition TYPES, not speeds):
///
///  استاندارد STANDARD — Material 3 «emphasized»: shared-axis Y routes
///                     (4 % rise, emphasized-decelerate arrival, 400/300
///                     ms), emphasized state changes, a measured cascade.
///  نرم       SMOOTH   — long decelerating fades and slides: 640 ms
///                     routes, an 8 % glide, 36 px block rises on a very
///                     long tail; no zoom, no overshoot.
///  پویا      DYNAMIC  — springs: real damped-spring curves ([SpringCurve],
///                     ~12 % overshoot) with scale — blocks pop out of
///                     86 %, routes spring out of 88 %, deep bouncy
///                     presses.
///  حداقلی    MINIMAL  — short fades only: no rise, no zoom, no slide; the
///                     settings container transform becomes a cross-fade.
///  خاموش     OFF      — the master kill-switch: everything lands
///                     instantly (colour/text status feedback is KEPT).
///
/// The page routes ([aethPageRoute]), the settings container transform
/// (container_transform.dart), the block cascades ([motionCascade]), the
/// small controls ([MotionScope]) and the home fx all read their tempo and
/// curve from [MotionRecipe].
///
/// Hard rules (prompt §11.7 + report §10) stay:
///  * animation REFLECTS state, never fakes it;
///  * real operations are never delayed by animations;
///  * no external animation packages — Flutter built-ins only.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design_tokens.dart';

/// The five user-selectable animation styles (prompt §11.8).
enum MotionStyle {
  /// SILK — ×1.0, easeInOutCubic, the owner-approved baseline.
  standard,

  /// TIDE — ×1.5, easeOutQuint: softer, slower, wider; a zoom-dissolve
  /// page personality and a deep pattern drift.
  smooth,

  /// SPRING — ×0.8, easeOutBack: bolder; everything pops with a slight
  /// overshoot.
  dynamic,

  /// BLINK — ×0.4, easeOut: minimal; pure quick fades, no travel.
  minimal,

  /// No non-essential animation; changes apply instantly. Color/text
  /// status feedback is KEPT (accessibility requirement).
  off,
}

/// The per-style choreography (v4.25). One immutable recipe per style —
/// every animated surface in the app reads ITS OWN fields from here, so
/// a style is a personality, not a speed knob.
final class MotionRecipe {
  const MotionRecipe({
    required this.stateCurve,
    required this.blockRise,
    required this.blockScaleFrom,
    required this.blockCurve,
    required this.staggerStep,
    required this.staggerSpan,
    required this.pageSlide,
    required this.pageScaleFrom,
    required this.pageFadeCurve,
    required this.pageMoveCurve,
    required this.swayPeriodMs,
    required this.swayAmpRef,
    required this.swayBreathFloor,
    required this.controlMs,
    required this.controlCurve,
    required this.heroBreathMs,
    required this.heroBreathAmp,
    required this.rippleMs,
    this.connectMarchMs = 1200,
    this.connectSeekMs = 2200,
    this.connectHoldMs = 2200,
    this.celebrationMs = 950,
    this.shakeAmpRef = 8,
    this.pressScale = 0.96,
    this.pressStiffness = 350,
    this.pressDamping = 26,
    this.sectionResizeMs = 260,
    this.dialMs = 260,
    this.dialCurve = Curves.easeOutCubic,
    // ---- v8a (owner round 18) — the four animation decrees' tokens
    // (ADDITIVE, same rule as the v1.0.2 block above). ----
    this.shimmerMs = 3200,
    this.hyperTextMs = 480,
    this.circleSelectMs = 380,
    this.circleSelectGrow = 0.10,
    this.circleSelectPush = 8,
    // ---- Round 26 — the route + container-transform tokens. ----
    this.pageMs = 400,
    this.pageReverseMs = 300,
    this.containerMs = 450,
    this.containerReverseMs = 350,
    this.containerCurve = Curves.easeInOutCubicEmphasized,
    this.containerMorph = true,
  });

  /// State transitions (logo rotation, colour changes, button rise).
  final Curve stateCurve;

  /// The block-cascade entrance: how many ref px a block rises while it
  /// fades in (0 = no travel — the BLINK personality).
  final double blockRise;

  /// The cascade's starting scale (1 = no zoom — SILK/BLINK; <1 = the
  /// block materializes out of a zoom — TIDE 0.965 / SPRING 0.90).
  final double blockScaleFrom;

  /// The cascade curve (SPRING overshoots on purpose).
  final Curve blockCurve;

  /// Route-timeline fraction between one block's start and the next's.
  final double staggerStep;

  /// Route-timeline slice each block animates over (bigger = more
  /// overlap between neighbours = a more flowing cascade).
  final double staggerSpan;

  /// The page-route entry slide (Offset fraction; zero = no slide).
  final Offset pageSlide;

  /// The page-route entry zoom (1 = none; TIDE 0.965 / SPRING 0.975).
  final double pageScaleFrom;

  /// The route's fade + move curves (split so SILK keeps its exactly
  /// owner-approved pairing: fade easeOut · move easeOutCubic).
  final Curve pageFadeCurve;
  final Curve pageMoveCurve;

  /// The background-pattern drift: period, amplitude (ref px) and the
  /// luminance-breath floor while the patterns are alive.
  final int swayPeriodMs;
  final double swayAmpRef;
  final double swayBreathFloor;

  /// Small controls (setting pills, toggles, flag strips).
  final int controlMs;
  final Curve controlCurve;

  /// The connected hero's breathing pulse (period + amplitude).
  final int heroBreathMs;
  final double heroBreathAmp;

  /// The aurora halo's ripple cycle.
  final int rippleMs;

  // ---- v1.0.2 motion-overhaul additions (all ADDITIVE — every existing
  // field and value above is untouched, so the v4.25 tests and the owner's
  // approved baselines keep passing verbatim). ----

  /// The CONNECTING state's marching-dash ring period (ms). The dashes
  /// march around the connect core — directional energy, one full loop
  /// per period (ZedSecure's 900ms marching-wave principle, retimed per
  /// personality).
  final int connectMarchMs;

  /// The RECONNECTING state's double-pulse "seek" period (ms): two quick
  /// pulses + a rest — a rhythm that is deliberately DISTINCT from
  /// [connectMarchMs] so the two walking states never share an animation.
  final int connectSeekMs;

  /// The WAITING-FOR-PERMISSIONS state's suspended-breath period (ms): the
  /// ring freezes and its opacity breathes slowly — "held", not marching.
  final int connectHoldMs;

  /// The one-shot celebration when the connecting→connected EDGE lands
  /// (ms; 0 = never celebrate). Fired once on the edge, never in the
  /// steady state.
  final int celebrationMs;

  /// The FAILED state's decaying-shake amplitude (ref px; 0 = no shake).
  /// The offset profile is [1, -0.8, 0.6, -0.3, 0.15, 0] × this amplitude,
  /// ~55ms per step (≈330ms total).
  final double shakeAmpRef;

  /// How far a pressable control squashes under the finger (1 = none).
  final double pressScale;

  /// The press-release spring (Flutter [SpringSimulation] stiffness and
  /// damping units). Bouncier personalities get lower damping so the
  /// return visibly overshoots a hair.
  final double pressStiffness;
  final double pressDamping;

  /// AnimatedSize for conditional sections (settings sub-pages expanding
  /// expert panels etc.) — ms; 0 = instant.
  final int sectionResizeMs;

  /// Gauge/number transitions (speed-test needle, value swaps) — ms.
  final int dialMs;

  /// The curve that shapes [dialMs] transitions.
  final Curve dialCurve;

  // ---- v8a (owner round 18) — the four animation decrees. ----

  /// The CONNECTED shimmer: one full lap of the traveling light along
  /// the connect button's own edge (the flutterfx «button-shimmer»
  /// technique, rebuilt natively). 0 = the style keeps the edge still
  /// (OFF — the static faint edge is status feedback, not motion).
  final int shimmerMs;

  /// The HYPER TEXT decode (the flutterfx «fx_10_hyper_text» technique):
  /// how long a changed text takes to resolve out of its scramble (the
  /// location header's country name + ping readout). 0 = instant (OFF).
  final int hyperTextMs;

  /// The CIRCLE SELECTOR impulse (the flutterfx «circles_selector»
  /// technique): the selected item springs up ([circleSelectGrow] over
  /// its resting size) and pushes its siblings aside ([circleSelectPush]
  /// ref px at falloff distance 1) for [circleSelectMs], then everything
  /// settles back to the pixel-true resting geometry. 0/0/0 = instant,
  /// no travel (OFF).
  final int circleSelectMs;
  final double circleSelectGrow;
  final double circleSelectPush;

  // ---- Round 26 — routes + the settings container transform. ----

  /// The pushed page's enter / exit tempo (ms; 0 = an instant cut).
  final int pageMs;
  final int pageReverseMs;

  /// The settings container transform (a tapped category card grows into
  /// its sub-page): tempo and curve. [containerMorph] = false keeps the
  /// geometry still and only cross-fades (BLINK's "short fades only").
  final int containerMs;
  final int containerReverseMs;
  final Curve containerCurve;
  final bool containerMorph;
}

/// Round 26 — the curve vocabulary the four personalities are built from.
abstract final class AethCurves {
  /// Material 3 «emphasized decelerate» — things ARRIVING (standard).
  static const Curve emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);

  /// Material 3 «emphasized accelerate» — things LEAVING (standard).
  static const Curve emphasizedAccelerate = Cubic(0.3, 0.0, 0.8, 0.15);

  /// Material 3 «emphasized» — on-screen state changes (standard).
  static const Curve emphasized = Curves.easeInOutCubicEmphasized;

  /// A long, gliding deceleration (smooth): fast out of the gate, then a
  /// very long tail — fades and slides that settle like silk on water.
  static const Curve longDecelerate = Cubic(0.16, 1.0, 0.3, 1.0);

  /// A lively spring with a clear ~12 % overshoot (dynamic: entrances).
  static const Curve spring = SpringCurve(dampingRatio: 0.55);

  /// A tighter spring with a ~5 % overshoot (dynamic: controls/state).
  static const Curve springSoft = SpringCurve(dampingRatio: 0.72);
}

/// Round 27 — clamps [parent]'s output to 0…1. A spring overshoots, and
/// an overshoot is right for position/scale but wrong for a DECORATION
/// tween (a glow lerped past its end scales its blur negative — a
/// framework assert). Decoration/colour tweens ride this wrapper.
class ClampedCurve extends Curve {
  const ClampedCurve(this.parent);

  final Curve parent;

  @override
  double transformInternal(double t) => parent.transform(t).clamp(0.0, 1.0);
}

/// Round 26 — a damped-spring easing curve: the closed-form response of an
/// under-damped spring released from 0 towards 1, time-normalized so it
/// has settled (within 0.5 %) by t = 1. [dampingRatio] < 1 overshoots;
/// lower = bouncier. Pure math, so it is deterministic in tests.
class SpringCurve extends Curve {
  const SpringCurve({this.dampingRatio = 0.6});

  final double dampingRatio;

  @override
  double transformInternal(double t) {
    final z = dampingRatio.clamp(0.05, 0.999);
    // Natural frequency chosen so the envelope e^(−z·ω·t) is ≈ 0.005 at
    // t = 1 (ln 200 ≈ 5.3).
    final w = 5.3 / z;
    final wd = w * math.sqrt(1 - z * z);
    final env = math.exp(-z * w * t);
    return 1 - env * (math.cos(wd * t) + (z * w / wd) * math.sin(wd * t));
  }
}

extension MotionStyleX on MotionStyle {
  /// Round 26 — the global tempo of each personality (every
  /// [motionDuration] call scales by it): SMOOTH is long and gliding,
  /// DYNAMIC a touch longer than standard so its springs can land, MINIMAL
  /// less than half.
  double get durationMultiplier => switch (this) {
    MotionStyle.standard => 1.0,
    MotionStyle.smooth => 1.6,
    MotionStyle.dynamic => 1.15,
    MotionStyle.minimal => 0.45,
    MotionStyle.off => 0.0,
  };

  /// The state-change curve (the hero rotation, the pill crossfades and
  /// the colour tweens read this) — always the recipe's own.
  Curve get curve => recipe.stateCurve;

  /// The style's full choreography (round 26 — rewritten so the four
  /// personalities are unmistakably different characters).
  MotionRecipe get recipe => switch (this) {
    // STANDARD — Material 3 «emphasized»: shared-axis Y routes (a 4 %
    // rise with an emphasized-decelerate arrival), emphasized state
    // changes, a measured block cascade with a modest rise and no
    // zoom. Confident, precise, never showy.
    MotionStyle.standard => const MotionRecipe(
      stateCurve: AethCurves.emphasized,
      blockRise: 16,
      blockScaleFrom: 1.0,
      blockCurve: AethCurves.emphasizedDecelerate,
      staggerStep: 0.06,
      staggerSpan: 0.5,
      pageSlide: Offset(0, 0.04),
      pageScaleFrom: 1.0,
      pageFadeCurve: Interval(0.0, 0.55, curve: Curves.easeOut),
      pageMoveCurve: AethCurves.emphasizedDecelerate,
      swayPeriodMs: 6500,
      swayAmpRef: 7,
      swayBreathFloor: 0.88,
      controlMs: 250,
      controlCurve: AethCurves.emphasized,
      heroBreathMs: 2600,
      heroBreathAmp: 0.02,
      rippleMs: 3900,
      pageMs: 400,
      pageReverseMs: 300,
      containerMs: 450,
      containerReverseMs: 350,
      containerCurve: AethCurves.emphasized,
    ),

    // SMOOTH — long decelerating fades and slides: everything glides
    // in from further away (36 px blocks, an 8 % page slide) on a
    // very long tail, the cascade overlaps heavily so the page pours
    // in like a wave; no zoom, no overshoot, nothing abrupt.
    MotionStyle.smooth => const MotionRecipe(
      stateCurve: AethCurves.longDecelerate,
      blockRise: 36,
      blockScaleFrom: 1.0,
      blockCurve: AethCurves.longDecelerate,
      staggerStep: 0.1,
      staggerSpan: 0.7,
      pageSlide: Offset(0, 0.08),
      pageScaleFrom: 1.0,
      pageFadeCurve: Interval(0.0, 0.8, curve: Curves.easeOutCubic),
      pageMoveCurve: AethCurves.longDecelerate,
      swayPeriodMs: 9500,
      swayAmpRef: 11,
      swayBreathFloor: 0.80,
      controlMs: 420,
      controlCurve: AethCurves.longDecelerate,
      heroBreathMs: 3600,
      heroBreathAmp: 0.03,
      rippleMs: 5400,
      connectMarchMs: 1800,
      connectSeekMs: 2800,
      connectHoldMs: 2600,
      celebrationMs: 1300,
      shakeAmpRef: 8,
      pressScale: 0.97,
      pressStiffness: 160,
      pressDamping: 30,
      sectionResizeMs: 420,
      dialMs: 460,
      dialCurve: AethCurves.longDecelerate,
      shimmerMs: 4800,
      hyperTextMs: 720,
      circleSelectMs: 600,
      circleSelectGrow: 0.07,
      circleSelectPush: 10,
      pageMs: 640,
      pageReverseMs: 480,
      containerMs: 680,
      containerReverseMs: 520,
      containerCurve: AethCurves.longDecelerate,
    ),

    // DYNAMIC — springy overshoot with scale: blocks POP out of 86 %
    // on a real damped spring (~12 % overshoot), routes spring up out
    // of an 88 % zoom, controls snap on a tighter spring, presses
    // squash deep and bounce back.
    MotionStyle.dynamic => const MotionRecipe(
      stateCurve: AethCurves.springSoft,
      blockRise: 10,
      blockScaleFrom: 0.86,
      blockCurve: AethCurves.spring,
      staggerStep: 0.05,
      staggerSpan: 0.55,
      pageSlide: Offset(0, 0.03),
      pageScaleFrom: 0.88,
      pageFadeCurve: Interval(0.0, 0.4, curve: Curves.easeOut),
      pageMoveCurve: AethCurves.spring,
      swayPeriodMs: 4200,
      swayAmpRef: 9,
      swayBreathFloor: 0.86,
      controlMs: 320,
      controlCurve: AethCurves.springSoft,
      heroBreathMs: 2000,
      heroBreathAmp: 0.025,
      rippleMs: 2800,
      connectMarchMs: 800,
      connectSeekMs: 1600,
      connectHoldMs: 1800,
      celebrationMs: 800,
      shakeAmpRef: 12,
      pressScale: 0.92,
      pressStiffness: 420,
      pressDamping: 15,
      sectionResizeMs: 280,
      dialMs: 300,
      dialCurve: AethCurves.springSoft,
      shimmerMs: 2400,
      hyperTextMs: 384,
      circleSelectMs: 360,
      circleSelectGrow: 0.14,
      circleSelectPush: 7,
      pageMs: 560,
      pageReverseMs: 300,
      containerMs: 600,
      containerReverseMs: 340,
      containerCurve: AethCurves.springSoft,
    ),

    // MINIMAL — short fades only: no rise, no zoom, no slide, no
    // overshoot; the container transform becomes a plain cross-fade.
    MotionStyle.minimal => const MotionRecipe(
      stateCurve: Curves.easeOut,
      blockRise: 0,
      blockScaleFrom: 1.0,
      blockCurve: Curves.easeOut,
      staggerStep: 0.02,
      staggerSpan: 0.25,
      pageSlide: Offset.zero,
      pageScaleFrom: 1.0,
      pageFadeCurve: Curves.easeOut,
      pageMoveCurve: Curves.linear,
      swayPeriodMs: 6500,
      swayAmpRef: 3,
      swayBreathFloor: 0.94,
      controlMs: 100,
      controlCurve: Curves.easeOut,
      heroBreathMs: 2600,
      heroBreathAmp: 0.008,
      rippleMs: 3900,
      connectMarchMs: 900,
      connectSeekMs: 1400,
      connectHoldMs: 2000,
      celebrationMs: 500,
      shakeAmpRef: 4,
      pressScale: 0.97,
      pressStiffness: 500,
      pressDamping: 34,
      sectionResizeMs: 120,
      dialMs: 120,
      dialCurve: Curves.easeOut,
      shimmerMs: 3200,
      hyperTextMs: 160,
      circleSelectMs: 160,
      circleSelectGrow: 0.03,
      circleSelectPush: 2,
      pageMs: 160,
      pageReverseMs: 120,
      containerMs: 180,
      containerReverseMs: 140,
      containerCurve: Curves.easeOut,
      containerMorph: false,
    ),

    // The kill-switch state: identity everywhere, zero durations.
    MotionStyle.off => const MotionRecipe(
      stateCurve: Curves.linear,
      blockRise: 0,
      blockScaleFrom: 1.0,
      blockCurve: Curves.linear,
      staggerStep: 0,
      staggerSpan: 0,
      pageSlide: Offset.zero,
      pageScaleFrom: 1.0,
      pageFadeCurve: Curves.linear,
      pageMoveCurve: Curves.linear,
      swayPeriodMs: 6500,
      swayAmpRef: 0,
      swayBreathFloor: 1.0,
      controlMs: 0,
      controlCurve: Curves.linear,
      heroBreathMs: 2600,
      heroBreathAmp: 0,
      rippleMs: 3900,
      connectMarchMs: 0,
      connectSeekMs: 0,
      connectHoldMs: 0,
      celebrationMs: 0,
      shakeAmpRef: 0,
      pressScale: 1.0,
      pressStiffness: 0,
      pressDamping: 0,
      sectionResizeMs: 0,
      dialMs: 0,
      dialCurve: Curves.linear,
      shimmerMs: 0,
      hyperTextMs: 0,
      circleSelectMs: 0,
      circleSelectGrow: 0,
      circleSelectPush: 0,
      pageMs: 0,
      pageReverseMs: 0,
      containerMs: 0,
      containerReverseMs: 0,
      containerCurve: Curves.linear,
      containerMorph: false,
    ),
  };
}

/// Clamp for the OS "reduce motion" accessibility setting (top-level so any
/// Dart version resolves it identically).
MotionStyle clampForReduceMotion(MotionStyle style) =>
    style == MotionStyle.dynamic || style == MotionStyle.smooth
    ? MotionStyle.minimal
    : style;

/// Base durations (ms, before style scaling).
abstract final class MotionDurations {
  /// Touch feedback (scale/opacity) — report: max ~120ms.
  static const int touch = 120;

  /// Small component transitions (pill text/icon swap, toggle).
  static const int quick = 200;

  /// State transitions (logo rotation, color changes, button rise).
  static const int state = 400;

  /// Sheet / page transitions.
  static const int page = 320;

  // ── r27: the central sweep. Every one-off animation duration in lib
  // reads a named token here instead of a literal. Values are the exact
  // ones the call sites shipped with (no visual change); the comment says
  // whether the caller scales it by the style (`motionDuration`) or keeps
  // it fixed on purpose, and how OFF is honoured there.

  /// Press-down half of [PressScale] (the release is the style spring).
  static const int pressDown = 100;

  /// App theme / accent palette cross-fade and the theme-reveal wipe.
  /// Fixed across styles on purpose (the two must stay in sync); OFF is
  /// an instant swap at the call sites.
  static const int themeFade = 420;

  /// Tap-ripple ring life and the stagger between a burst's rings.
  static const int tapRipple = 600;
  static const int tapRippleStagger = 80;

  /// Period of a value-less frame driver (the ripple clock repeats it and
  /// reads elapsed ticks; the number itself is never seen).
  static const int frameDriver = 1000;

  /// Spark loader rest when a step would be zero-length (anti-spin clamp).
  static const int loaderRest = loopRest;

  /// Traffic charts: area morph, donut sweep, bar growth.
  static const int chartMorph = 420;
  static const int donutSweep = 520;
  static const int barGrow = 480;

  /// Look 2 map camera flight (style-scaled).
  static const int mapCamera = 1100;

  /// Hero bob swing, and the rest beat shared by the bob and the spark
  /// loader between steps.
  static const int bobSwing = 420;
  static const int loopRest = 240;

  /// A looping ambient controller settling back to its rest value.
  static const int loopSettle = 260;

  /// Spark loader: one step, and the landing on its rest pose.
  static const int loaderStep = 420;
  static const int loaderLand = 600;

  /// Connect core rings: ignition (starting) and release (disconnecting).
  static const int ignitionRing = 400;
  static const int releaseRing = 320;

  /// Look 2 map dimming while a session is transitional.
  static const int mapDim = 450;

  /// Look 2 map pin pulse period (paused under OFF).
  static const int mapPulse = 2600;

  /// Protocol sheet: the selected tile's settle pulse, and the beat the
  /// selection is shown before the sheet auto-closes.
  static const int tilePulse = 300;
  static const int sheetAutoCloseBeat = 300;

  /// Failure shake of the connect core (skipped under OFF).
  static const int failureShake = 330;

  /// Connect-button glow cross-fade default.
  static const int connectGlow = 400;

  /// Scan rings period (status badge).
  static const int scanRings = 1800;

  /// Location wheel: nearest-instance snap, short-set glide, the connect
  /// roulette (two laps), and a tap-to-page spin. OFF jumps.
  static const int wheelSnap = 480;
  static const int wheelGlide = 900;
  static const int wheelRoulette = 2600;
  static const int wheelTap = 320;

  /// Flag saturation (grey while disconnected) tween.
  static const int saturation = 420;

  /// Side-pattern sway settling back to rest when the sway stops.
  static const int swaySettle = 480;

  /// Onboarding: step block entrance, option / flag selection pulse.
  static const int onboardingStep = 560;
  static const int onboardingPulse = 340;

  /// One ~60 fps frame — the cadence of timer-driven text decodes.
  static const int frameTick = 16;

  /// Splash hold before its fade (no splash at all under OFF).
  static const int splashHold = 800;

  /// UI polish 12-11 — the one-stage splash: the composition's entrance
  /// (gradient, rings, wordmark) INSIDE the hold, and the reveal fade
  /// after it (both style-scaled).
  static const int splashIntro = 460;
  static const int splashOut = 360;
}

/// Round 29 — the location wheel's selection ring is drawn PER FLAG and
/// belongs to it: it rides the flag while the wheel scrolls and hands
/// over to the next flag as that one reaches the centre. The hand-off is
/// driven by the scroll position itself (never by a clock), so it is
/// always in step with the finger; these tokens shape it.
abstract final class FlagRingMotion {
  /// How far from the centre (in wheel pages) a flag's ring is fully
  /// gone. Two neighbours sharing the centre (0.5 page each) both show a
  /// faint ring — the hand-off cross-fades instead of popping.
  static const double handoffSpan = 0.6;

  /// The fade shape across [handoffSpan] (ring strong near the centre,
  /// quick to leave).
  static const Curve handoffCurve = Curves.easeOutCubic;

  /// The ring's extra scale at the far end of the hand-off (it settles
  /// from slightly loose onto the flag's concentric size — never tighter,
  /// which would tuck the stroke under the flag).
  static const double handoffScale = 1.08;

  /// The ring's presence (0…1) for a flag [distance] pages from the
  /// centre. Animations OFF: no cross-fade — the nearest flag owns the
  /// ring outright and it jumps with the wheel's settle.
  static double presence(double distance, MotionStyle style) {
    final d = distance.abs();
    if (style == MotionStyle.off) return d < 0.5 ? 1.0 : 0.0;
    if (d >= handoffSpan) return 0.0;
    return handoffCurve.transform(1.0 - d / handoffSpan);
  }

  /// The ring's presence for the flag at wheel [page] while the wheel
  /// sits at [position]. Under OFF exactly one flag owns the ring — the
  /// one the wheel rounds to — even at a dead-even half page.
  static double presenceAt(double position, int page, MotionStyle style) {
    if (style == MotionStyle.off) return position.round() == page ? 1.0 : 0.0;
    return presence(position - page, style);
  }

  /// The ring's scale for a [presence] (1 when fully on the flag).
  static double scale(double presence) =>
      handoffScale + (1.0 - handoffScale) * presence;
}

/// Scales [baseMs] by the style multiplier; OFF yields [Duration.zero].
Duration motionDuration(MotionStyle style, int baseMs) =>
    Duration(milliseconds: (baseMs * style.durationMultiplier).round());

/// The block-entrance cascade every staggered page shares (v4.25 — the
/// v4.17/v4.22 `subpageEnter`/`_enter` recipes, generalized per style).
/// Each block rides its own slice of the ROUTE timeline — the entrance
/// cascades block-by-block and the SAME slices retrace on pop, so the exit
/// folds the page away gently. With no route (bare-harness pumps) or with
/// the OFF style the child renders untouched.
///
/// v1.0.2 — [flavor] differentiates the entrance by the block's SEMANTICS
/// (a protocol card pops a little, a stat card stays calm, a router row
/// slides in from the leading edge RTL-aware, …). The default keeps the
/// exact v4.25 choreography, so every existing call site is untouched.
Widget motionCascade(
  BuildContext context,
  MotionStyle style,
  int block,
  Widget child, {
  EntranceFlavor flavor = EntranceFlavor.standard,
}) {
  if (style == MotionStyle.off) return child;
  final anim = ModalRoute.of(context)?.animation;
  if (anim == null) return child;
  final r = style.recipe;
  return AnimatedBuilder(
    animation: anim,
    builder: (context, _) {
      final t = anim.value;
      // The slice never runs past the route's end (a long-span style on a
      // late block used to build an Interval ending beyond 1.0).
      final end = (block * r.staggerStep).clamp(0.0, 0.45) + r.staggerSpan;
      final sliceEnd = end > 1.0 ? 1.0 : end;
      final start = (block * r.staggerStep)
          .clamp(0.0, 0.45)
          .clamp(0.0, sliceEnd - 0.05);
      final local = Interval(start, sliceEnd).transform(t);
      // Round 26 — springs (DYNAMIC) overshoot past 1 on purpose, so the
      // block is "done" when its own slice is, not when the curve first
      // touches 1.
      if (local >= 1.0) return child;
      final bt = r.blockCurve.transform(local);
      final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
      // The flavor's per-math tweaks (v1.0.2). `rise`/`scaleFrom` override
      // the recipe's own values; `slideDx` (ref px) adds a DIRECTIONAL
      // horizontal entrance for row-like cards.
      final rise = flavor.rise(r.blockRise);
      final scaleFrom = flavor.scaleFrom(r.blockScaleFrom);
      final slideDx = flavor.slideDxRef;
      Widget node = child;
      if (slideDx != 0) {
        node = Transform.translate(
          offset: Offset(-horizontalSign(context) * (1 - bt) * slideDx * s, 0),
          child: node,
        );
      }
      if (rise > 0) {
        node = Transform.translate(
          offset: Offset(0, (1 - bt) * rise * s),
          child: node,
        );
      }
      if (scaleFrom < 1) {
        node = Transform.scale(
          scale: scaleFrom + (1 - scaleFrom) * bt,
          child: node,
        );
      }
      return Opacity(opacity: bt.clamp(0.0, 1.0), child: node);
    },
  );
}

/// v1.0.2 — the per-card-type entrance personalities. The STYLE recipe
/// stays the choreography's backbone (its curve, stagger and tempo); the
/// flavor bends two numbers so a card's MEANING reads in its entrance:
/// action cards reach out, data cards stay calm, list rows arrive from the
/// reading direction, status surfaces just fade.
enum EntranceFlavor {
  /// The recipe verbatim (the v4.25 baseline).
  standard,

  /// Protocol / primary action cards: always a slight zoom (≤3%) and a
  /// touch more rise — the card "reaches" for the finger.
  action,

  /// Info cards: rise only — no zoom, ever.
  info,

  /// Stat / data cards: calm — less rise, no zoom; numbers never bounce.
  stat,

  /// Status pills / cards: a pure fade — state changes, not geometry.
  status,

  /// Router / server rows: slide in from the leading edge (RTL-aware).
  route,

  /// The speed-test gauge group: a zoom-dissolve like TIDE's route.
  gauge,

  /// Onboarding tiles: the biggest rise — the wizard's playful step.
  onboarding;

  double rise(double recipeRise) => switch (this) {
    EntranceFlavor.stat => recipeRise * 0.6,
    EntranceFlavor.status => 0,
    EntranceFlavor.onboarding => recipeRise * 1.3 + 6,
    EntranceFlavor.route => 0,
    _ => recipeRise,
  };

  double scaleFrom(double recipeScaleFrom) => switch (this) {
    EntranceFlavor.action => recipeScaleFrom < 1 ? recipeScaleFrom : 0.97,
    EntranceFlavor.info => 1.0,
    EntranceFlavor.stat => 1.0,
    EntranceFlavor.status => 1.0,
    EntranceFlavor.gauge => recipeScaleFrom < 1 ? recipeScaleFrom : 0.965,
    EntranceFlavor.route => 1.0,
    _ => recipeScaleFrom,
  };

  double get slideDxRef => switch (this) {
    EntranceFlavor.route => 26,
    _ => 0,
  };
}

/// v1.0.2 — the horizontal reading-direction sign: +1 under LTR, −1 under
/// RTL. Multiplying a westward (leftward) design offset by this renders the
/// mirrored motion under Persian without any hardcoded direction.
double horizontalSign(BuildContext context) =>
    Directionality.of(context) == TextDirection.rtl ? -1 : 1;

/// v1.0.2 — the CONTENT direction of the app's own locale (fa ⇒ RTL;
/// en/ru/zh/tk ⇒ LTR). The settings rows and content columns follow the
/// LANGUAGE, not whatever LTR-locked geometry frame they sit in — the old
/// hardcoded `Directionality(rtl)` locks mirrored the content under every
/// non-Persian locale too (the audit's RTL finding). Reads the MATERIAL
/// locale (what the app actually renders), never a guess.
TextDirection appContentDirection(BuildContext context) {
  final l = Localizations.maybeLocaleOf(context)?.languageCode;
  return switch (l) {
    'fa' || 'ar' || 'he' || 'ur' => TextDirection.rtl,
    _ => TextDirection.ltr,
  };
}

/// The app's ONE page-route factory (v4.25): every pushed page enters with
/// its style's own personality —
///   SILK   fade + 3% rise      · TIDE   zoom-dissolve (96.5%)
///   SPRING 5.5% spring + zoom  · BLINK  pure fade
///   OFF    an instant cut (Duration.zero).
PageRouteBuilder<T> aethPageRoute<T>({
  required MotionStyle style,
  required WidgetBuilder builder,
}) {
  final r = style.recipe;
  return PageRouteBuilder<T>(
    transitionDuration: Duration(milliseconds: r.pageMs),
    reverseTransitionDuration: Duration(milliseconds: r.pageReverseMs),
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (context, animation, _, child) {
      // `.drive(CurveTween(...))` (not `CurvedAnimation`) — the driven
      // animation adds NO listener to the route's controller, so building
      // per animation tick cannot accumulate listeners on it.
      final fade = animation.drive(CurveTween(curve: r.pageFadeCurve));
      final move = animation.drive(CurveTween(curve: r.pageMoveCurve));
      return FadeTransition(
        opacity: fade,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: r.pageSlide,
            end: Offset.zero,
          ).animate(move),
          child: ScaleTransition(
            scale: Tween<double>(begin: r.pageScaleFrom, end: 1).animate(move),
            child: child,
          ),
        ),
      );
    },
  );
}

/// Ambient motion style for the SMALL controls (setting pills, toggles,
/// flag strips) — provided by the pages ([SubPageFrame] /
/// [SettingsScreen]), read by settings_controls so every control's
/// AnimatedContainer timing follows the selected style without threading a
/// style parameter through every constructor. Bare harnesses (widget
/// tests that pump controls directly) fall back to SILK.
class MotionScope extends InheritedWidget {
  const MotionScope({super.key, required this.style, required super.child});

  final MotionStyle style;

  static MotionStyle of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MotionScope>()?.style ??
      MotionStyle.standard;

  @override
  bool updateShouldNotify(MotionScope oldWidget) => oldWidget.style != style;
}

/// v1.0.2 — the app's haptic vocabulary. Exactly THREE words, mirroring the
/// two-word discipline of the reference study (a heavy word only when a
/// REAL state change commits, a light word for previews/selection) plus the
/// owner's already-approved connected pulse:
///
///  * [tap]      — micro: a press lands, a pill/flag is picked, a drag
///                 starts. The "the surface felt you" word.
///  * [commit]   — a real state change landed (the existing owner-approved
///                 medium pulse on connection lives on in the store).
///  * [failure]  — the tunnel failed; the heaviest word the platform offers.
///
/// Never called from an animation callback — only from gesture handlers and
/// store state edges, so haptics can never delay or fake an operation.
abstract final class AethHaptics {
  /// Micro feedback (selection-grade).
  static void tap() => HapticFeedback.selectionClick();

  /// A real state change committed.
  static void commit() => HapticFeedback.mediumImpact();

  /// Something failed.
  static void failure() => HapticFeedback.heavyImpact();
}

/// v1.0.2 — the app's dialog/sheet transition, style-scaled: a fade paired
/// with a soft 0.94 → 1.0 zoom (the same asymmetric-fade language as the
/// page routes; OFF = the instant cut). `barrierColor` stays the caller's
/// own choice (the brand's black54).
Widget aethDialogTransition(
  MotionStyle style,
  Animation<double> animation,
  Widget child,
) {
  if (style == MotionStyle.off) return child;
  return FadeTransition(
    opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
    child: ScaleTransition(
      scale: animation.drive(
        Tween<double>(
          begin: 0.94,
          end: 1.0,
        ).chain(CurveTween(curve: style.recipe.stateCurve)),
      ),
      child: child,
    ),
  );
}

/// v1.0.2 — [showDialog] with the app's own style-aware transition (the
/// Material black54 barrier kept; the content zoom-fades with the style's
/// own curve — OFF renders the content instantly). Rides
/// [showGeneralDialog] so the transition itself is ours, not Material's.
Future<T?> showAethDialog<T>({
  required BuildContext context,
  required MotionStyle style,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0x8A000000), // Colors.black54
    transitionDuration: motionDuration(style, MotionDurations.page),
    transitionBuilder: (context, animation, _, child) =>
        aethDialogTransition(style, animation, child),
    pageBuilder: (context, _, _) => builder(context),
  );
}
