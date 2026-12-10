package com.chakcaad.aethone.shield

import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.Closeable
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

/// Family Shield phase 2 — the category-list updater (pure JVM core; the
/// Android glue is [ShieldLists]).
///
/// Bug it fixes: `FamilyShield.categoryDb` was never assigned, so every armed
/// snapshot carried the parent's rules only (`domains=0`).
///
/// Per run ([update]):
///  1. every source of the [plan] that fits the memory budget is fetched
///     through [Fetcher] (on the device: the user's tunnel), conditionally
///     (ETag / Last-Modified → 304 keeps the cache);
///  2. the body is STREAMED: line → [ContentSources.parseLine] → normalized
///     name → `<id>.new.gz` (gzip, one name per line), raw SHA-256 on the fly.
///     Nothing holds a whole list in memory (duplicates inside one list are
///     rare in these feeds and are merged when the database is built);
///  3. validation per source ([ContentSources.rejectReason]: minEntries +
///     shrink guard against the cached count). A refused or failed source
///     keeps its previous cache;
///  4. the database is built from the caches in plan (priority) order, deduped
///     across lists (masks OR-ed; exact entries covered by a root entry
///     dropped), within the entry budget;
///  5. [Installer] makes it live (on the device: assign FamilyShield.categoryDb,
///     compile, native validate + atomic swap). Refused → the previous caches
///     are rebuilt and installed again (rollback), the staged files dropped;
///  6. accepted → staged files become current (previous kept as `.prev` for
///     [rollback]), manifest + attribution written, versions promoted.
class ShieldListUpdater(
    private val dir: File,
    private val fetcher: Fetcher,
    /// max distinct names in the database (see [budgetFor])
    private val budget: Int,
    private val plan: List<Planned> = DEFAULT_PLAN,
    private val clock: () -> Long = System::currentTimeMillis,
    private val log: (String) -> Unit = {},
) {
    /// One planned source, in priority order. [estimate] (entries, checked
    /// 2026-12-09) is used to skip downloads that can not fit before the real
    /// count is known (the cached count replaces it afterwards).
    data class Planned(val id: String, val estimate: Int)

    data class Validators(val etag: String?, val lastModified: String?)

    sealed class Fetched : Closeable {
        object NotModified : Fetched() { override fun close() {} }
        class Body(val stream: InputStream, val etag: String?, val lastModified: String?, private val onClose: () -> Unit = {}) : Fetched() {
            override fun close() { try { stream.close() } finally { onClose() } }
        }
        class Failed(val reason: String) : Fetched() { override fun close() {} }
    }

    fun interface Fetcher {
        /// Never throws for network trouble: answer [Fetched.Failed].
        fun fetch(source: ContentSources.Source, validators: Validators?): Fetched
    }

    /// Makes a database live. null = accepted; else the refusal reason
    /// (nothing may have changed on refusal except that the caller will be
    /// handed the previous database again).
    fun interface Installer {
        fun install(db: ShieldCompiler.CategoryDatabase): String?
    }

    /// Per-source state, persisted in manifest.json.
    data class SourceState(
        val id: String,
        val entries: Int = 0,
        val skipped: Int = 0,
        val sha256: String = "",
        val fetchedAt: Long = 0,
        val checkedAt: Long = 0,
        val etag: String? = null,
        val lastModified: String? = null,
        /// ok | not-modified | rejected:<why> | failed:<why> | not-fetched:<why>
        val status: String = "",
        /// names this source contributed to the live database (0 = not in it)
        val inDb: Int = 0,
    )

    data class Manifest(
        val version: String? = null,
        val previousVersion: String? = null,
        val updatedAt: Long = 0,
        val budget: Int = 0,
        val rootEntries: Int = 0,
        val exactEntries: Int = 0,
        val sources: Map<String, SourceState> = emptyMap(),
    )

    data class Built(
        val db: ShieldCompiler.CategoryDatabase,
        val version: String,
        /// id → names added to the database (0 when the cache is missing or over budget)
        val contributed: Map<String, Int>,
        val overBudget: List<String>,
    ) {
        val entries: Int get() = db.domains.size + db.exactDomains.size
        val empty: Boolean get() = entries == 0
    }

    data class Report(
        /// null = the database was installed (or nothing changed)
        val error: String?,
        val version: String?,
        val entries: Int,
        val perSource: Map<String, SourceState>,
        val changed: Boolean,
    ) {
        /// No source answered at all (every attempted fetch failed): the
        /// tunnel's path to the list hosts was dead for this run. The
        /// caller retries soon instead of waiting for the next 6 h check.
        val nothingReached: Boolean
            get() = perSource.values.none { it.status == "ok" || it.status == "not-modified" || it.status.startsWith("rejected:") } &&
                perSource.values.any { it.status.startsWith("failed:") }
    }

    private val lock = Any()

    private fun cur(id: String) = File(dir, "$id.list.gz")
    private fun prev(id: String) = File(dir, "$id.list.gz.prev")
    private fun staged(id: String) = File(dir, "$id.new.gz")
    private val manifestFile get() = File(dir, MANIFEST)
    private val attributionFile get() = File(dir, ATTRIBUTION)

    private fun sources(): List<Pair<Planned, ContentSources.Source>> =
        plan.mapNotNull { p -> ContentSources.byId(p.id)?.let { p to it } }

    // ------------------------------------------------------------ manifest

    fun manifest(): Manifest = synchronized(lock) { readManifest() }

    private fun readManifest(): Manifest {
        val f = manifestFile
        if (!f.isFile) return Manifest()
        return try {
            val o = MiniJson.parse(f.readText()) as Map<*, *>
            fun l(m: Map<*, *>, k: String) = (m[k] as? Long) ?: 0L
            val src = (o["sources"] as? List<*>).orEmpty().mapNotNull { e ->
                val m = e as? Map<*, *> ?: return@mapNotNull null
                val id = m["id"] as? String ?: return@mapNotNull null
                SourceState(
                    id, l(m, "entries").toInt(), l(m, "skipped").toInt(), (m["sha256"] as? String).orEmpty(),
                    l(m, "fetchedAt"), l(m, "checkedAt"), m["etag"] as? String, m["lastModified"] as? String,
                    (m["status"] as? String).orEmpty(), l(m, "inDb").toInt(),
                )
            }.associateBy { it.id }
            Manifest(
                o["version"] as? String, o["previousVersion"] as? String, l(o, "updatedAt"), l(o, "budget").toInt(),
                l(o, "rootEntries").toInt(), l(o, "exactEntries").toInt(), src,
            )
        } catch (_: Exception) {
            log("manifest unreadable — starting from the caches alone")
            Manifest()
        }
    }

    private fun writeManifest(m: Manifest) {
        val byId = ContentSources.all.associateBy { it.id }
        val json = MiniJson.write(
            linkedMapOf(
                "format" to 1L,
                "version" to m.version,
                "previousVersion" to m.previousVersion,
                "updatedAt" to m.updatedAt,
                "budget" to m.budget.toLong(),
                "rootEntries" to m.rootEntries.toLong(),
                "exactEntries" to m.exactEntries.toLong(),
                "sources" to m.sources.values.sortedBy { it.id }.map { s ->
                    val src = byId[s.id]
                    linkedMapOf(
                        "id" to s.id,
                        "project" to src?.project,
                        "url" to src?.url,
                        "category" to src?.category?.key,
                        "licence" to src?.licence,
                        "licenceUrl" to src?.licenceUrl,
                        "attribution" to src?.attribution,
                        "entries" to s.entries.toLong(),
                        "skipped" to s.skipped.toLong(),
                        "sha256" to s.sha256,
                        "fetchedAt" to s.fetchedAt,
                        "checkedAt" to s.checkedAt,
                        "etag" to s.etag,
                        "lastModified" to s.lastModified,
                        "status" to s.status,
                        "inDb" to s.inDb.toLong(),
                    )
                },
            ),
        )
        atomicWrite(manifestFile, json)
        // licence + attribution of every list the database is built from
        val used = m.sources.values.filter { it.inDb > 0 }.mapNotNull { byId[it.id] }
        val text = buildString {
            append("AETHONE Family Shield — category lists on this device (built on the device, not shipped in the app)\n\n")
            for (s in used.sortedBy { it.id }) {
                append(s.id).append(": ").append(s.attribution).append('\n')
                append("    licence: ").append(s.licence).append(" — ").append(s.licenceUrl).append('\n')
                append("    source: ").append(s.url).append('\n')
            }
        }
        atomicWrite(attributionFile, text)
    }

    private fun atomicWrite(f: File, text: String) {
        val tmp = File(f.parentFile, f.name + ".tmp")
        tmp.writeText(text)
        if (!tmp.renameTo(f)) { f.delete(); if (!tmp.renameTo(f)) throw java.io.IOException("rename ${f.name}") }
    }

    // ------------------------------------------------------------ build

    /// The database from the current caches (app / service start). Never
    /// touches the network.
    fun loadCached(): Built = synchronized(lock) {
        dir.mkdirs()
        val m = readManifest()
        val b = build { id -> cur(id).takeIf { it.isFile } }
        log("cached lists loaded: version=${m.version ?: b.version} entries=${b.entries} " +
            b.contributed.entries.filter { it.value > 0 }.joinToString(" ") { "${it.key}=${it.value}" })
        b
    }

    /// Builds the database from the given per-source files in plan order,
    /// within [budget]. Streams every file twice at most (count, then add).
    private fun build(fileOf: (String) -> File?): Built {
        val root = HashMap<String, Long>()
        val exact = HashMap<String, Long>()
        val contributed = LinkedHashMap<String, Int>()
        val over = ArrayList<String>()
        val digests = ArrayList<ContentSources.SourceManifest>()
        for ((_, s) in sources()) {
            val f = fileOf(s.id)
            if (f == null) { contributed[s.id] = 0; continue }
            val target = if (s.format == ContentSources.Format.HOSTS_EXACT) exact else root
            val fresh = try {
                var n = 0
                forEachName(f) { if (!target.containsKey(it)) n++ }
                n
            } catch (e: Exception) {
                log("cache ${f.name} unreadable (${e.javaClass.simpleName}) — skipped")
                contributed[s.id] = 0
                continue
            }
            if (root.size + exact.size + fresh > budget) {
                over += s.id
                contributed[s.id] = 0
                continue
            }
            val bit = s.category.mask
            forEachName(f) { name -> target[name] = (target[name] ?: 0L) or bit }
            contributed[s.id] = fresh
            digests += ContentSources.SourceManifest(s.id, fileDigest(f), fresh, 0, 0, s.licence, s.attribution)
        }
        ContentSources.dedupeExact(root, exact)
        val version = if (digests.isEmpty()) "none" else ContentSources.versionOf(digests)
        return Built(ShieldCompiler.CategoryDatabase(root, emptyMap(), version, exact), version, contributed, over)
    }

    private fun forEachName(f: File, sink: (String) -> Unit) {
        BufferedReader(InputStreamReader(GZIPInputStream(FileInputStream(f), 64 * 1024), Charsets.US_ASCII), 64 * 1024).use { r ->
            while (true) {
                val line = r.readLine() ?: break
                if (line.isEmpty()) continue
                // the cache holds normalized names only; a damaged line is dropped
                if (DomainNames.valid(line) && line.contains('.')) sink(line)
            }
        }
    }

    private fun fileDigest(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        FileInputStream(f).use { i ->
            val b = ByteArray(64 * 1024)
            while (true) { val n = i.read(b); if (n < 0) break; md.update(b, 0, n) }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    // ------------------------------------------------------------ update

    /// One update run. [installer] makes the new database live; the caller
    /// passes the shield's install path. Thread-safe (one run at a time).
    fun update(installer: Installer): Report = synchronized(lock) {
        dir.mkdirs()
        val before = readManifest()
        val now = clock()
        val states = LinkedHashMap<String, SourceState>()
        val stagedIds = ArrayList<String>()
        var fetchBudget = 0L
        for ((p, s) in sources()) {
            val old = before.sources[s.id] ?: SourceState(s.id)
            val hasCache = cur(s.id).isFile
            val estimate = if (hasCache && old.entries > 0) old.entries else p.estimate
            // overlap between lists makes the real cost smaller than the sum
            // of the estimates: allow 30 % headroom before skipping downloads
            if (fetchBudget + estimate > budget * 13L / 10) {
                states[s.id] = old.copy(status = "not-fetched:over-budget", checkedAt = now)
                continue
            }
            fetchBudget += estimate
            val validators = if (hasCache && (old.etag != null || old.lastModified != null)) Validators(old.etag, old.lastModified) else null
            states[s.id] = fetchOne(s, old, validators, now).also { if (it.status == "ok") stagedIds += s.id }
        }
        val built = build { id -> staged(id).takeIf { id in stagedIds && it.isFile } ?: cur(id).takeIf { it.isFile } }
        val changed = stagedIds.isNotEmpty() || built.version != before.version
        val err = if (changed) installer.install(built.db) else null
        if (err != null) {
            log("new list database refused ($err) — keeping version ${before.version}")
            for (id in stagedIds) staged(id).delete()
            // the previous caches, live again (the installer may have swapped)
            val restore = build { id -> cur(id).takeIf { it.isFile } }
            installer.install(restore.db)?.let { log("restoring the previous lists failed too: $it") }
            val failed = states.mapValues { (id, st) -> if (id in stagedIds) (before.sources[id] ?: SourceState(id)).copy(status = "rejected:install:$err", checkedAt = now) else st }
            writeManifest(before.copy(sources = before.sources + failed))
            return Report(err, before.version, restore.entries, failed, false)
        }
        // commit: staged → current, current → .prev (rollback slot)
        for (id in stagedIds) {
            val c = cur(id)
            val pv = prev(id)
            if (c.isFile) { pv.delete(); c.renameTo(pv) }
            if (!staged(id).renameTo(c)) log("could not promote ${staged(id).name}")
        }
        val final = states.mapValues { (id, st) -> st.copy(inDb = built.contributed[id] ?: 0, status = if (id in built.overBudget) "over-budget" else st.status) }
        val versions = ContentSources.Versions().also { it.restore(before.version, before.previousVersion); it.promote(built.version) }
        // A run in which no source answered is NOT a success: keep the last
        // real success time, so stale() stays true and the next check (or the
        // caller's quick retry) fetches again instead of waiting 24 h.
        val reached = final.values.any { it.status == "ok" || it.status == "not-modified" || it.status.startsWith("rejected:") }
        val m = Manifest(
            versions.active, versions.previous, if (reached) now else before.updatedAt, budget,
            built.db.domains.size, built.db.exactDomains.size, before.sources + final,
        )
        writeManifest(m)
        log("lists updated: version=${built.version} entries=${built.entries} (root=${built.db.domains.size} exact=${built.db.exactDomains.size}, budget=$budget) " +
            final.values.joinToString(" ") { "${it.id}=${it.entries}/${it.inDb}:${it.status}" })
        Report(null, built.version, built.entries, final, changed)
    }

    /// Fetches one source into its staged file. Never throws.
    private fun fetchOne(s: ContentSources.Source, old: SourceState, validators: Validators?, now: Long): SourceState {
        val st = staged(s.id)
        st.delete()
        val fetched = try { fetcher.fetch(s, validators) } catch (t: Throwable) { Fetched.Failed(t.javaClass.simpleName + ":" + (t.message ?: "")) }
        fetched.use { f ->
            when (f) {
                is Fetched.NotModified -> return old.copy(status = "not-modified", checkedAt = now)
                is Fetched.Failed -> {
                    log("list ${s.id}: fetch failed (${f.reason}) — previous version kept")
                    return old.copy(status = "failed:${f.reason.take(120)}", checkedAt = now)
                }
                is Fetched.Body -> {
                    var entries = 0
                    var skipped = 0
                    val md = MessageDigest.getInstance("SHA-256")
                    try {
                        BufferedReader(InputStreamReader(DigestInputStream(f.stream, md), Charsets.UTF_8), 64 * 1024).use { r ->
                            BufferedWriter(OutputStreamWriter(GZIPOutputStream(FileOutputStream(st), 64 * 1024), Charsets.US_ASCII), 64 * 1024).use { w ->
                                while (true) {
                                    val line = r.readLine() ?: break
                                    val n = ContentSources.parseLine(s.format, line) ?: continue
                                    if (n == ContentSources.SKIPPED) { skipped++; continue }
                                    w.write(n)
                                    w.write('\n'.code)
                                    entries++
                                }
                            }
                        }
                    } catch (t: Throwable) {
                        st.delete()
                        log("list ${s.id}: download broken (${t.javaClass.simpleName}: ${t.message}) — previous version kept")
                        return old.copy(status = "failed:${t.javaClass.simpleName}", checkedAt = now)
                    }
                    val why = ContentSources.rejectReason(s, entries, old.entries.takeIf { cur(s.id).isFile })
                    if (why != null) {
                        st.delete()
                        log("list ${s.id}: refused ($why) — previous version kept")
                        return old.copy(status = "rejected:$why", checkedAt = now)
                    }
                    val sha = md.digest().joinToString("") { "%02x".format(it) }
                    log("list ${s.id}: fetched entries=$entries skipped=$skipped")
                    return SourceState(s.id, entries, skipped, sha, now, now, f.etag, f.lastModified, "ok", 0)
                }
            }
        }
    }

    /// Restores every source's previous cache (`.prev`) and installs the
    /// database built from them. false when there is nothing to roll back to.
    fun rollback(installer: Installer): Boolean = synchronized(lock) {
        val ids = sources().map { it.second.id }.filter { prev(it).isFile }
        if (ids.isEmpty()) return false
        val built = build { id -> (prev(id).takeIf { id in ids } ?: cur(id)).takeIf { it.isFile } }
        val err = installer.install(built.db)
        if (err != null) {
            log("rollback refused ($err)")
            installer.install(build { id -> cur(id).takeIf { it.isFile } }.db)
            return false
        }
        for (id in ids) {
            val c = cur(id)
            c.delete()
            prev(id).renameTo(c)
        }
        val m = readManifest()
        val v = ContentSources.Versions().also { it.restore(m.version, m.previousVersion); it.rollback() }
        writeManifest(m.copy(version = built.version, previousVersion = v.previous, rootEntries = built.db.domains.size,
            exactEntries = built.db.exactDomains.size,
            sources = m.sources.mapValues { (id, st) -> st.copy(inDb = built.contributed[id] ?: 0, status = if (id in ids) "rolled-back" else st.status, etag = if (id in ids) null else st.etag, lastModified = if (id in ids) null else st.lastModified) }))
        log("lists rolled back to version ${built.version}")
        true
    }

    /// True when the last successful update is older than [maxAgeMs] (or
    /// there never was one).
    fun stale(maxAgeMs: Long): Boolean {
        val m = manifest()
        return m.updatedAt == 0L || clock() - m.updatedAt >= maxAgeMs
    }

    companion object {
        const val MANIFEST = "manifest.json"
        const val ATTRIBUTION = "ATTRIBUTION.txt"

        /// Priority order for the on-device database (child profile first):
        /// the mandatory threat feed (compact cut), then adult / gambling /
        /// bypass / social — what the child preset enables — then UT1's small
        /// lists for the categories only UT1 covers, then the overlapping
        /// StevenBlack / piracy / games lists, and only on large heaps the big
        /// lists (TIF medium, Phishing.Database, OISD nsfw, full HaGeZi
        /// gambling + TIF). Not planned: ut1-adult (multi-million, the mirror
        /// split it — URL 404), ut1-phishing / ut1-malware (~245k each,
        /// duplicating the mandatory feeds), URLhaus (never, licence).
        /// Estimates: entry counts measured 2026-12-09.
        val DEFAULT_PLAN: List<Planned> = listOf(
            Planned("hagezi-tif-mini", 131_000),
            Planned("hagezi-nsfw", 104_000),
            Planned("hagezi-gambling-mini", 81_000),
            Planned("hagezi-bypass", 16_000),
            Planned("hagezi-social", 8_200),
            Planned("ut1-dating", 10_600),
            Planned("ut1-drugs", 610),
            Planned("ut1-violence", 370),
            Planned("ut1-weapons", 40),
            Planned("ut1-chat", 270),
            Planned("ut1-social", 720),
            Planned("ut1-vpn", 6_100),
            Planned("ut1-doh", 3_100),
            Planned("ut1-child", 80),
            Planned("stevenblack-gambling", 6_800),
            Planned("stevenblack-social", 3_900),
            Planned("stevenblack-porn", 77_000),
            Planned("hagezi-piracy", 62_000),
            Planned("ut1-warez", 1_600),
            Planned("ut1-gambling", 48_000),
            Planned("ut1-games", 34_000),
            // large-heap tier
            Planned("hagezi-tif-medium", 261_000),
            Planned("phishing-database", 394_000),
            Planned("oisd-nsfw", 449_000),
            Planned("hagezi-gambling", 696_000),
            Planned("hagezi-tif", 826_000),
        )

        /// Measured on a JVM (2026-12-09, real lists): the database costs ~110
        /// bytes per name, compiling it for the child profile ~250 more at the
        /// peak (TreeMap spec + snapshot bytes), and an update holds the old
        /// and the new database for a moment. One name per 600 bytes of the
        /// app's heap limit keeps the peak near half of it: ~450k names on a
        /// 256 MB heap (the whole core plan), ~900k on 512 MB (+ TIF medium,
        /// Phishing.Database).
        fun budgetFor(maxHeapBytes: Long): Int = (maxHeapBytes / 600L).coerceIn(150_000L, 1_500_000L).toInt()
    }
}
