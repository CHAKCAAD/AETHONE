// Connection details — the entry hops (gateway IP, port, SNI, transport)
// and the exit of the live session: the home caption, the details sheet and
// its «show on connect» setting. All five locales (tk uses English, the
// documented tk→en fallback).
part of 'app_strings.dart';

extension ConnDetailsStrings on AppStrings {
  String get cdTitle => _v['cdTitle']!;
  String get cdEntry => _v['cdEntry']!;
  String get cdExit => _v['cdExit']!;
  String get cdHopMasque => _v['cdHopMasque']!;
  String get cdHopOuter => _v['cdHopOuter']!;
  String get cdHopInner => _v['cdHopInner']!;
  String get cdHopWireguard => _v['cdHopWireguard']!;
  String get cdHopPsiphon => _v['cdHopPsiphon']!;
  String get cdIp => _v['cdIp']!;
  String get cdPort => _v['cdPort']!;
  String get cdSni => _v['cdSni']!;
  String get cdTransport => _v['cdTransport']!;
  String get cdProfile => _v['cdProfile']!;
  String get cdExitIp => _v['cdExitIp']!;
  String get cdColo => _v['cdColo']!;
  String get cdCountry => _v['cdCountry']!;
  String get cdPing => _v['cdPing']!;
  String get cdNoEntry => _v['cdNoEntry']!;
  String get cdWaiting => _v['cdWaiting']!;
  String get cdCopy => _v['cdCopy']!;
  String get cdCopied => _v['cdCopied']!;
  String get cdSourceCore => _v['cdSourceCore']!;
  String get cdSourceLastconn => _v['cdSourceLastconn']!;
  String get cdSourceLog => _v['cdSourceLog']!;
  String get cdAutoShowTitle => _v['cdAutoShowTitle']!;
  String get cdAutoShowDesc => _v['cdAutoShowDesc']!;

  /// The hop's role as a heading (`masque`, `outer`, `inner`, `wireguard`,
  /// `psiphon`; anything else is shown as the core named it).
  String cdHopName(String role) => switch (role) {
        'masque' => cdHopMasque,
        'outer' => cdHopOuter,
        'inner' => cdHopInner,
        'wireguard' => cdHopWireguard,
        'psiphon' => cdHopPsiphon,
        _ => role,
      };
}

const Map<String, String> _cdFa = {
  'cdTitle': 'جزئیات اتصال',
  'cdEntry': 'ورودی',
  'cdExit': 'خروجی',
  'cdHopMasque': 'گیت‌وی',
  'cdHopOuter': 'گیت‌وی بیرونی',
  'cdHopInner': 'گیت‌وی درونی',
  'cdHopWireguard': 'گیت‌وی وایرگارد',
  'cdHopPsiphon': 'سرور سایفون',
  'cdIp': 'آی‌پی',
  'cdPort': 'پورت',
  'cdSni': 'SNI',
  'cdTransport': 'انتقال',
  'cdProfile': 'پروفایل مبهم‌سازی',
  'cdExitIp': 'آی‌پی خروجی',
  'cdColo': 'دیتاسنتر',
  'cdCountry': 'کشور',
  'cdPing': 'پینگ',
  'cdNoEntry': 'این پروتکل نشانی ورودی خود را گزارش نمی‌کند.',
  'cdWaiting': 'در حال خواندن جزئیات اتصال…',
  'cdCopy': 'کپی جزئیات',
  'cdCopied': 'جزئیات اتصال کپی شد',
  'cdSourceCore': 'منبع: گزارش هسته',
  'cdSourceLastconn': 'منبع: فایل آخرین گیت‌وی هسته',
  'cdSourceLog': 'منبع: لاگ هسته',
  'cdAutoShowTitle': 'نمایش جزئیات هنگام اتصال',
  'cdAutoShowDesc':
      'هر بار که اتصال برقرار شد، آی‌پی، پورت و SNI ورودی در یک برگه نمایش داده شود. در هر حال با لمس خلاصهٔ زیر وضعیت اتصال هم باز می‌شود.',
};

const Map<String, String> _cdEn = {
  'cdTitle': 'Connection details',
  'cdEntry': 'Entry',
  'cdExit': 'Exit',
  'cdHopMasque': 'Gateway',
  'cdHopOuter': 'Outer gateway',
  'cdHopInner': 'Inner gateway',
  'cdHopWireguard': 'WireGuard gateway',
  'cdHopPsiphon': 'Psiphon server',
  'cdIp': 'IP',
  'cdPort': 'Port',
  'cdSni': 'SNI',
  'cdTransport': 'Transport',
  'cdProfile': 'Obfuscation profile',
  'cdExitIp': 'Exit IP',
  'cdColo': 'Data centre',
  'cdCountry': 'Country',
  'cdPing': 'Ping',
  'cdNoEntry': 'This protocol does not report its entry point.',
  'cdWaiting': 'Reading the connection details…',
  'cdCopy': 'Copy details',
  'cdCopied': 'Connection details copied',
  'cdSourceCore': 'Source: core report',
  'cdSourceLastconn': "Source: the core's last-gateway file",
  'cdSourceLog': 'Source: core log',
  'cdAutoShowTitle': 'Show details on connect',
  'cdAutoShowDesc':
      'Open a sheet with the entry IP, port and SNI each time a connection is made. You can always open it by tapping the summary under the connection status.',
};

const Map<String, String> _cdRu = {
  'cdTitle': 'Детали подключения',
  'cdEntry': 'Вход',
  'cdExit': 'Выход',
  'cdHopMasque': 'Шлюз',
  'cdHopOuter': 'Внешний шлюз',
  'cdHopInner': 'Внутренний шлюз',
  'cdHopWireguard': 'Шлюз WireGuard',
  'cdHopPsiphon': 'Сервер Psiphon',
  'cdIp': 'IP',
  'cdPort': 'Порт',
  'cdSni': 'SNI',
  'cdTransport': 'Транспорт',
  'cdProfile': 'Профиль обфускации',
  'cdExitIp': 'IP выхода',
  'cdColo': 'Дата-центр',
  'cdCountry': 'Страна',
  'cdPing': 'Пинг',
  'cdNoEntry': 'Этот протокол не сообщает свою точку входа.',
  'cdWaiting': 'Чтение деталей подключения…',
  'cdCopy': 'Копировать',
  'cdCopied': 'Детали подключения скопированы',
  'cdSourceCore': 'Источник: отчёт ядра',
  'cdSourceLastconn': 'Источник: файл последнего шлюза ядра',
  'cdSourceLog': 'Источник: лог ядра',
  'cdAutoShowTitle': 'Показывать детали при подключении',
  'cdAutoShowDesc':
      'При каждом подключении открывать окно с IP, портом и SNI входа. Его всегда можно открыть касанием сводки под статусом подключения.',
};

const Map<String, String> _cdZh = {
  'cdTitle': '连接详情',
  'cdEntry': '入口',
  'cdExit': '出口',
  'cdHopMasque': '网关',
  'cdHopOuter': '外层网关',
  'cdHopInner': '内层网关',
  'cdHopWireguard': 'WireGuard 网关',
  'cdHopPsiphon': 'Psiphon 服务器',
  'cdIp': 'IP',
  'cdPort': '端口',
  'cdSni': 'SNI',
  'cdTransport': '传输',
  'cdProfile': '混淆配置',
  'cdExitIp': '出口 IP',
  'cdColo': '数据中心',
  'cdCountry': '国家',
  'cdPing': '延迟',
  'cdNoEntry': '此协议不报告其入口地址。',
  'cdWaiting': '正在读取连接详情…',
  'cdCopy': '复制详情',
  'cdCopied': '连接详情已复制',
  'cdSourceCore': '来源：核心报告',
  'cdSourceLastconn': '来源：核心的上次网关文件',
  'cdSourceLog': '来源：核心日志',
  'cdAutoShowTitle': '连接时显示详情',
  'cdAutoShowDesc': '每次连接成功时，弹出显示入口 IP、端口和 SNI 的面板。也可随时点按连接状态下方的摘要打开。',
};

const Map<String, String> _cdTk = {
  'cdTitle': 'Birikme jikme-jiklikleri',
  'cdEntry': 'Giriş',
  'cdExit': 'Çykyş',
  'cdHopMasque': 'Derweze',
  'cdHopOuter': 'Daşky derweze',
  'cdHopInner': 'Içki derweze',
  'cdHopWireguard': 'WireGuard derwezesi',
  'cdHopPsiphon': 'Psiphon serweri',
  'cdIp': 'IP',
  'cdPort': 'Port',
  'cdSni': 'SNI',
  'cdTransport': 'Transport',
  'cdProfile': 'Gizleme profili',
  'cdExitIp': 'Çykyş IP',
  'cdColo': 'Maglumat merkezi',
  'cdCountry': 'Ýurt',
  'cdPing': 'Ping',
  'cdNoEntry': 'Bu protokol öz giriş nokadyny habar bermeýär.',
  'cdWaiting': 'Birikme jikme-jiklikleri okalýar…',
  'cdCopy': 'Jikme-jiklikleri göçür',
  'cdCopied': 'Birikme jikme-jiklikleri göçürildi',
  'cdSourceCore': 'Çeşme: ýadronyň hasabaty',
  'cdSourceLastconn': 'Çeşme: ýadronyň soňky derweze faýly',
  'cdSourceLog': 'Çeşme: ýadronyň žurnaly',
  'cdAutoShowTitle': 'Birikende jikme-jiklikleri görkez',
  'cdAutoShowDesc':
      'Her gezek birikme gurlanda giriş IP-si, porty we SNI bilen sahypa açylýar. Ony birikme ýagdaýynyň aşagyndaky gysga beýana basyp hemişe açyp bilersiňiz.',
};
