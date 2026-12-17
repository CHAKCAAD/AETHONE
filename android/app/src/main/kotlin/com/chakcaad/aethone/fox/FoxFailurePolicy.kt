package com.chakcaad.aethone.fox

/// What went wrong with a core (or around it). Pure JVM.
enum class FoxFailure {
    /// Bytes on disk / downloaded do not match the SIGNED sha256 + size.
    INTEGRITY,
    /// Manifest signature / key / schema failure (FoxVerifyException).
    SIGNATURE,
    /// Signed artifact is for another ABI than this device (ELF class/machine).
    ABI_MISMATCH,
    /// Signed artifact is structurally unacceptable (ELF header, PT_LOAD
    /// alignment, TEXTREL, PT_INTERP …).
    ELF_INVALID,
    /// System.load()/JNI_OnLoad/api-version check failed (UnsatisfiedLinkError,
    /// core_api/version mismatch) — deterministic for the same bytes.
    LOAD_FAILED,
    /// The :fox process died with a native crash (ApplicationExitInfo
    /// REASON_CRASH_NATIVE, or died during a request with no other cause).
    NATIVE_CRASH,
    /// :fox was killed by the system or user (low memory, force-stop,
    /// ANR, permission change …) — not the core's fault.
    SYSTEM_KILL,
    /// The health check could not complete because the network timed out.
    NETWORK_TIMEOUT,
    /// Mozilla control plane / account / quota problems (M2+): the core works.
    CONTROL_PLANE,
    AUTH,
    QUOTA,
    /// The owner revoked this artifact in a VALID signed manifest
    /// (`revoked_artifacts`). Never derived from unauthenticated input.
    OWNER_REVOKED,
}

enum class FoxAction {
    /// Never accept this SIGNED sha256 again. Only for verified, genuinely
    /// permanent trust decisions (owner revocation inside a verified manifest).
    REJECT_PERMANENT,
    /// The LOCAL copy of a signed artifact no longer verifies (size/sha256/
    /// path/read-only check failed on disk): retire only that copy (remove it
    /// from active/previous/pending, restore the previous healthy core, delete
    /// its files). Nothing is recorded against the signed hash, so the same
    /// artifact can be downloaded and installed again from a valid manifest.
    DISCARD_LOCAL_COPY,
    /// Do not install; nothing is recorded (wrong ABI for this device;
    /// bad manifest signature — its contents are untrusted, so nothing from
    /// it may be persisted).
    REFUSE_INSTALL,
    /// Do not load this sha256 again on this app build (lifted by an app
    /// update, which may change the loader/inspector, or a new artifact).
    QUARANTINE,
    /// Go back to the previous healthy core now, keep this one staged and
    /// eligible for a later retry (no blacklist).
    ROLLBACK_KEEP_ELIGIBLE,
    /// The core is fine; change nothing.
    KEEP_CORE,
}

/// Classified failure policy (replaces M1's "any health-check failure ⇒
/// permanent sha256 blacklist").
///
/// Why integrity failures do NOT blacklist the SIGNED hash: a network
/// attacker can corrupt a download at will; banning the signed sha256 would
/// let them get a legitimate release banned. The corrupted bytes are deleted
/// and never loaded; the signed version stays eligible for re-download.
/// Only an owner revocation inside a verified manifest bans a signed sha256.
object FoxFailurePolicy {
    /// Deterministic load failures of the same bytes before quarantine.
    const val LOAD_FAILURES_BEFORE_QUARANTINE = 2
    /// Native crashes of the same version before it is quarantined.
    const val CRASHES_BEFORE_QUARANTINE = 3

    /// [loadFailures]/[crashes] are the counts recorded BEFORE this failure.
    fun decide(f: FoxFailure, loadFailures: Int = 0, crashes: Int = 0): FoxAction = when (f) {
        // Local corruption/tampering of a copy on disk: never bans the signed hash.
        FoxFailure.INTEGRITY -> FoxAction.DISCARD_LOCAL_COPY
        FoxFailure.OWNER_REVOKED -> FoxAction.REJECT_PERMANENT
        FoxFailure.SIGNATURE -> FoxAction.REFUSE_INSTALL
        FoxFailure.ABI_MISMATCH -> FoxAction.REFUSE_INSTALL
        FoxFailure.ELF_INVALID -> FoxAction.QUARANTINE
        FoxFailure.LOAD_FAILED ->
            if (loadFailures + 1 >= LOAD_FAILURES_BEFORE_QUARANTINE) FoxAction.QUARANTINE else FoxAction.ROLLBACK_KEEP_ELIGIBLE
        FoxFailure.NATIVE_CRASH ->
            if (crashes + 1 >= CRASHES_BEFORE_QUARANTINE) FoxAction.QUARANTINE else FoxAction.KEEP_CORE
        FoxFailure.SYSTEM_KILL -> FoxAction.KEEP_CORE
        FoxFailure.NETWORK_TIMEOUT -> FoxAction.ROLLBACK_KEEP_ELIGIBLE
        FoxFailure.CONTROL_PLANE, FoxFailure.AUTH, FoxFailure.QUOTA -> FoxAction.KEEP_CORE
    }

    /// Error codes carried in :fox replies (FoxCoreService) — "<CODE>: detail".
    const val E_INTEGRITY = "E_INTEGRITY"
    /// The bytes match the signed sha256 but fail the ELF/ABI inspection at
    /// load time (deterministic for those bytes on this app build).
    const val E_ELF = "E_ELF"
    /// :fox refused a LOAD/START because the runtime flag is off.
    const val E_DISABLED = "E_DISABLED"
    const val E_NO_CORE = "E_NO_CORE"
    const val E_LOAD = "E_LOAD"
    const val E_API = "E_API"
    const val E_RESTART = "E_RESTART_REQUIRED"
    const val E_IPC = "E_IPC"
    const val E_NET_TIMEOUT = "E_NET_TIMEOUT"

    /// Maps a failed health-check step to a failure class.
    /// [serviceDied] = the :fox process died while the request was in flight;
    /// [exitIsNativeCrash] = ApplicationExitInfo said REASON_CRASH_NATIVE /
    /// REASON_CRASH (null when unknown, e.g. API < 30).
    fun classify(error: String?, serviceDied: Boolean, exitIsNativeCrash: Boolean?): FoxFailure? {
        if (serviceDied) {
            return if (exitIsNativeCrash == false) FoxFailure.SYSTEM_KILL else FoxFailure.NATIVE_CRASH
        }
        val e = error ?: return null
        return when {
            e.startsWith(E_INTEGRITY) -> FoxFailure.INTEGRITY
            e.startsWith(E_ELF) -> FoxFailure.ELF_INVALID
            e.startsWith(E_LOAD) || e.startsWith(E_API) -> FoxFailure.LOAD_FAILED
            e.startsWith(E_NET_TIMEOUT) -> FoxFailure.NETWORK_TIMEOUT
            // timeouts of the IPC itself mean the core hung: treated like a crash
            e == "timeout" -> FoxFailure.NATIVE_CRASH
            else -> null // IPC/usage errors (not bound, busy, disabled, restart required) are not the core's fault
        }
    }
}
