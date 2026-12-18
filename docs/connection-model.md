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

* Recovery/failover: the supervisor gets exactly the gate's admitted set for
  the same intent, in the scorer's evidence order — a combined mode never
  becomes another structure or direction.
* Transient recovery re-announces the resolved route (the label survives).
* Revoke ends the AHRE session and supervisor at once.
* Known open items (release behavior, unchanged here): a protocol change while
  connected applies on the next connect; app reopen re-adopts the session
  without an AUTO failover context; Lantern tiles are shown on desktop where
  they fail with `platformLimit`.
