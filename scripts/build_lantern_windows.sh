#!/usr/bin/env bash
# Round 32 — builds the Lantern sidecar for WINDOWS x64 (lantern.exe),
# from the SAME pinned sources as the Android liblantern.so
# (scripts/build_lantern.sh): native/lanternbridge go.mod/go.sum (Radiance
# v0.0.0-20261121161923-0c920c73b969, `go mod verify`), the SAME
# scripts/radiance-socks-auth.patch applied to a verified copy through an
# alternate go.mod (-modfile), the SAME build tags. Pure Go (CGO off), so it
# cross-compiles from any host; windows-installer.yml runs it on ubuntu.
#
#   bash scripts/build_lantern_windows.sh --out out/lantern-windows
#
# Output: $OUT/lantern.exe + $OUT/manifest.json.
#
# Pins:
#   * Go 1.26.10 (lanternbridge go.mod `go 1.26.10`; GOTOOLCHAIN=local)
#   * GOAMD64=v1 + the math.archExp FMA floor (the build_native_desktop.sh
#     rule for every shipped Go engine; the installer's PE audit checks it)
#   * tags: novpn (SOCKS inbound, no TUN of its own) + the sing-box set
set -euo pipefail

OUT=""
# --arch amd64 (default, byte-identical behaviour to every earlier round) or
# arm64 (the native Windows ARM64 installer: GOARCH=arm64, no GOAMD64, no
# amd64 FMA floor — FMADD is baseline ARMv8 and nothing to gate).
ARCH="amd64"
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --arch) ARCH="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done
[ -n "$OUT" ] || { echo "usage: $0 --out <dir> [--arch amd64|arm64]" >&2; exit 2; }
case "$ARCH" in
  amd64|arm64) ;;
  *) echo "--arch must be amd64 or arm64" >&2; exit 2 ;;
esac

die() { echo "FATAL: $*" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BRIDGE="$ROOT/native/lanternbridge"

export GOTOOLCHAIN=local
GOV="$(go env GOVERSION)"
[ "$GOV" = "go1.26.10" ] || die "Go $GOV != pinned go1.26.10 (lanternbridge go.mod)"

# The pre-FMA floor (identical to build_native_desktop.sh): Go's amd64
# assembly math.Exp has a runtime-dispatched FMA path; disable it.
patch_go_math_exp_floor() {
  local exp_asm
  exp_asm="$(go env GOROOT)/src/math/exp_asm.go"
  [ -f "$exp_asm" ] || die "math FMA floor: $exp_asm not found"
  if grep -q '^const haveArchExp = true$' "$exp_asm"; then
    sed -i 's/^const haveArchExp = true$/const haveArchExp = false/' "$exp_asm" 2>/dev/null \
      || { chmod u+w "$exp_asm" && sed -i 's/^const haveArchExp = true$/const haveArchExp = false/' "$exp_asm"; }
    echo "[fma-floor] math.archExp disabled: $exp_asm"
  elif grep -q '^const haveArchExp = false$' "$exp_asm"; then
    echo "[fma-floor] math.archExp already disabled: $exp_asm"
  else
    die "math FMA floor: unexpected $exp_asm layout"
  fi
}
if [ "$ARCH" = "amd64" ]; then
  patch_go_math_exp_floor
fi

TAGS="novpn,with_gvisor,with_quic,with_wireguard,with_utls,with_grpc"
LDFLAGS="-s -w -checklinkname=0"

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
cd "$BRIDGE"
go mod download
go mod verify
echo "Radiance pin:"; grep '^github.com/getlantern/radiance ' go.sum | head -2

# Family Shield 2.1 — the SAME socks-auth patch as Android (build_lantern.sh).
RAD_PATCH="$ROOT/scripts/radiance-socks-auth.patch"
[ -f "$RAD_PATCH" ] || die "radiance patch not found: $RAD_PATCH"
RAD_SRC="$(go list -m -f '{{.Dir}}' github.com/getlantern/radiance)"
[ -d "$RAD_SRC" ] || die "radiance module dir not found"
SHIELD_MOD="$(mktemp -d)"
trap 'rm -rf "$SHIELD_MOD"' EXIT
cp -r "$RAD_SRC" "$SHIELD_MOD/radiance"
chmod -R u+w "$SHIELD_MOD/radiance"
patch -p1 --forward -d "$SHIELD_MOD/radiance" < "$RAD_PATCH" || die "radiance patch does not apply"
grep -q 'AETHONE_SOCKS_PASSWORD' "$SHIELD_MOD/radiance/vpn/boxoptions_novpn.go" || die "radiance patch not in effect"
# v1.2 «Lantern over WARP» (shared Radiance: the Windows sidecar refuses
# --upstream-socks — no own-process check — so here the patch is inert;
# applied so both platforms build ONE Radiance tree) — the sing-box detour through the sidecar's
# --upstream-socks (scripts/radiance-upstream-chain.patch, vpn/aethone_upstream.go).
# Applied ON TOP of the socks-auth patch; inert unless AETHONE_UPSTREAM_SOCKS
# is set (standalone Lantern = the same box as before).
RAD_CHAIN_PATCH="$ROOT/scripts/radiance-upstream-chain.patch"
[ -f "$RAD_CHAIN_PATCH" ] || die "radiance chain patch not found: $RAD_CHAIN_PATCH"
patch -p1 --forward -d "$SHIELD_MOD/radiance" < "$RAD_CHAIN_PATCH" || die "radiance chain patch does not apply"
grep -q 'aethoneChainOptions(&opts)' "$SHIELD_MOD/radiance/vpn/boxoptions.go" || die "radiance chain patch not in effect"
cp go.mod "$SHIELD_MOD/go.shield.mod"
cp go.sum "$SHIELD_MOD/go.shield.sum"
go mod edit -modfile="$SHIELD_MOD/go.shield.mod" -replace "github.com/getlantern/radiance=$SHIELD_MOD/radiance"
MODFILE="-modfile=$SHIELD_MOD/go.shield.mod"
echo "[radiance] socks-auth patch applied ($(sha256sum "$RAD_PATCH" | cut -c1-16)), upstream-chain patch applied ($(sha256sum "$RAD_CHAIN_PATCH" | cut -c1-16))"

# Host unit tests of the sidecar (incl. the round-32 bypass proxy) — never
# contact Lantern servers.
go test "$MODFILE" -tags="$TAGS" ./cmd/lanternsidecar
# S3.10 (item 16) — CI on a Windows runner runs only the tests above
# (natively: the Windows own-process check + the chained relay), no build.
if [ "${LANTERN_TEST_ONLY:-}" = "1" ]; then
  echo "[lantern] LANTERN_TEST_ONLY=1: tests done, no build"
  exit 0
fi
# The Windows-only files vet for the target (report-only: the build below
# is the gate; a vet finding is surfaced as a CI warning).
env GOOS=windows GOARCH="$ARCH" CGO_ENABLED=0 go vet "$MODFILE" -tags="$TAGS" ./cmd/lanternsidecar \
  || echo "::warning::go vet (windows/$ARCH) reported findings in cmd/lanternsidecar"

if [ "$ARCH" = "amd64" ]; then
echo "== building lantern.exe (windows/amd64, GOAMD64=v1, CGO off)"
env GOOS=windows GOARCH=amd64 GOAMD64=v1 CGO_ENABLED=0 \
  go build "$MODFILE" -trimpath -tags="$TAGS" -ldflags="$LDFLAGS" \
    -o "$OUT/lantern.exe" ./cmd/lanternsidecar
else
echo "== building lantern.exe (windows/arm64, CGO off)"
env GOOS=windows GOARCH=arm64 CGO_ENABLED=0 \
  go build "$MODFILE" -trimpath -tags="$TAGS" -ldflags="$LDFLAGS" \
    -o "$OUT/lantern.exe" ./cmd/lanternsidecar
fi
[ -s "$OUT/lantern.exe" ] || die "lantern.exe missing after go build"
head -c 2 "$OUT/lantern.exe" | grep -q 'MZ' || die "lantern.exe is not a PE image"

sha=$(sha256sum "$OUT/lantern.exe" | cut -d' ' -f1)
cat > "$OUT/manifest.json" <<EOF
{
  "os": "windows",
  "arch": "$ARCH",
  "component": "lantern-sidecar",
  "radiance": "$(sed -n 's/^\trequire github.com\/getlantern\/radiance //p; s/^require github.com\/getlantern\/radiance //p' go.mod | head -1)",
  "radiance_patch_sha256": "$(sha256sum "$RAD_PATCH" | cut -d' ' -f1)",
  "go": "$GOV",
  "tags": "$TAGS",
  "artifact": {"path": "lantern.exe", "sha256": "$sha", "bytes": $(wc -c <"$OUT/lantern.exe")}
}
EOF
cat "$OUT/manifest.json"
