package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.attribute.PosixFilePermissions

class FoxCoreStoreTest {
    @get:Rule val tmp = TemporaryFolder()

    /// The store makes version dirs 0500; give TemporaryFolder its write bits back.
    @After fun unlockForCleanup() {
        tmp.root.walkTopDown().forEach { it.setWritable(true, true) }
    }

    @Before fun notRoot() {
        // Permission tests are meaningless as root (root ignores mode bits).
        assumeTrue("run as non-root", System.getProperty("user.name") != "root")
    }

    private fun verified(serial: Long, bytes: ByteArray, version: String = "v$serial", abi: String = "arm64-v8a", revoked: List<String> = emptyList()): FoxVerified {
        val a = FoxArtifact(abi, "https://github.com/x.so", FoxBytes.sha256(bytes), bytes.size.toLong(), 24, 8, 16384)
        val m = FoxManifest(1, "fox", "fox-0000000000000000", serial, version, 1, 0, 10, "r", "c", "u", emptyList(), emptyList(), listOf(a), revoked)
        return FoxVerified(m, a)
    }

    private fun part(store: FoxCoreStore, serial: Long, bytes: ByteArray, abi: String = "arm64-v8a") =
        store.stagingFile(serial, abi).also { it.parentFile.mkdirs(); it.writeBytes(bytes) }

    private fun stage(store: FoxCoreStore, serial: Long, tag: String): FoxCoreEntry {
        val bytes = FoxTestElf.core(tag)
        return store.install(verified(serial, bytes), part(store, serial, bytes))
    }

    private fun expectStore(kind: FoxStoreException.Kind, block: () -> Unit) {
        try {
            block()
            fail("expected $kind")
        } catch (e: FoxStoreException) {
            assertEquals(e.message, kind, e.kind)
        }
    }

    private fun perms(f: File) = PosixFilePermissions.toString(Files.getPosixFilePermissions(f.toPath(), LinkOption.NOFOLLOW_LINKS))

    // ---------------------------------------------------------------- install

    @Test fun installOnlyStagesAndIsReadOnly() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1")
        assertEquals(e, s.pending())
        assertNull(s.active())
        assertFalse(s.stagingFile(1, "arm64-v8a").exists())
        val f = s.fileOf(e)
        assertFalse("installed file is read-only", f.canWrite())
        assertEquals("r--r--r--", perms(f))
        assertEquals("r-x------", perms(f.parentFile))
        assertEquals("r-x------", perms(f.parentFile.parentFile))
        assertTrue("no temp dirs left", s.canonicalRoot.resolve("cores").list()!!.none { it.startsWith(".tmp-") })
    }

    @Test fun readOnlyReappliedBeforeLoadThenHashDecides() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1"); s.activate(false)
        val f = s.fileOf(e)
        f.setWritable(true, true) // e.g. restored by something
        assertTrue(f.canWrite())
        val r = s.verifyForLoad()
        assertTrue(r.toString(), r is FoxCoreStore.LoadCheck.Ok)
        assertFalse("made read-only again before load", f.canWrite())
    }

    @Test fun atomicActivateAndNoSwapWhileConnected() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1")
        assertEquals(FoxCoreStore.Activation.ACTIVATED, s.activate(connected = false))
        s.markHealthy()
        stage(s, 2, "core-2")
        assertEquals(FoxCoreStore.Activation.STAGED_WHILE_CONNECTED, s.activate(connected = true))
        assertEquals(1L, s.active()!!.serial)
        assertEquals(2L, s.pending()!!.serial)
        assertEquals(FoxCoreStore.Activation.ACTIVATED, s.activate(connected = false))
        assertEquals(2L, s.active()!!.serial)
        assertFalse(s.active()!!.healthy)
        assertEquals(1L, s.previous()!!.serial)
        assertNull(s.pending())
        assertEquals(FoxCoreStore.Activation.NOTHING_PENDING, s.activate(false))
    }

    @Test fun keepPreviousUntilNewHealthyThenCleanupOlder() {
        val s = FoxCoreStore(tmp.newFolder())
        val e1 = stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        val e2 = stage(s, 2, "core-2"); s.activate(false)
        assertTrue("v1 kept while v2 unproven", s.fileOf(e1).exists())
        s.markHealthy()
        val e3 = stage(s, 3, "core-3"); s.activate(false); s.markHealthy()
        assertEquals(3L, s.active()!!.serial)
        assertEquals(2L, s.previous()!!.serial)
        assertFalse("v1 cleaned up (read-only dirs are deletable by the store)", s.fileOf(e1).exists())
        assertTrue(s.fileOf(e2).exists())
        assertTrue(s.fileOf(e3).exists())
    }

    @Test fun unhealthyActiveIsNotARollbackTarget() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        stage(s, 2, "core-2"); s.activate(false)
        stage(s, 3, "core-3"); s.activate(false)
        assertEquals(1L, s.previous()!!.serial)
    }

    @Test fun sizeCapRefusedBeforeHashing() {
        val s = FoxCoreStore(tmp.newFolder())
        val big = FoxTestElf.core("x")
        val v = verified(1, big).let { it.copy(artifact = it.artifact.copy(size = FoxCoreStore.MAX_CORE_BYTES + 1)) }
        val p = part(s, 1, big)
        java.io.RandomAccessFile(p, "rw").use { it.setLength(FoxCoreStore.MAX_CORE_BYTES + 1) } // sparse
        expectStore(FoxStoreException.Kind.SIZE) { s.install(v, p) }
        assertFalse(p.exists())
        assertNull(s.pending())
    }

    @Test fun integrityFailureDeletesBytesButSignedHashStaysEligible() {
        val s = FoxCoreStore(tmp.newFolder())
        val good = FoxTestElf.core("core-1")
        val evil = FoxTestElf.core("core-X") // same length, other bytes
        val p = part(s, 1, evil)
        expectStore(FoxStoreException.Kind.INTEGRITY) { s.install(verified(1, good), p) }
        assertFalse(p.exists())
        assertFalse("signed hash NOT blacklisted (MITM must not ban a release)", s.isRejected(FoxBytes.sha256(good)))
        // re-download of the genuine bytes installs fine
        s.install(verified(1, good), part(s, 1, good))
        assertNotNull(s.pending())
    }

    @Test fun abiMismatchRefusedWithoutRecord() {
        val s = FoxCoreStore(tmp.newFolder())
        val x86 = FoxTestElf.core("x", machine = FoxElf.EM_X86_64)
        val p = part(s, 1, x86)
        expectStore(FoxStoreException.Kind.ABI_MISMATCH) { s.install(verified(1, x86, abi = "arm64-v8a"), p) }
        assertFalse(p.exists())
        assertFalse(s.isQuarantined(FoxBytes.sha256(x86)))
        assertFalse(s.isRejected(FoxBytes.sha256(x86)))
    }

    @Test fun malformedElfIsQuarantinedOnThisAppBuildOnly() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root, appBuild = 8)
        val bad = FoxTestElf.build(align = 4096, payload = "c".toByteArray())
        expectStore(FoxStoreException.Kind.ELF_INVALID) { s.install(verified(1, bad), part(s, 1, bad)) }
        val sha = FoxBytes.sha256(bad)
        assertTrue(s.isQuarantined(sha))
        expectStore(FoxStoreException.Kind.QUARANTINED) { s.install(verified(1, bad), part(s, 1, bad)) }
        assertFalse("an app update lifts quarantine", FoxCoreStore(root, appBuild = 9).isQuarantined(sha))
    }

    @Test fun stagedPartMustBeInsideStagingAndNotASymlink() {
        val s = FoxCoreStore(tmp.newFolder())
        val bytes = FoxTestElf.core("core-1")
        val outside = tmp.newFile("outside.so").apply { writeBytes(bytes) }
        expectStore(FoxStoreException.Kind.PATH) { s.install(verified(1, bytes), outside) }
        val link = s.stagingFile(1, "arm64-v8a").also { it.parentFile.mkdirs() }
        Files.createSymbolicLink(link.toPath(), outside.toPath())
        expectStore(FoxStoreException.Kind.PATH) { s.install(verified(1, bytes), link) }
        assertTrue("symlink target untouched", outside.exists())
    }

    // ------------------------------------------------------------------- load

    @Test fun activeForLoadRefusesTamperedFile() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1"); s.activate(false)
        assertNotNull(s.activeForLoad())
        val f = s.fileOf(e)
        f.parentFile.setWritable(true, true)
        f.setWritable(true, true)
        f.writeBytes(FoxTestElf.core("core-X"))
        val r = s.verifyForLoad() as FoxCoreStore.LoadCheck.Refused
        assertEquals(FoxFailure.INTEGRITY, r.failure)
        assertEquals(FoxFailurePolicy.E_INTEGRITY, r.code)
        assertNull(s.activeForLoad())
    }

    @Test fun symlinkedCoreRefusedForLoad() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1"); s.activate(false)
        val f = s.fileOf(e)
        val copy = tmp.newFile("elsewhere.so").apply { writeBytes(f.readBytes()) } // same bytes, same hash
        f.parentFile.setWritable(true, true)
        f.setWritable(true, true)
        f.delete()
        Files.createSymbolicLink(f.toPath(), copy.toPath())
        val r = s.verifyForLoad()
        assertTrue("symlink must be refused even with a matching hash: $r", r is FoxCoreStore.LoadCheck.Refused)
    }

    @Test fun symlinkedVersionDirRefusedForLoad() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1"); s.activate(false)
        val verDir = s.fileOf(e).parentFile.parentFile
        val moved = File(tmp.newFolder(), "moved")
        verDir.parentFile.setWritable(true, true)
        verDir.setWritable(true, true) // moving a dir to another parent needs write on it
        assertTrue(verDir.renameTo(moved))
        Files.createSymbolicLink(verDir.toPath(), moved.toPath())
        assertTrue(s.verifyForLoad() is FoxCoreStore.LoadCheck.Refused)
    }

    @Test fun pathTraversalInStateRefused() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root)
        stage(s, 1, "core-1"); s.activate(false)
        val st = File(root, "state.json")
        for (evil in listOf("../../etc/passwd", "cores/1-00000000/arm64-v8a/../../../state.json", "/etc/passwd", "cores/1-abcdef12/arm64-v8a/libother.so")) {
            st.writeText(st.readText().replace(Regex("\"path\":\"[^\"]+\""), "\"path\":\"$evil\""))
            val r = FoxCoreStore(root).verifyForLoad()
            assertTrue("$evil accepted", r is FoxCoreStore.LoadCheck.Refused)
        }
    }

    @Test fun elfRecheckedAtLoad() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1"); s.activate(false)
        val r = s.verifyForLoad() as FoxCoreStore.LoadCheck.Ok
        assertEquals("arm64-v8a", r.entry.abi)
    }

    // ------------------------------------------------------------ the policy

    @Test fun loadFailureRollsBackKeepsEligibleThenQuarantines() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        val e2 = stage(s, 2, "core-2"); s.activate(false)
        assertEquals(FoxAction.ROLLBACK_KEEP_ELIGIBLE, s.reportFailure(FoxFailure.LOAD_FAILED))
        assertEquals(1L, s.active()!!.serial)
        assertEquals("kept staged for retry", 2L, s.pending()!!.serial)
        assertTrue(s.fileOf(e2).exists())
        assertFalse(s.isRejected(e2.sha256))
        s.activate(false)
        assertEquals(FoxAction.QUARANTINE, s.reportFailure(FoxFailure.LOAD_FAILED))
        assertTrue(s.isQuarantined(e2.sha256))
        assertEquals(1L, s.active()!!.serial)
        assertNull(s.pending())
        assertFalse(s.fileOf(e2).exists())
    }

    @Test fun nativeCrashesLimitVersionAfterN() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        val e2 = stage(s, 2, "core-2"); s.activate(false); s.markHealthy()
        repeat(FoxFailurePolicy.CRASHES_BEFORE_QUARANTINE - 1) {
            assertEquals(FoxAction.KEEP_CORE, s.reportFailure(FoxFailure.NATIVE_CRASH))
            assertEquals(2L, s.active()!!.serial)
        }
        assertEquals(FoxFailurePolicy.CRASHES_BEFORE_QUARANTINE - 1, s.counters(e2.sha256).crashes)
        assertEquals(FoxAction.QUARANTINE, s.reportFailure(FoxFailure.NATIVE_CRASH))
        assertEquals(1L, s.active()!!.serial)
        assertTrue(s.isQuarantined(e2.sha256))
    }

    @Test fun systemKillsDoNotCount() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        repeat(10) { assertEquals(FoxAction.KEEP_CORE, s.reportFailure(FoxFailure.SYSTEM_KILL)) }
        assertEquals(0, s.counters(e.sha256).crashes)
        assertEquals(1L, s.active()!!.serial)
    }

    @Test fun networkTimeoutRollsBackWithoutBlacklist() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        val e2 = stage(s, 2, "core-2"); s.activate(false)
        repeat(5) {
            assertEquals(FoxAction.ROLLBACK_KEEP_ELIGIBLE, s.reportFailure(FoxFailure.NETWORK_TIMEOUT))
            assertEquals(1L, s.active()!!.serial)
            assertFalse(s.isRejected(e2.sha256)); assertFalse(s.isQuarantined(e2.sha256))
            s.activate(false)
        }
    }

    @Test fun controlPlaneAuthQuotaKeepCore() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        for (f in listOf(FoxFailure.CONTROL_PLANE, FoxFailure.AUTH, FoxFailure.QUOTA)) {
            assertEquals(FoxAction.KEEP_CORE, s.reportFailure(f))
        }
        assertEquals(e.copy(healthy = true), s.active())
    }

    @Test fun integrityOfInstalledCoreDiscardsLocalCopyAndRestoresPrevious() {
        val s = FoxCoreStore(tmp.newFolder())
        val e1 = stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        val e2 = stage(s, 2, "core-2"); s.activate(false)
        // P1.2: local corruption retires the copy; the signed hash is NOT banned.
        assertEquals(FoxAction.DISCARD_LOCAL_COPY, s.reportFailure(FoxFailure.INTEGRITY))
        assertEquals(1L, s.active()!!.serial)
        assertFalse(s.fileOf(e2).exists())
        assertTrue(s.fileOf(e1).exists())
        assertFalse(s.isRejected(e2.sha256))
        assertFalse(s.isQuarantined(e2.sha256))
    }

    @Test fun ownerRevocationOnlyViaVerifiedManifest() {
        val s = FoxCoreStore(tmp.newFolder())
        val e1 = stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        val e2 = stage(s, 2, "core-2"); s.activate(false); s.markHealthy()
        // recordTrust is only ever called by the pipeline AFTER verification.
        s.recordTrust(verified(3, FoxTestElf.core("core-3"), revoked = listOf(e2.sha256)).manifest)
        assertTrue(s.isRejected(e2.sha256))
        assertEquals("previous healthy restored", e1.sha256, s.active()!!.sha256)
        assertFalse(s.fileOf(e2).exists())
        expectStore(FoxStoreException.Kind.REJECTED) { s.install(verified(2, FoxTestElf.core("core-2")), part(s, 2, FoxTestElf.core("core-2"))) }
    }

    @Test fun manualRollbackKeepsEligible() {
        val s = FoxCoreStore(tmp.newFolder())
        stage(s, 1, "core-1"); s.activate(false); s.markHealthy()
        val e2 = stage(s, 2, "core-2"); s.activate(false)
        assertEquals(1L, s.rollback()!!.serial)
        assertEquals(e2.sha256, s.pending()!!.sha256)
        assertFalse(s.isRejected(e2.sha256))
    }

    @Test fun healthyResetsCounters() {
        val s = FoxCoreStore(tmp.newFolder())
        val e = stage(s, 1, "core-1"); s.activate(false)
        s.reportFailure(FoxFailure.NATIVE_CRASH)
        assertEquals(1, s.counters(e.sha256).crashes)
        s.markHealthy()
        assertEquals(0, s.counters(e.sha256).crashes)
    }

    // ------------------------------------------------------------ persistence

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

    @Test fun legacyM1BadListBecomesPermanentRejection() {
        val root = tmp.newFolder()
        File(root, "state.json").writeText("""{"schema":1,"active":null,"previous":null,"pending":null,"max_serial":1,"revoked_key_ids":[],"bad":["${"a".repeat(64)}"]}""")
        assertTrue(FoxCoreStore(root).isRejected("a".repeat(64)))
    }

    @Test fun leftoverTempStateAndTempDirsAreCleaned() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root)
        stage(s, 1, "core-1"); s.activate(false)
        File(root, "state.json.tmp").writeText("{garbage")
        File(root, "cores/.tmp-deadbeef/arm64-v8a").mkdirs()
        assertEquals(1L, FoxCoreStore(root).active()!!.serial)
        s.cleanup()
        assertFalse(File(root, "state.json.tmp").exists())
        assertFalse(File(root, "cores/.tmp-deadbeef").exists())
    }

    @Test fun cleanupNeverFollowsSymlinks() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root)
        stage(s, 1, "core-1"); s.activate(false)
        val victim = tmp.newFolder("victim").also { File(it, "keep.txt").writeText("x") }
        Files.createSymbolicLink(File(root, "cores/9-deadbeef").toPath(), victim.toPath())
        s.cleanup()
        assertTrue("files behind a symlink survive cleanup", File(victim, "keep.txt").exists())
        assertFalse(Files.exists(File(root, "cores/9-deadbeef").toPath(), LinkOption.NOFOLLOW_LINKS))
    }
}
