#!/usr/bin/env python3
"""M4.6.2 Fox core packaging gate (channel-aware). Pure Python 3, no Android SDK.

  check_fox_core_apk.py elf <libfoxcore.so> <abi> <release|dev-api2>
  check_fox_core_apk.py apk <apk> <release|debug> <release|dev-api2> <abi> [<abi>...]
  check_fox_core_apk.py selftest

ELF rules (each Fox core, per ABI):
  * ELF class + e_machine match the ABI (arm64-v8a 64/183, armeabi-v7a 32/40, x86_64 64/62);
  * every PT_LOAD has p_align >= 16384 and p_offset % p_align == p_vaddr % p_align
    (16 KB page-size devices, Android 15+);
  * no DT_TEXTREL / DF_TEXTREL, PT_GNU_STACK present and not executable;
  * DT_NEEDED only from {libc.so, libdl.so, liblog.so, libm.so} (bionic system libraries);
  * DT_SONAME == libfoxcore.so;
  * the JNI exports FoxNative needs for the channel are defined in .dynsym:
      release  = rev 2.1 (8 natives); dev-api2 = rev 2.1 + rev 2.2 nativeExchangeSession
      + rev 2.3-draft nativeEndSession (10 natives).

APK rules:
  * exactly one lib/<abi>/libfoxcore.so per requested ABI, none for other ABIs, no other
    libfoxcore* entry; bytes == the channel's lock (android/fox-core.lock or
    android/fox-core.dev-api2.lock) and NEVER the other channel's bytes;
  * an APK of kind "release" must be channel release (the dev-api2 channel is debug-only);
  * the build-time pin compiled into classes*.dex matches the channel: a release-channel APK
    contains NO dev pin marker (dev source commit / dev sha256 / dev version), a dev-api2 APK
    contains the dev source commit (its FoxCoreBuildPin);
  * a STORED (uncompressed) core must start on a 16 KB boundary in the zip; a deflated one
    (useLegacyPackaging) is extracted by the installer, so only the ELF rules apply.

Exit 0 = pass, 1 = fail (each failure printed as ::error::), 2 = usage.
"""
import hashlib
import os
import struct
import sys
import tempfile
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCKS = {
    "release": os.path.join(ROOT, "android", "fox-core.lock"),
    "dev-api2": os.path.join(ROOT, "android", "fox-core.dev-api2.lock"),
}
LOCK_MODE = {"release": "release", "dev-api2": "dev-api2-debug-only"}
ABI_ELF = {"arm64-v8a": (2, 183), "armeabi-v7a": (1, 40), "x86_64": (2, 62)}
NEEDED_OK = {"libc.so", "libdl.so", "liblog.so", "libm.so"}
JNI = "Java_com_chakcaad_aethone_fox_FoxNative_"
REV21 = ["nativeVersion", "nativeApiLevel", "nativeStart", "nativeStop", "nativeStatus",
         "nativeRefresh", "nativeTakeCredential", "nativeAckCredential"]
REQUIRED_JNI = {"release": REV21, "dev-api2": REV21 + ["nativeExchangeSession", "nativeEndSession"]}
PAGE = 16384


def read_lock(channel):
    kv, abis = {}, {}
    with open(LOCKS[channel]) as f:
        for line in f:
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            if "=" in s:
                k, v = s.split("=", 1)
                kv[k] = v
            else:
                p = s.split()
                if len(p) == 4:
                    abis[p[0]] = (p[1], int(p[2]))
    if kv.get("mode") != LOCK_MODE[channel]:
        raise SystemExit("::error::%s is not a '%s' lock" % (LOCKS[channel], LOCK_MODE[channel]))
    return kv, abis


# ------------------------------------------------------------------ ELF -----
class Elf:
    def __init__(self, data):
        self.d = data
        if data[:4] != b"\x7fELF":
            raise ValueError("not ELF")
        self.cls = data[4]
        if data[5] != 1:
            raise ValueError("not little-endian")
        self.is64 = self.cls == 2
        if self.is64:
            (_, self.machine, _, _, self.phoff, self.shoff, _, _, self.phentsize, self.phnum,
             self.shentsize, self.shnum, self.shstrndx) = struct.unpack_from("<HHIQQQIHHHHHH", data, 16)
        else:
            (_, self.machine, _, _, self.phoff, self.shoff, _, _, self.phentsize, self.phnum,
             self.shentsize, self.shnum, self.shstrndx) = struct.unpack_from("<HHIIIIIHHHHHH", data, 16)

    def phdrs(self):
        out = []
        for i in range(self.phnum):
            o = self.phoff + i * self.phentsize
            if self.is64:
                t, fl, off, va, pa, fs, ms, al = struct.unpack_from("<IIQQQQQQ", self.d, o)
            else:
                t, off, va, pa, fs, ms, fl, al = struct.unpack_from("<IIIIIIII", self.d, o)
            out.append(dict(type=t, flags=fl, offset=off, vaddr=va, filesz=fs, align=al))
        return out

    def shdrs(self):
        out = []
        for i in range(self.shnum):
            o = self.shoff + i * self.shentsize
            if self.is64:
                nm, t, fl, ad, off, sz, link, info, al, es = struct.unpack_from("<IIQQQQIIQQ", self.d, o)
            else:
                nm, t, fl, ad, off, sz, link, info, al, es = struct.unpack_from("<IIIIIIIIII", self.d, o)
            out.append(dict(name=nm, type=t, offset=off, size=sz, link=link, entsize=es, addr=ad))
        return out

    def cstr(self, off):
        e = self.d.index(b"\0", off)
        return self.d[off:e].decode("utf-8", "replace")

    def dynamic(self):
        """[(tag, val)] from PT_DYNAMIC."""
        res = []
        for p in self.phdrs():
            if p["type"] == 2:
                step = 16 if self.is64 else 8
                fmt = "<qQ" if self.is64 else "<iI"
                for o in range(p["offset"], p["offset"] + p["filesz"], step):
                    tag, val = struct.unpack_from(fmt, self.d, o)
                    if tag == 0:
                        break
                    res.append((tag, val))
        return res

    def dynstr_off(self):
        sh = self.shdrs()
        for s in sh:
            if s["type"] == 11:  # SHT_DYNSYM
                return sh[s["link"]]["offset"]
        return None

    def dynsyms(self):
        sh = self.shdrs()
        out = {}
        for s in sh:
            if s["type"] != 11:
                continue
            stroff = sh[s["link"]]["offset"]
            es = s["entsize"] or (24 if self.is64 else 16)
            for o in range(s["offset"], s["offset"] + s["size"], es):
                if self.is64:
                    nm, info, other, shndx, val, size = struct.unpack_from("<IBBHQQ", self.d, o)
                else:
                    nm, val, size, info, other, shndx = struct.unpack_from("<IIIBBH", self.d, o)
                if nm:
                    out[self.cstr(stroff + nm)] = dict(defined=shndx != 0, bind=info >> 4, type=info & 0xF)
        return out


def check_elf(data, abi, channel, label):
    errs, info = [], []
    try:
        e = Elf(data)
    except Exception as x:  # noqa: BLE001
        return ["%s: %s" % (label, x)], info
    want = ABI_ELF.get(abi)
    if want is None:
        return ["%s: unknown ABI %s" % (label, abi)], info
    if (e.cls, e.machine) != want:
        errs.append("%s: ELF class/machine %s/%s != %s for %s" % (label, e.cls, e.machine, want, abi))
    loads = [p for p in e.phdrs() if p["type"] == 1]
    if not loads:
        errs.append("%s: no PT_LOAD" % label)
    for p in loads:
        if p["align"] < PAGE:
            errs.append("%s: PT_LOAD align 0x%x < 0x%x (16 KB pages)" % (label, p["align"], PAGE))
        elif p["offset"] % p["align"] != p["vaddr"] % p["align"]:
            errs.append("%s: PT_LOAD offset/vaddr not congruent mod align" % label)
    info.append("PT_LOAD x%d align>=0x%x" % (len(loads), min([p["align"] for p in loads] or [0])))
    stack = [p for p in e.phdrs() if p["type"] == 0x6474E551]
    if not stack:
        errs.append("%s: no PT_GNU_STACK" % label)
    elif stack[0]["flags"] & 1:
        errs.append("%s: executable stack" % label)
    dyn = e.dynamic()
    stroff = e.dynstr_off()
    needed = []
    soname = None
    for tag, val in dyn:
        if tag == 1 and stroff is not None:
            needed.append(e.cstr(stroff + val))
        if tag == 14 and stroff is not None:
            soname = e.cstr(stroff + val)
        if tag == 22:
            errs.append("%s: DT_TEXTREL" % label)
        if tag == 30 and val & 0x4:
            errs.append("%s: DF_TEXTREL" % label)
    bad = [n for n in needed if n not in NEEDED_OK]
    if bad:
        errs.append("%s: DT_NEEDED outside the bionic allow-list: %s" % (label, bad))
    if soname != "libfoxcore.so":
        errs.append("%s: DT_SONAME %r != libfoxcore.so" % (label, soname))
    info.append("DT_NEEDED=%s soname=%s" % (",".join(needed), soname))
    syms = e.dynsyms()
    missing = [n for n in REQUIRED_JNI[channel] if not syms.get(JNI + n, {}).get("defined")]
    if missing:
        errs.append("%s: JNI exports missing for channel %s: %s" % (label, channel, missing))
    jni = sorted(n[len(JNI):] for n, s in syms.items() if n.startswith(JNI) and s["defined"])
    info.append("JNI(%d)=%s" % (len(jni), ",".join(jni)))
    return errs, info


# ------------------------------------------------------------------ APK -----
def zip_data_offset(zf, zi):
    with open(zf.filename, "rb") as f:
        f.seek(zi.header_offset)
        h = f.read(30)
        n, m = struct.unpack_from("<HH", h, 26)
        return zi.header_offset + 30 + n + m


def check_apk(apk, kind, channel, abis):
    errs, info = [], []
    if kind not in ("release", "debug"):
        return ["kind must be release or debug"], info
    if kind == "release" and channel != "release":
        errs.append("a release APK must use the release Fox core channel (dev-api2 is debug-only)")
    _, lock = read_lock(channel)
    other = "dev-api2" if channel == "release" else "release"
    _, olock = read_lock(other)
    other_shas = {v[0] for v in olock.values()}
    zf = zipfile.ZipFile(apk)
    names = zf.namelist()
    fox = [n for n in names if os.path.basename(n).startswith("libfoxcore")]
    for n in fox:
        parts = n.split("/")
        if len(parts) != 3 or parts[0] != "lib" or parts[2] != "libfoxcore.so":
            errs.append("unexpected Fox core entry %s" % n)
            continue
        abi = parts[1]
        if abi not in abis:
            errs.append("APK carries a Fox core for ABI %s that was not requested %s" % (abi, abis))
            continue
        zi = zf.getinfo(n)
        data = zf.read(n)
        sha = hashlib.sha256(data).hexdigest()
        if sha in other_shas:
            errs.append("%s is the %s channel's core in a %s-channel APK" % (n, other, channel))
        if abi not in lock:
            errs.append("ABI %s not in the %s lock" % (abi, channel))
        elif (sha, len(data)) != lock[abi]:
            errs.append("%s sha256 %s (%d B) != %s lock %s (%d B)" % (n, sha, len(data), channel, lock[abi][0], lock[abi][1]))
        if zi.compress_type == zipfile.ZIP_STORED:
            off = zip_data_offset(zf, zi)
            if off % PAGE:
                errs.append("%s stored at zip offset %d, not 16 KB aligned" % (n, off))
            pk = "stored@16K"
        else:
            pk = "deflated(extracted at install)"
        e2, i2 = check_elf(data, abi, channel, n)
        errs += e2
        info.append("%s sha256=%s %s %s" % (n, sha[:16], pk, "; ".join(i2)))
    for abi in abis:
        if "lib/%s/libfoxcore.so" % abi not in names:
            errs.append("lib/%s/libfoxcore.so missing from the APK" % abi)
    # build-time pin compiled into the dex
    dex = b"".join(zf.read(n) for n in names if n.startswith("classes") and n.endswith(".dex"))
    dkv, dlock = read_lock("dev-api2")
    markers = [dkv["source_commit"].encode(), dkv["version"].encode()] + [v[0].encode() for v in dlock.values()]
    found = [m.decode() for m in markers if m in dex]
    if channel == "release" and found:
        errs.append("dev-api2 pin markers in a release-channel APK's dex: %s" % found)
    if channel == "dev-api2" and dkv["source_commit"].encode() not in dex:
        errs.append("dev-api2 APK's dex lacks the dev FoxCoreBuildPin (source commit %s)" % dkv["source_commit"])
    info.append("dex bytes=%d dev-pin-markers=%s" % (len(dex), found or "none"))
    return errs, info


def report(errs, info, what):
    for i in info:
        print("  " + i)
    for e in errs:
        print("::error::" + e)
    print("%s: %s" % (what, "PASS" if not errs else "FAIL (%d)" % len(errs)))
    return 0 if not errs else 1


# --------------------------------------------------------------- selftest ---
def _mk_elf(abi, needed=("libc.so",), align=PAGE, jni=None, textrel=False, soname="libfoxcore.so"):
    """A minimal but structurally real ELF shared object (phdrs, dynamic, dynsym)."""
    cls, mach = ABI_ELF[abi]
    is64 = cls == 2
    names = [JNI + n for n in (jni if jni is not None else REQUIRED_JNI["dev-api2"])]
    strtab = b"\0"
    offs = {}
    for s in list(needed) + [soname] + names:
        offs[s] = len(strtab)
        strtab += s.encode() + b"\0"
    symsz = 24 if is64 else 16
    syms = b"\0" * symsz
    for n in names:
        if is64:
            syms += struct.pack("<IBBHQQ", offs[n], 0x12, 0, 7, 0x1000, 8)
        else:
            syms += struct.pack("<IIIBBH", offs[n], 0x1000, 8, 0x12, 0, 7)
    dyn_entries = [(1, offs[n]) for n in needed] + [(14, offs[soname])] + ([(22, 0)] if textrel else []) + [(0, 0)]
    dyn = b"".join(struct.pack("<qQ" if is64 else "<iI", t, v) for t, v in dyn_entries)
    ehsz = 64 if is64 else 52
    phsz = 56 if is64 else 32
    shsz = 64 if is64 else 40
    phnum = 3
    body_off = ehsz + phnum * phsz
    str_off = body_off
    sym_off = str_off + len(strtab)
    dyn_off = sym_off + len(syms)
    sh_off = dyn_off + len(dyn)
    total = sh_off + 4 * shsz

    def ph(t, fl, off, fs, al):
        if is64:
            return struct.pack("<IIQQQQQQ", t, fl, off, off, off, fs, fs, al)
        return struct.pack("<IIIIIIII", t, off, off, off, fs, fs, fl, al)

    phs = ph(1, 5, 0, total, align) + ph(2, 6, dyn_off, len(dyn), 8) + ph(0x6474E551, 6, 0, 0, 16)

    def sh(t, off, sz, link, es):
        if is64:
            return struct.pack("<IIQQQQIIQQ", 0, t, 0, 0, off, sz, link, 0, 8, es)
        return struct.pack("<IIIIIIIIII", 0, t, 0, 0, off, sz, link, 0, 4, es)

    shs = sh(0, 0, 0, 0, 0) + sh(3, str_off, len(strtab), 0, 0) + sh(11, sym_off, len(syms), 1, symsz) + sh(6, dyn_off, len(dyn), 1, 16 if is64 else 8)
    if is64:
        eh = b"\x7fELF" + bytes([2, 1, 1]) + b"\0" * 9 + struct.pack("<HHIQQQIHHHHHH", 3, mach, 1, 0, ehsz, sh_off, 0, ehsz, phsz, phnum, shsz, 4, 1)
    else:
        eh = b"\x7fELF" + bytes([1, 1, 1]) + b"\0" * 9 + struct.pack("<HHIIIIIHHHHHH", 3, mach, 1, 0, ehsz, sh_off, 0, ehsz, phsz, phnum, shsz, 4, 1)
    return eh + phs + strtab + syms + dyn + shs


def selftest():
    passed = failed = 0

    def expect(cond, what):
        nonlocal passed, failed
        if cond:
            passed += 1
            print("ok   " + what)
        else:
            failed += 1
            print("FAIL " + what)

    for abi in ABI_ELF:
        e, _ = check_elf(_mk_elf(abi), abi, "dev-api2", abi)
        expect(not e, "good %s ELF passes (dev-api2)" % abi)
    expect(bool(check_elf(_mk_elf("arm64-v8a"), "x86_64", "dev-api2", "x")[0]), "arm64 ELF refused as x86_64")
    expect(bool(check_elf(_mk_elf("arm64-v8a", align=4096), "arm64-v8a", "dev-api2", "x")[0]), "4 KB PT_LOAD align refused")
    expect(bool(check_elf(_mk_elf("arm64-v8a", needed=("libc.so", "libc++_shared.so")), "arm64-v8a", "dev-api2", "x")[0]), "non-bionic DT_NEEDED refused")
    expect(bool(check_elf(_mk_elf("arm64-v8a", textrel=True), "arm64-v8a", "dev-api2", "x")[0]), "DT_TEXTREL refused")
    expect(bool(check_elf(_mk_elf("arm64-v8a", soname="libother.so"), "arm64-v8a", "dev-api2", "x")[0]), "wrong SONAME refused")
    expect(bool(check_elf(_mk_elf("arm64-v8a", jni=REV21), "arm64-v8a", "dev-api2", "x")[0]), "rev 2.1 core (no exchange/end JNI) refused for dev-api2")
    expect(not check_elf(_mk_elf("arm64-v8a", jni=REV21), "arm64-v8a", "release", "x")[0], "rev 2.1 exports suffice for the release channel")
    # APK level: the lock bytes are real 11 MB files; check the rules with stand-ins by
    # pointing the locks at temporary files.
    tmp = tempfile.mkdtemp()
    dev_so = _mk_elf("arm64-v8a")
    rel_so = _mk_elf("arm64-v8a", jni=REV21) + b"release"
    dkv, _ = read_lock("dev-api2")
    for ch, so, extra in (("dev-api2", dev_so, ""), ("release", rel_so, "")):
        p = os.path.join(tmp, ch + ".lock")
        with open(p, "w") as f:
            f.write("lock_format=2\nmode=%s\nversion=%s\nsource_commit=%s\n" % (LOCK_MODE[ch], dkv["version"] if ch == "dev-api2" else "0.2.0-guardian.1", dkv["source_commit"] if ch == "dev-api2" else "2" * 40))
            f.write("arm64-v8a %s %d x\n" % (hashlib.sha256(so).hexdigest(), len(so)))
        LOCKS[ch] = p

    def mkapk(name, entries, dex=b"", stored=False):
        p = os.path.join(tmp, name)
        with zipfile.ZipFile(p, "w") as z:
            for n, b in entries.items():
                z.writestr(zipfile.ZipInfo(n), b, compress_type=zipfile.ZIP_STORED if stored else zipfile.ZIP_DEFLATED)
            z.writestr("classes.dex", dex)
        return p

    marker = dkv["source_commit"].encode()
    good_dev = mkapk("dev.apk", {"lib/arm64-v8a/libfoxcore.so": dev_so}, dex=b"dex" + marker)
    good_rel = mkapk("rel.apk", {"lib/arm64-v8a/libfoxcore.so": rel_so}, dex=b"dex")
    expect(not check_apk(good_dev, "debug", "dev-api2", ["arm64-v8a"])[0], "debug dev-api2 APK with the dev core + dev pin passes")
    expect(not check_apk(good_rel, "release", "release", ["arm64-v8a"])[0], "release APK with the release core passes")
    expect(bool(check_apk(good_dev, "release", "dev-api2", ["arm64-v8a"])[0]), "a release APK on the dev-api2 channel is refused")
    swapped = mkapk("swap.apk", {"lib/arm64-v8a/libfoxcore.so": dev_so}, dex=b"dex")
    expect(bool(check_apk(swapped, "release", "release", ["arm64-v8a"])[0]), "dev core bytes in a release APK are refused")
    leak = mkapk("leak.apk", {"lib/arm64-v8a/libfoxcore.so": rel_so}, dex=b"dex" + marker)
    expect(bool(check_apk(leak, "release", "release", ["arm64-v8a"])[0]), "dev pin compiled into a release APK is refused")
    nopin = mkapk("nopin.apk", {"lib/arm64-v8a/libfoxcore.so": dev_so}, dex=b"dex")
    expect(bool(check_apk(nopin, "debug", "dev-api2", ["arm64-v8a"])[0]), "dev core without the dev pin (release pin compiled) is refused")
    relcore_devpin = mkapk("mix.apk", {"lib/arm64-v8a/libfoxcore.so": rel_so}, dex=b"dex" + marker)
    expect(bool(check_apk(relcore_devpin, "debug", "dev-api2", ["arm64-v8a"])[0]), "release core under the dev pin is refused (no silent fallback)")
    missing = mkapk("missing.apk", {}, dex=b"dex" + marker)
    expect(bool(check_apk(missing, "debug", "dev-api2", ["arm64-v8a"])[0]), "missing core refused")
    extra = mkapk("extra.apk", {"lib/arm64-v8a/libfoxcore.so": dev_so, "lib/arm64-v8a/libfoxcore-old.so": rel_so}, dex=b"dex" + marker)
    expect(bool(check_apk(extra, "debug", "dev-api2", ["arm64-v8a"])[0]), "a second libfoxcore* entry refused")
    stored = mkapk("stored.apk", {"lib/arm64-v8a/libfoxcore.so": dev_so}, dex=b"dex" + marker, stored=True)
    e, _ = check_apk(stored, "debug", "dev-api2", ["arm64-v8a"])
    expect(any("16 KB aligned" in x for x in e), "a stored core off a 16 KB zip boundary is refused")
    print("SELFTEST: %d passed, %d failed" % (passed, failed))
    return 0 if failed == 0 else 1


def main(argv):
    if len(argv) >= 2 and argv[1] == "selftest":
        return selftest()
    if len(argv) == 5 and argv[1] == "elf":
        data = open(argv[2], "rb").read()
        e, i = check_elf(data, argv[3], argv[4], os.path.basename(argv[2]))
        return report(e, i, "elf %s %s %s sha256=%s" % (argv[2], argv[3], argv[4], hashlib.sha256(data).hexdigest()))
    if len(argv) >= 6 and argv[1] == "apk":
        e, i = check_apk(argv[2], argv[3], argv[4], argv[5:])
        return report(e, i, "apk %s kind=%s channel=%s abis=%s" % (os.path.basename(argv[2]), argv[3], argv[4], argv[5:]))
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
