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

### تازه‌های نسخهٔ ۱.۰.۴

- **سپر خانواده (کنترل والدین):** موتور سیاست بومی روی خود دستگاه، همراه با فهرست‌های دسته‌بندی‌شدهٔ سایت‌ها که روی دستگاه به‌روزرسانی می‌شوند و در صورت ناموفق‌بودن، خودکار دوباره تلاش می‌کنند. مدیریت پروفایل‌ها، دسته‌ها، برنامه‌ها و دامنه‌ها و مشاهدهٔ فعالیت.
- **قفل والدین:** قفل الگویی برای سپر خانواده؛ بازکردن با بیومتریک (اثرانگشت یا چهره) اختیاری است و به‌طور پیش‌فرض خاموش است.
- **تنظیمات هسته:** انتخاب‌گر SNI همراه با آزمون سلامت، استفادهٔ دوباره از نتایج اسکن و تفکیک تنظیمات به دو حالت ساده و حرفه‌ای.
- **هویت بصری تازه:** رنگ برند آبی، سیستم رنگ تأکیدی، کنترل‌های بازطراحی‌شدهٔ تنظیمات و صفحهٔ آغاز تک‌مرحله‌ای با آیکون خود برنامه.

تغییرات دیگر این نسخه:

- نمای دوم صفحهٔ اصلی (Look 2): نمایش زندهٔ مدت اتصال و موقعیت تقریبی بر اساس IP، بدون نیاز به مجوز موقعیت مکانی.
- فهرست برنامه‌های تونل همراه با آیکون واقعی هر برنامه.
- پینگ فقط یک بار و حدود ۴ ثانیه پس از اتصال اندازه‌گیری می‌شود تا مصرف داده کمتر شود؛ برای اندازه‌گیری دوباره روی آن بزنید.
- رفع مشکلات متعدد پایداری، از جمله محافظت از درگاه‌های محلی (loopback) هسته‌ها بدون اختلال در Psiphon و Lantern.

این انتشار فقط برای اندروید است. نسخهٔ ویندوز (پنجرهٔ بدون قاب، آیکون در سینی سیستم، نصب‌کنندهٔ چندزبانه، Lantern و اصلاحات مسیریابی) هنوز در حال توسعه است و در این نسخه عرضه نمی‌شود.

### دریافت و نصب

تمام فایل‌های نسخهٔ جدید در [صفحهٔ انتشارها](https://github.com/CHAKCAAD/AETHONE/releases/latest) قرار می‌گیرند.

- **اندروید ۷ به بالا:** فایل‌ها با نام `aethone-1.0.4-<abi>.apk` برای معماری‌های مختلف ارائه می‌شوند.
- `aethone-1.0.4-arm64-v8a.apk`: مناسب بیشتر گوشی‌های امروزی با پردازندهٔ ۶۴ بیتی.
- `aethone-1.0.4-armeabi-v7a.apk`: مناسب دستگاه‌های قدیمی‌تر با پردازندهٔ ۳۲ بیتی.
- `aethone-1.0.4-x86_64.apk`: مناسب شبیه‌سازهای اندروید و دستگاه‌های مبتنی بر این معماری.

> **مهم — کلید امضای جدید:** از نسخهٔ ۱.۰.۴ فایل‌های APK با کلید امضای جدیدی امضا می‌شوند، چون کلید قبلی افشا شده بود. به همین دلیل ۱.۰.۴ را **نمی‌توان به‌صورت به‌روزرسانی** روی نسخه‌های قبلی نصب کرد:
>
> 1. تنظیمات را از داخل برنامه خروجی بگیرید. نسخه‌های ۱.۰.۳ و قبل‌تر این امکان را ندارند؛ در این صورت تنظیمات مهم خود را یادداشت کنید.
> 2. نسخهٔ قدیمی را حذف کنید.
> 3. نسخهٔ ۱.۰.۴ را نصب کنید.
> 4. فایل تنظیمات را وارد کنید (سپر خانواده ← تنظیمات ← ورود تنظیمات) و برنامه را دوباره باز کنید.
>
> راهنمای کامل: [docs/settings-migration.md](docs/settings-migration.md). SHA-256 گواهی امضای جدید در یادداشت‌های انتشار منتشر می‌شود؛ پیش از نصب آن را بررسی کنید.

### هسته‌ها و وابستگی‌ها

| مؤلفه | زبان | نقش | مجوز |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) | Rust | هستهٔ اصلی اتصال؛ شامل MASQUE، WireGuard، GOOL، MIM، Tor و Psiphon | AGPL-3.0 |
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

توسعهٔ ایتن ادامه دارد و اندروید پلتفرم اصلی نسخهٔ فعلی است. پشتیبانی Lantern در نسخهٔ اندروید ارائه می‌شود. کیل‌سوئیچ در سطح سیستم‌عامل و پشتیبانی IPv6 در تونل اندروید هنوز کامل نشده‌اند. وضعیت جزئی قابلیت‌ها در [ماتریس امکانات](docs/FEATURE_MATRIX.md) ثبت شده است.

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

### What's new in 1.0.4

- **Family Shield (parental control):** a native on-device policy engine with category site lists that update on the device and retry automatically when an update fails. Manage profiles, categories, apps, and domains, and review activity.
- **Parent lock:** a pattern lock for Family Shield; biometric unlock (fingerprint or face) is optional and off by default.
- **Core settings:** SNI picker with a health test, reuse of previous scan results, and a split between simple and expert settings.
- **New look:** blue brand identity, an accent color system, redesigned settings controls, and a single-stage splash screen with the app icon.

Also in this release:

- Home Look 2: live connection duration and an approximate IP-based location — no location permission needed.
- Per-app tunnel list with each app's real icon.
- Ping is measured once, about 4 seconds after connecting, to save data; tap it to measure again.
- Many stability fixes, including loopback protection for the cores' local ports without breaking Psiphon or Lantern.

This release is Android only. The Windows version (frameless window, system tray, multilingual installer, Lantern, routing fixes) is still in progress and is not part of this release.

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

- **Android 7 and later:** APKs are named `aethone-1.0.4-<abi>.apk`, one per processor architecture.
- `aethone-1.0.4-arm64-v8a.apk`: recommended for most modern 64-bit Android phones.
- `aethone-1.0.4-armeabi-v7a.apk`: for older 32-bit devices.
- `aethone-1.0.4-x86_64.apk`: for Android emulators and devices using this architecture.

> **Important — new signing key:** starting with 1.0.4, APKs are signed with a new release key because the old key was exposed. 1.0.4 therefore **cannot be installed as an update** over older versions:
>
> 1. Export your settings in the app. Versions 1.0.3 and earlier do not have export; in that case, write down the settings you need.
> 2. Uninstall the old version.
> 3. Install 1.0.4.
> 4. Import the settings file (Family Shield → Settings → Import settings) and restart the app.
>
> Full guide: [docs/settings-migration.md](docs/settings-migration.md). The new signing certificate SHA-256 is published in the release notes; verify it before installing.

### Cores and dependencies

| Component | Language | Role | License |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) | Rust | Main connectivity engine: MASQUE, WireGuard, GOOL, MIM, Tor, and Psiphon | AGPL-3.0 |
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

AETHONE is under active development, with Android as the primary platform for the current release. Lantern is available in the Android version. The OS-level kill switch and IPv6 support in the Android tunnel are not complete yet. See the [Feature Matrix](docs/FEATURE_MATRIX.md) for per-feature status.

To report an issue, share the error text and core log (Settings → Core log) in the [Telegram channel](https://t.me/AETHONE) or open an [issue](https://github.com/CHAKCAAD/AETHONE/issues).

### Acknowledgements

Thanks to CluvexStudio for Aether, Noisemux for Zeptun, the Lantern team for Radiance, and the maintainers of Psiphon, Lyrebird, and MSN-GUARD. AETHONE builds on the work of these open-source projects.

### License

AETHONE is released under the **GNU AGPL-3.0** license. Third-party components retain their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and the [licenses](licenses/) directory.

---

<a id="russian"></a>
## Русский

AETHONE объединяет несколько технологий и сетевых движков в едином интерфейсе. Выберите протокол и выходную локацию, подключитесь — остальным займётся AETHONE.

### Что нового в версии 1.0.4

- **Семейный щит (родительский контроль):** встроенный движок политик, работающий прямо на устройстве, со списками сайтов по категориям, которые обновляются на устройстве и автоматически повторяют попытку при сбое. Управление профилями, категориями, приложениями и доменами, просмотр активности.
- **Родительская блокировка:** графический ключ для Семейного щита; разблокировка по биометрии (отпечаток или лицо) необязательна и по умолчанию выключена.
- **Настройки ядра:** выбор SNI с проверкой работоспособности, повторное использование результатов сканирования и разделение настроек на простой и экспертный режимы.
- **Новый облик:** синий фирменный стиль, система акцентных цветов, обновлённые элементы управления в настройках и одноэтапная заставка с иконкой приложения.

Также в этом выпуске:

- Вид 2 главного экрана (Look 2): длительность подключения в реальном времени и приблизительное местоположение по IP — разрешение на геолокацию больше не требуется.
- Список приложений для туннеля с настоящими иконками приложений.
- Пинг измеряется один раз, примерно через 4 секунды после подключения, чтобы экономить трафик; нажмите на него, чтобы измерить снова.
- Множество исправлений стабильности, в том числе защита локальных портов (loopback) ядер без нарушения работы Psiphon и Lantern.

Этот выпуск предназначен только для Android. Версия для Windows (окно без рамки, значок в системном трее, многоязычный установщик, Lantern, исправления маршрутизации) ещё в разработке и в этот выпуск не входит.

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

- **Android 7 и новее:** APK называются `aethone-1.0.4-<abi>.apk`, по одному на каждую архитектуру процессора.
- `aethone-1.0.4-arm64-v8a.apk`: рекомендуется для большинства современных 64-битных телефонов.
- `aethone-1.0.4-armeabi-v7a.apk`: для старых 32-битных устройств.
- `aethone-1.0.4-x86_64.apk`: для эмуляторов Android и устройств с этой архитектурой.

> **Важно — новый ключ подписи:** начиная с 1.0.4, APK подписываются новым ключом, так как старый ключ был раскрыт. Поэтому 1.0.4 **нельзя установить как обновление** поверх предыдущих версий:
>
> 1. Экспортируйте настройки в приложении. В версиях 1.0.3 и ниже экспорта нет — в этом случае запишите нужные настройки.
> 2. Удалите старую версию.
> 3. Установите 1.0.4.
> 4. Импортируйте файл настроек (Семейный щит → Настройки → Импорт настроек) и перезапустите приложение.
>
> Подробное руководство: [docs/settings-migration.md](docs/settings-migration.md). SHA-256 нового сертификата подписи публикуется в примечаниях к выпуску; проверьте его перед установкой.

### Ядра и зависимости

| Компонент | Язык | Назначение | Лицензия |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) | Rust | Основной сетевой движок: MASQUE, WireGuard, GOOL, MIM, Tor и Psiphon | AGPL-3.0 |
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

AETHONE продолжает активно развиваться; основной платформой текущего выпуска является Android. Lantern доступен в версии для Android. Системный Kill Switch и поддержка IPv6 в Android-туннеле пока не завершены. Подробный статус функций см. в [матрице возможностей](docs/FEATURE_MATRIX.md).

Чтобы сообщить об ошибке, отправьте текст ошибки и журнал ядра (Настройки → Core log) в [Telegram-канал](https://t.me/AETHONE) или создайте [issue](https://github.com/CHAKCAAD/AETHONE/issues).

### Благодарности

Благодарим CluvexStudio за Aether, Noisemux за Zeptun, команду Lantern за Radiance, а также сопровождающих Psiphon, Lyrebird и MSN-GUARD. AETHONE создан на основе работы этих проектов с открытым исходным кодом.

### Лицензия

AETHONE распространяется по лицензии **GNU AGPL-3.0**. Сторонние компоненты сохраняют собственные лицензии; подробности находятся в [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) и каталоге [licenses](licenses/).

---

<a id="chinese"></a>
## 简体中文

AETHONE 将多种网络连接技术和核心整合在统一、简洁的界面中。选择协议和出口位置，然后连接；其余工作交给 AETHONE。

### 1.0.4 版本更新

- **家庭防护（家长控制）：** 在设备本地运行的原生策略引擎，配有按类别划分的网站列表；列表在设备上更新，更新失败时会自动重试。可管理配置文件、类别、应用和域名，并查看活动记录。
- **家长锁：** 为家庭防护提供图案锁；生物识别解锁（指纹或面部）为可选项，默认关闭。
- **核心设置：** 带健康测试的 SNI 选择器、复用已有扫描结果，并将设置分为简单模式和专家模式。
- **全新视觉：** 蓝色品牌形象、强调色系统、重新设计的设置控件，以及使用应用图标的单阶段启动画面。

本版本的其他改进：

- 主页外观 2（Look 2）：实时显示连接时长，并基于 IP 显示大致位置，无需位置权限。
- 应用隧道列表显示每个应用的真实图标。
- 连接后约 4 秒仅测量一次延迟，以节省流量；点按即可重新测量。
- 大量稳定性修复，包括保护各核心的本地回环（loopback）端口，同时不影响 Psiphon 和 Lantern。

本版本仅面向 Android。Windows 版本（无边框窗口、系统托盘、多语言安装程序、Lantern、路由修复）仍在开发中，不包含在本次发布中。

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

- **Android 7 及更高版本：** APK 文件名为 `aethone-1.0.4-<abi>.apk`，每种处理器架构一个。
- `aethone-1.0.4-arm64-v8a.apk`：推荐大多数现代 64 位 Android 手机使用。
- `aethone-1.0.4-armeabi-v7a.apk`：适用于较旧的 32 位设备。
- `aethone-1.0.4-x86_64.apk`：适用于 Android 模拟器及采用该架构的设备。

> **重要——新的签名密钥：** 由于旧密钥已经泄露，从 1.0.4 起 APK 使用新的发布密钥签名。因此 1.0.4 **无法作为更新**直接覆盖安装旧版本：
>
> 1. 在应用中导出设置。1.0.3 及更早版本没有导出功能，请先记下需要的设置。
> 2. 卸载旧版本。
> 3. 安装 1.0.4。
> 4. 导入设置文件（家庭防护 → 设置 → 导入设置），然后重新启动应用。
>
> 完整指南：[docs/settings-migration.md](docs/settings-migration.md)。新签名证书的 SHA-256 会在发布说明中公布，安装前请核对。

### 核心组件与依赖

| 组件 | 语言 | 作用 | 许可证 |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) | Rust | 核心连接引擎：MASQUE、WireGuard、GOOL、MIM、Tor 和 Psiphon | AGPL-3.0 |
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

AETHONE 仍在积极开发中，当前版本以 Android 为主要平台。Lantern 功能在 Android 版本中提供。系统级 Kill Switch 和 Android 隧道中的 IPv6 支持尚未完成。各项功能的详细状态请参阅[功能矩阵](docs/FEATURE_MATRIX.md)。

如需反馈问题，请将错误信息和核心日志（设置 → Core log）发送至 [Telegram 频道](https://t.me/AETHONE)，或在 [Issues](https://github.com/CHAKCAAD/AETHONE/issues) 中提交问题。

### 致谢

感谢 CluvexStudio 提供 Aether，感谢 Noisemux 提供 Zeptun，感谢 Lantern 团队开发 Radiance，也感谢 Psiphon、Lyrebird 和 MSN-GUARD 的维护者。AETHONE 建立在这些开源项目的成果之上。

### 许可证

AETHONE 使用 **GNU AGPL-3.0** 许可证发布。第三方组件仍遵循各自的许可证，详情请参阅 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [licenses](licenses/) 目录。

---

<a id="turkmen"></a>
## Türkmençe

AETHONE birnäçe birikme tehnologiýalaryny we hereketlendirijilerini ýeke-täk, düşnükli interfeýsde birleşdirýär. Protokoly we çykış ýerini saýlaň-da birigiň — galan işleri AETHONE ýerine ýetirýär.

### 1.0.4 wersiýadaky täzelikler

- **Maşgala galkany (ene-ata gözegçiligi):** enjamyň özünde işleýän ýerli syýasat hereketlendirijisi; kategoriýalar boýunça saýt sanawlary enjamda täzelenýär we täzelenme şowsuz bolanda awtomatik gaýtadan synanyşýar. Profilleri, kategoriýalary, programmalary we domenleri dolandyrmak, işjeňligi görmek.
- **Ene-ata gulpy:** Maşgala galkany üçin nagyş gulpy; biometrik (barmak yzy ýa-da ýüz) bilen açmak islege bagly we deslapky ýagdaýda öçük.
- **Ýadro sazlamalary:** saglyk synagy bilen SNI saýlaýjy, öňki skanirleme netijelerini gaýtadan ulanmak we sazlamalary ýönekeý hem-de hünärmen tertiplerine bölmek.
- **Täze keşp:** gök brend stili, aksent reňk ulgamy, täzeden işlenen sazlama dolandyryjylary we programmanyň öz nyşany bilen bir basgançakly açylyş ekrany.

Bu wersiýadaky beýleki üýtgeşmeler:

- Baş ekranyň 2-nji görnüşi (Look 2): birikmäniň dowamlylygy göni görkezilýär we ýerleşiş IP boýunça takmynan kesgitlenýär — ýerleşiş rugsady gerek däl.
- Tunel üçin programmalar sanawy her programmanyň hakyky nyşany bilen.
- Trafigi tygşytlamak üçin ping birigenden takmynan 4 sekunt soň diňe bir gezek ölçelýär; täzeden ölçemek üçin oňa basyň.
- Durnuklylyk boýunça köp düzedişler, şol sanda Psiphon we Lantern-iň işine päsgel bermezden ýadrolaryň ýerli (loopback) portlaryny goramak.

Bu wersiýa diňe Android üçin. Windows wersiýasy (çarçuwasyz penjire, ulgam ýaýlasyndaky nyşan, köp dilli gurnaýjy, Lantern, marşrutlaşdyrma düzedişleri) entek işlenip düzülýär we bu wersiýa girmeýär.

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

- **Android 7 we ondan täze:** APK faýllary `aethone-1.0.4-<abi>.apk` görnüşinde atlandyrylýar, her prosessor arhitekturasy üçin biri.
- `aethone-1.0.4-arm64-v8a.apk`: häzirki zaman 64 bitli Android telefonlarynyň köpüsi üçin maslahat berilýär.
- `aethone-1.0.4-armeabi-v7a.apk`: köne 32 bitli enjamlar üçin.
- `aethone-1.0.4-x86_64.apk`: Android emulatorlary we şu arhitekturany ulanýan enjamlar üçin.

> **Möhüm — täze gol çekiş açary:** köne açar paş bolandygy sebäpli, 1.0.4-den başlap APK faýllaryna täze açar bilen gol çekilýär. Şonuň üçin 1.0.4-i öňki wersiýalaryň üstünden **täzelenme hökmünde gurnap bolmaýar**:
>
> 1. Programmada sazlamalary eksport ediň. 1.0.3 we ondan öňki wersiýalarda eksport ýok; bu ýagdaýda gerekli sazlamalary ýazyp alyň.
> 2. Köne wersiýany aýyryň.
> 3. 1.0.4-i gurnaň.
> 4. Sazlamalar faýlyny import ediň (Maşgala galkany → Sazlamalar → Sazlamalary import et) we programmany täzeden açyň.
>
> Doly gollanma: [docs/settings-migration.md](docs/settings-migration.md). Täze gol çekiş sertifikatynyň SHA-256 kody wersiýa bellikleriniň içinde çap edilýär; gurnamazdan öň barlaň.

### Ýadrolar we garaşlylyklar

| Komponent | Dil | Wezipesi | Lisenziýa |
| --- | --- | --- | --- |
| [Aether](https://github.com/CluvexStudio/Aether) | Rust | Esasy birikme hereketlendirijisi: MASQUE, WireGuard, GOOL, MIM, Tor we Psiphon | AGPL-3.0 |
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

AETHONE işjeň ösdürilýär; häzirki wersiýanyň esasy platformasy Android bolup durýar. Lantern Android wersiýasynda elýeterlidir. Operasion ulgam derejesindäki Kill Switch we Android tunelindäki IPv6 goldawy entek doly taýýar däl. Aýratyn mümkinçilikleriň ýagdaýyny [Mümkinçilikler matrisasyndan](docs/FEATURE_MATRIX.md) görüň.

Meseläni habar bermek üçin ýalňyşlygyň tekstini we ýadro žurnalyny (Sazlamalar → Core log) [Telegram kanalyna](https://t.me/AETHONE) iberiň ýa-da [Issues](https://github.com/CHAKCAAD/AETHONE/issues) bölüminde habar açyň.

### Minnetdarlyk

Aether üçin CluvexStudio-a, Zeptun üçin Noisemux-a, Radiance üçin Lantern toparyna, şeýle hem Psiphon, Lyrebird we MSN-GUARD taslamalarynyň goldaýjylaryna minnetdarlyk bildirýäris. AETHONE bu açyk çeşmeli taslamalaryň zähmetiniň esasynda döredildi.

### Lisenziýa

AETHONE **GNU AGPL-3.0** lisenziýasy bilen ýaýradylýar. Üçünji tarap komponentleri öz lisenziýalaryna eýerýär; jikme-jiklikler [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) faýlynda we [licenses](licenses/) bukjasynda ýerleşýär.
