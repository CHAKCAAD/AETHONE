// SNI Scanner 2.2 — «Scan All Domains», «Select Top 6» and the FIFO
// selection: all five locales (tk uses English, the documented tk→en
// fallback). Numbers in fa are wrapped in LRI…PDI (U+2066/U+2069) so a
// «12 / 48» never renders reversed inside RTL text.
part of 'app_strings.dart';

extension Sni3Strings on AppStrings {
  String get sni3ScanAll => _v['sni3ScanAll']!;
  String sni3SelectTop(int n) => _v['sni3SelectTop']!.replaceAll('{n}', '$n');
  String sni3ScanningAll(int i, int n) =>
      _v['sni3ScanningAll']!.replaceAll('{i}', '$i').replaceAll('{n}', '$n');
  String sni3Done(int n, int ok) =>
      _v['sni3Done']!.replaceAll('{n}', '$n').replaceAll('{ok}', '$ok');
  String sni3DoneFailures(int n, int ok) =>
      _v['sni3DoneFailures']!.replaceAll('{n}', '$n').replaceAll('{ok}', '$ok');
  String sni3Breakdown(int ok, int tls, int to, int fail) => _v['sni3Breakdown']!
      .replaceAll('{ok}', '$ok')
      .replaceAll('{tls}', '$tls')
      .replaceAll('{to}', '$to')
      .replaceAll('{fail}', '$fail');
  String sni3Errors(int n) => _v['sni3Errors']!.replaceAll('{n}', '$n');
  String sni3Cancelled(int done, int n) =>
      _v['sni3Cancelled']!.replaceAll('{done}', '$done').replaceAll('{n}', '$n');
  String get sni3Failed => _v['sni3Failed']!;
  String sni3TopApplied(int n) => _v['sni3TopApplied']!.replaceAll('{n}', '$n');
  String get sni3TopNone => _v['sni3TopNone']!;
  String get sni3TopNeedsScan => _v['sni3TopNeedsScan']!;
  String get sni3TopStale => _v['sni3TopStale']!;
  String sni3Replaced(String old, String added) =>
      _v['sni3Replaced']!.replaceAll('{old}', old).replaceAll('{new}', added);
  String get sni3FifoNote => _v['sni3FifoNote']!;
  String get sni3ScanAllNote => _v['sni3ScanAllNote']!;
}

const Map<String, String> _sni3Fa = {
  'sni3ScanAll': 'آزمایش همه دامنه‌ها',
  'sni3SelectTop': 'انتخاب \u2066{n}\u2069 دامنه برتر',
  'sni3ScanningAll': 'در حال آزمایش: \u2066{i} / {n}\u2069',
  'sni3Done': 'اسکن کامل شد — \u2066{n}\u2069 دامنه بررسی شد — \u2066{ok}\u2069 دامنه تأیید شدند',
  'sni3DoneFailures': 'اسکن با چند خطا کامل شد — \u2066{n}\u2069 دامنه بررسی شد — \u2066{ok}\u2069 دامنه تأیید شدند',
  'sni3Breakdown': '\u2066{ok}\u2069 تأیید هسته • \u2066{tls}\u2069 فقط TLS • \u2066{to}\u2069 بدون پاسخ • \u2066{fail}\u2069 ناموفق',
  'sni3Errors': 'برای \u2066{n}\u2069 دامنه بررسی ناتمام ماند (خطای شبکه، هسته یا بدون پاسخ).',
  'sni3Cancelled': 'اسکن لغو شد — \u2066{done} / {n}\u2069 بررسی شد. انتخاب دامنه‌های برتر به یک اسکن کامل نیاز دارد.',
  'sni3Failed': 'اسکن متوقف شد: اتصال فعال شد یا دامنه‌ای برای آزمایش نبود.',
  'sni3TopApplied': '\u2066{n}\u2069 دامنه برتر انتخاب شد (بهترین در ابتدا).',
  'sni3TopNone': 'هیچ دامنه‌ای تأیید هسته نگرفت؛ انتخاب قبلی بدون تغییر ماند.',
  'sni3TopNeedsScan': 'ابتدا «آزمایش همه دامنه‌ها» را تا پایان اجرا کنید.',
  'sni3TopStale': 'نتایج اسکن قدیمی شده است؛ دوباره اسکن کنید.',
  'sni3Replaced': '{old} حذف شد و {new} اضافه شد.',
  'sni3FifoNote': 'هر ۶ جایگاه پر است؛ انتخاب تازه جای قدیمی‌ترین انتخاب را می‌گیرد.',
  'sni3ScanAllNote': 'آزمایش همه دامنه‌ها یکی‌یکی و فقط با فرمان شما انجام می‌شود و ممکن است چند دقیقه طول بکشد.',
};

const Map<String, String> _sni3En = {
  'sni3ScanAll': 'Scan All Domains',
  'sni3SelectTop': 'Select Top {n}',
  'sni3ScanningAll': 'Testing: {i} / {n}',
  'sni3Done': 'Scan complete — {n} domains checked — {ok} verified',
  'sni3DoneFailures': 'Scan complete with errors — {n} domains checked — {ok} verified',
  'sni3Breakdown': '{ok} core verified • {tls} TLS only • {to} no answer • {fail} failed',
  'sni3Errors': '{n} domains could not be checked (network, core error or no answer).',
  'sni3Cancelled': 'Scan cancelled — {done} / {n} checked. Selecting the top domains needs a complete scan.',
  'sni3Failed': 'Scan stopped: a connection started or there was nothing to test.',
  'sni3TopApplied': '{n} top domains selected (best first).',
  'sni3TopNone': 'No domain was core verified; your previous selection is unchanged.',
  'sni3TopNeedsScan': 'Run «Scan All Domains» to the end first.',
  'sni3TopStale': 'The scan results are out of date; scan again.',
  'sni3Replaced': '{old} removed and {new} added.',
  'sni3FifoNote': 'All 6 slots are full; a new pick replaces the oldest pick.',
  'sni3ScanAllNote': 'Scanning all domains runs one at a time, only when you ask, and can take several minutes.',
};

const Map<String, String> _sni3Ru = {
  'sni3ScanAll': 'Проверить все домены',
  'sni3SelectTop': 'Выбрать лучшие {n}',
  'sni3ScanningAll': 'Проверка: {i} / {n}',
  'sni3Done': 'Сканирование завершено — проверено {n} — подтверждено {ok}',
  'sni3DoneFailures': 'Сканирование завершено с ошибками — проверено {n} — подтверждено {ok}',
  'sni3Breakdown': '{ok} ядро • {tls} только TLS • {to} нет ответа • {fail} ошибка',
  'sni3Errors': 'Не удалось проверить доменов: {n}.',
  'sni3Cancelled': 'Сканирование отменено — проверено {done} / {n}. Для выбора лучших нужно полное сканирование.',
  'sni3Failed': 'Сканирование остановлено: началось подключение или нечего проверять.',
  'sni3TopApplied': 'Выбрано лучших доменов: {n} (лучший первым).',
  'sni3TopNone': 'Ни один домен не подтверждён ядром; выбор не изменён.',
  'sni3TopNeedsScan': 'Сначала полностью выполните «Проверить все домены».',
  'sni3TopStale': 'Результаты устарели; проверьте снова.',
  'sni3Replaced': '{old} удалён, {new} добавлен.',
  'sni3FifoNote': 'Все 6 мест заняты; новый выбор заменит самый старый.',
  'sni3ScanAllNote': 'Проверка идёт по одному домену, только по вашей команде, и может занять несколько минут.',
};

const Map<String, String> _sni3Zh = {
  'sni3ScanAll': '测试全部域名',
  'sni3SelectTop': '选择前 {n} 个',
  'sni3ScanningAll': '正在测试：{i} / {n}',
  'sni3Done': '扫描完成 — 已检查 {n} 个域名 — {ok} 个已验证',
  'sni3DoneFailures': '扫描完成（有错误）— 已检查 {n} 个域名 — {ok} 个已验证',
  'sni3Breakdown': '{ok} 内核验证 • {tls} 仅 TLS • {to} 无响应 • {fail} 失败',
  'sni3Errors': '{n} 个域名未能完成检查。',
  'sni3Cancelled': '扫描已取消 — 已检查 {done} / {n}。选择最佳域名需要完整扫描。',
  'sni3Failed': '扫描已停止：已开始连接或没有可测试的域名。',
  'sni3TopApplied': '已选择 {n} 个最佳域名（最佳在前）。',
  'sni3TopNone': '没有域名通过内核验证；原有选择保持不变。',
  'sni3TopNeedsScan': '请先完整运行「测试全部域名」。',
  'sni3TopStale': '扫描结果已过期，请重新扫描。',
  'sni3Replaced': '已移除 {old}，已添加 {new}。',
  'sni3FifoNote': '6 个位置已满；新选择将替换最早的选择。',
  'sni3ScanAllNote': '逐个测试全部域名，仅在您操作时运行，可能需要几分钟。',
};

const Map<String, String> _sni3Tk = {
  'sni3ScanAll': 'Ähli domenleri barla',
  'sni3SelectTop': 'Iň gowy {n} saýla',
  'sni3ScanningAll': 'Barlanýar: {i} / {n}',
  'sni3Done': 'Barlag tamamlandy — {n} domen barlandy — {ok} tassyklandy',
  'sni3DoneFailures': 'Barlag ýalňyşlyklar bilen tamamlandy — {n} domen barlandy — {ok} tassyklandy',
  'sni3Breakdown': '{ok} ýadro tassyklady • {tls} diňe TLS • {to} jogap ýok • {fail} başa barmady',
  'sni3Errors': '{n} domeni barlap bolmady (tor, ýadro ýalňyşlygy ýa-da jogap ýok).',
  'sni3Cancelled': 'Barlag ýatyryldy — {done} / {n} barlandy. Iň gowy domenleri saýlamak üçin doly barlag gerek.',
  'sni3Failed': 'Barlag togtadyldy: birikme başlandy ýa-da barlamaga zat ýokdy.',
  'sni3TopApplied': 'Iň gowy {n} domen saýlandy (iň gowusy birinji).',
  'sni3TopNone': 'Hiç bir domen ýadro tarapyndan tassyklanmady; öňki saýlawyňyz üýtgemedi.',
  'sni3TopNeedsScan': 'Ilki «Ähli domenleri barla» ahyryna çenli geçiriň.',
  'sni3TopStale': 'Barlag netijeleri köneldi; täzeden barlaň.',
  'sni3Replaced': '{old} aýryldy we {new} goşuldy.',
  'sni3FifoNote': 'Ähli 6 orun doly; täze saýlaw iň köne saýlawyň ornuny tutýar.',
  'sni3ScanAllNote': 'Ähli domenleri barlamak birin-birin, diňe siz soranyňyzda geçirilýär we birnäçe minut dowam edip biler.',
};
