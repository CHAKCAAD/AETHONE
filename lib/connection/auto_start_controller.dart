/// The ONE «start AETHONE when the computer starts» state (desktop).
///
/// The OS login entry (the Windows Run key / the Linux autostart file the
/// runner writes) is the only persisted truth: there is no flag of its own
/// in the app's settings. Every screen that shows the switch (General
/// settings, the Telegram Proxy page) listens to [AutoStartController.instance],
/// so flipping it in one place moves the other at once, and a refused
/// write rolls BOTH back the same way (the value returns to what it was
/// and [lastError] carries the reason for the screen that asked).
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import 'desktop_window.dart';

/// Reads / writes the OS login entry (test seam).
abstract interface class AutoStartBackend {
  Future<bool> status();
  Future<void> write(bool enabled);
}

/// The runner's `autoStartStatus` / `setAutoStart` methods on the shared
/// `aethone/engine` channel.
class ChannelAutoStartBackend implements AutoStartBackend {
  const ChannelAutoStartBackend();

  @override
  Future<bool> status() => DesktopWindowChannel.invokeBool('autoStartStatus', 'enabled');

  @override
  Future<void> write(bool enabled) => DesktopWindowChannel.invokeVoid('setAutoStart', {'enabled': enabled});
}

class AutoStartController extends ChangeNotifier {
  AutoStartController({AutoStartBackend? backend, this.supportedOverride})
      : _backend = backend ?? const ChannelAutoStartBackend();

  final AutoStartBackend _backend;

  /// Test seam: forces [supported].
  final bool? supportedOverride;

  /// The app-wide instance every settings screen shares.
  static AutoStartController instance = AutoStartController();

  /// Desktop hosts only (Windows / Linux).
  bool get supported => supportedOverride ?? (!kIsWeb && (Platform.isWindows || Platform.isLinux));

  bool _value = false;
  bool _loaded = false;
  bool _busy = false;
  Future<void>? _loading;
  Object? _lastError;

  /// The switch position: the OS entry's state as last read / written.
  bool get value => _value;

  /// True once the OS entry was read at least once.
  bool get loaded => _loaded;

  /// True while a write is in flight (the switches ignore taps then).
  bool get busy => _busy;

  /// Why the last write was refused (null after a successful one).
  Object? get lastError => _lastError;

  /// Reads the OS entry once (later calls reuse the first read).
  Future<void> ensureLoaded() => _loaded ? Future<void>.value() : (_loading ??= refresh());

  /// Reads the OS entry again. A failed read keeps the current value (the
  /// honest fallback: a flip retries the write).
  Future<void> refresh() async {
    try {
      final v = await _backend.status();
      _value = v;
      _loaded = true;
      notifyListeners();
    } catch (e) {
      debugPrint('AutoStart: status read failed: $e');
    } finally {
      _loading = null;
    }
  }

  /// Writes [enabled]. The switches move at once; a refused write puts
  /// them back and returns the error (null = written).
  Future<Object?> set(bool enabled) async {
    if (_busy) return null;
    final before = _value;
    _busy = true;
    _value = enabled;
    notifyListeners();
    try {
      await _backend.write(enabled);
      _lastError = null;
      _loaded = true;
      return null;
    } catch (e) {
      _value = before;
      _lastError = e;
      return e;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
