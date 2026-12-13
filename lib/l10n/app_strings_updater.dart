// Issue #16 item 3 — the in-app updater («به‌روزرسانی») strings in all
// five languages (fa is the design language). test/updater_page_test.dart
// reads every getter in every locale.
part of 'app_strings.dart';

extension UpdaterStrings on AppStrings {
  String get updTitle => _v['updTitle']!;
  String get updSubtitle => _v['updSubtitle']!;
  String get updSecVersions => _v['updSecVersions']!;
  String get updInstalled => _v['updInstalled']!;
  String get updLatest => _v['updLatest']!;
  String get updCheckNow => _v['updCheckNow']!;
  String get updChecking => _v['updChecking']!;
  String get updUpToDate => _v['updUpToDate']!;
  String updAvailable(String v) => _v['updAvailable']!.replaceAll('{v}', v);
  String get updSecNotes => _v['updSecNotes']!;
  String get updNoNotes => _v['updNoNotes']!;
  String get updSecInstall => _v['updSecInstall']!;
  String get updDownload => _v['updDownload']!;
  String updDownloading(String p) => _v['updDownloading']!.replaceAll('{p}', p);
  String get updCancel => _v['updCancel']!;
  String get updCancelled => _v['updCancelled']!;
  String get updVerifying => _v['updVerifying']!;
  String get updVerified => _v['updVerified']!;
  String get updInstall => _v['updInstall']!;
  String get updInstallNote => _v['updInstallNote']!;
  String get updOldKeyNote => _v['updOldKeyNote']!;
  String get updPermissionNeeded => _v['updPermissionNeeded']!;
  String get updGrantPermission => _v['updGrantPermission']!;
  String get updSecOptions => _v['updSecOptions']!;
  String get updAutoCheck => _v['updAutoCheck']!;
  String get updAutoCheckDesc => _v['updAutoCheckDesc']!;
  String get updOpenRelease => _v['updOpenRelease']!;
  String get updDesktopNote => _v['updDesktopNote']!;
  String get updDialogTitle => _v['updDialogTitle']!;
  String updDialogBody(String v, String c) => _v['updDialogBody']!.replaceAll('{v}', v).replaceAll('{c}', c);
  String get updLater => _v['updLater']!;
  String get updView => _v['updView']!;
  String get updErrNetwork => _v['updErrNetwork']!;
  String get updErrRateLimited => _v['updErrRateLimited']!;
  String get updErrGithub => _v['updErrGithub']!;
  String get updErrNoRelease => _v['updErrNoRelease']!;
  String get updErrNoApk => _v['updErrNoApk']!;
  String get updErrNoChecksum => _v['updErrNoChecksum']!;
  String get updErrChecksum => _v['updErrChecksum']!;
  String get updErrSize => _v['updErrSize']!;
  String get updErrUnreadable => _v['updErrUnreadable']!;
  String get updErrPackage => _v['updErrPackage']!;
  String get updErrVersion => _v['updErrVersion']!;
  String get updErrSigner => _v['updErrSigner']!;
  String get updErrInstalledSigner => _v['updErrInstalledSigner']!;
  String get updErrStorage => _v['updErrStorage']!;
  String get updErrInstall => _v['updErrInstall']!;
  String get updErrUnsupported => _v['updErrUnsupported']!;
  String get updRetry => _v['updRetry']!;

  /// Raw table lookup for the all-locales test (updater keys only).
  String updaterRaw(String key) => _v[key]!;
}

/// Every updater key (for the all-locales test).
const List<String> updaterStringKeys = [
  'updTitle',
  'updSubtitle',
  'updSecVersions',
  'updInstalled',
  'updLatest',
  'updCheckNow',
  'updChecking',
  'updUpToDate',
  'updAvailable',
  'updSecNotes',
  'updNoNotes',
  'updSecInstall',
  'updDownload',
  'updDownloading',
  'updCancel',
  'updCancelled',
  'updVerifying',
  'updVerified',
  'updInstall',
  'updInstallNote',
  'updOldKeyNote',
  'updPermissionNeeded',
  'updGrantPermission',
  'updSecOptions',
  'updAutoCheck',
  'updAutoCheckDesc',
  'updOpenRelease',
  'updDesktopNote',
  'updDialogTitle',
  'updDialogBody',
  'updLater',
  'updView',
  'updErrNetwork',
  'updErrRateLimited',
  'updErrGithub',
  'updErrNoRelease',
  'updErrNoApk',
  'updErrNoChecksum',
  'updErrChecksum',
  'updErrSize',
  'updErrUnreadable',
  'updErrPackage',
  'updErrVersion',
  'updErrSigner',
  'updErrInstalledSigner',
  'updErrStorage',
  'updErrInstall',
  'updErrUnsupported',
  'updRetry',
];

const Map<String, String> _updFa = {
  'updTitle': 'به‌روزرسانی',
  'updSubtitle': 'بررسی و نصب امن نسخهٔ جدید',
  'updSecVersions': 'نسخه‌ها',
  'updInstalled': 'نسخهٔ نصب‌شده',
  'updLatest': 'آخرین نسخه',
  'updCheckNow': 'بررسی به‌روزرسانی',
  'updChecking': 'در حال بررسی…',
  'updUpToDate': 'شما آخرین نسخه را دارید.',
  'updAvailable': 'نسخهٔ {v} در دسترس است.',
  'updSecNotes': 'یادداشت‌های انتشار',
  'updNoNotes': 'یادداشتی برای این انتشار منتشر نشده است.',
  'updSecInstall': 'دانلود و نصب',
  'updDownload': 'دانلود و تأیید',
  'updDownloading': 'در حال دانلود… {p}٪',
  'updCancel': 'لغو دانلود',
  'updCancelled': 'دانلود لغو شد؛ با زدن دوباره، از همان‌جا ادامه می‌یابد.',
  'updVerifying': 'در حال تأیید checksum و امضای دیجیتال…',
  'updVerified': 'فایل تأیید شد: checksum منتشرشده و امضای دیجیتال با نسخهٔ نصب‌شده و کلید رسمی AETHONE یکسان است.',
  'updInstall': 'نصب به‌روزرسانی',
  'updInstallNote': 'نصب فقط از طریق نصب‌کنندهٔ اندروید و با تأیید شما انجام می‌شود. به‌روزرسانی درجاست؛ تنظیمات و داده‌ها حفظ می‌شوند.',
  'updOldKeyNote': 'نسخه‌های ۱.۰.۳ و قدیمی‌تر با کلید امضای قبلی ساخته شده‌اند و نمی‌توانند درجا به‌روزرسانی شوند؛ برای آن‌ها برنامه را حذف و نسخهٔ جدید را نصب کنید.',
  'updPermissionNeeded': 'برای نصب، اجازهٔ «نصب برنامه‌های ناشناس» را به AETHONE بدهید و سپس دوباره «نصب به‌روزرسانی» را بزنید.',
  'updGrantPermission': 'اعطای اجازهٔ نصب',
  'updSecOptions': 'اعلان',
  'updAutoCheck': 'اطلاع از نسخهٔ جدید هنگام اجرا',
  'updAutoCheckDesc': 'حداکثر یک بار در هر ۲۴ ساعت و فقط هنگام باز شدن برنامه؛ بدون هیچ سرویس پس‌زمینه.',
  'updOpenRelease': 'صفحهٔ انتشار در GitHub',
  'updDesktopNote': 'روی این سیستم، نسخهٔ جدید را از صفحهٔ انتشار در GitHub دانلود کنید.',
  'updDialogTitle': 'به‌روزرسانی در دسترس است',
  'updDialogBody': 'نسخهٔ {v} منتشر شده است (نسخهٔ شما: {c}).',
  'updLater': 'بعداً',
  'updView': 'مشاهده',
  'updErrNetwork': 'اتصال به GitHub ممکن نشد. اینترنت را بررسی کنید و دوباره امتحان کنید.',
  'updErrRateLimited': 'GitHub موقتاً درخواست‌ها را محدود کرده است؛ کمی بعد دوباره امتحان کنید.',
  'updErrGithub': 'پاسخ GitHub نامعتبر یا ناقص بود.',
  'updErrNoRelease': 'هنوز هیچ انتشار پایداری منتشر نشده است.',
  'updErrNoApk': 'این انتشار فایل APK مناسب پردازندهٔ دستگاه شما را ندارد.',
  'updErrNoChecksum': 'این انتشار checksum منتشرشده‌ای برای APK ندارد؛ برای امنیت شما، نصب انجام نمی‌شود.',
  'updErrChecksum': 'checksum فایل دانلودشده با مقدار منتشرشده یکسان نیست؛ فایل حذف شد.',
  'updErrSize': 'اندازهٔ فایل دانلودشده درست نیست؛ فایل حذف شد.',
  'updErrUnreadable': 'فایل دانلودشده یک APK معتبر نیست.',
  'updErrPackage': 'نام بستهٔ این APK با AETHONE نصب‌شده یکسان نیست؛ نصب انجام نمی‌شود.',
  'updErrVersion': 'نسخهٔ این APK از نسخهٔ نصب‌شده جدیدتر نیست.',
  'updErrSigner': 'امضای دیجیتال APK با کلید رسمی AETHONE یکسان نیست؛ نصب انجام نمی‌شود.',
  'updErrInstalledSigner': 'این نسخهٔ نصب‌شده با کلید رسمی فعلی امضا نشده است (مثلاً ۱.۰.۳ یا قدیمی‌تر یا یک نسخهٔ آزمایشی)؛ به‌روزرسانی درجا ممکن نیست.',
  'updErrStorage': 'ذخیرهٔ فایل ممکن نشد؛ فضای خالی دستگاه را بررسی کنید.',
  'updErrInstall': 'نصب‌کنندهٔ اندروید باز نشد.',
  'updErrUnsupported': 'نصب درون‌برنامه‌ای فقط روی اندروید در دسترس است.',
  'updRetry': 'تلاش دوباره',
};

const Map<String, String> _updEn = {
  'updTitle': 'Updates',
  'updSubtitle': 'Check for and safely install new versions',
  'updSecVersions': 'Versions',
  'updInstalled': 'Installed version',
  'updLatest': 'Latest version',
  'updCheckNow': 'Check for updates',
  'updChecking': 'Checking…',
  'updUpToDate': 'You have the latest version.',
  'updAvailable': 'Version {v} is available.',
  'updSecNotes': 'Release notes',
  'updNoNotes': 'No notes were published for this release.',
  'updSecInstall': 'Download & install',
  'updDownload': 'Download & verify',
  'updDownloading': 'Downloading… {p}%',
  'updCancel': 'Cancel download',
  'updCancelled': 'Download cancelled — tapping again resumes where it stopped.',
  'updVerifying': 'Verifying checksum and signature…',
  'updVerified': 'Verified: the published checksum matches and the APK is signed with the same official AETHONE key as the installed app.',
  'updInstall': 'Install update',
  'updInstallNote': 'Installation always goes through the Android installer and needs your confirmation. It is an in-place upgrade: your settings and data are kept.',
  'updOldKeyNote': 'Builds 1.0.3 and older were signed with the previous key and cannot be updated in place — uninstall them and install the new version.',
  'updPermissionNeeded': 'To install, allow AETHONE to «install unknown apps», then tap «Install update» again.',
  'updGrantPermission': 'Allow installs',
  'updSecOptions': 'Notification',
  'updAutoCheck': 'Tell me about new versions on start',
  'updAutoCheckDesc': 'At most once every 24 hours, only when the app opens — no background service.',
  'updOpenRelease': 'Release page on GitHub',
  'updDesktopNote': 'On this system, download the new version from the GitHub release page.',
  'updDialogTitle': 'Update available',
  'updDialogBody': 'Version {v} is out (you have {c}).',
  'updLater': 'Later',
  'updView': 'View',
  'updErrNetwork': 'Could not reach GitHub. Check your connection and try again.',
  'updErrRateLimited': 'GitHub is rate-limiting requests right now — try again a little later.',
  'updErrGithub': 'GitHub returned an invalid or incomplete response.',
  'updErrNoRelease': 'No stable release has been published yet.',
  'updErrNoApk': 'This release has no APK for your device’s processor.',
  'updErrNoChecksum': 'This release publishes no checksum for the APK — for your safety it will not be installed.',
  'updErrChecksum': 'The downloaded file does not match the published checksum — it was deleted.',
  'updErrSize': 'The downloaded file has the wrong size — it was deleted.',
  'updErrUnreadable': 'The downloaded file is not a valid APK.',
  'updErrPackage': 'This APK’s package name differs from the installed AETHONE — it will not be installed.',
  'updErrVersion': 'This APK is not newer than the installed version.',
  'updErrSigner': 'The APK is not signed with the official AETHONE key — it will not be installed.',
  'updErrInstalledSigner': 'The installed app is not signed with the current official key (e.g. 1.0.3 or older, or a test build) — an in-place update is not possible.',
  'updErrStorage': 'Could not save the file — check free storage.',
  'updErrInstall': 'The Android installer could not be opened.',
  'updErrUnsupported': 'In-app install is only available on Android.',
  'updRetry': 'Try again',
};

const Map<String, String> _updRu = {
  'updTitle': 'Обновления',
  'updSubtitle': 'Проверка и безопасная установка новых версий',
  'updSecVersions': 'Версии',
  'updInstalled': 'Установленная версия',
  'updLatest': 'Последняя версия',
  'updCheckNow': 'Проверить обновления',
  'updChecking': 'Проверяем…',
  'updUpToDate': 'У вас последняя версия.',
  'updAvailable': 'Доступна версия {v}.',
  'updSecNotes': 'Примечания к выпуску',
  'updNoNotes': 'Для этого выпуска нет примечаний.',
  'updSecInstall': 'Загрузка и установка',
  'updDownload': 'Скачать и проверить',
  'updDownloading': 'Загрузка… {p}%',
  'updCancel': 'Отменить загрузку',
  'updCancelled': 'Загрузка отменена — повторное нажатие продолжит с того же места.',
  'updVerifying': 'Проверка контрольной суммы и подписи…',
  'updVerified': 'Проверено: контрольная сумма совпадает, APK подписан тем же официальным ключом AETHONE, что и установленное приложение.',
  'updInstall': 'Установить обновление',
  'updInstallNote': 'Установка всегда идёт через установщик Android и требует вашего подтверждения. Это обновление на месте: настройки и данные сохраняются.',
  'updOldKeyNote': 'Сборки 1.0.3 и старше подписаны прежним ключом и не могут обновиться на месте — удалите их и установите новую версию.',
  'updPermissionNeeded': 'Для установки разрешите AETHONE «установку неизвестных приложений», затем снова нажмите «Установить обновление».',
  'updGrantPermission': 'Разрешить установку',
  'updSecOptions': 'Уведомление',
  'updAutoCheck': 'Сообщать о новых версиях при запуске',
  'updAutoCheckDesc': 'Не чаще раза в 24 часа и только при открытии приложения — без фоновой службы.',
  'updOpenRelease': 'Страница выпуска на GitHub',
  'updDesktopNote': 'В этой системе скачайте новую версию со страницы выпуска на GitHub.',
  'updDialogTitle': 'Доступно обновление',
  'updDialogBody': 'Вышла версия {v} (у вас {c}).',
  'updLater': 'Позже',
  'updView': 'Открыть',
  'updErrNetwork': 'Не удалось связаться с GitHub. Проверьте соединение и повторите.',
  'updErrRateLimited': 'GitHub временно ограничивает запросы — повторите чуть позже.',
  'updErrGithub': 'GitHub вернул некорректный ответ.',
  'updErrNoRelease': 'Стабильных выпусков пока нет.',
  'updErrNoApk': 'В этом выпуске нет APK для процессора вашего устройства.',
  'updErrNoChecksum': 'В выпуске нет контрольной суммы для APK — ради безопасности установка не выполняется.',
  'updErrChecksum': 'Загруженный файл не совпадает с опубликованной контрольной суммой — он удалён.',
  'updErrSize': 'Неверный размер загруженного файла — он удалён.',
  'updErrUnreadable': 'Загруженный файл не является корректным APK.',
  'updErrPackage': 'Имя пакета APK отличается от установленного AETHONE — установка не выполняется.',
  'updErrVersion': 'Этот APK не новее установленной версии.',
  'updErrSigner': 'APK не подписан официальным ключом AETHONE — установка не выполняется.',
  'updErrInstalledSigner': 'Установленное приложение подписано не текущим официальным ключом (например, 1.0.3 и старше или тестовая сборка) — обновление на месте невозможно.',
  'updErrStorage': 'Не удалось сохранить файл — проверьте свободное место.',
  'updErrInstall': 'Не удалось открыть установщик Android.',
  'updErrUnsupported': 'Установка из приложения доступна только на Android.',
  'updRetry': 'Повторить',
};

const Map<String, String> _updZh = {
  'updTitle': '更新',
  'updSubtitle': '检查并安全安装新版本',
  'updSecVersions': '版本',
  'updInstalled': '已安装版本',
  'updLatest': '最新版本',
  'updCheckNow': '检查更新',
  'updChecking': '正在检查…',
  'updUpToDate': '您使用的是最新版本。',
  'updAvailable': '版本 {v} 可用。',
  'updSecNotes': '发布说明',
  'updNoNotes': '此版本未发布说明。',
  'updSecInstall': '下载并安装',
  'updDownload': '下载并校验',
  'updDownloading': '正在下载… {p}%',
  'updCancel': '取消下载',
  'updCancelled': '下载已取消——再次点击将从中断处继续。',
  'updVerifying': '正在校验校验和与签名…',
  'updVerified': '已校验：校验和一致，且 APK 与已安装应用使用相同的 AETHONE 官方密钥签名。',
  'updInstall': '安装更新',
  'updInstallNote': '安装始终通过 Android 安装程序进行，并需要您确认。这是原位升级：设置和数据会被保留。',
  'updOldKeyNote': '1.0.3 及更早版本使用旧密钥签名，无法原位更新——请卸载后安装新版本。',
  'updPermissionNeeded': '如需安装，请允许 AETHONE「安装未知应用」，然后再次点击「安装更新」。',
  'updGrantPermission': '允许安装',
  'updSecOptions': '通知',
  'updAutoCheck': '启动时提示新版本',
  'updAutoCheckDesc': '每 24 小时最多一次，且仅在打开应用时——无后台服务。',
  'updOpenRelease': 'GitHub 发布页面',
  'updDesktopNote': '在此系统上，请从 GitHub 发布页面下载新版本。',
  'updDialogTitle': '有可用更新',
  'updDialogBody': '版本 {v} 已发布（您的版本：{c}）。',
  'updLater': '稍后',
  'updView': '查看',
  'updErrNetwork': '无法连接 GitHub。请检查网络后重试。',
  'updErrRateLimited': 'GitHub 暂时限制了请求——请稍后再试。',
  'updErrGithub': 'GitHub 返回了无效或不完整的响应。',
  'updErrNoRelease': '尚未发布稳定版本。',
  'updErrNoApk': '此版本没有适合您设备处理器的 APK。',
  'updErrNoChecksum': '此版本未发布 APK 校验和——为安全起见不会安装。',
  'updErrChecksum': '下载的文件与发布的校验和不一致——已删除。',
  'updErrSize': '下载文件大小不正确——已删除。',
  'updErrUnreadable': '下载的文件不是有效的 APK。',
  'updErrPackage': '此 APK 的包名与已安装的 AETHONE 不同——不会安装。',
  'updErrVersion': '此 APK 并不比已安装版本新。',
  'updErrSigner': 'APK 未使用 AETHONE 官方密钥签名——不会安装。',
  'updErrInstalledSigner': '已安装的应用未使用当前官方密钥签名（例如 1.0.3 或更早版本，或测试版）——无法原位更新。',
  'updErrStorage': '无法保存文件——请检查可用存储空间。',
  'updErrInstall': '无法打开 Android 安装程序。',
  'updErrUnsupported': '应用内安装仅适用于 Android。',
  'updRetry': '重试',
};

const Map<String, String> _updTk = {
  'updTitle': 'Täzelenmeler',
  'updSubtitle': 'Täze wersiýalary barlamak we howpsuz gurnamak',
  'updSecVersions': 'Wersiýalar',
  'updInstalled': 'Gurnalan wersiýa',
  'updLatest': 'Iň soňky wersiýa',
  'updCheckNow': 'Täzelenmäni barla',
  'updChecking': 'Barlanýar…',
  'updUpToDate': 'Sizde iň soňky wersiýa bar.',
  'updAvailable': '{v} wersiýasy elýeterli.',
  'updSecNotes': 'Çykarylyş belligi',
  'updNoNotes': 'Bu çykarylyş üçin bellik ýok.',
  'updSecInstall': 'Ýükle we gurna',
  'updDownload': 'Ýükle we barla',
  'updDownloading': 'Ýüklenýär… {p}%',
  'updCancel': 'Ýüklemäni bes et',
  'updCancelled': 'Ýükleme bes edildi — täzeden bassaňyz, galan ýerinden dowam eder.',
  'updVerifying': 'Checksum we gol barlanýar…',
  'updVerified': 'Barlandy: checksum gabat gelýär we APK gurnalan programma bilen şol bir resmi AETHONE açary bilen gol çekilen.',
  'updInstall': 'Täzelenmäni gurna',
  'updInstallNote': 'Gurnama hemişe Android gurnaýjysy arkaly we siziň tassyklamaňyz bilen bolýar. Bu ýerinde täzelenme: sazlamalar we maglumatlar saklanýar.',
  'updOldKeyNote': '1.0.3 we ondan köne wersiýalar öňki açar bilen gol çekilen we ýerinde täzelenip bilmeýär — olary aýryň we täze wersiýany gurnaň.',
  'updPermissionNeeded': 'Gurnamak üçin AETHONE-a «näbelli programmalary gurnamaga» rugsat beriň, soňra «Täzelenmäni gurna» düwmesine täzeden basyň.',
  'updGrantPermission': 'Gurnamaga rugsat ber',
  'updSecOptions': 'Habarnama',
  'updAutoCheck': 'Açylanda täze wersiýa barada habar ber',
  'updAutoCheckDesc': '24 sagatda iň köp bir gezek we diňe programma açylanda — fon hyzmaty ýok.',
  'updOpenRelease': 'GitHub-daky çykarylyş sahypasy',
  'updDesktopNote': 'Bu ulgamda täze wersiýany GitHub çykarylyş sahypasyndan ýükläň.',
  'updDialogTitle': 'Täzelenme elýeterli',
  'updDialogBody': '{v} wersiýasy çykdy (sizde {c}).',
  'updLater': 'Soňra',
  'updView': 'Gör',
  'updErrNetwork': 'GitHub-a birigip bolmady. Baglanyşygy barlap, täzeden synanyşyň.',
  'updErrRateLimited': 'GitHub häzir haýyşlary çäklendirýär — biraz soňra synanyşyň.',
  'updErrGithub': 'GitHub nädogry ýa-da doly däl jogap berdi.',
  'updErrNoRelease': 'Entek durnukly çykarylyş ýok.',
  'updErrNoApk': 'Bu çykarylyşda enjamyňyzyň prosessory üçin APK ýok.',
  'updErrNoChecksum': 'Bu çykarylyşda APK üçin checksum ýok — howpsuzlygyňyz üçin gurnalmaz.',
  'updErrChecksum': 'Ýüklenen faýl çap edilen checksum bilen gabat gelmeýär — ol pozuldy.',
  'updErrSize': 'Ýüklenen faýlyň ölçegi nädogry — ol pozuldy.',
  'updErrUnreadable': 'Ýüklenen faýl dogry APK däl.',
  'updErrPackage': 'Bu APK-nyň paket ady gurnalan AETHONE-dan tapawutly — gurnalmaz.',
  'updErrVersion': 'Bu APK gurnalan wersiýadan täze däl.',
  'updErrSigner': 'APK resmi AETHONE açary bilen gol çekilmedik — gurnalmaz.',
  'updErrInstalledSigner': 'Gurnalan programma häzirki resmi açar bilen gol çekilmedik (meselem 1.0.3 ýa-da köne, ýa-da synag wersiýasy) — ýerinde täzelemek mümkin däl.',
  'updErrStorage': 'Faýly saklap bolmady — boş ýady barlaň.',
  'updErrInstall': 'Android gurnaýjysyny açyp bolmady.',
  'updErrUnsupported': 'Programma içinden gurnamak diňe Android-da elýeterli.',
  'updRetry': 'Täzeden synan',
};
