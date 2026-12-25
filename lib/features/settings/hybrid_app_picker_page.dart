/// Hybrid routing UX — «Apps for the second route»: the full-page app
/// picker of ONE hybrid protocol. The page edits a draft of the chosen
/// set (search, All / Chosen / Installed / System filters, chosen apps
/// first) and returns it on Save; Back with unsaved changes asks first.
/// The list is lazily built and bounded (the routing page's own picker
/// pattern), so a phone with hundreds of apps only decodes the icons on
/// screen. Nothing here writes the store: the caller applies the result
/// through [HybridAppSelection.withChosen].
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../connection/app_catalog.dart';
import '../../connection/app_tunnel.dart';
import '../../connection/connection_store.dart';
import '../../connection/hybrid_app_selection.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/hybrid_ux_strings.dart';
import '../../l10n/s310_strings.dart';
import 'add_app_button.dart';
import 'app_icon_image.dart';
import 'hybrid_route_widgets.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

/// What the picker returns: the new chosen set (in display order) and the
/// labels of the apps, for the rows of the routing page.
class HybridPickResult {
  const HybridPickResult(this.chosen, this.labels);

  final Set<String> chosen;
  final Map<String, String> labels;
}

/// S3.10 (item 6): [running] — programs running now (Windows); its chip
/// is shown only when the list has any.
enum HxFilter { all, chosen, user, system, running }

class HybridAppPickerPage extends StatefulWidget {
  const HybridAppPickerPage({
    super.key,
    required this.store,
    required this.profile,
    required this.initial,
  });

  final ConnectionStore store;
  final ProtocolId profile;
  final Set<String> initial;

  @override
  State<HybridAppPickerPage> createState() => _HybridAppPickerPageState();
}

class _HybridAppPickerPageState extends State<HybridAppPickerPage> {
  List<InstalledApp>? _apps;
  bool _failed = false;
  String _query = '';
  HxFilter _filter = HxFilter.all;
  late final Set<String> _draft = {...widget.initial};
  final _search = TextEditingController();

  static const double _rowH = 62;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    AppCatalog.instance.apps().then((a) {
      if (mounted) setState(() => _apps = a);
    }, onError: (_) {
      if (mounted) setState(() => _failed = true);
    });
  }

  /// S3.10 (item 6) — a program added through «Add app…»: listed and
  /// chosen at once (the user picked it to route it).
  void _added(InstalledApp app) {
    setState(() {
      _draft.add(app.packageName);
      final list = [...?_apps];
      if (!list.any((a) => a.packageName.toLowerCase() == app.packageName.toLowerCase())) {
        list.add(app);
      }
      _apps = list;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _dirty => _draft.length != widget.initial.length || !_draft.containsAll(widget.initial);

  /// Chosen-at-open first (a stable order: rows never jump under the
  /// finger while toggling), then by name.
  List<InstalledApp> _visible() {
    final q = _query.trim().toLowerCase();
    final list = (_apps ?? const <InstalledApp>[]).where((a) {
      if (q.isNotEmpty && !a.label.toLowerCase().contains(q) && !a.packageName.toLowerCase().contains(q)) {
        return false;
      }
      return switch (_filter) {
        HxFilter.all => true,
        HxFilter.chosen => _draft.contains(a.packageName),
        HxFilter.user => !a.isSystem,
        HxFilter.system => a.isSystem,
        HxFilter.running => a.isRunning,
      };
    }).toList();
    list.sort((a, b) {
      final ca = widget.initial.contains(a.packageName) ? 0 : 1;
      final cb = widget.initial.contains(b.packageName) ? 0 : 1;
      if (ca != cb) return ca - cb;
      final byName = a.label.toLowerCase().compareTo(b.label.toLowerCase());
      return byName != 0 ? byName : a.packageName.compareTo(b.packageName);
    });
    return list;
  }

  void _toggle(String pkg) {
    HapticFeedback.selectionClick();
    setState(() => _draft.contains(pkg) ? _draft.remove(pkg) : _draft.add(pkg));
  }

  void _save() {
    final labels = {for (final a in _apps ?? const <InstalledApp>[]) a.packageName: a.label};
    Navigator.of(context).pop(HybridPickResult({..._draft}, labels));
  }

  Future<bool> _confirmDiscard() async {
    final hx = HybridUxStrings.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => hxConfirmDialog(
        ctx,
        title: hx.unsavedTitle,
        body: hx.unsavedBody,
        confirm: hx.discard,
        cancel: hx.keepEditing,
        danger: true,
      ),
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final hx = HybridUxStrings.of(context);
    final s = hxScale(context);
    final shown = _visible();
    final apps = _apps;
    final main = hxMainName(context, widget.profile);
    final alt = hxAltName(context, widget.profile);
    final screenH = MediaQuery.sizeOf(context).height;
    final listH = (screenH * 0.5).clamp(_rowH * 3 * s, _rowH * 9 * s);
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: SubPageFrame(
        store: widget.store,
        title: hx.pickerTitle,
        children: () => [
          // ---- what choosing means, with the two routes drawn ----
          SubSectionCard(
            child: Directionality(
              textDirection: appContentDirection(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(hx.pickerHint(main, alt), style: hxText(s, size: 12, w: FontWeight.w500, height: 1.5)),
                  SizedBox(height: 10 * s),
                  Row(
                    children: [
                      SvgGlyph(asset: AppAssets.iconTickCircle, size: 16 * s, color: AethColors.accentConnected),
                      SizedBox(width: 6 * s),
                      Flexible(
                        child: HxRouteChain(
                          route: HybridAppSelection.secondRoute(widget.profile),
                          strong: false,
                          showInternet: false,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: 14 * s),
          // ---- search + filters + list ----
          SubSectionCard(
            child: Directionality(
              textDirection: appContentDirection(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('hybrid-app-search'),
                    controller: _search,
                    onChanged: (v) => setState(() => _query = v),
                    style: hxText(s, size: 13, w: FontWeight.w500),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: strings.hybridSearchApps,
                      hintStyle: hxText(s, size: 12.5, w: FontWeight.w400, color: AethColors.textSecondary),
                      prefixIcon: Padding(
                        padding: EdgeInsetsDirectional.only(start: 12 * s, end: 8 * s),
                        child: SvgGlyph(asset: AppAssets.iconSearch, size: 18 * s, color: AethColors.textSecondary),
                      ),
                      prefixIconConstraints: BoxConstraints(minWidth: 38 * s),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              key: const ValueKey('hybrid-app-search-clear'),
                              tooltip: hx.clear,
                              onPressed: () => setState(() {
                                _search.clear();
                                _query = '';
                              }),
                              icon: SvgGlyph(asset: AppAssets.iconCloseCircle, size: 18 * s, color: AethColors.textSecondary),
                            ),
                      filled: true,
                      fillColor: AethColors.sheetDescCard,
                      contentPadding: EdgeInsets.symmetric(vertical: 12 * s),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12 * s),
                        borderSide: BorderSide(color: AethColors.hairline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12 * s),
                        borderSide: BorderSide(color: AethColors.hairline),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12 * s),
                        borderSide: BorderSide(color: AethColors.accentConnected),
                      ),
                    ),
                  ),
                  SizedBox(height: 10 * s),
                  _FilterChips(
                    selected: _filter,
                    chosenCount: _draft.length,
                    showRunning: (apps ?? const <InstalledApp>[]).any((a) => a.isRunning),
                    onSelect: (f) => setState(() => _filter = f),
                  ),
                  if (AppCatalog.canPickExecutable) ...[
                    SizedBox(height: 10 * s),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: AddAppButton(onAdded: _added),
                    ),
                  ],
                  SizedBox(height: 10 * s),
                  if (apps == null)
                    SettingInfoText(_failed ? strings.tunnelAppsLoadFailed : strings.tunnelAppsLoading)
                  else if (shown.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 18 * s),
                      child: Text(hx.noMatch,
                          key: const ValueKey('hybrid-picker-empty'),
                          textAlign: TextAlign.center,
                          style: hxText(s, size: 12, w: FontWeight.w500, color: AethColors.textSecondary)),
                    )
                  else
                    SizedBox(
                      height: shown.length * _rowH * s < listH ? shown.length * _rowH * s : listH,
                      child: ListView.builder(
                        key: const ValueKey('hybrid-picker-list'),
                        padding: EdgeInsets.zero,
                        itemExtent: _rowH * s,
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final a = shown[i];
                          final on = _draft.contains(a.packageName);
                          return _PickRow(
                            key: ValueKey('hybrid-pick-${a.packageName}'),
                            app: a,
                            chosen: on,
                            semantics: on ? hx.semChosen(a.label, alt) : hx.semNotChosen(a.label, main),
                            onTap: () => _toggle(a.packageName),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(height: 14 * s),
          // ---- count + save ----
          Directionality(
            textDirection: appContentDirection(context),
            child: Row(
              children: [
                Expanded(
                  child: AnimatedSwitcher(
                    duration: Duration(milliseconds: MotionScope.of(context).recipe.controlMs),
                    child: Text(
                      hx.chosenCount(_draft.length),
                      key: ValueKey('hybrid-picker-count-${_draft.length}'),
                      style: hxText(s,
                          size: 12,
                          color: _draft.isEmpty ? AethColors.textSecondary : AethColors.accentInk),
                    ),
                  ),
                ),
                if (_draft.isNotEmpty)
                  TextButton(
                    key: const ValueKey('hybrid-picker-clear-all'),
                    style: TextButton.styleFrom(minimumSize: Size(44 * s, 44 * s)),
                    onPressed: () => setState(_draft.clear),
                    child: Text(hx.clearAll, style: hxText(s, size: 12, color: AethColors.textSecondary)),
                  ),
              ],
            ),
          ),
          SizedBox(height: 8 * s),
          SettingActionButton(
            keyId: 'hybrid-picker-save',
            label: hx.done(_draft.length),
            onTap: _save,
          ),
        ],
      ),
    );
  }
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({
    required this.selected,
    required this.chosenCount,
    required this.onSelect,
    this.showRunning = false,
  });

  final HxFilter selected;
  final int chosenCount;
  final bool showRunning;
  final ValueChanged<HxFilter> onSelect;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final hx = HybridUxStrings.of(context);
    final recipe = MotionScope.of(context).recipe;
    String label(HxFilter f) => switch (f) {
          HxFilter.all => hx.filterAll,
          HxFilter.chosen => '${hx.filterChosen} ($chosenCount)',
          HxFilter.user => hx.filterUser,
          HxFilter.system => hx.filterSystem,
          HxFilter.running => S310Strings.of(context).filterRunning,
        };
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final f in HxFilter.values)
            if (f != HxFilter.running || showRunning || selected == HxFilter.running) ...[
            Semantics(
              button: true,
              selected: f == selected,
              onTap: () => onSelect(f),
              label: label(f),
              child: ExcludeSemantics(
                child: GestureDetector(
                  key: ValueKey('hybrid-filter-${f.name}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(f),
                  child: AnimatedContainer(
                    duration: Duration(milliseconds: recipe.controlMs),
                    curve: ClampedCurve(recipe.controlCurve),
                    constraints: BoxConstraints(minHeight: 36 * s),
                    alignment: Alignment.center,
                    padding: EdgeInsets.symmetric(horizontal: 14 * s),
                    decoration: BoxDecoration(
                      color: f == selected ? AethColors.accentConnected : AethColors.sheetDescCard,
                      borderRadius: BorderRadius.circular(18 * s),
                    ),
                    child: Text(label(f),
                        style: hxText(s,
                            size: 11.5,
                            w: FontWeight.w700,
                            color: f == selected ? AethColors.onAccent : AethColors.textPrimary)),
                  ),
                ),
              ),
            ),
            SizedBox(width: 6 * s),
          ],
        ],
      ),
    );
  }
}

class _PickRow extends StatelessWidget {
  const _PickRow({
    super.key,
    required this.app,
    required this.chosen,
    required this.semantics,
    required this.onTap,
  });

  final InstalledApp app;
  final bool chosen;
  final String semantics;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final hx = HybridUxStrings.of(context);
    final recipe = MotionScope.of(context).recipe;
    final ms = Duration(milliseconds: recipe.controlMs);
    return Semantics(
      checked: chosen,
      button: true,
      onTap: onTap,
      label: semantics,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.only(bottom: 6 * s),
            child: AnimatedContainer(
              duration: ms,
              curve: ClampedCurve(recipe.controlCurve),
              padding: EdgeInsets.symmetric(horizontal: 10 * s),
              decoration: BoxDecoration(
                color: chosen ? AethColors.accentContainer : AethColors.sheetDescCard,
                borderRadius: BorderRadius.circular(14 * s),
                border: Border.all(
                  color: chosen ? AethColors.accentBorder : Colors.transparent,
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  AppIconImage(packageName: app.packageName, label: app.label, size: 32 * s),
                  SizedBox(width: 10 * s),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(app.label,
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: hxText(s, size: 13)),
                            ),
                            if (app.isCustom) ...[
                              SizedBox(width: 6 * s),
                              Container(
                                key: ValueKey('app-custom-badge-${app.packageName}'),
                                padding: EdgeInsets.symmetric(horizontal: 5 * s, vertical: 1 * s),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6 * s),
                                  border: Border.all(color: AethColors.accentBorder),
                                ),
                                child: Text(S310Strings.of(context).customBadge,
                                    style: hxText(s, size: 9, w: FontWeight.w600, color: AethColors.accentInk)),
                              ),
                            ],
                            if (app.isSystem) ...[
                              SizedBox(width: 6 * s),
                              Container(
                                padding: EdgeInsets.symmetric(horizontal: 5 * s, vertical: 1 * s),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6 * s),
                                  border: Border.all(color: AethColors.hairline),
                                ),
                                child: Text(hx.systemBadge,
                                    style: hxText(s, size: 9, w: FontWeight.w600, color: AethColors.textSecondary)),
                              ),
                            ],
                          ],
                        ),
                        Text(app.packageName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: TextDirection.ltr,
                            style: hxText(s, size: 10, w: FontWeight.w400, color: AethColors.textSecondary)),
                      ],
                    ),
                  ),
                  SizedBox(width: 8 * s),
                  AnimatedContainer(
                    duration: ms,
                    curve: ClampedCurve(recipe.controlCurve),
                    width: 24 * s,
                    height: 24 * s,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: chosen ? AethColors.accentConnected : Colors.transparent,
                      border: Border.all(
                        color: chosen ? AethColors.accentConnected : AethColors.textSecondary.withValues(alpha: 0.6),
                        width: 1.6,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: AnimatedScale(
                      duration: ms,
                      scale: chosen ? 1 : 0,
                      curve: Curves.easeOutBack,
                      child: SvgGlyph(asset: AppAssets.iconTick, size: 14 * s, color: AethColors.onAccent),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The confirm dialog of the hybrid pages (reset / discard), in the
/// settings card language.
Widget hxConfirmDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String confirm,
  required String cancel,
  bool danger = false,
}) {
  final s = hxScale(context);
  return Directionality(
    textDirection: appContentDirection(context),
    child: AlertDialog(
      backgroundColor: AethColors.cardDark,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20 * s),
        side: BorderSide(color: AethColors.hairline),
      ),
      title: Text(title, style: hxText(s, size: 15, w: FontWeight.w700)),
      content: Text(body, style: hxText(s, size: 12.5, w: FontWeight.w500, height: 1.55, color: AethColors.textSecondary)),
      actions: [
        TextButton(
          key: const ValueKey('hx-dialog-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancel, style: hxText(s, size: 13, color: AethColors.textSecondary)),
        ),
        TextButton(
          key: const ValueKey('hx-dialog-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirm,
              style: hxText(s,
                  size: 13,
                  w: FontWeight.w700,
                  color: danger ? AethColors.statusDisconnected : AethColors.accentConnected)),
        ),
      ],
    ),
  );
}
