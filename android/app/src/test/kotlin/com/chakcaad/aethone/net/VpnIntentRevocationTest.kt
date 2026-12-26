package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.random.Random

/**
 * Security Phase 1.2 × IAPE — revocation versus user intent, against the
 * AOSP-contract fake ([AospVpnFake]: real VPN OWNERSHIP — who is the
 * prepared package, whose interface carries the network, prepare() as a
 * takeover for a pre-consented package).
 *
 * [AppModel] is the app side reduced to the two native entry points the
 * Dart walk drives, in the order MainActivity / AethoneVpnService run them
 * (the source guards at the bottom pin that order in the real files):
 *  prepareVpn(token?) : token ?: mint → gate.permits(token)? → prepare()
 *  startVpn(token?)   : noteStart(token ?: current) → startReserved:
 *                       gate.permits(note)? → prepare() only without a
 *                       token (the walk prepared already) → establish
 *  onRevoke           : gate.onRevoked() → TunGuard latch → stop
 * The gate under test is the production [VpnIntentGate].
 */
class VpnIntentRevocationTest {

    class AppModel(val vpn: AospVpnFake = AospVpnFake()) {
        val gate = VpnIntentGate()
        val svc = ServiceModel(vpn)
        private var noteRevocations = 0
        private var walkPrepared = false

        data class Prep(val token: Int, val revoked: Boolean, val needsPermission: Boolean)

        fun prepareVpn(token: Int?): Prep {
            val t = token ?: gate.mint()
            if (!gate.permits(t)) return Prep(t, revoked = true, needsPermission = false)
            val prepared = vpn.prepare()
            return Prep(t, revoked = false, needsPermission = !prepared)
        }

        fun startVpn(token: Int?): Boolean {
            noteRevocations = token ?: gate.current()
            walkPrepared = token != null
            return startReserved()
        }

        /** The service's start, possibly later than the request. */
        fun startReserved(): Boolean {
            if (!gate.permits(noteRevocations)) return false
            // a start of a walk that prepared (token) never re-prepares
            return svc.start(prepareFirst = !walkPrepared)
        }

        fun deliverRevokes(): Int = vpn.deliverRevokes {
            gate.onRevoked()
            svc.onRevoke()
        }

        /** One walk attempt exactly as the Dart adapter drives it. */
        fun attempt(token: Int?): Pair<Int?, Boolean> {
            val p = prepareVpn(token)
            if (p.revoked || p.needsPermission) return p.token to false
            return p.token to startVpn(p.token)
        }
    }

    // --- the scenarios ------------------------------------------------------

    @Test fun s09_userPicksAnotherVpn_autoNextCandidate_neverTakesItBack() {
        val app = AppModel()
        val (token, up) = app.attempt(null) // the explicit Connect
        assertTrue(up)
        assertTrue(app.vpn.ourInterfaceUp)
        app.vpn.otherVpnTakesOver()
        assertEquals(1, app.deliverRevokes())
        val preparesBefore = app.vpn.prepareCalls.get()
        // the Auto walk's next candidate, a network retry, a failover: all
        // present the SAME intent token
        repeat(3) { assertFalse(app.attempt(token).second) }
        assertEquals("no prepare() after the revoke", preparesBefore, app.vpn.prepareCalls.get())
        assertEquals(0, app.vpn.takeoversByUs.get())
        assertEquals(AospVpnFake.OTHER, app.vpn.ownerPkg)
        assertFalse(app.vpn.ourInterfaceUp)
    }

    @Test fun revokeSeenNativelyButNotYetByDart_startOfTheOldIntentIsRefused() {
        val app = AppModel()
        val (token, _) = app.attempt(null)
        app.svc.userStop()
        app.vpn.otherVpnTakesOver()
        app.deliverRevokes() // native counted it; Dart has not heard yet
        // Dart still believes the intent is live and sends the next start
        assertFalse(app.startVpn(token))
        assertEquals(0, app.vpn.takeoversByUs.get())
        assertEquals(AospVpnFake.OTHER, app.vpn.ownerPkg)
    }

    @Test fun s10_disconnectInAndroidSettings_isTerminalForTheIntent() {
        val app = AppModel()
        val (token, _) = app.attempt(null)
        app.vpn.userDisconnectsInSettings()
        app.deliverRevokes()
        assertFalse(app.attempt(token).second)
        assertEquals(AospVpnFake.LEGACY, app.vpn.ownerPkg)
        assertEquals(0, app.vpn.takeoversByUs.get())
        assertEquals(ProtectionState.REVOKED, app.svc.state())
    }

    @Test fun s11_s12_explicitConnectAfterARevoke_mayTakeTheVpnBack() {
        val app = AppModel()
        val (old, _) = app.attempt(null)
        app.vpn.otherVpnTakesOver()
        app.deliverRevokes()
        assertFalse(app.attempt(old).second)
        // the user taps Connect again: a NEW intent (no token) — its
        // prepare() is the user's own choice
        val (fresh, up) = app.attempt(null)
        assertTrue(up)
        assertTrue(fresh!! > old!!)
        assertEquals(1, app.vpn.takeoversByUs.get())
        assertEquals(app.vpn.me, app.vpn.ownerPkg)
        assertTrue(app.vpn.ourInterfaceUp)
        // and its own automatic steps work normally
        app.svc.userStop()
        assertTrue(app.attempt(fresh).second)
    }

    @Test fun s08_aLateRevokeOfAnOlderIntent_cannotBlockANewerOne() {
        val app = AppModel()
        app.attempt(null)
        app.vpn.otherVpnTakesOver()
        app.deliverRevokes()
        val (fresh, up) = app.attempt(null)
        assertTrue(up)
        // nothing new was revoked: the newer intent stays permitted
        assertTrue(app.gate.permits(fresh!!))
        app.svc.userStop()
        assertTrue(app.attempt(fresh).second)
    }

    @Test fun s15_revokeBetweenTheStartRequestAndTheServiceStart_noPrepare() {
        val app = AppModel()
        val (token, _) = app.attempt(null)
        app.svc.userStop()
        val prepares = app.vpn.prepareCalls.get()
        // the request is noted, the service has not run startReserved yet
        val note = app.gate.current()
        assertEquals(token, note)
        app.vpn.otherVpnTakesOver()
        app.deliverRevokes()
        assertFalse(app.startVpn(token))
        assertEquals(prepares, app.vpn.prepareCalls.get())
        assertNull(app.svc.guard.session)
    }

    @Test fun otherVpnBeforeOurFirstEstablish_noRevokeReachesUs_startStillNoTakeover() {
        val app = AppModel()
        val p = app.prepareVpn(null) // the walk's explicit prepare: we own it
        assertFalse(p.revoked)
        assertEquals(app.vpn.me, app.vpn.ownerPkg)
        // not bound yet (nothing established): the takeover sends no revoke
        app.vpn.otherVpnTakesOver()
        assertEquals(0, app.deliverRevokes())
        assertFalse("establish() refuses; no prepare() to take it back", app.startVpn(p.token))
        assertEquals(0, app.vpn.takeoversByUs.get())
        assertEquals(AospVpnFake.OTHER, app.vpn.ownerPkg)
        assertTrue("the refusal is latched as consent lost", app.svc.guard.consentLost)
    }

    @Test fun s13_userCancel_withoutAnyRevoke_leavesTheGateOpen() {
        val app = AppModel()
        val (token, _) = app.attempt(null)
        app.svc.userStop() // the user's own cancel / disconnect: no revoke
        assertTrue(app.gate.permits(token!!))
        assertEquals(app.vpn.me, app.vpn.ownerPkg)
    }

    @Test fun permissionDialogPath_consentMissing_noTakeoverAndNoStart() {
        val app = AppModel()
        app.vpn.consented.remove(app.vpn.me) // "forget VPN" / never consented
        app.vpn.otherVpnTakesOver()
        app.deliverRevokes()
        val p = app.prepareVpn(null)
        assertTrue(p.needsPermission)
        assertFalse(p.revoked)
        assertEquals(AospVpnFake.OTHER, app.vpn.ownerPkg)
    }

    /** Property: across random interleavings, AETHONE takes the VPN back
     *  from another owner ONLY on an explicit intent minted after the
     *  revoke — never on an automatic step of an older intent. */
    @Test fun property_noAutomaticTakeover_randomInterleavings() {
        repeat(400) { seed ->
            val rnd = Random(seed)
            val app = AppModel()
            var token: Int? = null
            var revokedSinceIntent = false
            repeat(40) {
                when (rnd.nextInt(6)) {
                    0 -> { // explicit Connect
                        val (t, _) = app.attempt(null)
                        token = t; revokedSinceIntent = false
                    }
                    1, 2 -> { // automatic step of the current intent
                        if (token != null) {
                            val ownerBefore = app.vpn.ownerPkg
                            val takeovers = app.vpn.takeoversByUs.get()
                            app.attempt(token)
                            if (revokedSinceIntent) {
                                assertEquals("seed $seed", takeovers, app.vpn.takeoversByUs.get())
                                assertEquals("seed $seed", ownerBefore, app.vpn.ownerPkg)
                            }
                        }
                    }
                    3 -> { app.vpn.otherVpnTakesOver(); if (app.deliverRevokes() > 0) revokedSinceIntent = true }
                    4 -> { app.vpn.userDisconnectsInSettings(); if (app.deliverRevokes() > 0) revokedSinceIntent = true }
                    5 -> app.svc.userStop()
                }
            }
        }
    }

    // --- source guards: the real files keep the modelled order -------------

    private fun src(rel: String): String {
        val f = listOf("src/main/kotlin/com/chakcaad/aethone/$rel",
            "app/src/main/kotlin/com/chakcaad/aethone/$rel",
            "android/app/src/main/kotlin/com/chakcaad/aethone/$rel").map(::File).firstOrNull { it.isFile }
            ?: error("$rel not found from ${File(".").absolutePath}")
        return f.readText().lines().joinToString("\n") { l ->
            if (l.trimStart().startsWith("//") || l.trimStart().startsWith("*")) "" else l
        }
    }

    @Test fun guard_mainActivity_prepareVpnChecksTheGateBeforePrepare() {
        val s = src("MainActivity.kt")
        val fn = s.indexOf("private fun prepareVpn(")
        assertTrue(fn >= 0)
        val body = s.substring(fn, s.indexOf("\n    override fun ", fn))
        val gate = body.indexOf("if (!gate.permits(token))")
        val prep = body.indexOf("VpnService.prepare(")
        assertTrue("gate check before prepare()", gate in 0 until prep)
        assertTrue("an explicit request mints before prepare()", body.indexOf("gate.mint()") in 0 until prep)
        // the only other prepare() is the consent re-check of an OPEN dialog
        val all = Regex("""VpnService\.prepare\(""").findAll(s).map { it.range.first }.toList()
        assertEquals(2, all.size)
        val other = all.first { it < fn || it > fn + body.length }
        val resume = s.lastIndexOf("override fun onResume()", other)
        assertTrue(resume >= 0 && s.substring(resume, other).contains("if (awaitingVpnConsent)"))
    }

    @Test fun guard_startVpnPassesTheIntentToken_andRevokeCarriesTheCount() {
        val main = src("MainActivity.kt")
        assertTrue(main.contains("AethoneVpnService.noteStart(session, call.argument<Int>(\"intent\"))"))
        assertTrue(main.contains("prepareVpn(result, call.argument<Int>(\"intent\"))"))
        val svc = src("AethoneVpnService.kt")
        val body = svc.substring(svc.indexOf("override fun onRevoke()"))
        assertTrue(body.indexOf("intentGate.onRevoked()") in 0 until body.indexOf("tun.onRevoked()"))
        assertTrue(body.contains("\"revocations\" to revocations"))
        // the start's only prepare() is skipped for a start of a walk that prepared
        assertTrue(svc.contains("if (!noteWalkPrepared && VpnService.prepare(this) != null)"))
        assertTrue(svc.contains("noteWalkPrepared = intent != null"))
    }

    /** Finalization decision 1: a revoke while OUR consent dialog is up ends
     *  the intent — the dialog is dismissed (never a prepare() on that road)
     *  and its answer only reports the CURRENT count (no re-mint: Dart treats
     *  a count past the intent's token as terminal). */
    @Test fun guard_revokeDuringConsent_dismissesTheDialog_andTheAnswerIsNoNewIntent() {
        val s = src("MainActivity.kt")
        assertTrue(s.contains("\"cancelVpnConsent\" -> {"))
        val fn = s.indexOf("private fun cancelVpnConsent()")
        assertTrue(fn >= 0)
        val body = s.substring(fn, s.indexOf("\n    override fun ", fn))
        assertTrue(body.indexOf("if (!awaitingVpnConsent) return") in 0 until body.indexOf("finishActivity(REQ_VPN_PERMISSION)"))
        assertFalse("no prepare() when dismissing", body.contains("VpnService.prepare("))
        assertFalse("no mint when dismissing", body.contains("mint()"))
        // both consent answers (activity result + resume re-check) carry the
        // current count, never a freshly minted token
        assertEquals(2, Regex("""\"revocations\" to AethoneVpnService\.intentGate\.current\(\)""").findAll(s).count())
        assertEquals(1, Regex("""intentGate\.mint\(\)|gate\.mint\(\)""").findAll(s).count())
    }

    // --- the gate itself --------------------------------------------------

    @Test fun gate_mintPermitsUntilARevoke_thenOnlyANewMint() {
        val g = VpnIntentGate()
        val a = g.mint()
        assertTrue(g.permits(a))
        assertEquals(1, g.onRevoked())
        assertFalse(g.permits(a))
        val b = g.mint()
        assertTrue(g.permits(b))
        assertEquals(2, g.onRevoked())
        assertFalse(g.permits(b))
        assertFalse(g.permits(a))
    }

    @Test fun gate_concurrentRevokes_countEachOnce() {
        val g = VpnIntentGate()
        val threads = (1..8).map { Thread { repeat(1000) { g.onRevoked() } } }
        threads.forEach(Thread::start); threads.forEach(Thread::join)
        assertEquals(8000, g.current())
    }
}
