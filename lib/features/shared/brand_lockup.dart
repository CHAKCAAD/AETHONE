/// Round 27 (item 8) — THE AETHONE lockup: the brand mark (آیکون اپ/2.svg,
/// rendered with its own gradients) behind the bold wordmark. Born on the
/// Speed Test page's top bar; the home screen (both looks — and so the
/// protocol picker sheet that rides over it) now wears the exact same
/// lockup instead of the bare text. One widget, one geometry.
library;

import 'package:flutter/material.dart';

import '../../core/app_assets.dart';
import '../../core/brand_svg.dart';
import '../../core/design_tokens.dart';

class AethBrandLockup extends StatelessWidget {
  // Deliberately NOT const-constructible at call sites that must follow
  // palette ticks (see the home top bar's note on canonicalized consts).
  const AethBrandLockup({super.key});

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Stack(
      key: const ValueKey('aeth-brand-lockup'),
      alignment: Alignment.center,
      children: [
        BrandSvg(
          AppAssets.brandMark,
          width: AethGeometry.brandMarkSize * s,
          height: AethGeometry.brandMarkSize * s,
          fit: BoxFit.contain,
        ),
        Text(
          'AETHONE',
          style: TextStyle(
            fontFamily: 'IRANYekanX',
            fontWeight: FontWeight.w700,
            fontSize: AethGeometry.wordmarkFontSize * s,
            letterSpacing: AethGeometry.wordmarkLetterSpacing * s,
            // White at night, black in light (the resolved slots).
            color: AethColors.wordmarkInk,
          ),
        ),
      ],
    );
  }
}
