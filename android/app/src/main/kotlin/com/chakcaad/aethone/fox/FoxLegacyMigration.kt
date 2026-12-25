package com.chakcaad.aethone.fox

import java.io.File

/// M3 one-time migration of the DYNAMIC core store (P1–M2.0b) under
/// `noBackupFilesDir/fox/` to the bundled-core layout. Pure JVM, idempotent,
/// main process only.
///
/// What the dynamic store left behind, and what happens to it:
///  * `state.json` — active/previous/pending entries, `max_serial`,
///    `revoked_key_ids`, `rejected` (owner revocations), `quarantine`,
///    counters. No longer consulted (no manifests are verified any more), but
///    it is the security history of this install, so it is NOT deleted: it is
///    moved, byte for byte, to `legacy/dynamic-state.json` (an atomic rename on
///    the same filesystem). A second copy (only possible if an older build ran
///    again after a downgrade) is kept as `legacy/dynamic-state.<n>.json`.
///  * `cores/<serial>-<sha8>/<abi>/libfoxcore.so` (read-only dirs) — the
///    downloaded binaries (~3.4 MB each). Unused and not security data:
///    deleted (never following symlinks).
///  * `staging/` (partial downloads) and `state.json.tmp` — deleted.
/// Untouched: `noBackupFilesDir/fox_enabled.flag` (the runtime switch, which
/// lives outside this directory), `health.json`, everything outside `fox/`.
///
/// Order: the state file is moved FIRST, then the binaries are deleted, so a
/// crash in between only leaves unreferenced binaries that the next run
/// deletes; the history is never lost.
object FoxLegacyMigration {
    const val LEGACY_DIR = "legacy"
    const val LEGACY_STATE = "dynamic-state.json"

    data class Report(
        val stateMovedTo: String?,
        val coreDirsDeleted: Int,
        val stagingFilesDeleted: Int,
        val bytesFreed: Long,
    ) {
        val changed get() = stateMovedTo != null || coreDirsDeleted > 0 || stagingFilesDeleted > 0
        fun toMap(): Map<String, Any?> = linkedMapOf(
            "state_moved_to" to stateMovedTo, "core_dirs_deleted" to coreDirsDeleted.toLong(),
            "staging_files_deleted" to stagingFilesDeleted.toLong(), "bytes_freed" to bytesFreed,
        )
    }

    fun needed(root: File): Boolean =
        File(root, "state.json").exists() || File(root, "cores").exists() || File(root, "staging").exists() || File(root, "state.json.tmp").exists()

    @Synchronized
    fun migrate(root: File): Report {
        if (!needed(root)) return Report(null, 0, 0, 0)
        var moved: String? = null
        val state = File(root, "state.json")
        if (state.isFile && !isLink(state)) {
            val dir = File(root, LEGACY_DIR).apply { mkdirs() }
            var target = File(dir, LEGACY_STATE)
            var n = 2
            while (target.exists()) target = File(dir, "dynamic-state.${n++}.json")
            if (!state.renameTo(target)) throw java.io.IOException("could not move state.json to ${target.name}")
            moved = "$LEGACY_DIR/${target.name}"
        }
        var freed = 0L
        var coreDirs = 0
        File(root, "cores").let { c ->
            if (c.exists()) {
                coreDirs = c.listFiles()?.size ?: 0
                freed += deleteTree(c)
            }
        }
        var staged = 0
        File(root, "staging").let { s ->
            if (s.exists()) {
                staged = s.listFiles()?.size ?: 0
                freed += deleteTree(s)
            }
        }
        File(root, "state.json.tmp").let { if (it.exists()) freed += deleteTree(it) }
        return Report(moved, coreDirs, staged, freed)
    }

    /// minSdk 24 has no java.nio.file: a path whose canonical form differs
    /// from its absolute form goes through a symlink (the parents are the
    /// app's own private dirs, so only [f] itself can be the link).
    private fun isLink(f: File): Boolean = runCatching {
        val parent = f.absoluteFile.parentFile?.canonicalFile ?: return@runCatching true
        val p = File(parent, f.name)
        p.canonicalPath != p.absolutePath
    }.getOrDefault(true)

    /// Deletes [f] without following symlinks (a link is removed, never its
    /// target). Version dirs were made 0500, so write bits are restored first.
    private fun deleteTree(f: File): Long {
        var n = 0L
        if (!isLink(f) && f.isDirectory) {
            f.setWritable(true, true)
            f.setExecutable(true, true)
            f.setReadable(true, true)
            f.listFiles()?.forEach { n += deleteTree(it) }
        } else if (!isLink(f)) {
            n += f.length()
        }
        f.delete()
        return n
    }
}
