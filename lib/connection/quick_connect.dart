/// The QS tile / home widget quick-connect hand-off — the Dart half of the
/// ONE contract the native owner (`QuickConnectHandoff.kt`) defines.
///
/// The surfaces launch MainActivity with the quick-connect extra; the
/// activity arms the request; Dart PULLS it with [QuickConnectContract.takeMethod]
/// and always receives `{connect: bool}`. A live activity also POKES Dart
/// with [QuickConnectContract.pokeMethod] — the poke carries no request,
/// it only triggers the same pull, so the native test-and-clear lets
/// exactly one pull (cold start, resume or poke) see `connect: true`.
///
/// History: the v2.1.0 cold-start ask in main() read a bare bool while the
/// native side answered the v1.0.1 map — the cast threw (an unhandled
/// Future error) AFTER the native side had already cleared the flag, so
/// the tile/widget cold-start connect was lost. [QuickConnectContract.parseAnswer]
/// is now the only reader, and test/quick_connect_contract_test.dart pins
/// the constants below to the Kotlin ones.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'connection_state.dart';
import 'connection_store.dart';

abstract final class QuickConnectContract {
  /// Dart → native: consume the pending request (`QuickConnectHandoff.METHOD_TAKE`).
  static const String takeMethod = 'takeQuickConnect';

  /// Native → Dart: «a request is pending — pull now» (`QuickConnectHandoff.METHOD_POKE`).
  static const String pokeMethod = 'quickConnect';

  /// The answer map's single key (`QuickConnectHandoff.KEY_CONNECT`).
  static const String connectKey = 'connect';

  /// The one reader of the native answer. Only the contract map with
  /// `connect == true` is a request; null, a non-map (a bare bool
  /// included — never the contract), a missing key or a non-bool value
  /// are all "no request". Never throws.
  static bool parseAnswer(Object? raw) {
    if (raw is! Map) return false;
    return raw[connectKey] == true;
  }
}

/// Pulls the request; resolves false on every failure (never throws).
typedef QuickConnectTake = Future<bool> Function();

/// Routes a pulled request into the store's normal connect — exactly the
/// in-app button's flow — at most once per request.
class QuickConnectConsumer {
  QuickConnectConsumer({required this.store, required this.take});

  final ConnectionStore store;
  final QuickConnectTake take;

  /// Pull and, when a request was pending, connect. The request is
  /// CONSUMED unconditionally (a wizard-owned first run or a session that
  /// is already up must not leave it armed for a later resume). Returns
  /// whether a connect was started. Never throws.
  Future<bool> consume() async {
    final bool asked;
    try {
      asked = await take();
    } catch (e) {
      debugPrint('quick-connect: take failed ($e)');
      return false;
    }
    if (!asked) return false;
    if (!store.onboardingComplete) return false; // consumed, not armed
    final state = store.state;
    if (state != VpnState.disconnected && state != VpnState.failed) {
      // Already starting / connecting / connected / reconnecting /
      // disconnecting / waiting for consent — never a second walk.
      return false;
    }
    unawaited(store.connect());
    return true;
  }
}
