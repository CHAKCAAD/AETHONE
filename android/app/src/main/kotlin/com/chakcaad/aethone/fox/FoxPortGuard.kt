package com.chakcaad.aethone.fox

/// M4.3 C1 — Family Shield guard of the Fox SOCKS listener
/// ([FoxPorts.FOX_SOCKS] = 1824). Pure JVM (unit-tested); main process.
///
/// What protects 1824 (source-verified against AETHONE-fox-core @2ebf39d,
/// docs/FOX-SHIELD.md):
///  * the core binds `tcp4 127.0.0.1:<port>` ONLY — internal/socks5.Listen
///    refuses any other host before a socket exists (ErrNotLoopback) and
///    internal/host.parse refuses a config whose listen_host is not
///    127.0.0.1; the app's FoxConfigRules refuses it before the IPC as well
///    and FoxIpc.boundPort refuses a reply that is not on 127.0.0.1;
///  * RFC 1929 is mandatory in the core: the no-auth method is never offered
///    (a greeting without 0x02 gets [5, 0xFF]); the per-session password is
///    16..255 bytes (FoxSession: 256-bit random hex) and is compared in
///    constant time.
///
/// The guard is NOT a listener of its own (unlike shield/LoopbackGuard): it
/// is the runtime record that the core's auth is in force for one port, so
/// Family Shield's status can account for 1824 like the other engine ports.
/// The status still trusts nothing on this record alone: a port counts as
/// guarded only when it is armed here AND the foreign no-auth probe was
/// refused (LoopbackSession.guarded).
///
/// Lifecycle (driven by [FoxCoreClient.activeSession]):
///  * ARMED only after a START whose reply passed the port contract
///    (bound port, 127.0.0.1) — i.e. only while Fox runs;
///  * RELEASED on STOP, SHUTDOWN/unbind, a port-contract failure, a
///    session the core ended itself (FoxGuardianEngine → CORE_STOPPED) and on
///    :fox death (binder death / onServiceDisconnected → [Release.FOX_DIED]).
///    A :fox crash closes the listener with the process (the kernel closes
///    its sockets), so after FOX_DIED the port is either closed, or — if
///    another app grabbed it — listening WITHOUT a guard, which the shield
///    status reports as exposed (fail-closed, never "guarded");
///  * independent of the kill switch: the kill switch holds the TUN, the
///    guard describes the loopback listener; neither changes the other.
object FoxPortGuard {
    /// The `guard` label Family Shield shows for a port armed here.
    const val GUARD = "fox-core-auth"

    /// Detail token of the precise busy-port START error.
    const val PORT_BUSY = "port_busy"

    enum class Release(val wire: String) {
        STOP("stop"),
        UNBIND("unbind"),
        FOX_DIED("fox-died"),
        CONTRACT("port-contract"),
        REPLACED("replaced"),
        /// M4.3 sync: the core ended the session itself (Status stopped).
        CORE_STOPPED("core-stopped"),
    }

    data class Armed(val port: Int, val owner: Any, val sinceMs: Long)

    data class Snapshot(val armedPorts: List<Int>, val lastRelease: Release?, val lastReleasedPort: Int?) {
        fun toMap(): Map<String, Any?> = linkedMapOf(
            "armed" to armedPorts.map { it.toLong() },
            "last_release" to lastRelease?.wire,
            "last_released_port" to lastReleasedPort?.toLong(),
        )
    }

    private val armed = LinkedHashMap<Int, Armed>()
    private var lastRelease: Release? = null
    private var lastReleasedPort: Int? = null

    /// [owner] (one FoxCoreClient) ran a START that bound [port] on 127.0.0.1.
    /// An owner holds at most one port: a new arm releases its previous one.
    @Synchronized
    fun arm(owner: Any, port: Int, nowMs: Long = System.currentTimeMillis()) {
        require(port in 1..65535) { "port $port" }
        releaseLocked(owner, Release.REPLACED)
        armed[port] = Armed(port, owner, nowMs)
    }

    /// Releases whatever [owner] armed (no-op when nothing is armed).
    @Synchronized
    fun release(owner: Any, reason: Release) = releaseLocked(owner, reason)

    private fun releaseLocked(owner: Any, reason: Release) {
        val it = armed.values.iterator()
        while (it.hasNext()) {
            val a = it.next()
            if (a.owner === owner) {
                it.remove()
                lastRelease = reason
                lastReleasedPort = a.port
            }
        }
    }

    /// The guard label for [port] while Fox's core holds it with auth, else null.
    @Synchronized
    fun guardFor(port: Int): String? = if (armed.containsKey(port)) GUARD else null

    @Synchronized
    fun snapshot(): Snapshot = Snapshot(armed.keys.sorted(), lastRelease, lastReleasedPort)

    /// Tests only.
    @Synchronized
    internal fun resetForTest() {
        armed.clear()
        lastRelease = null
        lastReleasedPort = null
    }

    /// The core reports a bind failure as `E_CONFIG` whose message is Go's
    /// net error, e.g. `listen tcp4 127.0.0.1:1824: bind: address already in
    /// use` (api 2: `error_code` + `error`; the api-1 PoC: `error` only).
    fun isAddressInUse(text: String?): Boolean {
        if (text.isNullOrEmpty()) return false
        val t = text.lowercase()
        return "address already in use" in t || "eaddrinuse" in t
    }

    /// Precise START failure for a busy [port], or null when the failure is
    /// something else. Keeps the core's class (E_CONFIG = usage, never counts
    /// toward the crash-loop hold) and names the port. Reads the transport
    /// error and the core's reply JSON (an api-1 core puts the message only
    /// in its JSON `error`).
    fun busyPortError(port: Int, error: String?, json: String?): String? {
        val coreText = FoxCoreStatus.parse(json)?.let { st -> listOfNotNull(st.error, st.lastError?.message).joinToString(" ") }
        if (!isAddressInUse(error) && !isAddressInUse(coreText)) return null
        val where = if (port > 0) "127.0.0.1:$port" else "the requested loopback port"
        return "${FoxFailurePolicy.E_CONFIG}: $PORT_BUSY: $where is already in use by another listener; Fox did not start " +
            "(nothing was bound, no guard armed). Free the port or stop the app/engine holding it, then retry."
    }
}
