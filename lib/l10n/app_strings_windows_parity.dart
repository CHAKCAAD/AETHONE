// Windows parity (2026-12-21) — the strings of the Windows routing work:
// the System Proxy connection mode and the desktop per-app picker notes.
// fa is the primary text; tk: status PENDING NATIVE REVIEW — not
// native-approved (see docs/l10n-review-status.md).
part of 'app_strings.dart';

extension WindowsParityStrings on AppStrings {
  /// The third connection-mode option on Windows.
  String get modeSystemProxy => _v['modeSystemProxy']!;

  /// The honest failure when Windows refused the proxy settings.
  String get systemProxyFailed => _v['systemProxyFailed']!;

  /// The per-app section's note on Windows (executables, not packages).
  String get tunnelAppsDescWindows => _v['tunnelAppsDescWindows']!;
}

const Map<String, String> _windowsParityFa = {
  'modeSystemProxy': 'پروکسی سیستم',
  'systemProxyFailed': 'ویندوز اجازهٔ تنظیم پروکسی سیستم را نداد',
  'tunnelAppsDescWindows':
      'در ویندوز هر برنامه با فایل اجرایی‌اش شناخته می‌شود. این انتخاب هم برای تونل و هم برای پروکسی سیستم اعمال می‌شود؛ برنامه‌های خارج از تونل مستقیم از اینترنت اصلی عبور می‌کنند.',
};

const Map<String, String> _windowsParityEn = {
  'modeSystemProxy': 'System Proxy',
  'systemProxyFailed': 'Windows refused to set the system proxy',
  'tunnelAppsDescWindows':
      'On Windows an app is identified by its executable. The pick applies to both the tunnel and the system proxy; apps kept out of the tunnel go straight over your own connection.',
};

const Map<String, String> _windowsParityRu = {
  'modeSystemProxy': 'Системный прокси',
  'systemProxyFailed': 'Windows не позволила установить системный прокси',
  'tunnelAppsDescWindows':
      'В Windows приложение определяется по исполняемому файлу. Выбор действует и для туннеля, и для системного прокси; приложения вне туннеля идут напрямую через ваше подключение.',
};

const Map<String, String> _windowsParityZh = {
  'modeSystemProxy': '系统代理',
  'systemProxyFailed': 'Windows 拒绝设置系统代理',
  'tunnelAppsDescWindows': '在 Windows 上，应用以其可执行文件识别。此选择同时适用于隧道和系统代理；不走隧道的应用将直接使用您自己的网络连接。',
};

const Map<String, String> _windowsParityTk = {
  'modeSystemProxy': 'Ulgam proksisi',
  'systemProxyFailed': 'Windows ulgam proksisini sazlamaga rugsat bermedi',
  'tunnelAppsDescWindows':
      'Windows-da programma ýerine ýetiriji faýly arkaly tanalýar. Saýlaw hem tunnel, hem ulgam proksisi üçin ulanylýar; tunnelden daşda galan programmalar göni öz birikmäňiz arkaly geçýär.',
};
