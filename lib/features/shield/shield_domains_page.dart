/// Family Shield — domain rules of the active profile: the parent's
/// LOCKED blocklist (level 2, never overridden) and the allowlist
/// (level 5, overrides age categories only). Values are normalized and
/// validated by native (ProfileManager.addRule); errors come back as codes.
library;

import 'package:flutter/material.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../shield/shield_controller.dart';
import '../../shield/shield_models.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import 'shield_widgets.dart';

class ShieldDomainsPage extends StatefulWidget {
  const ShieldDomainsPage({super.key, required this.store, required this.controller});

  final ConnectionStore store;
  final ShieldController controller;

  @override
  State<ShieldDomainsPage> createState() => _ShieldDomainsPageState();
}

class _ShieldDomainsPageState extends State<ShieldDomainsPage> {
  ShieldController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    _c.loadRules();
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return SubPageFrame(
      store: widget.store,
      title: t.fsNavDomains,
      icon: AppAssets.iconWebsite,
      children: () => _body(t),
    );
  }

  List<Widget> _body(AppStrings t) {
    if (_c.activeProfile == null) return [ShieldNote(t.fsNoProfileFirst)];
    return [
      for (final action in const ['block', 'allow']) ...[
        SubSectionHeading(
          icon: action == 'block' ? AppAssets.iconShieldCross : AppAssets.iconShieldTick,
          title: action == 'block' ? t.fsDomBlockTitle : t.fsDomAllowTitle,
        ),
        const SubSectionGap.headingToCard(),
        ShieldNote(action == 'block' ? t.fsDomBlockNote : t.fsDomAllowNote),
        const SubSectionGap.betweenRows(),
        _RuleSection(
          key: ValueKey('shield-rules-$action'),
          action: action,
          controller: _c,
          store: widget.store,
        ),
        const SubSectionGap.cardToHeading(),
      ],
      const ShieldPriorityCard(highlight: 2),
    ];
  }
}

class _RuleSection extends StatefulWidget {
  const _RuleSection({super.key, required this.action, required this.controller, required this.store});

  final String action;
  final ShieldController controller;
  final ConnectionStore store;

  @override
  State<_RuleSection> createState() => _RuleSectionState();
}

class _RuleSectionState extends State<_RuleSection> {
  String _kind = 'root';
  final _value = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final t = AppStrings.of(context);
    final v = _value.text.trim();
    if (v.isEmpty || _busy) return;
    setState(() => _busy = true);
    final c = widget.controller;
    final a = await c.addRule(shieldUnlocker(context, c, widget.store), _kind, v, widget.action);
    if (!mounted) return;
    setState(() => _busy = false);
    if (a.ok) _value.clear();
    shieldToast(context, shieldAnswerText(t, a));
  }

  Future<void> _remove(ShieldRuleView r) async {
    final t = AppStrings.of(context);
    final c = widget.controller;
    final a = await c.removeRule(shieldUnlocker(context, c, widget.store), r.id);
    if (mounted) shieldToast(context, shieldAnswerText(t, a));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final rules = [
      for (final r in widget.controller.rules)
        if (r.action == widget.action) r,
    ];
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12 * s),
      borderSide: BorderSide.none,
    );
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingLabel(t.fsDomValue),
          SizedBox(height: 8 * s),
          TextField(
            key: ValueKey('field-shield-rule-${widget.action}'),
            controller: _value,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.url,
            autocorrect: false,
            onSubmitted: (_) => _add(),
            style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 12.5 * s, color: AethColors.textPrimary),
            decoration: InputDecoration(
              hintText: t.fsDomHint,
              hintStyle: TextStyle(fontFamily: 'IRANYekanX', fontSize: 12 * s, color: AethColors.textSecondary),
              filled: true,
              fillColor: AethColors.sheetDescCard,
              contentPadding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 10 * s),
              border: border,
              enabledBorder: border,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12 * s),
                borderSide: const BorderSide(color: AethColors.accentConnected),
              ),
            ),
          ),
          SizedBox(height: 10 * s),
          SettingPills<String>(
            keyId: 'shield-kind-${widget.action}',
            options: [for (final k in const ['root', 'exact', 'wildcard', 'cidr']) (k, t.fsKind(k))],
            selected: _kind,
            onSelect: (k) => setState(() => _kind = k),
          ),
          SizedBox(height: 12 * s),
          SettingActionButton(
            keyId: 'shield-rule-add-${widget.action}',
            label: t.fsDomAdd,
            busy: _busy,
            onTap: _add,
          ),
          const SubSectionDivider(),
          if (rules.isEmpty)
            ShieldText(t.fsDomEmpty, secondary: true)
          else
            for (var i = 0; i < rules.length; i++) ...[
              if (i > 0) SizedBox(height: 8 * s),
              Directionality(
                textDirection: appContentDirection(context),
                child: Row(
                  key: ValueKey('shield-rule-${rules[i].id}'),
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            rules[i].kind == 'wildcard' ? '*.${rules[i].value}' : rules[i].value,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                              fontFamily: 'IRANYekanX',
                              fontWeight: FontWeight.w600,
                              fontSize: 12.5 * s,
                              color: AethColors.textPrimary,
                            ),
                          ),
                          ShieldText(t.fsKind(rules[i].kind), secondary: true, size: 10.5),
                        ],
                      ),
                    ),
                    ShieldSmallButton(
                      label: t.fsRemove,
                      icon: AppAssets.iconDelete1,
                      danger: true,
                      onTap: () => _remove(rules[i]),
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }
}
