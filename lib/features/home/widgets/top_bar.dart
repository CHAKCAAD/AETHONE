/// Home top bar: settings icon tile (START side — visual right in RTL), the
/// AETHONE wordmark centered with the real brand mark (آیکون اپ/2.svg)
/// BEHIND it, theme-toggle tile (END side — visual left in RTL).
///
/// v4.11 (owner defect reports #7 + #14):
///   * #7 — both top icons sit on the owner Figma «Rectangle 9» tile:
///     50×50, #0F1510, radius 16, shadow 0 4 4 rgba(0,0,0,0.25).
///   * #14 — the mark behind the wordmark is the REAL 2.svg artwork rendered
///     with its own gradients (the previous flat bright-green painter is
///     gone; the owner rejected the flat green color).
///
/// v4.34 — the info tile is now the NIGHT ⇄ LIGHT switch (owner round 10:
/// «آیکون علامت تعجب بالای همه صفحه هارو … تغیر حالت بین دارک مود و لایت
/// مود رو به این بخش میدیم»); the Telegram channel link lives on in the
/// settings pages' rows.
library;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../connection/connection_store.dart';
import '../../../core/app_assets.dart';
import '../../../core/design_tokens.dart';
import '../../shared/brand_lockup.dart';
import '../../shared/theme_toggle_tile.dart';

class HomeTopBar extends StatelessWidget {
  const HomeTopBar({super.key, required this.onSettings, required this.store});

  final VoidCallback onSettings;

  /// v4.34 — the theme toggle reads/writes the store's [ConnectionStore.
  /// themeMode].
  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final tile = AethGeometry.topTileSize * s;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: AethGeometry.pageHPadding * s),
      child: SizedBox(
        height: tile,
        child: Row(
          children: [
            _IconTile(
              asset: AppAssets.iconSetting,
              size: tile,
              iconSize: AethGeometry.topTileIcon * s,
              semanticLabel: 'Settings',
              onTap: onSettings,
            ),
            const Spacer(),
            // v5.3 — NOT const (deliberate): a canonicalized const child is
            // skipped by updateChild on every rebuild, so its build ran
            // exactly ONCE and the theme ink never re-read — the owner's
            // wordmark report («در هردوحالت رنگ سفید داره»). The palette
            // tick must be able to rebuild this subtree.
            // Round 27 (item 8) — the Speed Test page's exact lockup
            // (brand mark + wordmark) replaces the bare text.
            // ignore: prefer_const_constructors
            AethBrandLockup(),
            const Spacer(),
            ThemeToggleTile(
              store: store,
              size: tile,
              iconSize: AethGeometry.topTileIcon * s,
              tileKey: const ValueKey('home-theme-toggle'),
              homeShape: true,
            ),
          ],
        ),
      ),
    );
  }
}

/// The owner «Rectangle 9» tile: rounded square (no shadow, light or night) +
/// the white linear icon centered.
class _IconTile extends StatelessWidget {
  const _IconTile({
    required this.asset,
    required this.size,
    required this.iconSize,
    required this.semanticLabel,
    this.onTap,
  });

  final String asset;
  final double size;
  final double iconSize;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Semantics(
      label: semanticLabel,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: AethColors.topTile,
            borderRadius: BorderRadius.circular(
              AethShape.tile(size, AethGeometry.topTileRadius * s),
            ),
            // Owner: the round top buttons carry NO shadow, light or night.
          ),
          child: Center(
            child: SvgPicture.asset(
              asset,
              width: iconSize,
              height: iconSize,
              colorFilter: ColorFilter.mode(
                AethColors.textPrimary,
                BlendMode.srcIn,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
