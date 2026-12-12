/// r32 — the Windows window chrome (owner request: the native Windows
/// title bar — the white min/max/close strip — is replaced by the app's own
/// bar, in the app's own design language).
///
/// The native half is windows/runner/window_chrome_windows.cpp: the window
/// keeps its real frame style (snap, the taskbar, Alt+F4, Alt+Space, resize
/// from the edges, per-monitor DPI), WM_NCCALCSIZE gives the whole window
/// to Flutter, and WM_NCHITTEST turns this bar — minus its own buttons —
/// into the OS caption (drag to move, snap, the right-click system menu,
/// double-click). This widget therefore only:
///
///  * draws the bar: an empty drag area on the start side (r33 — the owner
///    dropped the brand mark and the «AETHONE» title), the controls on the
///    end side (mirrored in RTL — the close button sits at the far LEFT in
///    Persian, like an RTL Windows), the page background as its surface so
///    the bar and the page read as one sheet;
///  * reports its caption geometry (physical px) whenever it changes, so
///    the native hit test knows where the drag area and the buttons are;
///  * tells the runner the app's resolved light/dark (the Windows 11 border
///    and the system menu follow the APP theme).
///
/// The three controls (round, shadow-free washes like every AETHONE
/// control):
///  * minimise — SW_MINIMIZE;
///  * hide to tray — the tray icon takes over (no dialog: the user picked
///    the tray); with no notification area it minimises instead;
///  * close (X) — r33 (owner): follows the General-settings close pick
///    exactly like the native close path (Alt+F4 / the taskbar's «Close
///    window» → WM_CLOSE): the remembered tray / quit pick, else the
///    owner's ask-dialog. See [WindowChromeBar.requestClose].
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import 'app_theme.dart';
import 'design_tokens.dart';
import 'motion.dart';

/// The `aethone/window_chrome` channel (Windows runner only). Every call is
/// a no-op on hosts without it (tests, Android, Linux).
abstract final class WindowChromeChannel {
  static const MethodChannel channel = MethodChannel('aethone/window_chrome');

  static Future<T?> _invoke<T>(String method, [Object? args]) async {
    try {
      return await channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null; // a host without the frameless runner
    } on PlatformException catch (e) {
      debugPrint('window-chrome: $method failed (${e.code}: ${e.message})');
      return null;
    }
  }

  static Future<void> minimize() => _invoke<void>('minimize');

  /// true = hidden to the tray; false = no tray, minimised instead.
  static Future<bool?> hideToTray() => _invoke<bool>('hideToTray');

  /// WM_CLOSE — the owner's close flow decides (dialog / remembered pick).
  static Future<void> close() => _invoke<void>('close');

  static Future<void> setCaption(Map<String, Object?> payload) =>
      _invoke<void>('setCaption', payload);

  static Future<void> setDark(bool dark) => _invoke<void>('setDark', dark);
}

/// Which control a [WindowChromeBar] button is.
enum WindowChromeAction { minimize, tray, close }

class WindowChromeBar extends StatefulWidget {
  const WindowChromeBar({super.key, this.motionStyle});

  /// The bar's height in logical px — MUST equal kCaptionHeightLogical in
  /// windows/runner/window_chrome_windows.h (the runner sizes the default
  /// and minimum window as design-aspect content + this bar).
  static const double height = 32;

  /// null = MotionScope / the platform's reduce-motion switch.
  final MotionStyle? motionStyle;

  /// r33 (owner, item 1) — the close (X) button's decision: the SAME one
  /// the native close path (WM_CLOSE / Alt+F4 / the taskbar's «Close
  /// window») takes — the remembered General-settings pick (tray / quit)
  /// or the ask-dialog. [DesktopWindowBridge.bind] installs its own
  /// handler here; with no handler (the split second before bind, a test
  /// host) the button posts WM_CLOSE, which the runner routes into that
  /// very same Dart decision. It NEVER quits directly any more.
  static Future<void> Function()? onCloseRequested;

  /// The close button's action (public so a test can drive it).
  static Future<Object?> requestClose() async {
    final handler = onCloseRequested;
    if (handler != null) {
      await handler();
      return null;
    }
    await WindowChromeChannel.close();
    return null;
  }

  /// The caption payload the runner's hit test reads — pure, unit-tested:
  /// the bar height and the button rects (left, top, right, bottom), all in
  /// physical px of the Flutter view (= the window client area).
  @visibleForTesting
  static Map<String, Object?> captionPayload({
    required double height,
    required List<Rect> buttons,
    required double devicePixelRatio,
  }) {
    int px(double v) => (v * devicePixelRatio).round();
    return <String, Object?>{
      'height': px(height),
      'exclude': [
        for (final r in buttons)
          [px(r.left), px(r.top), px(r.right), px(r.bottom)],
      ],
    };
  }

  @override
  State<WindowChromeBar> createState() => _WindowChromeBarState();
}

class _WindowChromeBarState extends State<WindowChromeBar> {
  final Map<WindowChromeAction, GlobalKey> _keys = {
    for (final a in WindowChromeAction.values) a: GlobalKey(),
  };
  bool _active = true;
  String? _lastCaption;
  bool? _lastDark;

  @override
  void initState() {
    super.initState();
    WindowChromeChannel.channel.setMethodCallHandler(_onNative);
  }

  @override
  void dispose() {
    WindowChromeChannel.channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<Object?> _onNative(MethodCall call) async {
    if (call.method == 'onWindowState') {
      final args = call.arguments;
      if (args is Map && mounted) {
        final active = args['active'] != false;
        if (active != _active) setState(() => _active = active);
      }
    }
    return null;
  }

  /// After every layout: tell the runner where the caption and the buttons
  /// are (only when it changed — a DPI move, a resize, a language flip).
  void _report() {
    if (!mounted) return;
    final root = context.findRenderObject();
    if (root is! RenderBox || !root.hasSize) return;
    final rects = <Rect>[];
    for (final key in _keys.values) {
      final box = key.currentContext?.findRenderObject();
      if (box is RenderBox && box.hasSize) {
        rects.add(box.localToGlobal(Offset.zero) & box.size);
      }
    }
    final origin = root.localToGlobal(Offset.zero);
    final payload = WindowChromeBar.captionPayload(
      // The bar sits at the very top of the view; its bottom edge is the
      // caption's height.
      height: origin.dy + root.size.height,
      buttons: rects,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final signature = payload.toString();
    if (signature != _lastCaption) {
      _lastCaption = signature;
      WindowChromeChannel.setCaption(payload);
    }
    final dark = !AethThemeSync.light;
    if (dark != _lastDark) {
      _lastDark = dark;
      WindowChromeChannel.setDark(dark);
    }
  }

  MotionStyle _style(BuildContext context) {
    final picked = widget.motionStyle;
    if (picked != null) return picked;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return MotionStyle.off;
    }
    return MotionScope.of(context);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    final strings = AppStrings.of(context);
    final style = _style(context);
    final ink = _active
        ? AethColors.textSecondary
        : AethColors.textSecondary.withValues(alpha: 0.55);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        key: const ValueKey('window-chrome-bar'),
        height: WindowChromeBar.height,
        color: AethColors.bgScreen,
        // r33 (owner) — no brand mark, no «AETHONE» title: the bar is the
        // drag area plus the three controls on the end side.
        padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
        child: Row(
          children: [
            const Spacer(),
            _ChromeButton(
              key: _keys[WindowChromeAction.minimize],
              action: WindowChromeAction.minimize,
              tooltip: strings.windowMinimize,
              ink: ink,
              style: style,
              onPressed: WindowChromeChannel.minimize,
            ),
            const SizedBox(width: 2),
            _ChromeButton(
              key: _keys[WindowChromeAction.tray],
              action: WindowChromeAction.tray,
              tooltip: strings.windowHideToTray,
              ink: ink,
              style: style,
              onPressed: WindowChromeChannel.hideToTray,
            ),
            const SizedBox(width: 2),
            _ChromeButton(
              key: _keys[WindowChromeAction.close],
              action: WindowChromeAction.close,
              tooltip: strings.windowClose,
              ink: ink,
              style: style,
              onPressed: WindowChromeBar.requestClose,
            ),
          ],
        ),
      ),
    );
  }
}

class _ChromeButton extends StatefulWidget {
  const _ChromeButton({
    super.key,
    required this.action,
    required this.tooltip,
    required this.ink,
    required this.style,
    required this.onPressed,
  });

  final WindowChromeAction action;
  final String tooltip;
  final Color ink;
  final MotionStyle style;
  final Future<Object?> Function() onPressed;

  @override
  State<_ChromeButton> createState() => _ChromeButtonState();
}

class _ChromeButtonState extends State<_ChromeButton> {
  bool _hover = false;
  bool _down = false;

  bool get _danger => widget.action == WindowChromeAction.close;

  @override
  Widget build(BuildContext context) {
    // The wash: the text ink at 8 % (12 % pressed) — the close button turns
    // the app's own red status colour with a white glyph. Rounded, never a
    // shadow (house rule for round buttons).
    final Color wash;
    final Color glyph;
    if (_danger && (_hover || _down)) {
      wash = _down
          ? Color.alphaBlend(
              Colors.black.withValues(alpha: 0.14),
              AethColors.statusDisconnected,
            )
          : AethColors.statusDisconnected;
      glyph = Colors.white;
    } else {
      wash = _down
          ? AethColors.textPrimary.withValues(alpha: 0.12)
          : _hover
          ? AethColors.textPrimary.withValues(alpha: 0.08)
          : AethColors.textPrimary.withValues(alpha: 0);
      glyph = _hover || _down ? AethColors.textPrimary : widget.ink;
    }
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        waitDuration: const Duration(milliseconds: 600),
        excludeFromSemantics: true,
        textStyle: TextStyle(
          decoration: TextDecoration.none,
          fontFamily: 'IRANYekanX',
          fontSize: 11.5,
          color: AethColors.textPrimary,
        ),
        decoration: BoxDecoration(
          color: AethColors.surfaceFloating,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AethColors.hairline),
        ),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() {
            _hover = false;
            _down = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _down = true),
            onTapCancel: () => setState(() => _down = false),
            onTapUp: (_) => setState(() => _down = false),
            onTap: () => widget.onPressed(),
            child: AnimatedContainer(
              key: ValueKey('window-chrome-${widget.action.name}'),
              duration: motionDuration(widget.style, 120),
              curve: Curves.easeOut,
              width: 38,
              height: 26,
              decoration: BoxDecoration(
                color: wash,
                borderRadius: BorderRadius.circular(9),
              ),
              alignment: Alignment.center,
              child: CustomPaint(
                key: ValueKey('window-chrome-glyph-${widget.action.name}'),
                size: const Size(10, 10),
                painter: _GlyphPainter(widget.action, glyph),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hairline glyphs drawn to the pixel grid (crisp at every scale factor,
/// no icon font needed): a dash, a down-arrow into a tray, a cross.
class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.action, this.color);

  final WindowChromeAction action;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.25
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final w = size.width;
    final h = size.height;
    switch (action) {
      case WindowChromeAction.minimize:
        canvas.drawLine(Offset(0, h / 2), Offset(w, h / 2), p);
      case WindowChromeAction.tray:
        // ↓ into a tray: the arrow, its head, and the tray's lip.
        canvas.drawLine(Offset(w / 2, 0), Offset(w / 2, h * 0.62), p);
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.2, h * 0.36)
            ..lineTo(w / 2, h * 0.64)
            ..lineTo(w * 0.8, h * 0.36),
          p,
        );
        canvas.drawPath(
          Path()
            ..moveTo(0, h * 0.7)
            ..lineTo(0, h)
            ..lineTo(w, h)
            ..lineTo(w, h * 0.7),
          p,
        );
      case WindowChromeAction.close:
        canvas.drawLine(Offset.zero, Offset(w, h), p);
        canvas.drawLine(Offset(w, 0), Offset(0, h), p);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.action != action || old.color != color;
}
