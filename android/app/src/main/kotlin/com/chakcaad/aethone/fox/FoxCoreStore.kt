package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.SecureRandom

/// One installed core version.
data class FoxCoreEntry(
    val serial: Long,
    val version: String,
    val abi: String,
    val sha256: String,
    val size: Long,
    val coreApi: Int,
    /// Relative to the store root: "cores/<serial>-<sha8>/<abi>/libfoxcore.so".
    val relPath: String,
    val healthy: Boolean,
) {
    fun toMap(): Map<String, Any?> = linkedMapOf(
        "serial" to serial, "version" to version, "abi" to abi, "sha256" to sha256, "size" to size,
        "core_api" to coreApi.toLong(), "path" to relPath, "healthy" to healthy,
    )

    companion object {
        fun of(m: Map<*, *>): FoxCoreEntry = FoxCoreEntry(
            m["serial"] as Long, m["version"] as String, m["abi"] as String, m["sha256"] as String,
            m["size"] as Long, (m["core_api"] as Long).toInt(), m["path"] as String, m["healthy"] as Boolean,
        )
    }
}

/// Why the store refused something. [failure] is the policy class (null =
/// refusal by an earlier decision: already rejected / quarantined).
class FoxStoreException(val kind: Kind, val failure: FoxFailure?, msg: String) : IOException(msg) {
    enum class Kind { REJECTED, QUARANTINED, SIZE, INTEGRITY, ABI_MISMATCH, ELF_INVALID, PATH, IO }
}

/// Versioned, app-private store of downloaded Fox cores.
///
/// Layout (root = `noBackupFilesDir/fox` on Android, a temp dir in tests):
/// ```
/// state.json                                   schema 2 (see [State])
/// staging/<serial>-<abi>.part                  resumable downloads (FoxCoreDownloader)
/// cores/.tmp-<rand>/                           install in progress (deleted on cleanup)
/// cores/<serial>-<sha8>/<abi>/libfoxcore.so    0444 file, 0500 dirs, one dir per version
/// ```
/// Install chain ([install]), every step before anything becomes loadable:
///  manifest signature verified by the caller (FoxCorePipeline) →
///  part path is inside staging/, no symlink → size cap + exact size →
///  SHA-256 == signed → ELF/ABI check ([FoxElf]) → rename into a private
///  temp dir → chmod file 0444 (read-only: Android 17 "Safer Native DCL",
///  targetSdk 37+) → atomic directory rename into cores/<id> → dirs 0500 →
///  state.json (pending). The writer (downloader) has closed its handle
///  before [install] is called; the store never opens the core for writing.
///
/// Load chain ([activeForLoad] / [verifyForLoad], called by :fox right
/// before System.load): path shape → canonical path == absolute path (no
/// symlink anywhere) → inside cores/ → regular file → read-only (re-applied,
/// then required) → exact size → SHA-256 → ELF/ABI. Any mismatch ⇒ never
/// returned.
///
/// Lifecycle rules:
/// * [install] only STAGES (pending). [activate] promotes pending → active and
///   refuses while a Fox session is connected (applied after disconnect; the
///   caller then restarts :fox, because a loaded Go core is never replaced
///   in-process).
/// * The previous HEALTHY version is kept until the new one is healthy and
///   stays the rollback target.
/// * Failures go through [FoxFailurePolicy] ([reportFailure]); there is no
///   blanket blacklist any more.
/// * state.json is replaced atomically (temp + fsync + rename(2)). Single
///   writer: the main process. The :fox process only reads.
class FoxCoreStore(val root: File, private val appBuild: Int = 0) {
    enum class Activation { ACTIVATED, STAGED_WHILE_CONNECTED, NOTHING_PENDING }

    sealed class LoadCheck {
        data class Ok(val entry: FoxCoreEntry, val file: File) : LoadCheck()
        data class Refused(val failure: FoxFailure?, val code: String, val detail: String) : LoadCheck()
    }

    data class Quarantine(val reason: String, val appBuild: Int)
    data class Counters(val loadFailures: Int = 0, val crashes: Int = 0)

    private data class State(
        val active: FoxCoreEntry? = null,
        val previous: FoxCoreEntry? = null,
        val pending: FoxCoreEntry? = null,
        val maxSerial: Long = 0,
        val revokedKeyIds: Set<String> = emptySet(),
        /// sha256 → reason. Permanent: owner revocation in a verified manifest
        /// ("owner-revoked") and legacy M1 entries ("legacy-m1-bad"). Local
        /// corruption is NEVER recorded here (FoxAction.DISCARD_LOCAL_COPY).
        val rejected: Map<String, String> = emptyMap(),
        val quarantine: Map<String, Quarantine> = emptyMap(),
        val counters: Map<String, Counters> = emptyMap(),
    )

    companion object {
        const val MAX_CORE_BYTES = FoxManifestParser.MAX_ARTIFACT_BYTES
        const val LIB_NAME = "libfoxcore.so"
        private val REL_PATH = Regex("^cores/[0-9]{1,19}-[0-9a-f]{8}/(arm64-v8a|armeabi-v7a|x86_64)/libfoxcore\\.so$")
        private val HEX64 = Regex("^[0-9a-f]{64}$")
        private val rnd = SecureRandom()

        /// Reason written by the pre-P1.2 policy (FoxFailure.INTEGRITY ⇒
        /// REJECT_PERMANENT, reason = failure.name.lowercase()) when a LOCAL copy
        /// failed its load checks. Such entries banned a publisher-signed hash for
        /// local corruption; they are dropped on read (migration) and the next
        /// write persists the migrated state. Other reasons are kept.
        const val LEGACY_LOCAL_INTEGRITY_REASON = "integrity"
    }

    /// Canonical root: every containment check compares canonical paths.
    val canonicalRoot: File

    private val stateFile: File
    private val coresDir: File
    private val stagingDir: File
    private val lock = Any()

    init {
        root.mkdirs()
        canonicalRoot = root.canonicalFile
        stateFile = File(canonicalRoot, "state.json")
        coresDir = File(canonicalRoot, "cores")
        stagingDir = File(canonicalRoot, "staging")
    }

    // ---------------------------------------------------------------- state

    private fun read(): State = synchronized(lock) {
        if (!stateFile.exists()) return State()
        val m = MiniJson.parse(stateFile.readText(), 8) as Map<*, *>
        fun e(k: String) = (m[k] as? Map<*, *>)?.let { FoxCoreEntry.of(it) }
        val rejected = LinkedHashMap<String, String>()
        (m["rejected"] as? Map<*, *>)?.forEach { (k, v) -> rejected[k as String] = v as String }
        // schema 1 (M1) "bad" list: kept conservatively as permanent rejections.
        (m["bad"] as? List<*>)?.forEach { rejected.putIfAbsent(it as String, "legacy-m1-bad") }
        // Migration: local-integrity rejections never ban the signed hash.
        val it = rejected.entries.iterator()
        while (it.hasNext()) if (it.next().value == LEGACY_LOCAL_INTEGRITY_REASON) it.remove()
        val quarantine = LinkedHashMap<String, Quarantine>()
        (m["quarantine"] as? Map<*, *>)?.forEach { (k, v) ->
            val q = v as Map<*, *>
            quarantine[k as String] = Quarantine(q["reason"] as String, (q["app_build"] as Long).toInt())
        }
        val counters = LinkedHashMap<String, Counters>()
        (m["counters"] as? Map<*, *>)?.forEach { (k, v) ->
            val c = v as Map<*, *>
            counters[k as String] = Counters(((c["load"] as? Long) ?: 0).toInt(), ((c["crash"] as? Long) ?: 0).toInt())
        }
        State(
            e("active"), e("previous"), e("pending"), (m["max_serial"] as? Long) ?: 0,
            (m["revoked_key_ids"] as? List<*>)?.map { it as String }?.toSet() ?: emptySet(),
            rejected, quarantine, counters,
        )
    }

    private fun write(s: State): Unit = synchronized(lock) {
        val text = MiniJson.write(
            linkedMapOf(
                "schema" to 2L, "active" to s.active?.toMap(), "previous" to s.previous?.toMap(), "pending" to s.pending?.toMap(),
                "max_serial" to s.maxSerial, "revoked_key_ids" to s.revokedKeyIds.sorted(),
                "rejected" to s.rejected.toSortedMap(),
                "quarantine" to s.quarantine.toSortedMap().mapValues { (_, q) -> linkedMapOf("reason" to q.reason, "app_build" to q.appBuild.toLong()) },
                "counters" to s.counters.toSortedMap().mapValues { (_, c) -> linkedMapOf("load" to c.loadFailures.toLong(), "crash" to c.crashes.toLong()) },
            ),
        )
        val tmp = File(canonicalRoot, "state.json.tmp")
        FileOutputStream(tmp).use { it.write(text.toByteArray()); it.flush(); it.fd.sync() }
        if (!tmp.renameTo(stateFile)) throw IOException("atomic rename of state.json failed")
    }

    fun trustState(): FoxTrustState = read().let { FoxTrustState(it.maxSerial, it.revokedKeyIds) }

    /// Called ONLY after a manifest VERIFIED: raises the anti-downgrade floor,
    /// adds (never removes) revoked key ids, and applies the owner's signed
    /// artifact revocations (the only way a signed sha256 becomes permanently
    /// rejected).
    fun recordTrust(m: FoxManifest) {
        synchronized(lock) {
            val s = read()
            write(s.copy(maxSerial = maxOf(s.maxSerial, m.serial), revokedKeyIds = s.revokedKeyIds + m.revokedKeyIds))
            m.revokedArtifacts.forEach { sha -> if (HEX64.matches(sha)) applyAction(sha, FoxAction.REJECT_PERMANENT, "owner-revoked") }
        }
    }

    fun active(): FoxCoreEntry? = read().active
    fun previous(): FoxCoreEntry? = read().previous
    fun pending(): FoxCoreEntry? = read().pending
    fun isRejected(sha256: String) = sha256 in read().rejected
    fun isQuarantined(sha256: String) = read().quarantine[sha256]?.appBuild == appBuild
    fun counters(sha256: String): Counters = read().counters[sha256] ?: Counters()

    fun stagingFile(serial: Long, abi: String): File = File(stagingDir, "$serial-$abi.part")

    // -------------------------------------------------------------- install

    /// Moves a downloaded part into its versioned dir and stages it, after the
    /// full check chain (see class doc). Failures are classified and applied
    /// through [FoxFailurePolicy] before the exception is thrown.
    fun install(v: FoxVerified, part: File): FoxCoreEntry = synchronized(lock) {
        val a = v.artifact
        val s = read()
        if (a.sha256 in s.rejected) {
            part.delete()
            throw FoxStoreException(FoxStoreException.Kind.REJECTED, null, "core ${a.sha256.take(8)} is permanently rejected (${s.rejected[a.sha256]})")
        }
        if (s.quarantine[a.sha256]?.appBuild == appBuild) {
            part.delete()
            throw FoxStoreException(FoxStoreException.Kind.QUARANTINED, null, "core ${a.sha256.take(8)} is quarantined on this app build")
        }
        // The part must be our own staging file, not a symlink or a path elsewhere.
        if (!isInside(part, stagingDir) || !noSymlink(part) || !part.isFile) {
            throw FoxStoreException(FoxStoreException.Kind.PATH, null, "staged part is not a regular file inside staging/")
        }
        val len = part.length()
        if (len > MAX_CORE_BYTES || a.size > MAX_CORE_BYTES) {
            part.delete()
            throw FoxStoreException(FoxStoreException.Kind.SIZE, FoxFailure.INTEGRITY, "core exceeds the $MAX_CORE_BYTES byte cap")
        }
        if (len != a.size || FoxBytes.sha256(part) != a.sha256) {
            // Corrupted/tampered bytes: deleted, never loaded. The SIGNED hash
            // stays eligible (see FoxFailurePolicy doc).
            part.delete()
            throw FoxStoreException(FoxStoreException.Kind.INTEGRITY, FoxFailure.INTEGRITY, "staged file does not match the signed artifact")
        }
        try {
            FoxElf.check(part, a.abi, a.pageAlign.toLong())
        } catch (e: FoxElf.AbiMismatch) {
            part.delete()
            throw FoxStoreException(FoxStoreException.Kind.ABI_MISMATCH, FoxFailure.ABI_MISMATCH, e.message ?: "abi")
        } catch (e: FoxElf.ElfException) {
            part.delete()
            applyAction(a.sha256, FoxFailurePolicy.decide(FoxFailure.ELF_INVALID), "elf: ${e.message}")
            throw FoxStoreException(FoxStoreException.Kind.ELF_INVALID, FoxFailure.ELF_INVALID, e.message ?: "elf")
        }

        val versionName = "${v.manifest.serial}-${a.sha256.take(8)}"
        val rel = "cores/$versionName/${a.abi}/$LIB_NAME"
        val finalDir = File(coresDir, versionName)
        coresDir.mkdirs()
        if (finalDir.exists()) deleteTree(finalDir) // a previous attempt; the new bytes are verified
        val tmpDir = File(coresDir, ".tmp-" + FoxBytes.hex(ByteArray(8).also { rnd.nextBytes(it) }))
        val tmpAbi = File(tmpDir, a.abi)
        if (!tmpAbi.mkdirs()) throw FoxStoreException(FoxStoreException.Kind.IO, null, "mkdir failed")
        val tmpLib = File(tmpAbi, LIB_NAME)
        try {
            if (!part.renameTo(tmpLib)) throw FoxStoreException(FoxStoreException.Kind.IO, null, "rename into store failed")
            makeReadOnlyFile(tmpLib)
            if (!tmpDir.renameTo(finalDir)) throw FoxStoreException(FoxStoreException.Kind.IO, null, "atomic dir rename failed")
            makeReadOnlyDir(File(finalDir, a.abi))
            makeReadOnlyDir(finalDir)
        } catch (e: IOException) {
            deleteTree(tmpDir)
            throw e
        }
        val e = FoxCoreEntry(v.manifest.serial, v.manifest.version, a.abi, a.sha256, a.size, v.manifest.coreApi, rel, healthy = false)
        write(read().copy(pending = e))
        e
    }

    /// Promotes pending → active unless a Fox session is connected. After
    /// ACTIVATED the caller must restart :fox before the next load.
    fun activate(connected: Boolean): Activation = synchronized(lock) {
        val s = read()
        val p = s.pending ?: return Activation.NOTHING_PENDING
        if (connected) return Activation.STAGED_WHILE_CONNECTED
        if (p.sha256 in s.rejected || s.quarantine[p.sha256]?.appBuild == appBuild) {
            write(s.copy(pending = null))
            cleanup()
            return Activation.NOTHING_PENDING
        }
        // Keep the last HEALTHY version as the rollback target.
        val prev = (if (s.active?.healthy == true) s.active else s.previous)
            // P1.3: re-activating the SAME signed bytes (repair after a
            // tamper) must not make them their own rollback target (device
            // state showed active == previous, so "rollback" restored the
            // same core and reported success).
            ?.takeIf { it.sha256 != p.sha256 }
            ?: s.previous?.takeIf { it.sha256 != p.sha256 }
        write(s.copy(active = p.copy(healthy = false), previous = prev, pending = null))
        Activation.ACTIVATED
    }

    /// The health check (load + api/version + listener start/stop in :fox)
    /// passed: mark healthy, reset counters, drop older versions.
    fun markHealthy() {
        synchronized(lock) {
            val s = read()
            val a = s.active ?: return
            write(s.copy(active = a.copy(healthy = true), counters = s.counters - a.sha256))
            cleanup()
        }
    }

    /// Applies [FoxFailurePolicy] to a runtime failure of the core [sha256]
    /// (INTEGRITY ⇒ DISCARD_LOCAL_COPY: the copy is retired, the signed hash stays eligible)
    /// (default: the active one) and returns the action taken.
    fun reportFailure(failure: FoxFailure, sha256: String? = null): FoxAction = synchronized(lock) {
        val s = read()
        val sha = sha256 ?: s.active?.sha256 ?: return FoxAction.KEEP_CORE
        val c = s.counters[sha] ?: Counters()
        val action = FoxFailurePolicy.decide(failure, c.loadFailures, c.crashes)
        val next = when (failure) {
            FoxFailure.LOAD_FAILED -> c.copy(loadFailures = c.loadFailures + 1)
            FoxFailure.NATIVE_CRASH -> c.copy(crashes = c.crashes + 1)
            else -> c
        }
        if (next != c) write(s.copy(counters = s.counters + (sha to next)))
        applyAction(sha, action, failure.name.lowercase())
        action
    }

    /// Debug/acceptance: retire the local copy of [sha256] (default: active)
    /// exactly like an integrity failure does — previous healthy core back, no
    /// `rejected` entry, trust state (serial floor, revoked keys) untouched.
    fun discardLocalCopy(sha256: String? = null): Boolean = synchronized(lock) {
        val sha = sha256 ?: read().active?.sha256 ?: return false
        applyAction(sha, FoxAction.DISCARD_LOCAL_COPY, "manual")
        true
    }

    /// Owner-independent manual rollback (debug PoC): previous healthy back,
    /// the current one stays eligible (staged) — no blacklist.
    fun rollback(): FoxCoreEntry? = synchronized(lock) {
        val s = read()
        val cur = s.active ?: return s.previous
        // P1.3: no different healthy version to go back to → no-op (it used to
        // move the only core to pending, leaving nothing active).
        if (s.previous == null || s.previous.sha256 == cur.sha256) return null
        applyAction(cur.sha256, FoxAction.ROLLBACK_KEEP_ELIGIBLE, "manual")
        read().active
    }

    private fun applyAction(sha: String, action: FoxAction, reason: String) {
        synchronized(lock) {
            val s = read()
            fun without(st: State): State {
                val active = st.active?.takeIf { it.sha256 != sha }
                val previous = st.previous?.takeIf { it.sha256 != sha }
                val pending = st.pending?.takeIf { it.sha256 != sha }
                // If the active core was removed, the previous healthy one comes back.
                return if (st.active != null && active == null) {
                    st.copy(active = previous, previous = null, pending = pending)
                } else {
                    st.copy(previous = previous, pending = pending)
                }
            }
            when (action) {
                FoxAction.KEEP_CORE, FoxAction.REFUSE_INSTALL -> return
                FoxAction.REJECT_PERMANENT -> write(without(s).copy(rejected = s.rejected + (sha to reason), counters = s.counters - sha))
                // Retire only the local copy: out of active/previous/pending (the
                // previous healthy core comes back), files deleted by cleanup()
                // below. The signed hash is NOT recorded anywhere, so a valid
                // manifest can download and install the same artifact again.
                // state.json is replaced atomically BEFORE any file is deleted,
                // and cleanup() only deletes dirs no entry references, so a
                // healthy previous core is never touched.
                FoxAction.DISCARD_LOCAL_COPY -> write(without(s).copy(counters = s.counters - sha))
                FoxAction.QUARANTINE -> write(without(s).copy(quarantine = s.quarantine + (sha to Quarantine(reason, appBuild))))
                FoxAction.ROLLBACK_KEEP_ELIGIBLE -> {
                    val cur = s.active
                    if (cur == null || cur.sha256 != sha) return
                    // Previous healthy back to active; this one is staged again
                    // (files kept) for a later retry.
                    write(s.copy(active = s.previous, previous = null, pending = cur.copy(healthy = false)))
                }
            }
            cleanup()
        }
    }

    fun fileOf(e: FoxCoreEntry): File = File(canonicalRoot, e.relPath)

    // ----------------------------------------------------------------- load

    /// The active core's file, only if every load check passes. Never returns
    /// an unverified file. Call immediately before System.load().
    fun activeForLoad(): Pair<FoxCoreEntry, File>? =
        (verifyForLoad() as? LoadCheck.Ok)?.let { it.entry to it.file }

    fun verifyForLoad(): LoadCheck {
        val e = read().active ?: return LoadCheck.Refused(null, FoxFailurePolicy.E_NO_CORE, "no active core")
        if (!REL_PATH.matches(e.relPath) || !e.relPath.endsWith("/${e.abi}/$LIB_NAME")) {
            return LoadCheck.Refused(FoxFailure.INTEGRITY, FoxFailurePolicy.E_INTEGRITY, "bad path in state")
        }
        val f = fileOf(e)
        if (!isInside(f, coresDir) || !noSymlink(f)) {
            return LoadCheck.Refused(FoxFailure.INTEGRITY, FoxFailurePolicy.E_INTEGRITY, "path escapes store or is a symlink")
        }
        if (!f.isFile) return LoadCheck.Refused(FoxFailure.INTEGRITY, FoxFailurePolicy.E_INTEGRITY, "missing")
        // Read-only is required (targetSdk 37+ throws otherwise). Re-apply in
        // case something (backup restore, older build) left it writable; the
        // hash below is what decides whether the bytes are acceptable.
        if (f.canWrite()) makeReadOnlyFile(f)
        if (f.canWrite()) return LoadCheck.Refused(FoxFailure.INTEGRITY, FoxFailurePolicy.E_INTEGRITY, "cannot make read-only")
        if (f.length() != e.size || f.length() > MAX_CORE_BYTES) {
            return LoadCheck.Refused(FoxFailure.INTEGRITY, FoxFailurePolicy.E_INTEGRITY, "size")
        }
        if (FoxBytes.sha256(f) != e.sha256) return LoadCheck.Refused(FoxFailure.INTEGRITY, FoxFailurePolicy.E_INTEGRITY, "sha256 mismatch")
        try {
            FoxElf.check(f, e.abi)
        } catch (x: FoxElf.ElfException) {
            // Bytes match the signed hash but fail ELF/ABI inspection: a load
            // failure class of its own (E_ELF ⇒ ELF_INVALID ⇒ QUARANTINE on this
            // app build), never a local-integrity failure.
            return LoadCheck.Refused(FoxFailure.ELF_INVALID, FoxFailurePolicy.E_ELF, "elf: ${x.message}")
        }
        return LoadCheck.Ok(e, f)
    }

    // -------------------------------------------------------------- cleanup

    /// Deletes version dirs, temp dirs and leftovers not referenced by
    /// active / previous / pending.
    fun cleanup() {
        synchronized(lock) {
            val s = read()
            val keep = listOfNotNull(s.active, s.previous, s.pending).map { it.relPath.split('/').take(2).joinToString("/") }.toSet()
            coresDir.listFiles()?.forEach { d ->
                if ("cores/${d.name}" !in keep) deleteTree(d)
            }
            File(canonicalRoot, "state.json.tmp").delete()
        }
    }

    fun clearStaging() {
        stagingDir.listFiles()?.forEach { it.delete() }
    }

    /// M2.0b: remove every downloaded core (active, previous, pending, their
    /// files, staging) and KEEP the trust state: max_serial (anti-downgrade
    /// floor), revoked key ids, owner rejections and quarantine survive.
    /// state.json is rewritten atomically FIRST, so no entry ever names a
    /// deleted file; only then are the now-unreferenced dirs deleted.
    /// (Before M2.0b the debug "remove" deleted the whole store root, which
    /// reset max_serial to 0.)
    fun removeAllCores() {
        synchronized(lock) {
            val s = read()
            write(s.copy(active = null, previous = null, pending = null, counters = emptyMap()))
            cleanup()
            clearStaging()
        }
    }

    /// True when any core version directory is still on disk.
    fun coresPresent(): Boolean = coresDir.listFiles()?.isNotEmpty() == true

    // ------------------------------------------------------------- fs utils

    private fun isInside(f: File, dir: File): Boolean {
        val c = f.canonicalPath
        return c.startsWith(dir.canonicalPath + File.separator)
    }

    /// True when no path component below the canonical root is a symlink
    /// (canonical == absolute, given an absolute path built from the
    /// canonical root). Works on API 24 (java.nio.file needs API 26).
    private fun noSymlink(f: File): Boolean = f.absoluteFile.path == f.canonicalPath

    private fun makeReadOnlyFile(f: File) {
        // 0444: no write bit for anyone; readable (the linker opens O_RDONLY).
        f.setWritable(false, false)
        f.setExecutable(false, false)
        f.setReadable(true, false)
    }

    private fun makeReadOnlyDir(d: File) {
        // 0500: owner may list/traverse; nobody may create, rename or delete inside.
        d.setWritable(false, false)
        d.setReadable(false, false)
        d.setExecutable(false, false)
        d.setReadable(true, true)
        d.setExecutable(true, true)
    }

    private fun deleteTree(f: File) {
        // Never follow symlinks while deleting.
        if (f.isDirectory && noSymlink(f)) {
            f.setWritable(true, true)
            f.setExecutable(true, true)
            f.setReadable(true, true)
            f.listFiles()?.forEach { deleteTree(it) }
        }
        f.delete()
    }
}
