package com.chakcaad.aethone.shield

import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/// Family Shield — parent lock core (pure JVM; the Android Keystore pepper
/// is injected, see KeystorePepper).
///
///  * Credential kinds: a PATTERN (3x3 grid, the phone-lock look; the default
///    for every new setup) or the legacy numeric PIN (installs that set one
///    before the pattern lock keep working until the parent switches; the
///    UI offers the switch). A pattern is encoded as its ordered dot
///    sequence ("1".."9", row-major, e.g. "14753") with the domain prefix
///    [PATTERN_PREFIX] and fed through the SAME KDF + pepper as a PIN, so it
///    shares every property below. The stored [PinState.kind] decides how
///    the UI asks; verification never trusts the caller's kind: a secret of
///    the wrong kind simply derives a different hash and counts as a wrong
///    attempt.
///  * KDF: PBKDF2-HMAC-SHA256 (RFC 8018), 16-byte random salt, 600 000
///    iterations by default (OWASP Password Storage Cheat Sheet,
///    PBKDF2-HMAC-SHA256: 600,000). Implemented on Mac("HmacSHA256") so it is
///    identical on API 24/25 (no PBKDF2WithHmacSHA256 there) and on the JVM.
///  * Pepper (post-hash): stored = HMAC(Keystore key, PBKDF2(pin, salt)).
///    The key never leaves the Keystore, so a copied database can not be
///    brute-forced off the device (a 6-digit PIN has only 10^6 values — the
///    KDF cost alone would not stop that).
///  * Backoff: 5 free attempts, then 30 s doubling per failure, capped at 1 h;
///    the counter and lock survive restarts (persisted before answering).
///  * One-time recovery code (shown once at setup, only its hash is kept).
///  * Short-lived session token (5 min) for admin operations.
///  * No default PIN: until a PIN is set every admin operation is refused.
///  * Biometric unlock (optional, OFF by default, enabling needs a parent
///    session): a random 32-byte secret is encrypted with a Keystore key that
///    only a BIOMETRIC_STRONG prompt can use and that is invalidated when a
///    new biometric is enrolled (ShieldBiometric.kt). Only HMAC(pepper,
///    secret) is kept here; an unlock must present the decrypted secret,
///    which only a successful prompt can produce. Device credential (the
///    phone's own PIN/pattern) is never accepted: on a child's phone the
///    child usually knows it.
interface Pepper {
    fun mac(data: ByteArray): ByteArray
}

/// The kind of parent credential stored.
enum class CredentialKind(val wire: String) {
    PIN("pin"),
    PATTERN("pattern");

    companion object {
        fun fromWire(v: String?): CredentialKind = entries.firstOrNull { it.wire == v } ?: PIN
    }
}

data class PinState(
    val iterations: Int,
    val salt: ByteArray,
    val hash: ByteArray,
    val failCount: Int = 0,
    val lockedUntil: Long = 0L,
    val recoverySalt: ByteArray? = null,
    val recoveryHash: ByteArray? = null,
    val recoveryUsed: Boolean = false,
    val biometricEnabled: Boolean = false,
    val createdAt: Long = 0L,
    /// pin (legacy, pre-pattern installs) or pattern; migrated rows are pin
    val kind: CredentialKind = CredentialKind.PIN,
    /// biometric enrollment: the Keystore-encrypted secret + its GCM IV, and
    /// HMAC(pepper, "bio-v1" + secret) to check a decrypted secret against
    val bioCiphertext: ByteArray? = null,
    val bioIv: ByteArray? = null,
    val bioCheck: ByteArray? = null,
) {
    override fun equals(other: Any?): Boolean = other is PinState && other.iterations == iterations &&
        other.salt.contentEquals(salt) && other.hash.contentEquals(hash) && other.failCount == failCount &&
        other.lockedUntil == lockedUntil && other.recoveryUsed == recoveryUsed && other.kind == kind &&
        other.biometricEnabled == biometricEnabled
    override fun hashCode(): Int = hash.contentHashCode()
}

class ParentPin(
    private val repo: ShieldRepository,
    private val pepper: Pepper,
    private val clock: () -> Long = System::currentTimeMillis,
    private val iterations: Int = DEFAULT_ITERATIONS,
    private val random: SecureRandom = SecureRandom(),
) {
    companion object {
        const val DEFAULT_ITERATIONS = 600_000
        const val FREE_ATTEMPTS = 5
        const val BASE_LOCK_MS = 30_000L
        const val MAX_LOCK_MS = 3_600_000L
        const val SESSION_MS = 5 * 60_000L
        const val MIN_LEN = 6
        const val MAX_LEN = 12
        const val PATTERN_MIN_DOTS = 4
        const val PATTERN_MAX_DOTS = 9
        /// domain separation: a pattern never derives the same input as a PIN
        const val PATTERN_PREFIX = "aethone-pattern-v1:"
        const val BIO_SECRET_BYTES = 32
        private val BIO_DOMAIN = "aethone-bio-v1:".toByteArray(Charsets.UTF_8)
        private const val RECOVERY_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

        fun pbkdf2(password: ByteArray, salt: ByteArray, iterations: Int, length: Int = 32): ByteArray {
            require(iterations >= 1)
            val mac = Mac.getInstance("HmacSHA256")
            // SecretKeySpec refuses an empty key; PINs / recovery codes are never empty
            require(password.isNotEmpty()) { "empty secret" }
            mac.init(SecretKeySpec(password, "HmacSHA256"))
            val out = ByteArray(length)
            var block = 1
            var pos = 0
            while (pos < length) {
                mac.update(salt)
                mac.update(byteArrayOf((block ushr 24).toByte(), (block ushr 16).toByte(), (block ushr 8).toByte(), block.toByte()))
                var u = mac.doFinal()
                val t = u.copyOf()
                for (i in 1 until iterations) {
                    u = mac.doFinal(u)
                    for (j in t.indices) t[j] = (t[j].toInt() xor u[j].toInt()).toByte()
                }
                val n = minOf(t.size, length - pos)
                System.arraycopy(t, 0, out, pos, n)
                pos += n
                block++
            }
            return out
        }

        /// PIN rules: 6–12 digits, not one repeated digit, not a straight
        /// ascending/descending run, not a well-known PIN.
        fun pinProblem(pin: String): String? {
            if (pin.length !in MIN_LEN..MAX_LEN) return "length"
            if (!pin.all { it in '0'..'9' }) return "digits-only"
            if (pin.toSet().size == 1) return "repeated"
            val d = pin.map { it - '0' }
            if (d.zipWithNext().all { (a, b) -> b == (a + 1) % 10 }) return "sequence"
            if (d.zipWithNext().all { (a, b) -> b == (a + 9) % 10 }) return "sequence"
            if (pin in setOf("123123", "121212", "112233", "696969", "131313", "123321", "654321")) return "common"
            return null
        }

        /// The dot between [a] and [b] (1..9, row-major) that a straight
        /// stroke from a to b passes over, or null when they are neighbours.
        /// Same rule as the phone's own pattern lock: 1→3 passes over 2,
        /// 1→9 over 5, 2→8 over 5 …; knight moves (1→6) pass over nothing.
        fun patternMiddle(a: Int, b: Int): Int? {
            val ar = (a - 1) / 3; val ac = (a - 1) % 3
            val br = (b - 1) / 3; val bc = (b - 1) % 3
            if ((ar + br) % 2 != 0 || (ac + bc) % 2 != 0) return null
            val mr = (ar + br) / 2; val mc = (ac + bc) / 2
            val m = mr * 3 + mc + 1
            return if (m == a || m == b) null else m
        }

        /// Pattern rules: 4–9 distinct dots of 1..9, and no stroke may jump
        /// over a dot that was not visited yet (the phone's grid picks that
        /// dot up on its own, so such a sequence can not be drawn).
        fun patternProblem(pattern: String): String? {
            if (pattern.isEmpty() || !pattern.all { it in '1'..'9' }) return "dots-only"
            if (pattern.length !in PATTERN_MIN_DOTS..PATTERN_MAX_DOTS) return "too-short"
            if (pattern.toSet().size != pattern.length) return "repeated"
            val seen = HashSet<Int>()
            var prev: Int? = null
            for (ch in pattern) {
                val d = ch - '0'
                prev?.let { p -> patternMiddle(p, d)?.let { m -> if (m !in seen) return "skips-dot" } }
                seen += d
                prev = d
            }
            return null
        }

        fun problem(kind: CredentialKind, secret: String): String? = when (kind) {
            CredentialKind.PIN -> pinProblem(secret)
            CredentialKind.PATTERN -> patternProblem(secret)
        }

        /// What the KDF sees for a secret of [kind].
        fun encode(kind: CredentialKind, secret: String): String = when (kind) {
            CredentialKind.PIN -> secret
            CredentialKind.PATTERN -> PATTERN_PREFIX + secret
        }
    }

    sealed class Result {
        data class Ok(val token: String, val expiresAt: Long) : Result()
        data class Wrong(val attemptsBeforeLock: Int, val lockedUntil: Long) : Result()
        data class Locked(val until: Long) : Result()
        object NotSet : Result()
    }

    private val sessions = HashMap<String, Long>()

    val isSet: Boolean get() = repo.pinState() != null

    /// The stored credential kind (null = none set).
    val kind: CredentialKind? get() = repo.pinState()?.kind

    private fun derive(secret: String, salt: ByteArray, iters: Int): ByteArray =
        pepper.mac(pbkdf2(secret.toByteArray(Charsets.UTF_8), salt, iters))

    private fun randomBytes(n: Int) = ByteArray(n).also { random.nextBytes(it) }

    private fun newRecoveryCode(): String {
        val sb = StringBuilder()
        repeat(16) { i ->
            if (i > 0 && i % 4 == 0) sb.append('-')
            sb.append(RECOVERY_ALPHABET[random.nextInt(RECOVERY_ALPHABET.length)])
        }
        return sb.toString()
    }

    private fun normRecovery(code: String) = code.uppercase().filter { it.isLetterOrDigit() }

    /// First-time setup only (no default credential exists). Returns the
    /// one-time recovery code, which is shown once and never stored in clear.
    /// Biometric unlock is never enabled here: it needs its own prompt-bound
    /// enrollment ([enableBiometric]) after a session exists.
    @Synchronized fun setup(secret: String, kind: CredentialKind = CredentialKind.PIN): String {
        check(repo.pinState() == null) { "PIN already set" }
        return store(secret, kind, keepBio = null)
    }

    /// Changes the credential (and possibly its kind, e.g. PIN → pattern);
    /// needs a live admin session. Issues a new recovery code. A biometric
    /// enrollment survives the change (it is tied to the Keystore key, not
    /// to the credential).
    @Synchronized fun change(token: String, newSecret: String, kind: CredentialKind = CredentialKind.PIN): String {
        check(checkToken(token)) { "admin session required" }
        return store(newSecret, kind, keepBio = repo.pinState())
    }

    private fun store(secret: String, kind: CredentialKind, keepBio: PinState?): String {
        problem(kind, secret)?.let {
            throw IllegalArgumentException(if (kind == CredentialKind.PATTERN) "weak pattern: $it" else "weak PIN: $it")
        }
        val salt = randomBytes(16)
        val code = newRecoveryCode()
        val rsalt = randomBytes(16)
        val bio = keepBio?.takeIf { it.biometricEnabled && it.bioCheck != null }
        repo.savePinState(
            PinState(
                iterations = iterations,
                salt = salt,
                hash = derive(encode(kind, secret), salt, iterations),
                recoverySalt = rsalt,
                recoveryHash = derive(normRecovery(code), rsalt, iterations),
                biometricEnabled = bio != null,
                createdAt = clock(),
                kind = kind,
                bioCiphertext = bio?.bioCiphertext,
                bioIv = bio?.bioIv,
                bioCheck = bio?.bioCheck,
            ),
        )
        sessions.clear()
        return code
    }

    /// Verifies a secret of [kind] against the stored credential. A secret
    /// of the other kind derives a different input (see [encode]) and is a
    /// wrong attempt like any other — the caller can not pick a weaker kind.
    @Synchronized fun verify(secret: String, kind: CredentialKind = CredentialKind.PIN): Result =
        attempt { s -> MessageDigest.isEqual(derive(encode(kind, secret), s.salt, s.iterations), s.hash) }

    /// One-time recovery: a correct code opens a session (to set a new PIN)
    /// and is consumed. Wrong codes count toward the same backoff.
    @Synchronized fun recover(code: String): Result = attempt(consumeRecovery = true) { s ->
        val rh = s.recoveryHash
        val rs = s.recoverySalt
        !s.recoveryUsed && rh != null && rs != null && MessageDigest.isEqual(derive(normRecovery(code), rs, s.iterations), rh)
    }

    private fun attempt(consumeRecovery: Boolean = false, check: (PinState) -> Boolean): Result {
        val s = repo.pinState() ?: return Result.NotSet
        val now = clock()
        if (s.lockedUntil > now) return Result.Locked(s.lockedUntil)
        if (check(s)) {
            repo.savePinState(s.copy(failCount = 0, lockedUntil = 0L, recoveryUsed = s.recoveryUsed || consumeRecovery))
            return issue(now)
        }
        val fails = s.failCount + 1
        val lock = lockFor(fails)
        val until = if (lock > 0) now + lock else 0L
        // persisted BEFORE answering: killing the app does not reset backoff
        repo.savePinState(s.copy(failCount = fails, lockedUntil = until))
        return Result.Wrong(maxOf(0, FREE_ATTEMPTS - fails), until)
    }

    fun lockFor(fails: Int): Long {
        if (fails < FREE_ATTEMPTS) return 0L
        val steps = fails - FREE_ATTEMPTS
        if (steps >= 20) return MAX_LOCK_MS
        return minOf(MAX_LOCK_MS, BASE_LOCK_MS shl steps)
    }

    private fun issue(now: Long): Result.Ok {
        val token = randomBytes(24).joinToString("") { "%02x".format(it) }
        val exp = now + SESSION_MS
        sessions.entries.removeAll { it.value <= now }
        sessions[token] = exp
        return Result.Ok(token, exp)
    }

    /// True while [token] is a live admin session (expired ones are dropped).
    @Synchronized fun checkToken(token: String?): Boolean {
        if (token == null) return false
        val exp = sessions[token] ?: return false
        if (exp <= clock()) {
            sessions.remove(token)
            return false
        }
        return true
    }

    @Synchronized fun endSessions() = sessions.clear()

    /// A fresh random secret for a biometric enrollment (to be encrypted
    /// with the prompt-bound Keystore key by ShieldBiometric).
    fun newBiometricSecret(): ByteArray = randomBytes(BIO_SECRET_BYTES)

    private fun bioMac(secret: ByteArray): ByteArray = pepper.mac(BIO_DOMAIN + secret)

    /// Stores a biometric enrollment; needs a live admin session (the parent
    /// just proved the pattern / PIN). [ciphertext]/[iv] are the secret as
    /// encrypted by the biometric-bound key inside a successful prompt.
    @Synchronized fun enableBiometric(token: String, secret: ByteArray, ciphertext: ByteArray, iv: ByteArray) {
        check(checkToken(token)) { "admin session required" }
        require(secret.size == BIO_SECRET_BYTES) { "bad biometric secret" }
        require(ciphertext.isNotEmpty() && iv.isNotEmpty()) { "bad biometric enrollment" }
        val s = repo.pinState() ?: error("no PIN")
        repo.savePinState(s.copy(biometricEnabled = true, bioCiphertext = ciphertext, bioIv = iv, bioCheck = bioMac(secret)))
    }

    /// Turns biometric unlock off (gated). [disableBiometricInvalidated] is
    /// the ungated variant for a key the system invalidated.
    @Synchronized fun setBiometric(token: String, on: Boolean) {
        check(checkToken(token)) { "admin session required" }
        require(!on) { "enable with enableBiometric (prompt-bound)" }
        clearBiometric()
    }

    /// A new fingerprint / face was enrolled on the device (the Keystore key
    /// is permanently invalidated) or the key is gone: biometric unlock is
    /// switched off. Needs no session — it only REMOVES an unlock path; the
    /// pattern / PIN stays the way in.
    @Synchronized fun disableBiometricInvalidated() = clearBiometric()

    private fun clearBiometric() {
        val s = repo.pinState() ?: return
        repo.savePinState(s.copy(biometricEnabled = false, bioCiphertext = null, bioIv = null, bioCheck = null))
    }

    /// The stored enrollment to decrypt inside the prompt, or null.
    @Synchronized fun biometricEnrollment(): Pair<ByteArray, ByteArray>? {
        val s = repo.pinState() ?: return null
        if (!s.biometricEnabled) return null
        val ct = s.bioCiphertext ?: return null
        val iv = s.bioIv ?: return null
        return ct to iv
    }

    /// Biometric unlock: [secret] is what the prompt-bound key decrypted.
    /// Opens a session only when the parent enabled biometrics, the secret
    /// matches the enrollment and the lock is not in a backoff window
    /// (a biometric never shortens a lockout, and never resets the counter).
    @Synchronized fun biometricUnlock(secret: ByteArray): Result {
        val s = repo.pinState() ?: return Result.NotSet
        val now = clock()
        if (s.lockedUntil > now) return Result.Locked(s.lockedUntil)
        val check = s.bioCheck
        if (!s.biometricEnabled || check == null || !MessageDigest.isEqual(bioMac(secret), check)) {
            return Result.Wrong(maxOf(0, FREE_ATTEMPTS - s.failCount), s.lockedUntil)
        }
        return issue(now)
    }
}

/// Test / non-Android pepper: HMAC-SHA256 with a fixed key.
class StaticPepper(private val key: ByteArray) : Pepper {
    override fun mac(data: ByteArray): ByteArray {
        val m = Mac.getInstance("HmacSHA256")
        m.init(SecretKeySpec(key, "HmacSHA256"))
        return m.doFinal(data)
    }
}
