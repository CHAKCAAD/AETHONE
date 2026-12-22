/// v4.34 — the theme-toggle tile (owner round 10: «آیکون علامت تعجب بالای
/// همه صفحه هارو برای اینکار در نظر میگیریم و تغیر حالت بین دارک مود و
/// لایت مود رو به این بخش میدیم»).
///
/// The top-bar info tile on EVERY page becomes the night ⇄ light switch:
///  * light mode active → the «Sun 1» glyph, ink `#2D264B` (the owner CSS
///    «Hicon / Linear / Sun 1 … border: 2px solid #2D264B; /* Primary */»);
///  * night mode active → the «Moon» glyph, ink `#FFFFFF` (the owner CSS
///    «Broken / Weather / Moon … border: 1.5px solid #FFFFFF»).
/// The glyph cross-fades on the switch; the tile itself rides the same
/// animated palette as every other surface (the shell's 420 ms tween).
library;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/app_theme.dart';
import '../../core/design_tokens.dart';
import '../../core/fx/theme_reveal.dart';
import '../../core/motion.dart';

class ThemeToggleTile extends StatelessWidget {
  const ThemeToggleTile({
    super.key,
    required this.store,
    required this.size,
    required this.iconSize,
    this.tileKey,
    this.homeShape = false,
  });

  /// 2026-12-22 (owner) — only the HOME screen's tile follows look 3's
  /// round shape language; the settings / sub-pages keep the standard
  /// corner of the other looks.
  final bool homeShape;

  final ConnectionStore store;

  /// The owner «Rectangle 9» tile size (50 × scale).
  final double size;

  final double iconSize;

  /// Optional ValueKey (the pages keep their test keys).
  final Key? tileKey;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final light = store.themeMode == AethThemeMode.light;
    return Semantics(
      key: tileKey,
      label: light ? 'Switch to night mode' : 'Switch to light mode',
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // v4.43 — the flutterfx circular reveal: the wipe radiates from
        // THIS tile's centre (global coords — the shell's overlay fills
        // the screen, so global == overlay-local). The old-frame capture
        // completes before the store flips; OFF / capture-failure falls
        // back to the plain 420 ms cross-fade inside the host.
        onTap: () {
          final box = context.findRenderObject();
          final center = box is RenderBox && box.attached
              ? box.localToGlobal(box.size.center(Offset.zero))
              : Offset.zero;
          ThemeReveal.request(origin: center, apply: store.toggleThemeMode);
        },
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: AethColors.topTile,
            borderRadius: BorderRadius.circular(
              homeShape
                  ? AethShape.tile(size, AethGeometry.topTileRadius * s)
                  : AethGeometry.topTileRadius * s,
            ),
            // Owner: the round top buttons carry NO shadow, light or night.
          ),
          child: Center(
            child: AnimatedSwitcher(
              // v1.0.2 — the icon swap follows the ambient style (was a
              // fixed 220 ms that ran even under the kill-switch).
              duration: Duration(
                milliseconds: MotionScope.of(context).recipe.controlMs,
              ),
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: ScaleTransition(scale: anim, child: child),
              ),
              child: SvgPicture.asset(
                key: ValueKey<bool>(light),
                light ? AppAssets.iconSun1 : AppAssets.iconMoon,
                width: iconSize,
                height: iconSize,
                colorFilter: ColorFilter.mode(
                  light
                      ? const Color(0xFF2D264B) // owner CSS «Primary»
                      : const Color(0xFFFFFFFF), // owner CSS Moon stroke
                  BlendMode.srcIn,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
