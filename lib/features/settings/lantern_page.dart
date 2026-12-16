/// «لنترن» — the Lantern sub-page (feature/motion-phase3-lantern), the
/// third protocol page beside Psiphon and Tor, built from the same
/// sub-page kit:
///
///  * the exit location — ONLY the countries Lantern's own server list
///    offered on the last Lantern connect (the sidecar's `/servers`
///    control call; Lantern publishes no static list), AUTO first. The
///    pick is shared with the home wheel's Lantern band, and a change on
///    a live Lantern session switches servers at once (`/select`);
///  * the tunnel — UDP pass-through and the compatible (sequential)
///    SOCKS handshake zeptun speaks to the sidecar;
///  * Telegram — one tap hands Lantern's local SOCKS (127.0.0.1:1822) to
///    Telegram's own proxy list (`tg://socks`);
///  * the connect budget — the sidecar's `--connect-timeout` (30–300 s,
///    default 180).
///
/// v1.2 — the Lantern FAMILY page (like the Psiphon page owns the psiphon
/// family's combined-mode base):
///  * «Lantern modes» — the three independent choices (Lantern, Lantern
///    over WARP, WARP over Lantern), each with its real hop order, its exit
///    and — for the two hybrids — the Aether base it really runs; a tap
///    selects that exact protocol (ConnectionStore.selectProtocol), the one
///    in use is marked;
///  * «Base of the Lantern combined modes» — CoreSettings.lanternLegProtocol
///    (independent of psiphonLegProtocol / torLegProtocol). All five legs
///    run verbatim under «Lantern over WARP»; «WARP over Lantern» reaches
///    WARP over Lantern's TCP, so WireGuard / GOOL Classic run as MASQUE
///    there — shown on the WOL row and in the note under the pills
///    (AetherArguments.lanternEffectiveLeg), never hidden;
///  * «Which setting applies where» — standalone vs hybrid scope.
///
/// No DNS picker on purpose: the tunnel's fake-IP DNS hands every NAME to
/// Lantern, which resolves it on its own server — a local resolver choice
/// would change nothing on the wire.
library;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../connection/connection_store.dart';
import '../../../connection/core_settings.dart';
import '../../../connection/lantern_platform.dart';
import '../../../connection/platform_engine_adapter.dart' show AetherArguments;
import '../../../connection/transport_modes.dart';
import '../../../core/app_assets.dart';
import '../../../core/app_theme.dart';
import '../../../core/design_tokens.dart';
import '../../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class LanternSettingsPage extends StatelessWidget {
  const LanternSettingsPage({super.key, required this.store});

  final ConnectionStore store;

  /// Telegram's own add-proxy deep link, pointed at Lantern's loopback
  /// SOCKS listener.
  static Uri get telegramProxyUri {
    final ep = TransportModes.lantern.socksEndpoint;
    return Uri.parse('tg://socks?server=${ep.host}&port=${ep.port}');
  }

  Future<void> _openTelegram(BuildContext context) async {
    final failed = AppStrings.of(context).lanternTelegramFailed;
    final messenger = ScaffoldMessenger.maybeOf(context);
    var ok = false;
    try {
      ok = await launchUrl(
        telegramProxyUri,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      ok = false;
    }
    if (!ok) messenger?.showSnackBar(SnackBar(content: Text(failed)));
  }

  /// The three Lantern-family modes, in the order the page lists them.
  static const List<ProtocolId> modes = [
    ProtocolId.lantern,
    ProtocolId.lanternChain,
    ProtocolId.lanternReverse,
  ];

  /// v1.2 — the Aether base a Lantern hybrid REALLY runs for the family
  /// pick, as the page prints it («MASQUE · HTTP/2» under WARP over
  /// Lantern). Pure (tested): the same mapping the engine applies.
  static String effectiveBaseLabel(
    AppStrings strings,
    AetherLegProtocol pick,
    ProtocolId hybrid,
  ) {
    final id = AetherArguments.lanternEffectiveLeg(pick, hybrid);
    final leg = AetherLegProtocol.values.firstWhere(
      (l) => AetherArguments.legProtocolId(l) == id,
      orElse: () => pick,
    );
    final name = strings.aetherLegName(leg);
    return hybrid == ProtocolId.lanternReverse && id == ProtocolId.masque
        ? '$name · HTTP/2'
        : name;
  }

  /// True when «WARP over Lantern» runs a different leg than the pick.
  static bool reverseRemaps(AetherLegProtocol pick) =>
      AetherArguments.lanternEffectiveLeg(pick, ProtocolId.lanternReverse) !=
      AetherArguments.legProtocolId(pick);

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final core = store.coreSettings;

    String modeDescription(ProtocolId id) {
      final desc = switch (id) {
        ProtocolId.lanternChain => strings.lanternModeChainDesc,
        ProtocolId.lanternReverse => strings.lanternModeReverseDesc,
        _ => strings.lanternModeStandaloneDesc,
      };
      if (!id.isLanternHybrid) return desc;
      return '${strings.lanternModeChain(id)}\n$desc\n'
          '${strings.lanternModeBaseIs} '
          '${effectiveBaseLabel(strings, core.lanternLegProtocol, id)}';
    }
    // Read INSIDE the builder: the frame rebuilds on store changes, and
    // the sidecar's /servers report lands after the page is open.
    List<String> countries() =>
        store.liveLanternCountries ?? const <String>[];

    return SubPageFrame(
      store: store,
      title: strings.settingsLantern,
      icon: AppAssets.protocolLanternLogo(light: AethThemeSync.light),
      iconTinted: false,
      children: () => [
        // ---- Section (v1.2): the three Lantern modes ----
        SubSectionHeading(
          icon: AppAssets.iconSwap1,
          title: strings.secLanternModes,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < modes.length; i++) ...[
                if (i > 0) const SubSectionDivider(),
                SettingNavRow(
                  keyId: 'lantern-mode-${modes[i].name}',
                  icon: AppAssets.protocolLanternLogo(
                    light: AethThemeSync.light,
                  ),
                  title: strings.protocolName(modes[i]),
                  description: modeDescription(modes[i]),
                  // The one in use reads «In use» (no chevron); the
                  // others offer the tap that selects them.
                  trailingValue: store.selectedProtocol == modes[i]
                      ? strings.lanternModeInUse
                      : null,
                  onTap: () => store.selectProtocol(modes[i]),
                ),
              ],
              if (!LanternPlatform.hybridSupported) ...[
                const SubSectionDivider(),
                SettingInfoText(strings.lanternHybridPlatformNote),
              ],
            ],
          ),
        ),

        // ---- Section (v1.2): the Lantern combined-mode base — the
        // Lantern family's own leg (CoreSettings.lanternLegProtocol) ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconSetting,
          title: strings.secLanternLeg,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingLabel(strings.lanternLegLabel),
              const SizedBox(height: 10),
              SettingPills<AetherLegProtocol>(
                keyId: 'lantern-leg',
                options: [
                  for (final leg in const [
                    AetherLegProtocol.wireguard,
                    AetherLegProtocol.masque,
                    AetherLegProtocol.gool,
                    AetherLegProtocol.goolClassic,
                    AetherLegProtocol.mim,
                  ])
                    (leg, strings.aetherLegName(leg)),
                ],
                selected: core.lanternLegProtocol,
                onSelect: (v) =>
                    store.updateCore((c) => c.lanternLegProtocol = v),
              ),
              const SubSectionDivider(),
              SettingInfoText(strings.lanternLegDesc),
              const SubSectionDivider(),
              SettingInfoText(
                reverseRemaps(core.lanternLegProtocol)
                    ? strings.lanternLegReverseMapped
                    : strings.lanternLegReverseH2,
              ),
            ],
          ),
        ),

        // ---- Section: exit location ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconLocation,
          title: strings.secExitLocation,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The SAME list the home wheel's Lantern band offers.
              SettingsLocationWheel(
                codes: [LocationWheelPolicy.autoCode, ...countries()],
                selected: store.lanternLocation,
                onSelect: store.setLanternLocation,
              ),
              const SubSectionDivider(),
              SettingInfoText(
                countries().isEmpty
                    ? strings.lanternLocationEmpty
                    : strings.lanternLocationDesc,
              ),
            ],
          ),
        ),

        // ---- Section: the tunnel ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconSwap1,
          title: strings.secLanternTunnel,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingToggleRow(
                keyId: 'lantern-udp',
                icon: AppAssets.iconShuffle1,
                title: strings.lanternUdpLabel,
                description: strings.lanternUdpDesc,
                value: core.lanternUdp,
                onChanged: (v) => store.updateCore((c) => c.lanternUdp = v),
              ),
              const SubSectionDivider(),
              SettingToggleRow(
                keyId: 'lantern-strict',
                icon: AppAssets.iconShieldTick,
                title: strings.lanternStrictLabel,
                description: strings.lanternStrictDesc,
                value: core.lanternStrictSocks,
                onChanged: (v) =>
                    store.updateCore((c) => c.lanternStrictSocks = v),
              ),
              const SubSectionDivider(),
              SettingNavRow(
                keyId: 'lantern-telegram',
                icon: AppAssets.iconSend,
                title: strings.lanternTelegramLabel,
                description: strings.lanternTelegramDesc,
                onTap: () => _openTelegram(context),
              ),
            ],
          ),
        ),

        // ---- Section: the connect budget ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconWatch1,
          title: strings.secLanternTimings,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingStepperRow(
                keyId: 'lantern-connect-secs',
                icon: AppAssets.iconWatch1,
                label: strings.lanternConnectSecsLabel,
                value: core.lanternConnectSecs,
                min: 30,
                max: 300,
                onChanged: (v) =>
                    store.updateCore((c) => c.lanternConnectSecs = v),
              ),
              const SubSectionDivider(),
              SettingInfoText(strings.lanternTimingsDesc),
            ],
          ),
        ),
        // ---- Section (v1.2): which setting applies where ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconInformationCircle,
          title: strings.secLanternScope,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingInfoText(strings.lanternScopeLocation),
              const SubSectionDivider(),
              SettingInfoText(strings.lanternScopeUdp),
              const SubSectionDivider(),
              SettingInfoText(strings.lanternScopeCommon),
              const SubSectionDivider(),
              SettingInfoText(strings.lanternScopeShieldUdp),
            ],
          ),
        ),
        SizedBox(height: 16 * s),
        SettingInfoText(
          // r32 — Android and Windows carry the sidecar.
          LanternPlatform.supported
              ? strings.appliesNextConnect
              : strings.lanternPlatformNote,
        ),
      ],
    );
  }
}
