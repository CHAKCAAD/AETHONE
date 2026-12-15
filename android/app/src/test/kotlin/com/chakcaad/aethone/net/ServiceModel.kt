package com.chakcaad.aethone.net

/**
 * Security Phase 1.2 — the AethoneVpnService call order around the TUN,
 * reduced to its ownership skeleton so it runs on the JVM against
 * [AospVpnFake] (the service itself needs a device / Robolectric):
 *
 *  start          : ticket -> establish -> installSession(fd, ticket) -> engine start
 *  requestStop    : enterHold (coverBeforeStop -> hold bookkeeping -> revoke
 *                   re-check -> engine stop) else the full user stop
 *  startAbandoned : engine gone -> onStartAbandoned(holdWanted)
 *  onRevoke       : onRevoked FIRST -> engine stop -> releaseHold
 *  userStop       : engine stop -> releaseHold
 *
 * Phase 1.2 rule mirrored here: NO prepare() on any stop / hold / cleanup
 * path ([AospVpnFake.prepareCalls] stays 0 there).
 */
class ServiceModel(val vpn: AospVpnFake = AospVpnFake()) {
    val guard = TunGuard<AospVpnFake.Fd> { it.close() }
    val engine = EngineModel(vpn, guard)
    @Volatile var holdWanted = false
        private set
    var lastCover: TunGuard.Cover? = null

    /** An explicit (app-requested) start; [prepareFirst] = the v4.29
     *  cold-start prepare() the real start does (only legitimate here). */
    fun start(prepareFirst: Boolean = false): Boolean {
        if (prepareFirst && !vpn.prepare()) return false
        val ticket = guard.ticket()
        val fd = try {
            vpn.establish().also { if (it == null) guard.onEstablishRefused(ticket) }
        } catch (_: Throwable) { null }
        if (fd == null) { startAbandoned(); return false }
        guard.installSession(fd, ticket)
        engine.start(fd)
        holdWanted = false
        return true
    }

    /** A start whose engine never came up after installSession. */
    fun startFailsAfterEstablish(): TunGuard.Cover? {
        val ticket = guard.ticket()
        val fd = try {
            vpn.establish().also { if (it == null) guard.onEstablishRefused(ticket) }
        } catch (_: Throwable) { null } ?: return startAbandoned()
        guard.installSession(fd, ticket)
        return startAbandoned()
    }

    fun startAbandoned(): TunGuard.Cover =
        guard.onStartAbandoned(holdWanted) { vpn.tryEstablish() }.also { lastCover = it }

    fun enterHold(asyncStop: Boolean = false, establish: () -> TunGuard.Establish<AospVpnFake.Fd> = { vpn.tryEstablish() }): Boolean {
        val c = guard.coverBeforeStop(establish)
        lastCover = c
        if (!c.holds) return false
        holdWanted = true
        if (guard.consentLost) { releaseHold(); return false }
        engine.stop(asyncStop)
        return true
    }

    fun requestStop(asyncStop: Boolean = false) {
        if (!enterHold(asyncStop)) userStop(asyncStop)
    }

    fun userStop(asyncStop: Boolean = false) {
        engine.stop(asyncStop)
        releaseHold()
    }

    fun onRevoke(asyncStop: Boolean = false) {
        guard.onRevoked()
        engine.stop(asyncStop)
        releaseHold()
    }

    fun releaseHold() {
        holdWanted = false
        guard.releaseHold()
    }

    fun deliverRevokes(asyncStop: Boolean = false) = vpn.deliverRevokes { onRevoke(asyncStop) }

    fun state(): ProtectionState = ProtectionState.derive(
        serviceAlive = true,
        engineRunning = engine.running,
        engineStopFailed = false,
        zeptunUp = engine.running,
        holdWanted = holdWanted,
        tun = guard.snapshot(),
    )

    /** Open descriptors of ours that no role owns (orphans). */
    fun orphans(): List<AospVpnFake.Fd> {
        val snap = guard.snapshot()
        val owned = listOfNotNull(guard.session, guard.hold)
        val open = vpn.all.filter { it.open }
        val untracked = open.filter { o -> owned.none { it === o } }
        return if (untracked.size <= snap.awaitingEngineStop) emptyList() else untracked
    }
}
