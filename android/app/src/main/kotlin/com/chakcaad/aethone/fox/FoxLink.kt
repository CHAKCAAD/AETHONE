package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson

/// Pure-JVM lifecycle + request bookkeeping for the main-process side of the
/// :fox link (driven by [FoxCoreClient]; unit-tested without Android).
///
/// * One request at a time (the client serialises calls); each request has a
///   fresh id and carries the link generation. A reply is accepted only if
///   it matches the ONE outstanding (generation, id, what) and comes from the
///   service instance seen at connect time — late replies after a timeout,
///   replies from a previous :fox process and forged ids are dropped.
/// * "Connected" is reported ONLY after start succeeded AND a status reply
///   says the listener is up ([isConnected]); never on bind or load alone.
/// * Binder death / onServiceDisconnected fails the in-flight request and
///   moves to DEAD; reconnect = a new generation.
/// * A timeout leaves the service in an unknown state: UNRESPONSIVE, which
///   requires a :fox restart before any further request.
class FoxLink {
    enum class State { UNBOUND, BINDING, BOUND, LOADED, RUNNING, UNRESPONSIVE, DEAD }

    data class Outstanding(val generation: Int, val id: Int, val what: Int)

    var state: State = State.UNBOUND
        private set
    var generation: Int = 0
        private set
    var serviceInstance: Long? = null
        private set
    var outstanding: Outstanding? = null
        private set
    private var nextId = 1
    private var listenerUp = false

    @Synchronized fun onBindRequested(): Boolean {
        if (state == State.BINDING || state == State.BOUND || state == State.LOADED || state == State.RUNNING) return false
        state = State.BINDING
        return true
    }

    /// The binder arrived; [instance] = the service's per-process nonce (from
    /// the first PING reply). Starts a new generation.
    @Synchronized fun onConnected(instance: Long): Int {
        generation++
        serviceInstance = instance
        outstanding = null
        listenerUp = false
        state = State.BOUND
        return generation
    }

    /// Bind refused (feature off) or failed.
    @Synchronized fun onBindFailed() {
        state = State.UNBOUND
        serviceInstance = null
    }

    /// binderDied / onServiceDisconnected. Returns the request that was in
    /// flight (the caller fails it).
    @Synchronized fun onDisconnected(): Outstanding? {
        val o = outstanding
        outstanding = null
        listenerUp = false
        serviceInstance = null
        if (state != State.UNBOUND) state = State.DEAD
        return o
    }

    @Synchronized fun onUnbound() {
        outstanding = null
        listenerUp = false
        serviceInstance = null
        state = State.UNBOUND
    }

    /// Reserves the single request slot. Null = refused (not bound, busy,
    /// unresponsive, or a request that the state does not allow).
    @Synchronized fun begin(what: Int): Outstanding? {
        if (outstanding != null) return null
        val allowed = when (state) {
            // M3.2: START/STOP/STATUS need a core loaded IN THIS :fox
            // instance. A fresh process (system kill, TTL retire, crash) is
            // BOUND again after onConnected, so a START there is refused
            // locally instead of failing with "core not loaded" in :fox.
            State.BOUND -> what == FoxIpc.MSG_LOAD || what == FoxIpc.MSG_PING || what == FoxIpc.MSG_SHUTDOWN
            State.LOADED, State.RUNNING -> true
            else -> false
        }
        if (!allowed) return null
        if (!FoxIpc.isKnownRequest(what)) return null
        val o = Outstanding(generation, nextId++, what)
        if (nextId == Int.MAX_VALUE) nextId = 1
        outstanding = o
        return o
    }

    enum class ReplyVerdict { ACCEPT, STALE, FOREIGN_INSTANCE }

    @Synchronized fun onReply(generation: Int, id: Int, what: Int, instance: Long): ReplyVerdict {
        val o = outstanding ?: return ReplyVerdict.STALE
        if (o.generation != generation || o.id != id || o.what != what) return ReplyVerdict.STALE
        if (serviceInstance != instance) return ReplyVerdict.FOREIGN_INSTANCE
        return ReplyVerdict.ACCEPT
    }

    /// The accepted reply for [o] was processed; updates the lifecycle.
    @Synchronized fun complete(o: Outstanding, ok: Boolean, json: String?) {
        if (outstanding != o) return
        outstanding = null
        if (!ok) return
        when (o.what) {
            FoxIpc.MSG_LOAD -> if (state == State.BOUND) state = State.LOADED
            FoxIpc.MSG_START -> listenerUp = false // must be confirmed by STATUS
            FoxIpc.MSG_STATUS -> {
                listenerUp = FoxIpc.statusListening(json)
                if (state == State.LOADED || state == State.RUNNING) state = if (listenerUp) State.RUNNING else State.LOADED
            }
            FoxIpc.MSG_STOP -> {
                listenerUp = false
                if (state == State.RUNNING) state = State.LOADED
            }
            FoxIpc.MSG_SHUTDOWN -> {
                listenerUp = false
                state = State.UNBOUND
            }
        }
    }

    @Synchronized fun onTimeout(o: Outstanding) {
        if (outstanding != o) return
        outstanding = null
        listenerUp = false
        state = State.UNRESPONSIVE
    }

    @Synchronized fun isConnected(): Boolean = state == State.RUNNING && listenerUp

    @Synchronized fun needsRestart(): Boolean = state == State.UNRESPONSIVE || state == State.DEAD
}

/// IPC protocol constants + validation shared by [FoxCoreService] (":fox")
/// and [FoxCoreClient]. Pure JVM.
object FoxIpc {
    const val MSG_LOAD = 1
    const val MSG_START = 2
    const val MSG_STOP = 3
    const val MSG_STATUS = 4
    const val MSG_SHUTDOWN = 5
    const val MSG_PING = 6

    const val KEY_OK = "ok"
    const val KEY_JSON = "json"
    const val KEY_ERROR = "error"
    const val KEY_CONFIG = "config"
    const val KEY_PID = "pid"
    const val KEY_INSTANCE = "instance"

    const val MAX_CONFIG_CHARS = 4096

    fun isKnownRequest(what: Int) = what in MSG_LOAD..MSG_PING

    /// Server-side gate for every incoming Message. Returns null when
    /// acceptable, else the refusal reason.
    ///  * sending uid must be exactly this app's uid (-1 = unknown is refused;
    ///    minSdk 24 always fills Message.sendingUid for cross-process sends);
    ///  * a reply Messenger is required;
    ///  * known request code only;
    ///  * START needs a bounded config that is a JSON object listening on
    ///    127.0.0.1 with non-empty credentials; nothing else carries data,
    ///    and NO request may carry a file path (the service loads only the
    ///    bundled library, by name, from nativeLibraryDir).
    fun validate(what: Int, sendingUid: Int, myUid: Int, hasReplyTo: Boolean, dataKeys: Set<String>, config: String?): String? {
        if (sendingUid == -1 || sendingUid != myUid) return "caller uid refused"
        if (!hasReplyTo) return "no reply messenger"
        if (!isKnownRequest(what)) return "unknown request $what"
        val allowedKeys = if (what == MSG_START) setOf(KEY_CONFIG) else emptySet()
        if (!allowedKeys.containsAll(dataKeys)) return "unexpected request data"
        if (what == MSG_START) {
            val c = config ?: return "no config"
            if (c.length > MAX_CONFIG_CHARS) return "config too large"
            val m = try {
                MiniJson.parse(c, 2) as? Map<*, *>
            } catch (_: Exception) {
                null
            } ?: return "config not a JSON object"
            if (m["listen_host"] != "127.0.0.1") return "listen_host must be 127.0.0.1"
            val port = m["listen_port"] as? Long ?: return "listen_port"
            if (port < 0 || port > 65535) return "listen_port"
            if ((m["socks_username"] as? String).isNullOrEmpty() || (m["socks_password"] as? String).isNullOrEmpty()) return "credentials required"
            if (m.keys.any { it !in setOf("listen_host", "listen_port", "socks_username", "socks_password") }) return "unknown config key"
        }
        return null
    }

    /// M3.2 port contract (core_api 1, internal/host): a successful START
    /// reply names the address the core REALLY bound in "listen". That port
    /// is the only one a client may dial:
    ///  * listen must be 127.0.0.1:N with N in 1..65535;
    ///  * an explicit request (1..65535) must be honoured exactly;
    ///  * a request for 0 (ephemeral) takes whatever N the kernel chose.
    /// Returns N, or an "E_START: ..." reason (the caller stops the listener).
    sealed class Bound {
        data class Port(val port: Int) : Bound()
        data class Invalid(val reason: String) : Bound()
    }

    fun boundPort(requested: Int, startJson: String?): Bound {
        val m = try {
            startJson?.let { MiniJson.parse(it, 4) as? Map<*, *> }
        } catch (_: Exception) {
            null
        } ?: return Bound.Invalid("E_START: start reply is not a JSON object")
        if (m["ok"] != true) return Bound.Invalid("E_START: core refused start")
        val listen = m["listen"] as? String ?: return Bound.Invalid("E_START: start reply has no listen address")
        if (!listen.startsWith("127.0.0.1:")) return Bound.Invalid("E_START: listener not on loopback")
        val n = listen.substringAfter("127.0.0.1:").toIntOrNull() ?: return Bound.Invalid("E_START: bad listen port")
        if (n !in 1..65535) return Bound.Invalid("E_START: bad listen port $n")
        if (requested != 0 && n != requested) return Bound.Invalid("E_START: core bound $n, requested $requested")
        return Bound.Port(n)
    }

    /// core status JSON (core_api 1, internal/host): {"ok":true,"state":"running","listen":"127.0.0.1:N",...}
    fun statusListening(json: String?): Boolean {
        if (json == null) return false
        val m = try {
            MiniJson.parse(json, 4) as? Map<*, *>
        } catch (_: Exception) {
            null
        } ?: return false
        return m["ok"] == true && m["state"] == "running" && (m["listen"] as? String)?.startsWith("127.0.0.1:") == true
    }
}
