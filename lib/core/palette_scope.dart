/// Owner round 25 (item 8) — keeps EVERY mounted route in step with the
/// process-wide palette.
///
/// Root cause of «toggling dark/light on a settings page doesn't switch
/// correctly»: `AethColors` getters read the static
/// [AethThemeSync.palette]; the shell lerps that slot on its own clock and
/// rebuilds `MaterialApp`, but a route the Navigator already built keeps
/// its cached page subtree. The settings pages rebuilt only on the store's
/// notify, which fires when the mode flips — before the first lerp frame —
/// so they froze on the OLD palette (and `const` rows below them never
/// rebuilt at all). With motion off the jump happened to land first,
/// which is why only the animated switch and AUTO misbehaved.
///
/// This scope sits above the Navigator (MaterialApp.builder) and, on every
/// [AethThemeSync.changes] tick, marks its whole subtree for rebuild —
/// the same full-tree refresh the shell already intends per cross-fade
/// frame, now reaching pushed routes and const widgets too. It costs
/// nothing at rest (no tick ⇒ no work).
library;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'app_theme.dart';

class AethPaletteRebuildScope extends StatefulWidget {
  const AethPaletteRebuildScope({super.key, required this.child});

  final Widget child;

  @override
  State<AethPaletteRebuildScope> createState() =>
      _AethPaletteRebuildScopeState();
}

class _AethPaletteRebuildScopeState extends State<AethPaletteRebuildScope> {
  bool _queued = false;

  @override
  void initState() {
    super.initState();
    AethThemeSync.changes.addListener(_onPalette);
  }

  @override
  void dispose() {
    AethThemeSync.changes.removeListener(_onPalette);
    super.dispose();
  }

  void _onPalette() {
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    // Never dirty elements mid-build/layout: defer to the next frame.
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.postFrameCallbacks) {
      if (_queued) return;
      _queued = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _queued = false;
        if (mounted) _rebuildAll();
      });
      SchedulerBinding.instance.ensureVisualUpdate();
      return;
    }
    _rebuildAll();
  }

  void _rebuildAll() {
    void visit(Element e) {
      e.markNeedsBuild();
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
