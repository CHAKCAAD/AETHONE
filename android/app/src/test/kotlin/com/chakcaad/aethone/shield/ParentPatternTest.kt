package com.chakcaad.aethone.shield

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// Family Shield — the pattern lock (3x3 dot sequence through the same
/// KDF + pepper), the PIN → pattern migration, and the prompt-bound
/// biometric enrollment core.
class ParentPatternTest {
    private var now = 5_000_000L
    private val repo = InMemoryShieldRepository()
    private val pepper = StaticPepper(ByteArray(32) { 3 })
    private val lock = ParentPin(repo, pepper, { now }, iterations = 1000)
    private val admin = ShieldAdmin(repo, lock, { now })

    @Test fun patternRulesMirrorThePhoneGrid() {
        assertNull(ParentPin.patternProblem("14753"))
        assertNull(ParentPin.patternProblem("1236"))
        assertNull(ParentPin.patternProblem("123456789"))
        assertNull(ParentPin.patternProblem("2153")) // 1→5 is a diagonal neighbour
        assertNull(ParentPin.patternProblem("1632")) // knight move passes over nothing
        assertNull(ParentPin.patternProblem("2135")) // 1→3 passes over 2: visited already
        assertEquals("too-short", ParentPin.patternProblem("123"))
        assertEquals("dots-only", ParentPin.patternProblem("12a4"))
        assertEquals("dots-only", ParentPin.patternProblem("0123"))
        assertEquals("dots-only", ParentPin.patternProblem(""))
        assertEquals("repeated", ParentPin.patternProblem("12321"))
        assertEquals("skips-dot", ParentPin.patternProblem("1347")) // 1→3 jumps over unvisited 2
        assertEquals("skips-dot", ParentPin.patternProblem("1945")) // 1→9 jumps over 5
        assertEquals("skips-dot", ParentPin.patternProblem("4612")) // 4→6 jumps over 5
        assertEquals(2, ParentPin.patternMiddle(1, 3))
        assertEquals(5, ParentPin.patternMiddle(3, 7))
        assertEquals(8, ParentPin.patternMiddle(7, 9))
        assertNull(ParentPin.patternMiddle(1, 6))
        assertNull(ParentPin.patternMiddle(5, 9))
    }

    @Test fun patternGoesThroughTheSameKdfWithDomainSeparation() {
        lock.setup("14753", CredentialKind.PATTERN)
        val s = repo.pinState()!!
        assertEquals(CredentialKind.PATTERN, s.kind)
        assertEquals(1000, s.iterations)
        assertEquals(16, s.salt.size)
        // stored = pepper(PBKDF2(prefix + dots)) — never the bare dot string
        val expected = pepper.mac(ParentPin.pbkdf2((ParentPin.PATTERN_PREFIX + "14753").toByteArray(), s.salt, 1000))
        assertTrue(expected.contentEquals(s.hash))
        val bare = pepper.mac(ParentPin.pbkdf2("14753".toByteArray(), s.salt, 1000))
        assertFalse(bare.contentEquals(s.hash))
        assertTrue(lock.verify("14753", CredentialKind.PATTERN) is ParentPin.Result.Ok)
        // the same digits presented as a PIN are a wrong attempt (no kind downgrade)
        assertTrue(lock.verify("14753", CredentialKind.PIN) is ParentPin.Result.Wrong)
        assertEquals(1, repo.pinState()!!.failCount)
    }

    @Test fun patternBackoffAndRecoveryMatchThePin() {
        val code = lock.setup("14753", CredentialKind.PATTERN)
        repeat(4) { assertTrue(lock.verify("1236", CredentialKind.PATTERN) is ParentPin.Result.Wrong) }
        val fifth = lock.verify("1236", CredentialKind.PATTERN) as ParentPin.Result.Wrong
        assertEquals(now + 30_000L, fifth.lockedUntil)
        assertTrue(lock.verify("14753", CredentialKind.PATTERN) is ParentPin.Result.Locked)
        now += 30_001
        val ok = lock.recover(code) as ParentPin.Result.Ok
        lock.change(ok.token, "36987", CredentialKind.PATTERN)
        assertTrue(lock.verify("36987", CredentialKind.PATTERN) is ParentPin.Result.Ok)
        assertTrue(lock.verify("14753", CredentialKind.PATTERN) is ParentPin.Result.Wrong)
    }

    @Test fun weakPatternsAreRefused() {
        for (bad in listOf("123", "1347", "11223", "1x34")) {
            try { lock.setup(bad, CredentialKind.PATTERN); throw AssertionError(bad) } catch (_: IllegalArgumentException) {}
        }
        assertFalse(lock.isSet)
        assertEquals("weak-pattern:too-short", admin.handle("pinSetup", mapOf("pattern" to "123"))["error"])
        assertEquals("weak-pattern:skips-dot", admin.handle("pinSetup", mapOf("pattern" to "1347"))["error"])
        assertEquals("invalid-argument", admin.handle("pinSetup", mapOf("pattern" to "14753", "pin" to "583920"))["error"])
    }

    /// A pre-pattern install (kind = pin) keeps working; the parent switches
    /// to a pattern with a live session; the PIN then stops working.
    @Test fun legacyPinMigratesToPattern() {
        lock.setup("583920") // legacy default kind
        assertEquals(CredentialKind.PIN, repo.pinState()!!.kind)
        assertEquals("pin", admin.handle("pinState", emptyMap())["kind"])
        val t = admin.handle("pinVerify", mapOf("pin" to "583920"))["token"] as String
        val ch = admin.handle("pinChange", mapOf("token" to t, "newPattern" to "14753"))
        assertEquals(true, ch["ok"])
        assertEquals("pattern", ch["kind"])
        assertTrue((ch["recoveryCode"] as String).length == 19)
        assertEquals("pattern", admin.handle("pinState", emptyMap())["kind"])
        assertEquals("wrong-pin", admin.handle("pinVerify", mapOf("pin" to "583920"))["error"])
        assertEquals(true, admin.handle("pinVerify", mapOf("pattern" to "14753"))["ok"])
        // the old session ended with the change
        assertFalse(lock.checkToken(t))
    }

    @Test fun pinStateDefaultsForARowWithoutKind() {
        // a v1 row read back without the column decodes as a PIN
        assertEquals(CredentialKind.PIN, CredentialKind.fromWire(null))
        assertEquals(CredentialKind.PIN, CredentialKind.fromWire("bogus"))
        assertEquals(CredentialKind.PATTERN, CredentialKind.fromWire("pattern"))
    }

    @Test fun biometricEnrollmentIsCryptographicAndGated() {
        lock.setup("14753", CredentialKind.PATTERN)
        val secret = lock.newBiometricSecret()
        assertEquals(32, secret.size)
        // no session → refused
        try { lock.enableBiometric("nope", secret, byteArrayOf(9), byteArrayOf(8)); throw AssertionError() } catch (_: IllegalStateException) {}
        assertNull(lock.biometricEnrollment())
        val t = (lock.verify("14753", CredentialKind.PATTERN) as ParentPin.Result.Ok).token
        lock.enableBiometric(t, secret, byteArrayOf(9, 9), byteArrayOf(8))
        val st = repo.pinState()!!
        assertTrue(st.biometricEnabled)
        // the clear secret is never stored, only its peppered MAC
        assertFalse(st.bioCheck!!.contentEquals(secret))
        assertEquals(9, lock.biometricEnrollment()!!.first[0].toInt())
        // a forged / wrong secret opens nothing
        assertTrue(lock.biometricUnlock(ByteArray(32)) is ParentPin.Result.Wrong)
        assertTrue(lock.biometricUnlock(secret) is ParentPin.Result.Ok)
        // the enrollment survives a pattern change
        lock.change(t, "36987", CredentialKind.PATTERN)
        assertTrue(lock.biometricUnlock(secret) is ParentPin.Result.Ok)
        // the admin channel can only switch it OFF
        val t2 = (lock.verify("36987", CredentialKind.PATTERN) as ParentPin.Result.Ok).token
        assertEquals("biometric-prompt-required", admin.handle("setBiometric", mapOf("token" to t2, "on" to true))["error"])
        assertEquals(true, admin.handle("setBiometric", mapOf("token" to t2, "on" to false))["ok"])
        assertFalse(repo.pinState()!!.biometricEnabled)
        assertNull(repo.pinState()!!.bioCheck)
        assertTrue(lock.biometricUnlock(secret) is ParentPin.Result.Wrong)
    }

    @Test fun biometricNeverBypassesBackoffAndInvalidationDisables() {
        lock.setup("14753", CredentialKind.PATTERN)
        val t = (lock.verify("14753", CredentialKind.PATTERN) as ParentPin.Result.Ok).token
        val secret = lock.newBiometricSecret()
        lock.enableBiometric(t, secret, byteArrayOf(1), byteArrayOf(2))
        repeat(5) { lock.verify("1236", CredentialKind.PATTERN) }
        assertTrue(lock.biometricUnlock(secret) is ParentPin.Result.Locked)
        assertEquals(5, repo.pinState()!!.failCount) // not reset by a biometric
        now += 30_001
        assertTrue(lock.biometricUnlock(secret) is ParentPin.Result.Ok)
        // a new fingerprint enrolled → the Keystore key is invalidated → off
        lock.disableBiometricInvalidated()
        assertNull(lock.biometricEnrollment())
        assertTrue(lock.biometricUnlock(secret) is ParentPin.Result.Wrong)
        assertEquals(false, admin.handle("pinState", emptyMap())["biometric"])
    }
}
