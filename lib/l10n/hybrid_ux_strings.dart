/// Hybrid routing UX — the strings of the per-protocol app-route pages
/// (lib/features/settings/hybrid_*.dart), all five locales.
///
/// A standalone table on purpose: it resolves the locale exactly like
/// [AppStrings.of] (`fa` when no locale, unmapped → `en`) but does not
/// edit app_strings.dart, which other work streams change concurrently.
/// Placeholders: {main} the protocol's own route, {alt} its second route,
/// {name} a protocol name, {app} an app name, {n} a count. Counts in fa
/// are wrapped in LRI…PDI (U+2066/U+2069) like the newer tables.
library;

import 'package:flutter/widgets.dart';

import '../connection/hybrid_app_selection.dart';

class HybridUxStrings {
  const HybridUxStrings._(this._v);

  final Map<String, String> _v;

  static HybridUxStrings of(BuildContext context) =>
      forLocale(Localizations.maybeLocaleOf(context)?.languageCode);

  static HybridUxStrings forLocale(String? code) =>
      HybridUxStrings._(_table[code ?? 'fa'] ?? _table['en']!);

  /// Every key of every locale (tests assert the tables are complete).
  @visibleForTesting
  static Map<String, Map<String, String>> get table => _table;

  String _f(String key, {Object? n, String? main, String? alt, String? name, String? app}) {
    var s = _v[key]!;
    if (n != null) s = s.replaceAll('{n}', _num('$n'));
    if (main != null) s = s.replaceAll('{main}', main);
    if (alt != null) s = s.replaceAll('{alt}', alt);
    if (name != null) s = s.replaceAll('{name}', name);
    if (app != null) s = s.replaceAll('{app}', app);
    return s;
  }

  String _num(String n) => _v['_rtl'] == '1' ? '\u2066$n\u2069' : n;

  String hop(String id) => _v['hop_$id'] ?? id.toUpperCase();

  String get sectionIntro => _v['sectionIntro']!;
  String get active => _v['active']!;
  String get notActive => _v['notActive']!;
  String get activeLong => _v['activeLong']!;
  String get notActiveLong => _v['notActiveLong']!;
  String chosenCount(int n) => n == 0 ? _v['chosenNone']! : _f('chosenCount', n: n);
  String get mainRoute => _v['mainRoute']!;
  String get secondRoute => _v['secondRoute']!;
  String get allApps => _v['allApps']!;
  String get otherApps => _v['otherApps']!;
  String get chosenApps => _v['chosenApps']!;
  String get internet => _v['internet']!;
  String explain(String main, String alt) => _f('explain', main: main, alt: alt);
  String noneChosen(String main) => _f('noneChosen', main: main);
  String get chooseApps => _v['chooseApps']!;
  String get editApps => _v['editApps']!;
  String get clear => _v['clear']!;
  String cleared(int n) => _f('cleared', n: n);
  String get undo => _v['undo']!;
  String get copyFrom => _v['copyFrom']!;
  String get copyFromTitle => _v['copyFromTitle']!;
  String copyNote(String alt) => _f('copyNote', alt: alt);
  String copied(int n) => _f('copied', n: n);
  String get nothingToCopy => _v['nothingToCopy']!;
  String get settingsFor => _v['settingsFor']!;
  String editingInactive(String name) => _f('editingInactive', name: name);
  String get activeLive => _v['activeLive']!;
  String get activeIdle => _v['activeIdle']!;
  String get proxyModeNote => _v['proxyModeNote']!;
  String get legacyTitle => _v['legacyTitle']!;
  String legacyPinned(String main) => _f('legacyPinned', main: main);
  String get legacyOff => _v['legacyOff']!;
  String get legacyBadRoute => _v['legacyBadRoute']!;
  String get legacyNote => _v['legacyNote']!;
  String get legacyCleanUp => _v['legacyCleanUp']!;
  String get remove => _v['remove']!;
  String get advanced => _v['advanced']!;
  String get advancedDesc => _v['advancedDesc']!;
  String get technical => _v['technical']!;
  String get resetProfile => _v['resetProfile']!;
  String resetTitle(String name) => _f('resetTitle', name: name);
  String resetBody(String main) => _f('resetBody', main: main);
  String get cancel => _v['cancel']!;
  String get reset => _v['reset']!;
  String get resetDone => _v['resetDone']!;
  String get pickerTitle => _v['pickerTitle']!;
  String pickerHint(String main, String alt) => _f('pickerHint', main: main, alt: alt);
  String get filterAll => _v['filterAll']!;
  String get filterChosen => _v['filterChosen']!;
  String get filterUser => _v['filterUser']!;
  String get filterSystem => _v['filterSystem']!;
  String get systemBadge => _v['systemBadge']!;
  String done(int n) => _f('done', n: n);
  String get noMatch => _v['noMatch']!;
  String get clearAll => _v['clearAll']!;
  String semChosen(String app, String alt) => _f('semChosen', app: app, alt: alt);
  String semNotChosen(String app, String main) => _f('semNotChosen', app: app, main: main);
  String semRouteMap(String main, String alt, int n) => _f('semRouteMap', main: main, alt: alt, n: n);
  String get openSettings => _v['openSettings']!;
  String get viaLabel => _v['viaLabel']!;
  String get unsavedTitle => _v['unsavedTitle']!;
  String get unsavedBody => _v['unsavedBody']!;
  String get discard => _v['discard']!;
  String get keepEditing => _v['keepEditing']!;

  /// The hybrid part of the Settings main-page «Routing» summary, or null
  /// when there is nothing to say. Chosen apps, rules from an earlier
  /// version and website / IP rules are counted apart (never one merged
  /// total) and only for the ACTIVE protocol; with no hybrid protocol
  /// active it says how many protocols hold saved (unapplied) rules.
  String? settingsSummary(HybridSummary sum) {
    if (sum.isEmpty) return null;
    final title = _v['sumTitle']!;
    if (sum.active == null) return '$title: ${_f('sumSaved', n: sum.savedProfiles)}';
    final parts = [
      if (sum.chosen > 0) _f('sumApps', n: sum.chosen),
      if (sum.destinations > 0) _f('sumSites', n: sum.destinations),
      if (sum.legacy > 0) _f('sumLegacy', n: sum.legacy),
    ];
    return '$title: ${parts.join(_v['_sep']!)}';
  }

  static const Map<String, Map<String, String>> _table = {
    'en': _en,
    'fa': _fa,
    'ru': _ru,
    'zh': _zh,
    'tk': _tk,
  };

  static const Map<String, String> _en = {
    'hop_warp': 'WARP',
    'hop_psiphon': 'Psiphon',
    'hop_tor': 'Tor',
    'hop_lantern': 'Lantern',
    'sectionIntro':
        'A hybrid protocol has two routes. Every app uses the protocol\'s main route; you can send chosen apps through its second route instead. Each protocol keeps its own list.',
    'active': 'Active',
    'notActive': 'Not active',
    'activeLong': 'Your active protocol',
    'notActiveLong': 'Saved for later: used when you connect with this protocol',
    'chosenNone': 'All apps on the main route',
    'chosenCount': '{n} apps on the second route',
    'mainRoute': 'Main route',
    'secondRoute': 'Second route',
    'allApps': 'All apps',
    'otherApps': 'All other apps',
    'chosenApps': 'Chosen apps',
    'internet': 'Internet',
    'explain':
        'Choosing an app sends only that app through {alt}, instead of {main}. Apps you don\'t choose keep using {main}.',
    'noneChosen': 'No apps chosen yet. Every app uses {main}.',
    'chooseApps': 'Choose apps',
    'editApps': 'Edit chosen apps',
    'clear': 'Clear',
    'cleared': '{n} apps are back on the main route',
    'undo': 'Undo',
    'copyFrom': 'Copy from another protocol',
    'copyFromTitle': 'Copy the chosen apps of',
    'copyNote': 'Only the app list is copied; here the apps use this protocol\'s own second route ({alt}).',
    'copied': '{n} apps copied',
    'nothingToCopy': 'No other protocol has chosen apps yet',
    'settingsFor': 'Settings for',
    'editingInactive':
        '{name} isn\'t your active protocol, so nothing changes now. These choices apply when you connect with it.',
    'activeLive': 'Changes apply right away to new connections.',
    'activeIdle': 'Applies the next time you connect in Tunnel mode.',
    'proxyModeNote': 'Per-app routes work in Tunnel mode only; in Proxy mode every app uses the main route.',
    'legacyTitle': 'From an earlier version',
    'legacyPinned': 'Always uses {main}, even for website rules',
    'legacyOff': 'Rule switched off, uses the main route',
    'legacyBadRoute': 'Route not available in this protocol; its traffic is blocked',
    'legacyNote':
        'These app rules were made with the old editor and still work exactly as before. Remove them to keep things simple.',
    'legacyCleanUp': 'Remove all of these',
    'remove': 'Remove',
    'advanced': 'Websites and IP addresses',
    'advancedDesc': 'For experts: send specific websites or IP addresses through either route. App choices take priority.',
    'technical': 'Technical details',
    'resetProfile': 'Reset this protocol',
    'resetTitle': 'Reset {name}?',
    'resetBody':
        'All chosen apps and website / IP rules of this protocol are removed, and every app uses {main} again. Other protocols are not affected.',
    'cancel': 'Cancel',
    'reset': 'Reset',
    'resetDone': 'Protocol reset: every app uses the main route',
    'pickerTitle': 'Apps for the second route',
    'pickerHint': 'Chosen apps use {alt}. All others stay on {main}.',
    'filterAll': 'All',
    'filterChosen': 'Chosen',
    'filterUser': 'Installed',
    'filterSystem': 'System',
    'systemBadge': 'System',
    'done': 'Save ({n})',
    'noMatch': 'No apps match',
    'clearAll': 'Unselect all',
    'semChosen': '{app}, chosen, uses {alt}',
    'semNotChosen': '{app}, not chosen, uses {main}',
    'semRouteMap': 'Route map. All other apps use {main}. {n} chosen apps use {alt}.',
    'openSettings': 'Open settings',
    'viaLabel': 'via',
    'unsavedTitle': 'Discard changes?',
    'unsavedBody': 'Your new app choices haven\'t been saved.',
    'discard': 'Discard',
    'keepEditing': 'Keep editing',
    '_sep': ', ',
    'sumTitle': 'Hybrid',
    'sumApps': '{n} apps on route 2',
    'sumSites': '{n} site/IP rules',
    'sumLegacy': '{n} older rules',
    'sumSaved': '{n} protocols set up, not active',
  };

  static const Map<String, String> _fa = {
    '_rtl': '1',
    'hop_warp': 'وارپ',
    'hop_psiphon': 'سایفون',
    'hop_tor': 'تور',
    'hop_lantern': 'لنترن',
    'sectionIntro':
        'هر پروتکل ترکیبی دو مسیر دارد. همهٔ برنامه‌ها از مسیر اصلی پروتکل می‌روند؛ می‌توانید برنامه‌های دلخواه را از مسیر دوم بفرستید. هر پروتکل فهرست جداگانهٔ خودش را دارد.',
    'active': 'فعال',
    'notActive': 'غیرفعال',
    'activeLong': 'پروتکل فعال شما',
    'notActiveLong': 'ذخیره برای بعد؛ هنگام اتصال با همین پروتکل اعمال می‌شود',
    'chosenNone': 'همهٔ برنامه‌ها روی مسیر اصلی',
    'chosenCount': '{n} برنامه روی مسیر دوم',
    'mainRoute': 'مسیر اصلی',
    'secondRoute': 'مسیر دوم',
    'allApps': 'همهٔ برنامه‌ها',
    'otherApps': 'بقیهٔ برنامه‌ها',
    'chosenApps': 'برنامه‌های انتخاب‌شده',
    'internet': 'اینترنت',
    'explain':
        'با انتخاب یک برنامه، فقط همان برنامه به‌جای {main} از {alt} عبور می‌کند. برنامه‌هایی که انتخاب نکنید همچنان از {main} می‌روند.',
    'noneChosen': 'هنوز برنامه‌ای انتخاب نشده؛ همهٔ برنامه‌ها از {main} می‌روند.',
    'chooseApps': 'انتخاب برنامه‌ها',
    'editApps': 'ویرایش برنامه‌های انتخاب‌شده',
    'clear': 'پاک کردن',
    'cleared': '{n} برنامه به مسیر اصلی برگشت',
    'undo': 'بازگردانی',
    'copyFrom': 'کپی از پروتکل دیگر',
    'copyFromTitle': 'کپی برنامه‌های انتخاب‌شدهٔ',
    'copyNote': 'فقط فهرست برنامه‌ها کپی می‌شود؛ اینجا برنامه‌ها از مسیر دومِ همین پروتکل ({alt}) می‌روند.',
    'copied': '{n} برنامه کپی شد',
    'nothingToCopy': 'هنوز در پروتکل دیگری برنامه‌ای انتخاب نشده',
    'settingsFor': 'تنظیمات',
    'editingInactive':
        '{name} پروتکل فعال شما نیست، پس الان چیزی تغییر نمی‌کند. این انتخاب‌ها هنگام اتصال با همین پروتکل اعمال می‌شوند.',
    'activeLive': 'تغییرات بلافاصله روی اتصال‌های جدید اعمال می‌شود.',
    'activeIdle': 'از اتصال بعدی در حالت تونل اعمال می‌شود.',
    'proxyModeNote': 'مسیر جداگانهٔ برنامه‌ها فقط در حالت تونل کار می‌کند؛ در حالت پروکسی همهٔ برنامه‌ها از مسیر اصلی می‌روند.',
    'legacyTitle': 'از نسخهٔ قبلی',
    'legacyPinned': 'همیشه از {main} می‌رود، حتی برای قوانین وب‌سایت',
    'legacyOff': 'قانون خاموش است؛ از مسیر اصلی می‌رود',
    'legacyBadRoute': 'این مسیر در این پروتکل وجود ندارد؛ ترافیکش مسدود می‌شود',
    'legacyNote':
        'این قوانین برنامه با ویرایشگر قدیمی ساخته شده‌اند و دقیقاً مثل قبل کار می‌کنند. برای سادگی می‌توانید حذفشان کنید.',
    'legacyCleanUp': 'حذف همهٔ این موارد',
    'remove': 'حذف',
    'advanced': 'وب‌سایت‌ها و آدرس‌های IP',
    'advancedDesc': 'برای کاربران حرفه‌ای: وب‌سایت یا IP مشخصی را از هر کدام از دو مسیر بفرستید. انتخاب برنامه‌ها اولویت دارد.',
    'technical': 'جزئیات فنی',
    'resetProfile': 'بازنشانی این پروتکل',
    'resetTitle': '{name} بازنشانی شود؟',
    'resetBody':
        'همهٔ برنامه‌های انتخاب‌شده و قوانین وب‌سایت/IP این پروتکل حذف می‌شوند و همهٔ برنامه‌ها دوباره از {main} می‌روند. پروتکل‌های دیگر تغییری نمی‌کنند.',
    'cancel': 'انصراف',
    'reset': 'بازنشانی',
    'resetDone': 'پروتکل بازنشانی شد؛ همهٔ برنامه‌ها از مسیر اصلی می‌روند',
    'pickerTitle': 'برنامه‌های مسیر دوم',
    'pickerHint': 'برنامه‌های انتخاب‌شده از {alt} می‌روند. بقیه روی {main} می‌مانند.',
    'filterAll': 'همه',
    'filterChosen': 'انتخاب‌شده',
    'filterUser': 'نصب‌شده',
    'filterSystem': 'سیستمی',
    'systemBadge': 'سیستمی',
    'done': 'ذخیره ({n})',
    'noMatch': 'برنامه‌ای پیدا نشد',
    'clearAll': 'لغو همهٔ انتخاب‌ها',
    'semChosen': '{app}، انتخاب‌شده، از {alt} می‌رود',
    'semNotChosen': '{app}، انتخاب‌نشده، از {main} می‌رود',
    'semRouteMap': 'نقشهٔ مسیر. بقیهٔ برنامه‌ها از {main} می‌روند. {n} برنامهٔ انتخاب‌شده از {alt} می‌روند.',
    'openSettings': 'باز کردن تنظیمات',
    'viaLabel': 'از طریق',
    'unsavedTitle': 'تغییرات کنار گذاشته شود؟',
    'unsavedBody': 'انتخاب‌های جدید برنامه‌ها ذخیره نشده‌اند.',
    'discard': 'کنار گذاشتن',
    'keepEditing': 'ادامهٔ ویرایش',
    '_sep': '، ',
    'sumTitle': 'ترکیبی',
    'sumApps': '{n} برنامه در مسیر دوم',
    'sumSites': '{n} قانون سایت/IP',
    'sumLegacy': '{n} قانون قدیمی',
    'sumSaved': '{n} پروتکل آماده، غیرفعال',
  };

  static const Map<String, String> _ru = {
    'hop_warp': 'WARP',
    'hop_psiphon': 'Psiphon',
    'hop_tor': 'Tor',
    'hop_lantern': 'Lantern',
    'sectionIntro':
        'У гибридного протокола два маршрута. Все приложения идут по основному маршруту протокола; выбранные приложения можно направить по второму. У каждого протокола свой список.',
    'active': 'Активен',
    'notActive': 'Не активен',
    'activeLong': 'Ваш активный протокол',
    'notActiveLong': 'Сохранено на будущее — применится при подключении этим протоколом',
    'chosenNone': 'Все приложения на основном маршруте',
    'chosenCount': 'Приложений на втором маршруте: {n}',
    'mainRoute': 'Основной маршрут',
    'secondRoute': 'Второй маршрут',
    'allApps': 'Все приложения',
    'otherApps': 'Остальные приложения',
    'chosenApps': 'Выбранные приложения',
    'internet': 'Интернет',
    'explain':
        'Выбранное приложение идёт через {alt} вместо {main}. Остальные приложения по-прежнему используют {main}.',
    'noneChosen': 'Приложения не выбраны — все используют {main}.',
    'chooseApps': 'Выбрать приложения',
    'editApps': 'Изменить выбор',
    'clear': 'Очистить',
    'cleared': 'Приложений возвращено на основной маршрут: {n}',
    'undo': 'Отменить',
    'copyFrom': 'Скопировать из другого протокола',
    'copyFromTitle': 'Скопировать выбранные приложения из',
    'copyNote': 'Копируется только список приложений; здесь они идут по второму маршруту этого протокола ({alt}).',
    'copied': 'Скопировано приложений: {n}',
    'nothingToCopy': 'В других протоколах пока нет выбранных приложений',
    'settingsFor': 'Настройки для',
    'editingInactive':
        '{name} — не ваш активный протокол, поэтому сейчас ничего не меняется. Выбор применится при подключении этим протоколом.',
    'activeLive': 'Изменения сразу применяются к новым соединениям.',
    'activeIdle': 'Применится при следующем подключении в режиме туннеля.',
    'proxyModeNote': 'Маршруты для приложений работают только в режиме туннеля; в режиме прокси все приложения идут по основному маршруту.',
    'legacyTitle': 'Из прошлой версии',
    'legacyPinned': 'Всегда через {main}, даже для правил сайтов',
    'legacyOff': 'Правило выключено — основной маршрут',
    'legacyBadRoute': 'Маршрута нет в этом протоколе — трафик блокируется',
    'legacyNote':
        'Эти правила созданы старым редактором и работают как раньше. Удалите их для простоты.',
    'legacyCleanUp': 'Удалить все',
    'remove': 'Удалить',
    'advanced': 'Сайты и IP-адреса',
    'advancedDesc': 'Для опытных: направьте отдельные сайты или IP-адреса по любому из маршрутов. Выбор приложений важнее.',
    'technical': 'Технические детали',
    'resetProfile': 'Сбросить этот протокол',
    'resetTitle': 'Сбросить {name}?',
    'resetBody':
        'Все выбранные приложения и правила сайтов / IP этого протокола будут удалены, и все приложения снова пойдут через {main}. Другие протоколы не затрагиваются.',
    'cancel': 'Отмена',
    'reset': 'Сбросить',
    'resetDone': 'Протокол сброшен — все приложения на основном маршруте',
    'pickerTitle': 'Приложения для второго маршрута',
    'pickerHint': 'Выбранные приложения идут через {alt}. Остальные остаются на {main}.',
    'filterAll': 'Все',
    'filterChosen': 'Выбранные',
    'filterUser': 'Установленные',
    'filterSystem': 'Системные',
    'systemBadge': 'Системное',
    'done': 'Сохранить ({n})',
    'noMatch': 'Ничего не найдено',
    'clearAll': 'Снять выбор',
    'semChosen': '{app}, выбрано, идёт через {alt}',
    'semNotChosen': '{app}, не выбрано, идёт через {main}',
    'semRouteMap': 'Схема маршрутов. Остальные приложения идут через {main}. Выбранных приложений через {alt}: {n}.',
    'openSettings': 'Открыть настройки',
    'viaLabel': 'через',
    'unsavedTitle': 'Отменить изменения?',
    'unsavedBody': 'Новый выбор приложений не сохранён.',
    'discard': 'Отменить',
    'keepEditing': 'Продолжить',
    '_sep': ', ',
    'sumTitle': 'Гибрид',
    'sumApps': 'приложений на 2-м маршруте: {n}',
    'sumSites': 'правил сайтов/IP: {n}',
    'sumLegacy': 'старых правил: {n}',
    'sumSaved': 'настроено протоколов: {n}, не активно',
  };

  static const Map<String, String> _zh = {
    'hop_warp': 'WARP',
    'hop_psiphon': 'Psiphon',
    'hop_tor': 'Tor',
    'hop_lantern': 'Lantern',
    'sectionIntro': '混合协议有两条路由。所有应用默认走协议的主路由；你可以让选中的应用改走第二条路由。每个协议各自保存自己的列表。',
    'active': '使用中',
    'notActive': '未使用',
    'activeLong': '你当前使用的协议',
    'notActiveLong': '已保存 — 使用此协议连接时生效',
    'chosenNone': '所有应用走主路由',
    'chosenCount': '{n} 个应用走第二路由',
    'mainRoute': '主路由',
    'secondRoute': '第二路由',
    'allApps': '所有应用',
    'otherApps': '其他所有应用',
    'chosenApps': '选中的应用',
    'internet': '互联网',
    'explain': '选中某个应用后，只有该应用改走 {alt}，而不是 {main}。未选中的应用继续走 {main}。',
    'noneChosen': '尚未选择应用 — 所有应用都走 {main}。',
    'chooseApps': '选择应用',
    'editApps': '编辑选中的应用',
    'clear': '清除',
    'cleared': '{n} 个应用已回到主路由',
    'undo': '撤销',
    'copyFrom': '从其他协议复制',
    'copyFromTitle': '复制以下协议的选中应用',
    'copyNote': '只复制应用列表；在这里这些应用走本协议自己的第二路由（{alt}）。',
    'copied': '已复制 {n} 个应用',
    'nothingToCopy': '其他协议还没有选中的应用',
    'settingsFor': '设置对象',
    'editingInactive': '{name} 不是你当前使用的协议，所以现在不会有任何变化。使用该协议连接时这些选择才会生效。',
    'activeLive': '更改会立即应用到新连接。',
    'activeIdle': '下次以隧道模式连接时生效。',
    'proxyModeNote': '按应用分流只在隧道模式下有效；代理模式下所有应用都走主路由。',
    'legacyTitle': '来自旧版本',
    'legacyPinned': '始终走 {main}，即使有网站规则',
    'legacyOff': '规则已关闭 — 走主路由',
    'legacyBadRoute': '此协议没有该路由 — 其流量会被阻止',
    'legacyNote': '这些应用规则由旧编辑器创建，仍按原样生效。为简洁起见可以删除。',
    'legacyCleanUp': '全部删除',
    'remove': '删除',
    'advanced': '网站和 IP 地址',
    'advancedDesc': '高级：让特定网站或 IP 地址走任一路由。应用选择优先。',
    'technical': '技术细节',
    'resetProfile': '重置此协议',
    'resetTitle': '重置 {name}？',
    'resetBody': '此协议的所有选中应用及网站 / IP 规则都会被删除，所有应用重新走 {main}。其他协议不受影响。',
    'cancel': '取消',
    'reset': '重置',
    'resetDone': '协议已重置 — 所有应用走主路由',
    'pickerTitle': '走第二路由的应用',
    'pickerHint': '选中的应用走 {alt}，其他应用保持 {main}。',
    'filterAll': '全部',
    'filterChosen': '已选',
    'filterUser': '已安装',
    'filterSystem': '系统',
    'systemBadge': '系统',
    'done': '保存（{n}）',
    'noMatch': '没有匹配的应用',
    'clearAll': '全部取消',
    'semChosen': '{app}，已选中，走 {alt}',
    'semNotChosen': '{app}，未选中，走 {main}',
    'semRouteMap': '路由图。其他应用走 {main}。{n} 个选中的应用走 {alt}。',
    'openSettings': '打开设置',
    'viaLabel': '经由',
    'unsavedTitle': '放弃更改？',
    'unsavedBody': '新的应用选择尚未保存。',
    'discard': '放弃',
    'keepEditing': '继续编辑',
    '_sep': '，',
    'sumTitle': '混合',
    'sumApps': '{n} 个应用走第二路由',
    'sumSites': '{n} 条网站/IP 规则',
    'sumLegacy': '{n} 条旧规则',
    'sumSaved': '已设置 {n} 个协议，未启用',
  };

  static const Map<String, String> _tk = {
    'hop_warp': 'WARP',
    'hop_psiphon': 'Psiphon',
    'hop_tor': 'Tor',
    'hop_lantern': 'Lantern',
    'sectionIntro':
        'Gibrid protokolyň iki ýoly bar. Ähli programmalar protokolyň esasy ýolundan geçýär; saýlanan programmalary ikinji ýoldan iberip bilersiňiz. Her protokol öz sanawyny saklaýar.',
    'active': 'Işjeň',
    'notActive': 'Işjeň däl',
    'activeLong': 'Siziň işjeň protokolyňyz',
    'notActiveLong': 'Soňa saklandy — bu protokol bilen birikeniňizde ulanylýar',
    'chosenNone': 'Ähli programmalar esasy ýolda',
    'chosenCount': 'Ikinji ýolda {n} programma',
    'mainRoute': 'Esasy ýol',
    'secondRoute': 'Ikinji ýol',
    'allApps': 'Ähli programmalar',
    'otherApps': 'Beýleki programmalar',
    'chosenApps': 'Saýlanan programmalar',
    'internet': 'Internet',
    'explain':
        'Programma saýlansa, diňe şol programma {main} ýerine {alt} arkaly geçýär. Saýlanmadyk programmalar {main} ulanmagy dowam edýär.',
    'noneChosen': 'Entek programma saýlanmady — ähli programmalar {main} ulanýar.',
    'chooseApps': 'Programmalary saýla',
    'editApps': 'Saýlananlary üýtget',
    'clear': 'Arassala',
    'cleared': '{n} programma esasy ýola gaýtaryldy',
    'undo': 'Yzyna al',
    'copyFrom': 'Başga protokoldan göçür',
    'copyFromTitle': 'Saýlanan programmalary göçür',
    'copyNote': 'Diňe programma sanawy göçürilýär; bu ýerde olar şu protokolyň ikinji ýoluny ({alt}) ulanýar.',
    'copied': '{n} programma göçürildi',
    'nothingToCopy': 'Başga protokollarda entek saýlanan programma ýok',
    'settingsFor': 'Sazlamalar',
    'editingInactive':
        '{name} siziň işjeň protokolyňyz däl, şonuň üçin häzir hiç zat üýtgemeýär. Bu saýlawlar şol protokol bilen birikeniňizde ulanylýar.',
    'activeLive': 'Üýtgeşmeler täze birikmelere derrew ulanylýar.',
    'activeIdle': 'Tunnel režiminde indiki birikmede ulanylýar.',
    'proxyModeNote': 'Programma ýollary diňe Tunnel režiminde işleýär; Proxy režiminde ähli programmalar esasy ýoly ulanýar.',
    'legacyTitle': 'Öňki wersiýadan',
    'legacyPinned': 'Hemişe {main} ulanýar, web sahypa düzgünlerinde hem',
    'legacyOff': 'Düzgün öçük — esasy ýoly ulanýar',
    'legacyBadRoute': 'Bu ýol bu protokolda ýok — trafigi petiklenýär',
    'legacyNote':
        'Bu programma düzgünleri köne redaktor bilen döredildi we öňküsi ýaly işleýär. Ýönekeýlik üçin aýyryp bilersiňiz.',
    'legacyCleanUp': 'Hemmesini aýyr',
    'remove': 'Aýyr',
    'advanced': 'Web sahypalar we IP salgylar',
    'advancedDesc': 'Hünärmenler üçin: belli web sahypalary ýa-da IP salgylary islendik ýoldan iberiň. Programma saýlawy öňde durýar.',
    'technical': 'Tehniki maglumatlar',
    'resetProfile': 'Bu protokoly täzeden düz',
    'resetTitle': '{name} täzeden düzülsinmi?',
    'resetBody':
        'Bu protokolyň ähli saýlanan programmalary we web/IP düzgünleri aýrylýar, ähli programmalar ýene {main} ulanýar. Beýleki protokollara täsir etmeýär.',
    'cancel': 'Ýatyr',
    'reset': 'Täzeden düz',
    'resetDone': 'Protokol täzeden düzüldi — ähli programmalar esasy ýolda',
    'pickerTitle': 'Ikinji ýol üçin programmalar',
    'pickerHint': 'Saýlanan programmalar {alt} ulanýar. Beýlekiler {main} ýolunda galýar.',
    'filterAll': 'Hemmesi',
    'filterChosen': 'Saýlanan',
    'filterUser': 'Gurlan',
    'filterSystem': 'Ulgam',
    'systemBadge': 'Ulgam',
    'done': 'Sakla ({n})',
    'noMatch': 'Programma tapylmady',
    'clearAll': 'Hemmesini aýyr',
    'semChosen': '{app}, saýlandy, {alt} ulanýar',
    'semNotChosen': '{app}, saýlanmady, {main} ulanýar',
    'semRouteMap': 'Ýol kartasy. Beýleki programmalar {main} ulanýar. {n} saýlanan programma {alt} ulanýar.',
    'openSettings': 'Sazlamalary aç',
    'viaLabel': 'arkaly',
    'unsavedTitle': 'Üýtgeşmeler taşlansynmy?',
    'unsavedBody': 'Täze programma saýlawlary saklanmady.',
    'discard': 'Taşla',
    'keepEditing': 'Dowam et',
    '_sep': ', ',
    'sumTitle': 'Gibrid',
    'sumApps': '2-nji ýolda {n} programma',
    'sumSites': '{n} sahypa/IP düzgüni',
    'sumLegacy': '{n} köne düzgün',
    'sumSaved': '{n} protokol taýýar, işjeň däl',
  };
}
