// Phase 1.2 × IAPE — decision 4 (2026-12-15): the one notice shown after
// Android revoked AETHONE's VPN (another VPN / Settings / consent gone).
// All five locales carry their own text (fa is the owner's exact wording;
// tk: status PENDING NATIVE REVIEW — not native-approved, see
// docs/l10n-review-status.md). It never names the
// other app (AETHONE cannot know who took the VPN) and only tells the user
// to reconnect themselves — nothing reconnects automatically.
part of 'app_strings.dart';

extension RevokeNoticeStrings on AppStrings {
  String get revokeNoticeTitle => _v['revokeNoticeTitle']!;
  String get revokeNoticeBody => _v['revokeNoticeBody']!;

  /// Decision 3 (v2, 2026-12-15): the name / description of the notice's
  /// own Android channel (`aethone_vpn_revoke`), in the app's language.
  String get revokeChannelName => _v['revokeChannelName']!;
  String get revokeChannelDescription => _v['revokeChannelDescription']!;
}

const Map<String, String> _revokeNoticeFa = {
  'revokeNoticeTitle': 'اتصال VPN متوقف شد',
  'revokeNoticeBody':
      'مالکیت اتصال VPN تغییر کرده است. برای اتصال مجدد، ایتن را باز کنید و دوباره دکمهٔ اتصال را بزنید.',
  'revokeChannelName': 'هشدارهای اتصال VPN',
  'revokeChannelDescription':
      'یک بار نمایش داده می‌شود وقتی اندروید VPN ایتن را متوقف کند (برنامهٔ VPN دیگر یا تنظیمات). جدا از اعلان تونل در حال اجرا.',
};

const Map<String, String> _revokeNoticeEn = {
  'revokeNoticeTitle': 'VPN connection stopped',
  'revokeNoticeBody':
      'Ownership of the VPN connection has changed. To reconnect, open AETHONE and tap the Connect button again.',
  'revokeChannelName': 'VPN connection alerts',
  'revokeChannelDescription':
      'Shown once when Android stops AETHONE\'s VPN (another VPN app or Settings took it). Separate from the running-tunnel notification.',
};

const Map<String, String> _revokeNoticeRu = {
  'revokeNoticeTitle': 'VPN-подключение остановлено',
  'revokeNoticeBody':
      'Владелец VPN-подключения изменился. Чтобы подключиться снова, откройте AETHONE и ещё раз нажмите кнопку подключения.',
  'revokeChannelName': 'Оповещения о VPN-подключении',
  'revokeChannelDescription':
      'Показывается один раз, когда Android останавливает VPN AETHONE (его забрало другое VPN-приложение или настройки). Отдельно от уведомления о работающем туннеле.',
};

const Map<String, String> _revokeNoticeZh = {
  'revokeNoticeTitle': 'VPN 连接已停止',
  'revokeNoticeBody': 'VPN 连接的所有权已变更。如需重新连接，请打开 AETHONE 并再次点击连接按钮。',
  'revokeChannelName': 'VPN 连接提醒',
  'revokeChannelDescription':
      '当 Android 停止 AETHONE 的 VPN（被其他 VPN 应用或系统设置接管）时显示一次。与隧道运行通知分开。',
};

const Map<String, String> _revokeNoticeTk = {
  'revokeNoticeTitle': 'VPN birikmesi togtadyldy',
  'revokeNoticeBody':
      'VPN birikmesiniň eýesi üýtgedi. Täzeden birikmek üçin AETHONE-ni açyň we birikmek düwmesine ýene bir gezek basyň.',
  'revokeChannelName': 'VPN birikmesi barada duýduryşlar',
  'revokeChannelDescription':
      'Android AETHONE-niň VPN-ini togtadanda (başga VPN programmasy ýa-da Sazlamalar ony alanda) bir gezek görkezilýär. Işleýän tunnel bildirişinden aýratyn.',
};
