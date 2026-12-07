/// Owner round 25 (item 9) — an installed app's real launcher icon (from
/// Android's PackageManager through [AppCatalog]), with a lettered
/// placeholder while it loads or when the app has none.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../connection/app_catalog.dart';
import '../../core/design_tokens.dart';

class AppIconImage extends StatefulWidget {
  const AppIconImage({
    super.key,
    required this.packageName,
    required this.label,
    required this.size,
    this.catalog,
  });

  final String packageName;
  final String label;
  final double size;

  /// Defaults to [AppCatalog.instance] (tests inject a fake-backed one).
  final AppCatalog? catalog;

  @override
  State<AppIconImage> createState() => _AppIconImageState();
}

class _AppIconImageState extends State<AppIconImage> {
  Uint8List? _bytes;
  bool _resolved = false;

  AppCatalog get _catalog => widget.catalog ?? AppCatalog.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AppIconImage old) {
    super.didUpdateWidget(old);
    if (old.packageName != widget.packageName || old.catalog != widget.catalog) {
      _bytes = null;
      _resolved = false;
      _load();
    }
  }

  void _load() {
    final pkg = widget.packageName;
    if (_catalog.hasResolved(pkg)) {
      _bytes = _catalog.cachedIcon(pkg);
      _resolved = true;
      return;
    }
    _catalog.icon(pkg).then((b) {
      if (!mounted || widget.packageName != pkg) return;
      setState(() {
        _bytes = b;
        _resolved = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final bytes = _bytes;
    final radius = BorderRadius.circular(size * 0.26);
    if (bytes != null) {
      return ClipRRect(
        key: ValueKey('app-icon-${widget.packageName}'),
        borderRadius: radius,
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => _placeholder(radius),
        ),
      );
    }
    return _placeholder(radius);
  }

  Widget _placeholder(BorderRadius radius) {
    final size = widget.size;
    final letter = widget.label.trim().isEmpty
        ? '?'
        : String.fromCharCode(widget.label.trim().runes.first).toUpperCase();
    return Container(
      key: ValueKey(
        _resolved
            ? 'app-icon-fallback-${widget.packageName}'
            : 'app-icon-loading-${widget.packageName}',
      ),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AethColors.accentContainer,
        borderRadius: radius,
        border: Border.all(color: AethColors.accentBorder.withValues(alpha: 0.5)),
      ),
      child: Text(
        letter,
        style: TextStyle(
          fontFamily: 'IRANYekanX',
          fontWeight: FontWeight.w700,
          fontSize: size * 0.42,
          height: 1,
          color: AethColors.accentInk,
        ),
      ),
    );
  }
}
