// Phase 1.2 × IAPE — decision 4 (2026-12-15): the one notice shown after
// Android revoked AETHONE's VPN (another VPN / Settings / consent gone).
// All five locales carry their own text (fa is the owner's exact wording;
// tk is a translation pending a native-speaker review). It never names the
// other app (AETHONE cannot know who took the VPN) and only tells the user
// to reconnect themselves — nothing reconnects automatically.
part of 'app_strings.dart';

extension RevokeNoticeStrings on AppStrings {
  String get revokeNoticeTitle => _v['revokeNoticeTitle']!;
  String get revokeNoticeBody => _v['revokeNoticeBody']!;
}

const Map<String, String> _revokeNoticeFa = {
  'revokeNoticeTitle': 'اتصال VPN متوقف شد',
  'revokeNoticeBody':
      'مالکیت اتصال VPN تغییر کرده است. برای اتصال مجدد، ایتن را باز کنید و دوباره دکمهٔ اتصال را بزنید.',
};

const Map<String, String> _revokeNoticeEn = {
  'revokeNoticeTitle': 'VPN connection stopped',
  'revokeNoticeBody':
      'Ownership of the VPN connection has changed. To reconnect, open AETHONE and tap the Connect button again.',
};

const Map<String, String> _revokeNoticeRu = {
  'revokeNoticeTitle': 'VPN-подключение остановлено',
  'revokeNoticeBody':
      'Владелец VPN-подключения изменился. Чтобы подключиться снова, откройте AETHONE и ещё раз нажмите кнопку подключения.',
};

const Map<String, String> _revokeNoticeZh = {
  'revokeNoticeTitle': 'VPN 连接已停止',
  'revokeNoticeBody': 'VPN 连接的所有权已变更。如需重新连接，请打开 AETHONE 并再次点击连接按钮。',
};

const Map<String, String> _revokeNoticeTk = {
  'revokeNoticeTitle': 'VPN birikmesi togtadyldy',
  'revokeNoticeBody':
      'VPN birikmesiniň eýesi üýtgedi. Täzeden birikmek üçin AETHONE-ni açyň we birikmek düwmesine ýene bir gezek basyň.',
};
