/// Pro mode — the hub (embedded in the core page when the expert toggle is
/// on) and its category sub-pages (pushed like the SNI page).
///
/// Information architecture (owner: «همه چیزی که هسته برای تنظیم ارائه
/// میده … ولی به شکلی که برای کاربر قابل فهم تر و ساده تر باشه»):
///  * HUB — a summary («N settings differ» + reset-all with confirm and
///    undo), a search over every setting in the current language, the
///    category rows (icon, one-line description, a changed-count badge),
///    «elsewhere in the app» links for what other pages already own, the
///    read-only «managed by the app» list and a masked command preview;
///  * CATEGORY PAGES — every control says what it does, its default, the
///    real core flag, where it applies (amber when the current protocol
///    does not read it), validates inline, and the page can reset itself.
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../connection/connection_state.dart';
import '../../connection/connection_store.dart';
import '../../connection/core_pro_settings.dart';
import '../../connection/core_settings.dart';
import '../../connection/platform_engine_adapter.dart'
    show AetherArguments, UpstreamGap;
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import 'core_pro_registry.dart';
import 'pro_controls.dart';
import 'psiphon_page.dart';
import 'routing_page.dart';
import 'settings_controls.dart';
import 'sni_page.dart';
import 'subpage_frame.dart';
import 'tor_page.dart';

double _sc(BuildContext context) =>
    MediaQuery.sizeOf(context).width / AethGeometry.refWidth;

void _push(BuildContext context, ConnectionStore store, Widget page) {
  Navigator.of(context).push(
    aethPageRoute<void>(
      style: store.effectiveMotionStyle(context),
      builder: (_) => page,
    ),
  );
}

void _toastUndo(
  BuildContext context,
  ConnectionStore store,
  String message,
  CoreSettings before,
) {
  final strings = AppStrings.of(context);
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(fontFamily: 'IRANYekanX'),
        ),
        action: SnackBarAction(
          key: const ValueKey('pro-undo'),
          label: strings.pro('undo'),
          onPressed: () => proApply(store, before),
        ),
      ),
    );
}

/// Opens the category page of [cat].
void openProCategory(BuildContext context, ConnectionStore store, ProCat cat) {
  _push(
    context,
    store,
    switch (cat) {
      ProCat.tlsLab => ProTlsLabPage(store: store),
      ProCat.tor => TorSettingsPage(store: store),
      ProCat.psiphon => PsiphonSettingsPage(store: store),
      _ => ProCategoryPage(store: store, cat: cat),
    },
  );
}

// ===========================================================================
// HUB
// ===========================================================================

class CoreProHub extends StatefulWidget {
  const CoreProHub({super.key, required this.store});

  final ConnectionStore store;

  @override
  State<CoreProHub> createState() => _CoreProHubState();
}

class _CoreProHubState extends State<CoreProHub> {
  String _query = '';

  ConnectionStore get store => widget.store;

  Future<void> _resetAll() async {
    final strings = AppStrings.of(context);
    final ok = await showAethDialog<bool>(
      context: context,
      style: store.effectiveMotionStyle(context),
      builder: (_) => _ConfirmDialog(
        title: strings.pro('resetAllTitle'),
        body: strings.pro('resetAllBody'),
        yes: strings.pro('resetConfirm'),
        no: strings.closeDialogCancel,
      ),
    );
    if (ok != true || !mounted) return;
    final before = store.coreSettings;
    proApply(store, proReset(before, kProSpecs));
    if (!mounted) return;
    _toastUndo(context, store, strings.pro('resetDone'), before);
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = _sc(context);
    final core = store.coreSettings;
    final changed = proChangedCount(core);
    final ctx = ProContext.of(store);
    final results = proSearch(strings, _query);

    return Column(
      key: const ValueKey('pro-hub'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ---- summary ----
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Directionality(
                textDirection: appContentDirection(context),
                child: Row(
                  children: [
                    SettingsIconBox(
                      asset: changed == 0
                          ? AppAssets.iconTickCircle
                          : AppAssets.iconSetting,
                      size: SettingsMetrics.iconChip * s,
                      glyph: SettingsMetrics.iconGlyph * s,
                    ),
                    SizedBox(width: SettingsMetrics.md * s),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            changed == 0
                                ? strings.pro('summaryDefault')
                                : strings.proN('summaryChanged', changed),
                            key: const ValueKey('pro-summary'),
                            style: settingsTitleStyle(s),
                          ),
                          SizedBox(height: 2 * s),
                          Text(
                            strings.pro('hubIntro'),
                            style: settingsDescStyle(s),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (!ctx.aether) ...[
                SizedBox(height: 10 * s),
                ProNote(strings.pro('notAether'), tone: ProNoteTone.warn),
              ],
              SizedBox(height: 12 * s),
              ProQuietButton(
                keyId: 'pro-reset-all',
                label: strings.pro('resetAll'),
                danger: true,
                onTap: changed == 0 ? null : _resetAll,
              ),
            ],
          ),
        ),

        // ---- search ----
        SizedBox(height: 16 * s),
        _SearchField(
          hint: strings.pro('searchHint'),
          onChanged: (v) => setState(() => _query = v),
        ),
        SizedBox(height: 16 * s),

        if (_query.trim().isNotEmpty) ...[
          SubSectionHeading(
            icon: AppAssets.iconSearch,
            title: strings.pro('searchResults'),
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: results.isEmpty
                ? SettingInfoText(strings.pro('searchNone'))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < results.length; i++) ...[
                        if (i > 0) const SubSectionDivider(),
                        _SpecResultRow(
                          spec: results[i],
                          changed: proChanged(results[i], core),
                          onTap: () => openProCategory(
                            context,
                            store,
                            results[i].cat,
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ] else ...[
          // ---- categories ----
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final cat in kProCats.keys.where((c) => c != ProCat.tlsLab))
                  ...[
                    if (cat != ProCat.net) const SubSectionDivider(),
                    _CategoryRow(
                      cat: cat,
                      count: proCatChangedCount(core, cat) +
                          (cat == ProCat.tls
                              ? proCatChangedCount(core, ProCat.tlsLab)
                              : 0),
                      onTap: () => openProCategory(context, store, cat),
                    ),
                  ],
              ],
            ),
          ),

          // ---- elsewhere in the app ----
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconMap,
            title: strings.pro('catElsewhere'),
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingInfoText(strings.pro('elsewhereMain')),
                const SubSectionDivider(),
                SettingNavRow(
                  keyId: 'pro-go-sni',
                  icon: AppAssets.iconSearch,
                  title: strings.sniRowTitle,
                  description: '\u2066--masque-sni\u2069',
                  onTap: () => _push(context, store, SniSettingsPage(store: store)),
                ),
                const SubSectionDivider(),
                SettingNavRow(
                  keyId: 'pro-go-routing',
                  icon: AppAssets.iconFilter1,
                  title: strings.settingsRouting,
                  description: strings.pro('elsewhereRouting'),
                  onTap: () =>
                      _push(context, store, RoutingSettingsPage(store: store)),
                ),
                const SubSectionDivider(),
                SettingNavRow(
                  keyId: 'pro-go-tor',
                  icon: AppAssets.iconShieldPlus,
                  title: strings.settingsTor,
                  description: strings.pro('elsewhereTor'),
                  onTap: () => _push(context, store, TorSettingsPage(store: store)),
                ),
                const SubSectionDivider(),
                SettingNavRow(
                  keyId: 'pro-go-psiphon',
                  icon: AppAssets.iconDiscovery1,
                  title: strings.settingsPsiphon,
                  description: strings.pro('elsewherePsiphon'),
                  onTap: () =>
                      _push(context, store, PsiphonSettingsPage(store: store)),
                ),
                const SubSectionDivider(),
                SettingNavRow(
                  keyId: 'pro-managed',
                  icon: AppAssets.iconUnlock1,
                  title: strings.pro('catManaged'),
                  description: strings.pro('catManagedD'),
                  onTap: () => _push(context, store, ProManagedPage(store: store)),
                ),
              ],
            ),
          ),

          // ---- command preview ----
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconMenuFries,
            title: strings.pro('preview'),
          ),
          const SubSectionGap.headingToCard(),
          _CommandPreviewCard(store: store),
        ],
      ],
    );
  }
}

class _SearchField extends StatefulWidget {
  const _SearchField({required this.hint, required this.onChanged});

  final String hint;
  final ValueChanged<String> onChanged;

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _sc(context);
    final style = TextStyle(
      fontFamily: 'IRANYekanX',
      fontSize: 12.5 * s,
      color: AethColors.textPrimary,
    );
    return Directionality(
      textDirection: appContentDirection(context),
      child: TextField(
        key: const ValueKey('field-pro-search'),
        controller: _c,
        onChanged: (v) {
          setState(() {});
          widget.onChanged(v);
        },
        style: style,
        decoration: InputDecoration(
          isDense: true,
          hintText: widget.hint,
          hintStyle: style.copyWith(color: AethColors.textSecondary),
          filled: true,
          fillColor: AethColors.cardDark,
          prefixIcon: Padding(
            padding: EdgeInsets.symmetric(horizontal: 12 * s),
            child: SvgGlyph(
              asset: AppAssets.iconSearch,
              size: 16 * s,
              color: AethColors.textSecondary,
            ),
          ),
          prefixIconConstraints: BoxConstraints(minWidth: 40 * s),
          suffixIcon: _c.text.isEmpty
              ? null
              : GestureDetector(
                  key: const ValueKey('pro-search-clear'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    _c.clear();
                    setState(() {});
                    widget.onChanged('');
                  },
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12 * s),
                    child: SvgGlyph(
                      asset: AppAssets.iconCloseCircle,
                      size: 16 * s,
                      color: AethColors.textSecondary,
                    ),
                  ),
                ),
          contentPadding:
              EdgeInsets.symmetric(horizontal: 12 * s, vertical: 12 * s),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16 * s),
            borderSide: BorderSide(color: AethColors.hairline),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16 * s),
            borderSide: BorderSide(color: AethColors.hairline),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16 * s),
            borderSide: BorderSide(color: AethColors.accentConnected),
          ),
        ),
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.cat,
    required this.count,
    required this.onTap,
  });

  final ProCat cat;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = _sc(context);
    final strings = AppStrings.of(context);
    final info = kProCats[cat]!;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Semantics(
        button: true,
        child: GestureDetector(
          key: ValueKey('nav-pro-${cat.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SettingRowLayout(
            icon: info.icon,
            title: strings.pro(info.titleKey),
            description: strings.pro(info.descKey),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ProCountBadge(
                  count,
                  key: ValueKey('pro-badge-${cat.name}'),
                  semanticLabel: strings.proN('changedBadge', count),
                ),
                SizedBox(width: 6 * s),
                SvgGlyph(
                  asset: settingsChevronAsset(context),
                  size: 16 * s,
                  color: AethColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SpecResultRow extends StatelessWidget {
  const _SpecResultRow({
    required this.spec,
    required this.changed,
    required this.onTap,
  });

  final ProSpec spec;
  final bool changed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = _sc(context);
    final strings = AppStrings.of(context);
    return Directionality(
      textDirection: appContentDirection(context),
      child: GestureDetector(
        key: ValueKey('pro-result-${spec.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(spec.title(strings), style: settingsTitleStyle(s)),
                  SizedBox(height: 3 * s),
                  Wrap(
                    spacing: 6 * s,
                    runSpacing: 4 * s,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ProFlagChip(spec.flag),
                      Text(
                        switch (spec.cat) {
                          ProCat.tor => strings.settingsTor,
                          ProCat.psiphon => strings.settingsPsiphon,
                          _ => strings.pro(kProCats[spec.cat]!.titleKey),
                        },
                        style: settingsDescStyle(s).copyWith(fontSize: 10 * s),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (changed) ...[
              Container(
                width: 8 * s,
                height: 8 * s,
                decoration: BoxDecoration(
                  color: AethColors.accentConnected,
                  shape: BoxShape.circle,
                ),
              ),
              SizedBox(width: 8 * s),
            ],
            SvgGlyph(
              asset: settingsChevronAsset(context),
              size: 16 * s,
              color: AethColors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _CommandPreviewCard extends StatelessWidget {
  const _CommandPreviewCard({required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final s = _sc(context);
    final strings = AppStrings.of(context);
    final preview = proCommandPreview(store);
    if (preview == null) {
      return SubSectionCard(child: SettingInfoText(strings.pro('notAether')));
    }
    final command = 'aether ${preview.args.join(' ')}';
    final env = preview.env.entries.map((e) => '${e.key}=${e.value}').join('\n');
    final full = env.isEmpty ? command : '$env\n$command';
    final mono = TextStyle(
      fontFamily: 'IRANYekanX',
      fontSize: 10.5 * s,
      height: 1.6,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: AethColors.textPrimary.withValues(alpha: 0.9),
    );
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingInfoText(strings.pro('previewDesc')),
          SizedBox(height: 10 * s),
          Container(
            padding: EdgeInsets.all(10 * s),
            decoration: BoxDecoration(
              color: AethColors.sheetDescCard,
              borderRadius: BorderRadius.circular(12 * s),
              border: Border.all(color: AethColors.hairline),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (env.isNotEmpty) ...[
                    Text(
                      strings.pro('previewEnv'),
                      style: settingsDescStyle(s).copyWith(fontSize: 10 * s),
                    ),
                    SelectableText(
                      env,
                      key: const ValueKey('pro-preview-env'),
                      style: mono,
                    ),
                    SizedBox(height: 8 * s),
                  ],
                  SelectableText(
                    command,
                    key: const ValueKey('pro-preview-args'),
                    style: mono,
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: 10 * s),
          ProQuietButton(
            keyId: 'pro-copy',
            icon: AppAssets.iconCategory,
            label: strings.pro('copy'),
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: full));
              if (!context.mounted) return;
              ScaffoldMessenger.maybeOf(context)
                ?..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text(
                      strings.pro('copied'),
                      style: const TextStyle(fontFamily: 'IRANYekanX'),
                    ),
                  ),
                );
            },
          ),
        ],
      ),
    );
  }
}

class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({
    required this.title,
    required this.body,
    required this.yes,
    required this.no,
  });

  final String title;
  final String body;
  final String yes;
  final String no;

  @override
  Widget build(BuildContext context) {
    final s = _sc(context);
    Widget button(String key, String label, bool primary) => GestureDetector(
          key: ValueKey(key),
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).pop(primary),
          child: Container(
            height: 44 * s,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: primary
                  ? AethColors.statusDisconnected
                  : AethColors.sheetDescCard,
              borderRadius: BorderRadius.circular(14 * s),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                fontWeight: FontWeight.w700,
                fontSize: 13 * s,
                color: primary
                    ? AethColors.onPillDisconnected
                    : AethColors.textPrimary,
              ),
            ),
          ),
        );
    return Directionality(
      textDirection: appContentDirection(context),
      child: Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          width: 326 * s,
          padding: EdgeInsets.all(20 * s),
          decoration: BoxDecoration(
            color: AethColors.cardDark,
            borderRadius: BorderRadius.circular(21 * s),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 16 * s,
                  color: AethColors.textPrimary,
                ),
              ),
              SizedBox(height: 6 * s),
              Text(
                body,
                textAlign: TextAlign.center,
                style: settingsDescStyle(s).copyWith(fontSize: 12 * s),
              ),
              SizedBox(height: 18 * s),
              button('pro-confirm-yes', yes, true),
              SizedBox(height: 12 * s),
              button('pro-confirm-no', no, false),
            ],
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// CATEGORY PAGES
// ===========================================================================

/// The builders every category page shares.
class _B {
  _B(this.context, this.store)
      : strings = AppStrings.of(context),
        s = _sc(context),
        ctx = ProContext.of(store);

  final BuildContext context;
  final ConnectionStore store;
  final AppStrings strings;
  final double s;
  final ProContext ctx;

  CoreSettings get core => store.coreSettings;
  CoreProSettings get pro => store.coreSettings.pro;

  void set(void Function(CoreSettings c) f) => store.updateCore(f);

  String secs(int n) => strings.proN('secs', n);

  Widget section(String icon, String title, List<Widget> items,
      {String? subtitle}) {
    final rows = <Widget>[];
    for (final w in items) {
      if (rows.isNotEmpty) rows.add(const SubSectionDivider());
      rows.add(w);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 24 * s),
        SubSectionHeading(icon: icon, title: title, subtitle: subtitle),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        ),
      ],
    );
  }

  Widget toggle(
    String id,
    bool value,
    ValueChanged<bool> onChanged, {
    bool defaultOn = false,
    String? desc,
  }) {
    final spec = proSpec(id);
    return ProItem(
      spec: spec,
      ctx: ctx,
      descOverride: desc,
      defaultText: strings.pro(defaultOn ? 'on' : 'off'),
      trailing: AethSwitch(
        key: ValueKey('toggle-$id'),
        value: value,
        onChanged: onChanged,
        semanticLabel: spec.title(strings),
      ),
    );
  }

  Widget stepper(
    String id,
    String rangeKey,
    int value,
    int def,
    ValueChanged<int> onChanged, {
    String Function(int v)? fmt,
    String? desc,
  }) {
    final r = kProRanges[rangeKey]!;
    final f = fmt ?? secs;
    return ProItem(
      spec: proSpec(id),
      ctx: ctx,
      descOverride: desc,
      defaultText: f(def),
      below: ProStepper(
        keyId: id,
        value: value,
        min: r.min,
        max: r.max,
        step: r.step,
        label: f(value),
        onChanged: onChanged,
      ),
    );
  }

  Widget field(
    String id,
    String value,
    ValueChanged<String> onChanged, {
    String hint = '',
    bool Function(String v)? valid,
    String? error,
    String? defaultText,
    bool obscure = false,
    int maxLines = 1,
    String? desc,
  }) {
    final v = value.trim();
    final bad = v.isNotEmpty && valid != null && !valid(v);
    return ProItem(
      spec: proSpec(id),
      ctx: ctx,
      descOverride: desc,
      defaultText: defaultText ?? strings.pro('none'),
      error: bad ? (error ?? strings.pro('errList')) : null,
      below: ProTextField(
        keyId: id,
        value: value,
        hint: hint,
        obscure: obscure,
        maxLines: maxLines,
        invalid: bad,
        onChanged: onChanged,
      ),
    );
  }

  Widget pills<T>(
    String id,
    List<(T, String)> options,
    T selected,
    ValueChanged<T> onSelect, {
    required String defaultText,
    List<Widget> extra = const [],
    String? desc,
    String? error,
  }) =>
      ProItem(
        spec: proSpec(id),
        ctx: ctx,
        descOverride: desc,
        defaultText: defaultText,
        error: error,
        below: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingPills<T>(
              keyId: id,
              options: options,
              selected: selected,
              onSelect: onSelect,
            ),
            for (final w in extra) ...[SizedBox(height: 10 * s), w],
          ],
        ),
      );
}

class ProCategoryPage extends StatelessWidget {
  const ProCategoryPage({super.key, required this.store, required this.cat});

  final ConnectionStore store;
  final ProCat cat;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final info = kProCats[cat]!;
    return SubPageFrame(
      store: store,
      title: strings.pro(info.titleKey),
      icon: info.icon,
      subtitle: strings.pro(info.descKey),
      children: () {
        final b = _B(context, store);
        final specs = [
          ...proSpecsOf(cat),
          if (cat == ProCat.tls) ...proSpecsOf(ProCat.tlsLab),
        ];
        final changed = proChangedCount(store.coreSettings, specs);
        return [
          if (!b.ctx.aether) ProNote(strings.pro('notAether'), tone: ProNoteTone.warn),
          ...switch (cat) {
            ProCat.net => _net(b),
            ProCat.hops => _hops(b),
            ProCat.masque => _masque(b),
            ProCat.tls => _tls(b),
            ProCat.zt => _zt(b),
            ProCat.api => _api(b),
            ProCat.perf => _perf(b),
            ProCat.diag => _diag(b),
            ProCat.tlsLab || ProCat.tor || ProCat.psiphon => const <Widget>[],
          },
          SizedBox(height: 24 * b.s),
          ProQuietButton(
            keyId: 'pro-reset-section',
            label: strings.pro('resetSection'),
            onTap: changed == 0
                ? null
                : () {
                    final before = store.coreSettings;
                    proApply(store, proReset(before, specs));
                    _toastUndo(
                        context, store, strings.pro('sectionDone'), before);
                  },
          ),
          SizedBox(height: 12 * b.s),
          SettingInfoText(strings.appliesNextConnect),
        ];
      },
    );
  }

  // ---- Network & endpoints ----
  List<Widget> _net(_B b) {
    final st = b.strings;
    final hvOn = b.core.handshakeViaMode != HandshakeViaMode.off;
    return [
      b.section(AppAssets.iconWifi, st.pro('catNet'), [
        b.pills<IpVersion>(
          'ip-version',
          [
            (IpVersion.v4, st.ipV4),
            (IpVersion.v6, st.ipV6),
            (IpVersion.dual, st.ipDual),
          ],
          b.core.ipVersion,
          (v) => b.set((c) => c.ipVersion = v),
          defaultText: st.ipV4,
          extra: [
            if (hvOn && b.core.ipVersion == IpVersion.v6)
              ProNote(st.hvIpv6Conflict, tone: ProNoteTone.warn),
          ],
        ),
        b.field(
          'manual-peer',
          b.core.manualPeer,
          (v) => b.set((c) => c.manualPeer = v.trim()),
          hint: st.peerHint,
          valid: isValidPeer,
          error: st.pro('errEndpoint'),
          defaultText: st.pro('scanned'),
        ),
        b.field(
          'wg-peer',
          b.pro.wgPeer,
          (v) => b.set((c) => c.pro.wgPeer = v.trim()),
          hint: '162.159.192.1:2408',
          valid: isValidEndpoint,
          error: st.pro('errEndpoint'),
          defaultText: st.pro('scanned'),
        ),
        b.field(
          'upstream',
          b.core.upstreamProxy,
          (v) => b.set((c) => c.upstreamProxy = v.trim()),
          hint: st.upstreamHint,
          defaultText: st.pro('off'),
        ),
        // Audit D9 — never pretend: the current protocol's reason for not
        // using the upstream proxy, when it does not.
        if (AetherArguments.upstreamNotAppliedReason(
          b.core,
          b.store.selectedProtocol,
          windows: defaultTargetPlatform == TargetPlatform.windows,
          tunnel: b.store.connectionMode == ConnectionMode.tunnel,
        ) case final gap?)
          ProNote(switch (gap) {
            UpstreamGap.lantern => st.upstreamGapLantern,
            UpstreamGap.windowsRelay => st.upstreamGapRelay,
            UpstreamGap.torNeedsSocks5 => st.upstreamGapTorSocks,
          }, tone: ProNoteTone.warn),
      ]),
      b.section(AppAssets.iconSend3, st.pro('httpProxy.t'), [
        b.toggle(
          'http-proxy',
          b.pro.httpProxy,
          (v) => b.set((c) => c.pro.httpProxy = v),
        ),
        if (b.pro.httpProxy) ...[
          ProItem(
            spec: proSpec('http-proxy'),
            ctx: b.ctx,
            titleOverride: st.pro('httpProxyPort.t'),
            descOverride: '127.0.0.1:${b.pro.httpProxyPort}',
            defaultText: '$kDefaultHttpProxyPort',
            error: isValidHttpProxyPort(b.pro.httpProxyPort)
                ? null
                : st.pro('errPort'),
            trailing: _PortStepper(
              value: b.pro.httpProxyPort,
              onChanged: (v) => b.set((c) => c.pro.httpProxyPort = v),
            ),
          ),
          ProNote(st.pro('httpProxyShield')),
        ],
        b.stepper(
          'exit-loc-secs',
          'exitLocSecs',
          b.pro.exitLocSecs,
          60,
          (v) => b.set((c) => c.pro.exitLocSecs = v),
        ),
      ]),
    ];
  }

  // ---- Protocol hops ----
  List<Widget> _hops(_B b) {
    final st = b.strings;
    final p = b.pro;
    final nat64Desc = switch (p.nat64Mode) {
      Nat64ProMode.follow => st.pro('nat64FollowDesc'),
      Nat64ProMode.off => st.pro('nat64OffDesc'),
      Nat64ProMode.countries => st.pro('nat64CountriesDesc'),
      Nat64ProMode.prefixes => st.pro('nat64PrefixesDesc'),
    };
    String? hopError(String o, String i) => switch (hopPairError(o, i)) {
      null => null,
      HopPairError.sameAddress => st.pro('errSameHop'),
      _ => st.pro('errEndpoint'),
    };
    Widget hop(String id, String value, ValueChanged<String> on, String? err,
            String hint) =>
        ProItem(
          spec: proSpec(id),
          ctx: b.ctx,
          defaultText: st.pro('scanned'),
          error: err,
          below: ProTextField(
            keyId: id,
            value: value,
            hint: hint,
            invalid: err != null,
            onChanged: on,
          ),
        );
    final wiwErr = hopError(p.wiwOuter, p.wiwInner);
    final mimErr = hopError(p.mimOuter, p.mimInner);
    final prefixesBad = p.nat64Mode == Nat64ProMode.prefixes &&
        p.nat64Prefixes.trim().isNotEmpty &&
        !isValidNat64PrefixList(p.nat64Prefixes);
    return [
      b.section(AppAssets.iconLocation, st.pro('goolHead'), [
        b.field(
          'gool-peer',
          p.goolPeer,
          (v) => b.set((c) => c.pro.goolPeer = v.trim()),
          hint: '162.159.192.1:2408',
          valid: isValidEndpoint,
          error: st.pro('errEndpoint'),
          defaultText: st.pro('auto'),
        ),
        b.pills<Nat64ProMode>(
          'nat64',
          [
            (Nat64ProMode.follow, st.pro('nat64Follow')),
            (Nat64ProMode.off, st.pro('nat64Off')),
            (Nat64ProMode.countries, st.pro('nat64Countries')),
            (Nat64ProMode.prefixes, st.pro('nat64Prefixes')),
          ],
          p.nat64Mode,
          (v) => b.set((c) => c.pro.nat64Mode = v),
          defaultText: st.pro('nat64Follow'),
          error: prefixesBad
              ? st.pro('errPrefix')
              : (p.nat64Mode == Nat64ProMode.countries &&
                      p.nat64Countries.isEmpty)
                  ? st.pro('errPickOne')
                  : null,
          extra: [
            SettingInfoText(nat64Desc),
            if (p.nat64Mode == Nat64ProMode.countries)
              ProChips(
                keyId: 'nat64',
                options: kNat64Countries,
                selected: p.nat64Countries,
                onChanged: (v) => b.set((c) => c.pro.nat64Countries = v),
              ),
            if (p.nat64Mode == Nat64ProMode.prefixes)
              ProTextField(
                keyId: 'nat64-prefixes',
                value: p.nat64Prefixes,
                hint: '2a00:1098:2b::1:0:0/96',
                maxLines: 3,
                invalid: prefixesBad,
                onChanged: (v) => b.set((c) => c.pro.nat64Prefixes = v),
              ),
            if (p.nat64Mode != Nat64ProMode.follow)
              ProNote(st.pro('nat64Overrides')),
          ],
        ),
      ]),
      b.section(AppAssets.iconShuffle1, st.pro('wiwHead'), [
        ProNote(st.pro('hopsHint')),
        b.toggle('wiw-scan', p.wiwScan, (v) => b.set((c) => c.pro.wiwScan = v)),
        if (!p.wiwScan) ...[
          hop('wiw-outer', p.wiwOuter,
              (v) => b.set((c) => c.pro.wiwOuter = v.trim()),
              p.wiwOuter.trim().isEmpty ? null : wiwErr, '162.159.192.1:2408'),
          hop('wiw-inner', p.wiwInner,
              (v) => b.set((c) => c.pro.wiwInner = v.trim()),
              p.wiwInner.trim().isEmpty ? null : wiwErr, '188.114.96.1:2408'),
        ],
      ]),
      b.section(AppAssets.iconSwap1, st.pro('mimHead'), [
        b.toggle('mim-scan', p.mimScan, (v) => b.set((c) => c.pro.mimScan = v)),
        if (!p.mimScan) ...[
          hop('mim-outer', p.mimOuter,
              (v) => b.set((c) => c.pro.mimOuter = v.trim()),
              p.mimOuter.trim().isEmpty ? null : mimErr, '162.159.198.1:443'),
          hop('mim-inner', p.mimInner,
              (v) => b.set((c) => c.pro.mimInner = v.trim()),
              p.mimInner.trim().isEmpty ? null : mimErr, '188.114.97.1:443'),
        ],
      ]),
      b.section(AppAssets.iconHexWave, st.pro('wgHead'), [
        b.stepper('keepalive', 'wgKeepalive', p.wgKeepalive, 5,
            (v) => b.set((c) => c.pro.wgKeepalive = v)),
        b.toggle('profile-retry', p.wgProfileRetry,
            (v) => b.set((c) => c.pro.wgProfileRetry = v),
            defaultOn: true),
        b.stepper('wg-stale', 'wgStaleSecs', p.wgStaleSecs, 10,
            (v) => b.set((c) => c.pro.wgStaleSecs = v)),
        b.stepper('wg-cooldown', 'wgCooldownSecs', p.wgCooldownSecs, 300,
            (v) => b.set((c) => c.pro.wgCooldownSecs = v)),
        SettingInfoText(st.pro('envNote')),
      ]),
    ];
  }

  // ---- MASQUE transport & timing ----
  List<Widget> _masque(_B b) {
    final st = b.strings;
    final p = b.pro;
    final openerDesc = switch (p.opener) {
      MasqueOpener.auto => st.pro('openerAutoD'),
      MasqueOpener.stun => st.pro('openerStunD'),
      MasqueOpener.quicV2 => st.pro('openerQuicD'),
      MasqueOpener.off => st.pro('openerOffD'),
    };
    return [
      b.section(AppAssets.iconShuffle1, st.pro('scopeH3'), [
        b.toggle('quic-v2', b.core.quicV2, (v) => b.set((c) => c.quicV2 = v),
            defaultOn: true),
        b.pills<MasqueOpener>(
          'opener',
          [
            (MasqueOpener.auto, st.pro('auto')),
            (MasqueOpener.stun, 'STUN'),
            (MasqueOpener.quicV2, 'QUIC v2'),
            (MasqueOpener.off, st.pro('off')),
          ],
          p.opener,
          (v) => b.set((c) => c.pro.opener = v),
          defaultText: st.pro('auto'),
          extra: [
            SettingInfoText(openerDesc),
            if (!b.core.quicV2 && p.opener == MasqueOpener.auto)
              ProNote(st.pro('openerQuicNote')),
          ],
        ),
        b.pills<NoizeProfile>(
          'noize',
          [
            (NoizeProfile.defaultValue, st.noizeDefault),
            (NoizeProfile.off, st.noizeOff),
            (NoizeProfile.light, st.noizeLight),
            (NoizeProfile.firewall, st.noizeFirewall),
            (NoizeProfile.balanced, st.noizeBalanced),
            (NoizeProfile.gfw, st.noizeGfw),
            (NoizeProfile.aggressive, st.noizeAggressive),
          ],
          b.core.noize,
          (v) => b.set((c) => c.noize = v),
          defaultText: st.noizeBalanced,
        ),
      ]),
      b.section(AppAssets.iconArrowSwapHorizontal, st.pro('scopeH2'), [
        b.field(
          'h2-peer',
          p.h2Peer,
          (v) => b.set((c) => c.pro.h2Peer = v.trim()),
          hint: '162.159.198.2:443',
          valid: isValidEndpoint,
          error: st.pro('errEndpoint'),
          defaultText: st.pro('scanned'),
        ),
        b.stepper('h2-keepalive', 'h2KeepaliveSecs', p.h2KeepaliveSecs, 15,
            (v) => b.set((c) => c.pro.h2KeepaliveSecs = v)),
        b.stepper('h2-keepalive-timeout', 'h2KeepaliveTimeoutSecs',
            p.h2KeepaliveTimeoutSecs, 20,
            (v) => b.set((c) => c.pro.h2KeepaliveTimeoutSecs = v)),
      ]),
      b.section(AppAssets.iconTimeCircle1, st.pro('catMasque'), [
        b.toggle('data-check', p.dataCheck,
            (v) => b.set((c) => c.pro.dataCheck = v),
            defaultOn: true),
        if (p.dataCheck)
          b.stepper('validate-secs', 'validateSecs', p.validateSecs, 10,
              (v) => b.set((c) => c.pro.validateSecs = v)),
        b.stepper('startup-secs', 'startupSecs', p.startupSecs, 30,
            (v) => b.set((c) => c.pro.startupSecs = v)),
        b.stepper('reconnect-secs', 'reconnectSecs', p.reconnectSecs, 2,
            (v) => b.set((c) => c.pro.reconnectSecs = v)),
        SettingInfoText(st.pro('envNote')),
      ]),
    ];
  }

  // ---- Encryption & TLS ----
  List<Widget> _tls(_B b) {
    final st = b.strings;
    final p = b.pro;
    final echDesc = switch (b.core.echMode) {
      EchMode.off => st.echOffDesc,
      EchMode.auto => st.echAutoDesc,
      EchMode.manual => st.echManualDesc,
    };
    final preset = p.tlsPreset;
    final labCount = proCatChangedCount(b.core, ProCat.tlsLab);
    return [
      b.section(AppAssets.iconShieldTick, st.secTls, [
        b.toggle('tls-verify', b.core.tlsVerify,
            (v) => b.set((c) => c.tlsVerify = v)),
        b.toggle('insecure', p.insecure, (v) => b.set((c) => c.pro.insecure = v)),
        if (p.insecure)
          ProNote(st.pro('insecureWarn'), tone: ProNoteTone.danger),
      ]),
      b.section(AppAssets.iconLock1, st.echLabel, [
        b.pills<EchMode>(
          'ech-mode',
          [
            (EchMode.off, st.echOff),
            (EchMode.auto, st.echAuto),
            (EchMode.manual, st.echManual),
          ],
          b.core.echMode,
          (v) => b.set((c) => c.echMode = v),
          desc: echDesc,
          defaultText: st.echOff,
          extra: [
            if (b.core.echMode == EchMode.manual) ...[
              SettingLabel(st.echKeyLabel),
              ProTextField(
                keyId: 'ech-key',
                value: b.core.echKey,
                hint: st.echKeyHint,
                onChanged: (v) => b.set((c) => c.echKey = v.trim()),
              ),
            ],
            if (b.core.echMode != EchMode.off) ...[
              SettingLabel(st.echDnsLabel),
              ProTextField(
                keyId: 'ech-dns',
                value: b.core.echDns,
                hint: st.echDnsHint,
                onChanged: (v) => b.set((c) => c.echDns = v.trim()),
              ),
            ],
          ],
        ),
        b.field(
          'ech-domain',
          p.echDomain,
          (v) => b.set((c) => c.pro.echDomain = v.trim()),
          hint: 'cloudflare-ech.com',
          valid: isValidSni,
          error: st.pro('errDomain'),
          defaultText: 'cloudflare-ech.com',
        ),
      ]),
      b.section(AppAssets.iconScan1, st.pro('lab.t'), [
        Directionality(
          textDirection: appContentDirection(b.context),
          child: Semantics(
            button: true,
            child: GestureDetector(
              key: const ValueKey('nav-pro-tlsLab'),
              behavior: HitTestBehavior.opaque,
              onTap: () => openProCategory(b.context, store, ProCat.tlsLab),
              child: SettingRowLayout(
                icon: AppAssets.iconScan1,
                title: st.pro('lab.t'),
                description: _presetName(st, preset),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ProCountBadge(labCount),
                    SizedBox(width: 6 * b.s),
                    SvgGlyph(
                      asset: settingsChevronAsset(b.context),
                      size: 16 * b.s,
                      color: AethColors.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ]),
    ];
  }

  // ---- Zero Trust ----
  List<Widget> _zt(_B b) {
    final st = b.strings;
    final p = b.pro;
    final team = p.ztTeamName;
    final idSet = p.ztAccessId.trim().isNotEmpty;
    final secretSet = p.ztAccessSecret.trim().isNotEmpty;
    final pairBad = idSet != secretSet;
    final hasCreds =
        (idSet && secretSet) || looksLikeJwt(p.ztAccessToken.trim());
    return [
      SizedBox(height: 8 * b.s),
      ProNote(st.pro('ztIntro')),
      b.section(AppAssets.iconShieldStar, st.pro('catZt'), [
        b.field(
          'zt-team',
          p.ztTeam,
          (v) => b.set((c) => c.pro.ztTeam = v.trim()),
          hint: 'my-team',
          valid: (v) => normalizeTeam(v) != null,
          error: st.pro('errTeam'),
          defaultText: st.pro('off'),
        ),
        if (team != null) ...[
          b.field(
            'zt-access-id',
            p.ztAccessId,
            (v) => b.set((c) => c.pro.ztAccessId = v.trim()),
            hint: 'xxxxxxxx.access',
            valid: isValidCredential,
            error: pairBad ? st.pro('errPair') : st.pro('errCredential'),
          ),
          b.field(
            'zt-access-secret',
            p.ztAccessSecret,
            (v) => b.set((c) => c.pro.ztAccessSecret = v.trim()),
            obscure: true,
            valid: isValidCredential,
            error: st.pro('errCredential'),
          ),
          if (pairBad) ProNote(st.pro('errPair'), tone: ProNoteTone.warn),
          b.field(
            'zt-access-token',
            p.ztAccessToken,
            (v) => b.set((c) => c.pro.ztAccessToken = v.trim()),
            obscure: true,
            valid: looksLikeJwt,
            error: st.pro('errToken'),
          ),
          b.toggle('zt-gateway', p.ztGateway,
              (v) => b.set((c) => c.pro.ztGateway = v)),
          if (!hasCreds)
            ProNote(st.pro('ztNeedsCreds'), tone: ProNoteTone.warn),
          ProNote(st.pro('ztVerifyNote')),
        ],
      ]),
      SizedBox(height: 16 * b.s),
      ProNote(st.pro('ztStorage'), tone: ProNoteTone.warn),
      SizedBox(height: 10 * b.s),
      ProNote(st.pro('ztNoEmail')),
    ];
  }

  // ---- WARP API ----
  List<Widget> _api(_B b) {
    final st = b.strings;
    final p = b.pro;
    final sni = p.apiSni.trim().toLowerCase();
    final host = p.apiHost.trim().toLowerCase();
    final mismatch = sni.isNotEmpty && host.isNotEmpty && sni != host;
    return [
      SizedBox(height: 8 * b.s),
      ProNote(st.pro('apiIntro')),
      b.section(AppAssets.iconWebsite, st.pro('catApi'), [
        b.field(
          'api-address',
          p.apiAddress,
          (v) => b.set((c) => c.pro.apiAddress = v.trim()),
          hint: '162.159.137.105',
          valid: isValidApiAddress,
          error: st.pro('errApiAddr'),
          defaultText: st.pro('auto'),
        ),
        b.field(
          'api-sni',
          p.apiSni,
          (v) => b.set((c) => c.pro.apiSni = v.trim()),
          hint: 'api.cloudflareclient.com',
          valid: isValidApiName,
          error: st.pro('errDomain'),
          defaultText: st.pro('auto'),
        ),
        b.field(
          'api-host',
          p.apiHost,
          (v) => b.set((c) => c.pro.apiHost = v.trim()),
          hint: 'api.devices.cloudflare.com',
          valid: isValidApiName,
          error: st.pro('errDomain'),
          defaultText: 'api.devices.cloudflare.com',
        ),
        if (mismatch) ProNote(st.pro('apiMismatch'), tone: ProNoteTone.warn),
      ]),
    ];
  }

  // ---- Performance & limits ----
  List<Widget> _perf(_B b) {
    final st = b.strings;
    final p = b.pro;
    return [
      b.section(AppAssets.iconGraphUp, st.pro('perf.t'), [
        b.pills<PerfProfile>(
          'perf',
          [
            (PerfProfile.auto, st.pro('auto')),
            (PerfProfile.low, st.pro('perfLow')),
            (PerfProfile.medium, st.pro('perfMedium')),
            (PerfProfile.high, st.pro('perfHigh')),
          ],
          p.perf,
          (v) => b.set((c) => c.pro.perf = v),
          defaultText: st.pro('auto'),
        ),
      ]),
      b.section(AppAssets.iconActivity4, st.pro('perfConn'), [
        b.stepper('max-clients', 'maxClients', p.maxClients, 0,
            (v) => b.set((c) => c.pro.maxClients = v),
            fmt: (v) => v == 0 ? st.pro('auto') : '$v'),
        b.stepper('tcp-connect', 'tcpConnectSecs', p.tcpConnectSecs, 30,
            (v) => b.set((c) => c.pro.tcpConnectSecs = v)),
        b.stepper('tcp-keepalive', 'tcpKeepaliveSecs', p.tcpKeepaliveSecs, 60,
            (v) => b.set((c) => c.pro.tcpKeepaliveSecs = v)),
        b.stepper('half-close', 'halfCloseSecs', p.halfCloseSecs, 30,
            (v) => b.set((c) => c.pro.halfCloseSecs = v)),
      ]),
      b.section(AppAssets.iconFilter1, st.pro('perfRouting'), [
        b.toggle('route-sniff', p.routeSniff,
            (v) => b.set((c) => c.pro.routeSniff = v),
            defaultOn: true),
        if (p.routeSniff)
          b.stepper('route-sniff-ms', 'routeSniffMs', p.routeSniffMs, 400,
              (v) => b.set((c) => c.pro.routeSniffMs = v),
              fmt: (v) => st.proN('ms', v)),
        ProItem(
          spec: proSpec('ironclad-port'),
          ctx: b.ctx,
          defaultText: '80',
          trailing: _PortStepper(
            value: p.ironcladPort,
            onChanged: (v) => b.set((c) => c.pro.ironcladPort = v),
            min: 1,
          ),
          below: SettingInfoText(st.pro('scopeIronclad')),
        ),
      ]),
      b.section(AppAssets.iconProfile1, st.pro('perfIdentity'), [
        b.toggle('reprovision', p.reprovision,
            (v) => b.set((c) => c.pro.reprovision = v),
            defaultOn: true),
      ]),
      SizedBox(height: 12 * b.s),
      SettingInfoText(st.pro('envNote')),
    ];
  }

  // ---- Diagnostics ----
  List<Widget> _diag(_B b) {
    final st = b.strings;
    final p = b.pro;
    return [
      b.section(AppAssets.iconActivity4, st.secDiagnostics, [
        b.pills<CoreLogLevel>(
          'log-level',
          [
            (CoreLogLevel.error, st.pro('logError')),
            (CoreLogLevel.warn, st.pro('logWarn')),
            (CoreLogLevel.info, st.logInfo),
            (CoreLogLevel.debug, st.logDebug),
            (CoreLogLevel.trace, st.logTrace),
          ],
          b.core.logLevel,
          (v) => b.set((c) => c.logLevel = v),
          defaultText: st.logInfo,
        ),
        b.toggle('stats', p.stats, (v) => b.set((c) => c.pro.stats = v)),
        if (p.stats)
          ProItem(
            spec: proSpec('stats'),
            ctx: b.ctx,
            titleOverride: st.pro('statsSecs.t'),
            descOverride: '',
            flagOverride: '--stats-secs',
            defaultText: b.secs(60),
            below: ProStepper(
              keyId: 'stats-secs',
              value: p.statsSecs,
              min: kProRanges['statsSecs']!.min,
              max: kProRanges['statsSecs']!.max,
              step: kProRanges['statsSecs']!.step,
              label: b.secs(p.statsSecs),
              onChanged: (v) => b.set((c) => c.pro.statsSecs = v),
            ),
          ),
      ]),
    ];
  }
}

String _presetName(AppStrings st, TlsPreset p) => switch (p) {
  TlsPreset.chromeDefault => st.pro('pChromeDefault'),
  TlsPreset.fullerChrome => st.pro('pFuller'),
  TlsPreset.chromeModern => st.pro('pModern'),
  TlsPreset.chrome120 => st.pro('p120'),
  TlsPreset.firefox => st.pro('pFirefox'),
  TlsPreset.custom => st.pro('pCustom'),
};

/// A port stepper (±1, and ±100 on a long press would be hidden UX, so
/// the value is also editable by typing).
class _PortStepper extends StatelessWidget {
  const _PortStepper({
    required this.value,
    required this.onChanged,
    this.min = 1024,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final int min;

  @override
  Widget build(BuildContext context) {
    final s = _sc(context);
    return SizedBox(
      width: 96 * s,
      child: ProTextField(
        keyId: 'port-$min',
        value: '$value',
        hint: '$value',
        onChanged: (v) {
          final n = int.tryParse(v.trim());
          if (n != null && n >= min && n <= 65535) onChanged(n);
        },
      ),
    );
  }
}

// ===========================================================================
// TLS FINGERPRINT LAB
// ===========================================================================

class ProTlsLabPage extends StatelessWidget {
  const ProTlsLabPage({super.key, required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return SubPageFrame(
      store: store,
      title: strings.pro('lab.t'),
      icon: AppAssets.iconScan1,
      subtitle: strings.pro('lab.d'),
      children: () {
        final b = _B(context, store);
        final st = b.strings;
        final p = b.pro;
        final preset = p.tlsPreset;
        final groupsForShares =
            isValidTlsGroups(p.tlsGroups) ? p.tlsGroups : '';
        Widget list(String id, String value, void Function(CoreSettings, String) w,
                bool Function(String) valid, String hint,
                {String? def}) =>
            b.field(
              id,
              value,
              (v) => b.set((c) => w(c, v.trim())),
              hint: hint,
              valid: valid,
              maxLines: 3,
              defaultText: def ?? st.pro('pChromeDefault'),
            );
        Widget ext(String id, bool value, void Function(CoreSettings, bool) w,
                {bool chromeOn = false}) =>
            b.toggle(id, value, (v) => b.set((c) => w(c, v)),
                defaultOn: chromeOn);
        return [
          ProNote(st.pro('labWarn'), tone: ProNoteTone.danger),
          SizedBox(height: 12 * b.s),
          ProQuietButton(
            keyId: 'pro-tls-back',
            label: st.pro('labBack'),
            onTap: preset == TlsPreset.chromeDefault
                ? null
                : () {
                    final before = store.coreSettings;
                    store.updateCore((c) => c.pro.resetTls());
                    _toastUndo(context, store, st.pro('sectionDone'), before);
                  },
          ),
          b.section(AppAssets.iconCategory, st.pro('labPresets'), [
            for (final t in TlsPreset.values)
              if (t != TlsPreset.custom || preset == TlsPreset.custom)
                _PresetRow(
                  keyId: 'tls-preset-${t.name}',
                  label: _presetName(st, t),
                  description: switch (t) {
                    TlsPreset.chromeDefault => st.pro('pChromeDefaultD'),
                    TlsPreset.fullerChrome => st.pro('pFullerD'),
                    TlsPreset.chromeModern => st.pro('pModernD'),
                    TlsPreset.chrome120 => st.pro('p120D'),
                    TlsPreset.firefox => st.pro('pFirefoxD'),
                    TlsPreset.custom => st.pro('pCustomD'),
                  },
                  selected: preset == t,
                  onTap: t == TlsPreset.custom
                      ? null
                      : () => store.updateCore((c) => c.pro.applyTlsPreset(t)),
                ),
          ]),
          b.section(AppAssets.iconMenuHamburger, st.pro('labLists'), [
            ProItem(
              spec: proSpec('tls-cert-compression'),
              ctx: b.ctx,
              defaultText: st.pro('none'),
              below: ProChips(
                keyId: 'cert-comp',
                options: kTlsCertCompressions,
                ordered: true,
                selected: p.tlsCertCompression.trim().isEmpty
                    ? const []
                    : p.tlsCertCompression
                        .split(':')
                        .where(kTlsCertCompressions.contains)
                        .toList(),
                onChanged: (v) =>
                    b.set((c) => c.pro.tlsCertCompression = v.join(':')),
              ),
            ),
            b.pills<TlsAlps>(
              'tls-alps',
              [
                (TlsAlps.none, st.pro('none')),
                (TlsAlps.current, '${st.pro('alpsNew')} 0x44cd'),
                (TlsAlps.legacy, '${st.pro('alpsOld')} 0x4469'),
              ],
              p.tlsAlps,
              (v) => b.set((c) => c.pro.tlsAlps = v),
              defaultText: st.pro('none'),
            ),
            list('tls-groups', p.tlsGroups, (c, v) => c.pro.tlsGroups = v,
                isValidTlsGroups, kChromeGroups,
                def: kChromeGroups),
            list('tls-key-shares', p.tlsKeyShares,
                (c, v) => c.pro.tlsKeyShares = v,
                (v) => isValidTlsKeyShares(v, groupsForShares), 'X25519:P-256'),
            list('tls-sigalgs', p.tlsSigalgs, (c, v) => c.pro.tlsSigalgs = v,
                isValidTlsSigalgs, 'ecdsa_secp256r1_sha256:rsa_pss_rsae_sha256'),
            list('tls-ciphers', p.tlsCiphers, (c, v) => c.pro.tlsCiphers = v,
                isValidTls12Ciphers, 'ALL:!aPSK:!ECDSA+SHA1:!3DES'),
            list('tls13-ciphers', p.tls13Ciphers,
                (c, v) => c.pro.tls13Ciphers = v, isValidTls13Ciphers,
                'TLS_AES_128_GCM_SHA256:TLS_CHACHA20_POLY1305_SHA256'),
            list('tls-trust-anchors', p.tlsTrustAnchors,
                (c, v) => c.pro.tlsTrustAnchors = v, isValidTlsTrustAnchors,
                '11129.9.1:11129.9.4',
                def: st.pro('none')),
            b.field(
              'tls-server-padding',
              p.tlsServerPadding,
              (v) => b.set((c) => c.pro.tlsServerPadding = v.trim()),
              hint: '6000',
              valid: isValidTlsServerPadding,
              error: st.pro('errPadding'),
            ),
          ]),
          b.section(AppAssets.iconCrop1, st.pro('labExt'), [
            ext('disable-grease', p.disableGrease,
                (c, v) => c.pro.disableGrease = v),
            ext('grease-sigalgs', p.greaseSigalgs,
                (c, v) => c.pro.greaseSigalgs = v),
            ext('ech-grease', p.echGrease, (c, v) => c.pro.echGrease = v),
            ext('disable-ocsp', p.disableOcsp,
                (c, v) => c.pro.disableOcsp = v),
            ext('disable-sct', p.disableSct, (c, v) => c.pro.disableSct = v),
            ext('disable-ticket', p.disableSessionTicket,
                (c, v) => c.pro.disableSessionTicket = v),
            ext('disable-permutation', p.disableExtPermutation,
                (c, v) => c.pro.disableExtPermutation = v),
          ]),
          SizedBox(height: 12 * b.s),
          SettingInfoText(st.appliesNextConnect),
        ];
      },
    );
  }
}

/// One selectable preset (a radio row: ring + label + one-line summary).
class _PresetRow extends StatelessWidget {
  const _PresetRow({
    required this.keyId,
    required this.label,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final String keyId;
  final String label;
  final String description;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = _sc(context);
    return Directionality(
      textDirection: appContentDirection(context),
      child: Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          key: ValueKey(keyId),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 20 * s,
                height: 20 * s,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected
                        ? AethColors.accentConnected
                        : AethColors.textSecondary,
                    width: 1.6,
                  ),
                ),
                alignment: Alignment.center,
                child: selected
                    ? Container(
                        width: 10 * s,
                        height: 10 * s,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AethColors.accentConnected,
                        ),
                      )
                    : null,
              ),
              SizedBox(width: SettingsMetrics.md * s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: settingsTitleStyle(s)),
                    SizedBox(height: 2 * s),
                    Text(description, style: settingsDescStyle(s)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// MANAGED BY THE APP (read-only)
// ===========================================================================

/// (flags, reason key) — every cli.rs option the app sets itself or never
/// offers, so the user sees nothing is hidden.
const List<(String, String)> kProManaged = <(String, String)>[
  ('--bind', 'm.bind'),
  ('--config  --wg-config  --masque-config', 'm.config'),
  ('--loopback-gate', 'm.gate'),
  ('--psiphon-bin  --native-lib-dir  --tor-pt  --tor-pt-dir', 'm.bins'),
  ('--tor-dir  --psiphon-dir', 'm.dirs'),
  ('--tor-bind  --psiphon-bind', 'm.ports'),
  ('--quick-reconnect  --no-quick-reconnect', 'm.lastconn'),
  ('--masque  --wg  --gool  --gool-classic  --mim  --protocol', 'm.protocol'),
  ('--tor  --tor-reverse  --tor-only  --psiphon  --psiphon-reverse  --psiphon-only', 'm.protocol'),
  ('--ip  --turbo  --balanced  --thorough  --verified  --ironclad  --verbose  --wiw-peers  --mim-peers', 'm.aliases'),
  ('--tor-bridge-file  --psiphon-config', 'm.files'),
  ('--mark', 'm.mark'),
  ('--register', 'm.register'),
  ('--routes', 'm.routes'),
  ('--access-email', 'm.email'),
  ('--dns', 'm.dns'),
  ('-v  -h  help', 'm.version'),
  ('RUST_LOG', 'm.rustlog'),
];

class ProManagedPage extends StatelessWidget {
  const ProManagedPage({super.key, required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = _sc(context);
    return SubPageFrame(
      store: store,
      title: strings.pro('catManaged'),
      icon: AppAssets.iconUnlock1,
      subtitle: strings.pro('catManagedD'),
      children: () => [
        ProNote(strings.pro('managedIntro')),
        SizedBox(height: 16 * s),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < kProManaged.length; i++) ...[
                if (i > 0) const SubSectionDivider(),
                Directionality(
                  textDirection: appContentDirection(context),
                  child: Column(
                    key: ValueKey('pro-managed-$i'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6 * s,
                        runSpacing: 4 * s,
                        children: [
                          for (final f in kProManaged[i].$1.split('  '))
                            ProFlagChip(f),
                        ],
                      ),
                      SizedBox(height: 6 * s),
                      Text(
                        strings.pro(kProManaged[i].$2),
                        style: settingsDescStyle(s),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ===========================================================================
// TOR / PSIPHON PAGES — the core options those pages lacked
// ===========================================================================

/// The extra Tor options (bridges.rs / tor.rs), rendered on the Tor page.
List<Widget> proTorSection(BuildContext context, ConnectionStore store) {
  final b = _B(context, store);
  final st = b.strings;
  final p = b.pro;
  final country = p.torCountry.trim();
  return [
    b.section(AppAssets.iconShieldPlus, st.pro('torMore'), [
      b.pills<TorRelayMode>(
        'tor-relays',
        [
          (TorRelayMode.auto, st.pro('relaysAuto')),
          (TorRelayMode.only, st.pro('relaysOnly')),
          (TorRelayMode.off, st.pro('off')),
        ],
        p.torRelays,
        (v) => b.set((c) => c.pro.torRelays = v),
        defaultText: st.pro('relaysAuto'),
        extra: [
          if (p.torRelays != TorRelayMode.off)
            Row(
              children: [
                Expanded(child: SettingLabel(st.pro('relayCount.t'))),
                ProStepper(
                  keyId: 'tor-relay-count',
                  value: p.torRelayCount,
                  min: 0,
                  max: kProRanges['torRelayCount']!.max,
                  step: kProRanges['torRelayCount']!.step,
                  label: p.torRelayCount == 0
                      ? st.pro('auto')
                      : '${p.torRelayCount}',
                  onChanged: (v) => b.set((c) => c.pro.torRelayCount = v),
                ),
              ],
            ),
        ],
      ),
      b.toggle('tor-relay-ports', p.torRelayPortsAny,
          (v) => b.set((c) => c.pro.torRelayPortsAny = v)),
      b.toggle('tor-bridges-first', p.torBridgesFirst,
          (v) => b.set((c) => c.pro.torBridgesFirst = v)),
      b.stepper('tor-stall', 'torStallSecs', p.torStallSecs, 75,
          (v) => b.set((c) => c.pro.torStallSecs = v)),
      ProItem(
        spec: proSpec('tor-country'),
        ctx: b.ctx,
        defaultText: st.pro('auto'),
        error: country.isEmpty ||
                RegExp(r'^[a-zA-Z]{2}$').hasMatch(country)
            ? null
            : st.pro('errCountry'),
        below: ProTextField(
          keyId: 'tor-country',
          value: p.torCountry,
          hint: 'ir',
          onChanged: (v) => b.set((c) => c.pro.torCountry = v.trim()),
        ),
      ),
      b.field(
        'tor-check',
        p.torCheck,
        (v) => b.set((c) => c.pro.torCheck = v.trim()),
        hint: 'check.torproject.org:443',
        valid: isValidHostPort,
        error: st.pro('errHostPort'),
        defaultText: 'check.torproject.org:443',
      ),
      b.toggle('tor-http', p.torHttp, (v) => b.set((c) => c.pro.torHttp = v)),
      if (p.torHttp)
        _HttpPortRow(
          keyId: 'tor-http-port',
          value: p.torHttpPort,
          clash: p.torHttpPort == p.httpProxyPort && p.httpProxy,
          onChanged: (v) => b.set((c) => c.pro.torHttpPort = v),
        ),
    ]),
  ];
}

/// The extra Psiphon option (psiphon.rs), rendered on the Psiphon page.
List<Widget> proPsiphonSection(BuildContext context, ConnectionStore store) {
  final b = _B(context, store);
  final st = b.strings;
  final p = b.pro;
  return [
    b.section(AppAssets.iconDiscovery1, st.pro('psiphonMore'), [
      b.toggle('psiphon-http', p.psiphonHttp,
          (v) => b.set((c) => c.pro.psiphonHttp = v)),
      if (p.psiphonHttp)
        _HttpPortRow(
          keyId: 'psiphon-http-port',
          value: p.psiphonHttpPort,
          clash: p.psiphonHttpPort == p.httpProxyPort && p.httpProxy,
          onChanged: (v) => b.set((c) => c.pro.psiphonHttpPort = v),
        ),
    ]),
  ];
}

class _HttpPortRow extends StatelessWidget {
  const _HttpPortRow({
    required this.keyId,
    required this.value,
    required this.clash,
    required this.onChanged,
  });

  final String keyId;
  final int value;
  final bool clash;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = _sc(context);
    final st = AppStrings.of(context);
    final bad = clash || !isValidHttpProxyPort(value);
    return Directionality(
      textDirection: appContentDirection(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: SettingLabel('${st.pro('portLabel')} 127.0.0.1:$value')),
              SizedBox(
                width: 96 * s,
                child: ProTextField(
                  keyId: keyId,
                  value: '$value',
                  invalid: bad,
                  onChanged: (v) {
                    final n = int.tryParse(v.trim());
                    if (n != null && n >= 1 && n <= 65535) onChanged(n);
                  },
                ),
              ),
            ],
          ),
          if (bad) ...[
            SizedBox(height: 6 * s),
            Text(
              '${st.pro('errPort')} • ${st.pro('notSent')}',
              style: settingsDescStyle(s).copyWith(color: AethColors.semanticError),
            ),
          ],
        ],
      ),
    );
  }
}
