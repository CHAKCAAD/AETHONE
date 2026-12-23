// Shadow v4 (docs/shadow-mode.md §17) — measurement levels, freshness, the
// separate probe engine and its reasons. All five locales; fa is the design
// language. test/shadow_v4_ui_test.dart reads every key in every locale.
part of 'app_strings.dart';

extension ShadowV4Strings on AppStrings {
  String get shadowLvlActive => _v['shadowLvlActive']!;
  String get shadowLvlEndToEnd => _v['shadowLvlEndToEnd']!;
  String get shadowLvlLeg => _v['shadowLvlLeg']!;
  String get shadowLvlHealth => _v['shadowLvlHealth']!;
  String get shadowLvlTunnelOnly => _v['shadowLvlTunnelOnly']!;
  String get shadowLvlNotUp => _v['shadowLvlNotUp']!;
  String get shadowLvlNotYet => _v['shadowLvlNotYet']!;
  String shadowLastMeasured(Object n) =>
      _v['shadowLastMeasured']!.replaceAll('{n}', '$n');
  String get shadowLastMeasuredNow => _v['shadowLastMeasuredNow']!;
  String get shadowStaleNote => _v['shadowStaleNote']!;
  String shadowRouteProbe(String name) =>
      _v['shadowRouteProbe']!.replaceAll('{name}', name);
  String get shadowRouteProbeBlock => _v['shadowRouteProbeBlock']!;
  String get shadowProbeNote => _v['shadowProbeNote']!;
  String get shadowProbeOptIn => _v['shadowProbeOptIn']!;
  String get shadowProbeOptInDesc => _v['shadowProbeOptInDesc']!;
  String get shadowLimitIsolated => _v['shadowLimitIsolated']!;
  String get shadowLimitOptIn => _v['shadowLimitOptIn']!;
  String get shadowLimitResource => _v['shadowLimitResource']!;
  String get shadowLimitIdentity => _v['shadowLimitIdentity']!;
  String get shadowLimitTorOptIn => _v['shadowLimitTorOptIn']!;
  String get shadowLimitIncomplete => _v['shadowLimitIncomplete']!;

  /// True when every v4 key resolves to a non-empty string.
  bool get shadowV4Complete =>
      ShadowV4Keys.keys.every((k) => (_v[k] ?? '').trim().isNotEmpty);
}

abstract final class ShadowV4Keys {
  static const List<String> keys = [
    'shadowLvlActive',
    'shadowLvlEndToEnd',
    'shadowLvlLeg',
    'shadowLvlHealth',
    'shadowLvlTunnelOnly',
    'shadowLvlNotUp',
    'shadowLvlNotYet',
    'shadowLastMeasured',
    'shadowLastMeasuredNow',
    'shadowStaleNote',
    'shadowRouteProbe',
    'shadowRouteProbeBlock',
    'shadowProbeNote',
    'shadowProbeOptIn',
    'shadowProbeOptInDesc',
    'shadowLimitIsolated',
    'shadowLimitOptIn',
    'shadowLimitResource',
    'shadowLimitIdentity',
    'shadowLimitTorOptIn',
    'shadowLimitIncomplete',
  ];
}

const Map<String, String> _shadowV4Fa = {
  'shadowLvlActive': 'مسیر فعلی — از همین اتصال سنجیده می‌شود',
  'shadowLvlEndToEnd': 'کامل سنجیده شد (سرتاسری: داده رفت و پاسخ درست برگشت)',
  'shadowLvlLeg': 'از طریق همین اتصال سنجیده شد (لایهٔ زیرین آن)',
  'shadowLvlHealth': 'فقط بررسی محدود سلامت (رسیدن به لبهٔ سرور، نه کارکرد کامل)',
  'shadowLvlTunnelOnly': 'تونل بالا آمد، ولی تبادل داده تأیید نشد — موفقیت حساب نمی‌شود',
  'shadowLvlNotUp': 'در آخرین آزمون بالا نیامد',
  'shadowLvlNotYet': 'هنوز سنجیده نشده',
  'shadowLastMeasured': 'آخرین سنجش: {n} دقیقه پیش',
  'shadowLastMeasuredNow': 'آخرین سنجش: همین حالا',
  'shadowStaleNote': 'این نتیجه قدیمی است و به‌عنوان وضعیت فعلی استفاده نمی‌شود.',
  'shadowRouteProbe': '{name} — موتور آزمون جداگانه',
  'shadowRouteProbeBlock': 'حالت‌های دیگر وارپ',
  'shadowProbeNote': 'در یک فرایند جدا با هویت آزمایشی خودش اجرا شد؛ اتصال شما دست نخورد. فقط برای اطلاع است و به‌تنهایی پیشنهاد تعویض نمی‌دهد.',
  'shadowProbeOptIn': 'سنجش کامل حالت‌های دیگر وارپ',
  'shadowProbeOptInDesc': 'هر ۱۰ تا ۴۵ دقیقه (بسته به سطح فعالیت) یکی از حالت‌های وارپ (MASQUE، وایرگارد، گول، …) را در یک فرایند جدا و کاملاً مستقل از اتصال شما بالا می‌آورد و سرتاسری می‌سنجد. یک هویت آزمایشی وارپ جدا (فقط یک‌بار) ساخته می‌شود. هر آزمون حدود ۶۴ کیلوبایت داده و کمتر از یک دقیقه زمان می‌برد؛ فقط روی شبکهٔ بدون محدودیت حجم، وقتی برنامه باز است و صرفه‌جویی باتری خاموش است. در ویندوز فقط در حالت پروکسی.',
  'shadowLimitIsolated': 'برای سنجش آن یک موتور آزمون جداگانه لازم است که در این نسخه یا این سکو موجود نیست.',
  'shadowLimitOptIn': 'سنجش کامل با موتور جداگانه خاموش است (در تنظیمات پایین روشنش کنید).',
  'shadowLimitResource': 'به‌خاطر صرفه‌جویی باتری، شبکهٔ دارای محدودیت حجم یا اجرای برنامه در پس‌زمینه فعلاً سنجیده نمی‌شود.',
  'shadowLimitIdentity': 'هویت آزمایشی وارپ هنوز آماده نیست؛ برای جلوگیری از ثبت‌نام‌های تکراری بعداً دوباره امتحان می‌شود.',
  'shadowLimitTorOptIn': 'سنجش آن موتوری جدا و رضایت آگاهانهٔ شما را لازم دارد (راه‌اندازی طولانی، مصرف داده و باتری، و قابل‌دیدن بودن استفاده از این پروتکل برای شبکه). در این نسخه ارائه نشده است.',
  'shadowLimitIncomplete': 'آخرین سنجش ناتمام ماند و نتیجهٔ معتبری ندارد.',
};

const Map<String, String> _shadowV4En = {
  'shadowLvlActive': 'Current route — measured through this connection',
  'shadowLvlEndToEnd': 'Fully measured (end to end: data went out and the right answer came back)',
  'shadowLvlLeg': 'Measured through your current connection (its underlying layer)',
  'shadowLvlHealth': 'Limited health check only (reaches the server edge, not full operation)',
  'shadowLvlTunnelOnly': 'The tunnel came up, but no data exchange was confirmed — not counted as a success',
  'shadowLvlNotUp': 'Did not come up in the last test',
  'shadowLvlNotYet': 'Not measured yet',
  'shadowLastMeasured': 'Last measured: {n} min ago',
  'shadowLastMeasuredNow': 'Last measured: just now',
  'shadowStaleNote': 'This result is old and is not used as the current state.',
  'shadowRouteProbe': '{name} — separate test engine',
  'shadowRouteProbeBlock': 'Other WARP modes',
  'shadowProbeNote': 'Ran in a separate process with its own test identity; your connection was not touched. For information only — it never triggers a switch suggestion on its own.',
  'shadowProbeOptIn': 'Fully measure other WARP modes',
  'shadowProbeOptInDesc': 'Every 10–45 minutes (by activity level), brings one WARP mode (MASQUE, WireGuard, Gool, …) up in a separate process, fully independent of your connection, and measures it end to end. A separate WARP test identity is created once. Each test uses about 64 KB and under a minute; only on unmetered networks, while the app is open and battery saver is off. On Windows, proxy mode only.',
  'shadowLimitIsolated': 'Measuring it needs a separate test engine, which this version or platform does not have.',
  'shadowLimitOptIn': 'Full measurement with the separate engine is off (turn it on in the settings below).',
  'shadowLimitResource': 'Not measured right now: battery saver, a metered network, or the app is in the background.',
  'shadowLimitIdentity': 'The WARP test identity is not ready yet; it will be retried later to avoid repeated registrations.',
  'shadowLimitTorOptIn': 'Measuring it needs a separate engine and your informed consent (long bootstrap, data and battery use, and the network can see this protocol being used). Not offered in this version.',
  'shadowLimitIncomplete': 'The last measurement did not finish and has no valid result.',
};

const Map<String, String> _shadowV4Ru = {
  'shadowLvlActive': 'Текущий маршрут — измеряется через это подключение',
  'shadowLvlEndToEnd': 'Измерен полностью (сквозной: данные ушли, и пришёл верный ответ)',
  'shadowLvlLeg': 'Измерен через текущее подключение (его нижний слой)',
  'shadowLvlHealth': 'Только ограниченная проверка (доступность края сервера, а не полная работа)',
  'shadowLvlTunnelOnly': 'Туннель поднялся, но обмен данными не подтверждён — не считается успехом',
  'shadowLvlNotUp': 'Не поднялся в последней проверке',
  'shadowLvlNotYet': 'Ещё не измерен',
  'shadowLastMeasured': 'Последнее измерение: {n} мин назад',
  'shadowLastMeasuredNow': 'Последнее измерение: только что',
  'shadowStaleNote': 'Результат устарел и не используется как текущее состояние.',
  'shadowRouteProbe': '{name} — отдельный тестовый движок',
  'shadowRouteProbeBlock': 'Другие режимы WARP',
  'shadowProbeNote': 'Запущен в отдельном процессе со своей тестовой идентичностью; ваше подключение не затронуто. Только для сведения — сам по себе не предлагает переключение.',
  'shadowProbeOptIn': 'Полное измерение других режимов WARP',
  'shadowProbeOptInDesc': 'Раз в 10–45 минут (по уровню активности) поднимает один режим WARP (MASQUE, WireGuard, Gool, …) в отдельном процессе, полностью независимо от вашего подключения, и измеряет его сквозным образом. Отдельная тестовая идентичность WARP создаётся один раз. Каждая проверка — около 64 КБ и меньше минуты; только в безлимитной сети, при открытом приложении и выключенной экономии заряда. В Windows — только в режиме прокси.',
  'shadowLimitIsolated': 'Для измерения нужен отдельный тестовый движок, которого нет в этой версии или на этой платформе.',
  'shadowLimitOptIn': 'Полное измерение отдельным движком выключено (включите в настройках ниже).',
  'shadowLimitResource': 'Сейчас не измеряется: экономия заряда, лимитная сеть или приложение в фоне.',
  'shadowLimitIdentity': 'Тестовая идентичность WARP ещё не готова; повтор позже, чтобы избежать повторных регистраций.',
  'shadowLimitTorOptIn': 'Для измерения нужен отдельный движок и ваше осознанное согласие (долгий запуск, расход данных и заряда, сеть видит использование протокола). В этой версии не предлагается.',
  'shadowLimitIncomplete': 'Последнее измерение не завершилось и не дало верного результата.',
};

const Map<String, String> _shadowV4Zh = {
  'shadowLvlActive': '当前路由 — 通过此连接测量',
  'shadowLvlEndToEnd': '已完整测量（端到端：数据发出并收到正确应答）',
  'shadowLvlLeg': '通过当前连接测量（其底层）',
  'shadowLvlHealth': '仅有限健康检查（可到达服务器边缘，并非完整运行）',
  'shadowLvlTunnelOnly': '隧道已建立，但未确认数据交换 — 不计为成功',
  'shadowLvlNotUp': '上次测试未能建立',
  'shadowLvlNotYet': '尚未测量',
  'shadowLastMeasured': '上次测量：{n} 分钟前',
  'shadowLastMeasuredNow': '上次测量：刚刚',
  'shadowStaleNote': '此结果已过时，不作为当前状态使用。',
  'shadowRouteProbe': '{name} — 独立测试引擎',
  'shadowRouteProbeBlock': '其他 WARP 模式',
  'shadowProbeNote': '在独立进程中以其自身的测试身份运行；您的连接未受影响。仅供参考 — 不会单独触发切换建议。',
  'shadowProbeOptIn': '完整测量其他 WARP 模式',
  'shadowProbeOptInDesc': '每 10–45 分钟（取决于活动级别）在独立进程中启动一种 WARP 模式（MASQUE、WireGuard、Gool…），与您的连接完全独立，并进行端到端测量。独立的 WARP 测试身份只创建一次。每次测试约 64 KB、不到一分钟；仅在不计流量的网络、应用打开且省电模式关闭时运行。Windows 上仅限代理模式。',
  'shadowLimitIsolated': '测量它需要独立的测试引擎，此版本或此平台没有。',
  'shadowLimitOptIn': '独立引擎的完整测量已关闭（在下方设置中开启）。',
  'shadowLimitResource': '当前不测量：省电模式、计流量网络或应用在后台。',
  'shadowLimitIdentity': 'WARP 测试身份尚未就绪；稍后重试，以避免重复注册。',
  'shadowLimitTorOptIn': '测量它需要独立引擎和您的知情同意（启动时间长、耗流量和电量，网络可看到正在使用该协议）。此版本未提供。',
  'shadowLimitIncomplete': '上次测量未完成，没有有效结果。',
};

const Map<String, String> _shadowV4Tk = {
  'shadowLvlActive': 'Häzirki ýol — şu birikme arkaly ölçülýär',
  'shadowLvlEndToEnd': 'Doly ölçüldi (başdan-aýak: maglumat gitdi we dogry jogap geldi)',
  'shadowLvlLeg': 'Häzirki birikmäňiz arkaly ölçüldi (onuň aşaky gatlagy)',
  'shadowLvlHealth': 'Diňe çäkli saglyk barlagy (serweriň gyrasyna ýetýär, doly işleýiş däl)',
  'shadowLvlTunnelOnly': 'Tunel açyldy, emma maglumat alyşmak tassyklanmady — üstünlik hasaplanmaýar',
  'shadowLvlNotUp': 'Soňky barlagda açylmady',
  'shadowLvlNotYet': 'Entek ölçülmedi',
  'shadowLastMeasured': 'Soňky ölçeg: {n} minut öň',
  'shadowLastMeasuredNow': 'Soňky ölçeg: häzir',
  'shadowStaleNote': 'Bu netije köne we häzirki ýagdaý hökmünde ulanylmaýar.',
  'shadowRouteProbe': '{name} — aýratyn synag hereketlendirijisi',
  'shadowRouteProbeBlock': 'Beýleki WARP tertipleri',
  'shadowProbeNote': 'Öz synag şahsyýeti bilen aýratyn prosesde işledi; birikmäňize degilmedi. Diňe maglumat üçin — özbaşdak çalyşmagy teklip etmeýär.',
  'shadowProbeOptIn': 'Beýleki WARP tertiplerini doly ölçemek',
  'shadowProbeOptInDesc': 'Her 10–45 minutdan (işjeňlik derejesine görä) bir WARP tertibini (MASQUE, WireGuard, Gool, …) birikmäňizden doly garaşsyz aýratyn prosesde açýar we başdan-aýak ölçeýär. Aýratyn WARP synag şahsyýeti bir gezek döredilýär. Her synag takmynan 64 KB we bir minutdan az; diňe çäksiz torda, programma açyk wagty we batareýa tygşytlaýjy öçük bolanda. Windows-da diňe proksi tertibinde.',
  'shadowLimitIsolated': 'Ony ölçemek üçin aýratyn synag hereketlendirijisi gerek, bu wersiýada ýa-da platformada ýok.',
  'shadowLimitOptIn': 'Aýratyn hereketlendiriji bilen doly ölçeg öçük (aşakdaky sazlamalarda açyň).',
  'shadowLimitResource': 'Häzir ölçülmeýär: batareýa tygşytlaýjy, çäkli tor ýa-da programma fonda.',
  'shadowLimitIdentity': 'WARP synag şahsyýeti entek taýýar däl; gaýtalanýan hasaba alyşlardan gaça durmak üçin soňra gaýtadan synanyşylar.',
  'shadowLimitTorOptIn': 'Ony ölçemek üçin aýratyn hereketlendiriji we siziň habarly razylygyňyz gerek (uzak işe başlama, maglumat we batareýa sarpy, tor bu protokolyň ulanylýandygyny görüp biler). Bu wersiýada hödürlenmeýär.',
  'shadowLimitIncomplete': 'Soňky ölçeg tamamlanmady we dogry netijesi ýok.',
};
