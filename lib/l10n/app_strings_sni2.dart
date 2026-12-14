// SNI Manager 2.0 — the strings of the redesigned SNI page, all five
// locales (fa is the design language; ru/zh translate the visible
// labels and fall back to English for long notes; tk uses English, the
// documented tk→en fallback). test/app_meta_test.dart reads every getter.
part of 'app_strings.dart';

extension Sni2Strings on AppStrings {
  String get sni2Title => _v['sni2Title']!;
  String get sni2Sub => _v['sni2Sub']!;
  String sni2Counter(int n, int max) => _v['sni2Counter']!.replaceAll('{n}', '$n').replaceAll('{max}', '$max');
  String sni2CapReached(int max) => _v['sni2CapReached']!.replaceAll('{max}', '$max');
  String sni2NoneSelected(String name) => _v['sni2NoneSelected']!.replaceAll('{name}', name);
  String get sni2OrderNote => _v['sni2OrderNote']!;
  String get sni2SecRecommended => _v['sni2SecRecommended']!;
  String get sni2SecCustom => _v['sni2SecCustom']!;
  String get sni2CustomEmpty => _v['sni2CustomEmpty']!;
  String get sni2Add => _v['sni2Add']!;
  String get sni2AddHint => _v['sni2AddHint']!;
  String get sni2AddDesc => _v['sni2AddDesc']!;
  String get sni2AddConfirm => _v['sni2AddConfirm']!;
  String get sni2Cancel => _v['sni2Cancel']!;
  String get sni2EditTitle => _v['sni2EditTitle']!;
  String get sni2EditDesc => _v['sni2EditDesc']!;
  String get sni2Save => _v['sni2Save']!;
  String get sni2Edit => _v['sni2Edit']!;
  String get sni2Delete => _v['sni2Delete']!;
  String get sni2DeleteTitle => _v['sni2DeleteTitle']!;
  String sni2DeleteBody(String name) => _v['sni2DeleteBody']!.replaceAll('{name}', name);
  String get sni2DeleteSelected => _v['sni2DeleteSelected']!;
  String sni2Added(String name) => _v['sni2Added']!.replaceAll('{name}', name);
  String get sni2Search => _v['sni2Search']!;
  String get sni2NoMatch => _v['sni2NoMatch']!;
  String get sni2TagCore => _v['sni2TagCore']!;
  String get sni2TagApp => _v['sni2TagApp']!;
  String get sni2TagRecommended => _v['sni2TagRecommended']!;
  String get sni2TagCustom => _v['sni2TagCustom']!;
  String get sni2ScanSelected => _v['sni2ScanSelected']!;
  String get sni2ScanDisabled => _v['sni2ScanDisabled']!;
  String sni2Scanning(int i, int n) => _v['sni2Scanning']!.replaceAll('{i}', '$i').replaceAll('{n}', '$n');
  String get sni2CancelScan => _v['sni2CancelScan']!;
  String sni2Summary(int ok, int fail, int to) => _v['sni2Summary']!.replaceAll('{ok}', '$ok').replaceAll('{fail}', '$fail').replaceAll('{to}', '$to');
  String sni2SummaryCancelled(int done, int n) => _v['sni2SummaryCancelled']!.replaceAll('{done}', '$done').replaceAll('{n}', '$n');
  String get sni2ScanNote => _v['sni2ScanNote']!;
  String get sni2Test => _v['sni2Test']!;
  String get sni2Retest => _v['sni2Retest']!;
  String get sni2StNotTested => _v['sni2StNotTested']!;
  String get sni2StQueued => _v['sni2StQueued']!;
  String get sni2StTesting => _v['sni2StTesting']!;
  String sni2StValid(int ms) => _v['sni2StValid']!.replaceAll('{ms}', '$ms');
  String sni2StReachable(int ms) => _v['sni2StReachable']!.replaceAll('{ms}', '$ms');
  String get sni2StBlocked => _v['sni2StBlocked']!;
  String get sni2StTimeout => _v['sni2StTimeout']!;
  String get sni2StNetwork => _v['sni2StNetwork']!;
  String get sni2StHandshake => _v['sni2StHandshake']!;
  String get sni2VpnActive => _v['sni2VpnActive']!;
  String get sni2StCoreError => _v['sni2StCoreError']!;
  String get sni2StCancelled => _v['sni2StCancelled']!;
  String get sni2Stale => _v['sni2Stale']!;
  String get sni2JustNow => _v['sni2JustNow']!;
  String sni2MinAgo(int n) => _v['sni2MinAgo']!.replaceAll('{n}', '$n');
  String sni2HourAgo(int n) => _v['sni2HourAgo']!.replaceAll('{n}', '$n');
  String sni2DayAgo(int n) => _v['sni2DayAgo']!.replaceAll('{n}', '$n');
  String get sni2Criteria => _v['sni2Criteria']!;
  String get sni2Details => _v['sni2Details']!;
  String get sni2Loading => _v['sni2Loading']!;
  String get sni2SelectedSem => _v['sni2SelectedSem']!;
  String get sni2NotSelectedSem => _v['sni2NotSelectedSem']!;
  String get sni2ErrEmpty => _v['sni2ErrEmpty']!;
  String get sni2ErrScheme => _v['sni2ErrScheme']!;
  String get sni2ErrPath => _v['sni2ErrPath']!;
  String get sni2ErrQuery => _v['sni2ErrQuery']!;
  String get sni2ErrPort => _v['sni2ErrPort']!;
  String get sni2ErrWildcard => _v['sni2ErrWildcard']!;
  String get sni2ErrIp => _v['sni2ErrIp']!;
  String get sni2ErrWhitespace => _v['sni2ErrWhitespace']!;
  String get sni2ErrTooLong => _v['sni2ErrTooLong']!;
  String get sni2ErrEmptyLabel => _v['sni2ErrEmptyLabel']!;
  String get sni2ErrLabelTooLong => _v['sni2ErrLabelTooLong']!;
  String get sni2ErrBadChar => _v['sni2ErrBadChar']!;
  String get sni2ErrHyphenEdge => _v['sni2ErrHyphenEdge']!;
  String get sni2ErrNoDot => _v['sni2ErrNoDot']!;
  String get sni2ErrNumericTld => _v['sni2ErrNumericTld']!;
  String get sni2ErrBadIdn => _v['sni2ErrBadIdn']!;
  String get sni2ErrDuplicate => _v['sni2ErrDuplicate']!;
}

const Map<String, String> _sni2Fa = {
  'sni2Title': 'مدیریت SNI',
  'sni2Sub': 'انتخاب، بررسی و مدیریت نام‌های SNI',
  'sni2Counter': '\u2066{n} / {max}\u2069 انتخاب‌شده',
  'sni2CapReached': 'هر {max} جایگاه پر است؛ برای انتخاب نام جدید، یکی را لغو کنید.',
  'sni2NoneSelected': 'هیچ نامی انتخاب نشده؛ هنگام اتصال، پیش‌فرض {name} فرستاده می‌شود.',
  'sni2OrderNote': 'هسته نام‌ها را به ترتیب انتخاب امتحان می‌کند؛ شمارهٔ کنار هر نام ترتیب آن است.',
  'sni2SecRecommended': 'پیشنهادی و پیش‌فرض',
  'sni2SecCustom': 'نام‌های دلخواه',
  'sni2CustomEmpty': 'هنوز نام دلخواهی اضافه نکرده‌اید.',
  'sni2Add': 'افزودن SNI',
  'sni2AddHint': 'مثلاً cdn.example.com',
  'sni2AddDesc': 'نام دامنه موردنظر را برای بررسی اضافه کنید.',
  'sni2AddConfirm': 'افزودن',
  'sni2Cancel': 'انصراف',
  'sni2EditTitle': 'ویرایش SNI',
  'sni2EditDesc': 'با تغییر نام، نتیجهٔ بررسی قبلی پاک می‌شود.',
  'sni2Save': 'ذخیره',
  'sni2Edit': 'ویرایش',
  'sni2Delete': 'حذف',
  'sni2DeleteTitle': 'این نام حذف شود؟',
  'sni2DeleteBody': '{name} از فهرست نام‌های دلخواه حذف می‌شود.',
  'sni2DeleteSelected': 'این نام انتخاب شده است و از انتخاب‌ها هم برداشته می‌شود.',
  'sni2Added': '{name} اضافه شد. برای استفاده، آن را انتخاب کنید.',
  'sni2Search': 'جست‌وجوی نام',
  'sni2NoMatch': 'نامی با این عبارت پیدا نشد.',
  'sni2TagCore': 'پیش‌فرض هسته',
  'sni2TagApp': 'پیش‌فرض برنامه',
  'sni2TagRecommended': 'پیشنهادی',
  'sni2TagCustom': 'دلخواه',
  'sni2ScanSelected': 'اسکن نام‌های انتخاب‌شده',
  'sni2ScanDisabled': 'برای اسکن گروهی، حداقل یک نام انتخاب کنید؛ آزمایش تکی هر نام همچنان ممکن است.',
  'sni2Scanning': 'در حال بررسی {i} از {n}',
  'sni2CancelScan': 'لغو اسکن',
  'sni2Summary': '{ok} موفق • {fail} ناموفق • {to} بدون پاسخ',
  'sni2SummaryCancelled': 'لغو شد • {done} از {n} بررسی شد',
  'sni2ScanNote': 'تغییر انتخاب در حین اسکن، اسکن جاری را تغییر نمی‌دهد. با خروج از این صفحه، اسکن لغو می‌شود.',
  'sni2Test': 'آزمایش',
  'sni2Retest': 'آزمایش دوباره',
  'sni2StNotTested': 'بررسی نشده',
  'sni2StQueued': 'در صف',
  'sni2StTesting': 'در حال بررسی…',
  'sni2StValid': 'تأیید هسته • \u2066{ms} ms\u2069',
  'sni2StReachable': 'فقط دست‌دهی \u2066TLS\u2069 • \u2066{ms} ms\u2069',
  'sni2StBlocked': 'دست‌دهی \u2066TLS\u2069 رد شد',
  'sni2StTimeout': 'بدون پاسخ',
  'sni2StNetwork': 'شبکه یا گیت‌وی در دسترس نیست',
  'sni2StHandshake': 'خطای دست‌دهی \u2066TLS\u2069 (نشانهٔ قطعی مسدودی نیست)',
  'sni2VpnActive': 'تا وقتی اتصال فعال است یا در حال برقراری است، آزمایش و اسکن متوقف است. برای اسکن، ابتدا اتصال را قطع کنید.',
  'sni2StCoreError': 'خطای هسته',
  'sni2StCancelled': 'لغو شد',
  'sni2Stale': 'قدیمی',
  'sni2JustNow': 'همین الان',
  'sni2MinAgo': '{n} دقیقه پیش',
  'sni2HourAgo': '{n} ساعت پیش',
  'sni2DayAgo': '{n} روز پیش',
  'sni2Criteria': '«تأیید هسته» یعنی بررسی سریع گیت‌وی خود هسته با این نام موفق بود. «فقط دست‌دهی TLS» یعنی هسته در دسترس نبود و فقط دست‌دهی کامل شد. هیچ‌کدام تضمین اتصال کامل تونل نیست.',
  'sni2Details': 'جزئیات',
  'sni2Loading': 'در حال بارگذاری…',
  'sni2SelectedSem': 'انتخاب‌شده',
  'sni2NotSelectedSem': 'انتخاب‌نشده',
  'sni2ErrEmpty': 'نام دامنه را وارد کنید.',
  'sni2ErrScheme': 'فقط نام دامنه؛ بدون https:// یا پیشوند دیگر.',
  'sni2ErrPath': 'مسیر (/…) مجاز نیست؛ فقط نام دامنه.',
  'sni2ErrQuery': 'پارامتر (?… یا #…) مجاز نیست.',
  'sni2ErrPort': 'پورت مجاز نیست؛ SNI فقط نام دامنه است.',
  'sni2ErrWildcard': 'نام عمومی (*) را هسته نمی‌پذیرد.',
  'sni2ErrIp': 'آدرس IP به‌عنوان SNI پذیرفته نمی‌شود.',
  'sni2ErrWhitespace': 'نام دامنه نباید فاصله داشته باشد.',
  'sni2ErrTooLong': 'نام دامنه بیش از ۲۵۳ نویسه است.',
  'sni2ErrEmptyLabel': 'دو نقطهٔ پشت سر هم یا نقطه در ابتدا مجاز نیست.',
  'sni2ErrLabelTooLong': 'هر بخش دامنه حداکثر ۶۳ نویسه است.',
  'sni2ErrBadChar': 'فقط حروف انگلیسی، عدد، خط تیره و زیرخط مجاز است.',
  'sni2ErrHyphenEdge': 'هیچ بخشی نباید با خط تیره شروع یا تمام شود.',
  'sni2ErrNoDot': 'یک نام کامل مثل example.com وارد کنید.',
  'sni2ErrNumericTld': 'بخش آخر دامنه نباید فقط عدد باشد.',
  'sni2ErrBadIdn': 'این نام بین‌المللی قابل تبدیل نیست.',
  'sni2ErrDuplicate': 'این نام از قبل در فهرست هست.',
};

const Map<String, String> _sni2En = {
  'sni2Title': 'SNI manager',
  'sni2Sub': 'Pick, check and manage SNI names',
  'sni2Counter': '{n} / {max} selected',
  'sni2CapReached': 'All {max} slots are used — deselect one to pick another.',
  'sni2NoneSelected': 'Nothing selected — connects send the default {name}.',
  'sni2OrderNote': 'The core tries the names in the order you picked them; the number on each name is its place.',
  'sni2SecRecommended': 'Recommended & default',
  'sni2SecCustom': 'Your names',
  'sni2CustomEmpty': 'You have not added a name yet.',
  'sni2Add': 'Add SNI',
  'sni2AddHint': 'e.g. cdn.example.com',
  'sni2AddDesc': 'Add a domain name to check it.',
  'sni2AddConfirm': 'Add',
  'sni2Cancel': 'Cancel',
  'sni2EditTitle': 'Edit SNI',
  'sni2EditDesc': 'Changing the name clears its previous result.',
  'sni2Save': 'Save',
  'sni2Edit': 'Edit',
  'sni2Delete': 'Delete',
  'sni2DeleteTitle': 'Delete this name?',
  'sni2DeleteBody': '{name} will be removed from your names.',
  'sni2DeleteSelected': 'It is selected and will be deselected too.',
  'sni2Added': '{name} added. Select it to use it.',
  'sni2Search': 'Search names',
  'sni2NoMatch': 'No name matches.',
  'sni2TagCore': 'Core default',
  'sni2TagApp': 'App default',
  'sni2TagRecommended': 'Recommended',
  'sni2TagCustom': 'Custom',
  'sni2ScanSelected': 'Scan selected names',
  'sni2ScanDisabled': 'Select at least one name for a group scan; single tests still work.',
  'sni2Scanning': 'Checking {i} of {n}',
  'sni2CancelScan': 'Cancel scan',
  'sni2Summary': '{ok} passed • {fail} failed • {to} no answer',
  'sni2SummaryCancelled': 'Cancelled • {done} of {n} checked',
  'sni2ScanNote': 'Changing the selection during a scan does not change the running scan. Leaving this page cancels it.',
  'sni2Test': 'Test',
  'sni2Retest': 'Test again',
  'sni2StNotTested': 'Not tested',
  'sni2StQueued': 'Queued',
  'sni2StTesting': 'Testing…',
  'sni2StValid': 'Core verified • {ms} ms',
  'sni2StReachable': 'TLS handshake only • {ms} ms',
  'sni2StBlocked': 'TLS handshake refused',
  'sni2StTimeout': 'No answer',
  'sni2StNetwork': 'Network or gateway unreachable',
  'sni2StHandshake': 'TLS handshake error (not proof of a block)',
  'sni2VpnActive': 'Testing is paused while a connection is active or starting. Disconnect to scan.',
  'sni2StCoreError': 'Core error',
  'sni2StCancelled': 'Cancelled',
  'sni2Stale': 'Stale',
  'sni2JustNow': 'just now',
  'sni2MinAgo': '{n} min ago',
  'sni2HourAgo': '{n} h ago',
  'sni2DayAgo': '{n} d ago',
  'sni2Criteria': '"Core verified" means the core\'s own quick gateway check passed with this name. "TLS handshake only" means the core was unavailable and only a handshake completed. Neither guarantees a full working tunnel.',
  'sni2Details': 'Details',
  'sni2Loading': 'Loading…',
  'sni2SelectedSem': 'selected',
  'sni2NotSelectedSem': 'not selected',
  'sni2ErrEmpty': 'Enter a domain name.',
  'sni2ErrScheme': 'Domain name only — no https:// or other scheme.',
  'sni2ErrPath': 'No path (/…) — domain name only.',
  'sni2ErrQuery': 'No query or fragment (?… or #…).',
  'sni2ErrPort': 'No port — an SNI is a domain name only.',
  'sni2ErrWildcard': 'The core does not accept wildcards (*).',
  'sni2ErrIp': 'An IP address is not accepted as an SNI.',
  'sni2ErrWhitespace': 'A domain name has no spaces.',
  'sni2ErrTooLong': 'The domain is longer than 253 characters.',
  'sni2ErrEmptyLabel': 'No leading dot or two dots in a row.',
  'sni2ErrLabelTooLong': 'Each part of the domain is at most 63 characters.',
  'sni2ErrBadChar': 'Only letters, digits, hyphens and underscores are allowed.',
  'sni2ErrHyphenEdge': 'A part may not start or end with a hyphen.',
  'sni2ErrNoDot': 'Enter a full name such as example.com.',
  'sni2ErrNumericTld': 'The last part may not be all digits.',
  'sni2ErrBadIdn': 'This international name cannot be converted.',
  'sni2ErrDuplicate': 'This name is already in the list.',
};

const Map<String, String> _sni2Ru = {
  'sni2Title': 'Управление SNI',
  'sni2Sub': 'Выбор, проверка и управление именами SNI',
  'sni2Counter': '{n} / {max} выбрано',
  'sni2CapReached': 'Все {max} мест заняты — снимите выбор с одного имени.',
  'sni2NoneSelected': 'Ничего не выбрано — при подключении отправляется {name}.',
  'sni2OrderNote': 'The core tries the names in the order you picked them; the number on each name is its place.',
  'sni2SecRecommended': 'Рекомендуемые и по умолчанию',
  'sni2SecCustom': 'Ваши имена',
  'sni2CustomEmpty': 'You have not added a name yet.',
  'sni2Add': 'Добавить SNI',
  'sni2AddHint': 'e.g. cdn.example.com',
  'sni2AddDesc': 'Add a domain name to check it.',
  'sni2AddConfirm': 'Добавить',
  'sni2Cancel': 'Отмена',
  'sni2EditTitle': 'Edit SNI',
  'sni2EditDesc': 'Changing the name clears its previous result.',
  'sni2Save': 'Сохранить',
  'sni2Edit': 'Изменить',
  'sni2Delete': 'Удалить',
  'sni2DeleteTitle': 'Delete this name?',
  'sni2DeleteBody': '{name} will be removed from your names.',
  'sni2DeleteSelected': 'It is selected and will be deselected too.',
  'sni2Added': '{name} added. Select it to use it.',
  'sni2Search': 'Search names',
  'sni2NoMatch': 'No name matches.',
  'sni2TagCore': 'По умолчанию ядра',
  'sni2TagApp': 'По умолчанию приложения',
  'sni2TagRecommended': 'Рекомендуемое',
  'sni2TagCustom': 'Своё',
  'sni2ScanSelected': 'Проверить выбранные',
  'sni2ScanDisabled': 'Select at least one name for a group scan; single tests still work.',
  'sni2Scanning': 'Проверка {i} из {n}',
  'sni2CancelScan': 'Отменить проверку',
  'sni2Summary': '{ok} passed • {fail} failed • {to} no answer',
  'sni2SummaryCancelled': 'Cancelled • {done} of {n} checked',
  'sni2ScanNote': 'Changing the selection during a scan does not change the running scan. Leaving this page cancels it.',
  'sni2Test': 'Проверить',
  'sni2Retest': 'Проверить снова',
  'sni2StNotTested': 'Не проверено',
  'sni2StQueued': 'В очереди',
  'sni2StTesting': 'Проверка…',
  'sni2StValid': 'Подтверждено ядром • {ms} мс',
  'sni2StReachable': 'Только TLS • {ms} мс',
  'sni2StBlocked': 'TLS отклонён',
  'sni2StTimeout': 'Нет ответа',
  'sni2StNetwork': 'Сеть или шлюз недоступны',
  'sni2StHandshake': 'Ошибка TLS-рукопожатия (не доказывает блокировку)',
  'sni2VpnActive': 'Проверка недоступна, пока подключение активно или устанавливается. Отключитесь, чтобы сканировать.',
  'sni2StCoreError': 'Ошибка ядра',
  'sni2StCancelled': 'Отменено',
  'sni2Stale': 'Устарело',
  'sni2JustNow': 'just now',
  'sni2MinAgo': '{n} min ago',
  'sni2HourAgo': '{n} h ago',
  'sni2DayAgo': '{n} d ago',
  'sni2Criteria': '"Core verified" means the core\'s own quick gateway check passed with this name. "TLS handshake only" means the core was unavailable and only a handshake completed. Neither guarantees a full working tunnel.',
  'sni2Details': 'Details',
  'sni2Loading': 'Loading…',
  'sni2SelectedSem': 'selected',
  'sni2NotSelectedSem': 'not selected',
  'sni2ErrEmpty': 'Enter a domain name.',
  'sni2ErrScheme': 'Domain name only — no https:// or other scheme.',
  'sni2ErrPath': 'No path (/…) — domain name only.',
  'sni2ErrQuery': 'No query or fragment (?… or #…).',
  'sni2ErrPort': 'No port — an SNI is a domain name only.',
  'sni2ErrWildcard': 'The core does not accept wildcards (*).',
  'sni2ErrIp': 'An IP address is not accepted as an SNI.',
  'sni2ErrWhitespace': 'A domain name has no spaces.',
  'sni2ErrTooLong': 'The domain is longer than 253 characters.',
  'sni2ErrEmptyLabel': 'No leading dot or two dots in a row.',
  'sni2ErrLabelTooLong': 'Each part of the domain is at most 63 characters.',
  'sni2ErrBadChar': 'Only letters, digits, hyphens and underscores are allowed.',
  'sni2ErrHyphenEdge': 'A part may not start or end with a hyphen.',
  'sni2ErrNoDot': 'Enter a full name such as example.com.',
  'sni2ErrNumericTld': 'The last part may not be all digits.',
  'sni2ErrBadIdn': 'This international name cannot be converted.',
  'sni2ErrDuplicate': 'This name is already in the list.',
};

const Map<String, String> _sni2Zh = {
  'sni2Title': 'SNI 管理',
  'sni2Sub': '选择、检查和管理 SNI 名称',
  'sni2Counter': '已选 {n} / {max}',
  'sni2CapReached': '{max} 个位置已满——请先取消一个。',
  'sni2NoneSelected': '未选择——连接时发送默认值 {name}。',
  'sni2OrderNote': 'The core tries the names in the order you picked them; the number on each name is its place.',
  'sni2SecRecommended': '推荐与默认',
  'sni2SecCustom': '自定义名称',
  'sni2CustomEmpty': 'You have not added a name yet.',
  'sni2Add': '添加 SNI',
  'sni2AddHint': 'e.g. cdn.example.com',
  'sni2AddDesc': 'Add a domain name to check it.',
  'sni2AddConfirm': '添加',
  'sni2Cancel': '取消',
  'sni2EditTitle': 'Edit SNI',
  'sni2EditDesc': 'Changing the name clears its previous result.',
  'sni2Save': '保存',
  'sni2Edit': '编辑',
  'sni2Delete': '删除',
  'sni2DeleteTitle': 'Delete this name?',
  'sni2DeleteBody': '{name} will be removed from your names.',
  'sni2DeleteSelected': 'It is selected and will be deselected too.',
  'sni2Added': '{name} added. Select it to use it.',
  'sni2Search': 'Search names',
  'sni2NoMatch': 'No name matches.',
  'sni2TagCore': '内核默认',
  'sni2TagApp': '应用默认',
  'sni2TagRecommended': '推荐',
  'sni2TagCustom': '自定义',
  'sni2ScanSelected': '扫描已选名称',
  'sni2ScanDisabled': 'Select at least one name for a group scan; single tests still work.',
  'sni2Scanning': '正在检查 {i} / {n}',
  'sni2CancelScan': '取消扫描',
  'sni2Summary': '{ok} passed • {fail} failed • {to} no answer',
  'sni2SummaryCancelled': 'Cancelled • {done} of {n} checked',
  'sni2ScanNote': 'Changing the selection during a scan does not change the running scan. Leaving this page cancels it.',
  'sni2Test': '测试',
  'sni2Retest': '重新测试',
  'sni2StNotTested': '未测试',
  'sni2StQueued': '排队中',
  'sni2StTesting': '测试中…',
  'sni2StValid': '内核已验证 • {ms} ms',
  'sni2StReachable': '仅 TLS 握手 • {ms} ms',
  'sni2StBlocked': 'TLS 握手被拒',
  'sni2StTimeout': '无响应',
  'sni2StNetwork': '网络或网关不可达',
  'sni2StHandshake': 'TLS 握手错误（不能证明被封锁）',
  'sni2VpnActive': '连接进行中或已连接时无法测试。请先断开连接再扫描。',
  'sni2StCoreError': '内核错误',
  'sni2StCancelled': '已取消',
  'sni2Stale': '已过期',
  'sni2JustNow': 'just now',
  'sni2MinAgo': '{n} min ago',
  'sni2HourAgo': '{n} h ago',
  'sni2DayAgo': '{n} d ago',
  'sni2Criteria': '"Core verified" means the core\'s own quick gateway check passed with this name. "TLS handshake only" means the core was unavailable and only a handshake completed. Neither guarantees a full working tunnel.',
  'sni2Details': 'Details',
  'sni2Loading': 'Loading…',
  'sni2SelectedSem': 'selected',
  'sni2NotSelectedSem': 'not selected',
  'sni2ErrEmpty': 'Enter a domain name.',
  'sni2ErrScheme': 'Domain name only — no https:// or other scheme.',
  'sni2ErrPath': 'No path (/…) — domain name only.',
  'sni2ErrQuery': 'No query or fragment (?… or #…).',
  'sni2ErrPort': 'No port — an SNI is a domain name only.',
  'sni2ErrWildcard': 'The core does not accept wildcards (*).',
  'sni2ErrIp': 'An IP address is not accepted as an SNI.',
  'sni2ErrWhitespace': 'A domain name has no spaces.',
  'sni2ErrTooLong': 'The domain is longer than 253 characters.',
  'sni2ErrEmptyLabel': 'No leading dot or two dots in a row.',
  'sni2ErrLabelTooLong': 'Each part of the domain is at most 63 characters.',
  'sni2ErrBadChar': 'Only letters, digits, hyphens and underscores are allowed.',
  'sni2ErrHyphenEdge': 'A part may not start or end with a hyphen.',
  'sni2ErrNoDot': 'Enter a full name such as example.com.',
  'sni2ErrNumericTld': 'The last part may not be all digits.',
  'sni2ErrBadIdn': 'This international name cannot be converted.',
  'sni2ErrDuplicate': 'This name is already in the list.',
};

const Map<String, String> _sni2Tk = {
  'sni2Title': 'SNI manager',
  'sni2Sub': 'Pick, check and manage SNI names',
  'sni2Counter': '{n} / {max} selected',
  'sni2CapReached': 'All {max} slots are used — deselect one to pick another.',
  'sni2NoneSelected': 'Nothing selected — connects send the default {name}.',
  'sni2OrderNote': 'The core tries the names in the order you picked them; the number on each name is its place.',
  'sni2SecRecommended': 'Recommended & default',
  'sni2SecCustom': 'Your names',
  'sni2CustomEmpty': 'You have not added a name yet.',
  'sni2Add': 'Add SNI',
  'sni2AddHint': 'e.g. cdn.example.com',
  'sni2AddDesc': 'Add a domain name to check it.',
  'sni2AddConfirm': 'Add',
  'sni2Cancel': 'Cancel',
  'sni2EditTitle': 'Edit SNI',
  'sni2EditDesc': 'Changing the name clears its previous result.',
  'sni2Save': 'Save',
  'sni2Edit': 'Edit',
  'sni2Delete': 'Delete',
  'sni2DeleteTitle': 'Delete this name?',
  'sni2DeleteBody': '{name} will be removed from your names.',
  'sni2DeleteSelected': 'It is selected and will be deselected too.',
  'sni2Added': '{name} added. Select it to use it.',
  'sni2Search': 'Search names',
  'sni2NoMatch': 'No name matches.',
  'sni2TagCore': 'Core default',
  'sni2TagApp': 'App default',
  'sni2TagRecommended': 'Recommended',
  'sni2TagCustom': 'Custom',
  'sni2ScanSelected': 'Scan selected names',
  'sni2ScanDisabled': 'Select at least one name for a group scan; single tests still work.',
  'sni2Scanning': 'Checking {i} of {n}',
  'sni2CancelScan': 'Cancel scan',
  'sni2Summary': '{ok} passed • {fail} failed • {to} no answer',
  'sni2SummaryCancelled': 'Cancelled • {done} of {n} checked',
  'sni2ScanNote': 'Changing the selection during a scan does not change the running scan. Leaving this page cancels it.',
  'sni2Test': 'Test',
  'sni2Retest': 'Test again',
  'sni2StNotTested': 'Not tested',
  'sni2StQueued': 'Queued',
  'sni2StTesting': 'Testing…',
  'sni2StValid': 'Core verified • {ms} ms',
  'sni2StReachable': 'TLS handshake only • {ms} ms',
  'sni2StBlocked': 'TLS handshake refused',
  'sni2StTimeout': 'No answer',
  'sni2StNetwork': 'Network or gateway unreachable',
  'sni2StHandshake': 'TLS handshake error (not proof of a block)',
  'sni2VpnActive': 'Testing is paused while a connection is active or starting. Disconnect to scan.',
  'sni2StCoreError': 'Core error',
  'sni2StCancelled': 'Cancelled',
  'sni2Stale': 'Stale',
  'sni2JustNow': 'just now',
  'sni2MinAgo': '{n} min ago',
  'sni2HourAgo': '{n} h ago',
  'sni2DayAgo': '{n} d ago',
  'sni2Criteria': '"Core verified" means the core\'s own quick gateway check passed with this name. "TLS handshake only" means the core was unavailable and only a handshake completed. Neither guarantees a full working tunnel.',
  'sni2Details': 'Details',
  'sni2Loading': 'Loading…',
  'sni2SelectedSem': 'selected',
  'sni2NotSelectedSem': 'not selected',
  'sni2ErrEmpty': 'Enter a domain name.',
  'sni2ErrScheme': 'Domain name only — no https:// or other scheme.',
  'sni2ErrPath': 'No path (/…) — domain name only.',
  'sni2ErrQuery': 'No query or fragment (?… or #…).',
  'sni2ErrPort': 'No port — an SNI is a domain name only.',
  'sni2ErrWildcard': 'The core does not accept wildcards (*).',
  'sni2ErrIp': 'An IP address is not accepted as an SNI.',
  'sni2ErrWhitespace': 'A domain name has no spaces.',
  'sni2ErrTooLong': 'The domain is longer than 253 characters.',
  'sni2ErrEmptyLabel': 'No leading dot or two dots in a row.',
  'sni2ErrLabelTooLong': 'Each part of the domain is at most 63 characters.',
  'sni2ErrBadChar': 'Only letters, digits, hyphens and underscores are allowed.',
  'sni2ErrHyphenEdge': 'A part may not start or end with a hyphen.',
  'sni2ErrNoDot': 'Enter a full name such as example.com.',
  'sni2ErrNumericTld': 'The last part may not be all digits.',
  'sni2ErrBadIdn': 'This international name cannot be converted.',
  'sni2ErrDuplicate': 'This name is already in the list.',
};
