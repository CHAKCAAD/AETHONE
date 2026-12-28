package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.io.InputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/// HOST smoke test of the real JNI shim + Go runtime of libfoxcore, built for
/// the build machine (linux, `go build -tags foxjni -buildmode=c-shared`) and
/// loaded into this JVM through [FoxNative.loadForHostTest] — the same Kotlin
/// declarations the :fox process uses. It proves the JNI symbol names,
/// string marshalling and the SOCKS listener; it does NOT prove Android
/// (bionic, SELinux, app-data dlopen) — that is the device PoC.
///
/// Skipped (JUnit Assume, reported as SKIPPED, never failed) unless
/// -Dfox.hostlib=/abs/path/libfoxcore-host.so names an existing file. CI's
/// Gradle unit-test run does not provide it; Gradle forwards it from
/// `-Pfox.hostlib=…` (android/app/build.gradle.kts) when given.
class FoxNativeHostSmokeTest {
    companion object {
        /// The host library, or a JUnit assumption failure (= skip).
        fun hostLibOrSkip(): File {
            val lib = System.getProperty("fox.hostlib")?.trim()
            assumeTrue("fox.hostlib not set", !lib.isNullOrEmpty())
            val f = File(lib!!)
            assumeTrue("fox.hostlib does not exist: $lib", f.isFile)
            return f
        }
    }

    private fun readN(ins: InputStream, n: Int) = ByteArray(n).also { b ->
        var o = 0
        while (o < n) { val r = ins.read(b, o, n - o); check(r >= 0) { "eof" }; o += r }
    }

    @Test fun jniRoundTrip() {
        FoxNative.loadForHostTest(hostLibOrSkip())
        assertTrue("core_api in ${FoxBundledCore.SUPPORTED_CORE_APIS}", FoxNative.nativeApiLevel() in FoxBundledCore.SUPPORTED_CORE_APIS)
        assertTrue(FoxNative.nativeVersion().isNotEmpty())

        val echo = ServerSocket(0, 50, java.net.InetAddress.getByName("127.0.0.1"))
        thread(isDaemon = true) {
            while (true) {
                val c = try { echo.accept() } catch (_: Exception) { break }
                thread(isDaemon = true) { c.use { it.getInputStream().copyTo(it.getOutputStream()) } }
            }
        }

        val s = FoxSession.create(port = 0)
        val st = MiniJson.parse(FoxNative.nativeStart(s.configJson())) as Map<*, *>
        assertEquals(true, st["ok"])
        assertEquals("running", st["state"])
        assertEquals(true, st["tcp_only"])
        assertTrue("credentials must not be echoed", !FoxNative.nativeStatus().contains(s.password))
        val port = (st["listen"] as String).substringAfterLast(':').toInt()

        fun sock() = Socket().apply { soTimeout = 5000; connect(InetSocketAddress("127.0.0.1", port), 2000) }
        fun auth(k: Socket) {
            k.getOutputStream().write(byteArrayOf(5, 1, 2))
            assertEquals(2, readN(k.getInputStream(), 2)[1].toInt())
            val u = s.username.toByteArray(); val p = s.password.toByteArray()
            k.getOutputStream().write(byteArrayOf(1, u.size.toByte()) + u + byteArrayOf(p.size.toByte()) + p)
            assertEquals(0, readN(k.getInputStream(), 2)[1].toInt())
        }
        sock().use { k -> // no-auth refused
            k.getOutputStream().write(byteArrayOf(5, 1, 0))
            assertEquals(0xFF, readN(k.getInputStream(), 2)[1].toInt() and 0xFF)
        }
        sock().use { k -> // UDP ASSOCIATE rejected
            auth(k)
            k.getOutputStream().write(byteArrayOf(5, 3, 0, 1, 0, 0, 0, 0, 0, 0))
            assertEquals(7, readN(k.getInputStream(), 10)[1].toInt())
        }
        sock().use { k -> // CONNECT + echo
            auth(k)
            val ep = echo.localPort
            k.getOutputStream().write(byteArrayOf(5, 1, 0, 1, 127, 0, 0, 1, (ep shr 8).toByte(), ep.toByte()))
            assertEquals(0, readN(k.getInputStream(), 10)[1].toInt())
            k.getOutputStream().write("fox-jni".toByteArray())
            assertEquals("fox-jni", String(readN(k.getInputStream(), 7)))
        }
        val stop = MiniJson.parse(FoxNative.nativeStop()) as Map<*, *>
        assertEquals("stopped", stop["state"])
        echo.close()
    }

    /// M4 S1–S2 on a host core_api-2 build: the new JNI symbols resolve and
    /// refuse cleanly without a guardian session (no network needed).
    @Test fun api2EntryPointsWithoutGuardianSession() {
        FoxNative.loadForHostTest(hostLibOrSkip())
        assumeTrue("host core is core_api ${FoxNative.loadedApi}", FoxBundledCore.guardianCapable(FoxNative.loadedApi))
        FoxNative.nativeStop()
        val take = FoxTakenCredential.parse(FoxNative.takeCredential())
        assertTrue(!take.ok && take.error!!.startsWith("E_STATE"))
        val r = FoxCoreStatus.parse(FoxNative.refresh(FoxRefreshRequest(renew = true).toJson()))!!
        assertEquals(false, r.ok)
        assertEquals("E_STATE", r.errorCode)
        val bad = FoxCoreStatus.parse(FoxNative.refresh("{\"nope\":true}"))!!
        assertEquals("E_CONFIG", bad.errorCode)
    }
}
