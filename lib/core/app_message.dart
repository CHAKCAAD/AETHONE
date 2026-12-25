/// S3.10 (item 14) — the ONE on-screen message surface of the app.
///
/// Replaces every bottom Material SnackBar («پیام‌های روی صفحه … بعد از
/// مدتی خودکار بسته بشن، ظاهرشون با زبان طراحی اپ هماهنگ باشه، در تم روز
/// و شب درست دیده بشن، راحت بسته بشن و بالای صفحه نمایش داده بشن»):
///
///  * shown at the TOP of the screen (under the status bar / the desktop
///    title bar — the root overlay lives inside the desktop frame), in a
///    floating card of the app's own vocabulary: the sheet surface, a
///    hairline border, the card radius, the IRANYekanX type and a tone
///    disc (info / success = accent, warning, error = the semantic tones),
///    all read from the live palette, so day and night both read right;
///  * AUTO-DISMISSES after [AppMessage.defaultDuration] (an action note
///    gets [AppMessage.actionDuration]; accessible navigation doubles the
///    time) — S3.11 item 6: NEVER longer than [AppMessage.maxDuration]
///    (5 s), whatever a caller asks for; the countdown pauses while a
///    mouse hovers it (the user is reading it — the only way it stays);
///  * dismissed at any time by its close button, a swipe sideways or a
///    flick up; a new message replaces the current one (never a queue of
///    stale notes);
///  * Semantics: a live region carrying the whole text, a labelled close
///    button and the action as a button;
///  * reduced motion (the platform's disable-animations flag) = no slide,
///    the card simply appears / disappears.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'design_tokens.dart';
import 'motion.dart';

/// What the message is about — picks the tone disc's colour and glyph.
enum AppMessageTone { info, success, warning, error }

abstract final class AppMessage {
  /// A plain note.
  static const Duration defaultDuration = Duration(seconds: 4);

  /// A note that carries an action button (time to reach it). S3.11
  /// item 6: was 7 s, now the 5 s cap.
  static const Duration actionDuration = Duration(seconds: 5);

  /// S3.11 item 6 — the longest any message stays on screen by itself
  /// (owner: «حداکثر ۵ ثانیه»). A longer request is cut to this; a shorter
  /// one keeps its value.
  static const Duration maxDuration = Duration(seconds: 5);

  /// The time a message really stays: [requested] (or the default for its
  /// kind), doubled under accessible navigation, never above [maxDuration].
  static Duration effectiveDuration({Duration? requested, bool hasAction = false, bool accessible = false}) {
    var d = requested ?? (hasAction ? actionDuration : defaultDuration);
    if (accessible) d *= 2;
    if (d > maxDuration) d = maxDuration;
    if (d < Duration.zero) d = Duration.zero;
    return d;
  }

  /// The slide in / out.
  static const Duration transition = Duration(milliseconds: 220);

  /// Distance from the top safe edge (logical px).
  static const double topGap = 12;

  /// Widest card (desktop windows / tablets).
  static const double maxWidth = 520;

  static OverlayEntry? _entry;
  static OverlayState? _overlay;
  static GlobalKey<_AppMessageCardState>? _cardKey;

  /// True while a message is on screen (tests).
  @visibleForTesting
  static bool get isShowing => _entry != null && (_overlay?.mounted ?? false);

  /// Shows [text] at the top of the screen. Safe from any context below
  /// the app's navigator (a missing overlay is a no-op, never a throw).
  static void show(
    BuildContext context,
    String text, {
    Key? key,
    String? actionLabel,
    VoidCallback? onAction,
    Key? actionKey,
    Duration? duration,
    AppMessageTone tone = AppMessageTone.info,
  }) {
    // The root overlay above [context]; the navigator's own context (the
    // app's navigator key) sits ABOVE its overlay, so it asks the
    // navigator for it.
    final overlay = Overlay.maybeOf(context, rootOverlay: true) ??
        Navigator.maybeOf(context, rootNavigator: true)?.overlay;
    if (overlay == null) return;
    _removeNow();
    final accessible = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
    final shown = effectiveDuration(requested: duration, hasAction: actionLabel != null, accessible: accessible);
    final cardKey = GlobalKey<_AppMessageCardState>();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _AppMessageCard(
        key: cardKey,
        messageKey: key,
        text: text,
        tone: tone,
        actionLabel: actionLabel,
        onAction: onAction,
        actionKey: actionKey,
        duration: shown,
        onGone: () {
          if (identical(_entry, entry)) _removeNow();
        },
      ),
    );
    _entry = entry;
    _overlay = overlay;
    _cardKey = cardKey;
    overlay.insert(entry);
  }

  /// Dismisses the current message (animated). No-op when none.
  static void hide() {
    final card = _cardKey?.currentState;
    if (card != null && card.mounted) {
      card.dismiss();
    } else {
      _removeNow();
    }
  }

  static void _removeNow() {
    final entry = _entry;
    final overlay = _overlay;
    _entry = null;
    _overlay = null;
    _cardKey = null;
    if (entry != null && overlay != null && overlay.mounted && entry.mounted) {
      entry.remove();
    }
  }
}

class _AppMessageCard extends StatefulWidget {
  const _AppMessageCard({
    super.key,
    required this.messageKey,
    required this.text,
    required this.tone,
    required this.actionLabel,
    required this.onAction,
    required this.actionKey,
    required this.duration,
    required this.onGone,
  });

  final Key? messageKey;
  final String text;
  final AppMessageTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;
  final Duration duration;
  final VoidCallback onGone;

  @override
  State<_AppMessageCard> createState() => _AppMessageCardState();
}

class _AppMessageCardState extends State<_AppMessageCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: AppMessage.transition,
  );
  Timer? _timer;
  bool _leaving = false;
  double _dragY = 0;

  @override
  void initState() {
    super.initState();
    _startTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_reduced) {
        _in.value = 1;
      } else {
        _in.forward();
      }
    });
  }

  bool get _reduced =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer(widget.duration, dismiss);
  }

  void _pauseTimer() => _timer?.cancel();

  /// Animated exit, then the entry leaves the overlay.
  void dismiss() {
    if (_leaving || !mounted) return;
    _leaving = true;
    _timer?.cancel();
    if (_reduced || _in.value == 0) {
      widget.onGone();
      return;
    }
    _in.reverse().whenComplete(() {
      if (mounted) widget.onGone();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _in.dispose();
    super.dispose();
  }

  (Color, IconData) _tone() => switch (widget.tone) {
        AppMessageTone.info => (AethColors.accentConnected, Icons.info_outline_rounded),
        AppMessageTone.success => (AethColors.accentConnected, Icons.check_rounded),
        AppMessageTone.warning => (AethColors.semanticWarning, Icons.warning_amber_rounded),
        AppMessageTone.error => (AethColors.semanticError, Icons.error_outline_rounded),
      };

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + AppMessage.topGap;
    final (toneColor, toneIcon) = _tone();
    final dir = appContentDirection(context);
    final closeTip = MaterialLocalizations.of(context).closeButtonTooltip;
    final textStyle = TextStyle(
      fontFamily: 'IRANYekanX',
      fontWeight: FontWeight.w500,
      fontSize: 13,
      height: 1.5,
      color: AethColors.textPrimary,
      decoration: TextDecoration.none,
    );
    final card = Material(
      type: MaterialType.transparency,
      child: Container(
        key: widget.messageKey ?? const ValueKey('app-message'),
        constraints: const BoxConstraints(maxWidth: AppMessage.maxWidth),
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 4, 10),
        decoration: BoxDecoration(
          color: AethColors.protoSheetBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AethColors.hairline),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: AethThemeSync.light ? 0.10 : 0.35,
              ),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Directionality(
          textDirection: dir,
          child: Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: toneColor.withValues(alpha: 0.16),
                  ),
                  child: Icon(toneIcon, size: 17, color: toneColor),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.text,
                  key: const ValueKey('app-message-text'),
                  style: textStyle,
                ),
              ),
              if (widget.actionLabel != null)
                TextButton(
                  key: widget.actionKey ?? const ValueKey('app-message-action'),
                  style: TextButton.styleFrom(
                    foregroundColor: AethColors.accentConnected,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(44, 36),
                    textStyle: textStyle.copyWith(fontWeight: FontWeight.w700),
                  ),
                  onPressed: () {
                    widget.onAction?.call();
                    dismiss();
                  },
                  child: Text(widget.actionLabel!),
                ),
              IconButton(
                key: const ValueKey('app-message-close'),
                tooltip: closeTip,
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                color: AethColors.textSecondary,
                onPressed: dismiss,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
      ),
    );

    return Positioned(
      top: top,
      left: 12,
      right: 12,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: AnimatedBuilder(
            animation: _in,
            builder: (context, child) {
              final t = Curves.easeOutCubic.transform(_in.value);
              return Opacity(
                opacity: t.clamp(0.0, 1.0),
                // the live region is announced at once, not after the slide
                alwaysIncludeSemantics: true,
                child: Transform.translate(
                  offset: Offset(0, -24 * (1 - t) + _dragY.clamp(-80.0, 0.0)),
                  child: child,
                ),
              );
            },
            child: Semantics(
              container: true,
              liveRegion: true,
              child: MouseRegion(
                onEnter: (_) => _pauseTimer(),
                onExit: (_) {
                  if (!_leaving) _startTimer();
                },
                child: GestureDetector(
                  onVerticalDragUpdate: (d) =>
                      setState(() => _dragY += d.delta.dy),
                  onVerticalDragEnd: (d) {
                    final v = d.primaryVelocity ?? 0;
                    if (_dragY < -24 || v < -300) {
                      HapticFeedback.selectionClick();
                      dismiss();
                    } else {
                      setState(() => _dragY = 0);
                    }
                  },
                  child: Dismissible(
                    key: const ValueKey('app-message-dismissible'),
                    direction: DismissDirection.horizontal,
                    onDismissed: (_) {
                      _leaving = true;
                      _timer?.cancel();
                      widget.onGone();
                    },
                    child: card,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Convenience: `context.showAppMessage('…')`.
extension AppMessageContext on BuildContext {
  void showAppMessage(
    String text, {
    Key? key,
    String? actionLabel,
    VoidCallback? onAction,
    Key? actionKey,
    Duration? duration,
    AppMessageTone tone = AppMessageTone.info,
  }) =>
      AppMessage.show(
        this,
        text,
        key: key,
        actionLabel: actionLabel,
        onAction: onAction,
        actionKey: actionKey,
        duration: duration,
        tone: tone,
      );
}
