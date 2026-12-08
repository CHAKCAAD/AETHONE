/// Brand-artwork SVGs that follow the dynamic accent.
///
/// The committed brand SVGs (the app mark «1.svg», the top mark «آیکون
/// بالای اپ», the speed-test needle) paint the old brand green
/// `#1AD995` family. They are NOT recolored on disk (the owner's files stay
/// verbatim); instead flutter_svg's parse-time [ColorMapper] swaps every
/// brand-green fill/stop for the matching tone of the CURRENT accent. The
/// mapper is value-equal per accent, so flutter_svg's picture cache keeps
/// exactly one parsed picture per (asset, accent) — no per-frame parsing.
///
/// Only call sites that render AETHONE's own brand artwork use this; third
/// party protocol logos and flags never pass through it.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'accent.dart';
import 'app_theme.dart';

/// Maps brand-green colors onto an [AccentTones] family.
class AccentColorMapper extends ColorMapper {
  const AccentColorMapper(this.tones);

  final AccentTones tones;

  /// The legacy brand-green band: hue 140–175°, saturated, mid lightness
  /// (#1AD995, #2FF8B1, #00D589, #1ACE8D, #0C7650 all fall inside;
  /// the semantic reds/ambers/blues never do).
  static bool isBrandGreen(Color c) {
    final hsl = HSLColor.fromColor(c.withValues(alpha: 1));
    return hsl.hue >= 140 &&
        hsl.hue <= 175 &&
        hsl.saturation >= 0.5 &&
        hsl.lightness >= 0.18 &&
        hsl.lightness <= 0.8;
  }

  /// The accent tone for one brand-green color: lighter greens → the light
  /// tone, deep greens → the deep tone, the rest → the primary. Alpha kept.
  Color mapGreen(Color c) {
    final l = HSLColor.fromColor(c.withValues(alpha: 1)).lightness;
    final Color tone = l >= 0.55
        ? tones.light
        : (l <= 0.32 ? tones.deep : tones.primary);
    return tone.withValues(alpha: c.a);
  }

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) =>
      isBrandGreen(color) ? mapGreen(color) : color;

  @override
  bool operator ==(Object other) =>
      other is AccentColorMapper && other.tones == tones;

  @override
  int get hashCode => tones.hashCode;
}

/// An asset SVG whose brand-green ink follows the current accent.
class BrandSvg extends StatelessWidget {
  const BrandSvg(
    this.asset, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.colorFilter,
    this.tones,
  });

  final String asset;
  final double? width;
  final double? height;
  final BoxFit fit;
  final ColorFilter? colorFilter;

  /// Override (previews); null ⇒ the app's current accent.
  final AccentTones? tones;

  @override
  Widget build(BuildContext context) {
    return SvgPicture(
      SvgAssetLoader(
        asset,
        colorMapper: AccentColorMapper(tones ?? AethThemeSync.accent),
      ),
      width: width,
      height: height,
      fit: fit,
      colorFilter: colorFilter,
    );
  }
}
