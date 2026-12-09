package com.chakcaad.aethone.shield

import android.app.Activity
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Log
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/// Family Shield — optional biometric unlock of the parent lock.
///
/// SECURITY MODEL (read before changing anything here):
///
///  * OFF by default. Enabling needs a live parent session (the parent just
///    drew the pattern / typed the PIN) AND a successful prompt. On a CHILD's
///    phone the enrolled fingerprints / faces may well be the child's, so the
///    UI warns before enabling and the pattern always stays available.
///  * Class 3 only: the prompt allows BIOMETRIC_STRONG and the Keystore key
///    accepts only AUTH_BIOMETRIC_STRONG, per operation (timeout 0). Weak
///    (class 2) face unlock can not unlock the key.
///  * DEVICE CREDENTIAL IS NEVER ALLOWED (no DEVICE_CREDENTIAL authenticator,
///    no AUTH_DEVICE_CREDENTIAL on the key): the phone's own screen-lock PIN /
///    pattern is usually known to the child who uses the phone, so it must
///    never open the parent lock.
///  * The unlock is CRYPTOGRAPHIC, not a flag: at enrollment a random 32-byte
///    secret is encrypted with an AES-256-GCM key that lives in the Android
///    Keystore and can only be used inside a successful BiometricPrompt
///    (CryptoObject). ParentPin keeps only HMAC(pepper, secret). An unlock
///    must decrypt the secret inside the prompt; no channel call can open a
///    session without it.
///  * New enrollment ⇒ invalidated: the key is created with
///    setInvalidatedByBiometricEnrollment(true). Once a new fingerprint /
///    face is added, Cipher.init throws KeyPermanentlyInvalidatedException;
///    biometric unlock is then switched off (ParentPin.
///    disableBiometricInvalidated) and only the pattern / PIN works until the
///    parent enables it again.
///  * A biometric success never bypasses the backoff (ParentPin.
///    biometricUnlock refuses while locked) and never resets it.
///  * Android 11+ (API 30) only: below that, BIOMETRIC_STRONG can not be
///    requested explicitly from the framework prompt and the option is hidden.
///
/// Uses the FRAMEWORK BiometricPrompt (android.hardware.biometrics), which
/// needs no FragmentActivity, so MainActivity stays a plain FlutterActivity.
object ShieldBiometric {
    private const val TAG = "AethoneShieldBio"
    private const val ALIAS = "aethone_family_shield_bio_v1"
    private const val TRANSFORM = "AES/GCM/NoPadding"

    /// "ok" | "unsupported-os" | "no-hardware" | "none-enrolled" | "unavailable"
    fun availability(context: Context): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return "unsupported-os"
        val bm = context.getSystemService(BiometricManager::class.java) ?: return "no-hardware"
        return when (bm.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)) {
            BiometricManager.BIOMETRIC_SUCCESS -> "ok"
            BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> "none-enrolled"
            BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE -> "no-hardware"
            else -> "unavailable"
        }
    }

    /// The localized prompt texts come from Dart (AppStrings): title,
    /// subtitle and the negative button ("Use pattern").
    data class Texts(val title: String, val subtitle: String, val negative: String) {
        companion object {
            fun from(args: Map<String, Any?>) = Texts(
                (args["title"] as? String)?.takeIf { it.isNotBlank() } ?: "Family Shield",
                (args["subtitle"] as? String) ?: "",
                (args["negative"] as? String)?.takeIf { it.isNotBlank() } ?: "Cancel",
            )
        }
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    fun deleteKey() {
        try { keyStore().deleteEntry(ALIAS) } catch (e: Exception) { Log.w(TAG, "deleteKey: ${e.javaClass.simpleName}") }
    }

    private fun existingKey(): SecretKey? = try { keyStore().getKey(ALIAS, null) as? SecretKey } catch (_: Exception) { null }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.R)
    private fun newKey(): SecretKey {
        deleteKey()
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setUserAuthenticationRequired(true)
                // per operation, strong biometrics ONLY (never the device credential)
                .setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
                .setInvalidatedByBiometricEnrollment(true)
                .build(),
        )
        return gen.generateKey()
    }

    private fun answer(main: Handler, cb: (Map<String, Any?>) -> Unit, m: Map<String, Any?>) {
        main.post { cb(m) }
    }

    private fun err(code: String, vararg kv: Pair<String, Any?>): Map<String, Any?> = mapOf("ok" to false, "error" to code, *kv)

    /// Enrollment: needs [token] (a live parent session). Shows the prompt,
    /// encrypts a fresh secret inside it and stores the enrollment.
    fun enable(activity: Activity, pin: ParentPin, token: String?, texts: Texts, cb: (Map<String, Any?>) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        if (!pin.checkToken(token)) return answer(main, cb, err("session-required"))
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return answer(main, cb, err("biometric-unavailable", "detail" to "unsupported-os"))
        val avail = availability(activity)
        if (avail != "ok") return answer(main, cb, err("biometric-unavailable", "detail" to avail))
        val cipher = try {
            Cipher.getInstance(TRANSFORM).apply { init(Cipher.ENCRYPT_MODE, newKey()) }
        } catch (e: Exception) {
            Log.w(TAG, "enable: key/cipher failed: ${e.javaClass.simpleName}")
            deleteKey()
            return answer(main, cb, err("biometric-unavailable", "detail" to "key"))
        }
        prompt(activity, cipher, texts, main, cb) { c ->
            val secret = pin.newBiometricSecret()
            try {
                val ct = c.doFinal(secret)
                val iv = c.iv
                Thread({
                    val r = try {
                        pin.enableBiometric(token!!, secret, ct, iv)
                        mapOf("ok" to true, "biometric" to true)
                    } catch (_: IllegalStateException) {
                        deleteKey()
                        err("session-required")
                    } finally {
                        secret.fill(0)
                    }
                    answer(main, cb, r)
                }, "aethone-shield-bio").start()
            } catch (e: Exception) {
                secret.fill(0)
                deleteKey()
                answer(main, cb, err("biometric-error", "detail" to e.javaClass.simpleName))
            }
        }
    }

    /// Proactive invalidation check (no prompt): Cipher.init on a
    /// per-operation auth key succeeds without authentication, but throws
    /// KeyPermanentlyInvalidatedException once a new biometric was enrolled.
    /// Switches biometric unlock off in that case so the UI never offers a
    /// dead path. Answers true when the enrollment was dropped.
    fun dropIfInvalidated(pin: ParentPin): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        val enrollment = pin.biometricEnrollment() ?: return false
        val key = existingKey()
        val invalid = key == null || try {
            Cipher.getInstance(TRANSFORM).init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, enrollment.second))
            false
        } catch (_: KeyPermanentlyInvalidatedException) {
            true
        } catch (_: Exception) {
            false // transient keystore trouble: leave it, the unlock reports it
        }
        if (invalid) {
            pin.disableBiometricInvalidated()
            deleteKey()
        }
        return invalid
    }

    /// Unlock: decrypts the enrollment inside the prompt and opens a parent
    /// session through ParentPin.biometricUnlock (backoff respected).
    fun unlock(activity: Activity, pin: ParentPin, texts: Texts, cb: (Map<String, Any?>) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return answer(main, cb, err("biometric-unavailable", "detail" to "unsupported-os"))
        val enrollment = pin.biometricEnrollment() ?: return answer(main, cb, err("biometric-off"))
        val key = existingKey()
        if (key == null) {
            pin.disableBiometricInvalidated()
            return answer(main, cb, err("biometric-invalidated"))
        }
        val cipher = try {
            Cipher.getInstance(TRANSFORM).apply { init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, enrollment.second)) }
        } catch (_: KeyPermanentlyInvalidatedException) {
            // a new fingerprint / face was enrolled: this path is closed for good
            pin.disableBiometricInvalidated()
            deleteKey()
            return answer(main, cb, err("biometric-invalidated"))
        } catch (e: Exception) {
            Log.w(TAG, "unlock: cipher init failed: ${e.javaClass.simpleName}")
            return answer(main, cb, err("biometric-error", "detail" to e.javaClass.simpleName))
        }
        prompt(activity, cipher, texts, main, cb) { c ->
            val secret = try { c.doFinal(enrollment.first) } catch (e: Exception) {
                return@prompt answer(main, cb, err("biometric-error", "detail" to e.javaClass.simpleName))
            }
            Thread({
                val r = try { ShieldAdmin.pinAnswer(pin.biometricUnlock(secret)) } finally { secret.fill(0) }
                answer(main, cb, r)
            }, "aethone-shield-bio").start()
        }
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.R)
    private fun prompt(
        activity: Activity,
        cipher: Cipher,
        texts: Texts,
        main: Handler,
        cb: (Map<String, Any?>) -> Unit,
        onSuccess: (Cipher) -> Unit,
    ) {
        val cancel = CancellationSignal()
        // exactly ONE answer per prompt (a MethodChannel result can only be
        // replied to once): negative button, error and success all check it
        var done = false
        val bp = BiometricPrompt.Builder(activity)
            .setTitle(texts.title)
            .apply { if (texts.subtitle.isNotBlank()) setSubtitle(texts.subtitle) }
            // BIOMETRIC_STRONG only — never DEVICE_CREDENTIAL (see the header)
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .setConfirmationRequired(true)
            .setNegativeButton(texts.negative, activity.mainExecutor) { _, _ ->
                if (!done) {
                    done = true
                    answer(main, cb, err("biometric-cancelled"))
                }
            }
            .build()
        bp.authenticate(
            BiometricPrompt.CryptoObject(cipher),
            cancel,
            activity.mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    if (done) return
                    done = true
                    val c = result.cryptoObject?.cipher
                    if (c == null) answer(main, cb, err("biometric-error", "detail" to "no-crypto")) else onSuccess(c)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    if (done) return
                    done = true
                    val code = when (errorCode) {
                        BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED,
                        BiometricPrompt.BIOMETRIC_ERROR_CANCELED -> "biometric-cancelled"
                        BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT,
                        BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT_PERMANENT -> "biometric-lockout"
                        else -> "biometric-error"
                    }
                    answer(main, cb, err(code, "detail" to errorCode.toString()))
                }
                // onAuthenticationFailed: one unrecognised finger — the system
                // prompt stays up and counts it itself; nothing to answer yet.
            },
        )
    }
}
