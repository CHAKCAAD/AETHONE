/// Pure timing / protocol rules of the updater (no I/O, unit-tested):
/// the automatic-check schedule with failure backoff, server retry hints
/// (Retry-After, X-RateLimit-Reset) and strict Content-Range parsing.
library;

import 'dart:io' show HttpDate;
import 'dart:math' as math;

/// At most one SUCCESSFUL automatic check per [autoCheckInterval].
const Duration autoCheckInterval = Duration(hours: 24);

/// First retry after a failed automatic check; doubles per failure.
const Duration autoBackoffBase = Duration(minutes: 15);

/// Cap of the failure backoff (and of a server hint we honour).
const Duration autoBackoffCap = Duration(hours: 4);

/// A server hint beyond this is clamped (a broken header must not disable
/// automatic checks for days).
const Duration maxServerRetryHint = Duration(hours: 24);

/// Tolerated clock skew before a stored time "in the future" is treated as
/// the clock having moved back.
const Duration _skew = Duration(minutes: 5);

/// Delay before the [failures]-th consecutive failure may be retried
/// (1 → 15 min, 2 → 30 min, 3 → 1 h, 4 → 2 h, ≥5 → 4 h cap).
Duration backoffForFailures(int failures) {
  if (failures <= 0) return Duration.zero;
  final exp = math.min(failures - 1, 20);
  final ms = autoBackoffBase.inMilliseconds * (1 << exp);
  return Duration(milliseconds: math.min(ms, autoBackoffCap.inMilliseconds));
}

/// When the next automatic attempt may run after a failure: the later of
/// the exponential backoff and the server's own hint (clamped to
/// [maxServerRetryHint]).
DateTime nextRetryAfterFailure({
  required DateTime now,
  required int failures,
  DateTime? serverHint,
}) {
  var at = now.add(backoffForFailures(failures));
  if (serverHint != null) {
    final cap = now.add(maxServerRetryHint);
    final hint = serverHint.isAfter(cap) ? cap : serverHint;
    if (hint.isAfter(at)) at = hint;
  }
  return at;
}

/// The automatic-check rule. Due when enabled, the failure backoff (if
/// any) has elapsed, and the last SUCCESSFUL check is ≥ 24 h old (or
/// absent). Failed attempts never count as a success. A stored time far
/// in the future (clock moved back) is ignored.
bool shouldAutoCheck({
  required bool enabled,
  required DateTime now,
  DateTime? lastSuccess,
  DateTime? nextRetryAt,
}) {
  if (!enabled) return false;
  if (nextRetryAt != null &&
      now.isBefore(nextRetryAt) &&
      !nextRetryAt.isAfter(now.add(maxServerRetryHint).add(_skew))) {
    return false;
  }
  if (lastSuccess == null) return true;
  if (lastSuccess.isAfter(now.add(_skew))) return true;
  return now.difference(lastSuccess) >= autoCheckInterval;
}

/// Parses the server's retry hint from lower-cased [headers]:
/// `retry-after` (delta-seconds or an HTTP-date) wins, else
/// `x-ratelimit-reset` (Unix seconds) when `x-ratelimit-remaining` is 0
/// or the status is 429. null = no usable hint.
DateTime? retryHintFromHeaders(
  Map<String, String> headers,
  DateTime now, {
  int? statusCode,
}) {
  final ra = headers['retry-after']?.trim();
  if (ra != null && ra.isNotEmpty) {
    final secs = int.tryParse(ra);
    if (secs != null && secs >= 0) return now.add(Duration(seconds: secs));
    try {
      return HttpDate.parse(ra);
    } on Object {
      // fall through to the rate-limit headers
    }
  }
  final reset = int.tryParse(headers['x-ratelimit-reset']?.trim() ?? '');
  final remaining = headers['x-ratelimit-remaining']?.trim();
  if (reset != null && (remaining == '0' || statusCode == 429)) {
    final at = DateTime.fromMillisecondsSinceEpoch(reset * 1000, isUtc: true);
    return at.isAfter(now) ? at : now;
  }
  return null;
}

/// True for GitHub's primary / secondary rate-limit answers.
bool isRateLimitResponse(int status, Map<String, String> headers) {
  if (status == 429) return true;
  if (status != 403) return false;
  return headers['x-ratelimit-remaining']?.trim() == '0' ||
      headers.containsKey('retry-after');
}

/// A parsed `Content-Range: bytes <start>-<end>/<total>` header.
class ContentRange {
  const ContentRange(this.start, this.end, this.total);
  final int start;
  final int end; // inclusive
  final int total;
  int get length => end - start + 1;

  /// Strict: exactly `bytes a-b/n` with a ≤ b < n; `*` totals, unit
  /// variants, negative or overflowing numbers are rejected (null).
  static ContentRange? tryParse(String? raw) {
    if (raw == null) return null;
    final m = RegExp(r'^bytes (\d{1,15})-(\d{1,15})/(\d{1,15})$')
        .firstMatch(raw.trim());
    if (m == null) return null;
    final a = int.parse(m.group(1)!);
    final b = int.parse(m.group(2)!);
    final n = int.parse(m.group(3)!);
    if (a > b || b >= n) return null;
    return ContentRange(a, b, n);
  }
}
