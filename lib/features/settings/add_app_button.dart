/// S3.10 (item 6) — «Add app…»: a program the scan does not list (a
/// portable app, an unusual install) is picked from disk with the system
/// «Open» dialog, remembered by [AppCatalog] and offered in every app
/// picker (routing, per-app tunnel, data limits). Windows only; elsewhere
/// the button is not built.
library;

import 'package:flutter/material.dart';

import '../../connection/app_catalog.dart';
import '../../connection/app_tunnel.dart';
import '../../core/app_message.dart';
import '../../core/design_tokens.dart';
import '../../l10n/s310_strings.dart';
import 'hybrid_route_widgets.dart';

class AddAppButton extends StatelessWidget {
  const AddAppButton({super.key, required this.onAdded, this.catalog});

  /// The program that was added (already persisted).
  final ValueChanged<InstalledApp> onAdded;

  /// Defaults to [AppCatalog.instance].
  final AppCatalog? catalog;

  Future<void> _pick(BuildContext context) async {
    final t = S310Strings.of(context);
    final app = await (catalog ?? AppCatalog.instance).pickAndAdd();
    if (app == null || !context.mounted) return;
    onAdded(app);
    AppMessage.show(context, t.addedApp(app.label), tone: AppMessageTone.success);
  }

  @override
  Widget build(BuildContext context) {
    if (!AppCatalog.canPickExecutable) return const SizedBox.shrink();
    final t = S310Strings.of(context);
    final s = hxScale(context);
    return Tooltip(
      message: t.addAppHint,
      child: Semantics(
        button: true,
        label: t.addApp,
        hint: t.addAppHint,
        child: ExcludeSemantics(
          child: OutlinedButton.icon(
            key: const ValueKey('add-app-button'),
            onPressed: () => _pick(context),
            style: OutlinedButton.styleFrom(
              minimumSize: Size(44 * s, 40 * s),
              padding: EdgeInsets.symmetric(horizontal: 14 * s),
              foregroundColor: AethColors.accentInk,
              side: BorderSide(color: AethColors.accentBorder),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12 * s)),
            ),
            icon: Icon(Icons.add_rounded, size: 18 * s),
            label: Text(t.addApp, style: hxText(s, size: 12.5, w: FontWeight.w700, color: AethColors.accentInk)),
          ),
        ),
      ),
    );
  }
}
