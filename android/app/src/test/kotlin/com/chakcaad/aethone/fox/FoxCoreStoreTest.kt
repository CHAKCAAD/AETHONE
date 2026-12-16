package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

class FoxCoreStoreTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun verified(serial: Long, bytes: ByteArray, version: String = "v$serial"): FoxVerified {
        val a = FoxArtifact("arm64-v8a", "https://github.com/x.so", FoxBytes.sha256(bytes), bytes.size.toLong(), 24, 8, 16384)
        val m = FoxManifest(1, "fox", "fox-0000000000000000", serial, version, 1, 0, 10, "r", "c", "u", emptyList(), emptyList(), listOf(a))
        return FoxVerified(m, a)
    }

    private fun stage(store: FoxCoreStore, serial: Long, content: String): FoxCoreEntry {
        val bytes = content.toByteArray()
        val part = store.stagingFile(serial, "arm64-v8a").also { it.parentFile.mkdirs(); it.writeBytes(bytes) }
        return store.install(verified(serial, bytes), part)
    }

    @Test fun installOnlyStages() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1")
        assertEquals(e, s.pending())
        assertNull(s.active())
        assertFalse(store(s).stagingFile(1, "arm64-v8a").exists())
        assertFalse("installed file is read-only", s.fileOf(e).canWrite())
    }

    private fun store(s: FoxCoreStore) = s

    @Test fun atomicActivateAndNoSwapWhileConnected() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1")
        assertEquals(FoxCoreStore.Activation.ACTIVATED, s.activate(connected = false))
        s.markHealthy()
        stage(s, 2, "core-2")
        assertEquals(FoxCoreStore.Activation.STAGED_WHILE_CONNECTED, s.activate(connected = true))
        assertEquals(1L, s.active()!!.serial)
        assertEquals(2L, s.pending()!!.serial)
        // after disconnect
        assertEquals(FoxCoreStore.Activation.ACTIVATED, s.activate(connected = false))
        assertEquals(2L, s.active()!!.serial)
        assertFalse(s.active()!!.healthy)
        assertEquals(1L, s.previous()!!.serial)
        assertNull(s.pending())
        assertEquals(FoxCoreStore.Activation.NOTHING_PENDING, s.activate(false))
    }

    @Test fun keepPreviousUntilNewHealthyThenCleanupOlder() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root)
        val e1 = stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        val e2 = stage(s, 2, "core-2"); s.activate(false)
        // v2 not yet healthy: v1 must still be on disk
        assertTrue(s.fileOf(e1).exists())
        s.markHealthy()
        val e3 = stage(s, 3, "core-3"); s.activate(false); s.markHealthy()
        assertEquals(3L, s.active()!!.serial)
        assertEquals(2L, s.previous()!!.serial)
        assertFalse("v1 cleaned up", s.fileOf(e1).exists())
        assertTrue(s.fileOf(e2).exists())
        assertTrue(s.fileOf(e3).exists())
    }

    @Test fun unhealthyActiveIsNotARollbackTarget() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        stage(s, 2, "core-2"); s.activate(false) // never healthy
        stage(s, 3, "core-3"); s.activate(false)
        assertEquals("previous stays the last HEALTHY one", 1L, s.previous()!!.serial)
    }

    @Test fun rollbackRestoresPreviousAndBlocksBadCore() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        val bad = stage(s, 2, "core-2"); s.activate(false)
        val restored = s.rollback()
        assertEquals(1L, restored!!.serial)
        assertEquals(1L, s.active()!!.serial)
        assertTrue(s.isBad(bad.sha256))
        assertFalse(s.fileOf(bad).exists())
        try {
            stage(s, 2, "core-2")
            fail("bad core re-installed")
        } catch (e: IOException) {
            assertTrue(e.message!!.contains("bad"))
        }
    }

    @Test fun activeForLoadRefusesTamperedFile() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1"); s.activate(false)
        assertNotNull(s.activeForLoad())
        val f = s.fileOf(e)
        f.setWritable(true)
        f.writeText("core-X") // same length, different bytes
        assertNull("tampered core must never be returned for loading", s.activeForLoad())
    }

    @Test fun installRefusesPartNotMatchingSignedHash() {
        val s = FoxCoreStore(tmp.newFolder())
        val part = s.stagingFile(1, "arm64-v8a").also { it.parentFile.mkdirs(); it.writeText("evil!!") }
        try {
            s.install(verified(1, "core-1".toByteArray()), part)
            fail("unverified bytes installed")
        } catch (e: IOException) {
        }
        assertNull(s.pending())
        assertFalse(part.exists())
    }

    @Test fun stateSurvivesReloadAndTrustOnlyGrows() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root)
        stage(s, 7, "core-7"); s.activate(false); s.markHealthy()
        s.recordTrust(verified(7, ByteArray(1)).manifest.copy(revokedKeyIds = listOf("fox-1111111111111111")))
        s.recordTrust(verified(3, ByteArray(1)).manifest)
        val r = FoxCoreStore(root)
        assertEquals(7L, r.active()!!.serial)
        assertTrue(r.active()!!.healthy)
        assertEquals(7L, r.trustState().minAcceptedSerial)
        assertEquals(setOf("fox-1111111111111111"), r.trustState().revokedKeyIds)
    }

    @Test fun leftoverTempStateIsIgnored() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root)
        stage(s, 1, "core-1"); s.activate(false)
        File(root, "state.json.tmp").writeText("{garbage") // crash mid-write
        assertEquals(1L, FoxCoreStore(root).active()!!.serial)
        s.cleanup()
        assertFalse(File(root, "state.json.tmp").exists())
    }

    @Test fun pathEscapeRefused() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root)
        stage(s, 1, "core-1"); s.activate(false)
        val st = File(root, "state.json")
        st.writeText(st.readText().replace(Regex("\"path\":\"[^\"]+\""), "\"path\":\"../../etc/passwd\""))
        assertNull(FoxCoreStore(root).activeForLoad())
    }
}
