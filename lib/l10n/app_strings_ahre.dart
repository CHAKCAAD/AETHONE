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
  String get ahreBaseRunning => _v['ahreBaseRunning']!;
  String get ahreScopeAutoTileNote => _v['ahreScopeAutoTileNote']!;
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
  'ahreBaseRunning',
  'ahreScopeAutoTileNote',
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
      'خاموش (پیشنهادی): Auto حالت MASQUE شما را تغییر نمی‌دهد',
  'ahrePrivacyGuard': 'Auto هرگز مسیری با حریم خصوصی کمتر از انتخاب شما انتخاب نمی‌کند و «متصل» فقط پس از عبور واقعی داده نمایش داده می‌شود.',
  'ahreBaseMode': 'انتخاب پایه',
  'ahreBaseAuto': 'Auto — انتخاب خودکار توسط AHRE',
  'ahreBaseManual': 'دستی',
  'ahreBaseAutoDesc': 'AHRE پروتکل پایهٔ WARP را بر اساس شبکه و تجربه انتخاب می‌کند؛ نوع ترکیب و جهت آن تغییر نمی‌کند. انتخاب دستی شما برای بازگشت حفظ می‌شود.',
  'ahreBaseRunning': 'پایه',
  'ahreScopeAutoTileNote': 'این دامنه فقط روی پروتکلی که دستی انتخاب کرده‌اید اثر دارد؛ کاشی AUTO با موتور IAPE انتخاب می‌شود.',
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
      'Off (recommended): Auto keeps your MASQUE transport',
  'ahrePrivacyGuard': 'Auto never picks a route with less privacy than yours, and «Connected» shows only after real data has crossed the tunnel.',
  'ahreBaseMode': 'Base selection',
  'ahreBaseAuto': 'Auto — chosen by AHRE',
  'ahreBaseManual': 'Manual',
  'ahreBaseAutoDesc': 'AHRE picks the WARP base protocol for the network from evidence; the combination and its direction never change. Your manual pick is kept for when you switch back.',
  'ahreBaseRunning': 'Base',
  'ahreScopeAutoTileNote': 'This scope applies to a protocol you picked manually; the AUTO tile is chosen by the IAPE engine.',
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
      'Выкл. (рекомендуется): Auto сохраняет ваш транспорт MASQUE',
  'ahrePrivacyGuard': 'Auto никогда не выбирает маршрут с меньшей приватностью, чем ваш, а «Подключено» появляется только после реальной передачи данных.',
  'ahreBaseMode': 'Выбор базы',
  'ahreBaseAuto': 'Auto — выбирает AHRE',
  'ahreBaseManual': 'Вручную',
  'ahreBaseAutoDesc': 'AHRE выбирает базовый протокол WARP для сети по накопленным данным; комбинация и её направление не меняются. Ваш ручной выбор сохраняется.',
  'ahreBaseRunning': 'База',
  'ahreScopeAutoTileNote': 'Эта область действует для протокола, выбранного вручную; плитку AUTO выбирает движок IAPE.',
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
  'ahreTransportSwitchDesc': '关闭（推荐）：自动模式保留您的 MASQUE 传输方式',
  'ahrePrivacyGuard': '自动模式绝不会选择隐私低于您所选的线路，且仅在数据真实通过隧道后才显示“已连接”。',
  'ahreBaseMode': '基础选择',
  'ahreBaseAuto': '自动 — 由 AHRE 选择',
  'ahreBaseManual': '手动',
  'ahreBaseAutoDesc': 'AHRE 根据网络和已有数据选择 WARP 基础协议；组合方式及其方向不会改变。您的手动选择会保留，便于切换回来。',
  'ahreBaseRunning': '基础',
  'ahreScopeAutoTileNote': '此范围仅适用于您手动选择的协议；AUTO 磁贴由 IAPE 引擎选择。',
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
      'Öçük (maslahat berilýär): Awtomatiki MASQUE ulagyňyzy saklaýar',
  'ahrePrivacyGuard': 'Awtomatiki hiç haçan siziňkiden pes gizlinlikli ugry saýlamaýar we «Birikdi» diňe hakyky maglumat tunelden geçenden soň görkezilýär.',
  'ahreBaseMode': 'Esasy saýlamak',
  'ahreBaseAuto': 'Awtomatiki — AHRE saýlaýar',
  'ahreBaseManual': 'El bilen',
  'ahreBaseAutoDesc': 'AHRE tora we tejribä görä WARP esasy protokolyny saýlaýar; birleşmäniň görnüşi we ugry üýtgemeýär. El bilen saýlawyňyz yzyna geçmek üçin saklanýar.',
  'ahreBaseRunning': 'Esas',
  'ahreScopeAutoTileNote': 'Bu çäk diňe el bilen saýlan protokolyňyza degişli; AUTO kafelini IAPE hereketlendirijisi saýlaýar.',
};
