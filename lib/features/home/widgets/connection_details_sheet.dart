/// Connection details — the live session's entry hops (gateway IP, port,
/// SNI, transport) and exit, from [ConnectionStore.connectionDetails]:
///  * [ConnectionDetailsCaption] — the one-line summary under the status
///    pill while connected («162.159.198.1:443 · www.cloudflare.com»), a
///    tap opens the sheet;
///  * [openConnectionDetailsSheet] — the full sheet with a copy button.
///    It listens to the store, so details that arrive after it opened (the
///    harvest runs right after Connected) fill it in place.
///
/// Addresses and server names always read left-to-right (also under fa).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../connection/connection_details.dart';
import '../../../connection/connection_state.dart';
import '../../../connection/connection_store.dart';
import '../../../core/design_tokens.dart';
import '../../../l10n/app_strings.dart';

/// The short summary of the outermost entry hop: `ip:port · sni`, or just
/// `ip:port` without an SNI. Null without any entry hop.
String? connectionDetailsSummary(ConnectionDetails? details) {
  if (details == null || details.hops.isEmpty) return null;
  final hop = details.hops.first;
  return hop.sni == null ? hop.address : '${hop.address} · ${hop.sni}';
}

class ConnectionDetailsCaption extends StatelessWidget {
  const ConnectionDetailsCaption({
    super.key,
    required this.summary,
    required this.onTap,
  });

  final String summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: AppStrings.of(context).cdTitle,
      child: GestureDetector(
        key: const ValueKey('connection-details-caption'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.info_outline_rounded,
              size: 14,
              color: AethColors.textSecondary,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                summary,
                textDirection: TextDirection.ltr,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w500,
                  fontSize: 12,
                  color: AethColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> openConnectionDetailsSheet(
  BuildContext context,
  ConnectionStore store,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AethColors.cardDark,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        // The session ended under the sheet: nothing left to describe.
        if (store.state != VpnState.connected &&
            store.state != VpnState.reconnecting) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (sheetContext.mounted) Navigator.of(sheetContext).maybePop();
          });
        }
        return ConnectionDetailsSheet(details: store.connectionDetails);
      },
    ),
  );
}

class ConnectionDetailsSheet extends StatelessWidget {
  const ConnectionDetailsSheet({super.key, required this.details});

  /// Null while the post-connect harvest is still running.
  final ConnectionDetails? details;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final d = details;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.8;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AethColors.textSecondary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              strings.cdTitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                fontWeight: FontWeight.w600,
                fontSize: 16,
                color: AethColors.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
            if (d == null)
              _Note(strings.cdWaiting)
            else ...[
              _SectionTitle(strings.cdEntry),
              if (d.hops.isEmpty) _Note(strings.cdNoEntry),
              for (final hop in d.hops) _HopCard(hop: hop),
              if (d.obfsProfile != null)
                _Row(label: strings.cdProfile, value: d.obfsProfile!),
              if (_hasExit(d)) ...[
                const SizedBox(height: 12),
                _SectionTitle(strings.cdExit),
                if (d.exitIp != null)
                  _Row(label: strings.cdExitIp, value: d.exitIp!),
                if (d.exitColo != null)
                  _Row(label: strings.cdColo, value: d.exitColo!),
                if (d.exitCountryCode != null)
                  _Row(
                    label: strings.cdCountry,
                    value: d.exitCountryCode!.toUpperCase(),
                  ),
                if (d.pingMs != null)
                  _Row(label: strings.cdPing, value: '${d.pingMs} ms'),
              ],
              if (d.source != null) ...[
                const SizedBox(height: 12),
                _Note(switch (d.source!) {
                  ConnectionDetailsSource.coreLine => strings.cdSourceCore,
                  ConnectionDetailsSource.lastconn => strings.cdSourceLastconn,
                  ConnectionDetailsSource.logLine => strings.cdSourceLog,
                }),
              ],
              const SizedBox(height: 16),
              Center(
                child: TextButton.icon(
                  key: const ValueKey('connection-details-copy'),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: d.toClipboardText()),
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.maybeOf(context)
                      ?..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(content: Text(strings.cdCopied)),
                      );
                  },
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 18,
                    color: AethColors.accentConnected,
                  ),
                  label: Text(
                    strings.cdCopy,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                      color: AethColors.accentConnected,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static bool _hasExit(ConnectionDetails d) =>
      d.exitIp != null ||
      d.exitColo != null ||
      d.exitCountryCode != null ||
      d.pingMs != null;
}

class _HopCard extends StatelessWidget {
  const _HopCard({required this.hop});

  final ConnectionHop hop;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final transport = [
      if (hop.carrier != null) hop.carrier!,
      if (hop.transport != null) hop.transport!.toUpperCase(),
    ].join(' · ');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      decoration: BoxDecoration(
        border: Border.all(color: AethColors.hairline),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            strings.cdHopName(hop.role),
            style: TextStyle(
              fontFamily: 'IRANYekanX',
              fontWeight: FontWeight.w600,
              fontSize: 13,
              color: AethColors.accentConnected,
            ),
          ),
          const SizedBox(height: 4),
          _Row(label: strings.cdIp, value: hop.host),
          if (hop.port != null) _Row(label: strings.cdPort, value: '${hop.port}'),
          if (hop.sni != null) _Row(label: strings.cdSni, value: hop.sni!),
          if (transport.isNotEmpty)
            _Row(label: strings.cdTransport, value: transport),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'IRANYekanX',
              fontWeight: FontWeight.w400,
              fontSize: 13,
              color: AethColors.textSecondary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SelectableText(
              value,
              textDirection: TextDirection.ltr,
              textAlign: Directionality.of(context) == TextDirection.rtl
                  ? TextAlign.left
                  : TextAlign.right,
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                fontWeight: FontWeight.w500,
                fontSize: 13,
                color: AethColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: 'IRANYekanX',
          fontWeight: FontWeight.w600,
          fontSize: 14,
          color: AethColors.textPrimary,
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontFamily: 'IRANYekanX',
        fontWeight: FontWeight.w400,
        fontSize: 12,
        height: 1.6,
        color: AethColors.textSecondary,
      ),
    );
  }
}
