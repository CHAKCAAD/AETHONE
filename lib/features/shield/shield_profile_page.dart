/// Family Shield — age-profile selection. The five presets are PRODUCT
/// presets (AgePreset.kt), not official ratings; every category stays
/// visible and editable afterwards. Creating / switching / resetting /
/// deleting a profile is gated by the parent session.
library;

import 'package:flutter/material.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../shield/shield_client.dart';
import '../../shield/shield_controller.dart';
import '../../shield/shield_models.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import 'shield_widgets.dart';

class ShieldProfilePage extends StatefulWidget {
  const ShieldProfilePage({super.key, required this.store, required this.controller, this.onboarding = false});

  final ConnectionStore store;
  final ShieldController controller;

  /// onboarding: create + activate, then return
  final bool onboarding;

  @override
  State<ShieldProfilePage> createState() => _ShieldProfilePageState();
}

class _ShieldProfilePageState extends State<ShieldProfilePage> {
  late String _preset = widget.controller.activeProfile?.preset ?? 'child';
  String _name = '';
  bool _busy = false;

  ShieldController get _c => widget.controller;
  ShieldUnlock get _unlock => shieldUnlocker(context, _c, widget.store);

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

  Future<void> _run(Future<ShieldAnswer> Function() op, {bool popOnOk = false}) async {
    final t = AppStrings.of(context);
    setState(() => _busy = true);
    final a = await op();
    if (!mounted) return;
    setState(() => _busy = false);
    shieldToast(context, shieldAnswerText(t, a));
    if (popOnOk && a.ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return SubPageFrame(
      store: widget.store,
      title: t.fsNavProfiles,
      icon: AppAssets.iconProfile1,
      subtitle: t.fsPresetNote,
      children: () => _body(t),
    );
  }

  List<Widget> _body(AppStrings t) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final active = _c.activeProfile;
    return [
      SubSectionHeading(icon: AppAssets.iconCategory, title: t.fsPresetPick),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          children: [
            for (var i = 0; i < ShieldPresets.keys.length; i++) ...[
              if (i > 0) const SubSectionDivider(),
              _PresetRow(
                preset: ShieldPresets.keys[i],
                selected: _preset == ShieldPresets.keys[i],
                onTap: () => setState(() => _preset = ShieldPresets.keys[i]),
              ),
            ],
          ],
        ),
      ),
      const SubSectionGap.betweenRows(),
      SubSectionCard(
        child: SettingField(
          keyId: 'shield-profile-name',
          label: t.fsProfileName,
          hint: t.fsProfileNameHint,
          initial: _name,
          onChanged: (v) => _name = v,
        ),
      ),
      const SubSectionGap.betweenRows(),
      SettingActionButton(
        keyId: 'shield-profile-create',
        label: t.fsProfileCreate,
        busy: _busy,
        onTap: () => _run(() => _c.createAndActivate(_unlock, _preset, _name.trim()), popOnOk: widget.onboarding),
      ),
      if (!widget.onboarding && active != null) ...[
        SizedBox(height: 10 * s),
        Center(
          child: ShieldSmallButton(
            key: const ValueKey('shield-profile-reset'),
            label: t.fsProfileReset,
            icon: AppAssets.iconRedo,
            onTap: _busy ? null : () => _run(() => _c.resetToPreset(_unlock, active.id, _preset)),
          ),
        ),
      ],
      if (!widget.onboarding) ...[
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconProfile1, title: t.fsProfilesList),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: _c.profiles.isEmpty
              ? ShieldText(t.fsProfileEmpty, secondary: true)
              : Column(
                  children: [
                    for (var i = 0; i < _c.profiles.length; i++) ...[
                      if (i > 0) const SubSectionDivider(),
                      _ProfileRow(
                        profile: _c.profiles[i],
                        active: _c.profiles[i].id == _c.activeProfileId,
                        onUse: () => _run(() => _c.switchProfile(_unlock, _c.profiles[i].id)),
                        onDelete: () => _run(() => _c.deleteProfile(_unlock, _c.profiles[i].id)),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    ];
  }
}

class _PresetRow extends StatelessWidget {
  const _PresetRow({required this.preset, required this.selected, required this.onTap});

  final String preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return GestureDetector(
      key: ValueKey('shield-preset-$preset'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Directionality(
        textDirection: appContentDirection(context),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ShieldText(t.fsPreset(preset), bold: true, size: 13),
                  SizedBox(height: 2 * s),
                  ShieldText(t.fsPresetDesc(preset), secondary: true, size: 10.5),
                ],
              ),
            ),
            SizedBox(width: 10 * s),
            SvgGlyph(
              asset: selected ? AppAssets.iconTickCircle : AppAssets.iconShield1,
              size: 20 * s,
              color: selected ? AethColors.accentConnected : AethSurface.inkSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({required this.profile, required this.active, required this.onUse, required this.onDelete});

  final ShieldProfileView profile;
  final bool active;
  final VoidCallback onUse;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Row(
        key: ValueKey('shield-profile-${profile.id}'),
        children: [
          SettingsIconBox(
            asset: AppAssets.iconProfile1,
            size: 34 * s,
            glyph: 18 * s,
            glyphColor: active ? AethColors.accentConnected : AethSurface.inkSecondary,
          ),
          SizedBox(width: 10 * s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShieldText(profile.name.isEmpty ? t.fsPreset(profile.preset) : profile.name, bold: true, size: 12.5),
                ShieldText(t.fsPreset(profile.preset), secondary: true, size: 10.5),
              ],
            ),
          ),
          if (active)
            ShieldText(t.fsProfileActive, size: 11)
          else ...[
            ShieldSmallButton(label: t.fsProfileUse, onTap: onUse),
            SizedBox(width: 6 * s),
            ShieldSmallButton(label: t.fsProfileDelete, icon: AppAssets.iconDelete1, danger: true, onTap: onDelete),
          ],
        ],
      ),
    );
  }
}
