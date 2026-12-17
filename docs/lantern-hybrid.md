# Lantern ⇄ WARP hybrids — «Lantern over WARP» and «WARP over Lantern» (v1.2)

Two combined protocols beside the Psiphon/Tor pairs, built from the two
engines AETHONE already ships: the in-process **Aether core** (WARP) and the
**Lantern sidecar** (`liblantern.so`, native/lanternbridge → getlantern/radiance
→ sing-box). Standalone Lantern is unchanged.

| ProtocolId | UI name | Traffic order | Exit | zeptun default target |
|---|---|---|---|---|
| `lantern` | LANTERN | Device → zeptun → Lantern → Internet | Lantern server | 127.0.0.1:1822 |
| `lanternChain` (LOW) | LANTERN OVER WARP | Device → zeptun → Lantern → WARP → Internet (Lantern's server connections ride WARP) | Lantern server | 127.0.0.1:1822 |
| `lanternReverse` (WOL) | WARP OVER LANTERN | Device → zeptun → WARP → Lantern → Internet (WARP's connections ride Lantern) | WARP (Cloudflare) | 127.0.0.1:1819 |

Naming follows the existing pairs: `xxxChain` = «X over WARP» (WARP is the
bottom layer), `xxxReverse` = «WARP over X» (X carries WARP).

## 1. Architecture

### Lantern over WARP (`lanternChain`)

1. The Aether core starts as a normal WARP job on **127.0.0.1:1819** with
   the Lantern family's own base protocol (`CoreSettings.lanternLegProtocol`,
   all five legs run verbatim; no `--upstream`, no `--handshake-via`).
2. The walk waits for the 1819 listener **and** an end-to-end probe through
   1819 (`_bringUpWarpForLantern`). Only a proven WARP lets Lantern start.
3. The sidecar starts with `--upstream-socks 127.0.0.1:1819` (Kotlin
   `LanternSidecar.upstreamArgs` accepts only `127.0.0.1:<port>`). Before
   anything listens it:
   * validates the address (loopback IP literal only) and, under the Family
     Shield gate, uses the **same** `--socks-auth-file` session secret
     (RFC 1929 user `aethone`) the Aether loopback gate demands from another
     process — no new secret, nothing secret in argv;
   * performs a SOCKS5 greeting (+auth) against 1819 (`upstream.check`);
   * binds **127.0.0.1:14985** (radiance/bypass `ProxyPort`) itself and
     relays every CONNECT through 1819 (UDP ASSOCIATE refused). Failing to
     bind is **fatal**: radiance/bypass dials directly only when nothing
     listens there, so an unbound port would let Radiance's config fetch,
     domain fronting and smart dialer go around WARP. The relay admits only
     sockets of the sidecar's own process (`/proc/self/fd` identity check,
     `ownprocess_linux.go`), so no other app can borrow the authenticated
     road into WARP;
   * exports `AETHONE_UPSTREAM_SOCKS[/_USERNAME/_PASSWORD]` for the patched
     Radiance (`scripts/radiance-upstream-chain.patch`,
     `vpn/aethone_upstream.go`): every sing-box outbound/endpoint with a
     dialer gets `detour = aethone-upstream` (a SOCKS5 outbound to 1819 with
     a 127.0.0.1 source bind), the `direct` outbound is **replaced** by that
     SOCKS5 outbound (sing-box forbids a detour on `direct`), the DoH
     resolver `dns_local` is detoured, servers added later
     (`hostaccess.go`) and the offline URL-test box (`vpn.go`) are chained
     too. A malformed/non-loopback setting fails the box build (fail closed).
4. The shared listener wait + end-to-end probe then gate **Connected** on
   1822 (a request that crossed Lantern **and** WARP).

### WARP over Lantern (`lanternReverse`)

1. The sidecar starts first, standalone (no upstream), on **127.0.0.1:1822**.
2. The walk waits for 1822 **and** an end-to-end probe through it
   (`_bringUpLanternCarrier`). A Lantern that fails here fails the walk —
   the Aether core is never started, so WARP can never dial Cloudflare
   directly.
3. The Aether core starts with `AETHER_UPSTREAM=socks5://[aethone:<secret>@]127.0.0.1:1822`
   in the **process environment** (never argv; the core logs only the
   address; removed again in `_hardCleanup`). In the pinned core a
   configured upstream carries every core dial (WARP API, its DNS, the
   carrier) with no direct fallback (`aether/src/upstream.rs`). MASQUE is
   forced to HTTP/2 (`lanternHybridCore`), and WireGuard / GOOL Classic —
   which need UDP to Cloudflare — map to MASQUE exactly like the
   Psiphon/Tor reverse modes (`AetherArguments.lanternEffectiveLeg`). The
   Lantern settings page shows this mapping on the WOL row and under the
   base picker; nothing is hidden.
4. The listener wait + probe gate Connected on 1819.

### Listeners, ports, auth

| Port | Owner | Mode(s) | Bind | Auth |
|---|---|---|---|---|
| 1819 | Aether core (socks5) | LOW (WARP leg, Lantern's upstream + WARP alternate route), WOL (default route) | 127.0.0.1 | Loopback gate: own-process sockets free; another process (the sidecar) only with RFC 1929 `aethone` + session secret |
| 1822 | Lantern sidecar (sing-box mixed inbound / routed front) | all Lantern modes (LOW default, WOL carrier + Lantern alternate route) | 127.0.0.1 | Session secret when the gate is armed (`radiance-socks-auth.patch`) |
| 14985 | Lantern sidecar chained bypass relay | LOW only | 127.0.0.1 | Own-process sockets only (else refused); relays CONNECT through 1819 |

No new port was reserved: 1819/1822 are the existing Aether/Lantern ports
and 14985 is Radiance's own bypass port. Both 1819 and 1822 must be free
before a new hybrid session binds (`_lanternHybridOtherPort`).

## 2. Lifecycle

| Event | LOW | WOL |
|---|---|---|
| First process | Aether core (WARP) | Lantern sidecar |
| Ready = | 1819 listening + end-to-end probe through 1819 | 1822 listening + end-to-end probe through 1822 |
| Second process | sidecar `--upstream-socks 127.0.0.1:1819` (greets 1819, binds 14985 before Radiance init) | Aether core with `AETHER_UPSTREAM` → 1822 |
| Connected = | 1822 listening + end-to-end probe (crosses Lantern and WARP) | 1819 listening + end-to-end probe (crosses WARP and Lantern) |
| First process fails | walk fails `coreExited` / `engineStartTimeout` / `endToEndProbeFailed`; sidecar never started | walk fails `lanternStartFailed` / `engineStartTimeout` / `endToEndProbeFailed`; core never started |
| Second process fails | `_hardCleanup` stops both; never shown connected | `_hardCleanup` stops both |
| Mid-session death | the tick polls the Aether job **and** the sidecar; either dying → `engineClosed` → both stop. A dead WARP makes every Lantern dial fail (no direct outbound exists) | same; a dead Lantern makes the core's upstream dials fail (no direct fallback) |
| Disconnect order | sidecar first (top), then the WARP job | WARP job first (top), env secret removed, then the sidecar |
| Reconnect | waits until 1819 **and** 1822 refuse before binding (no stale listener serves the new chain); the Android sidecar `start()` always `stop()`s a previous process | same |
| Ports busy | 1819/1822 busy → listener wait times out → fail; 14985 busy → sidecar exits (fail closed) | 1822/1819 busy → fail |
| Network loss | existing engine behaviour (probe strikes → reconnect walk); no fallback to another protocol | same |

The TUN (zeptun) is established at the start of the walk as for every
protocol; the UI stays «connecting» until the final end-to-end probe passes,
so a partial chain is never shown as connected. A SMART/Auto session never
picks a Lantern hybrid (`IapeCandidates` records stats only).

## 3. TCP / UDP / DNS (what the code does — not device-measured)

| | Lantern | LOW | WOL |
|---|---|---|---|
| Device TCP | → 1822 → Lantern server | → 1822 → Lantern server connection carried through WARP (sing-box detour) | → 1819 → WARP (MASQUE over HTTP/2) whose carrier connection rides Lantern 1822 |
| Device UDP | Lantern UDP switch (sing-box mixed inbound) | Same switch; Lantern's UDP to its server goes as SOCKS5 UDP ASSOCIATE to Aether 1819 | **None** — `tcpOnly` (zeptun drops/refuses UDP, like the other reverse modes) |
| Under Family Shield | TCP only (`LanternGate`: sing-box's UDP relay re-latches to any loopback sender) | TCP only for the device; Aether's gate also refuses to latch UDP from another process, so Lantern's UDP-based server transports cannot cross WARP — sing-box then uses its TCP transports | TCP only |
| DNS | zeptun fake-IP → names reach 1822 → resolved by Lantern (server side) | Same; the sidecar's own DoH (`dns_local`) and `dns_remote` both leave through WARP | fake-IP → names reach 1819 → resolved by Aether through WARP (over Lantern) |
| Radiance control traffic | direct (bypass) | through 14985 → 1819 (WARP) | direct (sidecar is the bottom layer) |
| Routing area `[direct]` rules | the user's explicit direct rules leave from the sidecar (as before) | from the sidecar's routed front (user's explicit choice) | from the Aether core (user's explicit choice) |

No UDP or DNS-leak claim is made beyond this code-level description; a
device capture was not possible here (no device/emulator).

## 4. Settings

* `CoreSettings.lanternLegProtocol` (JSON key `lanternLegProtocol`,
  default MASQUE): the Aether base of both Lantern hybrids. Independent of
  `psiphonLegProtocol` and `torLegProtocol`. A pre-1.2 blob has no key and
  takes MASQUE; the legacy single `aetherLegProtocol` is deliberately not
  migrated into it.
* Lantern location: exit country in Lantern and LOW; in WOL it picks the
  Lantern server carrying WARP (the exit is WARP). v1.2.1: the home wheel
  is a selector in all three modes. Under WOL the pick rides `--location`
  at start only; a change applies on the next connect (a live `/select`
  would cut the WARP carrier), and no Lantern country is published as
  the exit.
* v1.2.1 fix (owner device log, 2026-12-16): neither Lantern hybrid passes
  `--exit-loc`. Under WOL the stale WARP wheel pick went out as the WARP
  exit pin and the core dropped every validated tunnel («exit location DE
  does not satisfy the requested policy»).
* v1.2.1 UI: the Lantern settings page opens on the exit location (the
  «Lantern modes» list is retired). Protocol sheet, compact style: pairs at
  the frame's card size; Auto is the one full-width card; Lantern, Tor and
  Psiphon are one column each (only / chain / reverse). Gallery style:
  Lantern | low | wol row.
* Lantern UDP: Lantern and LOW; WOL is TCP only.
* Compatible (sequential) SOCKS handshake and the connect budget: all three.

## 5. Hybrid routing

| Profile | Default route (all apps) | Alternate (chosen apps) |
|---|---|---|
| LANTERN OVER WARP | WARP → Lantern · 1822 | WARP · 1819 |
| WARP OVER LANTERN | Lantern → WARP · 1819 | Lantern · 1822 |

Both listeners live for the whole session, so both routes are real.
Rules are stored per profile (`ProtocolId.name`), exactly like the other
four profiles.

## 6. Platforms

* **Android**: supported (`LanternPlatform.hybridSupported`).
* **Windows**: the sidecar exists, but the hybrids are refused with
  `platformLimit` before any engine work: the chained 14985 relay depends
  on the `/proc/self/fd` own-process check (the Windows sidecar refuses
  `--upstream-socks`), and the Windows runner passes no upstream.
  Standalone Lantern on Windows is unchanged. The Radiance chain patch is
  still applied on Windows (one Radiance tree for both; inert without
  `AETHONE_UPSTREAM_SOCKS`).
* **Linux**: Lantern is not supported (unchanged); the hybrids are refused.

## 7. Native changes (scope and reason)

* `native/lanternbridge/cmd/lanternsidecar/upstream.go`, `ownprocess_*.go`,
  `main.go` (`--upstream-socks`), `bypassproxy.go` (chained relay mode):
  needed because Radiance's own HTTP stacks bypass sing-box and dial
  through radiance/bypass.
* `scripts/radiance-upstream-chain.patch` (applied after
  `radiance-socks-auth.patch` in both build scripts;
  `scripts/check_radiance_patches.sh` guards it in CI): needed because
  sing-box's outbounds otherwise dial the Lantern servers directly.
* No Aether core change: the pinned core already supports
  `AETHER_UPSTREAM` with RFC 1929 credentials.
