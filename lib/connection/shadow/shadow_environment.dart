/// Shadow Mode — the app's environment reader: the SAME network sensor and
/// power read IAPE/AHRE already use (no second monitor is created), plus
/// the app's visibility.
library;

import '../../core/app_activity.dart';
import '../iape/iape_hub.dart';
import 'shadow_policy.dart';

Future<ShadowEnvironment> readShadowEnvironment([IapeHub? hub]) async {
  final h = hub ?? IapeHub.instance;
  final ctx = await h.readContext();
  final power = await h.readPower();
  final foreground = AppActivity.isDesktop
      ? AppActivity.foreground.value
      : AppActivity.mobileVisible.value;
  return ShadowEnvironment(
    networkKey: ctx.key,
    metered: ctx.metered,
    batterySaver: power?.saver ?? false,
    powerKnown: power != null,
    foreground: foreground,
    identityEpoch: ctx.epoch,
  );
}
