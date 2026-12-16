package com.chakcaad.aethone.fox

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile

/// Minimal, bounds-checked ELF inspector for a downloaded core (pure JVM).
///
/// It is NOT the trust control (the signed manifest + SHA-256 is); it refuses
/// files the Android linker would refuse or that do not match this device:
///  * ELF magic, little-endian, version 1, ET_DYN (shared object), no PT_INTERP;
///  * class + e_machine match the ABI the artifact was signed for
///    ([AbiMismatch] — the install is refused, nothing is recorded);
///  * every PT_LOAD is power-of-two aligned and `p_align >= minAlign`
///    (16 KB page devices, Android 15+), and lies inside the file;
///  * no text relocations (DT_TEXTREL or DF_TEXTREL in DT_FLAGS) — bionic
///    refuses them for targetSdk >= 23.
/// Any structural problem is [Malformed] (the policy quarantines it).
object FoxElf {
    open class ElfException(msg: String) : IOException(msg)
    class Malformed(msg: String) : ElfException(msg)
    class AbiMismatch(msg: String) : ElfException(msg)

    data class Expect(val machine: Int, val is64: Boolean)

    const val EM_386 = 3
    const val EM_ARM = 40
    const val EM_X86_64 = 62
    const val EM_AARCH64 = 183

    /// x86 is known to the inspector (evaluation builds) but NOT to the
    /// manifest ABI allow-list, so it can never be installed.
    val ABI: Map<String, Expect> = mapOf(
        "arm64-v8a" to Expect(EM_AARCH64, true),
        "armeabi-v7a" to Expect(EM_ARM, false),
        "x86_64" to Expect(EM_X86_64, true),
        "x86" to Expect(EM_386, false),
    )

    data class Info(
        val is64: Boolean,
        val machine: Int,
        val type: Int,
        val loadSegments: Int,
        val minLoadAlign: Long,
        val textRel: Boolean,
    )

    private const val PT_LOAD = 1
    private const val PT_DYNAMIC = 2
    private const val PT_INTERP = 3
    private const val DT_NULL = 0L
    private const val DT_TEXTREL = 22L
    private const val DT_FLAGS = 30L
    private const val DF_TEXTREL = 0x4L
    private const val MAX_PHNUM = 64
    private const val MAX_DYNAMIC_BYTES = 1L shl 20

    private class Reader(private val raf: RandomAccessFile, val size: Long) {
        fun bytes(off: Long, n: Int): ByteArray {
            if (off < 0 || n < 0 || off + n > size) throw Malformed("read out of bounds @$off+$n")
            val b = ByteArray(n)
            raf.seek(off)
            raf.readFully(b)
            return b
        }
    }

    private fun u16(b: ByteArray, o: Int) = (b[o].toInt() and 0xff) or ((b[o + 1].toInt() and 0xff) shl 8)
    private fun u32(b: ByteArray, o: Int): Long = (u16(b, o).toLong()) or (u16(b, o + 2).toLong() shl 16)
    private fun u64(b: ByteArray, o: Int): Long {
        val hi = u32(b, o + 4)
        if (hi and 0x80000000L != 0L) throw Malformed("64-bit value too large")
        return u32(b, o) or (hi shl 32)
    }
    private fun u64raw(b: ByteArray, o: Int): Long = u32(b, o) or (u32(b, o + 4) shl 32)

    /// Inspects [f] and checks it against [abi]. Throws [AbiMismatch] or [Malformed].
    fun check(f: File, abi: String, minAlign: Long = 16384): Info {
        val want = ABI[abi] ?: throw AbiMismatch("unknown abi $abi")
        val info = inspect(f)
        if (info.is64 != want.is64 || info.machine != want.machine) {
            throw AbiMismatch("ELF machine ${info.machine}/${if (info.is64) 64 else 32}-bit is not $abi")
        }
        if (info.minLoadAlign < minAlign) throw Malformed("PT_LOAD alignment ${info.minLoadAlign} < $minAlign")
        if (info.textRel) throw Malformed("text relocations")
        return info
    }

    fun inspect(f: File): Info {
        val size = f.length()
        if (size < 52) throw Malformed("too small for an ELF header")
        RandomAccessFile(f, "r").use { raf ->
            val r = Reader(raf, size)
            val id = r.bytes(0, 16)
            if (id[0] != 0x7f.toByte() || id[1] != 'E'.code.toByte() || id[2] != 'L'.code.toByte() || id[3] != 'F'.code.toByte()) {
                throw Malformed("not an ELF file")
            }
            val is64 = when (id[4].toInt()) {
                1 -> false
                2 -> true
                else -> throw Malformed("bad EI_CLASS")
            }
            if (id[5].toInt() != 1) throw Malformed("not little-endian")
            if (id[6].toInt() != 1) throw Malformed("bad EI_VERSION")
            val hdr = r.bytes(0, if (is64) 64 else 52)
            val type = u16(hdr, 16)
            val machine = u16(hdr, 18)
            if (type != 3) throw Malformed("not ET_DYN (type $type)")
            val phoff: Long
            val phentsize: Int
            val phnum: Int
            if (is64) {
                phoff = u64(hdr, 32); phentsize = u16(hdr, 54); phnum = u16(hdr, 56)
            } else {
                phoff = u32(hdr, 28); phentsize = u16(hdr, 42); phnum = u16(hdr, 44)
            }
            val wantEnt = if (is64) 56 else 32
            if (phentsize != wantEnt) throw Malformed("e_phentsize $phentsize")
            if (phnum < 1 || phnum > MAX_PHNUM) throw Malformed("e_phnum $phnum")
            val ph = r.bytes(phoff, phnum * phentsize)
            var loads = 0
            var minAlign = Long.MAX_VALUE
            var dynOff = -1L
            var dynSize = 0L
            for (i in 0 until phnum) {
                val o = i * phentsize
                val pType = u32(ph, o).toInt()
                val pOffset: Long
                val pFilesz: Long
                val pAlign: Long
                if (is64) {
                    pOffset = u64(ph, o + 8); pFilesz = u64(ph, o + 32); pAlign = u64(ph, o + 48)
                } else {
                    pOffset = u32(ph, o + 4); pFilesz = u32(ph, o + 16); pAlign = u32(ph, o + 28)
                }
                when (pType) {
                    PT_INTERP -> throw Malformed("PT_INTERP in a shared library")
                    PT_LOAD -> {
                        loads++
                        if (pAlign <= 0 || pAlign and (pAlign - 1) != 0L) throw Malformed("PT_LOAD align $pAlign not a power of two")
                        if (pOffset + pFilesz > size || pOffset + pFilesz < pOffset) throw Malformed("PT_LOAD outside the file")
                        minAlign = minOf(minAlign, pAlign)
                    }
                    PT_DYNAMIC -> {
                        dynOff = pOffset; dynSize = pFilesz
                    }
                }
            }
            if (loads == 0) throw Malformed("no PT_LOAD")
            var textRel = false
            if (dynOff >= 0) {
                if (dynSize > MAX_DYNAMIC_BYTES) throw Malformed("PT_DYNAMIC too large")
                val ent = if (is64) 16 else 8
                val dyn = r.bytes(dynOff, (dynSize - dynSize % ent).toInt())
                var o = 0
                while (o + ent <= dyn.size) {
                    val tag = if (is64) u64raw(dyn, o) else u32(dyn, o)
                    val v = if (is64) u64raw(dyn, o + 8) else u32(dyn, o + 4)
                    if (tag == DT_NULL) break
                    if (tag == DT_TEXTREL || (tag == DT_FLAGS && v and DF_TEXTREL != 0L)) textRel = true
                    o += ent
                }
            }
            return Info(is64, machine, type, loads, minAlign, textRel)
        }
    }
}
