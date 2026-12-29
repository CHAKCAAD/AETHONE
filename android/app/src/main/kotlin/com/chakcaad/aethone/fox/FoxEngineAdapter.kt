package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.vault.VaultState

/// M4.4 (docs/M4.4-FOX-ENGINE-WIRING.md §3.1) — the app-facing side of ONE
/// Fox guardian session: gate + sign-in refusal, start/stop/status/probe
/// and the typed error mapping the `aethone/fox` channel hands to Dart.
/// Pure JVM (unit-tested); [FoxEngineOwner] is its Android host.
///
/// Refusals happen BEFORE any engine work: with the gate off nothing is
/// constructed ([engine] is a factory called on the first gated start), so
/// no :fox bind, no vault open, no core load. Every reply is a map of flags,
/// codes, ports and counters — never a token and never the SOCKS secret.
class FoxEngineAdapter(
    private val gate: Gate,
    /// Vault state of the production vault; called only with the gate on.
    private val vaultState: () -> VaultState,
    /// Builds the engine on first use (gate on, vault ready).
    private val engine: () -> FoxEngineDriver,
    /// The session the :fox client holds right now (bound port + creds), or null.
    private val session: () -> FoxSession?,
    private val log: (String) -> Unit = {},
) {
    /// The experimental gate (FoxFeature on Android).
    interface Gate {
        /// The runtime flag (default OFF) AND release readiness.
        fun enabled(): Boolean
        fun debuggable(): Boolean
    }

    companion object {
        /// The flag is off (or a release build): Fox does not exist for this user.
        const val E_DISABLED = FoxFailurePolicy.E_DISABLED
        /// No committed credential in the vault ("Fox is not signed in").
        const val E_NOT_SIGNED_IN = "E_NOT_SIGNED_IN"
        const val E_VAULT = FoxGuardianEngine.E_VAULT
        /// :fox died under a running session (binder death / serviceDied).
        const val E_FOX_DIED = "E_FOX_DIED"
        /// A precise 1824-is-busy START failure (E_CONFIG + port_busy detail).
        const val E_PORT_BUSY = "E_PORT_BUSY"

        /// Fox's only listener; the TUN rules (FoxTunGate) are keyed on it.
        val PORT: Int get() = FoxPorts.FOX_SOCKS

        /// Kotlin code → the Dart `FoxErrorKind` wire name (§3.2). Unknown → "unknown".
        fun kindOf(code: String?): String = when (code) {
            E_DISABLED -> "disabled"
            E_NOT_SIGNED_IN -> "notSignedIn"
            E_VAULT -> "vault"
            FoxFailurePolicy.E_AUTH -> "auth"
            FoxFailurePolicy.E_UPSTREAM -> "upstream"
            FoxFailurePolicy.E_NET_TIMEOUT -> "timeout"
            FoxFailurePolicy.E_QUOTA -> "quota"
            FoxFailurePolicy.E_REGION -> "region"
            E_PORT_BUSY -> "portBusy"
            FoxFailurePolicy.E_CONFIG -> "config"
            FoxFailurePolicy.E_HELD -> "held"
            FoxFailurePolicy.E_UNSUPPORTED, FoxFailurePolicy.E_API, FoxFailurePolicy.E_LOAD,
            FoxFailurePolicy.E_NO_CORE, FoxFailurePolicy.E_START -> "unsupported"
            FoxFailurePolicy.E_STATE -> "state"
            FoxFailurePolicy.E_IPC, FoxFailurePolicy.E_RESTART -> "ipc"
            E_FOX_DIED -> "foxDied"
            else -> "unknown"
        }

        /// The engine reports "no committed credential" as E_AUTH (its
        /// E_SIGN_IN); the app names it what it is.
        private const val NO_CREDENTIAL_DETAIL = "no committed credential"

        fun vaultWire(vs: VaultState?): String = when (vs) {
            null -> "unknown"
            is VaultState.Ready -> "ready"
            is VaultState.Empty -> "empty"
            is VaultState.RecoveryRequired -> "recovery_required:${vs.reason}"
            VaultState.Unavailable -> "unavailable"
        }
    }

    @Volatile private var driver: FoxEngineDriver? = null

    /// A session WE started is up (as far as the last call/tick knows).
    @Volatile var sessionUp: Boolean = false
        private set

    /// The last failure of a running session (watch), cleared by a new start.
    @Volatile private var ended: Pair<String, String>? = null

    private fun fail(code: String, message: String, extra: Map<String, Any?> = emptyMap()): Map<String, Any?> =
        linkedMapOf<String, Any?>("ok" to false, "code" to code, "kind" to kindOf(code), "message" to message.take(300)).apply { putAll(extra) }

    private fun vaultOrNull(): VaultState? = try { vaultState() } catch (t: Throwable) {
        log("vault state unreadable: ${t.javaClass.simpleName}")
        null
    }

    /// The UI's view. Vault read only with the gate on.
    @Synchronized
    fun gate(): Map<String, Any?> {
        val on = gate.enabled()
        val vs = if (on) vaultOrNull() else null
        return linkedMapOf(
            "visible" to on,
            "experimental" to true,
            "debuggable" to gate.debuggable(),
            "signedIn" to (vs is VaultState.Ready),
            "vault" to if (on) vaultWire(vs) else "not_checked",
            "port" to PORT.toLong(),
            "tcpOnly" to true,
        )
    }

    /// Refusal before any engine work, or null when a start may proceed.
    private fun refusal(): Map<String, Any?>? {
        if (!gate.enabled()) return fail(E_DISABLED, "Fox (Experimental) is turned off in this build")
        return when (val vs = vaultOrNull()) {
            is VaultState.Ready -> null
            is VaultState.Empty -> fail(E_NOT_SIGNED_IN, "Fox is not signed in: no committed credential in the vault")
            is VaultState.RecoveryRequired -> fail(E_VAULT, "the Fox credential store needs recovery (${vs.reason})")
            VaultState.Unavailable -> fail(E_VAULT, "the Fox credential store is unavailable right now")
            null -> fail(E_VAULT, "the Fox credential store could not be opened")
        }
    }

    /// Kotlin result → wire code. "no committed credential" → E_NOT_SIGNED_IN;
    /// E_CONFIG with the port_busy detail → E_PORT_BUSY.
    internal fun codeFor(f: FoxGuardianEngine.Result.Failed): String = when {
        f.code == FoxFailurePolicy.E_AUTH && f.detail.contains(NO_CREDENTIAL_DETAIL) -> E_NOT_SIGNED_IN
        f.code == FoxFailurePolicy.E_CONFIG && f.detail.contains(FoxPortGuard.PORT_BUSY) -> E_PORT_BUSY
        else -> f.code
    }

    /// Start the guardian session. Blocks (guardian START). Never throws.
    @Synchronized
    fun start(): Map<String, Any?> {
        refusal()?.let { log("start refused: ${it["code"]}"); return it }
        val d = driver ?: try { engine().also { driver = it } } catch (t: Throwable) {
            return fail(FoxFailurePolicy.E_IPC, "Fox engine could not be created: ${t.javaClass.simpleName}")
        }
        ended = null
        val r = try { d.start() } catch (t: Throwable) {
            return fail(FoxFailurePolicy.E_IPC, "Fox start threw ${t.javaClass.simpleName}")
        }
        return when (r) {
            is FoxGuardianEngine.Result.Failed -> {
                sessionUp = false
                val code = codeFor(r)
                log("start failed: $code")
                fail(code, r.detail, mapOf("state" to (r.status?.state ?: "unknown")))
            }
            is FoxGuardianEngine.Result.Ok -> {
                val s = session()
                val port = s?.boundPort
                if (port != PORT) {
                    // FoxCoreClient enforces the port contract; a session that
                    // is not on 1824 must never be handed to the TUN.
                    runCatching { d.stop(true) }
                    sessionUp = false
                    log("start contract: bound=$port, expected $PORT — stopped")
                    fail(FoxFailurePolicy.E_START, "Fox bound ${port ?: "no port"} instead of 127.0.0.1:$PORT")
                } else {
                    sessionUp = true
                    log("start ok: 127.0.0.1:$port")
                    linkedMapOf("ok" to true, "port" to port.toLong(), "tcpOnly" to true, "state" to (r.status?.state ?: "running"))
                }
            }
        }
    }

    /// Stop (user disconnect / walk cleanup). The credential is persisted
    /// first (engine); if that refuses, the STOP is forced — the tunnel must
    /// go down whatever the vault says (a 2.1 core keeps the token across STOP).
    @Synchronized
    fun stop(): Map<String, Any?> {
        val d = driver
        if (d == null) {
            sessionUp = false
            return linkedMapOf("ok" to true, "stopped" to false)
        }
        val r = try { d.stop(false) } catch (t: Throwable) { FoxGuardianEngine.Result.Failed(FoxFailurePolicy.E_IPC, t.javaClass.simpleName) }
        val out = if (r is FoxGuardianEngine.Result.Failed && session() != null) {
            log("stop refused (${r.code}); forcing")
            runCatching { d.stop(true) }.getOrNull() ?: r
        } else r
        sessionUp = false
        return when (out) {
            is FoxGuardianEngine.Result.Ok -> linkedMapOf("ok" to true, "stopped" to true)
            is FoxGuardianEngine.Result.Failed -> fail(codeFor(out), out.detail, mapOf("stopped" to (session() == null)))
        }
    }

    /// One watch step (owner timer): rotation/renew via the engine; detects a
    /// session the core ended or a dead :fox. Returns the status map.
    @Synchronized
    fun tick(): Map<String, Any?> {
        val d = driver
        if (d == null || !sessionUp) return status()
        val r = try { d.tick() } catch (t: Throwable) { FoxGuardianEngine.Result.Failed(FoxFailurePolicy.E_IPC, t.javaClass.simpleName) }
        val alive = session() != null && (r.status?.running ?: (r is FoxGuardianEngine.Result.Ok))
        if (!alive) {
            sessionUp = false
            val code = when {
                r is FoxGuardianEngine.Result.Failed && r.code == FoxFailurePolicy.E_IPC -> E_FOX_DIED
                r is FoxGuardianEngine.Result.Failed -> codeFor(r)
                session() == null && r.status == null -> E_FOX_DIED
                else -> r.status?.errorCode?.takeIf { it.startsWith("E_") } ?: FoxFailurePolicy.E_UPSTREAM
            }
            val msg = (r as? FoxGuardianEngine.Result.Failed)?.detail ?: "the Fox session ended (${r.status?.state ?: "no status"})"
            ended = code to msg
            log("session ended: $code")
        }
        return status()
    }

    /// Cached view for the Dart watch: no IPC.
    fun status(): Map<String, Any?> {
        val e = ended
        val cred = runCatching { driver?.credentialState()?.toMap() }.getOrNull()
        return linkedMapOf<String, Any?>(
            "running" to sessionUp,
            "port" to if (sessionUp) PORT.toLong() else null,
            "tcpOnly" to true,
            "code" to e?.first,
            "kind" to e?.first?.let(::kindOf),
            "message" to e?.second,
            // flags/counters only (FoxCredentialState holds no token)
            "credential" to cred,
        )
    }

    /// The zeptun RFC 1929 credentials of the live session, for the TUN to
    /// 1824 only. In-memory; never logged, never sent to Dart.
    fun tunnelCredentials(port: Int): Pair<String, String>? {
        if (port != PORT || !sessionUp) return null
        val s = session() ?: return null
        if (s.boundPort != PORT) return null
        return s.username to s.password
    }
}

/// The FoxGuardianEngine calls the adapter needs (fakeable in JVM tests).
interface FoxEngineDriver {
    fun start(): FoxGuardianEngine.Result
    fun stop(force: Boolean): FoxGuardianEngine.Result
    fun tick(): FoxGuardianEngine.Result
    fun credentialState(): FoxCredentialState

    companion object {
        fun of(e: FoxGuardianEngine): FoxEngineDriver = object : FoxEngineDriver {
            override fun start() = e.start()
            override fun stop(force: Boolean) = e.stop(force)
            override fun tick() = e.tick()
            override fun credentialState() = e.credentialState()
        }
    }
}
