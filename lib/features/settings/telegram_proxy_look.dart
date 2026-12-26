/// The Telegram Proxy's state vocabulary shared by its settings page and
/// its card in the Smart Data Manager: one word, one colour and one glyph
/// per chip, so both screens name a state the same way.
library;

import 'package:flutter/material.dart';

import '../../connection/telegram_proxy_client.dart';
import '../../core/design_tokens.dart';
import '../../l10n/app_strings.dart';

/// The chip's words, colour and glyph (pure; tested). The colour is the
/// semantic tone of the state (never the only cue: the glyph and the words
/// carry it too).
({String label, Color color, IconData icon}) tgProxyChipLook(AppStrings t, TgProxyChip c) => switch (c) {
      TgProxyChip.off => (label: t.tgpChipOff, color: AethColors.textSecondary, icon: Icons.power_settings_new_rounded),
      TgProxyChip.starting => (label: t.tgpChipStarting, color: AethColors.accent, icon: Icons.hourglass_top_rounded),
      TgProxyChip.proxyRunning => (label: t.tgpChipRunning, color: AethColors.accent, icon: Icons.send_rounded),
      TgProxyChip.telegramConnected =>
        (label: t.tgpChipConnected, color: AethColors.semanticSuccess, icon: Icons.check_circle_rounded),
      TgProxyChip.upstreamFailing =>
        (label: t.tgpChipUpstream, color: AethColors.semanticWarning, icon: Icons.cloud_off_rounded),
      TgProxyChip.degraded =>
        (label: t.tgpChipDegraded, color: AethColors.semanticWarning, icon: Icons.cloud_queue_rounded),
      TgProxyChip.checking => (label: t.tgpChipChecking, color: AethColors.accent, icon: Icons.sync_rounded),
      TgProxyChip.reconnecting =>
        (label: t.tgpChipReconnecting, color: AethColors.accent, icon: Icons.sync_problem_rounded),
      TgProxyChip.quiet => (label: t.tgpChipQuiet, color: AethColors.accent, icon: Icons.send_rounded),
      TgProxyChip.blockedByLimit => (label: t.tgpChipBlocked, color: AethColors.semanticError, icon: Icons.block_rounded),
      TgProxyChip.portConflict =>
        (label: t.tgpChipPortConflict, color: AethColors.semanticError, icon: Icons.settings_ethernet_rounded),
      TgProxyChip.crashed => (label: t.tgpChipCrashed, color: AethColors.semanticError, icon: Icons.error_outline_rounded),
      TgProxyChip.missingBinary =>
        (label: t.tgpChipMissing, color: AethColors.semanticError, icon: Icons.folder_off_rounded),
      TgProxyChip.unknown => (label: t.tgpChipUnknown, color: AethColors.textSecondary, icon: Icons.help_outline_rounded),
    };

/// The ui-s3.10 state chip (a dot + the words on a 14 % tint of the tone):
/// the Limits screen's `_stateChip`, shared here so the proxy card and the
/// page draw it alike.
class TgProxyStateChip extends StatelessWidget {
  const TgProxyStateChip({super.key, required this.label, required this.color, this.fontSize = 11});

  final String label;
  final Color color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                color: AethColors.textPrimary,
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
