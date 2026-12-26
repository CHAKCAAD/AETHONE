package com.chakcaad.aethone.fox

import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/// What went wrong with the bundled core (or around it). Pure JVM.
///
/// M3: the dynamic-core classes (INTEGRITY, SIGNATURE, ABI_MISMATCH,
/// ELF_INVALID, OWNER_REVOKED) are gone with the download path: the bundled
/// library is verified by the APK signature, there is no manifest to revoke
/// and there is no other version to roll back to.
enum class FoxFailure {
    /// System.loadLibrary/JNI_OnLoad/contract check failed (UnsatisfiedLinkError,
    /// core_api/version mismatch, library missing) — deterministic for this APK.
    LOAD_FAILED,
    /// The :fox process died with a native crash (ApplicationExitInfo
    /// REASON_CRASH_NATIVE, or died during a request with no other cause).
    NATIVE_CRASH,
    /// :fox was killed by the system or user (low memory, force-stop, ANR …):
    /// not the core's fault.
    SYSTEM_KILL,
    /// The health check could not complete because the network timed out.
    NETWORK_TIMEOUT,
    /// Mozilla control plane / account / quota problems: the core works.
    CONTROL_PLANE,
    /// core_api 2 E_AUTH: FxA/Guardian refused the credential → re-sign-in.
    AUTH,
    /// core_api 2 E_QUOTA: Guardian quota exhausted (reply carries reset_at).
    QUOTA,
    /// core_api 2 E_REGION: HTTP 451 unavailable_in_region.
    REGION,
    /// core_api 2 E_UPSTREAM: network/TLS/proxy/5xx/timeouts beyond the core.
    UPSTREAM,
    /// core_api 2 E_CONFIG / E_STATE, and E_UNSUPPORTED: the app asked for
    /// something invalid or out of order — an app/usage bug, not a core fault.
    USAGE;

    /// M4 S2: only these count toward the crash-loop hold (FoxCoreHealth).
    val countsTowardHold: Boolean get() = this == LOAD_FAILED || this == NATIVE_CRASH
}

object FoxFailurePolicy {
    /// Deterministic load failures of THIS app build before Fox is held off.
    const val LOAD_FAILURES_BEFORE_HOLD = 2
    /// Native crashes of THIS app build (without a healthy check between)
    /// before Fox is held off.
    const val CRASHES_BEFORE_HOLD = 3

    /// Error codes carried in :fox replies (FoxCoreService) — "<CODE>: detail".
    /// :fox refused a LOAD/START because the runtime flag is off.
    const val E_DISABLED = "E_DISABLED"
    /// The library is not packaged in this build.
    const val E_NO_CORE = "E_NO_CORE"
    const val E_LOAD = "E_LOAD"
    const val E_API = "E_API"
    /// M4 S1: an api-2-only call (refresh, take-credential) asked of a core
    /// that reports core_api 1. A usage refusal, NOT a load failure: unlike
    /// E_API it never counts toward the crash-loop hold.
    const val E_UNSUPPORTED = "E_UNSUPPORTED"
    const val E_RESTART = "E_RESTART_REQUIRED"
    const val E_IPC = "E_IPC"
    /// M3.2: the core's START reply broke the port contract (FoxIpc.boundPort).
    const val E_START = "E_START"
    const val E_NET_TIMEOUT = "E_NET_TIMEOUT"
    /// The main process holds Fox off for this app build (crash loop guard).
    const val E_HELD = "E_HELD"

    // M4 S2 — codes the core_api-2 core itself returns in `error_code` /
    // `last_error.code` (CORE-API-2 §6). None of them is a core fault.
    const val E_CONFIG = "E_CONFIG"
    const val E_AUTH = "E_AUTH"
    const val E_QUOTA = "E_QUOTA"
    const val E_REGION = "E_REGION"
    const val E_UPSTREAM = "E_UPSTREAM"
    const val E_STATE = "E_STATE"

    /// Class of one bare code (no ": detail"). Null = not a classified failure.
    fun classifyCode(code: String): FoxFailure? = when (code.trim()) {
        E_LOAD, E_API, E_NO_CORE, E_START -> FoxFailure.LOAD_FAILED
        E_NET_TIMEOUT -> FoxFailure.NETWORK_TIMEOUT
        E_AUTH -> FoxFailure.AUTH
        E_QUOTA -> FoxFailure.QUOTA
        E_REGION -> FoxFailure.REGION
        E_UPSTREAM -> FoxFailure.UPSTREAM
        E_CONFIG, E_STATE, E_UNSUPPORTED -> FoxFailure.USAGE
        else -> null
    }

    /// Maps a failed health-check step to a failure class.
    /// [serviceDied] = the :fox process died while the request was in flight;
    /// [exitIsNativeCrash] = ApplicationExitInfo said REASON_CRASH_NATIVE /
    /// REASON_CRASH (null when unknown, e.g. API < 30).
    fun classify(error: String?, serviceDied: Boolean, exitIsNativeCrash: Boolean?): FoxFailure? {
        if (serviceDied) {
            return if (exitIsNativeCrash == false) FoxFailure.SYSTEM_KILL else FoxFailure.NATIVE_CRASH
        }
        val e = error ?: return null
        // timeouts of the IPC itself mean the core hung: treated like a crash
        if (e == "timeout") return FoxFailure.NATIVE_CRASH
        // M4 S2: match the exact code before ":" (E_STATE must never be read
        // as E_START). IPC/usage errors (not bound, busy, disabled, restart
        // required, held) are not the core's fault ⇒ null.
        return classifyCode(e.substringBefore(':'))
    }

    /// Class of a core reply: the transport error, else the core's own
    /// `error_code` (failed reply) from its Status JSON.
    fun classifyReply(error: String?, json: String?, serviceDied: Boolean, exitIsNativeCrash: Boolean?): FoxFailure? {
        classify(error, serviceDied, exitIsNativeCrash)?.let { return it }
        if (serviceDied || error != null) return null
        val st = FoxCoreStatus.parse(json) ?: return null
        return if (st.ok) null else st.failure()
    }
}

/// Crash-loop guard for the bundled core (replaces the dynamic store's
/// quarantine / rollback / bad list). Pure JVM; main process only (single
/// writer); persisted in `noBackupFilesDir/fox/health.json`.
///
/// The record is keyed by [buildKey] (app versionCode + core version). A new
/// APK — the only way the bundled core can change — starts with a clean
/// record, so a fixed build is never held off by an older build's crashes.
/// Within one build: [FoxFailurePolicy.LOAD_FAILURES_BEFORE_HOLD]
/// deterministic load failures, or [FoxFailurePolicy.CRASHES_BEFORE_HOLD]
/// native crashes without a healthy check in between, HOLD Fox (bind/load
/// refused with E_HELD) until the app is updated or the hold is cleared on
/// purpose ([clearHold], e.g. a future "retry" button). System kills, network
/// and account problems never count.
class FoxCoreHealth(private val file: File, private val buildKey: String) {
    data class Record(val key: String, val loadFailures: Int = 0, val crashes: Int = 0, val held: Boolean = false, val healthyChecks: Int = 0)

    @Synchronized fun record(): Record {
        val r = read()
        return if (r == null || r.key != buildKey) Record(buildKey) else r
    }

    fun held(): Boolean = record().held

    @Synchronized fun markHealthy() {
        val r = record()
        write(r.copy(loadFailures = 0, crashes = 0, healthyChecks = r.healthyChecks + 1))
    }

    /// Records [f]; returns the record after it.
    @Synchronized fun report(f: FoxFailure): Record {
        val r = record()
        // M4 S2: AUTH/QUOTA/REGION/UPSTREAM/USAGE/CONTROL_PLANE, system kills
        // and network timeouts never count ([FoxFailure.countsTowardHold]).
        if (!f.countsTowardHold) return r
        val n = when (f) {
            FoxFailure.LOAD_FAILED -> r.copy(loadFailures = r.loadFailures + 1)
            FoxFailure.NATIVE_CRASH -> r.copy(crashes = r.crashes + 1)
            else -> return r
        }
        val held = n.held || n.loadFailures >= FoxFailurePolicy.LOAD_FAILURES_BEFORE_HOLD || n.crashes >= FoxFailurePolicy.CRASHES_BEFORE_HOLD
        val out = n.copy(held = held)
        write(out)
        return out
    }

    @Synchronized fun clearHold() = write(Record(buildKey))

    private fun read(): Record? {
        if (!file.isFile) return null
        val m = try {
            com.chakcaad.aethone.shield.MiniJson.parse(file.readText()) as? Map<*, *>
        } catch (_: Exception) {
            null
        } ?: return null // unreadable ⇒ clean record (never blocks on a corrupt file)
        fun i(k: String) = (m[k] as? Number)?.toInt() ?: 0
        return Record(m["key"] as? String ?: return null, i("load_failures"), i("crashes"), m["held"] == true, i("healthy_checks"))
    }

    private fun write(r: Record) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, file.name + ".tmp")
        val text = com.chakcaad.aethone.shield.MiniJson.write(
            linkedMapOf("key" to r.key, "load_failures" to r.loadFailures.toLong(), "crashes" to r.crashes.toLong(), "held" to r.held, "healthy_checks" to r.healthyChecks.toLong()),
        )
        try {
            FileOutputStream(tmp).use { it.write(text.toByteArray()); it.flush(); it.fd.sync() }
            if (!tmp.renameTo(file)) throw IOException("rename ${file.name}")
        } catch (e: IOException) {
            tmp.delete()
            throw e
        }
    }

    companion object {
        const val FILE_NAME = "health.json"
        fun buildKey(versionCode: Long, coreVersion: String) = "$versionCode/$coreVersion"
    }
}
