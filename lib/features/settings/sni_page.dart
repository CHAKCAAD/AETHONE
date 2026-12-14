/// SNI Manager 2.0 — «مدیریت SNI»: the MASQUE server-name manager, pushed
/// from the core page's SNI row.
///
/// Three independent things on one page (see connection/sni_catalog.dart):
///  * AVAILABLE — the recommended presets (the core default among them)
///    and the user's own names (add / edit / delete);
///  * SELECTED — up to [kMaxMasqueSnis] names, toggled one at a time, in
///    the order the core tries them (`--masque-sni a,b,c`);
///  * SCAN RESULTS — per name, from the real probe (the core's own
///    gateway verification, TLS fallback) through [SniScanController]:
///    single tests, a group scan of the selection, real progress, cancel.
/// A result never changes a selection, and adding a name never selects it.
///
/// SNI Scanner 2.2 adds «Scan All Domains» (every available name, one at
/// a time, same runner and probe), «Select Top 6» (only after a complete
/// full run, only core-verified names — the one explicit act that writes
/// scan results into the selection) and FIFO manual selection (a 7th pick
/// evicts the oldest pick). The full-run report lives with the page's
/// controller: leaving the page cancels a run and drops the report, so
/// Top 6 can never be computed from a scan the user did not just see.
library;

import 'package:flutter/material.dart';

import '../../connection/connection_state.dart';
import '../../connection/connection_store.dart';
import '../../connection/core_settings.dart';
import '../../connection/sni_catalog.dart';
import '../../connection/sni_probe.dart';
import '../../connection/sni_scan.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class SniSettingsPage extends StatefulWidget {
  const SniSettingsPage({
    super.key,
    required this.store,
    this.probe,
    this.resultStore,
    this.clock,
  });

  final ConnectionStore store;

  /// Test seam — production builds the platform probe (core, TLS fallback).
  final SniProbe? probe;

  /// Test seam — production keeps results in shared_preferences.
  final SniResultStore? resultStore;

  /// Test seam for «x minutes ago» / staleness.
  final DateTime Function()? clock;

  @override
  State<SniSettingsPage> createState() => _SniSettingsPageState();
}

class _SniSettingsPageState extends State<SniSettingsPage> {
  /// SNI Scanner 2.1: a probe runs only while no connection owns the
  /// core. Any other state (starting, connecting, connected, reconnecting,
  /// disconnecting, failed) refuses probes and cancels a running scan.
  bool get _probeAllowed => widget.store.state == VpnState.disconnected;

  late final SniScanController _scan = SniScanController(
    probe: widget.probe ?? PlatformSniProbe(coreAllowed: () => _probeAllowed),
    store: widget.resultStore ?? PrefsSniResultStore(),
    clock: widget.clock,
    allowed: () => _probeAllowed,
  )..addListener(_onScan);

  String _query = '';
  bool _disposed = false;
  VpnState? _lastState;

  @override
  void initState() {
    super.initState();
    _lastState = widget.store.state;
    widget.store.addListener(_onStore);
    _scan.load();
  }

  void _onScan() {
    if (mounted && !_disposed) setState(() {});
  }

  /// Watches the connection: the moment it leaves `disconnected`, the scan
  /// in flight is cancelled (the probe's FFI job with it). Only a STATE
  /// change acts; other store notifications are ignored, so this cannot
  /// loop.
  void _onStore() {
    if (_disposed) return;
    final st = widget.store.state;
    if (st == _lastState) return;
    _lastState = st;
    if (st != VpnState.disconnected && _scan.running) {
      _scan.cancel(bySystem: true);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _disposed = true;
    widget.store.removeListener(_onStore);
    _scan
      ..removeListener(_onScan)
      ..dispose(); // cancels a running scan (no background scan)
    super.dispose();
  }

  void _test(String host, CoreSettings core, AppStrings t) {
    if (!_probeAllowed) {
      _snack(t.sni2VpnActive);
      return;
    }
    _scan.testOne(host, core);
  }

  CoreSettings get _core => widget.store.coreSettings;

  void _snack(String text) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(
      SnackBar(
        content: Text(text, style: const TextStyle(fontFamily: 'IRANYekanX')),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _toggle(String host, AppStrings t) {
    SniToggleResult? r;
    widget.store.updateCore((c) => r = toggleSniFifo(c, host));
    if (r?.outcome == SniToggleOutcome.replaced) {
      _snack(t.sni3Replaced(r!.evicted!, r!.added!));
    }
  }

  void _scanAll(CoreSettings core, AppStrings t) {
    if (!_probeAllowed) {
      _snack(t.sni2VpnActive);
      return;
    }
    _scan.scanAll([for (final a in availableSnis(core)) a.host], core);
  }

  void _selectTop(AppStrings t) {
    final avail = {for (final a in availableSnis(_core)) a.host};
    final top = _scan.topSnis(available: avail);
    switch (top.refusal) {
      case SniTopRefusal.noFullScan:
        _snack(t.sni3TopNeedsScan);
        return;
      case SniTopRefusal.stale:
        _snack(t.sni3TopStale);
        return;
      case SniTopRefusal.noneVerified:
        _snack(t.sni3TopNone); // the previous selection is kept
        return;
      case null:
        break;
    }
    var applied = false;
    widget.store.updateCore((c) => applied = applyTopSnis(c, top.ranked));
    _snack(applied ? t.sni3TopApplied(top.ranked.length) : t.sni3TopNone);
  }

  Future<void> _add(AppStrings t) async {
    final host = await _showNameSheet(
      context,
      title: t.sni2Add,
      desc: t.sni2AddDesc,
      confirm: t.sni2AddConfirm,
      initial: '',
      validate: (raw) => validateSniInput(
        raw,
        existing: availableSnis(_core).map((a) => a.host),
      ),
    );
    if (host == null || !mounted) return;
    SniInputResult? r;
    widget.store.updateCore((c) => r = addCustomSni(c, host));
    if (r?.ok == true) _snack(t.sni2Added(r!.host!));
  }

  Future<void> _edit(SniAvailable a, AppStrings t) async {
    final id = a.customId;
    if (id == null) return;
    final host = await _showNameSheet(
      context,
      title: t.sni2EditTitle,
      desc: t.sni2EditDesc,
      confirm: t.sni2Save,
      initial: a.host,
      validate: (raw) => validateSniInput(
        raw,
        existing:
            availableSnis(_core).map((x) => x.host).where((h) => h != a.host),
      ),
    );
    if (host == null || !mounted || host == a.host) return;
    SniInputResult? r;
    widget.store.updateCore((c) => r = editCustomSni(c, id, host));
    // The old result was about the old name: it is gone, not carried.
    if (r?.ok == true) _scan.forget(a.host);
  }

  Future<void> _delete(SniAvailable a, AppStrings t) async {
    final id = a.customId;
    if (id == null) return;
    final selected = selectedSnis(_core).contains(a.host);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: appContentDirection(context),
        child: AlertDialog(
          backgroundColor: AethColors.surfaceFloating,
          title: Text(
            t.sni2DeleteTitle,
            style: _ts(15, FontWeight.w700, AethColors.textPrimary),
          ),
          content: Text(
            [t.sni2DeleteBody(a.host), if (selected) t.sni2DeleteSelected]
                .join('\n'),
            style: _ts(12.5, FontWeight.w400, AethColors.textSecondary),
          ),
          actions: [
            TextButton(
              key: const ValueKey('sni-delete-cancel'),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(t.sni2Cancel,
                  style: _ts(13, FontWeight.w600, AethColors.textSecondary)),
            ),
            TextButton(
              key: const ValueKey('sni-delete-confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(t.sni2Delete,
                  style: _ts(13, FontWeight.w700, AethColors.semanticError)),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    widget.store.updateCore((c) => deleteCustomSni(c, id));
    _scan.forget(a.host);
  }

  bool _matches(String host) =>
      _query.isEmpty || host.contains(_query.trim().toLowerCase());

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final store = widget.store;
    return SubPageFrame(
      store: store,
      title: t.sni2Title,
      icon: AppAssets.iconWebsite,
      subtitle: t.sni2Sub,
      children: () {
        final core = store.coreSettings;
        final selected = selectedSnis(core);
        final all = availableSnis(core);
        final customs = [for (final a in all) if (a.isCustom && _matches(a.host)) a];
        final presets = [for (final a in all) if (!a.isCustom && _matches(a.host)) a];
        Widget card(SniAvailable a) => Padding(
          padding: EdgeInsets.only(bottom: 8 * s),
          child: _SniCard(
            entry: a,
            record: _scan.recordOf(a.host),
            loading: _scan.loading,
            now: _scan.now(),
            selected: selected.contains(a.host),
            order: selected.contains(a.host)
                ? selected.indexOf(a.host) + 1
                : null,
            // FIFO: a full list still takes a new pick (it evicts the
            // oldest), so no card is dimmed as unavailable.
            capReached: false,
            tag: switch (a.source) {
              SniSource.core => t.sni2TagCore,
              SniSource.custom => t.sni2TagCustom,
              SniSource.recommended =>
                a.host == kDefaultMasqueSni
                    ? t.sni2TagApp
                    : t.sni2TagRecommended,
            },
            onToggle: () => _toggle(a.host, t),
            onTest: () => _test(a.host, core, t),
            onEdit: a.isCustom ? () => _edit(a, t) : null,
            onDelete: a.isCustom ? () => _delete(a, t) : null,
          ),
        );
        return [
          Directionality(
            textDirection: appContentDirection(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ---- Selection counter ----
                _CounterCard(
                  count: selected.length,
                  max: kMaxMasqueSnis,
                  label: t.sni2Counter(selected.length, kMaxMasqueSnis),
                  note: selected.isEmpty
                      ? t.sni2NoneSelected(kDefaultMasqueSni)
                      : selected.length >= kMaxMasqueSnis
                          ? t.sni3FifoNote
                          : t.sni2OrderNote,
                ),
                SizedBox(height: 12 * s),
                // ---- Scan ----
                _ScanCard(
                  scan: _scan,
                  enabled:
                      selected.isNotEmpty && !_scan.loading && _probeAllowed,
                  vpnActive: !_probeAllowed,
                  onScan: () => _scan.scan(selected, core),
                  onCancel: _scan.cancel,
                  scanAllEnabled:
                      all.isNotEmpty && !_scan.loading && _probeAllowed,
                  onScanAll: () => _scanAll(core, t),
                  topEnabled: !_scan.running &&
                      (_scan.lastFullReport?.complete ?? false),
                  onSelectTop: () => _selectTop(t),
                ),
                SizedBox(height: 16 * s),
                // ---- Search ----
                _SearchField(
                  hint: t.sni2Search,
                  onChanged: (v) => setState(() => _query = v),
                ),
                SizedBox(height: 20 * s),
                // ---- Custom names ----
                Row(
                  children: [
                    Expanded(
                      child: SubSectionHeading(
                        icon: AppAssets.iconAdd,
                        title: t.sni2SecCustom,
                      ),
                    ),
                    _PillButton(
                      keyId: 'sni-add',
                      icon: Icons.add_rounded,
                      label: t.sni2Add,
                      onTap: () => _add(t),
                    ),
                  ],
                ),
                const SubSectionGap.headingToCard(),
                if (core.customSnis.isEmpty)
                  SubSectionCard(
                    child: Text(
                      t.sni2CustomEmpty,
                      key: const ValueKey('sni-custom-empty'),
                      style: _ts(12, FontWeight.w400, AethColors.textSecondary),
                    ),
                  )
                else if (customs.isEmpty)
                  _NoMatch(text: t.sni2NoMatch)
                else
                  for (final a in customs) card(a),
                SizedBox(height: 16 * s),
                // ---- Recommended / default ----
                SubSectionHeading(
                  icon: AppAssets.iconCategory,
                  title: t.sni2SecRecommended,
                ),
                const SubSectionGap.headingToCard(),
                if (presets.isEmpty)
                  _NoMatch(text: t.sni2NoMatch)
                else
                  for (final a in presets) card(a),
                SizedBox(height: 8 * s),
                SettingInfoText(t.sni2Criteria),
                SizedBox(height: 10 * s),
                SettingInfoText(t.appliesNextConnect),
              ],
            ),
          ),
        ];
      },
    );
  }
}

TextStyle _ts(double size, FontWeight w, Color c, {double? height}) => TextStyle(
      fontFamily: 'IRANYekanX',
      fontWeight: w,
      fontSize: size,
      color: c,
      height: height,
    );

double _scale(BuildContext context) =>
    MediaQuery.sizeOf(context).width / AethGeometry.refWidth;

/// «4 / 6 selected» with a six-segment indicator.
class _CounterCard extends StatelessWidget {
  const _CounterCard({
    required this.count,
    required this.max,
    required this.label,
    required this.note,
  });

  final int count;
  final int max;
  final String label;
  final String note;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    final full = count >= max;
    return SubSectionCard(
      child: Semantics(
        key: const ValueKey('sni-counter'),
        label: label,
        container: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: _ts(14, FontWeight.w700, AethColors.textPrimary),
                  ),
                ),
                if (full)
                  Icon(Icons.lock_outline_rounded,
                      size: 16 * s, color: AethColors.accentInk),
              ],
            ),
            SizedBox(height: 10 * s),
            Row(
              children: [
                for (var i = 0; i < max; i++) ...[
                  if (i > 0) SizedBox(width: 6 * s),
                  Expanded(
                    child: AnimatedContainer(
                      key: ValueKey('sni-seg-$i'),
                      duration: const Duration(milliseconds: 180),
                      height: 6 * s,
                      decoration: BoxDecoration(
                        color: i < count
                            ? AethColors.accent
                            : AethColors.hairline,
                        borderRadius: BorderRadius.circular(3 * s),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            SizedBox(height: 10 * s),
            Text(
              note,
              key: const ValueKey('sni-counter-note'),
              style: _ts(11, FontWeight.w400, AethColors.textSecondary, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// The primary action: scan the selection; while running, real progress
/// (finished probes / queued probes) and Cancel; afterwards a summary.
class _ScanCard extends StatelessWidget {
  const _ScanCard({
    required this.scan,
    required this.enabled,
    this.vpnActive = false,
    required this.onScan,
    required this.onCancel,
    this.scanAllEnabled = false,
    this.onScanAll,
    this.topEnabled = false,
    this.onSelectTop,
  });

  final bool scanAllEnabled;
  final VoidCallback? onScanAll;
  final bool topEnabled;
  final VoidCallback? onSelectTop;

  final SniScanController scan;
  final bool enabled;
  final bool vpnActive;
  final VoidCallback onScan;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = _scale(context);
    final p = scan.progress;
    final children = <Widget>[];
    if (scan.running) {
      children.addAll([
        Row(
          children: [
            Expanded(
              child: Text(
                scan.fullRunning
                    ? t.sni3ScanningAll(
                        (p.done + 1).clamp(1, p.total == 0 ? 1 : p.total),
                        p.total,
                      )
                    : t.sni2Scanning(
                        (p.done + 1).clamp(1, p.total == 0 ? 1 : p.total),
                        p.total,
                      ),
                key: const ValueKey('sni-scan-progress'),
                style: _ts(13, FontWeight.w700, AethColors.textPrimary),
              ),
            ),
            _PillButton(
              keyId: 'sni-scan-cancel',
              icon: Icons.close_rounded,
              label: t.sni2CancelScan,
              onTap: onCancel,
            ),
          ],
        ),
        SizedBox(height: 10 * s),
        ClipRRect(
          borderRadius: BorderRadius.circular(4 * s),
          child: LinearProgressIndicator(
            value: p.total == 0 ? null : p.done / p.total,
            minHeight: 6 * s,
            color: AethColors.accent,
            backgroundColor: AethColors.hairline,
            semanticsLabel: t.sni2Scanning(p.done, p.total),
          ),
        ),
        if (p.current != null) ...[
          SizedBox(height: 8 * s),
          Text(
            p.current!,
            key: const ValueKey('sni-scan-current'),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _ts(11, FontWeight.w500, AethColors.textSecondary),
          ),
        ],
      ]);
    } else {
      children.add(
        Semantics(
          button: true,
          enabled: enabled,
          child: Opacity(
            opacity: enabled ? 1 : 0.45,
            child: SettingActionButton(
              keyId: 'sni-scan-selected',
              label: t.sni2ScanSelected,
              onTap: enabled ? onScan : () {},
            ),
          ),
        ),
      );
      Widget action(String key, String label, bool on, VoidCallback? tap) =>
          Semantics(
            button: true,
            enabled: on,
            child: Opacity(
              opacity: on ? 1 : 0.45,
              child: SettingActionButton(
                keyId: key,
                label: label,
                onTap: on && tap != null ? tap : () {},
              ),
            ),
          );
      children.addAll([
        SizedBox(height: 8 * s),
        action('sni-scan-all', t.sni3ScanAll, scanAllEnabled, onScanAll),
        SizedBox(height: 8 * s),
        action('sni-select-top', t.sni3SelectTop(kMaxMasqueSnis), topEnabled,
            onSelectTop),
      ]);
      final full = scan.lastFullReport;
      if (full != null && scan.lastRunFull) {
        final line = switch (full.phase) {
          SniFullScanPhase.completed =>
            t.sni3Done(full.scanned, full.coreVerified),
          SniFullScanPhase.completedWithFailures =>
            t.sni3DoneFailures(full.scanned, full.coreVerified),
          SniFullScanPhase.cancelled =>
            t.sni3Cancelled(p.done, full.candidates.length),
          _ => t.sni3Failed,
        };
        children.addAll([
          SizedBox(height: 10 * s),
          Text(
            line,
            key: const ValueKey('sni-scan-summary'),
            style: _ts(12, FontWeight.w600, AethColors.textPrimary, height: 1.5),
          ),
          if (full.scanned > 0) ...[
            SizedBox(height: 4 * s),
            Text(
              t.sni3Breakdown(
                  full.coreVerified, full.tlsOnly, full.timedOut, full.failed),
              key: const ValueKey('sni-scan-breakdown'),
              style: _ts(11, FontWeight.w400, AethColors.textSecondary,
                  height: 1.5),
            ),
          ],
          if (full.errors.isNotEmpty) ...[
            SizedBox(height: 4 * s),
            Text(
              t.sni3Errors(full.errors.length),
              key: const ValueKey('sni-scan-errors'),
              style: _ts(11, FontWeight.w400, AethColors.textSecondary,
                  height: 1.5),
            ),
          ],
        ]);
      } else if (p.total > 0) {
        children.addAll([
          SizedBox(height: 10 * s),
          Text(
            p.cancelled
                ? t.sni2SummaryCancelled(p.done, p.total)
                : t.sni2Summary(p.passed, p.failed, p.timedOut),
            key: const ValueKey('sni-scan-summary'),
            style: _ts(12, FontWeight.w600, AethColors.textPrimary),
          ),
        ]);
      }
      if (!enabled && !scan.loading) {
        children.addAll([
          SizedBox(height: 8 * s),
          Text(
            vpnActive ? t.sni2VpnActive : t.sni2ScanDisabled,
            key: ValueKey(vpnActive ? 'sni-scan-vpn' : 'sni-scan-disabled'),
            style: _ts(
              11,
              FontWeight.w400,
              AethColors.textSecondary,
              height: 1.5,
            ),
          ),
        ]);
      }
      if (scan.loading) {
        children.addAll([
          SizedBox(height: 8 * s),
          Text(t.sni2Loading,
              key: const ValueKey('sni-loading'),
              style: _ts(11, FontWeight.w400, AethColors.textSecondary)),
        ]);
      }
    }
    children.addAll([
      const SubSectionDivider(),
      SettingInfoText(t.sni2ScanNote),
      SizedBox(height: 6 * s),
      SettingInfoText(t.sni3ScanAllNote),
    ]);
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.hint, required this.onChanged});

  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    return TextField(
      key: const ValueKey('sni-search'),
      onChanged: onChanged,
      style: _ts(12.5, FontWeight.w400, AethColors.textPrimary),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: _ts(12.5, FontWeight.w400, AethColors.textSecondary),
        prefixIcon: Icon(Icons.search_rounded,
            size: 18 * s, color: AethColors.textSecondary),
        filled: true,
        fillColor: AethColors.cardDark,
        contentPadding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 10 * s),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14 * s),
          borderSide: BorderSide(color: AethColors.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14 * s),
          borderSide: BorderSide(color: AethColors.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14 * s),
          borderSide: BorderSide(color: AethColors.accent),
        ),
      ),
    );
  }
}

class _NoMatch extends StatelessWidget {
  const _NoMatch({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => SubSectionCard(
        child: Text(text,
            style: _ts(12, FontWeight.w400, AethColors.textSecondary)),
      );
}

/// A compact outlined action (Add SNI, Cancel scan).
class _PillButton extends StatelessWidget {
  const _PillButton({
    required this.keyId,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String keyId;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        key: ValueKey(keyId),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: 36 * s),
          padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 8 * s),
          decoration: BoxDecoration(
            color: AethColors.accentContainer,
            borderRadius: BorderRadius.circular(12 * s),
            border: Border.all(color: AethColors.accentBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16 * s, color: AethColors.accentInk),
              SizedBox(width: 4 * s),
              Text(label, style: _ts(12, FontWeight.w700, AethColors.accentInk)),
            ],
          ),
        ),
      ),
    );
  }
}

/// One name: selection control (with its place in the core's order),
/// the domain, its type tag, the last result with its age, Test, and —
/// for custom names — Edit / Delete.
class _SniCard extends StatelessWidget {
  const _SniCard({
    required this.entry,
    required this.record,
    required this.loading,
    required this.now,
    required this.selected,
    required this.order,
    required this.capReached,
    required this.tag,
    required this.onToggle,
    required this.onTest,
    this.onEdit,
    this.onDelete,
  });

  final SniAvailable entry;
  final SniScanRecord record;
  final bool loading;
  final DateTime now;
  final bool selected;
  final int? order;
  final bool capReached;
  final String tag;
  final VoidCallback onToggle;
  final VoidCallback onTest;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  static String _ago(AppStrings t, Duration d) {
    if (d.inMinutes < 1) return t.sni2JustNow;
    if (d.inHours < 1) return t.sni2MinAgo(d.inMinutes);
    if (d.inDays < 1) return t.sni2HourAgo(d.inHours);
    return t.sni2DayAgo(d.inDays);
  }

  ({String text, Color color}) _status(AppStrings t) {
    final r = record;
    return switch (r.status) {
      SniScanStatus.notTested => (
        text: t.sni2StNotTested,
        color: AethColors.textSecondary,
      ),
      SniScanStatus.queued => (
        text: t.sni2StQueued,
        color: AethColors.textSecondary,
      ),
      SniScanStatus.testing => (
        text: t.sni2StTesting,
        color: AethColors.accentInk,
      ),
      SniScanStatus.valid => (
        text: t.sni2StValid(r.latencyMs ?? 0),
        color: AethColors.semanticSuccess,
      ),
      SniScanStatus.reachable => (
        text: t.sni2StReachable(r.latencyMs ?? 0),
        color: AethColors.semanticWarning,
      ),
      SniScanStatus.blocked => (
        text: t.sni2StBlocked,
        color: AethColors.semanticError,
      ),
      SniScanStatus.timeout => (
        text: t.sni2StTimeout,
        color: AethColors.semanticWarning,
      ),
      SniScanStatus.networkError => (
        text: t.sni2StNetwork,
        color: AethColors.semanticWarning,
      ),
      SniScanStatus.handshakeError => (
        text: t.sni2StHandshake,
        color: AethColors.semanticWarning,
      ),
      SniScanStatus.coreError => (
        text: t.sni2StCoreError,
        color: AethColors.semanticError,
      ),
      SniScanStatus.cancelled => (
        text: t.sni2StCancelled,
        color: AethColors.textSecondary,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = _scale(context);
    final host = entry.host;
    final st = _status(t);
    final stale = record.isFinal && record.isStale(now);
    final busy = record.status == SniScanStatus.testing ||
        record.status == SniScanStatus.queued;
    final dim = !selected && capReached;
    final meta = <String>[
      if (loading && record.status == SniScanStatus.notTested) t.sni2Loading else st.text,
      if (record.at != null && record.isFinal) _ago(t, now.difference(record.at!)),
    ].join(' • ');
    return Semantics(
      container: true,
      selected: selected,
      button: true,
      label: '$host, $tag, ${selected ? t.sni2SelectedSem : t.sni2NotSelectedSem}, $meta',
      child: AnimatedContainer(
        key: ValueKey('sni-card-$host'),
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          color: selected ? AethColors.accentContainer : AethColors.cardDark,
          borderRadius: BorderRadius.circular(16 * s),
          border: Border.all(
            color: selected ? AethColors.accentBorder : AethColors.hairline,
            width: selected ? 1.2 : 1,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('sni-select-$host'),
            borderRadius: BorderRadius.circular(16 * s),
            onTap: onToggle,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(12 * s, 10 * s, 6 * s, 10 * s),
              child: Row(
                children: [
                  _SelectDot(selected: selected, order: order, dim: dim),
                  SizedBox(width: 10 * s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                host,
                                textDirection: TextDirection.ltr,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                                style: _ts(13.5, FontWeight.w600,
                                    dim ? AethColors.textSecondary : AethColors.textPrimary),
                              ),
                            ),
                            SizedBox(width: 6 * s),
                            // 2.2 fix: a long localized tag (fa/ru) beside
                            // a long host overflowed narrow phones; the tag
                            // may now shrink (it ellipsizes) instead.
                            Flexible(child: _Tag(text: tag)),
                          ],
                        ),
                        SizedBox(height: 5 * s),
                        Row(
                          children: [
                            if (record.status == SniScanStatus.testing)
                              SizedBox(
                                width: 8 * s,
                                height: 8 * s,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.5,
                                  color: AethColors.accent,
                                ),
                              )
                            else
                              Container(
                                width: 7 * s,
                                height: 7 * s,
                                decoration: BoxDecoration(
                                  color: stale ? AethColors.textSecondary : st.color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            SizedBox(width: 6 * s),
                            Flexible(
                              child: Text(
                                meta,
                                key: ValueKey('sni-status-$host'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: _ts(11, FontWeight.w500,
                                    stale ? AethColors.textSecondary : st.color),
                              ),
                            ),
                            if (stale) ...[
                              SizedBox(width: 6 * s),
                              _Tag(text: t.sni2Stale, keyId: 'sni-stale-$host'),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: 6 * s),
                  _TestButton(
                    keyId: 'sni-test-$host',
                    label: t.sni2Test,
                    semanticLabel: '${record.isFinal ? t.sni2Retest : t.sni2Test} $host',
                    busy: busy,
                    onTap: onTest,
                  ),
                  if (onEdit != null || onDelete != null)
                    PopupMenuButton<int>(
                      key: ValueKey('sni-more-$host'),
                      tooltip: t.sni2Details,
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        minimumSize: Size(36 * s, 36 * s),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.padded,
                      ),
                      icon: Icon(Icons.more_vert_rounded,
                          size: 18 * s, color: AethColors.textSecondary),
                      color: AethColors.surfaceFloating,
                      onSelected: (v) => v == 0 ? onEdit?.call() : onDelete?.call(),
                      itemBuilder: (_) => [
                        PopupMenuItem<int>(
                          key: ValueKey('sni-edit-$host'),
                          value: 0,
                          child: Text(t.sni2Edit,
                              style: _ts(12.5, FontWeight.w500, AethColors.textPrimary)),
                        ),
                        PopupMenuItem<int>(
                          key: ValueKey('sni-delete-$host'),
                          value: 1,
                          child: Text(t.sni2Delete,
                              style: _ts(12.5, FontWeight.w600, AethColors.semanticError)),
                        ),
                      ],
                    )
                  else
                    SizedBox(width: 6 * s),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectDot extends StatelessWidget {
  const _SelectDot({required this.selected, required this.order, required this.dim});

  final bool selected;
  final int? order;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 24 * s,
      height: 24 * s,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? AethColors.accent : Colors.transparent,
        border: Border.all(
          color: selected
              ? AethColors.accent
              : AethColors.textSecondary.withValues(alpha: dim ? 0.35 : 0.7),
          width: 1.6,
        ),
      ),
      child: selected
          ? Text(
              '${order ?? ''}',
              style: _ts(11, FontWeight.w800, AethColors.onAccent),
            )
          : null,
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, this.keyId});
  final String text;
  final String? keyId;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    return Container(
      key: keyId == null ? null : ValueKey<String>(keyId!),
      padding: EdgeInsets.symmetric(horizontal: 6 * s, vertical: 2 * s),
      decoration: BoxDecoration(
        color: AethColors.sheetDescCard,
        borderRadius: BorderRadius.circular(6 * s),
      ),
      child: Text(text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: _ts(9.5, FontWeight.w600, AethColors.textSecondary)),
    );
  }
}

class _TestButton extends StatelessWidget {
  const _TestButton({
    required this.keyId,
    required this.label,
    required this.semanticLabel,
    required this.busy,
    required this.onTap,
  });

  final String keyId;
  final String label;
  final String semanticLabel;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = _scale(context);
    return Semantics(
      button: true,
      enabled: !busy,
      label: semanticLabel,
      excludeSemantics: true,
      child: GestureDetector(
        key: ValueKey(keyId),
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 120),
          opacity: busy ? 0.45 : 1,
          child: Container(
            constraints: BoxConstraints(minHeight: 32 * s, minWidth: 40 * s),
            padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 6 * s),
            decoration: BoxDecoration(
              color: AethColors.sheetDescCard,
              borderRadius: BorderRadius.circular(10 * s),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.refresh_rounded, size: 14 * s, color: AethColors.textPrimary),
                SizedBox(width: 3 * s),
                Text(label, style: _ts(11, FontWeight.w600, AethColors.textPrimary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The add / edit sheet: one field, live reason on submit, Add / Cancel.
/// Returns the canonical name, or null when cancelled.
Future<String?> _showNameSheet(
  BuildContext context, {
  required String title,
  required String desc,
  required String confirm,
  required String initial,
  required SniInputResult Function(String raw) validate,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AethColors.surfaceFloating,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _NameSheet(
      title: title,
      desc: desc,
      confirm: confirm,
      initial: initial,
      validate: validate,
      direction: appContentDirection(context),
    ),
  );
}

class _NameSheet extends StatefulWidget {
  const _NameSheet({
    required this.title,
    required this.desc,
    required this.confirm,
    required this.initial,
    required this.validate,
    required this.direction,
  });

  final String title;
  final String desc;
  final String confirm;
  final String initial;
  final SniInputResult Function(String raw) validate;
  final TextDirection direction;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final TextEditingController _c = TextEditingController(text: widget.initial);
  SniInputError? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final r = widget.validate(_c.text);
    if (!r.ok) {
      setState(() => _error = r.error);
      return;
    }
    Navigator.of(context).pop(r.host);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = _scale(context);
    return Directionality(
      textDirection: widget.direction,
      child: Padding(
        padding: EdgeInsets.only(
          left: 20 * s,
          right: 20 * s,
          top: 16 * s,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 20 * s,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36 * s,
                height: 4 * s,
                decoration: BoxDecoration(
                  color: AethColors.hairline,
                  borderRadius: BorderRadius.circular(2 * s),
                ),
              ),
            ),
            SizedBox(height: 14 * s),
            Text(widget.title, style: _ts(16, FontWeight.w700, AethColors.textPrimary)),
            SizedBox(height: 6 * s),
            Text(widget.desc,
                style: _ts(12, FontWeight.w400, AethColors.textSecondary, height: 1.5)),
            SizedBox(height: 14 * s),
            TextField(
              key: const ValueKey('sni-add-field'),
              controller: _c,
              autofocus: true,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
              style: _ts(13, FontWeight.w500, AethColors.textPrimary),
              decoration: InputDecoration(
                hintText: t.sni2AddHint,
                hintTextDirection: TextDirection.ltr,
                hintStyle: _ts(13, FontWeight.w400, AethColors.textSecondary),
                filled: true,
                fillColor: AethColors.sheetDescCard,
                contentPadding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 12 * s),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12 * s),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12 * s),
                  borderSide: BorderSide(
                    color: _error == null ? AethColors.accent : AethColors.semanticError,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12 * s),
                  borderSide: _error == null
                      ? BorderSide.none
                      : BorderSide(color: AethColors.semanticError),
                ),
              ),
            ),
            if (_error != null) ...[
              SizedBox(height: 8 * s),
              Text(
                sniInputErrorText(t, _error!),
                key: const ValueKey('sni-add-error'),
                style: _ts(11.5, FontWeight.w500, AethColors.semanticError, height: 1.4),
              ),
            ],
            SizedBox(height: 16 * s),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    key: const ValueKey('sni-add-cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(t.sni2Cancel,
                        style: _ts(13, FontWeight.w600, AethColors.textSecondary)),
                  ),
                ),
                SizedBox(width: 10 * s),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('sni-add-confirm'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AethColors.accent,
                      foregroundColor: AethColors.onAccent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12 * s),
                      ),
                    ),
                    onPressed: _submit,
                    child: Text(widget.confirm,
                        style: _ts(13, FontWeight.w700, AethColors.onAccent)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The reason a typed name was refused, in the user's language.
String sniInputErrorText(AppStrings t, SniInputError e) => switch (e) {
      SniInputError.empty => t.sni2ErrEmpty,
      SniInputError.scheme => t.sni2ErrScheme,
      SniInputError.path => t.sni2ErrPath,
      SniInputError.query => t.sni2ErrQuery,
      SniInputError.port => t.sni2ErrPort,
      SniInputError.wildcard => t.sni2ErrWildcard,
      SniInputError.ipLiteral => t.sni2ErrIp,
      SniInputError.whitespace => t.sni2ErrWhitespace,
      SniInputError.tooLong => t.sni2ErrTooLong,
      SniInputError.emptyLabel => t.sni2ErrEmptyLabel,
      SniInputError.labelTooLong => t.sni2ErrLabelTooLong,
      SniInputError.badCharacter => t.sni2ErrBadChar,
      SniInputError.hyphenEdge => t.sni2ErrHyphenEdge,
      SniInputError.noDot => t.sni2ErrNoDot,
      SniInputError.numericTld => t.sni2ErrNumericTld,
      SniInputError.badIdn => t.sni2ErrBadIdn,
      SniInputError.duplicate => t.sni2ErrDuplicate,
    };
