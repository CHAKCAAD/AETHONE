/// Family Shield — the dashboard (phase 3): the honest status (from the
/// native `status` call only), the on/off switch (gated), the active
/// profile, the engine's real counters, the parent session, the entries to
/// every shield page and the rule priority.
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
import 'shield_activity_page.dart';
import 'shield_apps_page.dart';
import 'shield_categories_page.dart';
import 'shield_domains_page.dart';
import 'shield_onboarding_page.dart';
import 'shield_pin_page.dart';
import 'shield_profile_page.dart';
import 'shield_settings_page.dart';
import 'shield_widgets.dart';

class FamilyShieldPage extends StatefulWidget {
  const FamilyShieldPage({super.key, required this.store, this.controller});

  final ConnectionStore store;

  /// injected in tests (fake channel); the app makes its own
  final ShieldController? controller;

  @override
  State<FamilyShieldPage> createState() => _FamilyShieldPageState();
}

class _FamilyShieldPageState extends State<FamilyShieldPage> {
  late final ShieldController _c = widget.controller ?? ShieldController();

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    _c.refresh();
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    if (widget.controller == null) _c.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _open(Widget page) async {
    await shieldPush<void>(context, widget.store, page);
    if (mounted) await _c.refresh();
  }

  ShieldUnlock get _unlock => shieldUnlocker(context, _c, widget.store);

  Future<void> _toggle(bool on) async {
    final t = AppStrings.of(context);
    if (_c.pin?.set != true) {
      await _open(ShieldOnboardingPage(store: widget.store, controller: _c));
      return;
    }
    final a = await _c.setEnabled(_unlock, on);
    if (mounted) shieldToast(context, shieldAnswerText(t, a));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return SubPageFrame(
      store: widget.store,
      title: t.fsTitle,
      subtitle: t.fsSubtitle,
      icon: AppAssets.iconShieldStar,
      children: () => _c.supported ? _body(t) : [ShieldNote(t.fsAndroidOnly)],
    );
  }

  List<Widget> _body(AppStrings t) {
    final st = _c.status;
    final pinSet = _c.pin?.set == true;
    final p = _c.activeProfile;
    return [
      ShieldStatusCard(status: st),
      const SubSectionGap.cardToHeading(),
      if (_c.loaded && !pinSet) ...[
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ShieldText(t.fsObBody, secondary: true),
              const SubSectionGap.betweenRows(),
              SettingActionButton(
                keyId: 'shield-setup',
                label: t.fsObTitle,
                onTap: () => _open(ShieldOnboardingPage(store: widget.store, controller: _c)),
              ),
            ],
          ),
        ),
        const SubSectionGap.cardToHeading(),
      ],
      SubSectionCard(
        child: Column(
          children: [
            SettingToggleRow(
              keyId: 'shield-enabled',
              icon: AppAssets.iconShieldTick,
              title: t.fsEnable,
              description: t.fsEnableDesc,
              // the configured switch only — the protection STATE above
              // comes from the native status, never from this flag
              value: _c.enabled,
              onChanged: _toggle,
            ),
            const SubSectionDivider(),
            SettingNavRow(
              keyId: 'shield-active-profile',
              icon: AppAssets.iconProfile1,
              title: t.fsActiveProfile,
              trailingValue: p == null ? t.fsNoProfile : (p.name.isEmpty ? t.fsPreset(p.preset) : p.name),
              onTap: () => _open(ShieldProfilePage(store: widget.store, controller: _c)),
            ),
          ],
        ),
      ),
      if (pinSet) ...[
        const SubSectionGap.betweenRows(),
        ShieldSessionStrip(controller: _c, onUnlock: () => _unlock()),
      ],
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconShieldCross, title: t.fsCounters, subtitle: t.fsCountersSub),
      const SubSectionGap.headingToCard(),
      _Counters(status: st),
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconCategory, title: t.fsManage, subtitle: t.fsManageSub),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          children: [
            SettingNavRow(
              keyId: 'shield-nav-profiles',
              icon: AppAssets.iconProfile1,
              title: t.fsNavProfiles,
              onTap: () => _open(ShieldProfilePage(store: widget.store, controller: _c)),
            ),
            const SubSectionDivider(),
            SettingNavRow(
              keyId: 'shield-nav-categories',
              icon: AppAssets.iconCategory,
              title: t.fsNavCategories,
              onTap: () => _open(ShieldCategoriesPage(store: widget.store, controller: _c)),
            ),
            const SubSectionDivider(),
            SettingNavRow(
              keyId: 'shield-nav-apps',
              icon: AppAssets.iconFilter5,
              title: t.fsNavApps,
              onTap: () => _open(ShieldAppsPage(store: widget.store, controller: _c)),
            ),
            const SubSectionDivider(),
            SettingNavRow(
              keyId: 'shield-nav-domains',
              icon: AppAssets.iconWebsite,
              title: t.fsNavDomains,
              onTap: () => _open(ShieldDomainsPage(store: widget.store, controller: _c)),
            ),
            const SubSectionDivider(),
            SettingNavRow(
              keyId: 'shield-nav-activity',
              icon: AppAssets.iconChart,
              title: t.fsNavActivity,
              onTap: () => _open(ShieldActivityPage(store: widget.store, controller: _c)),
            ),
            const SubSectionDivider(),
            SettingNavRow(
              keyId: 'shield-nav-settings',
              icon: AppAssets.iconSetting,
              title: t.fsNavSettings,
              onTap: () => _open(ShieldSettingsPage(store: widget.store, controller: _c)),
            ),
            const SubSectionDivider(),
            SettingNavRow(
              keyId: 'shield-nav-pin',
              icon: _c.pin?.isPattern == false && pinSet ? AppAssets.iconPassword1 : AppAssets.iconCategory,
              title: t.fsNavLock,
              description: !pinSet
                  ? t.fsPatNotSet
                  : (_c.pin?.isPattern == false
                      ? t.fsPatLegacyPin
                      : (_c.pin?.biometric == true ? t.fsPatIsSetBio : t.fsPatIsSet)),
              onTap: () => pinSet
                  ? _open(ShieldSettingsPage(store: widget.store, controller: _c))
                  : _open(ShieldPinPage(store: widget.store, controller: _c, mode: ShieldPinMode.setup)),
            ),
          ],
        ),
      ),
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconFilter5, title: t.fsPriorityTitle, subtitle: t.fsPrioritySub),
      const SubSectionGap.headingToCard(),
      const ShieldPriorityCard(),
    ];
  }
}

class _Counters extends StatelessWidget {
  const _Counters({required this.status});

  final ShieldStatusView status;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final values = [
      (t.fsDnsBlocked, status.dnsBlocked),
      (t.fsFlowBlocked, status.flowBlocked),
      (t.fsFlowsKilled, status.flowsKilled),
    ];
    // the engine's counters exist only while a shielded tunnel runs
    if (!status.tunnelUp || values.every((v) => v.$2 == null)) {
      return SubSectionCard(
        key: const ValueKey('shield-counters-none'),
        child: ShieldText(t.fsCountersNone, secondary: true),
      );
    }
    return SubSectionCard(
      key: const ValueKey('shield-counters'),
      padding: EdgeInsets.symmetric(horizontal: 10 * s, vertical: 14 * s),
      child: Directionality(
        textDirection: appContentDirection(context),
        child: IntrinsicHeight(
          child: Row(
            children: [
              for (var i = 0; i < values.length; i++) ...[
                if (i > 0) VerticalDivider(width: 12 * s, thickness: 0.8, color: AethSurface.divider),
                Expanded(
                  child: Column(
                    children: [
                      Container(
                        constraints: BoxConstraints(minWidth: 52 * s),
                        padding: EdgeInsets.symmetric(horizontal: 10 * s, vertical: 6 * s),
                        decoration: BoxDecoration(
                          color: AethColors.accentContainer,
                          borderRadius: BorderRadius.circular(12 * s),
                        ),
                        child: Text(
                          values[i].$2 == null ? '-' : '${values[i].$2}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'IRANYekanX',
                            fontWeight: FontWeight.w700,
                            fontSize: 18 * s,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: AethColors.accentInk,
                          ),
                        ),
                      ),
                      SizedBox(height: 8 * s),
                      Text(
                        values[i].$1,
                        textAlign: TextAlign.center,
                        style: settingsDescStyle(s).copyWith(fontSize: 10.5 * s),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
