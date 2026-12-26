/// Phase 1.2 × IAPE — decision 4 (2026-12-15): tell the user once when
/// Android took the VPN away from a live AETHONE session.
///
///  * app in the FOREGROUND → an in-app message (SnackBar on the root
///    ScaffoldMessenger), never a system notification;
///  * app in the BACKGROUND → one Android notification through the engine
///    channel (`showRevokeNotice`) on its OWN Android channel
///    `aethone_vpn_revoke` (decision 3 v2: IMPORTANCE_DEFAULT, never HIGH,
///    no heads-up; the VPN service's `aethone_vpn` channel and its
///    foreground notification are untouched). Tapping it only opens the
///    app: no connect, no retake, no prepare();
///  * ONE notice per session: the adapter hands its intent object as the
///    session key; a duplicate callback, a stale session or a manual
///    disconnect never reaches here (the adapter filters them before) and a
///    repeat of the same key is dropped here as a second line of defence;
///  * no permission is requested at revoke time: when notifications are
///    off the native side answers `notifications-off` and nothing else
///    happens;
///  * fire-and-forget: [notify] never throws and the adapter never awaits
///    it, so the security cleanup and the core stop are never delayed or
///    disrupted by it;
///  * revoke lifecycle cleanup (2026-12-16): once a NEW session really
///    connects, the earlier session's posted notification is stale and
///    [clearStale] asks the native side to cancel it (id 3 only — the VPN
///    service's foreground notification is never touched). The native side
///    cancels only while that new session owns the VPN (engine running on
///    an established TUN, no revoke since); the session's OWN notice (it
///    was revoked) is never cleared from here.
library;

import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_activity.dart';
import '../l10n/app_strings.dart';
import 'desktop_window.dart' show appNavigatorKey;
import '../core/app_message.dart';

/// What one [RevokeNotice.clearStale] did (diagnostics + tests).
enum StaleNoticeOutcome {
  /// No posted notification of an earlier session is pending: no call.
  nothingPending,

  /// The live session is the one whose notice was posted (it was itself
  /// revoked): kept, no call.
  ownSession,

  /// The native side cancelled the earlier session's notification.
  cleared,

  /// The native side refused: no new session owns the VPN right now.
  kept,

  /// The platform call failed (old native half, no channel): swallowed.
  failed,
}

/// What one notice did (diagnostics + tests).
enum RevokeNoticeOutcome {
  /// Shown as an in-app message (foreground).
  inApp,

  /// Posted as an Android notification (background).
  posted,

  /// Background, but notifications are off / not granted: nothing shown,
  /// nothing requested.
  notificationsOff,

  /// The same session already had its notice.
  duplicate,

  /// The platform call failed (old native half, no channel): swallowed.
  failed,
}

class RevokeNotice {
  RevokeNotice({
    MethodChannel? channel,
    bool Function()? foreground,
    AppStrings Function()? strings,
    void Function(String title, String body)? showInApp,
  })  : _channel = channel ?? const MethodChannel('aethone/engine'),
        _foreground = foreground ?? _defaultForeground,
        _strings = strings ?? _defaultStrings,
        _showInApp = showInApp ?? _defaultShowInApp;

  /// The app-wide instance the engine adapter uses by default.
  static final RevokeNotice instance = RevokeNotice();

  final MethodChannel _channel;
  final bool Function() _foreground;
  final AppStrings Function() _strings;
  final void Function(String title, String body) _showInApp;

  /// The last session key that got its notice (identity, never equality).
  Object? _lastSession;

  /// The session key whose Android notification was POSTED and is not
  /// cleared yet (an in-app message needs no clearing).
  Object? _postedFor;

  /// Every [clearStale] outcome so far, oldest first (bounded).
  final List<StaleNoticeOutcome> clearOutcomes = [];

  /// Every outcome so far, oldest first (bounded; diagnostics + tests).
  final List<RevokeNoticeOutcome> outcomes = [];

  /// The last in-app message's text (title, body) — the UI test seam.
  final ValueNotifier<(String, String)?> lastInApp =
      ValueNotifier<(String, String)?>(null);

  /// Phone UI on screen (resumed or a system dialog over it).
  static bool _defaultForeground() => AppActivity.mobileVisible.value;

  static AppStrings _defaultStrings() {
    final ctx = appNavigatorKey.currentContext;
    if (ctx != null && ctx.mounted) return AppStrings.of(ctx);
    return AppStrings.forLocale(
      PlatformDispatcher.instance.locale.languageCode,
    );
  }

  static void _defaultShowInApp(String title, String body) {
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    AppMessage.show(
      ctx,
      '$title\n$body',
      key: const ValueKey('revoke-notice'),
      tone: AppMessageTone.warning,
      duration: AppMessage.maxDuration, // S3.11 item 6: was 8 s
    );
  }

  void _record(RevokeNoticeOutcome o) {
    outcomes.add(o);
    if (outcomes.length > 20) outcomes.removeAt(0);
  }

  /// Tells the user that the VPN of [session] was revoked. Never throws;
  /// callers must not await it on a cleanup path.
  Future<RevokeNoticeOutcome> notify(Object session) async {
    if (identical(_lastSession, session)) {
      _record(RevokeNoticeOutcome.duplicate);
      return RevokeNoticeOutcome.duplicate;
    }
    _lastSession = session;
    RevokeNoticeOutcome outcome;
    try {
      final t = _strings();
      final title = t.revokeNoticeTitle;
      final body = t.revokeNoticeBody;
      if (_foreground()) {
        lastInApp.value = (title, body);
        _showInApp(title, body);
        outcome = RevokeNoticeOutcome.inApp;
      } else {
        final r = await _channel.invokeMethod<String>(
          'showRevokeNotice',
          {
            'title': title,
            'body': body,
            // decision 3 (v2): the notice's own channel, named in the
            // app's language (Android keeps the user's channel settings)
            'channelName': t.revokeChannelName,
            'channelDescription': t.revokeChannelDescription,
          },
        );
        outcome = r == 'posted'
            ? RevokeNoticeOutcome.posted
            : r == 'notifications-off'
                ? RevokeNoticeOutcome.notificationsOff
                : RevokeNoticeOutcome.failed;
        if (outcome == RevokeNoticeOutcome.posted) _postedFor = session;
      }
    } catch (_) {
      outcome = RevokeNoticeOutcome.failed; // never disturbs the caller
    }
    _record(outcome);
    return outcome;
  }

  /// Revoke lifecycle cleanup — [liveSession] (the adapter's intent key)
  /// has really CONNECTED: the posted notification of an EARLIER session is
  /// stale and is cleared. Nothing pending → no platform call; the live
  /// session's own notice is never cleared. The native side re-checks that
  /// a new session owns the VPN before it cancels (id 3 only). Never
  /// throws; callers must not await it.
  Future<StaleNoticeOutcome> clearStale(Object liveSession) async {
    final pending = _postedFor;
    StaleNoticeOutcome outcome;
    if (pending == null) {
      outcome = StaleNoticeOutcome.nothingPending;
    } else if (identical(pending, liveSession)) {
      outcome = StaleNoticeOutcome.ownSession;
    } else {
      try {
        final r = await _channel.invokeMethod<String>('clearStaleRevokeNotice');
        if (r == 'cleared') {
          // a notice posted for another session meanwhile stays pending
          if (identical(_postedFor, pending)) _postedFor = null;
          outcome = StaleNoticeOutcome.cleared;
        } else if (r == 'kept') {
          outcome = StaleNoticeOutcome.kept;
        } else {
          outcome = StaleNoticeOutcome.failed;
        }
      } catch (_) {
        outcome = StaleNoticeOutcome.failed;
      }
    }
    clearOutcomes.add(outcome);
    if (clearOutcomes.length > 20) clearOutcomes.removeAt(0);
    return outcome;
  }

  @visibleForTesting
  void debugReset() {
    _lastSession = null;
    _postedFor = null;
    clearOutcomes.clear();
    outcomes.clear();
    lastInApp.value = null;
  }
}
