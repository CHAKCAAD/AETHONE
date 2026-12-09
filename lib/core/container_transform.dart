/// Round 26 — the settings CONTAINER TRANSFORM.
///
/// Inspired by the settings navigation of ZedSecure (a Compose app whose
/// category tap expands the page out of the tapped entry while the entry's
/// art badge flies into the sub-page header as a shared element, all on
/// Material 3 expressive motion). Written from scratch for AETHONE in
/// plain Flutter — no code was copied.
///
/// The choreography, all read from the active [MotionRecipe]:
///  1. the tapped card's rectangle grows into the full screen
///     ([MotionRecipe.containerMs] / [MotionRecipe.containerCurve]) while
///     its corner radius relaxes to 0 and its surface tint cross-fades
///     from the card tier to the page ground;
///  2. the sub-page, laid out at full size, rides inside that growing
///     rectangle scaled to its width and fades in over the first half;
///  3. the page's own blocks then cascade in on the same route timeline
///     ([motionCascade]) — the staggered content entrance;
///  4. the category's icon badge flies into the sub-page header (a
///     [Hero] keyed by [settingsArtHeroTag]).
///
/// MINIMAL ([MotionRecipe.containerMorph] = false) keeps the geometry
/// still — a short cross-fade only; OFF is an instant cut. Without an
/// origin rectangle the route falls back to the style's own page route
/// personality ([aethPageRoute]'s transition).
library;

import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'design_tokens.dart';
import 'motion.dart';

/// The shared-element tag of a settings category's icon badge.
Object settingsArtHeroTag(String asset) => 'settings-art:$asset';

/// The global rectangle of [context]'s render box (null before layout).
Rect? globalRectOf(BuildContext context) {
  final ro = context.findRenderObject();
  if (ro is! RenderBox || !ro.hasSize || !ro.attached) return null;
  return ro.localToGlobal(Offset.zero) & ro.size;
}

/// The container-transform page route (see the library doc).
PageRouteBuilder<T> aethContainerRoute<T>({
  required MotionStyle style,
  required WidgetBuilder builder,
  Rect? origin,
  double originRadius = 16,
}) {
  final r = style.recipe;
  return PageRouteBuilder<T>(
    transitionDuration: Duration(milliseconds: r.containerMs),
    reverseTransitionDuration: Duration(milliseconds: r.containerReverseMs),
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (context, animation, _, child) {
      if (style == MotionStyle.off) return child;
      if (!r.containerMorph || origin == null) {
        // MINIMAL (or no origin) — the style's own page personality.
        final fade = animation.drive(CurveTween(curve: r.pageFadeCurve));
        if (!r.containerMorph) {
          return FadeTransition(opacity: fade, child: child);
        }
        final move = animation.drive(CurveTween(curve: r.pageMoveCurve));
        return FadeTransition(
          opacity: fade,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: r.pageSlide,
              end: Offset.zero,
            ).animate(move),
            child: ScaleTransition(
              scale: Tween<double>(
                begin: r.pageScaleFrom,
                end: 1,
              ).animate(move),
              child: child,
            ),
          ),
        );
      }
      return ContainerTransformFrame(
        animation: animation,
        curve: r.containerCurve,
        origin: origin,
        originRadius: originRadius,
        child: child,
      );
    },
  );
}

/// The growing-card frame (public so a test can pump it directly).
class ContainerTransformFrame extends StatelessWidget {
  const ContainerTransformFrame({
    super.key,
    required this.animation,
    required this.curve,
    required this.origin,
    required this.originRadius,
    required this.child,
  });

  final Animation<double> animation;
  final Curve curve;
  final Rect origin;
  final double originRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, page) {
        // The tree SHAPE never changes (at rest every value is identity),
        // so the page keeps its state when the transform lands.
        final v = animation.value;
        final size = MediaQuery.sizeOf(context);
        final full = Offset.zero & size;
        // Springs (DYNAMIC) may overshoot: the rect then swells a hair
        // past the screen and settles — clipped by the window anyway.
        final t = v >= 1.0 ? 1.0 : curve.transform(v);
        final tc = t.clamp(0.0, 1.0);
        final rect = Rect.lerp(origin, full, t)!;
        final radius = lerpDouble(originRadius, 0, tc)!;
        final scale = (rect.width / size.width).clamp(0.05, 1.2);
        final fadeIn = v >= 1.0
            ? 1.0
            : const Interval(0.12, 0.55, curve: Curves.easeOut).transform(v);
        return Stack(
          fit: StackFit.expand,
          children: [
            // A soft scrim deepens behind the growing card (no shadow).
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.10 * tc),
              ),
            ),
            Positioned.fromRect(
              rect: rect,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(radius),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: Color.lerp(
                        AethColors.cardDark,
                        AethColors.bgScreen,
                        tc,
                      )!,
                    ),
                    Opacity(
                      opacity: fadeIn,
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minWidth: size.width,
                        maxWidth: size.width,
                        minHeight: size.height,
                        maxHeight: size.height,
                        child: Transform.scale(
                          scale: scale,
                          alignment: Alignment.topCenter,
                          child: page,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
