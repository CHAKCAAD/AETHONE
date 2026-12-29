package com.chakcaad.aethone

import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.system.Os
import android.system.OsConstants
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/// Hosts the `aethone/engine` MethodChannel — the M2 seam between the Dart
/// PlatformEngineAdapter and the Android side (paths, VPN consent, service
/// lifecycle, zeptun counters, the v4.19 proxy core-hold). Tunnel events
/// flow back through [EngineBridge].
///
/// v4.21 diagnostics + v4.26 bounds (owner device-test rounds 3–4):
///  * the PROCESS stderr (fd 1 + fd 2) is redirected ONCE per process onto
///    a pipe drained by a reader thread that writes a BOUNDED, ROTATING
///    `filesDir/logs/core-log.txt` (≈2 MiB hard ceiling) — the embedded
///    Aether core, zeptun and the child cores (lyrebird / psiphon) all log
///    there, and the old unbounded append used to grow ~80 MB per hour of
///    use (owner: «حدود ۸۰ مگ داده تو ۱ ساعت استفاده»);
///  * `readCoreLog` / `clearCoreLog` channel methods tail/clear that file
///    for the settings diagnostics page;
///  * `setCoreJob` / `getCoreJob` / `clearCoreJob` carry the PROCESS-durable
///    aether job id (isolate-restart hardening — see the companion doc).
class MainActivity : FlutterActivity() {

    companion object {
        private const val TAG = "AethoneMain"
        private const val REQ_VPN_PERMISSION = 4711
        private const val REQUEST_TRAFFIC_EXPORT = 4712
        // Family Shield phase 2 — settings export / import (same picker
        // pattern as the traffic export).
        private const val REQUEST_SETTINGS_EXPORT = 4713
        private const val REQUEST_SETTINGS_IMPORT = 4714

        /// v4.19 (#1 diagnostics): the last Java-level crash lands here so
        /// the next device test can hand it over even without adb.
        const val CRASH_LOG = "aethone-crash.txt"

        /// v4.21 — the captured stderr of the whole process (both engines).
        const val CORE_LOG_DIR = "logs"
        const val CORE_LOG = "core-log.txt"

        /// v4.26 — the previous rotation (the capture keeps at most ONE).
        const val CORE_LOG_PREV = "core-log.1.txt"

        /// v4.26 — the capture is BOUNDED now: the reader thread rotates the
        /// file at this size and keeps one previous rotation, so the whole
        /// capture tops out at ≈2× this. The old append-mode redirect was
        /// capped only at activity start — a tunnel session that kept the
        /// process alive for hours grew the file unbounded (~80 MB per hour
        /// of use with the chatty child cores; owner round 4:
        /// «حدود ۸۰ مگ داده تو ۱ ساعت»).

        /// v4.26 — the pipe+reader redirect installs exactly ONCE per
        /// process (every activity recreation used to open ANOTHER
        /// FileOutputStream and dup2 over it, leaking a fd each time).
        @Volatile
        private var logRedirectInstalled = false

        /// The process-wide capture sink (one per process, like the pipe).
        @Volatile
        private var sinkInstance: com.chakcaad.aethone.net.CoreLogSink? = null

        @Synchronized
        fun coreLogSink(ctx: android.content.Context): com.chakcaad.aethone.net.CoreLogSink =
            sinkInstance ?: com.chakcaad.aethone.net.CoreLogSink(
                File(ctx.applicationContext.filesDir, CORE_LOG_DIR),
            ).also { sinkInstance = it }

        /// v4.26 — the PROCESS-DURABLE aether job id (owner round 4:
        /// «توی حالت متصل هم وقتی اتصال رو قطع میکنی همچنان تونل فعاله…
        /// باید اپ رو کلا بندی»). The Rust job registry is process-scoped,
        /// but the Dart isolate is not: after the activity/engine is
        /// recreated the fresh adapter had no job id, its disconnect
        /// cancelled NOTHING and the orphaned core kept the SOCKS port bound
        /// until a force-close. The companion outlives the isolate, so the
        /// fresh adapter adopts the id on resync (`getCoreJob`) and the
        /// disconnect actually cancels the core.
        @Volatile
        private var coreJobId: Int? = null


        /// v2.1.0 — the control-center surfaces' (QS tile / widget)
        /// quick-connect hand-off: the launch intent carries the flag,
        /// the engine channel consumes it. The request and its wire
        /// contract live in [QuickConnectHandoff] (one owner).
        const val EXTRA_QUICK_CONNECT = QuickConnectHandoff.EXTRA

        /// True between the consent dialog's launch and its answer
        /// (process-wide: survives an activity recreation).
        @Volatile
        private var awaitingVpnConsent: Boolean = false
    }


    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        installCoreLogRedirect()
        // v2.1.0 — the tile/widget launch path: remember the ask; the
        // Flutter side polls it once the channel is live (the Dart
        // entrypoint runs after onCreate, so the ask is always armed
        // before the first pull). A restored activity or a Recents
        // relaunch re-delivers the old intent — never a new request.
        QuickConnectHandoff.armOnCreate(
            extra = QuickConnectHandoff.extraOf(intent),
            restored = savedInstanceState != null,
            fromHistory = QuickConnectHandoff.isFromHistory(intent),
        )
    }

    /// v2.1.0 — the singleTop relaunch (the tile/widget tapped while
    /// the activity is alive): capture the new intent's flag and, when
    /// the engine channel is already up, hand it over directly.
    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        // The poke carries no request: Dart answers it with the same
        // takeQuickConnect pull the resume path runs, and the atomic
        // test-and-clear lets exactly one of them connect.
        if (QuickConnectHandoff.armOnNewIntent(QuickConnectHandoff.extraOf(intent))) {
            EngineBridge.channel?.invokeMethod(QuickConnectHandoff.METHOD_POKE, null)
        }
    }

    /// v4.34 — owner round 10: «هنوز هم داده های زیادی تولید میکنه اپ که
    /// فکر میکنم به خاطر لاگ هسته ها باشه لطفا بعد از هربار بسته شدن اپ
    /// فایل لاگ حذف بشه تا انقدر داده جمع نشه». The capture dies with the
    /// CLOSED app:
    ///  * at process start the redirect wipes BOTH generations — every
    ///    process starts with an EMPTY capture (a force-killed session
    ///    leaves no residue either);
    ///  * when the activity finishes FOR REAL (back / swipe-away —
    ///    `isFinishing`, NOT a config-change recreation) the capture is
    ///    deleted right away; if the process lives on (a running tunnel
    ///    service), the single-writer reader thread reopens a FRESH file
    ///    on its next chunk — the capture never grows back from the old
    ///    one.
    override fun onDestroy() {
        if (EngineBridge.channel != null) {
            EngineBridge.channel = null
        }
        if (isFinishing) {
            clearCoreLog()
        }
        super.onDestroy()
    }

    /// v4.26 — BOUNDED, ROTATING capture. The process stdout+stderr are
    /// dup2'd onto a pipe drained by a dedicated reader thread that writes
    /// `core-log.txt`, rotating at [CORE_LOG_MAX_BYTES] into
    /// `core-log.1.txt` (one previous generation kept). The redirect installs
    /// exactly ONCE per process (the old code re-opened a new append stream
    /// and dup2'd over it on every activity recreation, leaking a fd each
    /// time and never capping the file DURING a session).
    ///
    /// Rust's env_logger (aether), the zeptun JNI bridge and the spawned
    /// child cores (lyrebird / psiphon-tunnel-core — chatty at `info`) all
    /// write to fd 1/2, so everything still lands in the diagnostics tail —
    /// just bounded now. `Log.*` calls keep going to logcat (liblog, not
    /// stderr), so adb debugging is unaffected.
    private fun installCoreLogRedirect() {
        if (logRedirectInstalled) return
        try {
            val sink = coreLogSink(this)
            sink.boot()
            // Stale side logs (the Lantern sidecar's Radiance dir): bounded
            // by age and size at every start; all of it when capture is off.
            com.chakcaad.aethone.net.CoreLogSink.sweep(
                File(filesDir, "lantern/logs"),
                if (sink.enabled) com.chakcaad.aethone.net.CoreLogSink.SIDE_LOG_MAX_BYTES else 0L,
                com.chakcaad.aethone.net.CoreLogSink.MAX_AGE_MS,
                System.currentTimeMillis(),
            )
            capCrashLog()

            val pipe = Os.pipe()
            val reader = Thread({
                val buf = ByteArray(64 * 1024)
                val input = FileInputStream(pipe[0])
                // The pipe is drained for the life of the process whatever
                // the capture switch says (a full pipe blocks the cores);
                // a write error inside the sink never ends this loop.
                while (true) {
                    val n = try {
                        input.read(buf)
                    } catch (_: Throwable) {
                        -1
                    }
                    if (n <= 0) break
                    try {
                        sink.feed(buf, n)
                    } catch (_: Throwable) {
                        // diagnostics only
                    }
                }
            }, "aethone-core-log")
            reader.isDaemon = true
            reader.start()

            Os.dup2(pipe[1], 1)
            Os.dup2(pipe[1], 2)
            logRedirectInstalled = true
        } catch (t: Throwable) {
            // Diagnostics only — never let it break the app start.
            Log.w(TAG, "core-log redirect failed", t)
        }
    }

    /// The crash breadcrumb only appends; keep it small (64 KiB).
    private fun capCrashLog() {
        try {
            val f = File(filesDir, CRASH_LOG)
            if (f.length() > 64 * 1024) f.delete()
        } catch (_: Throwable) {
        }
    }

    /// The tail of the captured core log (plus the capture switch and the
    /// in-memory markers).
    private fun readCoreLog(tailBytes: Int): Map<String, Any?> =
        coreLogSink(this).read(tailBytes)

    private fun clearCoreLog() {
        try {
            coreLogSink(this).requestClear()
        } catch (t: Throwable) {
            Log.w(TAG, "core-log clear failed", t)
        }
    }

    /// Round 25 (item 9) — the per-app picker's apps + icons (background).
    private val appCatalog by lazy { AppCatalog(applicationContext) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        installCrashBreadcrumb()
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "aethone/engine",
        )
        EngineBridge.channel = channel
        // Family Shield (phase 2): the admin / status API. Native is the
        // source of truth; Flutter only calls in (no UI in this phase).
        com.chakcaad.aethone.shield.ShieldChannel.register(
            this, flutterEngine.dartExecutor.binaryMessenger, ::settingsPicker,
        )
        // Issue #16 item 3 — the in-app updater (own channel; user-confirmed
        // installs only).
        com.chakcaad.aethone.update.UpdateChannel.register(
            this, flutterEngine.dartExecutor.binaryMessenger,
        )
        // M4.4 — Fox (Experimental) on its own channel; inert unless the
        // native gate passes (docs/M4.4-FOX-ENGINE-WIRING.md).
        com.chakcaad.aethone.fox.channel.FoxChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "paths" -> result.success(
                    mapOf(
                        "filesDir" to filesDir.absolutePath,
                        "nativeLibraryDir" to applicationInfo.nativeLibraryDir,
                    ),
                )
                "prepareVpn" -> prepareVpn(result, call.argument<Int>("intent"))
                "cancelVpnConsent" -> {
                    cancelVpnConsent()
                    result.success(null)
                }
                // Phase 1.2 × IAPE decision 4 — the background revoke notice
                // (Dart decided it is due; it only opens the app on tap).
                "showRevokeNotice" -> result.success(
                    RevokeNotice.post(
                        this,
                        call.argument<String>("title") ?: getString(R.string.vpn_notification_title),
                        call.argument<String>("body") ?: "",
                        call.argument<String>("channelName"),
                        call.argument<String>("channelDescription"),
                    ),
                )
                // Revoke lifecycle cleanup (2026-12-16) — a NEW session
                // connected: the earlier session's revoke notice (id 3) is
                // stale; cleared only while that session really owns the VPN.
                "clearStaleRevokeNotice" -> result.success(
                    RevokeNotice.clearStale(this, AethoneVpnService.ownsLiveTunnel()),
                )
                "startVpn" -> {
                    val port = call.argument<Int>("port") ?: 1819
                    // v4.21 — the session stamp: every event this service
                    // instance emits carries it back, and Dart drops events
                    // from stale instances (the late-`destroy` race that
                    // failed fresh tunnel walks).
                    val session = call.argument<Int>("session") ?: 0
                    // v4.31 — the selected mode's UDP capability: TCP-only
                    // modes configure zeptun with udp=disabled so UDP flows
                    // get ICMP-unreachable instead of the core's silent
                    // drop (see AethoneVpnService.EXTRA_TCP_ONLY).
                    val tcpOnly = call.argument<Boolean>("tcpOnly") ?: false
                    // v4.38 — the psiphon family's strict-socks handshake:
                    // psiphon's goptlib listener rejects pipelined bytes,
                    // which killed every TCP flow of the psiphon TUNNEL
                    // while the sequential probe passed (the round-13
                    // addendum defect, every version). Additive channel key
                    // — older Dart sends nothing and false keeps the old
                    // behavior for every non-psiphon mode.
                    val socksStrict = call.argument<Boolean>("socksStrict") ?: false
                    // AHRE M7 — native retarget request (AhreFlags.nativeRetarget,
                    // default OFF; Dart never sends it for Tor). Absent = false.
                    val nativeRetarget = call.argument<Boolean>("nativeRetarget") ?: false
                    // v4.41 (round 17, item 4) — the per-app tunneling
                    // pick: "all" | "allow" | "disallow" + the selected
                    // packages (absent = the whole-device standing rule).
                    val appTunnelMode = call.argument<String>("appTunnelMode") ?: "all"
                    val appTunnelApps =
                        call.argument<List<String>>("appTunnelApps") ?: emptyList()
                    // v1.1.0 — hybrid per-tunnel routing policy (JSON), only
                    // for a hybrid protocol with routing on.
                    val hybridRouting = call.argument<String>("hybridRouting")
                    // Traffic Analytics: the protocol id usage is booked under.
                    val analyticsProfile = call.argument<String>("analyticsProfile")
                    // v4.26 — record the session BEFORE the start goes out:
                    // a stop that lands while this start is still in flight
                    // bumps the stop generation past it, and the straggler
                    // start then refuses to establish the TUN (the orphan
                    // tunnel of the lost-cancel bug).
                    AethoneVpnService.noteStart(session, call.argument<Int>("intent"))
                    val intent = Intent(this, AethoneVpnService::class.java)
                        .putExtra(AethoneVpnService.EXTRA_PORT, port)
                        .putExtra(AethoneVpnService.EXTRA_SESSION, session)
                        .putExtra(AethoneVpnService.EXTRA_TCP_ONLY, tcpOnly)
                        .putExtra(AethoneVpnService.EXTRA_SOCKS_STRICT, socksStrict)
                        .putExtra(AethoneVpnService.EXTRA_NATIVE_RETARGET, nativeRetarget)
                        .putExtra(AethoneVpnService.EXTRA_APP_MODE, appTunnelMode)
                        .putExtra(
                            AethoneVpnService.EXTRA_APPS,
                            ArrayList(appTunnelApps.filter { it.isNotBlank() }),
                        )
                    if (!hybridRouting.isNullOrBlank()) {
                        intent.putExtra(AethoneVpnService.EXTRA_HYBRID_ROUTING, hybridRouting)
                    }
                    if (!analyticsProfile.isNullOrBlank()) {
                        intent.putExtra(AethoneVpnService.EXTRA_ANALYTICS_PROFILE, analyticsProfile)
                    }
                    // M4.5: Android 12+ refuses startForegroundService from the
                    // background (ForegroundServiceStartNotAllowedException) —
                    // e.g. the user left the app during a long Fox START. It used
                    // to escape as a generic channel error; name it so Dart can
                    // say why (still `vpnStartFailed` there). Nothing else changes.
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                    } catch (e: IllegalStateException) {
                        if (Build.VERSION.SDK_INT >= 31 && e is android.app.ForegroundServiceStartNotAllowedException) {
                            result.error("vpnStartBackground", "${e.javaClass.simpleName}: ${e.message}", null)
                            return@setMethodCallHandler
                        }
                        throw e
                    }
                    result.success(null)
                }
                // AHRE M6 (behind Dart's AhreFlags.tunReuse, default OFF):
                // keep the live TUN through a same-route core restart.
                // `refused` = Dart takes the unchanged reconnect stop road.
                "keepTunnelForRecovery" -> result.success(
                    AethoneVpnService.keepForRecovery(
                        call.argument<Int>("session"),
                        call.argument<Number>("budgetMs")?.toLong(),
                    ),
                )
                "stopVpn" -> {
                    // v4.26 — the hardened stop: generation bump + direct
                    // instance teardown + stopService (see
                    // AethoneVpnService.requestStop). The old bare
                    // `stopService()` left the straggler-start and
                    // slow-onDestroy windows open.
                    // Security Phase 1 (B): Dart names WHO stops the tunnel
                    // ("user" | "reconnect" | "failure"); a reconnect keeps a
                    // blocking TUN up (no gap) — see ProtectionPolicy.
                    // Core Lifecycle Phase 1: the stop names the tunnel
                    // session it belongs to; a stale stop of an older
                    // session never touches a newer one (StopGate). The
                    // structured outcome goes back to Dart's lifecycle log.
                    val outcome = AethoneVpnService.requestStop(
                        this,
                        com.chakcaad.aethone.net.ProtectionPolicy.StopKind.parse(
                            call.argument<String>("reason"),
                        ),
                        call.argument<Int>("session"),
                    )
                    result.success(outcome)
                }
                // Security Phase 1 — the protection status / settings.
                "protectionStatus" -> result.success(AethoneVpnService.protection(this))
                "setProtectionConfig" -> {
                    // Security Phase 1.1: a synchronous commit; the returned
                    // status carries the AUTHORITATIVE value (Dart adopts it,
                    // so the UI can never show a value native does not hold).
                    val saved = com.chakcaad.aethone.net.ProtectionStore.save(
                        this,
                        call.argument<Boolean>("killSwitch"),
                        call.argument<String>("systemExclusions"),
                    )
                    AethoneVpnService.onProtectionConfigChanged(this)
                    result.success(AethoneVpnService.protection(this) + ("saved" to saved))
                }
                "vpnTerminalFailure" -> {
                    AethoneVpnService.terminalFailure(this)
                    result.success(null)
                }
                // The system VPN page (Always-on + "Block connections
                // without VPN" live there; only the user can turn them on).
                "openVpnSettings" -> {
                    val ok = runCatching {
                        startActivity(
                            Intent(android.provider.Settings.ACTION_VPN_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                    }.isSuccess
                    result.success(ok)
                }
                // v4.26 — the process-durable aether job id (see the
                // companion doc): recorded at every coreStart, adopted by a
                // recreated isolate on resync, cleared with the session.
                "setCoreJob" -> {
                    coreJobId = call.argument<Int>("job")
                    result.success(null)
                }
                "getCoreJob" -> result.success(mapOf("job" to coreJobId))
                "clearCoreJob" -> {
                    coreJobId = null
                    result.success(null)
                }
                "vpnStatus" -> result.success(AethoneVpnService.status())
                // v2.1.0 — the tile/widget quick-connect hand-off: the
                // Flutter side pulls at startup, on every resume and on
                // the onNewIntent poke; the flag clears as it is read (a
                // stale ask never re-fires). Always the contract map
                // {connect: Boolean} — see QuickConnectHandoff.
                QuickConnectHandoff.METHOD_TAKE -> {
                    result.success(QuickConnectHandoff.take())
                }
                // v1.0.1 — the transient walk phases for the home widget
                // ("connecting" while the engine walks, "idle" on a failed
                // walk); the steady states come from the holder services.
                "widgetState" -> {
                    val state = call.argument<String>("state")
                        ?: AethoneHomeWidget.STATE_IDLE
                    AethoneHomeWidget.pushNamed(this, state)
                    result.success(null)
                }
                // v4.41 (round 17, item 4) — the launchable-app list for
                // the per-app tunneling picker (label + package, the app
                // itself excluded). Apps with a launcher activity are
                // visible to every app by the package-visibility rules —
                // no QUERY_ALL_PACKAGES needed.
                // Round 25 (item 9): async + batched + cached (AppCatalog.kt),
                // off the main thread.
                "installedApps" -> appCatalog.installedApps(result)
                "appIcons" -> appCatalog.appIcons(
                    call.argument<List<String>>("packages") ?: emptyList(),
                    call.argument<Int>("size"),
                    result,
                )
                "appIcon" -> appCatalog.appIcon(
                    call.argument<String>("package") ?: "",
                    result,
                )
                // v1.1.0 — hybrid routing: live rule update + honest status.
                "hybridRoutingUpdate" -> {
                    val cfg = com.chakcaad.aethone.routing.HybridRouter.parse(
                        call.argument<String>("policy"),
                    )
                    if (cfg == null) {
                        result.success(mapOf("ok" to false, "error" to "invalid-policy"))
                    } else {
                        val err = com.chakcaad.aethone.routing.HybridRouter.update(this, cfg)
                        result.success(
                            mapOf("ok" to (err == null), "error" to err) +
                                com.chakcaad.aethone.routing.HybridRouter.status(),
                        )
                    }
                }
                "hybridRoutingStatus" -> result.success(
                    com.chakcaad.aethone.routing.HybridRouter.status(),
                )
                "zeptunCounters" -> result.success(AethoneVpnService.counters())
                // IAPE (docs/iape.md): the underlying network's privacy-safe
                // class + opaque salted id, and the process CPU clock — each
                // read once per connect/session, never polled.
                "networkContext" -> result.success(
                    try { NetworkContextProbe.read(this) } catch (e: Exception) { mapOf("transport" to "unknown") },
                )
                "processCpuMs" -> result.success(android.os.Process.getElapsedCpuTime())
                // AHRE M8 (preflight, AhreFlags.preflight default OFF): battery
                // saver + charging, read once per AUTO walk, never polled. An
                // unreadable state makes Dart skip the preflight.
                "powerState" -> result.success(
                    try {
                        val pm = getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
                        val bm = getSystemService(android.content.Context.BATTERY_SERVICE) as android.os.BatteryManager
                        mapOf("saver" to pm.isPowerSaveMode, "charging" to bm.isCharging)
                    } catch (e: Exception) { emptyMap<String, Any>() },
                )
                // Traffic Analytics (docs/traffic-analytics.md §5): every
                // read runs off the main thread; the store is SQLite.
                "trafficQuery" -> analyticsIo(result) {
                    com.chakcaad.aethone.analytics.TrafficMeter.query(this, call.argument<String>("query") ?: "{}")
                }
                "trafficLive" -> result.success(com.chakcaad.aethone.analytics.TrafficMeter.live())
                "trafficConfig" -> {
                    com.chakcaad.aethone.analytics.TrafficMeter.configure(
                        this,
                        call.argument<Boolean>("enabled"),
                        call.argument<Boolean>("domains"),
                        call.argument<Int>("retentionDays"),
                    )
                    result.success(com.chakcaad.aethone.analytics.TrafficMeter.config())
                }
                "trafficClear" -> analyticsIo(result) {
                    com.chakcaad.aethone.analytics.TrafficMeter.clear(this); true
                }
                "trafficLabels" -> analyticsIo(result) {
                    com.chakcaad.aethone.analytics.TrafficMeter.labels(
                        this, call.argument<List<String>>("apps") ?: emptyList(),
                    )
                }
                "trafficExport" -> {
                    val format = if (call.argument<String>("format") == "csv") "csv" else "json"
                    pendingExport = format to result
                    val stamp = java.text.SimpleDateFormat("yyyyMMdd-HHmm", java.util.Locale.US)
                        .format(java.util.Date())
                    val pick = Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType(if (format == "csv") "text/csv" else "application/json")
                        .putExtra(Intent.EXTRA_TITLE, "aethone-traffic-$stamp.$format")
                    try {
                        startActivityForResult(pick, REQUEST_TRAFFIC_EXPORT)
                    } catch (e: Exception) {
                        pendingExport = null
                        result.success(mapOf("ok" to false, "error" to "no-picker"))
                    }
                }
                // v4.19 (#7): the proxy-mode process hold (CoreHoldService).
                "startCoreHold" -> {
                    val port = call.argument<Int>("port") ?: 1819
                    val intent = Intent(this, CoreHoldService::class.java)
                        .putExtra(CoreHoldService.EXTRA_PORT, port)
                    // M4.5: Android 12+ refuses startForegroundService from the
                    // background (ForegroundServiceStartNotAllowedException) —
                    // e.g. the user left the app during a long Fox START. It used
                    // to escape as a generic channel error; name it so Dart can
                    // say why (still `vpnStartFailed` there). Nothing else changes.
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                    } catch (e: IllegalStateException) {
                        if (Build.VERSION.SDK_INT >= 31 && e is android.app.ForegroundServiceStartNotAllowedException) {
                            result.error("vpnStartBackground", "${e.javaClass.simpleName}: ${e.message}", null)
                            return@setMethodCallHandler
                        }
                        throw e
                    }
                    result.success(null)
                }
                "stopCoreHold" -> {
                    stopService(Intent(this, CoreHoldService::class.java))
                    result.success(null)
                }
                "coreHoldStatus" -> result.success(CoreHoldService.status())
                // feature/lantern-core — the Lantern sidecar (LanternSidecar).
                // Family Shield 2.1 — arm (tunnel mode + shield enabled) or
                // disarm the loopback gate for the session about to start.
                // Called by the connect walk BEFORE startVpn (zeptun reads
                // LoopbackSession.current() when it starts) and before any
                // core starts, exactly once per session; the
                // answer carries the secret file the core flags point at and
                // the credentials the app's own SOCKS probes use.
                "loopbackGate" -> {
                    val tunnel = call.argument<Boolean>("tunnel") ?: false
                    Thread {
                        val res: Map<String, Any?>? = try {
                            val enabled = com.chakcaad.aethone.shield.FamilyShield.repo(this).config().enabled
                            if (tunnel && enabled) {
                                val s = com.chakcaad.aethone.shield.LoopbackSession.arm(this)
                                mapOf("file" to s.file.absolutePath, "user" to com.chakcaad.aethone.shield.LoopbackSession.USER, "secret" to s.secret)
                            } else {
                                com.chakcaad.aethone.shield.LoopbackSession.disarm(this)
                                null
                            }
                        } catch (t: Throwable) {
                            Log.e("AethoneGate", "loopback gate could not be armed", t)
                            mapOf("error" to (t.javaClass.simpleName + ": " + t.message))
                        }
                        runOnUiThread { result.success(res) }
                    }.start()
                }
                "lanternStart" -> {
                    try {
                        LanternSidecar.start(
                            this,
                            call.argument<Int>("port") ?: 1822,
                            call.argument<String>("dataDir")
                                ?: File(filesDir, "lantern").absolutePath,
                            call.argument<String>("locale") ?: "",
                            call.argument<Int>("connectTimeout") ?: 180,
                            call.argument<String>("location") ?: "",
                            call.argument<String>("routesFile") ?: "",
                            // v1.2 «Lantern over WARP»: the WARP listener
                            // the sidecar chains through ("" = standalone).
                            call.argument<String>("upstream") ?: "",
                        )
                        result.success(null)
                    } catch (t: Throwable) {
                        result.error("lanternStartFailed", t.message, null)
                    }
                }
                "lanternStop" -> {
                    LanternSidecar.stop()
                    result.success(null)
                }
                "lanternStatus" -> result.success(LanternSidecar.status())
                "lanternControl" -> {
                    val method = call.argument<String>("method") ?: "GET"
                    val path = call.argument<String>("path") ?: "/status"
                    val body = call.argument<String>("body")
                    // Blocking socket I/O — off the main thread; the reply
                    // hops back to it for the channel.
                    Thread({
                        try {
                            val reply = LanternSidecar.control(method, path, body)
                            runOnUiThread { result.success(reply) }
                        } catch (t: Throwable) {
                            runOnUiThread {
                                result.error("lanternControlFailed", t.message, null)
                            }
                        }
                    }, "aethone-lantern-control").start()
                }
                // v4.21 — the core diagnostics tail (settings log page).
                "readCoreLog" -> {
                    val tail = call.argument<Int>("tail") ?: 64 * 1024
                    result.success(readCoreLog(tail))
                }
                "clearCoreLog" -> {
                    clearCoreLog()
                    result.success(null)
                }
                // Owner decision 2026-12-19 — the capture switch (default
                // off). Never touches the tunnel or the cores.
                "setCoreLogCapture" -> {
                    val on = call.argument<Boolean>("enabled") == true
                    try {
                        coreLogSink(this).setEnabled(on)
                        if (!on) {
                            com.chakcaad.aethone.net.CoreLogSink.sweep(
                                File(filesDir, "lantern/logs"),
                                0L,
                                com.chakcaad.aethone.net.CoreLogSink.MAX_AGE_MS,
                                System.currentTimeMillis(),
                            )
                        }
                        result.success(coreLogSink(this).enabled)
                    } catch (t: Throwable) {
                        result.error("coreLogCaptureFailed", t.message, null)
                    }
                }
                // Smart Data Manager (docs/data-manager.md §7): the two
                // system-settings intents on the main thread, every other
                // dm* call on the analytics I/O thread.
                in com.chakcaad.aethone.datamanager.DataManagerChannel.UI_METHODS -> result.success(
                    com.chakcaad.aethone.datamanager.DataManagerChannel.openUi(this, call.method, dmArgs(call.arguments)),
                )
                in com.chakcaad.aethone.datamanager.DataManagerChannel.METHODS -> analyticsIo(result) {
                    com.chakcaad.aethone.datamanager.DataManagerChannel.handle(this, call.method, dmArgs(call.arguments))
                }
                else -> result.notImplemented()
            }
        }
        // Best-effort notification permission (Android 13+): the foreground
        // services run without it too — the notification is simply hidden.
        if (Build.VERSION.SDK_INT >= 33) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }


    private var pendingExport: Pair<String, MethodChannel.Result>? = null
    private var pendingSettings: Pair<Map<String, Any?>, MethodChannel.Result>? = null

    /// settingsExport -> ACTION_CREATE_DOCUMENT, settingsImport ->
    /// ACTION_OPEN_DOCUMENT; the file is read/written off the main thread.
    private fun settingsPicker(method: String, args: Map<String, Any?>, result: MethodChannel.Result) {
        if (pendingSettings != null) {
            result.success(mapOf("ok" to false, "error" to "busy"))
            return
        }
        val export = method == "settingsExport"
        val pick = if (export) {
            val stamp = java.text.SimpleDateFormat("yyyyMMdd-HHmm", java.util.Locale.US).format(java.util.Date())
            Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("application/json")
                .putExtra(Intent.EXTRA_TITLE, "aethone-settings-$stamp.json")
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("*/*")
        }
        pendingSettings = args to result
        try {
            startActivityForResult(pick, if (export) REQUEST_SETTINGS_EXPORT else REQUEST_SETTINGS_IMPORT)
        } catch (e: Exception) {
            pendingSettings = null
            result.success(mapOf("ok" to false, "error" to "no-picker"))
        }
    }

    private fun finishSettings(export: Boolean, uri: android.net.Uri?) {
        val (args, result) = pendingSettings ?: return
        pendingSettings = null
        if (uri == null) {
            result.success(mapOf("ok" to false, "error" to "cancelled"))
            return
        }
        analyticsIo(result) {
            if (export) {
                val text = com.chakcaad.aethone.shield.ShieldChannel.exportText(this)
                contentResolver.openOutputStream(uri, "wt")!!.use { it.write(text.toByteArray(Charsets.UTF_8)) }
                mapOf("ok" to true, "bytes" to text.length)
            } else {
                val bytes = contentResolver.openInputStream(uri)!!.use { input ->
                    val out = java.io.ByteArrayOutputStream()
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        if (out.size() > com.chakcaad.aethone.shield.SettingsBackup.MAX_BYTES) break
                    }
                    out.toByteArray()
                }
                if (bytes.size > com.chakcaad.aethone.shield.SettingsBackup.MAX_BYTES) {
                    mapOf("ok" to false, "error" to "invalid-file", "detail" to "too-large")
                } else {
                    com.chakcaad.aethone.shield.ShieldChannel.importText(
                        this, String(bytes, Charsets.UTF_8), args["token"] as? String,
                    )
                }
            }
        }
    }

    @Suppress("UNCHECKED_CAST")
    private fun dmArgs(a: Any?): Map<String, Any?> = (a as? Map<String, Any?>) ?: emptyMap()

    private fun <T> analyticsIo(result: MethodChannel.Result, block: () -> T) {
        val main = android.os.Handler(android.os.Looper.getMainLooper())
        Thread({
            try {
                val v = block()
                main.post { result.success(v) }
            } catch (t: Throwable) {
                main.post { result.error("traffic", t.message ?: t.javaClass.simpleName, null) }
            }
        }, "aethone-analytics-io").start()
    }

    private fun finishTrafficExport(uri: android.net.Uri?) {
        val (format, result) = pendingExport ?: return
        pendingExport = null
        if (uri == null) {
            result.success(mapOf("ok" to false, "error" to "cancelled"))
            return
        }
        analyticsIo(result) {
            val text = com.chakcaad.aethone.analytics.TrafficMeter.export(this, format)
            contentResolver.openOutputStream(uri, "wt")!!.use { it.write(text.toByteArray(Charsets.UTF_8)) }
            mapOf("ok" to true, "bytes" to text.length)
        }
    }

    /// v4.19 (#1): the tunnel-mode crash on the owner's device could not be
    /// diagnosed without logs. Native crashes (SIGSEGV in an embedded core)
    /// are NOT catchable — but any uncaught JAVA throwable (the JNI bridge
    /// seam, the service lifecycle) now leaves a breadcrumb in filesDir
    /// before the process dies, so the next device test can fetch it with
    /// plain file access instead of adb logcat.
    private fun installCrashBreadcrumb() {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            runCatching {
                val stamp = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US)
                    .format(Date())
                // M4.3 C3: scrub credential-shaped JSON (Fox refresh/session/
                // access tokens, SOCKS credentials) from exception messages
                // before they reach disk; the file is also excluded from
                // backups (res/xml/backup_rules.xml, data_extraction_rules.xml).
                File(filesDir, CRASH_LOG).appendText(
                    "=== $stamp  thread=${thread.name} ===\n" +
                        com.chakcaad.aethone.fox.FoxRedact.json(Log.getStackTraceString(throwable)) + "\n",
                )
            }
            previous?.uncaughtException(thread, throwable)
        }
    }

    /// 2.5.0 permission fix — the reply is sent AT ONCE ({needsPermission:
    /// true}) and the user's answer arrives later as the `permission`
    /// tunnel event. The old bridge parked the reply until the dialog
    /// closed and emitted the event BEFORE resolving it, so Dart (still
    /// awaiting the reply) had no listener armed and then waited forever on
    /// «waiting for permission». [awaitingVpnConsent] also lets [onResume]
    /// re-check the consent in case the activity result never reaches this
    /// instance (activity recreated while the system dialog was up).
    ///
    /// Security Phase 1.2 × IAPE — [intentToken]: absent = an explicit user
    /// request (its token is minted here, BEFORE prepare(), and answered as
    /// `revocations`); present = a later automatic step of that intent,
    /// which never calls prepare() once Android revoked the VPN after the
    /// intent (prepare() would silently take it back from the app the user
    /// chose) — it is answered `revoked: true` instead.
    private fun prepareVpn(result: MethodChannel.Result, intentToken: Int? = null) {
        val gate = AethoneVpnService.intentGate
        val token = intentToken ?: gate.mint()
        if (!gate.permits(token)) {
            Log.w(TAG, "prepareVpn: the VPN was revoked after this intent — no prepare (no takeover)")
            result.success(mapOf("needsPermission" to false, "revoked" to true, "revocations" to token))
            return
        }
        val intent = try {
            VpnService.prepare(this)
        } catch (e: Exception) {
            Log.w(TAG, "VpnService.prepare threw", e)
            result.success(mapOf("needsPermission" to true, "granted" to false, "revocations" to token))
            return
        }
        if (intent == null) {
            awaitingVpnConsent = false
            result.success(mapOf("needsPermission" to false, "revocations" to token))
            return
        }
        awaitingVpnConsent = true
        result.success(mapOf("needsPermission" to true, "revocations" to token))
        try {
            startActivityForResult(intent, REQ_VPN_PERMISSION)
        } catch (e: Exception) {
            Log.w(TAG, "VPN consent dialog failed to open", e)
            awaitingVpnConsent = false
            EngineBridge.emit(mapOf("event" to "permission", "granted" to false))
        }
    }

    /// Phase 1.2 × IAPE finalization (decision 1) — Android revoked the VPN
    /// while OUR consent dialog was up: the intent that opened it is over
    /// (Dart ended its walk), so the dialog is dismissed — a later tap on it
    /// must not hand the VPN to AETHONE (the system dialog's grant runs
    /// prepareInternal and would revoke the app the user just chose). The
    /// cancelled result still arrives in onActivityResult; Dart ignores it
    /// (dead intent). A tap that wins the race is equally ignored by Dart:
    /// no tunnel starts for it.
    private fun cancelVpnConsent() {
        if (!awaitingVpnConsent) return
        Log.w(TAG, "VPN revoked while the consent dialog is up — dismissing it (no takeover)")
        try {
            finishActivity(REQ_VPN_PERMISSION)
        } catch (e: Exception) {
            Log.w(TAG, "consent dialog dismiss failed", e)
        }
    }

    override fun onResume() {
        super.onResume()
        if (awaitingVpnConsent) {
            val prepared = try { VpnService.prepare(this) == null } catch (_: Exception) { false }
            if (prepared) {
                awaitingVpnConsent = false
                Log.i(TAG, "VPN permission granted (resume re-check)")
                // Phase 1.2 × IAPE: the current revocation count — Dart
                // compares it with the intent's token (a larger count =
                // revoked during the dialog: terminal, never a re-mint).
                EngineBridge.emit(mapOf(
                    "event" to "permission", "granted" to true,
                    "revocations" to AethoneVpnService.intentGate.current(),
                ))
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_SETTINGS_EXPORT || requestCode == REQUEST_SETTINGS_IMPORT) {
            finishSettings(requestCode == REQUEST_SETTINGS_EXPORT, if (resultCode == RESULT_OK) data?.data else null)
            return
        }
        if (requestCode == REQUEST_TRAFFIC_EXPORT) {
            finishTrafficExport(if (resultCode == RESULT_OK) data?.data else null)
            return
        }
        if (requestCode == REQ_VPN_PERMISSION) {
            val granted = resultCode == RESULT_OK
            Log.i(TAG, "VPN permission granted=$granted")
            awaitingVpnConsent = false
            // Phase 1.2 × IAPE: the current revocation count (Dart: a count
            // past the intent's token = revoked during the dialog → terminal).
            EngineBridge.emit(mapOf(
                "event" to "permission", "granted" to granted,
                "revocations" to AethoneVpnService.intentGate.current(),
            ))
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
