/// S3.13 item 4 — the Telegram Proxy's data usage, read ONE way.
///
/// The proxy (`aethone-tgproxy.exe`, docs/windows-telegram-proxy.md §4) is
/// measured only by the Smart Data Manager: ETW per process, charged once to
/// the proxy's SDM identity (the normalized image path, `sdmTgProxyAppId`;
/// its `sdmOverview` entries carry `"kind":"telegram-proxy"`). The tunnel
/// ledger behind the rest of the Windows Data Manager never sees it (the
/// proxy is forced-direct), so nothing is counted twice.
///
/// Both the proxy page («Data usage») and the Windows Data Manager's
/// Telegram Proxy row read their figures through [TgpUsageReader.read] —
/// the same `sdmOverview(period)` answer, the same entry match — so for the
/// same period they show the same bytes. Usage only: no limit, no rule.
library;

import 'sdm_win_client.dart';

/// The SDM overview period a Data Manager range maps to. Only «today» and
/// «this month» have an SDM twin; every other range keeps «day» and the
/// row says so (it never pretends to cover a rolling window).
enum TgpUsagePeriod { day, month }

extension TgpUsagePeriodWire on TgpUsagePeriod {
  String get wire => name;
}

/// One read of the proxy's usage for one period.
class TgpUsage {
  const TgpUsage({
    required this.period,
    required this.ready,
    this.appId,
    this.up,
    this.down,
    this.total,
    this.quality = 'none',
    this.measured = false,
  });

  /// Nothing read (not Windows / the meter is not running / no answer).
  const TgpUsage.unavailable(this.period)
      : ready = false,
        appId = null,
        up = null,
        down = null,
        total = null,
        quality = 'none',
        measured = false;

  final TgpUsagePeriod period;

  /// The SDM service answered a ready state and the proxy's id is known.
  final bool ready;
  final String? appId;
  final num? up;
  final num? down;
  final num? total;

  /// The entry's own quality (`exact`, `at-least`, ...) — passed through,
  /// never upgraded; `none` = no entry for the proxy in this period.
  final String quality;

  /// Whether the overview measured anything at all in this period (so a
  /// missing proxy entry reads as «0», not as «unknown»).
  final bool measured;

  /// The proxy has a measured figure in this period.
  bool get has => ready && quality != 'none' && total != null;

  /// «≥ » for a lower bound.
  bool get atLeast => quality == 'at-least';
}

class TgpUsageReader {
  /// Reads the proxy's usage for [period] from [sdm]. [appId] is the proxy's
  /// SDM identity when the caller already knows it; otherwise [resolveAppId]
  /// (normally `TelegramProxyClient.sdmAppId`) is asked once, and the
  /// overview's `"kind":"telegram-proxy"` tag is the last resort. Never
  /// throws: any failure answers [TgpUsage.unavailable].
  static Future<TgpUsage> read(
    SdmWinClient sdm, {
    required TgpUsagePeriod period,
    String? appId,
    Future<String?> Function()? resolveAppId,
    SdmQuotaState? state,
  }) async {
    if (!sdm.supported) return TgpUsage.unavailable(period);
    try {
      var id = appId;
      if (id == null && resolveAppId != null) {
        try {
          id = await resolveAppId();
        } catch (_) {}
      }
      final q = state ?? await sdm.state();
      final ov = await sdm.overview(period.wire);
      final o = (ov['overview'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
      Map<String, dynamic>? entry;
      for (final a in (o['apps'] as List? ?? const [])) {
        if (a is! Map) continue;
        final m = a.cast<String, dynamic>();
        if (m['kind'] == 'telegram-proxy' && id == null) id = m['app'] as String?;
        if (id != null && m['app'] == id) entry = m;
      }
      final u = (entry?['usage'] as Map?)?.cast<String, dynamic>();
      return TgpUsage(
        period: period,
        ready: q.ready && id != null,
        appId: id,
        up: u?['up'] as num?,
        down: u?['down'] as num?,
        total: u?['total'] as num?,
        quality: (u?['quality'] as String?) ?? 'none',
        measured: ((o['total'] as Map?)?['quality'] ?? 'none') != 'none',
      );
    } catch (_) {
      return TgpUsage.unavailable(period);
    }
  }
}

/// Bytes as both screens print them (binary units, one decimal under 100).
String tgpBytes(num b) {
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v >= 100 || i == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)} ${u[i]}';
}

/// The figure both screens print («5.0 MB», «≥ 5.0 MB», «0 B» when the
/// period was measured without the proxy, «—» when nothing is known).
String tgpUsageFigure(TgpUsage u) {
  if (u.has) return '${u.atLeast ? '≥ ' : ''}${tgpBytes(u.total!)}';
  return u.ready && u.measured ? tgpBytes(0) : '—';
}
