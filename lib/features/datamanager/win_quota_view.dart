/// Smart Data Manager — the Windows «Quotas» view (S3.5).
///
/// A desktop page, not the Android screen: one status strip that says what
/// AETHONE can really do right now (enforcement, data quality, path,
/// coverage), the usage of the period with its quality, the limits as live
/// cards with the reason behind every decision, the enforcement switches
/// (all OFF by default) and the recent history. Every figure keeps the
/// quality the native side gave it: «at least» stays «at least», an
/// unmeasured rule says so and is never shown as 0.
///
/// Telegram Proxy (Windows): the engine tags the proxy's app entry with
/// `"kind":"telegram-proxy"`. That entry is pinned as its own card at the
/// top (Telegram icon, «Local service» badge — never mistaken for a VPN
/// protocol or an ordinary app), with its usage, its limits, threshold
/// warnings, the blocked state and the release actions. The same limit
/// dialog is reachable from the proxy's own page ([showWinLimitEditor]).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../analytics/traffic_client.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../connection/telegram_proxy_client.dart';
import '../../connection/telegram_proxy_health.dart';
import '../../core/visible_periodic.dart';
import '../../datamanager/sdm_win_client.dart';
import '../../l10n/app_strings.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import '../settings/telegram_proxy_look.dart';

class WinQuotaView extends StatefulWidget {
  const WinQuotaView({super.key, this.client, this.tgProxy, this.onOpenTgProxy});

  final SdmWinClient? client;

  /// Opens the Telegram Proxy settings page from its card (null = the card
  /// offers no link).
  final VoidCallback? onOpenTgProxy;

  /// The Telegram Proxy client (its SDM app id); null = the app's own.
  final TelegramProxyClient? tgProxy;

  /// The SDM kind of the Telegram Proxy's app entry.
  static const String tgProxyKind = 'telegram-proxy';

  /// Whether an sdmQuotaState / sdmOverview app entry is the Telegram Proxy.
  static bool isTgProxyEntry(Map<String, dynamic> e) => e['kind'] == tgProxyKind;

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
    // S3.8 selective enforcement
    'enfNoScope': ['Enforcement on — no app is allowed to be blocked yet (choose it on its Block limit)',
      'اعمال روشن — هنوز اجازهٔ مسدودسازی هیچ برنامه‌ای داده نشده (روی سهمیهٔ مسدودکنندهٔ آن انتخاب کنید)'],
    'scopeTile': ['Allow AETHONE to block this app', 'اجازهٔ مسدودسازی این برنامه'],
    'scopeOn': ['When this limit is reached, new connections of this app are refused (if blocking is on below).',
      'با رسیدن به این سقف، اتصال‌های جدید این برنامه رد می‌شوند (اگر مسدودسازی در پایین روشن باشد).'],
    'scopeOff': ['Off: this limit only warns. No app is ever blocked unless you allow it here.',
      'خاموش: این سهمیه فقط هشدار می‌دهد. هیچ برنامه‌ای بدون اجازهٔ شما در اینجا مسدود نمی‌شود.'],
    'edit': ['Edit', 'ویرایش'],
    'editLimit': ['Edit limit', 'ویرایش سهمیه'],
    'editResets': ['Changing the period or network starts counting again from now.',
      'تغییر دوره یا شبکه، شمارش را از همین لحظه از نو شروع می‌کند.'],
    'blockNeeds': ['A Block limit blocks only when blocking is on (below) AND you allow it for this app on its card.',
      'سهمیهٔ مسدودکننده فقط وقتی مسدود می‌کند که مسدودسازی (پایین) روشن باشد و روی کارت همین برنامه اجازه داده باشید.'],
    'badApp': ['Enter the full path of the program, e.g. C:\\Program Files\\App\\app.exe',
      'مسیر کامل برنامه را وارد کنید، مثلاً C:\\Program Files\\App\\app.exe'],
    'badLimit': ['Enter a limit greater than zero.', 'سقفی بزرگ‌تر از صفر وارد کنید.'],
    'releasedUntil': ['Released until', 'آزاد تا'],
    'endRelease': ['End release', 'پایان آزادسازی'],
    'qualityHelp': ['«at least» = AETHONE missed part of the traffic (for example while it was closed): the real use may be higher, never lower. A limit is never blocked on a guess.',
      '«دست‌کم» یعنی بخشی از ترافیک دیده نشده (مثلاً وقتی ایتن بسته بوده): مصرف واقعی ممکن است بیشتر باشد، نه کمتر. هیچ سهمیه‌ای بر اساس حدس مسدود نمی‌شود.'],
    'gapHelp': ['Measuring is interrupted right now (AETHONE was closed, the network changed or the measuring service stopped). Limits only warn until it is back; a block already verified may be kept.',
      'اندازه‌گیری الان قطع است (ایتن بسته بوده، شبکه عوض شده یا سرویس اندازه‌گیری متوقف شده). تا برگشتن آن سهمیه‌ها فقط هشدار می‌دهند؛ Block تأییدشدهٔ قبلی ممکن است حفظ شود.'],
    'errapp': ['That is not a full program path.', 'این مسیر کامل یک برنامه نیست.'],
    'errd5-not-approved': ['Not available: IPv6 per-app decisions are not approved yet.', 'در دسترس نیست: تصمیم IPv6 به تفکیک برنامه هنوز تأیید نشده.'],
    'errd6-not-approved': ['Not available: ending open connections is not approved yet.', 'در دسترس نیست: قطع اتصال‌های باز هنوز تأیید نشده.'],
    'enfVpnOff': ['Enforcement on — not active: VPN off', 'اعمال روشن — غیرفعال: VPN خاموش است'],
    'enfReconnect': ['Enforcement on — not active yet: reconnect the VPN', 'اعمال روشن — هنوز فعال نیست: VPN را دوباره وصل کنید'],
    'enfTun': ['Enforcing (TUN): new connections of an allowed app over its limit are refused; open ones continue',
      'در حال اعمال (TUN): اتصال‌های جدید برنامهٔ مجاز عبورکرده از سقف رد می‌شوند؛ اتصال‌های باز ادامه می‌یابند'],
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
    'datalower-bound': ['Measuring: partial — figures are «at least»', 'اندازه‌گیری: ناقص — ارقام «دست‌کم» هستند'],
    'datagap': ['Measuring: gap', 'اندازه‌گیری: وقفه'],
    'datadegraded': ['History lost — no new blocks', 'تاریخچه از دست رفته — Block جدید نه'],
    'pathtun': ['Mode: TUN (every app)', 'حالت: TUN (همهٔ برنامه‌ها)'],
    'pathproxy': ['Mode: System Proxy (apps that use it)', 'حالت: System Proxy (برنامه‌های پیرو آن)'],
    'pathoff': ['VPN off — nothing enforceable', 'VPN خاموش — اعمال ممکن نیست'],
    'v6yes': ['IPv6 decided per app', 'IPv6 به تفکیک برنامه'],
    'v6no': ['IPv6 connections are never blocked (partial)', 'اتصال‌های IPv6 هرگز مسدود نمی‌شوند (ناقص)'],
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
    'advDesc': ['Off by default. Blocks only an app you allowed on its Block limit, only its new connections, only while AETHONE is connected. Turning it on is not the same as enforcing: the status above says what really runs.',
      'به‌طور پیش‌فرض خاموش. فقط برنامه‌ای که روی سهمیهٔ مسدودکننده‌اش اجازه داده‌اید، فقط اتصال‌های جدید و فقط وقتی ایتن وصل است. روشن بودن کلید یعنی اعمال واقعی نیست: نوار وضعیت بالا می‌گوید واقعاً چه اجرا می‌شود.'],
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
    // S3.8: states, periods, networks and history in plain words
    'stOK': ['OK', 'عادی'],
    'stWARN': ['Warning', 'هشدار'],
    'stNEAR': ['Near the limit', 'نزدیک سقف'],
    'stOVER': ['Over the limit', 'بیش از سقف'],
    'stBLOCKED': ['Blocked', 'مسدود'],
    'stWOULD': ['Would block', 'مسدود می‌شد'],
    'stRELEASED': ['Released', 'آزادشده'],
    'stPAUSED': ['Paused', 'متوقف'],
    'stDISABLED': ['Disabled', 'غیرفعال'],
    'stEXPIRED': ['Ended', 'پایان‌یافته'],
    'stUNMEASURED': ['Not measured', 'اندازه‌گیری نشده'],
    'pDAILY': ['Daily', 'روزانه'],
    'pWEEKLY': ['Weekly', 'هفتگی'],
    'pMONTHLY': ['Monthly', 'ماهانه'],
    'pBILLING': ['Billing cycle', 'دورهٔ صورت‌حساب'],
    'pCUSTOM': ['Custom', 'سفارشی'],
    'nANY': ['Any network', 'هر شبکه'],
    'nWIFI': ['Wi-Fi', 'Wi-Fi'],
    'nETHERNET': ['Ethernet', 'اترنت'],
    'nCELLULAR': ['Mobile', 'موبایل'],
    'cANY': ['Any', 'همه'],
    'cMETERED': ['Metered', 'Metered'],
    'cUNMETERED': ['Unmetered', 'Unmetered'],
    'hrule-added': ['limit added', 'سهمیه افزوده شد'],
    'hrule-changed': ['limit changed', 'سهمیه تغییر کرد'],
    'hrule-deleted': ['limit deleted', 'سهمیه حذف شد'],
    'hrule-enabled': ['limit enabled', 'سهمیه فعال شد'],
    'hrule-disabled': ['limit disabled', 'سهمیه غیرفعال شد'],
    'hrule-paused': ['limit paused', 'سهمیه متوقف شد'],
    'hgrant': ['released', 'آزاد شد'],
    'hgrant-cancelled': ['release ended', 'آزادسازی پایان یافت'],
    'hexempt': ['exemptions changed', 'معافیت‌ها تغییر کرد'],
    'hscope': ['apps allowed to be blocked changed', 'برنامه‌های مجاز به مسدودسازی تغییر کرد'],
    'hswitches': ['settings changed', 'تنظیمات تغییر کرد'],
    'hblock-start': ['blocked', 'مسدود شد'],
    'hblock-end': ['block ended', 'مسدودی پایان یافت'],
    'hunenforced': ['over the limit, not measured — warned only', 'عبور از سقف بدون اندازه‌گیری — فقط هشدار'],
    'hverdict-held': ['block kept while measuring is interrupted', 'مسدودی هنگام قطع اندازه‌گیری حفظ شد'],
    'hverdict-dropped': ['verified overage ended', 'عبور تأییدشده پایان یافت'],
    'halert': ['alert', 'هشدار'],
  };

  /// a key's wording, or [fallback] when there is none (never a raw key
  /// for a value the engine may add later)
  String gOr(String k, String fallback) => _t.containsKey(k) ? g(k) : fallback;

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
    'not-in-scope': ['blocking is not allowed for this app (your choice) — warns only', 'مسدودسازی این برنامه مجاز نیست (انتخاب شما) — فقط هشدار'],
    'reserved-app': ['no known app — never blocked', 'برنامهٔ نامشخص — هرگز'],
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

  /// Telegram Proxy: its SDM app id as the runner answered it (fetched once)
  String? _tgpAppId;
  bool _tgpAsked = false;

  /// Telegram Proxy: its runner status (the card names the state the way
  /// the proxy's page does); null = not read / not answered
  TgProxyStatus? _tgpStatus;

  /// the proxy's health from the 5-s reads (the page's rule: traffic, not
  /// the flapping client flag)
  final TgProxyHealth _tgpHealth = TgProxyHealth();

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
      await _askTgpAppId();
      final tgpStatus = await _readTgpStatus();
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
        _tgpStatus = tgpStatus;
        if (tgpStatus != null) _tgpHealth.observe(tgpStatus, DateTime.now());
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

  TelegramProxyClient get _tgp => widget.tgProxy ?? TelegramProxyClient.instance;

  // Telegram Proxy: the runner's id for it, asked once; a runner without
  // the method (or a failure) leaves only the kind tags to find it
  Future<void> _askTgpAppId() async {
    if (_tgpAsked || !_tgp.supported) return;
    _tgpAsked = true;
    try {
      _tgpAppId = await _tgp.sdmAppId();
    } catch (e) {
      debugPrint('WinQuota: no Telegram Proxy app id: $e');
    }
  }

  // the proxy's state for its card; a runner without it shows no chip
  Future<TgProxyStatus?> _readTgpStatus() async {
    if (!_tgp.supported) return null;
    try {
      return await _tgp.status();
    } catch (e) {
      return null;
    }
  }

  List<Map<String, dynamic>> get _ovApps => [
        for (final a in (((_ov['overview'] as Map?)?['apps'] as List?) ?? const []))
          if (a is Map) a.cast<String, dynamic>(),
      ];

  /// The Telegram Proxy's app id: the engine's kind tag first (state, then
  /// overview), then the id the runner answered. null = not known.
  String? _tgpId(SdmQuotaState? st) {
    for (final a in [...?st?.apps, ..._ovApps]) {
      if (WinQuotaView.isTgProxyEntry(a)) {
        final id = a['app'];
        if (id is String && id.isNotEmpty) return id;
      }
    }
    final id = _tgpAppId;
    return id == null || id.isEmpty ? null : id;
  }

  bool _isTgp(String app) => app.isNotEmpty && app == _tgpId(_st);

  /// The display name of an app (the Telegram Proxy by its own name).
  String _name(String app) => _isTgp(app) ? AppStrings.of(context).tgpTitle : _label(app);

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
    final tgp = _tgpId(st);
    final t = AppStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _statusStrip(s, st),
        // Telegram Proxy: pinned above every app, its own card + its limits
        if (tgp != null) ...[
          const SubSectionGap.cardToHeading(),
          SubSectionHeading(icon: AppAssets.iconSend3, title: t.tgpTitle, subtitle: t.tgpCardDesc),
          const SubSectionGap.headingToCard(),
          _tgpCard(s, t, st, tgp),
          for (final r in st.rules)
            if (r['app'] == tgp) ...[const SizedBox(height: 10), _ruleCard(s, st, r)],
        ],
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
          if (data == 'gap' || data == 'lower-bound') ...[
            const SizedBox(height: 8),
            Text(s.g(data == 'gap' ? 'gapHelp' : 'qualityHelp'),
                style: TextStyle(color: AethColors.textSecondary, fontSize: 12)),
          ],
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
      case SdmEnforcement.noScope:
        return _pill(s.g('enfNoScope'), AethColors.textSecondary);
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
    final tgp = !reserved && _isTgp(app);
    return InkWell(
      key: tgp ? const ValueKey('win-quota-tgp-row') : null,
      onTap: reserved ? null : () => unawaited(_editRule(s, app: app)),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          if (tgp) ...[
            SvgGlyph(asset: AppAssets.iconSend3, size: 16, color: AethColors.accent),
            const SizedBox(width: 6),
          ],
          Expanded(
            flex: 4,
            child: Text(reserved ? app.substring(1) : _name(app),
                overflow: TextOverflow.ellipsis, style: TextStyle(color: AethColors.textPrimary)),
          ),
          if (tgp) ...[
            _badge(AppStrings.of(context).tgpBadge),
            const SizedBox(width: 8),
          ],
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
    final tgp = _tgpId(st);
    // the Telegram Proxy's limits sit in its pinned card above
    final rules = [for (final r in st.rules) if (tgp == null || r['app'] != tgp) r];
    if (rules.isEmpty) {
      out.add(SubSectionCard(child: Text(s.g('noLimits'), style: TextStyle(color: AethColors.textSecondary))));
    }
    for (final r in rules) {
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
    final releasedUntil = (status['releasedUntil'] as num?)?.toInt() ?? 0;
    final ruleGrants = [for (final g in st.grants) if (g['rule'] == id) g];
    final allowed = st.inScope(app);
    final tgp = _isTgp(app);
    final t = AppStrings.of(context);
    // Telegram Proxy: the highest alert threshold the use has crossed
    int? crossed;
    if (tgp && q != 'none' && lim > 0) {
      final pct = used * 100 / lim;
      for (final x in (r['thresholds'] as List? ?? const [80, 100])) {
        if (x is num && pct >= x && (crossed == null || x > crossed)) crossed = x.toInt();
      }
    }
    // S3.8: the state in plain words (an unknown future state stays as sent)
    final stateText = blocked ? s.g('stBLOCKED') : (would ? s.g('stWOULD') : s.gOr('st$state', state));
    final scopeText = '${s.gOr('p${r['period']}', '${r['period']}')} · ${isBlock ? s.g('block') : s.g('notify')}'
        '${r['net'] != 'ANY' ? ' · ${s.gOr('n${r['net']}', '${r['net']}')}' : ''}'
        '${r['cost'] != 'ANY' ? ' · ${s.gOr('c${r['cost']}', '${r['cost']}')}' : ''}';
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            if (tgp) ...[
              SvgGlyph(asset: AppAssets.iconSend3, size: 18, color: AethColors.accent),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(_name(app),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AethColors.textPrimary, fontWeight: FontWeight.w700, fontSize: 15)),
            ),
            if (tgp) ...[
              _badge(t.tgpBadge),
              const SizedBox(width: 8),
            ],
            _pill(scopeText, AethColors.textSecondary),
            const SizedBox(width: 8),
            _pill(stateText, color),
          ]),
          if (tgp && blocked) ...[
            const SizedBox(height: 8),
            Text(t.tgpBlockedDesc, key: const ValueKey('win-quota-tgp-blocked'), style: const TextStyle(color: _red, fontSize: 12.5)),
          ],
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
          if (crossed != null && !blocked)
            Text(t.tgpThreshold(crossed),
                key: const ValueKey('win-quota-tgp-threshold'), style: const TextStyle(color: _amber, fontSize: 12.5)),
          if (verifiedAt > 0) Text('✓ ${_when(verifiedAt)} · ${plan?['verifiedQuality'] ?? ''}',
              style: TextStyle(color: AethColors.textSecondary, fontSize: 12)),
          if ((status['depletionAt'] as num? ?? 0) > 0 && !blocked)
            Text('→ ${_when((status['depletionAt'] as num).toInt())}', style: TextStyle(color: AethColors.textSecondary, fontSize: 12)),
          for (final x in reasons) Text('• $x', style: TextStyle(color: AethColors.textSecondary, fontSize: 12.5)),
          if (releasedUntil > 0)
            Text('${s.g('releasedUntil')} ${_when(releasedUntil)}', style: TextStyle(color: AethColors.textSecondary, fontSize: 12.5)),
          // S3.8 selective enforcement: the user's explicit, per-app choice
          if (isBlock) ...[
            const SizedBox(height: 6),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                key: ValueKey('scope-$id'),
                contentPadding: EdgeInsets.zero,
                value: allowed,
                onChanged: _busy ? null : (v) => unawaited(_setAllowed(st, app, v)),
                title: Text(s.g('scopeTile'), style: TextStyle(color: AethColors.textPrimary)),
                subtitle: Text(s.g(allowed ? 'scopeOn' : 'scopeOff'),
                    style: TextStyle(color: AethColors.textSecondary, fontSize: 12)),
              ),
            ),
          ],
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
            for (final g in ruleGrants)
              TextButton(
                  onPressed: _busy ? null : () => unawaited(_run(() => _c.cancelGrant((g['id'] as num).toInt()))),
                  child: Text(s.g('endRelease'))),
            TextButton(onPressed: _busy ? null : () => unawaited(_editRule(s, app: app, rule: r)), child: Text(s.g('edit'))),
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

  // S3.8: allow / stop allowing one app to be blocked; the whole scope is
  // sent and only the engine's answer changes the view
  Future<void> _setAllowed(SdmQuotaState st, String app, bool on) {
    final next = {...st.scope};
    if (on) {
      next.add(app);
    } else {
      next.remove(app);
    }
    return _run(() => _c.setScope(next.toList()..sort()));
  }

  Widget _history() => SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final e in _hist)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  '${_when((e['at'] as num?)?.toInt() ?? 0)}  ${_S.of(context).gOr('h${e['kind']}', '${e['kind']}')}  ${(e['app'] as String? ?? '').isEmpty ? '' : _name(e['app'] as String)}  ${e['detail'] ?? ''}',
                  style: TextStyle(color: AethColors.textSecondary, fontSize: 12.5),
                ),
              ),
          ],
        ),
      );

  // S3.8: add a limit, or edit [rule] in place (same id; its thresholds,
  // enabled state and period anchors are kept). The dialog owns its text
  // controllers (S3.8 fix: they were disposed while the closing dialog
  // still built its TextFields — «used after being disposed»).
  // Telegram Proxy: its app is fixed and shown by name, and a Block limit
  // made for it also allows it to be blocked (the user's explicit act).
  Future<void> _editRule(_S s, {String app = '', Map<String, dynamic>? rule}) async {
    final tgp = _isTgp(app);
    final op = await _askLimit(
      context,
      s,
      _c,
      app: app,
      rule: rule,
      appLabel: tgp ? AppStrings.of(context).tgpTitle : null,
      scopeOnBlock: tgp,
    );
    if (op == null || !mounted) return;
    await _run(op);
  }

  // ---- Telegram Proxy -------------------------------------------------------

  Widget _badge(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AethColors.accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text, style: TextStyle(color: AethColors.accent, fontSize: 11, fontWeight: FontWeight.w700)),
      );

  Widget _tgpCard(_S s, AppStrings t, SdmQuotaState st, String app) {
    Map<String, dynamic>? entry;
    for (final a in _ovApps) {
      if (a['app'] == app) entry = a;
    }
    final o = (_ov['overview'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final measured = ((o['total'] as Map?)?['quality'] ?? 'none') != 'none';
    final u = (entry?['usage'] as Map?)?.cast<String, dynamic>();
    // no entry while the period is measured = nothing used yet (0), never
    // «not measured»
    final has = u != null && u['quality'] != 'none';
    String b(String k) => has ? _bytes((u[k] as num?) ?? 0) : (measured ? _bytes(0) : s.g('notMeasured'));
    final total = has ? _fig(s, u) : b('total');
    final hasRule = st.rules.any((r) => r['app'] == app);
    final blocked = st.planFor(app)?['block'] == true;
    final ps = _tgpStatus;
    final look = ps == null ? null : tgProxyChipLook(t, _tgpHealth.chipAt(DateTime.now()));
    final open = widget.onOpenTgProxy;
    return SubSectionCard(
      child: Column(
        key: const ValueKey('win-quota-tgp-card'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: (look?.color ?? AethColors.accent).withValues(alpha: 0.16), shape: BoxShape.circle),
              child: SvgGlyph(asset: AppAssets.iconSend3, size: 18, color: look?.color ?? AethColors.accent),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(t.tgpTitle,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AethColors.textPrimary, fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 4),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  _badge(t.tgpBadge),
                  // the proxy's own state, worded as on its page; the
                  // quota's «blocked» only when the runner says nothing
                  if (look != null)
                    TgProxyStateChip(key: const ValueKey('win-quota-tgp-state'), label: look.label, color: look.color)
                  else if (blocked)
                    _pill(s.g('stBLOCKED'), _red),
                ]),
              ]),
            ),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 6, children: [
            _pill('↑ ${t.tgpSent} · ${b('up')}', AethColors.textSecondary),
            _pill('↓ ${t.tgpReceived} · ${b('down')}', AethColors.textSecondary),
            _pill('${t.tgpTotal} · $total', AethColors.accent),
          ]),
          if (!hasRule) ...[
            const SizedBox(height: 10),
            Text(t.tgpNoLimit, style: TextStyle(color: AethColors.textSecondary, fontSize: 12.5)),
          ],
          if (!hasRule || open != null) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, children: [
              if (!hasRule)
                OutlinedButton.icon(
                  key: const ValueKey('win-quota-tgp-set-limit'),
                  onPressed: _busy ? null : () => unawaited(_editRule(s, app: app)),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(t.tgpSetLimit),
                ),
              if (open != null)
                TextButton.icon(
                  key: const ValueKey('win-quota-tgp-open'),
                  onPressed: open,
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: Text(t.tgpOpenSettings),
                ),
            ]),
          ],
        ],
      ),
    );
  }
}

/// Asks for a limit (new, or [rule] edited in place) and returns the change
/// to run, or null when the dialog was cancelled or the entry was bad (the
/// reason is said). [appLabel] fixes the app and shows it by that name;
/// [scopeOnBlock] also allows the app to be blocked when the limit blocks.
Future<Future<SdmQuotaState> Function()?> _askLimit(
  BuildContext context,
  _S s,
  SdmWinClient c, {
  String app = '',
  Map<String, dynamic>? rule,
  String? appLabel,
  bool scopeOnBlock = false,
}) async {
  final editing = rule != null;
  final v = await showDialog<_LimitInput>(
    context: context,
    builder: (ctx) => _LimitDialog(s: s, app: app, rule: rule, appLabel: appLabel),
  );
  if (v == null || !context.mounted) return null;
  void say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  // a bad entry says why instead of silently doing nothing
  if (v.path.isEmpty || !RegExp(r'^[A-Za-z]:\\').hasMatch(v.path)) {
    say(s.g('badApp'));
    return null;
  }
  final n = v.amount;
  if (n == null || !n.isFinite || n <= 0) {
    say(s.g('badLimit'));
    return null;
  }
  final bytes = (n * (v.unit == 'GB' ? 1024 * 1024 * 1024 : 1024 * 1024)).round();
  return () async {
    var st = await c.upsertRule(
      id: editing ? rule['id'] as String : 'w${DateTime.now().millisecondsSinceEpoch}',
      app: v.path,
      limitBytes: bytes,
      period: v.period,
      net: v.net,
      cost: v.cost,
      action: v.action,
      enabled: editing ? rule['enabled'] == true : true,
      thresholds: editing
          ? [for (final t in (rule['thresholds'] as List? ?? const [80, 100])) if (t is num) t.toInt()]
          : const [80, 100],
      startDay: (rule?['startDay'] as num?)?.toInt(),
      weekStart: (rule?['weekStart'] as num?)?.toInt(),
      customFrom: (rule?['customFrom'] as num?)?.toInt(),
      customTo: (rule?['customTo'] as num?)?.toInt(),
    );
    if (scopeOnBlock && v.action == 'BLOCK' && !st.inScope(v.path)) {
      st = await c.setScope(({...st.scope, v.path}.toList())..sort());
    }
    return st;
  };
}

/// Telegram Proxy page → the SAME limit dialog and flow as the Limits view,
/// for one fixed app ([app], shown as [appLabel]). Editing passes [rule].
/// A Block limit made here also allows the app to be blocked (sdmSetScope),
/// the user's explicit act. Returns the engine's new state, or null when
/// nothing was changed (cancelled, bad entry, or the engine refused — the
/// reason is shown as a snack bar).
Future<SdmQuotaState?> showWinLimitEditor(
  BuildContext context, {
  required SdmWinClient client,
  required String app,
  String? appLabel,
  Map<String, dynamic>? rule,
  bool scopeOnBlock = true,
}) async {
  final s = _S.of(context);
  final op = await _askLimit(context, s, client, app: app, rule: rule, appLabel: appLabel, scopeOnBlock: scopeOnBlock);
  if (op == null) return null;
  try {
    return await op();
  } on SdmChannelError catch (e) {
    if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(s.err(e))));
    return null;
  }
}

/// what the limit dialog returns (raw; validated by the caller)
class _LimitInput {
  const _LimitInput(this.path, this.amount, this.unit, this.period, this.net, this.cost, this.action);
  final String path, unit, period, net, cost, action;
  final double? amount;
}

class _LimitDialog extends StatefulWidget {
  const _LimitDialog({required this.s, required this.app, this.rule, this.appLabel});
  final _S s;
  final String app;
  final Map<String, dynamic>? rule;

  /// a fixed app shown by this name (Telegram Proxy) instead of its path
  final String? appLabel;

  @override
  State<_LimitDialog> createState() => _LimitDialogState();
}

class _LimitDialogState extends State<_LimitDialog> {
  late final TextEditingController _app;
  late final TextEditingController _lim;
  late String _unit, _period, _net, _cost, _action;

  static String _num(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  void initState() {
    super.initState();
    final r = widget.rule;
    final limit0 = (r?['limit'] as num?)?.toInt() ?? 0;
    final gb0 = limit0 > 0 && limit0 % (1024 * 1024 * 1024) == 0;
    _unit = r != null && !gb0 ? 'MB' : 'GB';
    _app = TextEditingController(text: r != null ? r['app'] as String? ?? '' : widget.app);
    _lim = TextEditingController(text: r != null ? _num(limit0 / (_unit == 'GB' ? 1024 * 1024 * 1024 : 1024 * 1024)) : '1');
    _period = r?['period'] as String? ?? 'DAILY';
    _net = r?['net'] as String? ?? 'ANY';
    _cost = r?['cost'] as String? ?? 'ANY';
    _action = r?['action'] as String? ?? 'NOTIFY';
  }

  @override
  void dispose() {
    _app.dispose();
    _lim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final editing = widget.rule != null;
    // a period this dialog cannot set (BILLING / CUSTOM) is kept as it is
    const settable = ['DAILY', 'WEEKLY', 'MONTHLY'];
    final periods = <(String, String)>[
      for (final p in settable) (p, s.g('p$p')),
      if (!settable.contains(_period)) (_period, s.gOr('p$_period', _period)),
    ];
    Widget dd(String label, String value, List<(String, String)> opts, ValueChanged<String> on) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(children: [
            Expanded(child: Text(label)),
            DropdownButton<String>(
              value: value,
              items: [for (final o in opts) DropdownMenuItem<String>(value: o.$1, child: Text(o.$2))],
              onChanged: (v) {
                if (v != null) setState(() => on(v));
              },
            ),
          ]),
        );
    return AlertDialog(
      title: Text(s.g(editing ? 'editLimit' : 'addLimit')),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (widget.appLabel != null)
              InputDecorator(
                decoration: InputDecoration(labelText: s.g('app')),
                child: Text(widget.appLabel!, key: const ValueKey('limit-app-label')),
              )
            else
              TextField(controller: _app, readOnly: editing, decoration: InputDecoration(labelText: s.g('app'))),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _lim,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: s.g('limit')),
                ),
              ),
              const SizedBox(width: 12),
              DropdownButton<String>(
                value: _unit,
                items: const [
                  DropdownMenuItem(value: 'MB', child: Text('MB')),
                  DropdownMenuItem(value: 'GB', child: Text('GB')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _unit = v);
                },
              ),
            ]),
            dd(s.g('period'), _period, periods, (v) => _period = v),
            dd(s.g('network'), _net, [for (final n in const ['ANY', 'WIFI', 'ETHERNET', 'CELLULAR']) (n, s.g('n$n'))],
                (v) => _net = v),
            dd(s.g('cost'), _cost, [for (final c in const ['ANY', 'METERED', 'UNMETERED']) (c, s.g('c$c'))],
                (v) => _cost = v),
            dd(s.g('action'), _action, [('NOTIFY', s.g('notify')), ('BLOCK', s.g('block'))], (v) => _action = v),
            if (_action == 'BLOCK')
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(s.g('blockNeeds'), style: const TextStyle(fontSize: 12)),
              ),
            if (editing)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(s.g('editResets'), style: const TextStyle(fontSize: 12)),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.g('cancel'))),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_LimitInput(
            _app.text.trim(),
            double.tryParse(_lim.text.trim().replaceAll(',', '.')),
            _unit,
            _period,
            _net,
            _cost,
            _action,
          )),
          child: Text(s.g('save')),
        ),
      ],
    );
  }
}
