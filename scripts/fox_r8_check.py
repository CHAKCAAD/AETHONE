#!/usr/bin/env python3
"""M4.3 C2 - prove that R8 kept the Fox JNI surface (docs/FOX-R8.md).

Reads (no Android tooling needed except the dexdump text you pass in):
  --dexdump F    `dexdump classes*.dex` text of the minified APK (all dex files)
  --so F         a staged libfoxcore.so (repeatable; any ABI, ELF32/ELF64)
  --source F     android/app/src/main/kotlin/.../fox/FoxNative.kt
  --mapping F    R8 mapping.txt (optional)
  --class C      the JNI owner class (default com.chakcaad.aethone.fox.FoxNative)

Rows (exit 1 on any FAIL):
  R1  the owner class is in the dex under its ORIGINAL name
  R2  every `external fun` of FoxNative.kt is in the dex, NATIVE, unrenamed
  R3  every Java_* export of each .so resolves to a NATIVE method in the dex
      (generic: works for the core_api-1 PoC and the core_api-2 cores alike)
  R4  every Java_* export names the owner class (the core binds no other class)
  R5  mapping.txt maps the class and each native method to itself
  I*  info: natives declared in Kotlin but absent from a .so (api-1 core:
      resolved lazily and guarded by FoxNative's api checks - expected)

--selftest runs the parser and decision logic on synthetic inputs.
"""
import argparse
import re
import struct
import sys

DEFAULT_CLASS = "com.chakcaad.aethone.fox.FoxNative"


# ----------------------------------------------------------------- ELF dynsym
def elf_dynsym_names(data: bytes):
    """Names of the defined dynamic symbols of an ELF shared object."""
    if data[:4] != b"\x7fELF":
        raise ValueError("not an ELF file")
    cls, enc = data[4], data[5]
    e = "<" if enc == 1 else ">"
    is64 = cls == 2
    if is64:
        shoff = struct.unpack_from(e + "Q", data, 0x28)[0]
        shentsize, shnum = struct.unpack_from(e + "HH", data, 0x3A)
    else:
        shoff = struct.unpack_from(e + "I", data, 0x20)[0]
        shentsize, shnum = struct.unpack_from(e + "HH", data, 0x2E)
    secs = []
    for i in range(shnum):
        off = shoff + i * shentsize
        if is64:
            name, typ, flags, addr, offset, size, link, info, align, entsize = struct.unpack_from(e + "IIQQQQIIQQ", data, off)
        else:
            name, typ, flags, addr, offset, size, link, info, align, entsize = struct.unpack_from(e + "IIIIIIIIII", data, off)
        secs.append((typ, offset, size, link, entsize))
    names = []
    for typ, offset, size, link, entsize in secs:
        if typ != 11:  # SHT_DYNSYM
            continue
        str_off = secs[link][1]
        n = size // entsize
        for j in range(n):
            o = offset + j * entsize
            if is64:
                st_name, st_info, st_other, st_shndx = struct.unpack_from(e + "IBBH", data, o)
            else:
                st_name, st_value, st_size, st_info, st_other, st_shndx = struct.unpack_from(e + "IIIBBH", data, o)
            if st_shndx == 0 or st_name == 0:
                continue  # undefined / unnamed
            end = data.index(b"\x00", str_off + st_name)
            names.append(data[str_off + st_name:end].decode("ascii", "replace"))
    return names


# ------------------------------------------------------------- JNI mangling
def jni_demangle(sym: str):
    """Java_<mangled class>_<mangled method>[__<sig>] -> (class, method)."""
    if not sym.startswith("Java_"):
        return None
    body = sym[5:]
    if "__" in body:  # overloaded form carries the signature after "__"
        body = body.split("__", 1)[0]
    parts, cur, i = [], "", 0
    while i < len(body):
        c = body[i]
        if c == "_":
            nxt = body[i + 1] if i + 1 < len(body) else ""
            if nxt == "1":
                cur += "_"; i += 2; continue
            if nxt == "2":
                cur += ";"; i += 2; continue
            if nxt == "3":
                cur += "["; i += 2; continue
            if nxt == "0":
                cur += chr(int(body[i + 2:i + 6], 16)); i += 6; continue
            parts.append(cur); cur = ""; i += 1; continue
        cur += c; i += 1
    parts.append(cur)
    if len(parts) < 2:
        return None
    return ".".join(parts[:-1]), parts[-1]


# ------------------------------------------------------------------ dexdump
def dex_natives(text: str):
    """{class: {method: is_native}} from `dexdump` text (methods only)."""
    out, cls, section, name = {}, None, None, None
    for line in text.splitlines():
        m = re.match(r"\s*Class descriptor\s*:\s*'L([^;]+);'", line)
        if m:
            cls = m.group(1).replace("/", "."); out.setdefault(cls, {}); section = None; name = None
            continue
        s = line.strip()
        if s.startswith("Direct methods") or s.startswith("Virtual methods"):
            section = "m"; continue
        if s.startswith("Static fields") or s.startswith("Instance fields"):
            section = "f"; continue
        if cls is None or section != "m":
            continue
        m = re.match(r"\s*name\s*:\s*'([^']*)'", line)
        if m:
            name = m.group(1); continue
        m = re.match(r"\s*access\s*:\s*0x([0-9a-fA-F]+)", line)
        if m and name is not None:
            flags = int(m.group(1), 16)
            out[cls][name] = out[cls].get(name, False) or bool(flags & 0x0100)  # ACC_NATIVE
            name = None
    return out


def source_externals(text: str):
    return re.findall(r"\bexternal\s+fun\s+([A-Za-z_][A-Za-z0-9_]*)", text)


def mapping_rows(text: str, owner: str):
    """(class_target or None, {method: target}) for [owner] in R8 mapping.txt."""
    target, methods, inside = None, {}, False
    for line in text.splitlines():
        if not line.startswith(" ") and "->" in line:
            src, dst = [x.strip() for x in line.rstrip(":").split("->", 1)]
            inside = src == owner
            if inside:
                target = dst
            continue
        if inside and "->" in line:
            lhs, dst = [x.strip() for x in line.split("->", 1)]
            m = re.search(r"([A-Za-z_$][A-Za-z0-9_$]*)\(", lhs)
            if m:
                methods[m.group(1)] = dst
    return target, methods


# ------------------------------------------------------------------- decide
def check(dex_text, sources, so_symbols, mapping_text, owner, required=()):
    rows = []
    def row(k, ok, msg):
        rows.append((k, "PASS" if ok is True else ("INFO" if ok is None else "FAIL"), msg))
    dex = dex_natives(dex_text)
    methods = dex.get(owner)
    row("R1", methods is not None, f"class {owner} " + ("present, not renamed" if methods is not None else "MISSING or renamed in dex"))
    methods = methods or {}
    ext = source_externals(sources)
    row("R2", bool(ext) and all(methods.get(n) is True for n in ext),
        f"{len(ext)} external fun in FoxNative.kt; missing/non-native in dex: {[n for n in ext if methods.get(n) is not True] or 'none'}")
    for so_name, syms in so_symbols:
        jni = [jni_demangle(s) for s in syms if s.startswith("Java_")]
        jni = [x for x in jni if x]
        row("R3", bool(jni) and all(dex.get(c, {}).get(m) is True for c, m in jni),
            f"{so_name}: {len(jni)} Java_* exports; unresolved in dex: {[c + '.' + m for c, m in jni if dex.get(c, {}).get(m) is not True] or 'none'}")
        others = sorted({c for c, _ in jni if c != owner})
        row("R4", not others, f"{so_name}: exports name only {owner}" if not others else f"{so_name}: exports name other classes {others}")
        absent = [n for n in ext if n not in {m for c, m in jni if c == owner}]
        if absent:
            row("I1", None, f"{so_name}: declared in Kotlin, not exported by this core (lazy JNI, api-guarded): {absent}")
    # M4.3 integration: the methods the PINNED core must provide (core_api 2
    # rev 2.1: nativeRefresh, nativeTakeCredential, nativeAckCredential) are
    # exported by EVERY staged .so AND native + unrenamed in dex. Guards
    # against a lock that silently pins an older core and against R8
    # dropping an api-2 native that no code path calls yet.
    if required:
        miss_so = sorted({f"{n}@{so}" for so, syms in so_symbols for n in required
                          if (owner, n) not in {jni_demangle(x) for x in syms if x.startswith("Java_")}})
        miss_dex = [n for n in required if methods.get(n) is not True]
        row("R6", bool(so_symbols) and not miss_so and not miss_dex,
            f"required core natives {list(required)}: missing in .so exports: {miss_so or ('none' if so_symbols else 'NO .so given')}; missing/non-native in dex: {miss_dex or 'none'}")
    if mapping_text is not None:
        target, mm = mapping_rows(mapping_text, owner)
        bad = {k: v for k, v in mm.items() if k in ext and v != k}
        ok = (target is None or target == owner) and not bad
        row("R5", ok, f"mapping: class -> {target or '(not listed: kept verbatim)'}; renamed natives: {bad or 'none'}")
    return rows


def selftest():
    dump = """
Class #0            -
  Class descriptor  : 'Lcom/chakcaad/aethone/fox/FoxNative;'
  Static fields     -
    #0              : (in Lcom/chakcaad/aethone/fox/FoxNative;)
      name          : 'nativeVersion'
      access        : 0x0109 (PUBLIC STATIC NATIVE)
  Direct methods    -
    #0              : (in Lcom/chakcaad/aethone/fox/FoxNative;)
      name          : 'nativeVersion'
      type          : '()Ljava/lang/String;'
      access        : 0x0109 (PUBLIC STATIC NATIVE)
    #1              : (in Lcom/chakcaad/aethone/fox/FoxNative;)
      name          : 'nativeStart'
      type          : '(Ljava/lang/String;)Ljava/lang/String;'
      access        : 0x0109 (PUBLIC STATIC NATIVE)
    #2              : (in Lcom/chakcaad/aethone/fox/FoxNative;)
      name          : 'refresh'
      access        : 0x0011 (PUBLIC FINAL)
Class #1            -
  Class descriptor  : 'La/b;'
  Direct methods    -
    #0              : (in La/b;)
      name          : 'nativeStop'
      access        : 0x0109 (PUBLIC STATIC NATIVE)
"""
    src = "@JvmStatic external fun nativeVersion(): String\n@JvmStatic external fun nativeStart(c: String): String\n"
    fails = 0
    def expect(cond, what):
        nonlocal fails
        print(("ok   " if cond else "FAIL ") + what)
        fails += 0 if cond else 1
    expect(jni_demangle("Java_com_chakcaad_aethone_fox_FoxNative_nativeVersion") == (DEFAULT_CLASS, "nativeVersion"), "demangle plain")
    expect(jni_demangle("Java_a_b_1c_Foo_bar__Ljava_lang_String_2") == ("a.b_c.Foo", "bar"), "demangle _1 + overload")
    d = dex_natives(dump)
    expect(d[DEFAULT_CLASS] == {"nativeVersion": True, "nativeStart": True, "refresh": False}, "dexdump parse (fields ignored)")
    good = check(dump, src, [("x.so", ["Java_com_chakcaad_aethone_fox_FoxNative_nativeVersion", "FoxFree"])], "com.chakcaad.aethone.fox.FoxNative -> com.chakcaad.aethone.fox.FoxNative:\n    java.lang.String nativeVersion() -> nativeVersion\n", DEFAULT_CLASS)
    expect(all(s != "FAIL" for _, s, _ in good), "all kept -> no FAIL")
    expect(any(k == "I1" for k, _, _ in good), "api-1 style core -> info row for absent natives")
    renamed = dump.replace("Lcom/chakcaad/aethone/fox/FoxNative;", "La/a;")
    bad = check(renamed, src, [("x.so", ["Java_com_chakcaad_aethone_fox_FoxNative_nativeVersion"])], None, DEFAULT_CLASS)
    expect([s for k, s, _ in bad if k == "R1"] == ["FAIL"], "renamed class -> R1 FAIL")
    expect([s for k, s, _ in bad if k == "R3"] == ["FAIL"], "renamed class -> R3 FAIL")
    stripped = check(dump, src + "external fun nativeAckCredential(r: String): String\n", [], None, DEFAULT_CLASS)
    expect([s for k, s, _ in stripped if k == "R2"] == ["FAIL"], "native removed by R8 -> R2 FAIL")
    other = check(dump, src, [("x.so", ["Java_a_b_nativeStop"])], None, DEFAULT_CLASS)
    expect([s for k, s, _ in other if k == "R4"] == ["FAIL"], "export naming another class -> R4 FAIL")
    rmap = check(dump, src, [], "com.chakcaad.aethone.fox.FoxNative -> com.chakcaad.aethone.fox.FoxNative:\n    java.lang.String nativeVersion() -> a\n", DEFAULT_CLASS)
    expect([s for k, s, _ in rmap if k == "R5"] == ["FAIL"], "mapping renames a native -> R5 FAIL")
    req = check(dump, src, [("x.so", ["Java_com_chakcaad_aethone_fox_FoxNative_nativeVersion", "Java_com_chakcaad_aethone_fox_FoxNative_nativeStart"])], None, DEFAULT_CLASS, required=("nativeStart",))
    expect([s for k, s, _ in req if k == "R6"] == ["PASS"], "required native exported + kept -> R6 PASS")
    noexp = check(dump, src, [("x.so", ["Java_com_chakcaad_aethone_fox_FoxNative_nativeVersion"])], None, DEFAULT_CLASS, required=("nativeStart",))
    expect([s for k, s, _ in noexp if k == "R6"] == ["FAIL"], "required native not exported by the core (older core pinned) -> R6 FAIL")
    nodex = check(dump, src, [("x.so", ["Java_com_chakcaad_aethone_fox_FoxNative_nativeAckCredential"])], None, DEFAULT_CLASS, required=("nativeAckCredential",))
    expect([s for k, s, _ in nodex if k == "R6"] == ["FAIL"], "required native removed by R8 -> R6 FAIL")
    print(f"SELFTEST: {'PASS' if fails == 0 else 'FAIL'} ({fails} failed)")
    return 0 if fails == 0 else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dexdump"); ap.add_argument("--source"); ap.add_argument("--mapping")
    ap.add_argument("--so", action="append", default=[]); ap.add_argument("--class", dest="owner", default=DEFAULT_CLASS)
    ap.add_argument("--label", default="")
    ap.add_argument("--require-export", dest="required", action="append", default=[])
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if not a.dexdump or not a.source:
        ap.error("--dexdump and --source are required")
    so_symbols = []
    for p in a.so:
        with open(p, "rb") as f:
            so_symbols.append((p, elf_dynsym_names(f.read())))
    mapping = open(a.mapping, encoding="utf-8", errors="replace").read() if a.mapping else None
    rows = check(open(a.dexdump, encoding="utf-8", errors="replace").read(), open(a.source, encoding="utf-8").read(), so_symbols, mapping, a.owner, tuple(a.required))
    fail = False
    for k, s, msg in rows:
        print(f"{a.label}{k} | {s} | {msg}")
        fail = fail or s == "FAIL"
    return 1 if fail else 0


if __name__ == "__main__":
    sys.exit(main())
