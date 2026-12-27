# Third-party notices

## Lantern / Radiance (feature/lantern-core)

- Project: https://github.com/getlantern/radiance
- License: GNU General Public License, version 3 (GPL-3.0)
- License text: [licenses/RADIANCE-GPL-3.0.txt](licenses/RADIANCE-GPL-3.0.txt)
- Go module pin: `github.com/getlantern/radiance v0.0.0-20261121161923-0c920c73b969`
  (see `native/lanternbridge/go.mod`)

The Android sidecar (`liblantern.so`) is built from `native/lanternbridge`
with Radiance's `novpn` build tag: Radiance's TUN inbound is replaced by a
loopback-only mixed SOCKS5/HTTP listener on `127.0.0.1:1822`. AETHONE stays
the sole owner of Android's VpnService and TUN (zeptun forwards to 1822).
Telemetry is off (`TelemetryConsent: false`).

GPL-3.0 section 13 / AGPL-3.0 section 13 explicitly allow combining
GPL-3.0 and AGPL-3.0 code; each part keeps its own license.

## MSN-GUARD lanternbridge

- Project: https://github.com/mbm110/MSN-GUARD (branch `feature/lantern-prototype`)
- License: GNU Affero General Public License, version 3 (AGPL-3.0) — same as AETHONE
- `native/lanternbridge/` is adapted from MSN-GUARD's `core/lanternbridge/`
  (module path, default ports 1822 / ephemeral control, `--autoconnect`).

Radiance brings its own transitive Go dependencies (pinned by
`native/lanternbridge/go.sum`). Each keeps its own license and notices;
before distributing a release APK, generate and review a complete
dependency-license inventory (e.g. `go-licenses report ./cmd/lanternsidecar`).

## Home Look 2 map data

### Natural Earth — 1:50m Admin 0 countries
- Files: `assets/map/world_50m.bin` (derived: Douglas-Peucker simplified,
  quantized to 0.01°, by `scripts/map/build_map_assets.py`).
- Source: https://www.naturalearthdata.com/ (GeoJSON mirror:
  https://github.com/nvkelso/natural-earth-vector).
- License: **public domain** («All versions of Natural Earth raster + vector
  map data found on this website are in the public domain» —
  https://www.naturalearthdata.com/about/terms-of-use/). Attribution is not
  required; credited here: "Made with Natural Earth."
- Boundaries are Natural Earth's de-facto depiction and carry no political
  statement by AETHONE.

### Cloudflare data-centre locations
- Files: `lib/connection/cf_colos.dart` (generated) and the snapshot
  `scripts/map/cloudflare_locations.json`.
- Source: Cloudflare's public endpoint https://speed.cloudflare.com/locations
  (IATA code, coordinates, country and city of each Cloudflare data centre).
- Use: factual lookup of the `colo=` field returned by Cloudflare's own
  `/cdn-cgi/trace` so the Home map can mark the exit point as an
  APPROXIMATE data-centre location. No license is stated by Cloudflare for
  this list; it is factual public data, bundled as a snapshot and never
  fetched at runtime.

### Map rendering
- Drawn on-device with Flutter `CustomPainter`; no tile server, no map SDK,
  no API key. The map itself makes no network request; the only runtime
  request is the disconnected-state IP lookup below.

### GeoJS — disconnected-state approximate location (IP-based)
- Service: GeoJS, `https://get.geojs.io/v1/ip/geo.json` (HTTPS only,
  keyless). Called **once per entry into the disconnected state**, only
  while no tunnel is up, with a 6 s timeout; a successful answer is reused
  in memory for 30 min. Turned off by the Appearance toggle «Show
  approximate location when disconnected» (then no request is made).
- Terms of Service (https://www.geojs.io/tos/, checked 2026-12-07): use
  must be lawful and non-abusive; no excessive request volume (GeoJS may
  throttle or block); provided "as is" / "as available", may change.
- Privacy (https://www.geojs.io/privacy/): GeoJS states it keeps no access
  logs, only anonymised error logs; traffic passes through Cloudflare. The
  request necessarily reveals the user's public IP address to GeoJS.
- Data: GeoJS credits MaxMind GeoLite2 for its GeoIP data. The result is a
  city-level estimate at best; AETHONE rounds it to 0.1° and always labels
  it "approximate (IP-based)". It is never persisted, logged or sent on.
- Details: `docs/HOME_MAP_IP_LOCATION.md`.

## Tor (Windows «Tor over WARP»)

- Project: https://www.torproject.org/ — Tor Expert Bundle 16.0.4,
  `tor-expert-bundle-windows-x86_64-16.0.4.tar.gz` from
  https://dist.torproject.org/torbrowser/16.0.4/ (sha256 pinned and verified
  in `.github/workflows/windows-installer.yml`).
- License: 3-clause BSD (Tor) plus the bundled libraries' own licenses
  (OpenSSL, libevent, zlib) — shipped verbatim as `tor\LICENSE-tor.txt`
  (the bundle's `docs/tor.txt`) beside `tor.exe` in the Windows installer.
- Shipped files: `tor.exe` and the GeoIP databases `tor\geoip`,
  `tor\geoip6` (the bundle's `data/` directory; MaxMind/IPFire-derived data
  under their own terms, see the Tor documentation). No pluggable transports
  from the bundle are shipped: in this mode tor.exe rides the WARP leg's
  loopback SOCKS listener and uses no bridges.

## Telegram Proxy (Windows `tgproxy\aethone-tgproxy.exe`)

The Telegram Proxy sidecar is a PyInstaller ONEDIR build. Its sources are
`native/tgproxy/` (the AETHONE launcher, AGPL-3.0) plus the pinned upstream
core and the Python packages below. The build verifies all of them: the
upstream per-file sha256 and every wheel by `--require-hashes`. Each component
keeps its own license. The texts are in `licenses/TGPROXY-*.txt` and are
shipped in the installed app as `tgproxy\licenses\*.txt`, with the upstream
license as `tgproxy\LICENSE-tg-ws-proxy.txt`. Details:
`docs/windows-telegram-proxy-packaging.md`.

| Component | Version | License | Text |
|---|---|---|---|
| tg-ws-proxy (Flowseal), `proxy/` core only, unmodified | v1.12.0 = `3fc8b9ee984fc36f52d59b2323735dc8d681864d` | MIT, © 2026 Flowseal | `licenses/TGPROXY-tg-ws-proxy-1.12.0-MIT.txt` |
| CPython (python.org Windows build): interpreter and stdlib, including its bundled bzip2, libffi, OpenSSL 3.0.16, zlib, libmpdec and xz (public domain) | 3.12.10 | PSF-2.0, plus the incorporated components' own licenses | `licenses/TGPROXY-CPython-3.12.10-LICENSE.txt` (the Windows build's LICENSE.txt, verbatim), `licenses/TGPROXY-CPython-3.12.10-incorporated-software.txt` |
| PyInstaller bootloader and runtime modules | 6.22.3 | GPL-2.0-or-later **with the bootloader exception**, which allows distributing the built program under any license | `licenses/TGPROXY-PyInstaller-6.22.3-COPYING.txt` |
| cryptography (with statically linked **OpenSSL 4.1.1** and Rust crates per its `sboms/`) | 51.0.1 | Apache-2.0 OR BSD-3-Clause; OpenSSL: Apache-2.0 | `licenses/TGPROXY-cryptography-51.0.1-LICENSE*.txt`, `licenses/TGPROXY-OpenSSL-Apache-2.0.txt` |
| cffi | 2.1.1 | MIT-0 | `licenses/TGPROXY-cffi-2.1.1-MIT-0.txt` |
| pycparser | 3.12 | BSD-3-Clause | `licenses/TGPROXY-pycparser-3.12-BSD-3-Clause.txt` |
| httpx | 0.28.1 | BSD-3-Clause | `licenses/TGPROXY-httpx-0.28.1-BSD-3-Clause.txt` |
| httpcore | 1.0.9 | BSD-3-Clause | `licenses/TGPROXY-httpcore-1.0.9-BSD-3-Clause.txt` |
| h11 | 0.16.0 | MIT | `licenses/TGPROXY-h11-0.16.0-MIT.txt` |
| h2 | 4.4.1 | MIT | `licenses/TGPROXY-h2-4.4.1-MIT.txt` |
| hpack | 4.2.0 | MIT | `licenses/TGPROXY-hpack-4.2.0-MIT.txt` |
| hyperframe | 6.2.1 | MIT | `licenses/TGPROXY-hyperframe-6.2.1-MIT.txt` |
| anyio | 4.16.0 | MIT | `licenses/TGPROXY-anyio-4.16.0-MIT.txt` |
| idna | 3.22 | BSD-3-Clause | `licenses/TGPROXY-idna-3.22-BSD-3-Clause.txt` |
| certifi (Mozilla CA bundle `cacert.pem`, unmodified) | 2026.11.20 | MPL-2.0; source at https://github.com/certifi/python-certifi | `licenses/TGPROXY-certifi-2026.11.20-MPL-2.0.txt` |
| typing_extensions | 4.16.0 | PSF-2.0 | `licenses/TGPROXY-typing_extensions-4.16.0-PSF-2.0.txt` |

Notes:

- Not shipped: upstream's tray app and updater (`windows.py`, `ui/`,
  `utils/`) and their dependencies (pyperclip, psutil, Pillow, customtkinter,
  pystray, Tcl/Tk). The headless core does not import them.
- Python's `vcruntime140*.dll` is Microsoft Distributable Code, the same
  runtime the app already ships app-local. See "Additional Conditions for this
  Windows binary build" in the CPython license file.
- Upstream pins cryptography 46.0.5. AETHONE uses 51.0.1 because 46.0.5 has
  no Windows ARM64 wheel; upstream's own core tests pass with it.

### tg-ws-proxy: credit and license

AETHONE's Windows Telegram Proxy is based on tg-ws-proxy by Flowseal:

- Project: https://github.com/Flowseal/tg-ws-proxy
- Version: v1.12.0, pinned at commit `3fc8b9ee984fc36f52d59b2323735dc8d681864d`
- License: MIT (SPDX `MIT`)
- License text source:
  https://github.com/Flowseal/tg-ws-proxy/blob/3fc8b9ee984fc36f52d59b2323735dc8d681864d/LICENSE

Our sincere thanks to Flowseal and all tg-ws-proxy contributors. Their work
is the basis of this feature.

The upstream license, copied exactly from the pinned commit:

```text
MIT License

Copyright (c) 2026 Flowseal

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### PyInstaller

The Telegram Proxy sidecar is built with PyInstaller 6.22.3
(https://pyinstaller.org/). PyInstaller is licensed under GPL-2.0-or-later.
The bootloader and related files embedded in the executable
(`bootloader/`, `PyInstaller/loader`) carry the **bootloader exception**,
which gives unlimited permission to embed them in other programs and to
distribute those combinations without any restriction coming from the use of
those files. The run-time hooks and additional run-time modules that may be
embedded are licensed under Apache-2.0. The rest of PyInstaller is a build
tool and is not shipped. Full terms:
`licenses/TGPROXY-PyInstaller-6.22.3-COPYING.txt`.
