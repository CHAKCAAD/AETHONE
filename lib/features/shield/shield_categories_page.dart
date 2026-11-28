/// Family Shield — content categories (level 4) of the active profile.
/// Every category is visible to the parent; malware / phishing (level 1)
/// are shown as always on and can not be switched; kids-safe is the
/// positive list (never blocks).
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

class ShieldCategoriesPage extends StatefulWidget {
  const ShieldCategoriesPage({super.key, required this.store, required this.controller});

  final ConnectionStore store;
  final ShieldController controller;

  @override
  State<ShieldCategoriesPage> createState() => _ShieldCategoriesPageState();
}

class _ShieldCategoriesPageState extends State<ShieldCategoriesPage> {
  ShieldController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _set(ShieldProfileView p, String cat, bool on) async {
    final t = AppStrings.of(context);
    final a = await _c.setCategory(shieldUnlocker(context, _c, widget.store), p.id, cat, on);
    if (mounted) shieldToast(context, shieldAnswerText(t, a));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return SubPageFrame(
      store: widget.store,
      title: t.fsNavCategories,
      icon: AppAssets.iconCategory,
      subtitle: t.fsCatNote,
      children: () => _body(t),
    );
  }

  List<Widget> _body(AppStrings t) {
    final p = _c.activeProfile;
    if (p == null) return [ShieldNote(t.fsNoProfileFirst)];
    const blocking = ShieldCategoryKeys.blocking;
    return [
      SubSectionCard(
        child: Column(
          children: [
            for (final c in ShieldCategoryKeys.mandatory) ...[
              _MandatoryRow(category: c),
              const SubSectionDivider(),
            ],
            for (var i = 0; i < blocking.length; i++) ...[
              if (i > 0) const SubSectionDivider(),
              SettingToggleRow(
                keyId: 'shield-cat-${blocking[i]}',
                title: t.fsCategory(blocking[i]),
                value: p.categoryOn(blocking[i]),
                onChanged: (v) => _set(p, blocking[i], v),
              ),
            ],
          ],
        ),
      ),
      const SubSectionGap.betweenRows(),
      SubSectionCard(
        child: SettingToggleRow(
          keyId: 'shield-cat-kids_safe',
          icon: AppAssets.iconTickCircle,
          title: t.fsCategory('kids_safe'),
          description: t.fsCatKidsSafeDesc,
          value: p.categoryOn('kids_safe'),
          onChanged: (v) => _set(p, 'kids_safe', v),
        ),
      ),
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconFilter5, title: t.fsPriorityTitle),
      const SubSectionGap.headingToCard(),
      const ShieldPriorityCard(highlight: 4),
    ];
  }
}

class _MandatoryRow extends StatelessWidget {
  const _MandatoryRow({required this.category});

  final String category;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 9 * s),
        child: Row(
          key: ValueKey('shield-cat-$category'),
          children: [
            Expanded(child: ShieldText(t.fsCategory(category), bold: true, size: 13)),
            SvgGlyph(asset: AppAssets.iconLock1, size: 15 * s, color: AethColors.accentConnected),
            SizedBox(width: 6 * s),
            ShieldText(t.fsCatMandatory, secondary: true, size: 11),
          ],
        ),
      ),
    );
  }
}
