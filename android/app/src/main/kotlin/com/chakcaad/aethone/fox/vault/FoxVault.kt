package com.chakcaad.aethone.fox.vault

import java.io.Closeable
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.channels.FileChannel
import java.nio.channels.FileLock
import java.nio.channels.OverlappingFileLockException
import java.nio.charset.StandardCharsets

/// fsync of a directory after rename(2)/unlink(2), so the new directory
/// entry is durable. Android: [AndroidVaultIo.dirSync] (android.system.Os);
/// JVM tests: their own implementation.
fun interface VaultDirSync {
    @Throws(IOException::class)
    fun sync(dir: File)
}

/// Test hook: called at every durable step of a write. A test throws from
/// it to simulate a crash at exactly that point. Production passes null.
fun interface VaultFaults {
    fun at(point: Point)

    enum class Point {
        PENDING_TMP_SYNCED, PENDING_RENAMED,
        COMMITTED_TMP_SYNCED, COMMITTED_RENAMED,
        FLOOR_WRITTEN, PENDING_DELETED,
    }
}

/// The vault's observable condition. Never contains a token.
sealed class VaultState {
    /// No credential stored. [generationFloor] = highest generation ever
    /// committed in this directory (0 = never).
    data class Empty(val generationFloor: Long) : VaultState()

    /// A committed credential exists (read it with [FoxVault.read]).
    data class Ready(val generation: Long, val kind: StoredCredential.Kind, val coreSeq: Long, val coreInstance: Long) : VaultState()

    /// Stored data exists but cannot be trusted or decrypted. Nothing is
    /// wiped automatically: only [FoxVault.wipe] (explicit, user-confirmed
    /// recovery or sign-out) leaves this state. Writes are refused.
    data class RecoveryRequired(val reason: RecoveryReason) : VaultState()

    /// Keystore was busy; no decision taken, files untouched. Call
    /// [FoxVault.reload] later.
    object Unavailable : VaultState() {
        override fun toString() = "Unavailable"
    }
}

enum class RecoveryReason {
    /// GCM tag failed: tampered IV/ciphertext/AAD/header, or wrong key.
    AUTHENTICATION_FAILED,
    /// Structure broken: bad magic, truncated, wrong lengths, bad plaintext.
    CORRUPT,
    /// Written by a newer/unknown format version or another key slot.
    UNSUPPORTED_FORMAT,
    /// Keystore key permanently invalidated / unrecoverable.
    KEY_INVALIDATED,
    /// Keystore key gone while a record needs it.
    KEY_MISSING,
    /// Committed generation is below the persisted high-water mark (an old
    /// file was put back).
    ROLLBACK,
    /// A pending record whose generation is neither stale nor the next one.
    GENERATION_GAP,
}

/// Raised by writes the vault refuses. Message = reason only.
class VaultException(val reason: Reason, val recovery: RecoveryReason? = null) :
    Exception(if (recovery != null) "${reason.name}: ${recovery.name}" else reason.name) {
    enum class Reason { RECOVERY_REQUIRED, UNAVAILABLE, IO, STALE_TICKET, CLOSED }
}

/// Proof that a pending record (generation [generation]) is durably on disk;
/// hand it back to [FoxVault.commit]. Holds no secret.
class PendingTicket internal constructor(val generation: Long, internal val epoch: Long) {
    override fun toString() = "PendingTicket(generation=$generation)"
}

/// M4 A1 — the Fox credential vault (main process only).
///
/// Files in [dir] (production: `noBackupFilesDir/fox/vault`):
///  * `credential.vault`   committed record (RecordType.COMMITTED)
///  * `credential.pending` pending record of a rotation in progress
///  * `generation.floor`   plain decimal high-water mark of committed
///                         generations (not secret; survives [wipe])
///  * `vault.lock`         single-writer lock (FileLock)
///  * `*.tmp`              in-flight writes; deleted unread on open
///
/// Every file is replaced atomically: write `x.tmp` → flush → fsync(file) →
/// rename(2) over `x` → fsync(dir). A reader sees old or new, never torn.
///
/// Rotation protocol (see [beginRotation]/[commit]): write PENDING(gen+1),
/// then COMMITTED(gen+1), then floor, then delete PENDING. On open, a
/// leftover PENDING is resolved deterministically: gen ≤ committed → stale
/// (delete); gen = base+1 → roll forward (commit it); otherwise
/// RecoveryRequired(GENERATION_GAP).
///
/// Concurrency: every public method holds one monitor (thread-safe), and
/// [open] takes an exclusive FileLock on `vault.lock`, so a second instance
/// for the same directory — in this or another process — is refused
/// (single writer). [close] releases it ("restart" in tests).
class FoxVault private constructor(
    val dir: File,
    private val cipher: CredentialCipher,
    private val dirSync: VaultDirSync,
    private val clock: () -> Long,
    private val faults: VaultFaults?,
    private val lockFile: RandomAccessFile,
    private val lock: FileLock,
) : Closeable {
    companion object {
        const val COMMITTED_FILE = "credential.vault"
        const val PENDING_FILE = "credential.pending"
        const val FLOOR_FILE = "generation.floor"
        const val LOCK_FILE = "vault.lock"
        const val TMP_SUFFIX = ".tmp"

        /// Opens (and recovers) the vault. Throws [VaultBusyException] if
        /// another instance holds the directory.
        @Throws(IOException::class)
        fun open(
            dir: File,
            cipher: CredentialCipher,
            dirSync: VaultDirSync,
            clock: () -> Long = System::currentTimeMillis,
            faults: VaultFaults? = null,
        ): FoxVault {
            if (!dir.isDirectory && !dir.mkdirs() && !dir.isDirectory) throw IOException("vault dir not creatable")
            val raf = RandomAccessFile(File(dir, LOCK_FILE), "rw")
            val lock = try {
                raf.channel.tryLock()
            } catch (_: OverlappingFileLockException) {
                null
            } catch (e: IOException) {
                raf.close()
                throw e
            }
            if (lock == null) {
                raf.close()
                throw VaultBusyException()
            }
            val v = FoxVault(dir, cipher, dirSync, clock, faults, raf, lock)
            synchronized(v.monitor) { v.recoverLocked() }
            return v
        }
    }

    class VaultBusyException : IOException("vault directory is held by another instance")

    private val monitor = Any()
    private var closed = false
    private var state: VaultState = VaultState.Empty(0)
    private var floor = 0L
    /// Bumped on every state-changing event so tickets from before a
    /// reload/wipe/commit cannot be committed later.
    private var epoch = 0L
    private var outstanding: PendingTicket? = null

    private val committedFile get() = File(dir, COMMITTED_FILE)
    private val pendingFile get() = File(dir, PENDING_FILE)
    private val floorFile get() = File(dir, FLOOR_FILE)

    fun state(): VaultState = synchronized(monitor) { state }

    /// Re-runs startup recovery (after Unavailable, or to re-check files).
    fun reload(): VaultState = synchronized(monitor) {
        checkOpen()
        recoverLocked()
        state
    }

    /// The committed credential, freshly decrypted and verified. Null when
    /// empty. Throws [VaultException] in RecoveryRequired/Unavailable.
    fun read(): StoredCredential? = synchronized(monitor) {
        checkOpen()
        if (state is VaultState.Unavailable) recoverLocked()
        when (val s = state) {
            is VaultState.Empty -> null
            is VaultState.RecoveryRequired -> throw VaultException(VaultException.Reason.RECOVERY_REQUIRED, s.reason)
            is VaultState.Unavailable -> throw VaultException(VaultException.Reason.UNAVAILABLE)
            is VaultState.Ready -> when (val r = readRecord(committedFile, RecordType.COMMITTED)) {
                is Read.Ok -> {
                    if (r.record.generation != s.generation) {
                        // file changed under us: only possible by an outside writer
                        epoch++
                        state = VaultState.RecoveryRequired(RecoveryReason.ROLLBACK)
                        throw VaultException(VaultException.Reason.RECOVERY_REQUIRED, RecoveryReason.ROLLBACK)
                    }
                    r.record.credential
                }
                Read.Absent -> {
                    epoch++
                    state = VaultState.RecoveryRequired(RecoveryReason.CORRUPT)
                    throw VaultException(VaultException.Reason.RECOVERY_REQUIRED, RecoveryReason.CORRUPT)
                }
                is Read.Fail -> {
                    if (r.reason != null) {
                        epoch++
                        state = VaultState.RecoveryRequired(r.reason)
                        throw VaultException(VaultException.Reason.RECOVERY_REQUIRED, r.reason)
                    }
                    throw VaultException(VaultException.Reason.UNAVAILABLE)
                }
            }
        }
    }

    /// Step 1 of a rotation/store: durably writes PENDING with generation
    /// base+1 (base = max(committed, floor)). Replaces an earlier,
    /// uncommitted pending record. The committed record is untouched.
    fun beginRotation(credential: StoredCredential): PendingTicket = synchronized(monitor) {
        checkOpen()
        if (state is VaultState.Unavailable) recoverLocked()
        writableBase()
        val gen = baseGeneration() + 1
        val bytes = encodeOrThrow(RecordType.PENDING, gen, credential)
        try {
            atomicWrite(pendingFile, bytes, VaultFaults.Point.PENDING_TMP_SYNCED, VaultFaults.Point.PENDING_RENAMED)
        } catch (e: IOException) {
            throw VaultException(VaultException.Reason.IO)
        }
        epoch++
        PendingTicket(gen, epoch).also { outstanding = it }
    }

    /// Step 2: re-seals the pending credential as COMMITTED (same
    /// generation), advances the floor and deletes PENDING. Returns the new
    /// state (Ready). After a crash between steps, [open] finishes the job.
    fun commit(ticket: PendingTicket): VaultState = synchronized(monitor) {
        checkOpen()
        if (outstanding !== ticket || ticket.epoch != epoch) throw VaultException(VaultException.Reason.STALE_TICKET)
        writableBase()
        val pending = when (val r = readRecord(pendingFile, RecordType.PENDING)) {
            is Read.Ok -> r.record
            Read.Absent -> throw VaultException(VaultException.Reason.STALE_TICKET)
            is Read.Fail -> {
                if (r.reason != null) {
                    epoch++
                    state = VaultState.RecoveryRequired(r.reason)
                    throw VaultException(VaultException.Reason.RECOVERY_REQUIRED, r.reason)
                }
                throw VaultException(VaultException.Reason.UNAVAILABLE)
            }
        }
        if (pending.generation != ticket.generation) throw VaultException(VaultException.Reason.STALE_TICKET)
        try {
            commitLocked(pending)
        } catch (e: IOException) {
            throw VaultException(VaultException.Reason.IO)
        }
        outstanding = null
        state
    }

    /// begin + commit in one call (first sign-in, reseal).
    fun store(credential: StoredCredential): VaultState = synchronized(monitor) { commit(beginRotation(credential)) }

    /// Explicit wipe — sign-out, or the user confirming recovery. Deletes
    /// records and temp files, destroys the key (crypto-shred), keeps the
    /// generation floor so generations stay monotonic. The only way out of
    /// RecoveryRequired.
    fun wipe(): VaultState = synchronized(monitor) {
        checkOpen()
        val keepFloor = maxOf(floor, (state as? VaultState.Ready)?.generation ?: 0)
        dir.listFiles()?.filter { it.name.endsWith(TMP_SUFFIX) }?.forEach { it.delete() }
        pendingFile.delete()
        committedFile.delete()
        epoch++
        outstanding = null
        floor = keepFloor
        state = VaultState.Empty(keepFloor)
        try {
            cipher.destroyKey()
        } catch (_: CipherFailure) {
            // Records are already gone; a key that survives this attempt is
            // reused by the next seal (it protects nothing any more).
        }
        try {
            atomicWrite(floorFile, keepFloor.toString().toByteArray(StandardCharsets.US_ASCII), null, null)
            dirSync.sync(dir)
        } catch (_: IOException) {
            throw VaultException(VaultException.Reason.IO)
        }
        state
    }

    override fun close() {
        synchronized(monitor) {
            if (closed) return
            closed = true
            try {
                lock.release()
            } catch (_: IOException) {
            }
            lockFile.close()
        }
    }

    override fun toString() = "FoxVault(state=${synchronized(monitor) { state }})"

    // ---- internals (monitor held) ----

    private fun checkOpen() {
        if (closed) throw VaultException(VaultException.Reason.CLOSED)
    }

    private fun writableBase() {
        when (val s = state) {
            is VaultState.RecoveryRequired -> throw VaultException(VaultException.Reason.RECOVERY_REQUIRED, s.reason)
            is VaultState.Unavailable -> throw VaultException(VaultException.Reason.UNAVAILABLE)
            else -> Unit
        }
    }

    private fun baseGeneration(): Long = maxOf(floor, (state as? VaultState.Ready)?.generation ?: 0)

    private fun encodeOrThrow(type: RecordType, gen: Long, c: StoredCredential): ByteArray {
        // A new key may be created only if no committed record depends on
        // the current one (state Empty). Ready + missing key ⇒ KEY_MISSING.
        val mayCreate = state is VaultState.Empty && !committedFile.exists()
        return try {
            VaultRecordFormat.encode(cipher, type, gen, clock(), c, mayCreate)
        } catch (e: CipherFailure) {
            if (e.deterministic) {
                val reason = recoveryOf(e)
                epoch++
                state = VaultState.RecoveryRequired(reason)
                throw VaultException(VaultException.Reason.RECOVERY_REQUIRED, reason)
            }
            throw VaultException(VaultException.Reason.UNAVAILABLE)
        }
    }

    private sealed class Read {
        object Absent : Read()
        class Ok(val record: VaultRecord) : Read()
        /// reason == null ⇒ transient (keystore busy / I/O read error).
        class Fail(val reason: RecoveryReason?) : Read()
    }

    private fun recoveryOf(e: CipherFailure): RecoveryReason = when (e.kind) {
        CipherFailure.Kind.AUTH_FAILED -> RecoveryReason.AUTHENTICATION_FAILED
        CipherFailure.Kind.KEY_INVALIDATED -> RecoveryReason.KEY_INVALIDATED
        CipherFailure.Kind.KEY_MISSING -> RecoveryReason.KEY_MISSING
        CipherFailure.Kind.TRANSIENT -> error("transient is not a recovery reason")
    }

    private fun readRecord(f: File, type: RecordType): Read {
        if (!f.exists()) return Read.Absent
        val bytes = try {
            if (f.length() > VaultRecordFormat.MAX_FILE_BYTES) return Read.Fail(RecoveryReason.CORRUPT)
            f.readBytes()
        } catch (_: IOException) {
            return Read.Fail(null)
        }
        return try {
            Read.Ok(VaultRecordFormat.decode(cipher, type, bytes))
        } catch (e: VaultRecordFormat.FormatException) {
            Read.Fail(
                when (e.problem) {
                    VaultRecordFormat.Problem.UNSUPPORTED_VERSION, VaultRecordFormat.Problem.KEY_ID_MISMATCH -> RecoveryReason.UNSUPPORTED_FORMAT
                    else -> RecoveryReason.CORRUPT
                },
            )
        } catch (e: CipherFailure) {
            Read.Fail(if (e.deterministic) recoveryOf(e) else null)
        } finally {
            bytes.fill(0)
        }
    }

    private fun readFloor(): Long {
        if (!floorFile.exists()) return 0
        return try {
            floorFile.readText(StandardCharsets.US_ASCII).trim().toLongOrNull()?.takeIf { it >= 0 } ?: 0
        } catch (_: IOException) {
            0
        }
    }

    @Throws(IOException::class)
    private fun writeFloor(value: Long) {
        if (value == floor && floorFile.exists()) return
        atomicWrite(floorFile, value.toString().toByteArray(StandardCharsets.US_ASCII), null, null)
        floor = value
    }

    @Throws(IOException::class)
    private fun atomicWrite(target: File, bytes: ByteArray, synced: VaultFaults.Point?, renamed: VaultFaults.Point?) {
        val tmp = File(dir, target.name + TMP_SUFFIX)
        FileOutputStream(tmp).use { out ->
            out.write(bytes)
            out.flush()
            out.fd.sync()
        }
        synced?.let { faults?.at(it) }
        if (!tmp.renameTo(target)) {
            tmp.delete()
            throw IOException("rename failed")
        }
        renamed?.let { faults?.at(it) }
        dirSync.sync(dir)
    }

    @Throws(IOException::class)
    private fun commitLocked(pending: VaultRecord) {
        val bytes = encodeOrThrow(RecordType.COMMITTED, pending.generation, pending.credential)
        atomicWrite(committedFile, bytes, VaultFaults.Point.COMMITTED_TMP_SYNCED, VaultFaults.Point.COMMITTED_RENAMED)
        writeFloor(maxOf(floor, pending.generation))
        faults?.at(VaultFaults.Point.FLOOR_WRITTEN)
        pendingFile.delete()
        dirSync.sync(dir)
        faults?.at(VaultFaults.Point.PENDING_DELETED)
        epoch++
        val c = pending.credential
        state = VaultState.Ready(pending.generation, c.kind, c.coreSeq, c.coreInstance)
    }

    /// Deterministic startup recovery; the single source of [state].
    private fun recoverLocked() {
        epoch++
        outstanding = null
        dir.listFiles()?.filter { it.name.endsWith(TMP_SUFFIX) }?.forEach { it.delete() }
        floor = readFloor()

        val committed = readRecord(committedFile, RecordType.COMMITTED)
        val pending = readRecord(pendingFile, RecordType.PENDING)
        for (r in listOf(committed, pending)) if (r is Read.Fail && r.reason == null) {
            state = VaultState.Unavailable
            return
        }
        (committed as? Read.Fail)?.let { state = VaultState.RecoveryRequired(it.reason!!); return }
        (pending as? Read.Fail)?.let { state = VaultState.RecoveryRequired(it.reason!!); return }

        val c = (committed as? Read.Ok)?.record
        if (c != null && c.generation < floor) {
            state = VaultState.RecoveryRequired(RecoveryReason.ROLLBACK)
            return
        }
        state = if (c != null) VaultState.Ready(c.generation, c.credential.kind, c.credential.coreSeq, c.credential.coreInstance) else VaultState.Empty(floor)

        val p = (pending as? Read.Ok)?.record
        try {
            if (p != null) {
                val cGen = c?.generation ?: 0
                when {
                    p.generation <= cGen -> { // commit finished, delete did not
                        pendingFile.delete()
                        dirSync.sync(dir)
                    }
                    p.generation == maxOf(cGen, floor) + 1 -> commitLocked(p) // roll forward
                    else -> {
                        state = VaultState.RecoveryRequired(RecoveryReason.GENERATION_GAP)
                        return
                    }
                }
            }
            val top = (state as? VaultState.Ready)?.generation ?: 0
            if (top > floor) writeFloor(top)
            if (state is VaultState.Empty) state = VaultState.Empty(floor)
        } catch (e: VaultException) {
            // encodeOrThrow already set RecoveryRequired; Unavailable otherwise
            if (e.reason == VaultException.Reason.UNAVAILABLE) state = VaultState.Unavailable
        } catch (_: IOException) {
            state = VaultState.Unavailable
        }
    }
}
