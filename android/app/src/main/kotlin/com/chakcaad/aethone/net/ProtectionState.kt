package com.chakcaad.aethone.net

/**
 * Security Phase 1.1 / 1.2 — the runtime protection state the UI shows,
 * derived ONLY from what really exists (TunGuard's [TunGuard.Snapshot] +
 * the engine lifecycle), never from settings, a stale consent check or a
 * descriptor merely being open. Pure, so every row is JVM-tested.
 *
 * Wire values (Dart `ProtectionStatus.state`):
 *  * protected — engine RUNNING on an open session TUN, no revoke seen;
 *  * revoked   — Android revoked AETHONE / another VPN took over: our
 *                interface is already down (AOSP resets it before
 *                onRevoke), so nothing of ours protects or blocks;
 *  * blocking  — a hold is wanted and a VERIFIED blocking TUN is open
 *                (a successful establish(), no revoke since);
 *  * unknown   — a hold is wanted and a descriptor is kept, but nothing
 *                proves it still owns the VPN network (establish() threw);
 *  * error     — a hold is wanted but no interface is open, or the engine
 *                failed to stop (STOP_FAILED);
 *  * starting  — engine / session coming up;
 *  * off       — no interface (traffic follows Android's own rules).
 */
enum class ProtectionState(val wire: String) {
    OFF("off"), PROTECTED("protected"), REVOKED("revoked"), BLOCKING("blocking"),
    UNKNOWN("unknown"), ERROR("error"), STARTING("starting");

    companion object {
        fun derive(
            serviceAlive: Boolean,
            engineRunning: Boolean,
            engineStopFailed: Boolean,
            zeptunUp: Boolean,
            holdWanted: Boolean,
            tun: TunGuard.Snapshot?,
        ): ProtectionState = when {
            !serviceAlive || tun == null -> OFF
            engineStopFailed -> ERROR
            tun.consentLost -> REVOKED
            zeptunUp && tun.session && engineRunning -> PROTECTED
            holdWanted && tun.holdVerified -> BLOCKING
            holdWanted && tun.hold -> UNKNOWN
            holdWanted -> ERROR
            zeptunUp || tun.session -> STARTING
            else -> OFF
        }
    }
}
