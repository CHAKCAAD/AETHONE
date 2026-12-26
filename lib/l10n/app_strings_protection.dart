// Security Phase 1 — the protection status card, the system VPN settings
// entry and the Public Wi-Fi exclusion: all five locales (tk uses English,
// the documented tk→en fallback of the newer tables). Numbers in fa are
// wrapped in LRI…PDI (U+2066/U+2069) so they never render reversed in RTL.
part of 'app_strings.dart';

extension ProtectionStrings on AppStrings {
  String get protStatusTitle => _v['protStatusTitle']!;
  String get protStateProtected => _v['protStateProtected']!;
  String get protStateBlocking => _v['protStateBlocking']!;
  String get protStateOff => _v['protStateOff']!;
  String get protLevelLockdown => _v['protLevelLockdown']!;
  String get protLevelApp => _v['protLevelApp']!;
  String get protLevelNone => _v['protLevelNone']!;
  String get protAlwaysOn => _v['protAlwaysOn']!;
  String get protLockdown => _v['protLockdown']!;
  String get protUnknown => _v['protUnknown']!;
  String get protIpv6 => _v['protIpv6']!;
  String get protIpv6Blocked => _v['protIpv6Blocked']!;
  String get protIpv6Captured => _v['protIpv6Captured']!;
  String get protOpenVpnSettings => _v['protOpenVpnSettings']!;
  String get protOpenVpnSettingsDesc => _v['protOpenVpnSettingsDesc']!;
  String get protPublicWifi => _v['protPublicWifi']!;
  String get protPublicWifiDesc => _v['protPublicWifiDesc']!;
  String get protCaptiveNow => _v['protCaptiveNow']!;
  String protExclusionsSkipped(int n) =>
      _v['protExclusionsSkipped']!.replaceAll('{n}', '$n');
  String get protDesktopNote => _v['protDesktopNote']!;
  // Security Phase 1.1 — the runtime state model.
  String get protStateWaiting => _v['protStateWaiting']!;
  String get protStateStarting => _v['protStateStarting']!;
  String get protStateError => _v['protStateError']!;
  String get protStateConfigured => _v['protStateConfigured']!;
  String get protHoldKsOff => _v['protHoldKsOff']!;
  String get protKillSwitchLine => _v['protKillSwitchLine']!;
  String get protTunLine => _v['protTunLine']!;
  String get protTunSession => _v['protTunSession']!;
  String get protTunHold => _v['protTunHold']!;
  String get protTunNone => _v['protTunNone']!;
  // Security Phase 1.2 — unproven hold / revoked VPN.
  String get protStateUnknown => _v['protStateUnknown']!;
  String get protStateRevoked => _v['protStateRevoked']!;
  String get protUnknownShort => _v['protUnknownShort']!;
}

const Map<String, String> _protEn = {
  'protStatusTitle': 'Protection status',
  'protStateProtected': 'Tunnel up — traffic protected',
  'protStateBlocking': 'Kill switch active — tunneled traffic is blocked',
  'protStateOff': 'Tunnel not running',
  'protLevelLockdown': 'Enforced by Android (Always-on + Block connections without VPN), even if AETHONE is closed.',
  'protLevelApp': 'Enforced by AETHONE while it runs. If the app is closed or killed, traffic is not blocked.',
  'protLevelNone': 'Not enforced: traffic goes direct whenever the tunnel is down.',
  'protAlwaysOn': 'Always-on VPN',
  'protLockdown': 'Block connections without VPN',
  'protUnknown': 'Unknown (readable while the tunnel runs, Android 10+)',
  'protIpv6': 'IPv6',
  'protIpv6Blocked': 'Blocked for tunneled apps (no leak)',
  'protIpv6Captured': 'Carried through the tunnel',
  'protOpenVpnSettings': 'Open Android VPN settings',
  'protOpenVpnSettingsDesc': 'Turn on Always-on VPN and Block connections without VPN there for protection even when AETHONE is not running.',
  'protPublicWifi': 'Public Wi-Fi sign-in',
  'protPublicWifiDesc': "Lets only Android's captive-portal sign-in app reach hotel / airport Wi-Fi login pages outside the tunnel. Applies on the next connect.",
  'protCaptiveNow': 'This Wi-Fi needs sign-in (captive portal).',
  'protExclusionsSkipped': '{n} excluded app(s) not applied: they share a system ID with other apps, so they stay in the tunnel.',
  'protDesktopNote': 'Not enforced on this platform yet.',
  'protStateWaiting': "Kill switch active — traffic blocked while waiting for a usable network",
  'protStateStarting': "Tunnel starting…",
  'protStateError': "Protection error — no blocking interface is open. Reconnect or disconnect.",
  'protStateConfigured': "Tunnel not running — traffic is NOT protected right now. The kill switch applies once you connect.",
  'protHoldKsOff': "The kill switch is off, but this hold stays until you connect or tap Disconnect (it is never released silently).",
  'protKillSwitchLine': "Kill switch (AETHONE)",
  'protTunLine': "VPN interface",
  'protTunSession': "Tunnel active",
  'protTunHold': "Blocking interface (nothing passes)",
  'protTunNone': "None",
  'protStateUnknown': "Protection state unknown — the blocking interface could not be re-created, so AETHONE cannot confirm traffic is blocked. Reconnect or disconnect.",
  'protStateRevoked': "VPN permission revoked or another VPN is active — AETHONE is not protecting or blocking traffic.",
  'protUnknownShort': "Unknown",
};

const Map<String, String> _protFa = {
  'protStatusTitle': 'وضعیت حفاظت',
  'protStateProtected': 'تونل برقرار است — ترافیک محافظت می‌شود',
  'protStateBlocking': 'Kill Switch فعال است — ترافیک برنامه‌های داخل تونل مسدود است',
  'protStateOff': 'تونل در حال اجرا نیست',
  'protLevelLockdown': 'توسط اندروید اعمال می‌شود (VPN همیشه روشن + مسدود کردن اتصال بدون VPN)، حتی اگر AETHONE بسته باشد.',
  'protLevelApp': 'تا وقتی AETHONE اجرا است اعمال می‌شود. اگر برنامه بسته یا متوقف شود، ترافیک مسدود نمی‌شود.',
  'protLevelNone': 'اعمال نمی‌شود: هر وقت تونل قطع باشد، ترافیک مستقیم می‌رود.',
  'protAlwaysOn': 'VPN همیشه روشن',
  'protLockdown': 'مسدود کردن اتصال‌های بدون VPN',
  'protUnknown': 'نامشخص (هنگام اجرای تونل، اندروید ۱۰ به بالا قابل خواندن است)',
  'protIpv6': 'IPv6',
  'protIpv6Blocked': 'برای برنامه‌های داخل تونل مسدود است (بدون نشت)',
  'protIpv6Captured': 'از داخل تونل عبور می‌کند',
  'protOpenVpnSettings': 'باز کردن تنظیمات VPN اندروید',
  'protOpenVpnSettingsDesc': 'برای حفاظت حتی وقتی AETHONE اجرا نیست، آنجا «VPN همیشه روشن» و «مسدود کردن اتصال‌های بدون VPN» را روشن کنید.',
  'protPublicWifi': 'ورود به وای‌فای عمومی',
  'protPublicWifiDesc': 'فقط به برنامه ورود (Captive Portal) اندروید اجازه می‌دهد صفحه ورود وای‌فای هتل / فرودگاه را بیرون از تونل باز کند. از اتصال بعدی اعمال می‌شود.',
  'protCaptiveNow': 'این وای‌فای نیاز به ورود دارد (Captive Portal).',
  'protExclusionsSkipped': '\u2066{n}\u2069 برنامه مستثنا اعمال نشد: شناسه سیستمی مشترک با برنامه‌های دیگر دارند، پس داخل تونل می‌مانند.',
  'protDesktopNote': 'روی این پلتفرم هنوز اعمال نمی‌شود.',
  'protStateWaiting': "Kill Switch فعال است — ترافیک تا پیدا شدن شبکهٔ قابل استفاده مسدود است",
  'protStateStarting': "در حال راه‌اندازی تونل…",
  'protStateError': "خطای حفاظت — هیچ رابط مسدودکننده‌ای باز نیست. دوباره وصل شوید یا قطع کنید.",
  'protStateConfigured': "تونل اجرا نیست — ترافیک الان محافظت نمی‌شود. Kill Switch پس از اتصال اعمال می‌شود.",
  'protHoldKsOff': "Kill Switch خاموش است، اما این مسدودسازی تا اتصال دوباره یا زدن «قطع اتصال» باقی می‌ماند (هرگز بی‌صدا برداشته نمی‌شود).",
  'protKillSwitchLine': "Kill Switch (AETHONE)",
  'protTunLine': "رابط VPN",
  'protTunSession': "تونل فعال",
  'protTunHold': "رابط مسدودکننده (هیچ ترافیکی عبور نمی‌کند)",
  'protTunNone': "هیچ",
  'protStateUnknown': "وضعیت حفاظت نامعلوم — رابط مسدودکننده دوباره ساخته نشد و AETHONE نمی‌تواند مسدود بودن ترافیک را تأیید کند. دوباره وصل شوید یا قطع کنید.",
  'protStateRevoked': "مجوز VPN لغو شد یا VPN دیگری فعال است — AETHONE ترافیک را محافظت یا مسدود نمی‌کند.",
  'protUnknownShort': "نامعلوم",
};

const Map<String, String> _protRu = {
  'protStatusTitle': 'Состояние защиты',
  'protStateProtected': 'Туннель работает — трафик защищён',
  'protStateBlocking': 'Kill Switch активен — трафик туннелируемых приложений заблокирован',
  'protStateOff': 'Туннель не запущен',
  'protLevelLockdown': 'Обеспечивается Android (постоянная VPN + блокировка соединений без VPN), даже если AETHONE закрыт.',
  'protLevelApp': 'Обеспечивается AETHONE, пока приложение работает. Если его закрыть или завершить, трафик не блокируется.',
  'protLevelNone': 'Не обеспечивается: когда туннель не работает, трафик идёт напрямую.',
  'protAlwaysOn': 'Постоянная VPN',
  'protLockdown': 'Блокировать соединения без VPN',
  'protUnknown': 'Неизвестно (доступно при работающем туннеле, Android 10+)',
  'protIpv6': 'IPv6',
  'protIpv6Blocked': 'Заблокирован для туннелируемых приложений (без утечки)',
  'protIpv6Captured': 'Идёт через туннель',
  'protOpenVpnSettings': 'Открыть настройки VPN Android',
  'protOpenVpnSettingsDesc': 'Включите там «Постоянная VPN» и «Блокировать соединения без VPN», чтобы защита работала даже без AETHONE.',
  'protPublicWifi': 'Вход в публичный Wi-Fi',
  'protPublicWifiDesc': 'Разрешает только системному приложению входа (captive portal) открывать страницу входа Wi-Fi отеля / аэропорта вне туннеля. Применяется при следующем подключении.',
  'protCaptiveNow': 'Этот Wi-Fi требует входа (captive portal).',
  'protExclusionsSkipped': 'Исключения не применены ({n}): у приложений общий системный ID с другими, они остаются в туннеле.',
  'protDesktopNote': 'На этой платформе пока не обеспечивается.',
  'protStateWaiting': "Kill Switch активен — трафик заблокирован до появления рабочей сети",
  'protStateStarting': "Туннель запускается…",
  'protStateError': "Ошибка защиты — блокирующий интерфейс не открыт. Переподключитесь или отключитесь.",
  'protStateConfigured': "Туннель не запущен — трафик сейчас НЕ защищён. Kill Switch начнёт действовать после подключения.",
  'protHoldKsOff': "Kill Switch выключен, но эта блокировка сохранится, пока вы не подключитесь или не нажмёте «Отключить» (она никогда не снимается молча).",
  'protKillSwitchLine': "Kill Switch (AETHONE)",
  'protTunLine': "VPN-интерфейс",
  'protTunSession': "Туннель активен",
  'protTunHold': "Блокирующий интерфейс (ничего не проходит)",
  'protTunNone': "Нет",
  'protStateUnknown': "Состояние защиты неизвестно — блокирующий интерфейс не удалось пересоздать, AETHONE не может подтвердить блокировку трафика. Переподключитесь или отключитесь.",
  'protStateRevoked': "Разрешение VPN отозвано или активен другой VPN — AETHONE не защищает и не блокирует трафик.",
  'protUnknownShort': "Неизвестно",
};

const Map<String, String> _protZh = {
  'protStatusTitle': '保护状态',
  'protStateProtected': '隧道已连接 — 流量受保护',
  'protStateBlocking': 'Kill Switch 已生效 — 隧道内应用的流量被阻止',
  'protStateOff': '隧道未运行',
  'protLevelLockdown': '由 Android 强制（始终开启的 VPN + 屏蔽未使用 VPN 的连接），即使 AETHONE 已关闭。',
  'protLevelApp': '在 AETHONE 运行期间生效。应用被关闭或终止后，流量不会被阻止。',
  'protLevelNone': '未生效：隧道断开时流量直接发出。',
  'protAlwaysOn': '始终开启的 VPN',
  'protLockdown': '屏蔽未使用 VPN 的连接',
  'protUnknown': '未知（隧道运行时可读取，Android 10+）',
  'protIpv6': 'IPv6',
  'protIpv6Blocked': '对隧道内应用屏蔽（无泄漏）',
  'protIpv6Captured': '经由隧道传输',
  'protOpenVpnSettings': '打开 Android VPN 设置',
  'protOpenVpnSettingsDesc': '在那里开启“始终开启的 VPN”和“屏蔽未使用 VPN 的连接”，即使 AETHONE 未运行也能保护。',
  'protPublicWifi': '公共 Wi-Fi 登录',
  'protPublicWifiDesc': '仅允许 Android 的认证门户登录应用在隧道外打开酒店 / 机场 Wi-Fi 登录页。下次连接时生效。',
  'protCaptiveNow': '此 Wi-Fi 需要登录（认证门户）。',
  'protExclusionsSkipped': '{n} 个排除未生效：这些应用与其他应用共享系统 ID，因此仍在隧道内。',
  'protDesktopNote': '此平台尚未强制执行。',
  'protStateWaiting': "Kill Switch 已生效 — 在等待可用网络期间流量被阻止",
  'protStateStarting': "隧道正在启动…",
  'protStateError': "保护错误 — 没有打开的阻断接口。请重新连接或断开。",
  'protStateConfigured': "隧道未运行 — 当前流量未受保护。Kill Switch 将在连接后生效。",
  'protHoldKsOff': "Kill Switch 已关闭，但此阻断会保持到您重新连接或点按“断开”为止（绝不会静默解除）。",
  'protKillSwitchLine': "Kill Switch (AETHONE)",
  'protTunLine': "VPN 接口",
  'protTunSession': "隧道已激活",
  'protTunHold': "阻断接口（没有流量通过）",
  'protTunNone': "无",
  'protStateUnknown': "保护状态未知 — 无法重新创建阻断接口,AETHONE 无法确认流量已被阻断。请重新连接或断开。",
  'protStateRevoked': "VPN 权限已被撤销或其他 VPN 正在运行 — AETHONE 未保护也未阻断流量。",
  'protUnknownShort': "未知",
};

const Map<String, String> _protTk = {
  'protStatusTitle': 'Gorag ýagdaýy',
  'protStateProtected': 'Tunel işleýär — traffik goralýar',
  'protStateBlocking': 'Kill switch işjeň — tunel arkaly traffik petiklenýär',
  'protStateOff': 'Tunel işlemeýär',
  'protLevelLockdown': 'Android tarapyndan berjaý edilýär (Hemişe açyk VPN + VPN-siz birikmeleri petikle), AETHONE ýapyk bolsa-da.',
  'protLevelApp': 'AETHONE işleýän wagty berjaý edilýär. Programma ýapylsa ýa-da togtadylsa, traffik petiklenmeýär.',
  'protLevelNone': 'Berjaý edilmeýär: tunel öçende traffik göni gidýär.',
  'protAlwaysOn': 'Hemişe açyk VPN',
  'protLockdown': 'VPN-siz birikmeleri petikle',
  'protUnknown': 'Näbelli (tunel işleýärkä okalýar, Android 10+)',
  'protIpv6': 'IPv6',
  'protIpv6Blocked': 'Tunel programmalary üçin petiklenen (syzma ýok)',
  'protIpv6Captured': 'Tunel arkaly geçirilýär',
  'protOpenVpnSettings': 'Androidyň VPN sazlamalaryny aç',
  'protOpenVpnSettingsDesc': 'AETHONE işlemeýän wagty hem gorag üçin şol ýerde «Hemişe açyk VPN» we «VPN-siz birikmeleri petikle» sazlamalaryny açyň.',
  'protPublicWifi': 'Jemgyýetçilik Wi-Fi-a giriş',
  'protPublicWifiDesc': 'Diňe Androidyň giriş portaly programmasyna myhmanhana / howa menzili Wi-Fi giriş sahypalaryna tuneliň daşyndan girmäge rugsat berýär. Indiki birikmede güýje girýär.',
  'protCaptiveNow': 'Bu Wi-Fi giriş talap edýär (giriş portaly).',
  'protExclusionsSkipped': '{n} aýrylan programma ulanylmady: olar beýleki programmalar bilen umumy ulgam ID-sini paýlaşýar, şonuň üçin tunelde galýar.',
  'protDesktopNote': 'Bu platformada entek berjaý edilmeýär.',
  'protStateWaiting': 'Kill switch işjeň — ulanyp bolýan tor garaşylýarka traffik petiklenýär',
  'protStateStarting': 'Tunel başlaýar…',
  'protStateError': 'Gorag ýalňyşlygy — hiç bir petikleýji interfeýs açyk däl. Täzeden birikdiriň ýa-da birikmäni kesiň.',
  'protStateConfigured': 'Tunel işlemeýär — traffik häzir goralmaýar. Kill switch birikeniňizden soň güýje girýär.',
  'protHoldKsOff': 'Kill switch öçük, ýöne bu saklama siz birikýänçäňiz ýa-da «Birikmegi kes» basýançaňyz galýar (ol hiç haçan dymyp aýrylmaýar).',
  'protKillSwitchLine': 'Kill switch (AETHONE)',
  'protTunLine': 'VPN interfeýsi',
  'protTunSession': 'Tunel işjeň',
  'protTunHold': 'Petikleýji interfeýs (hiç zat geçmeýär)',
  'protTunNone': 'Ýok',
  'protStateUnknown': 'Gorag ýagdaýy näbelli — petikleýji interfeýsi täzeden döredip bolmady, şonuň üçin AETHONE traffigiň petiklenendigini tassyklap bilmeýär. Täzeden birikdiriň ýa-da birikmäni kesiň.',
  'protStateRevoked': 'VPN rugsady yzyna alyndy ýa-da başga VPN işjeň — AETHONE traffigi goramaýar we petiklemeýär.',
  'protUnknownShort': 'Näbelli',
};
