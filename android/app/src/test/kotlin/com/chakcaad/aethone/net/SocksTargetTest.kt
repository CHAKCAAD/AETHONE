package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Audit fix — the same-tunnel rule compares the REAL live port. Pure JVM. */
class SocksTargetTest {
    private fun differs(
        port: Int = 1819, tcp: Boolean = false, strict: Boolean = false,
        apps: String = "all||sys=x", routing: String = "", shield: Boolean = false, gate: String = "",
    ) = SocksTarget.differs(
        livePort = 1819, liveTcpOnly = false, liveStrict = false, liveApps = "all||sys=x",
        liveRouting = "", liveShield = false, liveGate = "",
        port = port, tcpOnly = tcp, strict = strict, apps = apps, routing = routing,
        shield = shield, gate = gate,
    )

    @Test fun identicalTarget_isTheSameTunnel() = assertFalse(differs())

    @Test fun portOnlyChange_isDetected() {
        // the legacy bug: compared against the already-overwritten socksPort
        assertTrue(differs(port = 1820))
    }

    @Test fun everyOtherField_isDetected() {
        assertTrue(differs(tcp = true))
        assertTrue(differs(strict = true))
        assertTrue(differs(apps = "allow|a|sys=x"))
        assertTrue(differs(routing = "k"))
        assertTrue(differs(shield = true))
        assertTrue(differs(gate = "g"))
    }
}
