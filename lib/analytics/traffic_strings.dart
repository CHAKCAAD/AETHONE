/// Traffic Analytics strings. fa and en are complete; ru / zh / tk fall back
/// to en for this module until their tables are translated (tracked in
/// docs/traffic-analytics.md §10 — Not Implemented).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

class TrafficStrings {
  const TrafficStrings._(this._v);
  final Map<String, String> _v;

  static TrafficStrings of(BuildContext context) {
    final code = Localizations.maybeLocaleOf(context)?.languageCode ?? 'fa';
    return TrafficStrings._(_t[code] ?? _t['en']!);
  }

  static TrafficStrings forCode(String code) => TrafficStrings._(_t[code] ?? _t['en']!);

  String _g(String k) => _v[k] ?? _t['en']![k]!;

  String get title => _g('title');
  String get subtitle => _g('subtitle');
  String get rangeToday => _g('rangeToday');
  String get range24h => _g('range24h');
  String get range7d => _g('range7d');
  String get range30d => _g('range30d');
  String get rangeThisMonth => _g('rangeThisMonth');
  String get rangeLastMonth => _g('rangeLastMonth');
  String get rangeCustom => _g('rangeCustom');
  String get download => _g('download');
  String get upload => _g('upload');
  String get total => _g('total');
  String get avgSpeed => _g('avgSpeed');
  String get peakSpeed => _g('peakSpeed');
  String get usageOverTime => _g('usageOverTime');
  String get live => _g('live');
  String get liveOff => _g('liveOff');
  String get liveDisabled => _g('liveDisabled');
  String get activeApps => _g('activeApps');
  String get activeRoutes => _g('activeRoutes');
  String get openFlows => _g('openFlows');
  String get routes => _g('routes');
  String get apps => _g('apps');
  String get allApps => _g('allApps');
  String get searchApps => _g('searchApps');
  String get flows => _g('flows');
  String get appsUsing => _g('appsUsing');
  String get byRoute => _g('byRoute');
  String get byApp => _g('byApp');
  String get hourly => _g('hourly');
  String get daily => _g('daily');
  String get topDomains => _g('topDomains');
  String get compare => _g('compare');
  String get vsPrevious => _g('vsPrevious');
  String get notEnoughHistory => _g('notEnoughHistory');
  String get biggestChanges => _g('biggestChanges');
  String get noData => _g('noData');
  String get noDataBody => _g('noDataBody');
  String get unsupported => _g('unsupported');
  String get unattributed => _g('unattributed');
  // S3.11 item 10 — Windows names the owning PROGRAM (from its own
  // connection table / ETW), not Android: its own wording there
  String get unattributedHint =>
      _g(defaultTargetPlatform == TargetPlatform.windows ? 'unattributedHintWin' : 'unattributedHint');
  String get unmeasured => _g('unmeasured');
  String get unmeasuredHint => _g('unmeasuredHint');
  String get notMeasured => _g('notMeasured');
  String get coverage => _g('coverage');
  String get history => _g('history');
  // S3.11 item 10 — a Windows PC is not «this phone»
  String get historyDesc =>
      _g(defaultTargetPlatform == TargetPlatform.windows ? 'historyDescWin' : 'historyDesc');
  String get recordUsage => _g('recordUsage');
  String get recordUsageDesc => _g('recordUsageDesc');
  String get recordDomains => _g('recordDomains');
  String get recordDomainsDesc => _g('recordDomainsDesc');
  String get retention => _g('retention');
  String get forever => _g('forever');
  String get exportCsv => _g('exportCsv');
  String get exportJson => _g('exportJson');
  String get exported => _g('exported');
  String get exportFailed => _g('exportFailed');
  String get clearHistory => _g('clearHistory');
  String get clearConfirm => _g('clearConfirm');
  String get cancel => _g('cancel');
  String get clear => _g('clear');
  String get cleared => _g('cleared');
  String get appliesNextConnect => _g('appliesNextConnect');
  // S3.11 item 10 — Windows names programs, not Android versions
  String get android10 =>
      _g(defaultTargetPlatform == TargetPlatform.windows ? 'allUnattributedWin' : 'android10');
  String get loading => _g('loading');
  String get errorLoading => _g('errorLoading');
  String get otherApps => _g('otherApps');
  String get previous => _g('previous');
  String days(int n) => _g('days').replaceAll('{n}', '$n');
  String sinceFirst(String date) => _g('sinceFirst').replaceAll('{d}', date);

  static const Map<String, Map<String, String>> _t = {
    'fa': {
      'title': 'تحلیل ترافیک',
      'subtitle': 'مصرف واقعی هر برنامه و هر مسیر، از شمارنده‌های خود موتور تونل.',
      'rangeToday': 'امروز',
      'range24h': '۲۴ ساعت',
      'range7d': '۷ روز',
      'range30d': '۳۰ روز',
      'rangeThisMonth': 'این ماه',
      'rangeLastMonth': 'ماه قبل',
      'rangeCustom': 'دلخواه',
      'download': 'دانلود',
      'upload': 'آپلود',
      'total': 'مجموع',
      'avgSpeed': 'سرعت متوسط',
      'peakSpeed': 'بیشترین سرعت',
      'usageOverTime': 'مصرف در طول زمان',
      'live': 'زنده',
      'liveOff': 'تونل وصل نیست؛ سرعت زنده فقط هنگام اتصال نمایش داده می‌شود.',
      'liveDisabled': 'ثبت آمار خاموش است.',
      'activeApps': 'برنامه‌های فعال',
      'activeRoutes': 'مسیرهای فعال',
      'openFlows': 'اتصال باز',
      'routes': 'مسیرها',
      'apps': 'برنامه‌ها',
      'allApps': 'همه برنامه‌ها',
      'searchApps': 'جست‌وجوی برنامه',
      'flows': 'اتصال',
      'appsUsing': 'برنامه',
      'byRoute': 'به تفکیک مسیر',
      'byApp': 'به تفکیک برنامه',
      'hourly': 'ساعتی',
      'daily': 'روزانه',
      'topDomains': 'دامنه‌های پرمصرف',
      'compare': 'مقایسه',
      'vsPrevious': 'نسبت به دوره قبل',
      'notEnoughHistory': 'برای دوره قبل آمار کافی ثبت نشده؛ مقایسه نامشخص است.',
      'biggestChanges': 'بیشترین تغییر مصرف',
      'noData': 'هنوز مصرفی ثبت نشده',
      'noDataBody': 'آمار از اولین اتصال بعد از فعال‌شدن ثبت می‌شود.',
      'unsupported': 'تحلیل ترافیک فقط در نسخه اندروید در دسترس است.',
      'unattributed': 'نامشخص',
      'unattributedHint': 'اتصال‌هایی که اندروید صاحبشان را مشخص نکرد.',
      'unattributedHintWin': 'اتصال‌هایی که ویندوز برنامهٔ صاحبشان را مشخص نکرد.',
      'unmeasured': 'اندازه‌گیری‌نشده',
      'unmeasuredHint': 'بایت‌هایی که موتور جابه‌جا کرد اما شمارنده اتصال‌ها آن‌ها را ندید؛ مثل UDP و DNS یا قطع ناگهانی. این بایت‌ها در هیچ برنامه یا مسیری حساب نشده‌اند.',
      'notMeasured': 'اندازه‌گیری نشده',
      'coverage': 'پوشش اندازه‌گیری',
      'history': 'تاریخچه و خروجی',
      'historyDesc': 'نگهداری، پاک‌کردن و خروجی آمار. همه‌چیز فقط روی همین گوشی ذخیره می‌شود.',
      'historyDescWin': 'بازهٔ نگهداری، پاک‌کردن و خروجی گرفتن. همه‌چیز فقط روی همین رایانه می‌ماند.',
      'recordUsage': 'ثبت آمار مصرف',
      'recordUsageDesc': 'شمارش بایت‌های هر اتصال در موتور تونل.',
      'recordDomains': 'ثبت نام دامنه‌ها',
      'recordDomainsDesc': 'فقط نام دامنه، بدون آدرس کامل یا محتوا.',
      'retention': 'مدت نگهداری',
      'forever': 'همیشه',
      'exportCsv': 'خروجی CSV',
      'exportJson': 'خروجی JSON',
      'exported': 'فایل ذخیره شد.',
      'exportFailed': 'خروجی ذخیره نشد.',
      'clearHistory': 'پاک‌کردن تاریخچه',
      'clearConfirm': 'همه آمار ثبت‌شده برای همیشه پاک شود؟',
      'cancel': 'انصراف',
      'clear': 'پاک کن',
      'cleared': 'تاریخچه پاک شد.',
      'appliesNextConnect': 'از اتصال بعدی اعمال می‌شود.',
      'android10': 'تفکیک برنامه‌ها به اندروید ۱۰ یا بالاتر نیاز دارد.',
      'allUnattributedWin': 'ویندوز برنامهٔ صاحب هیچ‌یک از اتصال‌های این بازه را مشخص نکرد.',
      'loading': 'در حال خواندن…',
      'errorLoading': 'خواندن آمار ناموفق بود.',
      'otherApps': 'سایر',
      'previous': 'دوره قبل',
      'days': '{n} روز',
      'sinceFirst': 'از {d}',
    },
    'en': {
      'title': 'Traffic Analytics',
      'subtitle': 'Real usage per app and per route, from the tunnel engine\'s own counters.',
      'rangeToday': 'Today',
      'range24h': '24 h',
      'range7d': '7 days',
      'range30d': '30 days',
      'rangeThisMonth': 'This month',
      'rangeLastMonth': 'Last month',
      'rangeCustom': 'Custom',
      'download': 'Download',
      'upload': 'Upload',
      'total': 'Total',
      'avgSpeed': 'Average speed',
      'peakSpeed': 'Peak speed',
      'usageOverTime': 'Usage over time',
      'live': 'Live',
      'liveOff': 'Not connected — live speed shows while the tunnel is up.',
      'liveDisabled': 'Usage recording is off.',
      'activeApps': 'Active apps',
      'activeRoutes': 'Active routes',
      'openFlows': 'open flows',
      'routes': 'Routes',
      'apps': 'Apps',
      'allApps': 'All apps',
      'searchApps': 'Search apps',
      'flows': 'flows',
      'appsUsing': 'apps',
      'byRoute': 'By route',
      'byApp': 'By app',
      'hourly': 'Hourly',
      'daily': 'Daily',
      'topDomains': 'Top domains',
      'compare': 'Compare',
      'vsPrevious': 'vs previous period',
      'notEnoughHistory': 'Not enough history for the previous period — comparison unknown.',
      'biggestChanges': 'Biggest changes',
      'noData': 'No usage recorded yet',
      'noDataBody': 'Recording starts with the first connection after it is enabled.',
      'unsupported': 'Traffic Analytics is available on Android only.',
      'unattributed': 'Unattributed',
      'unattributedHint': 'Flows whose owner Android could not name.',
      'unattributedHintWin': 'Flows whose owning program Windows could not name.',
      'unmeasured': 'Unmeasured',
      'unmeasuredHint': 'Bytes the engine moved that no per-flow meter saw (UDP, DNS, a hard stop). Not counted under any app or route.',
      'notMeasured': 'not measured',
      'coverage': 'Measurement coverage',
      'history': 'History & export',
      'historyDesc': 'Retention, clearing and export. Everything stays on this phone.',
      'historyDescWin': 'Retention, clearing and export. Everything stays on this computer.',
      'recordUsage': 'Record usage',
      'recordUsageDesc': 'Count each flow\'s bytes inside the tunnel engine.',
      'recordDomains': 'Record domain names',
      'recordDomainsDesc': 'Host names only — never full URLs or content.',
      'retention': 'Keep history for',
      'forever': 'Forever',
      'exportCsv': 'Export CSV',
      'exportJson': 'Export JSON',
      'exported': 'File saved.',
      'exportFailed': 'Export was not saved.',
      'clearHistory': 'Clear history',
      'clearConfirm': 'Permanently delete all recorded usage?',
      'cancel': 'Cancel',
      'clear': 'Clear',
      'cleared': 'History cleared.',
      'appliesNextConnect': 'Applies from the next connection.',
      'android10': 'Per-app attribution needs Android 10 or newer.',
      'allUnattributedWin': 'Windows could not name the owning program of any flow in this range.',
      'loading': 'Reading…',
      'errorLoading': 'Could not read the usage store.',
      'otherApps': 'Other',
      'previous': 'Previous',
      'days': '{n} days',
      'sinceFirst': 'since {d}',
    },
    'ru': {
      'title': 'Аналитика трафика',
      'subtitle': 'Реальный расход по приложениям и маршрутам — по собственным счётчикам движка туннеля.',
      'rangeToday': 'Сегодня',
      'range24h': '24 ч',
      'range7d': '7 дней',
      'range30d': '30 дней',
      'rangeThisMonth': 'Этот месяц',
      'rangeLastMonth': 'Прошлый месяц',
      'rangeCustom': 'Свой период',
      'download': 'Загрузка',
      'upload': 'Отдача',
      'total': 'Всего',
      'avgSpeed': 'Средняя скорость',
      'peakSpeed': 'Пиковая скорость',
      'usageOverTime': 'Расход во времени',
      'live': 'Сейчас',
      'liveOff': 'Нет подключения — текущая скорость видна, пока работает туннель.',
      'liveDisabled': 'Запись расхода выключена.',
      'activeApps': 'Активные приложения',
      'activeRoutes': 'Активные маршруты',
      'openFlows': 'открытых потоков',
      'routes': 'Маршруты',
      'apps': 'Приложения',
      'allApps': 'Все приложения',
      'searchApps': 'Поиск приложений',
      'flows': 'потоков',
      'appsUsing': 'приложений',
      'byRoute': 'По маршрутам',
      'byApp': 'По приложениям',
      'hourly': 'По часам',
      'daily': 'По дням',
      'topDomains': 'Топ доменов',
      'compare': 'Сравнение',
      'vsPrevious': 'к прошлому периоду',
      'notEnoughHistory': 'Для прошлого периода недостаточно истории — сравнение неизвестно.',
      'biggestChanges': 'Самые большие изменения',
      'noData': 'Расход ещё не записан',
      'noDataBody': 'Запись начнётся с первого подключения после её включения.',
      'unsupported': 'Аналитика трафика доступна только на Android.',
      'unattributed': 'Без владельца',
      'unattributedHint': 'Потоки, владельца которых Android не смог определить.',
      'unattributedHintWin': 'Потоки, программу-владельца которых Windows не смогла определить.',
      'unmeasured': 'Не измерено',
      'unmeasuredHint': 'Байты, которые движок передал, но ни один счётчик потоков не увидел (UDP, DNS, резкая остановка). Не учтены ни в одном приложении или маршруте.',
      'notMeasured': 'не измерено',
      'coverage': 'Охват измерений',
      'history': 'История и экспорт',
      'historyDesc': 'Срок хранения, очистка и экспорт. Всё остаётся на этом телефоне.',
      'historyDescWin': 'Срок хранения, очистка и экспорт. Всё остаётся на этом компьютере.',
      'recordUsage': 'Записывать расход',
      'recordUsageDesc': 'Считать байты каждого потока внутри движка туннеля.',
      'recordDomains': 'Записывать имена доменов',
      'recordDomainsDesc': 'Только имена хостов — никогда полные URL или содержимое.',
      'retention': 'Хранить историю',
      'forever': 'Всегда',
      'exportCsv': 'Экспорт CSV',
      'exportJson': 'Экспорт JSON',
      'exported': 'Файл сохранён.',
      'exportFailed': 'Экспорт не сохранён.',
      'clearHistory': 'Очистить историю',
      'clearConfirm': 'Безвозвратно удалить весь записанный расход?',
      'cancel': 'Отмена',
      'clear': 'Очистить',
      'cleared': 'История очищена.',
      'appliesNextConnect': 'Действует со следующего подключения.',
      'android10': 'Для учёта по приложениям нужен Android 10 или новее.',
      'allUnattributedWin': 'Windows не смогла определить программу-владельца ни одного потока в этом периоде.',
      'loading': 'Чтение…',
      'errorLoading': 'Не удалось прочитать хранилище расхода.',
      'otherApps': 'Другие',
      'previous': 'Прошлый',
      'days': '{n} дн.',
      'sinceFirst': 'с {d}',
    },
    'zh': {
      'title': '流量分析',
      'subtitle': '按应用和路由统计的真实用量，来自隧道引擎自身的计数器。',
      'rangeToday': '今天',
      'range24h': '24 小时',
      'range7d': '7 天',
      'range30d': '30 天',
      'rangeThisMonth': '本月',
      'rangeLastMonth': '上月',
      'rangeCustom': '自定义',
      'download': '下载',
      'upload': '上传',
      'total': '总计',
      'avgSpeed': '平均速度',
      'peakSpeed': '峰值速度',
      'usageOverTime': '用量趋势',
      'live': '实时',
      'liveOff': '未连接——隧道运行时显示实时速度。',
      'liveDisabled': '用量记录已关闭。',
      'activeApps': '活跃应用',
      'activeRoutes': '活跃路由',
      'openFlows': '个打开的连接',
      'routes': '路由',
      'apps': '应用',
      'allApps': '全部应用',
      'searchApps': '搜索应用',
      'flows': '个连接',
      'appsUsing': '个应用',
      'byRoute': '按路由',
      'byApp': '按应用',
      'hourly': '按小时',
      'daily': '按天',
      'topDomains': '热门域名',
      'compare': '对比',
      'vsPrevious': '与上一周期相比',
      'notEnoughHistory': '上一周期的历史不足——无法对比。',
      'biggestChanges': '变化最大',
      'noData': '尚未记录用量',
      'noDataBody': '开启后，从第一次连接开始记录。',
      'unsupported': '流量分析仅在 Android 上可用。',
      'unattributed': '未归属',
      'unattributedHint': 'Android 无法识别其所属应用的连接。',
      'unattributedHintWin': 'Windows 无法识别其所属程序的连接。',
      'unmeasured': '未计量',
      'unmeasuredHint': '引擎传输了但没有任何连接计量器记录到的字节（UDP、DNS、强制停止）。不计入任何应用或路由。',
      'notMeasured': '未计量',
      'coverage': '计量覆盖',
      'history': '历史与导出',
      'historyDesc': '保留期限、清除和导出。所有数据都只保存在这部手机上。',
      'historyDescWin': '保留期限、清除和导出。所有数据都只保存在这台电脑上。',
      'recordUsage': '记录用量',
      'recordUsageDesc': '在隧道引擎内统计每个连接的字节数。',
      'recordDomains': '记录域名',
      'recordDomainsDesc': '仅记录主机名——绝不记录完整 URL 或内容。',
      'retention': '历史保留时长',
      'forever': '永久',
      'exportCsv': '导出 CSV',
      'exportJson': '导出 JSON',
      'exported': '文件已保存。',
      'exportFailed': '导出未保存。',
      'clearHistory': '清除历史',
      'clearConfirm': '永久删除所有已记录的用量？',
      'cancel': '取消',
      'clear': '清除',
      'cleared': '历史已清除。',
      'appliesNextConnect': '从下次连接起生效。',
      'android10': '按应用归属需要 Android 10 或更高版本。',
      'allUnattributedWin': '在此时间范围内，Windows 无法识别任何连接的所属程序。',
      'loading': '正在读取…',
      'errorLoading': '无法读取用量存储。',
      'otherApps': '其他',
      'previous': '上一周期',
      'days': '{n} 天',
      'sinceFirst': '自 {d} 起',
    },
    'tk': {
      'title': 'Traffik seljermesi',
      'subtitle': 'Her programma we her ugur boýunça hakyky ulanyş — tunel hereketlendirijisiniň öz hasaplaýjylaryndan.',
      'rangeToday': 'Şu gün',
      'range24h': '24 sag',
      'range7d': '7 gün',
      'range30d': '30 gün',
      'rangeThisMonth': 'Şu aý',
      'rangeLastMonth': 'Geçen aý',
      'rangeCustom': 'Öz döwrüň',
      'download': 'Ýükläp almak',
      'upload': 'Ýüklemek',
      'total': 'Jemi',
      'avgSpeed': 'Ortaça tizlik',
      'peakSpeed': 'Iň ýokary tizlik',
      'usageOverTime': 'Wagt boýunça ulanyş',
      'live': 'Göni',
      'liveOff': 'Birikme ýok — tunel işleýärkä häzirki tizlik görkezilýär.',
      'liveDisabled': 'Ulanyşy ýazmak öçürilen.',
      'activeApps': 'Işjeň programmalar',
      'activeRoutes': 'Işjeň ugurlar',
      'openFlows': 'açyk akym',
      'routes': 'Ugurlar',
      'apps': 'Programmalar',
      'allApps': 'Ähli programmalar',
      'searchApps': 'Programma gözle',
      'flows': 'akym',
      'appsUsing': 'programma',
      'byRoute': 'Ugur boýunça',
      'byApp': 'Programma boýunça',
      'hourly': 'Sagatlaýyn',
      'daily': 'Günlük',
      'topDomains': 'Iň köp domenler',
      'compare': 'Deňeşdir',
      'vsPrevious': 'öňki döwür bilen deňeşdirilende',
      'notEnoughHistory': 'Öňki döwür üçin taryh ýeterlik däl — deňeşdirme näbelli.',
      'biggestChanges': 'Iň uly üýtgeşmeler',
      'noData': 'Entek ulanyş ýazylmady',
      'noDataBody': 'Ýazgy açylandan soňky ilkinji birikmeden başlaýar.',
      'unsupported': 'Traffik seljermesi diňe Android-da elýeterli.',
      'unattributed': 'Eýesi näbelli',
      'unattributedHint': 'Android eýesini anyklap bilmedik akymlar.',
      'unattributedHintWin': 'Windows eýe programmasyny anyklap bilmedik akymlar.',
      'unmeasured': 'Ölçelmedik',
      'unmeasuredHint': 'Hereketlendirijiniň geçiren, ýöne hiç bir akym hasaplaýjysynyň görmedik baýtlary (UDP, DNS, birden togtamak). Hiç bir programmada ýa-da ugurda hasaplanmaýar.',
      'notMeasured': 'ölçelmedi',
      'coverage': 'Ölçeg gerimi',
      'history': 'Taryh we eksport',
      'historyDesc': 'Saklamak möhleti, arassalamak we eksport. Hemme zat şu telefonda galýar.',
      'historyDescWin': 'Saklamak möhleti, arassalamak we eksport. Hemme zat şu kompýuterde galýar.',
      'recordUsage': 'Ulanyşy ýaz',
      'recordUsageDesc': 'Her akymyň baýtlaryny tunel hereketlendirijisiniň içinde hasapla.',
      'recordDomains': 'Domen atlaryny ýaz',
      'recordDomainsDesc': 'Diňe host atlary — hiç haçan doly URL ýa-da mazmun däl.',
      'retention': 'Taryhy saklamak',
      'forever': 'Hemişelik',
      'exportCsv': 'CSV eksport et',
      'exportJson': 'JSON eksport et',
      'exported': 'Faýl saklandy.',
      'exportFailed': 'Eksport saklanmady.',
      'clearHistory': 'Taryhy arassala',
      'clearConfirm': 'Ýazylan ähli ulanyş hemişelik pozulsynmy?',
      'cancel': 'Ýatyr',
      'clear': 'Arassala',
      'cleared': 'Taryh arassalandy.',
      'appliesNextConnect': 'Indiki birikmeden güýje girýär.',
      'android10': 'Programma boýunça bölmek üçin Android 10 ýa-da täzesi gerek.',
      'allUnattributedWin': 'Windows bu döwürde hiç bir akymyň eýe programmasyny anyklap bilmedi.',
      'loading': 'Okalýar…',
      'errorLoading': 'Ulanyş ammaryny okap bolmady.',
      'otherApps': 'Beýlekiler',
      'previous': 'Öňki',
      'days': '{n} gün',
      'sinceFirst': '{d} senesinden bäri',
    },
  };
}
