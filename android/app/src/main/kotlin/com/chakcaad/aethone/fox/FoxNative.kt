package com.chakcaad.aethone.fox

import java.io.File

/// JNI surface of libfoxcore.so (AETHONE-fox-core cmd/libfoxcore/jni.c,
/// core_api 1 and 2). Loaded ONLY inside the ":fox" process by [FoxCoreService].
///
/// M3: the core is bundled (`lib/<abi>/libfoxcore.so`), so it is loaded by
/// name with System.loadLibrary from the app's nativeLibraryDir — the same
/// way zeptun-jni is loaded — never from a path in app data. A Go runtime
/// cannot be unloaded, so a process loads it at most once.
object FoxNative {
    @Volatile
    var loadedPath: String? = null
        private set

    /// core_api the loaded core reported when its contract was accepted
    /// ([onContractAccepted]); 0 = not loaded / not checked yet.
    @Volatile
    var loadedApi: Int = 0
        private set

    /// Called by the loader after [FoxBundledCore.contractProblem] passed.
    fun onContractAccepted(api: Int) {
        loadedApi = api
    }

    /// Loads the bundled core once per process. [file] is the located
    /// library (for diagnostics; the linker resolves it by name).
    @Synchronized
    fun loadBundled(file: File) {
        if (loadedPath != null) return
        System.loadLibrary(FoxBundledCore.LIB_NAME)
        loadedPath = file.absolutePath
    }

    /// HOST tests only (FoxNativeHostSmokeTest): a host build of the core.
    @Synchronized
    fun loadForHostTest(file: File) {
        if (loadedPath != null) return
        System.load(file.absolutePath)
        loadedPath = file.absolutePath
        loadedApi = nativeApiLevel()
    }

    @JvmStatic external fun nativeVersion(): String
    @JvmStatic external fun nativeApiLevel(): Int
    @JvmStatic external fun nativeStart(configJson: String): String
    @JvmStatic external fun nativeStop(): String
    @JvmStatic external fun nativeStatus(): String

    // M4 S1 — core_api 2 only. Declaring them is safe with an api-1 library:
    // JNI resolves a native method lazily at its first call, so the class
    // loads and the five api-1 calls work. NEVER call these directly; use the
    // guarded [refresh] / [takeCredential], which refuse on core_api < 2.
    /// FoxRefresh(req) → Status JSON. Request may carry a credential: never log it.
    @JvmStatic external fun nativeRefresh(requestJson: String): String
    /// FoxTakeCredential() → the ONLY reply that contains a secret
    /// (`refresh_token`): never log it, never put it in an error string.
    @JvmStatic external fun nativeTakeCredential(): String

    /// CORE-API-2 rev 2.1 §9.6 FoxAckCredential(req) → Ack reply (no secret).
    /// Absent from 2.0/api-1 libraries: JNI resolves it lazily, so declaring
    /// it is safe; NEVER call it directly — use the guarded [ackCredential].
    @JvmStatic external fun nativeAckCredential(requestJson: String): String

    /// Guarded FoxRefresh: throws IllegalStateException("E_UNSUPPORTED: …") on
    /// an api-1 core without touching the JNI symbol.
    fun refresh(requestJson: String): String {
        FoxBundledCore.guardianCallProblem(loadedPath != null, loadedApi, "refresh")?.let { throw IllegalStateException(it) }
        return nativeRefresh(requestJson)
    }

    /// Guarded FoxTakeCredential (see [refresh]).
    fun takeCredential(): String {
        FoxBundledCore.guardianCallProblem(loadedPath != null, loadedApi, "take-credential")?.let { throw IllegalStateException(it) }
        return nativeTakeCredential()
    }

    /// Guarded FoxAckCredential: refuses on core_api < 2 and, without touching
    /// the possibly absent symbol, on a core whose own Status does not list
    /// capability credential_ack (a 2.0 core).
    fun ackCredential(requestJson: String): String {
        FoxBundledCore.guardianCallProblem(loadedPath != null, loadedApi, "ack-credential")?.let { throw IllegalStateException(it) }
        val st = FoxCoreStatus.parse(nativeStatus())
        if (st?.supportsCredentialAck != true) throw IllegalStateException("${FoxFailurePolicy.E_UNSUPPORTED}: ack-credential needs core capability ${FoxCoreStatus.CAP_CREDENTIAL_ACK}")
        return nativeAckCredential(requestJson)
    }

    // M4.6.1 — CORE-API-2 rev 2.2 §10 / rev 2.3 DRAFT §11. Absent from the
    // pinned release core (rev 2.1): JNI resolves lazily, so declaring them
    // is safe; NEVER call them directly — use the guarded wrappers, which
    // refuse unless the loaded core's own Status lists the capabilities.
    /// FoxExchangeSession(req) → Exchange reply (no secret). The request holds the session token: never log it.
    @JvmStatic external fun nativeExchangeSession(requestJson: String): String
    /// FoxEndSession(req) → End reply (no secret). The request holds the session token.
    @JvmStatic external fun nativeEndSession(requestJson: String): String

    private fun signInProblem(op: String): String? {
        FoxBundledCore.guardianCallProblem(loadedPath != null, loadedApi, op)?.let { return it }
        val st = FoxCoreStatus.parse(nativeStatus())
        if (st?.supportsBrowserSignIn != true) return "${FoxFailurePolicy.E_UNSUPPORTED}: $op needs core capabilities ${FoxCoreStatus.CAP_SESSION_EXCHANGE}+${FoxCoreStatus.CAP_SESSION_END}"
        if (st.running) return "${FoxFailurePolicy.E_STATE}: a Fox session is running"
        return null
    }

    /// Guarded FoxExchangeSession.
    fun exchangeSession(requestJson: String): String {
        signInProblem("exchange-session")?.let { throw IllegalStateException(it) }
        return nativeExchangeSession(requestJson)
    }

    /// Guarded FoxEndSession.
    fun endSession(requestJson: String): String {
        signInProblem("end-session")?.let { throw IllegalStateException(it) }
        return nativeEndSession(requestJson)
    }
}
