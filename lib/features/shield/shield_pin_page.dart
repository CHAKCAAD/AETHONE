/// Family Shield — parent PIN: setup (no default PIN), unlock with the
/// native backoff (attempts left / locked-until countdown), one-time
/// recovery code (shown once after setup / change), recovery → new PIN,
/// and change. Native (ParentPin.kt) decides every outcome; this page only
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
import 'shield_widgets.dart';

enum ShieldPinMode { setup, unlock, change, recover }

class ShieldPinPage extends StatefulWidget {
  const ShieldPinPage({
    super.key,
    required this.store,
    required this.controller,
    required this.mode,
    this.clock,
  });

  final ConnectionStore store;
  final ShieldController controller;
  final ShieldPinMode mode;

  /// test seam for the lock countdown
  final DateTime Function()? clock;

  @override
  State<ShieldPinPage> createState() => _ShieldPinPageState();
}

class _ShieldPinPageState extends State<ShieldPinPage> {
  late ShieldPinMode _mode = widget.mode;
  final _a = TextEditingController();
  final _b = TextEditingController();
  String? _error;
  String? _info;
  bool _expired = false;
  String? _recoveryCode;
  bool _busy = false;
  int _lockedUntil = 0;
  Timer? _tick;
  bool _forced = false; // recovery → a new PIN must be set

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    if (c.expiredNotice && _mode == ShieldPinMode.unlock) {
      c.expiredNotice = false;
      _expired = true;
    }
    _setLock(c.pin?.lockedUntil ?? 0);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _a.dispose();
    _b.dispose();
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

  void _handleFail(AppStrings t, ShieldAnswer a) {
    final until = (a['lockedUntil'] as num?)?.toInt() ?? 0;
    if (a.error == 'wrong-pin') {
      _setLock(until);
      final left = (a['attemptsBeforeLock'] as num?)?.toInt() ?? 0;
      _error = _locked ? null : t.fsPinWrong(left);
    } else if (a.error == 'locked') {
      _setLock(until);
      _error = null;
    } else {
      _error = t.fsError(a.error, a.detail);
    }
  }

  Future<void> _submit() async {
    final t = AppStrings.of(context);
    final c = widget.controller;
    if (_busy) return;
    setState(() {
      _error = null;
      _info = null;
      _expired = false;
    });
    final a = _a.text.trim();
    final b = _b.text.trim();
    switch (_mode) {
      case ShieldPinMode.setup:
      case ShieldPinMode.change:
        if (a != b) {
          setState(() => _error = t.fsPinMismatch);
          return;
        }
        setState(() => _busy = true);
        final r = _mode == ShieldPinMode.setup ? await c.setupPin(a) : await c.changePin(a);
        if (!mounted) return;
        setState(() {
          _busy = false;
          if (r.ok && r['recoveryCode'] is String) {
            _recoveryCode = r['recoveryCode'] as String;
            if (_mode == ShieldPinMode.change) _info = t.fsPinChanged;
          } else {
            _error = t.fsError(r.error, r.detail);
          }
        });
      case ShieldPinMode.unlock:
        if (_locked) return;
        setState(() => _busy = true);
        final r = await c.verifyPin(a);
        if (!mounted) return;
        if (r.ok) {
          Navigator.of(context).pop(true);
          return;
        }
        setState(() {
          _busy = false;
          _a.clear();
          _handleFail(t, r);
        });
      case ShieldPinMode.recover:
        if (_locked) return;
        setState(() => _busy = true);
        final r = await c.recover(a);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _a.clear();
          if (r.ok) {
            _forced = true;
            _mode = ShieldPinMode.change;
            _info = t.fsRecoveryAccepted;
          } else {
            _handleFail(t, r);
          }
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final title = switch (_mode) {
      ShieldPinMode.setup => t.fsPinSetupTitle,
      ShieldPinMode.unlock => t.fsPinUnlockTitle,
      ShieldPinMode.change => t.fsPinChangeTitle,
      ShieldPinMode.recover => t.fsPinRecoverTitle,
    };
    return PopScope(
      // after a recovery the new PIN must be set before leaving
      canPop: !_forced || _recoveryCode != null,
      child: SubPageFrame(
        store: widget.store,
        title: _recoveryCode == null ? title : t.fsRecoveryTitle,
        icon: _recoveryCode == null ? AppAssets.iconLock1 : AppAssets.iconPassword1,
        children: () => _recoveryCode != null ? _recoveryView(t) : _formView(t),
      ),
    );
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
              padding: EdgeInsets.symmetric(vertical: 14 * s),
              decoration: BoxDecoration(
                color: AethColors.sheetDescCard,
                borderRadius: BorderRadius.circular(14 * s),
              ),
              alignment: Alignment.center,
              child: SelectableText(
                _recoveryCode!,
                key: const ValueKey('shield-recovery-code'),
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 17 * s,
                  letterSpacing: 1.5,
                  color: AethColors.textPrimary,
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

  List<Widget> _formView(AppStrings t) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final twoFields = _mode == ShieldPinMode.setup || _mode == ShieldPinMode.change;
    final isRecover = _mode == ShieldPinMode.recover;
    final canRecover = widget.controller.pin?.recoveryAvailable == true;
    return [
      if (_mode == ShieldPinMode.setup) ...[ShieldNote(t.fsPinNoDefault), const SubSectionGap.betweenRows()],
      if (_expired) ...[
        ShieldNote(t.fsSessionExpired, icon: AppAssets.iconTimeCircle1),
        const SubSectionGap.betweenRows(),
      ],
      if (_info != null) ...[
        ShieldNote(_info!, icon: AppAssets.iconTickCircle),
        const SubSectionGap.betweenRows(),
      ],
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PinField(
              keyId: isRecover ? 'shield-recovery' : 'shield-pin-a',
              controller: _a,
              label: isRecover ? t.fsRecoveryField : (_mode == ShieldPinMode.change ? t.fsPinNew : t.fsPinField),
              hint: isRecover ? t.fsRecoveryHint : '',
              digits: !isRecover,
              enabled: !_locked && !_busy,
              onSubmit: twoFields ? null : _submit,
            ),
            if (twoFields) ...[
              SizedBox(height: 12 * s),
              _PinField(
                keyId: 'shield-pin-b',
                controller: _b,
                label: t.fsPinConfirm,
                hint: '',
                digits: true,
                enabled: !_busy,
                onSubmit: _submit,
              ),
              SizedBox(height: 10 * s),
              SettingInfoText(t.fsPinRules),
            ],
            if (_locked) ...[
              SizedBox(height: 12 * s),
              Directionality(
                textDirection: appContentDirection(context),
                child: Row(
                  key: const ValueKey('shield-pin-locked'),
                  children: [
                    SvgGlyph(asset: AppAssets.iconTimeCircle1, size: 16 * s, color: AethColors.statusDisconnected),
                    SizedBox(width: 8 * s),
                    Expanded(child: ShieldText(t.fsPinLocked(_left()), size: 11.5)),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              SizedBox(height: 12 * s),
              Text(
                _error!,
                key: const ValueKey('shield-pin-error'),
                textDirection: appContentDirection(context),
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w600,
                  fontSize: 11.5 * s,
                  color: AethColors.statusDisconnected,
                ),
              ),
            ],
          ],
        ),
      ),
      const SubSectionGap.cardToHeading(),
      SettingActionButton(
        keyId: 'shield-pin-submit',
        label: _mode == ShieldPinMode.unlock ? t.fsUnlock : t.fsPinContinue,
        busy: _busy,
        busyLabel: t.fsPinWorking,
        onTap: _submit,
      ),
      if (_mode == ShieldPinMode.unlock) ...[
        const SubSectionGap.betweenRows(),
        Center(
          child: canRecover
              ? GestureDetector(
                  key: const ValueKey('shield-pin-forgot'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() {
                    _mode = ShieldPinMode.recover;
                    _error = null;
                    _info = null;
                    _expired = false;
                    _a.clear();
                  }),
                  child: Padding(
                    padding: EdgeInsets.all(8 * s),
                    child: ShieldText(t.fsPinForgot, size: 11.5),
                  ),
                )
              : ShieldText(t.fsRecoveryUnavailable, secondary: true, size: 11),
        ),
      ],
    ];
  }
}

class _PinField extends StatelessWidget {
  const _PinField({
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
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12 * s),
      borderSide: BorderSide.none,
    );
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
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(
                fontFamily: 'IRANYekanX',
                fontSize: 13 * s,
                color: AethColors.textSecondary,
              ),
              filled: true,
              fillColor: AethColors.sheetDescCard,
              contentPadding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 12 * s),
              border: border,
              enabledBorder: border,
              disabledBorder: border,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12 * s),
                borderSide: const BorderSide(color: AethColors.accentConnected),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
