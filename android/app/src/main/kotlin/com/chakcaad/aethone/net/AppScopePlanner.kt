package com.chakcaad.aethone.net

/**
 * Security Phase 1 (D) — which apps the TUN covers, decided as pure data.
 *
 * Android facts this encodes (VpnService.Builder docs + platform behaviour):
 *  * the allow / disallow lists are mutually exclusive;
 *  * the platform applies them per UID, so excluding ONE package of a
 *    `sharedUserId` group excludes EVERY package of that UID — an
 *    exclusion the user never chose. A user exclusion whose UID is shared
 *    with packages that are not excluded too is therefore NOT applied
 *    (fail-safe: the app stays in the tunnel) and is reported;
 *  * an uninstalled / invisible package cannot be added; in the disallow
 *    direction it simply stays tunneled (safe), in the allow direction it
 *    stays outside (that is what an allow-list means) — both reported.
 *
 * The curated system connectivity exclusions ([SystemExclusions]) follow the
 * same rule, except that a core system UID (< 10000, e.g. the network stack)
 * may carry its own siblings: those are platform connectivity components,
 * not user apps, and they are listed in the report.
 */
data class AppScopePlan(
    val builderMode: BuilderMode,
    /** The packages handed to the Builder list of [builderMode]. */
    val builderPackages: List<String>,
    val selfPackage: String,
    val report: Report,
) {
    enum class BuilderMode { ALLOW, DISALLOW }

    data class Report(
        /** "all" | "allow" | "disallow" — the user's requested mode. */
        val requestedMode: String,
        /** The mode really applied ("allow" with no valid entry -> "all"). */
        val effectiveMode: String,
        val requested: List<String>,
        /** User picks applied to the Builder list. */
        val applied: List<String>,
        /** Not installed / not visible: never applied. */
        val skippedUninstalled: List<String>,
        /** pkg -> siblings: a disallow pick NOT applied (shared UID). */
        val skippedSharedUid: Map<String, List<String>>,
        /** pkg -> siblings that follow it through the shared UID. */
        val sharedUidSiblings: Map<String, List<String>>,
        /** Curated system connectivity packages excluded (installed ones). */
        val systemExcluded: List<String>,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "requestedMode" to requestedMode,
            "effectiveMode" to effectiveMode,
            "requested" to requested,
            "applied" to applied,
            "skippedUninstalled" to skippedUninstalled,
            "skippedSharedUid" to skippedSharedUid,
            "sharedUidSiblings" to sharedUidSiblings,
            "systemExcluded" to systemExcluded,
        )
    }
}

/** Package facts the planner needs; production reads PackageManager. */
interface PackageFacts {
    /** The package's UID, or null when it is not installed / not visible. */
    fun uidOf(pkg: String): Int?

    /** Every package sharing [uid] (visible to this app), incl. the asked one. */
    fun packagesForUid(uid: Int): List<String>

    /**
     * Whether [pkg] declares a `sharedUserId`. Android 11+ package
     * visibility can hide a sibling from [packagesForUid], so a declared
     * shared UID with no visible sibling means "siblings unknown" — never
     * "no siblings".
     */
    fun declaresSharedUid(pkg: String): Boolean = false
}

object AppScopePlanner {
    /** android.os.Process.FIRST_APPLICATION_UID */
    const val FIRST_APPLICATION_UID = 10_000

    /** Report marker for siblings that exist but are not visible to us. */
    const val HIDDEN_SIBLINGS = "<not-visible>"

    fun plan(
        appMode: String,
        requested: List<String>,
        systemExclusions: List<String>,
        selfPackage: String,
        facts: PackageFacts,
    ): AppScopePlan {
        val picks = requested.map { it.trim() }
            .filter { it.isNotEmpty() && it != selfPackage }
            .distinct()
        val uninstalled = ArrayList<String>()
        val siblingsOf = LinkedHashMap<String, List<String>>()

        fun siblings(pkg: String, uid: Int): List<String> {
            val visible = facts.packagesForUid(uid).filter { it != pkg }.distinct().sorted()
            return if (visible.isEmpty() && facts.declaresSharedUid(pkg)) listOf(HIDDEN_SIBLINGS) else visible
        }

        if (appMode == "allow" && picks.isNotEmpty()) {
            val applied = ArrayList<String>()
            for (pkg in picks) {
                val uid = facts.uidOf(pkg)
                if (uid == null) { uninstalled += pkg; continue }
                applied += pkg
                val sib = siblings(pkg, uid)
                if (sib.isNotEmpty()) siblingsOf[pkg] = sib
            }
            return AppScopePlan(
                builderMode = AppScopePlan.BuilderMode.ALLOW,
                builderPackages = applied,
                selfPackage = selfPackage,
                report = AppScopePlan.Report(
                    requestedMode = "allow",
                    effectiveMode = if (applied.isEmpty()) "all" else "allow",
                    requested = picks,
                    applied = applied,
                    skippedUninstalled = uninstalled,
                    skippedSharedUid = emptyMap(),
                    sharedUidSiblings = siblingsOf,
                    // Outside an allow-list every other app is already direct.
                    systemExcluded = emptyList(),
                ),
            )
        }

        // "all" / "disallow" (and a degenerate allow): a disallow list that
        // always carries this app (loop prevention).
        val userPicks = if (appMode == "disallow") picks else emptyList()
        val curated = systemExclusions.filter { it != selfPackage }.distinct()
        val wanted = (userPicks + curated).toSet() + selfPackage
        val applied = ArrayList<String>()
        val systemApplied = ArrayList<String>()
        val skippedShared = LinkedHashMap<String, List<String>>()

        for (pkg in userPicks) {
            val uid = facts.uidOf(pkg)
            if (uid == null) { uninstalled += pkg; continue }
            val sib = siblings(pkg, uid)
            val unwanted = sib.filter { it !in wanted }
            if (unwanted.isNotEmpty()) {
                skippedShared[pkg] = sib
                continue
            }
            if (sib.isNotEmpty()) siblingsOf[pkg] = sib
            applied += pkg
        }
        for (pkg in curated) {
            if (pkg in applied) continue
            val uid = facts.uidOf(pkg) ?: continue // not on this device: nothing to do
            val sib = siblings(pkg, uid)
            val unwanted = sib.filter { it !in wanted }
            if (unwanted.isNotEmpty() && uid >= FIRST_APPLICATION_UID) {
                skippedShared[pkg] = sib
                continue
            }
            if (sib.isNotEmpty()) siblingsOf[pkg] = sib
            systemApplied += pkg
        }
        val builder = (listOf(selfPackage) + applied + systemApplied).distinct()
        return AppScopePlan(
            builderMode = AppScopePlan.BuilderMode.DISALLOW,
            builderPackages = builder,
            selfPackage = selfPackage,
            report = AppScopePlan.Report(
                requestedMode = if (appMode == "allow" || appMode == "disallow") appMode else "all",
                effectiveMode = if (appMode == "disallow") "disallow" else "all",
                requested = picks,
                applied = applied,
                skippedUninstalled = uninstalled,
                skippedSharedUid = skippedShared,
                sharedUidSiblings = siblingsOf,
                systemExcluded = systemApplied,
            ),
        )
    }
}
