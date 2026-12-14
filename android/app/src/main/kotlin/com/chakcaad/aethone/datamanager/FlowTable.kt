package com.chakcaad.aethone.datamanager

/// Smart Data Manager — the bounded flow → owner-uid table (pure JVM).
///
/// Phase 2 (docs/data-manager.md §4.3) replaces the old «clear the whole map
/// at 4 096 entries» rule, which forgot the owner of EVERY open flow at once
/// (a block that started right after the wipe could no longer abort any
/// of them). Now:
///  * LRU (access order): at capacity only the least-recently-seen entry is
///    evicted, one at a time — the flows a revalidation is most likely to
///    need (recent, active) stay;
///  * closed TCP flows are dropped at once ([remove], from zeptun's meter
///    close report), so the table holds open flows, not history;
///  * an entry is a CACHE, never the only truth: a flow that is not here is
///    resolved again through the platform's owner lookup at revalidation
///    time (QuotaGuard.revalidate), so an eviction costs one binder call,
///    never a wrong or a missing block;
///  * a NEW flow always overwrites (or removes, when its owner is unknown)
///    its 5-tuple's entry, so a reused port can never inherit the previous
///    flow's owner.
/// Thread-safe (engine threads write, revalidation reads): one monitor,
/// O(1) per operation.
class FlowTable(private val capacity: Int = DEFAULT_CAPACITY) {
    companion object {
        const val DEFAULT_CAPACITY = 4096
    }

    private val map = object : LinkedHashMap<String, Int>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Int>?): Boolean {
            val drop = size > capacity
            if (drop) evictions++
            return drop
        }
    }

    /// Entries dropped because the table was full (diagnostics / tests).
    @Volatile var evictions = 0L
        private set

    fun put(key: String, uid: Int) = synchronized(map) { map[key] = uid }

    fun get(key: String): Int? = synchronized(map) { map[key] }

    fun remove(key: String) {
        synchronized(map) { map.remove(key) }
    }

    fun clear() = synchronized(map) { map.clear() }

    val size: Int get() = synchronized(map) { map.size }

    /// zeptun's flow key: protocol + both endpoints (IPv4 or IPv6 bytes).
    /// Must be built identically at flow open, close and revalidation.
    fun key(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int): String {
        val sb = StringBuilder(48).append(proto).append('|')
        for (b in src) sb.append(b.toInt() and 0xff).append('.')
        sb.append(':').append(sport).append('>')
        for (b in dst) sb.append(b.toInt() and 0xff).append('.')
        return sb.append(':').append(dport).toString()
    }
}
