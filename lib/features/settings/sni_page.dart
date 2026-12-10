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

  void _select(String sni) {
    widget.store.updateCore((c) => c.masqueSni = normalizeSni(sni));
  }

  void _applyDraft() {
    final ok = isValidSni(_draft);
    setState(() => _draftBad = !ok);
    if (ok) _select(_draft);
  }

  List<String> _names(String current) => [
        if (!kMasqueSniPresets.contains(current)) current,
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
        final current = core.effectiveMasqueSni;
        final names = _names(current);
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
                    label: t.sniPickBest,
                    onTap: () {
                      final best = _tester.best();
                      if (best == null) {
                        setState(() => _noneHealthy = true);
                      } else {
                        setState(() => _noneHealthy = false);
                        _select(best);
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
                  initial: kMasqueSniPresets.contains(current) ? '' : current,
                  onChanged: (v) => setState(() {
                    _draft = v;
                    _draftBad = false;
                  }),
                ),
                SizedBox(height: 10 * s),
                SettingActionButton(
                  keyId: 'sni-custom-apply',
                  label: t.sniCustomApply,
                  onTap: _applyDraft,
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
                    selected: names[i] == current,
                    testLabel: t.sniTest,
                    testEnabled: !_tester.busy,
                    onSelect: () => _select(names[i]),
                    onTest: () => _tester.testOne(names[i], core),
                  ),
                ],
              ],
            ),
          ),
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
    required this.testLabel,
    required this.testEnabled,
    required this.onSelect,
    required this.onTest,
  });

  final String sni;
  final String? tag;
  final String status;
  final bool selected;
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
            description: tag == null ? status : '$tag · $status',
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
