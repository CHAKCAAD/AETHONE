// IAPE — the intelligent Auto engine's strings (settings › Auto page, the
// home reason caption), all five languages (fa is the design language).
// test/iape_ui_test.dart reads every getter in every locale.
part of 'app_strings.dart';

extension IapeStrings on AppStrings {
  String get autoEngineTitle => _v['autoEngineTitle']!;
  String get autoEngineSub => _v['autoEngineSub']!;
  String get secAutoPolicy => _v['secAutoPolicy']!;
  String get policyBalanced => _v['policyBalanced']!;
  String get policyFastest => _v['policyFastest']!;
  String get policyStable => _v['policyStable']!;
  String get policyBattery => _v['policyBattery']!;
  String get policyBalancedDesc => _v['policyBalancedDesc']!;
  String get policyFastestDesc => _v['policyFastestDesc']!;
  String get policyStableDesc => _v['policyStableDesc']!;
  String get policyBatteryDesc => _v['policyBatteryDesc']!;
  String get secAutoInfo => _v['secAutoInfo']!;
  String get autoInfoLastPick => _v['autoInfoLastPick']!;
  String get autoInfoSuccesses => _v['autoInfoSuccesses']!;
  String get autoInfoRate => _v['autoInfoRate']!;
  String get autoInfoBestHere => _v['autoInfoBestHere']!;
  String get autoInfoLastLearned => _v['autoInfoLastLearned']!;
  String get autoInfoKnown => _v['autoInfoKnown']!;
  String get autoInfoNone => _v['autoInfoNone']!;
  String get autoInfoEmpty => _v['autoInfoEmpty']!;
  String get autoClear => _v['autoClear']!;
  String get autoClearDone => _v['autoClearDone']!;
  String get autoPrivacyNote => _v['autoPrivacyNote']!;
  String get autoAgoNow => _v['autoAgoNow']!;
  String autoAgoMin(int n) => _v['autoAgoMin']!.replaceAll('{n}', '$n');
  String autoAgoHour(int n) => _v['autoAgoHour']!.replaceAll('{n}', '$n');
  String autoAgoDay(int n) => _v['autoAgoDay']!.replaceAll('{n}', '$n');
  String autoOfTotal(int a, int b) =>
      _v['autoOfTotal']!.replaceAll('{a}', '$a').replaceAll('{b}', '$b');

  /// The reason sentence for an Auto pick ({name} = the protocol).
  String autoReason(String code, String name) =>
      (_v['autoReason_$code'] ?? _v['autoReason_bestHere']!)
          .replaceAll('{name}', name);
}

const Map<String, String> _iapeFa = {
  'autoEngineTitle': 'Auto هوشمند',
  'autoEngineSub': 'از اتصال‌های شما یاد می‌گیرد و بهترین پروتکل را انتخاب می‌کند',
  'secAutoPolicy': 'اولویت انتخاب',
  'policyBalanced': 'متعادل',
  'policyFastest': 'سریع‌ترین',
  'policyStable': 'پایدارترین',
  'policyBattery': 'کم‌مصرف',
  'policyBalancedDesc': 'تعادل بین سرعت، پایداری و مصرف باتری (پیشنهادی)',
  'policyFastestDesc': 'اولویت با سرعت برقراری اتصال و کمترین تأخیر',
  'policyStableDesc': 'اولویت با احتمال موفقیت و کمترین قطعی',
  'policyBatteryDesc': 'اولویت با پروتکل‌های کم‌مصرف‌تر',
  'secAutoInfo': 'آنچه Auto یاد گرفته',
  'autoInfoLastPick': 'آخرین انتخاب Auto',
  'autoInfoSuccesses': 'اتصال‌های موفق Auto',
  'autoInfoRate': 'موفقیت در اولین انتخاب',
  'autoInfoBestHere': 'بهترین در این شبکه',
  'autoInfoLastLearned': 'آخرین یادگیری',
  'autoInfoKnown': 'پروتکل‌های دارای سابقه',
  'autoInfoNone': 'هنوز ثبت نشده',
  'autoInfoEmpty': 'هنوز سابقه‌ای ثبت نشده است. هر اتصال، دستی یا Auto، به یادگیری اضافه می‌شود.',
  'autoClear': 'پاک‌کردن سوابق یادگیری',
  'autoClearDone': 'سوابق یادگیری Auto پاک شد',
  'autoPrivacyNote': 'فقط کیفیت اتصال ذخیره می‌شود: زمان اتصال، تأخیر، پایداری و سرعت. هیچ محتوای ترافیک، آدرس سایت یا نام شبکه‌ای ذخیره نمی‌شود و همه‌چیز فقط روی همین دستگاه می‌ماند.',
  'autoAgoNow': 'همین حالا',
  'autoAgoMin': '{n} دقیقه پیش',
  'autoAgoHour': '{n} ساعت پیش',
  'autoAgoDay': '{n} روز پیش',
  'autoOfTotal': '{a} از {b}',
  'autoReason_coldStart': '{name} انتخاب شد؛ اولین اتصال Auto در این شبکه',
  'autoReason_bestHere': '{name} انتخاب شد؛ در این شبکه بهترین سابقهٔ ثبت‌شده را دارد',
  'autoReason_bestSimilar': '{name} انتخاب شد؛ در شبکه‌های مشابه بهترین عملکرد را داشته',
  'autoReason_failover': '{name} به‌عنوان جایگزین وصل شد؛ پروتکل قبلی وصل نشد یا قطع شد',
  'autoReason_udpRestricted': '{name} انتخاب شد؛ در این شبکه UDP محدود به نظر می‌رسد',
  'autoReason_tcpRestricted': '{name} انتخاب شد؛ در این شبکه TCP محدود به نظر می‌رسد',
  'autoReason_exploring': '{name} برای یادگیری این شبکه امتحان شد',
};

const Map<String, String> _iapeEn = {
  'autoEngineTitle': 'Smart Auto',
  'autoEngineSub': 'Learns from your connections and picks the best protocol',
  'secAutoPolicy': 'Selection priority',
  'policyBalanced': 'Balanced',
  'policyFastest': 'Fastest',
  'policyStable': 'Most stable',
  'policyBattery': 'Battery saver',
  'policyBalancedDesc': 'A balance of speed, stability and battery (recommended)',
  'policyFastestDesc': 'Prefers the quickest connect and the lowest latency',
  'policyStableDesc': 'Prefers the highest success rate and the fewest drops',
  'policyBatteryDesc': 'Prefers the lighter protocols',
  'secAutoInfo': 'What Auto has learned',
  'autoInfoLastPick': 'Last Auto pick',
  'autoInfoSuccesses': 'Successful Auto connects',
  'autoInfoRate': 'First-pick success',
  'autoInfoBestHere': 'Best on this network',
  'autoInfoLastLearned': 'Last learned',
  'autoInfoKnown': 'Protocols with history',
  'autoInfoNone': 'Not recorded yet',
  'autoInfoEmpty': 'No history yet. Every connection, manual or Auto, adds to what it learns.',
  'autoClear': 'Clear learning history',
  'autoClearDone': 'Auto learning history cleared',
  'autoPrivacyNote': 'Only connection quality is stored: connect time, latency, stability and speed. No traffic content, site addresses or network names are stored, and everything stays on this device.',
  'autoAgoNow': 'just now',
  'autoAgoMin': '{n} min ago',
  'autoAgoHour': '{n} h ago',
  'autoAgoDay': '{n} d ago',
  'autoOfTotal': '{a} of {b}',
  'autoReason_coldStart': '{name} picked — the first Auto connect on this network',
  'autoReason_bestHere': '{name} picked — the best recorded history on this network',
  'autoReason_bestSimilar': '{name} picked — it performed best on similar networks',
  'autoReason_failover': '{name} connected as a fallback — the previous protocol failed or dropped',
  'autoReason_udpRestricted': '{name} picked — UDP looks restricted on this network',
  'autoReason_tcpRestricted': '{name} picked — TCP looks restricted on this network',
  'autoReason_exploring': '{name} tried to learn this network',
};

const Map<String, String> _iapeRu = {
  'autoEngineTitle': 'Умный Auto',
  'autoEngineSub': 'Учится на ваших подключениях и выбирает лучший протокол',
  'secAutoPolicy': 'Приоритет выбора',
  'policyBalanced': 'Баланс',
  'policyFastest': 'Самый быстрый',
  'policyStable': 'Самый стабильный',
  'policyBattery': 'Экономия заряда',
  'policyBalancedDesc': 'Баланс скорости, стабильности и заряда (рекомендуется)',
  'policyFastestDesc': 'Быстрое подключение и минимальная задержка',
  'policyStableDesc': 'Наибольший успех и наименьшее число обрывов',
  'policyBatteryDesc': 'Предпочитает более лёгкие протоколы',
  'secAutoInfo': 'Чему научился Auto',
  'autoInfoLastPick': 'Последний выбор Auto',
  'autoInfoSuccesses': 'Успешные подключения Auto',
  'autoInfoRate': 'Успех с первой попытки',
  'autoInfoBestHere': 'Лучший в этой сети',
  'autoInfoLastLearned': 'Последнее обучение',
  'autoInfoKnown': 'Протоколы с историей',
  'autoInfoNone': 'Пока не записано',
  'autoInfoEmpty': 'Истории пока нет. Каждое подключение, ручное или Auto, пополняет обучение.',
  'autoClear': 'Очистить историю обучения',
  'autoClearDone': 'История обучения Auto очищена',
  'autoPrivacyNote': 'Хранится только качество соединения: время подключения, задержка, стабильность и скорость. Содержимое трафика, адреса сайтов и имена сетей не сохраняются, всё остаётся на этом устройстве.',
  'autoAgoNow': 'только что',
  'autoAgoMin': '{n} мин назад',
  'autoAgoHour': '{n} ч назад',
  'autoAgoDay': '{n} дн назад',
  'autoOfTotal': '{a} из {b}',
  'autoReason_coldStart': 'Выбран {name} — первое подключение Auto в этой сети',
  'autoReason_bestHere': 'Выбран {name} — лучшая история в этой сети',
  'autoReason_bestSimilar': 'Выбран {name} — лучше всего работал в похожих сетях',
  'autoReason_failover': '{name} подключён как запасной — предыдущий протокол не смог или оборвался',
  'autoReason_udpRestricted': 'Выбран {name} — UDP в этой сети, похоже, ограничен',
  'autoReason_tcpRestricted': 'Выбран {name} — TCP в этой сети, похоже, ограничен',
  'autoReason_exploring': '{name} проверен, чтобы изучить эту сеть',
};

const Map<String, String> _iapeZh = {
  'autoEngineTitle': '智能 Auto',
  'autoEngineSub': '从您的连接中学习并选择最佳协议',
  'secAutoPolicy': '选择优先级',
  'policyBalanced': '均衡',
  'policyFastest': '最快',
  'policyStable': '最稳定',
  'policyBattery': '省电',
  'policyBalancedDesc': '在速度、稳定性与电量之间平衡（推荐）',
  'policyFastestDesc': '优先最快连接与最低延迟',
  'policyStableDesc': '优先最高成功率与最少断线',
  'policyBatteryDesc': '优先更轻量的协议',
  'secAutoInfo': 'Auto 学到的内容',
  'autoInfoLastPick': 'Auto 上次选择',
  'autoInfoSuccesses': 'Auto 成功连接',
  'autoInfoRate': '首选成功率',
  'autoInfoBestHere': '此网络最佳',
  'autoInfoLastLearned': '上次学习',
  'autoInfoKnown': '有记录的协议',
  'autoInfoNone': '尚未记录',
  'autoInfoEmpty': '暂无记录。每次连接（手动或 Auto）都会加入学习。',
  'autoClear': '清除学习记录',
  'autoClearDone': '已清除 Auto 学习记录',
  'autoPrivacyNote': '仅保存连接质量：连接时间、延迟、稳定性与速度。不保存任何流量内容、网址或网络名称，所有数据只留在本设备。',
  'autoAgoNow': '刚刚',
  'autoAgoMin': '{n} 分钟前',
  'autoAgoHour': '{n} 小时前',
  'autoAgoDay': '{n} 天前',
  'autoOfTotal': '{a} / {b}',
  'autoReason_coldStart': '已选择 {name}：此网络上的首次 Auto 连接',
  'autoReason_bestHere': '已选择 {name}：此网络上记录最佳',
  'autoReason_bestSimilar': '已选择 {name}：在类似网络上表现最佳',
  'autoReason_failover': '{name} 作为备选已连接：上一个协议失败或断开',
  'autoReason_udpRestricted': '已选择 {name}：此网络的 UDP 似乎受限',
  'autoReason_tcpRestricted': '已选择 {name}：此网络的 TCP 似乎受限',
  'autoReason_exploring': '尝试 {name} 以了解此网络',
};

const Map<String, String> _iapeTk = {
  'autoEngineTitle': 'Akylly Auto',
  'autoEngineSub': 'Birikmeleriňizden öwrenýär we iň gowy protokoly saýlaýar',
  'secAutoPolicy': 'Saýlaw ileri tutulmasy',
  'policyBalanced': 'Deňagramly',
  'policyFastest': 'Iň çalt',
  'policyStable': 'Iň durnukly',
  'policyBattery': 'Batareýa tygşytly',
  'policyBalancedDesc': 'Tizlik, durnuklylyk we batareýa deňagramlylygy (maslahat berilýär)',
  'policyFastestDesc': 'Iň çalt birikme we iň pes gijikme',
  'policyStableDesc': 'Iň ýokary üstünlik we iň az kesilme',
  'policyBatteryDesc': 'Has ýeňil protokollary saýlaýar',
  'secAutoInfo': 'Auto näme öwrendi',
  'autoInfoLastPick': 'Auto-nyň soňky saýlawy',
  'autoInfoSuccesses': 'Auto üstünlikli birikmeler',
  'autoInfoRate': 'Ilkinji saýlawda üstünlik',
  'autoInfoBestHere': 'Bu ulgamda iň gowusy',
  'autoInfoLastLearned': 'Soňky öwreniş',
  'autoInfoKnown': 'Taryhy bar protokollar',
  'autoInfoNone': 'Entek ýazylmady',
  'autoInfoEmpty': 'Entek taryh ýok. Her birikme, el bilen ýa-da Auto, öwrenişe goşulýar.',
  'autoClear': 'Öwreniş taryhyny arassala',
  'autoClearDone': 'Auto öwreniş taryhy arassalandy',
  'autoPrivacyNote': 'Diňe birikmäniň hili saklanýar: birikme wagty, gijikme, durnuklylyk we tizlik. Trafik mazmuny, sahypa salgylary ýa-da ulgam atlary saklanmaýar, hemmesi şu enjamda galýar.',
  'autoAgoNow': 'ýaňy',
  'autoAgoMin': '{n} min öň',
  'autoAgoHour': '{n} sag öň',
  'autoAgoDay': '{n} gün öň',
  'autoOfTotal': '{a} / {b}',
  'autoReason_coldStart': '{name} saýlandy — bu ulgamda ilkinji Auto birikme',
  'autoReason_bestHere': '{name} saýlandy — bu ulgamda iň gowy taryh',
  'autoReason_bestSimilar': '{name} saýlandy — meňzeş ulgamlarda iň gowy işledi',
  'autoReason_failover': '{name} ätiýaçlyk hökmünde birikdi — öňki protokol başartmady ýa-da kesildi',
  'autoReason_udpRestricted': '{name} saýlandy — bu ulgamda UDP çäklendirilen ýaly',
  'autoReason_tcpRestricted': '{name} saýlandy — bu ulgamda TCP çäklendirilen ýaly',
  'autoReason_exploring': '{name} bu ulgamy öwrenmek üçin synanyldy',
};
