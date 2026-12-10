// v1.1 (SNI round) — the Aether core page's new strings, all five
// languages (fa is the design language). test/app_meta_test.dart reads
// every getter in every locale, so a missing key fails CI.
part of 'app_strings.dart';

extension CoreStrings on AppStrings {
  String get secSni => _v['secSni']!;
  String get sniRowTitle => _v['sniRowTitle']!;
  String get sniRowDesc => _v['sniRowDesc']!;
  String get sniDesc => _v['sniDesc']!;
  String get sniPageSub => _v['sniPageSub']!;
  String get sniAppDefaultTag => _v['sniAppDefaultTag']!;
  String get sniCoreDefaultTag => _v['sniCoreDefaultTag']!;
  String get sniCustomTag => _v['sniCustomTag']!;
  String get sniSecCustom => _v['sniSecCustom']!;
  String get sniCustomLabel => _v['sniCustomLabel']!;
  String get sniCustomHint => _v['sniCustomHint']!;
  String get sniCustomApply => _v['sniCustomApply']!;
  String get sniInvalid => _v['sniInvalid']!;
  String get sniSecTest => _v['sniSecTest']!;
  String get sniTestAll => _v['sniTestAll']!;
  String get sniTesting => _v['sniTesting']!;
  String get sniStop => _v['sniStop']!;
  String get sniPickBest => _v['sniPickBest']!;
  String get sniTest => _v['sniTest']!;
  String get sniTestDesc => _v['sniTestDesc']!;
  String get sniSecList => _v['sniSecList']!;
  String get sniUntested => _v['sniUntested']!;
  String sniHealthy(int ms) => _v['sniHealthy']!.replaceAll('{ms}', '$ms');
  String get sniBlocked => _v['sniBlocked']!;
  String get sniTimeout => _v['sniTimeout']!;
  String get sniError => _v['sniError']!;
  String get sniViaCore => _v['sniViaCore']!;
  String get sniViaTls => _v['sniViaTls']!;
  String get sniNoneHealthy => _v['sniNoneHealthy']!;
  String get secScanReuse => _v['secScanReuse']!;
  String get scanReuseOn => _v['scanReuseOn']!;
  String get scanReuseOff => _v['scanReuseOff']!;
  String get scanReuseOnDesc => _v['scanReuseOnDesc']!;
  String get scanReuseOffDesc => _v['scanReuseOffDesc']!;
  String get secNetworkAdv => _v['secNetworkAdv']!;
  String get peerLabel => _v['peerLabel']!;
  String get peerHint => _v['peerHint']!;
  String get peerDesc => _v['peerDesc']!;
  String get peerInvalid => _v['peerInvalid']!;
  String get chromeFp => _v['chromeFp']!;
  String get chromeFpDesc => _v['chromeFpDesc']!;
  String get secTransportAdv => _v['secTransportAdv']!;
}

const Map<String, String> _coreFa = {
  'secSni': 'نام سرور (SNI)',
  'sniRowTitle': 'SNI اتصال',
  'sniRowDesc': 'برای انتخاب یا آزمایش بزنید',
  'sniDesc': 'نامی که اتصال MASQUE با آن شروع می‌شود. اگر وصل نمی‌شوید، از فهرست چند نام را آزمایش کنید و یک نام سالم انتخاب کنید.',
  'sniPageSub': 'انتخاب و آزمایش نام سرور MASQUE',
  'sniAppDefaultTag': 'پیش‌فرض',
  'sniCoreDefaultTag': 'پیش‌فرض هسته · در برخی شبکه‌ها مسدود',
  'sniCustomTag': 'دلخواه',
  'sniSecCustom': 'دامنهٔ دلخواه',
  'sniCustomLabel': 'نام دامنه',
  'sniCustomHint': 'مثلاً example.com',
  'sniCustomApply': 'استفاده از این دامنه',
  'sniInvalid': 'فقط نام دامنه مثل example.com پذیرفته می‌شود؛ آدرس IP یا متن نامعتبر قبول نیست.',
  'sniSecTest': 'آزمایش سلامت',
  'sniTestAll': 'آزمایش همه',
  'sniTesting': 'در حال آزمایش…',
  'sniStop': 'توقف آزمایش',
  'sniPickBest': 'انتخاب بهترین',
  'sniTest': 'آزمایش',
  'sniTestDesc': 'هر نام با یک اتصال آزمایشی MASQUE روی HTTP/2 به آخرین سرور موفق سنجیده می‌شود. وقتی وصل هستید یا هنوز هیچ اتصالی برقرار نکرده‌اید، یک آزمایش سریع‌تر TLS انجام می‌شود.',
  'sniSecList': 'فهرست نام‌ها',
  'sniUntested': 'آزمایش نشده',
  'sniHealthy': 'سالم · {ms} میلی‌ثانیه',
  'sniBlocked': 'مسدود',
  'sniTimeout': 'بدون پاسخ · احتمالاً مسدود',
  'sniError': 'نامشخص · سرور در دسترس نیست',
  'sniViaCore': 'با هسته',
  'sniViaTls': 'TLS سریع',
  'sniNoneHealthy': 'هنوز نام سالمی پیدا نشده؛ اول «آزمایش همه» را بزنید.',
  'secScanReuse': 'نتیجهٔ اسکن',
  'scanReuseOn': 'استفاده از نتیجهٔ قبلی',
  'scanReuseOff': 'اسکن تازه',
  'scanReuseOnDesc': 'آخرین سروری که موفق وصل شده بود اول بررسی و دوباره استفاده می‌شود؛ اتصال سریع‌تر است. اگر جواب ندهد، اسکن تازه انجام می‌شود. (پیش‌فرض)',
  'scanReuseOffDesc': 'هر بار اتصال، اسکن از اول انجام می‌شود. کندتر است، ولی وقتی سرور قبلی کند یا مسدود شده کمک می‌کند.',
  'secNetworkAdv': 'شبکه',
  'peerLabel': 'سرور دستی (IP:پورت)',
  'peerHint': 'مثلاً 162.159.198.2:443',
  'peerDesc': 'اگر آی‌پی سالمی می‌شناسید وارد کنید تا اسکن انجام نشود (فقط MASQUE و WireGuard). خالی = اسکن خودکار.',
  'peerInvalid': 'قالب درست: IP:پورت، مثلاً 162.159.198.2:443 — تا درست نشود استفاده نمی‌شود.',
  'chromeFp': 'اثرانگشت کامل‌تر Chrome',
  'chromeFpDesc': 'دو افزونهٔ TLS که Chrome واقعی می‌فرستد (فشرده‌سازی گواهی و ALPS) هم فرستاده می‌شود تا اتصال بیشتر شبیه مرورگر باشد.',
  'secTransportAdv': 'انتقال پیشرفته',
};

const Map<String, String> _coreEn = {
  'secSni': 'Server name (SNI)',
  'sniRowTitle': 'Connection SNI',
  'sniRowDesc': 'Tap to pick or test',
  'sniDesc': 'The name a MASQUE connection opens with. If you cannot connect, test a few names from the list and pick a healthy one.',
  'sniPageSub': 'Pick and test the MASQUE server name',
  'sniAppDefaultTag': 'default',
  'sniCoreDefaultTag': 'core default · blocked on some networks',
  'sniCustomTag': 'custom',
  'sniSecCustom': 'Custom domain',
  'sniCustomLabel': 'Domain name',
  'sniCustomHint': 'e.g. example.com',
  'sniCustomApply': 'Use this domain',
  'sniInvalid': 'Only a domain name like example.com is accepted — not an IP address or other text.',
  'sniSecTest': 'Health test',
  'sniTestAll': 'Test all',
  'sniTesting': 'Testing…',
  'sniStop': 'Stop test',
  'sniPickBest': 'Pick the best',
  'sniTest': 'Test',
  'sniTestDesc': 'Each name is checked with a trial MASQUE connection over HTTP/2 to the last working server. While connected, or before your first connection, a quicker TLS check is used.',
  'sniSecList': 'Names',
  'sniUntested': 'Not tested',
  'sniHealthy': 'Healthy · {ms} ms',
  'sniBlocked': 'Blocked',
  'sniTimeout': 'No answer · likely blocked',
  'sniError': 'Unknown · server unreachable',
  'sniViaCore': 'via core',
  'sniViaTls': 'quick TLS',
  'sniNoneHealthy': 'No healthy name yet — run «Test all» first.',
  'secScanReuse': 'Scan result',
  'scanReuseOn': 'Reuse last result',
  'scanReuseOff': 'Fresh scan',
  'scanReuseOnDesc': 'The last server that worked is checked first and reused, so connecting is faster. If it no longer answers, a fresh scan runs. (default)',
  'scanReuseOffDesc': 'Every connect scans from scratch. Slower, but it helps when the previous server became slow or blocked.',
  'secNetworkAdv': 'Network',
  'peerLabel': 'Manual server (IP:port)',
  'peerHint': 'e.g. 162.159.198.2:443',
  'peerDesc': 'If you know a working IP, enter it to skip the scan (MASQUE and WireGuard only). Empty = automatic scan.',
  'peerInvalid': 'Format: IP:port, e.g. 162.159.198.2:443 — ignored until it is valid.',
  'chromeFp': 'Fuller Chrome fingerprint',
  'chromeFpDesc': 'Also sends the two TLS extensions real Chrome sends (certificate compression and ALPS), so the connection looks more like a browser.',
  'secTransportAdv': 'Advanced transport',
};

const Map<String, String> _coreRu = {
  'secSni': 'Имя сервера (SNI)',
  'sniRowTitle': 'SNI подключения',
  'sniRowDesc': 'Нажмите, чтобы выбрать или проверить',
  'sniDesc': 'Имя, с которым открывается подключение MASQUE. Если не удаётся подключиться, проверьте несколько имён из списка и выберите рабочее.',
  'sniPageSub': 'Выбор и проверка имени сервера MASQUE',
  'sniAppDefaultTag': 'по умолчанию',
  'sniCoreDefaultTag': 'по умолчанию в ядре · блокируется в некоторых сетях',
  'sniCustomTag': 'своё',
  'sniSecCustom': 'Свой домен',
  'sniCustomLabel': 'Доменное имя',
  'sniCustomHint': 'напр. example.com',
  'sniCustomApply': 'Использовать этот домен',
  'sniInvalid': 'Принимается только доменное имя вроде example.com — не IP-адрес и не другой текст.',
  'sniSecTest': 'Проверка',
  'sniTestAll': 'Проверить все',
  'sniTesting': 'Проверка…',
  'sniStop': 'Остановить',
  'sniPickBest': 'Выбрать лучшее',
  'sniTest': 'Проверить',
  'sniTestDesc': 'Каждое имя проверяется пробным подключением MASQUE по HTTP/2 к последнему рабочему серверу. Пока вы подключены или до первого подключения используется более быстрая проверка TLS.',
  'sniSecList': 'Список имён',
  'sniUntested': 'Не проверено',
  'sniHealthy': 'Работает · {ms} мс',
  'sniBlocked': 'Заблокировано',
  'sniTimeout': 'Нет ответа · вероятно, блокировка',
  'sniError': 'Неизвестно · сервер недоступен',
  'sniViaCore': 'через ядро',
  'sniViaTls': 'быстрый TLS',
  'sniNoneHealthy': 'Рабочих имён пока нет — сначала нажмите «Проверить все».',
  'secScanReuse': 'Результат сканирования',
  'scanReuseOn': 'Использовать прошлый',
  'scanReuseOff': 'Новое сканирование',
  'scanReuseOnDesc': 'Последний рабочий сервер сначала проверяется и используется снова — подключение быстрее. Если он не отвечает, запускается новое сканирование. (по умолчанию)',
  'scanReuseOffDesc': 'Каждое подключение сканирует заново. Медленнее, но помогает, когда прежний сервер стал медленным или заблокирован.',
  'secNetworkAdv': 'Сеть',
  'peerLabel': 'Сервер вручную (IP:порт)',
  'peerHint': 'напр. 162.159.198.2:443',
  'peerDesc': 'Если знаете рабочий IP, введите его, чтобы пропустить сканирование (только MASQUE и WireGuard). Пусто = авто.',
  'peerInvalid': 'Формат: IP:порт, напр. 162.159.198.2:443 — не используется, пока неверен.',
  'chromeFp': 'Более полный отпечаток Chrome',
  'chromeFpDesc': 'Добавляет два расширения TLS, которые шлёт настоящий Chrome (сжатие сертификата и ALPS), — подключение больше похоже на браузер.',
  'secTransportAdv': 'Транспорт (дополнительно)',
};

const Map<String, String> _coreZh = {
  'secSni': '服务器名称 (SNI)',
  'sniRowTitle': '连接 SNI',
  'sniRowDesc': '点按以选择或测试',
  'sniDesc': 'MASQUE 连接握手时使用的名称。如果无法连接，请测试列表中的几个名称并选择一个可用的。',
  'sniPageSub': '选择并测试 MASQUE 服务器名称',
  'sniAppDefaultTag': '默认',
  'sniCoreDefaultTag': '内核默认 · 部分网络已封锁',
  'sniCustomTag': '自定义',
  'sniSecCustom': '自定义域名',
  'sniCustomLabel': '域名',
  'sniCustomHint': '如 example.com',
  'sniCustomApply': '使用此域名',
  'sniInvalid': '只接受 example.com 这样的域名，不接受 IP 地址或其他文本。',
  'sniSecTest': '可用性测试',
  'sniTestAll': '全部测试',
  'sniTesting': '正在测试…',
  'sniStop': '停止测试',
  'sniPickBest': '选择最佳',
  'sniTest': '测试',
  'sniTestDesc': '每个名称都会通过 HTTP/2 向上次可用的服务器发起一次 MASQUE 试连接来检测。已连接时或首次连接之前，改用更快的 TLS 检测。',
  'sniSecList': '名称列表',
  'sniUntested': '未测试',
  'sniHealthy': '可用 · {ms} 毫秒',
  'sniBlocked': '已封锁',
  'sniTimeout': '无响应 · 可能被封锁',
  'sniError': '未知 · 服务器不可达',
  'sniViaCore': '内核检测',
  'sniViaTls': '快速 TLS',
  'sniNoneHealthy': '尚无可用名称，请先点“全部测试”。',
  'secScanReuse': '扫描结果',
  'scanReuseOn': '复用上次结果',
  'scanReuseOff': '重新扫描',
  'scanReuseOnDesc': '先检查并复用上次成功的服务器，连接更快；若其不再响应，则重新扫描。（默认）',
  'scanReuseOffDesc': '每次连接都从头扫描。较慢，但在上次的服务器变慢或被封锁时有帮助。',
  'secNetworkAdv': '网络',
  'peerLabel': '手动服务器 (IP:端口)',
  'peerHint': '如 162.159.198.2:443',
  'peerDesc': '如果知道可用的 IP，可在此填写以跳过扫描（仅限 MASQUE 和 WireGuard）。留空 = 自动扫描。',
  'peerInvalid': '格式：IP:端口，如 162.159.198.2:443；格式正确前不会使用。',
  'chromeFp': '更完整的 Chrome 指纹',
  'chromeFpDesc': '额外发送真实 Chrome 会发送的两个 TLS 扩展（证书压缩和 ALPS），让连接更像浏览器。',
  'secTransportAdv': '高级传输',
};

const Map<String, String> _coreTk = {
  'secSni': 'Serwer ady (SNI)',
  'sniRowTitle': 'Baglanyşyk SNI',
  'sniRowDesc': 'Saýlamak ýa-da barlamak üçin basyň',
  'sniDesc': 'MASQUE baglanyşygynyň açylýan ady. Birigip bilmeseňiz, sanawdan birnäçe ady barlap, işleýänini saýlaň.',
  'sniPageSub': 'MASQUE serwer adyny saýlaň we barlaň',
  'sniAppDefaultTag': 'esasy',
  'sniCoreDefaultTag': 'ýadro esasy · käbir torlarda petiklenen',
  'sniCustomTag': 'öz',
  'sniSecCustom': 'Öz domeniňiz',
  'sniCustomLabel': 'Domen ady',
  'sniCustomHint': 'm. example.com',
  'sniCustomApply': 'Bu domeni ulan',
  'sniInvalid': 'Diňe example.com ýaly domen ady kabul edilýär — IP salgy ýa-da başga tekst däl.',
  'sniSecTest': 'Barlag',
  'sniTestAll': 'Hemmesini barla',
  'sniTesting': 'Barlanýar…',
  'sniStop': 'Barlagy duruz',
  'sniPickBest': 'Iň gowusyny saýla',
  'sniTest': 'Barla',
  'sniTestDesc': 'Her at soňky işlän serwere HTTP/2 arkaly synag MASQUE baglanyşygy bilen barlanýar. Birigen wagtyňyz ýa-da ilkinji baglanyşykdan öň has çalt TLS barlagy ulanylýar.',
  'sniSecList': 'Atlar',
  'sniUntested': 'Barlanmadyk',
  'sniHealthy': 'Işleýär · {ms} ms',
  'sniBlocked': 'Petiklenen',
  'sniTimeout': 'Jogap ýok · petiklenen bolmagy ähtimal',
  'sniError': 'Näbelli · serwere ýetip bolmaýar',
  'sniViaCore': 'ýadro arkaly',
  'sniViaTls': 'çalt TLS',
  'sniNoneHealthy': 'Entek işleýän at ýok — ilki «Hemmesini barla» basyň.',
  'secScanReuse': 'Skan netijesi',
  'scanReuseOn': 'Öňki netijäni ulan',
  'scanReuseOff': 'Täze skan',
  'scanReuseOnDesc': 'Soňky işlän serwer ilki barlanyp, gaýtadan ulanylýar — baglanyşyk has çalt. Jogap bermese, täze skan geçirilýär. (esasy)',
  'scanReuseOffDesc': 'Her baglanyşykda skan başdan geçirilýär. Has haýal, ýöne öňki serwer haýallan ýa-da petiklenen bolsa kömek edýär.',
  'secNetworkAdv': 'Tor',
  'peerLabel': 'El bilen serwer (IP:port)',
  'peerHint': 'm. 162.159.198.2:443',
  'peerDesc': 'Işleýän IP bilýän bolsaňyz, skany geçmek üçin giriziň (diňe MASQUE we WireGuard). Boş = awtomatik skan.',
  'peerInvalid': 'Görnüşi: IP:port, m. 162.159.198.2:443 — dogry bolýança ulanylmaýar.',
  'chromeFp': 'Doly Chrome barmak yzy',
  'chromeFpDesc': 'Hakyky Chrome iberýän iki TLS giňeltmesini (sertifikat gysyşy we ALPS) hem iberýär, baglanyşyk brauzere has meňzeýär.',
  'secTransportAdv': 'Giňişleýin geçiriş',
};
