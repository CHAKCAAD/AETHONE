package com.chakcaad.aethone.fox

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// P1.2 regression tests for blocker A (device: install → Refused(reason=rejected)
/// after a local tamper + health check). Mock/JVM only: real FoxCoreStore,
/// FoxManifestVerifier (real P-256 signatures) and FoxCorePipeline; only the
/// HTTP transport is replaced (artifact URLs must be https). Not a device test.
class FoxIntegrityRecoveryTest {
    @get:Rule val tmp = TemporaryFolder()

    @After fun unlockForCleanup() {
        tmp.root.walkTopDown().forEach { it.setWritable(true, true) }
    }

    @Before fun notRoot() {
        assumeTrue("run as non-root", System.getProperty("user.name") != "root")
    }

    private val key = FoxTestKeys.newKey()
    private val device = FoxDeviceContext(listOf("arm64-v8a"), 34, 8)
    private val verifier = FoxManifestVerifier(listOf(key.pinned), emptySet(), setOf(1)) { FoxTestKeys.NOW }

    /// Serves fixed manifest/signature/artifact bytes; counts artifact downloads.
    private class FakeTransport(var manifest: ByteArray, var sig: ByteArray, var artifact: ByteArray) : FoxCoreDownloader() {
        var downloads = 0
        override fun fetchSmall(url: String, maxBytes: Int): ByteArray = if (url.endsWith(".sig")) sig else manifest
        override fun download(url: String, expectedSize: Long, expectedSha256: String, part: File, progress: (Long, Long) -> Unit, cancelled: () -> Boolean): File {
            downloads++
            part.parentFile?.mkdirs()
            part.writeBytes(artifact)
            if (part.length() != expectedSize || FoxBytes.sha256(part) != expectedSha256) {
                part.delete()
                throw FoxDownloadException(FoxDownloadException.Kind.HASH_MISMATCH, "test transport: mismatch")
            }
            return part
        }
    }

    private fun signed(serial: Long, core: ByteArray, revokedArtifacts: List<String>? = null, revokedKeys: List<String> = emptyList()): Pair<ByteArray, ByteArray> {
        val raw = FoxTestKeys.manifest(
            key.id, serial = serial, revokedKeys = revokedKeys, revokedArtifacts = revokedArtifacts,
            artifacts = listOf(FoxTestKeys.artifact("arm64-v8a", FoxBytes.sha256(core), core.size.toLong())),
        )
        return raw to key.sign(raw)
    }

    private fun pipeline(store: FoxCoreStore, t: FakeTransport) = FoxCorePipeline(store, verifier, t)

    private fun run(store: FoxCoreStore, t: FakeTransport) = pipeline(store, t).run("https://github.com/m.json", "https://github.com/m.json.sig", device, { false })

    private fun transport(serial: Long, core: ByteArray, revoked: List<String>? = null): FakeTransport {
        val (m, s) = signed(serial, core, revoked)
        return FakeTransport(m, s, core)
    }

    private fun tamper(store: FoxCoreStore, e: FoxCoreEntry) {
        val f = store.fileOf(e)
        f.parentFile.setWritable(true, true)
        f.setWritable(true, true)
        val b = f.readBytes(); b[b.size - 1] = (b[b.size - 1].toInt() xor 0x5a).toByte(); f.writeBytes(b)
    }

    /// What FoxCoreClient.healthCheck does with the :fox reply of a failed load.
    private fun healthFails(store: FoxCoreStore): FoxAction? {
        val chk = store.verifyForLoad() as FoxCoreStore.LoadCheck.Refused
        val failure = FoxFailurePolicy.classify("${chk.code}: ${chk.detail}", false, null) ?: return null
        return store.reportFailure(failure)
    }

    // ------------------------------------------------------------ discard

    @Test fun corruptedActiveCopyIsDiscardedNotRejected_previousHealthyKept() {
        val s = FoxCoreStore(tmp.newFolder())
        val c1 = FoxTestElf.core("core-1"); val c2 = FoxTestElf.core("core-2")
        assertTrue(run(s, transport(1, c1)) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        val e1 = s.active()!!
        assertTrue(run(s, transport(2, c2)) is FoxCorePipeline.Outcome.Activated)
        val e2 = s.active()!!
        assertEquals(e1.sha256, s.previous()!!.sha256)
        tamper(s, e2)
        val chk = s.verifyForLoad() as FoxCoreStore.LoadCheck.Refused
        assertEquals(FoxFailure.INTEGRITY, chk.failure)
        assertEquals(FoxFailurePolicy.E_INTEGRITY, chk.code)
        assertEquals(FoxAction.DISCARD_LOCAL_COPY, healthFails(s))
        assertFalse("signed hash must not be banned for local corruption", s.isRejected(e2.sha256))
        assertFalse(s.isQuarantined(e2.sha256))
        assertEquals("previous healthy core restored", e1.sha256, s.active()!!.sha256)
        assertTrue(s.active()!!.healthy)
        assertNull(s.previous()); assertNull(s.pending())
        assertFalse("corrupted copy deleted", s.fileOf(e2).exists())
        assertTrue("healthy previous core NOT deleted", s.fileOf(e1).exists())
        assertNotNull("restored core still passes every load check", s.activeForLoad())
        assertFalse(File(s.canonicalRoot, "state.json.tmp").exists())
        assertEquals("the same state after a reload (atomic state file)", e1.sha256, FoxCoreStore(s.root).active()!!.sha256)
    }

    @Test fun sameSignedArtifactCanBeDownloadedAndActivatedAgainAfterDiscard() {
        val s = FoxCoreStore(tmp.newFolder())
        val core = FoxTestElf.core("core-poc")
        val t = transport(5, core)
        assertTrue(run(s, t) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        val e = s.active()!!
        tamper(s, e) // device acceptance A12a: tamper, then health
        assertEquals(FoxAction.DISCARD_LOCAL_COPY, healthFails(s))
        assertNull(s.active())
        val out = run(s, t) // same signed manifest, same serial
        assertTrue("expected Activated, got $out", out is FoxCorePipeline.Outcome.Activated)
        assertEquals(e.sha256, s.active()!!.sha256)
        assertEquals(2, t.downloads)
        assertNotNull(s.activeForLoad())
    }

    @Test fun samePendingCopyCorruptedIsReDownloadedToo() {
        val s = FoxCoreStore(tmp.newFolder())
        val core = FoxTestElf.core("core-1")
        val t = transport(1, core)
        assertTrue(run(s, t) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        val e = s.active()!!
        assertEquals(FoxAction.DISCARD_LOCAL_COPY, s.reportFailure(FoxFailure.INTEGRITY, e.sha256))
        assertFalse(s.isRejected(e.sha256))
        assertTrue(run(s, t) is FoxCorePipeline.Outcome.Activated)
    }

    // --------------------------------------------------------- migration

    private fun legacyState(root: File, shaIntegrity: String, extra: String = "", maxSerial: Long = 5, revokedKeys: String = "") {
        File(root, "state.json").writeText(
            """{"schema":2,"active":null,"previous":null,"pending":null,"max_serial":$maxSerial,"revoked_key_ids":[$revokedKeys],""" +
                """"rejected":{"$shaIntegrity":"integrity"$extra},"quarantine":{},"counters":{}}""",
        )
    }

    /// Exactly the device state (rejected[sha]="integrity", no active/previous/
    /// pending, maxSerial = manifest serial): pre-P1.2 install was Refused(rejected).
    @Test fun deviceStateReproduction_integrityRejectionMigratedAndReinstallActivates() {
        val root = tmp.newFolder()
        val core = FoxTestElf.core("core-poc")
        legacyState(root, FoxBytes.sha256(core))
        val s = FoxCoreStore(root)
        assertFalse(s.isRejected(FoxBytes.sha256(core)))
        val out = run(s, transport(5, core))
        assertTrue("expected Activated (was Refused(reason=rejected) before P1.2), got $out", out is FoxCorePipeline.Outcome.Activated)
        assertFalse("migration persisted", File(root, "state.json").readText().contains("\"integrity\""))
        assertEquals(5L, s.trustState().minAcceptedSerial)
    }

    @Test fun migrationKeepsOwnerRevokedAndLegacyEntries() {
        val root = tmp.newFolder()
        val a = "a".repeat(64); val b = "b".repeat(64); val c = "c".repeat(64); val d = "d".repeat(64); val q = "e".repeat(64)
        File(root, "state.json").writeText(
            """{"schema":2,"active":null,"previous":null,"pending":null,"max_serial":9,"revoked_key_ids":["fox-1111111111111111"],""" +
                """"rejected":{"$a":"integrity","$b":"owner-revoked","$c":"legacy-m1-bad","$q":"owner_revoked"},"bad":["$d"],"quarantine":{},"counters":{}}""",
        )
        val s = FoxCoreStore(root)
        assertFalse(s.isRejected(a))
        for (x in listOf(b, c, d, q)) assertTrue("kept: $x", s.isRejected(x))
        s.recordTrust(signed(9, FoxTestElf.core("x")).let { FoxManifestParser.manifest(it.first) }) // any write persists the migration
        val text = File(root, "state.json").readText()
        assertFalse(text.contains(a))
        for (x in listOf(b, c, d, q)) assertTrue(text.contains(x))
        val r = FoxCoreStore(root)
        assertEquals(9L, r.trustState().minAcceptedSerial)
        assertEquals(setOf("fox-1111111111111111"), r.trustState().revokedKeyIds)
    }

    // ----------------------------------------- protections stay unchanged

    @Test fun ownerRevokedArtifactStaysRejected() {
        val s = FoxCoreStore(tmp.newFolder())
        val c1 = FoxTestElf.core("core-1"); val c2 = FoxTestElf.core("core-2")
        val sha1 = FoxBytes.sha256(c1)
        assertTrue(run(s, transport(2, c1)) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        // A verified manifest (serial 3) revokes core-1 and ships core-2.
        assertTrue(run(s, transport(3, c2, revoked = listOf(sha1))) is FoxCorePipeline.Outcome.Activated)
        assertTrue(s.isRejected(sha1))
        assertTrue(File(s.root, "state.json").readText().contains("owner-revoked"))
        // A later manifest offering core-1 again is refused; nothing downloaded.
        val t = transport(4, c1)
        assertEquals(FoxCorePipeline.Outcome.Refused(sha1, "rejected"), run(s, t))
        assertEquals(0, t.downloads)
        // A local-integrity discard elsewhere never lifts an owner revocation.
        s.reportFailure(FoxFailure.INTEGRITY)
        assertTrue("still rejected after reload", FoxCoreStore(s.root).isRejected(sha1))
    }

    @Test fun maxSerialAndRevokedKeysUnchangedByDiscard() {
        val s = FoxCoreStore(tmp.newFolder())
        val core = FoxTestElf.core("core-1")
        assertTrue(run(s, transport(7, core)) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        s.recordTrust(FoxManifestParser.manifest(signed(7, core).first).copy(revokedKeyIds = listOf("fox-2222222222222222")))
        val before = s.trustState()
        tamper(s, s.active()!!)
        assertEquals(FoxAction.DISCARD_LOCAL_COPY, healthFails(s))
        assertEquals(before, s.trustState())
        assertEquals(7L, s.trustState().minAcceptedSerial)
        // Downgrade still refused after the discard.
        try {
            run(s, transport(6, core)); fail("downgrade accepted")
        } catch (e: FoxVerifyException) {
            assertEquals(FoxVerifyException.Reason.DOWNGRADE, e.reason)
        }
        // A manifest signed by a revoked key is still refused.
        val revokedS = FoxCoreStore(tmp.newFolder())
        revokedS.recordTrust(FoxManifestParser.manifest(signed(1, core).first).copy(revokedKeyIds = listOf(key.id)))
        try {
            run(revokedS, transport(8, core)); fail("revoked key accepted")
        } catch (e: FoxVerifyException) {
            assertEquals(FoxVerifyException.Reason.REVOKED_KEY, e.reason)
        }
    }

    @Test fun installTimeChecksUnchanged() {
        val s = FoxCoreStore(tmp.newFolder())
        val core = FoxTestElf.core("core-1")
        val t = transport(1, core).apply { artifact = FoxTestElf.core("evil") }
        try {
            run(s, t); fail("mismatching bytes accepted")
        } catch (e: FoxDownloadException) {
            assertEquals(FoxDownloadException.Kind.HASH_MISMATCH, e.kind)
        }
        assertNull(s.active())
        assertFalse(s.isRejected(FoxBytes.sha256(core)))
        assertTrue(run(s, transport(1, core)) is FoxCorePipeline.Outcome.Activated)
    }

    // ------------------------------------------------------------- ELF

    /// Bytes that match the signed hash but fail the ELF check at load time:
    /// E_ELF ⇒ ELF_INVALID ⇒ QUARANTINE (this app build), never a rejection.
    @Test fun elfFailureAtLoadIsQuarantinedNotRejected() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root, appBuild = 8)
        val core = FoxTestElf.core("core-1")
        assertTrue(run(s, transport(1, core)) is FoxCorePipeline.Outcome.Activated)
        val e = s.active()!!
        val bad = FoxTestElf.build(magic = false, payload = "not-elf".toByteArray())
        val f = s.fileOf(e)
        f.parentFile.setWritable(true, true); f.setWritable(true, true); f.writeBytes(bad); f.setWritable(false, false)
        val st = File(root, "state.json")
        st.writeText(st.readText().replace(e.sha256, FoxBytes.sha256(bad)).replace("\"size\":${e.size}", "\"size\":${bad.size}"))
        val chk = s.verifyForLoad() as FoxCoreStore.LoadCheck.Refused
        assertEquals(FoxFailure.ELF_INVALID, chk.failure)
        assertEquals(FoxFailurePolicy.E_ELF, chk.code)
        assertEquals(FoxFailure.ELF_INVALID, FoxFailurePolicy.classify("${chk.code}: ${chk.detail}", false, null))
        assertEquals(FoxAction.QUARANTINE, healthFails(s))
        val sha = FoxBytes.sha256(bad)
        assertFalse("ELF failure is not a permanent rejection", s.isRejected(sha))
        assertTrue(s.isQuarantined(sha))
        assertFalse("lifted by an app update", FoxCoreStore(root, appBuild = 9).isQuarantined(sha))
    }

    @Test fun discardOfPreviousCopyKeepsActive() {
        val s = FoxCoreStore(tmp.newFolder())
        assertTrue(run(s, transport(1, FoxTestElf.core("core-1"))) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        val e1 = s.active()!!
        assertTrue(run(s, transport(2, FoxTestElf.core("core-2"))) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        val e2 = s.active()!!
        assertEquals(e1.sha256, s.previous()!!.sha256)
        assertEquals(FoxAction.DISCARD_LOCAL_COPY, s.reportFailure(FoxFailure.INTEGRITY, e1.sha256))
        assertEquals(e2.sha256, s.active()!!.sha256)
        assertNull(s.previous())
        assertTrue(s.fileOf(e2).exists())
        assertFalse(s.fileOf(e1).exists())
        assertFalse(s.isRejected(e1.sha256))
    }

    // ------------------------------------------------------- P1.3 store

    /// Device state after the POC repair showed active == previous (same sha),
    /// so acceptance A13 "rollback" restored the same core and passed.
    @Test fun repairOfSameShaDoesNotBecomeItsOwnRollbackTarget() {
        val s = FoxCoreStore(tmp.newFolder())
        val core = FoxTestElf.core("core-1")
        assertTrue(run(s, transport(2, core)) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        tamper(s, s.active()!!) // without a health check: pipeline sees the bad copy itself
        val t = transport(2, core)
        assertTrue(run(s, t) is FoxCorePipeline.Outcome.Activated)
        assertEquals(1, t.downloads)
        assertNull("same signed bytes are not their own previous", s.previous())
        val active = s.active()
        assertNull("nothing to roll back to", s.rollback())
        assertEquals("rollback without a target is a no-op", active, s.active())
    }

    @Test fun repairKeepsADifferentHealthyPrevious() {
        val s = FoxCoreStore(tmp.newFolder())
        assertTrue(run(s, transport(1, FoxTestElf.core("core-1"))) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        val e1 = s.active()!!
        val c2 = FoxTestElf.core("core-2")
        assertTrue(run(s, transport(2, c2)) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        tamper(s, s.active()!!)
        assertTrue(run(s, transport(2, c2)) is FoxCorePipeline.Outcome.Activated)
        assertEquals(e1.sha256, s.previous()!!.sha256)
        assertTrue(s.fileOf(e1).exists())
    }

    /// Acceptance A4 precondition (debug "discard"): the local copy goes, the
    /// trust state stays, and the same signed artifact is downloaded and
    /// ACTIVATED again (the strict A4 assertion), never UpToDate.
    @Test fun discardLocalCopyKeepsTrustAndNextInstallActivates() {
        val s = FoxCoreStore(tmp.newFolder())
        val core = FoxTestElf.core("core-1")
        assertTrue(run(s, transport(5, core)) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        assertTrue(run(s, transport(5, core)) is FoxCorePipeline.Outcome.UpToDate)
        val trust = s.trustState()
        assertTrue(s.discardLocalCopy())
        assertNull(s.active()); assertNull(s.previous()); assertNull(s.pending())
        assertEquals(trust, FoxCoreStore(s.root).trustState())
        assertFalse(s.isRejected(FoxBytes.sha256(core)))
        val t = transport(5, core)
        assertTrue(run(s, t) is FoxCorePipeline.Outcome.Activated)
        assertEquals(1, t.downloads)
        assertFalse("nothing to discard", FoxCoreStore(tmp.newFolder()).discardLocalCopy())
    }

    /// State survives a process restart (a new FoxCoreStore over the same
    /// files = a new :fox / main process): active verifies, entries consistent.
    @Test fun stateAndActiveFileSurviveProcessRestart() {
        val root = tmp.newFolder()
        val s = FoxCoreStore(root)
        val core = FoxTestElf.core("core-1")
        assertTrue(run(s, transport(3, core)) is FoxCorePipeline.Outcome.Activated); s.markHealthy()
        val again = FoxCoreStore(root)
        assertEquals(s.active(), again.active())
        assertTrue(again.active()!!.healthy)
        assertNotNull(again.activeForLoad())
        assertTrue(again.verifyForLoad() is FoxCoreStore.LoadCheck.Ok)
        assertEquals(3L, again.trustState().minAcceptedSerial)
    }
}
