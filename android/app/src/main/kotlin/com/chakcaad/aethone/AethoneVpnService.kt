package com.chakcaad.aethone

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import java.io.File

import dev.zeptun.Zeptun
import com.chakcaad.aethone.net.AppScopePlan
import com.chakcaad.aethone.net.AppScopePlanner
import com.chakcaad.aethone.net.HoldState
import com.chakcaad.aethone.net.Ipv6Outcome
import com.chakcaad.aethone.net.Ipv6Policy
import com.chakcaad.aethone.net.NetworkChange
import com.chakcaad.aethone.net.NetworkSnapshot
import com.chakcaad.aethone.net.NetworkWatch
import com.chakcaad.aethone.net.PackageFacts
import com.chakcaad.aethone.net.ProtectionLevel
import com.chakcaad.aethone.net.ProtectionPolicy
import com.chakcaad.aethone.net.ProtectionState
import com.chakcaad.aethone.net.ProtectionStore
import com.chakcaad.aethone.net.SessionEndLatch
import com.chakcaad.aethone.net.SystemExclusions
import com.chakcaad.aethone.net.TunGuard
import com.chakcaad.aethone.net.TunPlan
import com.chakcaad.aethone.net.TunSink

/// The whole-device tunnel («حالت اتصال: تونل»): establishes the TUN
/// interface through [VpnService.Builder] and hands its descriptor to the
/// embedded zeptun engine via the upstream JNI bridge (architecture B+).
///
/// Routing facts (prompt §4 + zeptun Android wiki, frozen pins):
///  * the SYSTEM owns the routes — `Builder` includes/excludes, `auto_route`
///    stays off (the mobile build drops the route module entirely);
///  * route-loop prevention: [Builder.addDisallowedApplication] exempts the
///    app's own uid (covers Aether, the UI and zeptun) AND zeptun's protect
///    callback routes its upstream sockets via `VpnService.protect`;
///  * the TUN parameters mirror zeptun's mobile preset defaults exactly:
///    MTU 1500, address 172.19.0.1/30 (device default), DNS 172.19.0.2
///    (dnsAddress4 = host(2) of the /30, answered by the fake-IP DNS).
///
/// The service is START_NOT_STICKY on purpose: the Aether core runs
/// in-process, so a sticky restart after process death would bring the
/// tunnel up with a DEAD core — a silent black hole. If the process dies,
/// the tunnel dies with it and the user reconnects (honest failure).
class AethoneVpnService : VpnService() {

    companion object {
        /// Battery 2.2: bounded wait for counter reads before nativeStop.
        private const val QUIESCE_MS = 2_000L
        const val EXTRA_PORT = "port"

        /// v4.31 — the selected mode carries UDP or not: every tor/psiphon
        /// family mode reaches the internet over TCP only (transport_modes
        /// `tcpOnly`; the core's socks listener accepts the UDP ASSOCIATE
        /// and then silently DROPS every non-DNS datagram, socks.rs
        /// “this listener reaches the internet over tcp only”). With UDP
        /// left enabled in zeptun, the device's QUIC/UDP flows vanish into
        /// that black hole — apps hang retransmitting instead of falling
        /// back to TCP (owner round 7: «تونل در لوکیشن های سایفون نمیتونه
        /// خوب دیتا رو رد کنه … به مقدار دیتا رد و بدل میشه و بعد دویاره
        /// دیتایی رد نمیشه» — proxy on the same port worked). With
        /// `handler.socks5.udp = "disabled"` zeptun REFUSES the flow at
        /// open (handler.zig udpOpen) and answers ICMP port-unreachable
        /// (stack/udp.zig → icmp.sendUnreachable) — the honest
        /// "this network has no UDP" every app falls back from.
        const val EXTRA_TCP_ONLY = "tcpOnly"

        /// v4.38 — the psiphon family's strict-socks handshake (owner round
        /// 13 addendum: «هسته تونل در همه نسخه‌ها … در حالت تونل با اینکه
        /// متصل نشان میدهد، هسته تونل درست دیتا رد و بدل نمیکنه» while the
        /// same port's proxy worked). The psiphon family's SOCKS target —
        /// 1821 (aether relays raw into psiphon's local proxy) or 1819
        /// handed to psiphon in -only mode — is psiphon-tunnel-core's
        /// goptlib server, whose socksFlushReadBuffer
        /// (psiphon/common/goptlib/socks.go) treats ANY byte still buffered
        /// after a SOCKS message as a fatal error and closes the
        /// connection. zeptun's defaults pipeline the handshake
        /// (encodeHandshake pipeline=true: greeting+request in one write;
        /// handler.zig auto→on without auth, and pooled connections
        /// ALWAYS) and attach optimistic data to the request
        /// (sendWithEarly) — every TCP flow of the psiphon TUNNEL died
        /// right at the handshake, while the walk's own probe speaks
        /// strictly sequential SOCKS5 and passed, so the tunnel showed
        /// Connected over a dead data path. `pipeline = false` +
        /// `optimistic_data = false` make zeptun's client fully sequential
        /// — byte-level proof: scripts/psiphon_socks_pipeline_check.py; the
        /// same two keys land in the Dart test mirror
        /// (ZeptunConfigToml) and the desktop builders
        /// (desktop_shared/desktop_engine.cpp). Deliberately additive and
        /// psiphon-scoped: every other mode keeps the pipelined default
        /// (aether's own socks.rs and tor's aether-served listener read
        /// sequentially from the stream — pipelining is harmless there).
        const val EXTRA_SOCKS_STRICT = "socksStrict"

        /// AHRE M7 (TUN level 2, Dart's AhreFlags.nativeRetarget — default
        /// OFF): this start may move a running zeptun to its target with
        /// `zeptun_retarget` instead of the restart. Dart sends it only for
        /// a non-Tor start with the flag on; absent = false = unchanged.
        const val EXTRA_NATIVE_RETARGET = "nativeRetarget"

        /// v4.21 — the Dart-side tunnel-session stamp (see MainActivity's
        /// startVpn): every event THIS instance emits carries it back so the
        /// adapter can drop the stale instance's late `down/destroy` events
        /// (owner device-test: «در حالت تونل … tunnelStartFailed / destroy»
        /// from a service that was already being torn down).
        const val EXTRA_SESSION = "session"

        /// v4.41 (owner round 17, item 4) — the per-app tunneling pick:
        /// "all" (whole-device TUN, the standing behavior), "allow" (ONLY
        /// these packages through the TUN) or "disallow" (everything
        /// EXCEPT these packages). Applied through the Builder's
        /// allow/disallow lists — mutually exclusive, so a degenerate
        /// allow-list (empty, or every entry uninstalled) falls back to
        /// the whole-device rule set.
        const val EXTRA_APP_MODE = "appMode"
        const val EXTRA_APPS = "apps"

        /// v1.1.0 — hybrid per-tunnel routing: the JSON policy (profile,
        /// tunnels with their SOCKS5 endpoints — default first — and the
        /// user's rules). Present only for a hybrid protocol with routing
        /// on; absent = the unchanged single-upstream tunnel.
        const val EXTRA_HYBRID_ROUTING = "hybridRouting"

        /// Traffic Analytics — the profile (protocol id) this tunnel's usage
        /// is booked under, and the route id of a single-tunnel protocol.
        /// Absent (older Dart) = "unknown" / the profile itself.
        const val EXTRA_ANALYTICS_PROFILE = "analyticsProfile"

        /// v4.41 (owner round 17, item 12) — the notification's «قطع اتصال»
        /// action. Handled at the very top of onStartCommand: the STORE
        /// owns the full teardown (core + TUN + state machine), so the
        /// service only forwards the request to Dart; the grace-timer
        /// fallback stops the TUN itself if no engine answers (the app
        /// process was killed) — no orphaned tunnel.
        const val ACTION_DISCONNECT = "com.chakcaad.aethone.DISCONNECT"
        private const val TAG = "AethoneVpn"
        internal const val CHANNEL_ID = "aethone_vpn"
        private const val NOTIFICATION_ID = 1

        // ZeptunStats field order (include/zeptun.h): 0 rx_packets,
        // 1 rx_bytes, 2 tx_packets, 3 tx_bytes. TUN rx = device → engine
        // (upload from the user's perspective); TUN tx = download.
        private const val STATS_RX_BYTES = 1
        private const val STATS_TX_BYTES = 3
        /// zeptun.h ZEPTUN_ERR_ALREADY_RUNNING: an engine already exists.
        private const val ZEPTUN_ERR_ALREADY_RUNNING = -7

        @Volatile
        private var instance: AethoneVpnService? = null

        /// v4.26 — the tunnel-session generation bookkeeping. [noteStart]
        /// records the session the Dart side is STARTING; [requestStop]
        /// records the stop. A `startForegroundService` delivery can land
        /// AFTER a `stopService` was already processed (OEM scheduler
        /// orderings) — that straggler start used to establish a TUN
        /// nobody owned while the app showed «disconnected» (owner round 4:
        /// «فقط اتصال هسته اول قطع میشه و همچنان تونل برقراره»). A start
        /// whose session is ≤ the stop generation now tears itself down.
        @Volatile
        private var liveSession = 0

        @Volatile
        private var stopGeneration = 0

        /// MainActivity.startVpn calls this BEFORE startForegroundService.
        /// Security Phase 1.2 × IAPE: [intent] is the token of the user
        /// intent the start belongs to (VpnIntentGate.mint at its first
        /// prepareVpn); a start of an intent Android revoked since is
        /// refused even when the request itself is newer than the revoke
        /// (the next Auto candidate). Null (older Dart) keeps Phase 1.2:
        /// the count at the request.
        fun noteStart(session: Int, intent: Int? = null) {
            liveSession = session
            noteRevocations = intent ?: intentGate.current()
            noteWalkPrepared = intent != null
        }

        /// Phase 1.2 × IAPE: the start belongs to a Dart walk whose own
        /// prepareVpn leg already made AETHONE the prepared owner (it carried
        /// the intent token minted there). Such a start never calls
        /// prepare() again: if another VPN took over in between (no onRevoke
        /// reaches us before our first establish — we were not bound yet),
        /// prepare() here would silently take it back; establish() == null
        /// reports the loss instead.
        @Volatile
        private var noteWalkPrepared = false

        /// Security Phase 1.2 (× IAPE) — revokes seen by this process
        /// ([onRevoke]) and the token of the last requested start
        /// ([noteStart]). A start whose intent predates a revoke never
        /// re-prepares.
        val intentGate = com.chakcaad.aethone.net.VpnIntentGate()

        @Volatile
        private var noteRevocations = 0

        /// v4.26 — the hardened stop path (MainActivity.stopVpn):
        ///  1. bump the stop generation — any start still in flight for a
        ///     session ≤ it self-terminates in onStartCommand;
        ///  2. tell the LIVE instance (if any) to tear zeptun + the TUN
        ///     down right now — `stopService()` alone only asks the system
        ///     to schedule onDestroy;
        ///  3. stopService as the belt-and-braces lifecycle call.
        ///
        /// Security Phase 1 (B): [kind] says WHO wants the tunnel gone. A
        /// RECONNECT (and, with the kill switch / lockdown, a FAILURE) keeps
        /// a blocking TUN up instead of opening a direct-traffic gap — see
        /// [ProtectionPolicy]. A USER stop is always the full teardown.
        ///
        /// Core Lifecycle Phase 1: [session] is the tunnel session the stop
        /// belongs to (Dart's `stopVpn` `session` key). A stop of an OLDER
        /// session than the latest noted start is STALE and never touches
        /// the newer session (see [com.chakcaad.aethone.net.StopGate]);
        /// null / 0 keeps the legacy behavior. Returns the structured
        /// outcome (`applied` / `stale` / `hold`) — Dart logs it.
        @Synchronized
        fun requestStop(
            context: Context,
            kind: ProtectionPolicy.StopKind = ProtectionPolicy.StopKind.USER,
            session: Int? = null,
        ): Map<String, Any?> {
            val d = com.chakcaad.aethone.net.StopGate.decide(session, liveSession, stopGeneration)
            stopGeneration = d.stopGeneration
            if (!d.apply) {
                Log.i(
                    TAG,
                    "lifecycle: stop ignored as stale (session=$session kind=${kind.wire} " +
                        "live=$liveSession stopGen=$stopGeneration)",
                )
                return mapOf("outcome" to "stale", "session" to session, "live" to liveSession)
            }
            val svc = instance
            // AHRE M6: any applied stop ends a recovery keep first.
            svc?.recoveryKeep?.clear()
            if (svc != null && svc.holdInsteadOfStop(kind)) {
                return mapOf("outcome" to "hold", "session" to session, "live" to liveSession)
            }
            svc?.stopFromUser()
            try {
                context.stopService(
                    Intent(context, AethoneVpnService::class.java),
                )
            } catch (t: Throwable) {
                Log.w(TAG, "stopService threw", t)
            }
            return mapOf("outcome" to "applied", "session" to session, "live" to liveSession)
        }

        /// AHRE M6 (TUN level 1, behind Dart's AhreFlags.tunReuse, default
        /// OFF) — keep the live session TUN + zeptun through a same-route
        /// core restart instead of the reconnect stop. Same monitor as
        /// [requestStop], so a keep and a stop never interleave. Outcome
        /// `kept` (with the clamped budget) or `refused` (with a reason —
        /// Dart then takes the unchanged `stopVpn('reconnect')` road). See
        /// [com.chakcaad.aethone.net.RecoveryKeep].
        @Synchronized
        fun keepForRecovery(session: Int?, budgetMs: Long?): Map<String, Any?> {
            val svc = instance
                ?: return mapOf("outcome" to "refused", "reason" to "no-service")
            val snap = svc.tun.snapshot()
            val d = com.chakcaad.aethone.net.RecoveryKeep.decide(
                session = session,
                liveSession = liveSession,
                stopGeneration = stopGeneration,
                engineRunning = svc.zeptunUp &&
                    svc.engine.state() == com.chakcaad.aethone.analytics.EngineLifecycle.State.RUNNING,
                tunSession = snap.session,
                consentLost = snap.consentLost,
                holdActive = svc.holdState.current != null || snap.hold,
                budgetMs = budgetMs,
                nowMs = System.currentTimeMillis(),
            )
            return when (d) {
                is com.chakcaad.aethone.net.RecoveryKeep.Decision.Refuse -> {
                    Log.i(TAG, "recovery keep refused (${d.reason}) session=$session live=$liveSession")
                    mapOf("outcome" to "refused", "reason" to d.reason)
                }
                is com.chakcaad.aethone.net.RecoveryKeep.Decision.Keep -> {
                    val a = svc.recoveryKeep.begin(session!!, d.deadlineMs)
                    svc.main.postDelayed({ svc.onRecoveryKeepExpired(a.generation) }, d.budgetMs)
                    Log.i(TAG, "recovery keep: session $session TUN kept, budget ${d.budgetMs} ms")
                    mapOf("outcome" to "kept", "budgetMs" to d.budgetMs, "session" to session)
                }
            }
        }

        /// AHRE M6 — ends a keep that expired or failed (see
        /// [com.chakcaad.aethone.net.RecoveryKeep.endAction]). Same monitor
        /// as [requestStop]; never leaves a kept zeptun without an owner.
        @Synchronized
        internal fun endRecoveryKeep(
            context: Context,
            kind: ProtectionPolicy.StopKind,
            keepSession: Int,
        ): String {
            val svc = instance
            val action = com.chakcaad.aethone.net.RecoveryKeep.endAction(
                keepSession, svc?.sessionId ?: 0, liveSession, stopGeneration,
            )
            Log.w(TAG, "recovery keep end (session $keepSession, ${kind.wire}): $action")
            when (action) {
                com.chakcaad.aethone.net.RecoveryKeep.EndAction.GATED_STOP ->
                    requestStop(context, kind, keepSession)
                com.chakcaad.aethone.net.RecoveryKeep.EndAction.FORCE_STOP -> if (svc != null) {
                    svc.recoveryKeep.clear()
                    if (!svc.holdInsteadOfStop(kind)) {
                        svc.stopFromUser()
                        try {
                            context.stopService(Intent(context, AethoneVpnService::class.java))
                        } catch (t: Throwable) {
                            Log.w(TAG, "stopService threw", t)
                        }
                    }
                }
                com.chakcaad.aethone.net.RecoveryKeep.EndAction.NONE -> Unit
            }
            return action.name
        }

        /// Core Lifecycle Phase 1 — the highest tunnel-session number this
        /// PROCESS has seen (noted starts and stops). A recreated Dart
        /// isolate restarts its session counter at 0; it seeds the counter
        /// from this floor (vpnStatus `sessionFloor`) so its next start is
        /// never refused as a straggler and its stops are never stale.
        fun sessionFloor(): Int = maxOf(liveSession, stopGeneration)

        /// Test seam: the stop generation.
        internal fun debugStopGeneration(): Int = stopGeneration

        /// Test seam: resets the process-wide session bookkeeping.
        internal fun debugResetSessions() {
            liveSession = 0
            stopGeneration = 0
        }

        fun status(): Map<String, Any?> {
            val base = statusOf()
            // Core Lifecycle Phase 1: the session floor (see sessionFloor)
            // and the live instance's own session stamp ride along.
            val svc = instance
            return base + mapOf(
                "sessionFloor" to sessionFloor(),
                "session" to svc?.sessionId?.takeIf { it > 0 },
                // AHRE M6: a kept TUN with the core restarting (blocking by
                // construction: no listener behind zeptun). `running` stays
                // true on purpose: a recreated Dart isolate's resync then
                // probes the listener and FAILURE-stops a dead one.
                "recovering" to (svc?.recoveryKeep?.current != null),
            )
        }

        private fun statusOf(): Map<String, Any?> {
            val svc = instance ?: return mapOf("running" to false, "port" to null)
            // Security Phase 1 (B): a protection hold is NOT a running
            // tunnel (no engine serves it) — never adopted as Connected.
            val hold = svc.holdState.current
            val snap = svc.tun.snapshot()
            // Security Phase 1.2: revoked / taken over — nothing of ours is
            // active, whatever descriptors are still open.
            if (snap.consentLost && !svc.zeptunUp) {
                return mapOf("running" to false, "port" to null, "revoked" to true)
            }
            if (hold != null && !svc.zeptunUp) {
                // "blocking" ONLY for a verified hold (a successful
                // establish(), no revoke since); an adopted session after
                // establish() threw is UNKNOWN — never claimed as blocking.
                return mapOf(
                    "running" to false,
                    "port" to null,
                    "blocking" to snap.holdVerified,
                    "holdUnverified" to (snap.hold && !snap.holdVerified),
                    "holdReason" to hold.reason,
                )
            }
            // Battery 2.4: STOP_FAILED is neither a healthy tunnel nor a
            // clean disconnect — never report it as running (the Dart resync
            // would adopt it as Connected); say what it is instead.
            val st = svc.engine.state()
            if (st == com.chakcaad.aethone.analytics.EngineLifecycle.State.STOP_FAILED) {
                return mapOf(
                    "running" to false,
                    "port" to svc.socksPort,
                    "engine" to st.name,
                    "stopFailed" to true,
                    "error" to "engine-stop-failed:" +
                        (svc.engine.lastStopError?.let { svc.describeChain(it) } ?: "unknown"),
                )
            }
            // Security Phase 1.2: a service object with no engine (STOPPED),
            // no TUN session and no hold serves nothing — never "running"
            // (the same picture protection() reports as "off"; before this,
            // an idle service said running=true and the Dart resync had to
            // discover the absent listener by probing).
            if (st == com.chakcaad.aethone.analytics.EngineLifecycle.State.STOPPED &&
                !snap.session && !snap.hold && !svc.zeptunUp
            ) {
                return mapOf("running" to false, "port" to null, "engine" to st.name, "idle" to true)
            }
            return mapOf("running" to true, "port" to svc.socksPort, "engine" to st.name)
        }

        /// Revoke lifecycle cleanup (2026-12-16) — whether a NEW session
        /// really owns the VPN right now (RevokeNotice.mayClear): the
        /// service alive, its engine RUNNING over an installed TUN session,
        /// no revoke latched since. Read by MainActivity's
        /// `clearStaleRevokeNotice`.
        fun ownsLiveTunnel(): Boolean {
            val svc = instance ?: return false
            val snap = svc.tun.snapshot()
            return RevokeNotice.mayClear(
                serviceAlive = true,
                engineRunning = svc.zeptunUp &&
                    svc.engine.state() == com.chakcaad.aethone.analytics.EngineLifecycle.State.RUNNING,
                tunSession = snap.session,
                consentLost = snap.consentLost,
            )
        }

        /// Security Phase 1 — the honest protection picture for the UI:
        /// what is enforced now, by whom, and what is merely configured.
        /// `alwaysOn` / `lockdown` are only knowable from a RUNNING service
        /// (VpnService.isAlwaysOn / isLockdownEnabled, API 29+): null =
        /// unknown, never guessed.
        fun protection(context: Context): Map<String, Any?> {
            val svc = instance
            val ks = ProtectionStore.resolveKillSwitch(context)
            val killSwitch = ks.value
            val alwaysOn = svc?.alwaysOnOrNull()
            val lockdown = svc?.lockdownOrNull()
            val hold = svc?.holdState?.current
            val engineState = svc?.engine?.state()
            val snap = svc?.tun?.snapshot()
            // Security Phase 1.1 — the RUNTIME state, from the interfaces that
            // really exist (TunGuard), never from settings alone:
            // (Phase 1.2: net/ProtectionState.kt — revoked / unknown are
            // distinct from blocking; an open fd alone proves nothing.)
            val state = ProtectionState.derive(
                serviceAlive = svc != null,
                engineRunning = engineState == com.chakcaad.aethone.analytics.EngineLifecycle.State.RUNNING,
                engineStopFailed = engineState == com.chakcaad.aethone.analytics.EngineLifecycle.State.STOP_FAILED,
                zeptunUp = svc?.zeptunUp == true,
                holdWanted = hold != null,
                tun = snap,
            ).wire
            return mapOf(
                "state" to state,
                "killSwitch" to killSwitch,
                "killSwitchSource" to ks.source.wire,
                "tunSession" to (snap?.session == true && snap.consentLost != true),
                // Phase 1.2: tunHold = a VERIFIED blocking TUN; an open but
                // unproven descriptor is reported separately.
                "tunHold" to (snap?.holdVerified == true),
                "tunHoldUnverified" to (snap != null && snap.hold && !snap.holdVerified && !snap.consentLost),
                "consentLost" to (snap?.consentLost == true),
                "holdAdoptions" to (snap?.adoptions ?: 0),
                "systemExclusions" to ProtectionStore.systemExclusions(context),
                "alwaysOn" to alwaysOn,
                "lockdown" to lockdown,
                "level" to ProtectionLevel.of(killSwitch, lockdown).wire,
                "holdReason" to hold?.reason,
                "holdSinceMs" to hold?.sinceMs,
                "holdDeadlineMs" to hold?.deadlineMs,
                "ipv6" to (svc?.liveIpv6?.name?.lowercase()),
                // M4.3: what the live tunnel does with UDP ("off" = zeptun
                // refuses all UDP, "fox-routes-off" = only Fox-routed UDP
                // refused, "on"); null before the first start.
                "udp" to svc?.liveUdp,
                "scope" to svc?.liveScopeReport?.toMap(),
                "network" to svc?.netWatch?.current?.toMap(),
                "apiLevel" to Build.VERSION.SDK_INT,
            )
        }

        /// Security Phase 1 (B) — the Dart walk ended in a TERMINAL failure
        /// (its single failure seam, _emitFail). A reconnect hold left by the
        /// walk's cleanup becomes indefinite with the kill switch / lockdown,
        /// and is released otherwise (no 60 s of blocked traffic after an
        /// honest failure without the kill switch).
        fun terminalFailure(context: Context) {
            val svc = instance ?: return
            // AHRE M6: a walk that failed while its TUN was KEPT for recovery
            // (zeptun still up over a dead listener) ends through the
            // ordinary FAILURE stop of that session — ProtectionPolicy then
            // holds (kill switch / lockdown) or tears down, as it would have
            // after the unchanged reconnect road. Never left "recovering".
            svc.recoveryKeep.clear()?.let { keep ->
                endRecoveryKeep(context, ProtectionPolicy.StopKind.FAILURE, keep.session)
                return
            }
            if (svc.holdState.current == null || svc.zeptunUp) return
            val decision = ProtectionPolicy.decide(
                ProtectionPolicy.StopKind.FAILURE,
                ProtectionStore.killSwitch(context),
                svc.lockdownOrNull() == true,
                System.currentTimeMillis(),
            )
            if (decision is ProtectionPolicy.Decision.Hold) {
                synchronized(svc.holdLock) { svc.holdState.makeIndefinite("failure") }
                svc.refreshHoldNotification()
            } else {
                svc.stopFromUser()
            }
        }

        /// The kill switch was switched at runtime: a bounded hold becomes
        /// indefinite when it turns on; when it turns off nothing is torn
        /// down here (the running hold keeps its own lifecycle).
        fun onProtectionConfigChanged(context: Context) {
            val svc = instance ?: return
            if (ProtectionStore.killSwitch(context) && svc.holdState.current != null) {
                synchronized(svc.holdLock) {
                    svc.holdState.makeIndefinite(svc.holdState.current?.reason ?: "kill-switch")
                }
                svc.refreshHoldNotification()
            }
        }

        fun counters(): Map<String, Any?> {
            val svc = instance
                ?: return mapOf("rxBytes" to -1L, "txBytes" to -1L)
            return mapOf(
                "rxBytes" to svc.readCounter(STATS_RX_BYTES),
                "txBytes" to svc.readCounter(STATS_TX_BYTES),
            )
        }

        /// Smart Data Manager — what the RUNNING tunnel covers: whether its
        /// per-flow callbacks are on (routed start) and its per-app scope.
        /// null = no tunnel up (VPN off, proxy mode, starting, stopping).
        data class TunnelScope(val routed: Boolean, val appMode: String, val apps: Set<String>)

        fun tunnelScope(): TunnelScope? {
            val svc = instance ?: return null
            if (!svc.zeptunUp || svc.engine.state() != com.chakcaad.aethone.analytics.EngineLifecycle.State.RUNNING) return null
            return svc.liveScope
        }

        /// Smart Data Manager (phase 2) — the tunnel's total TUN bytes (rx +
        /// tx) through the counter gate: an in-process read used to skip
        /// NetworkStats queries while the tunnel is idle. null = no engine /
        /// unreadable (the caller then never skips).
        fun tunnelBytes(): Long? {
            val svc = instance ?: return null
            if (!svc.zeptunUp) return null
            val rx = svc.readCounter(STATS_RX_BYTES)
            val tx = svc.readCounter(STATS_TX_BYTES)
            return if (rx < 0 || tx < 0) null else rx + tx
        }

        /// Smart Data Manager — zeptun_revalidate_flows through the counter
        /// gate: runs only while the engine is OPEN and can never overlap
        /// nativeStop's destroy (the same door every counter read uses).
        fun revalidateFlowsGated(): Boolean {
            val svc = instance ?: return false
            if (!svc.zeptunUp) return false
            return svc.counterGate.read { Zeptun.nativeRevalidateFlows().toLong() } == 0L
        }
    }

    /// Security Phase 1.1 — the ONE owner of the session TUN and the hold
    /// TUN (net/TunGuard.kt): no path closes the last interface owning the
    /// VPN network while a hold is wanted, and no two holds coexist.
    internal val tun = TunGuard<ParcelFileDescriptor> { it.close() }
    private val descriptor: ParcelFileDescriptor? get() = tun.session

    // ---- Security Phase 1 (B) — the protection hold -----------------------
    /// The hold bookkeeping (mutated under [holdLock]).
    internal val holdState = HoldState()
    private val holdLock = Any()
    /// The blocking TUN's fd while a hold owns the VPN network (nobody reads
    /// it: every tunneled packet is dropped — the kill switch).
    private val holdFd: ParcelFileDescriptor? get() = tun.hold
    /// The app scope the hold mirrors (the last real tunnel's scope): an
    /// app the user excluded stays direct during a hold, a tunneled app is
    /// blocked. null = whole-device (+ configured system exclusions).
    @Volatile private var holdScope: AppScopePlan? = null
    internal val main = android.os.Handler(android.os.Looper.getMainLooper())
    /// AHRE M6 — the recovery keep (see RecoveryKeep). Cleared by every
    /// stop, revoke, destroy and accepted start.
    internal val recoveryKeep = com.chakcaad.aethone.net.RecoveryKeep.State()

    // ---- Security Phase 1 — what the running TUN really is (status) -------
    @Volatile internal var liveIpv6: Ipv6Outcome? = null
    @Volatile internal var liveUdp: String? = null
    @Volatile internal var liveScopeReport: AppScopePlan.Report? = null
    @Volatile internal var netWatch: NetworkWatch? = null
    private var socksPort: Int = 1819
    @Volatile private var zeptunUp = false
    @Volatile private var meteredLive = false
    // Battery 2.2: every nativeCounter call goes through this gate.
    private val counterGate = com.chakcaad.aethone.analytics.CounterReadGate()
    // Battery 2.3: one engine at a time; teardown only after nativeStop.
    private val engine = com.chakcaad.aethone.analytics.EngineLifecycle(counterGate, QUIESCE_MS)
    private var meteredProfile = ""

    /// v4.31 — the udp mode zeptun is CURRENTLY serving; a mode switch
    /// between a UDP-carrying leg and a TCP-only one on the SAME port
    /// (e.g. MASQUE 1819 → PSIPHON ONLY 1819) must restart zeptun, exactly
    /// like a port change — the blackhole/ICMP behaviour differs.
    private var socksTcpOnly: Boolean = false

    /// v4.38 — the strict-socks handshake zeptun is CURRENTLY serving
    /// (psiphon family only); same restart semantics as [socksTcpOnly].
    private var socksStrictLive: Boolean = false

    /// AHRE M7 — the port the running zeptun REALLY dials (set when the
    /// engine is published and on every accepted retarget). [socksPort] is
    /// overwritten with the incoming port before [startTunnel] compares it,
    /// so the target comparison reads this one (SocksTarget.differs).
    private var livePort: Int = 0

    /// AHRE M7 — the start that created the running engine asked for a
    /// native retarget (flag on, not Tor). False = never retargeted.
    private var liveRetargetable: Boolean = false

    /// v4.41 — the per-app tunneling key ("mode|sorted,packages") the TUN
    /// is CURRENTLY configured with; a change restarts the tunnel exactly
    /// like a port change (an already-established TUN cannot be re-scoped).
    private var liveAppsKey: String = "all|"

    /// v1.1.0 — the hybrid-routing key (profile + route servers) zeptun is
    /// CURRENTLY serving; "" = unrouted. Rules alone never restart the
    /// tunnel (they update live through HybridRouter.update); a different
    /// profile or set of route servers does, like a port change.
    private var liveRoutingKey: String = ""

    /// Family Shield: whether the running zeptun was started shielded (IPv6
    /// captured, DNS hijack, routed callbacks). Toggling it restarts the
    /// tunnel like a port change; rule edits alone never do.
    @Volatile private var liveShield: Boolean = false

    /// Smart Data Manager — the running tunnel's flow-callback / app scope
    /// (see [tunnelScope]); null while no engine is published.
    @Volatile private var liveScope: TunnelScope? = null

    /// Family Shield 2.1 — the loopback-gate session zeptun authenticates
    /// with (secret prefix; a new session restarts zeptun).
    private var liveGateKey: String = ""

    /// Traffic Analytics: the profile of the current start intent.
    private var analyticsProfile: String = "unknown"

    private fun analyticsRoutes(
        routing: com.chakcaad.aethone.routing.HybridRouter.Config?,
    ): List<String> = routing?.endpoints?.keys?.toList() ?: listOf(analyticsProfile)

    /// v4.21 — the session stamp from the start intent (0 when absent,
    /// e.g. an external start); echoed on EVERY event this instance emits.
    private var sessionId: Int = 0

    /// Revoke lifecycle cleanup (2026-12-16) — the first terminal cause of
    /// the current tunnel session wins (net/SessionEndLatch.kt): a revoke
    /// followed by Dart's cleanup stop / onDestroy is ONE session end
    /// (`tunnel down (revoked)`), never a second `user-stop` / `destroy`
    /// end that re-runs the per-session teardown.
    internal val endLatch = SessionEndLatch()

    override fun onCreate() {
        super.onCreate()
        instance = this
        // Family Shield phase 2: start reading the cached category lists now,
        // so the first armed snapshot does not wait for them.
        runCatching { com.chakcaad.aethone.shield.ShieldLists.preload(this) }
        // v2.1.0 — the control-center surfaces: the tile/widget read
        // this instance's existence as their LIVE state; announce it.
        runCatching { AethoneWidgetProvider.pushUpdate(this) }
        // Security Phase 1 (C + E): the underlying-network sensor lives
        // exactly as long as this service (stopped in onDestroy).
        netWatch = NetworkWatch(this, ::onNetworkChange).also { it.start() }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // v4.41 — the notification's Disconnect action: never reaches the
        // start path (the service is already foreground; the action was
        // posted from its live notification).
        if (intent?.action == ACTION_DISCONNECT) {
            Log.i(TAG, "disconnect requested from the notification")
            EngineBridge.invoke(
                "onNotificationDisconnect",
                mapOf("session" to sessionId),
            )
            // The honest fallback: if no Dart engine answers within the
            // grace window (process killed), stop the tunnel ourselves.
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed(
                {
                    // Security Phase 1: a protection hold is released by the
                    // same action (a blocked device must always have a way
                    // out that needs no app UI).
                    if (instance === this && (zeptunUp || holdState.current != null)) stopFromUser()
                },
                600,
            )
            return START_NOT_STICKY
        }
        // Security Phase 1 (B) — a start AETHONE's UI did not send (the
        // system's Always-on VPN after boot / a restart: action
        // android.net.VpnService, no session stamp). It used to start zeptun
        // on the default port with NO core behind it and report
        // running=true (a black hole that claimed to be Connected).
        if (intent == null || !intent.hasExtra(EXTRA_SESSION)) {
            handleExternalStart()
            return START_NOT_STICKY
        }
        startForegroundCompat()
        val incomingSession = intent.getIntExtra(EXTRA_SESSION, 0)
        // Security Phase 1.1 — a straggler start of an OLD session must not
        // touch a NEWER live tunnel/hold: it used to overwrite sessionId and
        // socksPort and then stopTunnel() the running engine (closing its
        // TUN = direct traffic while the UI showed Connected). Ignore it.
        if (incomingSession != 0 && incomingSession <= stopGeneration &&
            (zeptunUp || holdState.current != null) && sessionId > incomingSession
        ) {
            Log.i(TAG, "stale start (session $incomingSession) ignored: session $sessionId is live")
            return START_NOT_STICKY
        }
        val port = intent.getIntExtra(EXTRA_PORT, 1819)
        socksPort = port
        sessionId = incomingSession
        val tcpOnly = intent?.getBooleanExtra(EXTRA_TCP_ONLY, false) ?: false
        val socksStrict = intent?.getBooleanExtra(EXTRA_SOCKS_STRICT, false) ?: false
        val nativeRetarget = intent?.getBooleanExtra(EXTRA_NATIVE_RETARGET, false) ?: false
        // v4.41 — the per-app tunneling pick (older Dart halves send
        // nothing; "all" + an empty list keeps the whole-device rule set).
        val appMode = intent?.getStringExtra(EXTRA_APP_MODE) ?: "all"
        @Suppress("UNCHECKED_CAST")
        val apps = (intent?.getStringArrayListExtra(EXTRA_APPS) ?: arrayListOf())
            .filter { it.isNotBlank() }
        val routing = com.chakcaad.aethone.routing.HybridRouter.parse(
            intent?.getStringExtra(EXTRA_HYBRID_ROUTING),
        )
        analyticsProfile = intent?.getStringExtra(EXTRA_ANALYTICS_PROFILE)
            ?: routing?.profile ?: "unknown"

        // v4.26 — the straggler gate: this start was superseded by a stop
        // (a `stopVpn` processed while the start delivery was still in
        // flight — the lost-cancel window's platform half). Establishing
        // the TUN here would orphan it: nobody is waiting for `up`.
        if (sessionId != 0 && sessionId <= stopGeneration) {
            Log.i(
                TAG,
                "stale tunnel start (session $sessionId ≤ stop $stopGeneration) — refusing",
            )
            stopTunnel("stale-start")
            stopSelfUnlessHolding()
            return START_NOT_STICKY
        }
        // Revoke lifecycle cleanup: an accepted start opens a new session —
        // its own first terminal cause is recorded fresh.
        endLatch.begin(sessionId)
        // AHRE M6: an accepted start ends a recovery keep (the same target
        // re-enters "already serving"; a different one takes the hold road).
        recoveryKeep.clear()?.let { Log.i(TAG, "recovery keep ended by start of session $sessionId") }
        // v4.28 — the zeptun PRE-FLIGHT (owner round 5: «tunnel start
        // failed start-threw:NoClassDefFoundError»). NoClassDefFoundError is
        // the RETRY face of an earlier, swallowed class-init failure: the
        // first System.loadLibrary("zeptun-jni") threw (an
        // UnsatisfiedLinkError — a missing .so, a missing symbol, a rejected
        // alignment…), the object's <clinit> stays failed for the REST of
        // the process, and every later touch degrades to a bare
        // NoClassDefFoundError that names NOTHING. The old
        // start-threw:<simpleName> surfaced exactly that anonymous retry
        // face. The pre-flight forces the load HERE — before any TUN
        // exists — and reports the FULL cause chain plus the on-disk
        // nativeLibraryDir listing, so the next device report names the
        // real missing piece instead of a bare retry symptom.
        try {
            Zeptun.nativeVersion()
        } catch (t: Throwable) {
            val dir = applicationInfo.nativeLibraryDir
            Log.e(
                TAG,
                "zeptun bridge load failed (nativeLibraryDir=$dir: " +
                    "${File(dir).list()?.joinToString(prefix = "[", separator = ", ", postfix = "]")})",
                t,
            )
            EngineBridge.emit(downEvent("zeptun-load-failed:${describeChain(t)}"))
            stopSelfUnlessHolding()
            return START_NOT_STICKY
        }
        // v4.19 (#1 hardening): the tunnel leg is the one place where a
        // thrown Java-level error used to KILL the process mid-connection
        // (an UnsatisfiedLinkError from the JNI bridge, a lifecycle
        // exception…). Every throwable is now converted into the honest
        // "down" event — Dart fails the walk with tunnelStartFailed and the
        // app survives to show it. Native crashes (SIGSEGV inside the
        // embedded cores) stay uncatchable, as everywhere on Android — the
        // uncaught-exception breadcrumb in MainActivity covers the Java
        // seam and adb logcat remains the native-truth source.
        try {
            // v4.31b — the reason STRING (was a bare boolean): a zeptun
            // config/start failure used to surface as «establish-failed",
            // the VPN-consent/establish message — exactly the masquerade
            // that hid v4.31's TOML type error for a whole device round.
            // Each stage now names itself: consent/establish failures stay
            // "establish-failed", a nativeStart rc≠0 is
            // "zeptun-start-failed:rc=N".
            val failReason = startTunnel(port, tcpOnly, socksStrict, appMode, apps, routing, nativeRetarget)
            if (failReason != null) {
                Log.e(TAG, "tunnel start refused: $failReason")
                EngineBridge.emit(downEvent(failReason))
                stopSelfUnlessHolding()
                return START_NOT_STICKY
            }
        } catch (t: Throwable) {
            Log.e(TAG, "tunnel start threw", t)
            EngineBridge.emit(downEvent("start-threw:${describeChain(t)}"))
            stopTunnel("start-threw")
            stopSelfUnlessHolding()
            return START_NOT_STICKY
        }
        return START_NOT_STICKY
    }

    // ---- Security Phase 1 (B) — protection hold ---------------------------

    private fun nowMs() = System.currentTimeMillis()

    /// VpnService.isAlwaysOn (API 29+); null = unknowable on this device.
    internal fun alwaysOnOrNull(): Boolean? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) runCatching { isAlwaysOn }.getOrNull() else null

    /// VpnService.isLockdownEnabled (API 29+); null = unknowable.
    internal fun lockdownOrNull(): Boolean? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) runCatching { isLockdownEnabled }.getOrNull() else null

    private fun packageFacts(): PackageFacts = object : PackageFacts {
        override fun uidOf(pkg: String): Int? = try {
            packageManager.getApplicationInfo(pkg, 0).uid
        } catch (_: Exception) {
            null
        }

        override fun packagesForUid(uid: Int): List<String> =
            runCatching { packageManager.getPackagesForUid(uid)?.toList() }.getOrNull() ?: emptyList()

        @Suppress("DEPRECATION") // sharedUserId: deprecated for NEW apps, still reported
        override fun declaresSharedUid(pkg: String): Boolean = runCatching {
            packageManager.getPackageInfo(pkg, 0).sharedUserId != null
        }.getOrDefault(false)
    }

    private fun planScope(appMode: String, apps: List<String>, systemProfile: String): AppScopePlan =
        AppScopePlanner.plan(
            appMode, apps, SystemExclusions.packagesFor(systemProfile), packageName, packageFacts(),
        )

    /// The production [TunSink]: a VpnService.Builder.
    private class BuilderSink(val builder: VpnService.Builder) : TunSink {
        override fun setSession(name: String) { builder.setSession(name) }
        override fun setMtu(mtu: Int) { builder.setMtu(mtu) }
        override fun addAddress(address: String, prefix: Int) { builder.addAddress(address, prefix) }
        override fun addRoute(address: String, prefix: Int) { builder.addRoute(address, prefix) }
        override fun addDnsServer(address: String) { builder.addDnsServer(address) }
        override fun addAllowedApplication(pkg: String) { builder.addAllowedApplication(pkg) }
        override fun addDisallowedApplication(pkg: String) { builder.addDisallowedApplication(pkg) }
    }

    /// Establishes the blocking TUN (IPv4 + default route, IPv6 left
    /// unconfigured = blocked, the last real scope). Nobody reads it, so
    /// every tunneled packet is dropped. Establishing it while another TUN
    /// is up is the documented seamless handover: the old interface is
    /// deactivated, traffic never falls back to the physical network.
    ///
    /// Security Phase 1.2 — the result is TYPED: establish() returning null
    /// (AOSP Vpn.establish: not the prepared owner / consent appop gone —
    /// never a transient failure) is NOT the same as establish() throwing
    /// (we were the owner at its first gate; the old interface may or may
    /// not have survived the partial handover). Phase 1.1 merged both into
    /// null and adopted on either.
    private fun newHoldFd(): TunGuard.Establish<ParcelFileDescriptor> {
        val scope = holdScope ?: planScope("all", emptyList(), ProtectionStore.systemExclusions(this))
        return try {
            val (sink, _) = TunPlan(Ipv6Policy.BLOCK, scope).apply { BuilderSink(Builder()) }
            val fd = (sink as BuilderSink).builder.establish()
            if (fd == null) {
                Log.e(TAG, "hold TUN: Builder.establish() returned null — VPN not prepared for us / consent revoked (CONSENT_LOST)")
                TunGuard.Establish.NotPrepared
            } else {
                TunGuard.Establish.Ok(fd)
            }
        } catch (t: Throwable) {
            Log.e(TAG, "hold TUN: establish threw (${t.javaClass.simpleName}) — ownership of the old interface unknown", t)
            TunGuard.Establish.Threw(t)
        }
    }

    /// Security Phase 1.1 (CRITICAL #1) / 1.2 — secure a blocking interface:
    /// a fresh hold TUN, the existing verified hold, or — only when
    /// establish() THREW — the still-open session TUN kept as an
    /// UNVERIFIED hold (closing it could only open a path; it is reported
    /// as unknown, never as blocking). False when nothing can block:
    /// establish() returned null / a revoke was seen (Android gave the VPN
    /// away and already reset our interface) or no interface exists.
    ///
    /// Phase 1.2: no VpnService.prepare() here any more. prepare() is not a
    /// consent query — for a pre-consented package that is not the current
    /// owner it calls Vpn.prepareInternal(ourPkg) and silently takes the VPN
    /// back from the app the user just switched to (that app gets
    /// onRevoke). A stop/cleanup path must never do that.
    private fun coverWithHold(): Boolean {
        val c = tun.coverBeforeStop(::newHoldFd)
        when (c) {
            TunGuard.Cover.ADOPTED_UNVERIFIED ->
                Log.e(TAG, "hold TUN unavailable (establish threw) — session TUN kept open; protection state UNKNOWN")
            TunGuard.Cover.CONSENT_LOST ->
                Log.w(TAG, "hold impossible: VPN consent lost / another VPN owns the network (no takeover attempted)")
            TunGuard.Cover.NO_INTERFACE ->
                Log.w(TAG, "hold impossible: establish threw and no interface exists")
            else -> Unit
        }
        return c.holds
    }

    /// RECONNECT / FAILURE stops that the policy turns into a hold.
    internal fun holdInsteadOfStop(kind: ProtectionPolicy.StopKind): Boolean {
        val active = zeptunUp || tun.anyOpen || holdState.current != null
        if (!active) return false
        val d = ProtectionPolicy.decide(
            kind, ProtectionStore.killSwitch(this), lockdownOrNull() == true, nowMs(),
        )
        if (d !is ProtectionPolicy.Decision.Hold) return false
        return enterHold(kind.wire, d.deadlineMs)
    }

    /// Hold FIRST (the blocking TUN takes the VPN network over), engine
    /// down second — the order is the whole point: no direct-traffic gap.
    private fun enterHold(reason: String, deadlineMs: Long?): Boolean {
        if (!coverWithHold()) return false
        val h = synchronized(holdLock) { holdState.enter(reason, nowMs(), deadlineMs) }
        // Phase 1.2: a revoke (binder thread) that landed between the cover
        // and the hold bookkeeping wins — no logical hold on a dead interface.
        if (tun.consentLost) {
            Log.w(TAG, "revoke raced the hold ($reason) — not holding")
            releaseHold()
            return false
        }
        Log.i(TAG, "protection hold ($reason) deadline=${deadlineMs?.let { it - nowMs() } ?: "none"}")
        // a hold keeps the session open (reconnect / failure cover): its
        // real end is recorded later by the stop that ends it
        stopTunnel(reason, terminal = false)
        h.deadlineMs?.let { deadline ->
            main.postDelayed({ onHoldExpired(h.generation) }, (deadline - nowMs()).coerceAtLeast(0))
        }
        refreshHoldNotification()
        return true
    }

    private fun onHoldExpired(generation: Int) {
        val expired = synchronized(holdLock) { holdState.isExpired(generation, nowMs()) }
        if (!expired || zeptunUp) return
        Log.i(TAG, "protection hold expired (no kill switch) — releasing")
        stopFromUser()
    }

    private fun releaseHold() {
        synchronized(holdLock) { holdState.release() }
        tun.releaseHold()
    }

    /// AHRE M6 — the keep's own bound: no newer start arrived in time.
    /// The keep becomes the ordinary RECONNECT stop of its session, so
    /// ProtectionPolicy (kill switch / lockdown) decides hold or release
    /// exactly as on the unchanged road. A stale stop (a newer start was
    /// already noted) is a no-op by StopGate.
    internal fun onRecoveryKeepExpired(generation: Int) {
        val a = recoveryKeep.expire(generation) ?: return
        Log.w(TAG, "recovery keep expired (session ${a.session}) — reconnect stop")
        endRecoveryKeep(this, ProtectionPolicy.StopKind.RECONNECT, a.session)
    }

    /// The service only stops itself when no hold owns the VPN network: a
    /// failed start during a hold leaves the device BLOCKED, never direct.
    private fun stopSelfUnlessHolding() {
        if (holdState.current == null) {
            stopSelf()
        } else {
            if ((holdFd == null || tun.consentLost) && !coverWithHold()) {
                // consent gone: nothing can hold — honest teardown
                stopFromUser()
                return
            }
            refreshHoldNotification()
        }
    }

    /// The system started the service by itself (Always-on).
    private fun handleExternalStart() {
        startForegroundCompat()
        if (zeptunUp || holdState.current != null) return
        val d = ProtectionPolicy.decide(
            ProtectionPolicy.StopKind.EXTERNAL,
            ProtectionStore.killSwitch(this), lockdownOrNull() == true, nowMs(),
        )
        if (d is ProtectionPolicy.Decision.Hold && enterHold("always-on-start", d.deadlineMs)) {
            Log.i(TAG, "external (Always-on) start: holding a blocking TUN until the user connects")
            return
        }
        // No kill switch, no lockdown: there is no core without the app, so
        // step aside instead of pretending (no black-hole "Connected").
        Log.i(TAG, "external (Always-on) start without kill switch/lockdown — not establishing")
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun onNetworkChange(change: NetworkChange, snap: NetworkSnapshot) {
        Log.i(TAG, "network ${change.wire}: ${snap.transport} validated=${snap.validated} captive=${snap.captive}")
        EngineBridge.invoke("onNetworkEvent", snap.toMap() + ("change" to change.wire))
        if (holdState.current != null) refreshHoldNotification()
    }

    internal fun refreshHoldNotification() {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        runCatching { nm.notify(NOTIFICATION_ID, buildNotification()) }
    }

    /// v4.28 — the full throwable chain for the emitted reason:
    /// `NoClassDefFoundError: … caused by UnsatisfiedLinkError: dlopen
    /// failed: …`. The bare simpleName hid everything the diagnosis needs;
    /// the chain is bounded so a UI reason line never becomes a dump.
    private fun describeChain(t: Throwable): String {
        val sb = StringBuilder(t.javaClass.simpleName)
        t.message?.takeIf { it.isNotBlank() }?.let { sb.append(": ").append(it) }
        var cause = t.cause
        var budget = 300
        while (cause != null && budget > 0) {
            val part =
                " caused by ${cause.javaClass.simpleName}: ${cause.message ?: ""}"
            sb.append(part)
            budget -= part.length
            cause = cause.cause
        }
        return sb.toString().take(500)
    }

    /// v4.26 — the synchronous user-stop path (companion [requestStop]):
    /// zeptun + TUN down immediately, the foreground notification removed,
    /// the service stopped. `stopService()` remains as the lifecycle call;
    /// onDestroy's own stopTunnel is idempotent.
    fun stopFromUser() {
        stopTunnel("user-stop")
        releaseHold()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    /// v4.21 — event maps stamped with THIS instance's session id.
    /// AHRE M7 — the start that is being reserved asked for a native
    /// retarget (recorded on the published engine as [liveRetargetable]).
    private var nativeRetargetRequested: Boolean = false

    /// AHRE M7 — decide ([com.chakcaad.aethone.net.NativeRetarget]) and, if
    /// granted, call zeptun_retarget. true only when zeptun answered 0; the
    /// live target is then the new one. Never throws.
    private fun tryNativeRetarget(
        port: Int,
        tcpOnly: Boolean,
        socksStrict: Boolean,
        appsKey: String,
        routingKey: String,
        shield: Boolean,
        gateKey: String,
    ): Boolean {
        val abi = try { Zeptun.nativeRetargetAbi() } catch (_: Throwable) { -1 }
        val d = com.chakcaad.aethone.net.NativeRetarget.decide(
            live = com.chakcaad.aethone.net.NativeRetarget.Target(
                livePort, socksTcpOnly, socksStrictLive, liveAppsKey, liveRoutingKey,
                liveShield, liveGateKey, liveRetargetable,
            ),
            want = com.chakcaad.aethone.net.NativeRetarget.Target(port, tcpOnly, socksStrict, appsKey, routingKey, shield, gateKey, true),
            engineRunning = zeptunUp &&
                engine.state() == com.chakcaad.aethone.analytics.EngineLifecycle.State.RUNNING,
            holdActive = holdState.current != null || tun.snapshot().hold,
            abi = abi,
        )
        if (d !is com.chakcaad.aethone.net.NativeRetarget.Decision.Retarget) {
            Log.i(TAG, "native retarget not used: ${(d as com.chakcaad.aethone.net.NativeRetarget.Decision.Restart).reason}")
            return false
        }
        val rc = try {
            Zeptun.nativeRetarget(d.port, d.tcpOnly, d.socksStrict)
        } catch (t: Throwable) {
            Log.w(TAG, "native retarget threw", t)
            Int.MIN_VALUE
        }
        if (!com.chakcaad.aethone.net.NativeRetarget.accepted(rc)) {
            Log.w(TAG, "native retarget refused rc=$rc; restarting (fail-closed)")
            return false
        }
        Log.i(
            TAG,
            "native retarget $livePort/$socksTcpOnly/$socksStrictLive -> " +
                "${d.port}/${d.tcpOnly}/${d.socksStrict} (open flows closed)",
        )
        livePort = d.port
        socksTcpOnly = d.tcpOnly
        socksStrictLive = d.socksStrict
        return true
    }

    private fun upEvent(port: Int): Map<String, Any?> =
        mapOf("event" to "up", "port" to port, "session" to sessionId)

    private fun downEvent(reason: String): Map<String, Any?> =
        mapOf("event" to "down", "reason" to reason, "session" to sessionId)

    /// v4.31b — returns null on success, the failure REASON otherwise (the
    /// stage-named string Dart's tunnelStartFailed shows verbatim).
    private fun startTunnel(
        port: Int,
        tcpOnly: Boolean,
        socksStrict: Boolean,
        appMode: String,
        apps: List<String>,
        routing: com.chakcaad.aethone.routing.HybridRouter.Config? = null,
        nativeRetarget: Boolean = false,
    ): String? {
        // Battery 2.3: an old engine still stopping (or failed to stop) owns
        // the TUN and the native context: no second engine, no new descriptor.
        // (Early exit only; the authoritative gate is the reservation below.)
        if (engine.stopBusy()) {
            Log.w(TAG, "start refused: previous engine ${engine.state()}")
            return "engine-stopping:${engine.state()}"
        }
        // Family Shield 2.1 — the loopback gate session (armed by the Dart
        // walk BEFORE startVpn — step 1a; arming after this point rotated the
        // secret under a running zeptun, which then failed RFC 1929 on every
        // Psiphon / Lantern flow): zeptun authenticates with its secret
        // (Psiphon's and Lantern's listeners demand it; Aether admits zeptun
        // as its own process either way). Lantern under the gate is TCP-only:
        // sing-box's SOCKS UDP relay re-latches to any sender on loopback.
        val gate = com.chakcaad.aethone.shield.LoopbackSession.current(this)
        // v1.2 (Lantern hybrids): ANY route reaching 1822 counts — «WARP over
        // Lantern» serves Lantern as a hybrid route server, not the default.
        val tcpOnly = tcpOnly || com.chakcaad.aethone.shield.LanternGate.forcesTcpOnly(
            gate != null, port, routing?.endpoints?.values ?: emptyList(),
        ) ||
            // M4.3 (docs/FOX-NETWORK.md §B3): a tunnel whose every route is
            // the TCP-only Fox core refuses UDP at the TUN (ICMP
            // unreachable), whatever the Dart side sent. A hybrid that mixes
            // Fox with another tunnel keeps zeptun's UDP for that tunnel and
            // refuses only Fox-routed UDP per flow (HybridRouter). Never true
            // for a tunnel that does not reach Fox's reserved port 1824.
            com.chakcaad.aethone.fox.FoxTunGate.tunnelUdpOff(
                port, routing?.endpoints?.values?.toList() ?: emptyList(),
            )
        // M4.4 (docs/M4.4-FOX-ENGINE-WIRING.md §3.1): a single tunnel to
        // Fox's 1824 authenticates with the live Fox session's per-session
        // credentials (main-process memory, never logged); every other
        // tunnel keeps the Shield gate's exactly as before. No Fox session =
        // no credentials = the core refuses every flow (fail closed).
        val foxTunnel = com.chakcaad.aethone.fox.FoxTunGate.usesFoxCredentials(
            port, routing?.endpoints?.values ?: emptyList(),
        )
        val socksCreds = com.chakcaad.aethone.fox.FoxTunGate.socksCredentials(
            foxTunnel, com.chakcaad.aethone.fox.FoxEngineOwner.tunnelCredentials(port), gate?.credentials,
        )
        val gateKey = if (foxTunnel) {
            com.chakcaad.aethone.fox.FoxEngineOwner.tunnelKey(port) ?: "fox-none"
        } else {
            gate?.secret?.take(8) ?: ""
        }
        val routingKey = routing?.key ?: ""
        // Family Shield — compiled and handed to libzeptun-jni BEFORE any
        // TUN exists; the snapshot is in force before the first packet. A
        // shield the user enabled that can not be installed refuses the
        // start (fail-closed) instead of connecting unfiltered.
        // Security Phase 1 (D): the app scope is decided once, here, and the
        // shield / Smart Data Manager see what the TUN REALLY covers
        // (curated system exclusions included, shared-UID picks that were
        // not applied excluded).
        val systemProfile = ProtectionStore.systemExclusions(this)
        val scopePlan = planScope(appMode, apps, systemProfile)
        val tunMode = scopePlan.report.effectiveMode.let {
            if (it == "all" && scopePlan.report.systemExcluded.isNotEmpty()) "disallow" else it
        }
        val tunApps = if (tunMode == "allow") scopePlan.report.applied
            else scopePlan.report.applied + scopePlan.report.systemExcluded
        val shieldPlan = com.chakcaad.aethone.shield.FamilyShield.prepareStart(this, tunMode, tunApps, port)
        shieldPlan.error?.let { return it }
        if (zeptunUp) {
            // v4.20: a mode switch (e.g. 1819 → 1820) between connects used
            // to keep serving the OLD port — zeptun would relay into a
            // listener nothing serves anymore. A different target is a
            // full restart; the same target is the plain "already serving"
            // re-entry (activity restart re-invoked the service).
            // v4.31: the UDP mode counts as part of the target — the same
            // port with a different tcpOnly answers flows differently
            // (ICMP-unreachable vs relayed UDP ASSOCIATE).
            // v4.38: the strict-socks handshake counts too — the same port
            // with a different socksStrict dials differently (pipelined vs
            // sequential), so a psiphon mode switching in or out restarts.
            // v4.41 — the per-app set counts as part of the target too:
            // an established TUN cannot be re-scoped, so a changed app
            // mode/list restarts it (same semantics as a port change).
            val appsKey = "$appMode|${apps.sorted().joinToString(",")}|sys=$systemProfile"
            // AHRE M7: with the request (flag on) a port-only change counts
            // too — read from [livePort]; without it the condition is the
            // unchanged one.
            // Audit fix: the port is compared with [livePort] (what zeptun
            // really dials) for EVERY start. [socksPort] was overwritten
            // with the incoming port in onStartCommand before this ran, so a
            // port-only change was answered «already serving» while zeptun
            // relayed into the old (dead) listener. Hidden while every port
            // change was preceded by a stop; an M6 keep removes that stop.
            if (com.chakcaad.aethone.net.SocksTarget.differs(
                    livePort = livePort, liveTcpOnly = socksTcpOnly, liveStrict = socksStrictLive,
                    liveApps = liveAppsKey, liveRouting = liveRoutingKey, liveShield = liveShield,
                    liveGate = liveGateKey,
                    port = port, tcpOnly = tcpOnly, strict = socksStrict, apps = appsKey,
                    routing = routingKey, shield = shieldPlan.active, gate = gateKey,
                )
            ) {
                // AHRE M7 (TUN level 2): only the SOCKS target changed and
                // both starts asked for it -> retarget the running zeptun
                // (new flows to the new target, old flows closed). Any
                // refusal or non-zero code takes the unchanged road below.
                if (nativeRetarget && tryNativeRetarget(
                        port, tcpOnly, socksStrict, appsKey, routingKey,
                        shieldPlan.active, gateKey,
                    )
                ) {
                    // Traffic Analytics: as on the same-target re-entry, a
                    // different protocol books under its own profile.
                    if (meteredLive && meteredProfile != analyticsProfile) {
                        if (com.chakcaad.aethone.analytics.TrafficMeter.begin(
                                this, analyticsProfile, analyticsRoutes(routing), ::readCounter,
                                liveEngine = true,
                            )) meteredProfile = analyticsProfile
                    }
                    EngineBridge.emit(upEvent(port))
                    return null
                }
                Log.i(
                    TAG,
                    "socks target changed $livePort/$socksTcpOnly/$socksStrictLive/" +
                        "$liveAppsKey -> $port/$tcpOnly/$socksStrict/$appsKey; " +
                        "restarting zeptun",
                )
                // Security Phase 1 (A/B): the old code closed the TUN here
                // and established the new one only after the restart — a
                // window with NO VPN network (all traffic direct). The hold
                // TUN takes over first (seamless handover), then the engine
                // stops; the new TUN replaces the hold.
                val d = ProtectionPolicy.decide(
                    ProtectionPolicy.StopKind.RECONNECT,
                    ProtectionStore.killSwitch(this), lockdownOrNull() == true,
                    System.currentTimeMillis(),
                )
                if (d !is ProtectionPolicy.Decision.Hold || !enterHold("port-change", d.deadlineMs)) {
                    // a restart inside one start, not the session's end
                    stopTunnel("port-change", terminal = false)
                }
            } else {
                // Same tunnel: only the rules may differ — apply them live.
                if (routing != null) {
                    com.chakcaad.aethone.routing.HybridRouter.update(this, routing)
                }
                // Family Shield: prepareStart swapped the new snapshot into
                // the running engine; re-check the flows already open.
                if (shieldPlan.active) {
                    try { Zeptun.nativeRevalidateFlows() } catch (t: Throwable) { Log.w(TAG, "revalidate failed", t) }
                }
                // Traffic Analytics: a different protocol on the same target
                // books its usage under its own profile from here on (a new
                // session; the earlier one closes with its last flush).
                if (meteredLive && meteredProfile != analyticsProfile) {
                    // Battery 2.2: one live read = old session's final
                    // snapshot + new session's base; refused if unreadable
                    // (the old session keeps booking).
                    if (com.chakcaad.aethone.analytics.TrafficMeter.begin(
                            this, analyticsProfile, analyticsRoutes(routing), ::readCounter,
                            liveEngine = true,
                        )) meteredProfile = analyticsProfile
                }
                EngineBridge.emit(upEvent(port))
                return null
            }
        }
        // Battery 2.4 — the start RESERVATION: STOPPED -> STARTING with a
        // token, atomically, BEFORE any descriptor exists. Everything this
        // start creates (TUN fd, meter session, routed policy) belongs to the
        // token until the native start resolves; a stop/revoke/destroy that
        // arrives meanwhile is recorded by the lifecycle and carried out by
        // THIS thread right after the native call returns — never dropped,
        // never concurrent with nativeStart. A second start is refused here.
        nativeRetargetRequested = nativeRetarget
        val token = engine.reserveStart() ?: run {
            Log.w(TAG, "start refused: engine ${engine.state()}")
            return "engine-stopping:${engine.state()}"
        }
        var nativeCalled = false
        var nativeOk = false
        return try {
            startReserved(
                token, port, tcpOnly, socksStrict, appMode, apps, routing,
                gate, socksCreds, gateKey, routingKey, shieldPlan, scopePlan, tunMode, tunApps,
                onNativeCall = { nativeCalled = true },
                onNativeOk = { nativeOk = true },
            )
        } catch (t: Throwable) {
            when {
                // the engine exists: stop it through the lifecycle (recorded
                // now, run by startSucceeded, or a plain stop if already up)
                nativeOk -> {
                    stopTunnel("start-threw")
                    engine.startSucceeded(token)
                }
                // nativeStart itself threw: its effect is unknown -> the
                // idempotent nativeStop, then the start's own cleanup
                nativeCalled -> engine.startFailed(
                    token, com.chakcaad.aethone.analytics.EngineLifecycle.StartFailure.UNKNOWN,
                    cleanup = { startCleanup() },
                    nativeStop = { nativeStopReporting("start-threw") },
                )
                else -> engine.startFailed(
                    token, com.chakcaad.aethone.analytics.EngineLifecycle.StartFailure.NO_ENGINE,
                    cleanup = { startCleanup() },
                )
            }
            throw t
        }
    }

    /// Battery 2.4 — the part of [startTunnel] that runs under the start
    /// reservation [token]. Every return path resolves the token.
    private fun startReserved(
        token: com.chakcaad.aethone.analytics.EngineLifecycle.StartToken,
        port: Int,
        tcpOnly: Boolean,
        socksStrict: Boolean,
        appMode: String,
        apps: List<String>,
        routing: com.chakcaad.aethone.routing.HybridRouter.Config?,
        gate: com.chakcaad.aethone.shield.LoopbackSession.Session?,
        socksCreds: com.chakcaad.aethone.shield.SocksAuth.Credentials?,
        gateKey: String,
        routingKey: String,
        shieldPlan: com.chakcaad.aethone.shield.FamilyShield.StartPlan,
        scopePlan: AppScopePlan,
        tunMode: String,
        tunApps: List<String>,
        onNativeCall: () -> Unit,
        onNativeOk: () -> Unit,
    ): String? {
        fun abort(reason: String): String {
            engine.startFailed(
                token, com.chakcaad.aethone.analytics.EngineLifecycle.StartFailure.NO_ENGINE,
                cleanup = { startCleanup() },
            )
            return reason
        }
        // v4.29 — the cold-start adoption (run #53 on the apk-smoke gate:
        // «Builder.establish() returned null» DESPITE the granted
        // ACTIVATE_VPN appop). establish()'s FIRST gate is system-side
        // in-memory state, not the appop: after a system_server boot (or
        // any start that skipped the Dart walk's prepareVpn leg) Vpn's
        // mOwnerUID is still the legacy-VPN uid and establish() honestly
        // returns null — AOSP Vpn.java: «if (Binder.getCallingUid() !=
        // mOwnerUID) return null;» BEFORE the appop check. One prepare()
        // call fixes the state ITSELF: with consent already granted,
        // VpnService.prepare() adopts our package system-side
        // (Vpn.prepare → prepareInternal → mOwnerUID = our uid) and
        // returns null — no dialog. It returns an INTENT only when consent
        // is genuinely missing (establish would refuse anyway); the Dart
        // walk's own prepareVpn leg surfaces the dialog there. On the
        // normal connected path this call is a pure no-op (already the
        // current prepared package → prepare returns true → null intent).
        //
        // Security Phase 1.2: prepare() is a TAKEOVER for a pre-consented
        // package (Vpn.prepare -> prepareInternal(ourPkg)). It is only
        // legitimate for a start the app explicitly asked for AFTER the
        // last revoke; a start requested before a revoke that arrived
        // meanwhile must not take the VPN back from the user's new choice.
        if (!intentGate.permits(noteRevocations)) {
            Log.w(TAG, "start requested before a VPN revoke — not re-preparing (no takeover)")
            return abort("revoked")
        }
        if (!noteWalkPrepared && VpnService.prepare(this) != null) {
            Log.e(TAG, "consent missing (prepare returned an intent) — refusing to establish")
            return abort("establish-failed")
        }
        // Security Phase 1 (A + D) — the TUN is a pure, tested plan
        // (net/TunPlan.kt): IPv4 always; IPv6 CAPTURED (address + ::/0 +
        // DNS, atomically) only when the shield asks for it, otherwise left
        // completely unconfigured, which makes Android BLOCK IPv6 for every
        // tunneled app (Builder.allowFamily contract). A failed capture is
        // never half-applied: the plan rebuilds the builder IPv4-only, so
        // the outcome is CAPTURED or BLOCKED — never "allowed, unrouted"
        // (the old sequence leaked IPv6 to the physical network if the
        // address was added but ::/0 threw). The app scope comes from the
        // planner (shared-UID safe, system exclusions, real report).
        val tunPlan = TunPlan(
            ipv6 = if (shieldPlan.captureIpv6) Ipv6Policy.CAPTURE else Ipv6Policy.BLOCK,
            scope = scopePlan,
        )
        val (sink, applied) = tunPlan.apply { BuilderSink(Builder()) }
        applied.ipv6Error?.let {
            // explicit, never silent: the shield status turns Degraded
            // («ipv6-not-captured»); IPv6 is BLOCKED, not bypassing.
            Log.e(TAG, "IPv6 capture failed ($it) — IPv6 blocked for tunneled apps (fail-closed)")
        }
        if (applied.refusedPackages.isNotEmpty()) {
            Log.w(TAG, "app scope: ${applied.refusedPackages.size} package(s) refused by the Builder")
        }
        val ipv6Captured = applied.ipv6 == Ipv6Outcome.CAPTURED
        val establishTicket = tun.ticket()
        val fd: ParcelFileDescriptor = (sink as BuilderSink).builder.establish() ?: run {
            Log.e(TAG, "Builder.establish() returned null (revoked or no permission)")
            // Phase 1.2: prepare() succeeded just above (× IAPE: or the Dart
            // walk's own prepareVpn leg made us the owner), so null means the
            // VPN was given away in between — evidence, latched like a revoke.
            tun.onEstablishRefused(establishTicket)
            return abort("establish-failed")
        }
        // Seamless handover (Builder.establish contract): a protection hold
        // TUN, if any, was deactivated by this establish — release its fd
        // now; the logical hold ends only when the engine is RUNNING.
        tun.installSession(fd, establishTicket)

        // Must match ZeptunConfigToml.build on the Dart side (single source
        // of truth: the zeptun config keys at the frozen pin). v4.31 — the
        // `udp = false` line for TCP-only modes: zeptun then refuses
        // every UDP flow at open and answers the device with ICMP
        // port-unreachable (src/stack/udp.zig → icmp.sendUnreachable), so
        // QUIC-happy apps fall back to TCP immediately instead of
        // blackholing into the core's drop-everything UDP relay. The
        // fake-IP DNS keeps working — zeptun answers it locally before
        // any flow reaches the handler (src/stack/dns.zig).
        //
        // v4.31b — the VALUE is the document schema's bool `false`, NOT
        // the enum tag "disabled": the config-document layer (zeptun
        // config_json.zig) declares handler.socks5.udp as ?bool and maps
        // false → .disabled; its TOML parser accepts ONLY the bare words
        // true/false there. v4.31's `udp = "disabled"` (a quoted string)
        // made zeptun_create_from_toml fail with ConfigError, so
        // nativeStart returned rc≠0 and surfaced as «establish-failed»
        // on every tcpOnly mode (owner round 8: psiphon/tor failed
        // immediately; aether modes — no udp line — were fine).
        //
        // v4.38 — the strict-socks lines for the psiphon family (see
        // EXTRA_SOCKS_STRICT): `pipeline = false` makes zeptun send the
        // greeting and the request as separate writes and wait for each
        // reply, `optimistic_data = false` keeps the client's payload off
        // the request write — the fully sequential handshake goptlib
        // accepts. Same ?bool value form as `udp`.
        val toml = """
            preset = "mobile"

            [handler]
            kind = "socks5"

            [handler.socks5]
            server = "127.0.0.1:$port"
            ${if (tcpOnly) "udp = false" else ""}
            ${if (socksStrict) "pipeline = false" else ""}
            ${if (socksStrict) "optimistic_data = false" else ""}
            ${com.chakcaad.aethone.shield.SocksAuth.tomlLines(socksCreds).replace("\n", "\n            ")}

            [dns]
            fake_ip = true
            ${if (shieldPlan.hijackDns) "hijack = true" else ""}
        """.trimIndent()

        // v1.1.0 — hybrid routing: the policy is installed BEFORE zeptun
        // starts, so the very first flow is already routed (no window in
        // which rules are off). The route servers are fixed for the life of
        // this tunnel; zeptun never sends a routed flow direct.
        // Traffic Analytics: the meter starts BEFORE zeptun (the first flow
        // is already observed). A single-tunnel protocol is started routed
        // with NO route servers and no policy — every flow answers the
        // default route, exactly where nativeStart sends it — only so the
        // flow-open and meter callbacks run. Analytics off = the plain
        // v1.0.2 start, no callbacks at all.
        com.chakcaad.aethone.analytics.TrafficMeter.init(this)
        com.chakcaad.aethone.routing.HybridRouter.attach(this)
        val metered = com.chakcaad.aethone.analytics.TrafficMeter.enabled
        if (metered) {
            com.chakcaad.aethone.analytics.TrafficMeter.begin(
                this, analyticsProfile, analyticsRoutes(routing), ::readCounter,
            )
            // Battery 2.4: the session belongs to this start from here on, so
            // every resolution (cleanup, deferred stop, teardown) ends it once.
            meteredLive = true
            meteredProfile = analyticsProfile
        }
        if (routing != null) {
            com.chakcaad.aethone.routing.HybridRouter.install(this, routing)
            com.chakcaad.aethone.routing.HybridRouter.resetCounters()
        }
        // Battery 2.4: a stop that arrived before this point means the
        // native start is never called (nothing native exists yet).
        if (!engine.enterNative(token)) {
            Log.i(TAG, "stop arrived before nativeStart; start abandoned")
            return abort("stopped-during-start")
        }
        onNativeCall()
        val quotaRouted = com.chakcaad.aethone.datamanager.QuotaGuard.wantsRoutedStart(this)
        val rc = if (routing != null) {
            Zeptun.nativeStartRouted(this, fd.fd, toml, routing.routeServers)
        } else if (metered || shieldPlan.active || quotaRouted) {
            // Family Shield is a trigger for the routed start too: the flow
            // callback carries the shield verdict and app restrictions even
            // on a single-tunnel protocol (no route servers, no policy).
            // Smart Data Manager: so is a Block quota rule (the callback is
            // the only place Aethone can refuse an app's flow).
            Zeptun.nativeStartRouted(this, fd.fd, toml, "")
        } else {
            Zeptun.nativeStart(this, fd.fd, toml)
        }
        if (rc != 0) {
            // Native contract (zeptun_jni.c start_with): every error after
            // create destroys the engine and NULLs context.tun; create never
            // publishes a handle on error. The one exception is
            // ALREADY_RUNNING (-7): an engine this lifecycle does not own
            // exists -> fail closed (STOP_FAILED), only our own fd released.
            Log.e(TAG, "zeptun nativeStart failed rc=$rc (port=$port)")
            val failure = if (rc == ZEPTUN_ERR_ALREADY_RUNNING) {
                com.chakcaad.aethone.analytics.EngineLifecycle.StartFailure.FOREIGN_ENGINE
            } else {
                com.chakcaad.aethone.analytics.EngineLifecycle.StartFailure.NO_ENGINE
            }
            engine.startFailed(token, failure, cleanup = { startCleanup() })
            return "zeptun-start-failed:rc=$rc"
        }
        onNativeOk()
        // Battery 2.4: the service state is published while the lifecycle is
        // still STARTING (a racing stop is recorded, not run), and only then
        // committed — so a stop either sees the whole published engine or is
        // carried out by [EngineLifecycle.startSucceeded] below.
        zeptunUp = true
        socksTcpOnly = tcpOnly
        socksStrictLive = socksStrict
        livePort = port
        liveRetargetable = nativeRetargetRequested
        liveAppsKey = "$appMode|${apps.sorted().joinToString(",")}|sys=${ProtectionStore.systemExclusions(this)}"
        liveRoutingKey = routingKey
        liveShield = shieldPlan.active
        liveGateKey = gateKey
        liveScope = TunnelScope(
            routed = routing != null || metered || shieldPlan.active || quotaRouted,
            appMode = if (applied.allowListFellBack) "all" else tunMode,
            apps = if (applied.allowListFellBack) emptySet() else tunApps.toSet(),
        )
        liveIpv6 = applied.ipv6
        liveUdp = when {
            tcpOnly -> "off"
            com.chakcaad.aethone.fox.FoxTunGate.udpRejectAnswers(
                routing?.endpoints?.values?.toList() ?: emptyList(),
            ).isNotEmpty() -> "fox-routes-off"
            else -> "on"
        }
        liveScopeReport = scopePlan.report
        holdScope = scopePlan
        com.chakcaad.aethone.shield.FamilyShield.anyTunnelUp = true
        // Family Shield phase 2: the list updater fetches through this
        // tunnel's SOCKS listener (the app's own uid is outside the VPN).
        com.chakcaad.aethone.shield.ShieldLists.onTunnelUp(this, port)
        var refused: String? = null
        if (shieldPlan.active) {
            // Family Shield phase 2: the engine must report the snapshot
            // active before the tunnel counts as up — otherwise refuse
            // (fail-closed, never an unfiltered "shielded" tunnel).
            if (!com.chakcaad.aethone.shield.FamilyShield.engineHookInstalled()) {
                Log.e(TAG, "Family Shield: engine hook not installed after start — refusing the tunnel")
                liveShield = true
                // recorded (STARTING); carried out by startSucceeded below
                stopTunnel("shield-hook-missing")
                refused = "shield-engine-hook-not-installed"
            } else {
                com.chakcaad.aethone.shield.FamilyShield.onTunnelUp(ipv6Captured)
            }
        }
        if (refused == null) com.chakcaad.aethone.routing.HybridRouter.markLive(routing != null)
        when (engine.startSucceeded(token)) {
            com.chakcaad.aethone.analytics.EngineLifecycle.StartOutcome.RUNNING -> Unit
            com.chakcaad.aethone.analytics.EngineLifecycle.StartOutcome.STOP_FAILED -> {
                Log.e(TAG, "stop during start failed; engine STOP_FAILED", engine.lastStopError)
                return refused ?: "engine-stop-failed"
            }
            else -> {
                // a stop/revoke/destroy raced the start: it ran here, after
                // the native start, exactly once; no "up" is published.
                Log.i(TAG, "start resolved into the stop that raced it")
                return refused ?: "stopped-during-start"
            }
        }
        Log.i(
            TAG,
            "zeptun up on socks 127.0.0.1:$port udp=${if (tcpOnly) "disabled" else "enabled"} " +
                "strict=${if (socksStrict) "sequential" else "pipelined"} " +
                "apps=$liveAppsKey routing=${routingKey.ifEmpty { "off" }} " +
                "loopback-gate=${if (gate != null) "armed" else "off"} " +
                "(protect callback installed)",
        )
        // Security Phase 1 (B): the engine serves the new TUN — the hold (if
        // any) is over; the notification is the normal one again.
        if (holdState.current != null) {
            releaseHold()
            runCatching {
                (getSystemService(NOTIFICATION_SERVICE) as NotificationManager)
                    .notify(NOTIFICATION_ID, buildNotification())
            }
        }
        EngineBridge.emit(upEvent(port))
        // Smart Data Manager: start the quota loop for this tunnel (never
        // fatal to the tunnel).
        runCatching { com.chakcaad.aethone.datamanager.QuotaGuard.onTunnelUp(this) }
        // v1.0.1 — the home widget + the QS tile flip with the real thing:
        // zeptun is serving the TUN now, so the surfaces say CONNECTED.
        AethoneHomeWidget.pushNamed(this, AethoneHomeWidget.STATE_CONNECTED)
        // Battery 2.4: a stop that overtook the publication (it began after
        // the commit, before the two lines above) already pushed IDLE and its
        // own event; restate the truth after ours. A stop that begins later
        // pushes IDLE after this anyway (its STOPPING precedes its teardown).
        if (!engine.isRunning(token)) {
            EngineBridge.emit(downEvent("stopped-during-start"))
            AethoneHomeWidget.pushNamed(this, AethoneHomeWidget.STATE_IDLE)
        }
        return null
    }

    /// Battery 2.4 — releases what an unresolved start created (meter
    /// session, routed liveness, TUN fd), once; the engine never existed or
    /// was already stopped. Mirrors the pre-2.4 rc-failure path.
    private fun startCleanup() {
        com.chakcaad.aethone.analytics.TrafficMeter.end()
        meteredLive = false
        com.chakcaad.aethone.routing.HybridRouter.markLive(false)
        // Security Phase 1 (B) / 1.1: the failed start's TUN had replaced the
        // hold's; while the hold is logically on, a blocking interface takes
        // the network back BEFORE the failed fd closes — or, if no hold TUN
        // can be built, the failed start's own TUN stays open as the block.
        // Phase 1.2: no prepare() here (it would take the VPN back from
        // another app after a revoke); establish() itself is the authority.
        tun.onStartAbandoned(holdState.current != null, ::newHoldFd)
    }

    /// nativeStop that also surfaces a failure (STOP_FAILED) to Dart as a
    /// "down" with an explicit reason — never a silent healthy disconnect.
    private fun nativeStopReporting(reason: String) {
        try {
            Zeptun.nativeStop()
        } catch (t: Throwable) {
            Log.e(TAG, "zeptun nativeStop failed ($reason); engine STOP_FAILED", t)
            EngineBridge.emit(downEvent("engine-stop-failed:${describeChain(t)}"))
            throw t
        }
    }

    private fun stopTunnel(reason: String, terminal: Boolean = true) {
        // AHRE M6: the tunnel is ending — a recovery keep ends with it.
        recoveryKeep.clear()
        // Battery 2.3/2.4: EVERY stop goes through the lifecycle, whatever
        // zeptunUp says (a start in flight has zeptunUp=false but owns a TUN
        // and maybe an engine). RUNNING: quiesce counter reads -> final
        // snapshot -> nativeStop (stop + pthread_join: the engine thread
        // delivers the open flows' last meter reports) -> teardown, once; a
        // read outliving the wait defers the WHOLE rest to one stop thread.
        // STARTING: recorded; the starting thread runs it after the native
        // start resolves. The resources are read when the stop really runs:
        // only a start reservation can change them, and none is granted
        // before this stop's teardown has finished.
        val r = engine.stop(
            snapshot = {
                if (meteredLive) com.chakcaad.aethone.analytics.TrafficMeter.snapshotCounters { i ->
                    counterGate.finalRead { Zeptun.nativeCounter(i) }
                }
            },
            snapshotUnavailable = {
                Log.e(TAG, "final counter snapshot unavailable; stop deferred or raced a start ($reason)")
                if (meteredLive) com.chakcaad.aethone.analytics.TrafficMeter.markSnapshotUnavailable()
            },
            nativeStop = { nativeStopReporting(reason) },
            teardown = {
                zeptunUp = false
                teardown(reason, descriptor, terminal)
            },
        )
        when (r) {
            com.chakcaad.aethone.analytics.EngineLifecycle.StopResult.FAILED ->
                // engine state unknown: nothing released, no new start
                Log.e(TAG, "stop ($reason): engine STOP_FAILED", engine.lastStopError)
            com.chakcaad.aethone.analytics.EngineLifecycle.StopResult.NOT_RUNNING -> {
                // no engine and no start in flight: plain cleanup
                zeptunUp = false
                teardown(reason, descriptor, terminal)
            }
            com.chakcaad.aethone.analytics.EngineLifecycle.StopResult.AFTER_START ->
                Log.i(TAG, "stop ($reason) during start: runs once the native start resolves")
            com.chakcaad.aethone.analytics.EngineLifecycle.StopResult.JOINED ->
                Log.i(TAG, "stop ($reason) joined: engine ${engine.state()}")
            else -> Unit // DONE (torn down) / PENDING (stop thread owns it)
        }
    }

    /// Everything after the engine is gone; runs once per stop.
    ///
    /// Revoke lifecycle cleanup: the per-session body runs once per session
    /// end. A later road for the SAME ended session (Dart's cleanup
    /// `stopVpn` after a revoke → stopFromUser, onDestroy) only closes a
    /// descriptor that would still be around (idempotent) — it neither logs
    /// a second `tunnel down (…)` nor re-runs the meter / quota / shield /
    /// widget teardown, so the first cause (e.g. `revoked`) stays the end.
    private fun teardown(reason: String, fdAtStop: ParcelFileDescriptor?, terminal: Boolean = true) {
        val verdict = endLatch.end(reason, terminal)
        val leftovers = meteredLive || liveShield || liveScope != null || liveRoutingKey.isNotEmpty()
        if (!endLatch.runsTeardown(verdict) && !leftovers) {
            // integration phase 1.3: the duplicate road's descriptor close
            // also runs through the Core Lifecycle runner (a throw is
            // logged, never propagated) — both behaviors kept.
            com.chakcaad.aethone.net.CleanupRunner { Log.e(TAG, it) }
                .step("tun") { tun.onEngineStopped(fdAtStop) }
            Log.i(TAG, "teardown ($reason) after tunnel down (${endLatch.endedBy}): session already ended — not re-run")
            return
        }
        // after nativeStop: its shutdown delivered the open flows' last
        // meter reports; now the final flush + session end.
        // Core Lifecycle Phase 1: every release step runs even when an
        // earlier one throws (before, a throwing shield/analytics release
        // skipped the TUN descriptor close below it — an orphaned fd).
        val c = com.chakcaad.aethone.net.CleanupRunner { Log.e(TAG, it) }
        val wasMetered = meteredLive
        meteredLive = false
        c.step("traffic-meter") {
            if (wasMetered) com.chakcaad.aethone.analytics.TrafficMeter.end()
        }
        liveRoutingKey = ""
        liveScope = null
        c.step("quota-guard") { com.chakcaad.aethone.datamanager.QuotaGuard.onTunnelDown() }
        c.step("family-shield-flag") { com.chakcaad.aethone.shield.FamilyShield.anyTunnelUp = false }
        c.step("shield-lists") { com.chakcaad.aethone.shield.ShieldLists.onTunnelDown() }
        val wasShield = liveShield
        liveShield = false
        c.step("family-shield") {
            if (wasShield) com.chakcaad.aethone.shield.FamilyShield.onTunnelDown(reason)
        }
        c.step("hybrid-router") { com.chakcaad.aethone.routing.HybridRouter.markLive(false) }
        // the engine is gone: its descriptor (and anything that waited for
        // it) closes now; a session adopted as the hold is never closed here
        c.step("tun") { tun.onEngineStopped(fdAtStop) }
        Log.i(TAG, "tunnel down ($reason)")
        Log.i(TAG, "lifecycle: session=$sessionId event=teardown reason=$reason cleanup=${c.result}")
        // v1.0.1 — every teardown road (user stop, revoke, destroy, refused
        // straggler start) runs through here: the surfaces say IDLE. A
        // mode-switch restart overwrites this with CONNECTED at its own up.
        c.step("widget") { AethoneHomeWidget.pushNamed(this, AethoneHomeWidget.STATE_IDLE) }
    }

    /// The user (or the system) revoked the VPN — never keep zeptun running
    /// on a dead descriptor. Battery 2.4: VpnService delivers this on a
    /// BINDER thread (VpnService.Callback.onTransact), so it can race a start
    /// running on the main thread; the lifecycle records the stop during
    /// STARTING and the starting thread carries it out after nativeStart.
    ///
    /// Security Phase 1.2: Android has ALREADY reset our interface when this
    /// runs (AOSP Vpn.prepareInternal: agentDisconnect + jniReset, then a
    /// ONE-WAY revoke transact). The revoke is latched in TunGuard FIRST, so
    /// a hold attempt racing on another thread can neither keep a fresh fd
    /// nor adopt the dead session, and the status stops claiming anything.
    /// A descriptor the engine may still read (an adopted session while
    /// the stop is PENDING) is closed by the engine teardown, not here.
    override fun onRevoke() {
        Log.w(TAG, "onRevoke: VPN revoked / taken over — our interface is already down")
        val revocations = intentGate.onRevoked()
        tun.onRevoked()
        stopTunnel("revoked")
        // another VPN owns the network now: a hold is impossible
        releaseHold()
        // Phase 1.2 × IAPE: the count lets Dart tell which intent the revoke
        // ends (a late revoke of an older intent is stale).
        EngineBridge.emit(
            mapOf("event" to "revoked", "session" to sessionId, "revocations" to revocations),
        )
        stopSelf()
        super.onRevoke()
    }

    override fun onDestroy() {
        stopTunnel("destroy")
        releaseHold()
        netWatch?.stop()
        netWatch = null
        EngineBridge.emit(downEvent("destroy"))
        instance = null
        // v2.1.0 — the tile/widget go IDLE the moment the service dies.
        runCatching { AethoneWidgetProvider.pushUpdate(this) }
        super.onDestroy()
    }

    private fun readCounter(index: Int): Long =
        counterGate.read { Zeptun.nativeCounter(index) }

    private fun startForegroundCompat() {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // specialUse + PROPERTY_SPECIAL_USE_FGS_SUBTYPE=vpn-tunnel in the
            // manifest (the only honest type for a VpnService FGS on 14+).
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    /// The foreground notification; Security Phase 1: during a protection
    /// hold it says so (traffic BLOCKED), and names a captive portal when
    /// the physical network has one.
    private fun buildNotification(): android.app.Notification {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    getString(R.string.vpn_channel_name),
                    NotificationManager.IMPORTANCE_LOW,
                ),
            )
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        // v4.41 (round 17, item 12) — the «قطع اتصال» action rides the
        // notification (the store runs the full user disconnect), and the
        // small icon is the brand A-mark alpha mask (the launcher mipmap
        // rendered as a grey blob in the status bar).
        val disconnectIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, AethoneVpnService::class.java)
                .setAction(ACTION_DISCONNECT),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val holding = holdState.current != null && !zeptunUp
        // Phase 1.2: a hold whose interface is unproven never claims
        // «traffic blocked».
        val unverified = holding && !tun.snapshot().holdVerified
        val captive = netWatch?.current?.captive == true
        val title = when {
            unverified -> getString(R.string.vpn_hold_unverified_title)
            holding -> getString(R.string.vpn_hold_title)
            else -> getString(R.string.vpn_notification_title)
        }
        val text = when {
            unverified -> getString(R.string.vpn_hold_unverified_text)
            holding && captive -> getString(R.string.vpn_hold_text_captive)
            holding -> getString(R.string.vpn_hold_text)
            else -> getString(R.string.vpn_notification_text)
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_aethone)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setContentIntent(contentIntent)
            .addAction(
                0,
                getString(R.string.vpn_notification_disconnect),
                disconnectIntent,
            )
            .build()
    }
}
