/// Pro mode — the small control vocabulary its pages share, built from the
/// settings family (same card, type scale, icon chips and accent):
///
///  * [ProItem] — one setting: title + risk tag (+ an inline switch or
///    stepper), a one-line «what / when» description, the control, and a
///    meta line: the default, the real core flag in a code chip, where it
///    applies (amber when the current protocol does not use it) and an
///    inline error;
///  * [ProStepper] (step-aware −/value/+), [ProTextField] (LTR for
///    technical values, external resets flow in, optional masking),
///    [ProChips] (multi-select, ordered by tap), [ProNote] (info / warning
///    card), [ProCountBadge], [ProFlagChip], [ProRiskTag].
library;

import 'package:flutter/material.dart';

import '../../core/app_assets.dart';
import '../../core/motion.dart';
import '../../core/design_tokens.dart';
import '../../l10n/app_strings.dart';
import 'core_pro_registry.dart';
import 'settings_controls.dart';

double _scale(BuildContext context) =>
    MediaQuery.sizeOf(context).width / AethGeometry.refWidth;

/// The real core flag / variable — always LTR, code-chip look.
class ProFlagChip extends StatelessWidget {
  const ProFlagChip(this.flag, {super.key});

  final String flag;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 6 * s, vertical: 1.5 * s),
        decoration: BoxDecoration(
          color: AethColors.sheetDescCard,
          borderRadius: BorderRadius.circular(6 * s),
          border: Border.all(color: AethColors.hairline),
        ),
        child: Text(
          flag,
          style: TextStyle(
            fontFamily: 'IRANYekanX',
            fontWeight: FontWeight.w500,
            fontSize: 10 * s,
            height: 1.4,
            letterSpacing: 0.2,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: AethColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// Safe / Advanced / Risky — never colour-only (the word is the tag).
class ProRiskTag extends StatelessWidget {
  const ProRiskTag(this.risk, {super.key});

  final ProRisk risk;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    final strings = AppStrings.of(context);
    final (label, fg) = switch (risk) {
      ProRisk.safe => (strings.pro('riskSafe'), AethColors.semanticSuccess),
      ProRisk.advanced => (strings.pro('riskAdvanced'), AethColors.semanticWarning),
      ProRisk.risky => (strings.pro('riskRisky'), AethColors.semanticError),
    };
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 6 * s, vertical: 1 * s),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20 * s),
        border: Border.all(color: fg.withValues(alpha: 0.45), width: 0.8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'IRANYekanX',
          fontWeight: FontWeight.w600,
          fontSize: 9.5 * s,
          height: 1.4,
          color: fg,
        ),
      ),
    );
  }
}

/// A small accent count («3»), or nothing for 0.
class ProCountBadge extends StatelessWidget {
  const ProCountBadge(this.count, {super.key, this.semanticLabel});

  final int count;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final s = _scale(context);
    return Semantics(
      label: semanticLabel,
      child: Container(
        constraints: BoxConstraints(minWidth: 20 * s),
        height: 20 * s,
        padding: EdgeInsets.symmetric(horizontal: 6 * s),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AethColors.accentContainer,
          borderRadius: BorderRadius.circular(10 * s),
          border: Border.all(color: AethColors.accentBorder),
        ),
        child: Text(
          '$count',
          style: TextStyle(
            fontFamily: 'IRANYekanX',
            fontWeight: FontWeight.w700,
            fontSize: 11 * s,
            height: 1.2,
            color: AethColors.accentInk,
          ),
        ),
      ),
    );
  }
}

/// An inline note card: information (accent) or a warning (amber / red).
class ProNote extends StatelessWidget {
  const ProNote(this.text, {super.key, this.tone = ProNoteTone.info});

  final String text;
  final ProNoteTone tone;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    final color = switch (tone) {
      ProNoteTone.info => AethColors.accentConnected,
      ProNoteTone.warn => AethColors.semanticWarning,
      ProNoteTone.danger => AethColors.semanticError,
    };
    return Directionality(
      textDirection: appContentDirection(context),
      child: Container(
        padding: EdgeInsets.all(12 * s),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14 * s),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SvgGlyph(
              asset: tone == ProNoteTone.info
                  ? AppAssets.iconInformationCircle
                  : AppAssets.iconDangerTriangle,
              size: 16 * s,
              color: color,
            ),
            SizedBox(width: 8 * s),
            Expanded(
              child: Text(
                text,
                style: settingsDescStyle(s).copyWith(
                  color: AethColors.textPrimary.withValues(alpha: 0.85),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum ProNoteTone { info, warn, danger }

/// One setting, the Pro way.
class ProItem extends StatelessWidget {
  const ProItem({
    super.key,
    required this.spec,
    required this.ctx,
    this.titleOverride,
    this.descOverride,
    this.defaultText,
    this.trailing,
    this.below,
    this.error,
    this.flagOverride,
  });

  final ProSpec spec;
  final ProContext ctx;
  final String? titleOverride;
  final String? descOverride;
  final String? defaultText;
  final Widget? trailing;
  final Widget? below;

  /// The inline validation message (null = valid).
  final String? error;
  final String? flagOverride;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    final strings = AppStrings.of(context);
    final scope = proScopeLabel(strings, spec.scope);
    final inactive = scope != null && !ctx.active(spec.scope);
    final desc = descOverride ?? spec.desc?.call(strings);
    final meta = <Widget>[
      if (defaultText != null)
        Text(
          strings.proN('default', defaultText!),
          style: settingsDescStyle(s).copyWith(fontSize: 10 * s),
        ),
      ProFlagChip(flagOverride ?? spec.flag),
      if (scope != null)
        Text(
          inactive ? '$scope • ${strings.pro('notActiveNow')}' : scope,
          style: settingsDescStyle(s).copyWith(
            fontSize: 10 * s,
            color: inactive ? AethColors.semanticWarning : null,
          ),
        ),
    ];
    return Directionality(
      textDirection: appContentDirection(context),
      child: Column(
        key: ValueKey('pro-item-${spec.id}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6 * s,
                      runSpacing: 4 * s,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          titleOverride ?? spec.title(strings),
                          style: settingsTitleStyle(s),
                        ),
                        if (spec.risk != ProRisk.safe) ProRiskTag(spec.risk),
                      ],
                    ),
                    if (desc != null && desc.isNotEmpty) ...[
                      SizedBox(height: 2 * s),
                      Text(desc, style: settingsDescStyle(s)),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                SizedBox(width: SettingsMetrics.md * s),
                trailing!,
              ],
            ],
          ),
          if (below != null) ...[SizedBox(height: 10 * s), below!],
          if (error != null) ...[
            SizedBox(height: 6 * s),
            Text(
              '$error • ${strings.pro('notSent')}',
              key: ValueKey('pro-error-${spec.id}'),
              style: settingsDescStyle(s).copyWith(
                color: AethColors.semanticError,
              ),
            ),
          ],
          SizedBox(height: 6 * s),
          Wrap(
            spacing: 8 * s,
            runSpacing: 4 * s,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: meta,
          ),
        ],
      ),
    );
  }
}

/// −/value/+ with a step and a formatted value (LATIN digits).
class ProStepper extends StatelessWidget {
  const ProStepper({
    super.key,
    required this.keyId,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.step = 1,
    this.label,
  });

  final String keyId;
  final int value;
  final int min;
  final int max;
  final int step;
  final ValueChanged<int> onChanged;

  /// The shown value (e.g. «30 s», «Auto»); default the bare number.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    // The value reads in the app's language («15 ثانیه» in fa), while the
    // −/+ cluster itself keeps a fixed left-to-right order.
    final valueDir = appContentDirection(context);
    Widget button(String asset, bool enabled, int next, String id) =>
        Semantics(
          button: true,
          enabled: enabled,
          child: GestureDetector(
            key: ValueKey('step-$id-$keyId'),
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? () => onChanged(next.clamp(min, max)) : null,
            child: Container(
              width: 34 * s,
              height: 34 * s,
              decoration: BoxDecoration(
                color: AethColors.sheetDescCard,
                borderRadius:
                    BorderRadius.circular(SettingsMetrics.iconRadius * s),
                border: Border.all(color: AethColors.hairline),
              ),
              child: Center(
                child: SvgGlyph(
                  asset: asset,
                  size: 15 * s,
                  color: enabled
                      ? AethColors.textPrimary
                      : AethColors.textSecondary.withValues(alpha: 0.5),
                ),
              ),
            ),
          ),
        );
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(AppAssets.iconMinus, value > min, value - step, 'minus'),
          SizedBox(
            width: 76 * s,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label ?? '$value',
                key: ValueKey('step-value-$keyId'),
                textAlign: TextAlign.center,
                textDirection: valueDir,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 13 * s,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: AethColors.textPrimary,
                ),
              ),
            ),
          ),
          button(AppAssets.iconAdd, value < max, value + step, 'plus'),
        ],
      ),
      ),
    );
  }
}

/// A text field for technical values: LTR always (an address or a cipher
/// list reads left to right in every locale), an external reset flows in,
/// optional masking with a Show toggle.
class ProTextField extends StatefulWidget {
  const ProTextField({
    super.key,
    required this.keyId,
    required this.value,
    required this.onChanged,
    this.hint = '',
    this.obscure = false,
    this.maxLines = 1,
    this.invalid = false,
    this.ltr = true,
  });

  final String keyId;
  final String value;
  final ValueChanged<String> onChanged;
  final String hint;
  final bool obscure;
  final int maxLines;
  final bool invalid;
  final bool ltr;

  @override
  State<ProTextField> createState() => _ProTextFieldState();
}

class _ProTextFieldState extends State<ProTextField> {
  late final TextEditingController _c =
      TextEditingController(text: widget.value);
  late String _emitted = widget.value;
  bool _shown = false;

  @override
  void didUpdateWidget(ProTextField old) {
    super.didUpdateWidget(old);
    // A value that did not come from this field (reset / preset / undo).
    if (widget.value != _emitted && widget.value != _c.text) {
      _c.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
      _emitted = widget.value;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    final strings = AppStrings.of(context);
    OutlineInputBorder border(Color? c) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(12 * s),
          borderSide: c == null ? BorderSide.none : BorderSide(color: c),
        );
    final style = TextStyle(
      fontFamily: 'IRANYekanX',
      fontWeight: FontWeight.w400,
      fontSize: 12 * s,
      color: AethColors.textPrimary,
    );
    return TextField(
      key: ValueKey('field-${widget.keyId}'),
      controller: _c,
      onChanged: (v) {
        _emitted = v;
        widget.onChanged(v);
      },
      obscureText: widget.obscure && !_shown,
      maxLines: widget.obscure ? 1 : widget.maxLines,
      minLines: 1,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType:
          widget.maxLines > 1 ? TextInputType.multiline : TextInputType.text,
      textDirection: widget.ltr ? TextDirection.ltr : null,
      style: style,
      decoration: InputDecoration(
        isDense: true,
        hintText: widget.hint,
        hintTextDirection: widget.ltr ? TextDirection.ltr : null,
        hintStyle: style.copyWith(color: AethColors.textSecondary),
        filled: true,
        fillColor: AethColors.sheetDescCard,
        contentPadding:
            EdgeInsets.symmetric(horizontal: 12 * s, vertical: 10 * s),
        border: border(null),
        enabledBorder: border(widget.invalid ? AethColors.semanticError : null),
        focusedBorder: border(
          widget.invalid ? AethColors.semanticError : AethColors.accentConnected,
        ),
        suffixIcon: widget.obscure
            ? GestureDetector(
                key: ValueKey('field-show-${widget.keyId}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _shown = !_shown),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10 * s),
                  child: Center(
                    widthFactor: 1,
                    child: Text(
                      _shown ? strings.pro('previewHide') : strings.pro('previewShow'),
                      style: style.copyWith(
                        fontSize: 11 * s,
                        color: AethColors.accentConnected,
                      ),
                    ),
                  ),
                ),
              )
            : null,
      ),
    );
  }
}

/// Multi-select chips; [selected] keeps the user's tap order.
class ProChips extends StatelessWidget {
  const ProChips({
    super.key,
    required this.keyId,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.ordered = false,
  });

  final String keyId;
  final List<String> options;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  /// Shows the pick position (1, 2, 3) on each selected chip.
  final bool ordered;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Wrap(
        spacing: 8 * s,
        runSpacing: 8 * s,
        children: [
          for (final o in options)
            Builder(builder: (context) {
              final at = selected.indexOf(o);
              final on = at >= 0;
              return Semantics(
                button: true,
                selected: on,
                child: GestureDetector(
                  key: ValueKey('chip-$keyId-$o'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(
                    on ? ([...selected]..remove(o)) : [...selected, o],
                  ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: EdgeInsets.symmetric(
                      horizontal: 12 * s,
                      vertical: 7 * s,
                    ),
                    decoration: BoxDecoration(
                      color: on
                          ? AethColors.accentContainer
                          : AethColors.sheetDescCard,
                      borderRadius: BorderRadius.circular(20 * s),
                      border: Border.all(
                        color: on
                            ? AethColors.accentBorder
                            : AethColors.hairline,
                      ),
                    ),
                    child: Text(
                      on && ordered ? '${at + 1}  $o' : o,
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                        fontSize: 12 * s,
                        color: on
                            ? AethColors.accentInk
                            : AethColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

/// A quiet secondary button (reset section, back to Chrome default).
class ProQuietButton extends StatelessWidget {
  const ProQuietButton({
    super.key,
    required this.keyId,
    required this.label,
    required this.onTap,
    this.icon = AppAssets.iconRedo,
    this.danger = false,
  });

  final String keyId;
  final String label;
  final VoidCallback? onTap;
  final String icon;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    final enabled = onTap != null;
    final fg = !enabled
        ? AethColors.textSecondary.withValues(alpha: 0.55)
        : danger
            ? AethColors.semanticError
            : AethColors.textPrimary;
    return Semantics(
      button: true,
      enabled: enabled,
      child: GestureDetector(
        key: ValueKey('action-$keyId'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: 44 * s),
          padding: EdgeInsets.symmetric(horizontal: 14 * s, vertical: 10 * s),
          decoration: BoxDecoration(
            color: AethColors.sheetDescCard,
            borderRadius: BorderRadius.circular(14 * s),
            border: Border.all(
              color: danger && enabled
                  ? AethColors.semanticError.withValues(alpha: 0.4)
                  : AethColors.hairline,
            ),
          ),
          child: Directionality(
            textDirection: appContentDirection(context),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SvgGlyph(asset: icon, size: 15 * s, color: fg),
                SizedBox(width: 8 * s),
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5 * s,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
