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

  // UI redesign
  String get tgpDescOff => _tgp('tgpDescOff');
  String get tgpDescStarting => _tgp('tgpDescStarting');
  String get tgpDescWaiting => _tgp('tgpDescWaiting');
  String get tgpDescConnected => _tgp('tgpDescConnected');
  String get tgpDescUpstream => _tgp('tgpDescUpstream');
  String get tgpDescBlocked => _tgp('tgpDescBlocked');
  String tgpDescPortConflict(int port) => _tgp('tgpDescPortConflict').replaceAll('{port}', '$port');
  String get tgpDescCrashed => _tgp('tgpDescCrashed');
  String get tgpDescUnknown => _tgp('tgpDescUnknown');

  // the hero's traffic-based states (TgProxyHealth)
  String get tgpChipChecking => _tgp('tgpChipChecking');
  String get tgpChipDegraded => _tgp('tgpChipDegraded');
  String get tgpChipReconnecting => _tgp('tgpChipReconnecting');
  String get tgpChipQuiet => _tgp('tgpChipQuiet');
  String get tgpDescChecking => _tgp('tgpDescChecking');
  String get tgpDescDegraded => _tgp('tgpDescDegraded');
  String get tgpDescReconnecting => _tgp('tgpDescReconnecting');
  String get tgpDescQuiet => _tgp('tgpDescQuiet');

  /// «Down 12 KB/s · Up 3 KB/s» (figures already formatted)
  String tgpRateLine(String down, String up) => _tgp('tgpRateLine').replaceAll('{down}', down).replaceAll('{up}', up);
  String get tgpUpdatedNow => _tgp('tgpUpdatedNow');
  String tgpUpdatedSec(int n) => _tgp('tgpUpdatedSec').replaceAll('{n}', '$n');
  String tgpUpdatedMin(int n) => _tgp('tgpUpdatedMin').replaceAll('{n}', '$n');
  String get tgpCheckingNow => _tgp('tgpCheckingNow');
  String get tgpActTurnOn => _tgp('tgpActTurnOn');
  String get tgpActRestart => _tgp('tgpActRestart');
  String get tgpActChangePort => _tgp('tgpActChangePort');
  String get tgpActRaiseLimit => _tgp('tgpActRaiseLimit');
  String get tgpActViewLog => _tgp('tgpActViewLog');
  String get tgpActRefresh => _tgp('tgpActRefresh');
  String tgpRetryIn(String time) => _tgp('tgpRetryIn').replaceAll('{time}', time);
  String get tgpLoading => _tgp('tgpLoading');
  String get tgpConnectLead => _tgp('tgpConnectLead');
  String get tgpConnectOffNote => _tgp('tgpConnectOffNote');
  String get tgpManualLead => _tgp('tgpManualLead');
  String get tgpStep1 => _tgp('tgpStep1');
  String get tgpStep2 => _tgp('tgpStep2');
  String get tgpStep3 => _tgp('tgpStep3');
  String get tgpServer => _tgp('tgpServer');
  String get tgpPortName => _tgp('tgpPortName');
  String get tgpCopy => _tgp('tgpCopy');
  String get tgpCopied => _tgp('tgpCopied');
  String get tgpPortDefault => _tgp('tgpPortDefault');
  String tgpPortCustom(int port) => _tgp('tgpPortCustom').replaceAll('{port}', '$port');
  String tgpPortAutoNow(int port) => _tgp('tgpPortAutoNow').replaceAll('{port}', '$port');
  String get tgpPortChange => _tgp('tgpPortChange');
  String tgpPortReset(int port) => _tgp('tgpPortReset').replaceAll('{port}', '$port');
  String get tgpPortDialogTitle => _tgp('tgpPortDialogTitle');
  String get tgpPortDialogBody => _tgp('tgpPortDialogBody');
  String get tgpPortRange => _tgp('tgpPortRange');
  String tgpPortBusy(int port) => _tgp('tgpPortBusy').replaceAll('{port}', '$port');
  String tgpPortFree(int port) => _tgp('tgpPortFree').replaceAll('{port}', '$port');
  String get tgpSave => _tgp('tgpSave');
  String get tgpPortSaved => _tgp('tgpPortSaved');
  String get tgpSecStartup => _tgp('tgpSecStartup');
  String get tgpAutoStartHint => _tgp('tgpAutoStartHint');
  String get tgpStartupNote => _tgp('tgpStartupNote');
  String get tgpOpenDataManager => _tgp('tgpOpenDataManager');
  String get tgpOpenDataManagerDesc => _tgp('tgpOpenDataManagerDesc');
  String get tgpRelease1h => _tgp('tgpRelease1h');
  String get tgpReleaseDay => _tgp('tgpReleaseDay');
  String get tgpSecAdvanced => _tgp('tgpSecAdvanced');
  String get tgpAdvancedDesc => _tgp('tgpAdvancedDesc');
  String get tgpAutoRecovery => _tgp('tgpAutoRecovery');
  String get tgpAutoRecoveryOn => _tgp('tgpAutoRecoveryOn');
  String get tgpLogAll => _tgp('tgpLogAll');
  String get tgpLogErrors => _tgp('tgpLogErrors');
  String get tgpLogNoErrors => _tgp('tgpLogNoErrors');
  String get tgpLogCopied => _tgp('tgpLogCopied');
  String get tgpLogLoading => _tgp('tgpLogLoading');
  String get tgpOpenSettings => _tgp('tgpOpenSettings');

  /// A limit's period / action in words (an unknown value stays as sent).
  String tgpPeriod(String p) {
    final v = _tgp('tgpPeriod$p');
    return v == 'tgpPeriod$p' ? p : v;
  }

  String tgpRuleAction(String a) {
    final v = _tgp('tgpRule$a');
    return v == 'tgpRule$a' ? a : v;
  }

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
  'tgpPortConflictDesc': 'برنامهٔ دیگری از این پورت استفاده می‌کند. پورت را تغییر دهید یا آن برنامه را ببندید.',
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
  'tgpPortLabel': 'پورت (۱۰۲۴ تا ۶۵۵۳۵)',
  'tgpPortInvalid': 'پورتی بین ۱۰۲۴ و ۶۵۵۳۵ وارد کنید.',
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
  // UI redesign (fixed default port 1443, hero status, startup)
  'tgpDescOff': 'روشنش کنید تا تلگرام دسکتاپ روی همین رایانه از طریق ایتن وصل شود — با VPN یا بدون آن.',
  'tgpDescStarting': 'پروکسی محلی در حال آماده شدن است. چند ثانیه طول می‌کشد.',
  'tgpDescWaiting': 'پروکسی روشن است. یک بار آن را به تلگرام اضافه کنید تا از این به بعد از آن استفاده کند.',
  'tgpDescConnected': 'تلگرام دسکتاپ از پروکسی استفاده می‌کند. کار دیگری لازم نیست.',
  'tgpDescUpstream': 'سرورهای تلگرام در دسترس نیستند — اتصال شبکه را بررسی کنید. پروکسی محلی روشن است ولی هیچ پاسخی از تلگرام نمی‌رسد. خودش دوباره تلاش می‌کند؛ وقتی شبکه برگشت، راه‌اندازی دوباره کمک می‌کند.',
  'tgpDescBlocked': 'پروکسی به سقف مصرفش رسیده و متوقف شده است. با پایان دوره دوباره روشن می‌شود — یا همین حالا سقف را بالا ببرید.',
  'tgpDescPortConflict': 'برنامهٔ دیگری از پورت {port} استفاده می‌کند و پروکسی نمی‌تواند شروع شود. پورت دیگری انتخاب کنید یا آن برنامه را ببندید.',
  'tgpDescCrashed': 'پروکسی ناگهان متوقف شد. ایتن خودکار دوباره راهش می‌اندازد.',
  'tgpDescUnknown': 'ایتن نتوانست وضعیت پروکسی را بخواند. برای تلاش دوباره «تازه‌سازی» را بزنید.',
  'tgpActTurnOn': 'روشن کردن',
  'tgpActRestart': 'راه‌اندازی دوباره',
  'tgpActChangePort': 'تغییر پورت',
  'tgpActRaiseLimit': 'افزایش سقف',
  'tgpActViewLog': 'دیدن گزارش',
  'tgpActRefresh': 'تازه‌سازی',
  'tgpRetryIn': 'تلاش خودکار بعدی تا {time} دیگر',
  'tgpLoading': 'در حال خواندن وضعیت پروکسی…',
  'tgpConnectLead': 'با یک کلیک پروکسی به تلگرام دسکتاپ اضافه می‌شود.',
  'tgpConnectOffNote': 'اول پروکسی را روشن کنید — تلگرام فقط وقتی روشن است می‌تواند از آن استفاده کند.',
  'tgpManualLead': 'یا دستی تنظیمش کنید',
  'tgpStep1': 'در تلگرام: Settings › Advanced › Connection type › Use custom proxy',
  'tgpStep2': 'Add proxy › MTPROTO را بزنید و این‌ها را وارد کنید:',
  'tgpStep3': 'ذخیره کنید و پروکسی را در فهرست انتخاب کنید.',
  'tgpServer': 'سرور (Server)',
  'tgpPortName': 'پورت (Port)',
  'tgpCopy': 'کپی',
  'tgpCopied': 'کپی شد',
  'tgpPortDefault': 'پورت پیش‌فرض',
  'tgpPortCustom': 'پورت انتخابی شما (پیش‌فرض {port})',
  'tgpPortAutoNow': 'انتخاب خودکار (پیش‌فرض {port})',
  'tgpPortChange': 'تغییر',
  'tgpPortReset': 'بازگشت به {port}',
  'tgpPortDialogTitle': 'پورت پروکسی',
  'tgpPortDialogBody': 'تلگرام به این پورت روی 127.0.0.1 وصل می‌شود. بعد از تغییر، پروکسی را دوباره به تلگرام اضافه کنید.',
  'tgpPortRange': 'عددی از ۱۰۲۴ تا ۶۵۵۳۵',
  'tgpPortBusy': 'پورت {port} روی این رایانه اشغال به نظر می‌رسد — شاید برنامهٔ دیگری از آن استفاده کند.',
  'tgpPortFree': 'پورت {port} آزاد است.',
  'tgpSave': 'ذخیره',
  'tgpPortSaved': 'پورت تغییر کرد — پروکسی را دوباره به تلگرام اضافه کنید.',
  'tgpSecStartup': 'اجرای خودکار',
  'tgpAutoStartHint': 'همان تنظیمِ «تنظیمات عمومی» است — تغییرش در اینجا، آنجا را هم تغییر می‌دهد.',
  'tgpStartupNote': 'تا وقتی پروکسی تلگرام روشن است، همراه با ایتن شروع به کار می‌کند.',
  'tgpOpenDataManager': 'باز کردن در مدیریت داده',
  'tgpOpenDataManagerDesc': 'همهٔ برنامه‌ها، سقف‌ها و تاریخچه',
  'tgpRelease1h': 'اجازه برای ۱ ساعت دیگر',
  'tgpReleaseDay': 'اجازه تا فردا',
  'tgpSecAdvanced': 'پیشرفته',
  'tgpAdvancedDesc': 'راه‌اندازی دوباره، کلید جدید، بازیابی، عیب‌یابی و گزارش',
  'tgpAutoRecovery': 'بازیابی خودکار',
  'tgpAutoRecoveryOn': 'اگر پروکسی متوقف شود، ایتن خودش دوباره روشنش می‌کند.',
  'tgpLogAll': 'همه',
  'tgpLogErrors': 'خطاها',
  'tgpLogNoErrors': 'خطایی در گزارش نیست.',
  'tgpLogCopied': 'گزارش کپی شد',
  'tgpLogLoading': 'در حال خواندن گزارش…',
  'tgpOpenSettings': 'تنظیمات پروکسی',
  'tgpPeriodDAILY': 'روزانه',
  'tgpPeriodWEEKLY': 'هفتگی',
  'tgpPeriodMONTHLY': 'ماهانه',
  'tgpPeriodBILLING': 'دورهٔ صورت‌حساب',
  'tgpPeriodCUSTOM': 'سفارشی',
  'tgpRuleBLOCK': 'مسدود',
  'tgpRuleNOTIFY': 'هشدار',
  'tgpChipChecking': 'در حال بررسی اتصال…',
  'tgpChipDegraded': 'کار می‌کند — برخی سرورهای تلگرام در دسترس نیستند',
  'tgpChipReconnecting': 'در حال اتصال دوباره…',
  'tgpChipQuiet': 'پروکسی روشن — فعلاً ترافیکی نیست',
  'tgpDescChecking': 'تلگرام دارد از طریق پروکسی وصل می‌شود. در حال بررسی پاسخ سرورهای آن…',
  'tgpDescDegraded': 'تلگرام کار می‌کند ولی برخی از سرورهایش پاسخ نمی‌دهند؛ ممکن است بعضی گفتگوها یا رسانه‌ها کند باز شوند. اگر ادامه داشت، پروکسی را دوباره راه بیندازید.',
  'tgpDescReconnecting': 'اتصال عوض شد (شبکه، VPN یا راه‌اندازی دوبارهٔ پروکسی). پروکسی دارد دوباره به تلگرام وصل می‌شود — معمولاً چند ثانیه طول می‌کشد.',
  'tgpDescQuiet': 'تلگرام از پروکسی استفاده کرده است و فعلاً چیزی رد و بدل نمی‌شود. هر وقت تلگرام نیاز داشته باشد، پیام‌ها از همین مسیر می‌روند.',
  'tgpRateLine': 'دریافت {down}/ثانیه · ارسال {up}/ثانیه',
  'tgpUpdatedNow': 'همین حالا به‌روز شد',
  'tgpUpdatedSec': '{n} ثانیه پیش به‌روز شد',
  'tgpUpdatedMin': '{n} دقیقه پیش به‌روز شد',
  'tgpCheckingNow': 'در حال بررسی…',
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
  'tgpPortConflictDesc': 'Another program uses this port. Change the port or close that program.',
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
  'tgpPortLabel': 'Port (1024–65535)',
  'tgpPortInvalid': 'Enter a port from 1024 to 65535.',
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
  // UI redesign (fixed default port 1443, hero status, startup)
  'tgpDescOff': 'Turn it on so Telegram Desktop can connect through AETHONE on this computer — with or without the VPN.',
  'tgpDescStarting': 'Getting the local proxy ready. This takes a few seconds.',
  'tgpDescWaiting': 'The proxy is running. Add it to Telegram once and Telegram will use it from then on.',
  'tgpDescConnected': 'Telegram Desktop is using the proxy. Nothing else to do.',
  'tgpDescUpstream': 'Telegram servers unreachable — check your network. The local proxy runs, but nothing comes back from Telegram. It keeps retrying; once the network is back, a restart helps.',
  'tgpDescBlocked': 'The proxy used up its data limit and is paused. It resumes when the period ends — or raise the limit now.',
  'tgpDescPortConflict': 'Another program is using port {port}, so the proxy can\'t start. Choose another port or close that program.',
  'tgpDescCrashed': 'The proxy stopped unexpectedly. AETHONE restarts it automatically.',
  'tgpDescUnknown': 'AETHONE couldn\'t read the proxy\'s state. Refresh to try again.',
  'tgpActTurnOn': 'Turn on',
  'tgpActRestart': 'Restart',
  'tgpActChangePort': 'Change port',
  'tgpActRaiseLimit': 'Raise limit',
  'tgpActViewLog': 'View log',
  'tgpActRefresh': 'Refresh',
  'tgpRetryIn': 'Next automatic try in {time}',
  'tgpLoading': 'Loading the proxy status…',
  'tgpConnectLead': 'One click adds the proxy to Telegram Desktop.',
  'tgpConnectOffNote': 'Turn the proxy on first — Telegram can use it only while it runs.',
  'tgpManualLead': 'Or set it up by hand',
  'tgpStep1': 'In Telegram open Settings › Advanced › Connection type › Use custom proxy.',
  'tgpStep2': 'Choose Add proxy › MTPROTO and fill in:',
  'tgpStep3': 'Save, then select the proxy in the list.',
  'tgpServer': 'Server',
  'tgpPortName': 'Port',
  'tgpCopy': 'Copy',
  'tgpCopied': 'Copied',
  'tgpPortDefault': 'Default port',
  'tgpPortCustom': 'Your port (default {port})',
  'tgpPortAutoNow': 'Chosen automatically (default {port})',
  'tgpPortChange': 'Change',
  'tgpPortReset': 'Reset to {port}',
  'tgpPortDialogTitle': 'Proxy port',
  'tgpPortDialogBody': 'Telegram connects to this port on 127.0.0.1. After a change, add the proxy to Telegram again.',
  'tgpPortRange': 'A number from 1024 to 65535',
  'tgpPortBusy': 'Port {port} looks busy on this computer — another program may be using it.',
  'tgpPortFree': 'Port {port} is free.',
  'tgpSave': 'Save',
  'tgpPortSaved': 'Port changed — add the proxy to Telegram again.',
  'tgpSecStartup': 'Startup',
  'tgpAutoStartHint': 'The same setting as in General settings — changing it here changes it there too.',
  'tgpStartupNote': 'While the Telegram Proxy is on, it starts together with AETHONE.',
  'tgpOpenDataManager': 'Open in Data Manager',
  'tgpOpenDataManagerDesc': 'All apps, limits and history',
  'tgpRelease1h': 'Allow 1 more hour',
  'tgpReleaseDay': 'Allow until tomorrow',
  'tgpSecAdvanced': 'Advanced',
  'tgpAdvancedDesc': 'Restart, new secret, recovery, diagnostics and log',
  'tgpAutoRecovery': 'Automatic recovery',
  'tgpAutoRecoveryOn': 'If the proxy stops, AETHONE starts it again by itself.',
  'tgpLogAll': 'All',
  'tgpLogErrors': 'Errors',
  'tgpLogNoErrors': 'No errors in the log.',
  'tgpLogCopied': 'Log copied',
  'tgpLogLoading': 'Reading the log…',
  'tgpOpenSettings': 'Proxy settings',
  'tgpPeriodDAILY': 'Daily',
  'tgpPeriodWEEKLY': 'Weekly',
  'tgpPeriodMONTHLY': 'Monthly',
  'tgpPeriodBILLING': 'Billing cycle',
  'tgpPeriodCUSTOM': 'Custom',
  'tgpRuleBLOCK': 'Block',
  'tgpRuleNOTIFY': 'Notify',
  'tgpChipChecking': 'Checking connection…',
  'tgpChipDegraded': 'Working — some Telegram servers unreachable',
  'tgpChipReconnecting': 'Reconnecting…',
  'tgpChipQuiet': 'Proxy running — no traffic right now',
  'tgpDescChecking': 'Telegram is connecting through the proxy. Checking that its servers answer…',
  'tgpDescDegraded': 'Telegram works, but some of its servers don\'t answer, so some chats or media may load slowly. If it lasts, restart the proxy.',
  'tgpDescReconnecting': 'The connection changed (the network, the VPN or a proxy restart). Reconnecting to Telegram — this usually takes a few seconds.',
  'tgpDescQuiet': 'Telegram has used the proxy; nothing is being sent right now. Messages go through as soon as Telegram needs it.',
  'tgpRateLine': 'Down {down}/s · Up {up}/s',
  'tgpUpdatedNow': 'Updated just now',
  'tgpUpdatedSec': 'Updated {n} s ago',
  'tgpUpdatedMin': 'Updated {n} min ago',
  'tgpCheckingNow': 'Checking…',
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
  'tgpPortConflictDesc': 'Этот порт занят другой программой. Смените порт или закройте ту программу.',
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
  'tgpPortLabel': 'Порт (1024–65535)',
  'tgpPortInvalid': 'Введите порт от 1024 до 65535.',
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
  // UI redesign (fixed default port 1443, hero status, startup)
  'tgpDescOff': 'Включите, чтобы Telegram Desktop на этом компьютере подключался через AETHONE — с VPN или без.',
  'tgpDescStarting': 'Локальный прокси запускается. Это займёт несколько секунд.',
  'tgpDescWaiting': 'Прокси работает. Добавьте его в Telegram один раз — дальше Telegram будет пользоваться им сам.',
  'tgpDescConnected': 'Telegram Desktop пользуется прокси. Больше ничего делать не нужно.',
  'tgpDescUpstream': 'Серверы Telegram недоступны — проверьте подключение к сети. Локальный прокси работает, но от Telegram ничего не приходит. Он продолжает попытки; когда сеть вернётся, поможет перезапуск.',
  'tgpDescBlocked': 'Прокси израсходовал лимит трафика и приостановлен. Он возобновится в конце периода — или увеличьте лимит сейчас.',
  'tgpDescPortConflict': 'Порт {port} занят другой программой, поэтому прокси не может запуститься. Выберите другой порт или закройте ту программу.',
  'tgpDescCrashed': 'Прокси неожиданно остановился. AETHONE перезапустит его автоматически.',
  'tgpDescUnknown': 'AETHONE не удалось узнать состояние прокси. Обновите, чтобы попробовать снова.',
  'tgpActTurnOn': 'Включить',
  'tgpActRestart': 'Перезапустить',
  'tgpActChangePort': 'Сменить порт',
  'tgpActRaiseLimit': 'Увеличить лимит',
  'tgpActViewLog': 'Открыть журнал',
  'tgpActRefresh': 'Обновить',
  'tgpRetryIn': 'Следующая автоматическая попытка через {time}',
  'tgpLoading': 'Загружаем состояние прокси…',
  'tgpConnectLead': 'Один клик — и прокси добавлен в Telegram Desktop.',
  'tgpConnectOffNote': 'Сначала включите прокси — Telegram может пользоваться им, только пока он работает.',
  'tgpManualLead': 'Или настройте вручную',
  'tgpStep1': 'В Telegram откройте Settings › Advanced › Connection type › Use custom proxy.',
  'tgpStep2': 'Выберите Add proxy › MTPROTO и заполните:',
  'tgpStep3': 'Сохраните и выберите прокси в списке.',
  'tgpServer': 'Сервер',
  'tgpPortName': 'Порт',
  'tgpCopy': 'Копировать',
  'tgpCopied': 'Скопировано',
  'tgpPortDefault': 'Порт по умолчанию',
  'tgpPortCustom': 'Ваш порт (по умолчанию {port})',
  'tgpPortAutoNow': 'Выбран автоматически (по умолчанию {port})',
  'tgpPortChange': 'Изменить',
  'tgpPortReset': 'Вернуть {port}',
  'tgpPortDialogTitle': 'Порт прокси',
  'tgpPortDialogBody': 'Telegram подключается к этому порту на 127.0.0.1. После изменения добавьте прокси в Telegram заново.',
  'tgpPortRange': 'Число от 1024 до 65535',
  'tgpPortBusy': 'Порт {port} на этом компьютере, похоже, занят — возможно, его использует другая программа.',
  'tgpPortFree': 'Порт {port} свободен.',
  'tgpSave': 'Сохранить',
  'tgpPortSaved': 'Порт изменён — добавьте прокси в Telegram заново.',
  'tgpSecStartup': 'Автозапуск',
  'tgpAutoStartHint': 'Это та же настройка, что и в разделе «Общие»: меняете здесь — меняется и там.',
  'tgpStartupNote': 'Пока прокси Telegram включён, он запускается вместе с AETHONE.',
  'tgpOpenDataManager': 'Открыть в менеджере данных',
  'tgpOpenDataManagerDesc': 'Все приложения, лимиты и история',
  'tgpRelease1h': 'Разрешить ещё 1 час',
  'tgpReleaseDay': 'Разрешить до завтра',
  'tgpSecAdvanced': 'Дополнительно',
  'tgpAdvancedDesc': 'Перезапуск, новый ключ, восстановление, диагностика и журнал',
  'tgpAutoRecovery': 'Автовосстановление',
  'tgpAutoRecoveryOn': 'Если прокси остановится, AETHONE сам запустит его снова.',
  'tgpLogAll': 'Все',
  'tgpLogErrors': 'Ошибки',
  'tgpLogNoErrors': 'В журнале нет ошибок.',
  'tgpLogCopied': 'Журнал скопирован',
  'tgpLogLoading': 'Читаем журнал…',
  'tgpOpenSettings': 'Настройки прокси',
  'tgpPeriodDAILY': 'Ежедневно',
  'tgpPeriodWEEKLY': 'Еженедельно',
  'tgpPeriodMONTHLY': 'Ежемесячно',
  'tgpPeriodBILLING': 'Расчётный период',
  'tgpPeriodCUSTOM': 'Свой период',
  'tgpRuleBLOCK': 'Блокировать',
  'tgpRuleNOTIFY': 'Уведомить',
  'tgpChipChecking': 'Проверка соединения…',
  'tgpChipDegraded': 'Работает — часть серверов Telegram недоступна',
  'tgpChipReconnecting': 'Переподключение…',
  'tgpChipQuiet': 'Прокси работает — сейчас нет трафика',
  'tgpDescChecking': 'Telegram подключается через прокси. Проверяем, отвечают ли его серверы…',
  'tgpDescDegraded': 'Telegram работает, но часть его серверов не отвечает, поэтому некоторые чаты или медиа могут загружаться медленно. Если это не проходит, перезапустите прокси.',
  'tgpDescReconnecting': 'Подключение изменилось (сеть, VPN или перезапуск прокси). Прокси заново подключается к Telegram — обычно это занимает несколько секунд.',
  'tgpDescQuiet': 'Telegram уже пользовался прокси; сейчас ничего не передаётся. Сообщения пойдут, как только это понадобится Telegram.',
  'tgpRateLine': 'Приём {down}/с · Отправка {up}/с',
  'tgpUpdatedNow': 'Обновлено только что',
  'tgpUpdatedSec': 'Обновлено {n} с назад',
  'tgpUpdatedMin': 'Обновлено {n} мин назад',
  'tgpCheckingNow': 'Проверка…',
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
  'tgpPortConflictDesc': '另一个程序正在使用此端口。请更换端口或关闭那个程序。',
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
  'tgpPortAutoDesc': 'AETHONE 会选择一个空闲的本地端口（若 1443 空闲则用 1443）。',
  'tgpPortLabel': '端口（1024–65535）',
  'tgpPortInvalid': '请输入 1024 到 65535 之间的端口。',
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
  // UI redesign (fixed default port 1443, hero status, startup)
  'tgpDescOff': '开启后，本机的 Telegram Desktop 即可通过 AETHONE 连接——无论是否开启 VPN。',
  'tgpDescStarting': '正在准备本地代理，需要几秒钟。',
  'tgpDescWaiting': '代理正在运行。只需在 Telegram 中添加一次，之后 Telegram 会一直使用它。',
  'tgpDescConnected': 'Telegram Desktop 正在使用代理，无需其他操作。',
  'tgpDescUpstream': '无法连接 Telegram 服务器——请检查网络。本地代理正在运行，但没有收到来自 Telegram 的任何数据。它会继续重试；网络恢复后重启代理会有帮助。',
  'tgpDescBlocked': '代理已用完流量上限并暂停。周期结束时会自动恢复——也可以现在提高上限。',
  'tgpDescPortConflict': '端口 {port} 被其他程序占用，代理无法启动。请换一个端口或关闭那个程序。',
  'tgpDescCrashed': '代理意外停止。AETHONE 会自动重启它。',
  'tgpDescUnknown': 'AETHONE 无法读取代理状态。请刷新重试。',
  'tgpActTurnOn': '开启',
  'tgpActRestart': '重启',
  'tgpActChangePort': '更换端口',
  'tgpActRaiseLimit': '提高上限',
  'tgpActViewLog': '查看日志',
  'tgpActRefresh': '刷新',
  'tgpRetryIn': '{time} 后自动重试',
  'tgpLoading': '正在读取代理状态…',
  'tgpConnectLead': '一键把代理添加到 Telegram Desktop。',
  'tgpConnectOffNote': '请先开启代理——只有代理运行时 Telegram 才能使用它。',
  'tgpManualLead': '或者手动设置',
  'tgpStep1': '在 Telegram 中打开 Settings › Advanced › Connection type › Use custom proxy。',
  'tgpStep2': '选择 Add proxy › MTPROTO，然后填写：',
  'tgpStep3': '保存，然后在列表中选择该代理。',
  'tgpServer': '服务器',
  'tgpPortName': '端口',
  'tgpCopy': '复制',
  'tgpCopied': '已复制',
  'tgpPortDefault': '默认端口',
  'tgpPortCustom': '自定义端口（默认 {port}）',
  'tgpPortAutoNow': '自动选择（默认 {port}）',
  'tgpPortChange': '更改',
  'tgpPortReset': '恢复为 {port}',
  'tgpPortDialogTitle': '代理端口',
  'tgpPortDialogBody': 'Telegram 通过 127.0.0.1 上的这个端口连接。更改后，请在 Telegram 中重新添加代理。',
  'tgpPortRange': '1024 到 65535 之间的数字',
  'tgpPortBusy': '端口 {port} 在本机上似乎已被占用——可能有其他程序在使用。',
  'tgpPortFree': '端口 {port} 可用。',
  'tgpSave': '保存',
  'tgpPortSaved': '端口已更改——请在 Telegram 中重新添加代理。',
  'tgpSecStartup': '开机启动',
  'tgpAutoStartHint': '与“通用设置”中的是同一个设置——在这里更改，那里也会同步更改。',
  'tgpStartupNote': '只要 Telegram 代理处于开启状态，它就会随 AETHONE 一起启动。',
  'tgpOpenDataManager': '在数据管理中打开',
  'tgpOpenDataManagerDesc': '所有应用、上限和历史记录',
  'tgpRelease1h': '再允许 1 小时',
  'tgpReleaseDay': '允许到明天',
  'tgpSecAdvanced': '高级',
  'tgpAdvancedDesc': '重启、新密钥、恢复、诊断和日志',
  'tgpAutoRecovery': '自动恢复',
  'tgpAutoRecoveryOn': '如果代理停止，AETHONE 会自动再次启动它。',
  'tgpLogAll': '全部',
  'tgpLogErrors': '错误',
  'tgpLogNoErrors': '日志中没有错误。',
  'tgpLogCopied': '日志已复制',
  'tgpLogLoading': '正在读取日志…',
  'tgpOpenSettings': '代理设置',
  'tgpPeriodDAILY': '每天',
  'tgpPeriodWEEKLY': '每周',
  'tgpPeriodMONTHLY': '每月',
  'tgpPeriodBILLING': '计费周期',
  'tgpPeriodCUSTOM': '自定义',
  'tgpRuleBLOCK': '阻止',
  'tgpRuleNOTIFY': '通知',
  'tgpChipChecking': '正在检查连接…',
  'tgpChipDegraded': '正常工作 — 部分 Telegram 服务器无法连接',
  'tgpChipReconnecting': '正在重新连接…',
  'tgpChipQuiet': '代理运行中 — 当前无流量',
  'tgpDescChecking': 'Telegram 正在通过代理连接，正在检查其服务器是否响应…',
  'tgpDescDegraded': 'Telegram 可以使用，但部分服务器没有响应，某些聊天或媒体可能加载较慢。如果持续存在，请重启代理。',
  'tgpDescReconnecting': '连接发生了变化（网络、VPN 或代理重启）。正在重新连接 Telegram，通常只需几秒钟。',
  'tgpDescQuiet': 'Telegram 已使用过代理，目前没有数据传输。Telegram 需要时消息会立即通过代理发送。',
  'tgpRateLine': '下载 {down}/秒 · 上传 {up}/秒',
  'tgpUpdatedNow': '刚刚更新',
  'tgpUpdatedSec': '{n} 秒前更新',
  'tgpUpdatedMin': '{n} 分钟前更新',
  'tgpCheckingNow': '正在检查…',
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
  'tgpPortConflictDesc': 'Bu porty başga programma ulanýar. Porty üýtgediň ýa-da şol programmany ýapyň.',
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
  'tgpPortLabel': 'Port (1024–65535)',
  'tgpPortInvalid': '1024-den 65535-e çenli port giriziň.',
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
  // UI redesign (fixed default port 1443, hero status, startup)
  'tgpDescOff': 'Bu kompýuterdäki Telegram Desktop AETHONE arkaly birikip biler ýaly açyň — VPN bilen ýa-da onsuz.',
  'tgpDescStarting': 'Ýerli proksi taýýarlanýar. Bu birnäçe sekunt alar.',
  'tgpDescWaiting': 'Proksi işleýär. Ony Telegram-a bir gezek goşuň, şondan soň Telegram ony ulanar.',
  'tgpDescConnected': 'Telegram Desktop proksini ulanýar. Başga zat etmek gerek däl.',
  'tgpDescUpstream': 'Telegram serwerlerine baryp bolmaýar — tor baglanyşygyňyzy barlaň. Ýerli proksi işleýär, emma Telegram-dan hiç zat gelmeýär. Ol gaýtadan synanyşýar; tor gaýdyp gelende täzeden işletmek kömek eder.',
  'tgpDescBlocked': 'Proksi maglumat çägini doly ulandy we saklandy. Döwür gutaranda dowam eder — ýa-da çägi häzir ýokarlandyryň.',
  'tgpDescPortConflict': '{port} portuny başga programma ulanýar, şonuň üçin proksi başlap bilmeýär. Başga port saýlaň ýa-da şol programmany ýapyň.',
  'tgpDescCrashed': 'Proksi garaşylmadyk ýagdaýda saklandy. AETHONE ony awtomatik täzeden işledýär.',
  'tgpDescUnknown': 'AETHONE proksiniň ýagdaýyny okap bilmedi. Gaýtadan synanyşmak üçin täzeläň.',
  'tgpActTurnOn': 'Açmak',
  'tgpActRestart': 'Täzeden işletmek',
  'tgpActChangePort': 'Porty üýtgetmek',
  'tgpActRaiseLimit': 'Çägi ýokarlandyrmak',
  'tgpActViewLog': 'Žurnaly görmek',
  'tgpActRefresh': 'Täzelemek',
  'tgpRetryIn': 'Indiki awtomatik synanyşyk {time}-dan soň',
  'tgpLoading': 'Proksiniň ýagdaýy okalýar…',
  'tgpConnectLead': 'Bir basyşda proksi Telegram Desktop-a goşulýar.',
  'tgpConnectOffNote': 'Ilki proksini açyň — Telegram ony diňe işleýän wagty ulanyp bilýär.',
  'tgpManualLead': 'Ýa-da el bilen sazlaň',
  'tgpStep1': 'Telegram-da Settings › Advanced › Connection type › Use custom proxy açyň.',
  'tgpStep2': 'Add proxy › MTPROTO saýlaň we dolduryň:',
  'tgpStep3': 'Ýatda saklaň we sanawda proksini saýlaň.',
  'tgpServer': 'Serwer',
  'tgpPortName': 'Port',
  'tgpCopy': 'Göçürmek',
  'tgpCopied': 'Göçürildi',
  'tgpPortDefault': 'Adaty port',
  'tgpPortCustom': 'Siziň portuňyz (adaty {port})',
  'tgpPortAutoNow': 'Awtomatik saýlandy (adaty {port})',
  'tgpPortChange': 'Üýtgetmek',
  'tgpPortReset': '{port}-a gaýtarmak',
  'tgpPortDialogTitle': 'Proksi porty',
  'tgpPortDialogBody': 'Telegram 127.0.0.1-däki şu porta birikýär. Üýtgedeniňizden soň proksini Telegram-a täzeden goşuň.',
  'tgpPortRange': '1024-den 65535-e çenli san',
  'tgpPortBusy': '{port} porty bu kompýuterde eýelenen ýaly — ony başga programma ulanýan bolmagy mümkin.',
  'tgpPortFree': '{port} porty boş.',
  'tgpSave': 'Ýatda saklamak',
  'tgpPortSaved': 'Port üýtgedildi — proksini Telegram-a täzeden goşuň.',
  'tgpSecStartup': 'Awtomatik başlamak',
  'tgpAutoStartHint': 'Bu «Umumy sazlamalardaky» şol bir sazlama — bu ýerde üýtgetseňiz, ol ýerde-de üýtgeýär.',
  'tgpStartupNote': 'Telegram proksisi açyk wagty, ol AETHONE bilen bilelikde başlaýar.',
  'tgpOpenDataManager': 'Maglumat dolandyryjysynda açmak',
  'tgpOpenDataManagerDesc': 'Ähli programmalar, çäkler we taryh',
  'tgpRelease1h': 'Ýene 1 sagat rugsat bermek',
  'tgpReleaseDay': 'Ertire çenli rugsat bermek',
  'tgpSecAdvanced': 'Giňişleýin',
  'tgpAdvancedDesc': 'Täzeden işletmek, täze açar, dikeltmek, diagnostika we žurnal',
  'tgpAutoRecovery': 'Awtomatik dikeltmek',
  'tgpAutoRecoveryOn': 'Proksi saklansa, AETHONE ony özi täzeden işledýär.',
  'tgpLogAll': 'Hemmesi',
  'tgpLogErrors': 'Ýalňyşlar',
  'tgpLogNoErrors': 'Žurnalda ýalňyş ýok.',
  'tgpLogCopied': 'Žurnal göçürildi',
  'tgpLogLoading': 'Žurnal okalýar…',
  'tgpOpenSettings': 'Proksi sazlamalary',
  'tgpPeriodDAILY': 'Gündelik',
  'tgpPeriodWEEKLY': 'Hepdelik',
  'tgpPeriodMONTHLY': 'Aýlyk',
  'tgpPeriodBILLING': 'Hasap döwri',
  'tgpPeriodCUSTOM': 'Öz döwri',
  'tgpRuleBLOCK': 'Petiklemek',
  'tgpRuleNOTIFY': 'Duýdurmak',
  'tgpChipChecking': 'Baglanyşyk barlanýar…',
  'tgpChipDegraded': 'Işleýär — käbir Telegram serwerlerine baryp bolmaýar',
  'tgpChipReconnecting': 'Täzeden birikýär…',
  'tgpChipQuiet': 'Proksi işleýär — häzir trafik ýok',
  'tgpDescChecking': 'Telegram proksi arkaly birikýär. Serwerleriniň jogap berýändigi barlanýar…',
  'tgpDescDegraded': 'Telegram işleýär, emma käbir serwerleri jogap bermeýär, şonuň üçin käbir söhbetdeşlikler ýa-da media haýal açylyp biler. Dowam etse, proksini täzeden işlediň.',
  'tgpDescReconnecting': 'Baglanyşyk üýtgedi (tor, VPN ýa-da proksiniň täzeden işledilmegi). Proksi Telegram-a täzeden birikýär — adatça birnäçe sekunt alýar.',
  'tgpDescQuiet': 'Telegram proksini ulandy; häzir hiç zat iberilmeýär. Telegram-a gerek bolan badyna habarlar geçer.',
  'tgpRateLine': 'Alyş {down}/s · Iberiş {up}/s',
  'tgpUpdatedNow': 'Häzir täzelendi',
  'tgpUpdatedSec': '{n} sek öň täzelendi',
  'tgpUpdatedMin': '{n} min öň täzelendi',
  'tgpCheckingNow': 'Barlanýar…',
};
