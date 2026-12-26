package com.chakcaad.aethone.net

import android.content.Context

/**
 * Security Phase 1.1 (CRITICAL #2) — the kill-switch setting resolution, as
 * pure logic.
 *
 * ONE source of truth on Android: the native [ProtectionStore]. The Flutter
 * UI reads the resolved value from it at startup (`protectionConfig`) and
 * writes changes through it; the VpnService reads it directly, so an
 * Always-on start after boot / an upgrade / a dead UI isolate enforces the
 * same value the UI shows.
 *
 * Phase 1 defect (confirmed): Dart defaulted the kill switch to ON
 * (ConnectionStore.killSwitch = true, the UI showed «ON») while native
 * returned OFF when nothing was stored, and the only sync was an
 * unawaited call from the settings restore — an Always-on start before the
 * UI's first run (fresh install, upgrade from a pre-Phase-1 build, reboot
 * after the native store was wiped) enforced OFF while the UI said ON.
 *
 * Resolution order (first match wins):
 *  1. a valid native value (Boolean)                     -> STORED
 *  2. the Flutter preference (legacy SharedPreferences   -> MIGRATED
 *     file "FlutterSharedPreferences", key
 *     "flutter.aethone.settings.killSwitch") — an existing user's choice
 *     from before the native store existed; it is copied into the native
 *     store so the two never diverge again
 *  3. [DEFAULT] (ON)                                      -> DEFAULT
 *     — the value the UI has always shown for an unset preference.
 *  A native value of the wrong type (corrupt / partial write) is ignored
 *  and resolution continues (CORRUPT is reported); a corrupt Flutter value
 *  is ignored the same way. Defaults NEVER overwrite a stored choice.
 */
object KillSwitchResolver {
    /** The explicit default: ON (fail-closed; matches the UI's default). */
    const val DEFAULT = true

    enum class Source(val wire: String) {
        STORED("stored"), MIGRATED("migrated"), DEFAULT("default"),
        DEFAULT_AFTER_CORRUPT("default-after-corrupt"),
    }

    data class Resolved(val value: Boolean, val source: Source, val corruptNative: Boolean)

    /** [native] / [flutter] are the raw stored objects (null = absent). */
    fun resolve(native: Any?, flutter: Any?): Resolved {
        val corrupt = native != null && native !is Boolean
        if (native is Boolean) return Resolved(native, Source.STORED, false)
        if (flutter is Boolean) return Resolved(flutter, Source.MIGRATED, corrupt)
        val corruptAny = corrupt || (flutter != null)
        return Resolved(DEFAULT, if (corruptAny) Source.DEFAULT_AFTER_CORRUPT else Source.DEFAULT, corrupt)
    }
}

/**
 * Security Phase 1 / 1.1 — the protection settings, stored natively so the
 * VpnService can honour them even when no Flutter engine is attached (an
 * Always-on start after boot, a notification action, a dead UI isolate).
 * See [KillSwitchResolver] for the kill switch's default / migration.
 */
object ProtectionStore {
    private const val PREFS = "aethone_protection"
    private const val KEY_KILL_SWITCH = "killSwitch"
    private const val KEY_SYSTEM_EXCLUSIONS = "systemExclusions"

    /** The Flutter legacy SharedPreferences file and the UI's key. */
    internal const val FLUTTER_PREFS = "FlutterSharedPreferences"
    internal const val FLUTTER_KILL_SWITCH = "flutter.aethone.settings.killSwitch"

    fun killSwitch(context: Context): Boolean = resolveKillSwitch(context).value

    /** Resolves (and, when migrated / defaulted, persists) the kill switch. */
    @Synchronized
    fun resolveKillSwitch(context: Context): KillSwitchResolver.Resolved {
        val p = prefs(context)
        val native = runCatching { p.all[KEY_KILL_SWITCH] }.getOrNull()
        val flutter = if (native is Boolean) null else runCatching {
            context.applicationContext
                .getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE).all[FLUTTER_KILL_SWITCH]
        }.getOrNull()
        val r = KillSwitchResolver.resolve(native, flutter)
        if (r.source != KillSwitchResolver.Source.STORED) {
            // Persist the resolved value (commit: an Always-on start may be
            // the only thing running; the next process must see the same).
            runCatching { p.edit().putBoolean(KEY_KILL_SWITCH, r.value).commit() }
        }
        return r
    }

    fun systemExclusions(context: Context): String =
        SystemExclusions.normalize(
            runCatching { prefs(context).getString(KEY_SYSTEM_EXCLUSIONS, null) }.getOrNull(),
        )

    /** Writes synchronously (commit) — the caller reads the result back
     *  as the authoritative value. Returns false if the write failed. */
    @Synchronized
    fun save(context: Context, killSwitch: Boolean?, systemExclusions: String?): Boolean {
        val e = prefs(context).edit()
        if (killSwitch != null) e.putBoolean(KEY_KILL_SWITCH, killSwitch)
        if (systemExclusions != null) {
            e.putString(KEY_SYSTEM_EXCLUSIONS, SystemExclusions.normalize(systemExclusions))
        }
        return runCatching { e.commit() }.getOrDefault(false)
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
