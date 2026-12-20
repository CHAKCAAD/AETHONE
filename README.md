<div align="center">

<img src="design/brand/readme-banner.svg" width="100%" alt="ایتن — کلاینت چندپروتکلی تونل و پروکسی">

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

### تازه‌های نسخهٔ ۱.۰.۶

- **مسیریابی ترکیبی با طراحی تازه:** برای هر پروتکل ترکیبی (سایفون روی WARP، WARP روی سایفون، Tor روی WARP، WARP روی Tor) جداگانه: همهٔ برنامه‌ها از **مسیر اصلی** پروتکل می‌روند و شما فقط برنامه‌هایی را انتخاب می‌کنید که باید از **مسیر دوم** بروند. نقشهٔ مسیر، جابه‌جایی سریع بین پروتکل‌ها، انتخاب‌گر تازهٔ برنامه‌ها و امکان تنظیم پروتکلِ غیرفعال از قبل. مسیر: **تنظیمات › مسیریابی‌ها › مسیریابی ترکیبی** (فقط در حالت تونل).
- **به‌روزرسانی درون‌برنامه‌ای (اندروید):** **تنظیمات › به‌روزرسانی** — دانلود با امکان توقف و ادامه، بررسی SHA-256 و امضای برنامه پیش از نصب و نصب با تأیید خود شما. از ۱.۰.۶ به بعد نسخه‌های جدید از داخل برنامه دریافت می‌شوند.
- **مدیریت هوشمند داده:** سقف مصرف اینترنت برای هر برنامه (روزانه، هفتگی، ماهانه، دورهٔ صورت‌حساب یا بازهٔ دلخواه) برای موبایل، Wi-Fi یا رومینگ، با هشدار به‌موقع و «فقط هشدار» یا «مسدود در تونل».
- **Auto هوشمند تازه:** از سابقهٔ هر شبکه یاد می‌گیرد، بهترین گزینه را اول وصل می‌کند و پس از قطعی کوتاه خودش اتصال را برمی‌گرداند.
- **اسکنر SNI:** SNI دلخواه، اسکن واقعی، «آزمایش همه دامنه‌ها» و «انتخاب ۶ دامنه برتر».
- **پروفایل مسیریابی ایران به‌روزتر:** IPهای ایران (IPv4 و IPv6) و حدود ۵۷ هزار دامنهٔ ایرانی برای عبور مستقیم، با تطبیق سریع‌تر.
- مصرف باتری کمتر، چرخ لوکیشن روان‌تر و آمار ترافیک دقیق‌تر.

نسخهٔ ویندوز (x64 و ARM64) در این نسخه هم **آزمایشی** است.

### دریافت و نصب

تمام فایل‌ها در [صفحهٔ انتشارها](https://github.com/CHAKCAAD/AETHONE/releases/latest) قرار دارند. **فقط یک فایل** متناسب با دستگاه خود دانلود کنید؛ اگر مطمئن نیستید، برای گوشی **arm64-v8a** و برای رایانه **x64** را بردارید.

#### 📱 اندروید ۷ به بالا — پایدار

| فایل | مناسب برای |
| --- | --- |
| [`aethone-1.0.6-arm64-v8a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-arm64-v8a.apk) ⭐ | **پیشنهاد ما** — بیشتر گوشی‌های امروزی (۶۴ بیتی) |
| [`aethone-1.0.6-armeabi-v7a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-armeabi-v7a.apk) | گوشی‌های قدیمی‌تر ۳۲ بیتی (اگر arm64 نصب نشد) |
| [`aethone-1.0.6-x86_64.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-x86_64.apk) | شبیه‌سازهای اندروید، برخی تبلت‌های Intel و کروم‌بوک‌ها |

چک‌سام: `SHA256SUMS-android.txt`

> **به‌روزرسانی:** نسخهٔ ۱.۰.۶ با همان کلید امضای نسخه‌های ۱.۰.۴ و ۱.۰.۵ امضا شده است، بنابراین **مستقیماً روی ۱.۰.۵ و ۱.۰.۴ نصب می‌شود** و تنظیمات حفظ می‌شود. نسخهٔ ۱.۰.۵ به‌روزرسانی درون‌برنامه‌ای ندارد، پس ۱.۰.۶ را یک بار دستی نصب کنید؛ از آن به بعد نسخه‌های جدید از **تنظیمات › به‌روزرسانی** دریافت می‌شوند. اگر نسخهٔ ۱.۰.۳ یا قبل‌تر (با کلید قدیمی) را دارید، باید یک بار برنامه را حذف و دوباره نصب کنید:
>
> 1. تنظیمات را از داخل برنامه خروجی بگیرید. نسخه‌های ۱.۰.۳ و قبل‌تر این امکان را ندارند؛ در این صورت تنظیمات مهم خود را یادداشت کنید.
> 2. نسخهٔ قدیمی را حذف کنید.
> 3. نسخهٔ ۱.۰.۶ را نصب کنید.
> 4. فایل تنظیمات را وارد کنید (سپر خانواده ← تنظیمات ← ورود تنظیمات) و برنامه را دوباره باز کنید.
>
> راهنمای کامل: [docs/settings-migration.md](docs/settings-migration.md). SHA-256 گواهی امضا در یادداشت‌های انتشار منتشر می‌شود؛ پیش از نصب آن را بررسی کنید.

#### 💻 ویندوز ۱۰ (1809 به بالا) و ۱۱ — ⚠️ آزمایشی

| فایل | مناسب برای |
| --- | --- |
| [`aethone-1.0.6-windows-x64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-x64-setup.exe) | بیشتر رایانه‌ها با پردازندهٔ Intel یا AMD |
| [`aethone-1.0.6-windows-arm64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-arm64-setup.exe) | رایانه‌های ویندوزی با پردازندهٔ ARM (مانند Snapdragon) |

چک‌سام‌ها: `SHA256SUMS.txt` (x64) و `SHA256SUMS-arm64.txt` (ARM64).

> ⚠️ **نسخهٔ ویندوز آزمایشی است:** هنوز پایدار نیست و ممکن است مشکلات شناخته‌شده‌ای داشته باشد. نصب‌کننده امضای دیجیتال ندارد، بنابراین ممکن است SmartScreen ویندوز هشدار بدهد (More info ← Run anyway). نصب به دسترسی مدیر (Administrator) نیاز دارد و ویندوز به‌روزرسانی درون‌برنامه‌ای ندارد. لطفاً مشکلات را همراه با لاگ هسته در کانال تلگرام یا بخش Issues گزارش کنید.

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

توسعهٔ ایتن ادامه دارد و اندروید پلتفرم اصلی است؛ نسخهٔ ویندوز (x64 و ARM64) از ۱.۰.۵ ارائه می‌شود و هنوز **آزمایشی** است. پشتیبانی Lantern در نسخه‌های اندروید و ویندوز ارائه می‌شود. در اندروید، کیل‌سوئیچ اکنون تا زمانی که ایتن اجرا است ترافیک برنامه‌های داخل تونل را مسدود می‌کند و برنامه وضعیت «VPN همیشه روشن / مسدودسازی» اندروید را نشان می‌دهد؛ IPv6 برای برنامه‌های داخل تونل مسدود است مگر اینکه سپر خانواده آن را از تونل عبور دهد. آزمون نشت روی دستگاه واقعی هنوز انجام نشده است. وضعیت جزئی قابلیت‌ها در [ماتریس امکانات](docs/FEATURE_MATRIX.md) ثبت شده است.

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

### What's new in 1.0.6

- **Hybrid Routing, redesigned:** per hybrid protocol (Psiphon over WARP, WARP over Psiphon, Tor over WARP, WARP over Tor), every app uses the protocol's **main route** and you pick only the apps that take the **second route**. Route map, quick protocol switcher, a new app picker, and inactive protocols can be prepared ahead of time. **Settings › Routing › Hybrid routing** (tunnel mode only).
- **In-app updates (Android):** **Settings › Updates** — resumable download, SHA-256 and signing-certificate checks before install, and the system installer asks you to confirm. From 1.0.6 on, new versions arrive inside the app.
- **Smart Data Manager:** per-app data limits (daily, weekly, monthly, billing cycle or custom dates) for mobile, Wi-Fi or roaming, with on-time alerts and «notify only» or «block in tunnel».
- **New Smart Auto:** learns per network, connects the best candidate first, and recovers by itself after a short drop.
- **SNI Scanner:** custom SNIs, real scans, «Scan All Domains» and «Select Top 6».
- **Fresher Iran routing profile:** Iranian IP ranges (IPv4 + IPv6) and ~57k Iranian domains sent direct, with faster matching.
- Lower battery use, a smoother home location wheel and more accurate traffic stats.

The Windows version (x64 and ARM64) remains **experimental** in this release.

### Protocols and features

| Area | Supported options |
| --- | --- |
| **Core protocols** | MASQUE, WireGuard (WARP), GOOL, GOOL Classic, MIM, and Lantern |
| **Tor and Psiphon** | Standalone, chained over WARP, and reverse modes |
| **Hybrid routing** | Per protocol: every app on the main route, chosen apps on the second route; plus exact domain, wildcard domain, and IP/CIDR rules |
| **Tunnel or proxy** | Full-device VPN or local SOCKS5 proxy; tunnel selected apps or exclude them |
| **Country routing** | Direct routing for domestic traffic in Iran, Turkmenistan, Russia, and China |
| **Core settings** | TLS fragmentation, HTTP/2, QUIC v2, TLS fingerprints, ECH, and scan settings |
| **Quick access** | Home-screen widget, Quick Settings tile, and notification with a disconnect action |
| **App languages** | Persian, English, Russian, Chinese, and Turkmen |

### Download and installation

All release files are on the [GitHub Releases page](https://github.com/CHAKCAAD/AETHONE/releases/latest). Download **one file** for your device; if unsure, take **arm64-v8a** for a phone and **x64** for a PC.

#### 📱 Android 7+ — stable

| File | For |
| --- | --- |
| [`aethone-1.0.6-arm64-v8a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-arm64-v8a.apk) ⭐ | **Recommended** — most modern 64-bit phones |
| [`aethone-1.0.6-armeabi-v7a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-armeabi-v7a.apk) | Older 32-bit phones (if arm64 will not install) |
| [`aethone-1.0.6-x86_64.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-x86_64.apk) | Android emulators, some Intel tablets, Chromebooks |

Checksums: `SHA256SUMS-android.txt`

> **Updating:** 1.0.6 is signed with the same key as 1.0.4 and 1.0.5, so it **installs directly over 1.0.5 and 1.0.4** and keeps your settings. 1.0.5 has no in-app updater, so install 1.0.6 by hand once; after that, new versions arrive via **Settings › Updates**. If you are on 1.0.3 or earlier (old key), you still need to uninstall and reinstall once:
>
> 1. Export your settings in the app. Versions 1.0.3 and earlier do not have export; in that case, write down the settings you need.
> 2. Uninstall the old version.
> 3. Install 1.0.6.
> 4. Import the settings file (Family Shield → Settings → Import settings) and restart the app.
>
> Full guide: [docs/settings-migration.md](docs/settings-migration.md). The signing certificate SHA-256 is published in the release notes; verify it before installing.

#### 💻 Windows 10 (1809+) / 11 — ⚠️ experimental

| File | For |
| --- | --- |
| [`aethone-1.0.6-windows-x64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-x64-setup.exe) | Most PCs with an Intel or AMD processor |
| [`aethone-1.0.6-windows-arm64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-arm64-setup.exe) | Windows on ARM PCs (for example, Snapdragon) |

Checksums: `SHA256SUMS.txt` (x64) and `SHA256SUMS-arm64.txt` (ARM64).

> ⚠️ **Windows is experimental:** it is not stable yet and known issues may exist. The installer is not code-signed, so Windows SmartScreen may show a warning (More info → Run anyway). Installation requires administrator rights, and there is no in-app update on Windows. Please report problems, with the core log, in the Telegram channel or Issues.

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

AETHONE is under active development, with Android as the primary platform; the Windows version (x64 and ARM64) has been available since 1.0.5 and is still **experimental**. Lantern is available on Android and Windows. On Android the kill switch now blocks tunneled traffic while AETHONE runs and the app shows Android's Always-on / lockdown state; IPv6 is blocked for tunneled apps unless Family Shield carries it through the tunnel. Real-device leak testing is still pending. See the [Feature Matrix](docs/FEATURE_MATRIX.md) for per-feature status.

To report an issue, share the error text and core log (Settings → Core log) in the [Telegram channel](https://t.me/AETHONE) or open an [issue](https://github.com/CHAKCAAD/AETHONE/issues).

### Acknowledgements

Thanks to CluvexStudio for Aether, Noisemux for Zeptun, the Lantern team for Radiance, and the maintainers of Psiphon, Lyrebird, and MSN-GUARD. AETHONE builds on the work of these open-source projects.

### License

AETHONE is released under the **GNU AGPL-3.0** license. Third-party components retain their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and the [licenses](licenses/) directory.

---

<a id="russian"></a>
## Русский

AETHONE объединяет несколько технологий и сетевых движков в едином интерфейсе. Выберите протокол и выходную локацию, подключитесь — остальным займётся AETHONE.

### Что нового в версии 1.0.6

- **Новая гибридная маршрутизация:** для каждого гибридного протокола (Psiphon поверх WARP, WARP поверх Psiphon, Tor поверх WARP, WARP поверх Tor) все приложения идут по **основному маршруту**, а вы выбираете только приложения для **второго маршрута**. Карта маршрутов, быстрое переключение протоколов, новый выбор приложений; неактивный протокол можно настроить заранее. **Настройки › Маршрутизация › Гибридная маршрутизация** (только в режиме туннеля).
- **Обновление внутри приложения (Android):** **Настройки › Обновления** — загрузка с докачкой, проверка SHA-256 и подписи перед установкой, установка с вашим подтверждением. Начиная с 1.0.6 новые версии приходят прямо в приложение.
- **Умный менеджер трафика:** лимиты трафика для каждого приложения (день, неделя, месяц, расчётный период или свои даты) для мобильной сети, Wi-Fi или роуминга, с своевременными уведомлениями и режимами «только уведомить» или «блокировать в туннеле».
- **Новый умный Auto:** учится на каждой сети, сначала подключает лучший вариант и сам восстанавливает соединение после короткого обрыва.
- **Сканер SNI:** свои SNI, реальное сканирование, «Проверить все домены» и «Выбрать топ-6».
- **Обновлённый профиль маршрутизации для Ирана:** IP-диапазоны Ирана (IPv4 + IPv6) и около 57 тыс. иранских доменов идут напрямую, с более быстрым сопоставлением.
- Меньший расход батареи, более плавное колесо локаций и более точная статистика трафика.

Версия для Windows (x64 и ARM64) в этом выпуске остаётся **экспериментальной**.

### Протоколы и возможности

| Раздел | Поддерживаемые варианты |
| --- | --- |
| **Основные протоколы** | MASQUE, WireGuard (WARP), GOOL, GOOL Classic, MIM и Lantern |
| **Tor и Psiphon** | Автономный режим, цепочка через WARP и обратный режим |
| **Гибридная маршрутизация** | По протоколу: все приложения по основному маршруту, выбранные — по второму; плюс правила по точному домену, маске домена и IP/CIDR |
| **Туннель или прокси** | VPN для всего устройства или локальный SOCKS5-прокси; туннелирование выбранных приложений или исключение приложений |
| **Маршрутизация по странам** | Прямой маршрут для внутреннего трафика Ирана, Туркменистана, России и Китая |
| **Настройки ядра** | Фрагментация TLS, HTTP/2, QUIC v2, TLS-отпечатки, ECH и настройки сканирования |
| **Быстрый доступ** | Виджет главного экрана, плитка быстрых настроек и уведомление с кнопкой отключения |
| **Языки приложения** | Персидский, английский, русский, китайский и туркменский |

### Загрузка и установка

Все файлы доступны на [странице релизов GitHub](https://github.com/CHAKCAAD/AETHONE/releases/latest). Скачайте **один файл** для своего устройства; если не уверены, берите **arm64-v8a** для телефона и **x64** для ПК.

#### 📱 Android 7+ — стабильная версия

| Файл | Для чего |
| --- | --- |
| [`aethone-1.0.6-arm64-v8a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-arm64-v8a.apk) ⭐ | **Рекомендуется** — большинство современных 64-битных телефонов |
| [`aethone-1.0.6-armeabi-v7a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-armeabi-v7a.apk) | Старые 32-битные телефоны (если arm64 не устанавливается) |
| [`aethone-1.0.6-x86_64.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-x86_64.apk) | Эмуляторы Android, некоторые планшеты Intel, Chromebook |

Контрольные суммы: `SHA256SUMS-android.txt`

> **Обновление:** 1.0.6 подписан тем же ключом, что и 1.0.4 и 1.0.5, поэтому **устанавливается поверх 1.0.5 и 1.0.4** с сохранением настроек. В 1.0.5 нет обновления внутри приложения, поэтому один раз установите 1.0.6 вручную; дальше новые версии приходят через **Настройки › Обновления**. Если у вас 1.0.3 или более ранняя версия (старый ключ), один раз понадобится удалить и переустановить приложение:
>
> 1. Экспортируйте настройки в приложении. В версиях 1.0.3 и ниже экспорта нет — в этом случае запишите нужные настройки.
> 2. Удалите старую версию.
> 3. Установите 1.0.6.
> 4. Импортируйте файл настроек (Семейный щит → Настройки → Импорт настроек) и перезапустите приложение.
>
> Подробное руководство: [docs/settings-migration.md](docs/settings-migration.md). SHA-256 сертификата подписи публикуется в примечаниях к выпуску; проверьте его перед установкой.

#### 💻 Windows 10 (1809+) / 11 — ⚠️ экспериментальная

| Файл | Для чего |
| --- | --- |
| [`aethone-1.0.6-windows-x64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-x64-setup.exe) | Большинство ПК с процессором Intel или AMD |
| [`aethone-1.0.6-windows-arm64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-arm64-setup.exe) | ПК на Windows с процессором ARM (например, Snapdragon) |

Контрольные суммы: `SHA256SUMS.txt` (x64) и `SHA256SUMS-arm64.txt` (ARM64).

> ⚠️ **Версия для Windows экспериментальная:** она пока не стабильна, возможны известные проблемы. Установщик не подписан цифровой подписью, поэтому Windows SmartScreen может показать предупреждение (More info → Run anyway). Нужны права администратора; обновления внутри приложения на Windows нет. Пожалуйста, сообщайте о проблемах вместе с журналом ядра в Telegram-канале или в Issues.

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

AETHONE продолжает активно развиваться; основная платформа — Android, а версия для Windows (x64 и ARM64) доступна начиная с 1.0.5 и пока остаётся **экспериментальной**. Lantern доступен в версиях для Android и Windows. На Android Kill Switch теперь блокирует трафик туннелируемых приложений, пока AETHONE работает, а приложение показывает состояние постоянной VPN / блокировки Android; IPv6 для туннелируемых приложений заблокирован, если только Family Shield не пропускает его через туннель. Проверка утечек на реальном устройстве ещё не проведена. Подробный статус функций см. в [матрице возможностей](docs/FEATURE_MATRIX.md).

Чтобы сообщить об ошибке, отправьте текст ошибки и журнал ядра (Настройки → Core log) в [Telegram-канал](https://t.me/AETHONE) или создайте [issue](https://github.com/CHAKCAAD/AETHONE/issues).

### Благодарности

Благодарим CluvexStudio за Aether, Noisemux за Zeptun, команду Lantern за Radiance, а также сопровождающих Psiphon, Lyrebird и MSN-GUARD. AETHONE создан на основе работы этих проектов с открытым исходным кодом.

### Лицензия

AETHONE распространяется по лицензии **GNU AGPL-3.0**. Сторонние компоненты сохраняют собственные лицензии; подробности находятся в [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) и каталоге [licenses](licenses/).

---

<a id="chinese"></a>
## 简体中文

AETHONE 将多种网络连接技术和核心整合在统一、简洁的界面中。选择协议和出口位置，然后连接；其余工作交给 AETHONE。

### 1.0.6 版本更新

- **全新混合路由：** 针对每种混合协议（WARP 上的 Psiphon、Psiphon 上的 WARP、WARP 上的 Tor、Tor 上的 WARP），所有应用都走该协议的**主路由**，你只需选择走**第二路由**的应用。路由图、快速切换协议、新的应用选择器，未启用的协议也可以提前配置。**设置 › 路由 › 混合路由**（仅隧道模式）。
- **应用内更新（Android）：** **设置 › 更新** —— 支持断点续传，安装前校验 SHA-256 和签名证书，由系统安装程序请你确认。从 1.0.6 起，新版本可直接在应用内获取。
- **智能流量管理：** 为每个应用设置流量上限（每日、每周、每月、账单周期或自定义日期），可分别针对移动网络、Wi-Fi 或漫游，及时提醒，可选“仅提醒”或“在隧道中拦截”。
- **全新智能 Auto：** 按网络学习，优先连接最佳选项，短暂断线后自动恢复。
- **SNI 扫描器：** 自定义 SNI、真实扫描、“扫描全部域名”和“选择前 6 名”。
- **更新的伊朗路由配置：** 伊朗 IP 段（IPv4 + IPv6）和约 5.7 万个伊朗域名直连，匹配更快。
- 更省电、首页位置滚轮更流畅、流量统计更准确。

本版本中 Windows 版本（x64 和 ARM64）仍为**实验性**。

### 协议与功能

| 类别 | 支持的选项 |
| --- | --- |
| **核心协议** | MASQUE、WireGuard（WARP）、GOOL、GOOL Classic、MIM 和 Lantern |
| **Tor 与 Psiphon** | 独立模式、通过 WARP 的链式模式和反向模式 |
| **混合路由** | 按协议：所有应用走主路由，所选应用走第二路由；另有精确域名、通配符域名和 IP/CIDR 规则 |
| **隧道或代理** | 全设备 VPN 或本地 SOCKS5 代理；仅隧道传输指定应用，或排除指定应用 |
| **国家路由** | 伊朗、土库曼斯坦、俄罗斯和中国的本地流量可直接路由 |
| **核心设置** | TLS 分片、HTTP/2、QUIC v2、TLS 指纹、ECH 和扫描设置 |
| **快捷访问** | 主屏幕小组件、快捷设置磁贴，以及带断开按钮的通知 |
| **应用语言** | 波斯语、英语、俄语、中文和土库曼语 |

### 下载与安装

所有文件均可在 [GitHub Releases 页面](https://github.com/CHAKCAAD/AETHONE/releases/latest) 获取。请根据设备**只下载一个文件**；不确定时，手机选 **arm64-v8a**，电脑选 **x64**。

#### 📱 Android 7+ —— 稳定版

| 文件 | 适用于 |
| --- | --- |
| [`aethone-1.0.6-arm64-v8a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-arm64-v8a.apk) ⭐ | **推荐** —— 大多数现代 64 位手机 |
| [`aethone-1.0.6-armeabi-v7a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-armeabi-v7a.apk) | 较旧的 32 位手机（arm64 无法安装时） |
| [`aethone-1.0.6-x86_64.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-x86_64.apk) | Android 模拟器、部分 Intel 平板、Chromebook |

校验和：`SHA256SUMS-android.txt`

> **更新说明：** 1.0.6 使用与 1.0.4、1.0.5 相同的签名密钥，因此可以**直接覆盖 1.0.5 和 1.0.4 安装**，并保留你的设置。1.0.5 没有应用内更新，请手动安装一次 1.0.6；之后新版本可通过 **设置 › 更新** 获取。如果你使用的是 1.0.3 或更早版本（旧密钥），仍需卸载后重新安装一次：
>
> 1. 在应用中导出设置。1.0.3 及更早版本没有导出功能，请先记下需要的设置。
> 2. 卸载旧版本。
> 3. 安装 1.0.6。
> 4. 导入设置文件（家庭防护 → 设置 → 导入设置），然后重新启动应用。
>
> 完整指南：[docs/settings-migration.md](docs/settings-migration.md)。签名证书的 SHA-256 会在发布说明中公布，安装前请核对。

#### 💻 Windows 10（1809+）/ 11 —— ⚠️ 实验性

| 文件 | 适用于 |
| --- | --- |
| [`aethone-1.0.6-windows-x64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-x64-setup.exe) | 大多数使用 Intel 或 AMD 处理器的电脑 |
| [`aethone-1.0.6-windows-arm64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-arm64-setup.exe) | ARM 处理器的 Windows 电脑（例如 Snapdragon） |

校验和：`SHA256SUMS.txt`（x64）和 `SHA256SUMS-arm64.txt`（ARM64）。

> ⚠️ **Windows 版本为实验性：** 尚未稳定，可能存在已知问题。安装程序未经代码签名，Windows SmartScreen 可能会显示警告（More info → Run anyway）。安装需要管理员权限，Windows 版没有应用内更新。如遇问题，请附上核心日志发送至 Telegram 频道或在 Issues 中提交。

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

AETHONE 仍在积极开发中，以 Android 为主要平台；Windows 版本（x64 和 ARM64）自 1.0.5 起提供，目前仍为**实验性**。Lantern 功能在 Android 和 Windows 版本中均可使用。在 Android 上，Kill Switch 现在会在 AETHONE 运行期间阻止隧道内应用的流量，应用会显示 Android 始终开启 VPN / 锁定的状态；除非家庭防护将 IPv6 经隧道传输，否则隧道内应用的 IPv6 会被屏蔽。真机泄漏测试尚未完成。各项功能的详细状态请参阅[功能矩阵](docs/FEATURE_MATRIX.md)。

如需反馈问题，请将错误信息和核心日志（设置 → Core log）发送至 [Telegram 频道](https://t.me/AETHONE)，或在 [Issues](https://github.com/CHAKCAAD/AETHONE/issues) 中提交问题。

### 致谢

感谢 CluvexStudio 提供 Aether，感谢 Noisemux 提供 Zeptun，感谢 Lantern 团队开发 Radiance，也感谢 Psiphon、Lyrebird 和 MSN-GUARD 的维护者。AETHONE 建立在这些开源项目的成果之上。

### 许可证

AETHONE 使用 **GNU AGPL-3.0** 许可证发布。第三方组件仍遵循各自的许可证，详情请参阅 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [licenses](licenses/) 目录。

---

<a id="turkmen"></a>
## Türkmençe

AETHONE birnäçe birikme tehnologiýalaryny we hereketlendirijilerini ýeke-täk, düşnükli interfeýsde birleşdirýär. Protokoly we çykış ýerini saýlaň-da birigiň — galan işleri AETHONE ýerine ýetirýär.

### 1.0.6 wersiýadaky täzelikler

- **Täzeden düzülen gibrid ugrukdyryş:** her gibrid protokol üçin (WARP üstünden Psiphon, Psiphon üstünden WARP, WARP üstünden Tor, Tor üstünden WARP) ähli programmalar protokolyň **esasy ugrundan** gidýär, siz diňe **ikinji ugurdan** gitmeli programmalary saýlaýarsyňyz. Ugur kartasy, protokollaryň arasynda çalt geçiş, täze programma saýlaýjy; işjeň däl protokoly hem öňünden sazlap bolýar. **Sazlamalar › Ugrukdyryş › Gibrid ugrukdyryş** (diňe tunel tertibinde).
- **Programmanyň içinde täzelemek (Android):** **Sazlamalar › Täzelenmeler** — dowam etdirip bolýan ýükleme, gurnamazdan öň SHA-256 we gol barlagy, gurnamak siziň tassyklamaňyz bilen. 1.0.6-dan başlap täze wersiýalar programmanyň içinde gelýär.
- **Akylly maglumat dolandyryjy:** her programma üçin trafik çägi (günlük, hepdelik, aýlyk, hasap döwri ýa-da öz seneleriňiz) mobil, Wi-Fi ýa-da rouming üçin, wagtynda duýduryş we «diňe duýdur» ýa-da «tunelde petikle».
- **Täze akylly Auto:** her tor boýunça öwrenýär, iň gowy görnüşi ilki birikdirýär we gysga kesilmeden soň özi dikeldýär.
- **SNI skaneri:** öz SNI-leriňiz, hakyky skan, «Ähli domenleri barla» we «Iň gowy 6-sy saýla».
- **Täzelenen Eýran ugrukdyryş profili:** Eýranyň IP aralyklary (IPv4 + IPv6) we takmynan 57 müň eýran domeni göni gidýär, has çalt deňeşdirme bilen.
- Batareýany az sarp etmek, has ýumşak ýerleşiş tigirjigi we has takyk trafik statistikasy.

Bu wersiýada Windows wersiýasy (x64 we ARM64) henizem **synag** tapgyrynda.

### Protokollar we mümkinçilikler

| Bölüm | Goldanylýan görnüşler |
| --- | --- |
| **Esasy protokollar** | MASQUE, WireGuard (WARP), GOOL, GOOL Classic, MIM we Lantern |
| **Tor we Psiphon** | Aýratyn işlediş, WARP arkaly zynjyrly we ters tertipler |
| **Gibrid marşrutlaşdyrma** | Protokol boýunça: ähli programmalar esasy ugurda, saýlananlar ikinji ugurda; mundan başga takyk domen, şablon domen we IP/CIDR düzgünleri |
| **Tunel ýa-da proksi** | Bütin enjam üçin VPN ýa-da ýerli SOCKS5 proksi; saýlanan programmalary tunelden geçirmek ýa-da olary aýratyn goýmak |
| **Ýurt boýunça marşrutlaşdyrma** | Eýran, Türkmenistan, Russiýa we Hytaýyň içerki traffigini göni geçirmek |
| **Ýadro sazlamalary** | TLS böleklendirmesi, HTTP/2, QUIC v2, TLS fingerprint, ECH we skanirleme sazlamalary |
| **Çalt giriş** | Baş ekran widjeti, Çalt sazlamalar plitkasy we birikmäni kesmek düwmeli bildiriş |
| **Programma dilleri** | Parsça, iňlisçe, rusça, hytaýça we türkmençe |

### Ýüklemek we gurnamak

Ähli faýllar [GitHub Releases sahypasynda](https://github.com/CHAKCAAD/AETHONE/releases/latest) ýerleşýär. Enjamyňyz üçin **diňe bir faýl** ýükläň; ynamyňyz ýok bolsa, telefon üçin **arm64-v8a**, kompýuter üçin **x64** alyň.

#### 📱 Android 7+ — durnukly

| Faýl | Kime niýetlenen |
| --- | --- |
| [`aethone-1.0.6-arm64-v8a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-arm64-v8a.apk) ⭐ | **Maslahat berilýär** — häzirki zaman 64 bitli telefonlaryň köpüsi |
| [`aethone-1.0.6-armeabi-v7a.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-armeabi-v7a.apk) | Köne 32 bitli telefonlar (arm64 gurnalmasa) |
| [`aethone-1.0.6-x86_64.apk`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-x86_64.apk) | Android emulatorlary, käbir Intel planşetleri, Chromebook |

Barlag jemleri: `SHA256SUMS-android.txt`

> **Täzelemek:** 1.0.6-a 1.0.4 we 1.0.5 bilen şol bir açar bilen gol çekildi, şonuň üçin ol **1.0.5-iň we 1.0.4-iň üstünden göni gurnalýar** we sazlamalaryňyz saklanýar. 1.0.5-de programmanyň içinde täzelemek ýok, şonuň üçin 1.0.6-ny bir gezek el bilen gurnaň; ondan soň täze wersiýalar **Sazlamalar › Täzelenmeler** arkaly gelýär. Eger sizde 1.0.3 ýa-da ondan öňki wersiýa (köne açar) bar bolsa, programmany bir gezek aýryp, täzeden gurnamaly bolarsyňyz:
>
> 1. Programmada sazlamalary eksport ediň. 1.0.3 we ondan öňki wersiýalarda eksport ýok; bu ýagdaýda gerekli sazlamalary ýazyp alyň.
> 2. Köne wersiýany aýyryň.
> 3. 1.0.6-ny gurnaň.
> 4. Sazlamalar faýlyny import ediň (Maşgala galkany → Sazlamalar → Sazlamalary import et) we programmany täzeden açyň.
>
> Doly gollanma: [docs/settings-migration.md](docs/settings-migration.md). Gol çekiş sertifikatynyň SHA-256 kody wersiýa bellikleriniň içinde çap edilýär; gurnamazdan öň barlaň.

#### 💻 Windows 10 (1809+) / 11 — ⚠️ synag

| Faýl | Kime niýetlenen |
| --- | --- |
| [`aethone-1.0.6-windows-x64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-x64-setup.exe) | Intel ýa-da AMD prosessorly kompýuterleriň köpüsi |
| [`aethone-1.0.6-windows-arm64-setup.exe`](https://github.com/CHAKCAAD/AETHONE/releases/download/v1.0.6/aethone-1.0.6-windows-arm64-setup.exe) | ARM prosessorly Windows kompýuterleri (meselem, Snapdragon) |

Barlag jemleri: `SHA256SUMS.txt` (x64) we `SHA256SUMS-arm64.txt` (ARM64).

> ⚠️ **Windows wersiýasy synag tapgyrynda:** entek durnukly däl we belli meseleler bolup biler. Gurnaýjyda sanly gol ýok, şonuň üçin Windows SmartScreen duýduryş görkezip biler (More info → Run anyway). Administrator hukuklary gerek; Windows-da programmanyň içinde täzelemek ýok. Meseleler barada ýadro žurnaly bilen bilelikde Telegram kanalyna ýa-da Issues bölümine habar beriň.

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

AETHONE işjeň ösdürilýär; esasy platforma Android bolup durýar, Windows wersiýasy (x64 we ARM64) bolsa 1.0.5-den bäri elýeterli we henizem **synag** tapgyrynda. Lantern Android we Windows wersiýalarynda elýeterlidir. On Android the kill switch now blocks tunneled traffic while AETHONE runs and the app shows Android's Always-on / lockdown state; IPv6 is blocked for tunneled apps unless Family Shield carries it through the tunnel. Real-device leak testing is still pending. Aýratyn mümkinçilikleriň ýagdaýyny [Mümkinçilikler matrisasyndan](docs/FEATURE_MATRIX.md) görüň.

Meseläni habar bermek üçin ýalňyşlygyň tekstini we ýadro žurnalyny (Sazlamalar → Core log) [Telegram kanalyna](https://t.me/AETHONE) iberiň ýa-da [Issues](https://github.com/CHAKCAAD/AETHONE/issues) bölüminde habar açyň.

### Minnetdarlyk

Aether üçin CluvexStudio-a, Zeptun üçin Noisemux-a, Radiance üçin Lantern toparyna, şeýle hem Psiphon, Lyrebird we MSN-GUARD taslamalarynyň goldaýjylaryna minnetdarlyk bildirýäris. AETHONE bu açyk çeşmeli taslamalaryň zähmetiniň esasynda döredildi.

### Lisenziýa

AETHONE **GNU AGPL-3.0** lisenziýasy bilen ýaýradylýar. Üçünji tarap komponentleri öz lisenziýalaryna eýerýär; jikme-jiklikler [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) faýlynda we [licenses](licenses/) bukjasynda ýerleşýär.
