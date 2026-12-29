package com.chakcaad.aethone.fox

/// M4.3 sync — the network side of ONE guardian session owner
/// ([FoxGuardianEngine]), wiring Workstream B into Workstream A. Pure JVM:
/// the platform reaches it only through [underlay] and [followerFactory]
/// (Android: [FoxGuardianNetAndroid.create] → [FoxUnderlayProbe.current] and
/// [FoxNetworkFollower]).
///
///  * [options]: every guardian START is built by [FoxStartConfigBuilder.guardian]
///    on the underlay read at that moment, with [dnsMemory] and the
///    `credential_ack` opt-in the engine decided (true only with the capability)
///    — `dns` / `dns_system_fallback` are never a caller's guess (G-3).
///  * [onStartResult] / [onRefreshResult]: the outcome is recorded in
///    [dnsMemory] (a DoH-only `no_network` on a present, validated network
///    turns the system fallback on for the next start on THAT network).
///  * a successful START starts the follower (G-4) on the start's underlay;
///    every end of the session (stop, sign-out, failed start, core stopped,
///    :fox died) stops it. Decisions go to the engine ([attach]).
///
/// Holds no token: plans carry DoH URLs and flags, underlays carry flags and
/// an opaque digest.
interface FoxSessionFollower {
    fun start(initial: FoxUnderlay?)
    fun stop()
}

class FoxGuardianNet(
    private val underlay: () -> FoxUnderlay?,
    val dnsMemory: FoxDnsMemory = FoxDnsMemory(),
    private val dnsPreference: FoxDnsPreference = FoxDnsPreference.AUTO,
    private val endpoint: String? = null,
    private val server: String? = null,
    private val startTimeoutMs: Int? = null,
    private val connectTimeoutMs: Int? = null,
    /// (running plan, decision sink) → the follower of one session; null = no following.
    private val followerFactory: ((() -> FoxDnsPlan?, (FoxNetDecision, FoxUnderlay) -> Unit) -> FoxSessionFollower)? = null,
) {
    private val lock = Any()
    private var pendingNet: FoxUnderlay? = null
    private var pendingPlan: FoxDnsPlan? = null
    private var pendingSet = false
    @Volatile private var runningNet: FoxUnderlay? = null
    @Volatile private var runningPlan: FoxDnsPlan? = null
    private var follower: FoxSessionFollower? = null
    @Volatile private var sink: ((FoxNetDecision, FoxUnderlay) -> Unit)? = null

    /// The DNS plan the running session was started with (null = none).
    val plan: FoxDnsPlan? get() = runningPlan
    val following: Boolean get() = synchronized(lock) { follower != null }

    fun attach(onDecision: (FoxNetDecision, FoxUnderlay) -> Unit) { sink = onDecision }

    /// The guardian options of the next START (FoxGuardianEngine's `options`).
    fun options(credential: FoxCredential, credentialAck: Boolean): FoxGuardianConfig {
        val net = runCatching { underlay() }.getOrNull()
        val (cfg, plan) = FoxStartConfigBuilder.guardian(
            credential, net, dnsPreference, dnsMemory,
            endpoint = endpoint, server = server,
            startTimeoutMs = startTimeoutMs, connectTimeoutMs = connectTimeoutMs,
            credentialAck = credentialAck,
        )
        synchronized(lock) { pendingNet = net; pendingPlan = plan; pendingSet = true }
        return cfg
    }

    /// After the START built by [options]. [st] = its Status reply (null when :fox died).
    fun onStartResult(ok: Boolean, st: FoxCoreStatus?) {
        val net: FoxUnderlay?
        val plan: FoxDnsPlan?
        synchronized(lock) {
            if (!pendingSet) return
            net = pendingNet; plan = pendingPlan
            pendingNet = null; pendingPlan = null; pendingSet = false
        }
        if (plan != null && st != null) dnsMemory.record(net, plan, if (ok) null else failureDetail(st))
        if (ok && plan != null) {
            runningNet = net; runningPlan = plan
            startFollower(net)
        } else {
            onSessionEnded()
        }
    }

    /// After a FoxRefresh of the running session ([net] = the network it ran on, if known).
    fun onRefreshResult(ok: Boolean, st: FoxCoreStatus?, net: FoxUnderlay? = null) {
        val plan = runningPlan ?: return
        if (st == null) return
        if (net != null) runningNet = net
        dnsMemory.record(net ?: runningNet, plan, if (ok) null else failureDetail(st))
    }

    /// Every end of the session: the follower stops, the plan is forgotten.
    fun onSessionEnded() {
        val f: FoxSessionFollower?
        synchronized(lock) { f = follower; follower = null }
        runningPlan = null
        runningNet = null
        f?.let { runCatching { it.stop() } }
    }

    private fun startFollower(initial: FoxUnderlay?) {
        val factory = followerFactory ?: return
        val f: FoxSessionFollower
        synchronized(lock) {
            if (follower != null) return
            f = factory({ runningPlan }) { d, n -> sink?.invoke(d, n) }
            follower = f
        }
        runCatching { f.start(initial) }
    }

    companion object {
        /// The failure detail DoH memory reads (CORE-API-2 last_error.detail, else error_code).
        internal fun failureDetail(st: FoxCoreStatus): String =
            st.lastError?.detail ?: st.lastError?.code ?: st.errorCode ?: "failed"
    }
}
