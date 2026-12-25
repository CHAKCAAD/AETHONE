/// Smart Data Manager — the Windows «Quotas» view (S3.5).
///
/// A desktop page, not the Android screen: one status strip that says what
/// AETHONE can really do right now (enforcement, data quality, path,
/// coverage), the usage of the period with its quality, the limits as live
/// cards with the reason behind every decision, the enforcement switches
/// (all OFF by default) and the recent history. Every figure keeps the
/// quality the native side gave it: «at least» stays «at least», an
/// unmeasured rule says so and is never shown as 0.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../analytics/traffic_client.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/visible_periodic.dart';
import '../../datamanager/sdm_win_client.dart';
import '../../datamanager/sdm_win_input.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import '../settings/add_app_button.dart';
import '../settings/app_icon_image.dart';
import '../../connection/app_catalog.dart';
import '../../connection/app_tunnel.dart';
import '../analytics/traffic_analytics_page.dart' show AppIconBox;
import '../../core/app_message.dart';

class WinQuotaView extends StatefulWidget {
  const WinQuotaView({super.key, this.client});

  final SdmWinClient? client;

  @override
  State<WinQuotaView> createState() => _WinQuotaViewState();
}

// ---- strings (en / fa / ru / zh / tk) ---------------------------------------------------------
class _S {
  _S(this.code);

  /// the active language (fa / en / ru / zh / tk; anything else = en)
  final String code;
  bool get fa => code == 'fa';
  int get _i => switch (code) {
    'fa' => 1,
    'ru' => 2,
    'zh' => 3,
    'tk' => 4,
    _ => 0,
  };
  static _S of(BuildContext c) =>
      _S(Localizations.maybeLocaleOf(c)?.languageCode ?? 'en');

  /// S3.11 item 11 — every wording carries all five languages
  @visibleForTesting
  static Map<String, List<String>> get tables => {
    ..._t,
    for (final e in _r.entries) 'reason.${e.key}': e.value,
  };

  static const _t = <String, List<String>>{
    'status': [
      'What AETHONE can do now',
      'وضعیت فعلی اعمال سهمیه',
      'Что AETHONE может сейчас',
      'AETHONE 当前能做什么',
      'AETHONE häzir näme edip bilýär',
    ],
    'enfOff': [
      'Enforcement off — limits only warn («would block»)',
      'اعمال خاموش — فقط هشدار («مسدود می‌شد»)',
      'Применение выключено — лимиты только предупреждают («заблокировал бы»)',
      '执行已关闭——限额仅发出警告（“本会阻止”）',
      'Berjaý etmek öçük — çäkler diňe duýdurýar («petiklärdi»)',
    ],
    // S3.6: what the engine really does, never the switch alone
    'enfIdle': [
      'Enforcement on — no Block limit to enforce',
      'اعمال روشن — سهمیهٔ مسدودکننده‌ای نیست',
      'Применение включено — нет лимита с блокировкой',
      '执行已开启——没有需要执行的阻止限额',
      'Berjaý etmek açyk — berjaý ediljek petikleýji çäk ýok',
    ],
    // S3.8 selective enforcement
    'enfNoScope': [
      'Enforcement on — no app is allowed to be blocked yet (choose it on its Block limit)',
      'اعمال روشن — هنوز اجازهٔ مسدودسازی هیچ برنامه‌ای داده نشده (روی سهمیهٔ مسدودکنندهٔ آن انتخاب کنید)',
      'Применение включено — ни одно приложение ещё не разрешено блокировать (выберите это в его лимите с блокировкой)',
      '执行已开启——尚未允许阻止任何应用（请在该应用的阻止限额中选择）',
      'Berjaý etmek açyk — entek hiç bir programmany petiklemäge rugsat berilmedi (muny onuň petikleýji çäginde saýlaň)',
    ],
    'scopeTile': [
      'Allow AETHONE to block this app',
      'اجازهٔ مسدودسازی این برنامه',
      'Разрешить AETHONE блокировать это приложение',
      '允许 AETHONE 阻止此应用',
      'AETHONE-a bu programmany petiklemäge rugsat ber',
    ],
    'scopeOn': [
      'When this limit is reached, new connections of this app are refused (if blocking is on below).',
      'با رسیدن به این سقف، اتصال‌های جدید این برنامه رد می‌شوند (اگر مسدودسازی در پایین روشن باشد).',
      'При достижении лимита новые подключения этого приложения отклоняются (если ниже включена блокировка).',
      '达到此限额后，此应用的新连接将被拒绝（如果下方已开启阻止）。',
      'Bu çäge ýetilende, bu programmanyň täze birikmeleri ret edilýär (aşakda petiklemek açyk bolsa).',
    ],
    'scopeOff': [
      'Off: this limit only warns. No app is ever blocked unless you allow it here.',
      'خاموش: این سهمیه فقط هشدار می‌دهد. هیچ برنامه‌ای بدون اجازهٔ شما در اینجا مسدود نمی‌شود.',
      'Выкл.: этот лимит только предупреждает. Ни одно приложение не блокируется, пока вы не разрешите это здесь.',
      '关闭：此限额仅发出警告。除非您在此允许，否则不会阻止任何应用。',
      'Öçük: bu çäk diňe duýdurýar. Siz şu ýerde rugsat bermeseňiz, hiç bir programma petiklenmeýär.',
    ],
    'edit': ['Edit', 'ویرایش', 'Изменить', '编辑', 'Üýtget'],
    'editLimit': [
      'Edit limit',
      'ویرایش سهمیه',
      'Изменить лимит',
      '编辑限额',
      'Çägi üýtget',
    ],
    'editResets': [
      'Changing the period or network starts counting again from now.',
      'تغییر دوره یا شبکه، شمارش را از همین لحظه از نو شروع می‌کند.',
      'Смена периода или сети начинает подсчёт заново с этого момента.',
      '更改周期或网络会从现在起重新计数。',
      'Döwri ýa-da tory üýtgetmek hasaby şu wagtdan täzeden başlaýar.',
    ],
    'blockNeeds': [
      'A Block limit blocks only when blocking is on (below) AND you allow it for this app on its card.',
      'سهمیهٔ مسدودکننده فقط وقتی مسدود می‌کند که مسدودسازی (پایین) روشن باشد و روی کارت همین برنامه اجازه داده باشید.',
      'Лимит с блокировкой блокирует, только если блокировка включена (ниже) И вы разрешили её для этого приложения в его карточке.',
      '阻止限额只有在下方已开启阻止，并且您在该应用卡片上允许阻止时才会生效。',
      'Petikleýji çäk diňe petiklemek açyk bolanda (aşakda) WE siz bu programma üçin onuň kartyna rugsat beren bolsaňyz petikleýär.',
    ],
    'badApp': [
      'Enter the full path of the program, e.g. C:\\Program Files\\App\\app.exe',
      'مسیر کامل برنامه را وارد کنید، مثلاً C:\\Program Files\\App\\app.exe',
      'Введите полный путь к программе, например C:\\Program Files\\App\\app.exe',
      '请输入程序的完整路径，例如 C:\\Program Files\\App\\app.exe',
      'Programmanyň doly ýoluny giriziň, meselem C:\\Program Files\\App\\app.exe',
    ],
    'badLimit': [
      'Enter a limit greater than zero.',
      'سقفی بزرگ‌تر از صفر وارد کنید.',
      'Введите лимит больше нуля.',
      '请输入大于零的限额。',
      'Noldan uly çäk giriziň.',
    ],
    // S3.11 item 1 — the Android-style editor and list
    'badBig': [
      'That limit is too large (at most 1 PB).',
      'این سقف خیلی بزرگ است (حداکثر ۱ پتابایت).',
      'Слишком большой лимит (не более 1 ПБ).',
      '限额过大（最多 1 PB）。',
      'Bu çäk gaty uly (iň köp 1 PB).',
    ],
    'howMuch': ['How much', 'چه مقدار', 'Сколько', '额度', 'Näçe'],
    'appLimits': [
      'App limits',
      'سهمیهٔ برنامه‌ها',
      'Лимиты приложений',
      '应用限额',
      'Programma çäkleri',
    ],
    'appLimitsDesc': [
      'Each limit counts one program, per period and network.',
      'هر سهمیه مصرف یک برنامه را در یک دوره و شبکه می‌شمارد.',
      'Каждый лимит считает одну программу — за период и в сети.',
      '每个限额按周期和网络统计一个程序。',
      'Her çäk bir programmany döwür we tor boýunça hasaplaýar.',
    ],
    'notifyDesc': [
      'Shows a message when the app reaches 80% and 100% of its limit (a Windows notification while AETHONE is in the tray).',
      'وقتی برنامه به ۸۰٪ و ۱۰۰٪ سقف برسد پیام نشان داده می‌شود (وقتی ایتن در سینی است، اعلان ویندوز).',
      'Показывает сообщение, когда приложение достигает 80% и 100% лимита (уведомление Windows, пока AETHONE в трее).',
      '应用达到限额的 80% 和 100% 时显示提示（AETHONE 位于托盘时显示 Windows 通知）。',
      'Programma çäginiň 80% we 100%-ine ýetende habar görkezýär (AETHONE treýdekä Windows bildirişi).',
    ],
    'program': ['Program', 'برنامه', 'Программа', '程序', 'Programma'],
    'reached': ['reached', 'رسید به', 'достигнуто', '已达到', 'ýetildi'],
    'errreserved-app': [
      'That is not a program AETHONE can count.',
      'این برنامه‌ای نیست که ایتن بتواند بشمارد.',
      'AETHONE не может учитывать это как программу.',
      '这不是 AETHONE 能统计的程序。',
      'Bu AETHONE-yň hasaplap bilýän programmasy däl.',
    ],
    'errlimit': [
      'Enter a limit greater than zero.',
      'سقفی بزرگ‌تر از صفر وارد کنید.',
      'Введите лимит больше нуля.',
      '请输入大于零的限额。',
      'Noldan uly çäk giriziň.',
    ],
    'errperiod': [
      'That period is not supported.',
      'این دوره پشتیبانی نمی‌شود.',
      'Этот период не поддерживается.',
      '不支持该周期。',
      'Bu döwür goldanylmaýar.',
    ],
    'releasedUntil': [
      'Released until',
      'آزاد تا',
      'Снято до',
      '解除至',
      'Şu wagta çenli boşadyldy',
    ],
    'endRelease': [
      'End release',
      'پایان آزادسازی',
      'Завершить снятие',
      '结束解除',
      'Boşatmany gutar',
    ],
    'qualityHelp': [
      '«at least» = AETHONE missed part of the traffic (for example while it was closed): the real use may be higher, never lower. A limit is never blocked on a guess.',
      '«دست‌کم» یعنی بخشی از ترافیک دیده نشده (مثلاً وقتی ایتن بسته بوده): مصرف واقعی ممکن است بیشتر باشد، نه کمتر. هیچ سهمیه‌ای بر اساس حدس مسدود نمی‌شود.',
      '«не менее» = AETHONE пропустил часть трафика (например, пока был закрыт): реальный расход может быть больше, но не меньше. По догадке лимит никогда не блокирует.',
      '“至少”= AETHONE 漏计了部分流量（例如在其关闭期间）：实际用量可能更高，绝不会更低。限额绝不会基于猜测而阻止。',
      '«iň az» = AETHONE traffigiň bir bölegini görmedi (meselem, ýapyk wagty): hakyky ulanyş has köp bolup biler, hiç haçan az däl. Çäk hiç haçan çaklama esasynda petiklenmeýär.',
    ],
    'gapHelp': [
      'Measuring is interrupted right now (AETHONE was closed, the network changed or the measuring service stopped). Limits only warn until it is back; a block already verified may be kept.',
      'اندازه‌گیری الان قطع است (ایتن بسته بوده، شبکه عوض شده یا سرویس اندازه‌گیری متوقف شده). تا برگشتن آن سهمیه‌ها فقط هشدار می‌دهند؛ Block تأییدشدهٔ قبلی ممکن است حفظ شود.',
      'Измерение сейчас прервано (AETHONE был закрыт, сеть сменилась или служба измерения остановилась). До восстановления лимиты только предупреждают; уже подтверждённая блокировка может сохраниться.',
      '计量当前中断（AETHONE 已关闭、网络已变化或计量服务已停止）。恢复前限额仅发出警告；已确认的阻止可能会保留。',
      'Ölçeg häzir kesildi (AETHONE ýapyldy, tor üýtgedi ýa-da ölçeg hyzmaty togtady). Ol dikelýänçä çäkler diňe duýdurýar; eýýäm tassyklanan petik saklanyp bilner.',
    ],
    'errapp': [
      'That is not a full program path.',
      'این مسیر کامل یک برنامه نیست.',
      'Это не полный путь к программе.',
      '这不是完整的程序路径。',
      'Bu programmanyň doly ýoly däl.',
    ],
    'errd5-not-approved': [
      'Not available: IPv6 per-app decisions are not approved yet.',
      'در دسترس نیست: تصمیم IPv6 به تفکیک برنامه هنوز تأیید نشده.',
      'Недоступно: решения IPv6 по приложениям ещё не одобрены.',
      '不可用：按应用决定 IPv6 尚未获批准。',
      'Elýeterli däl: IPv6 boýunça programma kararlary entek tassyklanmady.',
    ],
    'errd6-not-approved': [
      'Not available: ending open connections is not approved yet.',
      'در دسترس نیست: قطع اتصال‌های باز هنوز تأیید نشده.',
      'Недоступно: завершение открытых подключений ещё не одобрено.',
      '不可用：结束已打开的连接尚未获批准。',
      'Elýeterli däl: açyk birikmeleri gutarmak entek tassyklanmady.',
    ],
    'enfVpnOff': [
      'Enforcement on — not active: VPN off',
      'اعمال روشن — غیرفعال: VPN خاموش است',
      'Применение включено — неактивно: VPN выключен',
      '执行已开启——未生效：VPN 已关闭',
      'Berjaý etmek açyk — işjeň däl: VPN öçük',
    ],
    'enfReconnect': [
      'Enforcement on — not active yet: reconnect the VPN',
      'اعمال روشن — هنوز فعال نیست: VPN را دوباره وصل کنید',
      'Применение включено — ещё неактивно: переподключите VPN',
      '执行已开启——尚未生效：请重新连接 VPN',
      'Berjaý etmek açyk — entek işjeň däl: VPN-i täzeden birikdiriň',
    ],
    'enfTun': [
      'Enforcing (TUN): new connections of an allowed app over its limit are refused; open ones continue',
      'در حال اعمال (TUN): اتصال‌های جدید برنامهٔ مجاز عبورکرده از سقف رد می‌شوند؛ اتصال‌های باز ادامه می‌یابند',
      'Применяется (TUN): новые подключения разрешённого приложения сверх лимита отклоняются; открытые продолжают работать',
      '正在执行（TUN）：超出限额的已允许应用的新连接会被拒绝；已打开的连接继续',
      'Berjaý edilýär (TUN): rugsat berlen programmanyň çäkden geçen täze birikmeleri ret edilýär; açyklar dowam edýär',
    ],
    'enfProxy': [
      'Enforcing (System Proxy): only apps that use the system proxy; open requests continue',
      'در حال اعمال (System Proxy): فقط برنامه‌های پیرو پراکسی سیستم؛ درخواست‌های باز ادامه می‌یابند',
      'Применяется (системный прокси): только для приложений, использующих системный прокси; открытые запросы продолжаются',
      '正在执行（系统代理）：仅限使用系统代理的应用；已打开的请求继续',
      'Berjaý edilýär (ulgam proksisi): diňe ulgam proksisini ulanýan programmalar; açyk soraglar dowam edýär',
    ],
    'ownerUnknown': [
      'connections with an unknown owner were let through (never blocked)',
      'اتصال با مالک نامعلوم عبور داده شد (هرگز مسدود نمی‌شود)',
      'подключения с неизвестным владельцем пропущены (никогда не блокируются)',
      '所属未知的连接已放行（绝不阻止）',
      'eýesi näbelli birikmeler goýberildi (hiç haçan petiklenmeýär)',
    ],
    'delay': [
      'A limit is checked on measured figures, usually within a second or two of an allowed app reaching it (later while measuring is disrupted). The app can still go somewhat past its limit, and connections already open keep running — one long download can go well past it. It is never blocked on a guess.',
      'سهمیه با ارقام اندازه‌گیری‌شده بررسی می‌شود؛ معمولاً یکی دو ثانیه پس از رسیدن برنامهٔ مجاز به سقف (و دیرتر وقتی اندازه‌گیری مختل است). برنامه هنوز ممکن است کمی از سقف بگذرد و اتصال‌های باز ادامه می‌یابند — یک دانلود طولانی ممکن است خیلی بیشتر بگذرد. هیچ‌وقت بر اساس حدس مسدود نمی‌شود.',
      'Лимит проверяется по измеренным данным, обычно в течение секунды-двух после того, как разрешённое приложение его достигло (позже, если измерение нарушено). Приложение всё же может немного превысить лимит, а уже открытые подключения продолжают работать — одна долгая загрузка может превысить его заметно. По догадке блокировки не бывает.',
      '限额依据实测数据检查，通常在已允许的应用达到限额后一两秒内（计量受干扰时会更晚）。应用仍可能略微超出限额，已打开的连接会继续运行——一次长时间下载可能远超限额。绝不会基于猜测而阻止。',
      'Çäk ölçelen sanlar boýunça barlanýar, adatça rugsat berlen programma oňa ýetenden bir-iki sekuntyň içinde (ölçeg bozulanda has giç). Programma çägi birneme geçip biler, eýýäm açyk birikmeler dowam edýär — bir uzyn ýükleme ony ep-esli geçip biler. Hiç haçan çaklama esasynda petiklenmeýär.',
    ],
    'notValidated': [
      'Not available yet — awaiting validation on real Windows',
      'هنوز در دسترس نیست — در انتظار آزمون روی ویندوز واقعی',
      'Пока недоступно — ожидает проверки на реальной Windows',
      '暂不可用——等待在真实 Windows 上验证',
      'Entek elýeterli däl — hakyky Windows-da barlagy garaşýar',
    ],
    'loadFailed': [
      'Could not read the quota state from the engine',
      'خواندن وضعیت سهمیه از موتور ممکن نشد',
      'Не удалось прочитать состояние квот из движка',
      '无法从引擎读取限额状态',
      'Hereketlendirijiden çäk ýagdaýyny okap bolmady',
    ],
    'retry': ['Retry', 'تلاش دوباره', 'Повторить', '重试', 'Gaýtadan synanyş'],
    'errnot-running': [
      'The measuring service is not running — nothing was changed.',
      'سرویس اندازه‌گیری اجرا نمی‌شود — چیزی تغییر نکرد.',
      'Служба измерения не запущена — ничего не изменено.',
      '计量服务未运行——未做任何更改。',
      'Ölçeg hyzmaty işlemeýär — hiç zat üýtgedilmedi.',
    ],
    'errprotected-app': [
      'This app is protected (AETHONE or a Windows component) and cannot be blocked.',
      'این برنامه محافظت‌شده است (ایتن یا جزء ویندوز) و مسدود نمی‌شود.',
      'Это приложение защищено (AETHONE или компонент Windows) и не может быть заблокировано.',
      '此应用受保护（AETHONE 或 Windows 组件），无法阻止。',
      'Bu programma goralan (AETHONE ýa-da Windows bölegi) we petiklenip bilinmeýär.',
    ],
    'errduplicate-scope': [
      'A limit for this app, period and network already exists.',
      'برای این برنامه، دوره و شبکه قبلاً سهمیه تعریف شده است.',
      'Лимит для этого приложения, периода и сети уже существует.',
      '此应用、周期和网络的限额已存在。',
      'Bu programma, döwür we tor üçin çäk eýýäm bar.',
    ],
    'errno-such-rule': [
      'That limit no longer exists — the list was refreshed.',
      'این سهمیه دیگر وجود ندارد — فهرست به‌روز شد.',
      'Этого лимита больше нет — список обновлён.',
      '该限额已不存在——列表已刷新。',
      'Bu çäk indi ýok — sanaw täzelendi.',
    ],
    'errgrant-refused': [
      'The release could not be granted.',
      'آزادسازی پذیرفته نشد.',
      'Не удалось снять ограничение.',
      '无法授予解除。',
      'Boşatmany berip bolmady.',
    ],
    'errchannel': [
      'The engine did not answer — nothing was changed.',
      'موتور پاسخ نداد — چیزی تغییر نکرد.',
      'Движок не ответил — ничего не изменено.',
      '引擎没有响应——未做任何更改。',
      'Hereketlendiriji jogap bermedi — hiç zat üýtgedilmedi.',
    ],
    'errno-handler': [
      'This build has no quota support in its engine.',
      'موتور این نسخه از سهمیه پشتیبانی نمی‌کند.',
      'В движке этой сборки нет поддержки квот.',
      '此版本的引擎不支持限额。',
      'Bu gurluşyň hereketlendirijisinde çäk goldawy ýok.',
    ],
    'errbad-answer': [
      'The engine gave an unreadable answer — nothing is shown as done.',
      'پاسخ موتور خوانا نبود — چیزی انجام‌شده نمایش داده نمی‌شود.',
      'Движок дал нечитаемый ответ — ничего не показано как выполненное.',
      '引擎返回了无法读取的响应——不会显示为已完成。',
      'Hereketlendiriji okap bolmaýan jogap berdi — hiç zat ýerine ýetirilen ýaly görkezilmeýär.',
    ],
    'errother': [
      'The change was not applied',
      'تغییر اعمال نشد',
      'Изменение не применено',
      '更改未应用',
      'Üýtgeşme ulanylmady',
    ],
    'dataok': [
      'Measuring: complete',
      'اندازه‌گیری: کامل',
      'Измерение: полное',
      '计量：完整',
      'Ölçeg: doly',
    ],
    'datalower-bound': [
      'Measuring: partial — figures are «at least»',
      'اندازه‌گیری: ناقص — ارقام «دست‌کم» هستند',
      'Измерение: частичное — цифры «не менее»',
      '计量：部分——数值为“至少”',
      'Ölçeg: bölekleýin — sanlar «iň az»',
    ],
    'datagap': [
      'Measuring: gap',
      'اندازه‌گیری: وقفه',
      'Измерение: пробел',
      '计量：中断',
      'Ölçeg: boşluk',
    ],
    'datadegraded': [
      'History lost — no new blocks',
      'تاریخچه از دست رفته — Block جدید نه',
      'История утеряна — новых блокировок нет',
      '历史已丢失——不会新增阻止',
      'Taryh ýitdi — täze petik ýok',
    ],
    'pathtun': [
      'Mode: TUN (every app)',
      'حالت: TUN (همهٔ برنامه‌ها)',
      'Режим: TUN (все приложения)',
      '模式：TUN（所有应用）',
      'Tertip: TUN (ähli programmalar)',
    ],
    'pathproxy': [
      'Mode: System Proxy (apps that use it)',
      'حالت: System Proxy (برنامه‌های پیرو آن)',
      'Режим: системный прокси (использующие его приложения)',
      '模式：系统代理（使用它的应用）',
      'Tertip: ulgam proksisi (ony ulanýan programmalar)',
    ],
    'pathoff': [
      'VPN off — nothing enforceable',
      'VPN خاموش — اعمال ممکن نیست',
      'VPN выключен — применять нечего',
      'VPN 已关闭——无可执行内容',
      'VPN öçük — berjaý edip boljak zat ýok',
    ],
    'v6yes': [
      'IPv6 decided per app',
      'IPv6 به تفکیک برنامه',
      'IPv6 решается по приложениям',
      'IPv6 按应用决定',
      'IPv6 programma boýunça çözülýär',
    ],
    'v6no': [
      'IPv6 connections are never blocked (partial)',
      'اتصال‌های IPv6 هرگز مسدود نمی‌شوند (ناقص)',
      'Подключения IPv6 никогда не блокируются (частично)',
      'IPv6 连接绝不阻止（部分）',
      'IPv6 birikmeleri hiç haçan petiklenmeýär (bölekleýin)',
    ],
    'flowsyes': [
      'Open connections are ended',
      'اتصال‌های باز قطع می‌شوند',
      'Открытые подключения завершаются',
      '已打开的连接会被结束',
      'Açyk birikmeler gutarylýar',
    ],
    'flowsno': [
      'New connections only',
      'فقط اتصال‌های جدید',
      'Только новые подключения',
      '仅限新连接',
      'Diňe täze birikmeler',
    ],
    'lost': [
      'The quota settings file was unreadable and was set aside; limits start empty.',
      'فایل تنظیمات سهمیه خوانا نبود و کنار گذاشته شد؛ سهمیه‌ها از نو شروع می‌شوند.',
      'Файл настроек квот был нечитаем и отложен; лимиты начинаются с пустого списка.',
      '限额设置文件无法读取，已被移到一旁；限额从空白开始。',
      'Çäk sazlamalary faýly okalmady we bir gyra goýuldy; çäkler boş başlaýar.',
    ],
    'usage': ['Usage', 'مصرف', 'Расход', '用量', 'Ulanyş'],
    'day': ['Today', 'امروز', 'Сегодня', '今天', 'Şu gün'],
    'week': ['Week', 'هفته', 'Неделя', '本周', 'Hepde'],
    'month': ['Month', 'ماه', 'Месяц', '本月', 'Aý'],
    'notMeasured': [
      'Not measured',
      'اندازه‌گیری نشده',
      'Не измерено',
      '未计量',
      'Ölçelmedi',
    ],
    'atLeast': ['at least', 'دست‌کم', 'не менее', '至少', 'iň az'],
    'projection': [
      'At this pace by period end',
      'با این روند تا پایان دوره',
      'При таком темпе к концу периода',
      '按此速度到周期结束',
      'Şu depginde döwrüň ahyryna',
    ],
    'unattributed': [
      'Some bytes have no known app — shown apart, never charged to an app.',
      'بخشی از ترافیک برنامهٔ مشخصی ندارد — جدا نمایش داده می‌شود و به هیچ برنامه‌ای نسبت داده نمی‌شود.',
      'У части байтов нет известного приложения — они показаны отдельно и не засчитываются приложениям.',
      '部分字节没有已知应用——单独显示，绝不计入任何应用。',
      'Käbir baýtlaryň belli programmasy ýok — aýratyn görkezilýär, hiç bir programma hasaplanmaýar.',
    ],
    'limits': ['Limits', 'سهمیه‌ها', 'Лимиты', '限额', 'Çäkler'],
    'addLimit': [
      'Add a limit',
      'افزودن سهمیه',
      'Добавить лимит',
      '添加限额',
      'Çäk goş',
    ],
    'noLimits': [
      'No limits yet. Pick an app above or add one.',
      'هنوز سهمیه‌ای نیست. یک برنامه را از بالا انتخاب کنید.',
      'Лимитов пока нет. Выберите приложение выше или добавьте лимит.',
      '尚无限额。请在上方选择应用或添加限额。',
      'Entek çäk ýok. Ýokardan programma saýlaň ýa-da çäk goşuň.',
    ],
    'of': ['of', 'از', 'из', '/', '-dan'],
    'p15': ['+15 min', '۱۵ دقیقه', '+15 мин', '+15 分钟', '+15 min'],
    'p1h': ['+1 h', '۱ ساعت', '+1 ч', '+1 小时', '+1 sag'],
    'pday': [
      'Rest of day',
      'تا پایان روز',
      'До конца дня',
      '今天剩余时间',
      'Günüň ahyryna çenli',
    ],
    'p500': ['+500 MB', '۵۰۰ مگابایت', '+500 МБ', '+500 MB', '+500 MB'],
    'disable': ['Disable', 'غیرفعال', 'Отключить', '停用', 'Öçür'],
    'enable': ['Enable', 'فعال', 'Включить', '启用', 'Aç'],
    'delete': ['Delete', 'حذف', 'Удалить', '删除', 'Poz'],
    'advanced': [
      'Enforcement (advanced)',
      'اعمال محدودیت (پیشرفته)',
      'Применение (расширенное)',
      '执行（高级）',
      'Berjaý etmek (giňeldilen)',
    ],
    'advDesc': [
      'Off by default. Blocks only an app you allowed on its Block limit, only its new connections, only while AETHONE is connected. Turning it on is not the same as enforcing: the status above says what really runs.',
      'به‌طور پیش‌فرض خاموش. فقط برنامه‌ای که روی سهمیهٔ مسدودکننده‌اش اجازه داده‌اید، فقط اتصال‌های جدید و فقط وقتی ایتن وصل است. روشن بودن کلید یعنی اعمال واقعی نیست: نوار وضعیت بالا می‌گوید واقعاً چه اجرا می‌شود.',
      'По умолчанию выключено. Блокирует только приложение, разрешённое в его лимите с блокировкой, только его новые подключения и только пока AETHONE подключён. Включение — ещё не применение: что реально работает, показывает статус выше.',
      '默认关闭。仅阻止您在其阻止限额中允许的应用，仅阻止其新连接，且仅在 AETHONE 已连接时。开启并不等于正在执行：上方状态才说明实际运行情况。',
      'Adatça öçük. Diňe petikleýji çäginde rugsat beren programmaňyzy, diňe onuň täze birikmelerini we diňe AETHONE birikdirilen wagty petikleýär. Açmak berjaý etmek bilen birmeňzeş däl: hakykatda näme işleýändigini ýokardaky ýagdaý aýdýar.',
    ],
    'swEnforce': [
      'Block apps over their limit',
      'مسدودسازی برنامه پس از سهمیه',
      'Блокировать приложения сверх лимита',
      '阻止超出限额的应用',
      'Çäkden geçen programmalary petikle',
    ],
    'swAtLeast': [
      'Block on an «at least» figure that reached the limit',
      'Block با رقم «دست‌کم» که به سقف رسیده',
      'Блокировать по цифре «не менее», достигшей лимита',
      '当“至少”数值达到限额时阻止',
      'Çäge ýeten «iň az» san boýunça petikle',
    ],
    'swHold': [
      'Keep a verified block while measuring is interrupted',
      'حفظ Block تأییدشده هنگام قطع اندازه‌گیری',
      'Сохранять подтверждённую блокировку при перерыве измерения',
      '计量中断时保留已确认的阻止',
      'Ölçeg kesilende tassyklanan petigi sakla',
    ],
    'swV6': [
      'Decide IPv6 connections per app (experimental)',
      'تصمیم IPv6 به تفکیک برنامه (آزمایشی)',
      'Решать IPv6-подключения по приложениям (эксперимент.)',
      '按应用决定 IPv6 连接（实验性）',
      'IPv6 birikmelerini programma boýunça çöz (synag)',
    ],
    'swFlows': [
      'End open connections of a blocked app (experimental)',
      'قطع اتصال‌های باز برنامهٔ مسدود (آزمایشی)',
      'Завершать открытые подключения заблокированного приложения (эксперимент.)',
      '结束被阻止应用的已打开连接（实验性）',
      'Petiklenen programmanyň açyk birikmelerini gutar (synag)',
    ],
    'history': ['History', 'تاریخچه', 'История', '历史', 'Taryh'],
    'app': [
      'Application (full path)',
      'برنامه (مسیر کامل)',
      'Приложение (полный путь)',
      '应用（完整路径）',
      'Programma (doly ýol)',
    ],
    // S3.10 (items 3 + 6) — choose the program from the app list
    'chooseApp': [
      'Choose app…',
      'انتخاب برنامه…',
      'Выбрать приложение…',
      '选择应用…',
      'Programma saýla…',
    ],
    'searchApps': [
      'Search apps',
      'جست‌وجوی برنامه',
      'Поиск приложений',
      '搜索应用',
      'Programma gözle',
    ],
    'noApps': [
      'No apps found',
      'برنامه‌ای پیدا نشد',
      'Приложения не найдены',
      '未找到应用',
      'Programma tapylmady',
    ],
    'limit': ['Limit', 'سقف', 'Лимит', '限额', 'Çäk'],
    'period': ['Period', 'دوره', 'Период', '周期', 'Döwür'],
    'network': ['Network', 'شبکه', 'Сеть', '网络', 'Tor'],
    'cost': ['Metered', 'Metered', 'Лимитная', '按流量计费', 'Ölçegli'],
    'action': [
      'When reached',
      'هنگام رسیدن',
      'При достижении',
      '达到时',
      'Ýetilende',
    ],
    'notify': ['Notify', 'هشدار', 'Уведомить', '通知', 'Habar ber'],
    'block': ['Block', 'مسدود', 'Блокировать', '阻止', 'Petikle'],
    'save': ['Save', 'ذخیره', 'Сохранить', '保存', 'Sakla'],
    'cancel': ['Cancel', 'انصراف', 'Отмена', '取消', 'Ýatyr'],
    'notRunning': [
      'The measuring service is not running.',
      'سرویس اندازه‌گیری در حال اجرا نیست.',
      'Служба измерения не запущена.',
      '计量服务未运行。',
      'Ölçeg hyzmaty işlemeýär.',
    ],
    // S3.8: states, periods, networks and history in plain words
    'stOK': ['OK', 'عادی', 'Норма', '正常', 'Kadaly'],
    'stWARN': ['Warning', 'هشدار', 'Предупреждение', '警告', 'Duýduryş'],
    'stNEAR': [
      'Near the limit',
      'نزدیک سقف',
      'Близко к лимиту',
      '接近限额',
      'Çäge golaý',
    ],
    'stOVER': [
      'Over the limit',
      'بیش از سقف',
      'Сверх лимита',
      '超出限额',
      'Çäkden geçdi',
    ],
    'stBLOCKED': ['Blocked', 'مسدود', 'Заблокировано', '已阻止', 'Petiklendi'],
    'stWOULD': [
      'Would block',
      'مسدود می‌شد',
      'Заблокировал бы',
      '本会阻止',
      'Petiklärdi',
    ],
    'stRELEASED': ['Released', 'آزادشده', 'Снято', '已解除', 'Boşadyldy'],
    'stPAUSED': ['Paused', 'متوقف', 'Приостановлено', '已暂停', 'Säginme'],
    'stDISABLED': ['Disabled', 'غیرفعال', 'Отключено', '已停用', 'Öçürildi'],
    'stEXPIRED': ['Ended', 'پایان‌یافته', 'Завершено', '已结束', 'Gutardy'],
    'stUNMEASURED': [
      'Not measured',
      'اندازه‌گیری نشده',
      'Не измерено',
      '未计量',
      'Ölçelmedi',
    ],
    'pDAILY': ['Daily', 'روزانه', 'Ежедневно', '每天', 'Günlük'],
    'pWEEKLY': ['Weekly', 'هفتگی', 'Еженедельно', '每周', 'Hepdelik'],
    'pMONTHLY': ['Monthly', 'ماهانه', 'Ежемесячно', '每月', 'Aýlyk'],
    'pBILLING': [
      'Billing cycle',
      'دورهٔ صورت‌حساب',
      'Расчётный период',
      '计费周期',
      'Hasap döwri',
    ],
    'pCUSTOM': ['Custom', 'سفارشی', 'Свой', '自定义', 'Öz döwrüň'],
    'nANY': ['Any network', 'هر شبکه', 'Любая сеть', '任意网络', 'Islendik tor'],
    'nWIFI': ['Wi-Fi', 'Wi-Fi', 'Wi-Fi', 'Wi-Fi', 'Wi-Fi'],
    'nETHERNET': ['Ethernet', 'اترنت', 'Ethernet', '以太网', 'Ethernet'],
    'nCELLULAR': ['Mobile', 'موبایل', 'Мобильная', '移动网络', 'Mobil'],
    'cANY': ['Any', 'همه', 'Любая', '任意', 'Islendik'],
    'cMETERED': ['Metered', 'Metered', 'Лимитная', '按流量计费', 'Ölçegli'],
    'cUNMETERED': ['Unmetered', 'Unmetered', 'Безлимитная', '不计流量', 'Ölçegsiz'],
    'hrule-added': [
      'limit added',
      'سهمیه افزوده شد',
      'лимит добавлен',
      '已添加限额',
      'çäk goşuldy',
    ],
    'hrule-changed': [
      'limit changed',
      'سهمیه تغییر کرد',
      'лимит изменён',
      '已更改限额',
      'çäk üýtgedildi',
    ],
    'hrule-deleted': [
      'limit deleted',
      'سهمیه حذف شد',
      'лимит удалён',
      '已删除限额',
      'çäk pozuldy',
    ],
    'hrule-enabled': [
      'limit enabled',
      'سهمیه فعال شد',
      'лимит включён',
      '已启用限额',
      'çäk açyldy',
    ],
    'hrule-disabled': [
      'limit disabled',
      'سهمیه غیرفعال شد',
      'лимит отключён',
      '已停用限额',
      'çäk öçürildi',
    ],
    'hrule-paused': [
      'limit paused',
      'سهمیه متوقف شد',
      'лимит приостановлен',
      '已暂停限额',
      'çäk saklandy',
    ],
    'hgrant': ['released', 'آزاد شد', 'снято', '已解除', 'boşadyldy'],
    'hgrant-cancelled': [
      'release ended',
      'آزادسازی پایان یافت',
      'снятие завершено',
      '解除已结束',
      'boşatma gutardy',
    ],
    'hexempt': [
      'exemptions changed',
      'معافیت‌ها تغییر کرد',
      'исключения изменены',
      '豁免已更改',
      'aýratynlyklar üýtgedildi',
    ],
    'hscope': [
      'apps allowed to be blocked changed',
      'برنامه‌های مجاز به مسدودسازی تغییر کرد',
      'изменён список приложений, которые можно блокировать',
      '允许阻止的应用已更改',
      'petiklemäge rugsat berlen programmalar üýtgedildi',
    ],
    'hswitches': [
      'settings changed',
      'تنظیمات تغییر کرد',
      'настройки изменены',
      '设置已更改',
      'sazlamalar üýtgedildi',
    ],
    'hblock-start': [
      'blocked',
      'مسدود شد',
      'заблокировано',
      '已阻止',
      'petiklendi',
    ],
    'hblock-end': [
      'block ended',
      'مسدودی پایان یافت',
      'блокировка снята',
      '阻止已结束',
      'petik gutardy',
    ],
    'hunenforced': [
      'over the limit, not measured — warned only',
      'عبور از سقف بدون اندازه‌گیری — فقط هشدار',
      'сверх лимита, не измерено — только предупреждение',
      '超出限额但未计量——仅警告',
      'çäkden geçdi, ölçelmedi — diňe duýduryldy',
    ],
    'hverdict-held': [
      'block kept while measuring is interrupted',
      'مسدودی هنگام قطع اندازه‌گیری حفظ شد',
      'блокировка сохранена при перерыве измерения',
      '计量中断期间保留阻止',
      'ölçeg kesilende petik saklandy',
    ],
    'hverdict-dropped': [
      'verified overage ended',
      'عبور تأییدشده پایان یافت',
      'подтверждённое превышение завершилось',
      '已确认的超额已结束',
      'tassyklanan artykmaçlyk gutardy',
    ],
    'halert': ['alert', 'هشدار', 'предупреждение', '提醒', 'duýduryş'],
  };

  /// a key's wording, or [fallback] when there is none (never a raw key
  /// for a value the engine may add later)
  String gOr(String k, String fallback) => _t.containsKey(k) ? g(k) : fallback;

  String g(String k) {
    final v = _t[k];
    if (v == null) return k;
    return v[_i];
  }

  /// a readable message for an engine / channel failure (the code kept for
  /// diagnosis when it has no wording yet)
  String err(SdmChannelError e) => _t.containsKey('err${e.code}')
      ? g('err${e.code}')
      : '${g('errother')} (${e.code})';

  // plain words for the planner's reasons (sdm_policy.h)
  static const _r = <String, List<String>>{
    'verified-exact': [
      'over the limit (exact)',
      'عبور از سقف (دقیق)',
      'сверх лимита (точно)',
      '超出限额（精确）',
      'çäkden geçdi (takyk)',
    ],
    'verified-at-least': [
      'over the limit (at least)',
      'عبور از سقف (حداقلی)',
      'сверх лимита (не менее)',
      '超出限额（至少）',
      'çäkden geçdi (iň az)',
    ],
    'held-verdict': [
      'verified earlier; kept while measuring is weak',
      'قبلاً تأیید شده؛ هنگام ضعف اندازه‌گیری حفظ شده',
      'подтверждено ранее; сохраняется, пока измерение слабое',
      '先前已确认；计量较弱时保留',
      'öň tassyklandy; ölçeg gowşakka saklanýar',
    ],
    'unmeasured-warn-only': [
      'not measured — warns only, never blocks',
      'اندازه‌گیری نشده — فقط هشدار',
      'не измерено — только предупреждает, не блокирует',
      '未计量——仅警告，绝不阻止',
      'ölçelmedi — diňe duýdurýar, hiç haçan petiklemeýär',
    ],
    'lower-bound-not-allowed': [
      '«at least» may not block (setting)',
      '«دست‌کم» اجازهٔ Block ندارد',
      '«не менее» не может блокировать (настройка)',
      '“至少”不能阻止（设置）',
      '«iň az» petiklap bilmeýär (sazlama)',
    ],
    'vpn-off': [
      'VPN off — cannot block',
      'VPN خاموش — Block ممکن نیست',
      'VPN выключен — блокировка невозможна',
      'VPN 已关闭——无法阻止',
      'VPN öçük — petiklap bolmaýar',
    ],
    'no-route-callback': [
      'reconnect to apply (TUN hook not installed)',
      'برای اعمال دوباره وصل شوید',
      'переподключитесь для применения (перехват TUN не установлен)',
      '重新连接以应用（未安装 TUN 钩子）',
      'ulanmak üçin täzeden birikdiriň (TUN ilgegi gurulmady)',
    ],
    'proxy-unaware': [
      'this app ignores the System Proxy — TUN mode covers it',
      'این برنامه System Proxy را دور می‌زند — حالت TUN',
      'это приложение игнорирует системный прокси — его охватывает режим TUN',
      '此应用忽略系统代理——TUN 模式可覆盖它',
      'bu programma ulgam proksisini äsgermeýär — TUN tertibi ony öz içine alýar',
    ],
    'ipv6-unowned': [
      'IPv6 connections not decided',
      'اتصال‌های IPv6 تصمیم‌گیری نمی‌شوند',
      'IPv6-подключения не решаются',
      'IPv6 连接不做决定',
      'IPv6 birikmeleri çözülmeýär',
    ],
    'own-app': [
      'AETHONE itself — never blocked',
      'خود ایتن — هرگز',
      'сам AETHONE — никогда не блокируется',
      'AETHONE 自身——绝不阻止',
      'AETHONE-yň özi — hiç haçan petiklenmeýär',
    ],
    'critical-app': [
      'Windows component — never blocked',
      'جزء ویندوز — هرگز',
      'компонент Windows — никогда не блокируется',
      'Windows 组件——绝不阻止',
      'Windows bölegi — hiç haçan petiklenmeýär',
    ],
    'exempt': ['exempt', 'معاف', 'исключение', '豁免', 'aýratyn'],
    'other-network': [
      'limit is for another network',
      'سهمیه برای شبکهٔ دیگر',
      'лимит для другой сети',
      '限额适用于其他网络',
      'çäk başga tor üçin',
    ],
    'network-unknown': [
      'network unknown — not blocked',
      'شبکه نامشخص — Block نه',
      'сеть неизвестна — не блокируется',
      '网络未知——不阻止',
      'tor näbelli — petiklenmeýär',
    ],
    'enforcement-off': [
      'would block — enforcement is off',
      'مسدود می‌شد — اعمال خاموش است',
      'заблокировал бы — применение выключено',
      '本会阻止——执行已关闭',
      'petiklärdi — berjaý etmek öçük',
    ],
    'store-degraded': [
      'history lost — no new block',
      'تاریخچه از دست رفته',
      'история утеряна — новых блокировок нет',
      '历史已丢失——不会新增阻止',
      'taryh ýitdi — täze petik ýok',
    ],
    'not-in-scope': [
      'blocking is not allowed for this app (your choice) — warns only',
      'مسدودسازی این برنامه مجاز نیست (انتخاب شما) — فقط هشدار',
      'блокировка этого приложения не разрешена (ваш выбор) — только предупреждение',
      '不允许阻止此应用（您的选择）——仅警告',
      'bu programmany petiklemek rugsat berilmedi (siziň saýlawyňyz) — diňe duýdurýar',
    ],
    'reserved-app': [
      'no known app — never blocked',
      'برنامهٔ نامشخص — هرگز',
      'нет известного приложения — никогда не блокируется',
      '无已知应用——绝不阻止',
      'belli programma ýok — hiç haçan petiklenmeýär',
    ],
  };

  String reason(String k) {
    final v = _r[k];
    if (v == null) return k;
    return v[_i];
  }
}

String _bytes(num b) {
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  // S3.11 item 1 — an LTR isolate: «100 MB» stays one token inside a
  // Persian (RTL) line instead of reading «MB 100»
  return '\u2066${v >= 100 || i == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)} ${u[i]}\u2069';
}

String _label(String app) {
  final l = TrafficClient.instance.labelOf(app);
  if (l != null && l != app) return l;
  final i = app.lastIndexOf('\\');
  return i >= 0 ? app.substring(i + 1) : app;
}

String _when(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A524);

class _WinQuotaViewState extends State<WinQuotaView> {
  SdmWinClient get _c => widget.client ?? SdmWinClient.instance;

  SdmQuotaState? _st;
  String? _loadError;
  Map<String, dynamic> _ov = const {};
  List<Map<String, dynamic>> _hist = const [];
  String _period = 'day';
  bool _busy = false;
  VisiblePeriodic? _poll;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // the planner publishes every 5 s; the page follows while visible
    _poll = VisiblePeriodic(
      const Duration(seconds: 5),
      () => unawaited(_load()),
    );
  }

  @override
  void dispose() {
    _poll?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_c.supported) return;
    try {
      final st = await _c.state();
      final ov = await _c.overview(_period);
      final h = await _c.history(limit: 15);
      final apps = <String>{
        for (final r in st.rules) r['app'] as String? ?? '',
        for (final a
            in ((ov['overview'] as Map?)?['apps'] as List? ?? const []))
          (a as Map)['app'] as String? ?? '',
      }..remove('');
      // labels are cosmetic: a failure there never hides the engine state
      try {
        await TrafficClient.instance.resolveLabels(apps);
      } catch (e) {
        debugPrint('WinQuota: labels failed: $e');
      }
      if (!mounted) return;
      setState(() {
        _accept(st);
        _ov = ov;
        _hist = h;
        _loadError = null;
      });
    } on SdmChannelError catch (e) {
      debugPrint('WinQuota: load failed: $e');
      if (mounted) setState(() => _loadError = e.code);
    } catch (e) {
      debugPrint('WinQuota: load failed: $e');
      if (mounted) setState(() => _loadError = 'bad-answer');
    }
  }

  // S3.6: a poll that left before a change can answer after it — the older
  // state (lower generation) never overwrites the newer one
  void _accept(SdmQuotaState st) {
    final cur = _st;
    if (cur == null ||
        !st.ready ||
        !cur.ready ||
        st.generation >= cur.generation) {
      _st = st;
    }
  }

  void _say(String text) => AppMessage.show(context, text);

  Future<void> _run(Future<SdmQuotaState> Function() op) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // the view changes ONLY from the engine's own answer (the new state)
      final st = await op();
      if (mounted) setState(() => _accept(st));
      unawaited(_load());
    } on SdmChannelError catch (e) {
      if (mounted) _say(_S.of(context).err(e));
      unawaited(_load()); // show the engine's real state again
    } catch (e) {
      debugPrint('WinQuota: change failed: $e');
      if (mounted) {
        _say(_S.of(context).err(SdmChannelError('bad-answer', '$e')));
      }
      unawaited(_load());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _S.of(context);
    final st = _st;
    if (!_c.supported) return const SizedBox.shrink();
    if (st == null && _loadError != null) {
      return SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.g('loadFailed'),
              style: TextStyle(
                color: AethColors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              s.err(SdmChannelError(_loadError!)),
              style: TextStyle(color: AethColors.textSecondary),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => unawaited(_load()),
              child: Text(s.g('retry')),
            ),
          ],
        ),
      );
    }
    if (st == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (!st.ready) {
      return SubSectionCard(
        child: Text(
          s.g('notRunning'),
          style: TextStyle(color: AethColors.textSecondary),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _statusStrip(s, st),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconGraphUp, title: s.g('usage')),
        const SubSectionGap.headingToCard(),
        _usage(s),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(
          icon: AppAssets.iconShield1,
          title: s.g('appLimits'),
          subtitle: s.g('appLimitsDesc'),
        ),
        const SubSectionGap.headingToCard(),
        ..._limits(s, st),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(
          icon: AppAssets.iconWarning,
          title: s.g('advanced'),
          subtitle: s.g('advDesc'),
        ),
        const SubSectionGap.headingToCard(),
        _switches(s, st),
        if (_hist.isNotEmpty) ...[
          const SubSectionGap.cardToHeading(),
          SubSectionHeading(
            icon: AppAssets.iconActivity4,
            title: s.g('history'),
          ),
          const SubSectionGap.headingToCard(),
          _history(),
        ],
      ],
    );
  }

  // S3.10 (item 3) — one quiet status line per fact (a coloured dot + the
  // words), the enforcement first and larger: the settings-card language
  // instead of a wall of pills. Same facts, same wording, same colours.
  Widget _dotLine(String text, Color c, {bool strong = false, Key? key}) =>
      Padding(
        key: key,
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: strong ? 6 : 5),
              child: Container(
                width: strong ? 9 : 7,
                height: strong ? 9 : 7,
                decoration: BoxDecoration(color: c, shape: BoxShape.circle),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: strong
                      ? AethColors.textPrimary
                      : AethColors.textSecondary,
                  fontSize: strong ? 14 : 12.5,
                  fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _statusStrip(_S s, SdmQuotaState st) {
    final ok = AethColors.accent;
    final data = st.dataState;
    final enf = _enforcementPill(s, st, ok);
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.g('status'),
            style: TextStyle(
              color: AethColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          _dotLine(
            enf.$1,
            enf.$2,
            strong: true,
            key: const ValueKey('win-quota-enforcement'),
          ),
          Divider(height: 18, color: AethColors.hairline),
          _dotLine(
            s.g('data$data'),
            data == 'ok' ? ok : (data == 'lower-bound' ? _amber : _red),
          ),
          _dotLine(s.g('path${st.path}'), st.path == 'off' ? _amber : ok),
          if (st.path == 'tun') ...[
            _dotLine(
              st.coverage['ipv6'] == true ? s.g('v6yes') : s.g('v6no'),
              st.coverage['ipv6'] == true ? ok : _amber,
            ),
            _dotLine(
              st.coverage['openFlows'] == true
                  ? s.g('flowsyes')
                  : s.g('flowsno'),
              st.coverage['openFlows'] == true ? ok : AethColors.textSecondary,
            ),
          ],
          if (data == 'gap' || data == 'lower-bound') ...[
            const SizedBox(height: 6),
            Text(
              s.g(data == 'gap' ? 'gapHelp' : 'qualityHelp'),
              style: TextStyle(color: AethColors.textSecondary, fontSize: 12),
            ),
          ],
          if (st.enforce && st.ownerUnknown > 0) ...[
            const SizedBox(height: 6),
            Text(
              '${st.ownerUnknown} ${s.g('ownerUnknown')}',
              style: TextStyle(color: AethColors.textSecondary, fontSize: 12),
            ),
          ],
          if (_loadError != null) ...[
            const SizedBox(height: 6),
            Text(
              '${s.g('loadFailed')}: ${s.err(SdmChannelError(_loadError!))}',
              style: const TextStyle(color: _amber, fontSize: 12),
            ),
          ],
          if (st.configLost.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(s.g('lost'), style: const TextStyle(color: _red)),
          ],
        ],
      ),
    );
  }

  // S3.6: the enforcement as the engine really runs it (SdmEnforcement)
  (String, Color) _enforcementPill(_S s, SdmQuotaState st, Color ok) {
    switch (st.enforcement) {
      case SdmEnforcement.off:
        return (s.g('enfOff'), _amber);
      case SdmEnforcement.idle:
        return (s.g('enfIdle'), AethColors.textSecondary);
      case SdmEnforcement.noScope:
        return (s.g('enfNoScope'), AethColors.textSecondary);
      case SdmEnforcement.vpnOff:
        return (s.g('enfVpnOff'), _amber);
      case SdmEnforcement.reconnect:
        return (s.g('enfReconnect'), _amber);
      case SdmEnforcement.activeTun:
        return (s.g('enfTun'), ok);
      case SdmEnforcement.activeProxy:
        return (s.g('enfProxy'), ok);
    }
  }

  // a usage figure with its quality, never upgraded
  String _fig(_S s, Map<String, dynamic>? u) {
    if (u == null || u['quality'] == 'none' || u['total'] == null) {
      return s.g('notMeasured');
    }
    final t = _bytes(u['total'] as num);
    return u['quality'] == 'at-least' ? '${s.g('atLeast')} $t' : t;
  }

  Widget _usage(_S s) {
    final o =
        (_ov['overview'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final total = (o['total'] as Map?)?.cast<String, dynamic>();
    final apps = [
      for (final a in (o['apps'] as List? ?? const []))
        (a as Map).cast<String, dynamic>(),
    ];
    final top = (total?['total'] as num?)?.toDouble() ?? 0;
    final proj = (o['projection'] as Map?)?.cast<String, dynamic>();
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingSegmented<String>(
            keyId: 'win-quota-period',
            options: [
              ('day', s.g('day')),
              ('week', s.g('week')),
              ('month', s.g('month')),
            ],
            selected: _period,
            onSelect: (p) {
              setState(() => _period = p);
              unawaited(_load());
            },
          ),
          const SizedBox(height: 14),
          Text(
            _fig(s, total),
            style: TextStyle(
              color: AethColors.textPrimary,
              fontSize: 26,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            [
              for (final k in const ['wifi', 'ethernet', 'cellular'])
                if ((o[k] as Map?)?['total'] != null &&
                    ((o[k] as Map)['total'] as num) > 0)
                  '${k == 'wifi'
                      ? 'Wi-Fi'
                      : k == 'ethernet'
                      ? 'Ethernet'
                      : 'Mobile'} · ${_fig(s, (o[k] as Map).cast<String, dynamic>())}',
            ].join('   '),
            style: TextStyle(color: AethColors.textSecondary, fontSize: 12.5),
          ),
          if (proj != null && total?['quality'] != 'none') ...[
            const SizedBox(height: 8),
            Text(
              '${s.g('projection')}: ${_bytes(proj['end'] as num)}',
              style: TextStyle(color: AethColors.textSecondary),
            ),
          ],
          if (o['hasUnattributed'] == true) ...[
            const SizedBox(height: 8),
            Text(
              s.g('unattributed'),
              style: TextStyle(color: AethColors.textSecondary, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          for (final a in apps.take(10)) _appRow(s, a, top),
        ],
      ),
    );
  }

  Widget _appRow(_S s, Map<String, dynamic> a, double top) {
    final app = a['app'] as String? ?? '';
    final u = (a['usage'] as Map?)?.cast<String, dynamic>();
    final v = (u?['total'] as num?)?.toDouble() ?? 0;
    final reserved = app.startsWith('~');
    return InkWell(
      // S3.11 item 1 — an app that already has a limit opens THAT limit
      // (it used to open a blank «Add» form, which the engine then refused
      // as a duplicate of the existing daily / any-network limit)
      onTap: reserved
          ? null
          : () => unawaited(
              _editRule(
                s,
                app: app,
                rule: sdmRuleForApp(_st?.rules ?? const [], app),
              ),
            ),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            // S3.10 (item 5) — the program's real icon
            AppIconBox(app: app, size: 26),
            const SizedBox(width: 10),
            Expanded(
              flex: 4,
              child: Text(
                reserved ? app.substring(1) : _label(app),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: AethColors.textPrimary),
              ),
            ),
            Expanded(
              flex: 5,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: top <= 0 ? 0 : (v / top).clamp(0.0, 1.0),
                  minHeight: 6,
                  backgroundColor: AethColors.textSecondary.withValues(
                    alpha: 0.12,
                  ),
                  color: reserved
                      ? AethColors.textSecondary
                      : AethColors.accent,
                ),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 120,
              child: Text(
                _fig(s, u),
                textAlign: TextAlign.end,
                style: TextStyle(color: AethColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // S3.11 item 1 — the limits in the ANDROID language: ONE card titled
  // «App limits», one row per limit (icon, name, state chip, «period ·
  // action · network · used of limit», the bar), the details that matter
  // under its row (reasons, releases, the per-app block permission) and the
  // row's own actions; «Add a limit» closes the card. Desktop: the actions
  // are plain buttons (mouse + keyboard focus), the rows keep 44 px targets,
  // and a wide window caps the card's reading width.
  List<Widget> _limits(_S s, SdmQuotaState st) {
    final out = <Widget>[];
    final rows = <Widget>[];
    for (final r in st.rules) {
      if (rows.isNotEmpty) {
        rows.add(Divider(height: 20, color: AethColors.hairline));
      }
      rows.add(_ruleRow(s, st, r));
    }
    out.add(
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (st.rules.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    Icon(
                      Icons.data_usage_rounded,
                      size: 28,
                      color: AethColors.textSecondary.withValues(alpha: 0.5),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      s.g('noLimits'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AethColors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              )
            else
              ...rows,
            if (st.rules.any((r) => r['action'] == 'BLOCK'))
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _note(s.g('delay')),
              ),
            const SizedBox(height: 12),
            SettingActionButton(
              key: const ValueKey('win-quota-add'),
              label: s.g('addLimit'),
              onTap: () {
                if (!_busy) unawaited(_editRule(s));
              },
            ),
          ],
        ),
      ),
    );
    return out;
  }

  Widget _note(
    String text, {
    IconData icon = Icons.info_outline_rounded,
    Color? color,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(icon, size: 14, color: color ?? AethColors.textSecondary),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          text,
          style: TextStyle(
            color: color ?? AethColors.textSecondary,
            fontSize: 12,
            height: 1.5,
          ),
        ),
      ),
    ],
  );

  Widget _ruleRow(_S s, SdmQuotaState st, Map<String, dynamic> r) {
    final id = r['id'] as String? ?? '';
    final app = r['app'] as String? ?? '';
    final status =
        (r['status'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final plan = st.planFor(app);
    final used = (status['used'] as num?)?.toDouble() ?? 0;
    final lim =
        (status['effLimit'] as num?)?.toDouble() ??
        (r['limit'] as num?)?.toDouble() ??
        0;
    final q = status['quality'] as String? ?? 'none';
    final state = status['state'] as String? ?? '';
    final blocked = plan?['block'] == true;
    final would = plan?['wouldBlock'] == true && !blocked;
    final enabled = r['enabled'] == true;
    final pctRaw = (q == 'none' || lim <= 0) ? null : used / lim * 100;
    final color = !enabled
        ? AethColors.textSecondary
        : blocked || (pctRaw != null && pctRaw >= 100)
        ? _red
        : (state == 'NEAR' ||
              state == 'WARN' ||
              would ||
              (pctRaw != null && pctRaw >= 75))
        ? _amber
        : AethColors.accent;
    final fig = q == 'none'
        ? s.g('notMeasured')
        : '${q == 'at-least' ? '${s.g('atLeast')} ' : ''}${_bytes(used)}';
    final reasons = [
      for (final x in (plan?['reasons'] as List? ?? const []))
        s.reason(x as String),
    ];
    final isBlock = r['action'] == 'BLOCK';
    final verifiedAt = (plan?['verifiedAt'] as num?)?.toInt() ?? 0;
    final releasedUntil = (status['releasedUntil'] as num?)?.toInt() ?? 0;
    final ruleGrants = [
      for (final g in st.grants)
        if (g['rule'] == id) g,
    ];
    final allowed = st.inScope(app);
    final stateText = blocked
        ? s.g('stBLOCKED')
        : (would ? s.g('stWOULD') : s.gOr('st$state', state));
    final scopeText =
        '${s.gOr('p${r['period']}', '${r['period']}')} · ${isBlock ? s.g('block') : s.g('notify')}'
        '${r['net'] != 'ANY' ? ' · ${s.gOr('n${r['net']}', '${r['net']}')}' : ''}'
        '${r['cost'] != 'ANY' ? ' · ${s.gOr('c${r['cost']}', '${r['cost']}')}' : ''}';
    final pct = pctRaw?.clamp(0, 999).round();
    Widget act(
      String label,
      VoidCallback? on, {
      Color? color,
      Key? key,
      IconData? icon,
    }) => TextButton.icon(
      key: key,
      onPressed: on,
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 36),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        foregroundColor: color ?? AethColors.accentInk,
      ),
      icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 16),
      label: Text(
        label,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
    );
    final sub = TextStyle(
      color: AethColors.textSecondary,
      fontSize: 12,
      height: 1.45,
    );
    return Column(
      key: ValueKey('win-quota-rule-$id'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // the row itself opens the editor (mouse, keyboard: Enter / Space)
        InkWell(
          onTap: _busy ? null : () => unawaited(_editRule(s, rule: r)),
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                AppIconBox(app: app, size: 34),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _label(app),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AethColors.textPrimary,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(child: _stateChip(stateText, color)),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        scopeText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sub,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          value: pct == null ? s.g('notMeasured') : '$pct%',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: pctRaw == null ? 0 : (pctRaw / 100).clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: AethColors.textSecondary.withValues(alpha: 0.12),
              color: color,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                '$fig ${s.g('of')} ${_bytes(lim)}',
                style: TextStyle(
                  color: AethColors.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (pct != null)
              Text('$pct%', textDirection: TextDirection.ltr, style: sub),
          ],
        ),
        if (verifiedAt > 0)
          Text(
            '✓ ${_when(verifiedAt)} · ${plan?['verifiedQuality'] ?? ''}',
            style: sub,
          ),
        if ((status['depletionAt'] as num? ?? 0) > 0 && !blocked)
          Text(
            '→ ${_when((status['depletionAt'] as num).toInt())}',
            style: sub,
          ),
        for (final x in reasons) Text('• $x', style: sub),
        if (releasedUntil > 0)
          Text('${s.g('releasedUntil')} ${_when(releasedUntil)}', style: sub),
        // S3.8 selective enforcement: the user's explicit, per-app choice
        if (isBlock) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
            decoration: BoxDecoration(
              color: AethColors.sheetDescCard,
              borderRadius: BorderRadius.circular(12),
            ),
            child: _switchRow(
              key: ValueKey('scope-$id'),
              title: s.g('scopeTile'),
              subtitle: s.g(allowed ? 'scopeOn' : 'scopeOff'),
              value: allowed,
              onChanged: _busy
                  ? null
                  : (v) => unawaited(_setAllowed(st, app, v)),
            ),
          ),
        ],
        const SizedBox(height: 4),
        Wrap(
          spacing: 2,
          runSpacing: 0,
          children: [
            if (blocked || would) ...[
              act(
                s.g('p15'),
                _busy
                    ? null
                    : () => unawaited(_run(() => _c.grant(id, 'release-15m'))),
              ),
              act(
                s.g('p1h'),
                _busy
                    ? null
                    : () => unawaited(_run(() => _c.grant(id, 'release-1h'))),
              ),
              act(
                s.g('pday'),
                _busy
                    ? null
                    : () => unawaited(_run(() => _c.grant(id, 'release-day'))),
              ),
              act(
                s.g('p500'),
                _busy
                    ? null
                    : () => unawaited(
                        _run(
                          () => _c.grant(id, 'extra', bytes: 500 * 1024 * 1024),
                        ),
                      ),
              ),
            ],
            for (final g in ruleGrants)
              act(
                s.g('endRelease'),
                _busy
                    ? null
                    : () => unawaited(
                        _run(() => _c.cancelGrant((g['id'] as num).toInt())),
                      ),
              ),
            act(
              s.g('edit'),
              _busy ? null : () => unawaited(_editRule(s, rule: r)),
              icon: Icons.edit_outlined,
            ),
            act(
              enabled ? s.g('disable') : s.g('enable'),
              _busy
                  ? null
                  : () => unawaited(_run(() => _c.setEnabled(id, !enabled))),
              color: AethColors.textSecondary,
              icon: enabled
                  ? Icons.pause_circle_outline_rounded
                  : Icons.play_circle_outline_rounded,
            ),
            act(
              s.g('delete'),
              _busy ? null : () => unawaited(_run(() => _c.deleteRule(id))),
              color: _red,
              icon: Icons.delete_outline_rounded,
            ),
          ],
        ),
      ],
    );
  }

  // a state chip: dot + words (the state is never colour-only)
  Widget _stateChip(String text, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: c.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AethColors.textPrimary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );

  // S3.10 (items 3 + 4) — a switch row in the settings language: the title
  // (and its explanation) with the app's own AethSwitch; the whole row is
  // one control for a screen reader. [key] goes on the switch.
  Widget _switchRow({
    Key? key,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) => MergeSemantics(
    child: InkWell(
      onTap: onChanged == null ? null : () => onChanged(!value),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: onChanged == null
                          ? AethColors.textSecondary
                          : AethColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: AethColors.textSecondary,
                        fontSize: 12,
                        height: 1.45,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            AethSwitch(key: key, value: value, onChanged: onChanged),
          ],
        ),
      ),
    ),
  );

  Widget _switches(_S s, SdmQuotaState st) {
    final w = st.switches;
    bool b(String k, bool d) => w[k] is bool ? w[k] as bool : d;
    // only the switch the user moved is sent; the engine keeps the others
    Future<void> apply({
      bool? enforce,
      bool? atLeast,
      bool? hold,
      bool? v6,
      bool? flows,
    }) => _run(
      () => _c.setSwitches(
        enforce: enforce,
        atLeastMayBlock: atLeast,
        holdVerified: hold,
        ipv6Owner: v6,
        endOpenFlows: flows,
      ),
    );
    // D5 / D6 stay off until validated on real Windows: they can be turned
    // OFF here (if a config file has them on) but not on
    Widget tile(
      String k,
      bool v,
      ValueChanged<bool> on, {
      bool lockedOn = false,
    }) => _switchRow(
      key: ValueKey('sw-$k'),
      title: s.g(k),
      subtitle: lockedOn && !v ? s.g('notValidated') : null,
      value: v,
      onChanged: _busy || (lockedOn && !v) ? null : on,
    );
    Widget gap() => Divider(height: 8, color: AethColors.hairline);
    return SubSectionCard(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            tile(
              'swEnforce',
              b('enforce', false),
              (v) => unawaited(apply(enforce: v)),
            ),
            gap(),
            tile(
              'swAtLeast',
              b('atLeastMayBlock', true),
              (v) => unawaited(apply(atLeast: v)),
            ),
            gap(),
            tile(
              'swHold',
              b('holdVerified', true),
              (v) => unawaited(apply(hold: v)),
            ),
            gap(),
            tile(
              'swV6',
              b('ipv6Owner', false),
              (v) => unawaited(apply(v6: v)),
              lockedOn: true,
            ),
            gap(),
            tile(
              'swFlows',
              b('endOpenFlows', false),
              (v) => unawaited(apply(flows: v)),
              lockedOn: true,
            ),
          ],
        ),
      ),
    );
  }

  // S3.8: allow / stop allowing one app to be blocked; the whole scope is
  // sent and only the engine's answer changes the view
  Future<void> _setAllowed(SdmQuotaState st, String app, bool on) {
    final next = {...st.scope};
    if (on) {
      next.add(app);
    } else {
      next.remove(app);
    }
    return _run(() => _c.setScope(next.toList()..sort()));
  }

  Widget _history() => SubSectionCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final e in _hist)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 118,
                  child: Text(
                    _when((e['at'] as num?)?.toInt() ?? 0),
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      color: AethColors.textSecondary,
                      fontSize: 11.5,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '${_S.of(context).gOr('h${e['kind']}', '${e['kind']}')}  ${(e['app'] as String? ?? '').isEmpty ? '' : _label(e['app'] as String)}  ${e['detail'] ?? ''}',
                    style: TextStyle(
                      color: AethColors.textPrimary,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  // S3.8: add a limit, or edit [rule] in place (same id; its thresholds,
  // enabled state and period anchors are kept). S3.11 item 1: the entry is
  // checked by the shared rules (sdm_win_input.dart) — a quoted / UNC /
  // forward-slash path, Persian digits and «٫» are accepted the way the
  // engine accepts them; an untouched amount keeps the exact saved bytes.
  Future<void> _editRule(
    _S s, {
    String app = '',
    Map<String, dynamic>? rule,
  }) async {
    final editing = rule != null;
    final v = await showDialog<_LimitInput>(
      context: context,
      builder: (ctx) => _LimitDialog(s: s, app: app, rule: rule),
    );
    if (v == null || !mounted) return;
    final err = v.problem;
    if (err != null) {
      _say(s.g(err));
      return;
    }
    await _run(
      () => _c.upsertRule(
        id: editing
            ? rule['id'] as String
            : 'w${DateTime.now().millisecondsSinceEpoch}',
        app: v.path!,
        limitBytes: v.bytes!,
        period: v.period,
        net: v.net,
        cost: v.cost,
        action: v.action,
        enabled: editing ? rule['enabled'] == true : true,
        thresholds: editing
            ? [
                for (final t
                    in (rule['thresholds'] as List? ?? const [80, 100]))
                  if (t is num) t.toInt(),
              ]
            : const [80, 100],
        startDay: (rule?['startDay'] as num?)?.toInt(),
        weekStart: (rule?['weekStart'] as num?)?.toInt(),
        customFrom: (rule?['customFrom'] as num?)?.toInt(),
        customTo: (rule?['customTo'] as num?)?.toInt(),
      ),
    );
  }
}

/// what the limit dialog returns: the checked values, or [problem] (the
/// string key of why it cannot be saved)
class _LimitInput {
  const _LimitInput({
    this.path,
    this.bytes,
    required this.period,
    required this.net,
    required this.cost,
    required this.action,
    this.problem,
  });
  final String? path;
  final int? bytes;
  final String period, net, cost, action;
  final String? problem;
}

/// S3.11 item 1 — the editor in the Android sheet's language, laid out for
/// a desktop: the program (pick from the list, or type / paste a path),
/// «How much» (number + MB/GB + one-click sizes), the period, the network,
/// metered, and what happens when the limit is reached (with what it
/// means). Enter saves from any field; Esc / Cancel closes.
class _LimitDialog extends StatefulWidget {
  const _LimitDialog({required this.s, required this.app, this.rule});
  final _S s;
  final String app;
  final Map<String, dynamic>? rule;

  @override
  State<_LimitDialog> createState() => _LimitDialogState();
}

class _LimitDialogState extends State<_LimitDialog> {
  late final TextEditingController _app;
  late final TextEditingController _lim;
  late String _unit, _period, _net, _cost, _action;
  late final String _limText0;
  late final String _unit0;
  int _limit0 = 0;

  static String _num(double v) => v == v.roundToDouble()
      ? v.toStringAsFixed(0)
      : v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

  static const _presets = [20, 50, 100, 200, 500, 1024]; // MB, like Android

  @override
  void initState() {
    super.initState();
    final r = widget.rule;
    _limit0 = (r?['limit'] as num?)?.toInt() ?? 0;
    final gb0 =
        _limit0 >= 1024 * 1024 * 1024 && _limit0 % (1024 * 1024 * 1024) == 0;
    _unit = r != null && !gb0 ? 'MB' : 'GB';
    _app = TextEditingController(
      text: r != null ? r['app'] as String? ?? '' : widget.app,
    );
    _lim = TextEditingController(
      text: r != null
          ? _num(_limit0 / (_unit == 'GB' ? 1024 * 1024 * 1024 : 1024 * 1024))
          : '1',
    );
    _limText0 = _lim.text;
    _unit0 = _unit;
    _period = r?['period'] as String? ?? 'DAILY';
    _net = r?['net'] as String? ?? 'ANY';
    _cost = r?['cost'] as String? ?? 'ANY';
    _action = r?['action'] as String? ?? 'NOTIFY';
  }

  @override
  void dispose() {
    _app.dispose();
    _lim.dispose();
    super.dispose();
  }

  _LimitInput _result() {
    final path = sdmNormalizeAppPath(_app.text);
    // an amount the user did not touch keeps the exact saved bytes (the
    // field shows a rounded figure; saving it used to change the limit)
    final untouched =
        widget.rule != null &&
        _lim.text == _limText0 &&
        _unit == _unit0 &&
        _limit0 > 0;
    final bytes = untouched ? _limit0 : sdmLimitBytes(_lim.text, _unit);
    String? problem;
    if (path == null) {
      problem = 'badApp';
    } else if (bytes == null) {
      final n = double.tryParse(sdmNormalizeNumber(_lim.text));
      problem = n != null && n > 0 && n.isFinite ? 'badBig' : 'badLimit';
    }
    return _LimitInput(
      path: path,
      bytes: bytes,
      period: _period,
      net: _net,
      cost: _cost,
      action: _action,
      problem: problem,
    );
  }

  void _save() => Navigator.of(context).pop(_result());

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final editing = widget.rule != null;
    // a period this dialog cannot set (BILLING / CUSTOM) is kept as it is
    const settable = ['DAILY', 'WEEKLY', 'MONTHLY'];
    final periods = <(String, String)>[
      for (final p in settable) (p, s.g('p$p')),
      if (!settable.contains(_period)) (_period, s.gOr('p$_period', _period)),
    ];
    Widget caption(String t) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(
        t,
        style: TextStyle(
          color: AethColors.textSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    InputDecoration deco(String? hint) => InputDecoration(
      isDense: true,
      hintText: hint,
      filled: true,
      fillColor: AethColors.sheetDescCard,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    );
    final appLabel = _app.text.trim().isEmpty
        ? null
        : _label(sdmNormalizeAppPath(_app.text) ?? _app.text.trim());
    return Dialog(
      backgroundColor: AethColors.bgScreen,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          // the fields scroll; Cancel / Save stay pinned at the bottom (a
          // short window never hides them)
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        s.g(editing ? 'editLimit' : 'addLimit'),
                        style: TextStyle(
                          color: AethColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      caption(s.g('program')),
                      Row(
                        children: [
                          AppIconBox(
                            app: sdmNormalizeAppPath(_app.text) ?? '',
                            size: 30,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _app,
                              readOnly: editing,
                              textDirection: TextDirection.ltr,
                              onChanged: (_) => setState(() {}),
                              onSubmitted: (_) => _save(),
                              decoration: deco(s.g('app')),
                              style: TextStyle(
                                color: AethColors.textPrimary,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (appLabel != null)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: 40,
                            top: 4,
                          ),
                          child: Text(
                            appLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AethColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      // S3.10 (items 3 + 6) — pick the program from the list (with
                      // «Add app…» for one the scan does not know)
                      if (!editing)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            key: const ValueKey('win-quota-choose-app'),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 40),
                            ),
                            onPressed: () async {
                              final picked = await showDialog<InstalledApp>(
                                context: context,
                                builder: (_) => _AppChooser(s: s),
                              );
                              if (picked != null && mounted) {
                                setState(() => _app.text = picked.packageName);
                              }
                            },
                            icon: const Icon(Icons.apps_rounded, size: 18),
                            label: Text(s.g('chooseApp')),
                          ),
                        ),
                      caption(s.g('howMuch')),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('win-quota-amount'),
                              controller: _lim,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              textDirection: TextDirection.ltr,
                              onSubmitted: (_) => _save(),
                              onChanged: (_) => setState(() {}),
                              decoration: deco(s.g('limit')),
                              style: TextStyle(
                                color: AethColors.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 132,
                            child: SettingPills<String>(
                              keyId: 'wq-unit',
                              options: const [('MB', 'MB'), ('GB', 'GB')],
                              selected: _unit,
                              onSelect: (u) => setState(() => _unit = u),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final mb in _presets)
                            ActionChip(
                              key: ValueKey('wq-preset-$mb'),
                              label: Text(
                                mb >= 1024
                                    ? '\u20661 GB\u2069'
                                    : '\u2066$mb MB\u2069',
                                style: TextStyle(
                                  color: AethColors.accentInk,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              backgroundColor: AethColors.accentContainer,
                              side: BorderSide(color: AethColors.accentBorder),
                              onPressed: () => setState(() {
                                _unit = mb >= 1024 ? 'GB' : 'MB';
                                _lim.text = mb >= 1024 ? '1' : '$mb';
                              }),
                            ),
                        ],
                      ),
                      caption(s.g('period')),
                      SettingPills<String>(
                        keyId: 'wq-period',
                        options: periods,
                        selected: _period,
                        onSelect: (v) => setState(() => _period = v),
                      ),
                      caption(s.g('network')),
                      SettingPills<String>(
                        keyId: 'wq-net',
                        options: [
                          for (final n in const [
                            'ANY',
                            'WIFI',
                            'ETHERNET',
                            'CELLULAR',
                          ])
                            (n, s.g('n$n')),
                        ],
                        selected: _net,
                        onSelect: (v) => setState(() => _net = v),
                      ),
                      caption(s.g('cost')),
                      SettingPills<String>(
                        keyId: 'wq-cost',
                        options: [
                          for (final c in const ['ANY', 'METERED', 'UNMETERED'])
                            (c, s.g('c$c')),
                        ],
                        selected: _cost,
                        onSelect: (v) => setState(() => _cost = v),
                      ),
                      caption(s.g('action')),
                      SettingPills<String>(
                        keyId: 'wq-action',
                        options: [
                          ('NOTIFY', s.g('notify')),
                          ('BLOCK', s.g('block')),
                        ],
                        selected: _action,
                        onSelect: (v) => setState(() => _action = v),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        s.g(_action == 'BLOCK' ? 'blockNeeds' : 'notifyDesc'),
                        style: TextStyle(
                          color: AethColors.textSecondary,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                      if (editing)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            s.g('editResets'),
                            style: TextStyle(
                              color: AethColors.textSecondary,
                              fontSize: 12,
                              height: 1.5,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(44, 44),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(s.g('cancel')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('win-quota-save'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(44, 44),
                      ),
                      onPressed: _save,
                      child: Text(s.g('save')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// S3.10 (items 3 + 6) — the program list for a new limit: the scanned
/// apps (+ the user's own «Add app…» programs) with their real icons and a
/// search; «Add app…» picks one from disk. Returns the chosen app.
class _AppChooser extends StatefulWidget {
  const _AppChooser({required this.s});
  final _S s;

  @override
  State<_AppChooser> createState() => _AppChooserState();
}

class _AppChooserState extends State<_AppChooser> {
  List<InstalledApp>? _apps;
  String _q = '';

  @override
  void initState() {
    super.initState();
    AppCatalog.instance.apps().then(
      (a) {
        if (mounted) setState(() => _apps = a);
      },
      onError: (Object _) {
        if (mounted) setState(() => _apps = const []);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final q = _q.trim().toLowerCase();
    final rows = [
      for (final a in _apps ?? const <InstalledApp>[])
        if (q.isEmpty ||
            a.label.toLowerCase().contains(q) ||
            a.packageName.toLowerCase().contains(q))
          a,
    ];
    return AlertDialog(
      title: Text(s.g('chooseApp')),
      content: SizedBox(
        width: 440,
        height: 420,
        child: Column(
          children: [
            TextField(
              key: const ValueKey('win-quota-app-search'),
              autofocus: true,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: s.g('searchApps'),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AddAppButton(onAdded: (a) => Navigator.of(context).pop(a)),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: _apps == null
                  ? const Center(child: CircularProgressIndicator())
                  : rows.isEmpty
                  ? Center(
                      child: Text(
                        s.g('noApps'),
                        style: TextStyle(color: AethColors.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (_, i) {
                        final a = rows[i];
                        return ListTile(
                          key: ValueKey('win-quota-app-${a.packageName}'),
                          dense: true,
                          leading: AppIconImage(
                            packageName: a.packageName,
                            label: a.label,
                            size: 28,
                          ),
                          title: Text(
                            a.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            a.packageName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: TextDirection.ltr,
                          ),
                          onTap: () => Navigator.of(context).pop(a),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.g('cancel')),
        ),
      ],
    );
  }
}

/// S3.11 item 11 — the Limits screen's wording tables (key → [en, fa, ru,
/// zh, tk]) for the completeness test.
@visibleForTesting
Map<String, List<String>> winQuotaStringTables() => _S.tables;
