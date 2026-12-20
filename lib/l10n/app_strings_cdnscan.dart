// Psiphon CDN-only scanner — the one-tap edge scanner on the Psiphon page.
// All five locales. Numbers in fa are wrapped in LRI…PDI (U+2066/U+2069) so
// a «12 / 48» or an address never renders reversed inside RTL text (the
// SNI scanner's convention; the app shows Latin digits).
part of 'app_strings.dart';

extension CdnScanStrings on AppStrings {
  String get cdnScanEntryTitle => _v['cdnScanEntryTitle']!;
  String get cdnScanEntryDesc => _v['cdnScanEntryDesc']!;
  String cdnScanEntryInUse(int n) =>
      _v['cdnScanEntryInUse']!.replaceAll('{n}', '$n');
  String get cdnScanTitle => _v['cdnScanTitle']!;
  String get cdnScanSubtitle => _v['cdnScanSubtitle']!;
  String get cdnScanStart => _v['cdnScanStart']!;
  String get cdnScanRescan => _v['cdnScanRescan']!;
  String get cdnScanStop => _v['cdnScanStop']!;
  String get cdnScanIdleTitle => _v['cdnScanIdleTitle']!;
  String get cdnScanIdleHint => _v['cdnScanIdleHint']!;
  String get cdnScanPhaseNames => _v['cdnScanPhaseNames']!;
  String get cdnScanPhaseSweep => _v['cdnScanPhaseSweep']!;
  String get cdnScanPhaseConfirm => _v['cdnScanPhaseConfirm']!;
  String cdnScanProgress(int tested, int found) => _v['cdnScanProgress']!
      .replaceAll('{tested}', '$tested')
      .replaceAll('{found}', '$found');
  String cdnScanDoneTitle(int n) =>
      _v['cdnScanDoneTitle']!.replaceAll('{n}', '$n');
  String get cdnScanEmptyTitle => _v['cdnScanEmptyTitle']!;
  String get cdnScanEmpty => _v['cdnScanEmpty']!;
  String get cdnScanOfflineTitle => _v['cdnScanOfflineTitle']!;
  String get cdnScanOffline => _v['cdnScanOffline']!;
  String get cdnScanStoppedTitle => _v['cdnScanStoppedTitle']!;
  String get cdnScanStopped => _v['cdnScanStopped']!;
  String get cdnScanBlockedTitle => _v['cdnScanBlockedTitle']!;
  String get cdnScanBlocked => _v['cdnScanBlocked']!;
  String get cdnScanResultsTitle => _v['cdnScanResultsTitle']!;
  String get cdnScanResultsWaiting => _v['cdnScanResultsWaiting']!;
  String cdnScanUse(int n) => _v['cdnScanUse']!.replaceAll('{n}', '$n');
  String get cdnScanUseWaiting => _v['cdnScanUseWaiting']!;
  String get cdnScanInUse => _v['cdnScanInUse']!;
  String cdnScanApplied(int n) => _v['cdnScanApplied']!.replaceAll('{n}', '$n');
  String get cdnScanUndo => _v['cdnScanUndo']!;
  String get cdnScanRestore => _v['cdnScanRestore']!;
  String get cdnScanRestored => _v['cdnScanRestored']!;
  String get cdnScanExcellent => _v['cdnScanExcellent']!;
  String get cdnScanGood => _v['cdnScanGood']!;
  String get cdnScanFair => _v['cdnScanFair']!;
  String get cdnScanChecking => _v['cdnScanChecking']!;
  String cdnScanMs(int ms) => _v['cdnScanMs']!.replaceAll('{ms}', '$ms');
  String get cdnScanAgoNow => _v['cdnScanAgoNow']!;
  String cdnScanAgoMin(int n) => _v['cdnScanAgoMin']!.replaceAll('{n}', '$n');
  String cdnScanAgoHour(int n) => _v['cdnScanAgoHour']!.replaceAll('{n}', '$n');
  String cdnScanAgoDay(int n) => _v['cdnScanAgoDay']!.replaceAll('{n}', '$n');
  String cdnScanSaved(String ago) => _v['cdnScanSaved']!.replaceAll('{ago}', ago);
  String get cdnScanHow => _v['cdnScanHow']!;
  String get cdnScanHowTitle => _v['cdnScanHowTitle']!;
  String cdnScanRank(int n) => _v['cdnScanRank']!.replaceAll('{n}', '$n');
}

const Map<String, String> _cdnScanFa = {
  'cdnScanEntryTitle': 'یافتن بهترین لبه‌های CDN',
  'cdnScanEntryDesc': 'با یک لمس، لبه‌های سالم پیدا و برای حالت CDN تنظیم می‌شوند',
  'cdnScanEntryInUse': '\u2066{n}\u2069 لبه در حال استفاده',
  'cdnScanTitle': 'اسکنر لبه CDN',
  'cdnScanSubtitle': 'سریع‌ترین لبه‌هایی که سایفون از شبکه شما به آن‌ها می‌رسد',
  'cdnScanStart': 'شروع اسکن',
  'cdnScanRescan': 'اسکن دوباره',
  'cdnScanStop': 'توقف',
  'cdnScanIdleTitle': 'آماده اسکن',
  'cdnScanIdleHint': 'فقط «شروع اسکن» را بزنید؛ نیازی به وارد کردن چیزی نیست. حداکثر ۳ دقیقه و حدود ۳ مگابایت داده مصرف می‌کند.',
  'cdnScanPhaseNames': 'در حال بررسی نام‌های مجاز شبکه…',
  'cdnScanPhaseSweep': 'در حال آزمایش لبه‌های CDN…',
  'cdnScanPhaseConfirm': 'آزمایش دوباره بهترین لبه‌ها…',
  'cdnScanProgress': '\u2066{tested}\u2069 آزمایش • \u2066{found}\u2069 سالم',
  'cdnScanDoneTitle': '\u2066{n}\u2069 لبه آماده استفاده',
  'cdnScanEmptyTitle': 'لبه سالمی پیدا نشد',
  'cdnScanEmpty': 'روی این شبکه هیچ لبه‌ای پاسخ درست نداد. کمی بعد یا روی شبکه دیگری (وای‌فای / داده همراه) دوباره امتحان کنید.',
  'cdnScanOfflineTitle': 'اینترنت در دسترس نیست',
  'cdnScanOffline': 'هیچ آزمایشی به شبکه نرسید. اتصال اینترنت را بررسی کنید و دوباره اسکن کنید.',
  'cdnScanStoppedTitle': 'اسکن متوقف شد',
  'cdnScanStopped': 'لبه‌هایی که تا این لحظه پیدا شدند نگه داشته شدند.',
  'cdnScanBlockedTitle': 'ابتدا اتصال را قطع کنید',
  'cdnScanBlocked': 'روی این دستگاه، اسکن از داخل تونل فعال انجام می‌شود و نتیجه درستی نمی‌دهد. اتصال را قطع کنید و دوباره اسکن کنید.',
  'cdnScanResultsTitle': 'بهترین لبه‌ها',
  'cdnScanResultsWaiting': 'لبه‌های سالم به‌محض پیدا شدن اینجا نمایش داده می‌شوند.',
  'cdnScanUse': 'استفاده از این \u2066{n}\u2069 لبه',
  'cdnScanUseWaiting': 'منتظر نخستین لبه تأییدشده…',
  'cdnScanInUse': 'این لبه‌ها در حال استفاده‌اند',
  'cdnScanApplied': '\u2066{n}\u2069 لبه اعمال شد؛ سایفون در حالت CDN است.',
  'cdnScanUndo': 'بازگردانی',
  'cdnScanRestore': 'بازگرداندن تنظیمات قبلی',
  'cdnScanRestored': 'تنظیمات قبلی بازگردانده شد.',
  'cdnScanExcellent': 'عالی',
  'cdnScanGood': 'خوب',
  'cdnScanFair': 'متوسط',
  'cdnScanChecking': 'در حال تأیید',
  'cdnScanMs': '\u2066{ms} ms\u2069',
  'cdnScanAgoNow': 'همین حالا',
  'cdnScanAgoMin': '\u2066{n}\u2069 دقیقه پیش',
  'cdnScanAgoHour': '\u2066{n}\u2069 ساعت پیش',
  'cdnScanAgoDay': '\u2066{n}\u2069 روز پیش',
  'cdnScanSaved': 'نتیجه آخرین اسکن — {ago}',
  'cdnScanHowTitle': 'چطور کار می‌کند',
  'cdnScanHow': 'هر لبه همان‌طور آزمایش می‌شود که سایفون از آن استفاده می‌کند: اتصال TLS با نامی که شبکه شما اجازه می‌دهد و سپس درخواستی که خود CDN باید به آن پاسخ دهد. فقط لبه‌هایی که دو بار موفق شوند «آماده» حساب می‌شوند. با «استفاده» نشانی‌ها، نام سرور و فهرست‌های پشتیبان همان CDN خودکار تنظیم می‌شوند.',
  'cdnScanRank': 'رتبه \u2066{n}\u2069',
};

const Map<String, String> _cdnScanEn = {
  'cdnScanEntryTitle': 'Find the best CDN edges',
  'cdnScanEntryDesc': 'One tap finds working edges and sets CDN mode up for you',
  'cdnScanEntryInUse': '{n} edges in use',
  'cdnScanTitle': 'CDN edge scanner',
  'cdnScanSubtitle': 'The fastest edges Psiphon can reach from your network',
  'cdnScanStart': 'Start scan',
  'cdnScanRescan': 'Scan again',
  'cdnScanStop': 'Stop',
  'cdnScanIdleTitle': 'Ready to scan',
  'cdnScanIdleHint': 'Just tap “Start scan” — nothing to type. It takes up to 3 minutes and about 3 MB of data.',
  'cdnScanPhaseNames': 'Checking which server names get through…',
  'cdnScanPhaseSweep': 'Testing CDN edges…',
  'cdnScanPhaseConfirm': 'Re-testing the best edges…',
  'cdnScanProgress': '{tested} tested • {found} working',
  'cdnScanDoneTitle': '{n} edges ready to use',
  'cdnScanEmptyTitle': 'No working edge found',
  'cdnScanEmpty': 'No edge answered correctly on this network. Try again later or on another network (Wi-Fi / mobile data).',
  'cdnScanOfflineTitle': 'No internet',
  'cdnScanOffline': 'None of the tests reached the network. Check your connection and scan again.',
  'cdnScanStoppedTitle': 'Scan stopped',
  'cdnScanStopped': 'The edges found so far are kept.',
  'cdnScanBlockedTitle': 'Disconnect first',
  'cdnScanBlocked': 'On this device the scan would run through the active tunnel and give wrong results. Disconnect, then scan again.',
  'cdnScanResultsTitle': 'Best edges',
  'cdnScanResultsWaiting': 'Working edges appear here as soon as they are found.',
  'cdnScanUse': 'Use these {n} edges',
  'cdnScanUseWaiting': 'Waiting for the first confirmed edge…',
  'cdnScanInUse': 'These edges are in use',
  'cdnScanApplied': '{n} edges applied — Psiphon is in CDN mode.',
  'cdnScanUndo': 'Undo',
  'cdnScanRestore': 'Restore previous settings',
  'cdnScanRestored': 'Previous settings restored.',
  'cdnScanExcellent': 'Excellent',
  'cdnScanGood': 'Good',
  'cdnScanFair': 'Fair',
  'cdnScanChecking': 'Confirming',
  'cdnScanMs': '{ms} ms',
  'cdnScanAgoNow': 'just now',
  'cdnScanAgoMin': '{n} min ago',
  'cdnScanAgoHour': '{n} h ago',
  'cdnScanAgoDay': '{n} days ago',
  'cdnScanSaved': 'Last scan — {ago}',
  'cdnScanHowTitle': 'How it works',
  'cdnScanHow': 'Each edge is tested the way Psiphon uses it: a TLS connection with a server name your network lets through, then a request the CDN itself must answer. Only edges that pass twice count as ready. “Use” sets the addresses, the server name and that CDN\'s backup lists for you.',
  'cdnScanRank': 'Rank {n}',
};

const Map<String, String> _cdnScanRu = {
  'cdnScanEntryTitle': 'Найти лучшие узлы CDN',
  'cdnScanEntryDesc': 'Одно касание — рабочие узлы найдены и режим CDN настроен',
  'cdnScanEntryInUse': 'Используется узлов: {n}',
  'cdnScanTitle': 'Сканер узлов CDN',
  'cdnScanSubtitle': 'Самые быстрые узлы, доступные Psiphon из вашей сети',
  'cdnScanStart': 'Начать сканирование',
  'cdnScanRescan': 'Сканировать снова',
  'cdnScanStop': 'Стоп',
  'cdnScanIdleTitle': 'Готово к сканированию',
  'cdnScanIdleHint': 'Просто нажмите «Начать сканирование» — вводить ничего не нужно. До 3 минут и около 3 МБ трафика.',
  'cdnScanPhaseNames': 'Проверяем, какие имена серверов проходят…',
  'cdnScanPhaseSweep': 'Проверяем узлы CDN…',
  'cdnScanPhaseConfirm': 'Повторно проверяем лучшие узлы…',
  'cdnScanProgress': 'проверено {tested} • рабочих {found}',
  'cdnScanDoneTitle': 'Готово узлов: {n}',
  'cdnScanEmptyTitle': 'Рабочих узлов не найдено',
  'cdnScanEmpty': 'В этой сети ни один узел не ответил правильно. Попробуйте позже или в другой сети (Wi-Fi / мобильные данные).',
  'cdnScanOfflineTitle': 'Нет интернета',
  'cdnScanOffline': 'Ни одна проверка не дошла до сети. Проверьте подключение и повторите.',
  'cdnScanStoppedTitle': 'Сканирование остановлено',
  'cdnScanStopped': 'Найденные узлы сохранены.',
  'cdnScanBlockedTitle': 'Сначала отключитесь',
  'cdnScanBlocked': 'На этом устройстве сканирование шло бы через активный туннель и дало бы неверный результат. Отключитесь и повторите.',
  'cdnScanResultsTitle': 'Лучшие узлы',
  'cdnScanResultsWaiting': 'Рабочие узлы появятся здесь сразу после обнаружения.',
  'cdnScanUse': 'Использовать узлы ({n})',
  'cdnScanUseWaiting': 'Ждём первый подтверждённый узел…',
  'cdnScanInUse': 'Эти узлы используются',
  'cdnScanApplied': 'Применено узлов: {n} — Psiphon в режиме CDN.',
  'cdnScanUndo': 'Отменить',
  'cdnScanRestore': 'Вернуть прежние настройки',
  'cdnScanRestored': 'Прежние настройки восстановлены.',
  'cdnScanExcellent': 'Отлично',
  'cdnScanGood': 'Хорошо',
  'cdnScanFair': 'Средне',
  'cdnScanChecking': 'Проверка',
  'cdnScanMs': '{ms} мс',
  'cdnScanAgoNow': 'только что',
  'cdnScanAgoMin': '{n} мин назад',
  'cdnScanAgoHour': '{n} ч назад',
  'cdnScanAgoDay': '{n} дн. назад',
  'cdnScanSaved': 'Последнее сканирование — {ago}',
  'cdnScanHowTitle': 'Как это работает',
  'cdnScanHow': 'Каждый узел проверяется так, как его использует Psiphon: TLS-соединение с именем сервера, которое пропускает ваша сеть, затем запрос, на который должен ответить сам CDN. Готовыми считаются только узлы, прошедшие проверку дважды. «Использовать» само задаёт адреса, имя сервера и резервные списки этого CDN.',
  'cdnScanRank': 'Место {n}',
};

const Map<String, String> _cdnScanZh = {
  'cdnScanEntryTitle': '查找最佳 CDN 节点',
  'cdnScanEntryDesc': '一键找到可用节点并自动设置 CDN 模式',
  'cdnScanEntryInUse': '正在使用 {n} 个节点',
  'cdnScanTitle': 'CDN 节点扫描',
  'cdnScanSubtitle': 'Psiphon 从您的网络可达的最快节点',
  'cdnScanStart': '开始扫描',
  'cdnScanRescan': '重新扫描',
  'cdnScanStop': '停止',
  'cdnScanIdleTitle': '准备扫描',
  'cdnScanIdleHint': '只需点击“开始扫描”，无需输入任何内容。最多 3 分钟，约 3 MB 流量。',
  'cdnScanPhaseNames': '正在检查可通过的服务器名称…',
  'cdnScanPhaseSweep': '正在测试 CDN 节点…',
  'cdnScanPhaseConfirm': '正在复测最佳节点…',
  'cdnScanProgress': '已测 {tested} • 可用 {found}',
  'cdnScanDoneTitle': '{n} 个节点可用',
  'cdnScanEmptyTitle': '未找到可用节点',
  'cdnScanEmpty': '此网络上没有节点正确响应。请稍后或换一个网络（Wi-Fi / 移动数据）再试。',
  'cdnScanOfflineTitle': '无网络',
  'cdnScanOffline': '所有测试都未能连上网络。请检查连接后重新扫描。',
  'cdnScanStoppedTitle': '扫描已停止',
  'cdnScanStopped': '已保留目前找到的节点。',
  'cdnScanBlockedTitle': '请先断开连接',
  'cdnScanBlocked': '在此设备上，扫描会经过当前隧道，结果不准确。请断开连接后重新扫描。',
  'cdnScanResultsTitle': '最佳节点',
  'cdnScanResultsWaiting': '找到可用节点后会立即显示在这里。',
  'cdnScanUse': '使用这 {n} 个节点',
  'cdnScanUseWaiting': '正在等待第一个确认的节点…',
  'cdnScanInUse': '正在使用这些节点',
  'cdnScanApplied': '已应用 {n} 个节点，Psiphon 处于 CDN 模式。',
  'cdnScanUndo': '撤销',
  'cdnScanRestore': '恢复之前的设置',
  'cdnScanRestored': '已恢复之前的设置。',
  'cdnScanExcellent': '极佳',
  'cdnScanGood': '良好',
  'cdnScanFair': '一般',
  'cdnScanChecking': '确认中',
  'cdnScanMs': '{ms} 毫秒',
  'cdnScanAgoNow': '刚刚',
  'cdnScanAgoMin': '{n} 分钟前',
  'cdnScanAgoHour': '{n} 小时前',
  'cdnScanAgoDay': '{n} 天前',
  'cdnScanSaved': '上次扫描 — {ago}',
  'cdnScanHowTitle': '工作原理',
  'cdnScanHow': '每个节点都按 Psiphon 的实际用法测试：使用您的网络放行的服务器名称建立 TLS 连接，然后发送一个必须由该 CDN 本身应答的请求。只有两次通过的节点才算可用。“使用”会自动设置地址、服务器名称和该 CDN 的备用列表。',
  'cdnScanRank': '第 {n} 名',
};

const Map<String, String> _cdnScanTk = {
  'cdnScanEntryTitle': 'Iň gowy CDN düwünlerini tap',
  'cdnScanEntryDesc': 'Bir basyş: işleýän düwünler tapylýar we CDN tertibi sazlanýar',
  'cdnScanEntryInUse': '{n} düwün ulanylýar',
  'cdnScanTitle': 'CDN düwün skaneri',
  'cdnScanSubtitle': 'Psiphon-yň siziň ulgamyňyzdan ýetip bilýän iň çalt düwünleri',
  'cdnScanStart': 'Skanirlemäge başla',
  'cdnScanRescan': 'Täzeden skanirle',
  'cdnScanStop': 'Duruz',
  'cdnScanIdleTitle': 'Skanirlemäge taýýar',
  'cdnScanIdleHint': 'Diňe «Skanirlemäge başla» basyň — hiç zat ýazmak gerek däl. 3 minuda çenli we takmynan 3 MB maglumat sarp edýär.',
  'cdnScanPhaseNames': 'Haýsy serwer atlarynyň geçýändigi barlanýar…',
  'cdnScanPhaseSweep': 'CDN düwünleri barlanýar…',
  'cdnScanPhaseConfirm': 'Iň gowy düwünler täzeden barlanýar…',
  'cdnScanProgress': '{tested} barlandy • {found} işleýär',
  'cdnScanDoneTitle': '{n} düwün ulanmaga taýýar',
  'cdnScanEmptyTitle': 'Işleýän düwün tapylmady',
  'cdnScanEmpty': 'Bu ulgamda hiç bir düwün dogry jogap bermedi. Soňrak ýa-da başga ulgamda (Wi-Fi / mobil internet) synanyşyň.',
  'cdnScanOfflineTitle': 'Internet ýok',
  'cdnScanOffline': 'Barlaglaryň hiç biri ulgama ýetmedi. Baglanyşygyňyzy barlaň we täzeden skanirläň.',
  'cdnScanStoppedTitle': 'Skanirleme duruzyldy',
  'cdnScanStopped': 'Şu wagta çenli tapylan düwünler saklandy.',
  'cdnScanBlockedTitle': 'Ilki baglanyşygy kesiň',
  'cdnScanBlocked': 'Bu enjamda skanirleme işjeň tunelden geçer we nädogry netije berer. Baglanyşygy kesiň we täzeden skanirläň.',
  'cdnScanResultsTitle': 'Iň gowy düwünler',
  'cdnScanResultsWaiting': 'Işleýän düwünler tapylan badyna şu ýerde görkeziler.',
  'cdnScanUse': 'Bu {n} düwüni ulan',
  'cdnScanUseWaiting': 'Ilkinji tassyklanan düwüne garaşylýar…',
  'cdnScanInUse': 'Bu düwünler ulanylýar',
  'cdnScanApplied': '{n} düwün ulanyldy — Psiphon CDN tertibinde.',
  'cdnScanUndo': 'Yzyna al',
  'cdnScanRestore': 'Öňki sazlamalary dikelt',
  'cdnScanRestored': 'Öňki sazlamalar dikeldildi.',
  'cdnScanExcellent': 'Ajaýyp',
  'cdnScanGood': 'Gowy',
  'cdnScanFair': 'Orta',
  'cdnScanChecking': 'Tassyklanýar',
  'cdnScanMs': '{ms} ms',
  'cdnScanAgoNow': 'häzir',
  'cdnScanAgoMin': '{n} min öň',
  'cdnScanAgoHour': '{n} sag öň',
  'cdnScanAgoDay': '{n} gün öň',
  'cdnScanSaved': 'Soňky skanirleme — {ago}',
  'cdnScanHowTitle': 'Nähili işleýär',
  'cdnScanHow': 'Her düwün Psiphon-yň ulanyşy ýaly barlanýar: ulgamyňyzyň goýberýän serwer ady bilen TLS baglanyşygy, soňra CDN-iň özüniň jogap bermeli haýyşy. Diňe iki gezek üstünlikli geçen düwünler taýýar hasaplanýar. «Ulan» salgylary, serwer adyny we şol CDN-iň ätiýaçlyk sanawlaryny özi sazlaýar.',
  'cdnScanRank': '{n}-nji orun',
};
