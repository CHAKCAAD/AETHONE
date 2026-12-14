<div align="center">

<img src="design/brand/app-icon.png" width="112" alt="AETHONE">

# AETHONE

**ایتن — چند هسته، یک دکمه. کلاینت چندپروتکلی تونل و پروکسی برای اندروید**

*Many cores, one button. A multi-protocol tunnel and proxy client for Android.*

[![Release](https://img.shields.io/github/v/release/CHAKCAAD/AETHONE?label=release)](https://github.com/CHAKCAAD/AETHONE/releases/latest)
[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue)](LICENSE)
[![Telegram](https://img.shields.io/badge/Telegram-@AETHONE-26A5E4?logo=telegram)](https://t.me/AETHONE)

[فارسی](#persian) · [English](#english) · [Русский](#russian) · [简体中文](#chinese) · [Türkmençe](#turkmen)

</div>

---

<a id="persian"></a>
<div dir="rtl">

## فارسی

ایتن چند فناوری و هستهٔ ارتباطی را در یک رابط یکپارچه گرد هم می‌آورد. پروتکل را انتخاب کنید، موقعیت خروج را مشخص کنید و متصل شوید؛ مدیریت اتصال را به ایتن بسپارید.

### تازه‌های نسخهٔ ۱.۰.۵

- **هستهٔ Aether نسخهٔ ۲.۵.۰:** ایتن اکنون با Aether v2.5.0 کار می‌کند؛ مسیریابی Psiphon حالا در خود هسته (upstream) انجام می‌شود.
- **دست‌دهی MASQUE روی HTTP/3:** تنظیم تازهٔ «دست‌دهی از طریق» با سه گزینهٔ خاموش، کشور (از طریق سایفون) و پروکسی دلخواه (socks5:// یا http://). دست‌دهی از همین مسیر انجام می‌شود، سپس اتصال با مهاجرت QUIC به مسیر مستقیم منتقل می‌شود و ترافیک با سرعت کامل مستقیم می‌رود. در حالت کشور، لوکیشن خروجی را مستقیم از چرخ لوکیشن صفحهٔ اصلی انتخاب کنید؛ روی HTTP/2 یا وقتی دست‌دهی خاموش یا پروکسی دلخواه است، چرخ قفل می‌شود. (فقط IPv4؛ همراه با پروکسی بالادستی اعمال نمی‌شود.)
- **کشور خروجی GOOL:** انتخاب خروجی NAT64 — خودکار، هلند، بریتانیا، فنلاند یا آمریکا — از چرخ صفحهٔ اصلی یا در تنظیمات هسته با انتخاب‌گر پرچم‌دار.
- **چند SNI برای MASQUE:** انتخاب تا ۶ نام؛ گزینهٔ «انتخاب همهٔ نام‌های سالم» نام‌های سالم را به ترتیب کمترین تأخیر انتخاب می‌کند.
- **MASQUE اکنون به‌طور پیش‌فرض روی HTTP/3 است** (در صورت نیاز در تنظیمات هسته به HTTP/2 تغییر دهید).

تغییرات دیگر این نسخه:

- توضیح تازه در بخش فرگمنت TLS: فرگمنت فقط روی انتقال HTTP/2 (TCP) و درخواست‌های API وارپ اعمال می‌شود، نه روی HTTP/3 (QUIC) و وایرگارد.
- رفع مشکل: اولین اتصال پس از دادن مجوز VPN اندروید دیگر روی «در انتظار مجوز» نمی‌ماند؛ اگر مجوز داده نشود، پیام روشنی برای تلاش دوباره نمایش داده می‌شود.
- باتری: کارهای پس‌زمینهٔ سپر خانواده فقط وقتی سپر فعال است اجرا می‌شوند، فهرست‌های مسدودسازی فقط با سپر روشن به‌روز می‌شوند و بررسی سلامت تونل در پس‌زمینهٔ اندروید به‌جای هر ۵ ثانیه، هر ۳۰ ثانیه انجام می‌شود.
- تنظیمات به‌طور خودکار به قالب نسخهٔ ۳ منتقل می‌شوند و SNI تکی قبلی حفظ می‌شود.

این نسخه برای نخستین بار **نسخهٔ ویندوز** (x64 و ARM64) را هم در بر دارد. نسخهٔ ویندوز **آزمایشی (بتا) است و هنوز کاملاً پایدار نیست**؛ ممکن است مشکلات شناخته‌شده‌ای داشته باشد. امکانات آن: پنجرهٔ بدون قاب، آیکون در سینی سیستم، نصب‌کنندهٔ چندزبانه، Lantern، Tor روی WARP با tor.exe رسمی، ذخیرهٔ مطمئن تنظیمات، نمایش و کپی آدرس پروکسی محلی در حالت پروکسی و مصرف کمتر CPU و RAM در حالت بیکار. بازخورد شما برای ما ارزشمند است.

### دریافت و نصب

تمام فایل‌های نسخهٔ جدید در [صفحهٔ انتشارها](https://github.com/CHAKCAAD/AETHONE/releases/latest) قرار می‌گیرند.

- **اندروید ۷ به بالا:** فایل‌ها با نام `aethone-1.0.5-<abi>.apk` برای معماری‌های مختلف ارائه می‌شوند.
- `aethone-1.0.5-arm64-v8a.apk`: مناسب بیشتر گوشی‌های امروزی با پردازندهٔ ۶۴ بیتی.
- `aethone-1.0.5-armeabi-v7a.apk`: مناسب دستگاه‌های قدیمی‌تر با پردازندهٔ ۳۲ بیتی.
- `aethone-1.0.5-x86_64.apk`: مناسب شبیه‌سازهای اندروید و دستگاه‌های مبتنی بر این معماری.

> **به‌روزرسانی:** نسخهٔ ۱.۰.۵ با همان کلید امضای جدیدِ نسخهٔ ۱.۰.۴ امضا شده است، بنابراین **مستقیماً به‌صورت به‌روزرسانی** روی ۱.۰.۴ نصب می‌شود و تنظیمات شما حفظ می‌شود. اگر نسخهٔ ۱.۰.۳ یا قبل‌تر (با کلید قدیمی) را دارید، باید یک بار برنامه را حذف و دوباره نصب کنید:
>
> 1. تنظیمات را از داخل برنامه خروجی بگیرید. نسخه‌های ۱.۰.۳ و قبل‌تر این امکان را ندارند؛ در این صورت تنظیمات مهم خود را یادداشت کنید.
> 2. نسخهٔ قدیمی را حذف کنید.
> 3. نسخهٔ ۱.۰.۵ را نصب کنید.
> 4. فایل تنظیمات را وارد کنید (سپر خانواده ← تنظیمات ← ورود تنظیمات) و برنامه را دوباره باز کنید.
>
> راهنمای کامل: [docs/settings-migration.md](docs/settings-migration.md). SHA-256 گواهی امضا در یادداشت‌های انتشار منتشر می‌شود؛ پیش از نصب آن را بررسی کنید.

- **ویندوز ۱۰ (نسخهٔ 1809) به بالا و ویندوز ۱۱، ۶۴ بیتی — آزمایشی:**
- `aethone-1.0.5-windows-x64-setup.exe`: مناسب بیشتر رایانه‌ها با پردازندهٔ Intel یا AMD.
- `aethone-1.0.5-windows-arm64-setup.exe`: مناسب رایانه‌های ویندوزی با پردازندهٔ ARM (مانند Snapdragon).
- چک‌سام‌ها: `SHA256SUMS.txt` (x64) و `SHA256SUMS-arm64.txt` (ARM64).

> **نسخهٔ ویندوز آزمایشی است:** هنوز کاملاً پایدار نیست و ممکن است مشکلات شناخته‌شده‌ای داشته باشد. نصب‌کننده امضای دیجیتال ندارد، بنابراین ممکن است SmartScreen ویندوز هشدار بدهد (More info ← Run anyway). نصب به دسترسی مدیر (Administrator) نیاز دارد. لطفاً مشکلات را همراه با لاگ هسته در کانال تلگرام یا بخش Issues گزارش کنید.

### هسته‌ها و وابستگی‌ها

| مؤلفه | زبان | نقش | مجوز |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) v2.5.0 | Rust | هستهٔ اصلی اتصال؛ شامل MASQUE، WireGuard، GOOL، MIM، Tor و Psiphon | AGPL-3.0 |
| [Zeptun](https://github.com/Noisemux/zeptun) | Zig | موتور TUN در فضای کاربر و پل میان VPN اندروید و پروکسی محلی | MIT |
| [Radiance](https://github.com/getlantern/radiance) | Go | هستهٔ Lantern | GPL-3.0 |
| Psiphon Tunnel Core و Lyrebird | Go | زیرساخت Psiphon و ترنسپورت‌های قابل‌جایگزینی Tor | مجوزهای مربوط به خودشان |

رابط کاربری با Flutter ساخته شده است. Aether درون پردازهٔ برنامه اجرا می‌شود، Zeptun از طریق JNI در دسترس است و Lantern به‌صورت پردازهٔ جداگانه اجرا می‌شود. اتصال Lantern از [MSN-GUARD](https://github.com/mbm110/MSN-GUARD) اقتباس شده است.

### ساخت از سورس

```bash
git clone https://github.com/CHAKCAAD/AETHONE.git
cd AETHONE
flutter pub get
flutter analyze && flutter test
```

پیش از ساخت APK باید هسته‌های Native را نیز بسازید؛ برای این کار از `scripts/build_native.sh` و `scripts/build_lantern.sh` استفاده کنید. راهنمای ساخت: [docs/LOCAL_BUILD_FA.md](docs/LOCAL_BUILD_FA.md).

ابزارهای نسخهٔ فعلی پروژه: Flutter 3.47.9، Android NDK r26d، JDK 17، Rust 1.99.1 با cargo-ndk 4.1.2، Go 1.26 و Zig 0.16.0.

### وضعیت پروژه

توسعهٔ ایتن ادامه دارد و اندروید پلتفرم اصلی است؛ نسخهٔ ویندوز (x64 و ARM64) از ۱.۰.۵ به‌صورت آزمایشی ارائه می‌شود. پشتیبانی Lantern در نسخه‌های اندروید و ویندوز ارائه می‌شود. در اندروید، کیل‌سوئیچ اکنون تا زمانی که ایتن اجرا است ترافیک برنامه‌های داخل تونل را مسدود می‌کند و برنامه وضعیت «VPN همیشه روشن / مسدودسازی» اندروید را نشان می‌دهد؛ IPv6 برای برنامه‌های داخل تونل مسدود است مگر اینکه سپر خانواده آن را از تونل عبور دهد. آزمون نشت روی دستگاه واقعی هنوز انجام نشده است. وضعیت جزئی قابلیت‌ها در [ماتریس امکانات](docs/FEATURE_MATRIX.md) ثبت شده است.

برای گزارش مشکل، متن خطا و لاگ هسته (تنظیمات ← لاگ هسته) را در [کانال تلگرام](https://t.me/AETHONE) ارسال کنید یا در [بخش Issues](https://github.com/CHAKCAAD/AETHONE/issues) یک گزارش ثبت کنید.

### سپاسگزاری

از CluvexStudio برای Aether، از Noisemux برای Zeptun، از تیم Lantern برای Radiance و از نگه‌دارندگان Psiphon، Lyrebird و MSN-GUARD سپاسگزاریم. ایتن بر پایهٔ تلاش و دستاوردهای این پروژه‌های متن‌باز ساخته شده است.

### مجوز

ایتن تحت مجوز **GNU AGPL-3.0** منتشر می‌شود. اجزای شخص ثالث از مجوزهای خود پیروی می‌کنند؛ جزئیات در [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) و پوشهٔ [licenses](licenses/) قرار دارد.

</div>

---

<a id="english"></a>
## English

AETHONE brings multiple connectivity technologies and engines together behind one consistent interface. Choose a protocol, select an exit location, and connect — let AETHONE handle the connection.

### What's new in 1.0.5

- **Aether core v2.5.0:** AETHONE now runs Aether v2.5.0; Psiphon routing is now handled upstream in the core itself.
- **MASQUE HTTP/3 — "Handshake via":** a new setting with Off, Country (via Psiphon), or Custom proxy (socks5:// or http://). The handshake is made through that route, then QUIC connection migration moves the connection to your direct path at full speed. With Country, pick the exit location right from the home location wheel; the wheel is locked on HTTP/2 or when the handshake is Off or Custom proxy. (IPv4 only; not applied together with an upstream proxy.)
- **GOOL exit country:** choose the NAT64 exit — Auto, Netherlands, United Kingdom, Finland, or United States — from the home wheel or in Core settings with a flag-style picker.
- **Multiple MASQUE SNIs:** select up to 6 names; "Pick all healthy names" selects the healthy ones ordered by latency.
- **MASQUE now defaults to HTTP/3** (switch to HTTP/2 in Core settings if needed).

Also in this release:

- New note under TLS Fragment: fragmentation applies to the HTTP/2 (TCP) transport and WARP API calls only, not to HTTP/3 (QUIC) or WireGuard.
- Fix: the first connect no longer gets stuck on "waiting for permission" after granting the Android VPN permission; if the permission is denied, a clear retry message is shown.
- Battery: Family Shield background work runs only while the shield is active, block lists update only with the shield on, and the background tunnel health check on Android runs every 30 s instead of every 5 s.
- Settings migrate automatically to format v3; an existing single SNI is carried over.

This release also includes the first **Windows version** (x64 and ARM64). The Windows version is a **beta and not fully stable yet**; known issues may exist. It brings a frameless window, system tray, multilingual installer, Lantern, Tor over WARP via the official tor.exe, crash-safe settings, the local proxy address with one-tap copy in proxy mode, and lower idle CPU/RAM use. Your feedback is welcome.

### Protocols and features

| Area | Supported options |
| --- | --- |
| **Core protocols** | MASQUE, WireGuard (WARP), GOOL, GOOL Classic, MIM, and Lantern |
| **Tor and Psiphon** | Standalone, chained over WARP, and reverse modes |
| **Hybrid routing** | Routing by app, exact domain, wildcard domain, and IP/CIDR |
| **Tunnel or proxy** | Full-device VPN or local SOCKS5 proxy; tunnel selected apps or exclude them |
| **Country routing** | Direct routing for domestic traffic in Iran, Turkmenistan, Russia, and China |
| **Core settings** | TLS fragmentation, HTTP/2, QUIC v2, TLS fingerprints, ECH, and scan settings |
| **Quick access** | Home-screen widget, Quick Settings tile, and notification with a disconnect action |
| **App languages** | Persian, English, Russian, Chinese, and Turkmen |

### Download and installation

All current release files are available on the [GitHub Releases page](https://github.com/CHAKCAAD/AETHONE/releases/latest).

- **Android 7 and later:** APKs are named `aethone-1.0.5-<abi>.apk`, one per processor architecture.
- `aethone-1.0.5-arm64-v8a.apk`: recommended for most modern 64-bit Android phones.
- `aethone-1.0.5-armeabi-v7a.apk`: for older 32-bit devices.
- `aethone-1.0.5-x86_64.apk`: for Android emulators and devices using this architecture.

> **Updating:** 1.0.5 is signed with the same new key introduced in 1.0.4, so it **installs directly as an update over 1.0.4** and keeps your settings. If you are on 1.0.3 or earlier (old key), you still need to uninstall and reinstall once:
>
> 1. Export your settings in the app. Versions 1.0.3 and earlier do not have export; in that case, write down the settings you need.
> 2. Uninstall the old version.
> 3. Install 1.0.5.
> 4. Import the settings file (Family Shield → Settings → Import settings) and restart the app.
>
> Full guide: [docs/settings-migration.md](docs/settings-migration.md). The signing certificate SHA-256 is published in the release notes; verify it before installing.

- **Windows 10 (version 1809) or later and Windows 11, 64-bit — beta:**
- `aethone-1.0.5-windows-x64-setup.exe`: for most PCs with an Intel or AMD processor.
- `aethone-1.0.5-windows-arm64-setup.exe`: for Windows on ARM PCs (for example, Snapdragon).
- Checksums: `SHA256SUMS.txt` (x64) and `SHA256SUMS-arm64.txt` (ARM64).

> **Windows is a beta:** it is not fully stable yet and known issues may exist. The installer is not code-signed, so Windows SmartScreen may show a warning (More info → Run anyway). Installation requires administrator rights. Please report problems, with the core log, in the Telegram channel or Issues.

### Cores and dependencies

| Component | Language | Role | License |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) v2.5.0 | Rust | Main connectivity engine: MASQUE, WireGuard, GOOL, MIM, Tor, and Psiphon | AGPL-3.0 |
| [Zeptun](https://github.com/Noisemux/zeptun) | Zig | Userspace TUN engine bridging Android VPN and the local proxy | MIT |
| [Radiance](https://github.com/getlantern/radiance) | Go | Lantern core | GPL-3.0 |
| Psiphon Tunnel Core and Lyrebird | Go | Psiphon infrastructure and Tor pluggable transports | Their respective licenses |

The user interface is built with Flutter. Aether runs in-process, Zeptun is accessed through JNI, and Lantern runs as a separate process. The Lantern integration is adapted from [MSN-GUARD](https://github.com/mbm110/MSN-GUARD).

### Build from source

```bash
git clone https://github.com/CHAKCAAD/AETHONE.git
cd AETHONE
flutter pub get
flutter analyze && flutter test
```

Build the native cores before building the APK, using `scripts/build_native.sh` and `scripts/build_lantern.sh`. Build guide: [docs/LOCAL_BUILD_FA.md](docs/LOCAL_BUILD_FA.md).

Current toolchain: Flutter 3.47.9, Android NDK r26d, JDK 17, Rust 1.99.1 with cargo-ndk 4.1.2, Go 1.26, and Zig 0.16.0.

### Project status

AETHONE is under active development, with Android as the primary platform; the Windows version (x64 and ARM64) is available as a beta starting with 1.0.5. Lantern is available on Android and Windows. On Android the kill switch now blocks tunneled traffic while AETHONE runs and the app shows Android's Always-on / lockdown state; IPv6 is blocked for tunneled apps unless Family Shield carries it through the tunnel. Real-device leak testing is still pending. See the [Feature Matrix](docs/FEATURE_MATRIX.md) for per-feature status.

To report an issue, share the error text and core log (Settings → Core log) in the [Telegram channel](https://t.me/AETHONE) or open an [issue](https://github.com/CHAKCAAD/AETHONE/issues).

### Acknowledgements

Thanks to CluvexStudio for Aether, Noisemux for Zeptun, the Lantern team for Radiance, and the maintainers of Psiphon, Lyrebird, and MSN-GUARD. AETHONE builds on the work of these open-source projects.

### License

AETHONE is released under the **GNU AGPL-3.0** license. Third-party components retain their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and the [licenses](licenses/) directory.

---

<a id="russian"></a>
## Русский

AETHONE объединяет несколько технологий и сетевых движков в едином интерфейсе. Выберите протокол и выходную локацию, подключитесь — остальным займётся AETHONE.

### Что нового в версии 1.0.5

- **Ядро Aether v2.5.0:** AETHONE теперь работает на Aether v2.5.0; маршрутизация Psiphon теперь выполняется в самом ядре (upstream).
- **MASQUE HTTP/3 — «Рукопожатие через»:** новая настройка с вариантами «Выкл.», «Страна» (через Psiphon) и «Свой прокси» (socks5:// или http://). Рукопожатие проходит по выбранному пути, затем миграция соединения QUIC переводит его на ваш прямой путь на полной скорости. В режиме «Страна» выходную локацию можно выбрать прямо на колесе локаций главного экрана; на HTTP/2 или когда рукопожатие выключено или задан свой прокси, колесо заблокировано. (Только IPv4; не применяется вместе с upstream-прокси.)
- **Страна выхода GOOL:** выбор выхода NAT64 — Авто, Нидерланды, Великобритания, Финляндия или США — на колесе главного экрана или в настройках ядра с выбором по флагам.
- **Несколько SNI для MASQUE:** можно выбрать до 6 имён; «Выбрать все рабочие имена» отмечает рабочие имена в порядке задержки.
- **MASQUE теперь по умолчанию использует HTTP/3** (при необходимости переключитесь на HTTP/2 в настройках ядра).

Также в этом выпуске:

- Новое пояснение в разделе TLS Fragment: фрагментация применяется только к транспорту HTTP/2 (TCP) и запросам к API WARP, но не к HTTP/3 (QUIC) и WireGuard.
- Исправлено: первое подключение больше не зависает на «ожидании разрешения» после выдачи разрешения VPN в Android; при отказе показывается понятное сообщение с предложением повторить.
- Батарея: фоновая работа Семейного щита выполняется только при активном щите, списки блокировки обновляются только при включённом щите, а фоновая проверка работоспособности туннеля на Android выполняется раз в 30 с вместо 5 с.
- Настройки автоматически переносятся в формат v3; ранее выбранный SNI сохраняется.

В этот выпуск впервые входит **версия для Windows** (x64 и ARM64). Версия для Windows — **бета и пока не полностью стабильна**; возможны известные проблемы. В ней есть окно без рамки, значок в системном трее, многоязычный установщик, Lantern, Tor через WARP с официальным tor.exe, надёжное сохранение настроек, адрес локального прокси с копированием в одно касание в режиме прокси и меньшее потребление CPU и RAM в простое. Будем рады вашим отзывам.

### Протоколы и возможности

| Раздел | Поддерживаемые варианты |
| --- | --- |
| **Основные протоколы** | MASQUE, WireGuard (WARP), GOOL, GOOL Classic, MIM и Lantern |
| **Tor и Psiphon** | Автономный режим, цепочка через WARP и обратный режим |
| **Гибкая маршрутизация** | Маршрутизация по приложению, точному домену, маске домена и IP/CIDR |
| **Туннель или прокси** | VPN для всего устройства или локальный SOCKS5-прокси; туннелирование выбранных приложений или исключение приложений |
| **Маршрутизация по странам** | Прямой маршрут для внутреннего трафика Ирана, Туркменистана, России и Китая |
| **Настройки ядра** | Фрагментация TLS, HTTP/2, QUIC v2, TLS-отпечатки, ECH и настройки сканирования |
| **Быстрый доступ** | Виджет главного экрана, плитка быстрых настроек и уведомление с кнопкой отключения |
| **Языки приложения** | Персидский, английский, русский, китайский и туркменский |

### Загрузка и установка

Все актуальные файлы доступны на [странице релизов GitHub](https://github.com/CHAKCAAD/AETHONE/releases/latest).

- **Android 7 и новее:** APK называются `aethone-1.0.5-<abi>.apk`, по одному на каждую архитектуру процессора.
- `aethone-1.0.5-arm64-v8a.apk`: рекомендуется для большинства современных 64-битных телефонов.
- `aethone-1.0.5-armeabi-v7a.apk`: для старых 32-битных устройств.
- `aethone-1.0.5-x86_64.apk`: для эмуляторов Android и устройств с этой архитектурой.

> **Обновление:** 1.0.5 подписан тем же новым ключом, что и 1.0.4, поэтому **устанавливается как обновление поверх 1.0.4** с сохранением настроек. Если у вас 1.0.3 или более ранняя версия (старый ключ), один раз понадобится удалить и переустановить приложение:
>
> 1. Экспортируйте настройки в приложении. В версиях 1.0.3 и ниже экспорта нет — в этом случае запишите нужные настройки.
> 2. Удалите старую версию.
> 3. Установите 1.0.5.
> 4. Импортируйте файл настроек (Семейный щит → Настройки → Импорт настроек) и перезапустите приложение.
>
> Подробное руководство: [docs/settings-migration.md](docs/settings-migration.md). SHA-256 сертификата подписи публикуется в примечаниях к выпуску; проверьте его перед установкой.

- **Windows 10 (версия 1809) и новее, Windows 11, 64-бит — бета:**
- `aethone-1.0.5-windows-x64-setup.exe`: для большинства ПК с процессором Intel или AMD.
- `aethone-1.0.5-windows-arm64-setup.exe`: для ПК на Windows с процессором ARM (например, Snapdragon).
- Контрольные суммы: `SHA256SUMS.txt` (x64) и `SHA256SUMS-arm64.txt` (ARM64).

> **Версия для Windows — бета:** она пока не полностью стабильна, возможны известные проблемы. Установщик не подписан цифровой подписью, поэтому Windows SmartScreen может показать предупреждение (More info → Run anyway). Для установки нужны права администратора. Пожалуйста, сообщайте о проблемах вместе с журналом ядра в Telegram-канале или в Issues.

### Ядра и зависимости

| Компонент | Язык | Назначение | Лицензия |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) v2.5.0 | Rust | Основной сетевой движок: MASQUE, WireGuard, GOOL, MIM, Tor и Psiphon | AGPL-3.0 |
| [Zeptun](https://github.com/Noisemux/zeptun) | Zig | Пользовательский TUN-движок, соединяющий Android VPN с локальным прокси | MIT |
| [Radiance](https://github.com/getlantern/radiance) | Go | Ядро Lantern | GPL-3.0 |
| Psiphon Tunnel Core и Lyrebird | Go | Инфраструктура Psiphon и подключаемые транспорты Tor | Собственные лицензии |

Пользовательский интерфейс разработан на Flutter. Aether работает внутри процесса приложения, Zeptun подключается через JNI, а Lantern запускается отдельным процессом. Интеграция Lantern адаптирована из проекта [MSN-GUARD](https://github.com/mbm110/MSN-GUARD).

### Сборка из исходного кода

```bash
git clone https://github.com/CHAKCAAD/AETHONE.git
cd AETHONE
flutter pub get
flutter analyze && flutter test
```

Перед сборкой APK необходимо собрать нативные ядра с помощью `scripts/build_native.sh` и `scripts/build_lantern.sh`. Руководство по сборке: [docs/LOCAL_BUILD_FA.md](docs/LOCAL_BUILD_FA.md).

Текущий набор инструментов: Flutter 3.47.9, Android NDK r26d, JDK 17, Rust 1.99.1 с cargo-ndk 4.1.2, Go 1.26 и Zig 0.16.0.

### Статус проекта

AETHONE продолжает активно развиваться; основная платформа — Android, а версия для Windows (x64 и ARM64) доступна в виде беты начиная с 1.0.5. Lantern доступен в версиях для Android и Windows. На Android Kill Switch теперь блокирует трафик туннелируемых приложений, пока AETHONE работает, а приложение показывает состояние постоянной VPN / блокировки Android; IPv6 для туннелируемых приложений заблокирован, если только Family Shield не пропускает его через туннель. Проверка утечек на реальном устройстве ещё не проведена. Подробный статус функций см. в [матрице возможностей](docs/FEATURE_MATRIX.md).

Чтобы сообщить об ошибке, отправьте текст ошибки и журнал ядра (Настройки → Core log) в [Telegram-канал](https://t.me/AETHONE) или создайте [issue](https://github.com/CHAKCAAD/AETHONE/issues).

### Благодарности

Благодарим CluvexStudio за Aether, Noisemux за Zeptun, команду Lantern за Radiance, а также сопровождающих Psiphon, Lyrebird и MSN-GUARD. AETHONE создан на основе работы этих проектов с открытым исходным кодом.

### Лицензия

AETHONE распространяется по лицензии **GNU AGPL-3.0**. Сторонние компоненты сохраняют собственные лицензии; подробности находятся в [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) и каталоге [licenses](licenses/).

---

<a id="chinese"></a>
## 简体中文

AETHONE 将多种网络连接技术和核心整合在统一、简洁的界面中。选择协议和出口位置，然后连接；其余工作交给 AETHONE。

### 1.0.5 版本更新

- **Aether 核心 v2.5.0：** AETHONE 现已使用 Aether v2.5.0；Psiphon 路由现在由核心本身（上游）处理。
- **MASQUE HTTP/3 ——“握手经由”：** 新增设置，可选“关闭”、“国家”（经由 Psiphon）或“自定义代理”（socks5:// 或 http://）。握手经由所选路径完成，随后 QUIC 连接迁移将连接切换到你的直连路径，以全速传输。选择“国家”时，可直接在主页的位置转盘上选择出口位置；在 HTTP/2 下，或握手为“关闭”或“自定义代理”时，转盘会锁定。（仅支持 IPv4；与上游代理同时设置时不生效。）
- **GOOL 出口国家：** 可在主页转盘或核心设置中通过国旗选择器选择 NAT64 出口——自动、荷兰、英国、芬兰或美国。
- **多个 MASQUE SNI：** 最多可选择 6 个名称；“选择所有可用名称”会按延迟顺序选中所有可用名称。
- **MASQUE 现默认使用 HTTP/3**（如有需要，可在核心设置中切换为 HTTP/2）。

本版本的其他改进：

- TLS 分片新增说明：分片仅作用于 HTTP/2（TCP）传输和 WARP API 请求，不作用于 HTTP/3（QUIC）和 WireGuard。
- 修复：授予 Android VPN 权限后，首次连接不再卡在“等待权限”；若拒绝授权，会显示清晰的重试提示。
- 省电：家庭防护的后台任务仅在防护启用时运行，拦截列表仅在防护开启时更新，Android 后台隧道健康检查由每 5 秒一次改为每 30 秒一次。
- 设置自动迁移到 v3 格式；原有的单个 SNI 会被保留。

本版本首次包含 **Windows 版本**（x64 和 ARM64）。Windows 版本为 **测试版（Beta），尚未完全稳定**，可能存在已知问题。它提供无边框窗口、系统托盘、多语言安装程序、Lantern、通过官方 tor.exe 实现的 Tor over WARP、更可靠的设置保存、代理模式下可一键复制的本地代理地址，以及更低的空闲 CPU 和内存占用。欢迎反馈。

### 协议与功能

| 类别 | 支持的选项 |
| --- | --- |
| **核心协议** | MASQUE、WireGuard（WARP）、GOOL、GOOL Classic、MIM 和 Lantern |
| **Tor 与 Psiphon** | 独立模式、通过 WARP 的链式模式和反向模式 |
| **混合路由** | 按应用、精确域名、通配符域名和 IP/CIDR 进行路由 |
| **隧道或代理** | 全设备 VPN 或本地 SOCKS5 代理；仅隧道传输指定应用，或排除指定应用 |
| **国家路由** | 伊朗、土库曼斯坦、俄罗斯和中国的本地流量可直接路由 |
| **核心设置** | TLS 分片、HTTP/2、QUIC v2、TLS 指纹、ECH 和扫描设置 |
| **快捷访问** | 主屏幕小组件、快捷设置磁贴，以及带断开按钮的通知 |
| **应用语言** | 波斯语、英语、俄语、中文和土库曼语 |

### 下载与安装

所有当前版本的安装文件均可在 [GitHub Releases 页面](https://github.com/CHAKCAAD/AETHONE/releases/latest) 获取。

- **Android 7 及更高版本：** APK 文件名为 `aethone-1.0.5-<abi>.apk`，每种处理器架构一个。
- `aethone-1.0.5-arm64-v8a.apk`：推荐大多数现代 64 位 Android 手机使用。
- `aethone-1.0.5-armeabi-v7a.apk`：适用于较旧的 32 位设备。
- `aethone-1.0.5-x86_64.apk`：适用于 Android 模拟器及采用该架构的设备。

> **更新说明：** 1.0.5 使用与 1.0.4 相同的新签名密钥，因此可以**直接覆盖 1.0.4 安装更新**，并保留你的设置。如果你使用的是 1.0.3 或更早版本（旧密钥），仍需卸载后重新安装一次：
>
> 1. 在应用中导出设置。1.0.3 及更早版本没有导出功能，请先记下需要的设置。
> 2. 卸载旧版本。
> 3. 安装 1.0.5。
> 4. 导入设置文件（家庭防护 → 设置 → 导入设置），然后重新启动应用。
>
> 完整指南：[docs/settings-migration.md](docs/settings-migration.md)。签名证书的 SHA-256 会在发布说明中公布，安装前请核对。

- **Windows 10（1809 版）及更高版本、Windows 11，64 位——测试版：**
- `aethone-1.0.5-windows-x64-setup.exe`：适用于大多数使用 Intel 或 AMD 处理器的电脑。
- `aethone-1.0.5-windows-arm64-setup.exe`：适用于 ARM 处理器的 Windows 电脑（例如 Snapdragon）。
- 校验和：`SHA256SUMS.txt`（x64）和 `SHA256SUMS-arm64.txt`（ARM64）。

> **Windows 版本为测试版：** 尚未完全稳定，可能存在已知问题。安装程序未经代码签名，Windows SmartScreen 可能会显示警告（More info → Run anyway）。安装需要管理员权限。如遇问题，请附上核心日志发送至 Telegram 频道或在 Issues 中提交。

### 核心组件与依赖

| 组件 | 语言 | 作用 | 许可证 |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) v2.5.0 | Rust | 核心连接引擎：MASQUE、WireGuard、GOOL、MIM、Tor 和 Psiphon | AGPL-3.0 |
| [Zeptun](https://github.com/Noisemux/zeptun) | Zig | 用户态 TUN 引擎，连接 Android VPN 与本地代理 | MIT |
| [Radiance](https://github.com/getlantern/radiance) | Go | Lantern 核心 | GPL-3.0 |
| Psiphon Tunnel Core 与 Lyrebird | Go | Psiphon 基础组件及 Tor 可插拔传输 | 各自的许可证 |

用户界面使用 Flutter 构建。Aether 在应用进程内运行，Zeptun 通过 JNI 调用，Lantern 则作为独立进程运行。Lantern 集成部分基于 [MSN-GUARD](https://github.com/mbm110/MSN-GUARD) 改编。

### 从源代码构建

```bash
git clone https://github.com/CHAKCAAD/AETHONE.git
cd AETHONE
flutter pub get
flutter analyze && flutter test
```

构建 APK 之前，需要先使用 `scripts/build_native.sh` 和 `scripts/build_lantern.sh` 构建原生核心。构建指南：[docs/LOCAL_BUILD_FA.md](docs/LOCAL_BUILD_FA.md)。

当前工具链：Flutter 3.47.9、Android NDK r26d、JDK 17、Rust 1.99.1（cargo-ndk 4.1.2）、Go 1.26 和 Zig 0.16.0。

### 项目状态

AETHONE 仍在积极开发中，以 Android 为主要平台；Windows 版本（x64 和 ARM64）自 1.0.5 起以测试版提供。Lantern 功能在 Android 和 Windows 版本中均可使用。在 Android 上，Kill Switch 现在会在 AETHONE 运行期间阻止隧道内应用的流量，应用会显示 Android 始终开启 VPN / 锁定的状态；除非家庭防护将 IPv6 经隧道传输，否则隧道内应用的 IPv6 会被屏蔽。真机泄漏测试尚未完成。各项功能的详细状态请参阅[功能矩阵](docs/FEATURE_MATRIX.md)。

如需反馈问题，请将错误信息和核心日志（设置 → Core log）发送至 [Telegram 频道](https://t.me/AETHONE)，或在 [Issues](https://github.com/CHAKCAAD/AETHONE/issues) 中提交问题。

### 致谢

感谢 CluvexStudio 提供 Aether，感谢 Noisemux 提供 Zeptun，感谢 Lantern 团队开发 Radiance，也感谢 Psiphon、Lyrebird 和 MSN-GUARD 的维护者。AETHONE 建立在这些开源项目的成果之上。

### 许可证

AETHONE 使用 **GNU AGPL-3.0** 许可证发布。第三方组件仍遵循各自的许可证，详情请参阅 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [licenses](licenses/) 目录。

---

<a id="turkmen"></a>
## Türkmençe

AETHONE birnäçe birikme tehnologiýalaryny we hereketlendirijilerini ýeke-täk, düşnükli interfeýsde birleşdirýär. Protokoly we çykış ýerini saýlaň-da birigiň — galan işleri AETHONE ýerine ýetirýär.

### 1.0.5 wersiýadaky täzelikler

- **Aether ýadrosy v2.5.0:** AETHONE indi Aether v2.5.0 bilen işleýär; Psiphon marşrutlaşdyrmasy indi ýadronyň özünde (upstream) ýerine ýetirilýär.
- **MASQUE HTTP/3 — «Handshake arkaly»:** Öçük, Ýurt (Psiphon arkaly) ýa-da Öz proksiňiz (socks5:// ýa-da http://) görnüşli täze sazlama. Handshake saýlanan ýol arkaly geçýär, soňra QUIC birikme göçürilmesi birikmäni doly tizlikde siziň göni ýoluňyza geçirýär. Ýurt saýlananda çykış ýerini baş ekrandaky ýerleşiş tigirinden göni saýlap bolýar; HTTP/2-de ýa-da handshake Öçük ýa-da Öz proksiňiz bolanda tigir gulplanýar. (Diňe IPv4; upstream proksi bilen bilelikde ulanylmaýar.)
- **GOOL çykış ýurdy:** NAT64 çykyşyny — Awtomatik, Niderlandlar, Beýik Britaniýa, Finlýandiýa ýa-da ABŞ — baş ekranyň tigirinden ýa-da Ýadro sazlamalarynda baýdakly saýlaýjy bilen saýlaň.
- **MASQUE üçin birnäçe SNI:** 6 sana çenli at saýlap bolýar; «Ähli sagdyn atlary saýla» sagdyn atlary gijikme tertibinde saýlaýar.
- **MASQUE indi default HTTP/3 ulanýar** (gerek bolsa, Ýadro sazlamalarynda HTTP/2-ä geçiň).

Bu wersiýadaky beýleki üýtgeşmeler:

- TLS Fragment bölüminde täze düşündiriş: böleklendirme diňe HTTP/2 (TCP) transportyna we WARP API soraglaryna degişli, HTTP/3 (QUIC) we WireGuard üçin ulanylmaýar.
- Düzediş: Android VPN rugsady berlenden soň ilkinji birikme indi «rugsat garaşylýar» ýagdaýynda galmaýar; rugsat berilmese, gaýtadan synanyşmak barada düşnükli habar görkezilýär.
- Batareýa: Maşgala galkanynyň fon işleri diňe galkan işjeň wagty işleýär, gadagan sanawlary diňe galkan açyk wagty täzelenýär, Android-de fon tunel saglyk barlagy her 5 sekuntda däl-de, her 30 sekuntda geçirilýär.
- Sazlamalar awtomatik usulda v3 formatyna geçirilýär; öňki ýeke SNI saklanýar.

Bu wersiýa ilkinji gezek **Windows wersiýasyny** (x64 we ARM64) hem öz içine alýar. Windows wersiýasy **beta bolup, entek doly durnukly däl**; belli meseleler bolup biler. Onda çarçuwasyz penjire, ulgam ýaýlasyndaky nyşan, köp dilli gurnaýjy, Lantern, resmi tor.exe bilen WARP arkaly Tor, ygtybarly saklanýan sazlamalar, proksi tertibinde bir basyşda göçürilýän ýerli proksi salgysy we boş wagtda has az CPU we RAM sarp edilişi bar. Pikirleriňizi garaşýarys.

### Protokollar we mümkinçilikler

| Bölüm | Goldanylýan görnüşler |
| --- | --- |
| **Esasy protokollar** | MASQUE, WireGuard (WARP), GOOL, GOOL Classic, MIM we Lantern |
| **Tor we Psiphon** | Aýratyn işlediş, WARP arkaly zynjyrly we ters tertipler |
| **Gibrid marşrutlaşdyrma** | Programma, takyk domen, şablon domen we IP/CIDR boýunça marşrutlaşdyrma |
| **Tunel ýa-da proksi** | Bütin enjam üçin VPN ýa-da ýerli SOCKS5 proksi; saýlanan programmalary tunelden geçirmek ýa-da olary aýratyn goýmak |
| **Ýurt boýunça marşrutlaşdyrma** | Eýran, Türkmenistan, Russiýa we Hytaýyň içerki traffigini göni geçirmek |
| **Ýadro sazlamalary** | TLS böleklendirmesi, HTTP/2, QUIC v2, TLS fingerprint, ECH we skanirleme sazlamalary |
| **Çalt giriş** | Baş ekran widjeti, Çalt sazlamalar plitkasy we birikmäni kesmek düwmeli bildiriş |
| **Programma dilleri** | Parsça, iňlisçe, rusça, hytaýça we türkmençe |

### Ýüklemek we gurnamak

Iň täze faýllaryň hemmesi [GitHub Releases sahypasynda](https://github.com/CHAKCAAD/AETHONE/releases/latest) ýerleşýär.

- **Android 7 we ondan täze:** APK faýllary `aethone-1.0.5-<abi>.apk` görnüşinde atlandyrylýar, her prosessor arhitekturasy üçin biri.
- `aethone-1.0.5-arm64-v8a.apk`: häzirki zaman 64 bitli Android telefonlarynyň köpüsi üçin maslahat berilýär.
- `aethone-1.0.5-armeabi-v7a.apk`: köne 32 bitli enjamlar üçin.
- `aethone-1.0.5-x86_64.apk`: Android emulatorlary we şu arhitekturany ulanýan enjamlar üçin.

> **Täzelemek:** 1.0.5-e 1.0.4-de girizilen şol bir täze açar bilen gol çekildi, şonuň üçin ol **1.0.4-iň üstünden göni täzelenme hökmünde gurnalýar** we sazlamalaryňyz saklanýar. Eger sizde 1.0.3 ýa-da ondan öňki wersiýa (köne açar) bar bolsa, programmany bir gezek aýryp, täzeden gurnamaly bolarsyňyz:
>
> 1. Programmada sazlamalary eksport ediň. 1.0.3 we ondan öňki wersiýalarda eksport ýok; bu ýagdaýda gerekli sazlamalary ýazyp alyň.
> 2. Köne wersiýany aýyryň.
> 3. 1.0.5-i gurnaň.
> 4. Sazlamalar faýlyny import ediň (Maşgala galkany → Sazlamalar → Sazlamalary import et) we programmany täzeden açyň.
>
> Doly gollanma: [docs/settings-migration.md](docs/settings-migration.md). Gol çekiş sertifikatynyň SHA-256 kody wersiýa bellikleriniň içinde çap edilýär; gurnamazdan öň barlaň.

- **Windows 10 (1809 wersiýasy) we ondan täze, Windows 11, 64 bit — beta:**
- `aethone-1.0.5-windows-x64-setup.exe`: Intel ýa-da AMD prosessorly kompýuterleriň köpüsi üçin.
- `aethone-1.0.5-windows-arm64-setup.exe`: ARM prosessorly Windows kompýuterleri üçin (meselem, Snapdragon).
- Barlag jemleri: `SHA256SUMS.txt` (x64) we `SHA256SUMS-arm64.txt` (ARM64).

> **Windows wersiýasy beta:** entek doly durnukly däl we belli meseleler bolup biler. Gurnaýjyda sanly gol ýok, şonuň üçin Windows SmartScreen duýduryş görkezip biler (More info → Run anyway). Gurnamak üçin administrator hukuklary gerek. Meseleler barada ýadro žurnaly bilen bilelikde Telegram kanalyna ýa-da Issues bölümine habar beriň.

### Ýadrolar we garaşlylyklar

| Komponent | Dil | Wezipesi | Lisenziýa |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) v2.5.0 | Rust | Esasy birikme hereketlendirijisi: MASQUE, WireGuard, GOOL, MIM, Tor we Psiphon | AGPL-3.0 |
| [Zeptun](https://github.com/Noisemux/zeptun) | Zig | Android VPN bilen ýerli proksiniň arasynda köpri bolup işleýän userspace TUN hereketlendirijisi | MIT |
| [Radiance](https://github.com/getlantern/radiance) | Go | Lantern ýadrosy | GPL-3.0 |
| Psiphon Tunnel Core we Lyrebird | Go | Psiphon infrastrukturası we Tor plagin transportlary | Öz lisenziýalary |

Ulanyjy interfeýsi Flutter bilen döredildi. Aether programmanyň öz prosesinde işleýär, Zeptun JNI arkaly çagyrylýar, Lantern bolsa aýratyn proses hökmünde işleýär. Lantern integrasiýasy [MSN-GUARD](https://github.com/mbm110/MSN-GUARD) taslamasyndan uýgunlaşdyryldy.

### Çeşme kodundan ýygnamak

```bash
git clone https://github.com/CHAKCAAD/AETHONE.git
cd AETHONE
flutter pub get
flutter analyze && flutter test
```

APK ýygnamazdan öň `scripts/build_native.sh` we `scripts/build_lantern.sh` arkaly native ýadrolary ýygnamaly. Ýygnamak boýunça gollanma: [docs/LOCAL_BUILD_FA.md](docs/LOCAL_BUILD_FA.md).

Häzirki gurallar toplumy: Flutter 3.47.9, Android NDK r26d, JDK 17, cargo-ndk 4.1.2 bilen Rust 1.99.1, Go 1.26 we Zig 0.16.0.

### Taslamanyň ýagdaýy

AETHONE işjeň ösdürilýär; esasy platforma Android bolup durýar, Windows wersiýasy (x64 we ARM64) bolsa 1.0.5-den başlap beta hökmünde elýeterli. Lantern Android we Windows wersiýalarynda elýeterlidir. On Android the kill switch now blocks tunneled traffic while AETHONE runs and the app shows Android's Always-on / lockdown state; IPv6 is blocked for tunneled apps unless Family Shield carries it through the tunnel. Real-device leak testing is still pending. Aýratyn mümkinçilikleriň ýagdaýyny [Mümkinçilikler matrisasyndan](docs/FEATURE_MATRIX.md) görüň.

Meseläni habar bermek üçin ýalňyşlygyň tekstini we ýadro žurnalyny (Sazlamalar → Core log) [Telegram kanalyna](https://t.me/AETHONE) iberiň ýa-da [Issues](https://github.com/CHAKCAAD/AETHONE/issues) bölüminde habar açyň.

### Minnetdarlyk

Aether üçin CluvexStudio-a, Zeptun üçin Noisemux-a, Radiance üçin Lantern toparyna, şeýle hem Psiphon, Lyrebird we MSN-GUARD taslamalarynyň goldaýjylaryna minnetdarlyk bildirýäris. AETHONE bu açyk çeşmeli taslamalaryň zähmetiniň esasynda döredildi.

### Lisenziýa

AETHONE **GNU AGPL-3.0** lisenziýasy bilen ýaýradylýar. Üçünji tarap komponentleri öz lisenziýalaryna eýerýär; jikme-jiklikler [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) faýlynda we [licenses](licenses/) bukjasynda ýerleşýär.
