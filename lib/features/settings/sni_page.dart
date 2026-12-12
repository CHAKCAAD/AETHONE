/// v1.1 — «نام سرور (SNI)»: the MASQUE server-name picker + health test,
/// pushed from the core page's SNI row. One preset list (the community
/// names that carry masque-h2 where the core default is blocked), a
/// validated custom domain, and a per-name / test-all health check that
/// marks each entry healthy (with latency) / blocked / no answer, plus a
/// pick-the-best action. The test runs through [SniTester] (see
/// connection/sni_probe.dart for the method).
library;

import 'package:flutter/material.dart';

import '../../connection/connection_state.dart';
import '../../connection/connection_store.dart';
import '../../connection/core_settings.dart';
import '../../connection/sni_probe.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class SniSettingsPage extends StatefulWidget {
  const SniSettingsPage({super.key, required this.store, this.probe});

  final ConnectionStore store;

  /// Test seam — production builds the platform probe (core, TLS fallback).
  final SniProbe? probe;

  @override
  State<SniSettingsPage> createState() => _SniSettingsPageState();
}

class _SniSettingsPageState extends State<SniSettingsPage> {
  late final SniTester _tester = SniTester(
    widget.probe ??
        PlatformSniProbe(
          coreAllowed: () => widget.store.state == VpnState.disconnected,
        ),
  )..addListener(_onTester);

  String _draft = '';
  bool _draftBad = false;
  bool _noneHealthy = false;

  /// Aether 2.5.0 — the last toggle that could not be applied (removing
  /// the only name / going past the cap); shown under the list.
  String? _listNote;

  void _onTester() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tester
      ..removeListener(_onTester)
      ..cancel()
      ..dispose();
    super.dispose();
  }

  /// Aether 2.5.0 — a tap adds the name to the list (`--masque-sni`
  /// takes several) or removes it; the list never goes empty and never
  /// past [kMaxMasqueSnis].
  void _toggle(String sni, AppStrings t) {
    final name = normalizeSni(sni);
    final current = widget.store.coreSettings.effectiveMasqueSnis;
    if (current.contains(name)) {
      if (current.length == 1) {
        setState(() => _listNote = t.sniLastOne);
        return;
      }
      setState(() => _listNote = null);
      widget.store.updateCore(
        (c) => c.masqueSnis = [for (final n in current) if (n != name) n],
      );
      return;
    }
    if (current.length >= kMaxMasqueSnis) {
      setState(() => _listNote = t.sniLimit(kMaxMasqueSnis));
      return;
    }
    setState(() => _listNote = null);
    widget.store.updateCore((c) => c.masqueSnis = [...current, name]);
  }

  void _applyDraft(AppStrings t) {
    final ok = isValidSni(_draft);
    setState(() => _draftBad = !ok);
    if (!ok) return;
    final name = normalizeSni(_draft);
    if (!widget.store.coreSettings.effectiveMasqueSnis.contains(name)) {
      _toggle(name, t);
    }
  }

  List<String> _names(List<String> selected) => [
        for (final n in selected)
          if (!kMasqueSniPresets.contains(n)) n,
        ...kMasqueSniPresets,
      ];

  String _status(AppStrings t, SniProbeResult r) {
    final via = switch (r.method) {
      SniProbeMethod.core => ' · ${t.sniViaCore}',
      SniProbeMethod.tls => ' · ${t.sniViaTls}',
      null => '',
    };
    return switch (r.health) {
      SniHealth.untested => t.sniUntested,
      SniHealth.testing => t.sniTesting,
      SniHealth.healthy => '${t.sniHealthy(r.latencyMs ?? 0)}$via',
      SniHealth.blocked => '${t.sniBlocked}$via',
      SniHealth.timeout => '${t.sniTimeout}$via',
      SniHealth.error => '${t.sniError}$via',
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final store = widget.store;
    return SubPageFrame(
      store: store,
      title: t.secSni,
      icon: AppAssets.iconWebsite,
      subtitle: t.sniPageSub,
      children: () {
        final core = store.coreSettings;
        final selected = core.effectiveMasqueSnis;
        final names = _names(selected);
        return [
          // ---- Health test ----
          SubSectionHeading(icon: AppAssets.iconScan1, title: t.sniSecTest),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingActionButton(
                  keyId: 'sni-test-all',
                  label: t.sniTestAll,
                  busy: _tester.busy,
                  busyLabel: t.sniTesting,
                  onTap: () {
                    setState(() => _noneHealthy = false);
                    _tester.testAll(names, core);
                  },
                ),
                SizedBox(height: 10 * s),
                if (_tester.busy)
                  SettingActionButton(
                    keyId: 'sni-stop',
                    label: t.sniStop,
                    onTap: _tester.cancel,
                  )
                else
                  SettingActionButton(
                    keyId: 'sni-pick-best',
                    // Aether 2.5.0 — every healthy name, fastest first.
                    label: t.sniPickHealthy,
                    onTap: () {
                      final healthy = _tester.healthyRanked();
                      if (healthy.isEmpty) {
                        setState(() => _noneHealthy = true);
                      } else {
                        setState(() {
                          _noneHealthy = false;
                          _listNote = null;
                        });
                        widget.store.updateCore((c) => c.masqueSnis = healthy);
                      }
                    },
                  ),
                const SubSectionDivider(),
                SettingInfoText(_noneHealthy ? t.sniNoneHealthy : t.sniTestDesc),
              ],
            ),
          ),

          // ---- Custom domain ----
          SizedBox(height: 24 * s),
          SubSectionHeading(icon: AppAssets.iconAdd, title: t.sniSecCustom),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingField(
                  keyId: 'sni-custom',
                  label: t.sniCustomLabel,
                  hint: t.sniCustomHint,
                  initial: '',
                  onChanged: (v) => setState(() {
                    _draft = v;
                    _draftBad = false;
                  }),
                ),
                SizedBox(height: 10 * s),
                SettingActionButton(
                  keyId: 'sni-custom-apply',
                  label: t.sniCustomApply,
                  onTap: () => _applyDraft(t),
                ),
                if (_draftBad) ...[
                  const SubSectionDivider(),
                  SettingInfoText(t.sniInvalid),
                ],
              ],
            ),
          ),

          // ---- The list ----
          SizedBox(height: 24 * s),
          SubSectionHeading(icon: AppAssets.iconCategory, title: t.sniSecList),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < names.length; i++) ...[
                  if (i > 0) const SubSectionDivider(),
                  _SniRow(
                    sni: names[i],
                    tag: names[i] == kDefaultMasqueSni
                        ? t.sniAppDefaultTag
                        : names[i] == kCoreDefaultMasqueSni
                        ? t.sniCoreDefaultTag
                        : !kMasqueSniPresets.contains(names[i])
                        ? t.sniCustomTag
                        : null,
                    status: _status(t, _tester.resultOf(names[i])),
                    selected: selected.contains(names[i]),
                    order: selected.length > 1 && selected.contains(names[i])
                        ? selected.indexOf(names[i]) + 1
                        : null,
                    testLabel: t.sniTest,
                    testEnabled: !_tester.busy,
                    onSelect: () => _toggle(names[i], t),
                    onTest: () => _tester.testOne(names[i], core),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(height: 10 * s),
          SettingInfoText(_listNote ?? t.sniMultiDesc),
          SizedBox(height: 16 * s),
          SettingInfoText(t.appliesNextConnect),
        ];
      },
    );
  }
}

/// One name: a tap selects it (tick chip), the small «آزمایش» chip tests it.
class _SniRow extends StatelessWidget {
  const _SniRow({
    required this.sni,
    required this.tag,
    required this.status,
    required this.selected,
    this.order,
    required this.testLabel,
    required this.testEnabled,
    required this.onSelect,
    required this.onTest,
  });

  final String sni;
  final String? tag;
  final String status;
  final bool selected;

  /// Aether 2.5.0 — the 1-based position in the `--masque-sni` list when
  /// several names are selected (the first is sent first).
  final int? order;
  final String testLabel;
  final bool testEnabled;
  final VoidCallback onSelect;
  final VoidCallback onTest;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          key: ValueKey('sni-row-$sni'),
          behavior: HitTestBehavior.opaque,
          onTap: onSelect,
          child: SettingRowLayout(
            icon: selected ? AppAssets.iconTickCircle : AppAssets.iconWebsite,
            iconColor: selected ? null : AethColors.textSecondary,
            title: sni,
            titleMaxLines: 1,
            description: [
              if (order != null) '#$order',
              ?tag,
              status,
            ].join(' · '),
            trailing: GestureDetector(
              key: ValueKey('sni-test-$sni'),
              behavior: HitTestBehavior.opaque,
              onTap: testEnabled ? onTest : null,
              child: Opacity(
                opacity: testEnabled ? 1 : 0.45,
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 12 * s,
                    vertical: 7 * s,
                  ),
                  decoration: BoxDecoration(
                    color: AethColors.sheetDescCard,
                    borderRadius: BorderRadius.circular(12 * s),
                  ),
                  child: Text(
                    testLabel,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: FontWeight.w600,
                      fontSize: 11 * s,
                      color: AethColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
