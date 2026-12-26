/// «Telegram Proxy» — the Windows settings sub-page of the local Telegram
/// Desktop proxy (notes/tgproxy-contract.md). It is an auxiliary local
/// service, not a VPN protocol: it has its own category row (never the
/// protocol grid) and runs whether the VPN is connected or not.
///
/// What the page shows comes ONLY from the runner (tgProxyStatus and the
/// onTgProxyState event): the state chip keeps «the proxy runs», «Telegram
/// is connected», «Telegram's servers fail» and «stopped by a data limit»
/// apart. The secret is hidden by default and fetched only when the user
/// asks to show / copy it or a link that carries it; it is dropped again on
/// hide and when the page closes. The «Data limit» section reuses the Smart
/// Data Manager's own limit dialog and flow for the proxy's app id.
///
/// Windows only: the settings row and search entries are gated by
/// [TelegramProxyClient.supported]; elsewhere nothing here is reachable.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../connection/connection_store.dart';
import '../../connection/telegram_proxy_client.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart' show appContentDirection;
import '../../core/visible_periodic.dart';
import '../../datamanager/sdm_win_client.dart';
import '../../l10n/app_strings.dart';
import '../datamanager/win_quota_view.dart' show showWinLimitEditor, WinQuotaView;
import 'settings_controls.dart';
import 'subpage_frame.dart';

String _bytes(num b) {
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v >= 100 || i == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)} ${u[i]}';
}

String _clock(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

/// The chip's words, colour and glyph (pure; tested).
({String label, Color color, IconData icon}) tgProxyChipLook(AppStrings t, TgProxyChip c) => switch (c) {
      TgProxyChip.off => (label: t.tgpChipOff, color: AethColors.textSecondary, icon: Icons.power_settings_new),
      TgProxyChip.starting => (label: t.tgpChipStarting, color: AethColors.semanticWarning, icon: Icons.hourglass_top),
      TgProxyChip.proxyRunning => (label: t.tgpChipRunning, color: AethColors.accent, icon: Icons.radio_button_checked),
      TgProxyChip.telegramConnected => (label: t.tgpChipConnected, color: AethColors.semanticSuccess, icon: Icons.check_circle),
      TgProxyChip.upstreamFailing => (label: t.tgpChipUpstream, color: AethColors.semanticWarning, icon: Icons.cloud_off),
      TgProxyChip.blockedByLimit => (label: t.tgpChipBlocked, color: AethColors.semanticError, icon: Icons.block),
      TgProxyChip.portConflict => (label: t.tgpChipPortConflict, color: AethColors.semanticError, icon: Icons.error_outline),
      TgProxyChip.crashed => (label: t.tgpChipCrashed, color: AethColors.semanticError, icon: Icons.error_outline),
      TgProxyChip.missingBinary => (label: t.tgpChipMissing, color: AethColors.semanticError, icon: Icons.error_outline),
      TgProxyChip.unknown => (label: t.tgpChipUnknown, color: AethColors.textSecondary, icon: Icons.help_outline),
    };

class TelegramProxySettingsPage extends StatefulWidget {
  const TelegramProxySettingsPage({
    super.key,
    required this.store,
    this.client,
    this.sdm,
    this.pollEvery = const Duration(seconds: 3),
  });

  final ConnectionStore store;

  /// Test seams (default: the app's own clients).
  final TelegramProxyClient? client;
  final SdmWinClient? sdm;

  /// Live refresh while the page is visible; null = events only.
  final Duration? pollEvery;

  @override
  State<TelegramProxySettingsPage> createState() => _TelegramProxySettingsPageState();
}

class _TelegramProxySettingsPageState extends State<TelegramProxySettingsPage> {
  TelegramProxyClient get _c => widget.client ?? TelegramProxyClient.instance;
  SdmWinClient get _sdm => widget.sdm ?? SdmWinClient.instance;

  TgProxyStatus? _st;
  String? _loadError;
  bool _busy = false;
  bool _inFlight = false;
  StreamSubscription<TgProxyStatus>? _sub;
  VisiblePeriodic? _poll;

  // the secret: only after an explicit «Show», dropped on hide / close
  String? _secret;

  // port: the user's pick (null = follow what the runner reports)
  bool? _portAutoPick;
  String _portText = '';
  bool _portInvalid = false;

  List<String>? _log;

  // Smart Data Manager (the proxy's usage and limits)
  SdmQuotaState? _q;
  Map<String, dynamic>? _ovEntry;
  bool _ovMeasured = false;
  String? _appId;

  @override
  void initState() {
    super.initState();
    if (!_c.supported) return;
    _sub = _c.states.listen((s) {
      if (mounted) setState(() => _accept(s));
    });
    unawaited(_refresh());
    final every = widget.pollEvery;
    if (every != null) _poll = VisiblePeriodic(every, () => unawaited(_refresh()));
  }

  @override
  void dispose() {
    _secret = null;
    _sub?.cancel();
    _poll?.dispose();
    super.dispose();
  }

  void _accept(TgProxyStatus s) {
    _st = s;
    _loadError = null;
    if (s.appId.isNotEmpty) _appId ??= s.appId;
  }

  Future<void> _refresh() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final s = await _c.status();
      if (!mounted) return;
      setState(() => _accept(s));
    } on TgProxyError catch (e) {
      if (mounted) setState(() => _loadError = e.code);
    } finally {
      _inFlight = false;
    }
    await _refreshSdm();
  }

  // the proxy's SDM usage / rules; a failure there never hides the proxy
  Future<void> _refreshSdm() async {
    if (!_sdm.supported) return;
    try {
      if (_appId == null) {
        try {
          _appId = await _c.sdmAppId();
        } on TgProxyError catch (e) {
          debugPrint('TgProxy: no SDM app id: $e');
        }
      }
      final q = await _sdm.state();
      final ov = await _sdm.overview('day');
      final o = (ov['overview'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
      Map<String, dynamic>? entry;
      for (final a in (o['apps'] as List? ?? const [])) {
        if (a is! Map) continue;
        final m = a.cast<String, dynamic>();
        if (WinQuotaView.isTgProxyEntry(m) && _appId == null) _appId = m['app'] as String?;
        if (m['app'] == _appId) entry = m;
      }
      if (!mounted) return;
      setState(() {
        _q = q;
        _ovEntry = entry;
        _ovMeasured = ((o['total'] as Map?)?['quality'] ?? 'none') != 'none';
      });
    } catch (e) {
      debugPrint('TgProxy: SDM read failed: $e');
    }
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  String _errText(TgProxyError e) {
    final t = AppStrings.of(context);
    return e.code == 'no-handler' || e.code == 'unsupported' ? t.tgpUnavailable : '${t.tgpError} (${e.code})';
  }

  /// A change: the page shows only the runner's answer (the new status).
  Future<void> _act(Future<TgProxyStatus> Function() op) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final s = await op();
      if (mounted) setState(() => _accept(s));
    } on TgProxyError catch (e) {
      if (mounted) _say(_errText(e));
      unawaited(_refresh());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _fetchSecret() async {
    try {
      return await _c.secret();
    } on TgProxyError catch (e) {
      if (mounted) _say(_errText(e));
      return null;
    }
  }

  Future<void> _toggleSecret() async {
    if (_secret != null) {
      setState(() => _secret = null);
      return;
    }
    final s = await _fetchSecret();
    if (s != null && mounted) setState(() => _secret = s);
  }

  Future<void> _copySecret() async {
    final t = AppStrings.of(context);
    final s = _secret ?? await _fetchSecret();
    if (s == null || !mounted) return;
    await Clipboard.setData(ClipboardData(text: s));
    if (mounted) _say(t.tgpSecretCopied);
  }

  Future<void> _copyLink() async {
    final t = AppStrings.of(context);
    final port = _st?.port ?? 0;
    if (port <= 0) {
      _say(t.tgpError);
      return;
    }
    final s = _secret ?? await _fetchSecret();
    if (s == null || !mounted) return;
    final String link;
    try {
      link = TgProxyLinks.tg(port, s);
    } on ArgumentError {
      _say(t.tgpError);
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) _say(t.tgpLinkCopied);
  }

  Future<void> _openTelegram() async {
    final t = AppStrings.of(context);
    try {
      await _c.openTelegram();
    } on TgProxyError catch (e) {
      if (mounted) _say(e.code == 'no-handler' ? t.tgpUnavailable : t.tgpOpenFailed);
    }
  }

  Future<void> _regenerate() async {
    final t = AppStrings.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t.tgpRegenerateTitle),
        content: Text(t.tgpRegenerateBody),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t.tgpCancel)),
          FilledButton(
            key: const ValueKey('tgp-regenerate-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(t.tgpRegenerateConfirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _secret = null);
    await _act(() => _c.config(regenerateSecret: true));
  }

  bool _portAutoNow() => _portAutoPick ?? _st?.portAuto ?? true;

  Future<void> _pickPortMode(bool auto) async {
    setState(() {
      _portAutoPick = auto;
      _portInvalid = false;
      if (!auto && _portText.isEmpty && (_st?.port ?? 0) > 0) _portText = '${_st!.port}';
    });
    // «Automatic» applies at once; «Fixed» waits for a port and «Apply»
    if (auto && _st?.portAuto != true) await _act(() => _c.config(port: 0));
  }

  Future<void> _applyPort() async {
    final p = TgProxyPortInput.parse(_portText);
    if (p == null) {
      setState(() => _portInvalid = true);
      return;
    }
    setState(() => _portInvalid = false);
    await _act(() => _c.config(port: p));
  }

  Future<void> _readLog() async {
    try {
      final l = await _c.readLog(maxLines: 200);
      if (mounted) setState(() => _log = l);
    } on TgProxyError catch (e) {
      if (mounted) _say(_errText(e));
    }
  }

  Future<void> _editLimit(Map<String, dynamic>? rule) async {
    final app = _appId;
    if (app == null) return;
    final st = await showWinLimitEditor(
      context,
      client: _sdm,
      app: app,
      appLabel: AppStrings.of(context).tgpTitle,
      rule: rule,
    );
    if (st != null && mounted) setState(() => _q = st);
    unawaited(_refreshSdm());
  }

  Future<void> _grant(String ruleId, String kind) async {
    try {
      final st = await _sdm.grant(ruleId, kind);
      if (mounted) setState(() => _q = st);
    } on SdmChannelError catch (e) {
      if (mounted) _say('${AppStrings.of(context).tgpError} (${e.code})');
    }
    unawaited(_refresh());
  }

  // ---- build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return SubPageFrame(
      store: widget.store,
      title: t.tgpTitle,
      icon: AppAssets.iconSend3,
      subtitle: t.tgpSubtitle,
      children: () => _sections(context, t),
    );
  }

  List<Widget> _sections(BuildContext context, AppStrings t) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final st = _st;
    if (!_c.supported || (st == null && (_loadError == 'no-handler' || _loadError == 'unsupported'))) {
      return [SubSectionCard(key: const ValueKey('tgp-unavailable'), child: SettingInfoText(t.tgpUnavailable))];
    }
    if (st == null) {
      if (_loadError == null) return const [SizedBox.shrink()];
      return [
        SubSectionCard(
          key: const ValueKey('tgp-load-error'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingInfoText('${t.tgpError} ($_loadError)'),
              const SizedBox(height: 10),
              SettingActionButton(keyId: 'tgp-retry', label: t.tgpRetry, onTap: () => unawaited(_refresh())),
            ],
          ),
        ),
      ];
    }
    Widget gap() => SizedBox(height: 24 * s);
    return [
      // ---- enable ----
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingToggleRow(
              keyId: 'tgp-enable',
              icon: AppAssets.iconSend3,
              title: t.tgpEnable,
              description: t.tgpEnableDesc,
              value: st.enabled,
              onChanged: (v) => unawaited(_act(() => _c.setEnabled(v))),
            ),
            const SubSectionDivider(),
            SettingInfoText(t.tgpIntro),
          ],
        ),
      ),
      gap(),
      ..._statusSection(t, st, s),
      gap(),
      ..._connectSection(t, st),
      gap(),
      ..._portSection(t, st),
      gap(),
      ..._limitSection(t),
      gap(),
      ..._diagSection(t, st),
      gap(),
      ..._logSection(t),
      SizedBox(height: 16 * s),
    ];
  }

  Widget _chip(AppStrings t, TgProxyChip c) {
    final look = tgProxyChipLook(t, c);
    return Directionality(
      textDirection: appContentDirection(context),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Container(
          key: const ValueKey('tgp-chip'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: look.color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: look.color.withValues(alpha: 0.45)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(look.icon, size: 16, color: look.color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(look.label,
                  style: TextStyle(
                      fontFamily: 'IRANYekanX', color: look.color, fontSize: 12.5, fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      ),
    );
  }

  List<Widget> _statusSection(AppStrings t, TgProxyStatus st, double s) {
    final chip = st.chip;
    final desc = switch (chip) {
      TgProxyChip.proxyRunning => t.tgpRunningDesc,
      TgProxyChip.upstreamFailing => t.tgpUpstreamDesc,
      TgProxyChip.blockedByLimit => t.tgpBlockedDesc,
      TgProxyChip.portConflict => t.tgpPortConflictDesc,
      TgProxyChip.missingBinary => t.tgpMissingDesc,
      _ => null,
    };
    return [
      SubSectionHeading(icon: AppAssets.iconActivity4, title: t.tgpSecStatus),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _chip(t, chip),
            if (desc != null) ...[
              const SizedBox(height: 8),
              SettingInfoText(desc),
            ],
            if (st.address.isNotEmpty) ...[
              const SubSectionDivider(),
              SettingLabel(t.tgpAddress),
              const SizedBox(height: 4),
              Directionality(
                textDirection: TextDirection.ltr,
                child: SelectableText(st.address,
                    key: const ValueKey('tgp-address'),
                    style: TextStyle(color: AethColors.textPrimary, fontFamily: 'monospace', fontSize: 14)),
              ),
            ],
            if (st.lastError.isNotEmpty) ...[
              const SubSectionDivider(),
              SettingInfoText('${t.tgpLastError}: ${st.lastError}'),
            ],
            if (st.enabled && chip != TgProxyChip.blockedByLimit) ...[
              const SubSectionDivider(),
              SettingActionButton(
                keyId: 'tgp-restart',
                label: t.tgpRestart,
                busy: _busy,
                onTap: () => unawaited(_act(_c.restart)),
              ),
            ],
          ],
        ),
      ),
    ];
  }

  List<Widget> _connectSection(AppStrings t, TgProxyStatus st) {
    final port = st.port;
    final secret = _secret;
    return [
      SubSectionHeading(icon: AppAssets.iconSend3, title: t.tgpSecConnect),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingNavRow(
              keyId: 'tgp-open-telegram',
              icon: AppAssets.iconSend3,
              title: t.tgpOpenTelegram,
              description: t.tgpOpenTelegramDesc,
              onTap: () => unawaited(_openTelegram()),
            ),
            SettingNavRow(
              keyId: 'tgp-copy-link',
              icon: AppAssets.iconWebsite,
              title: t.tgpCopyLink,
              description: t.tgpCopyLinkDesc,
              chevron: false,
              onTap: () => unawaited(_copyLink()),
            ),
            if (port > 0)
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  secret == null ? TgProxyLinks.masked(port) : TgProxyLinks.tg(port, secret),
                  key: const ValueKey('tgp-link-text'),
                  style: TextStyle(color: AethColors.textSecondary, fontFamily: 'monospace', fontSize: 11),
                ),
              ),
            const SubSectionDivider(),
            SettingLabel(t.tgpSecret),
            const SizedBox(height: 6),
            Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(
                secret ?? '••••••••••••••••••••••••••••••••',
                key: const ValueKey('tgp-secret-text'),
                style: TextStyle(color: AethColors.textPrimary, fontFamily: 'monospace', fontSize: 13),
              ),
            ),
            if (secret == null) ...[
              const SizedBox(height: 4),
              SettingInfoText(t.tgpSecretHidden),
            ],
            const SizedBox(height: 8),
            Directionality(
              textDirection: appContentDirection(context),
              child: Wrap(spacing: 8, children: [
                TextButton(
                  key: const ValueKey('tgp-secret-toggle'),
                  onPressed: () => unawaited(_toggleSecret()),
                  child: Text(secret == null ? t.tgpShowSecret : t.tgpHideSecret),
                ),
                TextButton(
                  key: const ValueKey('tgp-secret-copy'),
                  onPressed: () => unawaited(_copySecret()),
                  child: Text(t.tgpCopySecret),
                ),
              ]),
            ),
            const SubSectionDivider(),
            SettingNavRow(
              keyId: 'tgp-regenerate',
              icon: AppAssets.iconRedo,
              title: t.tgpRegenerate,
              description: t.tgpRegenerateDesc,
              chevron: false,
              onTap: () => unawaited(_regenerate()),
            ),
            const SubSectionDivider(),
            SettingLabel(t.tgpManualTitle),
            const SizedBox(height: 6),
            SettingInfoText(t.tgpManualSteps(port > 0 ? '$port' : '—')),
          ],
        ),
      ),
    ];
  }

  List<Widget> _portSection(AppStrings t, TgProxyStatus st) {
    final auto = _portAutoNow();
    return [
      SubSectionHeading(icon: AppAssets.iconSetting, title: t.tgpSecPort),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingPills<bool>(
              keyId: 'tgp-port-mode',
              options: [(true, t.tgpPortAuto), (false, t.tgpPortFixed)],
              selected: auto,
              onSelect: (v) => unawaited(_pickPortMode(v)),
            ),
            const SubSectionDivider(),
            if (auto)
              SettingInfoText(t.tgpPortAutoDesc)
            else ...[
              SettingField(
                keyId: 'tgp-port',
                label: t.tgpPortLabel,
                hint: '1443',
                initial: _portText,
                onChanged: (v) => setState(() {
                  _portText = v;
                  _portInvalid = false;
                }),
              ),
              if (_portInvalid) ...[
                const SizedBox(height: 6),
                Text(t.tgpPortInvalid,
                    key: const ValueKey('tgp-port-invalid'),
                    style: TextStyle(color: AethColors.semanticError, fontSize: 12)),
              ],
              const SizedBox(height: 10),
              SettingActionButton(
                keyId: 'tgp-port-apply',
                label: t.tgpPortApply,
                busy: _busy,
                onTap: () => unawaited(_applyPort()),
              ),
            ],
            if (st.state == TgProxyState.portConflict) ...[
              const SubSectionDivider(),
              SettingInfoText(t.tgpPortConflictDesc),
            ],
          ],
        ),
      ),
    ];
  }

  List<Widget> _limitSection(AppStrings t) {
    final q = _q;
    final app = _appId;
    final ready = _sdm.supported && q != null && q.ready && app != null;
    final rules = ready ? [for (final r in q.rules) if (r['app'] == app) r] : const <Map<String, dynamic>>[];
    final u = (_ovEntry?['usage'] as Map?)?.cast<String, dynamic>();
    final has = u != null && u['quality'] != 'none';
    final used = has
        ? '${u['quality'] == 'at-least' ? '≥ ' : ''}${_bytes((u['total'] as num?) ?? 0)}'
        : (_ovMeasured ? _bytes(0) : '—');
    final blocked = ready && (q.planFor(app)?['block'] == true || (_st?.quotaBlocked ?? false));
    return [
      SubSectionHeading(icon: AppAssets.iconShield1, title: t.tgpSecLimit, subtitle: t.tgpLimitDesc),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        key: const ValueKey('tgp-limit'),
        child: !ready
            ? SettingInfoText(t.tgpLimitUnavailable)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingInfoText('${t.tgpUsedToday}: $used'),
                  if (has)
                    SettingInfoText(
                        '↑ ${t.tgpSent} ${_bytes((u['up'] as num?) ?? 0)} · ↓ ${t.tgpReceived} ${_bytes((u['down'] as num?) ?? 0)}'),
                  const SubSectionDivider(),
                  if (rules.isEmpty) SettingInfoText(t.tgpNoLimit),
                  for (final r in rules) ..._ruleLines(t, r, blocked),
                  const SizedBox(height: 10),
                  SettingActionButton(
                    keyId: 'tgp-limit-edit',
                    label: rules.isEmpty ? t.tgpSetLimit : t.tgpEditLimit,
                    onTap: () => unawaited(_editLimit(rules.isEmpty ? null : rules.first)),
                  ),
                ],
              ),
      ),
    ];
  }

  List<Widget> _ruleLines(AppStrings t, Map<String, dynamic> r, bool blocked) {
    final status = (r['status'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final usedB = (status['used'] as num?)?.toDouble() ?? 0;
    final lim = (status['effLimit'] as num?)?.toDouble() ?? (r['limit'] as num?)?.toDouble() ?? 0;
    final measured = (status['quality'] ?? 'none') != 'none';
    final frac = !measured || lim <= 0 ? 0.0 : (usedB / lim).clamp(0.0, 1.0);
    final color = blocked
        ? AethColors.semanticError
        : (frac >= 0.8 ? AethColors.semanticWarning : AethColors.accent);
    int? crossed;
    if (measured && lim > 0) {
      for (final x in (r['thresholds'] as List? ?? const [80, 100])) {
        if (x is num && usedB * 100 / lim >= x && (crossed == null || x > crossed)) crossed = x.toInt();
      }
    }
    final id = r['id'] as String? ?? '';
    return [
      ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: LinearProgressIndicator(
          key: ValueKey('tgp-limit-progress-$id'),
          value: frac,
          minHeight: 8,
          backgroundColor: AethColors.textSecondary.withValues(alpha: 0.12),
          color: color,
        ),
      ),
      const SizedBox(height: 6),
      SettingInfoText('${measured ? _bytes(usedB) : '—'} ${t.tgpOf} ${_bytes(lim)} · ${r['period']} · ${r['action']}'),
      if (crossed != null && !blocked) SettingInfoText(t.tgpThreshold(crossed)),
      if (blocked) ...[
        const SizedBox(height: 6),
        Text(t.tgpBlockedDesc,
            key: const ValueKey('tgp-limit-blocked'), style: TextStyle(color: AethColors.semanticError, fontSize: 12)),
        Directionality(
          textDirection: appContentDirection(context),
          child: Wrap(spacing: 4, children: [
            TextButton(onPressed: () => unawaited(_grant(id, 'release-1h')), child: const Text('+1 h')),
            TextButton(onPressed: () => unawaited(_grant(id, 'release-day')), child: const Text('+24 h')),
          ]),
        ),
      ],
    ];
  }

  List<Widget> _diagSection(AppStrings t, TgProxyStatus st) {
    String up() => switch (st.upstream) {
          'ok' => t.tgpUpstreamOk,
          'failing' => t.tgpUpstreamFailing,
          _ => '—',
        };
    String cl() => switch (st.client) {
          'connected' => t.tgpClientConnected,
          'idle' => t.tgpClientIdle,
          _ => '—',
        };
    final lines = <String>[
      '↑ ${t.tgpSent}: ${_bytes(st.statsUp)}   ↓ ${t.tgpReceived}: ${_bytes(st.statsDown)}',
      '${t.tgpUpstream}: ${up()}',
      '${t.tgpClientLine}: ${cl()}',
      '${t.tgpRestarts}: ${st.restarts}',
      if (st.version.isNotEmpty) '${t.tgpVersion}: ${st.version}${st.pid > 0 ? ' · PID ${st.pid}' : ''}',
      if (st.lastLine.isNotEmpty) '${t.tgpLastLine}: ${st.lastLine}',
      if (st.retryAt > 0) '${t.tgpRetryAt}: ${_clock(st.retryAt)}',
      if (st.crashLoop) t.tgpCrashLoop,
    ];
    return [
      SubSectionHeading(icon: AppAssets.iconGraphUp, title: t.tgpSecDiag, subtitle: t.tgpDiagNote),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          key: const ValueKey('tgp-diag'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final l in lines)
              Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: SettingInfoText(l)),
          ],
        ),
      ),
    ];
  }

  List<Widget> _logSection(AppStrings t) {
    final log = _log;
    return [
      SubSectionHeading(icon: AppAssets.iconInformationCircle, title: t.tgpSecLog),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingActionButton(
              keyId: 'tgp-log',
              label: log == null ? t.tgpShowLog : t.tgpRefreshLog,
              onTap: () => unawaited(_readLog()),
            ),
            if (log != null) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('tgp-log-box'),
                constraints: const BoxConstraints(maxHeight: 260),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AethColors.textSecondary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SingleChildScrollView(
                  reverse: true,
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: SelectableText(
                      log.isEmpty ? t.tgpLogEmpty : log.join('\n'),
                      style: TextStyle(color: AethColors.textSecondary, fontFamily: 'monospace', fontSize: 11),
                    ),
                  ),
                ),
              ),
              if (log.isNotEmpty)
                SettingNavRow(
                  keyId: 'tgp-copy-log',
                  icon: AppAssets.iconDownload,
                  title: t.tgpCopyLog,
                  chevron: false,
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: log.join('\n')));
                  },
                ),
            ],
          ],
        ),
      ),
    ];
  }
}
