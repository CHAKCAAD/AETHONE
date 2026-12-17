/// Hybrid routing UX — the shared visual vocabulary of the per-protocol
/// app-route pages: the route map (main route for every app vs. the
/// second route for chosen apps), hop chips, the Active / Not active
/// badge, the protocol switcher and the protocol tiles of the routing
/// page. Pure presentation: every value comes from [HybridAppSelection].
library;

import 'package:flutter/material.dart';

import '../../connection/hybrid_app_selection.dart';
import '../../connection/hybrid_routing.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/hybrid_ux_strings.dart';
import '../shared/protocol_glyph.dart';
import 'app_icon_image.dart';
import 'settings_controls.dart';

double hxScale(BuildContext context) => MediaQuery.sizeOf(context).width / AethGeometry.refWidth;

TextStyle hxText(double s, {double size = 13, FontWeight w = FontWeight.w600, Color? color, double? height}) =>
    TextStyle(
      fontFamily: 'IRANYekanX',
      fontWeight: w,
      fontSize: size * s,
      height: height,
      color: color ?? AethColors.textPrimary,
    );

/// The protocol's own route in plain words: its protocol name (the main
/// route IS the protocol's chain, e.g. «PSIPHON OVER WARP»).
String hxMainName(BuildContext context, ProtocolId profile) =>
    AppStrings.of(context).protocolName(profile);

/// The second route in plain words («WARP», «Psiphon», «Tor»).
String hxAltName(BuildContext context, ProtocolId profile) =>
    HybridUxStrings.of(context).hop(HybridAppSelection.secondRoute(profile).id);

/// One tunnel hop as a chip. [strong] = the filled main-route look.
class HxHopChip extends StatelessWidget {
  const HxHopChip({super.key, required this.label, required this.strong});

  final String label;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 11 * s, vertical: 5 * s),
      decoration: BoxDecoration(
        color: strong ? AethColors.accentConnected : AethColors.accentContainer,
        borderRadius: BorderRadius.circular(9 * s),
        border: strong ? null : Border.all(color: AethColors.accentBorder, width: 1),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: hxText(s,
            size: 11.5,
            w: FontWeight.w700,
            color: strong ? AethColors.onAccent : AethColors.accentInk),
      ),
    );
  }
}

/// The direction chevron between hops (mirrors in RTL so the chain always
/// reads in the reading direction).
class HxFlowArrow extends StatelessWidget {
  const HxFlowArrow({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 3 * s),
      child: SvgGlyph(
        asset: rtl ? AppAssets.iconLeft2 : AppAssets.iconRight2,
        size: 12 * s,
        color: color ?? AethColors.textSecondary,
      ),
    );
  }
}

/// The punctuation the bundled IRANYekanX font has no glyph for (checked
/// against its cmap: no U+2192 →, U+2190 ←, U+00B7 ·, U+2014 —, U+2013 –).
/// Anything the hybrid pages draw goes through [hxFontSafe] /
/// [HxArrowText] so none of them reaches the screen as a tofu box or a
/// fallback-font glyph. The bullet • (U+2022) and the Persian ، ؛ are in
/// the font and are what the rest of AETHONE already uses
/// (home_map_state.dart maps · → • the same way).
const Set<String> hxGlyphsMissingFromFont = {'\u2192', '\u2190', '\u00B7', '\u2014', '\u2013'};

/// [text] with the separators the font lacks replaced by ones it has:
/// · → •, a spaced dash → «؛ » (RTL) / «; » (LTR), a bare dash → «-».
/// Arrows are not touched here: [HxArrowText] draws them as chevrons.
String hxFontSafe(String text, {required bool rtl}) => text
    .replaceAll('\u00B7', '\u2022')
    .replaceAll(RegExp(' [\u2014\u2013] '), rtl ? '\u061B ' : '; ')
    .replaceAll(RegExp('[\u2014\u2013]'), '-');

/// A sentence whose «→ / ←» arrows are drawn with the same chevron glyph
/// as the route map ([HxFlowArrow]), pointing in the paragraph's reading
/// direction (the strings write → in LTR locales and ← in Persian; both
/// mean «then»). Directional marks around each chevron keep it between
/// the two words it separates under the bidi algorithm, even when those
/// words are Latin inside a Persian sentence.
class HxArrowText extends StatelessWidget {
  const HxArrowText(this.text, {super.key, required this.style, this.textDirection});

  final String text;
  final TextStyle style;
  final TextDirection? textDirection;

  @override
  Widget build(BuildContext context) {
    final dir = textDirection ?? Directionality.of(context);
    final rtl = dir == TextDirection.rtl;
    final mark = rtl ? '\u200F' : '\u200E';
    final parts = hxFontSafe(text, rtl: rtl).split(RegExp(r'\s*[\u2192\u2190]\s*'));
    final size = (style.fontSize ?? 12) * 0.95;
    return Text.rich(
      key: const ValueKey('hx-arrow-text'),
      TextSpan(children: [
        for (var i = 0; i < parts.length; i++) ...[
          TextSpan(text: parts[i]),
          if (i < parts.length - 1) ...[
            TextSpan(text: '$mark '),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: SvgGlyph(
                asset: rtl ? AppAssets.iconLeft2 : AppAssets.iconRight2,
                size: size,
                color: style.color ?? AethColors.textSecondary,
              ),
            ),
            TextSpan(text: '$mark '),
          ],
        ],
      ]),
      textDirection: dir,
      style: style,
    );
  }
}

/// A route's hops in one line of text with chevrons between them
/// («WARP › Psiphon»), in the reading direction like [HxRouteChain] —
/// for compact places (technical details, the rule route chooser) where
/// chips would not fit. [suffix] is appended after a bullet.
class HxRouteLabel extends StatelessWidget {
  const HxRouteLabel({
    super.key,
    required this.route,
    required this.style,
    this.suffix,
    this.center = false,
  });

  final HybridTunnel route;
  final TextStyle style;
  final String? suffix;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final hx = HybridUxStrings.of(context);
    final hops = HybridAppSelection.hopsOf(route);
    final s = hxScale(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final chevron = Padding(
      padding: EdgeInsets.symmetric(horizontal: 3 * s),
      child: SvgGlyph(
        asset: rtl ? AppAssets.iconLeft2 : AppAssets.iconRight2,
        size: (style.fontSize ?? 12) * 0.95,
        color: style.color ?? AethColors.textPrimary,
      ),
    );
    return Row(
      key: ValueKey('hx-route-label-${route.id}'),
      mainAxisSize: center ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
      children: [
        for (var i = 0; i < hops.length; i++) ...[
          Flexible(
            child: Text(hx.hop(hops[i]), maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
          if (i < hops.length - 1) chevron,
        ],
        if (suffix != null)
          Flexible(
            child: Text(' \u2022 $suffix', maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
      ],
    );
  }
}

/// A route as hop chips: «[WARP] › [Psiphon] › Internet».
class HxRouteChain extends StatelessWidget {
  const HxRouteChain({super.key, required this.route, required this.strong, this.showInternet = true});

  final HybridTunnel route;
  final bool strong;
  final bool showInternet;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final hx = HybridUxStrings.of(context);
    final hops = HybridAppSelection.hopsOf(route);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 4 * s,
      children: [
        for (var i = 0; i < hops.length; i++) ...[
          HxHopChip(label: hx.hop(hops[i]), strong: strong),
          if (i < hops.length - 1 || showInternet) const HxFlowArrow(),
        ],
        if (showInternet)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 4 * s),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SvgGlyph(asset: AppAssets.iconWebsite, size: 14 * s, color: AethColors.textSecondary),
                SizedBox(width: 4 * s),
                Text(hx.internet, style: hxText(s, size: 11, w: FontWeight.w500, color: AethColors.textSecondary)),
              ],
            ),
          ),
      ],
    );
  }
}

/// «Active» / «Not active».
class HxStatusBadge extends StatelessWidget {
  const HxStatusBadge({super.key, required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final hx = HybridUxStrings.of(context);
    final color = active ? AethColors.accentConnected : AethColors.textSecondary;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 3 * s),
      decoration: BoxDecoration(
        color: active ? AethColors.accentContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(20 * s),
        border: Border.all(color: active ? AethColors.accentBorder : AethColors.hairline, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6 * s,
            height: 6 * s,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          SizedBox(width: 5 * s),
          Text(
            active ? hx.active : hx.notActive,
            style: hxText(s, size: 10.5, w: FontWeight.w700, color: active ? AethColors.accentInk : AethColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// Up to four overlapping app icons (+N) — «these are the chosen apps».
class HxAppStack extends StatelessWidget {
  const HxAppStack({super.key, required this.rules, this.size = 24});

  final List<HybridRule> rules;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final shown = rules.take(4).toList();
    final more = rules.length - shown.length;
    final d = size * s;
    final step = d * 0.66;
    final width = shown.isEmpty ? d : d + step * (shown.length - 1) + (more > 0 ? step : 0);
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: d,
        child: Stack(
          children: [
            if (shown.isEmpty)
              Container(
                width: d,
                height: d,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: AethColors.accentBorder, width: 1.2),
                ),
              ),
            for (var i = 0; i < shown.length; i++)
              PositionedDirectional(
                start: step * i,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: AethColors.cardDark, width: 1.5),
                  ),
                  child: ClipOval(
                    child: AppIconImage(
                      packageName: shown[i].value,
                      label: shown[i].label ?? shown[i].value,
                      size: d - 3,
                    ),
                  ),
                ),
              ),
            if (more > 0)
              PositionedDirectional(
                start: step * shown.length,
                child: Container(
                  width: d,
                  height: d,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AethColors.accentContainer,
                    border: Border.all(color: AethColors.cardDark, width: 1.5),
                  ),
                  child: Text('+$more', style: hxText(s, size: 9.5, w: FontWeight.w800, color: AethColors.accentInk)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The route map: two lanes — every other app on the main route, the
/// chosen apps on the second route. The whole map is one semantics node
/// with a spoken summary.
class HxRouteMap extends StatelessWidget {
  const HxRouteMap({super.key, required this.profile, required this.chosen});

  final ProtocolId profile;
  final List<HybridRule> chosen;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final hx = HybridUxStrings.of(context);
    final main = HybridAppSelection.mainRoute(profile);
    final alt = HybridAppSelection.secondRoute(profile);
    Widget lane({
      required Widget lead,
      required String who,
      required String routeName,
      required HybridTunnel route,
      required bool strong,
      required String key,
    }) =>
        Container(
          key: ValueKey(key),
          padding: EdgeInsets.all(12 * s),
          decoration: BoxDecoration(
            color: AethColors.sheetDescCard,
            borderRadius: BorderRadius.circular(16 * s),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  lead,
                  SizedBox(width: 10 * s),
                  Expanded(
                    child: Text(who, maxLines: 2, overflow: TextOverflow.ellipsis, style: hxText(s, size: 12.5)),
                  ),
                  SizedBox(width: 8 * s),
                  Text(routeName,
                      style: hxText(s,
                          size: 10.5,
                          w: FontWeight.w600,
                          color: strong ? AethColors.accentInk : AethColors.textSecondary)),
                ],
              ),
              SizedBox(height: 10 * s),
              HxRouteChain(route: route, strong: strong),
            ],
          ),
        );

    return Semantics(
      container: true,
      label: hx.semRouteMap(hxMainName(context, profile), hxAltName(context, profile), chosen.length),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            lane(
              key: 'hx-lane-main',
              lead: Container(
                width: 24 * s,
                height: 24 * s,
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, color: AethColors.accentConnected),
                child: SvgGlyph(asset: AppAssets.iconCategory, size: 13 * s, color: AethColors.onAccent),
              ),
              who: chosen.isEmpty ? hx.allApps : hx.otherApps,
              routeName: hx.mainRoute,
              route: main,
              strong: true,
            ),
            SizedBox(height: 8 * s),
            AnimatedOpacity(
              duration: Duration(milliseconds: MotionScope.of(context).recipe.controlMs),
              opacity: chosen.isEmpty ? 0.6 : 1,
              child: lane(
                key: 'hx-lane-second',
                lead: HxAppStack(rules: chosen),
                who: chosen.isEmpty ? hx.chosenApps : '${hx.chosenApps} (${chosen.length})',
                routeName: hx.secondRoute,
                route: alt,
                strong: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The six hybrid protocols (v1.2: + the Lantern pair) as chips — «whose settings am I editing».
/// The active protocol carries a dot. Choosing a chip only changes the
/// page being edited; it never activates a protocol. The chip being
/// edited is always scrolled into view — when the page opens on it and
/// whenever the edited protocol changes — in both reading directions.
class HxProfileSwitcher extends StatefulWidget {
  const HxProfileSwitcher({
    super.key,
    required this.editing,
    required this.active,
    required this.counts,
    required this.onSelect,
  });

  final ProtocolId editing;
  final ProtocolId? active;
  final Map<ProtocolId, int> counts;
  final ValueChanged<ProtocolId> onSelect;

  @override
  State<HxProfileSwitcher> createState() => _HxProfileSwitcherState();
}

class _HxProfileSwitcherState extends State<HxProfileSwitcher> {
  final Map<ProtocolId, GlobalKey> _chipKeys = {
    for (final p in HybridAppSelection.profiles) p: GlobalKey(debugLabel: 'hx-chip-${p.name}'),
  };

  @override
  void initState() {
    super.initState();
    _reveal(animate: false);
  }

  @override
  void didUpdateWidget(HxProfileSwitcher old) {
    super.didUpdateWidget(old);
    if (old.editing != widget.editing) _reveal(animate: true);
  }

  /// Scrolls the edited chip fully into view after this frame's layout
  /// (centred when the row is wider than the screen). Only the chip row's
  /// own horizontal scrollable moves — never the page.
  void _reveal({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final chip = _chipKeys[widget.editing]?.currentContext;
      if (chip == null) return;
      final box = chip.findRenderObject();
      final row = Scrollable.maybeOf(chip);
      if (box == null || row == null) return;
      final ms = MotionScope.of(context).recipe.controlMs;
      row.position.ensureVisible(
        box,
        alignment: 0.5,
        duration: animate ? Duration(milliseconds: ms) : Duration.zero,
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.editing;
    final active = widget.active;
    final counts = widget.counts;
    final onSelect = widget.onSelect;
    final s = hxScale(context);
    final strings = AppStrings.of(context);
    final hx = HybridUxStrings.of(context);
    final recipe = MotionScope.of(context).recipe;
    return SingleChildScrollView(
      key: const ValueKey('hx-switcher-scroll'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final p in HybridAppSelection.profiles) ...[
            Semantics(
              key: _chipKeys[p],
              button: true,
              selected: p == editing,
              onTap: () => onSelect(p),
              label: [
                strings.protocolName(p),
                if (p == active) hx.active,
                hx.chosenCount(counts[p] ?? 0),
              ].join(', '),
              child: ExcludeSemantics(
                child: GestureDetector(
                  key: ValueKey('hybrid-switch-${p.name}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(p),
                  child: AnimatedContainer(
                    duration: Duration(milliseconds: recipe.controlMs),
                    curve: ClampedCurve(recipe.controlCurve),
                    constraints: BoxConstraints(minHeight: 44 * s),
                    padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 8 * s),
                    decoration: BoxDecoration(
                      color: p == editing ? AethColors.accentConnected : AethColors.cardDark,
                      borderRadius: BorderRadius.circular(14 * s),
                      border: Border.all(
                        color: p == editing ? AethColors.accentConnected : AethColors.hairline,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ProtocolGlyph(id: p, size: 20 * s, white: p == editing),
                        SizedBox(width: 7 * s),
                        Text(
                          strings.protocolName(p),
                          style: hxText(s,
                              size: 11.5,
                              w: FontWeight.w700,
                              color: p == editing ? AethColors.onAccent : AethColors.textPrimary),
                        ),
                        if ((counts[p] ?? 0) > 0) ...[
                          SizedBox(width: 6 * s),
                          Container(
                            padding: EdgeInsets.symmetric(horizontal: 6 * s, vertical: 1 * s),
                            decoration: BoxDecoration(
                              color: p == editing
                                  ? AethColors.onAccent.withValues(alpha: 0.2)
                                  : AethColors.accentContainer,
                              borderRadius: BorderRadius.circular(8 * s),
                            ),
                            child: Text('${counts[p]}',
                                style: hxText(s,
                                    size: 10,
                                    w: FontWeight.w800,
                                    color: p == editing ? AethColors.onAccent : AethColors.accentInk)),
                          ),
                        ],
                        if (p == active) ...[
                          SizedBox(width: 6 * s),
                          Container(
                            width: 7 * s,
                            height: 7 * s,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: p == editing ? AethColors.onAccent : AethColors.accentConnected,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (p != HybridAppSelection.profiles.last) SizedBox(width: 8 * s),
          ],
        ],
      ),
    );
  }
}

/// One hybrid protocol on the routing page: logo, name, Active badge,
/// its main route and how many apps take the second route.
class HxProfileTile extends StatelessWidget {
  const HxProfileTile({
    super.key,
    required this.profile,
    required this.active,
    required this.chosen,
    required this.onTap,
  });

  final ProtocolId profile;
  final bool active;
  final List<HybridRule> chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final strings = AppStrings.of(context);
    final hx = HybridUxStrings.of(context);
    final rtl = appContentDirection(context) == TextDirection.rtl;
    final summary = hx.chosenCount(chosen.length);
    return Semantics(
      button: true,
      onTap: onTap,
      label: [
        strings.protocolName(profile),
        active ? hx.activeLong : hx.notActive,
        summary,
        hx.openSettings,
      ].join(', '),
      child: ExcludeSemantics(
        child: GestureDetector(
          key: ValueKey('hybrid-profile-${profile.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Directionality(
            textDirection: appContentDirection(context),
            child: Container(
              constraints: BoxConstraints(minHeight: 64 * s),
              padding: EdgeInsets.symmetric(vertical: 8 * s),
              child: Row(
                children: [
                  Container(
                    width: 40 * s,
                    height: 40 * s,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AethColors.cardIconBg,
                      borderRadius: BorderRadius.circular(12 * s),
                      border: active ? Border.all(color: AethColors.accentConnected, width: 1.4) : null,
                    ),
                    child: ProtocolGlyph(id: profile, size: 26 * s),
                  ),
                  SizedBox(width: 12 * s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8 * s,
                          runSpacing: 4 * s,
                          children: [
                            Text(strings.protocolName(profile), style: hxText(s, size: 13.5, w: FontWeight.w700)),
                            if (active) const HxStatusBadge(active: true),
                          ],
                        ),
                        SizedBox(height: 4 * s),
                        Row(
                          children: [
                            if (chosen.isNotEmpty) ...[
                              HxAppStack(rules: chosen, size: 18),
                              SizedBox(width: 6 * s),
                            ],
                            Expanded(
                              child: Text(
                                summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: hxText(s,
                                    size: 11,
                                    w: FontWeight.w500,
                                    color: chosen.isEmpty ? AethColors.textSecondary : AethColors.accentInk),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: 8 * s),
                  SvgGlyph(
                    asset: rtl ? AppAssets.iconLeft2 : AppAssets.iconRight2,
                    size: 16 * s,
                    color: AethColors.textSecondary,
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

/// A secondary (outline) action — for «Copy from…», «Clear», «Reset».
class HxGhostButton extends StatelessWidget {
  const HxGhostButton({
    super.key,
    required this.keyId,
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  final String keyId;
  final String label;
  final String icon;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final color = onTap == null
        ? AethColors.textSecondary.withValues(alpha: 0.5)
        : (danger ? AethColors.statusDisconnected : AethColors.textPrimary);
    return Semantics(
      button: true,
      enabled: onTap != null,
      onTap: onTap,
      label: label,
      child: ExcludeSemantics(
        child: GestureDetector(
          key: ValueKey('action-$keyId'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: 44 * s),
            padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 8 * s),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14 * s),
              border: Border.all(color: danger ? color.withValues(alpha: 0.6) : AethColors.hairline, width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SvgGlyph(asset: icon, size: 15 * s, color: color),
                SizedBox(width: 6 * s),
                Flexible(
                  child: Text(label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: hxText(s, size: 12, w: FontWeight.w600, color: color)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
