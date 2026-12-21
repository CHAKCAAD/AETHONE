# Third-party notices

## Lantern / Radiance (feature/lantern-core)

- Project: https://github.com/getlantern/radiance
- License: GNU General Public License, version 3 (GPL-3.0)
- License text: [licenses/RADIANCE-GPL-3.0.txt](licenses/RADIANCE-GPL-3.0.txt)
- Go module pin: `github.com/getlantern/radiance v0.0.0-20261220140122-f31be2dfd8fc` (upgrade round 2026-12; was 0c920c73b969)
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
