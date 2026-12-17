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
};
