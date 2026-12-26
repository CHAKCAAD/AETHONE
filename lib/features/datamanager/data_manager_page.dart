/// «مصرف داده» — the phone's own usage card on the Traffic Analytics hub
/// (docs/data-manager.md §14).
///
/// [DmDeviceCard]: current network, today / this month, Mobile vs Wi-Fi.
/// S3.12 item 1 — the Limits UI (plan, app limits, alerts, the standalone
/// Data Manager page and the per-app limit page) was removed (owner: it did
/// not work). The native Smart Data Manager is untouched; this card no
/// longer reads the mobile plan, so any persisted limit / plan is ignored
/// by the UI. Every figure is a read of the native side; an absent figure
/// is «—» / «not measured», never zero.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../datamanager/dm_client.dart';
import '../../datamanager/dm_models.dart';
import '../../datamanager/dm_strings.dart';
import '../settings/subpage_frame.dart';
import 'dm_widgets.dart';

/// The current network as the user knows it.
String dmNetNow(DmStrings s, DmNet? n) => n == null ? s.g('netUnknown') : dmNetName(s, n);

IconData _netIcon(DmNet? n) => switch (n) {
  DmNet.wifi => Icons.wifi_rounded,
  DmNet.mobile => Icons.signal_cellular_alt_rounded,
  DmNet.roaming => Icons.public_rounded,
  DmNet.any => Icons.all_inclusive_rounded,
  DmNet.ethernet => Icons.settings_ethernet_rounded,
  DmNet.cellular => Icons.signal_cellular_alt_rounded,
  DmNet.unknown => Icons.help_outline_rounded,
  null => Icons.signal_wifi_off_rounded,
};

/// «Now on: Wi-Fi» — the live underlying network (never the tunnel).
class DmNetNowChip extends StatelessWidget {
  const DmNetNowChip({super.key, required this.net});
  final DmNet? net;

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final color = net == null
        ? AethColors.textSecondary
        : net == DmNet.wifi
        ? DmPalette.wifi
        : DmPalette.mobile;
    return Container(
      key: const ValueKey('dm-net-now'),
      padding: EdgeInsets.symmetric(horizontal: 10 * sc, vertical: 6 * sc),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12 * sc),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_netIcon(net), size: 15 * sc, color: color),
          SizedBox(width: 6 * sc),
          Flexible(
            child: Text(
              s.f('netNow', {'net': dmNetNow(s, net)}),
              overflow: TextOverflow.ellipsis,
              style: dmText(context, 11.5, w: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Device card (the hub's «Usage» tab)
// ---------------------------------------------------------------------------

/// What the PHONE used (every app, in or out of the tunnel): the current
/// network, today / this month, Mobile vs Wi-Fi. Reads
/// Android's own counters; without Usage Access the mobile total still
/// comes from the permission-free counter (no Wi-Fi split then).
class DmDeviceCard extends StatefulWidget {
  const DmDeviceCard({super.key, this.client});
  final DmClient? client;

  @override
  State<DmDeviceCard> createState() => _DmDeviceCardState();
}

class _DmDeviceCardState extends State<DmDeviceCard> {
  late final DmClient _c = widget.client ?? DmClient.instance;
  late final AppLifecycleListener _life;
  DmState? _st;
  DmOverview _ov = DmOverview.empty;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: () => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_c.supported) return;
    try {
      final st = await _c.state();
      final ov = await _c.overview(days: 31);
      if (!mounted) return;
      setState(() {
        _st = st;
        _ov = ov;
      });
    } catch (e) {
      debugPrint('DataManager: device card load failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final st = _st;
    if (!_c.supported || st == null) return const SizedBox.shrink();
    final days = _ov.days;
    final today = days.isNotEmpty ? days.last : null;
    final month = days
        .where((d) => d.t >= _ov.monthStart)
        .fold<DmUsage>(
          const DmUsage(),
          (a, b) => DmUsage(mobileUp: a.mobileUp + b.mobileUp, mobileDown: a.mobileDown + b.mobileDown, wifiUp: a.wifiUp + b.wifiUp, wifiDown: a.wifiDown + b.wifiDown),
        );
    final split = _ov.source != 'counter';
    final hasDays = days.isNotEmpty;
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(s.g('devicePhone'), style: dmText(context, 13, w: FontWeight.w700))),
              Flexible(child: DmNetNowChip(net: st.currentNet)),
            ],
          ),
          SizedBox(height: 12 * sc),
          if (hasDays) ...[
            Row(
              children: [
                Expanded(child: DmStat(split ? s.g('today') : '${s.g('today')} · ${s.g('mobile')}', today == null ? '—' : dmBytes(split ? today.total : today.mobile), big: true)),
                Expanded(child: DmStat(split ? s.g('thisMonth') : '${s.g('thisMonth')} · ${s.g('mobile')}', dmBytes(split ? month.total : month.mobile), big: true)),
              ],
            ),
            if (split) ...[
              SizedBox(height: 12 * sc),
              DmSplitBar(mobile: month.mobile, wifi: month.wifi, mobileLabel: s.g('mobile'), wifiLabel: s.g('wifi')),
            ],
          ] else
            Text(s.g('deviceNoData'), style: dmText(context, 11, color: AethColors.textSecondary, height: 1.6)),
        ],
      ),
    );
  }
}

