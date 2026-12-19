package com.chakcaad.aethone.fox

/// P1.5 helpers shared by [FoxCoreClient] diagnostics (pure JVM, unit-tested).
object FoxExitReason {
    /// ApplicationExitInfo.REASON_* values (API 30+) → names, so a device log
    /// says "SIGNALED" / "LOW_MEMORY" / "OTHER" instead of a bare number.
    fun name(reason: Int): String = when (reason) {
        0 -> "UNKNOWN"; 1 -> "EXIT_SELF"; 2 -> "SIGNALED"; 3 -> "LOW_MEMORY"; 4 -> "CRASH"
        5 -> "CRASH_NATIVE"; 6 -> "ANR"; 7 -> "INITIALIZATION_FAILURE"; 8 -> "PERMISSION_CHANGE"
        9 -> "EXCESSIVE_RESOURCE_USAGE"; 10 -> "USER_REQUESTED"; 11 -> "USER_STOPPED"
        12 -> "DEPENDENCY_DIED"; 13 -> "OTHER"; 14 -> "FREEZER"; 15 -> "PACKAGE_STATE_CHANGE"
        16 -> "PACKAGE_UPDATED"
        else -> "REASON_$reason"
    }

    /// The service answered "a different core is already mapped in this
    /// process" (FoxCoreService.load → E_RESTART_REQUIRED).
    fun needsRestart(error: String?): Boolean = error?.startsWith(FoxFailurePolicy.E_RESTART) == true
}
