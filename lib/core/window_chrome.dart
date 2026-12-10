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
///  * draws the bar: the brand mark + «AETHONE» on the start side, the
///    controls on the end side (mirrored in RTL — the quit button sits at
///    the far LEFT in Persian, like an RTL Windows), the page background as
///    its surface so the bar and the page read as one sheet;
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
///  * quit — the real exit, no dialog (the user picked quit, not the
///    ambiguous X): the same path as the close dialog's «full close».
///    Alt+F4 / the taskbar's «Close window» still send WM_CLOSE → the
///    owner's close dialog (or the remembered pick), exactly as before.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import 'app_assets.dart';
import 'app_theme.dart';
import 'brand_svg.dart';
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

  /// The real quit (engines, OS proxy and relay down, then the exit).
  static Future<void> quit() => _invoke<void>('quit');

  /// WM_CLOSE — the owner's close flow decides (dialog / remembered pick).
  static Future<void> close() => _invoke<void>('close');

  static Future<void> setCaption(Map<String, Object?> payload) =>
      _invoke<void>('setCaption', payload);

  static Future<void> setDark(bool dark) => _invoke<void>('setDark', dark);
}

/// Which control a [WindowChromeBar] button is.
enum WindowChromeAction { minimize, tray, quit }

class WindowChromeBar extends StatefulWidget {
  const WindowChromeBar({super.key, this.motionStyle});

  /// The bar's height in logical px — MUST equal kCaptionHeightLogical in
  /// windows/runner/window_chrome_windows.h (the runner sizes the default
  /// and minimum window as design-aspect content + this bar).
  static const double height = 32;

  /// null = MotionScope / the platform's reduce-motion switch.
  final MotionStyle? motionStyle;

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
        padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Opacity(
                opacity: _active ? 1 : 0.6,
                // Deliberately not const: a canonicalized const would skip
                // the accent re-map on a palette tick (see AethBrandLockup).
                // ignore: prefer_const_constructors
                child: BrandSvg(AppAssets.brandMark, width: 16, height: 16),
              ),
            ),
            const SizedBox(width: 8),
            ExcludeSemantics(
              child: Text(
                'AETHONE',
                key: const ValueKey('window-chrome-title'),
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  // The bar sits ABOVE the navigator (MaterialApp.builder):
                  // no Material → no inherited text style; never let the
                  // framework's missing-Material underline show.
                  decoration: TextDecoration.none,
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 11.5,
                  letterSpacing: 1.4,
                  height: 1,
                  color: ink,
                ),
              ),
            ),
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
              key: _keys[WindowChromeAction.quit],
              action: WindowChromeAction.quit,
              tooltip: strings.windowQuit,
              ink: ink,
              style: style,
              onPressed: WindowChromeChannel.quit,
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

  bool get _danger => widget.action == WindowChromeAction.quit;

  @override
  Widget build(BuildContext context) {
    // The wash: the text ink at 8 % (12 % pressed) — the quit button turns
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
      case WindowChromeAction.quit:
        canvas.drawLine(Offset.zero, Offset(w, h), p);
        canvas.drawLine(Offset(w, 0), Offset(0, h), p);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.action != action || old.color != color;
}
