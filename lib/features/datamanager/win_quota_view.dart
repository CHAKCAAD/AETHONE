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
import '../../datamanager/sdm_win_input.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import '../settings/add_app_button.dart';
import '../settings/app_icon_image.dart';
import '../../connection/app_catalog.dart';
import '../../connection/app_tunnel.dart';
import '../analytics/traffic_analytics_page.dart' show AppIconBox;
import '../../core/app_message.dart';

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
    // S3.8 selective enforcement
    'enfNoScope': [
      'Enforcement on — no app is allowed to be blocked yet (choose it on its Block limit)',
      'اعمال روشن — هنوز اجازهٔ مسدودسازی هیچ برنامه‌ای داده نشده (روی سهمیهٔ مسدودکنندهٔ آن انتخاب کنید)',
    ],
    'scopeTile': ['Allow AETHONE to block this app', 'اجازهٔ مسدودسازی این برنامه'],
    'scopeOn': [
      'When this limit is reached, new connections of this app are refused (if blocking is on below).',
      'با رسیدن به این سقف، اتصال‌های جدید این برنامه رد می‌شوند (اگر مسدودسازی در پایین روشن باشد).',
    ],
    'scopeOff': [
      'Off: this limit only warns. No app is ever blocked unless you allow it here.',
      'خاموش: این سهمیه فقط هشدار می‌دهد. هیچ برنامه‌ای بدون اجازهٔ شما در اینجا مسدود نمی‌شود.',
    ],
    'edit': ['Edit', 'ویرایش'],
    'editLimit': ['Edit limit', 'ویرایش سهمیه'],
    'editResets': [
      'Changing the period or network starts counting again from now.',
      'تغییر دوره یا شبکه، شمارش را از همین لحظه از نو شروع می‌کند.',
    ],
    'blockNeeds': [
      'A Block limit blocks only when blocking is on (below) AND you allow it for this app on its card.',
      'سهمیهٔ مسدودکننده فقط وقتی مسدود می‌کند که مسدودسازی (پایین) روشن باشد و روی کارت همین برنامه اجازه داده باشید.',
    ],
    'badApp': [
      'Enter the full path of the program, e.g. C:\\Program Files\\App\\app.exe',
      'مسیر کامل برنامه را وارد کنید، مثلاً C:\\Program Files\\App\\app.exe',
    ],
    'badLimit': ['Enter a limit greater than zero.', 'سقفی بزرگ‌تر از صفر وارد کنید.'],
    // S3.11 item 1 — the Android-style editor and list
    'badBig': ['That limit is too large (at most 1 PB).', 'این سقف خیلی بزرگ است (حداکثر ۱ پتابایت).'],
    'howMuch': ['How much', 'چه مقدار'],
    'appLimits': ['App limits', 'سهمیهٔ برنامه‌ها'],
    'appLimitsDesc': [
      'Each limit counts one program, per period and network.',
      'هر سهمیه مصرف یک برنامه را در یک دوره و شبکه می‌شمارد.',
    ],
    'notifyDesc': [
      'Shows a message when the app reaches 80% and 100% of its limit (a Windows notification while AETHONE is in the tray).',
      'وقتی برنامه به ۸۰٪ و ۱۰۰٪ سقف برسد پیام نشان داده می‌شود (وقتی ایتن در سینی است، اعلان ویندوز).',
    ],
    'program': ['Program', 'برنامه'],
    'reached': ['reached', 'رسید به'],
    'errreserved-app': ['That is not a program AETHONE can count.', 'این برنامه‌ای نیست که ایتن بتواند بشمارد.'],
    'errlimit': ['Enter a limit greater than zero.', 'سقفی بزرگ‌تر از صفر وارد کنید.'],
    'errperiod': ['That period is not supported.', 'این دوره پشتیبانی نمی‌شود.'],
    'releasedUntil': ['Released until', 'آزاد تا'],
    'endRelease': ['End release', 'پایان آزادسازی'],
    'qualityHelp': [
      '«at least» = AETHONE missed part of the traffic (for example while it was closed): the real use may be higher, never lower. A limit is never blocked on a guess.',
      '«دست‌کم» یعنی بخشی از ترافیک دیده نشده (مثلاً وقتی ایتن بسته بوده): مصرف واقعی ممکن است بیشتر باشد، نه کمتر. هیچ سهمیه‌ای بر اساس حدس مسدود نمی‌شود.',
    ],
    'gapHelp': [
      'Measuring is interrupted right now (AETHONE was closed, the network changed or the measuring service stopped). Limits only warn until it is back; a block already verified may be kept.',
      'اندازه‌گیری الان قطع است (ایتن بسته بوده، شبکه عوض شده یا سرویس اندازه‌گیری متوقف شده). تا برگشتن آن سهمیه‌ها فقط هشدار می‌دهند؛ Block تأییدشدهٔ قبلی ممکن است حفظ شود.',
    ],
    'errapp': ['That is not a full program path.', 'این مسیر کامل یک برنامه نیست.'],
    'errd5-not-approved': [
      'Not available: IPv6 per-app decisions are not approved yet.',
      'در دسترس نیست: تصمیم IPv6 به تفکیک برنامه هنوز تأیید نشده.',
    ],
    'errd6-not-approved': [
      'Not available: ending open connections is not approved yet.',
      'در دسترس نیست: قطع اتصال‌های باز هنوز تأیید نشده.',
    ],
    'enfVpnOff': ['Enforcement on — not active: VPN off', 'اعمال روشن — غیرفعال: VPN خاموش است'],
    'enfReconnect': [
      'Enforcement on — not active yet: reconnect the VPN',
      'اعمال روشن — هنوز فعال نیست: VPN را دوباره وصل کنید',
    ],
    'enfTun': [
      'Enforcing (TUN): new connections of an allowed app over its limit are refused; open ones continue',
      'در حال اعمال (TUN): اتصال‌های جدید برنامهٔ مجاز عبورکرده از سقف رد می‌شوند؛ اتصال‌های باز ادامه می‌یابند',
    ],
    'enfProxy': [
      'Enforcing (System Proxy): only apps that use the system proxy; open requests continue',
      'در حال اعمال (System Proxy): فقط برنامه‌های پیرو پراکسی سیستم؛ درخواست‌های باز ادامه می‌یابند',
    ],
    'ownerUnknown': [
      'connections with an unknown owner were let through (never blocked)',
      'اتصال با مالک نامعلوم عبور داده شد (هرگز مسدود نمی‌شود)',
    ],
    'delay': [
      'A limit is checked on measured figures, usually within a second or two of an allowed app reaching it (later while measuring is disrupted). The app can still go somewhat past its limit, and connections already open keep running — one long download can go well past it. It is never blocked on a guess.',
      'سهمیه با ارقام اندازه‌گیری‌شده بررسی می‌شود؛ معمولاً یکی دو ثانیه پس از رسیدن برنامهٔ مجاز به سقف (و دیرتر وقتی اندازه‌گیری مختل است). برنامه هنوز ممکن است کمی از سقف بگذرد و اتصال‌های باز ادامه می‌یابند — یک دانلود طولانی ممکن است خیلی بیشتر بگذرد. هیچ‌وقت بر اساس حدس مسدود نمی‌شود.',
    ],
    'notValidated': [
      'Not available yet — awaiting validation on real Windows',
      'هنوز در دسترس نیست — در انتظار آزمون روی ویندوز واقعی',
    ],
    'loadFailed': ['Could not read the quota state from the engine', 'خواندن وضعیت سهمیه از موتور ممکن نشد'],
    'retry': ['Retry', 'تلاش دوباره'],
    'errnot-running': [
      'The measuring service is not running — nothing was changed.',
      'سرویس اندازه‌گیری اجرا نمی‌شود — چیزی تغییر نکرد.',
    ],
    'errprotected-app': [
      'This app is protected (AETHONE or a Windows component) and cannot be blocked.',
      'این برنامه محافظت‌شده است (ایتن یا جزء ویندوز) و مسدود نمی‌شود.',
    ],
    'errduplicate-scope': [
      'A limit for this app, period and network already exists.',
      'برای این برنامه، دوره و شبکه قبلاً سهمیه تعریف شده است.',
    ],
    'errno-such-rule': [
      'That limit no longer exists — the list was refreshed.',
      'این سهمیه دیگر وجود ندارد — فهرست به‌روز شد.',
    ],
    'errgrant-refused': ['The release could not be granted.', 'آزادسازی پذیرفته نشد.'],
    'errchannel': ['The engine did not answer — nothing was changed.', 'موتور پاسخ نداد — چیزی تغییر نکرد.'],
    'errno-handler': ['This build has no quota support in its engine.', 'موتور این نسخه از سهمیه پشتیبانی نمی‌کند.'],
    'errbad-answer': [
      'The engine gave an unreadable answer — nothing is shown as done.',
      'پاسخ موتور خوانا نبود — چیزی انجام‌شده نمایش داده نمی‌شود.',
    ],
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
    'lost': [
      'The quota settings file was unreadable and was set aside; limits start empty.',
      'فایل تنظیمات سهمیه خوانا نبود و کنار گذاشته شد؛ سهمیه‌ها از نو شروع می‌شوند.',
    ],
    'usage': ['Usage', 'مصرف'],
    'day': ['Today', 'امروز'],
    'week': ['Week', 'هفته'],
    'month': ['Month', 'ماه'],
    'notMeasured': ['Not measured', 'اندازه‌گیری نشده'],
    'atLeast': ['at least', 'دست‌کم'],
    'projection': ['At this pace by period end', 'با این روند تا پایان دوره'],
    'unattributed': [
      'Some bytes have no known app — shown apart, never charged to an app.',
      'بخشی از ترافیک برنامهٔ مشخصی ندارد — جدا نمایش داده می‌شود و به هیچ برنامه‌ای نسبت داده نمی‌شود.',
    ],
    'limits': ['Limits', 'سهمیه‌ها'],
    'addLimit': ['Add a limit', 'افزودن سهمیه'],
    'noLimits': [
      'No limits yet. Pick an app above or add one.',
      'هنوز سهمیه‌ای نیست. یک برنامه را از بالا انتخاب کنید.',
    ],
    'of': ['of', 'از'],
    'p15': ['+15 min', '۱۵ دقیقه'],
    'p1h': ['+1 h', '۱ ساعت'],
    'pday': ['Rest of day', 'تا پایان روز'],
    'p500': ['+500 MB', '۵۰۰ مگابایت'],
    'disable': ['Disable', 'غیرفعال'],
    'enable': ['Enable', 'فعال'],
    'delete': ['Delete', 'حذف'],
    'advanced': ['Enforcement (advanced)', 'اعمال محدودیت (پیشرفته)'],
    'advDesc': [
      'Off by default. Blocks only an app you allowed on its Block limit, only its new connections, only while AETHONE is connected. Turning it on is not the same as enforcing: the status above says what really runs.',
      'به‌طور پیش‌فرض خاموش. فقط برنامه‌ای که روی سهمیهٔ مسدودکننده‌اش اجازه داده‌اید، فقط اتصال‌های جدید و فقط وقتی ایتن وصل است. روشن بودن کلید یعنی اعمال واقعی نیست: نوار وضعیت بالا می‌گوید واقعاً چه اجرا می‌شود.',
    ],
    'swEnforce': ['Block apps over their limit', 'مسدودسازی برنامه پس از سهمیه'],
    'swAtLeast': ['Block on an «at least» figure that reached the limit', 'Block با رقم «دست‌کم» که به سقف رسیده'],
    'swHold': ['Keep a verified block while measuring is interrupted', 'حفظ Block تأییدشده هنگام قطع اندازه‌گیری'],
    'swV6': ['Decide IPv6 connections per app (experimental)', 'تصمیم IPv6 به تفکیک برنامه (آزمایشی)'],
    'swFlows': ['End open connections of a blocked app (experimental)', 'قطع اتصال‌های باز برنامهٔ مسدود (آزمایشی)'],
    'history': ['History', 'تاریخچه'],
    'app': ['Application (full path)', 'برنامه (مسیر کامل)'],
    // S3.10 (items 3 + 6) — choose the program from the app list
    'chooseApp': ['Choose app…', 'انتخاب برنامه…'],
    'searchApps': ['Search apps', 'جست‌وجوی برنامه'],
    'noApps': ['No apps found', 'برنامه‌ای پیدا نشد'],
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
    'held-verdict': [
      'verified earlier; kept while measuring is weak',
      'قبلاً تأیید شده؛ هنگام ضعف اندازه‌گیری حفظ شده',
    ],
    'unmeasured-warn-only': ['not measured — warns only, never blocks', 'اندازه‌گیری نشده — فقط هشدار'],
    'lower-bound-not-allowed': ['«at least» may not block (setting)', '«دست‌کم» اجازهٔ Block ندارد'],
    'vpn-off': ['VPN off — cannot block', 'VPN خاموش — Block ممکن نیست'],
    'no-route-callback': ['reconnect to apply (TUN hook not installed)', 'برای اعمال دوباره وصل شوید'],
    'proxy-unaware': [
      'this app ignores the System Proxy — TUN mode covers it',
      'این برنامه System Proxy را دور می‌زند — حالت TUN',
    ],
    'ipv6-unowned': ['IPv6 connections not decided', 'اتصال‌های IPv6 تصمیم‌گیری نمی‌شوند'],
    'own-app': ['AETHONE itself — never blocked', 'خود ایتن — هرگز'],
    'critical-app': ['Windows component — never blocked', 'جزء ویندوز — هرگز'],
    'exempt': ['exempt', 'معاف'],
    'other-network': ['limit is for another network', 'سهمیه برای شبکهٔ دیگر'],
    'network-unknown': ['network unknown — not blocked', 'شبکه نامشخص — Block نه'],
    'enforcement-off': ['would block — enforcement is off', 'مسدود می‌شد — اعمال خاموش است'],
    'store-degraded': ['history lost — no new block', 'تاریخچه از دست رفته'],
    'not-in-scope': [
      'blocking is not allowed for this app (your choice) — warns only',
      'مسدودسازی این برنامه مجاز نیست (انتخاب شما) — فقط هشدار',
    ],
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
  // S3.11 item 1 — an LTR isolate: «100 MB» stays one token inside a
  // Persian (RTL) line instead of reading «MB 100»
  return '\u2066${v >= 100 || i == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)} ${u[i]}\u2069';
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

  void _say(String text) => AppMessage.show(context, text);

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
      unawaited(_load()); // show the engine's real state again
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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.g('loadFailed'),
              style: TextStyle(color: AethColors.textPrimary, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(s.err(SdmChannelError(_loadError!)), style: TextStyle(color: AethColors.textSecondary)),
            const SizedBox(height: 8),
            TextButton(onPressed: () => unawaited(_load()), child: Text(s.g('retry'))),
          ],
        ),
      );
    }
    if (st == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (!st.ready) {
      return SubSectionCard(
        child: Text(s.g('notRunning'), style: TextStyle(color: AethColors.textSecondary)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _statusStrip(s, st),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconGraphUp, title: s.g('usage')),
        const SubSectionGap.headingToCard(),
        _usage(s),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconShield1, title: s.g('appLimits'), subtitle: s.g('appLimitsDesc')),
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

  // S3.10 (item 3) — one quiet status line per fact (a coloured dot + the
  // words), the enforcement first and larger: the settings-card language
  // instead of a wall of pills. Same facts, same wording, same colours.
  Widget _dotLine(String text, Color c, {bool strong = false, Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: strong ? 6 : 5),
          child: Container(
            width: strong ? 9 : 7,
            height: strong ? 9 : 7,
            decoration: BoxDecoration(color: c, shape: BoxShape.circle),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: strong ? AethColors.textPrimary : AethColors.textSecondary,
              fontSize: strong ? 14 : 12.5,
              fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
              height: 1.45,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _statusStrip(_S s, SdmQuotaState st) {
    final ok = AethColors.accent;
    final data = st.dataState;
    final enf = _enforcementPill(s, st, ok);
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.g('status'),
            style: TextStyle(color: AethColors.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          _dotLine(enf.$1, enf.$2, strong: true, key: const ValueKey('win-quota-enforcement')),
          Divider(height: 18, color: AethColors.hairline),
          _dotLine(s.g('data$data'), data == 'ok' ? ok : (data == 'lower-bound' ? _amber : _red)),
          _dotLine(s.g('path${st.path}'), st.path == 'off' ? _amber : ok),
          if (st.path == 'tun') ...[
            _dotLine(
              st.coverage['ipv6'] == true ? s.g('v6yes') : s.g('v6no'),
              st.coverage['ipv6'] == true ? ok : _amber,
            ),
            _dotLine(
              st.coverage['openFlows'] == true ? s.g('flowsyes') : s.g('flowsno'),
              st.coverage['openFlows'] == true ? ok : AethColors.textSecondary,
            ),
          ],
          if (data == 'gap' || data == 'lower-bound') ...[
            const SizedBox(height: 6),
            Text(
              s.g(data == 'gap' ? 'gapHelp' : 'qualityHelp'),
              style: TextStyle(color: AethColors.textSecondary, fontSize: 12),
            ),
          ],
          if (st.enforce && st.ownerUnknown > 0) ...[
            const SizedBox(height: 6),
            Text(
              '${st.ownerUnknown} ${s.g('ownerUnknown')}',
              style: TextStyle(color: AethColors.textSecondary, fontSize: 12),
            ),
          ],
          if (_loadError != null) ...[
            const SizedBox(height: 6),
            Text(
              '${s.g('loadFailed')}: ${s.err(SdmChannelError(_loadError!))}',
              style: const TextStyle(color: _amber, fontSize: 12),
            ),
          ],
          if (st.configLost.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(s.g('lost'), style: const TextStyle(color: _red)),
          ],
        ],
      ),
    );
  }

  // S3.6: the enforcement as the engine really runs it (SdmEnforcement)
  (String, Color) _enforcementPill(_S s, SdmQuotaState st, Color ok) {
    switch (st.enforcement) {
      case SdmEnforcement.off:
        return (s.g('enfOff'), _amber);
      case SdmEnforcement.idle:
        return (s.g('enfIdle'), AethColors.textSecondary);
      case SdmEnforcement.noScope:
        return (s.g('enfNoScope'), AethColors.textSecondary);
      case SdmEnforcement.vpnOff:
        return (s.g('enfVpnOff'), _amber);
      case SdmEnforcement.reconnect:
        return (s.g('enfReconnect'), _amber);
      case SdmEnforcement.activeTun:
        return (s.g('enfTun'), ok);
      case SdmEnforcement.activeProxy:
        return (s.g('enfProxy'), ok);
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
          Text(
            _fig(s, total),
            style: TextStyle(color: AethColors.textPrimary, fontSize: 26, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            [
              for (final k in const ['wifi', 'ethernet', 'cellular'])
                if ((o[k] as Map?)?['total'] != null && ((o[k] as Map)['total'] as num) > 0)
                  '${k == 'wifi'
                      ? 'Wi-Fi'
                      : k == 'ethernet'
                      ? 'Ethernet'
                      : 'Mobile'} · ${_fig(s, (o[k] as Map).cast<String, dynamic>())}',
            ].join('   '),
            style: TextStyle(color: AethColors.textSecondary, fontSize: 12.5),
          ),
          if (proj != null && total?['quality'] != 'none') ...[
            const SizedBox(height: 8),
            Text(
              '${s.g('projection')}: ${_bytes(proj['end'] as num)}',
              style: TextStyle(color: AethColors.textSecondary),
            ),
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
      // S3.11 item 1 — an app that already has a limit opens THAT limit
      // (it used to open a blank «Add» form, which the engine then refused
      // as a duplicate of the existing daily / any-network limit)
      onTap: reserved
          ? null
          : () => unawaited(_editRule(s, app: app, rule: sdmRuleForApp(_st?.rules ?? const [], app))),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            // S3.10 (item 5) — the program's real icon
            AppIconBox(app: app, size: 26),
            const SizedBox(width: 10),
            Expanded(
              flex: 4,
              child: Text(
                reserved ? app.substring(1) : _label(app),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: AethColors.textPrimary),
              ),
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
            SizedBox(
              width: 120,
              child: Text(
                _fig(s, u),
                textAlign: TextAlign.end,
                style: TextStyle(color: AethColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // S3.11 item 1 — the limits in the ANDROID language: ONE card titled
  // «App limits», one row per limit (icon, name, state chip, «period ·
  // action · network · used of limit», the bar), the details that matter
  // under its row (reasons, releases, the per-app block permission) and the
  // row's own actions; «Add a limit» closes the card. Desktop: the actions
  // are plain buttons (mouse + keyboard focus), the rows keep 44 px targets,
  // and a wide window caps the card's reading width.
  List<Widget> _limits(_S s, SdmQuotaState st) {
    final out = <Widget>[];
    final rows = <Widget>[];
    for (final r in st.rules) {
      if (rows.isNotEmpty) rows.add(Divider(height: 20, color: AethColors.hairline));
      rows.add(_ruleRow(s, st, r));
    }
    out.add(
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (st.rules.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    Icon(Icons.data_usage_rounded, size: 28, color: AethColors.textSecondary.withValues(alpha: 0.5)),
                    const SizedBox(height: 8),
                    Text(
                      s.g('noLimits'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AethColors.textSecondary, fontSize: 12.5),
                    ),
                  ],
                ),
              )
            else
              ...rows,
            if (st.rules.any((r) => r['action'] == 'BLOCK'))
              Padding(padding: const EdgeInsets.only(top: 10), child: _note(s.g('delay'))),
            const SizedBox(height: 12),
            SettingActionButton(
              key: const ValueKey('win-quota-add'),
              label: s.g('addLimit'),
              onTap: () {
                if (!_busy) unawaited(_editRule(s));
              },
            ),
          ],
        ),
      ),
    );
    return out;
  }

  Widget _note(String text, {IconData icon = Icons.info_outline_rounded, Color? color}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(icon, size: 14, color: color ?? AethColors.textSecondary),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(text, style: TextStyle(color: color ?? AethColors.textSecondary, fontSize: 12, height: 1.5)),
      ),
    ],
  );

  Widget _ruleRow(_S s, SdmQuotaState st, Map<String, dynamic> r) {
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
    final enabled = r['enabled'] == true;
    final pctRaw = (q == 'none' || lim <= 0) ? null : used / lim * 100;
    final color = !enabled
        ? AethColors.textSecondary
        : blocked || (pctRaw != null && pctRaw >= 100)
        ? _red
        : (state == 'NEAR' || state == 'WARN' || would || (pctRaw != null && pctRaw >= 75))
        ? _amber
        : AethColors.accent;
    final fig = q == 'none' ? s.g('notMeasured') : '${q == 'at-least' ? '${s.g('atLeast')} ' : ''}${_bytes(used)}';
    final reasons = [for (final x in (plan?['reasons'] as List? ?? const [])) s.reason(x as String)];
    final isBlock = r['action'] == 'BLOCK';
    final verifiedAt = (plan?['verifiedAt'] as num?)?.toInt() ?? 0;
    final releasedUntil = (status['releasedUntil'] as num?)?.toInt() ?? 0;
    final ruleGrants = [
      for (final g in st.grants)
        if (g['rule'] == id) g,
    ];
    final allowed = st.inScope(app);
    final stateText = blocked ? s.g('stBLOCKED') : (would ? s.g('stWOULD') : s.gOr('st$state', state));
    final scopeText =
        '${s.gOr('p${r['period']}', '${r['period']}')} · ${isBlock ? s.g('block') : s.g('notify')}'
        '${r['net'] != 'ANY' ? ' · ${s.gOr('n${r['net']}', '${r['net']}')}' : ''}'
        '${r['cost'] != 'ANY' ? ' · ${s.gOr('c${r['cost']}', '${r['cost']}')}' : ''}';
    final pct = pctRaw?.clamp(0, 999).round();
    Widget act(String label, VoidCallback? on, {Color? color, Key? key, IconData? icon}) => TextButton.icon(
      key: key,
      onPressed: on,
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 36),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        foregroundColor: color ?? AethColors.accentInk,
      ),
      icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
    );
    final sub = TextStyle(color: AethColors.textSecondary, fontSize: 12, height: 1.45);
    return Column(
      key: ValueKey('win-quota-rule-$id'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // the row itself opens the editor (mouse, keyboard: Enter / Space)
        InkWell(
          onTap: _busy ? null : () => unawaited(_editRule(s, rule: r)),
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                AppIconBox(app: app, size: 34),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _label(app),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AethColors.textPrimary,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(child: _stateChip(stateText, color)),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(scopeText, maxLines: 1, overflow: TextOverflow.ellipsis, style: sub),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          value: pct == null ? s.g('notMeasured') : '$pct%',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: pctRaw == null ? 0 : (pctRaw / 100).clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: AethColors.textSecondary.withValues(alpha: 0.12),
              color: color,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                '$fig ${s.g('of')} ${_bytes(lim)}',
                style: TextStyle(color: AethColors.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
            if (pct != null) Text('$pct%', textDirection: TextDirection.ltr, style: sub),
          ],
        ),
        if (verifiedAt > 0) Text('✓ ${_when(verifiedAt)} · ${plan?['verifiedQuality'] ?? ''}', style: sub),
        if ((status['depletionAt'] as num? ?? 0) > 0 && !blocked)
          Text('→ ${_when((status['depletionAt'] as num).toInt())}', style: sub),
        for (final x in reasons) Text('• $x', style: sub),
        if (releasedUntil > 0) Text('${s.g('releasedUntil')} ${_when(releasedUntil)}', style: sub),
        // S3.8 selective enforcement: the user's explicit, per-app choice
        if (isBlock) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
            decoration: BoxDecoration(color: AethColors.sheetDescCard, borderRadius: BorderRadius.circular(12)),
            child: _switchRow(
              key: ValueKey('scope-$id'),
              title: s.g('scopeTile'),
              subtitle: s.g(allowed ? 'scopeOn' : 'scopeOff'),
              value: allowed,
              onChanged: _busy ? null : (v) => unawaited(_setAllowed(st, app, v)),
            ),
          ),
        ],
        const SizedBox(height: 4),
        Wrap(
          spacing: 2,
          runSpacing: 0,
          children: [
            if (blocked || would) ...[
              act(s.g('p15'), _busy ? null : () => unawaited(_run(() => _c.grant(id, 'release-15m')))),
              act(s.g('p1h'), _busy ? null : () => unawaited(_run(() => _c.grant(id, 'release-1h')))),
              act(s.g('pday'), _busy ? null : () => unawaited(_run(() => _c.grant(id, 'release-day')))),
              act(
                s.g('p500'),
                _busy ? null : () => unawaited(_run(() => _c.grant(id, 'extra', bytes: 500 * 1024 * 1024))),
              ),
            ],
            for (final g in ruleGrants)
              act(
                s.g('endRelease'),
                _busy ? null : () => unawaited(_run(() => _c.cancelGrant((g['id'] as num).toInt()))),
              ),
            act(s.g('edit'), _busy ? null : () => unawaited(_editRule(s, rule: r)), icon: Icons.edit_outlined),
            act(
              enabled ? s.g('disable') : s.g('enable'),
              _busy ? null : () => unawaited(_run(() => _c.setEnabled(id, !enabled))),
              color: AethColors.textSecondary,
              icon: enabled ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded,
            ),
            act(
              s.g('delete'),
              _busy ? null : () => unawaited(_run(() => _c.deleteRule(id))),
              color: _red,
              icon: Icons.delete_outline_rounded,
            ),
          ],
        ),
      ],
    );
  }

  // a state chip: dot + words (the state is never colour-only)
  Widget _stateChip(String text, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: AethColors.textPrimary, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );

  // S3.10 (items 3 + 4) — a switch row in the settings language: the title
  // (and its explanation) with the app's own AethSwitch; the whole row is
  // one control for a screen reader. [key] goes on the switch.
  Widget _switchRow({
    Key? key,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) => MergeSemantics(
    child: InkWell(
      onTap: onChanged == null ? null : () => onChanged(!value),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: onChanged == null ? AethColors.textSecondary : AethColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle, style: TextStyle(color: AethColors.textSecondary, fontSize: 12, height: 1.45)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            AethSwitch(key: key, value: value, onChanged: onChanged),
          ],
        ),
      ),
    ),
  );

  Widget _switches(_S s, SdmQuotaState st) {
    final w = st.switches;
    bool b(String k, bool d) => w[k] is bool ? w[k] as bool : d;
    // only the switch the user moved is sent; the engine keeps the others
    Future<void> apply({bool? enforce, bool? atLeast, bool? hold, bool? v6, bool? flows}) => _run(
      () => _c.setSwitches(
        enforce: enforce,
        atLeastMayBlock: atLeast,
        holdVerified: hold,
        ipv6Owner: v6,
        endOpenFlows: flows,
      ),
    );
    // D5 / D6 stay off until validated on real Windows: they can be turned
    // OFF here (if a config file has them on) but not on
    Widget tile(String k, bool v, ValueChanged<bool> on, {bool lockedOn = false}) => _switchRow(
      key: ValueKey('sw-$k'),
      title: s.g(k),
      subtitle: lockedOn && !v ? s.g('notValidated') : null,
      value: v,
      onChanged: _busy || (lockedOn && !v) ? null : on,
    );
    Widget gap() => Divider(height: 8, color: AethColors.hairline);
    return SubSectionCard(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            tile('swEnforce', b('enforce', false), (v) => unawaited(apply(enforce: v))),
            gap(),
            tile('swAtLeast', b('atLeastMayBlock', true), (v) => unawaited(apply(atLeast: v))),
            gap(),
            tile('swHold', b('holdVerified', true), (v) => unawaited(apply(hold: v))),
            gap(),
            tile('swV6', b('ipv6Owner', false), (v) => unawaited(apply(v6: v)), lockedOn: true),
            gap(),
            tile('swFlows', b('endOpenFlows', false), (v) => unawaited(apply(flows: v)), lockedOn: true),
          ],
        ),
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
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 118,
                  child: Text(
                    _when((e['at'] as num?)?.toInt() ?? 0),
                    textDirection: TextDirection.ltr,
                    style: TextStyle(color: AethColors.textSecondary, fontSize: 11.5),
                  ),
                ),
                Expanded(
                  child: Text(
                    '${_S.of(context).gOr('h${e['kind']}', '${e['kind']}')}  ${(e['app'] as String? ?? '').isEmpty ? '' : _label(e['app'] as String)}  ${e['detail'] ?? ''}',
                    style: TextStyle(color: AethColors.textPrimary, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  // S3.8: add a limit, or edit [rule] in place (same id; its thresholds,
  // enabled state and period anchors are kept). S3.11 item 1: the entry is
  // checked by the shared rules (sdm_win_input.dart) — a quoted / UNC /
  // forward-slash path, Persian digits and «٫» are accepted the way the
  // engine accepts them; an untouched amount keeps the exact saved bytes.
  Future<void> _editRule(_S s, {String app = '', Map<String, dynamic>? rule}) async {
    final editing = rule != null;
    final v = await showDialog<_LimitInput>(
      context: context,
      builder: (ctx) => _LimitDialog(s: s, app: app, rule: rule),
    );
    if (v == null || !mounted) return;
    final err = v.problem;
    if (err != null) {
      _say(s.g(err));
      return;
    }
    await _run(
      () => _c.upsertRule(
        id: editing ? rule['id'] as String : 'w${DateTime.now().millisecondsSinceEpoch}',
        app: v.path!,
        limitBytes: v.bytes!,
        period: v.period,
        net: v.net,
        cost: v.cost,
        action: v.action,
        enabled: editing ? rule['enabled'] == true : true,
        thresholds: editing
            ? [
                for (final t in (rule['thresholds'] as List? ?? const [80, 100]))
                  if (t is num) t.toInt(),
              ]
            : const [80, 100],
        startDay: (rule?['startDay'] as num?)?.toInt(),
        weekStart: (rule?['weekStart'] as num?)?.toInt(),
        customFrom: (rule?['customFrom'] as num?)?.toInt(),
        customTo: (rule?['customTo'] as num?)?.toInt(),
      ),
    );
  }
}

/// what the limit dialog returns: the checked values, or [problem] (the
/// string key of why it cannot be saved)
class _LimitInput {
  const _LimitInput({
    this.path,
    this.bytes,
    required this.period,
    required this.net,
    required this.cost,
    required this.action,
    this.problem,
  });
  final String? path;
  final int? bytes;
  final String period, net, cost, action;
  final String? problem;
}

/// S3.11 item 1 — the editor in the Android sheet's language, laid out for
/// a desktop: the program (pick from the list, or type / paste a path),
/// «How much» (number + MB/GB + one-click sizes), the period, the network,
/// metered, and what happens when the limit is reached (with what it
/// means). Enter saves from any field; Esc / Cancel closes.
class _LimitDialog extends StatefulWidget {
  const _LimitDialog({required this.s, required this.app, this.rule});
  final _S s;
  final String app;
  final Map<String, dynamic>? rule;

  @override
  State<_LimitDialog> createState() => _LimitDialogState();
}

class _LimitDialogState extends State<_LimitDialog> {
  late final TextEditingController _app;
  late final TextEditingController _lim;
  late String _unit, _period, _net, _cost, _action;
  late final String _limText0;
  late final String _unit0;
  int _limit0 = 0;

  static String _num(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

  static const _presets = [20, 50, 100, 200, 500, 1024]; // MB, like Android

  @override
  void initState() {
    super.initState();
    final r = widget.rule;
    _limit0 = (r?['limit'] as num?)?.toInt() ?? 0;
    final gb0 = _limit0 >= 1024 * 1024 * 1024 && _limit0 % (1024 * 1024 * 1024) == 0;
    _unit = r != null && !gb0 ? 'MB' : 'GB';
    _app = TextEditingController(text: r != null ? r['app'] as String? ?? '' : widget.app);
    _lim = TextEditingController(
      text: r != null ? _num(_limit0 / (_unit == 'GB' ? 1024 * 1024 * 1024 : 1024 * 1024)) : '1',
    );
    _limText0 = _lim.text;
    _unit0 = _unit;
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

  _LimitInput _result() {
    final path = sdmNormalizeAppPath(_app.text);
    // an amount the user did not touch keeps the exact saved bytes (the
    // field shows a rounded figure; saving it used to change the limit)
    final untouched = widget.rule != null && _lim.text == _limText0 && _unit == _unit0 && _limit0 > 0;
    final bytes = untouched ? _limit0 : sdmLimitBytes(_lim.text, _unit);
    String? problem;
    if (path == null) {
      problem = 'badApp';
    } else if (bytes == null) {
      final n = double.tryParse(sdmNormalizeNumber(_lim.text));
      problem = n != null && n > 0 && n.isFinite ? 'badBig' : 'badLimit';
    }
    return _LimitInput(
      path: path,
      bytes: bytes,
      period: _period,
      net: _net,
      cost: _cost,
      action: _action,
      problem: problem,
    );
  }

  void _save() => Navigator.of(context).pop(_result());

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
    Widget caption(String t) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(
        t,
        style: TextStyle(color: AethColors.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
    InputDecoration deco(String? hint) => InputDecoration(
      isDense: true,
      hintText: hint,
      filled: true,
      fillColor: AethColors.sheetDescCard,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
    );
    final appLabel = _app.text.trim().isEmpty ? null : _label(sdmNormalizeAppPath(_app.text) ?? _app.text.trim());
    return Dialog(
      backgroundColor: AethColors.bgScreen,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          // the fields scroll; Cancel / Save stay pinned at the bottom (a
          // short window never hides them)
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        s.g(editing ? 'editLimit' : 'addLimit'),
                        style: TextStyle(color: AethColors.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      caption(s.g('program')),
                      Row(
                        children: [
                          AppIconBox(app: sdmNormalizeAppPath(_app.text) ?? '', size: 30),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _app,
                              readOnly: editing,
                              textDirection: TextDirection.ltr,
                              onChanged: (_) => setState(() {}),
                              onSubmitted: (_) => _save(),
                              decoration: deco(s.g('app')),
                              style: TextStyle(color: AethColors.textPrimary, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                      if (appLabel != null)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 40, top: 4),
                          child: Text(
                            appLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: AethColors.textSecondary, fontSize: 12),
                          ),
                        ),
                      // S3.10 (items 3 + 6) — pick the program from the list (with
                      // «Add app…» for one the scan does not know)
                      if (!editing)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            key: const ValueKey('win-quota-choose-app'),
                            style: TextButton.styleFrom(minimumSize: const Size(44, 40)),
                            onPressed: () async {
                              final picked = await showDialog<InstalledApp>(
                                context: context,
                                builder: (_) => _AppChooser(s: s),
                              );
                              if (picked != null && mounted) setState(() => _app.text = picked.packageName);
                            },
                            icon: const Icon(Icons.apps_rounded, size: 18),
                            label: Text(s.g('chooseApp')),
                          ),
                        ),
                      caption(s.g('howMuch')),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('win-quota-amount'),
                              controller: _lim,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              textDirection: TextDirection.ltr,
                              onSubmitted: (_) => _save(),
                              onChanged: (_) => setState(() {}),
                              decoration: deco(s.g('limit')),
                              style: TextStyle(
                                color: AethColors.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 132,
                            child: SettingPills<String>(
                              keyId: 'wq-unit',
                              options: const [('MB', 'MB'), ('GB', 'GB')],
                              selected: _unit,
                              onSelect: (u) => setState(() => _unit = u),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final mb in _presets)
                            ActionChip(
                              key: ValueKey('wq-preset-$mb'),
                              label: Text(
                                mb >= 1024 ? '\u20661 GB\u2069' : '\u2066$mb MB\u2069',
                                style: TextStyle(
                                  color: AethColors.accentInk,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              backgroundColor: AethColors.accentContainer,
                              side: BorderSide(color: AethColors.accentBorder),
                              onPressed: () => setState(() {
                                _unit = mb >= 1024 ? 'GB' : 'MB';
                                _lim.text = mb >= 1024 ? '1' : '$mb';
                              }),
                            ),
                        ],
                      ),
                      caption(s.g('period')),
                      SettingPills<String>(
                        keyId: 'wq-period',
                        options: periods,
                        selected: _period,
                        onSelect: (v) => setState(() => _period = v),
                      ),
                      caption(s.g('network')),
                      SettingPills<String>(
                        keyId: 'wq-net',
                        options: [
                          for (final n in const ['ANY', 'WIFI', 'ETHERNET', 'CELLULAR']) (n, s.g('n$n')),
                        ],
                        selected: _net,
                        onSelect: (v) => setState(() => _net = v),
                      ),
                      caption(s.g('cost')),
                      SettingPills<String>(
                        keyId: 'wq-cost',
                        options: [
                          for (final c in const ['ANY', 'METERED', 'UNMETERED']) (c, s.g('c$c')),
                        ],
                        selected: _cost,
                        onSelect: (v) => setState(() => _cost = v),
                      ),
                      caption(s.g('action')),
                      SettingPills<String>(
                        keyId: 'wq-action',
                        options: [('NOTIFY', s.g('notify')), ('BLOCK', s.g('block'))],
                        selected: _action,
                        onSelect: (v) => setState(() => _action = v),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        s.g(_action == 'BLOCK' ? 'blockNeeds' : 'notifyDesc'),
                        style: TextStyle(color: AethColors.textSecondary, fontSize: 12, height: 1.5),
                      ),
                      if (editing)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            s.g('editResets'),
                            style: TextStyle(color: AethColors.textSecondary, fontSize: 12, height: 1.5),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(s.g('cancel')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('win-quota-save'),
                      style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
                      onPressed: _save,
                      child: Text(s.g('save')),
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

/// S3.10 (items 3 + 6) — the program list for a new limit: the scanned
/// apps (+ the user's own «Add app…» programs) with their real icons and a
/// search; «Add app…» picks one from disk. Returns the chosen app.
class _AppChooser extends StatefulWidget {
  const _AppChooser({required this.s});
  final _S s;

  @override
  State<_AppChooser> createState() => _AppChooserState();
}

class _AppChooserState extends State<_AppChooser> {
  List<InstalledApp>? _apps;
  String _q = '';

  @override
  void initState() {
    super.initState();
    AppCatalog.instance.apps().then(
      (a) {
        if (mounted) setState(() => _apps = a);
      },
      onError: (Object _) {
        if (mounted) setState(() => _apps = const []);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final q = _q.trim().toLowerCase();
    final rows = [
      for (final a in _apps ?? const <InstalledApp>[])
        if (q.isEmpty || a.label.toLowerCase().contains(q) || a.packageName.toLowerCase().contains(q)) a,
    ];
    return AlertDialog(
      title: Text(s.g('chooseApp')),
      content: SizedBox(
        width: 440,
        height: 420,
        child: Column(
          children: [
            TextField(
              key: const ValueKey('win-quota-app-search'),
              autofocus: true,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: s.g('searchApps')),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AddAppButton(onAdded: (a) => Navigator.of(context).pop(a)),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: _apps == null
                  ? const Center(child: CircularProgressIndicator())
                  : rows.isEmpty
                  ? Center(
                      child: Text(s.g('noApps'), style: TextStyle(color: AethColors.textSecondary)),
                    )
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (_, i) {
                        final a = rows[i];
                        return ListTile(
                          key: ValueKey('win-quota-app-${a.packageName}'),
                          dense: true,
                          leading: AppIconImage(packageName: a.packageName, label: a.label, size: 28),
                          title: Text(a.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            a.packageName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: TextDirection.ltr,
                          ),
                          onTap: () => Navigator.of(context).pop(a),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.g('cancel')))],
    );
  }
}
