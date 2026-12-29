// v1.2 — the Lantern ⇄ WARP hybrids: protocol names + the Lantern settings
// page's «Lantern modes» and «Lantern combined-mode base» sections, all five
// languages (fa is the design language). test/lantern_hybrid_test.dart reads
// every key in every locale.
part of 'app_strings.dart';

extension LanternHybridStrings on AppStrings {
  String get secLanternModes => _v['secLanternModes']!;
  String get lanternModeStandaloneDesc => _v['lanternModeStandaloneDesc']!;
  String get lanternModeChainDesc => _v['lanternModeChainDesc']!;
  String get lanternModeReverseDesc => _v['lanternModeReverseDesc']!;
  String get lanternModeInUse => _v['lanternModeInUse']!;
  String get lanternModeUse => _v['lanternModeUse']!;
  String get lanternModeBaseIs => _v['lanternModeBaseIs']!;
  String get secLanternLeg => _v['secLanternLeg']!;
  String get lanternLegLabel => _v['lanternLegLabel']!;
  String get lanternLegDesc => _v['lanternLegDesc']!;
  String get lanternLegReverseMapped => _v['lanternLegReverseMapped']!;
  String get lanternLegReverseH2 => _v['lanternLegReverseH2']!;
  String get secLanternScope => _v['secLanternScope']!;
  String get lanternScopeLocation => _v['lanternScopeLocation']!;
  String get lanternScopeUdp => _v['lanternScopeUdp']!;
  String get lanternScopeCommon => _v['lanternScopeCommon']!;
  String get lanternScopeShieldUdp => _v['lanternScopeShieldUdp']!;
  String get lanternHybridPlatformNote => _v['lanternHybridPlatformNote']!;

  /// The hop chain of a Lantern mode, in traffic order, with localized hop
  /// names («WARP → Lantern» for Lantern over WARP).
  String lanternModeChain(ProtocolId id) => switch (id) {
        ProtocolId.lanternChain =>
          '${_v['hopWarp']!} → ${_v['hopLantern']!}',
        ProtocolId.lanternReverse =>
          '${_v['hopLantern']!} → ${_v['hopWarp']!}',
        _ => _v['hopLantern']!,
      };
}

const Map<String, String> _lhFa = {
  // M4.4 — Fox is experimental: the label always says so.
  'protoFox': 'فاکس · آزمایشی',
  'protoLanternOverWarp': 'لنترن اور وارپ',
  'protoWarpOverLantern': 'وارپ اور لنترن',
  'hopWarp': 'وارپ',
  'hopLantern': 'لنترن',
  'secLanternModes': 'حالت‌های لنترن',
  'lanternModeStandaloneDesc':
      'لنترن به‌تنهایی: ترافیک مستقیم به سرورهای لنترن می‌رود. خروجی: سرور لنترن',
  'lanternModeChainDesc':
      'اول وارپ وصل می‌شود؛ بعد لنترن فقط از داخل وارپ به سرورهایش می‌رسد. خروجی: سرور لنترن',
  'lanternModeReverseDesc':
      'اول لنترن وصل می‌شود؛ بعد تونل وارپ از داخل لنترن برقرار می‌شود. خروجی: وارپ (کلودفلر)',
  'lanternModeInUse': 'در حال استفاده',
  'lanternModeUse': 'انتخاب',
  'lanternModeBaseIs': 'پایهٔ Aether:',
  'secLanternLeg': 'پایهٔ حالت‌های ترکیبی لنترن',
  'lanternLegLabel': 'پروتکل Aether زیر لنترن اور وارپ و وارپ اور لنترن',
  'lanternLegDesc':
      'هر دو حالت ترکیبی لنترن تونل Aether (وارپ) را با این پروتکل می‌سازند. این انتخاب مستقل از پایهٔ سایفون و تور است',
  'lanternLegReverseMapped':
      'در وارپ اور لنترن، وارپ از راه TCP لنترن گرفته می‌شود: وایرگارد و گول کلاسیک (نیازمند UDP) خودکار به ماسک تغییر می‌کنند',
  'lanternLegReverseH2': 'در وارپ اور لنترن ماسک همیشه روی HTTP/2 اجرا می‌شود',
  'secLanternScope': 'کدام تنظیم کجا اثر دارد',
  'lanternScopeLocation':
      'لوکیشن: در لنترن و لنترن اور وارپ کشور خروجی است؛ در وارپ اور لنترن سرور لنترنِ حامل وارپ را انتخاب می‌کند (خروجی وارپ است)',
  'lanternScopeUdp':
      'UDP: در لنترن و لنترن اور وارپ؛ وارپ اور لنترن فقط TCP است (DNS با Fake-IP کار می‌کند)',
  'lanternScopeCommon':
      'دست‌دادن سازگار و مهلت اتصال: هر سه حالت. پایهٔ Aether: فقط دو حالت ترکیبی',
  'lanternScopeShieldUdp':
      'با سپر خانواده روشن، تونل‌هایی که به لنترن می‌رسند فقط TCP هستند و در لنترن اور وارپ پروتکل‌های UDP لنترن از وارپ عبور نمی‌کنند',
  'lanternHybridPlatformNote':
      'حالت‌های ترکیبی لنترن در این نسخه فقط روی اندروید در دسترس‌اند',
};

const Map<String, String> _lhEn = {
  // M4.4 — Fox is experimental: the label always says so.
  'protoFox': 'FOX · EXPERIMENTAL',
  'protoLanternOverWarp': 'LANTERN OVER WARP',
  'protoWarpOverLantern': 'WARP OVER LANTERN',
  'hopWarp': 'WARP',
  'hopLantern': 'Lantern',
  'secLanternModes': 'Lantern modes',
  'lanternModeStandaloneDesc':
      'Lantern alone: traffic goes straight to Lantern’s servers. Exit: a Lantern server',
  'lanternModeChainDesc':
      'WARP connects first; Lantern then reaches its servers only through WARP. Exit: a Lantern server',
  'lanternModeReverseDesc':
      'Lantern connects first; the WARP tunnel is then dialled through Lantern. Exit: WARP (Cloudflare)',
  'lanternModeInUse': 'In use',
  'lanternModeUse': 'Use',
  'lanternModeBaseIs': 'Aether base:',
  'secLanternLeg': 'Base of the Lantern combined modes',
  'lanternLegLabel': 'Aether protocol under Lantern over WARP and WARP over Lantern',
  'lanternLegDesc':
      'Both Lantern combined modes build the Aether (WARP) tunnel with this protocol. Independent of the Psiphon and Tor bases',
  'lanternLegReverseMapped':
      'In WARP over Lantern, WARP is reached over Lantern’s TCP: WireGuard and GOOL Classic (they need UDP) map to MASQUE automatically',
  'lanternLegReverseH2': 'In WARP over Lantern, MASQUE always runs over HTTP/2',
  'secLanternScope': 'Which setting applies where',
  'lanternScopeLocation':
      'Location: the exit country in Lantern and Lantern over WARP; in WARP over Lantern it picks the Lantern server that carries WARP (the exit is WARP)',
  'lanternScopeUdp':
      'UDP: Lantern and Lantern over WARP; WARP over Lantern is TCP only (DNS works through fake-IP)',
  'lanternScopeCommon':
      'Compatible handshake and connect budget: all three modes. Aether base: the two combined modes only',
  'lanternScopeShieldUdp':
      'With Family Shield on, tunnels that reach Lantern are TCP only, and in Lantern over WARP Lantern’s UDP protocols cannot cross WARP',
  'lanternHybridPlatformNote':
      'The Lantern combined modes are available on Android only in this version',
};

const Map<String, String> _lhRu = {
  // M4.4 — Fox is experimental: the label always says so.
  'protoFox': 'FOX · ЭКСПЕРИМЕНТАЛЬНО',
  'protoLanternOverWarp': 'LANTERN OVER WARP',
  'protoWarpOverLantern': 'WARP OVER LANTERN',
  'hopWarp': 'WARP',
  'hopLantern': 'Lantern',
  'secLanternModes': 'Режимы Lantern',
  'lanternModeStandaloneDesc':
      'Только Lantern: трафик идёт прямо на серверы Lantern. Выход: сервер Lantern',
  'lanternModeChainDesc':
      'Сначала подключается WARP; затем Lantern достигает своих серверов только через WARP. Выход: сервер Lantern',
  'lanternModeReverseDesc':
      'Сначала подключается Lantern; затем туннель WARP устанавливается через Lantern. Выход: WARP (Cloudflare)',
  'lanternModeInUse': 'Используется',
  'lanternModeUse': 'Выбрать',
  'lanternModeBaseIs': 'Основа Aether:',
  'secLanternLeg': 'Основа комбинированных режимов Lantern',
  'lanternLegLabel': 'Протокол Aether под Lantern over WARP и WARP over Lantern',
  'lanternLegDesc':
      'Оба комбинированных режима Lantern строят туннель Aether (WARP) этим протоколом. Не зависит от основ Psiphon и Tor',
  'lanternLegReverseMapped':
      'В WARP over Lantern WARP достигается через TCP Lantern: WireGuard и GOOL Classic (нужен UDP) автоматически переходят на MASQUE',
  'lanternLegReverseH2': 'В WARP over Lantern MASQUE всегда работает по HTTP/2',
  'secLanternScope': 'Где действует каждая настройка',
  'lanternScopeLocation':
      'Локация: страна выхода в Lantern и Lantern over WARP; в WARP over Lantern выбирает сервер Lantern, несущий WARP (выход — WARP)',
  'lanternScopeUdp':
      'UDP: Lantern и Lantern over WARP; WARP over Lantern — только TCP (DNS работает через fake-IP)',
  'lanternScopeCommon':
      'Совместимое рукопожатие и время подключения: все три режима. Основа Aether: только два комбинированных',
  'lanternScopeShieldUdp':
      'При включённом Family Shield туннели к Lantern работают только по TCP, а в Lantern over WARP UDP-протоколы Lantern не проходят через WARP',
  'lanternHybridPlatformNote':
      'Комбинированные режимы Lantern в этой версии доступны только на Android',
};

const Map<String, String> _lhZh = {
  // M4.4 — Fox is experimental: the label always says so.
  'protoFox': 'FOX · 实验性',
  'protoLanternOverWarp': 'LANTERN OVER WARP',
  'protoWarpOverLantern': 'WARP OVER LANTERN',
  'hopWarp': 'WARP',
  'hopLantern': 'Lantern',
  'secLanternModes': 'Lantern 模式',
  'lanternModeStandaloneDesc': '仅 Lantern：流量直接前往 Lantern 服务器。出口：Lantern 服务器',
  'lanternModeChainDesc': '先连接 WARP；随后 Lantern 只经由 WARP 访问其服务器。出口：Lantern 服务器',
  'lanternModeReverseDesc': '先连接 Lantern；随后经由 Lantern 建立 WARP 隧道。出口：WARP（Cloudflare）',
  'lanternModeInUse': '使用中',
  'lanternModeUse': '选择',
  'lanternModeBaseIs': 'Aether 底层：',
  'secLanternLeg': 'Lantern 组合模式的底层',
  'lanternLegLabel': 'Lantern over WARP 与 WARP over Lantern 下的 Aether 协议',
  'lanternLegDesc': '两种 Lantern 组合模式都用此协议建立 Aether（WARP）隧道。与 Psiphon 和 Tor 的底层设置相互独立',
  'lanternLegReverseMapped':
      '在 WARP over Lantern 中，WARP 经由 Lantern 的 TCP 到达：WireGuard 与 GOOL Classic（需要 UDP）会自动映射为 MASQUE',
  'lanternLegReverseH2': '在 WARP over Lantern 中，MASQUE 始终通过 HTTP/2 运行',
  'secLanternScope': '各设置的作用范围',
  'lanternScopeLocation':
      '位置：在 Lantern 与 Lantern over WARP 中为出口国家；在 WARP over Lantern 中选择承载 WARP 的 Lantern 服务器（出口为 WARP）',
  'lanternScopeUdp': 'UDP：Lantern 与 Lantern over WARP；WARP over Lantern 仅 TCP（DNS 通过 fake-IP 工作）',
  'lanternScopeCommon': '兼容握手与连接时限：三种模式均适用。Aether 底层：仅两种组合模式',
  'lanternScopeShieldUdp':
      '开启家庭防护时，通往 Lantern 的隧道仅限 TCP；在 Lantern over WARP 中，Lantern 的 UDP 协议无法穿过 WARP',
  'lanternHybridPlatformNote': '此版本中 Lantern 组合模式仅在 Android 上可用',
};

const Map<String, String> _lhTk = {
  // M4.4 — Fox is experimental: the label always says so.
  'protoFox': 'FOX · SYNAG',
  'protoLanternOverWarp': 'LANTERN OVER WARP',
  'protoWarpOverLantern': 'WARP OVER LANTERN',
  'hopWarp': 'WARP',
  'hopLantern': 'Lantern',
  'secLanternModes': 'Lantern režimleri',
  'lanternModeStandaloneDesc':
      'Diňe Lantern: trafik göni Lantern serwerlerine gidýär. Çykyş: Lantern serweri',
  'lanternModeChainDesc':
      'Ilki WARP birikýär; soňra Lantern öz serwerlerine diňe WARP arkaly ýetýär. Çykyş: Lantern serweri',
  'lanternModeReverseDesc':
      'Ilki Lantern birikýär; soňra WARP tuneli Lantern arkaly gurulýar. Çykyş: WARP (Cloudflare)',
  'lanternModeInUse': 'Ulanylýar',
  'lanternModeUse': 'Saýla',
  'lanternModeBaseIs': 'Aether esasy:',
  'secLanternLeg': 'Lantern birleşdirilen režimleriniň esasy',
  'lanternLegLabel': 'Lantern over WARP we WARP over Lantern astyndaky Aether protokoly',
  'lanternLegDesc':
      'Iki Lantern birleşdirilen režimi hem Aether (WARP) tunelini şu protokol bilen gurýar. Psiphon we Tor esaslaryndan garaşsyz',
  'lanternLegReverseMapped':
      'WARP over Lantern-de WARP-a Lantern-iň TCP-si arkaly ýetilýär: WireGuard we GOOL Classic (UDP gerek) awtomatik MASQUE-a geçýär',
  'lanternLegReverseH2': 'WARP over Lantern-de MASQUE hemişe HTTP/2 arkaly işleýär',
  'secLanternScope': 'Haýsy sazlama nirede täsir edýär',
  'lanternScopeLocation':
      'Ýerleşiş: Lantern we Lantern over WARP-da çykyş ýurdy; WARP over Lantern-de WARP-y göterýän Lantern serwerini saýlaýar (çykyş WARP)',
  'lanternScopeUdp':
      'UDP: Lantern we Lantern over WARP; WARP over Lantern diňe TCP (DNS fake-IP arkaly işleýär)',
  'lanternScopeCommon':
      'Gabat gelýän el çarpyşma we birikme wagty: üç režim. Aether esasy: diňe iki birleşdirilen režim',
  'lanternScopeShieldUdp':
      'Maşgala goragy açyk bolanda Lantern-e ýetýän tuneller diňe TCP, Lantern over WARP-da bolsa Lantern-iň UDP protokollary WARP-dan geçmeýär',
  'lanternHybridPlatformNote':
      'Lantern birleşdirilen režimleri bu wersiýada diňe Android-da elýeterli',
};
