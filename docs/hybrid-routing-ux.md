# Hybrid Routing UX — per-protocol app routes (2026-12-15)

Branch `feature/hybrid-routing-ux` (base `ci-bootstrap/v4.4` @ `5aa91ac2`).
A settings/UX change only: the routing engine, the four hybrid protocols (six since v1.2 — the Lantern pair, see lantern-hybrid.md),
their tunnel topology and route order, HybridRouter / HybridPolicy, TCP/UDP,
fake-IP / domain routing and tunnel chaining are untouched.

## 1. The real routes (from code)

`lib/connection/hybrid_routing.dart` → `HybridRouting.profileOf`; the engine
takes `tunnels[0]` as route 0 (default) — `HybridRouter.Config.defaultTunnel`,
`HybridPolicy.decide` → `Decision.Route(0, null)`.

| protocol (UI name) | main route — every app (default, route 0) | second route — chosen apps |
|---|---|---|
| `psiphonChain` (Psiphon over WARP) | WARP → Psiphon, `127.0.0.1:1821` | WARP, `:1819` |
| `psiphonReverse` (WARP over Psiphon) | Psiphon → WARP, `:1819` | Psiphon, `:1821` |
| `torChain` (Tor over WARP) | WARP → Tor, `:1820` | WARP, `:1819` |
| `torReverse` (WARP over Tor) | Tor → WARP, `:1819` | Tor, `:1820` |

## 2. Problems of the old screen

1. Every app row offered BOTH routes as equal segments, including the
   default one — picking the main route for an app looked like a choice but
   only pinned it to the route it already had (and silently made it beat
   website rules).
2. The picker asked for «one route for the selection» before the apps, so
   «add app» did not say what adding means.
3. The entry was hidden unless a hybrid protocol was selected: an inactive
   protocol could not be prepared, and the four profiles' separate lists
   were invisible.
4. No overview of «who goes where», no counts, no clear/reset, no copy.
5. Route labels relied on `→`/`·` glyphs the bundled font lacks (device
   falls back to a system font; tests render tofu).
6. Technical data (ports) was the first thing on the page.

## 3. New model shown to the user

* Every app uses the protocol's **main route**.
* The user chooses only the apps that take the **second route**.
* Unchosen apps stay on the main route. Each protocol keeps its own list;
  editing one never changes another; choosing apps for a protocol never
  activates it.

`lib/connection/hybrid_app_selection.dart` maps this onto the unchanged
rule model: «chosen» = an enabled `app` rule on the second route (exactly
what the old editor wrote when the non-default segment was tapped), with a
deterministic id `app:<package>`. Website / IP rules are never touched by
app operations.

## 4. Storage and migration

No new key and no rewrite: the v1.1.0 key `aethone.settings.hybridRules.v110`
(`profile name → rules`) was already per protocol. Existing blobs load
unchanged and are READ as picks; older app rules that are not «chosen»
(pinned to the main route, switched off, or on a missing route) are kept
exactly as they are, still work as before, and are listed under «From an
earlier version» with remove / remove-all. Re-saving writes the same
document (tested). Reverting the branch needs no data migration.

## 5. Screens

* Settings › Routing: «Hybrid routing» is always listed (Android) with the
  four protocols — logo, name, **Active** badge on the selected one, chosen
  app avatars + «N apps on the second route».
* Per-protocol page: protocol switcher (edit any of the four in place),
  status card with a two-lane route map (main lane for all other apps,
  second lane with the chosen apps), a plain explanation, where/when the
  choices apply (inactive / proxy mode / live), chosen apps with remove,
  Choose/Edit apps, Copy from another protocol, Clear (with Undo),
  legacy rules, websites & IPs (the v1.1.0 editor, unchanged), technical
  details (ports, engine status), Reset this protocol (confirm + Undo).
* App picker: route hint, search, All / Chosen / Installed / System
  filters, chosen apps first (stable order), lazy bounded list, animated
  check, count, unselect-all, Save (N), unsaved-changes guard.

* Settings main page, Routing row: the hybrid part counts the ACTIVE
  protocol only, with chosen apps, website/IP rules (switched on) and
  rules from an earlier version kept apart («Hybrid: 2 apps on route 2,
  1 site/IP rules, 2 older rules»); with no hybrid protocol active it says
  «N protocols set up, not active». It no longer adds up every enabled rule
  of every protocol (`HybridAppSelection.summaryOf`).
* Glyphs: IRANYekanX has no → ← · — –. Route hops are drawn with the route
  map's chevron icon (`HxRouteLabel`, `HxArrowText`, mirrored in RTL);
  separators use • (and ، ؛ in Persian) via `hxFontSafe`.
* The protocol switcher scrolls the edited chip into view on open and on
  every switch (only the chip row scrolls).

All strings: `lib/l10n/hybrid_ux_strings.dart` (fa/en/ru/zh/tk), separate
from `app_strings.dart` to avoid conflicts with concurrent work.

## 6. Tests

* `test/hybrid_routing_ux_test.dart` — routes table, selection semantics
  per protocol, determinism, legacy rules, copy, store independence,
  switching, migration, UI flows, semantics, 5 locales × 3 widths.
* Boundary: the test pins `android/app/src/test/resources/hybrid/app_selection_policies.json`
  (the exact `policyJson` per protocol for a UI selection) and checks the
  live `hybridRoutingUpdate` call sends it; the JVM test
  `HybridAppSelectionBoundaryTest.kt` runs that file through
  `HybridRouter.parse → HybridPolicy.build → decide` (CI `routing.*`).
* `test/zz_hybrid_ux_shots_test.dart` — PNGs when `HR_SHOTS_DIR` is set.
* `test/hybrid_routing_finalize_test.dart` — no glyph missing from the
  bundled font (read from its `cmap`) on the hybrid pages in fa/en;
  editing an inactive protocol while connected (store and UI) leaves the
  active protocol, the connection state, the in-memory and persisted
  active rules and every document sent to the engine byte-identical (the
  store re-sends the unchanged active document after any edit — a no-op
  for HybridRouter.update); switcher chip in view (fa/en, 280–402 dp).
* JVM tests log each test (`build.gradle.kts` testLogging) so CI logs show
  the routing suites' counts.
