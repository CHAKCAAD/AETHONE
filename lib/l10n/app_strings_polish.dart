// UI polish 12-11 — the strings of the ping readout / splash / onboarding /
// settings polish round, in all five languages (fa is the design
// language). test/app_meta_test.dart reads every getter in every locale.
part of 'app_strings.dart';

extension PolishStrings on AppStrings {
  /// Semantics/tooltip of the tappable ping readout.
  String get pingRefresh => _v['pingRefresh']!;

  /// Semantics while the one ping sample is being taken.
  String get pingMeasuring => _v['pingMeasuring']!;

  /// The readout when the sample could not be taken (tap to retry).
  String get pingUnavailable => _v['pingUnavailable']!;
}

const Map<String, String> _polishFa = {
  'pingRefresh': 'برای سنجش دوباره پینگ لمس کنید',
  'pingMeasuring': 'در حال سنجش پینگ',
  'pingUnavailable': '— ms',
};

const Map<String, String> _polishEn = {
  'pingRefresh': 'Tap to measure the ping again',
  'pingMeasuring': 'Measuring ping',
  'pingUnavailable': '— ms',
};

const Map<String, String> _polishRu = {
  'pingRefresh': 'Нажмите, чтобы измерить пинг снова',
  'pingMeasuring': 'Измеряем пинг',
  'pingUnavailable': '— мс',
};

const Map<String, String> _polishZh = {
  'pingRefresh': '轻触以重新测量延迟',
  'pingMeasuring': '正在测量延迟',
  'pingUnavailable': '— ms',
};

const Map<String, String> _polishTk = {
  'pingRefresh': 'Pingi täzeden ölçmek üçin basyň',
  'pingMeasuring': 'Ping ölçülýär',
  'pingUnavailable': '— ms',
};
