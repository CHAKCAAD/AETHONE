package com.chakcaad.aethone.fox

import android.content.Context
import android.util.Log
import android.content.ComponentName
import com.chakcaad.aethone.fox.vault.AndroidVaultIo
import com.chakcaad.aethone.fox.vault.FoxAccountEvent
import com.chakcaad.aethone.fox.vault.FoxAccountMachine
import com.chakcaad.aethone.fox.vault.FoxVault
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/// M4.4 (docs/M4.4-FOX-ENGINE-WIRING.md §3.1) — the ONE main-process owner of
/// a live [FoxGuardianEngine]. Built lazily by the `aethone/fox` channel;
/// its [FoxEngineAdapter] refuses before anything is constructed while the
/// experimental flag is off (FoxFeature: default OFF, never on in a release
/// build) or the vault holds no committed credential.
///
/// Threads: one worker for start/stop/probe (guardian START blocks up to
/// its start timeout), one scheduler for the watch ([WATCH_MS]: rotation
/// TAKE→vault→ACK, renew, session-ended / :fox death detection).
class FoxEngineOwner private constructor(private val app: Context) {
    companion object {
        private const val TAG = "AethoneFox"
        const val WATCH_MS = 5_000L

        @Volatile private var instance: FoxEngineOwner? = null

        fun get(ctx: Context): FoxEngineOwner =
            instance ?: synchronized(this) { instance ?: FoxEngineOwner(ctx.applicationContext).also { instance = it } }

        /// The TUN's RFC 1929 credentials for a tunnel to 1824 (AethoneVpnService).
        /// Never creates the owner: no owner = no Fox session = null.
        fun tunnelCredentials(port: Int): Pair<String, String>? = instance?.adapter?.tunnelCredentials(port)

        /// A per-session fingerprint (no secret) for zeptun's restart key.
        fun tunnelKey(port: Int): String? = tunnelCredentials(port)?.let { "fox" + Integer.toHexString(it.first.hashCode() xor it.second.hashCode()) }
    }

    /// INSTRUMENTATION ONLY (debuggable builds): the guardian options point
    /// at a loopback mock — Guardian endpoint/server, a dead loopback DoH,
    /// no system DNS fallback and, when [accessToken] is set, a synthetic
    /// head-start access token so the core never needs FxA. M4.5: null =
    /// no head start — the core asks FxA first, which only a HARNESS core
    /// (capability test_harness, loopback fake Mozilla) can answer. A release
    /// build refuses to set it.
    class TestUpstream(val endpoint: String, val server: String, val accessToken: String?, val dns: List<String>, val startTimeoutMs: Int = 20_000, val connectTimeoutMs: Int = 5_000) {
        override fun toString() = "TestUpstream(endpoint=$endpoint, server=$server, access=<redacted>)"
    }

    @Volatile private var testUpstream: TestUpstream? = null
    @Volatile private var client: FoxCoreClient? = null
    @Volatile private var vault: FoxVault? = null
    @Volatile var adapter: FoxEngineAdapter? = null
        private set

    val logLines = java.util.Collections.synchronizedList(ArrayList<String>())
    private fun log(s: String) {
        Log.i(TAG, "owner: $s")
        if (logLines.size < 500) logLines += s
    }

    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "aethone-fox-owner").apply { isDaemon = true } }
    private val watchExec: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "aethone-fox-watch").apply { isDaemon = true } }
    @Volatile private var watch: ScheduledFuture<*>? = null

    private val gate = object : FoxEngineAdapter.Gate {
        override fun enabled() = FoxFeature.enabled(app)
        override fun debuggable() = FoxFeature.debuggable(app)
    }

    @Synchronized
    private fun vaultOpen(): FoxVault = vault ?: AndroidVaultIo.open(app).also { vault = it }

    @Synchronized
    private fun adapterOrNew(): FoxEngineAdapter = adapter ?: FoxEngineAdapter(
        gate,
        vaultState = { vaultOpen().state() },
        engine = { FoxEngineDriver.of(newEngine()) },
        session = { client?.activeSession },
        log = ::log,
    ).also { adapter = it }

    private fun newEngine(): FoxGuardianEngine {
        val c = client ?: FoxCoreClient(app).also { client = it }
        val core = FoxCoreClientEngineCore(c)
        val t = testUpstream
        return if (t == null) {
            FoxGuardianEngine(core, vaultOpen(), FoxGuardianNetAndroid.create(app), ::log)
        } else {
            log("engine with TEST upstream $t")
            FoxGuardianEngine(core, vaultOpen(), { cred, ack ->
                val r = cred as? FoxCredential.Refresh ?: error("test upstream needs a refresh credential")
                FoxGuardianConfig(
                    if (t.accessToken == null) FoxCredential.Refresh(r.refreshToken) else FoxCredential.Refresh(r.refreshToken, t.accessToken, System.currentTimeMillis() / 1000 + 3600),
                    endpoint = t.endpoint, server = t.server, dns = t.dns, dnsSystemFallback = false,
                    startTimeoutMs = t.startTimeoutMs, connectTimeoutMs = t.connectTimeoutMs, credentialAck = ack,
                )
            }, null, ::log)
        }
    }

    /// Debuggable builds only. Must be set before the first start (or after [resetForTest]).
    fun setTestUpstream(t: TestUpstream?): Boolean {
        if (!FoxFeature.debuggable(app)) return false
        testUpstream = t
        return true
    }

    // ---- the channel surface (blocking; call from a worker) ----

    fun gate(): Map<String, Any?> = adapterOrNew().gate()

    fun start(): Map<String, Any?> {
        // M4.6.1: a browser sign-in owns the core (exchange / commit): refuse
        // before any IPC instead of queueing behind it (the core would answer
        // E_STATE busy as well).
        if (signIn?.busy() == true) {
            return linkedMapOf("ok" to false, "code" to FoxFailurePolicy.E_STATE, "kind" to "state", "message" to "a Fox sign-in is in progress")
        }
        val r = adapterOrNew().start()
        if (r["ok"] == true) startWatch()
        return r
    }

    fun stop(): Map<String, Any?> {
        stopWatch()
        return adapter?.stop() ?: linkedMapOf("ok" to true, "stopped" to false)
    }

    fun status(): Map<String, Any?> = adapter?.status() ?: linkedMapOf("running" to false, "port" to null, "tcpOnly" to true)

    fun probe(timeoutMs: Int): Map<String, Any?> {
        val creds = tunnelCredentials(FoxEngineAdapter.PORT)
            ?: return FoxSocksProbe.Result(false, FoxFailurePolicy.E_STATE, "no running Fox session", 0).toMap()
        return FoxSocksProbe.run(FoxEngineAdapter.PORT, creds.first, creds.second, timeoutMs).toMap()
    }

    // ---- M4.6.1 browser sign-in (debuggable builds only; FoxSignInPolicy) ----

    @Volatile private var signIn: FoxSignInController? = null
    private val signInExec: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "aethone-fox-signin").apply { isDaemon = true } }

    private fun signInUiPresent(): Boolean = runCatching {
        app.packageManager.getActivityInfo(ComponentName(app, FoxSignInPolicy.ACTIVITY_CLASS), 0)
        true
    }.getOrDefault(false)

    fun signInPolicy(): String? = FoxSignInPolicy.refusal(FoxFeature.debuggable(app), FoxFeature.enabled(app), signInUiPresent())

    /// The one sign-in controller (shares this owner's :fox client and vault).
    @Synchronized
    fun signInController(): FoxSignInController = signIn ?: run {
        val c = client ?: FoxCoreClient(app).also { client = it }
        val v = vaultOpen()
        val machine = FoxAccountMachine().also { it.apply(FoxAccountEvent.RestoredFromVault(v.state())) }
        FoxSignInController(
            core = FoxCoreClientSignInCore(c),
            vault = v,
            account = machine,
            marker = FoxSignInMarker(File(FoxFeature.storeRoot(app), FoxSignInMarker.FILE_NAME)),
            scheduler = { delay, task -> signInExec.schedule({ runCatching(task).onFailure { log("sign-in job failed: ${it.javaClass.simpleName}") } }, delay, TimeUnit.MILLISECONDS) },
            policy = ::signInPolicy,
            foxRunning = { adapter?.sessionUp == true },
            log = { log("signin: $it") },
        ).also { ctl ->
            signIn = ctl
            // restart restoration of an attempt a previous main process left behind
            signInExec.execute { runCatching { ctl.restore() } }
        }
    }

    /// Channel: non-secret state only.
    fun signInState(): Map<String, Any?> = (signIn?.ui() ?: FoxSignInUi(0, FoxSignInUi.IDLE)).toChannelMap() + ("policy" to signInPolicy())

    /// Channel: opens the native sign-in screen (debug builds only). The
    /// Activity calls [FoxSignInController.begin] itself (after its WebView
    /// feature check), so a refusal is shown there and reported here.
    fun signInBegin(): Map<String, Any?> {
        signInPolicy()?.let { return linkedMapOf("ok" to false, "code" to it) }
        val i = android.content.Intent().setClassName(app, FoxSignInPolicy.ACTIVITY_CLASS).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
        return runCatching { app.startActivity(i); linkedMapOf<String, Any?>("ok" to true) }
            .getOrElse { linkedMapOf("ok" to false, "code" to FoxSignInPolicy.UI_ABSENT) }
    }

    fun signInCancel(): Map<String, Any?> {
        val c = signIn ?: return linkedMapOf("ok" to true)
        val a = c.ui().attempt
        return c.cancel(a).toChannelMap()
    }

    /// Runs [block] on the owner's worker (serialised start/stop/probe).
    fun <T> onWorker(block: () -> T, done: (T?, Throwable?) -> Unit) {
        worker.execute {
            val r = runCatching(block)
            done(r.getOrNull(), r.exceptionOrNull())
        }
    }

    private fun startWatch() {
        stopWatch()
        watch = watchExec.scheduleWithFixedDelay({
            val a = adapter ?: return@scheduleWithFixedDelay
            runCatching { a.tick() }
            if (!a.sessionUp) stopWatch()
        }, WATCH_MS, WATCH_MS, TimeUnit.MILLISECONDS)
    }

    private fun stopWatch() {
        watch?.cancel(false)
        watch = null
    }

    /// INSTRUMENTATION ONLY (debuggable builds): the owner's own production
    /// vault (one opener per process), e.g. to store a synthetic credential.
    internal fun vaultForTest(): FoxVault {
        check(FoxFeature.debuggable(app)) { "test hook in a non-debuggable build" }
        return vaultOpen()
    }

    /// INSTRUMENTATION ONLY: stop, drop the engine and the :fox client, close the vault.
    @Synchronized
    fun resetForTest() {
        stopWatch()
        runCatching { adapter?.stop() }
        adapter = null
        runCatching { client?.shutdown() }
        runCatching { client?.close() }
        client = null
        runCatching { vault?.close() }
        vault = null
        logLines.clear()
    }
}
