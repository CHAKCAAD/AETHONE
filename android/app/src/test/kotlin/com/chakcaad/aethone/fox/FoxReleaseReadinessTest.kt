package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FoxReleaseReadinessTest {
    @Test fun releaseStaysOffWhileTheBundledCoreIsExperimental() {
        // M4.3: the bundled core is the 0.2.0-guardian.1 PRERELEASE
        // ("Experimental — Not for Production"; Guardian/FxA only exercised
        // against fakes). Flipping this needs the owner's production approval,
        // UI + device acceptance.
        assertFalse(FoxBundledCore.RELEASE_READY)
        assertEquals("0.2.0-guardian.1", FoxBundledCore.EXPECTED_VERSION)
    }

    @Test fun activationRule() {
        assertFalse("release build, core not release-ready", FoxReleaseReadiness.activationReady(false, false))
        assertTrue("debug build (device acceptance)", FoxReleaseReadiness.activationReady(true, false))
        assertTrue("release build once the core is release-ready", FoxReleaseReadiness.activationReady(false, true))
    }
}
