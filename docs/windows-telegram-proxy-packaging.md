# Windows Telegram Proxy: packaging, provenance and supply chain

Packaging covers the `tgproxy\aethone-tgproxy.exe` sidecar. The runtime design
(native supervisor, routing, Kill Switch, SDM) is specified in the TGP contract
and the native and Flutter docs. Component details:
`native/tgproxy/README.md`, `native/tgproxy/UPSTREAM_NOTES.md`.

## 1. What ships

```
<install dir>\
  aethone.exe ...
  tgproxy\
    aethone-tgproxy.exe          console-subsystem PyInstaller 6.22.3 bootloader + launcher
    _internal\                   python312.dll, stdlib (.pyd + base_library.zip), cryptography,
                                 httpx/h2 stack, certifi\cacert.pem, vcruntime140*.dll, ...
    LICENSE-tg-ws-proxy.txt      upstream MIT license
    licenses\*.txt               every bundled component's license (THIRD_PARTY_NOTICES.md)
    BUILD_INFO.txt               version, arch, Python, PyInstaller, upstream repo/tag/commit
    SHA256SUMS.txt               sha256 of every file in tgproxy\ (relative paths)
```

It lives in a **subfolder**, so the native "every `*.exe` beside `aethone.exe`
is overhead" glob does not reach it; native also excludes it explicitly. That
keeps it a distinct SDM identity (contract §4).

It is **ONEDIR, not onefile.** That gives:
- one process with a stable path, which the SDM identity and the WFP
  ALE_APP_ID permit both need;
- no bootloader parent process;
- no `%TEMP%\_MEI*` extraction on every start;
- a faster start;
- far fewer antivirus heuristics.

## 2. Provenance

| Item | Pin | How it is verified |
|---|---|---|
| tg-ws-proxy | `v1.12.0` = `3fc8b9ee984fc36f52d59b2323735dc8d681864d` (MIT) | `native/tgproxy/fetch_upstream.py` checks three things: `git ls-remote` tag → commit, the fetched commit equals the pin, and each of the 17 shipped files matches `upstream-files.sha256`, with no extra or missing files |
| AETHONE launcher | `native/tgproxy/aethone_tgproxy.py`, version `1.12.0+aethone.1` | In-repo source |
| Patches | `native/tgproxy/patches/*.patch` (none today) | Applied in order after verification; a failure stops the build |
| CPython | 3.12.10 (python.org Windows build, via `actions/setup-python` pinned by SHA) | The script refuses anything that is not CPython 3.12.x 64-bit on the requested arch |
| Runtime wheels | `native/tgproxy/requirements-win.txt` | `pip --require-hashes --only-binary=:all: --no-deps` |
| PyInstaller | 6.22.3 + hooks-contrib 2026.11 (`requirements-build-win.txt`) | Same as the runtime wheels; the version is re-checked after install |

Upstream is **fetched, not vendored**, and the repository keeps only the pin
and the sha256 manifest. This keeps third-party code out of review diffs.
Because the sha256 manifest is independent of git's SHA-1, an upstream
history rewrite or a compromised mirror fails the build. The upstream release
binaries (a tray GUI that updates itself, unsigned) are never used.

Each lock is generated with
`uv pip compile --generate-hashes --python-version 3.12` for both
`x86_64-pc-windows-msvc` and `aarch64-pc-windows-msvc`; the two resolutions
are identical. The commands are in the file header. The lock records the hash
of every published file for each version, so the Linux test job installs from
the same lock.

**Pin deviation:** cryptography is 51.0.1, while upstream has 46.0.5. 46.0.5
has no win_arm64 wheel, and building it from source on the ARM64 runner
(Rust + OpenSSL) would add a toolchain to the trusted base. Upstream's core
test suite passes on 51.0.1 (239 passed, 9 skipped). cryptography 51.0.1 links
OpenSSL 4.1.1 statically.

## 3. Build

Local (Windows, PowerShell 7, with python.org CPython 3.12 on PATH):

```powershell
pwsh scripts/build_tgproxy_windows.ps1 -Arch x64      # or -Arch arm64 on an ARM64 machine
# output: native\tgproxy\build\out\tgproxy\  -> copy to <bundle>\tgproxy\
```

The script (`scripts/build_tgproxy_windows.ps1`) runs these steps:
1. Checks the interpreter.
2. Creates a fresh venv and does a hash-pinned install, followed by
   `pip check`.
3. Fetches and verifies upstream, then applies patches.
4. Runs the launcher tests on the Windows interpreter, including a real
   `IP_UNICAST_IF` setsockopt/getsockopt round-trip.
5. Runs `PyInstaller aethone-tgproxy.spec`.
6. Stages the licenses.
7. Audits the output:
   - every `.exe/.dll/.pyd` has the right machine type (8664 or AA64);
   - the exe uses the console subsystem;
   - no section is named `UPX*`;
   - no tkinter or tray leftovers;
   - `cacert.pem`, `python312.dll` and `vcruntime140.dll` are present.
8. Runs a frozen smoke test with no network:
   - `--version`;
   - ready → `IFINDEX` → `SHUTDOWN` exits 0;
   - stdin EOF exits 0;
   - a busy port exits 3 with a `port-in-use` event;
   - the secret never appears on stdout.
9. Writes `BUILD_INFO.txt` and `SHA256SUMS.txt` (LF line endings, so
   `sha256sum -c` works).

There are no cross-builds, because PyInstaller freezes the interpreter it
runs on. ARM64 therefore builds natively on `windows-11-arm`.

CI:
- `.github/workflows/windows-installer.yml`: the `tgproxy-windows` job
  (windows-latest) feeds the `installer` job. That job re-checks
  `SHA256SUMS.txt` after the artifact round-trip and copies the folder to
  `<bundle>\tgproxy\`. It also covers `tgproxy\` in:
  - the PE import audit (`.pyd` added);
  - the ISA audit (`tgproxy/*` = report: python.org CPython, OpenSSL and
    cryptography are third-party and CPUID-dispatched);
  - the path-length guard, which prints the longest `tgproxy\` path;
  - the install smoke (files present, the installed `--version` answers);
  - the uninstall smoke (`tgproxy\` removed).
- `.github/workflows/windows-installer-arm64.yml`: the same, with
  `tgproxy-windows-arm64` on `windows-11-arm`. In the machine-type audit,
  every PE under `tgproxy\` must be AA64.
- `.github/workflows/windows-tgproxy.yml`: launcher tests on ubuntu from the
  same hash lock, plus a Windows x64 build and frozen smoke. It runs on
  changes to `native/tgproxy/**` and is artifact-only.
- Installer: `aethone.iss` already packs the staged bundle recursively.
  `[InstallDelete]` removes `{app}\tgproxy` before an upgrade so stale
  `_internal\` files cannot linger. On uninstall, Inno removes the folder:
  the proxy writes nothing there, and its config, secret and logs live in the
  filesDir. A running proxy cannot block the uninstall:
  - AppMutex makes the user close AETHONE first;
  - the proxy dies with its parent through the kill-on-close job and the
    stdin-EOF rule.

## 4. Antivirus false positives

PyInstaller executables are a common antivirus false positive: the bootloader
stub is shared with malware built the same way. The upstream README warns
about this for its own onefile tray build. What we do and recommend:

- **Done:**
  - ONEDIR: no self-extracting payload and no `%TEMP%` writes.
  - `upx=False` everywhere, and the audit fails on any `UPX*` section.
  - Console subsystem with a real VERSIONINFO resource (company, product,
    description, upstream commit) and the AETHONE icon.
  - The PE is not post-processed: no Rich-header stripping, unlike upstream's
    workflow.
  - Bootloader and wheels come from hash-pinned PyPI wheels.
- **Recommended before release:**
  1. **Authenticode-sign** `aethone-tgproxy.exe` and every `.dll/.pyd` under
     `tgproxy\` that is not already signed, together with `aethone.exe` and
     the installer, using the AETHONE code-signing certificate and an RFC 3161
     timestamp. This is the most effective step. Python's own DLLs are
     already signed by the PSF; keep those signatures. Sign **after**
     PyInstaller and **before** `SHA256SUMS.txt` is written, so move the
     manifest step after signing in the script.
  2. **Submit each release** to Microsoft Defender as a false-positive
     report: https://www.microsoft.com/wdsi/filesubmission, category
     "Software developer". Submit the installer and `aethone-tgproxy.exe`,
     with a pointer to this document and the upstream source.
  3. Optionally build the PyInstaller bootloader from source
     (`PYINSTALLER_COMPILE_BOOTLOADER=1` with a pinned sdist hash), as
     upstream's CI does. A unique bootloader hash avoids
     reputation-by-association with other PyInstaller programs. It is not done
     today because it adds MSVC to this job's trusted inputs; consider it if
     Defender flags the stock bootloader.
  4. Keep the file name and path stable across releases
     (`tgproxy\aethone-tgproxy.exe`), because SmartScreen and Defender
     reputation accrues per signed file.

## 5. Supply-chain notes

- Everything that runs in CI is pinned:
  - actions by commit SHA;
  - Python by exact version;
  - upstream by commit plus file sha256;
  - wheels by sha256 (`--require-hashes --only-binary=:all: --no-deps`, so no
    sdist builds and no resolver surprises);
  - PyInstaller by version and hash.
- **Runtime network surface** is Telegram DC IPv4 literals plus, since the
  CF fallback addendum (`docs/windows-telegram-proxy.md` §2a), the
  hostnames `[kwsN[-1].]<base>` for the 20 CF domains baked into the pinned
  commit. Those are resolved by the launcher itself (the physical adapter's
  DNS servers over pinned UDP 53, then DoH to the literal `1.1.1.1` /
  `1.0.0.1` on 443 with SNI `cloudflare-dns.com`; A records only) and dialled only when
  the answer is inside Cloudflare's IPv4 ranges. The launcher guard refuses
  every other domain, IPv6 and any other IP. It turns off upstream's hourly
  GitHub CF-domain refresh, which v1.12.0 runs even with `--no-cfproxy`, and
  seeds the baked list itself. CF-worker and Fake TLS stay off. CF and H2
  are on by default (`--no-cfproxy` / `--no-h2` turn them off). A test inventories upstream's dial primitives, so an upstream
  bump that adds one fails CI until someone reviews it.
- **TLS:**
  - Direct WSS to `kws*.web.telegram.org` uses full verification against the
    OS store plus certifi.
  - The domain-fronting retry (SNI `sprinthost.ru`, still to the DC IP)
    verifies the chain but not the hostname.
  - MTProto end-to-end encryption protects the payload either way.
- **Secret:**
  - The secret is passed on the command line (contract), so other local
    processes running as the same user or as admin can read it.
  - The listener is loopback only, with `SO_EXCLUSIVEADDRUSE`.
  - Every output line is redacted.
  - If argv exposure becomes a concern, a future `--secret-stdin` would close
    it.
- **CPython 3.12.10** is the last 3.12 release with Windows binaries. Later
  3.12 security releases are source-only, so its `_ssl` uses OpenSSL 3.0.16
  (Feb 2025). Re-evaluate moving the pin to CPython 3.13.x, which setup-python
  has for x64 and arm64. Only `TGPROXY_PYTHON_VERSION`, the interpreter check
  in the script and a re-lock with `--python-version 3.13` would change.
- **Bumping upstream:**
  1. Change the pin in `fetch_upstream.py` and in `aethone_tgproxy.py`
     (`UPSTREAM_*`, `VERSION`).
  2. Run `fetch_upstream.py --write-manifest`.
  3. Review the upstream diff.
  4. Re-check the seams listed in `UPSTREAM_NOTES.md`.
  5. Run the tests. The dial inventory test must be green or deliberately
     updated.
  6. Re-lock if the dependencies changed.
- Not yet done: an SBOM. The cryptography wheel ships CycloneDX SBOMs under
  `_internal\cryptography-*.dist-info\sboms\`. A CycloneDX SBOM for the whole
  `tgproxy\` folder could be produced from the lock files.
