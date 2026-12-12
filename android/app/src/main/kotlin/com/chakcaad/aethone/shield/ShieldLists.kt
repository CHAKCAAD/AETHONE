package com.chakcaad.aethone.shield

import android.content.Context
import android.util.Log
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import javax.net.ssl.HttpsURLConnection

/// Family Shield phase 2 — Android glue of [ShieldListUpdater].
///
/// Transport: AETHONE's own uid is OUTSIDE its VPN (AethoneVpnService
/// `addDisallowedApplication(packageName)`; in "allow" per-app mode it is
/// implicitly outside), so a plain app socket would go out unfiltered on the
/// physical network. Downloads therefore go through the running core's local
/// SOCKS5 listener — the very port zeptun relays the TUN into — with the
/// loopback-gate session credentials (LoopbackSession; Aether's own-process
/// gate admits us anyway, Psiphon/Lantern demand the secret). Names are
/// resolved at the far end (SOCKS5 CONNECT by name). With no tunnel up
/// nothing is fetched: the design fetches only through the user's own tunnel,
/// the caches stay in force and the next tunnel start re-checks.
///
/// Scheduling: in-process, tied to the tunnel's life (the same
/// ScheduledExecutorService pattern as the shield's event flusher), not
/// WorkManager: a job woken while no tunnel runs could not fetch anything by
/// design, and the project carries no WorkManager dependency. While any
/// tunnel is up: a first check 20 s after it came up (immediately useful when
/// the database is empty), then every 6 h; a run happens when the shield is
/// enabled and the database is empty or the last success is ≥ 24 h old.
/// Enabling the shield with an empty database triggers a run at once.
object ShieldLists {
    private const val TAG = "AethoneShieldLists"
    private const val DIR = "shield-lists"
    private const val MAX_AGE_MS = 24 * 3_600_000L
    private const val CHECK_EVERY_MS = 6 * 3_600_000L
    private const val FIRST_CHECK_MS = 20_000L
    /// Quick retries after a run that reached no list host: 2, 10, 30 min,
    /// then the normal 6 h cadence takes over.
    private val RETRY_MS = longArrayOf(2 * 60_000L, 10 * 60_000L, 30 * 60_000L)

    @Volatile private var updater: ShieldListUpdater? = null
    @Volatile private var tunnelPort: Int = 0
    private var loadLatch: CountDownLatch? = null
    @Volatile private var loaded = false
    private val exec: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "aethone-shield-lists").apply { isDaemon = true; priority = Thread.NORM_PRIORITY - 1 }
    }
    private var periodic: ScheduledFuture<*>? = null
    private var retry: ScheduledFuture<*>? = null
    /// Index into [RETRY_MS] for the next quick retry after a run in which no
    /// list host answered (dead path through this tunnel); reset per tunnel.
    private var retryStep = 0

    fun dir(context: Context): File = File(context.applicationContext.filesDir, DIR)

    fun updater(context: Context): ShieldListUpdater {
        updater?.let { return it }
        synchronized(this) {
            updater?.let { return it }
            val app = context.applicationContext
            val budget = ShieldListUpdater.budgetFor(Runtime.getRuntime().maxMemory())
            val u = ShieldListUpdater(dir(app), fetcher(app), budget, log = { Log.i(TAG, it) })
            updater = u
            return u
        }
    }

    // ------------------------------------------------------------ start-up load

    /// Starts loading the cached database in the background (app start,
    /// VpnService.onCreate). Idempotent.
    fun preload(context: Context) {
        val app = context.applicationContext
        synchronized(this) {
            if (loaded || loadLatch != null) return
            loadLatch = CountDownLatch(1)
        }
        exec.execute {
            // the lists cost memory: only a device with the shield on holds them
            val enabled = try { FamilyShield.repo(app).config().enabled } catch (_: Throwable) { false }
            if (enabled) loadIfNeeded(app)
            else synchronized(this) { loadLatch?.countDown(); loadLatch = null }
        }
    }

    /// Loads the cached database once (runs on the lists thread).
    private fun loadIfNeeded(app: Context) {
        val latch = synchronized(this) {
            if (loaded) return
            loadLatch ?: CountDownLatch(1).also { loadLatch = it }
        }
        try {
            val b = updater(app).loadCached()
            if (FamilyShield.categoryDb.version == "none") {
                FamilyShield.categoryDb = b.db
                if (!b.empty) {
                    // armed before the load finished: give the running tunnel the lists now
                    FamilyShield.applyLive(app, event = null)?.let { if (it != "not-running") Log.w(TAG, "live apply after load: $it") }
                }
            }
        } catch (t: Throwable) {
            Log.e(TAG, "loading the cached lists failed", t)
        } finally {
            loaded = true
            latch.countDown()
        }
    }

    /// Called by FamilyShield.prepareStart before compiling the first
    /// snapshot: waits for the cached database (started here if needed), so
    /// the first armed snapshot already carries the lists. Bounded: after
    /// [timeoutMs] the start goes on and the load applies the lists live.
    fun awaitLoaded(context: Context, timeoutMs: Long = 8_000) {
        if (loaded) return
        val app = context.applicationContext
        val latch = synchronized(this) {
            if (loaded) return
            loadLatch ?: CountDownLatch(1).also { l -> loadLatch = l; exec.execute { loadIfNeeded(app) } }
        }
        if (!latch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
            Log.w(TAG, "cached lists still loading after $timeoutMs ms — arming now, lists follow live")
        }
    }

    // ------------------------------------------------------------ schedule

    /// Any tunnel (shielded or not) is up and its core serves SOCKS5 on [port].
    /// 2.5.0 battery round — the list schedule runs only while the shield
    /// is ENABLED: with it off nothing is armed (the old schedule woke the
    /// lists thread 20 s after every tunnel start and every 6 h after, only
    /// to read the config and return). [onShieldEnabled] arms it when the
    /// shield is switched on during a live tunnel.
    fun onTunnelUp(context: Context, port: Int) {
        val app = context.applicationContext
        tunnelPort = port
        synchronized(this) {
            periodic?.cancel(false)
            periodic = null
            retry?.cancel(false)
            retry = null
            retryStep = 0
        }
        exec.execute {
            val enabled = try { FamilyShield.repo(app).config().enabled } catch (_: Throwable) { false }
            if (enabled) {
                preload(app)
                armSchedule(app)
            }
        }
    }

    private fun armSchedule(app: Context) {
        synchronized(this) {
            if (tunnelPort == 0 || periodic != null) return
            periodic = exec.scheduleWithFixedDelay({ maybeUpdate(app, "schedule") }, FIRST_CHECK_MS, CHECK_EVERY_MS, TimeUnit.MILLISECONDS)
        }
    }

    /// The shield was switched off: drop the schedule (the caches stay on
    /// disk; the in-memory lists are released at the next process start).
    fun onShieldDisabled() {
        synchronized(this) {
            periodic?.cancel(false)
            periodic = null
            retry?.cancel(false)
            retry = null
            retryStep = 0
        }
    }

    fun onTunnelDown() {
        tunnelPort = 0
        synchronized(this) {
            periodic?.cancel(false)
            periodic = null
            retry?.cancel(false)
            retry = null
            retryStep = 0
        }
    }

    /// After a run that reached no list host: retry on the CURRENT tunnel —
    /// at once (after the first-check delay) when the tunnel changed during
    /// the run, else on the 2 / 10 / 30 min ladder.
    private fun scheduleRetry(app: Context, startedOn: Int) {
        synchronized(this) {
            if (tunnelPort == 0) return
            val switched = tunnelPort != startedOn
            if (!switched && retryStep >= RETRY_MS.size) return
            val delay = if (switched) FIRST_CHECK_MS else RETRY_MS[retryStep++]
            retry?.cancel(false)
            retry = exec.schedule({ maybeUpdate(app, if (switched) "retry-new-tunnel" else "retry") }, delay, TimeUnit.MILLISECONDS)
            Log.i(TAG, "list update reached no host via 127.0.0.1:$startedOn — retry in ${delay / 1000} s on 127.0.0.1:$tunnelPort")
        }
    }

    /// The shield was enabled (or its config changed): fetch right away when
    /// the database is empty.
    fun onShieldEnabled(context: Context) {
        val app = context.applicationContext
        exec.execute {
            armSchedule(app)
            loadIfNeeded(app)
            val db = FamilyShield.categoryDb
            if (db.domains.isEmpty() && db.exactDomains.isEmpty()) maybeUpdate(app, "enabled-empty-db")
        }
    }

    /// Synchronous run (self-test receiver): caches first, then the network.
    fun updateNow(context: Context): ShieldListUpdater.Report {
        val app = context.applicationContext
        loadIfNeeded(app)
        return updater(app).update(installer(app))
    }

    /// Manual trigger (self-test / admin): runs when a tunnel is up.
    fun requestUpdate(context: Context) {
        val app = context.applicationContext
        exec.execute { maybeUpdate(app, "requested", force = true) }
    }

    private fun maybeUpdate(app: Context, why: String, force: Boolean = false) {
        try {
            val cfg = FamilyShield.repo(app).config()
            if (!cfg.enabled) return
            if (tunnelPort == 0) { Log.i(TAG, "list update ($why) skipped: no tunnel — cached lists stay"); return }
            val u = updater(app)
            loadIfNeeded(app)
            val db = FamilyShield.categoryDb
            val empty = db.domains.isEmpty() && db.exactDomains.isEmpty()
            if (!force && !empty && !u.stale(MAX_AGE_MS)) return
            val startedOn = tunnelPort
            Log.i(TAG, "list update starting ($why) via socks 127.0.0.1:$startedOn")
            val r = u.update(installer(app))
            Log.i(TAG, "list update done: error=${r.error} version=${r.version} entries=${r.entries} changed=${r.changed} reachedNone=${r.nothingReached}")
            if (r.nothingReached) scheduleRetry(app, startedOn)
            else synchronized(this) { retryStep = 0 }
        } catch (t: Throwable) {
            Log.e(TAG, "list update failed — cached lists stay", t)
        }
    }

    /// Install = assign FamilyShield.categoryDb and run the existing live
    /// path (compile → native validate → atomic swap → revalidate flows).
    /// Without a running shield the database is still compile-checked against
    /// the active profile, so a database that could never arm is refused.
    fun installer(app: Context) = ShieldListUpdater.Installer { db ->
        FamilyShield.categoryDb = db
        when (val err = FamilyShield.applyLive(app, event = null)) {
            null -> null
            "not-running", "no-active-profile" -> FamilyShield.compileCheck(app, db)
            else -> err
        }
    }

    // ------------------------------------------------------------ transport

    private fun fetcher(app: Context) = ShieldListUpdater.Fetcher { source, validators ->
        val port = tunnelPort
        if (port == 0) return@Fetcher ShieldListUpdater.Fetched.Failed("no-tunnel")
        val creds = LoopbackSession.current(app)?.credentials
        val headers = LinkedHashMap<String, String>()
        validators?.etag?.let { headers["If-None-Match"] = it }
        validators?.lastModified?.let { headers["If-Modified-Since"] = it }
        try {
            val r = ShieldHttp.get(
                source.url,
                ShieldHttp.Socks5Dialer(port, creds),
                ShieldHttp.PlatformTls(HttpsURLConnection.getDefaultHostnameVerifier()),
                headers,
            )
            when (r.status) {
                200 -> ShieldListUpdater.Fetched.Body(r.body, r.headers["etag"], r.headers["last-modified"]) { r.close() }
                304 -> { r.close(); ShieldListUpdater.Fetched.NotModified }
                else -> { r.close(); ShieldListUpdater.Fetched.Failed("http-${r.status}") }
            }
        } catch (t: Throwable) {
            ShieldListUpdater.Fetched.Failed(t.javaClass.simpleName + ":" + (t.message ?: ""))
        }
    }

    /// For the status map / UI.
    fun status(context: Context): Map<String, Any?> {
        val m = try { updater(context).manifest() } catch (_: Throwable) { ShieldListUpdater.Manifest() }
        val db = FamilyShield.categoryDb
        return mapOf(
            "version" to db.version,
            "entries" to (db.domains.size + db.exactDomains.size),
            "updatedAt" to m.updatedAt,
            "budget" to m.budget,
            "sources" to m.sources.values.sortedBy { it.id }.map {
                mapOf("id" to it.id, "entries" to it.entries, "inDb" to it.inDb, "status" to it.status, "fetchedAt" to it.fetchedAt)
            },
        )
    }
}
