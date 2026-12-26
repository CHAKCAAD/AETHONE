package com.chakcaad.aethone.fox.vault

import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.charset.StandardCharsets
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicReference

/// M4 A1 — FoxVault: format, AEAD binding, atomic writes, crash recovery,
/// generation persistence, recovery-required (never silent reset),
/// single-writer + thread safety, redaction. Pure JVM (fake cipher, temp dirs).
class FoxVaultTest {
    @get:Rule
    val tmp = TemporaryFolder()

    private lateinit var dir: File
    private lateinit var cipher: FakeCredentialCipher
    private lateinit var sync: CountingDirSync
    private val opened = mutableListOf<FoxVault>()

    @Before
    fun setUp() {
        dir = File(tmp.root, "fox/vault")
        cipher = FakeCredentialCipher()
        sync = CountingDirSync()
    }

    @After
    fun tearDown() {
        opened.forEach { it.close() }
    }

    private fun open(c: CredentialCipher = cipher, faults: VaultFaults? = null, clock: () -> Long = { 1_798_300_000_000L }): FoxVault =
        FoxVault.open(dir, c, sync, clock, faults).also { opened += it }

    private fun restart(v: FoxVault, c: CredentialCipher = cipher, faults: VaultFaults? = null): FoxVault {
        v.close()
        return open(c, faults)
    }

    private val committed get() = File(dir, FoxVault.COMMITTED_FILE)
    private val pending get() = File(dir, FoxVault.PENDING_FILE)
    private val floorFile get() = File(dir, FoxVault.FLOOR_FILE)

    private fun names() = dir.listFiles()!!.map { it.name }.toSet()

    private fun recovery(v: FoxVault) = (v.state() as? VaultState.RecoveryRequired)?.reason

    private fun assertRefusesWrites(v: FoxVault) {
        try {
            v.store(refresh(99))
            fail("write accepted in ${v.state()}")
        } catch (e: VaultException) {
            assertEquals(VaultException.Reason.RECOVERY_REQUIRED, e.reason)
        }
    }

    // ---------- round trip & format ----------

    @Test
    fun emptyVault_readsNull_andCreatesNoKey() {
        val v = open()
        assertEquals(VaultState.Empty(0), v.state())
        assertNull(v.read())
        assertEquals(0, cipher.keysCreated)
    }

    @Test
    fun roundTrip_refresh_and_session() {
        val v = open()
        val c = StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(1), 3, -4711)
        assertEquals(VaultState.Ready(1, StoredCredential.Kind.REFRESH, 3, -4711), v.store(c))
        assertEquals(c, v.read())
        assertEquals(1, cipher.keysCreated)
        val s = StoredCredential(StoredCredential.Kind.SESSION, Tokens.session(1))
        v.store(s)
        assertEquals(s, v.read())
        assertEquals("first seal created the key; later seals reuse it", 1, cipher.keysCreated)
        assertEquals(setOf(FoxVault.COMMITTED_FILE, FoxVault.FLOOR_FILE, FoxVault.LOCK_FILE), names())
    }

    @Test
    fun fileLayout_headerIsBound_tokenNeverOnDiskInClear() {
        val v = open()
        v.store(refresh(1))
        v.store(refresh(2))
        val b = committed.readBytes()
        assertArrayEquals("AFV1".toByteArray(), b.copyOfRange(0, 4))
        assertEquals(VaultRecordFormat.VERSION, b[4].toInt())
        assertEquals(RecordType.COMMITTED.code, b[5].toInt())
        assertEquals(cipher.keyId, b[6].toInt())
        assertEquals(12, b[7].toInt())
        assertEquals(2L, java.nio.ByteBuffer.wrap(b, 8, 8).long)
        val text = String(b, StandardCharsets.ISO_8859_1)
        assertFalse(text.contains(Tokens.refresh(2)))
        assertFalse(text.contains("TEST-refresh"))
        // fresh random IV per seal (pending + committed per store => 4 seals)
        assertEquals(4, cipher.ivs.size)
        assertEquals(4, cipher.ivs.map { it.toList() }.toSet().size)
        assertTrue(cipher.ivs.all { it.size == 12 })
    }

    // ---------- wrong key / tamper / corruption ----------

    @Test
    fun wrongKey_isRecoveryRequired_dataKept() {
        open().store(refresh(1))
        opened.forEach { it.close() }
        val before = committed.readBytes()
        val other = FakeCredentialCipher(startWithKey = true)
        val v = open(other)
        assertEquals(RecoveryReason.AUTHENTICATION_FAILED, recovery(v))
        assertArrayEquals("nothing wiped", before, committed.readBytes())
        assertEquals(0, other.keysDestroyed)
        try {
            v.read(); fail()
        } catch (e: VaultException) {
            assertEquals(VaultException.Reason.RECOVERY_REQUIRED, e.reason)
        }
        assertRefusesWrites(v)
    }

    private fun tamperAndReopen(offset: (ByteArray) -> Int, newValue: ((Byte) -> Byte)? = null): FoxVault {
        val v = open()
        v.store(refresh(1))
        v.close()
        val b = committed.readBytes()
        val i = offset(b)
        b[i] = newValue?.invoke(b[i]) ?: (b[i].toInt() xor 0x01).toByte()
        committed.writeBytes(b)
        return open()
    }

    @Test
    fun tamper_ciphertext_and_tag() {
        assertEquals(RecoveryReason.AUTHENTICATION_FAILED, recovery(tamperAndReopen({ VaultRecordFormat.PREFIX_BYTES + 3 })))
        opened.forEach { it.close() }; opened.clear(); dir.deleteRecursively()
        assertEquals(RecoveryReason.AUTHENTICATION_FAILED, recovery(tamperAndReopen({ it.size - 1 })))
    }

    @Test
    fun tamper_iv() {
        assertEquals(RecoveryReason.AUTHENTICATION_FAILED, recovery(tamperAndReopen({ VaultRecordFormat.HEADER_BYTES + 5 })))
    }

    @Test
    fun tamper_aad_generation() {
        // generation is AAD: a swapped generation fails the tag
        assertEquals(RecoveryReason.AUTHENTICATION_FAILED, recovery(tamperAndReopen({ 15 }, { (it + 1).toByte() })))
    }

    @Test
    fun tamper_aad_recordType() {
        // committed relabelled as pending → refused by type before decrypt
        assertEquals(RecoveryReason.CORRUPT, recovery(tamperAndReopen({ 5 }, { RecordType.PENDING.code.toByte() })))
    }

    @Test
    fun tamper_version_and_keyId_are_unsupported() {
        assertEquals(RecoveryReason.UNSUPPORTED_FORMAT, recovery(tamperAndReopen({ 4 }, { 2 })))
        opened.forEach { it.close() }; opened.clear(); dir.deleteRecursively()
        assertEquals(RecoveryReason.UNSUPPORTED_FORMAT, recovery(tamperAndReopen({ 6 }, { 9 })))
    }

    @Test
    fun tamper_magic_isCorrupt() {
        assertEquals(RecoveryReason.CORRUPT, recovery(tamperAndReopen({ 0 })))
    }

    @Test
    fun aadBinding_atFormatLevel_headerMismatchFailsTag() {
        // re-sign nothing: decode a record whose header bytes differ from the AAD it was sealed with
        val c = FakeCredentialCipher(startWithKey = true)
        val good = VaultRecordFormat.encode(c, RecordType.COMMITTED, 7, 1, refresh(1), false)
        assertEquals(7, VaultRecordFormat.decode(c, RecordType.COMMITTED, good).generation)
        val bad = good.copyOf().also { java.nio.ByteBuffer.wrap(it).putLong(8, 8) }
        try {
            VaultRecordFormat.decode(c, RecordType.COMMITTED, bad); fail()
        } catch (e: CipherFailure) {
            assertEquals(CipherFailure.Kind.AUTH_FAILED, e.kind)
        }
        // a pending record is never accepted as committed (type check), even untouched
        val p = VaultRecordFormat.encode(c, RecordType.PENDING, 7, 1, refresh(1), false)
        try {
            VaultRecordFormat.decode(c, RecordType.COMMITTED, p); fail()
        } catch (e: VaultRecordFormat.FormatException) {
            assertEquals(VaultRecordFormat.Problem.WRONG_RECORD_TYPE, e.problem)
        }
    }

    @Test
    fun pendingRenamedToCommitted_isRefused() {
        val v = open()
        v.store(refresh(1))
        v.close()
        val c2 = cipher
        val p = VaultRecordFormat.encode(c2, RecordType.PENDING, 1, 1, refresh(5), false)
        committed.writeBytes(p)
        assertEquals(RecoveryReason.CORRUPT, recovery(open()))
    }

    @Test
    fun corruptFiles_truncated_garbage_empty_oversized() {
        val cases = listOf<(ByteArray) -> ByteArray>(
            { it.copyOf(it.size - 5) }, // truncated tag
            { it.copyOf(20) }, // truncated header+iv
            { ByteArray(0) },
            { "not a vault at all, just text............................................".toByteArray() },
            { ByteArray(VaultRecordFormat.MAX_FILE_BYTES + 1) },
            { it + byteArrayOf(0) }, // trailing byte → length mismatch
        )
        for ((i, mutate) in cases.withIndex()) {
            opened.forEach { it.close() }; opened.clear(); dir.deleteRecursively()
            val v = open()
            v.store(refresh(1))
            v.close()
            committed.writeBytes(mutate(committed.readBytes()))
            val r = open()
            assertEquals("case $i", RecoveryReason.CORRUPT, recovery(r))
            assertRefusesWrites(r)
        }
    }

    // ---------- atomic replace & interrupted writes ----------

    @Test
    fun atomicReplace_noLeftovers_dirSynced() {
        val v = open()
        v.store(refresh(1))
        val s0 = sync.count
        v.store(refresh(2))
        assertEquals(Tokens.refresh(2), v.read()!!.token)
        assertEquals(setOf(FoxVault.COMMITTED_FILE, FoxVault.FLOOR_FILE, FoxVault.LOCK_FILE), names())
        assertTrue("directory fsynced after renames/unlink", sync.count - s0 >= 3)
        assertEquals("2", floorFile.readText())
    }

    @Test
    fun interruptedWrite_atEveryPoint_recoversDeterministically() {
        // expected (generation, token) after restart, for a crash during the 2nd store
        val expected = mapOf(
            VaultFaults.Point.PENDING_TMP_SYNCED to (1L to 1), // pending never landed: old credential
            VaultFaults.Point.PENDING_RENAMED to (2L to 2), // pending landed: roll forward
            VaultFaults.Point.COMMITTED_TMP_SYNCED to (2L to 2), // committed.tmp discarded, roll forward
            VaultFaults.Point.COMMITTED_RENAMED to (2L to 2), // committed landed, stale pending deleted
            VaultFaults.Point.FLOOR_WRITTEN to (2L to 2),
            VaultFaults.Point.PENDING_DELETED to (2L to 2),
        )
        for ((point, exp) in expected) {
            opened.forEach { it.close() }; opened.clear(); dir.deleteRecursively()
            var armed = false
            val v = open(faults = { p -> if (armed && p == point) throw SimulatedCrash(p) })
            v.store(refresh(1))
            armed = true
            try {
                v.store(refresh(2)); fail("no crash at $point")
            } catch (_: SimulatedCrash) {
            }
            val r = restart(v)
            assertEquals("$point", VaultState.Ready(exp.first, StoredCredential.Kind.REFRESH, -1, 0), r.state())
            assertEquals("$point", Tokens.refresh(exp.second), r.read()!!.token)
            assertEquals("$point leftovers", setOf(FoxVault.COMMITTED_FILE, FoxVault.FLOOR_FILE, FoxVault.LOCK_FILE), names())
            assertEquals("$point floor", exp.first.toString(), floorFile.readText())
            // and it keeps working, monotonic
            assertEquals(exp.first + 1, (r.store(refresh(3)) as VaultState.Ready).generation)
        }
    }

    @Test
    fun interruptedFirstStore_rollsForwardFromNothing() {
        val v = open(faults = { p -> if (p == VaultFaults.Point.PENDING_RENAMED) throw SimulatedCrash(p) })
        try {
            v.store(refresh(1)); fail()
        } catch (_: SimulatedCrash) {
        }
        val r = restart(v)
        assertEquals(1L, (r.state() as VaultState.Ready).generation)
        assertEquals(Tokens.refresh(1), r.read()!!.token)
    }

    @Test
    fun leftoverTempFiles_areDeletedUnread() {
        val v = open()
        v.store(refresh(1))
        v.close()
        File(dir, FoxVault.COMMITTED_FILE + FoxVault.TMP_SUFFIX).writeText("half-written garbage")
        File(dir, FoxVault.PENDING_FILE + FoxVault.TMP_SUFFIX).writeBytes(ByteArray(3))
        File(dir, FoxVault.FLOOR_FILE + FoxVault.TMP_SUFFIX).writeText("999")
        val r = open()
        assertEquals(1L, (r.state() as VaultState.Ready).generation)
        assertEquals(setOf(FoxVault.COMMITTED_FILE, FoxVault.FLOOR_FILE, FoxVault.LOCK_FILE), names())
    }

    @Test
    fun stalePending_isDeleted_gapIsRecovery() {
        val v = open()
        v.store(refresh(1))
        v.store(refresh(2))
        v.close()
        pending.writeBytes(VaultRecordFormat.encode(cipher, RecordType.PENDING, 1, 1, refresh(7), false))
        val r = open()
        assertEquals(2L, (r.state() as VaultState.Ready).generation)
        assertEquals(Tokens.refresh(2), r.read()!!.token)
        assertFalse(pending.exists())
        r.close()
        pending.writeBytes(VaultRecordFormat.encode(cipher, RecordType.PENDING, 5, 1, refresh(7), false))
        val g = open()
        assertEquals(RecoveryReason.GENERATION_GAP, recovery(g))
        assertTrue("gap does not delete anything", pending.exists() && committed.exists())
    }

    @Test
    fun corruptPending_isRecovery_committedKept() {
        val v = open()
        v.store(refresh(1))
        v.close()
        pending.writeBytes(ByteArray(80) { 7 })
        val r = open()
        assertEquals(RecoveryReason.CORRUPT, recovery(r))
        assertTrue(committed.exists() && pending.exists())
    }

    // ---------- generation persistence & rollback ----------

    @Test
    fun generation_persistsAcrossRestart_andIsIndependentOfCoreSeq() {
        var v = open()
        v.store(refresh(1, seq = 1, inst = 100))
        v.store(refresh(2, seq = 2, inst = 100))
        v = restart(v)
        assertEquals(VaultState.Ready(2, StoredCredential.Kind.REFRESH, 2, 100), v.state())
        // a new :fox instance restarts seq at 1 — the vault generation still grows
        assertEquals(VaultState.Ready(3, StoredCredential.Kind.REFRESH, 1, 200), v.store(refresh(3, seq = 1, inst = 200)))
        v = restart(v)
        assertEquals(3L, (v.state() as VaultState.Ready).generation)
    }

    @Test
    fun rollback_oldFilePutBack_isRecovery() {
        val v = open()
        v.store(refresh(1))
        val gen1 = committed.readBytes()
        v.store(refresh(2))
        v.close()
        committed.writeBytes(gen1)
        assertEquals(RecoveryReason.ROLLBACK, recovery(open()))
    }

    @Test
    fun wipe_keepsGenerationMonotonic_andShredsKey() {
        val v = open()
        repeat(3) { v.store(refresh(it)) }
        assertEquals(VaultState.Empty(3), v.wipe())
        assertEquals(1, cipher.keysDestroyed)
        assertFalse(committed.exists())
        assertNull(v.read())
        assertEquals(4L, (v.store(refresh(9)) as VaultState.Ready).generation)
        assertEquals(2, cipher.keysCreated)
        val r = restart(v)
        assertEquals(4L, (r.state() as VaultState.Ready).generation)
    }

    // ---------- key loss: RecoveryRequired, never silent reset ----------

    @Test
    fun keyInvalidated_isRecovery_untilExplicitWipe() {
        val v = open()
        v.store(refresh(1))
        v.close()
        val before = committed.readBytes()
        cipher.failOpen = CipherFailure.Kind.KEY_INVALIDATED
        val r = open()
        assertEquals(RecoveryReason.KEY_INVALIDATED, recovery(r))
        assertArrayEquals(before, committed.readBytes())
        assertEquals("no silent key reset", 0, cipher.keysDestroyed)
        assertEquals(1, cipher.keysCreated)
        assertRefusesWrites(r)
        // reload does not "heal" it either
        assertEquals(RecoveryReason.KEY_INVALIDATED, (r.reload() as VaultState.RecoveryRequired).reason)
        // explicit, user-confirmed wipe is the only exit
        cipher.failOpen = null
        assertEquals(VaultState.Empty(1), r.wipe())
        assertEquals(2L, (r.store(refresh(2)) as VaultState.Ready).generation)
    }

    @Test
    fun keyMissing_withData_isRecovery_andNoKeyIsCreated() {
        val v = open()
        v.store(refresh(1))
        v.close()
        cipher.key = null // keystore reset / restored to another device
        val r = open()
        assertEquals(RecoveryReason.KEY_MISSING, recovery(r))
        assertRefusesWrites(r)
        assertEquals(1, cipher.keysCreated)
    }

    @Test
    fun keyMissingAtSeal_whileReady_isRecovery_notNewKey() {
        val v = open()
        v.store(refresh(1))
        cipher.key = null // vanished at runtime
        try {
            v.store(refresh(2)); fail()
        } catch (e: VaultException) {
            assertEquals(RecoveryReason.KEY_MISSING, e.recovery)
        }
        assertEquals(RecoveryReason.KEY_MISSING, recovery(v))
        assertEquals(1, cipher.keysCreated)
    }

    @Test
    fun transientKeystoreError_isUnavailable_filesUntouched_thenHeals() {
        val v = open()
        v.store(refresh(1))
        v.close()
        val before = committed.readBytes()
        cipher.failOpen = CipherFailure.Kind.TRANSIENT
        val r = open()
        assertEquals(VaultState.Unavailable, r.state())
        assertArrayEquals(before, committed.readBytes())
        try {
            r.store(refresh(2)); fail()
        } catch (e: VaultException) {
            assertEquals(VaultException.Reason.UNAVAILABLE, e.reason)
        }
        cipher.failOpen = null
        assertEquals(Tokens.refresh(1), r.read()!!.token) // read() re-runs recovery
        assertEquals(1L, (r.state() as VaultState.Ready).generation)
    }

    @Test
    fun transientSealError_keepsOldRecord() {
        val v = open()
        v.store(refresh(1))
        cipher.failSeal = CipherFailure.Kind.TRANSIENT
        try {
            v.store(refresh(2)); fail()
        } catch (e: VaultException) {
            assertEquals(VaultException.Reason.UNAVAILABLE, e.reason)
        }
        cipher.failSeal = null
        assertEquals(Tokens.refresh(1), v.read()!!.token)
        assertEquals(1L, (v.state() as VaultState.Ready).generation)
    }

    // ---------- tickets, single writer, concurrency ----------

    @Test
    fun staleTicket_isRefused() {
        val v = open()
        val t1 = v.beginRotation(refresh(1))
        val t2 = v.beginRotation(refresh(2))
        assertEquals(1L, t1.generation)
        assertEquals(1L, t2.generation)
        try {
            v.commit(t1); fail()
        } catch (e: VaultException) {
            assertEquals(VaultException.Reason.STALE_TICKET, e.reason)
        }
        v.commit(t2)
        assertEquals(Tokens.refresh(2), v.read()!!.token)
        try {
            v.commit(t2); fail("double commit")
        } catch (e: VaultException) {
            assertEquals(VaultException.Reason.STALE_TICKET, e.reason)
        }
    }

    @Test
    fun singleWriter_secondInstanceRefused_untilClose() {
        val v = open()
        try {
            FoxVault.open(dir, cipher, sync); fail()
        } catch (_: FoxVault.VaultBusyException) {
        }
        v.close()
        try {
            v.read(); fail()
        } catch (e: VaultException) {
            assertEquals(VaultException.Reason.CLOSED, e.reason)
        }
        assertNotNull(open())
    }

    @Test
    fun concurrentWriters_serialized_generationsExact() {
        val v = open()
        val threads = 8
        val per = 25
        val start = CountDownLatch(1)
        val err = AtomicReference<Throwable?>()
        val gens = Collections.synchronizedList(mutableListOf<Long>())
        val ts = (0 until threads).map { t ->
            Thread {
                try {
                    start.await()
                    repeat(per) { i ->
                        gens += (v.store(refresh(t * 1000 + i, seq = i.toLong(), inst = t.toLong())) as VaultState.Ready).generation
                        assertNotNull(v.read())
                    }
                } catch (e: Throwable) {
                    err.compareAndSet(null, e)
                }
            }.also { it.start() }
        }
        start.countDown()
        ts.forEach { it.join() }
        err.get()?.let { throw it }
        assertEquals((1L..(threads * per).toLong()).toList(), gens.sorted())
        val r = restart(v)
        assertEquals((threads * per).toLong(), (r.state() as VaultState.Ready).generation)
        assertEquals(setOf(FoxVault.COMMITTED_FILE, FoxVault.FLOOR_FILE, FoxVault.LOCK_FILE), names())
    }

    // ---------- redaction ----------

    @Test
    fun nothingPrintsTheToken() {
        val v = open()
        val c = refresh(1, 2, 3)
        v.store(c)
        val t = v.beginRotation(refresh(2))
        val rec = VaultRecordFormat.decode(cipher, RecordType.COMMITTED, committed.readBytes())
        val texts = listOf(c.toString(), v.toString(), t.toString(), rec.toString(), v.state().toString(), v.read().toString(), cipher.toString())
        for (s in texts) {
            assertFalse(s, s.contains("TEST-refresh"))
            assertFalse(s, s.contains("0123456789abcdef"))
        }
        assertTrue(c.toString().contains("<redacted>"))
        val e = VaultException(VaultException.Reason.RECOVERY_REQUIRED, RecoveryReason.CORRUPT)
        assertEquals("RECOVERY_REQUIRED: CORRUPT", e.message)
        try {
            StoredCredential(StoredCredential.Kind.REFRESH, "short secret")
            fail()
        } catch (x: IllegalArgumentException) {
            assertFalse(x.message!!.contains("short secret"))
        }
    }
}
