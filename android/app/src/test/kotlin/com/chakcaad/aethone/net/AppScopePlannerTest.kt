package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppScopePlannerTest {
    private val self = "com.chakcaad.aethone"
    private val portal = SystemExclusions.CAPTIVE_PORTAL_LOGIN[0]
    private val googlePortal = SystemExclusions.CAPTIVE_PORTAL_LOGIN[1]

    private fun plan(mode: String, picks: List<String>, uids: Map<String, Int>, system: List<String> = emptyList()) =
        AppScopePlanner.plan(mode, picks, system, self, FakeFacts(uids + (self to 10100)))

    @Test fun wholeDevice_onlyTheAppItselfIsOutside() {
        val p = plan("all", emptyList(), emptyMap())
        assertEquals(AppScopePlan.BuilderMode.DISALLOW, p.builderMode)
        assertEquals(listOf(self), p.builderPackages)
        assertEquals("all", p.report.effectiveMode)
    }

    @Test fun disallow_appliesInstalledUniqueUidPicks() {
        val p = plan("disallow", listOf("a.app", "b.app"), mapOf("a.app" to 10200, "b.app" to 10201))
        assertEquals(listOf(self, "a.app", "b.app"), p.builderPackages)
        assertEquals(listOf("a.app", "b.app"), p.report.applied)
    }

    @Test fun disallow_uninstalledPickStaysTunneled_andIsReported() {
        val p = plan("disallow", listOf("gone.app"), emptyMap())
        assertEquals(listOf(self), p.builderPackages)
        assertEquals(listOf("gone.app"), p.report.skippedUninstalled)
    }

    @Test fun disallow_sharedUidWithUnpickedSibling_isNotApplied() {
        val p = plan("disallow", listOf("x.app"), mapOf("x.app" to 10400, "y.app" to 10400))
        assertFalse("x.app" in p.builderPackages)
        assertEquals(mapOf("x.app" to listOf("y.app")), p.report.skippedSharedUid)
    }

    @Test fun disallow_sharedUidWithEverySiblingPicked_isApplied() {
        val p = plan("disallow", listOf("x.app", "y.app"), mapOf("x.app" to 10400, "y.app" to 10400))
        assertTrue(p.builderPackages.containsAll(listOf("x.app", "y.app")))
        assertEquals(listOf("y.app"), p.report.sharedUidSiblings["x.app"])
        assertTrue(p.report.skippedSharedUid.isEmpty())
    }

    @Test fun allow_listsInstalledPicks_reportsSiblingsAndUninstalled() {
        val p = plan("allow", listOf("a.app", "gone.app"), mapOf("a.app" to 10200, "a2.app" to 10200))
        assertEquals(AppScopePlan.BuilderMode.ALLOW, p.builderMode)
        assertEquals(listOf("a.app"), p.builderPackages)
        assertEquals(listOf("gone.app"), p.report.skippedUninstalled)
        assertEquals(listOf("a2.app"), p.report.sharedUidSiblings["a.app"])
        assertFalse("the app itself never joins an allow-list", self in p.builderPackages)
    }

    @Test fun allow_withNothingInstalled_reportsWholeDevice() {
        val p = plan("allow", listOf("gone.app"), emptyMap())
        assertTrue(p.builderPackages.isEmpty())
        assertEquals("all", p.report.effectiveMode)
    }

    @Test fun allow_emptyPicks_isWholeDevice() {
        val p = plan("allow", emptyList(), emptyMap())
        assertEquals(AppScopePlan.BuilderMode.DISALLOW, p.builderMode)
        assertEquals(listOf(self), p.builderPackages)
    }

    @Test fun selfPickIsIgnored() {
        val p = plan("disallow", listOf(self, " "), emptyMap())
        assertEquals(listOf(self), p.builderPackages)
        assertTrue(p.report.requested.isEmpty())
    }

    @Test fun publicWifi_excludesOnlyInstalledPortalApp() {
        val p = plan("all", emptyList(), mapOf(portal to 10500), SystemExclusions.packagesFor("public_wifi"))
        assertEquals(listOf(self, portal), p.builderPackages)
        assertEquals(listOf(portal), p.report.systemExcluded)
        assertFalse(googlePortal in p.builderPackages)
    }

    @Test fun publicWifi_systemUidSiblingsAllowed_appUidSiblingsRefused() {
        val sys = plan("all", emptyList(), mapOf(portal to 1073, "com.android.networkstack" to 1073), listOf(portal))
        assertEquals(listOf(portal), sys.report.systemExcluded)
        val app = plan("all", emptyList(), mapOf(portal to 10600, "random.app" to 10600), listOf(portal))
        assertTrue(app.report.systemExcluded.isEmpty())
        assertFalse(portal in app.builderPackages)
    }

    @Test fun allowMode_ignoresSystemExclusions() {
        val p = plan("allow", listOf("a.app"), mapOf("a.app" to 10200, portal to 10500), listOf(portal))
        assertEquals(listOf("a.app"), p.builderPackages)
        assertTrue(p.report.systemExcluded.isEmpty())
    }

    @Test fun profileNormalization() {
        assertEquals("off", SystemExclusions.normalize(null))
        assertEquals("off", SystemExclusions.normalize("everything"))
        assertTrue(SystemExclusions.packagesFor("off").isEmpty())
        assertEquals(SystemExclusions.CAPTIVE_PORTAL_LOGIN, SystemExclusions.packagesFor("public_wifi"))
        assertFalse("the network stack is deliberately not excluded",
            SystemExclusions.packagesFor("public_wifi").any { it.contains("networkstack") })
    }

    @Test fun declaredSharedUidWithInvisibleSiblings_isNotExcluded() {
        // Android 11+ visibility can hide the sibling: "siblings unknown"
        // must never be treated as "no siblings".
        val facts = HiddenSiblingFacts(mapOf(self to 10100, "s.app" to 10700), setOf("s.app"))
        val p = AppScopePlanner.plan("disallow", listOf("s.app"), emptyList(), self, facts)
        assertFalse("s.app" in p.builderPackages)
        assertEquals(listOf(AppScopePlanner.HIDDEN_SIBLINGS), p.report.skippedSharedUid["s.app"])
        // the allow direction only reports it (more apps tunneled is safe)
        val a = AppScopePlanner.plan("allow", listOf("s.app"), emptyList(), self, facts)
        assertEquals(listOf("s.app"), a.builderPackages)
        assertEquals(listOf(AppScopePlanner.HIDDEN_SIBLINGS), a.report.sharedUidSiblings["s.app"])
    }
}
