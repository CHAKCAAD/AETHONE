/// S3.10 — the strings of the S3.10 UI additions (en / fa / ru / zh), the
/// same table shape as the other feature string files: Persian is the
/// default, English the fallback for an unknown locale.
library;

import 'package:flutter/widgets.dart';

class S310Strings {
  const S310Strings._(this._v);

  final Map<String, String> _v;

  static S310Strings of(BuildContext context) =>
      forLocale(Localizations.maybeLocaleOf(context)?.languageCode);

  static S310Strings forLocale(String? code) =>
      S310Strings._(_table[code ?? 'fa'] ?? _table['en']!);

  @visibleForTesting
  static Map<String, Map<String, String>> get table => _table;

  String _g(String k) => _v[k]!;

  // ---- item 6 — «Add app…» ----
  String get addApp => _g('addApp');
  String get addAppHint => _g('addAppHint');
  String addedApp(String app) => _g('addedApp').replaceAll('{app}', app);
  String get filterRunning => _g('filterRunning');
  String get customBadge => _g('customBadge');
  String get removeCustom => _g('removeCustom');
  String removedApp(String app) => _g('removedApp').replaceAll('{app}', app);

  // ---- item 7 — collapsible descriptions ----
  String get showDescription => _g('showDescription');
  String get hideDescription => _g('hideDescription');

  // ---- item 9 — accent picker ----
  String get accentPreview => _g('accentPreview');
  String get accentSelected => _g('accentSelected');

  static const Map<String, Map<String, String>> _table = {
    'en': {
      'addApp': 'Add app…',
      'addAppHint': 'Not in the list? Pick the program (.exe) yourself.',
      'addedApp': '{app} was added to the list',
      'filterRunning': 'Running',
      'customBadge': 'Added',
      'removeCustom': 'Remove from list',
      'removedApp': '{app} was removed from the list',
      'showDescription': 'Show description',
      'hideDescription': 'Hide description',
      'accentPreview': 'Preview',
      'accentSelected': 'selected',
    },
    'fa': {
      'addApp': 'افزودن برنامه…',
      'addAppHint': 'در فهرست نیست؟ فایل برنامه (‎.exe) را خودتان انتخاب کنید.',
      'addedApp': '{app} به فهرست اضافه شد',
      'filterRunning': 'در حال اجرا',
      'customBadge': 'افزوده',
      'removeCustom': 'حذف از فهرست',
      'removedApp': '{app} از فهرست حذف شد',
      'showDescription': 'نمایش توضیح',
      'hideDescription': 'بستن توضیح',
      'accentPreview': 'پیش‌نمایش',
      'accentSelected': 'انتخاب‌شده',
    },
    'ru': {
      'addApp': 'Добавить приложение…',
      'addAppHint': 'Нет в списке? Выберите программу (.exe) сами.',
      'addedApp': '{app} добавлено в список',
      'filterRunning': 'Запущенные',
      'customBadge': 'Добавлено',
      'removeCustom': 'Убрать из списка',
      'removedApp': '{app} убрано из списка',
      'showDescription': 'Показать описание',
      'hideDescription': 'Скрыть описание',
      'accentPreview': 'Просмотр',
      'accentSelected': 'выбран',
    },
    'zh': {
      'addApp': '添加应用…',
      'addAppHint': '列表里没有？自己选择程序（.exe）。',
      'addedApp': '已将 {app} 添加到列表',
      'filterRunning': '运行中',
      'customBadge': '已添加',
      'removeCustom': '从列表移除',
      'removedApp': '已从列表移除 {app}',
      'showDescription': '显示说明',
      'hideDescription': '隐藏说明',
      'accentPreview': '预览',
      'accentSelected': '已选择',
    },
    'tk': {
      'addApp': 'Programma goş…',
      'addAppHint': 'Sanawda ýokmy? Programmany (.exe) özüňiz saýlaň.',
      'addedApp': '{app} sanawa goşuldy',
      'filterRunning': 'Işleýänler',
      'customBadge': 'Goşulan',
      'removeCustom': 'Sanawdan aýyr',
      'removedApp': '{app} sanawdan aýryldy',
      'showDescription': 'Düşündirişi görkez',
      'hideDescription': 'Düşündirişi gizle',
      'accentPreview': 'Öňünden görmek',
      'accentSelected': 'saýlandy',
    },
  };
}
