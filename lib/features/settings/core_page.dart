/// «تنظیمات هستهٔ Aether» — the core sub-page.
///
/// v1.1 (SNI round) — rebuilt around what actually moves a connection on a
/// filtered network, with the rest behind the expert toggle (owner: «برای
/// کاربر عادی ساده باشه»):
///  * MAIN view — the MASQUE server name (SNI picker + health test, its own
///    sub-page), the scan (speed + reuse-last-result), the HTTP/2 transport
///    switch, the TLS fragment profiles and the Telegram row;
///  * EXPERT view — network (IP version, upstream proxy, manual endpoint),
///    advanced transport (QUIC v2, noize), TLS (gateway pinning, fuller
///    Chrome fingerprint), ECH and the core log level.
///
/// Every control folds into the pinned core's CLI surface through
/// [AetherArguments.build] / [AetherArguments.coreArgs].
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../../connection/connection_store.dart';
import '../../../connection/connection_state.dart';
import '../../../connection/core_settings.dart';
import '../../../connection/platform_engine_adapter.dart'
    show AetherArguments, UpstreamGap;
import '../../../connection/transport_modes.dart';
import '../../../core/app_assets.dart';
import '../../../core/design_tokens.dart';
import '../../../core/motion.dart';
import '../../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'sni_page.dart';
import 'subpage_frame.dart';
import 'telegram_proxy_row.dart';

class CoreSettingsPage extends StatelessWidget {
  const CoreSettingsPage({super.key, required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;

    return SubPageFrame(
      store: store,
      title: 'Aether Core',
      icon: AppAssets.brandMark,
      iconTinted: false,
      subtitle: strings.settingsCoreSub,
      children: () {
        final core = store.coreSettings;
        final fragDesc = switch (core.fragmentPreset) {
          FragmentPreset.off => strings.fragOffDesc,
          FragmentPreset.standard => strings.fragStandardDesc,
          FragmentPreset.balanced => strings.fragBalancedDesc,
          FragmentPreset.aggressive => strings.fragAggressiveDesc,
          FragmentPreset.custom => strings.fragCustomDesc,
        };
        return [
          // ---- Section: MASQUE server name (v1.1 — the headline: the
          // core default www.cloudflare.com is blocked for masque-h2 on
          // several networks; pick + test lives on its own sub-page) ----
          SubSectionHeading(icon: AppAssets.iconWebsite, title: strings.secSni),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingNavRow(
                  keyId: 'masque-sni',
                  icon: AppAssets.iconSearch,
                  title: strings.sniRowTitle,
                  description: strings.sniRowDesc,
                  // Aether 2.5.0 — several names: the first, then «+N».
                  trailingValue: core.effectiveMasqueSnis.length > 1
                      ? '${core.effectiveMasqueSni} ${strings.sniMore(core.effectiveMasqueSnis.length - 1)}'
                      : core.effectiveMasqueSni,
                  onTap: () => Navigator.of(context).push(
                    aethPageRoute<void>(
                      style: store.effectiveMotionStyle(context),
                      builder: (_) => SniSettingsPage(store: store),
                    ),
                  ),
                ),
                const SubSectionDivider(),
                SettingInfoText(strings.sniDesc),
              ],
            ),
          ),

          // ---- Section: scan (v1.0.2 speed — default turbo; v1.1 reuse
          // of the last successful result — default on) ----
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconGraphUp,
            title: strings.secScanSpeed,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingPills<int>(
                  keyId: 'scan-speed',
                  options: [
                    (5, strings.scanTurbo),
                    (4, strings.scanBalanced),
                    (3, strings.scanThorough),
                    (2, strings.scanVerified),
                    (1, strings.scanIronclad),
                  ],
                  selected: store.scanSpeed,
                  onSelect: store.setScanSpeed,
                ),
                const SubSectionDivider(),
                SettingInfoText(switch (store.scanSpeed) {
                  5 => strings.scanTurboDesc,
                  4 => strings.scanBalancedDesc,
                  3 => strings.scanThoroughDesc,
                  2 => strings.scanVerifiedDesc,
                  _ => strings.scanIroncladDesc,
                }),
                const SubSectionDivider(),
                SettingLabel(strings.secScanReuse),
                const SizedBox(height: 10),
                SettingPills<bool>(
                  keyId: 'scan-reuse',
                  options: [
                    (true, strings.scanReuseOn),
                    (false, strings.scanReuseOff),
                  ],
                  selected: core.reuseLastScan,
                  onSelect: (v) =>
                      store.updateCore((c) => c.reuseLastScan = v),
                ),
                const SubSectionDivider(),
                SettingInfoText(
                  core.reuseLastScan
                      ? strings.scanReuseOnDesc
                      : strings.scanReuseOffDesc,
                ),
              ],
            ),
          ),

          // ---- Section: transport (HTTP/2 is the app default) ----
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconArrowSwapHorizontal,
            title: strings.secTransport,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: SettingToggleRow(
              keyId: 'h2-transport',
              icon: AppAssets.iconSwap1,
              title: strings.h2Transport,
              description: strings.h2TransportDesc,
              value: core.h2Transport,
              onChanged: (v) => store.updateCore((c) => c.h2Transport = v),
            ),
          ),

          // ---- Aether 2.5.0 — MASQUE H3: «handshake via» (only while
          // HTTP/3 is selected: handoff.rs refuses it on HTTP/2). The
          // country pick IS the MASQUE H3 exit location: the adapter pins
          // --exit-loc to it (AetherArguments.build). ----
          if (!core.h2Transport) ..._handshakeVia(context, strings, s, core),

          // ---- Aether 2.5.0 — GOOL: the NAT64 exit country (--nat64) ----
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconLocation,
            title: strings.secNat64,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 2.5.0 — the same flag wheel as the «handshake via»
                // country picker (and the home wheel while GOOL is the
                // protocol — both write the same setting).
                SettingsLocationWheel(
                  key: const ValueKey('nat64-wheel'),
                  codes: nat64WheelCodes,
                  selected: nat64WheelCode(core.nat64Exit),
                  onSelect: store.setNat64ExitCode,
                ),
                const SubSectionDivider(),
                SettingInfoText(strings.nat64Desc),
              ],
            ),
          ),

          // ---- Section: TLS fragmentation (the Iran profiles) ----
          SizedBox(height: 24 * s),
          SubSectionHeading(icon: AppAssets.iconCrop1, title: strings.secFragment),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingPills<FragmentPreset>(
                  keyId: 'fragment',
                  options: [
                    (FragmentPreset.off, strings.fragOff),
                    (FragmentPreset.standard, strings.fragStandard),
                    (FragmentPreset.balanced, strings.fragBalanced),
                    (FragmentPreset.aggressive, strings.fragAggressive),
                    (FragmentPreset.custom, strings.fragCustom),
                  ],
                  selected: core.fragmentPreset,
                  onSelect: (v) =>
                      store.updateCore((c) => c.fragmentPreset = v),
                ),
                const SubSectionDivider(),
                SettingInfoText(fragDesc),
                // Audit (Aether 2.5.0 fragment.rs / masque_h2.rs /
                // account.rs): the fragmenter wraps the HTTP/2 TCP dial
                // and the WARP API calls only — say so instead of
                // implying it reaches HTTP/3.
                if (core.fragmentPreset != FragmentPreset.off) ...[
                  const SubSectionDivider(),
                  SettingInfoText(strings.fragH3Note),
                ],
                if (core.fragmentPreset == FragmentPreset.custom) ...[
                  const SubSectionDivider(),
                  SettingField(
                    keyId: 'frag-size',
                    label: strings.fragSizeLabel,
                    hint: strings.fragSizeHint,
                    initial: core.fragmentSize,
                    onChanged: (v) =>
                        store.updateCore((c) => c.fragmentSize = v.trim()),
                  ),
                  const SubSectionDivider(),
                  SettingField(
                    keyId: 'frag-delay',
                    label: strings.fragDelayLabel,
                    hint: strings.fragDelayHint,
                    initial: core.fragmentDelay,
                    onChanged: (v) =>
                        store.updateCore((c) => c.fragmentDelay = v.trim()),
                  ),
                ],
              ],
            ),
          ),

          // ---- Section: Telegram (v1.0.2 — the Aether main listener) ----
          SizedBox(height: 24 * s),
          SubSectionHeading(icon: AppAssets.iconSend, title: strings.secTelegram),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: TelegramProxyRow(
              keyId: 'aether-telegram',
              mode: TransportModes.byId(ProtocolId.masque),
            ),
          ),

          // ---- The expert toggle (persisted UI-only state).
          SizedBox(height: 24 * s),
          SubSectionCard(
            child: SettingToggleRow(
              keyId: 'expert',
              icon: AppAssets.iconSetting,
              title: strings.expertMode,
              description: strings.expertModeDesc,
              value: core.expertRevealed,
              onChanged: (v) => store.updateCore((c) => c.expertRevealed = v),
            ),
          ),

          if (core.expertRevealed) ..._expert(context, strings, s, core),

          SizedBox(height: 16 * s),
          SettingInfoText(strings.appliesNextConnect),
        ];
      },
    );
  }

  UpstreamGap? _upstreamGap(CoreSettings core) =>
      AetherArguments.upstreamNotAppliedReason(
        core,
        store.selectedProtocol,
        windows: defaultTargetPlatform == TargetPlatform.windows,
        tunnel: store.connectionMode == ConnectionMode.tunnel,
      );

  /// Aether 2.5.0 — the «handshake via» section (HTTP/3 only).
  List<Widget> _handshakeVia(
    BuildContext context,
    AppStrings strings,
    double s,
    CoreSettings core,
  ) {
    final mode = core.handshakeViaMode;
    final proxy = core.handshakeViaProxy.trim();
    final proxyBad = mode == HandshakeViaMode.proxy &&
        proxy.isNotEmpty &&
        !isValidHandshakeProxy(proxy);
    final picked = core.handshakeViaCountry.toLowerCase();
    // The same set the home wheel offers for MASQUE (kept in sync).
    final codes = store.handshakeCountryCodes;
    return [
      SizedBox(height: 24 * s),
      SubSectionHeading(
        icon: AppAssets.iconLocation,
        title: strings.secHandshakeVia,
      ),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingPills<HandshakeViaMode>(
              keyId: 'handshake-via',
              options: [
                (HandshakeViaMode.off, strings.hvOff),
                (HandshakeViaMode.country, strings.hvCountry),
                (HandshakeViaMode.proxy, strings.hvProxy),
              ],
              selected: mode,
              onSelect: (v) => store.updateCore((c) => c.handshakeViaMode = v),
            ),
            const SubSectionDivider(),
            SettingInfoText(switch (mode) {
              HandshakeViaMode.off => strings.hvOffDesc,
              HandshakeViaMode.country => strings.hvCountryDesc,
              HandshakeViaMode.proxy => strings.hvProxyDesc,
            }),
            if (mode == HandshakeViaMode.country) ...[
              const SubSectionDivider(),
              SettingLabel(strings.hvLocationLabel),
              const SizedBox(height: 10),
              SettingsLocationWheel(
                // The same Psiphon egress set the Psiphon page offers (the
                // live report once one arrived, else the seed): the
                // handshake starts Psiphon in that region.
                codes: codes,
                selected: picked,
                onSelect: store.setHandshakeViaCountry,
              ),
            ],
            if (mode == HandshakeViaMode.proxy) ...[
              const SubSectionDivider(),
              SettingField(
                keyId: 'handshake-proxy',
                label: strings.hvProxyLabel,
                hint: strings.hvProxyHint,
                initial: core.handshakeViaProxy,
                onChanged: (v) =>
                    store.updateCore((c) => c.handshakeViaProxy = v.trim()),
              ),
              if (proxyBad) ...[
                const SubSectionDivider(),
                SettingInfoText(strings.hvProxyInvalid),
              ],
              if (core.upstreamProxy.trim().isNotEmpty) ...[
                const SubSectionDivider(),
                SettingInfoText(strings.hvUpstreamConflict),
              ],
            ],
            // Audit D9 — the combined modes, WireGuard and gool classic
            // never run handshake-via: say so instead of pretending.
            if (mode != HandshakeViaMode.off &&
                !AetherArguments.handshakeViaApplies(
                  store.selectedProtocol,
                )) ...[
              const SubSectionDivider(),
              SettingInfoText(strings.handshakeViaNotInMode),
            ],
            if (mode != HandshakeViaMode.off &&
                core.ipVersion == IpVersion.v6) ...[
              const SubSectionDivider(),
              SettingInfoText(strings.hvIpv6Conflict),
            ],
          ],
        ),
      ),
    ];
  }

  /// The expert-only sections.
  List<Widget> _expert(
    BuildContext context,
    AppStrings strings,
    double s,
    CoreSettings core,
  ) {
    final peer = core.manualPeer.trim();
    final peerBad = peer.isNotEmpty && !isValidPeer(peer);
    final echDesc = switch (core.echMode) {
      EchMode.off => strings.echOffDesc,
      EchMode.auto => strings.echAutoDesc,
      EchMode.manual => strings.echManualDesc,
    };
    return [
      // ---- Network: IP version, upstream proxy, manual endpoint ----
      SizedBox(height: 24 * s),
      SubSectionHeading(icon: AppAssets.iconWifi, title: strings.secNetworkAdv),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingLabel(strings.secIpVersion),
            const SizedBox(height: 10),
            SettingPills<IpVersion>(
              keyId: 'ip-version',
              options: [
                (IpVersion.v4, strings.ipV4),
                (IpVersion.v6, strings.ipV6),
                (IpVersion.dual, strings.ipDual),
              ],
              selected: core.ipVersion,
              onSelect: (v) => store.updateCore((c) => c.ipVersion = v),
            ),
            const SubSectionDivider(),
            SettingInfoText(strings.ipVersionDesc),
            const SubSectionDivider(),
            SettingField(
              keyId: 'manual-peer',
              label: strings.peerLabel,
              hint: strings.peerHint,
              initial: core.manualPeer,
              onChanged: (v) =>
                  store.updateCore((c) => c.manualPeer = v.trim()),
            ),
            const SubSectionDivider(),
            SettingInfoText(peerBad ? strings.peerInvalid : strings.peerDesc),
            const SubSectionDivider(),
            SettingField(
              keyId: 'upstream',
              label: strings.upstreamLabel,
              hint: strings.upstreamHint,
              initial: core.upstreamProxy,
              onChanged: (v) =>
                  store.updateCore((c) => c.upstreamProxy = v.trim()),
            ),
            const SubSectionDivider(),
            SettingInfoText(strings.upstreamDesc),
            // Audit D9 — never pretend: the current protocol's reason for
            // not using the upstream proxy, when it does not.
            if (_upstreamGap(core) case final gap?) ...[
              const SubSectionDivider(),
              SettingInfoText(switch (gap) {
                UpstreamGap.lantern => strings.upstreamGapLantern,
                UpstreamGap.windowsRelay => strings.upstreamGapRelay,
                UpstreamGap.torNeedsSocks5 => strings.upstreamGapTorSocks,
              }),
            ],
          ],
        ),
      ),

      // ---- Advanced transport: QUIC v2 (HTTP/3 only) + noize ----
      SizedBox(height: 24 * s),
      SubSectionHeading(
        icon: AppAssets.iconShuffle1,
        title: strings.secTransportAdv,
      ),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!core.h2Transport) ...[
              SettingToggleRow(
                keyId: 'quic-v2',
                icon: AppAssets.iconShuffle1,
                title: strings.quicV2,
                description: strings.quicV2Desc,
                value: core.quicV2,
                onChanged: (v) => store.updateCore((c) => c.quicV2 = v),
              ),
              const SubSectionDivider(),
            ],
            SettingLabel(strings.noizeLabel),
            const SizedBox(height: 10),
            SettingPills<NoizeProfile>(
              keyId: 'noize',
              options: [
                (NoizeProfile.defaultValue, strings.noizeDefault),
                (NoizeProfile.off, strings.noizeOff),
                (NoizeProfile.light, strings.noizeLight),
                (NoizeProfile.firewall, strings.noizeFirewall),
                (NoizeProfile.balanced, strings.noizeBalanced),
                (NoizeProfile.gfw, strings.noizeGfw),
                (NoizeProfile.aggressive, strings.noizeAggressive),
              ],
              selected: core.noize,
              onSelect: (v) => store.updateCore((c) => c.noize = v),
            ),
            const SubSectionDivider(),
            SettingInfoText(strings.noizeDesc),
          ],
        ),
      ),

      // ---- TLS: gateway pinning + the fuller Chrome fingerprint ----
      SizedBox(height: 24 * s),
      SubSectionHeading(icon: AppAssets.iconShieldTick, title: strings.secTls),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingToggleRow(
              keyId: 'tls-verify',
              icon: AppAssets.iconShieldTick,
              title: strings.tlsVerify,
              description: strings.tlsVerifyDesc,
              value: core.tlsVerify,
              onChanged: (v) => store.updateCore((c) => c.tlsVerify = v),
            ),
            const SubSectionDivider(),
            SettingToggleRow(
              keyId: 'chrome-fp',
              icon: AppAssets.iconSecuritySafe,
              title: strings.chromeFp,
              description: strings.chromeFpDesc,
              value: core.chromeFingerprint,
              onChanged: (v) =>
                  store.updateCore((c) => c.chromeFingerprint = v),
            ),
          ],
        ),
      ),

      // ---- ECH (encrypted SNI) ----
      SizedBox(height: 24 * s),
      SubSectionHeading(icon: AppAssets.iconLock1, title: strings.echLabel),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingPills<EchMode>(
              keyId: 'ech-mode',
              options: [
                (EchMode.off, strings.echOff),
                (EchMode.auto, strings.echAuto),
                (EchMode.manual, strings.echManual),
              ],
              selected: core.echMode,
              onSelect: (v) => store.updateCore((c) => c.echMode = v),
            ),
            const SubSectionDivider(),
            SettingInfoText(echDesc),
            if (core.echMode == EchMode.manual) ...[
              const SubSectionDivider(),
              SettingField(
                keyId: 'ech-key',
                label: strings.echKeyLabel,
                hint: strings.echKeyHint,
                initial: core.echKey,
                onChanged: (v) => store.updateCore((c) => c.echKey = v.trim()),
              ),
            ],
            if (core.echMode != EchMode.off) ...[
              const SubSectionDivider(),
              SettingField(
                keyId: 'ech-dns',
                label: strings.echDnsLabel,
                hint: strings.echDnsHint,
                initial: core.echDns,
                onChanged: (v) => store.updateCore((c) => c.echDns = v.trim()),
              ),
            ],
          ],
        ),
      ),

      // ---- Diagnostics: the core log level ----
      SizedBox(height: 24 * s),
      SubSectionHeading(
        icon: AppAssets.iconActivity4,
        title: strings.secDiagnostics,
      ),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingLabel(strings.logLevelLabel),
            const SizedBox(height: 10),
            SettingPills<CoreLogLevel>(
              keyId: 'log-level',
              options: [
                (CoreLogLevel.info, strings.logInfo),
                (CoreLogLevel.debug, strings.logDebug),
                (CoreLogLevel.trace, strings.logTrace),
              ],
              selected: core.logLevel,
              onSelect: (v) => store.updateCore((c) => c.logLevel = v),
            ),
          ],
        ),
      ),
    ];
  }
}
