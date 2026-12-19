package com.chakcaad.aethone.fox

import java.nio.ByteBuffer
import java.nio.ByteOrder

/// Builds minimal synthetic ELF shared objects for tests (header + program
/// headers + optional dynamic section + payload). Not loadable — only what
/// [FoxElf] inspects.
object FoxTestElf {
    fun build(
        machine: Int = FoxElf.EM_AARCH64,
        is64: Boolean = true,
        align: Long = 16384,
        loads: Int = 2,
        type: Int = 3,
        textRel: Boolean = false,
        interp: Boolean = false,
        payload: ByteArray = ByteArray(0),
        magic: Boolean = true,
    ): ByteArray {
        val ehsize = if (is64) 64 else 52
        val phent = if (is64) 56 else 32
        val dynEnt = if (is64) 16 else 8
        val phnum = loads + 1 + (if (interp) 1 else 0)
        val phoff = ehsize.toLong()
        val dynOff = phoff + phnum * phent
        val dynEntries = if (textRel) listOf(22L to 0L, 0L to 0L) else listOf(30L to 0L, 0L to 0L)
        val dynSize = dynEntries.size * dynEnt
        val payloadOff = dynOff + dynSize
        val total = (payloadOff + payload.size).toInt()
        val b = ByteBuffer.allocate(total).order(ByteOrder.LITTLE_ENDIAN)
        if (magic) b.put(byteArrayOf(0x7f, 'E'.code.toByte(), 'L'.code.toByte(), 'F'.code.toByte())) else b.put(byteArrayOf(1, 2, 3, 4))
        b.put((if (is64) 2 else 1).toByte()); b.put(1); b.put(1)
        b.position(16)
        b.putShort(type.toShort()); b.putShort(machine.toShort()); b.putInt(1)
        if (is64) {
            b.putLong(0); b.putLong(phoff); b.putLong(0); b.putInt(0)
            b.putShort(ehsize.toShort()); b.putShort(phent.toShort()); b.putShort(phnum.toShort())
            b.putShort(0); b.putShort(0); b.putShort(0)
        } else {
            b.putInt(0); b.putInt(phoff.toInt()); b.putInt(0); b.putInt(0)
            b.putShort(ehsize.toShort()); b.putShort(phent.toShort()); b.putShort(phnum.toShort())
            b.putShort(0); b.putShort(0); b.putShort(0)
        }
        fun ph(ptype: Int, off: Long, filesz: Long, al: Long) {
            if (is64) {
                b.putInt(ptype); b.putInt(5); b.putLong(off); b.putLong(off); b.putLong(off); b.putLong(filesz); b.putLong(filesz); b.putLong(al)
            } else {
                b.putInt(ptype); b.putInt(off.toInt()); b.putInt(off.toInt()); b.putInt(off.toInt()); b.putInt(filesz.toInt()); b.putInt(filesz.toInt()); b.putInt(5); b.putInt(al.toInt())
            }
        }
        b.position(phoff.toInt())
        if (interp) ph(3, payloadOff, 0, 1)
        for (i in 0 until loads) ph(1, 0, total.toLong(), align)
        ph(2, dynOff, dynSize.toLong(), 8)
        b.position(dynOff.toInt())
        for ((t, v) in dynEntries) {
            if (is64) { b.putLong(t); b.putLong(v) } else { b.putInt(t.toInt()); b.putInt(v.toInt()) }
        }
        b.position(payloadOff.toInt())
        b.put(payload)
        return b.array()
    }

    /// A valid arm64 core whose bytes (and hash) depend on [tag].
    fun core(tag: String, machine: Int = FoxElf.EM_AARCH64, is64: Boolean = true) =
        build(machine = machine, is64 = is64, payload = tag.toByteArray())
}
