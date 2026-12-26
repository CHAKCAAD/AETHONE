/// Connection details — the live session's entry hops (gateway IP, port,
/// SNI, transport) and exit (IP, data centre, country, ping), from
/// [ConnectionStore.connectionDetails].
///
/// 2026-12-21 (owner) — the details are no longer a separate caption under
/// the status pill with its own Material sheet: the STATUS control of each
/// home look (the status pill of looks 1/2, the status disc of look 3)
/// opens them, and they ride the protocol sheet's own host — the same
/// slide-up panel, home scale-back, dimming barrier and drag-to-dismiss
/// ([ProtocolSheetController.openDetails]). The panel is re-cut in the
/// app's language: a protocol header, an exit tile grid, the entry hops as
/// cards, every value tap-to-copy, and one «copy all» pill.
///
/// It works for EVERY protocol: the exit block comes from the tunnel probe
/// (all sessions); the entry block from the core's `[connection]` line,
/// lastconn or the stock lines — a protocol that reports no entry (Tor,
/// Lantern…) says so plainly instead of showing an empty card.
///
/// Addresses and server names always read left-to-right (also under fa).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../connection/connection_details.dart';
import '../../../connection/connection_store.dart';
import '../../../core/app_assets.dart';
import '../../../core/design_tokens.dart';
import '../../../core/motion.dart';
import '../../../l10n/app_strings.dart';
import '../../shared/protocol_glyph.dart';
import 'look_three.dart' show look3ProtocolGlyphSize;
import '../../../core/app_message.dart';

/// The short summary of the outermost entry hop: `ip:port · sni`, or just
/// `ip:port` without an SNI. Null without any entry hop.
String? connectionDetailsSummary(ConnectionDetails? details) {
  if (details == null || details.hops.isEmpty) return null;
  final hop = details.hops.first;
  return hop.sni == null ? hop.address : '${hop.address} · ${hop.sni}';
}

/// The details panel's natural height (ref px) — the host clamps it on
/// squat screens; the content scrolls inside.
const double kConnectionDetailsPanelH = 600;

/// Copies [text] and confirms with the app's top message. The message
/// lives on the ROOT overlay, so it stays readable after the panel closes.
Future<void> _copy(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  HapticFeedback.selectionClick();
  if (!context.mounted) return;
  AppMessage.show(
    context,
    AppStrings.of(context).cdCopied,
    key: const ValueKey('connection-details-copied'),
    tone: AppMessageTone.success,
    duration: const Duration(seconds: 3),
  );
}

/// The whole panel: the protocol sheet's surface + handle, then the
/// header and [ConnectionDetailsSheet].
class ConnectionDetailsPanel extends StatelessWidget {
  const ConnectionDetailsPanel({
    super.key,
    required this.store,
    this.onCopiedAll,
  });

  final ConnectionStore store;

  /// S3.10 (item 13) — called after «Copy details» copied the whole
  /// report: the host closes the panel and the user is back on the home
  /// screen (the confirmation stays on screen at the top). Single values
  /// copied by a tap keep the panel open.
  final VoidCallback? onCopiedAll;

  @override
  Widget build(BuildContext context) {
    // 2026-12-22 (owner) — the panel listens to the store itself: details
    // that land (or are re-sent) while it is open replace the «reading…»
    // card at once, and a fresh tap-to-refresh ping replaces the first.
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final strings = AppStrings.of(context);
    final protocol = store.smartDisplayProtocol;
    final raw = store.connectionDetails;
    // The ping shown is the store's LATEST measured one (the home
    // readout, refreshed on tap), not the harvest's first sample.
    final live = store.pingMs;
    final d = (raw != null && live != null && live >= 0)
        ? raw.withExit(pingMs: live)
        : raw;
    return Container(
      key: const ValueKey('connection-details-panel'),
      decoration: BoxDecoration(
        color: AethColors.protoSheetBg,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AethGeometry.protoSheetRadius * s),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: AethGeometry.protoSheetShadowAlpha,
            ),
            offset: Offset(0, AethGeometry.protoSheetShadowDy * s),
            blurRadius: AethGeometry.protoSheetShadowBlur * s,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The protocol sheet's own handle.
          Padding(
            padding: EdgeInsets.only(top: AethGeometry.protoSheetHandleTop * s),
            child: Center(
              child: Container(
                width: AethGeometry.protoSheetHandleW * s,
                height: AethGeometry.protoSheetHandleH * s,
                decoration: BoxDecoration(
                  color: AethColors.protoSheetChip,
                  borderRadius: BorderRadius.circular(
                    AethGeometry.protoSheetHandleH * s,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(height: 22 * s),
          // Header: the protocol disc, the title + protocol name.
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AethGeometry.pageHPadding * s,
            ),
            child: Row(
              children: [
                Container(
                  width: 52 * s,
                  height: 52 * s,
                  alignment: Alignment.center,
                  // S3.10 (item 12) — ONE shape under every home look: the
                  // details sheet no longer follows look 3's rounder
                  // vocabulary (it read as a different sheet there).
                  decoration: BoxDecoration(
                    color: AethColors.protoSheetChip,
                    borderRadius: BorderRadius.circular(16 * s),
                  ),
                  child: ProtocolGlyph(
                    id: protocol,
                    size: look3ProtocolGlyphSize(protocol) * 0.9 * s,
                  ),
                ),
                SizedBox(width: 12 * s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        strings.cdTitle,
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontWeight: FontWeight.w700,
                          fontSize: 17 * s,
                          color: AethColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 2 * s),
                      Text(
                        strings.protocolName(protocol),
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontWeight: FontWeight.w400,
                          fontSize: 13 * s,
                          color: AethColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: 18 * s),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                AethGeometry.pageHPadding * s,
                0,
                AethGeometry.pageHPadding * s,
                24 * s,
              ),
              child: ConnectionDetailsSheet(details: d),
            ),
          ),
          // «Copy all» — pinned under the scroll so it is always in reach.
          if (d != null)
            Padding(
              padding: EdgeInsets.fromLTRB(
                AethGeometry.pageHPadding * s,
                8 * s,
                AethGeometry.pageHPadding * s,
                16 * s,
              ),
              child: Builder(
                builder: (context) {
                  return // «Copy all» — the accent pill.
                  Semantics(
                    button: true,
                    child: GestureDetector(
                      key: const ValueKey('connection-details-copy'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () async {
                        await _copy(context, d.toClipboardText());
                        onCopiedAll?.call();
                      },
                      child: Container(
                        height: 52 * s,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AethColors.accentConnected,
                          borderRadius: BorderRadius.circular(16 * s),
                        ),
                        child: Text(
                          strings.cdCopy,
                          style: TextStyle(
                            fontFamily: 'IRANYekanX',
                            fontWeight: FontWeight.w600,
                            fontSize: 15 * s,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// The panel's body (also usable on its own).
class ConnectionDetailsSheet extends StatelessWidget {
  const ConnectionDetailsSheet({super.key, required this.details});

  /// Null while the post-connect harvest is still running.
  final ConnectionDetails? details;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final d = details;
    if (d == null) {
      return _Card(
        child: Row(
          children: [
            SizedBox.square(
              dimension: 18 * s,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AethColors.accentConnected,
              ),
            ),
            SizedBox(width: 12 * s),
            Expanded(child: _Note(strings.cdWaiting)),
          ],
        ),
      );
    }
    final exitTiles = <Widget>[
      if (d.exitIp != null)
        _Tile(
          icon: AppAssets.iconWebsite,
          label: strings.cdExitIp,
          value: d.exitIp!,
        ),
      if (d.exitColo != null)
        _Tile(
          icon: AppAssets.iconLocation,
          label: strings.cdColo,
          value: d.exitColo!,
        ),
      if (d.exitCountryCode != null)
        _Tile(
          icon: AppAssets.iconMap,
          label: strings.cdCountry,
          value: d.exitCountryCode!.toUpperCase(),
        ),
      if (d.pingMs != null)
        _Tile(
          icon: AppAssets.iconActivity4,
          label: strings.cdPing,
          value: '${d.pingMs} ms',
        ),
    ];
    return Column(
      key: const ValueKey('connection-details-body'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (exitTiles.isNotEmpty) ...[
          _SectionTitle(icon: AppAssets.iconWebsite, text: strings.cdExit),
          _TileGrid(tiles: exitTiles),
          SizedBox(height: 18 * s),
        ],
        _SectionTitle(
          icon: AppAssets.iconArrowSwapHorizontal,
          text: strings.cdEntry,
        ),
        if (d.hops.isEmpty)
          _Card(child: _Note(strings.cdNoEntry))
        else
          for (final hop in d.hops) _HopCard(hop: hop),
        if (d.obfsProfile != null)
          _Card(
            child: _Row(label: strings.cdProfile, value: d.obfsProfile!),
          ),
        if (d.source != null) ...[
          SizedBox(height: 4 * s),
          _Note(switch (d.source!) {
            ConnectionDetailsSource.coreLine => strings.cdSourceCore,
            ConnectionDetailsSource.lastconn => strings.cdSourceLastconn,
            ConnectionDetailsSource.logLine => strings.cdSourceLog,
          }),
        ],
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Container(
      margin: EdgeInsets.only(bottom: 10 * s),
      padding: EdgeInsets.symmetric(horizontal: 14 * s, vertical: 12 * s),
      decoration: BoxDecoration(
        color: AethColors.protoSheetChip,
        borderRadius: BorderRadius.circular(18 * s),
      ),
      child: child,
    );
  }
}

class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.tiles});
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final gap = 10 * s;
    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i += 2) {
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: gap),
          child: Row(
            children: [
              Expanded(child: tiles[i]),
              SizedBox(width: gap),
              Expanded(
                child: i + 1 < tiles.length
                    ? tiles[i + 1]
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

/// One exit value: icon, label, the value; a tap copies the value.
class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.value});
  final String icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _copy(context, value),
      child: Container(
        padding: EdgeInsets.all(12 * s),
        decoration: BoxDecoration(
          color: AethColors.protoSheetChip,
          borderRadius: BorderRadius.circular(18 * s),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SvgPicture.asset(
                  icon,
                  width: 16 * s,
                  height: 16 * s,
                  colorFilter: ColorFilter.mode(
                    AethColors.accentConnected,
                    BlendMode.srcIn,
                  ),
                ),
                SizedBox(width: 6 * s),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontSize: 12 * s,
                      color: AethColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: 6 * s),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                value,
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w600,
                  fontSize: 15 * s,
                  color: AethColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HopCard extends StatelessWidget {
  const _HopCard({required this.hop});

  final ConnectionHop hop;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final transport = [
      if (hop.carrier != null) hop.carrier!,
      if (hop.transport != null) hop.transport!.toUpperCase(),
    ].join('  •  ');
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 8 * s,
                height: 8 * s,
                decoration: BoxDecoration(
                  color: AethColors.accentConnected,
                  shape: BoxShape.circle,
                ),
              ),
              SizedBox(width: 8 * s),
              Text(
                strings.cdHopName(hop.role),
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 14 * s,
                  color: AethColors.textPrimary,
                ),
              ),
            ],
          ),
          SizedBox(height: 6 * s),
          _Row(label: strings.cdIp, value: hop.host),
          if (hop.port != null)
            _Row(label: strings.cdPort, value: '${hop.port}'),
          if (hop.sni != null) _Row(label: strings.cdSni, value: hop.sni!),
          if (transport.isNotEmpty)
            _Row(label: strings.cdTransport, value: transport),
        ],
      ),
    );
  }
}

/// label … value (value LTR, tap to copy).
class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _copy(context, value),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 5 * s),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                fontSize: 13 * s,
                color: AethColors.textSecondary,
              ),
            ),
            SizedBox(width: 12 * s),
            Expanded(
              child: Text(
                value,
                textAlign: appContentDirection(context) == TextDirection.rtl
                    ? TextAlign.left
                    : TextAlign.right,
                textDirection: TextDirection.ltr,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w600,
                  fontSize: 13.5 * s,
                  color: AethColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.icon, required this.text});
  final String icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Padding(
      padding: EdgeInsets.only(bottom: 10 * s),
      child: Row(
        children: [
          SvgPicture.asset(
            icon,
            width: 18 * s,
            height: 18 * s,
            colorFilter: ColorFilter.mode(
              AethColors.textPrimary,
              BlendMode.srcIn,
            ),
          ),
          SizedBox(width: 8 * s),
          Text(
            text,
            style: TextStyle(
              fontFamily: 'IRANYekanX',
              fontWeight: FontWeight.w700,
              fontSize: 14 * s,
              color: AethColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Text(
      text,
      style: TextStyle(
        fontFamily: 'IRANYekanX',
        fontSize: 12.5 * s,
        height: 1.6,
        color: AethColors.textSecondary,
      ),
    );
  }
}
