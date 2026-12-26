<#
.SYNOPSIS
  Build aethone-tgproxy.exe (PyInstaller ONEDIR) from the pinned
  Flowseal/tg-ws-proxy v1.12.0 core + the AETHONE launcher (native/tgproxy).

.DESCRIPTION
  Fail-closed, reproducible-as-far-as-PyInstaller-allows build:
    1. checks the interpreter: CPython 3.12.x, 64-bit, the requested arch;
    2. creates a fresh venv and installs ONLY hash-pinned wheels
       (pip --require-hashes --only-binary=:all: --no-deps) from
       native/tgproxy/requirements-win.txt and requirements-build-win.txt;
    3. fetches + verifies upstream (tag -> commit, commit, per-file sha256)
       and applies native/tgproxy/patches/*.patch (none today);
    4. runs the launcher unit tests against the real Windows Python
       (skippable with -SkipTests);
    5. runs PyInstaller with native/tgproxy/aethone-tgproxy.spec
       (console, ONEDIR, no UPX, version resource);
    6. stages licenses, audits the output (PE machine = arch, console
       subsystem, no UPX sections, no tkinter/tray leftovers);
    7. smoke-tests the frozen exe (--version; ready -> SHUTDOWN -> exit 0;
       stdin EOF -> exit 0; port in use -> exit 3) without any network;
    8. writes SHA256SUMS.txt (every file, relative paths) + BUILD_INFO.txt.

  Output: <OutDir>\tgproxy\ (aethone-tgproxy.exe, _internal\, licenses\,
  SHA256SUMS.txt, BUILD_INFO.txt) - copy that folder as-is to
  <bundle>\tgproxy\.

.PARAMETER Arch
  x64 or arm64 - must match the interpreter (no cross-builds: PyInstaller
  cannot cross-compile).
.PARAMETER Python
  Interpreter to build the venv from (default: "python" on PATH).
.PARAMETER OutDir
  Output root (default: native\tgproxy\build\out).
.PARAMETER UpstreamSource
  git URL or local clone for fetch_upstream.py (default: GitHub).
#>
[CmdletBinding()]
param(
  [ValidateSet("x64", "arm64")] [string] $Arch = "x64",
  [string] $Python = "python",
  [string] $OutDir = "",
  [string] $UpstreamSource = "",
  [switch] $SkipTests,
  [switch] $SkipSmoke
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$Repo = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$Pkg = Join-Path $Repo "native\tgproxy"
$Build = Join-Path $Pkg "build"
if (-not $OutDir) { $OutDir = Join-Path $Build "out" }
$Venv = Join-Path $Build "venv-$Arch"
$Upstream = Join-Path $Build "upstream"
$Dist = Join-Path $Build "dist"
$Work = Join-Path $Build "work"
$Stage = Join-Path $OutDir "tgproxy"

function Fail([string] $msg) { Write-Host "::error::$msg"; throw $msg }
function Run([string] $exe, [string[]] $argv) {
  Write-Host "> $exe $($argv -join ' ')"
  & $exe @argv
  if ($LASTEXITCODE -ne 0) { Fail "$exe exited $LASTEXITCODE" }
}

# ---- 1. interpreter -------------------------------------------------------
$info = & $Python -c "import sys, platform, struct; print(sys.version_info[0], sys.version_info[1], sys.version.split()[0], platform.machine(), struct.calcsize('P')*8, sys.implementation.name)"
if ($LASTEXITCODE -ne 0) { Fail "cannot run $Python" }
$maj, $min, $full, $mach, $bits, $impl = $info.Trim().Split(" ")
Write-Host "interpreter: $impl $full $mach ${bits}-bit"
if ($impl -ne "cpython" -or $maj -ne "3" -or $min -ne "12") { Fail "CPython 3.12 required, got $impl $full" }
if ($bits -ne "64") { Fail "64-bit Python required" }
$wantMach = @{ "x64" = "AMD64"; "arm64" = "ARM64" }[$Arch]
if ($mach -ne $wantMach) { Fail "interpreter machine $mach does not match -Arch $Arch ($wantMach)" }

# ---- 2. venv + hash-pinned install ------------------------------------------
if (Test-Path $Venv) { Remove-Item -Recurse -Force $Venv }
Run $Python @("-m", "venv", $Venv)
$Py = Join-Path $Venv "Scripts\python.exe"
foreach ($req in @("requirements-win.txt", "requirements-build-win.txt")) {
  Run $Py @("-m", "pip", "install", "--disable-pip-version-check", "--no-input",
            "--require-hashes", "--only-binary=:all:", "--no-deps",
            "-r", (Join-Path $Pkg $req))
}
Run $Py @("-m", "pip", "check")
$pyiVersion = (& $Py -m PyInstaller --version).Trim()
if ($pyiVersion -ne "6.22.3") { Fail "PyInstaller $pyiVersion != pinned 6.22.3" }

# ---- 3. upstream ----------------------------------------------------------
$fetchArgs = @((Join-Path $Pkg "fetch_upstream.py"), "--dest", $Upstream)
if ($UpstreamSource) { $fetchArgs += @("--source", $UpstreamSource) }
Run $Py $fetchArgs
$env:TGPROXY_UPSTREAM = $Upstream

# ---- 4. tests (real Windows interpreter) ----------------------------------
if (-not $SkipTests) {
  Run $Py @("-m", "unittest", "discover", "-s", (Join-Path $Pkg "tests"), "-v")
}

# ---- 5. PyInstaller -------------------------------------------------------
foreach ($d in @($Dist, $Work, $Stage)) { if (Test-Path $d) { Remove-Item -Recurse -Force $d } }
Push-Location $Pkg
try {
  Run $Py @("-m", "PyInstaller", "--noconfirm", "--clean", "--log-level", "WARN",
            "--distpath", $Dist, "--workpath", $Work, "aethone-tgproxy.spec")
} finally { Pop-Location }
$Out = Join-Path $Dist "aethone-tgproxy"
$Exe = Join-Path $Out "aethone-tgproxy.exe"
if (-not (Test-Path $Exe)) { Fail "PyInstaller produced no $Exe" }

# ---- 6. licenses + audit --------------------------------------------------
$Lic = Join-Path $Out "licenses"
New-Item -ItemType Directory -Force -Path $Lic | Out-Null
Copy-Item (Join-Path $Upstream "LICENSE") (Join-Path $Out "LICENSE-tg-ws-proxy.txt")
foreach ($f in Get-ChildItem (Join-Path $Repo "licenses") -Filter "TGPROXY-*.txt") {
  Copy-Item $f.FullName (Join-Path $Lic ($f.Name -replace '^TGPROXY-', ''))
}
if (-not (Get-ChildItem $Lic -File)) { Fail "no licenses\TGPROXY-*.txt staged" }

function Get-PeInfo([string] $path) {
  $fs = [System.IO.File]::OpenRead($path)
  try {
    $br = New-Object System.IO.BinaryReader($fs)
    if ($br.ReadUInt16() -ne 0x5A4D) { return $null }
    $fs.Seek(0x3C, 'Begin') | Out-Null
    $pe = $br.ReadInt32()
    $fs.Seek($pe + 4, 'Begin') | Out-Null
    $machine = $br.ReadUInt16()
    $nsec = $br.ReadUInt16()
    $fs.Seek($pe + 20, 'Begin') | Out-Null
    $optSize = $br.ReadUInt16()
    $fs.Seek($pe + 24 + 68, 'Begin') | Out-Null
    $subsystem = $br.ReadUInt16()
    $names = @()
    for ($i = 0; $i -lt $nsec; $i++) {
      $fs.Seek($pe + 24 + $optSize + 40 * $i, 'Begin') | Out-Null
      $names += ([System.Text.Encoding]::ASCII.GetString($br.ReadBytes(8))).TrimEnd([char]0)
    }
    return [pscustomobject]@{ Machine = ('{0:X4}' -f $machine); Subsystem = $subsystem; Sections = $names }
  } finally { $fs.Dispose() }
}
$wantPe = @{ "x64" = "8664"; "arm64" = "AA64" }[$Arch]
$exeInfo = Get-PeInfo $Exe
if ($exeInfo.Machine -ne $wantPe) { Fail "aethone-tgproxy.exe machine $($exeInfo.Machine) != $wantPe" }
if ($exeInfo.Subsystem -ne 3) { Fail "aethone-tgproxy.exe subsystem $($exeInfo.Subsystem) != 3 (console)" }
$pes = Get-ChildItem $Out -Recurse -File | Where-Object { $_.Extension -in ".exe", ".dll", ".pyd" }
foreach ($p in $pes) {
  $i = Get-PeInfo $p.FullName
  if ($null -eq $i) { Fail "$($p.Name) is not a PE" }
  if ($i.Sections | Where-Object { $_ -match '^UPX' }) { Fail "$($p.Name) is UPX-packed" }
  if ($i.Machine -ne $wantPe) { Fail "$($p.Name) machine $($i.Machine) != $wantPe" }
}
$forbidden = Get-ChildItem $Out -Recurse | Where-Object { $_.Name -match '^(tcl|tk|_tkinter|tkinter|customtkinter|pystray|PIL|psutil|pyperclip)' }
if ($forbidden) { Fail "tray/GUI leftovers in the bundle: $($forbidden.Name -join ', ')" }
foreach ($must in @("_internal\certifi\cacert.pem", "_internal\python312.dll")) {
  if (-not (Test-Path (Join-Path $Out $must))) { Fail "missing $must" }
}
if (-not (Get-ChildItem (Join-Path $Out "_internal") -Filter "vcruntime140.dll")) { Fail "vcruntime140.dll not collected into _internal" }
Write-Host "audit PASS: $($pes.Count) PEs, machine $wantPe, console subsystem, no UPX"

# ---- 7. frozen smoke (no network: pool 0, DC pointed at loopback) ----------
function Start-Proxy([int] $port) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $Exe
  $psi.Arguments = "--host 127.0.0.1 --port $port --secret 0123456789abcdef0123456789abcdef --aethone-control stdin --dc-ip 2:127.0.0.1 --pool-size 0 --no-cfproxy --no-h2"
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $false   # the launcher routes stderr to stdout itself
  $psi.CreateNoWindow = $true
  return [System.Diagnostics.Process]::Start($psi)
}
function Wait-Ready($proc) {
  $deadline = (Get-Date).AddSeconds(20)
  $lines = @()
  while ((Get-Date) -lt $deadline) {
    $task = $proc.StandardOutput.ReadLineAsync()
    if (-not $task.Wait(20000)) { break }
    $line = $task.Result
    if ($null -eq $line) { break }
    $lines += $line
    if ($line -like 'AETHONE-TGP {"ev":"ready"*') { return , $lines }
  }
  $lines | ForEach-Object { Write-Host $_ }
  Fail "frozen exe never reported ready"
}
if (-not $SkipSmoke) {
  $v = & $Exe --version
  if ($LASTEXITCODE -ne 0 -or $v -notmatch '1\.12\.0\+aethone\.') { Fail "--version failed: $v" }
  Write-Host "smoke: $v"

  $p = Start-Proxy 0
  $lines = Wait-Ready $p
  $p.StandardInput.WriteLine("IFINDEX 1")
  $p.StandardInput.WriteLine("SHUTDOWN")
  $p.StandardInput.Flush()
  if (-not $p.WaitForExit(5000)) { $p.Kill(); Fail "no exit within 5 s of SHUTDOWN" }
  $rest = $p.StandardOutput.ReadToEnd()
  if ($p.ExitCode -ne 0) { Fail "SHUTDOWN exit code $($p.ExitCode)" }
  if ((($lines -join "`n") + $rest) -match '0123456789abcdef0123456789abcdef') { Fail "secret leaked to stdout" }
  Write-Host "smoke: ready -> SHUTDOWN -> exit 0"

  $p = Start-Proxy 0
  $null = Wait-Ready $p
  $p.StandardInput.Close()
  if (-not $p.WaitForExit(3000)) { $p.Kill(); Fail "no exit within 3 s of stdin EOF" }
  if ($p.ExitCode -ne 0) { Fail "EOF exit code $($p.ExitCode)" }
  Write-Host "smoke: stdin EOF -> exit 0"

  $blocker = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
  $blocker.Start()
  try {
    $port = ($blocker.LocalEndpoint).Port
    $p = Start-Proxy $port
    if (-not $p.WaitForExit(15000)) { $p.Kill(); Fail "port-in-use run did not exit" }
    $portOut = $p.StandardOutput.ReadToEnd()
    if ($p.ExitCode -ne 3 -or $portOut -notmatch '"code":"port-in-use"') { Write-Host $portOut; Fail "port in use: exit $($p.ExitCode), expected 3 + port-in-use event" }
    Write-Host "smoke: port in use -> exit 3"
  } finally { $blocker.Stop() }
}

# ---- 8. stage + manifest --------------------------------------------------
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Copy-Item -Recurse $Out $Stage
$pin = Get-Content (Join-Path $Upstream "UPSTREAM_PIN.txt")
@(
  "component=aethone-tgproxy"
  "version=$((& $Exe --version) -replace '^aethone-tgproxy ([^ ]+).*$', '$1')"
  "arch=$Arch"
  "python=$full"
  "pyinstaller=$pyiVersion"
  $pin
  "built_at=$(Get-Date -AsUTC -Format 'yyyy-MM-ddTHH:mm:ssZ')"
) | Set-Content -Encoding utf8 (Join-Path $Stage "BUILD_INFO.txt")
$sums = Get-ChildItem $Stage -Recurse -File | Where-Object { $_.Name -ne "SHA256SUMS.txt" } | Sort-Object FullName | ForEach-Object {
  $rel = $_.FullName.Substring($Stage.Length).TrimStart('\', '/').Replace('\', '/')
  "{0}  {1}" -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower(), $rel
}
# LF line endings + ASCII: `sha256sum -c` (Git Bash, CI staging) reads it as is.
[System.IO.File]::WriteAllText((Join-Path $Stage "SHA256SUMS.txt"), (($sums -join "`n") + "`n"), [System.Text.Encoding]::ASCII)
Write-Host "tgproxy staged at $Stage ($($sums.Count) files); SHA256SUMS.txt written"
