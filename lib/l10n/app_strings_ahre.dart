// AHRE (M4) — AUTO scope strings, all five languages (fa is the design
// language; fa is RTL, handled by the app's Directionality).
// test/ahre_m4_ui_test.dart reads every getter in every locale.
part of 'app_strings.dart';

extension AhreStrings on AppStrings {
  String get ahreSecScope => _v['ahreSecScope']!;
  String get ahreScopeFixed => _v['ahreScopeFixed']!;
  String get ahreScopeShape => _v['ahreScopeShape']!;
  String get ahreScopeCompatible => _v['ahreScopeCompatible']!;
  String get ahreScopeExtended => _v['ahreScopeExtended']!;
  String get ahreScopeFixedDesc => _v['ahreScopeFixedDesc']!;
  String get ahreScopeShapeDesc => _v['ahreScopeShapeDesc']!;
  String get ahreScopeCompatibleDesc => _v['ahreScopeCompatibleDesc']!;
  String get ahreScopeExtendedDesc => _v['ahreScopeExtendedDesc']!;
  String get ahreTransportSwitch => _v['ahreTransportSwitch']!;
  String get ahreTransportSwitchDesc => _v['ahreTransportSwitchDesc']!;
  String get ahrePrivacyGuard => _v['ahrePrivacyGuard']!;
  String get ahreBaseMode => _v['ahreBaseMode']!;
  String get ahreBaseAuto => _v['ahreBaseAuto']!;
  String get ahreBaseManual => _v['ahreBaseManual']!;
  String get ahreBaseAutoDesc => _v['ahreBaseAutoDesc']!;
  String get ahreScopeAutoTileNote => _v['ahreScopeAutoTileNote']!;
  String get coreLogCapture => _v['coreLogCapture']!;
  String get coreLogCaptureDesc => _v['coreLogCaptureDesc']!;
  String get coreLogCaptureOff => _v['coreLogCaptureOff']!;
  String get connPendingNext => _v['connPendingNext']!;
  String get connReconnectNow => _v['connReconnectNow']!;
  String get capLanternUnavailable => _v['capLanternUnavailable']!;
  String get capLanternHybridUnavailable => _v['capLanternHybridUnavailable']!;
  String get upstreamGapLantern => _v['upstreamGapLantern']!;
  String get upstreamGapRelay => _v['upstreamGapRelay']!;
  String get upstreamGapTorSocks => _v['upstreamGapTorSocks']!;
  String get handshakeViaNotInMode => _v['handshakeViaNotInMode']!;
}

const List<String> ahreStringKeys = [
  'ahreSecScope',
  'ahreScopeFixed',
  'ahreScopeShape',
  'ahreScopeCompatible',
  'ahreScopeExtended',
  'ahreScopeFixedDesc',
  'ahreScopeShapeDesc',
  'ahreScopeCompatibleDesc',
  'ahreScopeExtendedDesc',
  'ahreTransportSwitch',
  'ahreTransportSwitchDesc',
  'ahrePrivacyGuard',
  'ahreBaseMode',
  'ahreBaseAuto',
  'ahreBaseManual',
  'ahreBaseAutoDesc',
  'ahreScopeAutoTileNote',
  'coreLogCapture',
  'coreLogCaptureDesc',
  'coreLogCaptureOff',
  'connPendingNext',
  'connReconnectNow',
  'capLanternUnavailable',
  'capLanternHybridUnavailable',
  'upstreamGapLantern',
  'upstreamGapRelay',
  'upstreamGapTorSocks',
  'handshakeViaNotInMode',
];

const Map<String, String> _ahreFa = {
  'ahreSecScope': 'دامنهٔ Auto برای پروتکل انتخابی',
  'ahreScopeFixed': 'ثابت',
  'ahreScopeShape': 'شکل',
  'ahreScopeCompatible': 'سازگار',
  'ahreScopeExtended': 'گسترده',
  'ahreScopeFixedDesc':
      'فقط همان پروتکلی که انتخاب کرده‌اید؛ مثل اتصال دستی، بدون هیچ جایگزین',
  'ahreScopeShapeDesc': 'همان خانواده با شکل‌های دیگر (تکی، زنجیره، معکوس)؛ مثلاً Tor تنها، Tor زنجیره‌ای یا Tor معکوس',
  'ahreScopeCompatibleDesc': 'خانواده‌های دیگری که همان سطح حریم خصوصی را دارند؛ مثلاً Psiphon و Lantern به‌جای یکدیگر',
  'ahreScopeExtendedDesc':
      'همهٔ خانواده‌های فعال، اما هرگز با حریم خصوصی کمتر از انتخاب شما',
  'ahreTransportSwitch': 'اجازهٔ تغییر HTTP/2 و HTTP/3',
  'ahreTransportSwitchDesc':
      'روشن (پیش‌فرض): Smart Auto در جایی که مجاز باشد بین HTTP/2 و HTTP/3 جابه‌جا می‌شود. خاموش: انتقال انتخابی شما ثابت می‌ماند. حالت‌هایی که فقط HTTP/2 دارند تغییر نمی‌کنند.',
  'ahrePrivacyGuard': 'Auto هرگز مسیری با حریم خصوصی کمتر از انتخاب شما انتخاب نمی‌کند و «متصل» فقط پس از عبور واقعی داده نمایش داده می‌شود.',
  'ahreBaseMode': 'انتخاب پایه',
  'ahreBaseAuto': 'Auto — انتخاب خودکار توسط AHRE',
  'ahreBaseManual': 'دستی',
  'ahreBaseAutoDesc': 'AHRE پروتکل پایهٔ WARP را بر اساس شبکه و تجربه انتخاب می‌کند؛ نوع ترکیب و جهت آن تغییر نمی‌کند. انتخاب دستی شما برای بازگشت حفظ می‌شود.',
  'ahreScopeAutoTileNote': 'این دامنه فقط روی پروتکلی که دستی انتخاب کرده‌اید اثر دارد؛ کاشی AUTO با موتور IAPE انتخاب می‌شود.',
  'connPendingNext': 'تغییر شما در اتصال بعدی اعمال می‌شود',
  'connReconnectNow': 'اتصال مجدد',
  'capLanternUnavailable': 'Lantern روی این پلتفرم در دسترس نیست',
  'capLanternHybridUnavailable': 'حالت‌های ترکیبی Lantern فقط روی Android اجرا می‌شوند',
  'upstreamGapLantern': 'Lantern و حالت‌های ترکیبی آن از پروکسی Upstream استفاده نمی‌کنند',
  'upstreamGapRelay': 'در تونل ویندوز، این حالت از رله داخلی استفاده می‌کند و پروکسی Upstream شما اعمال نمی‌شود',
  'upstreamGapTorSocks': 'Tor فقط از پروکسی socks5 عبور می‌کند؛ با این پروکسی اتصال Tor برقرار نمی‌شود',
  'handshakeViaNotInMode': 'پروتکل فعلی از Handshake-via استفاده نمی‌کند؛ فقط MASQUE، gool و mim روی HTTP/3 (و AUTO) آن را اجرا می‌کنند',
  'coreLogCapture': 'ثبت لاگ هسته‌ها',
  'coreLogCaptureDesc': 'خاموش (پیش‌فرض): هیچ لاگی روی دستگاه ذخیره نمی‌شود. روشن: حداکثر ۲ مگابایت برای جلسهٔ فعلی برنامه، با حذف رمزها و توکن‌ها؛ با بستن برنامه پاک می‌شود. تغییر آن اتصال را قطع نمی‌کند.',
  'coreLogCaptureOff': 'ثبت لاگ خاموش است',
};

const Map<String, String> _ahreEn = {
  'ahreSecScope': 'Auto scope for your protocol',
  'ahreScopeFixed': 'Fixed',
  'ahreScopeShape': 'Shape',
  'ahreScopeCompatible': 'Compatible',
  'ahreScopeExtended': 'Extended',
  'ahreScopeFixedDesc':
      'Only the protocol you picked — like a manual connect, no alternatives',
  'ahreScopeShapeDesc': 'The same family in other shapes (alone, chain, reverse) — e.g. Tor, Tor chain or Tor reverse',
  'ahreScopeCompatibleDesc': 'Other families with the same privacy level — e.g. Psiphon and Lantern for each other',
  'ahreScopeExtendedDesc':
      'Every enabled family, but never a lower privacy level than your pick',
  'ahreTransportSwitch': 'Allow switching HTTP/2 and HTTP/3',
  'ahreTransportSwitchDesc':
      'On (default): Smart Auto may switch MASQUE between HTTP/2 and HTTP/3 where both are allowed. Off: your chosen transport is kept. Modes that run HTTP/2 only are unchanged.',
  'ahrePrivacyGuard': 'Auto never picks a route with less privacy than yours, and «Connected» shows only after real data has crossed the tunnel.',
  'ahreBaseMode': 'Base selection',
  'ahreBaseAuto': 'Auto — chosen by AHRE',
  'ahreBaseManual': 'Manual',
  'ahreBaseAutoDesc': 'AHRE picks the WARP base protocol for the network from evidence; the combination and its direction never change. Your manual pick is kept for when you switch back.',
  'ahreScopeAutoTileNote': 'This scope applies to a protocol you picked manually; the AUTO tile is chosen by the IAPE engine.',
  'connPendingNext': 'Your change applies on the next connection',
  'connReconnectNow': 'Reconnect',
  'capLanternUnavailable': 'Lantern is not available on this platform',
  'capLanternHybridUnavailable': 'Lantern combined modes run on Android only',
  'upstreamGapLantern': 'Lantern and its combined modes do not use the upstream proxy',
  'upstreamGapRelay': 'In a Windows tunnel this mode uses the built-in relay; your upstream proxy is not applied',
  'upstreamGapTorSocks': 'Tor dials only through a socks5 proxy; with this proxy Tor will not connect',
  'handshakeViaNotInMode': 'The current protocol does not use handshake-via; only MASQUE, gool and mim on HTTP/3 (and AUTO) run it',
  'coreLogCapture': 'Record core logs',
  'coreLogCaptureDesc': 'Off (default): no log is stored on the device. On: at most 2 MB for this app session, with passwords and tokens removed; deleted when the app closes. Changing it never disconnects.',
  'coreLogCaptureOff': 'Core-log recording is off',
};

const Map<String, String> _ahreRu = {
  'ahreSecScope': 'Область Auto для вашего протокола',
  'ahreScopeFixed': 'Фиксированно',
  'ahreScopeShape': 'Форма',
  'ahreScopeCompatible': 'Совместимые',
  'ahreScopeExtended': 'Расширенно',
  'ahreScopeFixedDesc':
      'Только выбранный протокол — как ручное подключение, без замены',
  'ahreScopeShapeDesc': 'То же семейство в других формах (одиночный, цепочка, обратный) — например, Tor, цепочка Tor или обратный Tor',
  'ahreScopeCompatibleDesc': 'Другие семейства с тем же уровнем приватности — например, Psiphon и Lantern взаимозаменяемы',
  'ahreScopeExtendedDesc': 'Все включённые семейства, но никогда с меньшей приватностью, чем ваш выбор',
  'ahreTransportSwitch': 'Разрешить смену HTTP/2 и HTTP/3',
  'ahreTransportSwitchDesc':
      'Вкл. (по умолчанию): Smart Auto может переключать MASQUE между HTTP/2 и HTTP/3, где это допустимо. Выкл.: выбранный транспорт сохраняется. Режимы только с HTTP/2 не меняются.',
  'ahrePrivacyGuard': 'Auto никогда не выбирает маршрут с меньшей приватностью, чем ваш, а «Подключено» появляется только после реальной передачи данных.',
  'ahreBaseMode': 'Выбор базы',
  'ahreBaseAuto': 'Auto — выбирает AHRE',
  'ahreBaseManual': 'Вручную',
  'ahreBaseAutoDesc': 'AHRE выбирает базовый протокол WARP для сети по накопленным данным; комбинация и её направление не меняются. Ваш ручной выбор сохраняется.',
  'ahreScopeAutoTileNote': 'Эта область действует для протокола, выбранного вручную; плитку AUTO выбирает движок IAPE.',
  'connPendingNext': 'Изменение вступит в силу при следующем подключении',
  'connReconnectNow': 'Переподключить',
  'capLanternUnavailable': 'Lantern недоступен на этой платформе',
  'capLanternHybridUnavailable': 'Комбинированные режимы Lantern работают только на Android',
  'upstreamGapLantern': 'Lantern и его комбинированные режимы не используют upstream-прокси',
  'upstreamGapRelay': 'В туннеле Windows этот режим использует встроенный ретранслятор; ваш upstream-прокси не применяется',
  'upstreamGapTorSocks': 'Tor подключается только через socks5-прокси; с этим прокси Tor не подключится',
  'handshakeViaNotInMode': 'Текущий протокол не использует handshake-via; его применяют только MASQUE, gool и mim на HTTP/3 (и AUTO)',
  'coreLogCapture': 'Запись журналов ядер',
  'coreLogCaptureDesc': 'Выкл. (по умолчанию): журнал не сохраняется. Вкл.: не более 2 МБ за текущий сеанс приложения, без паролей и токенов; удаляется при закрытии приложения. Переключение не разрывает соединение.',
  'coreLogCaptureOff': 'Запись журналов выключена',
};

const Map<String, String> _ahreZh = {
  'ahreSecScope': '所选协议的自动范围',
  'ahreScopeFixed': '固定',
  'ahreScopeShape': '形态',
  'ahreScopeCompatible': '兼容',
  'ahreScopeExtended': '扩展',
  'ahreScopeFixedDesc': '仅使用您选择的协议——与手动连接相同，不做替换',
  'ahreScopeShapeDesc': '同一协议族的其他形态（单独、链式、反向）——例如 Tor、Tor 链式或 Tor 反向',
  'ahreScopeCompatibleDesc': '隐私级别相同的其他协议族——例如 Psiphon 与 Lantern 互为替代',
  'ahreScopeExtendedDesc': '所有已启用的协议族，但绝不低于您所选的隐私级别',
  'ahreTransportSwitch': '允许切换 HTTP/2 与 HTTP/3',
  'ahreTransportSwitchDesc':
      '开启（默认）：在允许的情况下，Smart Auto 可在 HTTP/2 与 HTTP/3 之间切换 MASQUE。关闭：保留您选择的传输方式。仅支持 HTTP/2 的模式不受影响。',
  'ahrePrivacyGuard': '自动模式绝不会选择隐私低于您所选的线路，且仅在数据真实通过隧道后才显示“已连接”。',
  'ahreBaseMode': '基础选择',
  'ahreBaseAuto': '自动 — 由 AHRE 选择',
  'ahreBaseManual': '手动',
  'ahreBaseAutoDesc': 'AHRE 根据网络和已有数据选择 WARP 基础协议；组合方式及其方向不会改变。您的手动选择会保留，便于切换回来。',
  'ahreScopeAutoTileNote': '此范围仅适用于您手动选择的协议；AUTO 磁贴由 IAPE 引擎选择。',
  'connPendingNext': '您的更改将在下次连接时生效',
  'connReconnectNow': '重新连接',
  'capLanternUnavailable': 'Lantern 在此平台上不可用',
  'capLanternHybridUnavailable': 'Lantern 组合模式仅在 Android 上运行',
  'upstreamGapLantern': 'Lantern 及其组合模式不使用上游代理',
  'upstreamGapRelay': '在 Windows 隧道中，此模式使用内置中继，您的上游代理不会生效',
  'upstreamGapTorSocks': 'Tor 只能通过 socks5 代理连接；使用此代理 Tor 将无法连接',
  'handshakeViaNotInMode': '当前协议不使用 handshake-via；只有基于 HTTP/3 的 MASQUE、gool、mim（以及 AUTO）会使用它',
  'coreLogCapture': '记录内核日志',
  'coreLogCaptureDesc': '关闭（默认）：设备上不保存任何日志。开启：本次应用会话最多 2 MB，已去除密码和令牌；关闭应用时删除。切换不会断开连接。',
  'coreLogCaptureOff': '内核日志记录已关闭',
};

const Map<String, String> _ahreTk = {
  'ahreSecScope': 'Saýlanan protokol üçin Awtomatiki çägi',
  'ahreScopeFixed': 'Durnukly',
  'ahreScopeShape': 'Görnüş',
  'ahreScopeCompatible': 'Gabat gelýän',
  'ahreScopeExtended': 'Giňeldilen',
  'ahreScopeFixedDesc':
      'Diňe siziň saýlan protokolyňyz — el bilen birikme ýaly, çalşyksyz',
  'ahreScopeShapeDesc': 'Şol maşgala beýleki görnüşlerde (ýeke, zynjyr, ters) — meselem Tor, Tor zynjyry ýa-da ters Tor',
  'ahreScopeCompatibleDesc': 'Şol bir gizlinlik derejeli beýleki maşgalalar — meselem Psiphon we Lantern biri-biriniň ýerine',
  'ahreScopeExtendedDesc': 'Ähli işjeň maşgalalar, ýöne hiç haçan siziň saýlawyňyzdan pes gizlinlik bilen däl',
  'ahreTransportSwitch': 'HTTP/2 we HTTP/3 çalyşmaga rugsat',
  'ahreTransportSwitchDesc':
      'Açyk (deslapky): Smart Auto rugsat berlen ýerinde MASQUE-ni HTTP/2 we HTTP/3 arasynda çalyşyp biler. Öçük: saýlan ulagyňyz saklanýar. Diňe HTTP/2 tertipleri üýtgemeýär.',
  'ahrePrivacyGuard': 'Awtomatiki hiç haçan siziňkiden pes gizlinlikli ugry saýlamaýar we «Birikdi» diňe hakyky maglumat tunelden geçenden soň görkezilýär.',
  'ahreBaseMode': 'Esasy saýlamak',
  'ahreBaseAuto': 'Awtomatiki — AHRE saýlaýar',
  'ahreBaseManual': 'El bilen',
  'ahreBaseAutoDesc': 'AHRE tora we tejribä görä WARP esasy protokolyny saýlaýar; birleşmäniň görnüşi we ugry üýtgemeýär. El bilen saýlawyňyz yzyna geçmek üçin saklanýar.',
  'ahreScopeAutoTileNote': 'Bu çäk diňe el bilen saýlan protokolyňyza degişli; AUTO kafelini IAPE hereketlendirijisi saýlaýar.',
  'connPendingNext': 'Üýtgeşmäňiz indiki birikmede ulanylar',
  'connReconnectNow': 'Täzeden birik',
  'capLanternUnavailable': 'Lantern bu platformada elýeterli däl',
  'capLanternHybridUnavailable': 'Lantern birleşdirilen tertipleri diňe Android-da işleýär',
  'upstreamGapLantern': 'Lantern we onuň birleşdirilen tertipleri upstream proksini ulanmaýar',
  'upstreamGapRelay': 'Windows tunelinde bu tertip içki releni ulanýar; upstream proksiňiz ulanylmaýar',
  'upstreamGapTorSocks': 'Tor diňe socks5 proksi arkaly birigýär; bu proksi bilen Tor birikmez',
  'handshakeViaNotInMode': 'Häzirki protokol handshake-via ulanmaýar; ony diňe HTTP/3-däki MASQUE, gool we mim (we AUTO) işledýär',
  'coreLogCapture': 'Ýadro žurnallaryny ýazmak',
  'coreLogCaptureDesc': 'Öçük (deslapky): enjamda hiç hili žurnal saklanmaýar. Açyk: programmanyň şu sessiýasy üçin iň köp 2 MB, açar sözler we tokenler aýrylýar; programma ýapylanda pozulýar. Üýtgetmek birikmäni kesmeýär.',
  'coreLogCaptureOff': 'Žurnal ýazmak öçük',
};
