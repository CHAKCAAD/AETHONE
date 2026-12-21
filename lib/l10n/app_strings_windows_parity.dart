// Windows parity (2026-12-21) — the strings of the Windows routing work:
// the System Proxy connection mode and the desktop per-app picker notes.
// fa is the primary text; tk: status PENDING NATIVE REVIEW — not
// native-approved (see docs/l10n-review-status.md).
part of 'app_strings.dart';

extension WindowsParityStrings on AppStrings {
  /// The third connection-mode option on Windows.
  String get modeSystemProxy => _v['modeSystemProxy']!;

  /// One line under the mode picker while System Proxy is selected.
  String get modeSystemProxyDesc => _v['modeSystemProxyDesc']!;

  /// The honest failure when Windows refused the proxy settings.
  String get systemProxyFailed => _v['systemProxyFailed']!;

  /// The per-app section's note on Windows (executables, not packages).
  String get tunnelAppsDescWindows => _v['tunnelAppsDescWindows']!;
}

const Map<String, String> _windowsParityFa = {
  'modeSystemProxy': 'پروکسی سیستم',
  'modeSystemProxyDesc':
      'برنامه‌هایی که از پروکسی ویندوز پیروی می‌کنند (مرورگرها، تلگرام و…) از موتور مسیریابی ایتن عبور می‌کنند؛ قوانین برنامه‌ها، دامنه‌ها، IPها و مسیر اصلی و جایگزین همان‌جا اعمال می‌شود. تنظیمات قبلی پروکسی ویندوز هنگام قطع اتصال یا بسته‌شدن برنامه بازگردانده می‌شود.',
  'systemProxyFailed': 'ویندوز اجازهٔ تنظیم پروکسی سیستم را نداد',
  'tunnelAppsDescWindows':
      'در ویندوز هر برنامه با فایل اجرایی‌اش شناخته می‌شود. این انتخاب هم برای تونل و هم برای پروکسی سیستم اعمال می‌شود؛ برنامه‌های خارج از تونل مستقیم از اینترنت اصلی عبور می‌کنند.',
};

const Map<String, String> _windowsParityEn = {
  'modeSystemProxy': 'System Proxy',
  'modeSystemProxyDesc':
      'Apps that follow the Windows proxy (browsers, Telegram…) pass through AETHONE\'s routing engine, where app, domain and IP rules and the main and alternate routes apply. Your previous Windows proxy settings are restored on disconnect or exit.',
  'systemProxyFailed': 'Windows refused to set the system proxy',
  'tunnelAppsDescWindows':
      'On Windows an app is identified by its executable. The pick applies to both the tunnel and the system proxy; apps kept out of the tunnel go straight over your own connection.',
};

const Map<String, String> _windowsParityRu = {
  'modeSystemProxy': 'Системный прокси',
  'modeSystemProxyDesc':
      'Приложения, которые используют прокси Windows (браузеры, Telegram…), проходят через движок маршрутизации AETHONE: там действуют правила для приложений, доменов и IP, а также основной и запасной маршруты. Прежние настройки прокси Windows восстанавливаются при отключении или выходе.',
  'systemProxyFailed': 'Windows не позволила установить системный прокси',
  'tunnelAppsDescWindows':
      'В Windows приложение определяется по исполняемому файлу. Выбор действует и для туннеля, и для системного прокси; приложения вне туннеля идут напрямую через ваше подключение.',
};

const Map<String, String> _windowsParityZh = {
  'modeSystemProxy': '系统代理',
  'modeSystemProxyDesc':
      '遵循 Windows 代理的应用（浏览器、Telegram 等）将经过 AETHONE 的路由引擎，应用、域名、IP 规则以及主路由和备用路由都会生效。断开连接或退出时会恢复您之前的 Windows 代理设置。',
  'systemProxyFailed': 'Windows 拒绝设置系统代理',
  'tunnelAppsDescWindows': '在 Windows 上，应用以其可执行文件识别。此选择同时适用于隧道和系统代理；不走隧道的应用将直接使用您自己的网络连接。',
};

const Map<String, String> _windowsParityTk = {
  'modeSystemProxy': 'Ulgam proksisi',
  'modeSystemProxyDesc':
      'Windows proksisine eýerýän programmalar (brauzerler, Telegram…) AETHONE-niň ugur hereketlendirijisinden geçýär: programma, domen we IP düzgünleri, esasy we ätiýaçlyk ugurlar şol ýerde ulanylýar. Öňki Windows proksi sazlamalaryňyz birikme kesilende ýa-da programma ýapylanda dikeldilýär.',
  'systemProxyFailed': 'Windows ulgam proksisini sazlamaga rugsat bermedi',
  'tunnelAppsDescWindows':
      'Windows-da programma ýerine ýetiriji faýly arkaly tanalýar. Saýlaw hem tunnel, hem ulgam proksisi üçin ulanylýar; tunnelden daşda galan programmalar göni öz birikmäňiz arkaly geçýär.',
};
