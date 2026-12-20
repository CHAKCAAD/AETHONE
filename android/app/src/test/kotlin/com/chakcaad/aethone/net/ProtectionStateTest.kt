package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Security Phase 1.2 — the runtime protection state (native wire values the
 * Dart ProtectionPhase maps 1:1) and two architecture guards on the service.
 */
class ProtectionStateTest {
    private fun snap(
        session: Boolean = false, hold: Boolean = false, verified: Boolean = false,
        lost: Boolean = false,
    ) = TunGuard.Snapshot(session, hold, hold && verified && !lost, lost, 0, 0)

    private fun d(
        snap: TunGuard.Snapshot?, holdWanted: Boolean = false, zeptun: Boolean = false,
        running: Boolean = false, stopFailed: Boolean = false, alive: Boolean = true,
    ) = ProtectionState.derive(alive, running, stopFailed, zeptun, holdWanted, snap)

    @Test fun noService_isOff() = assertEquals(ProtectionState.OFF, d(null, alive = false))

    @Test fun engineRunningOnSession_isProtected() =
        assertEquals(ProtectionState.PROTECTED, d(snap(session = true), zeptun = true, running = true))

    @Test fun verifiedHold_isBlocking() =
        assertEquals(ProtectionState.BLOCKING, d(snap(hold = true, verified = true), holdWanted = true))

    @Test fun unverifiedHold_isUnknown_neverBlocking() =
        assertEquals(ProtectionState.UNKNOWN, d(snap(hold = true, verified = false), holdWanted = true))

    @Test fun holdWantedWithoutInterface_isError() =
        assertEquals(ProtectionState.ERROR, d(snap(), holdWanted = true))

    @Test fun revoked_winsOverAnOpenHoldAndARunningEngine() {
        assertEquals(ProtectionState.REVOKED, d(snap(hold = true, verified = true, lost = true), holdWanted = true))
        assertEquals(ProtectionState.REVOKED, d(snap(session = true, lost = true), zeptun = true, running = true))
    }

    @Test fun stopFailed_isError() =
        assertEquals(ProtectionState.ERROR, d(snap(session = true), zeptun = true, stopFailed = true))

    @Test fun sessionWithoutRunningEngine_isStarting() =
        assertEquals(ProtectionState.STARTING, d(snap(session = true)))

    @Test fun openHoldWithoutHoldWanted_isNotBlocking() =
        assertEquals(ProtectionState.OFF, d(snap(hold = true, verified = true)))

    @Test fun wireValues_matchTheDartContract() {
        assertEquals(
            listOf("off", "protected", "revoked", "blocking", "unknown", "error", "starting"),
            ProtectionState.entries.map { it.wire },
        )
    }

    // ---- architecture guards (source level) ---------------------------------

    private fun serviceSource(): String {
        val candidates = listOf(
            "src/main/kotlin/com/chakcaad/aethone/AethoneVpnService.kt",
            "app/src/main/kotlin/com/chakcaad/aethone/AethoneVpnService.kt",
            "android/app/src/main/kotlin/com/chakcaad/aethone/AethoneVpnService.kt",
        )
        val f = candidates.map(::File).firstOrNull { it.isFile }
            ?: error("AethoneVpnService.kt not found from ${File(".").absolutePath}")
        return f.readText()
    }

    /** prepare() is a takeover (AOSP Vpn.prepare -> prepareInternal): the
     *  service may call it ONLY in the explicit start, behind the revoke gate. */
    @Test fun guard_prepareOnlyInTheExplicitStart_behindTheRevokeGate() {
        // code only: comment lines may (and do) explain why prepare() is a takeover
        val src = serviceSource().lines().joinToString("\n") { l ->
            if (l.trimStart().startsWith("//") || l.trimStart().startsWith("*")) "" else l
        }
        val calls = Regex("""VpnService\.prepare\(""").findAll(src).map { it.range.first }.toList()
        assertEquals("exactly one VpnService.prepare( call site", 1, calls.size)
        val before = src.substring(0, calls.single())
        val fnStart = before.lastIndexOf("private fun startReserved(")
        assertTrue("prepare() must live in startReserved", fnStart >= 0 && before.indexOf("\n    private fun ", fnStart + 10) < 0)
        assertTrue(
            "the revoke gate must precede prepare()",
            // Phase 1.2 × IAPE: the same gate, now keyed on the start's
            // INTENT token (VpnIntentGate) instead of the request time.
            before.substring(fnStart).contains("if (!intentGate.permits(noteRevocations))"),
        )
        assertTrue("no consentOk() helper", !src.contains("fun consentOk("))
    }

    /** onRevoke latches the revoke in TunGuard BEFORE stopping anything. */
    @Test fun guard_onRevokeLatchesFirst() {
        val src = serviceSource()
        val body = src.substring(src.indexOf("override fun onRevoke()"))
        val latch = body.indexOf("tun.onRevoked()")
        val stop = body.indexOf("stopTunnel(\"revoked\")")
        assertTrue(latch in 0 until stop)
    }
}
