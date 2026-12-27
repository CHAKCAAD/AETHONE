/// «Telegram Proxy» — the Windows settings sub-page of the local Telegram
/// Desktop proxy (notes/tgproxy-contract.md). It is an auxiliary local
/// service, not a VPN protocol: it has its own category row (never the
/// protocol grid) and runs whether the VPN is connected or not.
///
/// The page reads top-down as the user's own questions:
///
///  1. **Is it working?** — the hero: ONE state (off · starting · waiting
///     for Telegram · connected · servers unreachable · paused by the data
///     limit · port busy · crashed · files missing) said with a tone, a
///     glyph and a plain sentence, the single master switch, and ONE
///     primary action that fixes or advances that state (Turn on · Open in
///     Telegram · Restart · Change port · Raise limit · View log).
///  2. **How do I connect Telegram?** — «Open in Telegram», copy the link,
///     and the 1-2-3 manual steps with copyable values (server, port, the
///     dd-secret masked until «Show»).
///  3. **Port** — 1443 by default; «Change» opens a checked dialog
///     (1024–65535, a busy-port hint, «Reset to 1443»).
///  4. **Startup** — the SAME «start with Windows» switch as General
///     settings (one shared [AutoStartController], no second flag).
///  5. **Data usage** — today's use, the limit and the paused state, with
///     the Data Manager one tap away.
///  6. **Advanced** (folded) — automatic recovery and its retry countdown,
///     restart, a new secret (confirmed), diagnostics and the log viewer.
///
/// Everything shown comes ONLY from the runner (tgProxyStatus and the
/// onTgProxyState event). The secret is fetched only when the user shows /
/// copies it or a link that carries it, and dropped on hide and on close.
///
/// The design vocabulary is the settings system's (SubSectionHeading /
/// SubSectionCard / SettingToggleRow / AethSwitch / the IRANYekanX type
/// scale × the page scale `s`) with ui-s3.10's patterns: the dot state
/// chip, tone discs, a 14 % tone tint, MergeSemantics rows, visible
/// keyboard focus, reduced motion = no animation.
///
/// Windows only: the settings row and search entries are gated by
/// [TelegramProxyClient.supported]; elsewhere nothing here is reachable.
library;

import 'dart:async';
import 'dart:io' show InternetAddress, ServerSocket;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../connection/auto_start_controller.dart';
import '../../connection/connection_store.dart';
import '../../connection/telegram_proxy_client.dart';
import '../../connection/telegram_proxy_health.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../core/visible_periodic.dart';
import '../../datamanager/sdm_win_client.dart';
import '../../l10n/app_strings.dart';
import '../analytics/traffic_analytics_page.dart' show TrafficAnalyticsPage;
import '../datamanager/win_quota_view.dart' show showWinLimitEditor, WinQuotaView;
import 'settings_controls.dart';
import 'subpage_frame.dart';
import 'telegram_proxy_look.dart';

export 'telegram_proxy_look.dart' show tgProxyChipLook, TgProxyStateChip;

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

/// A left-to-right figure inside right-to-left text («512 MB» stays
/// «512 MB» in a Persian line): the Unicode LTR isolate.
String _ltr(String v) => '\u2066$v\u2069';

/// «m:ss» (or «h:mm:ss») of a countdown; never negative.
String tgpCountdown(Duration d) {
  if (d.isNegative) d = Duration.zero;
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final sec = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

/// The one primary action the hero offers for a state (pure; tested).
/// The transient states (starting / checking / reconnecting) offer none:
/// they resolve on their own within seconds.
enum TgpHeroAction { turnOn, openTelegram, restart, changePort, raiseLimit, viewLog, refresh }

TgpHeroAction? tgpHeroActionFor(TgProxyChip chip) => switch (chip) {
      TgProxyChip.off => TgpHeroAction.turnOn,
      TgProxyChip.starting => null,
      TgProxyChip.checking => null,
      TgProxyChip.reconnecting => null,
      TgProxyChip.proxyRunning => TgpHeroAction.openTelegram,
      TgProxyChip.quiet => null,
      TgProxyChip.telegramConnected => null,
      TgProxyChip.degraded => TgpHeroAction.restart,
      TgProxyChip.upstreamFailing => TgpHeroAction.restart,
      TgProxyChip.blockedByLimit => TgpHeroAction.raiseLimit,
      TgProxyChip.portConflict => TgpHeroAction.changePort,
      TgProxyChip.crashed => TgpHeroAction.restart,
      TgProxyChip.missingBinary => TgpHeroAction.viewLog,
      TgProxyChip.unknown => TgpHeroAction.refresh,
    };

/// Whether a log line reads as a problem (the «Errors» filter).
bool tgpIsErrorLine(String l) => RegExp(r'error|fail|exception|traceback|fatal|critical', caseSensitive: false).hasMatch(l);

/// Asks the OS whether a loopback port is free (true = something holds it).
Future<bool> tgpDefaultPortBusy(int port) async {
  try {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await s.close();
    return false;
  } catch (_) {
    return true;
  }
}

class TelegramProxySettingsPage extends StatefulWidget {
  const TelegramProxySettingsPage({
    super.key,
    required this.store,
    this.client,
    this.sdm,
    this.autoStart,
    this.portBusy,
    this.clock,
    this.pollEvery = const Duration(seconds: 3),
  });

  final ConnectionStore store;

  /// Test seams (default: the app's own clients).
  final TelegramProxyClient? client;
  final SdmWinClient? sdm;

  /// The shared «start with Windows» state (null = the app's one, the
  /// same instance General settings shows).
  final AutoStartController? autoStart;

  /// The busy-port probe of the «Change port» dialog (null = a real
  /// loopback bind).
  final Future<bool> Function(int port)? portBusy;

  /// The clock of the retry countdown (tests).
  final DateTime Function()? clock;

  /// Live refresh while the page is visible; null = events only.
  final Duration? pollEvery;

  @override
  State<TelegramProxySettingsPage> createState() => _TelegramProxySettingsPageState();
}

class _TelegramProxySettingsPageState extends State<TelegramProxySettingsPage> {
  TelegramProxyClient get _c => widget.client ?? TelegramProxyClient.instance;
  SdmWinClient get _sdm => widget.sdm ?? SdmWinClient.instance;
  AutoStartController get _auto => widget.autoStart ?? AutoStartController.instance;
  DateTime _now() => (widget.clock ?? DateTime.now)();

  TgProxyStatus? _st;

  /// Whether the proxy WORKS — derived from bytes moving, with hysteresis
  /// (telegram_proxy_health.dart); never from the flapping client events.
  final TgProxyHealth _health = TgProxyHealth();
  String? _loadError;
  bool _inFlight = false;
  StreamSubscription<TgProxyStatus>? _sub;
  VisiblePeriodic? _poll;

  /// The change in flight (its button shows the busy rings).
  String? _busyOp;

  // the secret: only after an explicit «Show», dropped on hide / close
  String? _secret;

  // the folded «Advanced» group and its log
  bool _advancedOpen = false;
  List<String>? _log;
  bool _logLoading = false;
  bool _logErrorsOnly = false;
  final ScrollController _logScroll = ScrollController();
  final GlobalKey _advancedKey = GlobalKey();

  Timer? _countdown;

  // Smart Data Manager (the proxy's usage and limits)
  SdmQuotaState? _q;
  Map<String, dynamic>? _ovEntry;
  bool _ovMeasured = false;
  String? _appId;

  @override
  void initState() {
    super.initState();
    if (_auto.supported) {
      _auto.addListener(_onAuto);
      unawaited(_auto.ensureLoaded());
    }
    if (!_c.supported) return;
    _sub = _c.states.listen((s) {
      if (mounted) setState(() => _accept(s));
    });
    unawaited(_refresh());
    final every = widget.pollEvery;
    // event-driven (onTgProxyState) + a poll for the byte counters, which
    // change without an event; the poll exists only while the app's UI is
    // on screen and skips its tick while another page covers this one
    if (every != null) _poll = VisiblePeriodic(every, _tick);
  }

  @override
  void dispose() {
    _secret = null;
    _auto.removeListener(_onAuto);
    _sub?.cancel();
    _poll?.dispose();
    _countdown?.cancel();
    _logScroll.dispose();
    super.dispose();
  }

  void _tick() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    if (!TickerMode.valuesOf(context).enabled) return;
    unawaited(_refresh());
  }

  /// The hero's state at this moment (hysteresis is time-based).
  TgProxyChip get _chip => _st == null ? TgProxyChip.unknown : _health.chipAt(_now());

  void _onAuto() {
    if (mounted) setState(() {});
  }

  void _accept(TgProxyStatus s) {
    _st = s;
    _health.observe(s, _now());
    _loadError = null;
    if (s.appId.isNotEmpty) _appId ??= s.appId;
    _syncCountdown();
  }

  /// A 1 s tick only while an automatic retry is ahead.
  void _syncCountdown() {
    final at = _st?.retryAt ?? 0;
    final ahead = at > _now().millisecondsSinceEpoch;
    if (ahead && _countdown == null) {
      _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {});
        if ((_st?.retryAt ?? 0) <= _now().millisecondsSinceEpoch) {
          _countdown?.cancel();
          _countdown = null;
        }
      });
    } else if (!ahead) {
      _countdown?.cancel();
      _countdown = null;
    }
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

  void _say(String text) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 4)));
  }

  String _errText(TgProxyError e) {
    final t = AppStrings.of(context);
    return e.code == 'no-handler' || e.code == 'unsupported' ? t.tgpUnavailable : '${t.tgpError} (${e.code})';
  }

  /// A change: the page shows only the runner's answer (the new status).
  Future<bool> _act(String op, Future<TgProxyStatus> Function() call) async {
    if (_busyOp != null) return false;
    setState(() => _busyOp = op);
    try {
      final s = await call();
      if (mounted) setState(() => _accept(s));
      return true;
    } on TgProxyError catch (e) {
      if (mounted) _say(_errText(e));
      unawaited(_refresh());
      return false;
    } finally {
      if (mounted) setState(() => _busyOp = null);
    }
  }

  Future<void> _setEnabled(bool v) => _act('enable', () => _c.setEnabled(v));
  Future<void> _restart() => _act('restart', _c.restart);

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

  Future<void> _copy(String text, String said) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _say(said);
  }

  /// The dd-secret Telegram expects in its MTPROTO form.
  Future<void> _copySecret() async {
    final t = AppStrings.of(context);
    final s = _secret ?? await _fetchSecret();
    if (s == null || !mounted) return;
    await _copy(TgProxyLinks.linkSecret(s) ?? s, t.tgpSecretCopied);
  }

  Future<void> _copyLink() async {
    final t = AppStrings.of(context);
    final port = _st?.port ?? 0;
    if (port <= 0) {
      _say(t.tgpConnectOffNote);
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
    await _copy(link, t.tgpLinkCopied);
  }

  Future<void> _openTelegram() async {
    final t = AppStrings.of(context);
    if (_busyOp != null) return;
    setState(() => _busyOp = 'open');
    try {
      await _c.openTelegram();
    } on TgProxyError catch (e) {
      if (mounted) _say(e.code == 'no-handler' ? t.tgpUnavailable : t.tgpOpenFailed);
    } finally {
      if (mounted) setState(() => _busyOp = null);
    }
  }

  Future<void> _regenerate() async {
    final t = AppStrings.of(context);
    final ok = await showAethDialog<bool>(
      context: context,
      style: widget.store.effectiveMotionStyle(context),
      builder: (ctx) => _TgpConfirmDialog(
        title: t.tgpRegenerateTitle,
        body: t.tgpRegenerateBody,
        confirm: t.tgpRegenerateConfirm,
        cancel: t.tgpCancel,
        confirmKey: 'tgp-regenerate-confirm',
        cancelKey: 'tgp-regenerate-cancel',
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _secret = null);
    await _act('regenerate', () => _c.config(regenerateSecret: true));
  }

  Future<void> _changePort() async {
    final st = _st;
    if (st == null) return;
    final t = AppStrings.of(context);
    final picked = await showAethDialog<int>(
      context: context,
      style: widget.store.effectiveMotionStyle(context),
      builder: (ctx) => _TgpPortDialog(
        current: st.displayPort,
        // the proxy's own listening port is «busy» because of itself
        ownPort: st.isUp ? st.port : 0,
        portBusy: widget.portBusy ?? tgpDefaultPortBusy,
      ),
    );
    if (picked == null || !mounted) return;
    if (picked == st.configPort || (st.configPort == null && picked == st.port)) return;
    final ok = await _act('port', () => _c.config(port: picked));
    if (ok && mounted) _say(t.tgpPortSaved);
  }

  Future<void> _resetPort() async {
    final t = AppStrings.of(context);
    final ok = await _act('port', () => _c.config(port: TgProxyPortInput.defaultPort));
    if (ok && mounted) _say(t.tgpPortSaved);
  }

  Future<void> _readLog() async {
    if (_logLoading) return;
    setState(() => _logLoading = true);
    try {
      final l = await _c.readLog(maxLines: 200);
      if (!mounted) return;
      setState(() => _log = l);
      _scrollLogToEnd();
    } on TgProxyError catch (e) {
      if (mounted) _say(_errText(e));
    } finally {
      if (mounted) setState(() => _logLoading = false);
    }
  }

  /// The newest line in view after every load (auto-scroll).
  void _scrollLogToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logScroll.hasClients) _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
    });
  }

  void _setAdvanced(bool open) {
    setState(() => _advancedOpen = open);
    if (open && _log == null) unawaited(_readLog());
  }

  Future<void> _viewLog() async {
    _setAdvanced(true);
    await Future<void>.delayed(Duration.zero);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _advancedKey.currentContext;
      if (c != null && c.mounted) unawaited(Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 250)));
    });
  }

  Future<void> _editLimit(Map<String, dynamic>? rule) async {
    final app = _appId;
    if (app == null) {
      _openDataManager();
      return;
    }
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

  List<Map<String, dynamic>> _rules() {
    final q = _q;
    final app = _appId;
    if (q == null || app == null) return const [];
    return [for (final r in q.rules) if (r['app'] == app) r];
  }

  void _openDataManager() {
    Navigator.of(context).push(
      aethPageRoute<void>(
        style: widget.store.effectiveMotionStyle(context),
        builder: (_) => TrafficAnalyticsPage(store: widget.store, initialTab: 1),
      ),
    );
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

  Future<void> _writeAutoStart(bool v) async {
    final e = await _auto.set(v);
    if (e != null && mounted) _say('${AppStrings.of(context).autoStartFailed}: $e');
  }

  void _runHero(TgpHeroAction a) {
    switch (a) {
      case TgpHeroAction.turnOn:
        unawaited(_setEnabled(true));
      case TgpHeroAction.openTelegram:
        unawaited(_openTelegram());
      case TgpHeroAction.restart:
        unawaited(_restart());
      case TgpHeroAction.changePort:
        unawaited(_changePort());
      case TgpHeroAction.raiseLimit:
        final r = _rules();
        unawaited(_editLimit(r.isEmpty ? null : r.first));
      case TgpHeroAction.viewLog:
        unawaited(_viewLog());
      case TgpHeroAction.refresh:
        unawaited(_refresh());
    }
  }

  // ---- build ----------------------------------------------------------------

  bool get _desktop => switch (Theme.of(context).platform) {
        TargetPlatform.windows || TargetPlatform.linux || TargetPlatform.macOS => true,
        _ => false,
      };

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    // desktop shortcuts: F5 refresh · Ctrl+O open in Telegram · Ctrl+L
    // copy the link · Ctrl+R restart
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f5): () => unawaited(_refresh()),
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () {
          if (_st?.isUp ?? false) unawaited(_openTelegram());
        },
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): () {
          if (_st != null) unawaited(_copyLink());
        },
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () {
          if ((_st?.enabled ?? false) && _st?.chip != TgProxyChip.blockedByLimit) unawaited(_restart());
        },
      },
      child: Focus(
        autofocus: true,
        child: SubPageFrame(
          store: widget.store,
          title: t.tgpTitle,
          icon: AppAssets.iconSend3,
          subtitle: t.tgpSubtitle,
          children: () => _sections(context, t),
        ),
      ),
    );
  }

  List<Widget> _sections(BuildContext context, AppStrings t) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final st = _st;
    Widget dir(Widget w) => Directionality(textDirection: appContentDirection(context), child: w);
    if (!_c.supported || (st == null && (_loadError == 'no-handler' || _loadError == 'unsupported'))) {
      return [
        dir(_TgpNotice(
          key: const ValueKey('tgp-unavailable'),
          icon: Icons.info_outline_rounded,
          color: AethColors.textSecondary,
          text: t.tgpUnavailable,
        )),
      ];
    }
    if (st == null) {
      if (_loadError == null) return [_TgpSkeleton(label: t.tgpLoading)];
      return [
        dir(SubSectionCard(
          key: const ValueKey('tgp-load-error'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TgpNotice.inline(
                icon: Icons.error_outline_rounded,
                color: AethColors.semanticError,
                text: '${t.tgpError} ($_loadError)',
              ),
              SizedBox(height: 12 * s),
              _TgpButton(
                keyId: 'tgp-retry',
                label: t.tgpRetry,
                icon: Icons.refresh_rounded,
                busy: _inFlight,
                onTap: () => unawaited(_refresh()),
              ),
            ],
          ),
        )),
      ];
    }
    Widget gap() => const SubSectionGap.cardToHeading();
    return [
      dir(_hero(t, st, s)),
      gap(),
      dir(_connectSection(t, st, s)),
      gap(),
      dir(_portSection(t, st, s)),
      if (_auto.supported) ...[gap(), dir(_startupSection(t, s))],
      gap(),
      dir(_dataSection(t, st, s)),
      gap(),
      dir(_advancedSection(t, st, s)),
    ];
  }

  // ---- 1. hero ----------------------------------------------------------------

  String _heroDesc(AppStrings t, TgProxyStatus st, TgProxyChip chip) => switch (chip) {
        TgProxyChip.off => t.tgpDescOff,
        TgProxyChip.starting => t.tgpDescStarting,
        TgProxyChip.proxyRunning => t.tgpDescWaiting,
        TgProxyChip.quiet => t.tgpDescQuiet,
        TgProxyChip.checking => t.tgpDescChecking,
        TgProxyChip.reconnecting => t.tgpDescReconnecting,
        TgProxyChip.telegramConnected => t.tgpDescConnected,
        TgProxyChip.degraded => t.tgpDescDegraded,
        TgProxyChip.upstreamFailing => t.tgpDescUpstream,
        TgProxyChip.blockedByLimit => t.tgpDescBlocked,
        TgProxyChip.portConflict => t.tgpDescPortConflict(st.displayPort),
        TgProxyChip.crashed => st.crashLoop ? t.tgpCrashLoop : t.tgpDescCrashed,
        TgProxyChip.missingBinary => t.tgpMissingDesc,
        TgProxyChip.unknown => t.tgpDescUnknown,
      };

  (String label, IconData icon, String op) _heroActionLook(AppStrings t, TgpHeroAction a) => switch (a) {
        TgpHeroAction.turnOn => (t.tgpActTurnOn, Icons.power_settings_new_rounded, 'enable'),
        TgpHeroAction.openTelegram => (t.tgpOpenTelegram, Icons.send_rounded, 'open'),
        TgpHeroAction.restart => (t.tgpActRestart, Icons.restart_alt_rounded, 'restart'),
        TgpHeroAction.changePort => (t.tgpActChangePort, Icons.settings_ethernet_rounded, 'port'),
        TgpHeroAction.raiseLimit => (t.tgpActRaiseLimit, Icons.data_usage_rounded, 'limit'),
        TgpHeroAction.viewLog => (t.tgpActViewLog, Icons.receipt_long_rounded, 'log'),
        TgpHeroAction.refresh => (t.tgpActRefresh, Icons.refresh_rounded, 'refresh'),
      };

  /// «Updated 5 s ago» — how fresh the hero is (never a live region).
  String _updatedText(AppStrings t, TgProxyHealthView v, TgProxyChip chip) {
    if (chip == TgProxyChip.checking || chip == TgProxyChip.reconnecting || chip == TgProxyChip.starting) {
      return t.tgpCheckingNow;
    }
    final at = v.updatedAt;
    if (at == null) return t.tgpCheckingNow;
    final ago = _now().difference(at);
    if (ago.inSeconds < 5) return t.tgpUpdatedNow;
    if (ago.inSeconds < 60) return t.tgpUpdatedSec(ago.inSeconds);
    return t.tgpUpdatedMin(ago.inMinutes);
  }

  Widget _hero(AppStrings t, TgProxyStatus st, double s) {
    final view = _health.viewAt(_now());
    final chip = view.chip;
    final look = tgProxyChipLook(t, chip);
    final desc = _heroDesc(t, st, chip);
    final action = tgpHeroActionFor(chip);
    final spinning = chip == TgProxyChip.starting || chip == TgProxyChip.checking || chip == TgProxyChip.reconnecting;
    final working = chip == TgProxyChip.telegramConnected || chip == TgProxyChip.degraded;
    final retryIn = st.retryAt > 0 ? DateTime.fromMillisecondsSinceEpoch(st.retryAt).difference(_now()) : null;
    final ms = _motionMs(context);
    // the master switch: shown once the proxy is on (off offers «Turn on»
    // as the hero's one action — one control per intent, never two)
    final master = st.enabled
        ? _TgpFocusable(
            keyId: 'tgp-enable-focus',
            onActivate: _busyOp == null ? () => unawaited(_setEnabled(false)) : null,
            child: AethSwitch(
              key: const ValueKey('toggle-tgp-enable'),
              value: true,
              semanticLabel: t.tgpEnable,
              onChanged: _busyOp == null ? (v) => unawaited(_setEnabled(v)) : null,
            ),
          )
        : null;
    return _TgpHeroCard(
      key: const ValueKey('tgp-hero'),
      tone: look.color,
      ms: ms,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _ToneDisc(icon: look.icon, color: look.color, size: 46 * s, spinning: spinning, ms: ms),
              SizedBox(width: 12 * s),
              Expanded(
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  label: '${t.tgpTitle}: ${look.label}',
                  child: ExcludeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          t.tgpTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'IRANYekanX',
                            fontSize: 11 * s,
                            fontWeight: FontWeight.w600,
                            color: AethColors.textSecondary,
                          ),
                        ),
                        SizedBox(height: 2 * s),
                        AnimatedSwitcher(
                          duration: Duration(milliseconds: ms),
                          layoutBuilder: (cur, prev) => Stack(
                            alignment: AlignmentDirectional.centerStart,
                            children: [...prev, ?cur],
                          ),
                          child: Text(
                            look.label,
                            key: const ValueKey('tgp-chip'),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'IRANYekanX',
                              fontSize: 16 * s,
                              height: 1.35,
                              fontWeight: FontWeight.w700,
                              color: AethColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (master != null) ...[SizedBox(width: 8 * s), master],
            ],
          ),
          SizedBox(height: 10 * s),
          Text(
            desc,
            key: const ValueKey('tgp-hero-desc'),
            style: TextStyle(
              fontFamily: 'IRANYekanX',
              fontSize: 12 * s,
              height: 1.6,
              color: AethColors.textSecondary,
            ),
          ),
          if (st.isUp && st.address.isNotEmpty) ...[
            SizedBox(height: 10 * s),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: _MonoChip(textKey: const ValueKey('tgp-address'), text: st.address, s: s),
            ),
          ],
          if (working && view.hasRate) ...[
            SizedBox(height: 8 * s),
            Row(children: [
              Icon(Icons.swap_vert_rounded, size: 15 * s, color: look.color),
              SizedBox(width: 6 * s),
              Expanded(
                child: Text(
                  t.tgpRateLine(_ltr(_bytes(view.downRate)), _ltr(_bytes(view.upRate))),
                  key: const ValueKey('tgp-hero-rate'),
                  style: TextStyle(
                    fontFamily: 'IRANYekanX',
                    fontSize: 12 * s,
                    fontWeight: FontWeight.w600,
                    color: AethColors.textPrimary,
                  ),
                ),
              ),
            ]),
          ],
          if (st.enabled && chip != TgProxyChip.off) ...[
            SizedBox(height: 6 * s),
            Text(
              _updatedText(t, view, chip),
              key: const ValueKey('tgp-hero-updated'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 10.5 * s, color: AethColors.textSecondary),
            ),
          ],
          if (retryIn != null && !retryIn.isNegative) ...[
            SizedBox(height: 8 * s),
            Row(children: [
              Icon(Icons.schedule_rounded, size: 15 * s, color: AethColors.textSecondary),
              SizedBox(width: 6 * s),
              Expanded(
                child: Text(
                  t.tgpRetryIn(tgpCountdown(retryIn)),
                  key: const ValueKey('tgp-hero-retry'),
                  style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 11.5 * s, color: AethColors.textSecondary),
                ),
              ),
            ]),
          ],
          if (st.lastError.isNotEmpty &&
              chip != TgProxyChip.off &&
              chip != TgProxyChip.telegramConnected &&
              chip != TgProxyChip.quiet &&
              chip != TgProxyChip.proxyRunning) ...[
            SizedBox(height: 8 * s),
            Text(
              '${t.tgpLastError}: ${st.lastError}',
              key: const ValueKey('tgp-hero-last-error'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 11 * s, height: 1.5, color: AethColors.textSecondary),
            ),
          ],
          if (action != null) ...[
            SizedBox(height: 14 * s),
            Builder(builder: (context) {
              final a = _heroActionLook(t, action);
              return _TgpButton(
                keyId: 'tgp-primary',
                label: a.$1,
                icon: a.$2,
                busy: _busyOp == a.$3,
                enabled: _busyOp == null,
                onTap: () => _runHero(action),
              );
            }),
          ],
        ],
      ),
    );
  }

  // ---- 2. connect Telegram ---------------------------------------------------

  Widget _connectSection(AppStrings t, TgProxyStatus st, double s) {
    final port = st.port > 0 ? st.port : st.displayPort;
    final secret = _secret;
    final shownSecret = secret == null ? 'dd••••••••••••••••' : (TgProxyLinks.linkSecret(secret) ?? secret);
    return Column(
      key: const ValueKey('tgp-connect'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SubSectionHeading(icon: AppAssets.iconSend3, title: t.tgpSecConnect, subtitle: t.tgpConnectLead),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!st.enabled) ...[
                _TgpNotice.inline(
                  key: const ValueKey('tgp-connect-off'),
                  icon: Icons.info_outline_rounded,
                  color: AethColors.semanticWarning,
                  text: t.tgpConnectOffNote,
                ),
                SizedBox(height: 12 * s),
              ],
              _TgpButton(
                keyId: 'tgp-open-telegram',
                label: t.tgpOpenTelegram,
                icon: Icons.send_rounded,
                // one filled action per screen: tonal while the hero
                // already offers it, or while the proxy is not up
                tonal: !st.isUp || tgpHeroActionFor(_chip) == TgpHeroAction.openTelegram,
                busy: _busyOp == 'open',
                enabled: _busyOp == null,
                onTap: () => unawaited(_openTelegram()),
              ),
              SizedBox(height: 8 * s),
              _TgpButton(
                keyId: 'tgp-copy-link',
                label: t.tgpCopyLink,
                icon: Icons.link_rounded,
                tonal: true,
                onTap: () => unawaited(_copyLink()),
              ),
              if (st.port > 0) ...[
                SizedBox(height: 8 * s),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    secret == null ? TgProxyLinks.masked(st.port) : TgProxyLinks.tg(st.port, secret),
                    key: const ValueKey('tgp-link-text'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AethColors.textSecondary, fontFamily: 'monospace', fontSize: 10.5 * s),
                  ),
                ),
              ],
              const SubSectionDivider(),
              SettingLabel(t.tgpManualLead),
              SizedBox(height: 10 * s),
              _Step(n: 1, s: s, child: _stepText(t.tgpStep1, s)),
              _Step(
                n: 2,
                s: s,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _stepText(t.tgpStep2, s),
                    SizedBox(height: 6 * s),
                    _ValueRow(
                      keyId: 'tgp-val-server',
                      label: t.tgpServer,
                      value: TgProxyLinks.host,
                      s: s,
                      actions: [
                        _iconAction('tgp-copy-server', Icons.copy_rounded, '${t.tgpCopy} ${t.tgpServer}', s,
                            () => unawaited(_copy(TgProxyLinks.host, t.tgpCopied))),
                      ],
                    ),
                    _ValueRow(
                      keyId: 'tgp-val-port',
                      label: t.tgpPortName,
                      value: '$port',
                      s: s,
                      actions: [
                        _iconAction('tgp-copy-port', Icons.copy_rounded, '${t.tgpCopy} ${t.tgpPortName}', s,
                            () => unawaited(_copy('$port', t.tgpCopied))),
                      ],
                    ),
                    _ValueRow(
                      keyId: 'tgp-val-secret',
                      valueKey: 'tgp-secret-text',
                      label: t.tgpSecret,
                      value: shownSecret,
                      s: s,
                      actions: [
                        _iconAction(
                          'tgp-secret-toggle',
                          secret == null ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                          secret == null ? t.tgpShowSecret : t.tgpHideSecret,
                          s,
                          () => unawaited(_toggleSecret()),
                        ),
                        _iconAction('tgp-secret-copy', Icons.copy_rounded, t.tgpCopySecret, s,
                            () => unawaited(_copySecret())),
                      ],
                    ),
                    if (secret == null)
                      Padding(
                        padding: EdgeInsets.only(top: 2 * s),
                        child: Text(
                          t.tgpSecretHidden,
                          key: const ValueKey('tgp-secret-hidden'),
                          style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 10.5 * s, color: AethColors.textSecondary),
                        ),
                      ),
                  ],
                ),
              ),
              _Step(n: 3, s: s, last: true, child: _stepText(t.tgpStep3, s)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stepText(String text, double s) => Text(
        text,
        style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 12 * s, height: 1.55, color: AethColors.textPrimary),
      );

  Widget _iconAction(String keyId, IconData icon, String tip, double s, VoidCallback onTap) {
    final desktop = _desktop;
    return IconButton(
      key: ValueKey(keyId),
      tooltip: tip,
      onPressed: onTap,
      icon: Icon(icon, size: 18 * s.clamp(0.85, 1.4)),
      color: AethColors.accent,
      constraints: BoxConstraints.tightFor(width: desktop ? 40 : 48, height: desktop ? 40 : 48),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        focusColor: AethColors.accent.withValues(alpha: 0.18),
        hoverColor: AethColors.accent.withValues(alpha: 0.10),
      ),
    );
  }

  // ---- 3. port ------------------------------------------------------------------

  Widget _portSection(AppStrings t, TgProxyStatus st, double s) {
    final port = st.displayPort;
    final conflict = st.chip == TgProxyChip.portConflict;
    final auto = st.configPort == 0;
    final isDefault = !auto && port == TgProxyPortInput.defaultPort;
    final desc = conflict
        ? t.tgpPortConflictDesc
        : auto
            ? t.tgpPortAutoNow(TgProxyPortInput.defaultPort)
            : isDefault
                ? t.tgpPortDefault
                : t.tgpPortCustom(TgProxyPortInput.defaultPort);
    return Column(
      key: const ValueKey('tgp-port-card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SubSectionHeading(icon: AppAssets.iconSetting, title: t.tgpSecPort),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _ToneDisc(
                    icon: Icons.settings_ethernet_rounded,
                    color: conflict ? AethColors.semanticError : AethColors.accent,
                    size: SettingsMetrics.iconChip * s,
                    ms: 0,
                  ),
                  SizedBox(width: SettingsMetrics.md * s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            '$port',
                            key: const ValueKey('tgp-port-value'),
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 17 * s,
                              fontWeight: FontWeight.w700,
                              color: conflict ? AethColors.semanticError : AethColors.textPrimary,
                            ),
                          ),
                        ),
                        SizedBox(height: 2 * s),
                        Text(
                          desc,
                          key: const ValueKey('tgp-port-desc'),
                          style: settingsDescStyle(s),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: 8 * s),
                  _TgpButton(
                    keyId: 'tgp-port-change',
                    label: t.tgpPortChange,
                    tonal: true,
                    compact: true,
                    busy: _busyOp == 'port',
                    enabled: _busyOp == null,
                    onTap: () => unawaited(_changePort()),
                  ),
                ],
              ),
              if (!isDefault) ...[
                SizedBox(height: 6 * s),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const ValueKey('tgp-port-reset'),
                    onPressed: _busyOp == null ? () => unawaited(_resetPort()) : null,
                    icon: Icon(Icons.restart_alt_rounded, size: 16 * s.clamp(0.85, 1.4)),
                    label: Text(t.tgpPortReset(TgProxyPortInput.defaultPort),
                        style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 12 * s, fontWeight: FontWeight.w600)),
                    style: TextButton.styleFrom(
                      foregroundColor: AethColors.accent,
                      minimumSize: Size(0, _desktop ? 40 : 48),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ---- 4. startup (the shared auto-start) ---------------------------------------

  Widget _startupSection(AppStrings t, double s) {
    return Column(
      key: const ValueKey('tgp-startup'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SubSectionHeading(icon: AppAssets.iconActivity4, title: t.tgpSecStartup),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TgpFocusable(
                keyId: 'tgp-auto-start-focus',
                onActivate: _auto.busy ? null : () => unawaited(_writeAutoStart(!_auto.value)),
                child: MergeSemantics(
                  child: SettingToggleRow(
                    keyId: 'tgp-auto-start',
                    icon: AppAssets.iconShieldStar,
                    title: t.autoStartTitle,
                    description: t.autoStartDesc,
                    value: _auto.value,
                    onChanged: (v) {
                      if (!_auto.busy) unawaited(_writeAutoStart(v));
                    },
                  ),
                ),
              ),
              SizedBox(height: 6 * s),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: 2 * s),
                    child: Icon(Icons.link_rounded, size: 14 * s, color: AethColors.accent),
                  ),
                  SizedBox(width: 6 * s),
                  Expanded(
                    child: Text(
                      t.tgpAutoStartHint,
                      key: const ValueKey('tgp-auto-start-hint'),
                      style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 11 * s, height: 1.55, color: AethColors.textSecondary),
                    ),
                  ),
                ],
              ),
              const SubSectionDivider(),
              SettingInfoText(t.tgpStartupNote),
            ],
          ),
        ),
      ],
    );
  }

  // ---- 5. data usage ------------------------------------------------------------

  Widget _dataSection(AppStrings t, TgProxyStatus st, double s) {
    final q = _q;
    final app = _appId;
    final ready = _sdm.supported && q != null && q.ready && app != null;
    final rules = ready ? _rules() : const <Map<String, dynamic>>[];
    final u = (_ovEntry?['usage'] as Map?)?.cast<String, dynamic>();
    final has = u != null && u['quality'] != 'none';
    final used = has
        ? '${u['quality'] == 'at-least' ? '≥ ' : ''}${_bytes((u['total'] as num?) ?? 0)}'
        : (_ovMeasured ? _bytes(0) : '—');
    final blocked = (ready && q.planFor(app)?['block'] == true) || st.quotaBlocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SubSectionHeading(icon: AppAssets.iconShield1, title: t.tgpSecLimit),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          key: const ValueKey('tgp-limit'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingInfoText(t.tgpLimitDesc),
              SizedBox(height: 8 * s),
              if (!ready)
                _TgpNotice.inline(icon: Icons.info_outline_rounded, color: AethColors.textSecondary, text: t.tgpLimitUnavailable)
              else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(t.tgpUsedToday, style: settingsDescStyle(s).copyWith(fontSize: 12 * s)),
                    ),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        used,
                        key: const ValueKey('tgp-used-today'),
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontSize: 18 * s,
                          fontWeight: FontWeight.w700,
                          color: AethColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (has) ...[
                  SizedBox(height: 6 * s),
                  Wrap(spacing: 6 * s, runSpacing: 6 * s, children: [
                    TgProxyStateChip(label: '↑ ${t.tgpSent} ${_ltr(_bytes((u['up'] as num?) ?? 0))}', color: AethColors.textSecondary),
                    TgProxyStateChip(label: '↓ ${t.tgpReceived} ${_ltr(_bytes((u['down'] as num?) ?? 0))}', color: AethColors.accent),
                  ]),
                ],
                const SubSectionDivider(),
                if (rules.isEmpty)
                  Text(t.tgpNoLimit, key: const ValueKey('tgp-no-limit'), style: settingsDescStyle(s).copyWith(fontSize: 12 * s)),
                for (final r in rules) ..._ruleLines(t, r, blocked, s),
                SizedBox(height: 12 * s),
                _TgpButton(
                  keyId: 'tgp-limit-edit',
                  label: rules.isEmpty ? t.tgpSetLimit : t.tgpEditLimit,
                  icon: Icons.data_usage_rounded,
                  tonal: true,
                  onTap: () => unawaited(_editLimit(rules.isEmpty ? null : rules.first)),
                ),
              ],
              const SubSectionDivider(),
              SettingNavRow(
                keyId: 'tgp-open-dm',
                icon: AppAssets.iconChart,
                title: t.tgpOpenDataManager,
                description: t.tgpOpenDataManagerDesc,
                onTap: _openDataManager,
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _ruleLines(AppStrings t, Map<String, dynamic> r, bool blocked, double s) {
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
      Semantics(
        label: '${measured ? _bytes(usedB) : '—'} ${t.tgpOf} ${_bytes(lim)}',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: frac),
            duration: Duration(milliseconds: _motionMs(context)),
            builder: (_, v, _) => LinearProgressIndicator(
              key: ValueKey('tgp-limit-progress-$id'),
              value: v,
              minHeight: 8,
              backgroundColor: AethColors.textSecondary.withValues(alpha: 0.12),
              color: color,
            ),
          ),
        ),
      ),
      SizedBox(height: 6 * s),
      Text(
        '${_ltr(measured ? _bytes(usedB) : '—')} ${t.tgpOf} ${_ltr(_bytes(lim))} · ${t.tgpPeriod('${r['period']}')} · ${t.tgpRuleAction('${r['action']}')}',
        style: settingsDescStyle(s),
      ),
      if (crossed != null && !blocked)
        Text(t.tgpThreshold(crossed), style: settingsDescStyle(s).copyWith(color: AethColors.semanticWarning)),
      if (blocked) ...[
        SizedBox(height: 8 * s),
        _TgpNotice.inline(
          key: const ValueKey('tgp-limit-blocked'),
          icon: Icons.block_rounded,
          color: AethColors.semanticError,
          text: t.tgpBlockedDesc,
        ),
        SizedBox(height: 8 * s),
        Wrap(spacing: 8 * s, runSpacing: 8 * s, children: [
          _TgpButton(
            keyId: 'tgp-release-1h',
            label: t.tgpRelease1h,
            tonal: true,
            compact: true,
            onTap: () => unawaited(_grant(id, 'release-1h')),
          ),
          _TgpButton(
            keyId: 'tgp-release-day',
            label: t.tgpReleaseDay,
            tonal: true,
            compact: true,
            onTap: () => unawaited(_grant(id, 'release-day')),
          ),
        ]),
      ],
    ];
  }

  // ---- 6. advanced (folded) -------------------------------------------------------

  Widget _advancedSection(AppStrings t, TgProxyStatus st, double s) {
    final ms = _motionMs(context);
    final open = _advancedOpen;
    return Column(
      key: _advancedKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TgpFocusable(
          keyId: 'tgp-advanced-focus',
          onActivate: () => _setAdvanced(!open),
          child: Semantics(
            button: true,
            expanded: open,
            label: '${t.tgpSecAdvanced}. ${t.tgpAdvancedDesc}',
            child: ExcludeSemantics(
              child: GestureDetector(
                key: const ValueKey('tgp-advanced-toggle'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _setAdvanced(!open),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: _desktop ? 40 : 48),
                  child: Row(
                    children: [
                      Expanded(child: SubSectionHeading(icon: AppAssets.iconActivity4, title: t.tgpSecAdvanced, subtitle: t.tgpAdvancedDesc)),
                      AnimatedRotation(
                        turns: open ? 0.5 : 0,
                        duration: Duration(milliseconds: ms <= 0 ? 1 : ms),
                        child: Icon(Icons.expand_more_rounded, size: 22 * s, color: AethColors.textSecondary),
                      ),
                      SizedBox(width: 8 * s),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        _maybeAnimatedSize(
          ms,
          open
              ? Padding(
                  padding: EdgeInsets.only(top: 10 * s),
                  child: SubSectionCard(
                    key: const ValueKey('tgp-advanced'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ..._recovery(t, st, s),
                        const SubSectionDivider(),
                        if (st.enabled && st.chip != TgProxyChip.blockedByLimit) ...[
                          SettingNavRow(
                            keyId: 'tgp-restart',
                            icon: AppAssets.iconRedo,
                            title: t.tgpRestart,
                            chevron: false,
                            onTap: () => unawaited(_restart()),
                          ),
                          const SubSectionDivider(),
                        ],
                        SettingNavRow(
                          keyId: 'tgp-regenerate',
                          icon: AppAssets.iconLock1,
                          title: t.tgpRegenerate,
                          description: t.tgpRegenerateDesc,
                          chevron: false,
                          onTap: () => unawaited(_regenerate()),
                        ),
                        const SubSectionDivider(),
                        SettingLabel(t.tgpSecDiag),
                        SizedBox(height: 6 * s),
                        _diag(t, st, s),
                        const SubSectionDivider(),
                        ..._logViewer(t, s),
                      ],
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  List<Widget> _recovery(AppStrings t, TgProxyStatus st, double s) {
    final retryIn = st.retryAt > 0 ? DateTime.fromMillisecondsSinceEpoch(st.retryAt).difference(_now()) : null;
    final color = st.crashLoop ? AethColors.semanticError : AethColors.semanticSuccess;
    return [
      SettingLabel(t.tgpAutoRecovery),
      SizedBox(height: 6 * s),
      _TgpNotice.inline(
        key: const ValueKey('tgp-recovery'),
        icon: st.crashLoop ? Icons.pause_circle_outline_rounded : Icons.autorenew_rounded,
        color: color,
        text: st.crashLoop ? t.tgpCrashLoop : t.tgpAutoRecoveryOn,
      ),
      if (retryIn != null && !retryIn.isNegative) ...[
        SizedBox(height: 4 * s),
        Text(
          t.tgpRetryIn(tgpCountdown(retryIn)),
          key: const ValueKey('tgp-retry-countdown'),
          style: settingsDescStyle(s),
        ),
      ],
      SizedBox(height: 4 * s),
      Text('${t.tgpRestarts}: ${st.restarts}', style: settingsDescStyle(s)),
    ];
  }

  Widget _diag(AppStrings t, TgProxyStatus st, double s) {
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
    final lines = <(String, String)>[
      ('↑ ${t.tgpSent}', _ltr(_bytes(st.statsUp))),
      ('↓ ${t.tgpReceived}', _ltr(_bytes(st.statsDown))),
      (t.tgpUpstream, up()),
      (t.tgpClientLine, cl()),
      if (st.version.isNotEmpty) (t.tgpVersion, '${st.version}${st.pid > 0 ? ' · PID ${st.pid}' : ''}'),
      if (st.lastLine.isNotEmpty) (t.tgpLastLine, st.lastLine),
    ];
    return Column(
      key: const ValueKey('tgp-diag'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final l in lines)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 2 * s),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 2, child: Text(l.$1, style: settingsDescStyle(s))),
                SizedBox(width: 8 * s),
                Expanded(
                  flex: 3,
                  child: Text(
                    l.$2,
                    textAlign: TextAlign.end,
                    style: settingsDescStyle(s).copyWith(color: AethColors.textPrimary),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  List<Widget> _logViewer(AppStrings t, double s) {
    final log = _log;
    final lines = log == null ? const <String>[] : (_logErrorsOnly ? [for (final l in log) if (tgpIsErrorLine(l)) l] : log);
    Widget body;
    if (log == null || (_logLoading && log.isEmpty)) {
      body = _LogPlaceholder(
        key: const ValueKey('tgp-log-loading'),
        icon: Icons.hourglass_top_rounded,
        text: t.tgpLogLoading,
        s: s,
      );
    } else if (log.isEmpty) {
      body = _LogPlaceholder(key: const ValueKey('tgp-log-empty'), icon: Icons.inbox_rounded, text: t.tgpLogEmpty, s: s);
    } else if (lines.isEmpty) {
      body = _LogPlaceholder(
        key: const ValueKey('tgp-log-no-errors'),
        icon: Icons.check_circle_outline_rounded,
        text: t.tgpLogNoErrors,
        s: s,
      );
    } else {
      body = Container(
        key: const ValueKey('tgp-log-box'),
        constraints: BoxConstraints(maxHeight: 260 * s.clamp(0.8, 1.6)),
        decoration: BoxDecoration(
          color: AethColors.sheetDescCard,
          borderRadius: BorderRadius.circular(12 * s),
          border: Border.all(color: AethColors.hairline),
        ),
        child: Scrollbar(
          controller: _logScroll,
          child: SingleChildScrollView(
            controller: _logScroll,
            padding: EdgeInsets.all(10 * s),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText.rich(
                TextSpan(children: [
                  for (var i = 0; i < lines.length; i++)
                    TextSpan(
                      text: i == lines.length - 1 ? lines[i] : '${lines[i]}\n',
                      style: TextStyle(color: tgpIsErrorLine(lines[i]) ? AethColors.semanticError : AethColors.textSecondary),
                    ),
                ]),
                key: const ValueKey('tgp-log-text'),
                style: TextStyle(fontFamily: 'monospace', fontSize: 11 * s.clamp(0.9, 1.4), height: 1.45),
              ),
            ),
          ),
        ),
      );
    }
    return [
      Row(
        children: [
          Expanded(child: SettingLabel(t.tgpSecLog)),
          _iconAction('tgp-log-refresh', Icons.refresh_rounded, t.tgpRefreshLog, s, () => unawaited(_readLog())),
          if (lines.isNotEmpty)
            _iconAction('tgp-log-copy', Icons.copy_rounded, t.tgpCopyLog, s,
                () => unawaited(_copy(lines.join('\n'), t.tgpLogCopied))),
        ],
      ),
      SizedBox(height: 6 * s),
      SettingPills<bool>(
        keyId: 'tgp-log-filter',
        options: [(false, t.tgpLogAll), (true, t.tgpLogErrors)],
        selected: _logErrorsOnly,
        onSelect: (v) {
          setState(() => _logErrorsOnly = v);
          _scrollLogToEnd();
        },
      ),
      SizedBox(height: 8 * s),
      body,
    ];
  }
}

// ---- motion helpers ------------------------------------------------------------

/// The control timing of the ambient motion recipe; 0 under the OS
/// reduce-motion flag (or the app's motion OFF).
int _motionMs(BuildContext context) {
  if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return 0;
  return MotionScope.of(context).recipe.controlMs;
}

/// An AnimatedSize that is not there at all under reduced motion (a zero
/// AnimatedSize re-dirties itself during layout).
Widget _maybeAnimatedSize(int ms, Widget child) => ms <= 0
    ? child
    : AnimatedSize(
        duration: Duration(milliseconds: ms),
        curve: Curves.easeOutCubic,
        alignment: AlignmentDirectional.topStart,
        child: child,
      );

// ---- building blocks -----------------------------------------------------------

/// The hero surface: the settings card (radius, hairline, padding) washed
/// with a soft tint of the state's tone and a tone-tinted outline; the
/// tone cross-fades between states.
class _TgpHeroCard extends StatelessWidget {
  const _TgpHeroCard({super.key, required this.tone, required this.ms, required this.child});

  final Color tone;
  final int ms;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return AnimatedContainer(
      duration: Duration(milliseconds: ms),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: AethColors.cardDark,
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart.resolve(Directionality.of(context)),
          end: AlignmentDirectional.bottomEnd.resolve(Directionality.of(context)),
          colors: [
            Color.alphaBlend(tone.withValues(alpha: 0.10), AethColors.cardDark),
            AethColors.cardDark,
          ],
        ),
        borderRadius: BorderRadius.circular(20 * s),
        border: Border.all(color: Color.alphaBlend(tone.withValues(alpha: 0.35), AethColors.hairline)),
      ),
      padding: EdgeInsets.symmetric(horizontal: 16 * s, vertical: 16 * s),
      child: child,
    );
  }
}

/// A round tone disc with the state's glyph (ui-s3.11's tonal discs);
/// «starting» spins a thin ring around it (still under reduced motion).
class _ToneDisc extends StatelessWidget {
  const _ToneDisc({required this.icon, required this.color, required this.size, required this.ms, this.spinning = false});

  final IconData icon;
  final Color color;
  final double size;
  final int ms;
  final bool spinning;

  @override
  Widget build(BuildContext context) {
    final disc = AnimatedContainer(
      duration: Duration(milliseconds: ms),
      width: size,
      height: size,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.16), shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Icon(icon, size: size * 0.5, color: color),
    );
    if (!spinning) return ExcludeSemantics(child: disc);
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(alignment: Alignment.center, children: [
          disc,
          SizedBox(
            width: size,
            height: size,
            child: CircularProgressIndicator(
              key: const ValueKey('tgp-hero-spinner'),
              strokeWidth: 2,
              value: ms <= 0 ? 0.3 : null,
              color: color,
            ),
          ),
        ]),
      ),
    );
  }
}

/// A short LTR monospace value on a tinted pill (the local address).
class _MonoChip extends StatelessWidget {
  const _MonoChip({required this.textKey, required this.text, required this.s});

  final Key textKey;
  final String text;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10 * s, vertical: 5 * s),
      decoration: BoxDecoration(
        color: AethColors.sheetDescCard,
        borderRadius: BorderRadius.circular(10 * s),
        border: Border.all(color: AethColors.hairline),
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Text(
          text,
          key: textKey,
          style: TextStyle(fontFamily: 'monospace', fontSize: 12.5 * s, color: AethColors.textPrimary),
        ),
      ),
    );
  }
}

/// A numbered step of the manual set-up (the number disc + a guide line
/// down to the next step).
class _Step extends StatelessWidget {
  const _Step({required this.n, required this.s, required this.child, this.last = false});

  final int n;
  final double s;
  final Widget child;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final disc = 22 * s;
    final digits = Localizations.maybeLocaleOf(context)?.languageCode == 'fa' ? '۰۱۲۳۴۵۶۷۸۹'[n] : '$n';
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(children: [
            Container(
              width: disc,
              height: disc,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AethColors.accentContainer, shape: BoxShape.circle),
              child: Text(
                digits,
                style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 11 * s, fontWeight: FontWeight.w700, color: AethColors.accentInk),
              ),
            ),
            if (!last)
              Expanded(
                child: Container(
                  width: 1.2,
                  margin: EdgeInsets.symmetric(vertical: 3 * s),
                  color: AethColors.hairline,
                ),
              ),
          ]),
          SizedBox(width: 10 * s),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 2 * s, bottom: last ? 0 : 12 * s),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

/// «label · value (LTR mono) · actions» — one copyable value of the
/// manual set-up.
class _ValueRow extends StatelessWidget {
  const _ValueRow({
    required this.keyId,
    required this.label,
    required this.value,
    required this.s,
    this.actions = const [],
    this.valueKey,
  });

  final String keyId;
  final String label;
  final String value;
  final double s;
  final List<Widget> actions;
  final String? valueKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey(keyId),
      margin: EdgeInsets.only(bottom: 6 * s),
      padding: EdgeInsetsDirectional.only(start: 12 * s, end: 2 * s),
      decoration: BoxDecoration(
        color: AethColors.sheetDescCard,
        borderRadius: BorderRadius.circular(12 * s),
      ),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 6 * s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: settingsDescStyle(s).copyWith(fontSize: 10.5 * s)),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      value,
                      key: valueKey == null ? null : ValueKey<String>(valueKey!),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'monospace', fontSize: 12.5 * s, color: AethColors.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

class _LogPlaceholder extends StatelessWidget {
  const _LogPlaceholder({super.key, required this.icon, required this.text, required this.s});

  final IconData icon;
  final String text;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: 18 * s, horizontal: 12 * s),
      decoration: BoxDecoration(
        color: AethColors.sheetDescCard,
        borderRadius: BorderRadius.circular(12 * s),
      ),
      child: Column(children: [
        Icon(icon, size: 22 * s, color: AethColors.textSecondary),
        SizedBox(height: 6 * s),
        Text(text, textAlign: TextAlign.center, style: settingsDescStyle(s)),
      ]),
    );
  }
}

/// An icon + sentence in a tone (info / warning / error notes).
class _TgpNotice extends StatelessWidget {
  const _TgpNotice({super.key, required this.icon, required this.color, required this.text}) : card = true;
  const _TgpNotice.inline({super.key, required this.icon, required this.color, required this.text}) : card = false;

  final IconData icon;
  final Color color;
  final String text;
  final bool card;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: EdgeInsets.only(top: 1 * s), child: Icon(icon, size: 16 * s, color: color)),
        SizedBox(width: 8 * s),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 11.5 * s, height: 1.6, color: AethColors.textPrimary),
          ),
        ),
      ],
    );
    final tinted = Container(
      padding: EdgeInsets.all(10 * s),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12 * s),
      ),
      child: row,
    );
    return card ? SubSectionCard(child: tinted) : tinted;
  }
}

/// Keyboard reach for the app's hand-drawn controls (the AethSwitch and
/// the GestureDetector rows are not focusable by themselves): Tab lands
/// here, a visible accent ring shows it, Enter / Space activates it.
class _TgpFocusable extends StatefulWidget {
  const _TgpFocusable({required this.keyId, required this.onActivate, required this.child});

  final String keyId;
  final VoidCallback? onActivate;
  final Widget child;

  @override
  State<_TgpFocusable> createState() => _TgpFocusableState();
}

class _TgpFocusableState extends State<_TgpFocusable> {
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      key: ValueKey(widget.keyId),
      enabled: widget.onActivate != null,
      onShowFocusHighlight: (v) => setState(() => _focus = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onActivate?.call();
          return null;
        }),
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _focus ? AethColors.accent : Colors.transparent, width: 2),
        ),
        child: widget.child,
      ),
    );
  }
}

/// The page's button: the settings action button's look (accent fill,
/// IRANYekanX w700, the scan-ring busy state) — or [tonal] (the accent
/// container, for secondary actions) — that is also keyboard-focusable
/// with a visible ring, a ≥ 48 dp touch / 40 px pointer target and a
/// button semantics node.
class _TgpButton extends StatefulWidget {
  const _TgpButton({
    required this.keyId,
    required this.label,
    required this.onTap,
    this.icon,
    this.tonal = false,
    this.compact = false,
    this.busy = false,
    this.enabled = true,
  });

  final String keyId;
  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool tonal;
  final bool compact;
  final bool busy;
  final bool enabled;

  @override
  State<_TgpButton> createState() => _TgpButtonState();
}

class _TgpButtonState extends State<_TgpButton> {
  bool _focus = false;
  bool _hover = false;

  bool get _active => widget.enabled && !widget.busy;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final desktop = switch (Theme.of(context).platform) {
      TargetPlatform.windows || TargetPlatform.linux || TargetPlatform.macOS => true,
      _ => false,
    };
    final ms = _motionMs(context);
    final bg = widget.tonal ? AethColors.accentContainer : AethColors.accentConnected;
    final fg = widget.tonal ? AethColors.accentInk : AethColors.onAccent;
    final minH = (desktop ? 40.0 : 48.0).clamp(0.0, double.infinity);
    final label = Text(
      widget.label,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontFamily: 'IRANYekanX', fontWeight: FontWeight.w700, fontSize: 13 * s, color: fg),
    );
    final content = widget.busy
        ? SizedBox(
            width: 20 * s,
            height: 20 * s,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg, value: ms <= 0 ? 0.3 : null),
          )
        : Row(
            mainAxisSize: widget.compact ? MainAxisSize.min : MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 17 * s, color: fg),
                SizedBox(width: 8 * s),
              ],
              Flexible(child: label),
            ],
          );
    return Semantics(
      button: true,
      enabled: _active,
      label: widget.label,
      excludeSemantics: true,
      onTap: _active ? widget.onTap : null,
      child: FocusableActionDetector(
        enabled: _active,
        mouseCursor: _active ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            widget.onTap();
            return null;
          }),
        },
        child: GestureDetector(
          key: ValueKey(widget.keyId),
          behavior: HitTestBehavior.opaque,
          onTap: _active ? widget.onTap : null,
          child: AnimatedContainer(
            duration: Duration(milliseconds: ms),
            curve: Curves.easeOutCubic,
            constraints: BoxConstraints(minHeight: minH),
            width: widget.compact ? null : double.infinity,
            padding: EdgeInsets.symmetric(horizontal: (widget.compact ? 14 : 14) * s, vertical: 10 * s),
            decoration: BoxDecoration(
              color: !widget.enabled && !widget.busy
                  ? bg.withValues(alpha: 0.5)
                  : (_hover ? Color.lerp(bg, fg, 0.08) : bg),
              borderRadius: BorderRadius.circular(14 * s),
              border: Border.all(color: _focus ? AethColors.textPrimary : Colors.transparent, width: 2),
            ),
            alignment: widget.compact ? null : Alignment.center,
            child: widget.compact ? Center(widthFactor: 1, heightFactor: 1, child: content) : content,
          ),
        ),
      ),
    );
  }
}

/// The first-load skeleton: the hero and two cards as soft placeholders
/// that breathe (still under reduced motion).
class _TgpSkeleton extends StatefulWidget {
  const _TgpSkeleton({required this.label});

  final String label;

  @override
  State<_TgpSkeleton> createState() => _TgpSkeletonState();
}

class _TgpSkeletonState extends State<_TgpSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_motionMs(context) > 0) {
      if (!_a.isAnimating) _a.repeat(reverse: true);
    } else {
      _a.stop();
      _a.value = 0.5;
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    Widget bar(double w, double h) => FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: w,
          child: Container(
            height: h * s,
            margin: EdgeInsets.only(bottom: 8 * s),
            decoration: BoxDecoration(
              color: AethColors.textSecondary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8 * s),
            ),
          ),
        );
    return Semantics(
      key: const ValueKey('tgp-skeleton'),
      label: widget.label,
      liveRegion: true,
      child: ExcludeSemantics(
        child: FadeTransition(
          opacity: Tween(begin: 0.55, end: 1.0).animate(_a),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SubSectionCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Container(
                      width: 46 * s,
                      height: 46 * s,
                      decoration: BoxDecoration(
                        color: AethColors.textSecondary.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                      ),
                    ),
                    SizedBox(width: 12 * s),
                    Expanded(child: Column(children: [bar(0.4, 10), bar(0.8, 16)])),
                  ]),
                  SizedBox(height: 10 * s),
                  bar(1, 10),
                  bar(0.7, 10),
                  SizedBox(height: 6 * s),
                  bar(1, 40),
                ]),
              ),
              const SubSectionGap.cardToHeading(),
              SubSectionCard(child: Column(children: [bar(0.5, 12), bar(1, 40), bar(0.9, 10)])),
            ],
          ),
        ),
      ),
    );
  }
}

/// A confirm in the app's own dialog language (the General page's reset
/// confirm): a centred title and body, the destructive action on top in
/// the red pill, «Cancel» under it.
class _TgpConfirmDialog extends StatelessWidget {
  const _TgpConfirmDialog({
    required this.title,
    required this.body,
    required this.confirm,
    required this.cancel,
    required this.confirmKey,
    required this.cancelKey,
  });

  final String title;
  final String body;
  final String confirm;
  final String cancel;
  final String confirmKey;
  final String cancelKey;

  @override
  Widget build(BuildContext context) {
    final s = (MediaQuery.sizeOf(context).width / AethGeometry.refWidth).clamp(0.8, 1.4);
    return Directionality(
      textDirection: appContentDirection(context),
      child: Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          constraints: BoxConstraints(maxWidth: 360 * s),
          padding: EdgeInsets.all(20 * s),
          decoration: BoxDecoration(color: AethColors.cardDark, borderRadius: BorderRadius.circular(21 * s)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.warning_amber_rounded, size: 30 * s, color: AethColors.semanticWarning),
              SizedBox(height: 8 * s),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 16 * s,
                  color: AethColors.textPrimary,
                ),
              ),
              SizedBox(height: 6 * s),
              Text(
                body,
                textAlign: TextAlign.center,
                style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 12 * s, height: 1.6, color: AethColors.textSecondary),
              ),
              SizedBox(height: 18 * s),
              _DialogButton(
                keyId: confirmKey,
                label: confirm,
                color: AethColors.statusDisconnected,
                textColor: AethColors.onPillDisconnected,
                autofocus: true,
                onTap: () => Navigator.of(context).pop(true),
              ),
              SizedBox(height: 10 * s),
              _DialogButton(
                keyId: cancelKey,
                label: cancel,
                color: AethColors.sheetDescCard,
                textColor: AethColors.textPrimary,
                onTap: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DialogButton extends StatefulWidget {
  const _DialogButton({
    required this.keyId,
    required this.label,
    required this.color,
    required this.textColor,
    required this.onTap,
    this.autofocus = false,
  });

  final String keyId;
  final String label;
  final Color color;
  final Color textColor;
  final VoidCallback? onTap;
  final bool autofocus;

  @override
  State<_DialogButton> createState() => _DialogButtonState();
}

class _DialogButtonState extends State<_DialogButton> {
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final s = (MediaQuery.sizeOf(context).width / AethGeometry.refWidth).clamp(0.8, 1.4);
    final on = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: FocusableActionDetector(
        enabled: on,
        autofocus: widget.autofocus,
        mouseCursor: on ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            widget.onTap?.call();
            return null;
          }),
        },
        child: GestureDetector(
          key: ValueKey(widget.keyId),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: 48 * s),
            padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 8 * s),
            decoration: BoxDecoration(
              color: on ? widget.color : widget.color.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(14 * s),
              border: Border.all(color: _focus ? AethColors.accent : Colors.transparent, width: 2),
            ),
            alignment: Alignment.center,
            child: Text(
              widget.label,
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'IRANYekanX', fontWeight: FontWeight.w700, fontSize: 13 * s, color: widget.textColor),
            ),
          ),
        ),
      ),
    );
  }
}

/// «Change port»: a checked number (1024–65535), a live hint when the
/// port looks busy on this computer, «Reset to 1443», Enter saves and Esc
/// / Cancel closes. Returns the port, or null.
class _TgpPortDialog extends StatefulWidget {
  const _TgpPortDialog({required this.current, required this.ownPort, required this.portBusy});

  final int current;
  final int ownPort;
  final Future<bool> Function(int port) portBusy;

  @override
  State<_TgpPortDialog> createState() => _TgpPortDialogState();
}

class _TgpPortDialogState extends State<_TgpPortDialog> {
  late final TextEditingController _text = TextEditingController(text: '${widget.current}');
  Timer? _debounce;
  int? _probed;
  bool? _busy;
  int _probeSeq = 0;

  int? get _port => TgProxyPortInput.parseUser(_text.text);

  @override
  void initState() {
    super.initState();
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _changed() {
    setState(() {
      _busy = null;
      _probed = null;
    });
    _debounce?.cancel();
    final p = _port;
    if (p == null || p == widget.ownPort) return;
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final seq = ++_probeSeq;
      bool busy;
      try {
        busy = await widget.portBusy(p);
      } catch (_) {
        return;
      }
      if (!mounted || seq != _probeSeq || _port != p) return;
      setState(() {
        _probed = p;
        _busy = busy;
      });
    });
  }

  void _reset() {
    _text.text = '${TgProxyPortInput.defaultPort}';
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
    _changed();
  }

  void _save() {
    final p = _port;
    if (p != null) Navigator.of(context).pop(p);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = (MediaQuery.sizeOf(context).width / AethGeometry.refWidth).clamp(0.8, 1.4);
    final p = _port;
    final invalid = _text.text.isNotEmpty && p == null;
    String? hint;
    Color hintColor = AethColors.textSecondary;
    String? hintKey;
    if (invalid) {
      hint = t.tgpPortInvalid;
      hintColor = AethColors.semanticError;
      hintKey = 'tgp-port-invalid';
    } else if (p != null && _probed == p && _busy == true) {
      hint = t.tgpPortBusy(p);
      hintColor = AethColors.semanticWarning;
      hintKey = 'tgp-port-busy';
    } else if (p != null && _probed == p && _busy == false) {
      hint = t.tgpPortFree(p);
      hintColor = AethColors.semanticSuccess;
      hintKey = 'tgp-port-free';
    } else {
      hint = t.tgpPortRange;
    }
    return Directionality(
      textDirection: appContentDirection(context),
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop()},
        child: Dialog(
          backgroundColor: Colors.transparent,
          child: Container(
            key: const ValueKey('tgp-port-dialog'),
            constraints: BoxConstraints(maxWidth: 380 * s),
            padding: EdgeInsets.all(20 * s),
            decoration: BoxDecoration(color: AethColors.cardDark, borderRadius: BorderRadius.circular(21 * s)),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    t.tgpPortDialogTitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: FontWeight.w700,
                      fontSize: 16 * s,
                      color: AethColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 6 * s),
                  Text(
                    t.tgpPortDialogBody,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 12 * s, height: 1.6, color: AethColors.textSecondary),
                  ),
                  SizedBox(height: 16 * s),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: TextField(
                      key: const ValueKey('tgp-port-field'),
                      controller: _text,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      maxLength: 5,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) => _changed(),
                      onSubmitted: (_) => _save(),
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 22 * s,
                        fontWeight: FontWeight.w700,
                        color: AethColors.textPrimary,
                      ),
                      cursorColor: AethColors.accent,
                      decoration: InputDecoration(
                        counterText: '',
                        filled: true,
                        fillColor: AethColors.sheetDescCard,
                        hintText: '${TgProxyPortInput.defaultPort}',
                        semanticCounterText: '',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14 * s),
                          borderSide: BorderSide(color: AethColors.hairline),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14 * s),
                          borderSide: BorderSide(color: invalid ? AethColors.semanticError : AethColors.hairline),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14 * s),
                          borderSide: BorderSide(color: invalid ? AethColors.semanticError : AethColors.accent, width: 2),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: 8 * s),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      hint,
                      key: hintKey == null ? const ValueKey('tgp-port-hint') : ValueKey(hintKey),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 11.5 * s, height: 1.5, color: hintColor),
                    ),
                  ),
                  if (p != TgProxyPortInput.defaultPort) ...[
                    SizedBox(height: 4 * s),
                    Center(
                      child: TextButton.icon(
                        key: const ValueKey('tgp-port-reset-dialog'),
                        onPressed: _reset,
                        icon: const Icon(Icons.restart_alt_rounded, size: 16),
                        label: Text(
                          t.tgpPortReset(TgProxyPortInput.defaultPort),
                          style: TextStyle(fontFamily: 'IRANYekanX', fontSize: 12 * s, fontWeight: FontWeight.w600),
                        ),
                        style: TextButton.styleFrom(foregroundColor: AethColors.accent, minimumSize: const Size(0, 44)),
                      ),
                    ),
                  ],
                  SizedBox(height: 14 * s),
                  _DialogButton(
                    keyId: 'tgp-port-save',
                    label: t.tgpSave,
                    color: AethColors.accentConnected,
                    textColor: AethColors.onAccent,
                    onTap: p == null ? null : _save,
                  ),
                  SizedBox(height: 10 * s),
                  _DialogButton(
                    keyId: 'tgp-port-cancel',
                    label: t.tgpCancel,
                    color: AethColors.sheetDescCard,
                    textColor: AethColors.textPrimary,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
