package com.chakcaad.aethone.fox

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// M2.0b: removing every core keeps the trust state (anti-downgrade floor,
/// revoked keys, owner rejections). JVM tests on a temp dir — they do NOT
/// prove device behaviour.
class FoxCoreStoreRemoveTest {
    @get:Rule val tmp = TemporaryFolder()

    @After fun unlockForCleanup() { tmp.root.walkTopDown().forEach { it.setWritable(true, true) } }
    @Before fun notRoot() { assumeTrue("run as non-root", System.getProperty("user.name") != "root") }

    private fun verified(serial: Long, bytes: ByteArray, revoked: List<String> = emptyList()): FoxVerified {
        val a = FoxArtifact("arm64-v8a", "https://github.com/x.so", FoxBytes.sha256(bytes), bytes.size.toLong(), 24, 8, 16384)
        val m = FoxManifest(1, "fox", "fox-0000000000000000", serial, "v$serial", 1, 0, 10, "r", "c", "u", emptyList(), emptyList(), listOf(a), revoked)
        return FoxVerified(m, a)
    }

    private fun stage(s: FoxCoreStore, serial: Long, tag: String): FoxCoreEntry {
        val bytes = FoxTestElf.core(tag)
        val p = s.stagingFile(serial, "arm64-v8a").also { it.parentFile.mkdirs(); it.writeBytes(bytes) }
        return s.install(verified(serial, bytes), p)
    }

    /// Two healthy versions (1 previous, 2 active), trust recorded as the pipeline does.
    private fun twoVersions(root: File): Pair<FoxCoreStore, FoxCoreEntry> {
        val s = FoxCoreStore(root)
        stage(s, 1, "core-1"); s.activate(false); s.markHealthy(); s.recordTrust(verified(1, ByteArray(1)).manifest)
        val e2 = stage(s, 2, "core-2"); s.activate(false); s.markHealthy()
        s.recordTrust(verified(2, ByteArray(1)).manifest.copy(revokedKeyIds = listOf("fox-1111111111111111")))
        return s to e2
    }

    @Test fun removeDropsEveryCoreButKeepsTheSerialFloor() {
        val root = tmp.newFolder()
        val (s, e2) = twoVersions(root)
        s.stagingFile(3, "arm64-v8a").also { it.parentFile.mkdirs(); it.writeBytes(byteArrayOf(1)) }
        s.removeAllCores()
        assertNull(s.active()); assertNull(s.previous()); assertNull(s.pending())
        assertFalse("core files gone", s.fileOf(e2).exists())
        assertFalse(s.coresPresent())
        assertTrue("staging emptied", File(root, "staging").listFiles().isNullOrEmpty())
        assertTrue("state.json kept", File(root, "state.json").isFile)
        assertEquals(2L, s.trustState().minAcceptedSerial)
        assertEquals(setOf("fox-1111111111111111"), s.trustState().revokedKeyIds)
        // and it survives a reload (a fresh process)
        val r = FoxCoreStore(root)
        assertEquals(2L, r.trustState().minAcceptedSerial)
        assertNull(r.active())
        assertNull("nothing loadable", r.activeForLoad())
    }

    @Test fun afterRemoveAnOlderSerialIsADowngradeAndTheSameSerialInstallsAgain() {
        val root = tmp.newFolder()
        val (s, _) = twoVersions(root)
        s.removeAllCores()
        val k = FoxTestKeys.newKey()
        val v = FoxManifestVerifier(listOf(k.pinned), emptySet(), setOf(1), nowEpochSeconds = { FoxTestKeys.NOW })
        val dev = FoxDeviceContext(listOf("arm64-v8a"), 35, 8)
        val older = FoxTestKeys.manifest(k.id, serial = 1)
        try {
            v.verify(older, k.sign(older), s.trustState(), dev)
            fail("serial 1 after remove must be a downgrade")
        } catch (e: FoxVerifyException) {
            assertEquals(FoxVerifyException.Reason.DOWNGRADE, e.reason)
        }
        val same = FoxTestKeys.manifest(k.id, serial = 2)
        assertEquals(2L, v.verify(same, k.sign(same), s.trustState(), dev).manifest.serial)
        // the same serial can be staged and activated again
        stage(s, 2, "core-2b"); assertEquals(FoxCoreStore.Activation.ACTIVATED, s.activate(false))
        assertTrue(s.coresPresent())
    }

    @Test fun ownerRejectionSurvivesRemove() {
        val root = tmp.newFolder()
        val (s, e2) = twoVersions(root)
        s.recordTrust(verified(3, ByteArray(1), revoked = listOf(e2.sha256)).manifest)
        assertTrue(s.isRejected(e2.sha256))
        s.removeAllCores()
        assertTrue("owner revocation kept", s.isRejected(e2.sha256))
        assertEquals(3L, s.trustState().minAcceptedSerial)
    }

    @Test fun removeOnAnEmptyStoreIsHarmless() {
        val s = FoxCoreStore(tmp.newFolder())
        s.removeAllCores()
        assertEquals(0L, s.trustState().minAcceptedSerial)
        assertFalse(s.coresPresent())
    }

    @Test fun missingStateFileMeansFloorZeroDocumented() {
        // The only way the floor returns to 0: state.json absent (uninstall,
        // clear data, or the pre-M2.0b debug "remove" that deleted the root).
        val root = tmp.newFolder()
        val (_, _) = twoVersions(root)
        File(root, "state.json").delete()
        assertEquals(0L, FoxCoreStore(root).trustState().minAcceptedSerial)
    }
}
