package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class FoxFailurePolicyTest {
    private val P = FoxFailurePolicy

    @Test fun decisionMatrix() {
        assertEquals("local corruption never bans the signed hash", FoxAction.DISCARD_LOCAL_COPY, P.decide(FoxFailure.INTEGRITY))
        assertEquals(FoxAction.REJECT_PERMANENT, P.decide(FoxFailure.OWNER_REVOKED))
        assertEquals(FoxAction.REFUSE_INSTALL, P.decide(FoxFailure.SIGNATURE))
        assertEquals(FoxAction.REFUSE_INSTALL, P.decide(FoxFailure.ABI_MISMATCH))
        assertEquals(FoxAction.QUARANTINE, P.decide(FoxFailure.ELF_INVALID))
        assertEquals(FoxAction.ROLLBACK_KEEP_ELIGIBLE, P.decide(FoxFailure.LOAD_FAILED, loadFailures = 0))
        assertEquals(FoxAction.QUARANTINE, P.decide(FoxFailure.LOAD_FAILED, loadFailures = P.LOAD_FAILURES_BEFORE_QUARANTINE - 1))
        assertEquals(FoxAction.KEEP_CORE, P.decide(FoxFailure.NATIVE_CRASH, crashes = 0))
        assertEquals(FoxAction.KEEP_CORE, P.decide(FoxFailure.NATIVE_CRASH, crashes = P.CRASHES_BEFORE_QUARANTINE - 2))
        assertEquals(FoxAction.QUARANTINE, P.decide(FoxFailure.NATIVE_CRASH, crashes = P.CRASHES_BEFORE_QUARANTINE - 1))
        assertEquals(FoxAction.KEEP_CORE, P.decide(FoxFailure.SYSTEM_KILL, crashes = 99))
        assertEquals(FoxAction.ROLLBACK_KEEP_ELIGIBLE, P.decide(FoxFailure.NETWORK_TIMEOUT, loadFailures = 99))
        for (f in listOf(FoxFailure.CONTROL_PLANE, FoxFailure.AUTH, FoxFailure.QUOTA)) assertEquals(FoxAction.KEEP_CORE, P.decide(f))
    }

    @Test fun onlyOwnerRevocationIsPermanent() {
        for (f in FoxFailure.values()) {
            val permanent = (0..5).any { n -> P.decide(f, n, n) == FoxAction.REJECT_PERMANENT }
            assertEquals("$f", f == FoxFailure.OWNER_REVOKED, permanent)
        }
    }

    @Test fun everyFailureHasADecision() {
        FoxFailure.values().forEach { P.decide(it) } // exhaustive `when`; would not compile otherwise
    }

    @Test fun classifyReplies() {
        assertEquals(FoxFailure.INTEGRITY, P.classify("E_INTEGRITY: sha256 mismatch", false, null))
        assertEquals("ELF at load is its own class", FoxFailure.ELF_INVALID, P.classify("E_ELF: elf: bad magic", false, null))
        assertNull(P.classify("E_DISABLED: Fox feature disabled", false, null))
        for (e in listOf("E_IPC: bind refused (bindService=false)", "E_IPC: null binding (:fox refused the bind)", "E_IPC: bind timeout after 5000 ms", "E_IPC: binder PING failed (no handshake reply within 5000 ms)")) {
            assertNull("bind failures never touch the store: $e", P.classify(e, false, null))
        }
        assertEquals(FoxFailure.LOAD_FAILED, P.classify("E_LOAD: UnsatisfiedLinkError: dlopen failed", false, null))
        assertEquals(FoxFailure.LOAD_FAILED, P.classify("E_API: core_api 2 != manifest 1", false, null))
        assertEquals(FoxFailure.NETWORK_TIMEOUT, P.classify("E_NET_TIMEOUT: probe", false, null))
        assertEquals(FoxFailure.NATIVE_CRASH, P.classify("timeout", false, null))
        assertNull("IPC/usage errors are not the core's fault", P.classify("E_IPC: not bound", false, null))
        assertNull(P.classify("E_RESTART_REQUIRED: restart :fox", false, null))
        assertNull(P.classify("E_NO_CORE: no active core", false, null))
    }

    @Test fun classifyDeathByExitReason() {
        assertEquals(FoxFailure.NATIVE_CRASH, P.classify(null, true, true))
        assertEquals("unknown cause (API < 30) counts as crash", FoxFailure.NATIVE_CRASH, P.classify(null, true, null))
        assertEquals(FoxFailure.SYSTEM_KILL, P.classify(null, true, false))
    }
}
