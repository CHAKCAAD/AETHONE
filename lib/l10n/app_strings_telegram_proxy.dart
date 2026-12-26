// Telegram Proxy (Windows) — the strings of the local Telegram Proxy page,
// its settings row / search entries and its Smart Data Manager card.
// fa is the primary text; tk: status PENDING NATIVE REVIEW — not
// native-approved (see docs/l10n-review-status.md).
part of 'app_strings.dart';

extension TelegramProxyStrings on AppStrings {
  String _tgp(String k) => _v[k] ?? _telegramProxyEn[k] ?? k;

  String get tgpTitle => _tgp('tgpTitle');
  String get tgpSubtitle => _tgp('tgpSubtitle');
  String get tgpIntro => _tgp('tgpIntro');
  String get tgpEnable => _tgp('tgpEnable');
  String get tgpEnableDesc => _tgp('tgpEnableDesc');
  String get tgpUnavailable => _tgp('tgpUnavailable');
  String get tgpError => _tgp('tgpError');
  String get tgpRetry => _tgp('tgpRetry');

  // status
  String get tgpSecStatus => _tgp('tgpSecStatus');
  String get tgpChipOff => _tgp('tgpChipOff');
  String get tgpChipStarting => _tgp('tgpChipStarting');
  String get tgpChipRunning => _tgp('tgpChipRunning');
  String get tgpChipConnected => _tgp('tgpChipConnected');
  String get tgpChipUpstream => _tgp('tgpChipUpstream');
  String get tgpChipBlocked => _tgp('tgpChipBlocked');
  String get tgpChipPortConflict => _tgp('tgpChipPortConflict');
  String get tgpChipCrashed => _tgp('tgpChipCrashed');
  String get tgpChipMissing => _tgp('tgpChipMissing');
  String get tgpChipUnknown => _tgp('tgpChipUnknown');
  String get tgpRunningDesc => _tgp('tgpRunningDesc');
  String get tgpUpstreamDesc => _tgp('tgpUpstreamDesc');
  String get tgpBlockedDesc => _tgp('tgpBlockedDesc');
  String get tgpPortConflictDesc => _tgp('tgpPortConflictDesc');
  String get tgpMissingDesc => _tgp('tgpMissingDesc');
  String get tgpAddress => _tgp('tgpAddress');
  String get tgpRestart => _tgp('tgpRestart');

  // connect Telegram
  String get tgpSecConnect => _tgp('tgpSecConnect');
  String get tgpOpenTelegram => _tgp('tgpOpenTelegram');
  String get tgpOpenTelegramDesc => _tgp('tgpOpenTelegramDesc');
  String get tgpOpenFailed => _tgp('tgpOpenFailed');
  String get tgpCopyLink => _tgp('tgpCopyLink');
  String get tgpCopyLinkDesc => _tgp('tgpCopyLinkDesc');
  String get tgpLinkCopied => _tgp('tgpLinkCopied');
  String get tgpSecret => _tgp('tgpSecret');
  String get tgpSecretHidden => _tgp('tgpSecretHidden');
  String get tgpShowSecret => _tgp('tgpShowSecret');
  String get tgpHideSecret => _tgp('tgpHideSecret');
  String get tgpCopySecret => _tgp('tgpCopySecret');
  String get tgpSecretCopied => _tgp('tgpSecretCopied');
  String get tgpRegenerate => _tgp('tgpRegenerate');
  String get tgpRegenerateDesc => _tgp('tgpRegenerateDesc');
  String get tgpRegenerateTitle => _tgp('tgpRegenerateTitle');
  String get tgpRegenerateBody => _tgp('tgpRegenerateBody');
  String get tgpRegenerateConfirm => _tgp('tgpRegenerateConfirm');
  String get tgpCancel => _tgp('tgpCancel');
  String get tgpManualTitle => _tgp('tgpManualTitle');

  /// The Telegram Desktop steps; [port] is the proxy's port.
  String tgpManualSteps(String port) => _tgp('tgpManualSteps').replaceAll('{port}', port);

  // port
  String get tgpSecPort => _tgp('tgpSecPort');
  String get tgpPortAuto => _tgp('tgpPortAuto');
  String get tgpPortFixed => _tgp('tgpPortFixed');
  String get tgpPortAutoDesc => _tgp('tgpPortAutoDesc');
  String get tgpPortLabel => _tgp('tgpPortLabel');
  String get tgpPortInvalid => _tgp('tgpPortInvalid');
  String get tgpPortApply => _tgp('tgpPortApply');

  // diagnostics + log
  String get tgpSecDiag => _tgp('tgpSecDiag');
  String get tgpDiagNote => _tgp('tgpDiagNote');
  String get tgpSent => _tgp('tgpSent');
  String get tgpReceived => _tgp('tgpReceived');
  String get tgpUpstream => _tgp('tgpUpstream');
  String get tgpUpstreamOk => _tgp('tgpUpstreamOk');
  String get tgpUpstreamFailing => _tgp('tgpUpstreamFailing');
  String get tgpClientLine => _tgp('tgpClientLine');
  String get tgpClientConnected => _tgp('tgpClientConnected');
  String get tgpClientIdle => _tgp('tgpClientIdle');
  String get tgpRestarts => _tgp('tgpRestarts');
  String get tgpVersion => _tgp('tgpVersion');
  String get tgpLastError => _tgp('tgpLastError');
  String get tgpLastLine => _tgp('tgpLastLine');
  String get tgpRetryAt => _tgp('tgpRetryAt');
  String get tgpCrashLoop => _tgp('tgpCrashLoop');
  String get tgpSecLog => _tgp('tgpSecLog');
  String get tgpShowLog => _tgp('tgpShowLog');
  String get tgpRefreshLog => _tgp('tgpRefreshLog');
  String get tgpCopyLog => _tgp('tgpCopyLog');
  String get tgpLogEmpty => _tgp('tgpLogEmpty');

  // data limit + Smart Data Manager card
  String get tgpSecLimit => _tgp('tgpSecLimit');
  String get tgpLimitDesc => _tgp('tgpLimitDesc');
  String get tgpUsedToday => _tgp('tgpUsedToday');
  String get tgpNoLimit => _tgp('tgpNoLimit');
  String get tgpSetLimit => _tgp('tgpSetLimit');
  String get tgpEditLimit => _tgp('tgpEditLimit');
  String get tgpLimitUnavailable => _tgp('tgpLimitUnavailable');
  String get tgpBadge => _tgp('tgpBadge');
  String get tgpCardDesc => _tgp('tgpCardDesc');
  String get tgpTotal => _tgp('tgpTotal');
  String get tgpOf => _tgp('tgpOf');

  /// «Reached N% of the limit».
  String tgpThreshold(int pct) => _tgp('tgpThreshold').replaceAll('{pct}', '$pct');
}

const Map<String, String> _telegramProxyFa = {
  'tgpRetryAt': 'تلاش خودکار بعدی',
  'tgpCrashLoop': 'پس از چند توقف پشت‌سرهم، تلاش خودکار متوقف شد. «راه‌اندازی دوباره» را بزنید.',
  'tgpTitle': 'پروکسی تلگرام',
  'tgpSubtitle': 'پروکسی محلی برای تلگرام دسکتاپ',
  'tgpIntro':
      'یک پروکسی محلی روی همین رایانه که تلگرام دسکتاپ را از طریق WebSocket به سرورهای تلگرام می‌رساند. جدا از VPN کار می‌کند: وصل یا قطع کردن VPN روی آن اثری ندارد.',
  'tgpEnable': 'پروکسی تلگرام',
  'tgpEnableDesc': 'پروکسی محلی الان و با هر بار اجرای ایتن روشن می‌شود',
  'tgpUnavailable': 'پروکسی تلگرام در این نسخه در دسترس نیست.',
  'tgpError': 'پروکسی پاسخ نداد — چیزی تغییر نکرد.',
  'tgpRetry': 'تلاش دوباره',
  'tgpSecStatus': 'وضعیت',
  'tgpChipOff': 'خاموش',
  'tgpChipStarting': 'در حال شروع…',
  'tgpChipRunning': 'پروکسی روشن — در انتظار تلگرام',
  'tgpChipConnected': 'تلگرام وصل است',
  'tgpChipUpstream': 'پروکسی روشن — سرورهای تلگرام در دسترس نیستند',
  'tgpChipBlocked': 'متوقف به‌خاطر سقف مصرف',
  'tgpChipPortConflict': 'پورت در حال استفاده است',
  'tgpChipCrashed': 'به‌طور ناگهانی متوقف شد',
  'tgpChipMissing': 'فایل‌های پروکسی پیدا نشد',
  'tgpChipUnknown': 'وضعیت نامشخص',
  'tgpRunningDesc': 'پروکسی آماده است اما هنوز تلگرام به آن وصل نشده. پایین «باز کردن در تلگرام» را بزنید.',
  'tgpUpstreamDesc': 'پروکسی محلی کار می‌کند ولی اتصال به سرورهای تلگرام برقرار نمی‌شود. خودکار دوباره تلاش می‌کند.',
  'tgpBlockedDesc':
      'پروکسی تلگرام به سقف مصرفش رسیده و متوقف شده است. با آزادسازی سهمیه یا پایان دوره دوباره خودکار روشن می‌شود.',
  'tgpPortConflictDesc': 'برنامهٔ دیگری از این پورت استفاده می‌کند. پورت دیگری یا حالت خودکار را انتخاب کنید.',
  'tgpMissingDesc': 'فایل‌های پروکسی تلگرام در پوشهٔ نصب نیستند. ایتن را دوباره نصب کنید.',
  'tgpAddress': 'نشانی محلی',
  'tgpRestart': 'راه‌اندازی دوبارهٔ پروکسی',
  'tgpSecConnect': 'اتصال تلگرام',
  'tgpOpenTelegram': 'باز کردن در تلگرام',
  'tgpOpenTelegramDesc': 'این پروکسی را به تلگرام دسکتاپ اضافه می‌کند',
  'tgpOpenFailed': 'تلگرام باز نشد. آیا تلگرام دسکتاپ نصب است؟',
  'tgpCopyLink': 'کپی لینک',
  'tgpCopyLinkDesc': 'لینک tg://proxy همراه با کلید',
  'tgpLinkCopied': 'لینک کپی شد',
  'tgpSecret': 'کلید (Secret)',
  'tgpSecretHidden': 'کلید پنهان است. آن را خصوصی نگه دارید.',
  'tgpShowSecret': 'نمایش',
  'tgpHideSecret': 'پنهان کردن',
  'tgpCopySecret': 'کپی کلید',
  'tgpSecretCopied': 'کلید کپی شد',
  'tgpRegenerate': 'ساخت کلید جدید',
  'tgpRegenerateDesc': 'پس از آن باید پروکسی را دوباره به تلگرام اضافه کنید',
  'tgpRegenerateTitle': 'کلید جدید ساخته شود؟',
  'tgpRegenerateBody': 'لینک فعلی دیگر کار نمی‌کند و باید پروکسی را دوباره به تلگرام اضافه کنید.',
  'tgpRegenerateConfirm': 'ساخت کلید',
  'tgpCancel': 'انصراف',
  'tgpManualTitle': 'تنظیم دستی در تلگرام دسکتاپ',
  'tgpManualSteps':
      '۱. Settings ← Advanced ← Connection type\n۲. Use custom proxy ← Add proxy ← MTPROTO\n۳. Server: 127.0.0.1، Port: {port}، Secret: کلید بالا\n۴. ذخیره کنید و پروکسی را انتخاب کنید.',
  'tgpSecPort': 'پورت',
  'tgpPortAuto': 'خودکار',
  'tgpPortFixed': 'ثابت',
  'tgpPortAutoDesc': 'ایتن یک پورت محلی آزاد انتخاب می‌کند (اگر آزاد باشد ۱۴۴۳).',
  'tgpPortLabel': 'پورت (۱ تا ۶۵۵۳۵)',
  'tgpPortInvalid': 'پورتی بین ۱ و ۶۵۵۳۵ وارد کنید.',
  'tgpPortApply': 'اعمال پورت',
  'tgpSecDiag': 'عیب‌یابی',
  'tgpDiagNote': 'شمارنده‌های خود پروکسی از زمان شروع (برای عیب‌یابی). مصرف برای سهمیه‌ها از اندازه‌گیر خود ایتن (مصرف داده) می‌آید.',
  'tgpSent': 'ارسال',
  'tgpReceived': 'دریافت',
  'tgpUpstream': 'سرورهای تلگرام',
  'tgpUpstreamOk': 'در دسترس',
  'tgpUpstreamFailing': 'ناموفق',
  'tgpClientLine': 'برنامهٔ تلگرام',
  'tgpClientConnected': 'وصل',
  'tgpClientIdle': 'وصل نیست',
  'tgpRestarts': 'راه‌اندازی دوباره',
  'tgpVersion': 'نسخه',
  'tgpLastError': 'آخرین خطا',
  'tgpLastLine': 'آخرین پیام',
  'tgpSecLog': 'گزارش',
  'tgpShowLog': 'نمایش گزارش',
  'tgpRefreshLog': 'به‌روزرسانی',
  'tgpCopyLog': 'کپی گزارش',
  'tgpLogEmpty': 'گزارش خالی است.',
  'tgpSecLimit': 'سقف مصرف',
  'tgpLimitDesc':
      'ترافیک پروکسی تلگرام جدا از VPN و برنامه‌ها اندازه‌گیری می‌شود. سهمیهٔ مسدودکننده پروکسی را تا آزادسازی متوقف می‌کند.',
  'tgpUsedToday': 'مصرف امروز',
  'tgpNoLimit': 'سقفی تعیین نشده',
  'tgpSetLimit': 'تعیین سقف مصرف',
  'tgpEditLimit': 'ویرایش سقف مصرف',
  'tgpLimitUnavailable': 'سهمیه‌ها الان در دسترس نیستند: اندازه‌گیر مصرف داده اجرا نمی‌شود.',
  'tgpBadge': 'سرویس محلی',
  'tgpCardDesc': 'تلگرام دسکتاپ از طریق پروکسی محلی — پروتکل VPN نیست',
  'tgpTotal': 'مجموع',
  'tgpOf': 'از',
  'tgpThreshold': 'به {pct}٪ سقف رسیده',
};

const Map<String, String> _telegramProxyEn = {
  'tgpRetryAt': 'Next automatic retry',
  'tgpCrashLoop': 'Automatic retries stopped after repeated failures. Use «Restart proxy».',
  'tgpTitle': 'Telegram Proxy',
  'tgpSubtitle': 'Local proxy for Telegram Desktop',
  'tgpIntro':
      'A local proxy on this computer that lets Telegram Desktop reach Telegram\'s servers over WebSocket. It runs separately from the VPN: connecting or disconnecting the VPN does not affect it.',
  'tgpEnable': 'Telegram Proxy',
  'tgpEnableDesc': 'Start the local proxy now and whenever AETHONE starts',
  'tgpUnavailable': 'Telegram Proxy is not available in this build.',
  'tgpError': 'The proxy did not answer — nothing was changed.',
  'tgpRetry': 'Retry',
  'tgpSecStatus': 'Status',
  'tgpChipOff': 'Off',
  'tgpChipStarting': 'Starting…',
  'tgpChipRunning': 'Proxy running — waiting for Telegram',
  'tgpChipConnected': 'Telegram connected',
  'tgpChipUpstream': 'Proxy running — Telegram servers unreachable',
  'tgpChipBlocked': 'Stopped by data limit',
  'tgpChipPortConflict': 'Port in use',
  'tgpChipCrashed': 'Stopped unexpectedly',
  'tgpChipMissing': 'Proxy files missing',
  'tgpChipUnknown': 'Unknown state',
  'tgpRunningDesc': 'The proxy is ready but Telegram has not connected to it yet. Use «Open in Telegram» below.',
  'tgpUpstreamDesc': 'The local proxy works but cannot reach Telegram\'s servers. It keeps retrying on its own.',
  'tgpBlockedDesc':
      'Telegram Proxy reached its data limit and is stopped. It starts again on its own when the limit is released or its period ends.',
  'tgpPortConflictDesc': 'Another program uses this port. Choose another port or Automatic.',
  'tgpMissingDesc': 'The Telegram Proxy files are not in the install folder. Reinstall AETHONE.',
  'tgpAddress': 'Local address',
  'tgpRestart': 'Restart proxy',
  'tgpSecConnect': 'Connect Telegram',
  'tgpOpenTelegram': 'Open in Telegram',
  'tgpOpenTelegramDesc': 'Adds this proxy to Telegram Desktop',
  'tgpOpenFailed': 'Telegram could not be opened. Is Telegram Desktop installed?',
  'tgpCopyLink': 'Copy link',
  'tgpCopyLinkDesc': 'The tg://proxy link, secret included',
  'tgpLinkCopied': 'Link copied',
  'tgpSecret': 'Secret',
  'tgpSecretHidden': 'The secret is hidden. Keep it private.',
  'tgpShowSecret': 'Show',
  'tgpHideSecret': 'Hide',
  'tgpCopySecret': 'Copy secret',
  'tgpSecretCopied': 'Secret copied',
  'tgpRegenerate': 'Generate a new secret',
  'tgpRegenerateDesc': 'Telegram must then be set up again with the new link',
  'tgpRegenerateTitle': 'Generate a new secret?',
  'tgpRegenerateBody': 'The current link stops working and you will need to add the proxy to Telegram again.',
  'tgpRegenerateConfirm': 'Generate',
  'tgpCancel': 'Cancel',
  'tgpManualTitle': 'Manual setup in Telegram Desktop',
  'tgpManualSteps':
      '1. Settings → Advanced → Connection type\n2. Use custom proxy → Add proxy → MTPROTO\n3. Server: 127.0.0.1, Port: {port}, Secret: the secret above\n4. Save and select the proxy.',
  'tgpSecPort': 'Port',
  'tgpPortAuto': 'Automatic',
  'tgpPortFixed': 'Fixed',
  'tgpPortAutoDesc': 'AETHONE picks a free local port (1443 when it is free).',
  'tgpPortLabel': 'Port (1–65535)',
  'tgpPortInvalid': 'Enter a port between 1 and 65535.',
  'tgpPortApply': 'Apply port',
  'tgpSecDiag': 'Diagnostics',
  'tgpDiagNote':
      'The proxy\'s own counters since it started (for diagnosis). Usage for data limits comes from AETHONE\'s own meter (Data usage).',
  'tgpSent': 'Sent',
  'tgpReceived': 'Received',
  'tgpUpstream': 'Telegram servers',
  'tgpUpstreamOk': 'reachable',
  'tgpUpstreamFailing': 'failing',
  'tgpClientLine': 'Telegram app',
  'tgpClientConnected': 'connected',
  'tgpClientIdle': 'not connected',
  'tgpRestarts': 'Restarts',
  'tgpVersion': 'Version',
  'tgpLastError': 'Last error',
  'tgpLastLine': 'Last message',
  'tgpSecLog': 'Log',
  'tgpShowLog': 'Show log',
  'tgpRefreshLog': 'Refresh',
  'tgpCopyLog': 'Copy log',
  'tgpLogEmpty': 'The log is empty.',
  'tgpSecLimit': 'Data limit',
  'tgpLimitDesc':
      'Telegram Proxy traffic is measured apart from the VPN and from apps. A Block limit stops the proxy until it is released.',
  'tgpUsedToday': 'Used today',
  'tgpNoLimit': 'No limit set',
  'tgpSetLimit': 'Set a data limit',
  'tgpEditLimit': 'Edit the data limit',
  'tgpLimitUnavailable': 'Data limits are not available right now: the data meter is not running.',
  'tgpBadge': 'Local service',
  'tgpCardDesc': 'Telegram Desktop through the local proxy — not a VPN protocol',
  'tgpTotal': 'Total',
  'tgpOf': 'of',
  'tgpThreshold': 'Reached {pct}% of the limit',
};

const Map<String, String> _telegramProxyRu = {
  'tgpRetryAt': 'Следующая автоматическая попытка',
  'tgpCrashLoop': 'Автоматические попытки прекращены после повторных сбоев. Нажмите «Перезапустить прокси».',
  'tgpTitle': 'Прокси Telegram',
  'tgpSubtitle': 'Локальный прокси для Telegram Desktop',
  'tgpIntro':
      'Локальный прокси на этом компьютере, через который Telegram Desktop подключается к серверам Telegram по WebSocket. Работает отдельно от VPN: подключение или отключение VPN на него не влияет.',
  'tgpEnable': 'Прокси Telegram',
  'tgpEnableDesc': 'Запускать локальный прокси сейчас и при каждом запуске AETHONE',
  'tgpUnavailable': 'Прокси Telegram недоступен в этой сборке.',
  'tgpError': 'Прокси не ответил — ничего не изменено.',
  'tgpRetry': 'Повторить',
  'tgpSecStatus': 'Состояние',
  'tgpChipOff': 'Выключен',
  'tgpChipStarting': 'Запуск…',
  'tgpChipRunning': 'Прокси работает — ожидание Telegram',
  'tgpChipConnected': 'Telegram подключён',
  'tgpChipUpstream': 'Прокси работает — серверы Telegram недоступны',
  'tgpChipBlocked': 'Остановлен лимитом трафика',
  'tgpChipPortConflict': 'Порт занят',
  'tgpChipCrashed': 'Неожиданно остановлен',
  'tgpChipMissing': 'Файлы прокси не найдены',
  'tgpChipUnknown': 'Неизвестное состояние',
  'tgpRunningDesc': 'Прокси готов, но Telegram к нему ещё не подключился. Нажмите «Открыть в Telegram» ниже.',
  'tgpUpstreamDesc': 'Локальный прокси работает, но не может связаться с серверами Telegram. Повторные попытки идут автоматически.',
  'tgpBlockedDesc':
      'Прокси Telegram достиг лимита трафика и остановлен. Он запустится сам, когда лимит будет снят или закончится период.',
  'tgpPortConflictDesc': 'Этот порт занят другой программой. Выберите другой порт или «Автоматически».',
  'tgpMissingDesc': 'Файлы прокси Telegram отсутствуют в папке установки. Переустановите AETHONE.',
  'tgpAddress': 'Локальный адрес',
  'tgpRestart': 'Перезапустить прокси',
  'tgpSecConnect': 'Подключение Telegram',
  'tgpOpenTelegram': 'Открыть в Telegram',
  'tgpOpenTelegramDesc': 'Добавляет этот прокси в Telegram Desktop',
  'tgpOpenFailed': 'Не удалось открыть Telegram. Установлен ли Telegram Desktop?',
  'tgpCopyLink': 'Копировать ссылку',
  'tgpCopyLinkDesc': 'Ссылка tg://proxy вместе с секретом',
  'tgpLinkCopied': 'Ссылка скопирована',
  'tgpSecret': 'Секрет',
  'tgpSecretHidden': 'Секрет скрыт. Не передавайте его другим.',
  'tgpShowSecret': 'Показать',
  'tgpHideSecret': 'Скрыть',
  'tgpCopySecret': 'Копировать секрет',
  'tgpSecretCopied': 'Секрет скопирован',
  'tgpRegenerate': 'Создать новый секрет',
  'tgpRegenerateDesc': 'После этого прокси нужно заново добавить в Telegram',
  'tgpRegenerateTitle': 'Создать новый секрет?',
  'tgpRegenerateBody': 'Текущая ссылка перестанет работать, и прокси придётся снова добавить в Telegram.',
  'tgpRegenerateConfirm': 'Создать',
  'tgpCancel': 'Отмена',
  'tgpManualTitle': 'Ручная настройка в Telegram Desktop',
  'tgpManualSteps':
      '1. Settings → Advanced → Connection type\n2. Use custom proxy → Add proxy → MTPROTO\n3. Server: 127.0.0.1, Port: {port}, Secret: секрет выше\n4. Сохраните и выберите прокси.',
  'tgpSecPort': 'Порт',
  'tgpPortAuto': 'Автоматически',
  'tgpPortFixed': 'Фиксированный',
  'tgpPortAutoDesc': 'AETHONE выбирает свободный локальный порт (1443, если он свободен).',
  'tgpPortLabel': 'Порт (1–65535)',
  'tgpPortInvalid': 'Введите порт от 1 до 65535.',
  'tgpPortApply': 'Применить порт',
  'tgpSecDiag': 'Диагностика',
  'tgpDiagNote':
      'Собственные счётчики прокси с момента запуска (для диагностики). Расход для лимитов измеряет собственный счётчик AETHONE (Трафик).',
  'tgpSent': 'Отправлено',
  'tgpReceived': 'Получено',
  'tgpUpstream': 'Серверы Telegram',
  'tgpUpstreamOk': 'доступны',
  'tgpUpstreamFailing': 'недоступны',
  'tgpClientLine': 'Приложение Telegram',
  'tgpClientConnected': 'подключено',
  'tgpClientIdle': 'не подключено',
  'tgpRestarts': 'Перезапуски',
  'tgpVersion': 'Версия',
  'tgpLastError': 'Последняя ошибка',
  'tgpLastLine': 'Последнее сообщение',
  'tgpSecLog': 'Журнал',
  'tgpShowLog': 'Показать журнал',
  'tgpRefreshLog': 'Обновить',
  'tgpCopyLog': 'Копировать журнал',
  'tgpLogEmpty': 'Журнал пуст.',
  'tgpSecLimit': 'Лимит трафика',
  'tgpLimitDesc':
      'Трафик прокси Telegram учитывается отдельно от VPN и приложений. Блокирующий лимит останавливает прокси до снятия лимита.',
  'tgpUsedToday': 'Использовано сегодня',
  'tgpNoLimit': 'Лимит не задан',
  'tgpSetLimit': 'Задать лимит трафика',
  'tgpEditLimit': 'Изменить лимит трафика',
  'tgpLimitUnavailable': 'Лимиты сейчас недоступны: счётчик трафика не запущен.',
  'tgpBadge': 'Локальная служба',
  'tgpCardDesc': 'Telegram Desktop через локальный прокси — это не протокол VPN',
  'tgpTotal': 'Всего',
  'tgpOf': 'из',
  'tgpThreshold': 'Достигнуто {pct}% лимита',
};

const Map<String, String> _telegramProxyZh = {
  'tgpRetryAt': '下次自动重试',
  'tgpCrashLoop': '多次失败后已停止自动重试。请点击“重启代理”。',
  'tgpTitle': 'Telegram 代理',
  'tgpSubtitle': '供 Telegram Desktop 使用的本地代理',
  'tgpIntro': '本机上的本地代理，让 Telegram Desktop 通过 WebSocket 连接 Telegram 服务器。它独立于 VPN 运行：连接或断开 VPN 不会影响它。',
  'tgpEnable': 'Telegram 代理',
  'tgpEnableDesc': '立即启动本地代理，并在每次启动 AETHONE 时启动',
  'tgpUnavailable': '此版本不提供 Telegram 代理。',
  'tgpError': '代理没有响应 — 未做任何更改。',
  'tgpRetry': '重试',
  'tgpSecStatus': '状态',
  'tgpChipOff': '已关闭',
  'tgpChipStarting': '正在启动…',
  'tgpChipRunning': '代理运行中 — 等待 Telegram',
  'tgpChipConnected': 'Telegram 已连接',
  'tgpChipUpstream': '代理运行中 — 无法连接 Telegram 服务器',
  'tgpChipBlocked': '因流量限额已停止',
  'tgpChipPortConflict': '端口被占用',
  'tgpChipCrashed': '意外停止',
  'tgpChipMissing': '缺少代理文件',
  'tgpChipUnknown': '未知状态',
  'tgpRunningDesc': '代理已就绪，但 Telegram 尚未连接。请点击下方的“在 Telegram 中打开”。',
  'tgpUpstreamDesc': '本地代理正常，但无法连接 Telegram 服务器。它会自动重试。',
  'tgpBlockedDesc': 'Telegram 代理已达到流量限额并已停止。限额解除或周期结束后会自动重新启动。',
  'tgpPortConflictDesc': '该端口被其他程序占用。请选择其他端口或“自动”。',
  'tgpMissingDesc': '安装目录中没有 Telegram 代理文件。请重新安装 AETHONE。',
  'tgpAddress': '本地地址',
  'tgpRestart': '重启代理',
  'tgpSecConnect': '连接 Telegram',
  'tgpOpenTelegram': '在 Telegram 中打开',
  'tgpOpenTelegramDesc': '将此代理添加到 Telegram Desktop',
  'tgpOpenFailed': '无法打开 Telegram。是否已安装 Telegram Desktop？',
  'tgpCopyLink': '复制链接',
  'tgpCopyLinkDesc': '包含密钥的 tg://proxy 链接',
  'tgpLinkCopied': '链接已复制',
  'tgpSecret': '密钥',
  'tgpSecretHidden': '密钥已隐藏。请勿泄露。',
  'tgpShowSecret': '显示',
  'tgpHideSecret': '隐藏',
  'tgpCopySecret': '复制密钥',
  'tgpSecretCopied': '密钥已复制',
  'tgpRegenerate': '生成新密钥',
  'tgpRegenerateDesc': '之后需要用新链接重新设置 Telegram',
  'tgpRegenerateTitle': '生成新密钥？',
  'tgpRegenerateBody': '当前链接将失效，您需要重新将代理添加到 Telegram。',
  'tgpRegenerateConfirm': '生成',
  'tgpCancel': '取消',
  'tgpManualTitle': '在 Telegram Desktop 中手动设置',
  'tgpManualSteps':
      '1. Settings → Advanced → Connection type\n2. Use custom proxy → Add proxy → MTPROTO\n3. Server：127.0.0.1，Port：{port}，Secret：上面的密钥\n4. 保存并选择该代理。',
  'tgpSecPort': '端口',
  'tgpPortAuto': '自动',
  'tgpPortFixed': '固定',
  'tgpPortAutoDesc': 'AETHONE 会选择一个空闲的本地端口（若空闲则为 1443）。',
  'tgpPortLabel': '端口（1–65535）',
  'tgpPortInvalid': '请输入 1 到 65535 之间的端口。',
  'tgpPortApply': '应用端口',
  'tgpSecDiag': '诊断',
  'tgpDiagNote': '代理自启动以来的自身计数（用于诊断）。流量限额所用的用量来自 AETHONE 自身的计量（流量使用）。',
  'tgpSent': '已发送',
  'tgpReceived': '已接收',
  'tgpUpstream': 'Telegram 服务器',
  'tgpUpstreamOk': '可访问',
  'tgpUpstreamFailing': '失败',
  'tgpClientLine': 'Telegram 应用',
  'tgpClientConnected': '已连接',
  'tgpClientIdle': '未连接',
  'tgpRestarts': '重启次数',
  'tgpVersion': '版本',
  'tgpLastError': '最近错误',
  'tgpLastLine': '最近消息',
  'tgpSecLog': '日志',
  'tgpShowLog': '显示日志',
  'tgpRefreshLog': '刷新',
  'tgpCopyLog': '复制日志',
  'tgpLogEmpty': '日志为空。',
  'tgpSecLimit': '流量限额',
  'tgpLimitDesc': 'Telegram 代理的流量与 VPN 和应用分开统计。阻止型限额会停止代理，直到被解除。',
  'tgpUsedToday': '今日用量',
  'tgpNoLimit': '未设置限额',
  'tgpSetLimit': '设置流量限额',
  'tgpEditLimit': '编辑流量限额',
  'tgpLimitUnavailable': '流量限额暂不可用：流量计量未运行。',
  'tgpBadge': '本地服务',
  'tgpCardDesc': '通过本地代理的 Telegram Desktop — 不是 VPN 协议',
  'tgpTotal': '合计',
  'tgpOf': '/',
  'tgpThreshold': '已达到限额的 {pct}%',
};

const Map<String, String> _telegramProxyTk = {
  'tgpRetryAt': 'Indiki awtomatik synanyşyk',
  'tgpCrashLoop': 'Yzygiderli şowsuzlykdan soň awtomatik synanyşyklar duruzyldy. «Proksini täzeden işe girizmek» düwmesine basyň.',
  'tgpTitle': 'Telegram proksisi',
  'tgpSubtitle': 'Telegram Desktop üçin ýerli proksi',
  'tgpIntro':
      'Bu kompýuterdäki ýerli proksi: Telegram Desktop-y WebSocket arkaly Telegram serwerlerine birikdirýär. VPN-den aýratyn işleýär: VPN-i birikdirmek ýa-da kesmek oňa täsir etmeýär.',
  'tgpEnable': 'Telegram proksisi',
  'tgpEnableDesc': 'Ýerli proksini häzir we AETHONE her açylanda işe girizmek',
  'tgpUnavailable': 'Telegram proksisi bu wersiýada elýeterli däl.',
  'tgpError': 'Proksi jogap bermedi — hiç zat üýtgedilmedi.',
  'tgpRetry': 'Gaýtadan synanyş',
  'tgpSecStatus': 'Ýagdaý',
  'tgpChipOff': 'Öçük',
  'tgpChipStarting': 'Işe girizilýär…',
  'tgpChipRunning': 'Proksi işleýär — Telegram garaşylýar',
  'tgpChipConnected': 'Telegram birikdi',
  'tgpChipUpstream': 'Proksi işleýär — Telegram serwerlerine baryp bolmaýar',
  'tgpChipBlocked': 'Maglumat çägi sebäpli duruzyldy',
  'tgpChipPortConflict': 'Port eýýäm ulanylýar',
  'tgpChipCrashed': 'Garaşylmadyk ýagdaýda durdy',
  'tgpChipMissing': 'Proksi faýllary tapylmady',
  'tgpChipUnknown': 'Näbelli ýagdaý',
  'tgpRunningDesc': 'Proksi taýýar, ýöne Telegram oňa entek birikmedi. Aşakdaky «Telegram-da aç» düwmesine basyň.',
  'tgpUpstreamDesc': 'Ýerli proksi işleýär, ýöne Telegram serwerlerine birikip bilmeýär. Özbaşdak gaýtadan synanyşýar.',
  'tgpBlockedDesc':
      'Telegram proksisi maglumat çägine ýetdi we duruzyldy. Çäk boşadylanda ýa-da döwür gutaranda özbaşdak täzeden işe girýär.',
  'tgpPortConflictDesc': 'Bu porty başga programma ulanýar. Başga port ýa-da «Awtomatik» saýlaň.',
  'tgpMissingDesc': 'Telegram proksisiniň faýllary gurnama bukjasynda ýok. AETHONE-ni täzeden guruň.',
  'tgpAddress': 'Ýerli salgy',
  'tgpRestart': 'Proksini täzeden işe girizmek',
  'tgpSecConnect': 'Telegram-y birikdirmek',
  'tgpOpenTelegram': 'Telegram-da aç',
  'tgpOpenTelegramDesc': 'Bu proksini Telegram Desktop-a goşýar',
  'tgpOpenFailed': 'Telegram açylmady. Telegram Desktop gurnalanmy?',
  'tgpCopyLink': 'Baglanyşygy göçür',
  'tgpCopyLinkDesc': 'Gizlin açarly tg://proxy baglanyşygy',
  'tgpLinkCopied': 'Baglanyşyk göçürildi',
  'tgpSecret': 'Gizlin açar',
  'tgpSecretHidden': 'Gizlin açar gizlenen. Ony hiç kime bermäň.',
  'tgpShowSecret': 'Görkez',
  'tgpHideSecret': 'Gizle',
  'tgpCopySecret': 'Açary göçür',
  'tgpSecretCopied': 'Açar göçürildi',
  'tgpRegenerate': 'Täze gizlin açar döret',
  'tgpRegenerateDesc': 'Soňra proksini Telegram-a täzeden goşmaly bolarsyňyz',
  'tgpRegenerateTitle': 'Täze gizlin açar döredilsinmi?',
  'tgpRegenerateBody': 'Häzirki baglanyşyk işlemez we proksini Telegram-a täzeden goşmaly bolarsyňyz.',
  'tgpRegenerateConfirm': 'Döret',
  'tgpCancel': 'Ýatyr',
  'tgpManualTitle': 'Telegram Desktop-da el bilen sazlamak',
  'tgpManualSteps':
      '1. Settings → Advanced → Connection type\n2. Use custom proxy → Add proxy → MTPROTO\n3. Server: 127.0.0.1, Port: {port}, Secret: ýokardaky açar\n4. Ýatda saklaň we proksini saýlaň.',
  'tgpSecPort': 'Port',
  'tgpPortAuto': 'Awtomatik',
  'tgpPortFixed': 'Kesgitli',
  'tgpPortAutoDesc': 'AETHONE boş ýerli port saýlaýar (boş bolsa 1443).',
  'tgpPortLabel': 'Port (1–65535)',
  'tgpPortInvalid': '1 bilen 65535 aralygynda port giriziň.',
  'tgpPortApply': 'Porty ulan',
  'tgpSecDiag': 'Diagnostika',
  'tgpDiagNote':
      'Proksiniň işe girenden bäri öz hasaplaýjylary (diagnostika üçin). Çäkler üçin sarp edilişi AETHONE-niň öz ölçeýjisi ölçeýär.',
  'tgpSent': 'Iberildi',
  'tgpReceived': 'Alyndy',
  'tgpUpstream': 'Telegram serwerleri',
  'tgpUpstreamOk': 'elýeterli',
  'tgpUpstreamFailing': 'şowsuz',
  'tgpClientLine': 'Telegram programmasy',
  'tgpClientConnected': 'birikdi',
  'tgpClientIdle': 'birikmedi',
  'tgpRestarts': 'Täzeden işe girizmeler',
  'tgpVersion': 'Wersiýa',
  'tgpLastError': 'Soňky ýalňyşlyk',
  'tgpLastLine': 'Soňky habar',
  'tgpSecLog': 'Žurnal',
  'tgpShowLog': 'Žurnaly görkez',
  'tgpRefreshLog': 'Täzele',
  'tgpCopyLog': 'Žurnaly göçür',
  'tgpLogEmpty': 'Žurnal boş.',
  'tgpSecLimit': 'Maglumat çägi',
  'tgpLimitDesc':
      'Telegram proksisiniň trafigi VPN-den we programmalardan aýratyn ölçenýär. Petikleýji çäk proksini boşadylýança duruzýar.',
  'tgpUsedToday': 'Şu gün ulanyldy',
  'tgpNoLimit': 'Çäk bellenmedi',
  'tgpSetLimit': 'Maglumat çägini belle',
  'tgpEditLimit': 'Maglumat çägini üýtget',
  'tgpLimitUnavailable': 'Çäkler häzir elýeterli däl: trafik ölçeýjisi işlemeýär.',
  'tgpBadge': 'Ýerli hyzmat',
  'tgpCardDesc': 'Ýerli proksi arkaly Telegram Desktop — VPN protokoly däl',
  'tgpTotal': 'Jemi',
  'tgpOf': '/',
  'tgpThreshold': 'Çägiň {pct}%-ine ýetdi',
};
