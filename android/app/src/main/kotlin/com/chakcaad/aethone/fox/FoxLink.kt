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

    /// M4 S2: core_api the core loaded in THIS :fox instance reported in its
    /// LOAD reply; 0 = not loaded here (fresh instance, death, unbind).
    var coreApi: Int = 0
        private set

    /// CORE-API-2 rev 2.1 (§9.1): the core in THIS :fox instance reported
    /// capability `credential_ack` in its latest Status-shaped reply. Only
    /// then may MSG_ACK_CREDENTIAL be sent and `guardian.credential_ack` set.
    var credentialAck: Boolean = false
        private set

    /// §9.2 core instance (16 hex) from the latest Status-shaped reply.
    var coreInstance: String? = null
        private set

    /// M4.6.1: the core in THIS :fox instance reported session_exchange +
    /// session_end + credential_ack (FoxCoreStatus.supportsBrowserSignIn).
    var browserSignIn: Boolean = false
        private set

    private fun forgetCore() {
        coreApi = 0
        credentialAck = false
        browserSignIn = false
        coreInstance = null
    }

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
        forgetCore()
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
        forgetCore()
        serviceInstance = null
        if (state != State.UNBOUND) state = State.DEAD
        return o
    }

    @Synchronized fun onUnbound() {
        outstanding = null
        listenerUp = false
        forgetCore()
        serviceInstance = null
        state = State.UNBOUND
    }

    /// Why [begin] would refuse an api-2-only request right now (null = it
    /// would not refuse it for that reason). For the client's error text.
    @Synchronized fun guardianRefusal(op: String): String? =
        FoxBundledCore.guardianCallProblem(state == State.LOADED || state == State.RUNNING, coreApi, op)

    /// Why MSG_EXCHANGE_SESSION / MSG_END_SESSION would be refused now (null = allowed).
    @Synchronized fun signInRefusal(): String? = guardianRefusal("exchange-session")
        ?: if (!browserSignIn) "${FoxFailurePolicy.E_UNSUPPORTED}: browser sign-in needs core capabilities ${FoxCoreStatus.CAP_SESSION_EXCHANGE}+${FoxCoreStatus.CAP_SESSION_END}+${FoxCoreStatus.CAP_CREDENTIAL_ACK} (CORE-API-2 rev 2.3 draft; the pinned release core is rev 2.1)"
        else if (state == State.RUNNING) "${FoxFailurePolicy.E_STATE}: a Fox session is running" else null

    /// Why MSG_ACK_CREDENTIAL would be refused now (null = allowed).
    @Synchronized fun ackRefusal(): String? = guardianRefusal("ack-credential")
        ?: if (!credentialAck) "${FoxFailurePolicy.E_UNSUPPORTED}: ack-credential needs core capability ${FoxCoreStatus.CAP_CREDENTIAL_ACK} (CORE-API-2 rev 2.1)" else null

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
            // M4 S2: REFRESH/TAKE_CREDENTIAL exist only in core_api >= 2 and
            // only once the core is loaded in this instance; refused locally
            // otherwise (never sent to an api-1 core).
            State.LOADED, State.RUNNING -> when (what) {
                FoxIpc.MSG_REFRESH, FoxIpc.MSG_TAKE_CREDENTIAL -> FoxBundledCore.guardianCapable(coreApi)
                // rev 2.1: only once the core in THIS instance reported the capability
                FoxIpc.MSG_ACK_CREDENTIAL -> FoxBundledCore.guardianCapable(coreApi) && credentialAck
                // M4.6.1: never while a Fox session runs; only a sign-in-capable core
                FoxIpc.MSG_EXCHANGE_SESSION, FoxIpc.MSG_END_SESSION ->
                    state == State.LOADED && FoxBundledCore.guardianCapable(coreApi) && browserSignIn
                else -> true
            }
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
        // rev 2.1: every Start/Stop/Status/Refresh reply (failed ones too)
        // says which instance answered and what it can do (§9.4).
        if (o.what == FoxIpc.MSG_START || o.what == FoxIpc.MSG_STOP || o.what == FoxIpc.MSG_STATUS || o.what == FoxIpc.MSG_REFRESH) observeCore(json)
        if (!ok) return
        when (o.what) {
            FoxIpc.MSG_LOAD -> {
                if (state == State.BOUND) state = State.LOADED
                coreApi = FoxIpc.loadedApi(json)
            }
            FoxIpc.MSG_START -> listenerUp = false // must be confirmed by STATUS
            // a successful refresh reply is a Status of the running session
            FoxIpc.MSG_STATUS, FoxIpc.MSG_REFRESH -> {
                listenerUp = FoxIpc.statusListening(json)
                if (state == State.LOADED || state == State.RUNNING) state = if (listenerUp) State.RUNNING else State.LOADED
            }
            FoxIpc.MSG_STOP -> {
                listenerUp = false
                if (state == State.RUNNING) state = State.LOADED
            }
            FoxIpc.MSG_SHUTDOWN -> {
                listenerUp = false
                forgetCore()
                state = State.UNBOUND
            }
        }
    }

    private fun observeCore(json: String?) {
        if (coreApi < 2) return
        val st = FoxCoreStatus.parse(json) ?: return
        val inst = st.instance
        if (inst != null && coreInstance != null && inst != coreInstance) {
            // a different core process answered on this binding: never carry
            // the previous instance's capability over
            credentialAck = false
            browserSignIn = false
        }
        if (inst != null) coreInstance = inst
        credentialAck = st.supportsCredentialAck && inst != null
        browserSignIn = st.supportsBrowserSignIn && inst != null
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
    /// M4 S2 (core_api 2): FoxRefresh(request) → Status JSON.
    const val MSG_REFRESH = 7
    /// M4 S2 (core_api 2): FoxTakeCredential() → the only reply with a secret.
    const val MSG_TAKE_CREDENTIAL = 8
    /// CORE-API-2 rev 2.1 §9.6: FoxAckCredential(req) → Ack reply (no secret).
    /// Sent only when the loaded core reported capability credential_ack.
    const val MSG_ACK_CREDENTIAL = 9
    /// M4.6.1: CORE-API-2 rev 2.2 §10 FoxExchangeSession(req) → Exchange
    /// reply (no secret). Sent only when the core in THIS :fox reported
    /// capabilities session_exchange + session_end + credential_ack, and
    /// only while no Fox session runs (LOADED, never RUNNING).
    const val MSG_EXCHANGE_SESSION = 10
    /// M4.6.1: CORE-API-2 rev 2.3 DRAFT §11 FoxEndSession(req) (no secret).
    const val MSG_END_SESSION = 11

    const val KEY_OK = "ok"
    const val KEY_JSON = "json"
    const val KEY_ERROR = "error"
    const val KEY_CONFIG = "config"
    const val KEY_PID = "pid"
    const val KEY_INSTANCE = "instance"
    /// M4 S2: the FoxRefresh request JSON (MSG_REFRESH only).
    const val KEY_REQUEST = "request"

    /// M4 S2: api-2 configs carry FxA tokens of up to 4096 chars each
    /// (refresh + head-start access token) plus resolvers etc.; 16 KiB keeps
    /// a bound far below the Binder transaction limit. (api 1: 4096.)
    const val MAX_CONFIG_CHARS = 16_384
    const val MAX_REQUEST_CHARS = 16_384
    const val MAX_ACK_CHARS = 256

    fun isKnownRequest(what: Int) = what in MSG_LOAD..MSG_END_SESSION

    /// core_api from a LOAD reply ({"version":..,"api":N,..}); 0 = unknown.
    fun loadedApi(json: String?): Int {
        val m = try {
            json?.let { MiniJson.parse(it, 2) as? Map<*, *> }
        } catch (_: Exception) {
            null
        } ?: return 0
        val a = m["api"] as? Long ?: return 0
        return if (a in 1..1000) a.toInt() else 0
    }

    /// Server-side gate for every incoming Message. Returns null when
    /// acceptable, else the refusal reason.
    ///  * sending uid must be exactly this app's uid (-1 = unknown is refused;
    ///    minSdk 24 always fills Message.sendingUid for cross-process sends);
    ///  * a reply Messenger is required;
    ///  * known request code only;
    ///  * START needs a bounded config that is a JSON object listening on
    ///    127.0.0.1 with non-empty credentials; M4 S2: optionally
    ///    `mode` direct|guardian and, for guardian only, a `guardian` object
    ///    with exactly one of refresh_token/session_token and the optional
    ///    CORE-API-2 §3 fields within their bounds ([FoxConfigRules]);
    ///    unknown keys at any level are refused;
    ///  * REFRESH needs a bounded request ([FoxConfigRules.refreshProblem]);
    ///  * nothing else carries data, and NO request may carry a file path
    ///    (the service loads only the bundled library, by name, from
    ///    nativeLibraryDir).
    /// [config] is the payload of the request: the START config or the
    /// REFRESH request. Reasons never contain a value from it.
    fun validate(what: Int, sendingUid: Int, myUid: Int, hasReplyTo: Boolean, dataKeys: Set<String>, config: String?): String? {
        if (sendingUid == -1 || sendingUid != myUid) return "caller uid refused"
        if (!hasReplyTo) return "no reply messenger"
        if (!isKnownRequest(what)) return "unknown request $what"
        val allowedKeys = when (what) {
            MSG_START -> setOf(KEY_CONFIG)
            MSG_REFRESH, MSG_ACK_CREDENTIAL, MSG_EXCHANGE_SESSION, MSG_END_SESSION -> setOf(KEY_REQUEST)
            else -> emptySet()
        }
        if (!allowedKeys.containsAll(dataKeys)) return "unexpected request data"
        if (what == MSG_START) {
            val c = config ?: return "no config"
            if (c.length > MAX_CONFIG_CHARS) return "config too large"
            val m = parseObject(c) ?: return "config not a JSON object"
            return FoxConfigRules.startProblem(m)
        }
        if (what == MSG_REFRESH) {
            val c = config ?: return "no request"
            if (c.length > MAX_REQUEST_CHARS) return "request too large"
            val m = parseObject(c) ?: return "request not a JSON object"
            return FoxConfigRules.refreshProblem(m)
        }
        if (what == MSG_EXCHANGE_SESSION || what == MSG_END_SESSION) {
            val c = config ?: return "no request"
            if (c.length > MAX_REQUEST_CHARS) return "request too large"
            val m = parseObject(c) ?: return "request not a JSON object"
            return if (what == MSG_EXCHANGE_SESSION) FoxExchangeRequest.problem(m) else FoxEndSessionRequest.problem(m)
        }
        if (what == MSG_ACK_CREDENTIAL) {
            val c = config ?: return "no request"
            if (c.length > MAX_ACK_CHARS) return "request too large"
            val m = parseObject(c) ?: return "request not a JSON object"
            return FoxAckRequest.problem(m)
        }
        return null
    }

    // depth 4: config → guardian → credential / transports → values
    private fun parseObject(c: String): Map<*, *>? = try {
        MiniJson.parse(c, 4) as? Map<*, *>
    } catch (_: Exception) {
        null
    }

    /// M3.2 port contract (core_api 1 and 2, internal/host): a successful START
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

    /// M4.3: the `ok` field of a core reply, null when the reply is absent,
    /// not a JSON object, or `ok` is not a boolean.
    fun coreReplyOkField(json: String?): Boolean? {
        if (json == null || json.length > 64 * 1024) return null
        val m = try {
            MiniJson.parse(json, 6) as? Map<*, *>
        } catch (_: Exception) {
            null
        } ?: return null
        return m["ok"] as? Boolean
    }

    /// A core reply counts as success ONLY when it is a JSON object with
    /// `"ok": true` — a NULL (JNI OOM path), empty, truncated or non-JSON
    /// reply, or one whose `ok` is not literally true, is a failure.
    fun coreReplyOk(json: String?): Boolean = coreReplyOkField(json) == true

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
