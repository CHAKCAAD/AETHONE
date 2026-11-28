/// Family Shield — protection settings of the active profile: the
/// unknown-domain policy (level 6), optional strict mode (default OFF),
/// domain logging + retention, the per-app exclusion audit (real state from
/// `status`), PIN change and settings export / import.
library;

import 'package:flutter/material.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../l10n/app_strings.dart';
import '../../shield/shield_client.dart';
import '../../shield/shield_controller.dart';
import '../../shield/shield_models.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import 'shield_pin_page.dart';
import 'shield_widgets.dart';

class ShieldSettingsPage extends StatefulWidget {
  const ShieldSettingsPage({super.key, required this.store, required this.controller});

  final ConnectionStore store;
  final ShieldController controller;

  @override
  State<ShieldSettingsPage> createState() => _ShieldSettingsPageState();
}

class _ShieldSettingsPageState extends State<ShieldSettingsPage> {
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

  Future<void> _do(Future<ShieldAnswer> Function() op, {String? okText}) async {
    final t = AppStrings.of(context);
    final a = await op();
    if (mounted) shieldToast(context, a.ok && okText != null ? okText : shieldAnswerText(t, a));
  }

  Future<void> _changePin() async {
    if (!_c.hasSession && !await _unlock()) return;
    if (!mounted) return;
    await shieldPush<bool>(
      context,
      widget.store,
      ShieldPinPage(store: widget.store, controller: _c, mode: ShieldPinMode.change),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return SubPageFrame(
      store: widget.store,
      title: t.fsNavSettings,
      icon: AppAssets.iconSetting,
      children: () => _body(t),
    );
  }

  List<Widget> _body(AppStrings t) {
    final p = _c.activeProfile;
    return [
      if (p == null)
        ShieldNote(t.fsNoProfileFirst)
      else ...[
        SubSectionHeading(icon: AppAssets.iconWebsite, title: t.fsSetUnknown),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingInfoText(t.fsSetUnknownDesc),
              const SubSectionGap.betweenRows(),
              SettingPills<String>(
                keyId: 'shield-unknown',
                options: [('allow', t.fsSetUnknownAllow), ('block', t.fsSetUnknownBlock)],
                selected: p.unknownPolicy,
                onSelect: (v) => _do(() => _c.setUnknownPolicy(_unlock, p.id, v)),
              ),
            ],
          ),
        ),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconShieldStar, title: t.fsSetStrict),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            children: [
              SettingToggleRow(
                keyId: 'shield-strict',
                icon: AppAssets.iconShieldPlus,
                title: t.fsSetStrict,
                description: t.fsSetStrictDesc,
                value: p.strict.enabled,
                onChanged: (v) => _do(() => _c.setStrict(_unlock, p.id, p.strict.copyWith(enabled: v))),
              ),
              if (p.strict.enabled) ...[
                const SubSectionDivider(),
                SettingToggleRow(
                  keyId: 'shield-strict-dot',
                  title: t.fsSetDot,
                  value: p.strict.blockDot,
                  onChanged: (v) => _do(() => _c.setStrict(_unlock, p.id, p.strict.copyWith(blockDot: v))),
                ),
                const SubSectionDivider(),
                SettingToggleRow(
                  keyId: 'shield-strict-quic',
                  title: t.fsSetQuic,
                  value: p.strict.blockQuic,
                  onChanged: (v) => _do(() => _c.setStrict(_unlock, p.id, p.strict.copyWith(blockQuic: v))),
                ),
                const SubSectionDivider(),
                SettingToggleRow(
                  keyId: 'shield-strict-altdns',
                  title: t.fsSetAltDns,
                  value: p.strict.blockAltDns,
                  onChanged: (v) => _do(() => _c.setStrict(_unlock, p.id, p.strict.copyWith(blockAltDns: v))),
                ),
                const SubSectionDivider(),
                SettingToggleRow(
                  keyId: 'shield-strict-directip',
                  title: t.fsSetDirectIp,
                  description: t.fsSetDirectIpDesc,
                  value: p.strict.blockDirectIp,
                  onChanged: (v) => _do(() => _c.setStrict(_unlock, p.id, p.strict.copyWith(blockDirectIp: v))),
                ),
              ],
            ],
          ),
        ),
      ],
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconChart, title: t.fsNavActivity),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingToggleRow(
              keyId: 'shield-logdomains',
              icon: AppAssets.iconWebsite,
              title: t.fsSetLogging,
              description: t.fsSetLoggingDesc,
              value: _c.logDomains,
              onChanged: (v) => _do(() => _c.setLogging(_unlock, logDomains: v)),
            ),
            const SubSectionDivider(),
            SettingLabel(t.fsSetRetention),
            const SubSectionGap.betweenRows(),
            SettingPills<int>(
              keyId: 'shield-retention',
              options: [for (final d in const [7, 30, 90, 365]) (d, t.fsDays(d))],
              selected: _c.retentionDays,
              onSelect: (d) => _do(() => _c.setLogging(_unlock, retentionDays: d)),
            ),
          ],
        ),
      ),
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconFilter5, title: t.fsSetExclusions),
      const SubSectionGap.headingToCard(),
      _ExclusionCard(status: _c.status),
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconLock1, title: t.fsSecurity),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: SettingNavRow(
          keyId: 'shield-change-pin',
          icon: AppAssets.iconPassword1,
          title: t.fsSetChangePin,
          description: t.fsSetChangePinDesc,
          onTap: _changePin,
        ),
      ),
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconDownload, title: t.fsSetBackup),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingInfoText(t.fsSetBackupNote),
            const SubSectionGap.betweenRows(),
            SettingNavRow(
              keyId: 'shield-export',
              icon: AppAssets.iconUpload,
              title: t.fsSetExport,
              onTap: () => _do(() => _c.client.settingsExport(), okText: t.fsSetExported),
            ),
            const SubSectionDivider(),
            SettingNavRow(
              keyId: 'shield-import',
              icon: AppAssets.iconDownload,
              title: t.fsSetImport,
              onTap: () => _do(() => _c.settingsImport(_unlock), okText: t.fsSetImported),
            ),
          ],
        ),
      ),
    ];
  }
}

/// The per-app tunneling exclusions as the native status reports them.
class _ExclusionCard extends StatelessWidget {
  const _ExclusionCard({required this.status});

  final ShieldStatusView status;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final apps = [
      for (final a in status.excludedApps)
        if (a.state != 'self-excluded-loop-prevention') a,
    ];
    final allMode = status.exclusionMode == 'allow';
    return SubSectionCard(
      key: const ValueKey('shield-exclusions'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (allMode) ...[
            ShieldNote(t.fsSetExclusionsAll, icon: AppAssets.iconDangerTriangle),
            const SubSectionGap.betweenRows(),
          ],
          if (apps.isEmpty && !allMode)
            ShieldText(t.fsSetExclusionsNone, secondary: true)
          else
            for (final a in apps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: SettingNavRow(
                  icon: a.state.startsWith('excluded') ? AppAssets.iconDangerTriangle : AppAssets.iconShieldTick,
                  title: a.package,
                  description: t.fsExState(a.state),
                  chevron: false,
                  onTap: () {},
                ),
              ),
        ],
      ),
    );
  }
}
