/// Security Phase 1 — the honest protection block of the security page:
/// what is ENFORCED right now (from the running VPN service), Android's own
/// Always-on / lockdown state (only readable while the service runs, API
/// 29+ — never guessed), the IPv6 outcome of the running TUN, the system
/// VPN settings entry, and the opt-in Public Wi-Fi sign-in exclusion.
///
/// Android only; elsewhere the page shows the desktop caveat instead.
library;

import 'package:flutter/material.dart';

import '../../connection/protection_channel.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class ProtectionSection extends StatefulWidget {
  const ProtectionSection({super.key, this.loader});

  /// Test seam: the status source (defaults to the platform channel).
  final Future<ProtectionStatus?> Function()? loader;

  @override
  State<ProtectionSection> createState() => _ProtectionSectionState();
}

class _ProtectionSectionState extends State<ProtectionSection> {
  ProtectionStatus? _status;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final s = await (widget.loader ?? ProtectionChannel.status)();
    if (!mounted) return;
    setState(() {
      _status = s;
      _loaded = true;
    });
  }

  Future<void> _setPublicWifi(bool on) async {
    final s = await ProtectionChannel.setConfig(
      systemExclusions: on ? 'public_wifi' : 'off',
    );
    if (!mounted) return;
    setState(() => _status = s ?? _status);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final st = _status;
    if (!_loaded) return const SizedBox.shrink();
    if (st == null) {
      // No native protection layer (desktop / tests / older native half).
      return SubSectionCard(child: SettingInfoText(t.protDesktopNote));
    }
    final state = switch (st.state) {
      'protected' => t.protStateProtected,
      'blocking' => t.protStateBlocking,
      _ => t.protStateOff,
    };
    final level = switch (st.level) {
      'system-lockdown' => t.protLevelLockdown,
      'app-kill-switch' => t.protLevelApp,
      _ => t.protLevelNone,
    };
    String flag(bool? v) => v == null ? t.protUnknown : (v ? t.settingsOn : t.settingsOff);
    final skipped = (st.scope['skippedSharedUid'] as Map?)?.length ?? 0;
    final lines = <String>[
      state,
      level,
      '${t.protAlwaysOn}: ${flag(st.alwaysOn)}',
      '${t.protLockdown}: ${flag(st.lockdown)}',
      if (st.ipv6 != null)
        '${t.protIpv6}: ${st.ipv6 == 'captured' ? t.protIpv6Captured : t.protIpv6Blocked}',
      if (st.captivePortal) t.protCaptiveNow,
      if (skipped > 0) t.protExclusionsSkipped(skipped),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SubSectionHeading(
          icon: AppAssets.iconShieldTick,
          title: t.protStatusTitle,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            key: const ValueKey('protection-status'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: SettingInfoText(l),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SubSectionCard(
          child: Column(
            children: [
              SettingNavRow(
                keyId: 'open-vpn-settings',
                icon: AppAssets.iconSetting,
                title: t.protOpenVpnSettings,
                description: t.protOpenVpnSettingsDesc,
                onTap: () async {
                  await ProtectionChannel.openVpnSettings();
                  await _refresh();
                },
              ),
              SettingToggleRow(
                keyId: 'public-wifi',
                icon: AppAssets.iconWifi,
                title: t.protPublicWifi,
                description: t.protPublicWifiDesc,
                value: st.systemExclusions == 'public_wifi',
                onChanged: _setPublicWifi,
              ),
            ],
          ),
        ),
        SizedBox(height: 4 * (MediaQuery.sizeOf(context).width / AethGeometry.refWidth)),
      ],
    );
  }
}
