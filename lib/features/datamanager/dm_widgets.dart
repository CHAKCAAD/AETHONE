/// Smart Data Manager — small shared widgets (progress, chips, stacked
/// bars, rows). Design system only: AethColors palette (Dark/Light through
/// AethThemeSync), IRANYekanX, the settings scale factor; charts pin their
/// own axis to LTR like Traffic Analytics' charts.
library;

import 'package:flutter/material.dart';

import '../../analytics/traffic_models.dart' show formatBytes;
import '../../core/app_theme.dart';
import '../../core/design_tokens.dart';
import '../../datamanager/dm_models.dart';
import '../../datamanager/dm_strings.dart';

double dmScale(BuildContext c) => MediaQuery.sizeOf(c).width / AethGeometry.refWidth;

TextStyle dmText(BuildContext c, double size, {FontWeight w = FontWeight.w400, Color? color, double? height}) =>
    TextStyle(fontFamily: 'IRANYekanX', fontSize: size * dmScale(c), fontWeight: w, color: color ?? AethColors.textPrimary, height: height);

/// Owner round 2 — two fixed, clearly different hues for the two networks
/// (violet = mobile, teal = Wi-Fi): readable in both themes, never confused
/// with the state colours (green / amber / red) or the accent, and every
/// chart still carries a text legend (never colour-only).
abstract final class DmPalette {
  static Color get mobile => AethThemeSync.light ? const Color(0xFF7C3AED) : const Color(0xFFA78BFA);
  static Color get wifi => AethThemeSync.light ? const Color(0xFF0D9488) : const Color(0xFF2DD4BF);
  static Color get track => AethColors.textSecondary.withValues(alpha: 0.14);

  static Color state(String s) => switch (s) {
    'BLOCKED' || 'OVER' => AethColors.semanticError,
    'NEAR' || 'WARN' => AethColors.semanticWarning,
    'RELEASED' => AethColors.accentConnected,
    'OK' => AethColors.semanticSuccess,
    _ => AethColors.textSecondary,
  };
}

/// LTR isolate (U+2066 … U+2069): a number + unit inside an RTL sentence
/// keeps its own order («۲۱۰ MB» never turns into «MB 210»).
String ltr(String s) => '\u2066$s\u2069';

String dmBytes(int b) => ltr(formatBytes(b));

String dmTime(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return ltr('${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}');
}

String dmDay(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return ltr('${d.month}/${d.day}');
}

String dmPeriodName(DmStrings s, DmPeriod p) => switch (p) {
  DmPeriod.daily => s.g('periodDaily'),
  DmPeriod.weekly => s.g('periodWeekly'),
  DmPeriod.monthly => s.g('periodMonthly'),
  DmPeriod.billing => s.g('periodBilling'),
  DmPeriod.custom => s.g('periodCustom'),
};

String dmNetName(DmStrings s, DmNet n) => switch (n) {
  DmNet.any => s.g('anyNetwork'),
  DmNet.mobile => s.g('mobile'),
  DmNet.wifi => s.g('wifi'),
  DmNet.roaming => s.g('roaming'),
  DmNet.ethernet => s.g('ethernet'),
  DmNet.cellular => s.g('cellular'),
  DmNet.unknown => s.g('netUnsupported'),
};

String dmActionName(DmStrings s, DmAction a) => switch (a) {
  DmAction.notify => s.g('actNotify'),
  DmAction.block => s.g('actBlock'),
  DmAction.guide => s.g('actGuide'),
};

/// A rounded progress bar; [pct] may exceed 100 (clamped, red).
class DmProgress extends StatelessWidget {
  const DmProgress({super.key, required this.pct, this.color, this.height = 6});
  final double pct;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final s = dmScale(context);
    final f = (pct / 100).clamp(0.0, 1.0);
    final c =
        color ??
        (pct >= 100
            ? AethColors.semanticError
            : pct >= 75
            ? AethColors.semanticWarning
            : AethColors.semanticSuccess);
    return Semantics(
      value: '${pct.round()}%',
      child: Container(
        height: height * s,
        decoration: BoxDecoration(color: DmPalette.track, borderRadius: BorderRadius.circular(height * s)),
        alignment: AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: f,
          child: Container(
            decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(height * s)),
          ),
        ),
      ),
    );
  }
}

/// A state chip: dot + text (state is never colour-only).
class DmChip extends StatelessWidget {
  const DmChip(this.label, {super.key, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final s = dmScale(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 3 * s),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10 * s)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6 * s,
            height: 6 * s,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          SizedBox(width: 5 * s),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: dmText(context, 10, w: FontWeight.w600, color: AethColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Caption over a value (value LTR: numbers never mirror).
class DmStat extends StatelessWidget {
  const DmStat(this.caption, this.value, {super.key, this.dot, this.big = false});
  final String caption;
  final String value;
  final Color? dot;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final s = dmScale(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dot != null) ...[
              Container(
                width: 7 * s,
                height: 7 * s,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              SizedBox(width: 5 * s),
            ],
            Flexible(
              child: Text(
                caption,
                overflow: TextOverflow.ellipsis,
                style: dmText(context, 10, color: AethColors.textSecondary),
              ),
            ),
          ],
        ),
        SizedBox(height: 4 * s),
        Text(
          value,
          textDirection: TextDirection.ltr,
          style: dmText(context, big ? 20 : 14, w: FontWeight.w700),
        ),
      ],
    );
  }
}

class DmNote extends StatelessWidget {
  const DmNote(this.text, {super.key, this.icon, this.color});
  final String text;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final s = dmScale(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 5 * s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon ?? Icons.info_outline_rounded, size: 14 * s, color: color ?? AethColors.textSecondary),
          SizedBox(width: 6 * s),
          Expanded(
            child: Text(text, style: dmText(context, 10.5, color: color ?? AethColors.textSecondary, height: 1.6)),
          ),
        ],
      ),
    );
  }
}

/// A small pill button (secondary actions inside cards).
class DmPillButton extends StatelessWidget {
  const DmPillButton(this.label, {super.key, required this.onTap, this.keyId, this.danger = false});
  final String label;
  final VoidCallback onTap;
  final String? keyId;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final s = dmScale(context);
    return Semantics(
      button: true,
      child: GestureDetector(
        key: keyId == null ? null : ValueKey('dm-$keyId'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: 32 * s),
          padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 7 * s),
          decoration: BoxDecoration(
            color: danger ? AethColors.semanticError.withValues(alpha: 0.12) : AethColors.accentContainer,
            borderRadius: BorderRadius.circular(12 * s),
            border: Border.all(color: danger ? AethColors.semanticError.withValues(alpha: 0.4) : AethColors.accentBorder, width: 0.8),
          ),
          child: Text(
            label,
            style: dmText(context, 11, w: FontWeight.w600, color: danger ? AethColors.semanticError : AethColors.accentInk),
          ),
        ),
      ),
    );
  }
}

/// Stacked daily bars: Mobile (bottom) + Wi-Fi (top), LTR time axis, with
/// a text legend; tapping a bar shows its day and both values.
class DmStackedBars extends StatefulWidget {
  const DmStackedBars({super.key, required this.days, required this.mobileLabel, this.wifiLabel, this.height = 150, this.marks = const {}});
  final List<DmUsage> days;
  final String mobileLabel;

  /// null = a single series (no Wi-Fi legend).
  final String? wifiLabel;
  final double height;

  /// Indexes drawn with a marker (spikes).
  final Set<int> marks;

  @override
  State<DmStackedBars> createState() => _DmStackedBarsState();
}

class _DmStackedBarsState extends State<DmStackedBars> {
  int? _sel;

  @override
  Widget build(BuildContext context) {
    final s = dmScale(context);
    final d = widget.days;
    final max = d.fold<int>(0, (a, b) => b.total > a ? b.total : a);
    final sel = _sel != null && _sel! < d.length ? d[_sel!] : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12 * s,
          runSpacing: 4 * s,
          children: [
            DmStat(widget.mobileLabel, dmBytes(sel?.mobile ?? d.fold<int>(0, (a, b) => a + b.mobile)), dot: DmPalette.mobile),
            if (widget.wifiLabel != null) DmStat(widget.wifiLabel!, dmBytes(sel?.wifi ?? d.fold<int>(0, (a, b) => a + b.wifi)), dot: DmPalette.wifi),
            if (sel != null) DmStat(' ', dmDay(sel.t)),
          ],
        ),
        SizedBox(height: 10 * s),
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            height: widget.height * s,
            child: LayoutBuilder(
              builder: (context, c) {
                final n = d.isEmpty ? 1 : d.length;
                final slot = c.maxWidth / n;
                return GestureDetector(
                  onTapDown: (e) => setState(() {
                    final i = (e.localPosition.dx / slot).floor().clamp(0, n - 1);
                    _sel = _sel == i ? null : i;
                  }),
                  child: CustomPaint(
                    size: Size(c.maxWidth, c.maxHeight),
                    painter: _BarsPainter(d, max, _sel, widget.marks, DmPalette.mobile, DmPalette.wifi, DmPalette.track, AethColors.semanticWarning),
                  ),
                );
              },
            ),
          ),
        ),
        if (d.length >= 2)
          Directionality(
            textDirection: TextDirection.ltr,
            child: Padding(
              padding: EdgeInsets.only(top: 4 * s),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(dmDay(d.first.t), style: dmText(context, 9, color: AethColors.textSecondary)),
                  Text(dmDay(d.last.t), style: dmText(context, 9, color: AethColors.textSecondary)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.d, this.max, this.sel, this.marks, this.mobile, this.wifi, this.track, this.mark);
  final List<DmUsage> d;
  final int max;
  final int? sel;
  final Set<int> marks;
  final Color mobile;
  final Color wifi;
  final Color track;
  final Color mark;

  @override
  void paint(Canvas canvas, Size size) {
    final n = d.isEmpty ? 1 : d.length;
    final slot = size.width / n;
    final w = (slot * 0.62).clamp(1.0, 18.0);
    final top = size.height - 6;
    canvas.drawLine(
      Offset(0, top),
      Offset(size.width, top),
      Paint()
        ..color = track
        ..strokeWidth = 1,
    );
    if (max <= 0) return;
    for (var i = 0; i < d.length; i++) {
      final x = slot * i + (slot - w) / 2;
      final hm = top * d[i].mobile / max;
      final hw = top * d[i].wifi / max;
      final dim = sel != null && sel != i;
      final r = Radius.circular(w / 3);
      if (hm > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(Rect.fromLTWH(x, top - hm, w, hm), topLeft: hw > 0 ? Radius.zero : r, topRight: hw > 0 ? Radius.zero : r),
          Paint()..color = mobile.withValues(alpha: dim ? 0.35 : 1),
        );
      }
      if (hw > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(Rect.fromLTWH(x, top - hm - hw, w, hw), topLeft: r, topRight: r),
          Paint()..color = wifi.withValues(alpha: dim ? 0.35 : 1),
        );
      }
      if (marks.contains(i)) {
        canvas.drawCircle(Offset(x + w / 2, (top - hm - hw - 6).clamp(3.0, top)), 2.6, Paint()..color = mark);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BarsPainter o) => o.d != d || o.max != max || o.sel != sel || o.mobile != mobile || o.wifi != wifi;
}

/// Owner round 2 — one bar split Mobile | Wi-Fi with its legend: the share
/// of each network at a glance.
class DmSplitBar extends StatelessWidget {
  const DmSplitBar({super.key, required this.mobile, required this.wifi, required this.mobileLabel, required this.wifiLabel});
  final int mobile;
  final int wifi;
  final String mobileLabel;
  final String wifiLabel;

  @override
  Widget build(BuildContext context) {
    final s = dmScale(context);
    final total = mobile + wifi;
    final fm = total <= 0 ? 0.0 : mobile / total;
    Widget legend(Color c, String label, int v) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 8 * s, height: 8 * s, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        SizedBox(width: 5 * s),
        Flexible(
          child: Text('$label · ${dmBytes(v)}', overflow: TextOverflow.ellipsis, style: dmText(context, 10.5, color: AethColors.textSecondary)),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6 * s),
          child: SizedBox(
            height: 10 * s,
            child: total <= 0
                ? ColoredBox(color: DmPalette.track)
                : Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(
                      children: [
                        if (mobile > 0) Expanded(flex: (fm * 1000).round().clamp(1, 1000), child: ColoredBox(color: DmPalette.mobile)),
                        if (wifi > 0) Expanded(flex: ((1 - fm) * 1000).round().clamp(1, 1000), child: ColoredBox(color: DmPalette.wifi)),
                      ],
                    ),
                  ),
          ),
        ),
        SizedBox(height: 6 * s),
        Wrap(
          spacing: 14 * s,
          runSpacing: 4 * s,
          children: [legend(DmPalette.mobile, mobileLabel, mobile), legend(DmPalette.wifi, wifiLabel, wifi)],
        ),
      ],
    );
  }
}
