/// Security Phase 1 — the honest protection block of the security page:
/// what is ENFORCED right now (from the running VPN service), Android's own
/// Always-on / lockdown state (only readable while the service runs, API
/// 29+ — never guessed), the IPv6 outcome of the running TUN, the system
/// VPN settings entry, and the opt-in Public Wi-Fi sign-in exclusion.
///
/// Android only; elsewhere the page shows the desktop caveat instead.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../connection/protection_channel.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class ProtectionSection extends StatefulWidget {
  const ProtectionSection({
    super.key,
    this.loader,
    this.killSwitch,
    this.pollEvery = const Duration(seconds: 3),
  });

  /// Test seam: the status source (defaults to the platform channel).
  final Future<ProtectionStatus?> Function()? loader;

  /// Security Phase 1.1 — the kill-switch preference the page shows; a
  /// change re-reads the native status at once (the two never disagree on
  /// screen for longer than one channel round-trip).
  final bool? killSwitch;

  /// Live refresh while the page is visible (hold entered / released,
  /// network lost, Always-on switched in Android settings). null = off.
  final Duration? pollEvery;

  @override
  State<ProtectionSection> createState() => _ProtectionSectionState();
}

class _ProtectionSectionState extends State<ProtectionSection>
    with WidgetsBindingObserver {
  ProtectionStatus? _status;
  bool _loaded = false;
  Timer? _poll;
  bool _inFlight = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _startPoll();
  }

  void _startPoll() {
    _poll?.cancel();
    final every = widget.pollEvery;
    if (every != null) _poll = Timer.periodic(every, (_) => _refresh());
  }

  @override
  void didUpdateWidget(ProtectionSection old) {
    super.didUpdateWidget(old);
    if (old.killSwitch != widget.killSwitch) _refresh();
    if (old.pollEvery != widget.pollEvery) _startPoll();
  }

  /// Phase 1.1 — returning from Android's VPN settings (Always-on /
  /// lockdown can only change there) re-reads the real state; the old
  /// code refreshed right after startActivity returned, i.e. BEFORE the
  /// user changed anything. Paused = no polling (no background work).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
      _startPoll();
    } else if (state == AppLifecycleState.paused) {
      _poll?.cancel();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final s = await (widget.loader ?? ProtectionChannel.status)();
      if (!mounted) return;
      setState(() {
        _status = s;
        _loaded = true;
      });
    } finally {
      _inFlight = false;
    }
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
    // Phase 1.1 — the headline is the RUNTIME phase; the kill switch,
    // Always-on, lockdown and the TUN are four separate lines below.
    final phase = st.phase;
    final state = switch (phase) {
      ProtectionPhase.active => t.protStateProtected,
      ProtectionPhase.holdingTraffic => t.protStateBlocking,
      ProtectionPhase.waitingForNetwork => t.protStateWaiting,
      ProtectionPhase.starting => t.protStateStarting,
      ProtectionPhase.error => t.protStateError,
      ProtectionPhase.unknown => t.protStateUnknown,
      ProtectionPhase.revoked => t.protStateRevoked,
      ProtectionPhase.configured => t.protStateConfigured,
      _ => t.protStateOff,
    };
    final holding = phase == ProtectionPhase.holdingTraffic ||
        phase == ProtectionPhase.waitingForNetwork;
    final tunLine = st.tunSession && phase == ProtectionPhase.active
        ? t.protTunSession
        : (st.tunHold
              ? t.protTunHold
              // Phase 1.2: an open but unproven hold is "unknown", never
              // "blocking interface"; after a revoke nothing of ours is up.
              : (st.tunHoldUnverified && !st.consentLost
                    ? t.protUnknownShort
                    : t.protTunNone));
    final level = switch (st.level) {
      'system-lockdown' => t.protLevelLockdown,
      'app-kill-switch' => t.protLevelApp,
      _ => t.protLevelNone,
    };
    String flag(bool? v) => v == null ? t.protUnknown : (v ? t.settingsOn : t.settingsOff);
    final skipped = (st.scope['skippedSharedUid'] as Map?)?.length ?? 0;
    final lines = <String>[
      state,
      if (holding && !st.killSwitch && st.lockdown != true) t.protHoldKsOff,
      '${t.protKillSwitchLine}: ${st.killSwitch ? t.settingsOn : t.settingsOff}',
      '${t.protAlwaysOn}: ${flag(st.alwaysOn)}',
      '${t.protLockdown}: ${flag(st.lockdown)}',
      '${t.protTunLine}: $tunLine',
      level,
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
                // the refresh happens on resume (didChangeAppLifecycleState)
                onTap: () => ProtectionChannel.openVpnSettings(),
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
