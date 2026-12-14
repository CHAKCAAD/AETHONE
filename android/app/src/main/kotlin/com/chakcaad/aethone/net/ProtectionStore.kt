package com.chakcaad.aethone.net

import android.content.Context

/**
 * Security Phase 1 — the two protection settings, stored natively so the
 * VpnService can honour them even when no Flutter engine is attached (an
 * Always-on start after boot, a notification action, a dead UI isolate).
 * Dart writes them through `setProtectionConfig`; both default OFF (no
 * behaviour change until the user opts in).
 */
object ProtectionStore {
    private const val PREFS = "aethone_protection"
    private const val KEY_KILL_SWITCH = "killSwitch"
    private const val KEY_SYSTEM_EXCLUSIONS = "systemExclusions"

    fun killSwitch(context: Context): Boolean =
        prefs(context).getBoolean(KEY_KILL_SWITCH, false)

    fun systemExclusions(context: Context): String =
        SystemExclusions.normalize(prefs(context).getString(KEY_SYSTEM_EXCLUSIONS, null))

    fun save(context: Context, killSwitch: Boolean?, systemExclusions: String?) {
        val e = prefs(context).edit()
        if (killSwitch != null) e.putBoolean(KEY_KILL_SWITCH, killSwitch)
        if (systemExclusions != null) {
            e.putString(KEY_SYSTEM_EXCLUSIONS, SystemExclusions.normalize(systemExclusions))
        }
        e.apply()
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
