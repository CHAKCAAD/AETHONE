// Aether v2.5.0 — the strings of the core's new settings (HTTP/3 handshake
// hand-off, gool's NAT64 exit, the multi-name MASQUE SNI list) and the TLS
// fragment scope note, all five languages (fa is the design language).
// test/app_meta_test.dart reads every getter in every locale, so a missing
// key fails CI.
part of 'app_strings.dart';

extension Aether250Strings on AppStrings {
  // ---- MASQUE H3: handshake via (--handshake-via) ----
  String get secHandshakeVia => _v['secHandshakeVia']!;
  String get hvOff => _v['hvOff']!;
  String get hvCountry => _v['hvCountry']!;
  String get hvProxy => _v['hvProxy']!;
  String get hvOffDesc => _v['hvOffDesc']!;
  String get hvCountryDesc => _v['hvCountryDesc']!;
  String get hvProxyDesc => _v['hvProxyDesc']!;
  String get hvProxyLabel => _v['hvProxyLabel']!;
  String get hvProxyHint => _v['hvProxyHint']!;
  String get hvProxyInvalid => _v['hvProxyInvalid']!;
  String get hvUpstreamConflict => _v['hvUpstreamConflict']!;
  String get hvIpv6Conflict => _v['hvIpv6Conflict']!;
  String get hvLocationLabel => _v['hvLocationLabel']!;

  // ---- GOOL: NAT64 exit country (--nat64) ----
  String get secNat64 => _v['secNat64']!;
  String get nat64Auto => _v['nat64Auto']!;
  String get nat64Desc => _v['nat64Desc']!;

  // ---- MASQUE: several SNIs (--masque-sni a,b,c) ----
  String get sniMultiDesc => _v['sniMultiDesc']!;
  String get sniPickHealthy => _v['sniPickHealthy']!;
  String sniMore(int n) => _v['sniMore']!.replaceAll('{n}', '$n');
  String get sniLastOne => _v['sniLastOne']!;
  String sniLimit(int n) => _v['sniLimit']!.replaceAll('{n}', '$n');

  // ---- TLS fragment scope (audit, Aether 2.5.0 fragment.rs) ----
  String get fragH3Note => _v['fragH3Note']!;

  // ---- VPN consent denied (failure caption) ----
  String get vpnPermissionDeniedHint => _v['vpnPermissionDeniedHint']!;

  // ---- Phase 1.2 × IAPE finalization (decision 2): VPN ownership lost ----
  // Android took the VPN away from AETHONE (another VPN app, Settings ›
  // Disconnect, consent withdrawn) and the automatic operation stopped.
  // Deliberately NOT the generic failure text, and never naming another
  // app as the cause (AETHONE cannot know who took it). SHORT = the
  // one-line failure caption; LONG = the failure details sheet.
  String get vpnConsentLostHint => _v['vpnConsentLostHint']!;
  String get vpnConsentLostDetail => _v['vpnConsentLostDetail']!;

  /// The localized one-line caption for a failure [kind] that has its own
  /// words; null = the generic «error code: …» caption.
  String? failureHint(EngineFailureKind kind) => switch (kind) {
        EngineFailureKind.vpnConsentLost => vpnConsentLostHint,
        EngineFailureKind.vpnPermissionDenied => vpnPermissionDeniedHint,
        EngineFailureKind.other => null,
      };

  /// The localized explanation on the failure details sheet; null = only
  /// the engine's own code and message.
  String? failureDetail(EngineFailureKind kind) => switch (kind) {
        EngineFailureKind.vpnConsentLost => vpnConsentLostDetail,
        _ => null,
      };
}

const Map<String, String> _a250Fa = {
  'secHandshakeVia': 'دست‌دهی از طریق',
  'hvOff': 'خاموش',
  'hvCountry': 'کشور',
  'hvProxy': 'پروکسی دلخواه',
  'hvOffDesc': 'دست‌دهی HTTP/3 مستقیم از همین خط انجام می‌شود (پیش‌فرض)',
  'hvCountryDesc': 'دست‌دهی اول از طریق سایفون در کشور انتخابی انجام می‌شود، سپس اتصال با مهاجرت QUIC به مسیر مستقیم منتقل می‌شود. لوکیشن خروجی همان کشور می‌ماند و ترافیک با سرعت کامل مستقیم می‌رود.',
  'hvProxyDesc': 'دست‌دهی از طریق پروکسی خودتان (socks5:// یا http://) انجام می‌شود و سپس ترافیک به مسیر مستقیم منتقل می‌شود. خروجی همان جایی است که پروکسی شما هست.',
  'hvProxyLabel': 'آدرس پروکسی',
  'hvProxyHint': 'socks5://127.0.0.1:1080',
  'hvProxyInvalid': 'آدرس معتبر نیست — مثلاً socks5://host:port یا http://host:port',
  'hvUpstreamConflict': 'با پروکسی بالادستی (upstream) کار نمی‌کند؛ تا وقتی آن تنظیم است، این گزینه اعمال نمی‌شود.',
  'hvIpv6Conflict': 'فقط با IPv4 کار می‌کند؛ در حالت فقط IPv6 اعمال نمی‌شود.',
  'hvLocationLabel': 'لوکیشن خروجی (کشور دست‌دهی)',
  'secNat64': 'لوکیشن خروجی گول (NAT64)',
  'nat64Auto': 'خودکار',
  'nat64Desc': 'گول هاپ وایرگارد خود را از داخل وارپ از طریق یک NAT64 عمومی می‌زند، پس خروجی در کشور همان NAT64 است. خودکار: هسته خودش انتخاب می‌کند.',
  'sniMultiDesc': 'می‌توانید چند نام انتخاب کنید. اولی ابتدا فرستاده می‌شود و اسکن بقیه را هم روی برخی گیت‌وی‌ها امتحان می‌کند و نامی که جواب داد را نگه می‌دارد. با زدن هر نام، آن را اضافه یا حذف کنید.',
  'sniPickHealthy': 'انتخاب همهٔ نام‌های سالم',
  'sniMore': '+{n}',
  'sniLastOne': 'حداقل یک نام باید انتخاب بماند',
  'sniLimit': 'حداکثر {n} نام قابل انتخاب است',
  'fragH3Note': 'فرگمنت فقط روی انتقال HTTP/2 و درخواست‌های API وارپ اعمال می‌شود؛ دست‌دهی HTTP/3 (QUIC) و وایرگارد فرگمنت نمی‌شوند.',
  'vpnPermissionDeniedHint': 'مجوز VPN داده نشد؛ برای تلاش دوباره اتصال را بزنید',
  'vpnConsentLostHint': 'مجوز یا مالکیت VPN تغییر کرد؛ دوباره اتصال را بزنید',
  'vpnConsentLostDetail': 'مجوز یا مالکیت اتصال VPN تغییر کرده است. عملیات خودکار متوقف شد. برای اتصال مجدد، دوباره دکمهٔ اتصال را بزنید.',
};

const Map<String, String> _a250En = {
  'secHandshakeVia': 'Handshake via',
  'hvOff': 'Off',
  'hvCountry': 'Country',
  'hvProxy': 'Custom proxy',
  'hvOffDesc': 'The HTTP/3 handshake is made directly from this line (default)',
  'hvCountryDesc': 'The handshake is made first through Psiphon in the chosen country, then QUIC connection migration moves the connection to your direct path. The exit stays in that country and traffic goes direct at full speed.',
  'hvProxyDesc': 'The handshake is made through your own proxy (socks5:// or http://), then traffic moves to the direct path. The exit is where your proxy is.',
  'hvProxyLabel': 'Proxy address',
  'hvProxyHint': 'socks5://127.0.0.1:1080',
  'hvProxyInvalid': 'Not a valid address — e.g. socks5://host:port or http://host:port',
  'hvUpstreamConflict': 'Does not combine with the upstream proxy; while that is set, this option is not applied.',
  'hvIpv6Conflict': 'IPv4 only; not applied in IPv6-only mode.',
  'hvLocationLabel': 'Exit location (handshake country)',
  'secNat64': 'GOOL exit location (NAT64)',
  'nat64Auto': 'Auto',
  'nat64Desc': 'GOOL dials its WireGuard hop from inside WARP through a public NAT64, so the exit is in that NAT64\'s country. Auto lets the core choose.',
  'sniMultiDesc': 'You can pick several names. The first is sent first; the scan also tries the others on some gateways and keeps the one that answers. Tap a name to add or remove it.',
  'sniPickHealthy': 'Pick all healthy names',
  'sniMore': '+{n}',
  'sniLastOne': 'At least one name must stay selected',
  'sniLimit': 'Up to {n} names can be selected',
  'fragH3Note': 'Fragmentation applies to the HTTP/2 transport and the WARP API calls only; HTTP/3 (QUIC) and WireGuard handshakes are not fragmented.',
  'vpnPermissionDeniedHint': 'VPN permission not granted — tap connect to retry',
  'vpnConsentLostHint': 'VPN permission or ownership changed — tap connect again',
  'vpnConsentLostDetail': 'VPN permission or ownership of the connection has changed. Automatic operation was stopped. To reconnect, tap the connect button again.',
};

const Map<String, String> _a250Ru = {
  'secHandshakeVia': 'Рукопожатие через',
  'hvOff': 'Выкл.',
  'hvCountry': 'Страна',
  'hvProxy': 'Свой прокси',
  'hvOffDesc': 'Рукопожатие HTTP/3 выполняется напрямую с этой линии (по умолчанию)',
  'hvCountryDesc': 'Сначала рукопожатие проходит через Psiphon в выбранной стране, затем миграция соединения QUIC переводит его на ваш прямой путь. Выход остаётся в этой стране, а трафик идёт напрямую на полной скорости.',
  'hvProxyDesc': 'Рукопожатие проходит через ваш прокси (socks5:// или http://), затем трафик переходит на прямой путь. Выход — там, где ваш прокси.',
  'hvProxyLabel': 'Адрес прокси',
  'hvProxyHint': 'socks5://127.0.0.1:1080',
  'hvProxyInvalid': 'Неверный адрес — например socks5://host:port или http://host:port',
  'hvUpstreamConflict': 'Не сочетается с вышестоящим прокси (upstream); пока он задан, опция не применяется.',
  'hvIpv6Conflict': 'Только IPv4; в режиме «только IPv6» не применяется.',
  'hvLocationLabel': 'Локация выхода (страна рукопожатия)',
  'secNat64': 'Локация выхода GOOL (NAT64)',
  'nat64Auto': 'Авто',
  'nat64Desc': 'GOOL подключает свой WireGuard-хоп изнутри WARP через публичный NAT64, поэтому выход — в стране этого NAT64. «Авто» — выбор ядра.',
  'sniMultiDesc': 'Можно выбрать несколько имён. Первое отправляется первым; сканирование пробует остальные на части шлюзов и оставляет то, что ответило. Нажмите имя, чтобы добавить или убрать его.',
  'sniPickHealthy': 'Выбрать все рабочие имена',
  'sniMore': '+{n}',
  'sniLastOne': 'Должно остаться хотя бы одно имя',
  'sniLimit': 'Можно выбрать не более {n} имён',
  'fragH3Note': 'Фрагментация применяется только к транспорту HTTP/2 и запросам к API WARP; рукопожатия HTTP/3 (QUIC) и WireGuard не фрагментируются.',
  'vpnPermissionDeniedHint': 'Разрешение VPN не дано — нажмите «подключить» снова',
  'vpnConsentLostHint': 'Права на VPN изменились — нажмите «подключить» снова',
  'vpnConsentLostDetail': 'Разрешение или права владения VPN-подключением изменились. Автоматическая работа остановлена. Чтобы подключиться снова, ещё раз нажмите кнопку подключения.',
};

const Map<String, String> _a250Zh = {
  'secHandshakeVia': '握手经由',
  'hvOff': '关闭',
  'hvCountry': '国家',
  'hvProxy': '自定义代理',
  'hvOffDesc': 'HTTP/3 握手直接从本线路发起（默认）',
  'hvCountryDesc': '先通过所选国家的 Psiphon 完成握手，再由 QUIC 连接迁移切换到你的直连路径。出口保持在该国家，流量以全速直连。',
  'hvProxyDesc': '通过你自己的代理（socks5:// 或 http://）完成握手，然后流量切换到直连路径。出口在你的代理所在地。',
  'hvProxyLabel': '代理地址',
  'hvProxyHint': 'socks5://127.0.0.1:1080',
  'hvProxyInvalid': '地址无效 — 例如 socks5://host:port 或 http://host:port',
  'hvUpstreamConflict': '不能与上游代理（upstream）同时使用；设置了上游代理时此选项不生效。',
  'hvIpv6Conflict': '仅支持 IPv4；仅 IPv6 模式下不生效。',
  'hvLocationLabel': '出口位置（握手国家）',
  'secNat64': 'GOOL 出口位置（NAT64）',
  'nat64Auto': '自动',
  'nat64Desc': 'GOOL 在 WARP 内部经由公共 NAT64 连接其 WireGuard 跳点，因此出口位于该 NAT64 所在国家。自动：由内核选择。',
  'sniMultiDesc': '可以选择多个名称。第一个最先发送；扫描还会在部分网关上尝试其他名称，并保留有响应的那个。点按名称即可添加或移除。',
  'sniPickHealthy': '选择所有可用名称',
  'sniMore': '+{n}',
  'sniLastOne': '至少需要保留一个名称',
  'sniLimit': '最多可选择 {n} 个名称',
  'fragH3Note': '分片仅作用于 HTTP/2 传输和 WARP API 请求；HTTP/3（QUIC）与 WireGuard 握手不会分片。',
  'vpnPermissionDeniedHint': '未授予 VPN 权限 — 点击连接重试',
  'vpnConsentLostHint': 'VPN 权限或所有权已更改 — 请再次点击连接',
  'vpnConsentLostDetail': 'VPN 连接的权限或所有权已更改。自动操作已停止。如需重新连接，请再次点击连接按钮。',
};

const Map<String, String> _a250Tk = {
  'secHandshakeVia': 'Elleşme şunuň üsti bilen',
  'hvOff': 'Öçük',
  'hvCountry': 'Ýurt',
  'hvProxy': 'Öz proksiňiz',
  'hvOffDesc': 'HTTP/3 elleşmesi göni şu liniýadan edilýär (deslapky)',
  'hvCountryDesc': 'Elleşme ilki saýlanan ýurtdaky Psiphon arkaly edilýär, soňra QUIC birikme göçürilmesi ony siziň göni ýoluňyza geçirýär. Çykyş şol ýurtda galýar, trafik doly tizlikde göni gidýär.',
  'hvProxyDesc': 'Elleşme öz proksiňiz (socks5:// ýa-da http://) arkaly edilýär, soňra trafik göni ýola geçýär. Çykyş proksiňiziň ýerleşýän ýeri.',
  'hvProxyLabel': 'Proksi salgysy',
  'hvProxyHint': 'socks5://127.0.0.1:1080',
  'hvProxyInvalid': 'Salgy dogry däl — meselem socks5://host:port ýa-da http://host:port',
  'hvUpstreamConflict': 'Ýokary proksi (upstream) bilen bilelikde işlemeýär; ol goýlan wagty bu sazlama ulanylmaýar.',
  'hvIpv6Conflict': 'Diňe IPv4; diňe IPv6 tertibinde ulanylmaýar.',
  'hvLocationLabel': 'Çykyş ýeri (elleşme ýurdy)',
  'secNat64': 'GOOL çykyş ýeri (NAT64)',
  'nat64Auto': 'Awtomatik',
  'nat64Desc': 'GOOL WireGuard basgançagyny WARP-yň içinden umumy NAT64 arkaly birikdirýär, şonuň üçin çykyş şol NAT64-iň ýurdunda bolýar. Awtomatik: ýadro özi saýlaýar.',
  'sniMultiDesc': 'Birnäçe at saýlap bilersiňiz. Birinjisi ilki iberilýär; skan galanlaryny hem käbir şlýuzlarda synap görýär we jogap beren adyny saklaýar. Goşmak ýa-da aýyrmak üçin ada basyň.',
  'sniPickHealthy': 'Ähli sagdyn atlary saýla',
  'sniMore': '+{n}',
  'sniLastOne': 'Iň bolmanda bir at saýlanan galmaly',
  'sniLimit': 'Iň köp {n} at saýlap bolýar',
  'fragH3Note': 'Bölekleme diňe HTTP/2 transportyna we WARP API soraglaryna degişli; HTTP/3 (QUIC) we WireGuard elleşmeleri böleklenmeýär.',
  'vpnPermissionDeniedHint': 'VPN rugsady berilmedi — gaýtadan birikmek üçin basyň',
  'vpnConsentLostHint': 'VPN rugsady ýa-da eýeçiligi üýtgedi — ýene birikmäge basyň',
  'vpnConsentLostDetail': 'VPN birikmesiniň rugsady ýa-da eýeçiligi üýtgedi. Awtomatik işleýiş saklandy. Gaýtadan birikmek üçin birikmek düwmesine ýene basyň.',
};
