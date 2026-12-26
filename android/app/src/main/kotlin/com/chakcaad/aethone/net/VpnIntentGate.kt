package com.chakcaad.aethone.net

/**
 * Security Phase 1.2 × IAPE — revocations versus the user's intent.
 *
 * `VpnService.prepare()` is not a query: for a package the user consented
 * to once, AOSP `Vpn.prepare(ourPkg, null)` runs `prepareInternal(ourPkg)`
 * and silently TAKES THE VPN BACK from whatever app holds it now (the
 * other app gets onRevoke). So after Android revoked AETHONE — the user
 * chose another VPN app, or disconnected AETHONE in Settings — only a NEW
 * explicit user action may call prepare()/establish() again; an automatic
 * step of the old intent (the next Auto candidate, a network retry, an IAPE
 * failover, a start still in flight) must not.
 *
 * The gate is a revocation counter. An explicit intent [mint]s a token =
 * the count it supersedes; every later step of that intent presents the
 * token and is [permits]ted only while no revoke happened since. The
 * counter lives in native code, so it also closes the window in which
 * onRevoke (a binder thread) already ran but its event has not reached
 * Dart yet.
 *
 * Limit (Android, not closable here): onRevoke is a ONE-WAY binder call
 * delivered after the takeover; a step that runs between another app's
 * prepare and the delivery of our onRevoke cannot know about it.
 */
class VpnIntentGate {
    private var revocations = 0

    /** onRevoke: returns the new count (carried on the `revoked` event). */
    @Synchronized fun onRevoked(): Int = ++revocations

    /** The current count. */
    @Synchronized fun current(): Int = revocations

    /** A fresh explicit intent: its token is the count it supersedes. */
    @Synchronized fun mint(): Int = revocations

    /** May a step of the intent holding [token] prepare / establish? */
    @Synchronized fun permits(token: Int): Boolean = token == revocations
}
