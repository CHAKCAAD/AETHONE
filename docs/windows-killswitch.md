# Windows Kill Switch — design for review (NOT implemented)

Status: **proposal, awaiting the owner's approval.** No filter of any kind is
installed by this branch. Owner constraints (2026-12-21): no destructive
change, no persistent filters on any machine until the final design and the
recovery path are approved.

## 0. What exists today (audited)

* zeptun's Windows TUN installs a **dynamic** WFP session per TUN
  (`src/route/wfp.zig`, `strict` mode): permit aethone.exe, permit the
  Wintun interface, block **all IPv6** connects, block **port 53**. It does
  **not** block IPv4 to the physical NIC: routes send IPv4 to the TUN, but an
  app that binds to the physical interface (IP_UNICAST_IF, a game's
  "network adapter" option, a VPN-aware downloader) leaves outside the
  tunnel. And the filters die with the TUN, so **every reconnect, failover
  and core crash is an open window**: the OS routes revert to the physical
  NIC until the next TUN is up.
* The UI says the kill switch is "not enforced on desktop" — true today.

## 1. Requirements

| # | Requirement |
|---|---|
| R1 | While the user's session is on and the switch is on, no packet of a non-AETHONE process leaves except through the TUN — including during reconnect, failover, protocol switch and a core crash. |
| R2 | The machine can **never** be left permanently without internet by a bug, a crash, an uninstall, a deleted folder or a lost UI. |
| R3 | AETHONE's own processes (the core dial, the bypass relay that carries the user's "direct" choices, child cores) keep working. |
| R4 | No bypass: physical-NIC binding, IPv6, DNS (53/853), Teredo/ISATAP/6to4, other tunnels. |
| R5 | Removal is complete and verifiable (by provider GUID), from the app, the tray, a standalone tool and the uninstaller. |
| R6 | Honest UI: what is protected, what is not, and what happens on crash. |

## 2. Options evaluated

| Option | R1 reconnect | R1 after AETHONE crash | R2 lock-out risk | Verdict |
|---|---|---|---|---|
| A. Keep zeptun's per-TUN filters, add v4 block | no (die with TUN) | no | none | insufficient |
| B. Route tricks (keep Wintun routes, blackhole route when down) | partial (routes only; bound sockets bypass) | routes vanish with the adapter | low | not a firewall — fails R4 |
| C. Windows Firewall rules (INetFwPolicy2, outbound block default) | yes | yes (persistent) | **high** (rules survive everything; users "reset firewall" and lose their own rules) | rejected: global policy change, hard to scope, conflicts with corporate GPO |
| D. **Own WFP provider, dynamic session held by aethone.exe for the whole user session** | **yes** | no — BFE removes everything when the process dies (fail-open) | **none by construction** | **recommended default** |
| E. Own WFP provider, persistent filters (not BOOTTIME) | yes | **yes** (survives crash + reboot) | real; needs the recovery chain below | opt-in "Always-on lockdown" only |
| F. Kernel callout driver | yes | yes | high + signing/HLK cost | rejected (cost, risk, no gain over D/E) |

**Recommendation: D as the Kill Switch, E later as an explicit opt-in
"Always-on lockdown" mode, both from one filter plan.** D satisfies R1 for
everything except AETHONE itself dying, with *zero* lock-out risk; the UI
states that limit plainly (Android has the same split: the in-app hold vs
the system's Always-on + lockdown).

## 3. The filter plan (shared by D and E)

Own provider GUID + own sublayer (weight 0xFFFF), layers
`ALE_AUTH_CONNECT_V4/V6` and `ALE_AUTH_RECV_ACCEPT_V4/V6`. Built by a pure
function (`FilterPlan Build(const GuardConfig&)`, unit-tested on the host)
and applied in one WFP transaction (all or nothing).

| Weight | Action | Condition | Why |
|---|---|---|---|
| 15 | permit | loopback (`FWP_CONDITION_FLAG_IS_LOOPBACK`) | the front, PAC, relay, cores' SOCKS listeners |
| 14 | permit | app id = aethone.exe | the core's upstream dial, the bypass relay (= the user's per-app / [direct] choices leave *through AETHONE*, so they keep working without permitting those apps) |
| 14 | permit | app id = each child core by **absolute install path** (psiphon.exe, tor.exe, lantern.exe…) | R3; never a bare name |
| 13 | permit | local interface = Wintun LUID (re-added on every TUN up) | R1: everything else must use the tunnel |
| 12 | permit | DHCPv4 (UDP 68→67), DHCPv6 (546→547), ICMPv6 NDP types 133–136 to link-local/multicast | keep the physical link alive (lease renewal) so the hold can end cleanly |
| 11 | permit (optional, default OFF) | RFC1918, 169.254/16, fe80::/10, local multicast/broadcast | "Allow local network" (printers, NAS, casting) — the user's toggle |
| 0 | **block** | everything else, v4 and v6 | R1 + R4 (physical binding, IPv6, Teredo/ISATAP, 53/853 all fall here) |

Notes:
* Block wins over permit across sublayers (WFP arbitration), so another
  product's permit cannot open a hole in ours; only a *hard permit* in a
  higher sublayer can (documented; not under our control).
* DNS needs no special rule: the Wintun adapter's DNS is reached through the
  TUN permit; any other port-53 or DoT is blocked by the default block.
* The System Proxy mode has no TUN: there the switch would block every app
  that ignores the proxy. Proposal: Kill Switch is offered in **Tunnel mode
  only** (same as Android), and the System Proxy page explains why.

## 4. Lifecycle (option D)

```
 Off ──Connect(switch on)──▶ Arming ──guard installed──▶ Guarding ◀──TUN up (permit LUID)
                               │ (before the core starts:              │
                               │  no gap at session start)             │ reconnect / failover /
                               ▼                                       ▼ core crash
                         install failed ──▶ connect refused       Holding (TUN down; internet
                         (honest error, nothing half-applied)      blocked except AETHONE)
                                                                      │
  user Disconnect / switch off / quit from tray ◀─────────────────────┘
        └─▶ Release: FwpmEngineClose (dynamic) → BFE deletes all
  aethone.exe crash / killed ─▶ BFE deletes all (fail-open, by construction)
```

* Holding never times out while the switch is on (Android's rule); the tray
  and the home screen show "Protection hold — internet blocked" with one
  action: "Disconnect and restore internet".
* The guard session is independent of zeptun's per-TUN session, so a TUN
  restart cannot drop it.

## 5. Recovery chain for option E (only if approved later)

Persistent filters are tagged with our provider GUID and carry provider data
`{installPath, armedAt, version}`. Removal paths, each sufficient alone:

1. **Every AETHONE start** reconciles: persistent filters present but no
   lockdown intent recorded → removed before the UI shows.
2. **Tray / app**: "Restore internet" (one click, no session needed).
3. **Standalone tool** `aethone-netrestore.exe` (tiny, no Flutter, no
   network) installed **outside** the app folder in `%ProgramData%\AETHONE\`
   plus a Start-menu shortcut "AETHONE — Restore internet" (elevated). It
   only does `FwpmFilterDeleteByKey` / sublayer / provider delete by GUID and
   prints what it removed.
4. **Uninstaller** runs the same removal first, then deletes the tool last.
5. **Orphan guard**: a logon scheduled task (highest privileges) runs the
   tool in `--if-orphaned` mode: if the `installPath` in the provider data no
   longer exists (folder deleted, broken update), it removes everything.
6. Documented manual escape for support (`netsh wfp show filters` to see,
   the tool to remove — note `netsh advfirewall reset` does **not** remove
   third-party WFP filters).
7. Never `FWPM_FILTER_FLAG_BOOTTIME`: boot-time filters apply before BFE and
   are the one form a bug can turn into an unrecoverable machine.
8. Enabling lockdown requires autostart on and shows the recovery shortcut
   location before the first arm.

## 6. Test plan (no risk to any user machine)

1. Host unit tests of the pure plan: every row above, LAN toggle, child-core
   paths, IPv6 on/off, weights unique, no BOOTTIME flag, provider GUID on
   every object.
2. **CI on the ephemeral `windows-latest` runner** (admin, thrown away after
   the job) with a *scoped* plan — the same code, plus a remote-address
   condition limiting every rule to test targets (e.g. 1.1.1.1/32, a local
   test server), so the runner's own connection is never cut:
   * blocked target unreachable from powershell, reachable from the
     permitted test exe (app-id permit works);
   * Wintun-LUID permit with a test Wintun adapter;
   * dynamic: `TerminateProcess` on the holder → target reachable again
     within 1 s (BFE cleanup proven);
   * persistent (E): kill holder → still blocked → `aethone-netrestore.exe`
     → reachable; orphan mode with a deleted install path → removed;
   * enumeration by provider GUID returns zero objects at the end.
3. Manual VM pass (Hyper-V / Windows Sandbox) of the full, unscoped plan
   before any release.

## 7. Implementation order (after approval)

1. `guard_plan.{h,cpp}` (pure) + host tests.
2. `windows_guard.{h,cpp}` (dynamic tier D) + scoped CI test job.
3. Wire to the existing kill-switch setting (Tunnel mode), hold UI, tray.
4. Only on a separate approval: tier E + `aethone-netrestore.exe` + its CI
   tests + installer/uninstaller hooks.

---

## Implementation status — option D, stage 1 (2026-12-21)

Built: `guard_plan.{h,cpp}` (pure plan), `windows_guard.{h,cpp}` (dynamic
WFP session), the relay's own-process-only mode, and
`.github/workflows/windows-guard-test.yml`. **Not yet wired** into the
connect flow and **not enabled** in the Windows UI (`ProtectionChannel`
stays Android-only) until the owner reviews the results below.

Scoped runner test (run 50784957611, windows-latest): 28/28 PASS — block
(TCP + UDP), own-image permit, out-of-scope untouched, TUN-interface permit,
hold after SetTun(0), second guard refused with nothing left and the first
intact, release, refused plan, WFP failure (missing image) leaves nothing,
**crash (TerminateProcess) → BFE removed every object**, normal exit
without Release → nothing left; netsh audit: 0 objects.
BFE loss: **NOT TESTED** — `net stop BFE` is refused on the runner (BFE
kept running), so the watchdog's lost/re-arm path is unproven.

### Policy versus the routing modes

| Mode / route | Behaviour under the Kill Switch |
|---|---|
| TUN, tunnelled traffic | passes through the TUN-interface permit |
| TUN, per-app excluded apps / hybrid "direct" / [direct] domains | leave through the bypass relay inside aethone.exe (permitted image). The relay then serves only aethone.exe's own clients, so no other program can use its loopback port to escape. |
| TUN, [direct] CIDRs (route excludes) | the app's own packets go to the physical NIC: permitted only to those CIDRs (narrow rows; a /0 is refused) |
| Protection hold (reconnect / failover / core crash, no TUN) | everything blocked except loopback, aethone.exe + child cores, DHCP/NDP — direct routes included, because they need the TUN's route callback |
| System Proxy mode | Kill Switch not offered (it would cut every app that ignores the proxy) |
| aethone.exe itself | always permitted: the core's upstream dial and the relay. Its own direct traffic is limited to what the routing policy sends to the relay. |
