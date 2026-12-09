/// Family Shield — the parent lock page: create the PATTERN (draw it, then
/// draw it again; no default exists), unlock with the native backoff
/// (attempts left / locked-until countdown), optional biometric unlock
/// (off by default; the pattern is always the fallback), the one-time
/// recovery code (shown once after setup / change), recovery → new pattern,
/// and change (also the switch from an old numeric PIN to a pattern).
///
/// Installs whose parent lock was set before the pattern lock still hold a
/// numeric PIN (`kind = pin`): unlock asks for that PIN until the parent
/// switches. Native (ParentPin.kt) decides every outcome; this page only
/// renders the answers.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../shield/shield_client.dart';
import '../../shield/shield_controller.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import 'pattern_lock.dart';
import 'shield_widgets.dart';

enum ShieldPinMode { setup, unlock, change, recover }

class ShieldPinPage extends StatefulWidget {
  const ShieldPinPage({
    super.key,
    required this.store,
    required this.controller,
    required this.mode,
    this.clock,
    this.autoBiometric = true,
  });

  final ConnectionStore store;
  final ShieldController controller;
  final ShieldPinMode mode;

  /// test seam for the lock countdown
  final DateTime Function()? clock;

  /// unlock mode: open the biometric prompt at once when it is enabled
  final bool autoBiometric;

  @override
  State<ShieldPinPage> createState() => _ShieldPinPageState();
}

class _ShieldPinPageState extends State<ShieldPinPage> {
  late ShieldPinMode _mode = widget.mode;
  final _a = TextEditingController();
  final _grid = PatternLockController();
  String? _error;
  String? _info;
  bool _expired = false;
  String? _recoveryCode;
  bool _busy = false;
  int _lockedUntil = 0;
  Timer? _tick;
  bool _forced = false; // recovery → a new pattern must be set

  /// the first drawing while creating a pattern (null = step 1)
  String? _first;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  ShieldController get _c => widget.controller;

  /// unlock with the stored kind: an old install may still hold a PIN
  bool get _legacyPinUnlock => _mode == ShieldPinMode.unlock && _c.pin?.isPattern == false;

  bool get _bioReady =>
      _mode == ShieldPinMode.unlock && _c.pin?.biometric == true && _c.pin?.biometricOffered == true;

  @override
  void initState() {
    super.initState();
    if (_c.expiredNotice && _mode == ShieldPinMode.unlock) {
      _c.expiredNotice = false;
      _expired = true;
    }
    _setLock(_c.pin?.lockedUntil ?? 0);
    if (_mode == ShieldPinMode.unlock && widget.autoBiometric && _bioReady && !_locked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _biometric();
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _a.dispose();
    _grid.dispose();
    super.dispose();
  }

  void _setLock(int until) {
    _lockedUntil = until;
    _tick?.cancel();
    if (until > _now().millisecondsSinceEpoch) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {});
        if (_now().millisecondsSinceEpoch >= _lockedUntil) _tick?.cancel();
      });
    }
  }

  bool get _locked => _lockedUntil > _now().millisecondsSinceEpoch;

  String _left() {
    final ms = _lockedUntil - _now().millisecondsSinceEpoch;
    final sec = ms <= 0 ? 0 : (ms / 1000).ceil();
    String two(int v) => v.toString().padLeft(2, '0');
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  void _clearMessages() {
    _error = null;
    _info = null;
    _expired = false;
  }

  void _handleFail(AppStrings t, ShieldAnswer a, {required bool pattern}) {
    final until = (a['lockedUntil'] as num?)?.toInt() ?? 0;
    if (a.error == 'wrong-pin') {
      _setLock(until);
      final left = (a['attemptsBeforeLock'] as num?)?.toInt() ?? 0;
      _error = _locked ? null : (pattern ? t.fsPatWrong(left) : t.fsPinWrong(left));
    } else if (a.error == 'locked') {
      _setLock(until);
      _error = null;
    } else {
      _error = t.fsError(a.error, a.detail);
    }
  }

  // ------------------------------------------------------------ pattern

  Future<void> _onPattern(String dots) async {
    final t = AppStrings.of(context);
    if (_busy) return;
    switch (_mode) {
      case ShieldPinMode.setup:
      case ShieldPinMode.change:
        if (_first == null) {
          setState(() {
            _clearMessages();
            _first = dots;
          });
          _grid.success();
          return;
        }
        if (_first != dots) {
          setState(() {
            _first = null;
            _error = t.fsPatMismatch;
          });
          _grid.error();
          return;
        }
        setState(() {
          _busy = true;
          _clearMessages();
        });
        final r = _mode == ShieldPinMode.setup ? await _c.setupPattern(dots) : await _c.changePattern(dots);
        if (!mounted) return;
        final saved = r.ok && r['recoveryCode'] is String;
        setState(() {
          _busy = false;
          if (saved) {
            _recoveryCode = r['recoveryCode'] as String;
            if (_mode == ShieldPinMode.change) _info = t.fsPatChanged;
          } else {
            _first = null;
            _error = t.fsError(r.error, r.detail);
          }
        });
        if (!saved) _grid.error();
      case ShieldPinMode.unlock:
        if (_locked) return;
        setState(() {
          _busy = true;
          _clearMessages();
        });
        final r = await _c.verifyPattern(dots);
        if (!mounted) return;
        if (r.ok) {
          _grid.success();
          Navigator.of(context).pop(true);
          return;
        }
        setState(() {
          _busy = false;
          _handleFail(t, r, pattern: true);
        });
        _grid.error();
      case ShieldPinMode.recover:
        break; // the recovery code is typed, not drawn
    }
  }

  void _tooShort() {
    final t = AppStrings.of(context);
    setState(() => _error = t.fsPatTooShort);
  }

  // ---------------------------------------- legacy PIN / recovery (typed)

  Future<void> _submitTyped() async {
    final t = AppStrings.of(context);
    if (_busy) return;
    setState(_clearMessages);
    final a = _a.text.trim();
    if (_locked || a.isEmpty) return;
    setState(() => _busy = true);
    if (_mode == ShieldPinMode.unlock) {
      final r = await _c.verifyPin(a);
      if (!mounted) return;
      if (r.ok) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _busy = false;
        _a.clear();
        _handleFail(t, r, pattern: false);
      });
      return;
    }
    // recover
    final r = await _c.recover(a);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _a.clear();
      if (r.ok) {
        _forced = true;
        _first = null;
        _mode = ShieldPinMode.change;
        _info = t.fsRecoveryAccepted;
      } else {
        _handleFail(t, r, pattern: false);
      }
    });
  }

  // ---------------------------------------------------------- biometric

  Future<void> _biometric() async {
    final t = AppStrings.of(context);
    if (_busy || _locked) return;
    setState(() {
      _busy = true;
      _clearMessages();
    });
    final r = await _c.unlockBiometric(
      title: t.fsBioPromptTitle,
      subtitle: t.fsBioPromptSub,
      negative: _c.pin?.isPattern == false ? t.fsBioPromptNegativePin : t.fsBioPromptNegative,
    );
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      // the parent chose the pattern: no error line
      if (r.error == 'biometric-cancelled') return;
      if (r.error == 'biometric-invalidated') {
        _error = t.fsBioInvalidated;
      } else {
        _handleFail(t, r, pattern: true);
      }
    });
  }

  // -------------------------------------------------------------- views

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final switching = _mode == ShieldPinMode.change && _c.pin?.isPattern == false && !_forced;
    final title = switch (_mode) {
      ShieldPinMode.setup => t.fsPatSetupTitle,
      ShieldPinMode.unlock => _legacyPinUnlock ? t.fsPinUnlockTitle : t.fsPatUnlockTitle,
      ShieldPinMode.change => switching ? t.fsPatSwitchTitle : t.fsPatChangeTitle,
      ShieldPinMode.recover => t.fsPinRecoverTitle,
    };
    final subtitle = switch (_mode) {
      ShieldPinMode.setup || ShieldPinMode.change => _first == null ? t.fsPatDraw : t.fsPatConfirm,
      ShieldPinMode.unlock => _legacyPinUnlock ? null : t.fsPatUnlockHint,
      ShieldPinMode.recover => null,
    };
    return PopScope(
      // after a recovery the new pattern must be set before leaving
      canPop: !_forced || _recoveryCode != null,
      child: SubPageFrame(
        store: widget.store,
        title: _recoveryCode == null ? title : t.fsRecoveryTitle,
        subtitle: _recoveryCode == null ? subtitle : null,
        icon: _recoveryCode != null
            ? AppAssets.iconPassword1
            : (_mode == ShieldPinMode.unlock ? AppAssets.iconLock1 : AppAssets.iconCategory),
        children: () => _recoveryCode != null
            ? _recoveryView(t)
            : (_mode == ShieldPinMode.recover || _legacyPinUnlock ? _typedView(t) : _patternView(t)),
      ),
    );
  }

  List<Widget> _notes(AppStrings t) => [
        if (_mode == ShieldPinMode.setup) ...[ShieldNote(t.fsPatNoDefault), const SubSectionGap.betweenRows()],
        if (_expired) ...[
          ShieldNote(t.fsSessionExpired, icon: AppAssets.iconTimeCircle1),
          const SubSectionGap.betweenRows(),
        ],
        if (_info != null) ...[
          ShieldNote(_info!, icon: AppAssets.iconTickCircle),
          const SubSectionGap.betweenRows(),
        ],
        if (_c.pin?.biometricInvalidated == true && _mode == ShieldPinMode.unlock) ...[
          ShieldNote(t.fsBioInvalidated, icon: AppAssets.iconDangerTriangle, tone: AethColors.autoShieldAmber),
          const SubSectionGap.betweenRows(),
        ],
      ];

  Widget _lockedLine(AppStrings t, double s) => Directionality(
        textDirection: appContentDirection(context),
        child: Row(
          key: const ValueKey('shield-pin-locked'),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SvgGlyph(asset: AppAssets.iconTimeCircle1, size: 16 * s, color: AethColors.statusDisconnected),
            SizedBox(width: 8 * s),
            Flexible(
              child: Text(
                _legacyPinUnlock ? t.fsPinLocked(_left()) : t.fsPatLocked(_left()),
                style: settingsDescStyle(s).copyWith(color: AethColors.textPrimary, fontSize: 12 * s),
              ),
            ),
          ],
        ),
      );

  Widget _errorLine(double s, {TextAlign align = TextAlign.center}) => Text(
        _error!,
        key: const ValueKey('shield-pin-error'),
        textAlign: align,
        textDirection: appContentDirection(context),
        style: TextStyle(
          fontFamily: 'IRANYekanX',
          fontWeight: FontWeight.w600,
          fontSize: 12 * s,
          color: AethColors.statusDisconnected,
        ),
      );

  List<Widget> _patternView(AppStrings t) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final creating = _mode == ShieldPinMode.setup || _mode == ShieldPinMode.change;
    final canRecover = _c.pin?.recoveryAvailable == true;
    return [
      ..._notes(t),
      SubSectionCard(
        padding: EdgeInsets.fromLTRB(16 * s, 18 * s, 16 * s, 16 * s),
        child: Column(
          children: [
            if (creating) ...[
              _StepDots(step: _first == null ? 1 : 2, label: t.fsPatStep(_first == null ? 1 : 2)),
              SizedBox(height: 14 * s),
            ],
            Center(
              child: PatternLock(
                key: const ValueKey('shield-pattern'),
                controller: _grid,
                enabled: !_busy && !_locked,
                hidePath: _c.hidePatternPath && !creating,
                semanticLabel: creating ? t.fsPatDraw : t.fsPatUnlockHint,
                onComplete: _onPattern,
                onTooShort: _tooShort,
              ),
            ),
            SizedBox(height: 6 * s),
            AnimatedSize(
              duration: Duration(milliseconds: MotionScope.of(context).recipe.sectionResizeMs),
              child: Column(
                children: [
                  if (_locked) ...[SizedBox(height: 8 * s), _lockedLine(t, s)],
                  if (_error != null) ...[SizedBox(height: 8 * s), _errorLine(s)],
                  if (_busy) ...[
                    SizedBox(height: 8 * s),
                    ShieldText(t.fsPinWorking, secondary: true, size: 11.5),
                  ],
                ],
              ),
            ),
            if (creating) ...[
              SizedBox(height: 10 * s),
              const SubSectionDivider(),
              SettingInfoText(t.fsPatRules),
            ],
          ],
        ),
      ),
      if (creating && _first != null) ...[
        const SubSectionGap.betweenRows(),
        Center(
          child: ShieldSmallButton(
            key: const ValueKey('shield-pattern-restart'),
            label: t.fsPatRedraw,
            icon: AppAssets.iconRedo,
            onTap: () => setState(() {
              _first = null;
              _clearMessages();
              _grid.clear();
            }),
          ),
        ),
      ],
      if (_mode == ShieldPinMode.unlock) ..._unlockExtras(t, s, canRecover, pattern: true),
    ];
  }

  List<Widget> _unlockExtras(AppStrings t, double s, bool canRecover, {required bool pattern}) => [
        if (_bioReady) ...[
          const SubSectionGap.cardToHeading(),
          SettingActionButton(
            keyId: 'shield-bio-unlock',
            label: t.fsBioUse,
            busy: _busy,
            busyLabel: t.fsPinWorking,
            onTap: _biometric,
          ),
        ],
        const SubSectionGap.betweenRows(),
        Center(
          child: canRecover
              ? GestureDetector(
                  key: const ValueKey('shield-pin-forgot'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() {
                    _mode = ShieldPinMode.recover;
                    _clearMessages();
                    _a.clear();
                  }),
                  child: Padding(
                    padding: EdgeInsets.all(10 * s),
                    child: Text(
                      pattern ? t.fsPatForgot : t.fsPinForgot,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontWeight: FontWeight.w600,
                        fontSize: 12 * s,
                        color: AethColors.accentInk,
                      ),
                    ),
                  ),
                )
              : ShieldText(t.fsRecoveryUnavailable, secondary: true, size: 11),
        ),
      ];

  List<Widget> _typedView(AppStrings t) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final isRecover = _mode == ShieldPinMode.recover;
    final canRecover = _c.pin?.recoveryAvailable == true;
    return [
      ..._notes(t),
      if (!isRecover) ...[
        ShieldNote(t.fsPatSwitchHint, icon: AppAssets.iconCategory),
        const SubSectionGap.betweenRows(),
      ],
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TypedField(
              keyId: isRecover ? 'shield-recovery' : 'shield-pin-a',
              controller: _a,
              label: isRecover ? t.fsRecoveryField : t.fsPinField,
              hint: isRecover ? t.fsRecoveryHint : '',
              digits: !isRecover,
              enabled: !_locked && !_busy,
              onSubmit: _submitTyped,
            ),
            if (_locked) ...[SizedBox(height: 12 * s), _lockedLine(t, s)],
            if (_error != null) ...[SizedBox(height: 12 * s), _errorLine(s, align: TextAlign.start)],
          ],
        ),
      ),
      const SubSectionGap.cardToHeading(),
      SettingActionButton(
        keyId: 'shield-pin-submit',
        label: isRecover ? t.fsPinContinue : t.fsUnlock,
        busy: _busy,
        busyLabel: t.fsPinWorking,
        onTap: _submitTyped,
      ),
      if (_mode == ShieldPinMode.unlock) ..._unlockExtras(t, s, canRecover, pattern: false),
    ];
  }

  List<Widget> _recoveryView(AppStrings t) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return [
      if (_info != null) ...[
        ShieldNote(_info!, icon: AppAssets.iconTickCircle),
        const SubSectionGap.betweenRows(),
      ],
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ShieldText(t.fsRecoveryBody, secondary: true),
            SizedBox(height: 14 * s),
            Container(
              padding: EdgeInsets.symmetric(vertical: 16 * s),
              decoration: BoxDecoration(
                color: AethColors.accentContainer,
                borderRadius: BorderRadius.circular(14 * s),
                border: Border.all(color: AethColors.accentBorder),
              ),
              alignment: Alignment.center,
              child: SelectableText(
                _recoveryCode!,
                key: const ValueKey('shield-recovery-code'),
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 18 * s,
                  letterSpacing: 1.6,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: AethColors.accentInk,
                ),
              ),
            ),
          ],
        ),
      ),
      const SubSectionGap.cardToHeading(),
      SettingActionButton(
        keyId: 'shield-recovery-saved',
        label: t.fsRecoverySaved,
        onTap: () => Navigator.of(context).pop(true),
      ),
    ];
  }
}

/// «Step 1 of 2» — two accent pills over the grid while a pattern is created.
class _StepDots extends StatelessWidget {
  const _StepDots({required this.step, required this.label});

  final int step;
  final String label;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    Widget pill(bool on) => AnimatedContainer(
          duration: Duration(milliseconds: recipe.controlMs),
          curve: ClampedCurve(recipe.controlCurve),
          width: on ? 22 * s : 8 * s,
          height: 8 * s,
          decoration: BoxDecoration(
            color: on ? AethColors.accentConnected : AethColors.accentContainer,
            borderRadius: BorderRadius.circular(4 * s),
          ),
        );
    return Column(
      key: ValueKey('shield-pattern-step-$step'),
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          textDirection: appContentDirection(context),
          children: [pill(step == 1), SizedBox(width: 6 * s), pill(step == 2)],
        ),
        SizedBox(height: 6 * s),
        Text(
          label,
          textDirection: appContentDirection(context),
          style: settingsDescStyle(s),
        ),
      ],
    );
  }
}

class _TypedField extends StatelessWidget {
  const _TypedField({
    required this.keyId,
    required this.controller,
    required this.label,
    required this.hint,
    required this.digits,
    required this.enabled,
    this.onSubmit,
  });

  final String keyId;
  final TextEditingController controller;
  final String label;
  final String hint;
  final bool digits;
  final bool enabled;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingLabel(label),
          SizedBox(height: 8 * s),
          TextField(
            key: ValueKey('field-$keyId'),
            controller: controller,
            enabled: enabled,
            obscureText: digits,
            // PINs and codes are Latin, left-to-right in every locale
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.center,
            keyboardType: digits ? TextInputType.number : TextInputType.visiblePassword,
            inputFormatters: digits
                ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)]
                : [LengthLimitingTextInputFormatter(24)],
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: onSubmit == null ? null : (_) => onSubmit!(),
            style: TextStyle(
              fontFamily: 'IRANYekanX',
              fontWeight: FontWeight.w700,
              fontSize: 16 * s,
              letterSpacing: digits ? 6 : 1.5,
              color: AethColors.textPrimary,
            ),
            decoration: shieldFieldDecoration(s, hint: hint),
          ),
        ],
      ),
    );
  }
}
