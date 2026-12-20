/// «اسکنر لبه CDN» — the one-tap edge scanner for Psiphon's CDN-only mode,
/// pushed from the Psiphon page's CDN section.
///
/// One big action starts the run (connection/cdn_scan/cdn_scanner.dart);
/// while it runs and after it, the best 10 edges show live with latency
/// and quality, and ONE button writes them — addresses, server names and
/// the matching built-in lists — and switches fronting to CDN. A snackbar
/// undoes the apply; «Restore previous settings» brings back what the
/// scanner first replaced. Nothing to type anywhere.
///
/// Routing (documented in docs/psiphon-cdn-scanner.md): on Android the
/// VpnService always leaves this app's own uid outside the tunnel, so the
/// probes go direct even while connected; elsewhere a running TUNNEL would
/// carry them, so the scan asks to disconnect first (proxy mode is fine).
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../connection/cdn_scan/cdn_edge_catalog.dart';
import '../../connection/cdn_scan/cdn_probe.dart';
import '../../connection/cdn_scan/cdn_scan_store.dart';
import '../../connection/cdn_scan/cdn_scanner.dart';
import '../../connection/connection_state.dart';
import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/app_theme.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../home/widgets/hero_logo.dart' show ScanRings;
import 'settings_controls.dart';
import 'subpage_frame.dart';

/// Whether probes reach the network directly right now (see library doc).
bool cdnScanAllowedFor(ConnectionStore store) {
  if (store.state == VpnState.disconnected) return true;
  if (store.connectionMode == ConnectionMode.proxy) return true;
  try {
    return Platform.isAndroid;
  } catch (_) {
    return false;
  }
}

class PsiphonCdnScannerPage extends StatefulWidget {
  const PsiphonCdnScannerPage({
    super.key,
    required this.store,
    this.controller,
    this.allowed,
    this.clock,
  });

  final ConnectionStore store;

  /// Test seam — production builds a controller over the real TLS probe.
  final CdnScanController? controller;

  /// Test seam for the routing rule ([cdnScanAllowedFor]).
  final bool Function()? allowed;

  /// Test seam for «x minutes ago».
  final DateTime Function()? clock;

  @override
  State<PsiphonCdnScannerPage> createState() => _PsiphonCdnScannerPageState();
}

class _PsiphonCdnScannerPageState extends State<PsiphonCdnScannerPage> {
  bool _allowed() => widget.allowed?.call() ?? cdnScanAllowedFor(widget.store);

  late final bool _owned = widget.controller == null;
  late final CdnScanController _scan = widget.controller ??
      CdnScanController(
        prober: const TlsCdnEdgeProber(),
        persistence: const PrefsCdnScanPersistence(),
        allowed: _allowed,
      );

  @override
  void initState() {
    super.initState();
    _scan.addListener(_onScan);
    widget.store.addListener(_onStore);
    if (!_scan.loaded) _scan.load();
  }

  void _onScan() {
    if (mounted) setState(() {});
  }

  void _onStore() {
    if (_scan.running && !_allowed()) _scan.block();
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    _scan.removeListener(_onScan);
    // Leaving the page ends the run: nothing scans in the background.
    if (_owned) {
      _scan.dispose();
    } else {
      _scan.stop();
    }
    super.dispose();
  }

  DateTime _now() => (widget.clock ?? DateTime.now)();

  void _snack(String text, {SnackBarAction? action}) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(
      SnackBar(
        content: Text(text, style: const TextStyle(fontFamily: 'IRANYekanX')),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        action: action,
      ),
    );
  }

  void _apply(AppStrings t) {
    final plan = _scan.plan;
    if (plan == null) return;
    late CdnSettingsSnapshot before;
    widget.store.updateCore((c) => before = applyCdnPlan(c, plan));
    cdnScanApplyRevision.value++;
    // Keep the settings from before the scanner FIRST touched them.
    if (_scan.previous == null) _scan.rememberPrevious(before);
    _snack(
      t.cdnScanApplied(plan.count),
      action: SnackBarAction(
        label: t.cdnScanUndo,
        onPressed: () => _restore(before, t, silent: true),
      ),
    );
  }

  void _restore(CdnSettingsSnapshot snapshot, AppStrings t, {bool silent = false}) {
    widget.store.updateCore(snapshot.restoreInto);
    cdnScanApplyRevision.value++;
    if (_scan.previous != null &&
        _sameAs(_scan.previous!, widget.store)) {
      _scan.forgetPrevious();
    }
    if (!silent && mounted) _snack(t.cdnScanRestored);
  }

  bool _sameAs(CdnSettingsSnapshot s, ConnectionStore store) {
    final c = store.coreSettings;
    return c.psiphonFronting == s.fronting &&
        c.cdnIps == s.ips &&
        c.cdnSni == s.sni &&
        c.cdnSets == s.sets;
  }

  String _ago(AppStrings t, DateTime at) {
    final d = _now().difference(at);
    if (d.inMinutes < 1) return t.cdnScanAgoNow;
    if (d.inHours < 1) return t.cdnScanAgoMin(d.inMinutes);
    if (d.inDays < 1) return t.cdnScanAgoHour(d.inHours);
    return t.cdnScanAgoDay(d.inDays);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return SubPageFrame(
      store: widget.store,
      title: t.cdnScanTitle,
      subtitle: t.cdnScanSubtitle,
      icon: AppAssets.iconScan1,
      children: () {
        final top = _scan.top;
        final plan = _scan.plan;
        final applied = plan != null && plan.appliedIn(widget.store.coreSettings);
        return [
          // ---- the one action + live status
          SubSectionCard(
            padding: EdgeInsets.all(16 * s),
            child: _StatusPanel(
              scan: _scan,
              strings: t,
              savedAgo: _scan.resultsAt == null ? null : _ago(t, _scan.resultsAt!),
              hasResults: top.isNotEmpty,
              onStart: _scan.start,
              onStop: _scan.stop,
            ),
          ),

          // ---- the best edges, live (only once a run started or a
          // saved one exists: an empty card would only repeat the hero)
          if (top.isNotEmpty || _scan.running) ...[
            SizedBox(height: 24 * s),
            SubSectionHeading(
              icon: AppAssets.iconChart,
              title: t.cdnScanResultsTitle,
            ),
            const SubSectionGap.headingToCard(),
            SubSectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (top.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 6 * s),
                      child: SettingInfoText(t.cdnScanResultsWaiting),
                    )
                  else
                    for (var i = 0; i < top.length; i++) ...[
                      if (i > 0) const SubSectionDivider(),
                      _EdgeRow(rank: i + 1, edge: top[i], strings: t),
                    ],
                ],
              ),
            ),
          ],
          if (top.isNotEmpty || _scan.running) ...[
            SizedBox(height: 14 * s),
            _ScanButton(
              keyId: 'cdn-use',
              label: applied
                  ? t.cdnScanInUse
                  : (plan == null ? t.cdnScanUseWaiting : t.cdnScanUse(plan.count)),
              icon: applied ? AppAssets.iconTickCircle : AppAssets.iconTick,
              kind: applied || plan == null ? _BtnKind.disabled : _BtnKind.primary,
              onTap: plan == null || applied ? null : () => _apply(t),
            ),
          ],
          if (_scan.previous != null) ...[
            SizedBox(height: 8 * s),
            _ScanButton(
              keyId: 'cdn-restore',
              label: t.cdnScanRestore,
              icon: AppAssets.iconRedo,
              kind: _BtnKind.quiet,
              onTap: () => _restore(_scan.previous!, t),
            ),
          ],

          // ---- how it works
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconInformationCircle,
            title: t.cdnScanHowTitle,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingInfoText(t.cdnScanHow),
                const SubSectionDivider(),
                SettingInfoText(t.appliesNextConnect),
              ],
            ),
          ),
        ];
      },
    );
  }
}

/// The hero: status glyph + title/subtitle, progress, the big action.
class _StatusPanel extends StatelessWidget {
  const _StatusPanel({
    required this.scan,
    required this.strings,
    required this.savedAgo,
    required this.hasResults,
    required this.onStart,
    required this.onStop,
  });

  final CdnScanController scan;
  final AppStrings strings;
  final String? savedAgo;
  final bool hasResults;
  final VoidCallback onStart;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final t = strings;
    final phase = scan.phase;
    final running = scan.running;
    final usable = scan.usableCount;

    String title;
    String body;
    String glyph = AppAssets.iconScan1;
    Color tone = AethColors.accentConnected;
    switch (phase) {
      case CdnScanPhase.names:
        title = t.cdnScanPhaseNames;
        body = t.cdnScanProgress(scan.tested, scan.foundCount);
      case CdnScanPhase.sweep:
        title = t.cdnScanPhaseSweep;
        body = t.cdnScanProgress(scan.tested, scan.foundCount);
      case CdnScanPhase.confirm:
        title = t.cdnScanPhaseConfirm;
        body = t.cdnScanProgress(scan.tested, scan.foundCount);
      case CdnScanPhase.done:
        title = t.cdnScanDoneTitle(usable);
        body = savedAgo == null
            ? t.cdnScanProgress(scan.tested, scan.foundCount)
            : t.cdnScanSaved(savedAgo!);
        glyph = AppAssets.iconTickCircle;
      case CdnScanPhase.empty:
        title = t.cdnScanEmptyTitle;
        body = t.cdnScanEmpty;
        glyph = AppAssets.iconDangerTriangle;
        tone = AethColors.semanticWarning;
      case CdnScanPhase.offline:
        title = t.cdnScanOfflineTitle;
        body = t.cdnScanOffline;
        glyph = AppAssets.iconWifi;
        tone = AethColors.semanticError;
      case CdnScanPhase.stopped:
        title = t.cdnScanStoppedTitle;
        body = t.cdnScanStopped;
        glyph = AppAssets.iconTimeCircle1;
        tone = AethColors.semanticWarning;
      case CdnScanPhase.blocked:
        title = t.cdnScanBlockedTitle;
        body = t.cdnScanBlocked;
        glyph = AppAssets.iconShieldCross;
        tone = AethColors.semanticWarning;
      case CdnScanPhase.idle:
        if (hasResults && savedAgo != null) {
          title = t.cdnScanDoneTitle(usable);
          body = t.cdnScanSaved(savedAgo!);
          glyph = AppAssets.iconTickCircle;
        } else {
          title = t.cdnScanIdleTitle;
          body = t.cdnScanIdleHint;
        }
    }

    final progress = switch (phase) {
      CdnScanPhase.names => (scan.tested / scan.budget).clamp(0.02, 0.12),
      CdnScanPhase.sweep => [
          scan.tested / scan.budget,
          usable / scan.targetUsable,
        ].reduce((a, b) => a > b ? a : b).clamp(0.05, 0.92),
      CdnScanPhase.confirm => 0.96,
      _ => 1.0,
    };

    return Directionality(
      textDirection: appContentDirection(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48 * s,
                height: 48 * s,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: AethThemeSync.light ? 0.12 : 0.14),
                  borderRadius: BorderRadius.circular(16 * s),
                ),
                child: running
                    ? ScanRings(color: tone, size: 28 * s)
                    : SvgGlyph(asset: glyph, size: 24 * s, color: tone),
              ),
              SizedBox(width: 12 * s),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        key: const ValueKey('cdn-status-title'),
                        style: settingsTitleStyle(s).copyWith(fontSize: 14.5 * s),
                      ),
                      SizedBox(height: 4 * s),
                      Text(
                        body,
                        key: const ValueKey('cdn-status-body'),
                        style: settingsDescStyle(s),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (running) ...[
            SizedBox(height: 14 * s),
            _ProgressBar(value: progress.toDouble()),
          ],
          SizedBox(height: 16 * s),
          if (running)
            _ScanButton(
              keyId: 'cdn-stop',
              label: t.cdnScanStop,
              icon: AppAssets.iconCloseCircle,
              kind: _BtnKind.secondary,
              onTap: onStop,
            )
          else
            _ScanButton(
              keyId: 'cdn-start',
              label: hasResults || phase != CdnScanPhase.idle
                  ? t.cdnScanRescan
                  : t.cdnScanStart,
              icon: hasResults ? AppAssets.iconRedo : AppAssets.iconScan1,
              // Once edges are listed, «Use these» is the primary action.
              kind: hasResults ? _BtnKind.secondary : _BtnKind.primary,
              onTap: onStart,
            ),
        ],
      ),
    );
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value});
  final double value;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    return Semantics(
      value: '${(value * 100).round()}%',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6 * s),
        child: Container(
          height: 6 * s,
          color: AethColors.hairline,
          alignment: AlignmentDirectional.centerStart,
          child: LayoutBuilder(
            builder: (context, c) => AnimatedContainer(
              duration: Duration(milliseconds: recipe.controlMs),
              curve: Curves.easeOutCubic,
              width: c.maxWidth * value.clamp(0.0, 1.0),
              decoration: BoxDecoration(
                color: AethColors.accentConnected,
                borderRadius: BorderRadius.circular(6 * s),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One edge: rank · address (+ CDN · server name) · latency + quality.
class _EdgeRow extends StatelessWidget {
  const _EdgeRow({required this.rank, required this.edge, required this.strings});

  final int rank;
  final CdnEdgeResult edge;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final t = strings;
    final pending = !edge.usable;
    final (qLabel, qColor) = pending
        ? (t.cdnScanChecking, AethColors.textSecondary)
        : switch (edge.quality) {
            CdnEdgeQuality.excellent => (t.cdnScanExcellent, AethColors.accentConnected),
            CdnEdgeQuality.good => (t.cdnScanGood, AethColors.semanticWarning),
            CdnEdgeQuality.fair => (t.cdnScanFair, AethColors.textSecondary),
          };
    final ms = t.cdnScanMs(edge.latencyMs);
    final spec = cdnSpecOf(edge.family);
    return Semantics(
      key: ValueKey('cdn-edge-${edge.ip}'),
      container: true,
      label: '${t.cdnScanRank(rank)}, ${edge.ip}, ${spec.label}, $ms, $qLabel',
      excludeSemantics: true,
      child: Opacity(
        opacity: pending ? 0.62 : 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Container(
                width: 28 * s,
                height: 28 * s,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: rank == 1 && !pending
                      ? AethColors.accentConnected
                      : AethColors.accentContainer,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$rank',
                  style: TextStyle(
                    fontFamily: 'IRANYekanX',
                    fontWeight: FontWeight.w700,
                    fontSize: 12 * s,
                    color: rank == 1 && !pending
                        ? AethColors.onAccent
                        : AethColors.accentInk,
                  ),
                ),
              ),
              SizedBox(width: 10 * s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Addresses always read left-to-right.
                    Text(
                      edge.ip,
                      textDirection: TextDirection.ltr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: settingsTitleStyle(s).copyWith(
                        fontSize: 13.5 * s,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      '${spec.label} · ${edge.sni}',
                      textDirection: TextDirection.ltr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: settingsDescStyle(s).copyWith(fontSize: 10.5 * s),
                    ),
                  ],
                ),
              ),
              SizedBox(width: 8 * s),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    ms,
                    style: settingsTitleStyle(s).copyWith(
                      fontSize: 12.5 * s,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  SizedBox(height: 3 * s),
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 2 * s),
                    decoration: BoxDecoration(
                      color: qColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20 * s),
                    ),
                    child: Text(
                      qLabel,
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontWeight: FontWeight.w600,
                        fontSize: 10 * s,
                        height: 1.4,
                        color: qColor,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _BtnKind { primary, secondary, quiet, disabled }

/// The app's pill action (SettingActionButton's face) with the states this
/// page needs: primary, secondary (outlined), quiet (text) and disabled.
/// Always ≥ 48 dp tall.
class _ScanButton extends StatelessWidget {
  const _ScanButton({
    required this.keyId,
    required this.label,
    required this.kind,
    required this.onTap,
    this.icon,
  });

  final String keyId;
  final String label;
  final _BtnKind kind;
  final VoidCallback? onTap;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    final (bg, fg, border) = switch (kind) {
      _BtnKind.primary => (AethColors.accentConnected, AethColors.onAccent, null),
      _BtnKind.secondary => (
          Colors.transparent,
          AethColors.accentConnected,
          AethColors.accentConnected.withValues(alpha: 0.55),
        ),
      _BtnKind.quiet => (Colors.transparent, AethColors.textSecondary, null),
      _BtnKind.disabled => (
          AethColors.accentConnected.withValues(alpha: 0.10),
          AethColors.textSecondary,
          null,
        ),
    };
    final enabled = onTap != null && kind != _BtnKind.disabled;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        key: ValueKey('action-$keyId'),
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: Duration(milliseconds: recipe.controlMs),
          curve: ClampedCurve(recipe.controlCurve),
          constraints: const BoxConstraints(minHeight: 48),
          padding: EdgeInsets.symmetric(horizontal: 14 * s, vertical: 10 * s),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14 * s),
            border: border == null ? null : Border.all(color: border, width: 1.2),
          ),
          child: Directionality(
            textDirection: appContentDirection(context),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  SvgGlyph(asset: icon!, size: 18 * s, color: fg),
                  SizedBox(width: 8 * s),
                ],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: kind == _BtnKind.quiet ? FontWeight.w600 : FontWeight.w700,
                      fontSize: 13 * s,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
