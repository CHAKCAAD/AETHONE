// GENERATED with the table (see app_strings_shield_table.dart).
part of 'app_strings.dart';

/// Family Shield (phase 3) strings — typed accessors over the AppStrings
/// table. Dynamic families (reasons, categories, presets, errors) resolve
/// through helpers that never fall back to a hard-coded text.
extension ShieldStrings on AppStrings {
  String _fs(String k) => _v[k] ?? AppStrings.forLocale('en')._v[k] ?? k;

  String _fill(String s, {Object? n, Object? d, Object? t}) => s
      .replaceAll('{n}', '${n ?? ''}')
      .replaceAll('{d}', '${d ?? ''}')
      .replaceAll('{t}', '${t ?? ''}');

  String get fsTitle => _fs('fsTitle');
  String get fsSubtitle => _fs('fsSubtitle');
  String get fsAndroidOnly => _fs('fsAndroidOnly');
  String get fsStateProtected => _fs('fsStateProtected');
  String get fsStateDegraded => _fs('fsStateDegraded');
  String get fsStateInactive => _fs('fsStateInactive');
  String get fsStateFailed => _fs('fsStateFailed');
  String get fsStateProtectedDesc => _fs('fsStateProtectedDesc');
  String get fsStateDegradedDesc => _fs('fsStateDegradedDesc');
  String get fsStateInactiveDesc => _fs('fsStateInactiveDesc');
  String get fsStateFailedDesc => _fs('fsStateFailedDesc');
  String get fsReasonsTitle => _fs('fsReasonsTitle');
  String get fsCounters => _fs('fsCounters');
  String get fsDnsBlocked => _fs('fsDnsBlocked');
  String get fsFlowBlocked => _fs('fsFlowBlocked');
  String get fsFlowsKilled => _fs('fsFlowsKilled');
  String get fsCountersNone => _fs('fsCountersNone');
  String get fsEnable => _fs('fsEnable');
  String get fsEnableDesc => _fs('fsEnableDesc');
  String get fsActiveProfile => _fs('fsActiveProfile');
  String get fsNoProfile => _fs('fsNoProfile');
  String get fsManage => _fs('fsManage');
  String get fsNavProfiles => _fs('fsNavProfiles');
  String get fsNavCategories => _fs('fsNavCategories');
  String get fsNavApps => _fs('fsNavApps');
  String get fsNavDomains => _fs('fsNavDomains');
  String get fsNavActivity => _fs('fsNavActivity');
  String get fsNavSettings => _fs('fsNavSettings');
  String get fsNavPin => _fs('fsNavPin');
  String get fsPriorityTitle => _fs('fsPriorityTitle');
  String get fsPri1 => _fs('fsPri1');
  String get fsPri2 => _fs('fsPri2');
  String get fsPri3 => _fs('fsPri3');
  String get fsPri4 => _fs('fsPri4');
  String get fsPri5 => _fs('fsPri5');
  String get fsPri6 => _fs('fsPri6');
  String fsSessionOpen(Object t) => _fill(_fs('fsSessionOpen'), t: t);
  String get fsSessionLocked => _fs('fsSessionLocked');
  String get fsLockNow => _fs('fsLockNow');
  String get fsUnlock => _fs('fsUnlock');
  String get fsRefresh => _fs('fsRefresh');
  String get fsAppliedLive => _fs('fsAppliedLive');
  String get fsSavedNextConnect => _fs('fsSavedNextConnect');
  String fsApplyFailed(Object d) => _fill(_fs('fsApplyFailed'), d: d);
  String get fsObTitle => _fs('fsObTitle');
  String get fsObBody => _fs('fsObBody');
  String get fsObPoint1 => _fs('fsObPoint1');
  String get fsObPoint2 => _fs('fsObPoint2');
  String get fsObPoint3 => _fs('fsObPoint3');
  String get fsObPoint4 => _fs('fsObPoint4');
  String get fsObStart => _fs('fsObStart');
  String get fsObDoneTitle => _fs('fsObDoneTitle');
  String get fsObDoneBody => _fs('fsObDoneBody');
  String get fsObFinish => _fs('fsObFinish');
  String get fsPresetNote => _fs('fsPresetNote');
  String get fsProfilesList => _fs('fsProfilesList');
  String get fsProfileActive => _fs('fsProfileActive');
  String get fsProfileUse => _fs('fsProfileUse');
  String get fsProfileCreate => _fs('fsProfileCreate');
  String get fsProfileName => _fs('fsProfileName');
  String get fsProfileNameHint => _fs('fsProfileNameHint');
  String get fsProfileReset => _fs('fsProfileReset');
  String get fsProfileDelete => _fs('fsProfileDelete');
  String get fsProfileEmpty => _fs('fsProfileEmpty');
  String get fsPresetPick => _fs('fsPresetPick');
  String get fsCatNote => _fs('fsCatNote');
  String get fsCatMandatory => _fs('fsCatMandatory');
  String get fsCatKidsSafeDesc => _fs('fsCatKidsSafeDesc');
  String get fsNoProfileFirst => _fs('fsNoProfileFirst');
  String get fsAppsNote => _fs('fsAppsNote');
  String get fsAppsUnsupported => _fs('fsAppsUnsupported');
  String get fsAppsSearch => _fs('fsAppsSearch');
  String get fsAppsEmpty => _fs('fsAppsEmpty');
  String fsAppsRestricted(Object n) => _fill(_fs('fsAppsRestricted'), n: n);
  String get fsDomBlockTitle => _fs('fsDomBlockTitle');
  String get fsDomBlockNote => _fs('fsDomBlockNote');
  String get fsDomAllowTitle => _fs('fsDomAllowTitle');
  String get fsDomAllowNote => _fs('fsDomAllowNote');
  String get fsDomAdd => _fs('fsDomAdd');
  String get fsDomValue => _fs('fsDomValue');
  String get fsDomHint => _fs('fsDomHint');
  String get fsDomEmpty => _fs('fsDomEmpty');
  String get fsRemove => _fs('fsRemove');
  String get fsPinSetupTitle => _fs('fsPinSetupTitle');
  String get fsPinUnlockTitle => _fs('fsPinUnlockTitle');
  String get fsPinChangeTitle => _fs('fsPinChangeTitle');
  String get fsPinRecoverTitle => _fs('fsPinRecoverTitle');
  String get fsPinRules => _fs('fsPinRules');
  String get fsPinField => _fs('fsPinField');
  String get fsPinNew => _fs('fsPinNew');
  String get fsPinConfirm => _fs('fsPinConfirm');
  String get fsPinMismatch => _fs('fsPinMismatch');
  String get fsPinNoDefault => _fs('fsPinNoDefault');
  String get fsPinContinue => _fs('fsPinContinue');
  String fsPinWrong(Object n) => _fill(_fs('fsPinWrong'), n: n);
  String fsPinLocked(Object t) => _fill(_fs('fsPinLocked'), t: t);
  String get fsPinWorking => _fs('fsPinWorking');
  String get fsPinForgot => _fs('fsPinForgot');
  String get fsRecoveryField => _fs('fsRecoveryField');
  String get fsRecoveryHint => _fs('fsRecoveryHint');
  String get fsRecoveryUnavailable => _fs('fsRecoveryUnavailable');
  String get fsRecoveryTitle => _fs('fsRecoveryTitle');
  String get fsRecoveryBody => _fs('fsRecoveryBody');
  String get fsRecoverySaved => _fs('fsRecoverySaved');
  String get fsRecoveryAccepted => _fs('fsRecoveryAccepted');
  String get fsPinChanged => _fs('fsPinChanged');
  String get fsPinIsSet => _fs('fsPinIsSet');
  String get fsPinNotSet => _fs('fsPinNotSet');
  String get fsSessionExpired => _fs('fsSessionExpired');
  String get fsActNote => _fs('fsActNote');
  String get fsActRange24h => _fs('fsActRange24h');
  String get fsActRange7d => _fs('fsActRange7d');
  String get fsActRange30d => _fs('fsActRange30d');
  String get fsActEmpty => _fs('fsActEmpty');
  String get fsActTotal => _fs('fsActTotal');
  String fsActLevel(Object n) => _fill(_fs('fsActLevel'), n: n);
  String get fsActLocked => _fs('fsActLocked');
  String get fsSetStrict => _fs('fsSetStrict');
  String get fsSetStrictDesc => _fs('fsSetStrictDesc');
  String get fsSetDot => _fs('fsSetDot');
  String get fsSetQuic => _fs('fsSetQuic');
  String get fsSetAltDns => _fs('fsSetAltDns');
  String get fsSetDirectIp => _fs('fsSetDirectIp');
  String get fsSetDirectIpDesc => _fs('fsSetDirectIpDesc');
  String get fsSetUnknown => _fs('fsSetUnknown');
  String get fsSetUnknownDesc => _fs('fsSetUnknownDesc');
  String get fsSetUnknownAllow => _fs('fsSetUnknownAllow');
  String get fsSetUnknownBlock => _fs('fsSetUnknownBlock');
  String get fsSetLogging => _fs('fsSetLogging');
  String get fsSetLoggingDesc => _fs('fsSetLoggingDesc');
  String get fsSetRetention => _fs('fsSetRetention');
  String fsDays(Object n) => _fill(_fs('fsDays'), n: n);
  String get fsSetBackup => _fs('fsSetBackup');
  String get fsSetExport => _fs('fsSetExport');
  String get fsSetImport => _fs('fsSetImport');
  String get fsSetBackupNote => _fs('fsSetBackupNote');
  String get fsSetExported => _fs('fsSetExported');
  String get fsSetImported => _fs('fsSetImported');
  String get fsSetExclusions => _fs('fsSetExclusions');
  String get fsSetExclusionsNone => _fs('fsSetExclusionsNone');
  String get fsSetExclusionsAll => _fs('fsSetExclusionsAll');
  String get fsSetChangePin => _fs('fsSetChangePin');
  String get fsSetChangePinDesc => _fs('fsSetChangePinDesc');
  String get fsSecurity => _fs('fsSecurity');
  String get fsSep => _fs('fsSep');

  bool _has(String k) => _v.containsKey(k);

  String _clean(String s) => s.replaceAll(' ()', '').replaceAll('（）', '').replaceAll('()', '');

  // ---- parent pattern lock + biometric unlock
  String get fsPatSetupTitle => _fs('fsPatSetupTitle');
  String get fsPatDraw => _fs('fsPatDraw');
  String get fsPatConfirm => _fs('fsPatConfirm');
  String fsPatStep(Object n) => _fill(_fs('fsPatStep'), n: n);
  String get fsPatMismatch => _fs('fsPatMismatch');
  String get fsPatTooShort => _fs('fsPatTooShort');
  String get fsPatRedraw => _fs('fsPatRedraw');
  String get fsPatRules => _fs('fsPatRules');
  String get fsPatNoDefault => _fs('fsPatNoDefault');
  String get fsPatUnlockTitle => _fs('fsPatUnlockTitle');
  String get fsPatUnlockHint => _fs('fsPatUnlockHint');
  String fsPatWrong(Object n) => _fill(_fs('fsPatWrong'), n: n);
  String fsPatLocked(Object t) => _fill(_fs('fsPatLocked'), t: t);
  String get fsPatChangeTitle => _fs('fsPatChangeTitle');
  String get fsPatChangeDesc => _fs('fsPatChangeDesc');
  String get fsPatChanged => _fs('fsPatChanged');
  String get fsPatSwitchTitle => _fs('fsPatSwitchTitle');
  String get fsPatSwitchDesc => _fs('fsPatSwitchDesc');
  String get fsPatSwitchHint => _fs('fsPatSwitchHint');
  String get fsPatForgot => _fs('fsPatForgot');
  String get fsPatHidePath => _fs('fsPatHidePath');
  String get fsPatHidePathDesc => _fs('fsPatHidePathDesc');
  String get fsPatIsSet => _fs('fsPatIsSet');
  String get fsPatIsSetBio => _fs('fsPatIsSetBio');
  String get fsPatNotSet => _fs('fsPatNotSet');
  String get fsPatLegacyPin => _fs('fsPatLegacyPin');
  String get fsNavLock => _fs('fsNavLock');
  String get fsSecuritySub => _fs('fsSecuritySub');
  String get fsCountersSub => _fs('fsCountersSub');
  String get fsManageSub => _fs('fsManageSub');
  String get fsPrioritySub => _fs('fsPrioritySub');
  String get fsCancel => _fs('fsCancel');
  String get fsBioTitle => _fs('fsBioTitle');
  String get fsBioDesc => _fs('fsBioDesc');
  String get fsBioWarnTitle => _fs('fsBioWarnTitle');
  String get fsBioWarnBody => _fs('fsBioWarnBody');
  String get fsBioWarnConfirm => _fs('fsBioWarnConfirm');
  String get fsBioUse => _fs('fsBioUse');
  String get fsBioPromptTitle => _fs('fsBioPromptTitle');
  String get fsBioPromptSub => _fs('fsBioPromptSub');
  String get fsBioPromptNegative => _fs('fsBioPromptNegative');
  String get fsBioPromptNegativePin => _fs('fsBioPromptNegativePin');
  String get fsBioEnabled => _fs('fsBioEnabled');
  String get fsBioDisabled => _fs('fsBioDisabled');
  String get fsBioInvalidated => _fs('fsBioInvalidated');
  String fsBioUnavailable(String reason) =>
      _has('fsBioUnavail_$reason') ? _fs('fsBioUnavail_$reason') : _fs('fsBioUnavail_unavailable');

  /// A native / client status reason code → its localized line.
  String fsReason(String key, String? detail) {
    final k = 'fsR_$key';
    if (_has(k)) return _clean(_fill(_fs(k), d: detail ?? ''));
    return _fill(_fs('fsR_other'), d: detail == null ? key : '$key:$detail');
  }

  String fsPreset(String preset) => _has('fsPreset_$preset') ? _fs('fsPreset_$preset') : preset;
  String fsPresetDesc(String preset) => _has('fsPresetDesc_$preset') ? _fs('fsPresetDesc_$preset') : '';
  String fsCategory(String c) => _has('fsCat_$c') ? _fs('fsCat_$c') : c;
  String fsKind(String k) => _has('fsKind_$k') ? _fs('fsKind_$k') : k;
  String fsExState(String s) => _has('fsEx_$s') ? _fs('fsEx_$s') : s;

  /// `weak-pin:<problem>` and the other ShieldAdmin error codes.
  String fsError(String? code, [String? detail]) {
    final c = code ?? 'generic';
    if (c.startsWith('weak-pattern:')) {
      final p = c.substring('weak-pattern:'.length);
      return _has('fsWeakPat_$p') ? _fs('fsWeakPat_$p') : _fs('fsPatRules');
    }
    if (c.startsWith('weak-pin:')) {
      final p = c.substring('weak-pin:'.length);
      return _has('fsWeak_$p') ? _fs('fsWeak_$p') : _fs('fsPinRules');
    }
    if (_has('fsErr_$c')) return _clean(_fill(_fs('fsErr_$c'), d: detail ?? ''));
    return _fill(_fs('fsErr_generic'), d: c);
  }

  String fsActKind(String kind) =>
      _has('fsActKind_$kind') ? _fs('fsActKind_$kind') : _fill(_fs('fsActKind_other'), d: kind);

  /// The raw Family Shield table of one language (key-coverage tests).
  static Map<String, String> shieldTable(String lang) => switch (lang) {
        'fa' => _shieldFa,
        'en' => _shieldEn,
        'ru' => _shieldRu,
        'zh' => _shieldZh,
        'tk' => _shieldTk,
        _ => const <String, String>{},
      };
}
