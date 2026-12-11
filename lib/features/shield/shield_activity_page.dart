/// Family Shield — activity report: the native aggregated ProtectionEvents
/// (ShieldAdmin `events`, parent session required) for a window. Nothing is
/// invented: no session → a locked note, no rows → the empty state.
library;

import 'package:flutter/material.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../shield/shield_client.dart';
import '../../shield/shield_controller.dart';
import '../../shield/shield_models.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import 'shield_widgets.dart';

class ShieldActivityPage extends StatefulWidget {
  const ShieldActivityPage({super.key, required this.store, required this.controller, this.clock});

  final ConnectionStore store;
  final ShieldController controller;
  final DateTime Function()? clock;

  @override
  State<ShieldActivityPage> createState() => _ShieldActivityPageState();
}

class _ShieldActivityPageState extends State<ShieldActivityPage> {
  int _days = 1;
  List<ShieldEventView>? _events;
  ShieldAnswer? _answer;
  bool _loading = false;

  ShieldController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _c.hasSession) _load();
    });
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final now = (widget.clock ?? DateTime.now)().millisecondsSinceEpoch;
    // the batched rows are written first, so the report includes them
    await _c.client.flushEvents();
    if (!mounted) return;
    final (a, list) = await _c.events(
      shieldUnlocker(context, _c, widget.store),
      from: now - _days * 86400000,
      to: now,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _answer = a;
      _events = a.ok ? list : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return SubPageFrame(
      store: widget.store,
      title: t.fsNavActivity,
      icon: AppAssets.iconChart,
      subtitle: t.fsActNote,
      children: () => _body(t),
    );
  }

  List<Widget> _body(AppStrings t) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final events = _events;
    final rangePills = SettingPills<int>(
      keyId: 'shield-act-range',
      options: [(1, t.fsActRange24h), (7, t.fsActRange7d), (30, t.fsActRange30d)],
      selected: _days,
      onSelect: (d) {
        setState(() => _days = d);
        if (_c.hasSession) _load();
      },
    );
    if (events == null) {
      final failed = _answer != null && !_answer!.ok && !_answer!.sessionRequired;
      return [
        rangePills,
        const SubSectionGap.betweenRows(),
        SubSectionCard(
          key: const ValueKey('shield-act-locked'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ShieldText(failed ? t.fsError(_answer!.error, _answer!.detail) : t.fsActLocked, secondary: true),
              SizedBox(height: 12 * s),
              SettingActionButton(keyId: 'shield-act-unlock', label: t.fsUnlock, busy: _loading, onTap: _load),
            ],
          ),
        ),
      ];
    }
    final blocked = events.where((e) => e.kind == 'flow_block' || e.kind == 'dns_block' || e.kind == 'flow_killed');
    final total = blocked.fold<int>(0, (a, e) => a + e.count);
    return [
      rangePills,
      const SubSectionGap.betweenRows(),
      if (events.isEmpty)
        SubSectionCard(
          key: const ValueKey('shield-act-empty'),
          child: Directionality(
            textDirection: appContentDirection(context),
            child: Row(
              children: [
                SvgGlyph(asset: AppAssets.iconShield1, size: 20 * s, color: AethSurface.inkSecondary),
                SizedBox(width: 10 * s),
                Expanded(child: ShieldText(t.fsActEmpty, secondary: true)),
              ],
            ),
          ),
        )
      else ...[
        SubSectionCard(
          key: const ValueKey('shield-act-total'),
          child: Directionality(
            textDirection: appContentDirection(context),
            child: Row(
              children: [
                Expanded(child: ShieldText(t.fsActTotal, bold: true)),
                ShieldText('$total', bold: true, size: 18),
              ],
            ),
          ),
        ),
        const SubSectionGap.betweenRows(),
        SubSectionCard(
          key: const ValueKey('shield-act-list'),
          child: Column(
            children: [
              for (var i = 0; i < events.length; i++) ...[
                if (i > 0) const SubSectionDivider(),
                _EventRow(e: events[i]),
              ],
            ],
          ),
        ),
      ],
    ];
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.e});

  final ShieldEventView e;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final details = [
      if (e.level > 0) t.fsActLevel(e.level),
      if (e.category != null) t.fsCategory(e.category!),
      ?e.app,
      ?e.domain,
    ];
    return Directionality(
      textDirection: appContentDirection(context),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShieldText(t.fsActKind(e.kind), bold: true, size: 12.5),
                if (details.isNotEmpty) ShieldText(details.join(t.fsSep), secondary: true, size: 10.5),
              ],
            ),
          ),
          ShieldText('${e.count}', bold: true, size: 14),
        ],
      ),
    );
  }
}
