/// r33 (owner, item 5) — PROXY mode: the local proxy address under the
/// home screen's status pill («آدرس پروکسی محلی با امکان کپی»).
///
/// Shows «127.0.0.1:port» — the port the ACTIVE session really serves
/// ([ConnectionStore.visibleProxyAddress]: 1819 for the plain WARP modes,
/// 1820 for Tor over WARP, …) — only in proxy mode while connecting /
/// connected with a known port. A tap copies the address and confirms with
/// a localized snackbar. The look is the app's own small-surface language:
/// the card tier, a hairline border, a full radius, NO shadow; the address
/// itself always reads left-to-right (also under fa).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/design_tokens.dart';
import '../../../core/motion.dart';
import '../../../l10n/app_strings.dart';
import '../../../core/app_message.dart';

class ProxyAddressChip extends StatelessWidget {
  const ProxyAddressChip({
    super.key,
    required this.address,
    required this.style,
    this.padTop = true,
  });

  /// S3.11 item 7 — false when a parent layout places the chip itself
  /// (look 3 centres it in the orb → speed-button gap): no built-in gap.
  final bool padTop;

  /// «127.0.0.1:port», or null = hidden (collapses with the style's tempo;
  /// an instant cut under animations-off).
  final String? address;
  final MotionStyle style;

  static Future<void> copy(BuildContext context, String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!context.mounted) return;
    AppMessage.show(
      context,
      AppStrings.of(context).proxyAddressCopied(address),
      key: const ValueKey('proxy-address-copied'),
      tone: AppMessageTone.success,
      duration: const Duration(seconds: 3),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final value = address;
    final child = value == null
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: EdgeInsets.only(top: padTop ? 8 * s : 0),
            child: Center(heightFactor: 1, child: _chip(context, s, value)),
          );
    final duration = motionDuration(style, MotionDurations.quick);
    // Animations off: an instant cut (a zero-length AnimatedSize re-dirties
    // itself inside its own layout).
    if (duration == Duration.zero) return child;
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: child,
    );
  }

  Widget _chip(BuildContext context, double s, String value) {
    final strings = AppStrings.of(context);
    return Semantics(
      button: true,
      label: '${strings.proxyAddressCopy}: $value',
      excludeSemantics: true,
      child: GestureDetector(
        key: const ValueKey('proxy-address-chip'),
        behavior: HitTestBehavior.opaque,
        onTap: () => copy(context, value),
        child: Container(
          height: 30 * s,
          padding: EdgeInsets.symmetric(horizontal: 12 * s),
          decoration: BoxDecoration(
            color: AethColors.cardDark,
            borderRadius: BorderRadius.circular(15 * s),
            border: Border.all(color: AethColors.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            // The address is a machine token: always LTR, even under fa.
            textDirection: TextDirection.ltr,
            children: [
              Text(
                value,
                key: const ValueKey('proxy-address-text'),
                textDirection: TextDirection.ltr,
                maxLines: 1,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w600,
                  fontSize: 12 * s,
                  height: 1.2,
                  letterSpacing: 0.3,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: AethColors.textPrimary,
                ),
              ),
              SizedBox(width: 8 * s),
              Icon(
                Icons.copy_rounded,
                size: 14 * s,
                color: AethColors.accentConnected,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
