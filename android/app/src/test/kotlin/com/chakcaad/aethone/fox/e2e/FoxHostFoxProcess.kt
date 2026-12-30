package com.chakcaad.aethone.fox.e2e

import com.chakcaad.aethone.fox.FoxBundledCore
import com.chakcaad.aethone.fox.FoxConfigRules
import com.chakcaad.aethone.fox.FoxCoreBuildPin
import com.chakcaad.aethone.fox.FoxCoreStatus
import com.chakcaad.aethone.fox.FoxEndSessionRequest
import com.chakcaad.aethone.fox.FoxExchangeRequest
import com.chakcaad.aethone.fox.FoxNative
import com.chakcaad.aethone.fox.FoxRedact
import com.chakcaad.aethone.shield.MiniJson
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.io.PrintStream
import kotlin.concurrent.thread

/// M4.6.2 HOST mock end-to-end — the ":fox" side, as a SEPARATE JVM PROCESS.
///
/// What it is: the stand-in for FoxCoreService in the :fox process. It loads
/// the real libfoxcore (a host linux build of the same AETHONE-fox-core source
/// commit, `-tags foxjni,foxharness`) through the SAME Kotlin [FoxNative]
/// declarations, runs the SAME load contract as FoxCoreService.load
/// ([FoxBundledCore.contractProblem] with the build-time [FoxCoreBuildPin],
/// debuggable = true like a debug APK), the SAME :fox-side request shape checks
/// ([FoxExchangeRequest.problem], [FoxEndSessionRequest.problem],
/// [FoxConfigRules.startProblem]) and the SAME guarded JNI wrappers.
///
/// What it replaces: Binder/Messenger (here: one JSON line per request on
/// stdin/stdout) and the Android Service lifecycle. Killing this process is a
/// REAL process death of the Go runtime and of every in-memory credential —
/// the property the :fox crash rows need.
///
/// Requests are handled one at a time on the main thread, like FoxCoreService's
/// HandlerThread. A request with `"race":true` runs on its own thread: only the
/// core-level race rows (Stop / Start while an exchange is in flight) use it,
/// and they are labelled as core-level semantics, not app-link semantics.
object FoxHostFoxProcess {
    private val out: PrintStream = System.out

    private fun reply(id: Long, ok: Boolean, json: String?, error: String?) {
        val line = MiniJson.write(linkedMapOf<String, Any?>("id" to id, "ok" to ok, "json" to json, "error" to error))
        synchronized(out) { out.println(line); out.flush() }
    }

    private fun load(): String {
        val lib = File(System.getProperty("fox.hostlib") ?: error("E_NO_CORE: fox.hostlib not set"))
        FoxNative.loadForHostTest(lib)
        val version = FoxNative.nativeVersion()
        val api = FoxNative.nativeApiLevel()
        val caps = if (api >= FoxBundledCore.GUARDIAN_MIN_API) FoxCoreStatus.parse(FoxNative.nativeStatus())?.capabilities else null
        // Same call as FoxCoreService.load in a debuggable (debug APK) process.
        FoxBundledCore.contractProblem(api, version, caps, allowHarness = true, pin = FoxCoreBuildPin.PIN, debuggable = true)
            ?.let { throw IllegalStateException(it) }
        FoxNative.onContractAccepted(api)
        return MiniJson.write(linkedMapOf("version" to version, "api" to api.toLong(), "capabilities" to caps,
            "core_channel" to FoxCoreBuildPin.PIN.channel, "core_source" to FoxCoreBuildPin.PIN.sourceCommit, "pid" to ProcessHandleCompat.pid()))
    }

    private fun handle(op: String, req: String?): String? = when (op) {
        "load" -> load()
        "status" -> FoxNative.nativeStatus()
        "exchange" -> {
            val m = MiniJson.parse(req ?: "", 3) as? Map<*, *> ?: throw IllegalStateException("E_CONFIG: exchange request not an object")
            FoxExchangeRequest.problem(m)?.let { throw IllegalStateException("E_CONFIG: $it") }
            FoxNative.exchangeSession(req!!)
        }
        "end" -> {
            val m = MiniJson.parse(req ?: "", 3) as? Map<*, *> ?: throw IllegalStateException("E_CONFIG: end request not an object")
            FoxEndSessionRequest.problem(m)?.let { throw IllegalStateException("E_CONFIG: $it") }
            FoxNative.endSession(req!!)
        }
        "take" -> FoxNative.takeCredential()
        "ack" -> FoxNative.ackCredential(req ?: "")
        "start" -> {
            val m = MiniJson.parse(req ?: "", 4) as? Map<*, *> ?: throw IllegalStateException("E_CONFIG: start config not an object")
            FoxConfigRules.startProblem(m)?.let { throw IllegalStateException("E_CONFIG: $it") }
            FoxNative.nativeStart(req!!)
        }
        "stop" -> FoxNative.nativeStop()
        "exit" -> { System.exit(0); null }
        else -> throw IllegalStateException("E_IPC: unknown op $op")
    }

    private fun serve(id: Long, op: String, req: String?) {
        try {
            val s = handle(op, req)
            if (s == null) reply(id, false, null, "E_IPC: core returned no reply") else reply(id, true, s, null)
        } catch (t: Throwable) {
            // like FoxCoreService.fail: never quote a request; scrub credential-shaped JSON
            reply(id, false, null, FoxRedact.json(t.message) ?: t.javaClass.simpleName)
        }
    }

    @JvmStatic
    fun main(args: Array<String>) {
        val inp = BufferedReader(InputStreamReader(System.`in`))
        while (true) {
            val line = inp.readLine() ?: break
            val m = try { MiniJson.parse(line, 2) as? Map<*, *> } catch (_: Exception) { null } ?: continue
            val id = (m["id"] as? Long) ?: continue
            val op = m["op"] as? String ?: continue
            val req = m["req"] as? String
            if (m["race"] == true) thread(isDaemon = true) { serve(id, op, req) } else serve(id, op, req)
        }
        System.exit(0)
    }
}

/// pid of this process without java.lang.ProcessHandle (not in android.jar).
object ProcessHandleCompat {
    fun pid(): Long = try { File("/proc/self").canonicalFile.name.toLong() } catch (_: Exception) { -1L }
}
