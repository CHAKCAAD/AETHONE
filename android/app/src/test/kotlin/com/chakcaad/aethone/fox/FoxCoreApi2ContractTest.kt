package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.lang.reflect.Modifier

/// M4 S1 — core_api 2 contract on the Kotlin side (docs CORE-API-2 §1–§2):
/// api {1,2} accepted, the two new JNI entry points are declared with the
/// exact jni.c signatures, and api-2-only calls are refused on an api-1 core
/// WITHOUT touching the (absent) native symbol.
class FoxCoreApi2ContractTest {
    @Test fun supportedLevels() {
        assertEquals(setOf(1, 2), FoxBundledCore.SUPPORTED_CORE_APIS)
        assertTrue("the pinned bundle is a supported level", FoxBundledCore.EXPECTED_CORE_API in FoxBundledCore.SUPPORTED_CORE_APIS)
        assertFalse(FoxBundledCore.guardianCapable(1))
        assertTrue(FoxBundledCore.guardianCapable(2))
        assertFalse("unknown future level is not assumed capable", FoxBundledCore.guardianCapable(3))
        assertFalse(FoxBundledCore.guardianCapable(0))
    }

    @Test fun jniDeclarationsMatchJniC() {
        // jni.c: Java_com_chakcaad_aethone_fox_FoxNative_nativeRefresh(JNIEnv*, jclass, jstring) -> jstring
        //        Java_com_chakcaad_aethone_fox_FoxNative_nativeTakeCredential(JNIEnv*, jclass) -> jstring
        val c = FoxNative::class.java
        assertEquals("com.chakcaad.aethone.fox.FoxNative", c.name)
        val refresh = c.getDeclaredMethod("nativeRefresh", String::class.java)
        val take = c.getDeclaredMethod("nativeTakeCredential")
        for (m in listOf(refresh, take)) {
            assertTrue("${m.name} native", Modifier.isNative(m.modifiers))
            assertTrue("${m.name} static (jclass)", Modifier.isStatic(m.modifiers))
            assertEquals(String::class.java, m.returnType)
        }
        // the api-1 surface is unchanged
        for (n in listOf("nativeVersion", "nativeApiLevel", "nativeStop", "nativeStatus")) assertTrue(Modifier.isNative(c.getDeclaredMethod(n).modifiers))
        assertTrue(Modifier.isNative(c.getDeclaredMethod("nativeStart", String::class.java).modifiers))
    }

    @Test fun guardianCallsRefusedUnlessLoadedApi2() {
        assertTrue(FoxBundledCore.guardianCallProblem(false, 2, "refresh")!!.startsWith(FoxFailurePolicy.E_IPC))
        val p = FoxBundledCore.guardianCallProblem(true, 1, "refresh")!!
        assertTrue(p, p.startsWith(FoxFailurePolicy.E_UNSUPPORTED))
        assertTrue(p.contains("core_api 1"))
        assertFalse("an unsupported call is a usage refusal, never a load failure / hold", FoxFailurePolicy.classify(p, false, null)?.countsTowardHold ?: false)
        assertTrue(FoxBundledCore.guardianCallProblem(true, 0, "take-credential")!!.startsWith(FoxFailurePolicy.E_UNSUPPORTED))
        assertNull(FoxBundledCore.guardianCallProblem(true, 2, "refresh"))
        assertEquals("an unsupported core_api at LOAD is a deterministic load failure", FoxFailure.LOAD_FAILED,
            FoxFailurePolicy.classify(FoxBundledCore.contractProblem(7, "x", null), false, null))
    }

    /// No library is loaded in this JVM (unless the host smoke test ran with
    /// an api-2 host lib): the guarded wrappers must throw the coded refusal,
    /// never UnsatisfiedLinkError.
    @Test fun guardedWrappersNeverReachJniOnApi1() {
        assumeTrue("skipped: an api-2 host core is loaded in this JVM", !FoxBundledCore.guardianCapable(FoxNative.loadedApi) || FoxNative.loadedPath == null)
        for (call in listOf<() -> String>({ FoxNative.refresh("{\"renew\":true}") }, { FoxNative.takeCredential() })) {
            try {
                call()
                fail("must refuse")
            } catch (e: IllegalStateException) {
                val m = e.message ?: ""
                assertTrue(m, m.startsWith(FoxFailurePolicy.E_IPC) || m.startsWith(FoxFailurePolicy.E_UNSUPPORTED))
            } catch (e: UnsatisfiedLinkError) {
                fail("JNI symbol touched: $e")
            }
        }
    }
}
