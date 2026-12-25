package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException
import java.net.UnknownHostException

/// Network facts verdict (pure). M3: the downloader tests are gone with the
/// downloader; the verdict stays for the netdiag command and the future
/// protocol. Not a device test.
class FoxNetworkTest {
    private val healthy = FoxNetFacts(
        hasDefaultNetwork = true, transports = listOf("wifi"), hasInternet = true, validated = true, uidBlocked = false,
        importance = 100, dns = listOf("140.82.121.4"), tcp4 = "ok",
    )

    @Test fun verdictOkWithoutAnyVpn() {
        assertEquals(FoxNetVerdict.OK, FoxNetVerdict.of(healthy))
        assertTrue(FoxNetVerdict.hints(healthy).isEmpty())
    }

    /// Device A12b: DNS "No address associated with hostname" while the UID
    /// is blocked → the verdict names the block, not DNS.
    @Test fun blockedUidWinsOverDnsLookingError() {
        val f = healthy.copy(uidBlocked = true, importance = 300, dns = emptyList(), dnsError = "UnknownHostException: Unable to resolve host \"github.com\": No address associated with hostname", tcp4 = null)
        assertEquals(FoxNetVerdict.UID_BLOCKED, FoxNetVerdict.of(f))
        assertTrue(FoxNetVerdict.hints(f).any { it.contains("not foreground") })
        assertEquals(FoxNetVerdict.UID_BLOCKED, FoxNetVerdict.of(healthy.copy(uidBlocked = null, legacyBlocked = true)))
    }

    @Test fun verdictStages() {
        assertEquals(FoxNetVerdict.NO_NETWORK, FoxNetVerdict.of(FoxNetFacts(hasDefaultNetwork = false)))
        assertEquals(FoxNetVerdict.OWN_VPN, FoxNetVerdict.of(healthy.copy(defaultIsVpn = true, defaultIsOwnVpn = true)))
        assertEquals(FoxNetVerdict.DNS, FoxNetVerdict.of(healthy.copy(dns = emptyList(), dnsError = "x")))
        assertEquals(FoxNetVerdict.TCP, FoxNetVerdict.of(healthy.copy(tcp4 = "CONNECT_TIMEOUT: x", tcp6 = null)))
        assertEquals(FoxNetVerdict.OK, FoxNetVerdict.of(healthy.copy(tcp4 = "CONNECT_TIMEOUT: x", tcp6 = "ok")))
        assertTrue(FoxNetVerdict.hints(healthy.copy(defaultIsVpn = true)).any { it.contains("another app's VPN") })
        assertTrue(FoxNetVerdict.hints(healthy.copy(restrictBackground = 3)).any { it.contains("data saver") })
    }

    @Test fun connectKinds() {
        assertEquals("DNS", FoxNetDiag.connectKind(UnknownHostException("x")))
        assertEquals("CONNECT_TIMEOUT", FoxNetDiag.connectKind(SocketTimeoutException("x")))
        assertEquals("CONNECT_REFUSED", FoxNetDiag.connectKind(ConnectException("ECONNREFUSED (Connection refused)")))
        assertEquals("NETWORK", FoxNetDiag.connectKind(ConnectException("ENETUNREACH (Network is unreachable)")))
        assertEquals("NETWORK", FoxNetDiag.connectKind(NoRouteToHostException("x")))
    }
}
