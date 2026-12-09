/// r31 — the Windows tray menu's look, driven from the app.
///
/// The owner's report: the tray menu colours were wrong (the stock Win32
/// popup always wore the classic light face, even under the app's dark
/// palette, and spoke only Persian in an LTR layout). The native menu is
/// owner-drawn now (windows/runner/tray_icon_windows.cpp) and this sync
/// pushes it everything it draws with — the card surface, the text tone,
/// the accent (hover wash + the connected dot), the separator tone, the
/// dark/light frame, the reading direction and the localized labels — over
/// `tray.configure` whenever any of them changes (theme cross-fades are
/// coalesced, identical configs are never re-sent).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../l10n/app_strings.dart';
import 'connection_state.dart';
import 'connection_store.dart';
import 'desktop_window.dart';

/// The `tray.configure` payload for one moment (pure — unit-tested).
Map<String, Object?> trayConfigPayload({
  required AppStrings strings,
  required bool rtl,
  required VpnState state,
  required AethPal palette,
  required bool light,
}) {
  final connected = state == VpnState.connected;
  // The toggle names what a click WILL do: an idle/failed session
  // connects; anything live or on its way disconnects.
  final idle = state == VpnState.disconnected || state == VpnState.failed;
  return <String, Object?>{
    'dark': !light,
    'rtl': rtl,
    'connected': connected,
    'show': strings.trayShow,
    'toggle': idle ? strings.trayConnect : strings.trayDisconnect,
    'quit': strings.trayQuit,
    'tip': connected ? strings.trayTipConnected : strings.trayTipDisconnected,
    'background': palette.cardDark.toARGB32(),
    'text': palette.textPrimary.toARGB32(),
    'accent': palette.accent.toARGB32(),
    'separator': palette.sheetDescCard.toARGB32(),
  };
}

/// Keeps the native tray look in step (Windows desktop runner only).
class DesktopTraySync {
  DesktopTraySync(this._store, {MethodChannel? channel, bool? enabled})
    : _channel = channel ?? const MethodChannel('aethone/engine'),
      _enabled =
          enabled ??
          (Platform.isWindows &&
              Platform.environment['AETHONE_DESKTOP_ENGINE'] == '1');

  final ConnectionStore _store;
  final MethodChannel _channel;
  final bool _enabled;
  Timer? _debounce;
  Map<String, Object?>? _last;

  void bind() {
    if (!_enabled) return;
    _store.addListener(_schedule);
    AethThemeSync.changes.addListener(_schedule);
    _schedule();
  }

  void dispose() {
    _debounce?.cancel();
    _store.removeListener(_schedule);
    AethThemeSync.changes.removeListener(_schedule);
  }

  void _schedule() {
    _debounce?.cancel();
    // A theme cross-fade ticks every frame: push the settled palette.
    _debounce = Timer(const Duration(milliseconds: 180), _push);
  }

  Future<void> _push() async {
    final context = appNavigatorKey.currentContext;
    final locale = context == null ? null : Localizations.maybeLocaleOf(context);
    final code = locale?.languageCode ?? _store.appLocale ?? 'fa';
    final payload = trayConfigPayload(
      strings: AppStrings.forLocale(code),
      rtl: code == 'fa',
      state: _store.state,
      palette: AethThemeSync.palette,
      light: AethThemeSync.light,
    );
    if (_last != null && _mapEquals(_last!, payload)) return;
    _last = payload;
    try {
      await _channel.invokeMethod<void>('tray.configure', payload);
    } on MissingPluginException {
      // a host without the tray surface
    } on PlatformException {
      // the native side refused — the defaults stay
    }
  }

  static bool _mapEquals(Map<String, Object?> a, Map<String, Object?> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }
}
