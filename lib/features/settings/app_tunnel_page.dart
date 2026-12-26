/// «برنامه‌های تونل» — the per-app tunneling page (Android, tunnel mode).
///
/// 2026-12-21 (owner): moved off the routing page into its own page,
/// opened from the routing page's SECOND row, and reworked in the hybrid
/// routing pages' language: the three modes as cards with a one-line
/// meaning each, then (Allow / Disallow) a search, All / Chosen / User /
/// System filters, chosen apps first and a «clear all». Every tap writes
/// the store at once (the section's standing behaviour — no Save step).
///
/// The rows live in a bounded, lazily built list so a phone with hundreds
/// of apps only decodes the icons on screen (round 25, item 9).
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../connection/app_catalog.dart';
import '../../connection/app_tunnel.dart';
import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/hybrid_ux_strings.dart';
import '../../l10n/s310_strings.dart';
import 'add_app_button.dart';
import 'app_icon_image.dart';
import 'hybrid_app_picker_page.dart' show HxFilter;
import 'hybrid_route_widgets.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

/// The mode's own words (title + one line), shared by the page and the
/// routing page's row.
String appTunnelModeName(AppStrings s, AppTunnelMode m) => switch (m) {
  AppTunnelMode.all => s.tunnelAppsModeAll,
  AppTunnelMode.allow => s.tunnelAppsModeAllow,
  AppTunnelMode.disallow => s.tunnelAppsModeDisallow,
};

String _modeDesc(AppStrings s, AppTunnelMode m) => switch (m) {
  AppTunnelMode.all => s.tunnelAppsModeAllDesc,
  AppTunnelMode.allow => s.tunnelAppsModeAllowDesc,
  AppTunnelMode.disallow => s.tunnelAppsModeDisallowDesc,
};

String _modeIcon(AppTunnelMode m) => switch (m) {
  AppTunnelMode.all => AppAssets.iconWebsite,
  AppTunnelMode.allow => AppAssets.iconTickCircle,
  AppTunnelMode.disallow => AppAssets.iconCloseCircle,
};

class AppTunnelPage extends StatelessWidget {
  const AppTunnelPage({super.key, required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = hxScale(context);
    return SubPageFrame(
      store: store,
      title: strings.tunnelApps,
      icon: AppAssets.iconCategory,
      // Windows parity: on Windows apps are matched by their executable and
      // the choice applies to the TUN and the System Proxy front alike.
      subtitle: Platform.isWindows
          ? strings.tunnelAppsDescWindows
          : strings.tunnelAppsDesc,
      children: () => [
        SubSectionCard(
          child: Directionality(
            textDirection: appContentDirection(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final m in AppTunnelMode.values) ...[
                  if (m != AppTunnelMode.all) SizedBox(height: 8 * s),
                  _ModeCard(
                    mode: m,
                    selected: store.appTunnelMode == m,
                    onTap: () => store.setAppTunnelMode(m),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (store.appTunnelMode != AppTunnelMode.all) ...[
          SizedBox(height: 14 * s),
          SubSectionCard(child: AppTunnelPicker(store: store)),
        ],
        SizedBox(height: 16 * s),
        SettingInfoText(strings.appliesNextConnect),
      ],
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final AppTunnelMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final strings = AppStrings.of(context);
    final recipe = MotionScope.of(context).recipe;
    final ms = Duration(milliseconds: recipe.controlMs);
    final title = appTunnelModeName(strings, mode);
    return Semantics(
      button: true,
      selected: selected,
      onTap: onTap,
      label: '$title, ${_modeDesc(strings, mode)}',
      child: ExcludeSemantics(
        child: GestureDetector(
          key: ValueKey('tunnel-mode-${mode.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: AnimatedContainer(
            duration: ms,
            curve: ClampedCurve(recipe.controlCurve),
            constraints: BoxConstraints(minHeight: 60 * s),
            padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 10 * s),
            decoration: BoxDecoration(
              color: selected
                  ? AethColors.accentContainer
                  : AethColors.sheetDescCard,
              borderRadius: BorderRadius.circular(14 * s),
              border: Border.all(
                color: selected ? AethColors.accentBorder : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 36 * s,
                  height: 36 * s,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AethColors.cardIconBg,
                    borderRadius: BorderRadius.circular(11 * s),
                  ),
                  child: SvgGlyph(
                    asset: _modeIcon(mode),
                    size: 18 * s,
                    color: selected
                        ? AethColors.accentConnected
                        : AethColors.textSecondary,
                  ),
                ),
                SizedBox(width: 12 * s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: hxText(s, size: 13.5, w: FontWeight.w700),
                      ),
                      SizedBox(height: 2 * s),
                      Text(
                        _modeDesc(strings, mode),
                        style: hxText(
                          s,
                          size: 11,
                          w: FontWeight.w500,
                          height: 1.4,
                          color: AethColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: 8 * s),
                AnimatedContainer(
                  duration: ms,
                  width: 22 * s,
                  height: 22 * s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      width: 1.6,
                      color: selected
                          ? AethColors.accentConnected
                          : AethColors.textSecondary.withValues(alpha: 0.5),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: AnimatedScale(
                    duration: ms,
                    scale: selected ? 1 : 0,
                    child: Container(
                      width: 11 * s,
                      height: 11 * s,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AethColors.accentConnected,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The app list of the Allow / Disallow modes: search, filters, chosen
/// first (a stable order taken when the list loads — rows never jump under
/// the finger), a count and «clear all».
class AppTunnelPicker extends StatefulWidget {
  const AppTunnelPicker({super.key, required this.store});

  final ConnectionStore store;

  @override
  State<AppTunnelPicker> createState() => _AppTunnelPickerState();
}

class _AppTunnelPickerState extends State<AppTunnelPicker> {
  List<InstalledApp>? _apps;
  bool _failed = false;
  String _query = '';
  HxFilter _filter = HxFilter.all;
  late Set<String> _chosenAtOpen = {...widget.store.appTunnelApps};
  final _search = TextEditingController();

  static const double _rowH = 62;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final apps = await AppCatalog.instance.apps();
      if (mounted) {
        setState(() {
          _apps = apps;
          _chosenAtOpen = {...widget.store.appTunnelApps};
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// S3.10 (item 6) — a program added through «Add app…»: listed and
  /// chosen at once.
  void _added(InstalledApp app) {
    widget.store.toggleAppTunnelApp(app.packageName, selected: true);
    setState(() {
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

  /// Chosen-at-load first, otherwise the catalog's own order (stable: a
  /// row never jumps under the finger while toggling).
  List<InstalledApp> _visible(Set<String> picked) {
    final q = _query.trim().toLowerCase();
    final all = _apps ?? const <InstalledApp>[];
    final list = <InstalledApp>[];
    for (final first in const [true, false]) {
      for (final a in all) {
        if (_chosenAtOpen.contains(a.packageName) != first) continue;
        if (q.isNotEmpty &&
            !a.label.toLowerCase().contains(q) &&
            !a.packageName.toLowerCase().contains(q)) {
          continue;
        }
        final keep = switch (_filter) {
          HxFilter.all => true,
          HxFilter.chosen => picked.contains(a.packageName),
          HxFilter.user => !a.isSystem,
          HxFilter.system => a.isSystem,
          HxFilter.running => a.isRunning,
        };
        if (keep) list.add(a);
      }
    }
    return list;
  }

  void _clearAll() {
    for (final p in [...widget.store.appTunnelApps]) {
      widget.store.toggleAppTunnelApp(p, selected: false);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final hx = HybridUxStrings.of(context);
    final s = hxScale(context);
    final apps = _apps;
    final picked = widget.store.appTunnelApps;
    final shown = _visible(picked);
    final screenH = MediaQuery.sizeOf(context).height;
    final listH = (screenH * 0.55).clamp(_rowH * 3 * s, _rowH * 10 * s);
    return Directionality(
      textDirection: appContentDirection(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('tunnel-app-search'),
            controller: _search,
            onChanged: (v) => setState(() => _query = v),
            style: hxText(s, size: 13, w: FontWeight.w500),
            decoration: InputDecoration(
              isDense: true,
              hintText: strings.hybridSearchApps,
              hintStyle: hxText(
                s,
                size: 12.5,
                w: FontWeight.w400,
                color: AethColors.textSecondary,
              ),
              prefixIcon: Padding(
                padding: EdgeInsetsDirectional.only(start: 12 * s, end: 8 * s),
                child: SvgGlyph(
                  asset: AppAssets.iconSearch,
                  size: 18 * s,
                  color: AethColors.textSecondary,
                ),
              ),
              prefixIconConstraints: BoxConstraints(minWidth: 38 * s),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      key: const ValueKey('tunnel-app-search-clear'),
                      tooltip: hx.clear,
                      onPressed: () => setState(() {
                        _search.clear();
                        _query = '';
                      }),
                      icon: SvgGlyph(
                        asset: AppAssets.iconCloseCircle,
                        size: 18 * s,
                        color: AethColors.textSecondary,
                      ),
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
          _Filters(
            selected: _filter,
            chosenCount: picked.length,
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
          Row(
            children: [
              Expanded(
                child: Text(
                  picked.isEmpty
                      ? strings.tunnelAppsChooseHint
                      : strings.tunnelAppsSelected.replaceAll(
                          '{n}',
                          '${picked.length}',
                        ),
                  key: const ValueKey('tunnel-app-count'),
                  style: hxText(
                    s,
                    size: 12,
                    color: picked.isEmpty
                        ? AethColors.textSecondary
                        : AethColors.accentInk,
                  ),
                ),
              ),
              if (picked.isNotEmpty)
                TextButton(
                  key: const ValueKey('tunnel-app-clear-all'),
                  style: TextButton.styleFrom(
                    minimumSize: Size(44 * s, 36 * s),
                  ),
                  onPressed: _clearAll,
                  child: Text(
                    hx.clearAll,
                    style: hxText(s, size: 12, color: AethColors.textSecondary),
                  ),
                ),
            ],
          ),
          SizedBox(height: 6 * s),
          if (apps == null)
            SettingInfoText(
              _failed
                  ? strings.tunnelAppsLoadFailed
                  : strings.tunnelAppsLoading,
            )
          else if (apps.isEmpty)
            SettingInfoText(strings.tunnelAppsLoadFailed)
          else if (shown.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 18 * s),
              child: Text(
                strings.tunnelAppsNoMatch,
                textAlign: TextAlign.center,
                style: hxText(
                  s,
                  size: 12,
                  w: FontWeight.w500,
                  color: AethColors.textSecondary,
                ),
              ),
            )
          else
            SizedBox(
              height: shown.length * _rowH * s < listH
                  ? shown.length * _rowH * s
                  : listH,
              child: ListView.builder(
                key: const ValueKey('tunnel-app-list'),
                padding: EdgeInsets.zero,
                itemExtent: _rowH * s,
                itemCount: shown.length,
                itemBuilder: (context, i) {
                  final app = shown[i];
                  final on = picked.contains(app.packageName);
                  return _AppRow(
                    key: ValueKey('tunnel-app-${app.packageName}'),
                    app: app,
                    selected: on,
                    systemBadge: hx.systemBadge,
                    onToggle: () {
                      HapticFeedback.selectionClick();
                      widget.store.toggleAppTunnelApp(
                        app.packageName,
                        selected: !on,
                      );
                      setState(() {});
                    },
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.selected,
    required this.chosenCount,
    required this.onSelect,
    this.showRunning = false,
  });

  final bool showRunning;
  final HxFilter selected;
  final int chosenCount;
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
                  key: ValueKey('tunnel-filter-${f.name}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(f),
                  child: AnimatedContainer(
                    duration: Duration(milliseconds: recipe.controlMs),
                    curve: ClampedCurve(recipe.controlCurve),
                    constraints: BoxConstraints(minHeight: 36 * s),
                    alignment: Alignment.center,
                    padding: EdgeInsets.symmetric(horizontal: 14 * s),
                    decoration: BoxDecoration(
                      color: f == selected
                          ? AethColors.accentConnected
                          : AethColors.sheetDescCard,
                      borderRadius: BorderRadius.circular(18 * s),
                    ),
                    child: Text(
                      label(f),
                      style: hxText(
                        s,
                        size: 11.5,
                        w: FontWeight.w700,
                        color: f == selected
                            ? AethColors.onAccent
                            : AethColors.textPrimary,
                      ),
                    ),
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

class _AppRow extends StatelessWidget {
  const _AppRow({
    super.key,
    required this.app,
    required this.selected,
    required this.systemBadge,
    required this.onToggle,
  });

  final InstalledApp app;
  final bool selected;
  final String systemBadge;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final recipe = MotionScope.of(context).recipe;
    final ms = Duration(milliseconds: recipe.controlMs);
    return Semantics(
      button: true,
      checked: selected,
      onTap: onToggle,
      label: app.label,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          child: Padding(
            padding: EdgeInsets.only(bottom: 6 * s),
            child: AnimatedContainer(
              duration: ms,
              curve: ClampedCurve(recipe.controlCurve),
              padding: EdgeInsets.symmetric(horizontal: 10 * s),
              decoration: BoxDecoration(
                color: selected
                    ? AethColors.accentContainer
                    : AethColors.sheetDescCard,
                borderRadius: BorderRadius.circular(14 * s),
                border: Border.all(
                  color: selected
                      ? AethColors.accentBorder
                      : Colors.transparent,
                ),
              ),
              child: Row(
                children: [
                  AppIconImage(
                    packageName: app.packageName,
                    label: app.label,
                    size: 34 * s,
                  ),
                  SizedBox(width: 10 * s),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                app.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: hxText(
                                  s,
                                  size: 13,
                                  w: selected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                            if (app.isSystem) ...[
                              SizedBox(width: 6 * s),
                              Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 5 * s,
                                  vertical: 1 * s,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6 * s),
                                  border: Border.all(
                                    color: AethColors.hairline,
                                  ),
                                ),
                                child: Text(
                                  systemBadge,
                                  style: hxText(
                                    s,
                                    size: 9,
                                    w: FontWeight.w600,
                                    color: AethColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        Text(
                          app.packageName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: hxText(
                            s,
                            size: 10,
                            w: FontWeight.w400,
                            color: AethColors.textSecondary,
                          ),
                        ),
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
                      color: selected
                          ? AethColors.accentConnected
                          : Colors.transparent,
                      border: Border.all(
                        width: 1.6,
                        color: selected
                            ? AethColors.accentConnected
                            : AethColors.textSecondary.withValues(alpha: 0.6),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: AnimatedScale(
                      duration: ms,
                      scale: selected ? 1 : 0,
                      curve: Curves.easeOutBack,
                      child: SvgGlyph(
                        asset: AppAssets.iconTick,
                        size: 14 * s,
                        color: AethColors.onAccent,
                      ),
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

/// The routing page's row for this page (its SECOND row): the mode, the
/// chosen apps' icons and the count, in the hybrid profile tile's shape.
class AppTunnelRow extends StatelessWidget {
  const AppTunnelRow({super.key, required this.store, required this.onTap});

  final ConnectionStore store;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final strings = AppStrings.of(context);
    final rtl = appContentDirection(context) == TextDirection.rtl;
    final mode = store.appTunnelMode;
    final picked = store.appTunnelApps.toList()..sort();
    final summary = mode == AppTunnelMode.all
        ? appTunnelModeName(strings, mode)
        : '${appTunnelModeName(strings, mode)} · '
              '${strings.tunnelAppsSelected.replaceAll('{n}', '${picked.length}')}';
    return Semantics(
      button: true,
      onTap: onTap,
      label: '${strings.tunnelApps}, $summary',
      child: ExcludeSemantics(
        child: GestureDetector(
          key: const ValueKey('nav-tunnel-apps'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Directionality(
            textDirection: appContentDirection(context),
            child: Container(
              constraints: BoxConstraints(minHeight: 64 * s),
              padding: EdgeInsets.symmetric(vertical: 8 * s),
              child: Row(
                children: [
                  Container(
                    width: 40 * s,
                    height: 40 * s,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AethColors.cardIconBg,
                      borderRadius: BorderRadius.circular(12 * s),
                      border: mode == AppTunnelMode.all
                          ? null
                          : Border.all(
                              color: AethColors.accentConnected,
                              width: 1.4,
                            ),
                    ),
                    child: SvgGlyph(
                      asset: AppAssets.iconCategory,
                      size: 20 * s,
                      color: AethColors.textPrimary,
                    ),
                  ),
                  SizedBox(width: 12 * s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.tunnelApps,
                          style: hxText(s, size: 13.5, w: FontWeight.w700),
                        ),
                        SizedBox(height: 4 * s),
                        Row(
                          children: [
                            if (mode != AppTunnelMode.all &&
                                picked.isNotEmpty) ...[
                              _IconStack(packages: picked),
                              SizedBox(width: 6 * s),
                            ],
                            Expanded(
                              child: Text(
                                summary,
                                key: const ValueKey('tunnel-apps-summary'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: hxText(
                                  s,
                                  size: 11,
                                  w: FontWeight.w500,
                                  color: mode == AppTunnelMode.all
                                      ? AethColors.textSecondary
                                      : AethColors.accentInk,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: 8 * s),
                  SvgGlyph(
                    asset: rtl ? AppAssets.iconLeft2 : AppAssets.iconRight2,
                    size: 16 * s,
                    color: AethColors.textSecondary,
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

class _IconStack extends StatelessWidget {
  const _IconStack({required this.packages});

  final List<String> packages;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final shown = packages.take(4).toList();
    final more = packages.length - shown.length;
    final d = 18 * s;
    final step = d * 0.66;
    final width = d + step * (shown.length - 1) + (more > 0 ? step : 0);
    return SizedBox(
      width: width,
      height: d,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            PositionedDirectional(
              start: step * i,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: AethColors.cardDark, width: 1.5),
                ),
                child: ClipOval(
                  child: AppIconImage(
                    packageName: shown[i],
                    label: shown[i],
                    size: d - 3,
                  ),
                ),
              ),
            ),
          if (more > 0)
            PositionedDirectional(
              start: step * shown.length,
              child: Container(
                width: d,
                height: d,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AethColors.accentContainer,
                  border: Border.all(color: AethColors.cardDark, width: 1.5),
                ),
                child: Text(
                  '+$more',
                  style: hxText(
                    s,
                    size: 8,
                    w: FontWeight.w800,
                    color: AethColors.accentInk,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
