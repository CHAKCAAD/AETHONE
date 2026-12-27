/// The DYNAMIC ACCENT system (blue brand identity redesign).
///
/// AETHONE's brand accent used to be the const green `#1AD995`. The accent
/// is now a USER PREFERENCE (Settings → Appearance → Accent color): eight
/// curated presets — Blue is the brand default — plus a validated custom
/// HEX. Every accent resolves to one [AccentTones] family; the tonal
/// family is what the palette builder (`AethPal.build`, app_theme.dart)
/// folds into BOTH the night and the light palettes, so every surface that
/// reads `AethColors` (widgets and CustomPainter canvases alike) follows
/// the accent with the same 420 ms cross-fade the light/night switch uses.
///
/// Semantic colors are NOT part of this family and never follow it: the
/// disconnected/error reds, the warning amber, the speed-test jitter/ping
/// hues, country flags and third-party protocol logos.
library;

import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// The curated presets. Order = the picker's grid order.
enum AccentPreset { blue, indigo, violet, cyan, teal, emerald, orange, rose }

/// One accent choice: a preset, or a custom seed color.
///
/// Persisted as the preset name (`'blue'`) or `'custom:#RRGGBB'`
/// ([encode] / [parse]). Anything unreadable falls back to [brandDefault].
class AethAccent {
  const AethAccent.preset(AccentPreset this.preset) : customSeed = null;

  const AethAccent.custom(Color this.customSeed) : preset = null;

  /// Fresh-install default: the blue brand identity.
  static const AethAccent brandDefault = AethAccent.preset(AccentPreset.blue);

  final AccentPreset? preset;
  final Color? customSeed;

  bool get isCustom => preset == null;

  /// The resolved tonal family.
  AccentTones get tones => preset != null
      ? AccentTones.forPreset(preset!)
      : AccentTones.fromSeed(customSeed!);

  /// Storage form.
  String encode() =>
      preset != null ? preset!.name : 'custom:${hexOf(customSeed!)}';

  /// Strict decoder: unknown names, malformed or out-of-range HEX values,
  /// null and empty strings all resolve to [brandDefault] (a corrupt
  /// preference must never break the theme).
  static AethAccent parse(String? raw) {
    if (raw == null || raw.isEmpty) return brandDefault;
    for (final p in AccentPreset.values) {
      if (p.name == raw) return AethAccent.preset(p);
    }
    if (raw.startsWith('custom:')) {
      final c = parseHex(raw.substring(7));
      if (c != null) return AethAccent.custom(c);
    }
    return brandDefault;
  }

  /// Parses `#RRGGBB` / `RRGGBB` (case-insensitive) into an OPAQUE color.
  /// Returns null for anything else (3/8-digit forms, alpha, junk).
  static Color? parseHex(String input) {
    var s = input.trim();
    if (s.startsWith('#')) s = s.substring(1);
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(s)) return null;
    return Color(0xFF000000 | int.parse(s, radix: 16));
  }

  /// `#RRGGBB`, upper-case, alpha dropped.
  static String hexOf(Color c) {
    final v = c.toARGB32() & 0xFFFFFF;
    return '#${v.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  @override
  bool operator ==(Object other) =>
      other is AethAccent &&
      other.preset == preset &&
      other.customSeed?.toARGB32() == customSeed?.toARGB32();

  @override
  int get hashCode => Object.hash(preset, customSeed?.toARGB32());

  @override
  String toString() => 'AethAccent(${encode()})';
}

/// The tonal family one accent resolves to. Mode-independent tones; the
/// palette builder derives the mode-specific surfaces (containers,
/// borders, tracks) from them.
class AccentTones {
  const AccentTones({
    required this.primary,
    required this.light,
    required this.deep,
    required this.pale,
  });

  /// The main brand tone: fills, selected states, active indicators.
  final Color primary;

  /// The bright tone: gradient highlight, glows, night-mode readouts.
  final Color light;

  /// The deep tone: pressed states, gradient tails, chart fills.
  final Color deep;

  /// The pale tone: light-mode containers / tinted surfaces.
  final Color pale;

  /// The connected/brand gradient, top → bottom. Refined from the brief's
  /// `#60A5FA → #2563EB` suggestion: the light end is pulled 55 % toward
  /// the primary so on-accent text keeps contrast across the whole fill.
  Color get gradientFrom => Color.lerp(primary, light, 0.45)!;
  Color get gradientTo => Color.lerp(primary, deep, 0.12)!;
  List<Color> get gradientStops => [gradientFrom, gradientTo];

  LinearGradient get gradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: gradientStops,
      );

  /// Foreground on a [primary]/gradient fill: white unless the accent is so
  /// light that a deep ink reads better (WCAG contrast pick).
  Color get onAccent {
    const white = Color(0xFFFFFFFF);
    final ink = shade(primary, 0.12);
    final mid = Color.lerp(gradientFrom, gradientTo, 0.5)!;
    return contrastRatio(white, mid) >= contrastRatio(ink, mid) ? white : ink;
  }

  /// Soft glow color (alpha baked in).
  Color get glow => primary.withValues(alpha: 0.38);

  /// Disabled accent (desaturated, translucent).
  Color get disabled {
    final hsl = HSLColor.fromColor(primary);
    return hsl
        .withSaturation(hsl.saturation * 0.25)
        .toColor()
        .withValues(alpha: 0.45);
  }

  static AccentTones lerp(AccentTones a, AccentTones b, double t) =>
      AccentTones(
        primary: Color.lerp(a.primary, b.primary, t)!,
        light: Color.lerp(a.light, b.light, t)!,
        deep: Color.lerp(a.deep, b.deep, t)!,
        pale: Color.lerp(a.pale, b.pale, t)!,
      );

  /// Hand-tuned preset families (primary / light / deep / pale).
  static AccentTones forPreset(AccentPreset p) => switch (p) {
        AccentPreset.blue => blue,
        AccentPreset.indigo => const AccentTones(
            primary: Color(0xFF4F46E5),
            light: Color(0xFF818CF8),
            deep: Color(0xFF3730A3),
            pale: Color(0xFFE0E7FF),
          ),
        AccentPreset.violet => const AccentTones(
            primary: Color(0xFF7C3AED),
            light: Color(0xFFA78BFA),
            deep: Color(0xFF5B21B6),
            pale: Color(0xFFEDE9FE),
          ),
        AccentPreset.cyan => const AccentTones(
            primary: Color(0xFF0891B2),
            light: Color(0xFF22D3EE),
            deep: Color(0xFF0E7490),
            pale: Color(0xFFCFFAFE),
          ),
        AccentPreset.teal => const AccentTones(
            primary: Color(0xFF0D9488),
            light: Color(0xFF2DD4BF),
            deep: Color(0xFF0F766E),
            pale: Color(0xFFCCFBF1),
          ),
        AccentPreset.emerald => const AccentTones(
            primary: Color(0xFF059669),
            light: Color(0xFF34D399),
            deep: Color(0xFF047857),
            pale: Color(0xFFD1FAE5),
          ),
        AccentPreset.orange => const AccentTones(
            primary: Color(0xFFEA580C),
            light: Color(0xFFFB923C),
            deep: Color(0xFFC2410C),
            pale: Color(0xFFFFEDD5),
          ),
        AccentPreset.rose => const AccentTones(
            primary: Color(0xFFE11D48),
            light: Color(0xFFFB7185),
            deep: Color(0xFFBE123C),
            pale: Color(0xFFFFE4E6),
          ),
      };

  /// The brand default — the blue identity.
  static const AccentTones blue = AccentTones(
    primary: Color(0xFF2563EB),
    light: Color(0xFF60A5FA),
    deep: Color(0xFF1D4ED8),
    pale: Color(0xFFDBEAFE),
  );

  /// Derives a family from any seed. The seed's hue is kept; saturation
  /// and lightness are clamped into the band where the accent stays
  /// legible on both the light and the night surfaces (a near-white or
  /// near-black seed would otherwise produce an invisible accent).
  factory AccentTones.fromSeed(Color seed) {
    final hsl = HSLColor.fromColor(seed.withValues(alpha: 1));
    final sat = hsl.saturation.clamp(0.0, 1.0);
    // Achromatic seeds (gray) keep a little chroma-free character.
    final s = sat < 0.08 ? sat : math.max(sat, 0.45);
    final l = hsl.lightness.clamp(0.36, 0.56);
    HSLColor at(double light, [double? satOverride]) => HSLColor.fromAHSL(
        1, hsl.hue, (satOverride ?? s).clamp(0.0, 1.0), light.clamp(0.0, 1.0));
    return AccentTones(
      primary: at(l).toColor(),
      light: at(math.min(l + 0.18, 0.76)).toColor(),
      deep: at(math.max(l - 0.11, 0.22)).toColor(),
      pale: at(0.92, s * 0.9).toColor(),
    );
  }

  /// HSL lightness override helper.
  static Color shade(Color c, double lightness) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness(lightness.clamp(0.0, 1.0)).toColor();
  }

  /// S3.13 item 2 — the fill of an icon DISC that carries a WHITE glyph
  /// (the Settings → Categories rows). The disc is the accent itself
  /// ([accent], the palette's current primary) when white reads on it at
  /// [minContrast] (WCAG 1.4.11, non-text graphics: 3:1); otherwise the
  /// accent's deep tone ([deep]); and when even that is too light (a pale
  /// custom HEX), the deep tone darkened step by step until it does. The
  /// glyph stays white in every case — only the disc gets darker.
  static Color discUnderWhite(
    Color accent,
    Color deep, {
    double minContrast = 3.0,
  }) {
    const white = Color(0xFFFFFFFF);
    final a = accent.withValues(alpha: 1);
    if (contrastRatio(white, a) >= minContrast) return a;
    var d = deep.withValues(alpha: 1);
    if (contrastRatio(white, d) >= minContrast) return d;
    final hsl = HSLColor.fromColor(d);
    for (var l = hsl.lightness - 0.02; l > 0; l -= 0.02) {
      d = hsl.withLightness(l).toColor();
      if (contrastRatio(white, d) >= minContrast) return d;
    }
    return const Color(0xFF000000);
  }

  /// WCAG 2.x contrast ratio.
  static double contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = math.max(la, lb);
    final lo = math.min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
  }

  @override
  bool operator ==(Object other) =>
      other is AccentTones &&
      other.primary == primary &&
      other.light == light &&
      other.deep == deep &&
      other.pale == pale;

  @override
  int get hashCode => Object.hash(primary, light, deep, pale);
}
