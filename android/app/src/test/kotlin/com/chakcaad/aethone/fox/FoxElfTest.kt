package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class FoxElfTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun file(b: ByteArray) = tmp.newFile().apply { writeBytes(b) }

    private inline fun <reified T : Throwable> expect(block: () -> Unit) {
        try {
            block()
        } catch (t: Throwable) {
            assertTrue("expected ${T::class.simpleName}, got $t", t is T)
            return
        }
        throw AssertionError("expected ${T::class.simpleName}")
    }

    @Test fun validForEachAbi() {
        val i = FoxElf.check(file(FoxTestElf.build()), "arm64-v8a")
        assertTrue(i.is64); assertEquals(2, i.loadSegments); assertEquals(16384L, i.minLoadAlign); assertFalse(i.textRel)
        FoxElf.check(file(FoxTestElf.build(machine = FoxElf.EM_ARM, is64 = false)), "armeabi-v7a")
        FoxElf.check(file(FoxTestElf.build(machine = FoxElf.EM_X86_64)), "x86_64")
        FoxElf.check(file(FoxTestElf.build(machine = FoxElf.EM_386, is64 = false)), "x86")
    }

    @Test fun abiMismatchIsItsOwnClass() {
        expect<FoxElf.AbiMismatch> { FoxElf.check(file(FoxTestElf.build(machine = FoxElf.EM_X86_64)), "arm64-v8a") }
        // right machine, wrong class
        expect<FoxElf.AbiMismatch> { FoxElf.check(file(FoxTestElf.build(machine = FoxElf.EM_AARCH64, is64 = false)), "arm64-v8a") }
        expect<FoxElf.AbiMismatch> { FoxElf.check(file(FoxTestElf.build()), "mips") }
    }

    @Test fun fourKAlignmentRefused() {
        expect<FoxElf.Malformed> { FoxElf.check(file(FoxTestElf.build(align = 4096)), "arm64-v8a") }
    }

    @Test fun nonPowerOfTwoAlignmentRefused() {
        expect<FoxElf.Malformed> { FoxElf.check(file(FoxTestElf.build(align = 24576)), "arm64-v8a") }
    }

    @Test fun textRelocationsRefused() {
        expect<FoxElf.Malformed> { FoxElf.check(file(FoxTestElf.build(textRel = true)), "arm64-v8a") }
    }

    @Test fun interpreterRefused() {
        expect<FoxElf.Malformed> { FoxElf.check(file(FoxTestElf.build(interp = true)), "arm64-v8a") }
    }

    @Test fun executableTypeRefused() {
        expect<FoxElf.Malformed> { FoxElf.check(file(FoxTestElf.build(type = 2)), "arm64-v8a") }
    }

    @Test fun notElfTruncatedAndNoLoadRefused() {
        expect<FoxElf.Malformed> { FoxElf.check(file(FoxTestElf.build(magic = false)), "arm64-v8a") }
        expect<FoxElf.Malformed> { FoxElf.check(file(FoxTestElf.build().copyOf(100)), "arm64-v8a") }
        expect<FoxElf.Malformed> { FoxElf.check(file(ByteArray(10)), "arm64-v8a") }
        expect<FoxElf.Malformed> { FoxElf.check(file(FoxTestElf.build(loads = 0)), "arm64-v8a") }
    }

    @Test fun hugePhnumRefused() {
        val b = FoxTestElf.build()
        b[56] = 0xff.toByte(); b[57] = 0x7f // e_phnum = 32767
        expect<FoxElf.Malformed> { FoxElf.check(file(b), "arm64-v8a") }
    }

    /// Real NDK-built cores (AETHONE-fox-core dist/), when -Dfox.dist is given.
    @Test fun realNdkCoresPass() {
        val dist = System.getProperty("fox.dist")
        assumeTrue("set -Dfox.dist=<AETHONE-fox-core/dist>", dist != null)
        for (abi in listOf("arm64-v8a", "armeabi-v7a", "x86_64", "x86")) {
            val f = File(dist, "$abi/libfoxcore.so")
            if (!f.exists()) continue
            val i = FoxElf.check(f, abi)
            assertTrue("$abi align", i.minLoadAlign >= 16384)
            // and every other ABI must be refused for these bytes
            for (other in FoxElf.ABI.keys - abi) {
                val e = runCatching { FoxElf.check(f, other) }.exceptionOrNull()
                assertTrue("$abi bytes accepted as $other", e is FoxElf.AbiMismatch)
            }
        }
    }
}
