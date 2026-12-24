/// Smart Data Manager — the Windows «Quotas» view (S3.5).
///
/// A desktop page, not the Android screen: one status strip that says what
/// AETHONE can really do right now (enforcement, data quality, path,
/// coverage), the usage of the period with its quality, the limits as live
/// cards with the reason behind every decision, the enforcement switches
/// (all OFF by default) and the recent history. Every figure keeps the
/// quality the native side gave it: «at least» stays «at least», an
/// unmeasured rule says so and is never shown as 0.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../analytics/traffic_client.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/visible_periodic.dart';
import '../../datamanager/sdm_win_client.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';

class WinQuotaView extends StatefulWidget {
  const WinQuotaView({super.key, this.client});

  final SdmWinClient? client;

  @override
  State<WinQuotaView> createState() => _WinQuotaViewState();
}

// ---- strings (en / fa) ---------------------------------------------------------
class _S {
  _S(this.fa);
  final bool fa;
  static _S of(BuildContext c) => _S(Localizations.maybeLocaleOf(c)?.languageCode == 'fa');

  static const _t = <String, List<String>>{
    'status': ['What AETHONE can do now', 'وضعیت فعلی اعمال سهمیه'],
    'enfOff': ['Enforcement off — limits only warn («would block»)', 'اعمال خاموش — فقط هشدار («مسدود می‌شد»)'],
    // S3.6: what the engine really does, never the switch alone
    'enfIdle': ['Enforcement on — no Block limit to enforce', 'اعمال روشن — سهمیهٔ مسدودکننده‌ای نیست'],
    'enfVpnOff': ['Enforcement on — not active: VPN off', 'اعمال روشن — غیرفعال: VPN خاموش است'],
    'enfReconnect': ['Enforcement on — not active yet: reconnect the VPN', 'اعمال روشن — هنوز فعال نیست: VPN را دوباره وصل کنید'],
    'enfTun': ['Enforcing (TUN): new connections of an app over its limit are refused',
      'در حال اعمال (TUN): اتصال‌های جدید برنامهٔ عبورکرده از سقف رد می‌شوند'],
    'enfProxy': ['Enforcing (System Proxy): only apps that use the system proxy; open requests continue',
      'در حال اعمال (System Proxy): فقط برنامه‌های پیرو پراکسی سیستم؛ درخواست‌های باز ادامه می‌یابند'],
    'ownerUnknown': ['connections with an unknown owner were let through (never blocked)',
      'اتصال با مالک نامعلوم عبور داده شد (هرگز مسدود نمی‌شود)'],
    'delay': ['A limit is checked on measured figures: about every 15 s, every 5 s near the cap. An app can pass its limit by what it downloads in that time — it is never blocked on a guess.',
      'سهمیه با ارقام اندازه‌گیری‌شده بررسی می‌شود: حدود هر ۱۵ ثانیه و نزدیک سقف هر ۵ ثانیه. برنامه ممکن است به اندازهٔ دانلود همین فاصله از سقف بگذرد — هیچ‌وقت بر اساس حدس مسدود نمی‌شود.'],
    'notValidated': ['Not available yet — awaiting validation on real Windows', 'هنوز در دسترس نیست — در انتظار آزمون روی ویندوز واقعی'],
    'loadFailed': ['Could not read the quota state from the engine', 'خواندن وضعیت سهمیه از موتور ممکن نشد'],
    'retry': ['Retry', 'تلاش دوباره'],
    'errnot-running': ['The measuring service is not running — nothing was changed.', 'سرویس اندازه‌گیری اجرا نمی‌شود — چیزی تغییر نکرد.'],
    'errprotected-app': ['This app is protected (AETHONE or a Windows component) and cannot be blocked.', 'این برنامه محافظت‌شده است (ایتن یا جزء ویندوز) و مسدود نمی‌شود.'],
    'errduplicate-scope': ['A limit for this app, period and network already exists.', 'برای این برنامه، دوره و شبکه قبلاً سهمیه تعریف شده است.'],
    'errno-such-rule': ['That limit no longer exists — the list was refreshed.', 'این سهمیه دیگر وجود ندارد — فهرست به‌روز شد.'],
    'errgrant-refused': ['The release could not be granted.', 'آزادسازی پذیرفته نشد.'],
    'errchannel': ['The engine did not answer — nothing was changed.', 'موتور پاسخ نداد — چیزی تغییر نکرد.'],
    'errno-handler': ['This build has no quota support in its engine.', 'موتور این نسخه از سهمیه پشتیبانی نمی‌کند.'],
    'errbad-answer': ['The engine gave an unreadable answer — nothing is shown as done.', 'پاسخ موتور خوانا نبود — چیزی انجام‌شده نمایش داده نمی‌شود.'],
    'errother': ['The change was not applied', 'تغییر اعمال نشد'],
    'dataok': ['Measuring: complete', 'اندازه‌گیری: کامل'],
    'datalower-bound': ['Measuring: at least (ETW off)', 'اندازه‌گیری: حداقلی (ETW خاموش)'],
    'datagap': ['Measuring: gap', 'اندازه‌گیری: وقفه'],
    'datadegraded': ['History lost — no new blocks', 'تاریخچه از دست رفته — Block جدید نه'],
    'pathtun': ['Path: TUN', 'مسیر: TUN'],
    'pathproxy': ['Path: System Proxy', 'مسیر: System Proxy'],
    'pathoff': ['VPN off — nothing enforceable', 'VPN خاموش — اعمال ممکن نیست'],
    'v6yes': ['IPv6 decided per app', 'IPv6 به تفکیک برنامه'],
    'v6no': ['IPv6 not decided (partial)', 'IPv6 تصمیم‌گیری نمی‌شود (ناقص)'],
    'flowsyes': ['Open connections are ended', 'اتصال‌های باز قطع می‌شوند'],
    'flowsno': ['New connections only', 'فقط اتصال‌های جدید'],
    'lost': ['The quota settings file was unreadable and was set aside; limits start empty.',
      'فایل تنظیمات سهمیه خوانا نبود و کنار گذاشته شد؛ سهمیه‌ها از نو شروع می‌شوند.'],
    'usage': ['Usage', 'مصرف'],
    'day': ['Today', 'امروز'],
    'week': ['Week', 'هفته'],
    'month': ['Month', 'ماه'],
    'notMeasured': ['Not measured', 'اندازه‌گیری نشده'],
    'atLeast': ['at least', 'دست‌کم'],
    'projection': ['At this pace by period end', 'با این روند تا پایان دوره'],
    'unattributed': ['Some bytes have no known app — shown apart, never charged to an app.',
      'بخشی از ترافیک برنامهٔ مشخصی ندارد — جدا نمایش داده می‌شود و به هیچ برنامه‌ای نسبت داده نمی‌شود.'],
    'limits': ['Limits', 'سهمیه‌ها'],
    'addLimit': ['Add a limit', 'افزودن سهمیه'],
    'noLimits': ['No limits yet. Pick an app above or add one.', 'هنوز سهمیه‌ای نیست. یک برنامه را از بالا انتخاب کنید.'],
    'of': ['of', 'از'],
    'p15': ['+15 min', '۱۵ دقیقه'],
    'p1h': ['+1 h', '۱ ساعت'],
    'pday': ['Rest of day', 'تا پایان روز'],
    'p500': ['+500 MB', '۵۰۰ مگابایت'],
    'disable': ['Disable', 'غیرفعال'],
    'enable': ['Enable', 'فعال'],
    'delete': ['Delete', 'حذف'],
    'advanced': ['Enforcement (advanced)', 'اعمال محدودیت (پیشرفته)'],
    'advDesc': ['Off by default. Blocks only the app a limit names, only its new connections, only on AETHONE\'s own path. Turning it on is not the same as enforcing: the status above says what really runs.',
      'به‌طور پیش‌فرض خاموش. فقط برنامهٔ همان سهمیه، فقط اتصال‌های جدید و فقط در مسیر خود ایتن. روشن بودن کلید یعنی اعمال واقعی نیست: نوار وضعیت بالا می‌گوید واقعاً چه اجرا می‌شود.'],
    'swEnforce': ['Block apps over their limit', 'مسدودسازی برنامه پس از سهمیه'],
    'swAtLeast': ['Block on an «at least» figure that reached the limit', 'Block با رقم «دست‌کم» که به سقف رسیده'],
    'swHold': ['Keep a verified block while measuring is interrupted', 'حفظ Block تأییدشده هنگام قطع اندازه‌گیری'],
    'swV6': ['Decide IPv6 connections per app (experimental)', 'تصمیم IPv6 به تفکیک برنامه (آزمایشی)'],
    'swFlows': ['End open connections of a blocked app (experimental)', 'قطع اتصال‌های باز برنامهٔ مسدود (آزمایشی)'],
    'history': ['History', 'تاریخچه'],
    'app': ['Application (full path)', 'برنامه (مسیر کامل)'],
    'limit': ['Limit', 'سقف'],
    'period': ['Period', 'دوره'],
    'network': ['Network', 'شبکه'],
    'cost': ['Metered', 'Metered'],
    'action': ['When reached', 'هنگام رسیدن'],
    'notify': ['Notify', 'هشدار'],
    'block': ['Block', 'مسدود'],
    'save': ['Save', 'ذخیره'],
    'cancel': ['Cancel', 'انصراف'],
    'notRunning': ['The measuring service is not running.', 'سرویس اندازه‌گیری در حال اجرا نیست.'],
  };

  String g(String k) {
    final v = _t[k];
    if (v == null) return k;
    return fa ? v[1] : v[0];
  }

  /// a readable message for an engine / channel failure (the code kept for
  /// diagnosis when it has no wording yet)
  String err(SdmChannelError e) => _t.containsKey('err${e.code}') ? g('err${e.code}') : '${g('errother')} (${e.code})';

  // plain words for the planner's reasons (sdm_policy.h)
  static const _r = <String, List<String>>{
    'verified-exact': ['over the limit (exact)', 'عبور از سقف (دقیق)'],
    'verified-at-least': ['over the limit (at least)', 'عبور از سقف (حداقلی)'],
    'held-verdict': ['verified earlier; kept while measuring is weak', 'قبلاً تأیید شده؛ هنگام ضعف اندازه‌گیری حفظ شده'],
    'unmeasured-warn-only': ['not measured — warns only, never blocks', 'اندازه‌گیری نشده — فقط هشدار'],
    'lower-bound-not-allowed': ['«at least» may not block (setting)', '«دست‌کم» اجازهٔ Block ندارد'],
    'vpn-off': ['VPN off — cannot block', 'VPN خاموش — Block ممکن نیست'],
    'no-route-callback': ['reconnect to apply (TUN hook not installed)', 'برای اعمال دوباره وصل شوید'],
    'proxy-unaware': ['this app ignores the System Proxy — TUN mode covers it', 'این برنامه System Proxy را دور می‌زند — حالت TUN'],
    'ipv6-unowned': ['IPv6 connections not decided', 'اتصال‌های IPv6 تصمیم‌گیری نمی‌شوند'],
    'own-app': ['AETHONE itself — never blocked', 'خود ایتن — هرگز'],
    'critical-app': ['Windows component — never blocked', 'جزء ویندوز — هرگز'],
    'exempt': ['exempt', 'معاف'],
    'other-network': ['limit is for another network', 'سهمیه برای شبکهٔ دیگر'],
    'network-unknown': ['network unknown — not blocked', 'شبکه نامشخص — Block نه'],
    'enforcement-off': ['would block — enforcement is off', 'مسدود می‌شد — اعمال خاموش است'],
    'store-degraded': ['history lost — no new block', 'تاریخچه از دست رفته'],
  };

  String reason(String k) {
    final v = _r[k];
    if (v == null) return k;
    return fa ? v[1] : v[0];
  }
}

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

String _label(String app) {
  final l = TrafficClient.instance.labelOf(app);
  if (l != null && l != app) return l;
  final i = app.lastIndexOf('\\');
  return i >= 0 ? app.substring(i + 1) : app;
}

String _when(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A524);

class _WinQuotaViewState extends State<WinQuotaView> {
  SdmWinClient get _c => widget.client ?? SdmWinClient.instance;

  SdmQuotaState? _st;
  String? _loadError;
  Map<String, dynamic> _ov = const {};
  List<Map<String, dynamic>> _hist = const [];
  String _period = 'day';
  bool _busy = false;
  VisiblePeriodic? _poll;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // the planner publishes every 5 s; the page follows while visible
    _poll = VisiblePeriodic(const Duration(seconds: 5), () => unawaited(_load()));
  }

  @override
  void dispose() {
    _poll?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_c.supported) return;
    try {
      final st = await _c.state();
      final ov = await _c.overview(_period);
      final h = await _c.history(limit: 15);
      final apps = <String>{
        for (final r in st.rules) r['app'] as String? ?? '',
        for (final a in ((ov['overview'] as Map?)?['apps'] as List? ?? const [])) (a as Map)['app'] as String? ?? '',
      }..remove('');
      // labels are cosmetic: a failure there never hides the engine state
      try {
        await TrafficClient.instance.resolveLabels(apps);
      } catch (e) {
        debugPrint('WinQuota: labels failed: $e');
      }
      if (!mounted) return;
      setState(() {
        _accept(st);
        _ov = ov;
        _hist = h;
        _loadError = null;
      });
    } on SdmChannelError catch (e) {
      debugPrint('WinQuota: load failed: $e');
      if (mounted) setState(() => _loadError = e.code);
    } catch (e) {
      debugPrint('WinQuota: load failed: $e');
      if (mounted) setState(() => _loadError = 'bad-answer');
    }
  }

  // S3.6: a poll that left before a change can answer after it — the older
  // state (lower generation) never overwrites the newer one
  void _accept(SdmQuotaState st) {
    final cur = _st;
    if (cur == null || !st.ready || !cur.ready || st.generation >= cur.generation) _st = st;
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _run(Future<SdmQuotaState> Function() op) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // the view changes ONLY from the engine's own answer (the new state)
      final st = await op();
      if (mounted) setState(() => _accept(st));
      unawaited(_load());
    } on SdmChannelError catch (e) {
      if (mounted) _say(_S.of(context).err(e));
      unawaited(_load());  // show the engine's real state again
    } catch (e) {
      debugPrint('WinQuota: change failed: $e');
      if (mounted) _say(_S.of(context).err(SdmChannelError('bad-answer', '$e')));
      unawaited(_load());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _S.of(context);
    final st = _st;
    if (!_c.supported) return const SizedBox.shrink();
    if (st == null && _loadError != null) {
      return SubSectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.g('loadFailed'), style: TextStyle(color: AethColors.textPrimary, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(s.err(SdmChannelError(_loadError!)), style: TextStyle(color: AethColors.textSecondary)),
          const SizedBox(height: 8),
          TextButton(onPressed: () => unawaited(_load()), child: Text(s.g('retry'))),
        ]),
      );
    }
    if (st == null) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    if (!st.ready) return SubSectionCard(child: Text(s.g('notRunning'), style: TextStyle(color: AethColors.textSecondary)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _statusStrip(s, st),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconGraphUp, title: s.g('usage')),
        const SubSectionGap.headingToCard(),
        _usage(s),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconShield1, title: s.g('limits')),
        const SubSectionGap.headingToCard(),
        ..._limits(s, st),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconWarning, title: s.g('advanced'), subtitle: s.g('advDesc')),
        const SubSectionGap.headingToCard(),
        _switches(s, st),
        if (_hist.isNotEmpty) ...[
          const SubSectionGap.cardToHeading(),
          SubSectionHeading(icon: AppAssets.iconActivity4, title: s.g('history')),
          const SubSectionGap.headingToCard(),
          _history(),
        ],
      ],
    );
  }

  Widget _pill(String text, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: c.withValues(alpha: 0.45)),
        ),
        child: Text(text, style: TextStyle(color: c, fontSize: 12.5, fontWeight: FontWeight.w600)),
      );

  Widget _statusStrip(_S s, SdmQuotaState st) {
    final ok = AethColors.accent;
    final data = st.dataState;
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(s.g('status'), style: TextStyle(color: AethColors.textPrimary, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _enforcementPill(s, st, ok),
            _pill(s.g('data$data'), data == 'ok' ? ok : (data == 'lower-bound' ? _amber : _red)),
            _pill(s.g('path${st.path}'), st.path == 'off' ? _amber : ok),
            if (st.path == 'tun') ...[
              _pill(st.coverage['ipv6'] == true ? s.g('v6yes') : s.g('v6no'), st.coverage['ipv6'] == true ? ok : _amber),
              _pill(st.coverage['openFlows'] == true ? s.g('flowsyes') : s.g('flowsno'),
                  st.coverage['openFlows'] == true ? ok : AethColors.textSecondary),
            ],
          ]),
          if (st.enforce && st.ownerUnknown > 0) ...[
            const SizedBox(height: 8),
            Text('${st.ownerUnknown} ${s.g('ownerUnknown')}', style: TextStyle(color: AethColors.textSecondary, fontSize: 12)),
          ],
          if (_loadError != null) ...[
            const SizedBox(height: 8),
            Text('${s.g('loadFailed')}: ${s.err(SdmChannelError(_loadError!))}', style: const TextStyle(color: _amber, fontSize: 12)),
          ],
          if (st.configLost.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(s.g('lost'), style: const TextStyle(color: _red)),
          ],
        ],
      ),
    );
  }

  // S3.6: the enforcement as the engine really runs it (SdmEnforcement)
  Widget _enforcementPill(_S s, SdmQuotaState st, Color ok) {
    switch (st.enforcement) {
      case SdmEnforcement.off:
        return _pill(s.g('enfOff'), _amber);
      case SdmEnforcement.idle:
        return _pill(s.g('enfIdle'), AethColors.textSecondary);
      case SdmEnforcement.vpnOff:
        return _pill(s.g('enfVpnOff'), _amber);
      case SdmEnforcement.reconnect:
        return _pill(s.g('enfReconnect'), _amber);
      case SdmEnforcement.activeTun:
        return _pill(s.g('enfTun'), ok);
      case SdmEnforcement.activeProxy:
        return _pill(s.g('enfProxy'), ok);
    }
  }

  // a usage figure with its quality, never upgraded
  String _fig(_S s, Map<String, dynamic>? u) {
    if (u == null || u['quality'] == 'none' || u['total'] == null) return s.g('notMeasured');
    final t = _bytes(u['total'] as num);
    return u['quality'] == 'at-least' ? '${s.g('atLeast')} $t' : t;
  }

  Widget _usage(_S s) {
    final o = (_ov['overview'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final total = (o['total'] as Map?)?.cast<String, dynamic>();
    final apps = [for (final a in (o['apps'] as List? ?? const [])) (a as Map).cast<String, dynamic>()];
    final top = (total?['total'] as num?)?.toDouble() ?? 0;
    final proj = (o['projection'] as Map?)?.cast<String, dynamic>();
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingSegmented<String>(
            keyId: 'win-quota-period',
            options: [('day', s.g('day')), ('week', s.g('week')), ('month', s.g('month'))],
            selected: _period,
            onSelect: (p) {
              setState(() => _period = p);
              unawaited(_load());
            },
          ),
          const SizedBox(height: 14),
          Text(_fig(s, total), style: TextStyle(color: AethColors.textPrimary, fontSize: 26, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final k in const ['wifi', 'ethernet', 'cellular'])
              if ((o[k] as Map?)?['total'] != null && ((o[k] as Map)['total'] as num) > 0)
                _pill('${k == 'wifi' ? 'Wi-Fi' : k == 'ethernet' ? 'Ethernet' : 'Mobile'} · ${_fig(s, (o[k] as Map).cast<String, dynamic>())}',
                    AethColors.textSecondary),
          ]),
          if (proj != null && total?['quality'] != 'none') ...[
            const SizedBox(height: 8),
            Text('${s.g('projection')}: ${_bytes(proj['end'] as num)}', style: TextStyle(color: AethColors.textSecondary)),
          ],
          if (o['hasUnattributed'] == true) ...[
            const SizedBox(height: 8),
            Text(s.g('unattributed'), style: TextStyle(color: AethColors.textSecondary, fontSize: 12)),
          ],
          const SizedBox(height: 12),
          for (final a in apps.take(10)) _appRow(s, a, top),
        ],
      ),
    );
  }

  Widget _appRow(_S s, Map<String, dynamic> a, double top) {
    final app = a['app'] as String? ?? '';
    final u = (a['usage'] as Map?)?.cast<String, dynamic>();
    final v = (u?['total'] as num?)?.toDouble() ?? 0;
    final reserved = app.startsWith('~');
    return InkWell(
      onTap: reserved ? null : () => unawaited(_editRule(s, app: app)),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(
            flex: 4,
            child: Text(reserved ? app.substring(1) : _label(app),
                overflow: TextOverflow.ellipsis, style: TextStyle(color: AethColors.textPrimary)),
          ),
          Expanded(
            flex: 5,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: top <= 0 ? 0 : (v / top).clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: AethColors.textSecondary.withValues(alpha: 0.12),
                color: reserved ? AethColors.textSecondary : AethColors.accent,
              ),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(width: 120, child: Text(_fig(s, u), textAlign: TextAlign.end, style: TextStyle(color: AethColors.textSecondary))),
        ]),
      ),
    );
  }

  List<Widget> _limits(_S s, SdmQuotaState st) {
    final out = <Widget>[];
    if (st.rules.isEmpty) {
      out.add(SubSectionCard(child: Text(s.g('noLimits'), style: TextStyle(color: AethColors.textSecondary))));
    }
    for (final r in st.rules) {
      out.add(_ruleCard(s, st, r));
      out.add(const SizedBox(height: 10));
    }
    if (st.rules.any((r) => r['action'] == 'BLOCK')) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(s.g('delay'), style: TextStyle(color: AethColors.textSecondary, fontSize: 12)),
      ));
    }
    out.add(Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton.icon(
        onPressed: _busy ? null : () => unawaited(_editRule(s)),
        icon: const Icon(Icons.add, size: 18),
        label: Text(s.g('addLimit')),
      ),
    ));
    return out;
  }

  Widget _ruleCard(_S s, SdmQuotaState st, Map<String, dynamic> r) {
    final id = r['id'] as String? ?? '';
    final app = r['app'] as String? ?? '';
    final status = (r['status'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final plan = st.planFor(app);
    final used = (status['used'] as num?)?.toDouble() ?? 0;
    final lim = (status['effLimit'] as num?)?.toDouble() ?? (r['limit'] as num?)?.toDouble() ?? 0;
    final q = status['quality'] as String? ?? 'none';
    final state = status['state'] as String? ?? '';
    final blocked = plan?['block'] == true;
    final would = plan?['wouldBlock'] == true && !blocked;
    final color = blocked ? _red : (state == 'NEAR' || state == 'WARN' || would) ? _amber : AethColors.accent;
    final fig = q == 'none' ? s.g('notMeasured') : '${q == 'at-least' ? '${s.g('atLeast')} ' : ''}${_bytes(used)}';
    final reasons = [for (final x in (plan?['reasons'] as List? ?? const [])) s.reason(x as String)];
    final enabled = r['enabled'] == true;
    final isBlock = r['action'] == 'BLOCK';
    final verifiedAt = (plan?['verifiedAt'] as num?)?.toInt() ?? 0;
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(_label(app),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AethColors.textPrimary, fontWeight: FontWeight.w700, fontSize: 15)),
            ),
            _pill('${r['period']} · ${isBlock ? s.g('block') : s.g('notify')}${r['net'] != 'ANY' ? ' · ${r['net']}' : ''}${r['cost'] != 'ANY' ? ' · ${r['cost']}' : ''}',
                AethColors.textSecondary),
            const SizedBox(width: 8),
            _pill(blocked ? 'BLOCKED' : (would ? 'WOULD BLOCK' : state), color),
          ]),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: (q == 'none' || lim <= 0) ? 0 : (used / lim).clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: AethColors.textSecondary.withValues(alpha: 0.12),
              color: color,
            ),
          ),
          const SizedBox(height: 6),
          Text('$fig ${s.g('of')} ${_bytes(lim)}', style: TextStyle(color: AethColors.textSecondary)),
          if (verifiedAt > 0) Text('✓ ${_when(verifiedAt)} · ${plan?['verifiedQuality'] ?? ''}',
              style: TextStyle(color: AethColors.textSecondary, fontSize: 12)),
          if ((status['depletionAt'] as num? ?? 0) > 0 && !blocked)
            Text('→ ${_when((status['depletionAt'] as num).toInt())}', style: TextStyle(color: AethColors.textSecondary, fontSize: 12)),
          for (final x in reasons) Text('• $x', style: TextStyle(color: AethColors.textSecondary, fontSize: 12.5)),
          const SizedBox(height: 6),
          Wrap(spacing: 4, children: [
            if (blocked || would) ...[
              TextButton(onPressed: _busy ? null : () => unawaited(_run(() => _c.grant(id, 'release-15m'))), child: Text(s.g('p15'))),
              TextButton(onPressed: _busy ? null : () => unawaited(_run(() => _c.grant(id, 'release-1h'))), child: Text(s.g('p1h'))),
              TextButton(onPressed: _busy ? null : () => unawaited(_run(() => _c.grant(id, 'release-day'))), child: Text(s.g('pday'))),
              TextButton(
                  onPressed: _busy ? null : () => unawaited(_run(() => _c.grant(id, 'extra', bytes: 500 * 1024 * 1024))),
                  child: Text(s.g('p500'))),
            ],
            TextButton(
                onPressed: _busy ? null : () => unawaited(_run(() => _c.setEnabled(id, !enabled))),
                child: Text(enabled ? s.g('disable') : s.g('enable'))),
            TextButton(onPressed: _busy ? null : () => unawaited(_run(() => _c.deleteRule(id))), child: Text(s.g('delete'))),
          ]),
        ],
      ),
    );
  }

  Widget _switches(_S s, SdmQuotaState st) {
    final w = st.switches;
    bool b(String k, bool d) => w[k] is bool ? w[k] as bool : d;
    // only the switch the user moved is sent; the engine keeps the others
    Future<void> apply({bool? enforce, bool? atLeast, bool? hold, bool? v6, bool? flows}) => _run(() => _c.setSwitches(
          enforce: enforce,
          atLeastMayBlock: atLeast,
          holdVerified: hold,
          ipv6Owner: v6,
          endOpenFlows: flows,
        ));
    // D5 / D6 stay off until validated on real Windows: they can be turned
    // OFF here (if a config file has them on) but not on
    Widget tile(String k, bool v, ValueChanged<bool> on, {bool lockedOn = false}) => SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: v,
          onChanged: _busy || (lockedOn && !v) ? null : on,
          title: Text(s.g(k), style: TextStyle(color: AethColors.textPrimary)),
          subtitle: lockedOn && !v
              ? Text(s.g('notValidated'), style: TextStyle(color: AethColors.textSecondary, fontSize: 12))
              : null,
        );
    // the tiles paint on their own transparent Material: the card's
    // background would otherwise hide their ink (ListTile asserts on it)
    return SubSectionCard(
      child: Material(
        type: MaterialType.transparency,
        child: Column(children: [
          tile('swEnforce', b('enforce', false), (v) => unawaited(apply(enforce: v))),
          tile('swAtLeast', b('atLeastMayBlock', true), (v) => unawaited(apply(atLeast: v))),
          tile('swHold', b('holdVerified', true), (v) => unawaited(apply(hold: v))),
          tile('swV6', b('ipv6Owner', false), (v) => unawaited(apply(v6: v)), lockedOn: true),
          tile('swFlows', b('endOpenFlows', false), (v) => unawaited(apply(flows: v)), lockedOn: true),
        ]),
      ),
    );
  }

  Widget _history() => SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final e in _hist)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  '${_when((e['at'] as num?)?.toInt() ?? 0)}  ${e['kind']}  ${(e['app'] as String? ?? '').isEmpty ? '' : _label(e['app'] as String)}  ${e['detail'] ?? ''}',
                  style: TextStyle(color: AethColors.textSecondary, fontSize: 12.5),
                ),
              ),
          ],
        ),
      );

  Future<void> _editRule(_S s, {String app = ''}) async {
    final appCtl = TextEditingController(text: app);
    final limCtl = TextEditingController(text: '1');
    var unit = 'GB';
    var period = 'DAILY';
    var net = 'ANY';
    var cost = 'ANY';
    var action = 'NOTIFY';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          Widget dd(String label, String value, List<(String, String)> opts, ValueChanged<String> on) => Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(children: [
                  Expanded(child: Text(label)),
                  DropdownButton<String>(
                    value: value,
                    items: [for (final o in opts) DropdownMenuItem<String>(value: o.$1, child: Text(o.$2))],
                    onChanged: (v) {
                      if (v != null) setD(() => on(v));
                    },
                  ),
                ]),
              );
          return AlertDialog(
            title: Text(s.g('addLimit')),
            content: SizedBox(
              width: 440,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: appCtl, decoration: InputDecoration(labelText: s.g('app'))),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: limCtl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: s.g('limit')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  DropdownButton<String>(
                    value: unit,
                    items: const [
                      DropdownMenuItem(value: 'MB', child: Text('MB')),
                      DropdownMenuItem(value: 'GB', child: Text('GB')),
                    ],
                    onChanged: (v) {
                      if (v != null) setD(() => unit = v);
                    },
                  ),
                ]),
                dd(s.g('period'), period, const [('DAILY', 'Daily'), ('WEEKLY', 'Weekly'), ('MONTHLY', 'Monthly')],
                    (v) => period = v),
                dd(s.g('network'), net, const [('ANY', 'Any'), ('WIFI', 'Wi-Fi'), ('ETHERNET', 'Ethernet'), ('CELLULAR', 'Mobile')],
                    (v) => net = v),
                dd(s.g('cost'), cost, const [('ANY', 'Any'), ('METERED', 'Metered'), ('UNMETERED', 'Unmetered')], (v) => cost = v),
                dd(s.g('action'), action, [('NOTIFY', s.g('notify')), ('BLOCK', s.g('block'))], (v) => action = v),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(s.g('cancel'))),
              FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(s.g('save'))),
            ],
          );
        },
      ),
    );
    final path = appCtl.text.trim();
    final n = double.tryParse(limCtl.text.trim().replaceAll(',', '.'));
    appCtl.dispose();
    limCtl.dispose();
    if (ok != true || path.isEmpty || n == null || n <= 0) return;
    final bytes = (n * (unit == 'GB' ? 1024 * 1024 * 1024 : 1024 * 1024)).round();
    await _run(() => _c.upsertRule(
          id: 'w${DateTime.now().millisecondsSinceEpoch}',
          app: path,
          limitBytes: bytes,
          period: period,
          net: net,
          cost: cost,
          action: action,
        ));
  }
}
