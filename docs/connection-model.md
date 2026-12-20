# AETHONE connection model (feature/ahre, 2026-12-18)

One rule: **the user's choice reaches the engine unchanged, and Auto frees
only what the user explicitly handed over.** The full read-only audit behind
this redesign (D1–D16) is kept with the AHRE evidence; this file is the
contract the code and tests enforce.

## 1. What the user chooses

| Knob | Values | Stored | Owner of "Auto" |
|---|---|---|---|
| Protocol tile | AUTO, 5 WARP tiles, Tor ×3, Psiphon ×3, Lantern ×3 | `aethone.settings.protocol` | AUTO tile → IAPE |
| Combined-mode base (per family: Tor, Psiphon, Lantern) | `LegMode.manual` + leg, or `LegMode.auto` | `CoreSettings.{tor,psiphon,lantern}LegMode` + `…LegProtocol` | AHRE (test builds) |
| Route scope (manual tile) | fixed / shape / compatible / extended | `aethone.settings.ahreScope` | AHRE (test builds) |
| MASQUE transport | H3 / H2 (+ explicit permission to switch) | `CoreSettings.h2Transport`, `ahreAllowTransportSwitch` | never automatic without permission |
| Overlay location, Tor bridges, Psiphon region | auto / pinned | family settings | the core itself |

Migration: blobs without `…LegMode` are **manual**; nothing becomes Auto by
upgrade. While Auto is on, the manual leg is kept for switching back.
Auto is offered in the UI and honored by the engine only where the AHRE
orchestrator is compiled in (`AhreFlags.orchestrator`, test builds); in
release the manual leg runs and no Auto option is shown.

## 2. Route = what really runs

`RouteCandidate(family, shape, transport, leg)`:

* `leg` ∈ {masque, wireguard, gool, goolClassic, mim}; UDP legs (wireguard,
  goolClassic) ride `WarpTransport.wireguard`, the others H3/H2.
* Reverse shapes ("WARP over X") are dialled through a TCP-only carrier: the
  core refuses UDP legs and forces HTTP/2 (`lib.rs needs_udp_to_warp`,
  L216/L242), so only `reverse:h2` with masque/gool/mim exist. The user's
  UDP pick on a reverse runs MASQUE (`RouteTiles.effectiveLeg`).
* Keys: the pre-existing four-part keys are unchanged for MASQUE/WireGuard
  legs; gool/gc/mim add a fifth part (`r1:tor:chain:h3:gool`).

## 3. Who decides

* **AUTO tile** → IAPE ladder (WARP tiles + Lantern alone), evidence-ordered,
  same in release and test builds.
* **Manual tile, scope Fixed, base Manual** → the manual connect, exactly.
* **Combined tile, base Auto** (scope Fixed) → AHRE walk over the same family
  and direction on admitted legs; no first-place bias for the old leg.
* **Manual tile, scope ≠ Fixed** → AHRE walk inside the scope; combined
  routes of a family with a manual base run that base only.

Policy Gate is the only admission authority (privacy never drops, disabled
families and battery saver respected, H2/H3 lock, leg lock, structure lock).

## 4. Execution

`_connectInner` derives *everything* (overlay flag, Lantern two-process
bring-up, leg, port, hybrid policy, args) from one value: the pinned tile of
the attempt (`legOverride`) or else the selection, plus the attempt's
`baseLeg`. Each attempt's window is that route's own manual budget, bounded
by the walk's single absolute deadline.

## 5. Lifecycle

* **Session spec (D4).** Connect freezes the protocol tile, connection
  mode, every family's base (leg + LegMode), H2/H3, scope and the
  transport-switch permission (`_SessionConfig`). Every walk, recovery,
  failover and learning record of that session reads them; locations,
  routing and split-tunnel apps stay live. A change while connected
  applies on the next Connect: the home label keeps naming the running
  session, and a notice offers an explicit Reconnect (never automatic).
* Recovery/failover: an IAPE (AUTO tile) session fails over with IAPE; an
  AHRE session is supervised by AHRE (behind its flag; else manual
  semantics); a manual session is never re-dialled. The supervisor gets
  exactly the gate's admitted set for the frozen intent, in the scorer's
  evidence order — a combined mode never becomes another structure or
  direction.
* Transient recovery re-announces the resolved route (the label survives).
* Revoke ends the AHRE session and supervisor at once.
* **Reopen (D5).** The adapter writes an active-session descriptor (tile,
  resolved protocol, base, Lantern hybrid, owner, port, mode, native
  session id) when a session it started reaches Connected, and clears it
  when the session ends. On adopting a live service after a reopen the
  label and the Lantern hybrid shape are restored only when port, mode and
  native session id all match; the adopted session is manual-pick (no
  engine owns a recovery it did not start in this process).

## 6. One decision contract for IAPE and AHRE

| Who | Decides | Reads | Writes |
|---|---|---|---|
| IAPE | the AUTO tile's protocol (incl. MASQUE H2/H3: the transport is part of the protocol the user handed over) | `aethone.iape.store.v1` | IAPE attempts + every session's stats |
| AHRE | routes for a manual tile with a wider scope, and the base of a combined tile in base Auto | `aethone.ahre.store.v2` key, schema v3 | its own walks only |
| Policy Gate | admission for every AHRE route (privacy, structure, leg, transport) | the frozen intent | — |

The owner is fixed per session (`SessionDescriptor.owner`), so the two
engines never act on one session. Their evidence stays separate: IAPE
evidence seeds AHRE once as family-level priors; AHRE never feeds IAPE.

## 7. Learning keys (D7)

* AHRE: concrete keys carry family, shape, transport and base leg. v2
  documents (written before every attempt ran as itself) are folded into
  their `p1:<family>:<shape>` prior at half weight on load; concrete
  learning restarts.
* IAPE: gool/mim are kept per transport (`gool-h3`/`gool-h2`,
  `mim-h3`/`mim-h2`); the old transport-less record seeds both at half
  weight, once, without its breaker. Combined tiles stay stats-only.

## 8. Settings the core may not use (D9)

* Upstream proxy: passed to every Aether mode (plain, chain, only,
  reverse — Tor/Psiphon come up through it first). Not used by Lantern and
  its hybrids, nor where the Windows bypass relay owns the upstream; Tor
  needs a socks5 upstream. The settings page names the reason.
* Handshake-via: only MASQUE/gool/mim on HTTP/3 and the AUTO tile; never a
  combined mode (it would start a Psiphon helper outside the chain and
  re-pin psiphonChain's region). The settings page says so.
* Reverse modes always run HTTP/2 and their argv says `--h2`.

## 9. Platform capability (D8)

`LanternPlatform.runs(tile)` is the one check: Lantern alone needs the
sidecar (Android, Windows), the Lantern hybrids Android only. The protocol
sheet dims an unrunnable tile and explains it, the button cycle skips it,
a stored pick is kept (the walk refuses it with `platformLimit`). Android
is unaffected.

## 10. Defaults and labels (2026-12-19)

* **Hybrid Base = Auto** by default for all six combined tiles (where the
  orchestrator exists; release keeps the manual leg). A fresh install, an
  unset value and a value that was only the old implicit default read as
  Auto; a value the user chose on the family page (`legModeExplicit`) is
  kept.
* **Smart Auto H2/H3 switching = on** by default (explicit user value kept
  via its marker). It is honored by BOTH engines: IAPE's AUTO ladder
  offers the other MASQUE transport only when on; AHRE's Policy Gate admits
  the other transport only when on. Fixed rules stay: reverse modes are
  always H2; gool/mim follow the user's transport.
* **Standalone Psiphon** (`--psiphon-only`, key `psiphonOnly`) is an IAPE
  candidate of the AUTO tile with a slow-start window (30–120 s), scored
  and failed over like every candidate; no hybrid is added.
* **Connected label**: a combined session is labelled by its combined
  protocol only (from the running session, never a later pick); its base
  is not shown.
* **AHRE requested route**: the route the user picked is attempted first
  while it has no attempt of its own on this network; another route's
  success or a family/shape prior never stands in for an attempt. Only
  this walk's preflight measuring the route's OWN wire as blocked may let
  another route lead (M8 design).
