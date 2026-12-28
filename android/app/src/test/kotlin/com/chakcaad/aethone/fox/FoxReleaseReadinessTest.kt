package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FoxReleaseReadinessTest {
    @Test fun releaseStaysOffWhileTheBundledCoreIsThePoc() {
        // The bundled core is the M1 PoC (no Mozilla protocol). Flipping this
        // is a deliberate, reviewed change together with UI + device acceptance.
        assertFalse(FoxBundledCore.RELEASE_READY)
        assertEquals("0.1.0-poc", FoxBundledCore.EXPECTED_VERSION)
    }

    @Test fun activationRule() {
        assertFalse("release build, core not release-ready", FoxReleaseReadiness.activationReady(false, false))
        assertTrue("debug build (device acceptance)", FoxReleaseReadiness.activationReady(true, false))
        assertTrue("release build once the core is release-ready", FoxReleaseReadiness.activationReady(false, true))
    }
}
