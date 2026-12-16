package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FoxReleaseReadinessTest {
    /// The PoC/test key ids (src/debug FoxDebugKeys + /workspace/work/fox/testkeys).
    private val testKeyIds = FoxDebugKeys.TEST.map { it.keyId }.toSet() + setOf("fox-71e4a0bd89bc0142", "fox-a6a177b18def9d12")

    @Test fun releasePinsStayEmptyUntilOwnerApproval() {
        assertEquals("FoxPinnedKeys.RELEASE must stay empty until production keys are approved", 0, FoxPinnedKeys.RELEASE.size)
    }

    @Test fun testKeysNeverPinnedForRelease() {
        assertTrue(FoxReleaseReadiness.pinProblems(FoxPinnedKeys.RELEASE, testKeyIds).isEmpty())
        assertTrue(FoxPinnedKeys.RELEASE.none { it.keyId in testKeyIds || it.spkiBase64 in FoxDebugKeys.TEST.map { k -> k.spkiBase64 } })
        val bad = FoxReleaseReadiness.pinProblems(FoxDebugKeys.TEST, testKeyIds)
        assertEquals(2, bad.count { it.startsWith("test key") })
    }

    @Test fun releaseActivationReadyOnlyWithPins() {
        assertFalse("release build, no pins ⇒ cannot activate", FoxReleaseReadiness.activationReady(false, emptyList()))
        assertTrue("debug build uses explicit test keys", FoxReleaseReadiness.activationReady(true, emptyList()))
        val k1 = FoxTestKeys.newKey().pinned
        val k2 = FoxTestKeys.newKey().pinned
        assertTrue("release with pinned production keys is ready", FoxReleaseReadiness.activationReady(false, listOf(k1, k2)))
        assertTrue(FoxReleaseReadiness.pinProblems(listOf(k1, k2), testKeyIds).isEmpty())
        assertEquals(1, FoxReleaseReadiness.pinProblems(listOf(k1), testKeyIds).size)
        assertTrue(FoxReleaseReadiness.pinProblems(listOf(k1, k1), testKeyIds).any { it.contains("duplicate") })
    }

    @Test fun releaseVerifierWithEmptyPinsRejectsTestSignedManifest() {
        val k = FoxTestKeys.newKey()
        val raw = FoxTestKeys.manifest(k.id)
        val v = FoxManifestVerifier(FoxPinnedKeys.RELEASE, FoxPinnedKeys.REVOKED, FoxPinnedKeys.SUPPORTED_CORE_API) { FoxTestKeys.NOW }
        val e = runCatching { v.verify(raw, k.sign(raw), FoxTrustState(0, emptySet()), FoxDeviceContext(listOf("arm64-v8a"), 34, 8)) }.exceptionOrNull()
        assertEquals(FoxVerifyException.Reason.UNKNOWN_KEY, (e as FoxVerifyException).reason)
    }
}
