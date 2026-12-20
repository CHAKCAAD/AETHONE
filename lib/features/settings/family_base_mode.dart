/// AHRE — the combined-mode BASE selector shared by the Tor, Psiphon and
/// Lantern settings pages: Auto (AHRE picks the WARP leg per network) or
/// Manual (the family's own leg pick, exactly as before).
///
/// Shown only where Auto has a real backend: the AHRE orchestrator is a
/// compile-time flag (AhreFlags.orchestrator — test builds only, always
/// off in release). Without it the section renders nothing and the page is
/// byte-for-byte the manual picker it always was.
library;

import 'package:flutter/material.dart';

import '../../connection/ahre/ahre_coordinator.dart';
import '../../connection/core_settings.dart';
import '../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

/// The rows that go ABOVE the manual leg pills. [showManualPicker] tells the
/// page whether its leg pills are live (Manual) — in Auto they are hidden
/// (the stored manual leg is kept for switching back).
class FamilyBaseMode {
  const FamilyBaseMode._();

  static bool get available => AhreFlags.orchestrator;

  static bool showManualPicker(LegMode mode) =>
      !available || mode == LegMode.manual;

  static List<Widget> rows({
    required AppStrings strings,
    required String keyId,
    required LegMode mode,
    required ValueChanged<LegMode> onSelect,
  }) {
    if (!available) return const [];
    return [
      SettingLabel(strings.ahreBaseMode),
      const SizedBox(height: 10),
      SettingPills<LegMode>(
        keyId: '$keyId-mode',
        options: [
          (LegMode.auto, strings.ahreBaseAuto),
          (LegMode.manual, strings.ahreBaseManual),
        ],
        selected: mode,
        onSelect: onSelect,
      ),
      if (mode == LegMode.auto) ...[
        const SubSectionDivider(),
        SettingInfoText(strings.ahreBaseAutoDesc),
      ] else
        const SubSectionDivider(),
    ];
  }
}
