package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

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

/// Versioned, app-private store of downloaded Fox cores.
///
/// Layout (root = `noBackupFilesDir/fox` on Android, a temp dir in tests):
/// ```
/// state.json                         active / previous / pending entries, trust floor, bad list
/// staging/<serial>-<abi>.part        resumable downloads (FoxCoreDownloader)
/// cores/<serial>-<sha8>/<abi>/libfoxcore.so   read-only, one dir per version
/// ```
/// Rules:
/// * Only verified bytes get in: [install] re-hashes the part against the
///   signed sha256 before the rename.
/// * [install] only STAGES (pending). [activate] promotes pending → active,
///   and refuses while a Fox session is connected (it stays staged and is
///   applied after disconnect).
/// * The previous HEALTHY version is kept until the new one is marked
///   healthy (and even then, as the rollback target). [rollback] puts it back
///   and records the bad sha256 so it is never re-installed.
/// * [activeForLoad] re-hashes the active file every time; a mismatch means
///   it is never returned for loading.
/// * state.json is replaced atomically (write temp + fsync + rename(2)).
///   Single writer: the main process. The :fox process only reads.
class FoxCoreStore(val root: File) {
    enum class Activation { ACTIVATED, STAGED_WHILE_CONNECTED, NOTHING_PENDING }

    private data class State(
        val active: FoxCoreEntry?,
        val previous: FoxCoreEntry?,
        val pending: FoxCoreEntry?,
        val maxSerial: Long,
        val revokedKeyIds: Set<String>,
        val bad: Set<String>,
    )

    private val stateFile = File(root, "state.json")
    private val lock = Any()

    init {
        root.mkdirs()
    }

    private fun read(): State = synchronized(lock) {
        if (!stateFile.exists()) return State(null, null, null, 0, emptySet(), emptySet())
        val m = MiniJson.parse(stateFile.readText(), 8) as Map<*, *>
        fun e(k: String) = (m[k] as? Map<*, *>)?.let { FoxCoreEntry.of(it) }
        State(
            e("active"), e("previous"), e("pending"), (m["max_serial"] as? Long) ?: 0,
            (m["revoked_key_ids"] as? List<*>)?.map { it as String }?.toSet() ?: emptySet(),
            (m["bad"] as? List<*>)?.map { it as String }?.toSet() ?: emptySet(),
        )
    }

    private fun write(s: State): Unit = synchronized(lock) {
        val text = MiniJson.write(
            linkedMapOf(
                "schema" to 1L, "active" to s.active?.toMap(), "previous" to s.previous?.toMap(), "pending" to s.pending?.toMap(),
                "max_serial" to s.maxSerial, "revoked_key_ids" to s.revokedKeyIds.sorted(), "bad" to s.bad.sorted(),
            ),
        )
        val tmp = File(root, "state.json.tmp")
        FileOutputStream(tmp).use { it.write(text.toByteArray()); it.flush(); it.fd.sync() }
        if (!tmp.renameTo(stateFile)) throw IOException("atomic rename of state.json failed")
    }

    fun trustState(): FoxTrustState = read().let { FoxTrustState(it.maxSerial, it.revokedKeyIds) }

    /// Called after a manifest VERIFIED: raises the anti-downgrade floor and
    /// adds (never removes) revoked key ids.
    fun recordTrust(m: FoxManifest) {
        synchronized(lock) {
            val s = read()
            write(s.copy(maxSerial = maxOf(s.maxSerial, m.serial), revokedKeyIds = s.revokedKeyIds + m.revokedKeyIds))
        }
    }

    fun active(): FoxCoreEntry? = read().active
    fun previous(): FoxCoreEntry? = read().previous
    fun pending(): FoxCoreEntry? = read().pending
    fun isBad(sha256: String) = sha256 in read().bad

    fun stagingFile(serial: Long, abi: String): File = File(File(root, "staging"), "$serial-$abi.part")

    /// Moves a downloaded, hash-checked part into its versioned dir and stages it.
    fun install(v: FoxVerified, part: File): FoxCoreEntry = synchronized(lock) {
        val a = v.artifact
        val s = read()
        if (a.sha256 in s.bad) throw IOException("core ${a.sha256.take(8)} is marked bad")
        if (part.length() != a.size || FoxBytes.sha256(part) != a.sha256) {
            part.delete()
            throw IOException("staged file does not match the signed artifact")
        }
        val rel = "cores/${v.manifest.serial}-${a.sha256.take(8)}/${a.abi}/libfoxcore.so"
        val dst = File(root, rel)
        if (dst.exists()) {
            dst.setWritable(true, true)
            dst.delete()
        }
        dst.parentFile!!.mkdirs()
        if (!part.renameTo(dst)) throw IOException("rename into store failed")
        dst.setReadOnly()
        val e = FoxCoreEntry(v.manifest.serial, v.manifest.version, a.abi, a.sha256, a.size, v.manifest.coreApi, rel, healthy = false)
        write(s.copy(pending = e))
        e
    }

    /// Promotes pending → active unless a Fox session is connected.
    fun activate(connected: Boolean): Activation = synchronized(lock) {
        val s = read()
        val p = s.pending ?: return Activation.NOTHING_PENDING
        if (connected) return Activation.STAGED_WHILE_CONNECTED
        // Keep the last HEALTHY version as the rollback target.
        val prev = if (s.active?.healthy == true) s.active else s.previous
        write(s.copy(active = p.copy(healthy = false), previous = prev, pending = null))
        Activation.ACTIVATED
    }

    /// The health check (load + api/version + listener start/stop in :fox) passed.
    fun markHealthy() {
        synchronized(lock) {
            val s = read()
            val a = s.active ?: return
            write(s.copy(active = a.copy(healthy = true)))
            cleanup()
        }
    }

    /// The active core failed its health check or first session: put the
    /// previous healthy one back and never accept this sha256 again.
    /// Returns the restored entry (null if there was nothing to restore; then
    /// no core is active).
    fun rollback(): FoxCoreEntry? = synchronized(lock) {
        val s = read()
        val bad = s.active ?: return s.previous
        write(s.copy(active = s.previous, previous = null, bad = s.bad + bad.sha256))
        cleanup()
        s.previous
    }

    fun fileOf(e: FoxCoreEntry): File = File(root, e.relPath)

    /// The active core's file, only if it still hashes to its recorded sha256
    /// and lies inside this store. Never returns an unverified file.
    fun activeForLoad(): Pair<FoxCoreEntry, File>? {
        val e = read().active ?: return null
        val f = fileOf(e).canonicalFile
        val coresDir = File(root, "cores").canonicalFile
        if (!f.path.startsWith(coresDir.path + File.separator)) return null
        if (!f.isFile || f.length() != e.size) return null
        if (FoxBytes.sha256(f) != e.sha256) return null
        return e to f
    }

    /// Deletes version dirs and staging files not referenced by
    /// active / previous / pending.
    fun cleanup() {
        synchronized(lock) {
            val s = read()
            val keep = listOfNotNull(s.active, s.previous, s.pending).map { it.relPath.split('/').take(2).joinToString("/") }.toSet()
            File(root, "cores").listFiles()?.forEach { d ->
                if ("cores/${d.name}" !in keep) deleteTree(d)
            }
            File(root, "state.json.tmp").delete()
        }
    }

    fun clearStaging() {
        File(root, "staging").listFiles()?.forEach { it.delete() }
    }

    private fun deleteTree(f: File) {
        f.setWritable(true, true)
        f.listFiles()?.forEach { deleteTree(it) }
        f.delete()
    }
}
