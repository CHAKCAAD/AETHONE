# AETHONE loopback port plan (port plan 2, Fox M4.3)

Owner decisions (2026-12-28): **Fox SOCKS = 1824**, **HTTP proxy default =
1823 (unchanged)**, **Tor HTTP front default 1824 → 1826**. A migration must
never silently change a user's own setting.

## 1. The plan

| Port | Listener | Kind | Platforms | Single source of truth |
|------|----------|------|-----------|------------------------|
| 1819 | Aether main SOCKS5 (`--bind`, WARP leg) | fixed | Android, Windows, Linux | Kotlin `SocksAuth.Listener.AETHER`; Dart `transport_modes.dart` endpoints; Rust `lib.rs` default |
| 1820 | Aether Tor SOCKS (`--tor-bind`) / tor.exe SocksPort (Windows Tor over WARP) | fixed | all | `SocksAuth.Listener.TOR`; `tor.rs` default; `tor_exe.dart` |
| 1821 | Aether Psiphon SOCKS (`--psiphon-bind`) | fixed | all | `SocksAuth.Listener.PSIPHON`; `psiphon.rs` `DEFAULT_BIND` |
| 1822 | Lantern sidecar mixed SOCKS/HTTP | fixed | Android, Windows | `SocksAuth.Listener.LANTERN`; `lantern_text.h kDefaultSocksPort`; `lanternbridge` flag default |
| 1823 | `--http-proxy` default (user-configurable) | user default | all (Dart) | Dart `kDefaultHttpProxyPort` (mirror `FoxPorts.DART_HTTP_PROXY_DEFAULT`) |
| 1824 | **Fox SOCKS5** (libfoxcore.so in `:fox`) | fixed | **Android only** | Kotlin `FoxPorts.FOX_SOCKS`; Dart `kFoxSocksPort` (pinned to each other by `FoxPortPlanTest`) |
| 1825 | `--psiphon-http` default (user-configurable) | user default | all (Dart) | Dart `kDefaultPsiphonHttpPort` |
| 1826 | `--tor-http` default (user-configurable; was 1824) | user default | all (Dart) | Dart `kDefaultTorHttpPort` |
| 1443 | Windows Telegram proxy (MTProto) default | user default (1024–65535, or auto) | Windows only (base `ci-bootstrap/v4.4` ≥ #47) | `TgProxyPortInput.defaultPort`, `telegram_proxy_text.h kPreferredPort` |

`kReservedLocalPorts = {1819, 1820, 1821, 1822, 1824}`: no user-chosen HTTP
front port (`--http-proxy`, `--tor-http`, `--psiphon-http`) is ever passed to
the core on one of these. This set is shared by Android and Windows (one Dart
code path); Windows has no Fox listener today, so on Windows 1824 is reserved
for consistency only (see §4).

Single source of truth: Kotlin `FoxPorts` (fox/FoxPorts.kt) owns the Fox
number and mirrors the Dart defaults; Dart `core_pro_settings.dart` owns the
user defaults and the reserved set. Dart can not import Kotlin, so
`FoxPortPlanTest` / `FoxPortConflictTest` read the Dart source and pin every
mirrored constant (incl. `kLegacyTorHttpPort`). The engine ports 1819–1822
stay where they were (Rust/Go/C++ defaults + Dart endpoints + `SocksAuth`);
`SocksAuth.Listener` is the Kotlin table for them and `FoxPorts.ENGINE_SOCKS`
is pinned to it.

## 2. Migration of the Tor HTTP front port (1824 → 1826)

### The problem
Every pre-M4.3 build wrote the whole pro map on each save (`toJson` writes
`torHttpPort` even when it is the default). A stored `torHttpPort: 1824`
therefore means either "never touched" (old default) or "the user typed
1824"; the blob carries nothing that tells them apart. The first
implementation (a2441aba) rewrote every stored 1824 to 1826 on load, which
can silently change a user's own choice — not allowed.

### Options considered

| Option | What it does | Pros | Cons |
|--------|--------------|------|------|
| A. Blind rewrite on load (a2441aba) | 1824 → 1826 always | zero friction for untouched users | silently changes a user's choice; violates the owner rule |
| B. Bump the blob schema and rewrite "old-schema 1824" | treat any pre-plan blob's 1824 as default | simple | same ambiguity, just renamed; older readers (blob v3) are affected by a schema bump |
| C. Heuristic: rewrite only when `torHttp == false` | the port is inert while the front is off | fewer prompts | still a guess (a user can set the port and switch the front off); silent |
| D. **Provenance field + keep unknown + runtime resolution (chosen)** | new `torHttpPortOrigin` (`default` / `user` / `legacy`); an unknown-provenance 1824 is KEPT as `legacy`; at runtime `--tor-http` is withheld while the port is reserved, the Tor page shows why and offers an explicit one-tap "Use 1826" | never changes a user value without a user action; Fox and Tor can never both bind 1824; future default moves become safe (only `default`-origin values follow) | an untouched legacy user who switches the Tor front on sees a notice and taps once |

**Chosen: D** — the only option that is safe by construction.

### Rules (`resolveStoredTorHttpPort`, lib/connection/core_pro_settings.dart)

| stored `torHttpPortOrigin` | stored `torHttpPort` | loaded as |
|---|---|---|
| `default` | any | (`kDefaultTorHttpPort` = 1826, `default`) — never user-edited, follows this build's default |
| `user` | p | (p, `user`) — kept exactly |
| `legacy` | p | (p, `legacy`) — sticky until the user acts |
| absent / unknown | absent or not an int | (1826, `default`) |
| absent / unknown | **1824** | (**1824**, `legacy`) — NOT rewritten |
| absent / unknown | any other p | (p, `user`) — differs from the old default, so it was typed |

* Writes: `toJson` writes the effective origin; a value that does not match
  what its origin implies (field set directly) is written as `user`, so a
  non-default value is never lost to a later default move.
* User actions: typing a port → `setTorHttpPortByUser` (origin `user`); the
  notice's button → `useDefaultTorHttpPort` (1826, origin `default`); the Pro
  "reset section" resets port **and** origin (registry path
  `pro.torHttpPortOrigin`).
* Runtime: `AetherArguments.proArgs` passes `--tor-http` only when
  `isValidHttpProxyPort(port) && port != httpProxyPort` (unchanged rule; 1824
  is reserved), so a 1824 front is never started.
  `AetherArguments.proPortNotices` logs `tor-http front NOT started:
  127.0.0.1:1824 is reserved for Fox SOCKS (1824) … (origin legacy|user)` at
  session start; the Tor page shows `errPortFox` + "Use 1826". Same for the
  Psiphon front and (UI error only) the HTTP proxy.
* Idempotent: the resolver is a fixed point on its own output; load→save→load
  gives byte-identical blobs (test M6).
* Downgrade / rollback: `torHttpPort` stays a plain int holding the real
  value (no sentinel encoding), so an older build reads exactly the user's
  port. An older build drops `torHttpPortOrigin` on its next save; on
  re-upgrade the value is re-classified by the "absent" rows — never changed
  (a never-touched 1826 becomes `user` 1826: it keeps working, it just would
  not follow a FUTURE default move). Blob `v`/`schema` are not bumped.
* Never deletes a setting: only one key is added; every other pro key is
  round-tripped (test M10).

## 3. Tests

Dart (`flutter test`):
* `test/port_plan_migration_test.dart` — M1 fresh install, M2 untouched
  (provable), M2b origin default follows the build default, M3 1824 + user
  flag, M4 unknown-provenance 1824 kept, M5 custom values untouched, M6
  idempotence (3 load/save cycles, every case), M7 downgrade/rollback, M8 user
  actions, M9 safety net, M10 no key deleted, `localFrontPortIssue` ⇔ adapter.
* `test/port_plan_runtime_test.dart` — Tor+Fox with 1824 stored (all Tor
  overlays: `--tor-http` withheld, notice names Fox, setting kept), front off
  → no notice, default/custom passed, one-tap fix, Psiphon / HTTP proxy on
  1824, HTTP proxy 1823 + Tor 1826 together, registry changed/reset, widget
  tests (Tor page en/fa: notice + button, nothing changes until the tap;
  Psiphon page).
* `test/core_pro_settings_test.dart` — the old "1824 → 1826 on load"
  expectation replaced by "kept as legacy".

Kotlin JVM (`:app:testDebugUnitTest --tests 'com.chakcaad.aethone.fox.*'`,
real loopback `ServerSocket` binds):
* `FoxPortConflictTest` — plan numbers + Dart pin (incl. no blind rewrite in
  the Dart source), Tor front alone, Fox alone, Tor+Fox, HTTP proxy+Fox,
  1823/1824/1825/1826 at once, Tor-front-on-legacy-1824 vs Fox in both bind
  orders (E_CONFIG usage refusal, no hold / front bind refused, Fox keeps
  serving), foreign process on 1824, 20 interleaved start/stop cycles, STOP
  during an active SOCKS connection, crash (binderDied) and restart.
* `FoxPortPlanTest` (cycle 2) — constant single-sourcing, Dart pin, disjoint
  sets, busy port at START, start/stop cycles.

## 4. Platform scope

* **Android**: Fox (1824) + all engines + the Dart plan. Fox is behind its
  feature flag and not yet wired into the tunnel.
* **Windows**: no Fox listener (libfoxcore is Android-only). The Dart plan is
  shared, so 1824 is reserved there too: a Windows user with the Tor front ON
  at a legacy 1824 sees the notice and taps once (Windows "Tor over WARP"
  runs tor.exe and strips `--tor-http` anyway; torOnly/torReverse use it).
  The Windows Telegram proxy (base, default 1443) does **not** consult
  `kReservedLocalPorts`; a user can pick 1819–1826 there — see risks.
* **Linux/macOS**: engine ports only (no Fox).

## 5. Inventory (fox-m4.3-port; base `ci-bootstrap/v4.4` @ 1f78fee1 for the Telegram proxy rows)

Owner column = who owns the number (where it must change if it ever moves).
"mirror" = a copy pinned by a test; "doc" = comment/doc only.

| Port(s) | Where (file:line) | Lang | Role | Owner |
|---|---|---|---|---|
| 1824 | android/app/src/main/kotlin/com/chakcaad/aethone/fox/FoxPorts.kt:36 `FOX_SOCKS` | Kotlin | **source** of Fox SOCKS | Fox (FoxPorts) |
| 1819–1822 | fox/FoxPorts.kt:39 `ENGINE_SOCKS` | Kotlin | mirror of SocksAuth rows (pinned) | Fox |
| 1823/1825/1826 | fox/FoxPorts.kt:43–45 `DART_*_DEFAULT` | Kotlin | mirrors of Dart defaults (pinned by FoxPortPlanTest) | Dart settings |
| 1824 | fox/FoxPorts.kt:53 `DART_TOR_HTTP_LEGACY_DEFAULT` | Kotlin | mirror of `kLegacyTorHttpPort` (pinned by FoxPortConflictTest) | Dart settings |
| 1824 | fox/FoxSession.kt:30 `FOX_SOCKS_PORT = FoxPorts.FOX_SOCKS` | Kotlin | reference | Fox |
| 1819–1822, 1824 | shield/SocksAuth.kt:32–36 `Listener` rows (FOX → FoxPorts) | Kotlin | Family Shield listener table | Shield |
| 1824 | android/app/src/debug/.../fox/FoxPocReceiver.kt:26 | Kotlin | debug PoC default (via FoxSession) | Fox (debug) |
| 1819 | AethoneVpnService.kt:592 `socksPort`, :721 `EXTRA_PORT` default | Kotlin | zeptun target default | VPN service |
| 1819 | CoreHoldService.kt:50, :67 | Kotlin | held port default | VPN service |
| 1819 / 1822 | MainActivity.kt:293, :540 (1819), :586 (1822) | Kotlin | channel arg defaults | platform channel |
| 1819 / 1822 | shield/ShieldTestReceiver.kt:144, :180, :208, :233, :250 | Kotlin | shield e2e test hook defaults | Shield (test hook) |
| 1822 | LanternSidecar.kt:25 | Kotlin | doc | Lantern |
| 1823 | lib/connection/core_pro_settings.dart:205 `kDefaultHttpProxyPort` | Dart | **source** HTTP proxy default (unchanged) | Dart settings |
| 1824 | core_pro_settings.dart:66 `kFoxSocksPort` | Dart | mirror of FOX_SOCKS (pinned) | Fox |
| 1825 | core_pro_settings.dart:61 `kDefaultPsiphonHttpPort` | Dart | **source** | Dart settings |
| 1826 | core_pro_settings.dart:60 `kDefaultTorHttpPort` | Dart | **source** (was 1824) | Dart settings |
| 1824 | core_pro_settings.dart:73 `kLegacyTorHttpPort` | Dart | old Tor default (migration input) | Dart settings |
| 1819–1822, 1824 | core_pro_settings.dart:195 `kReservedLocalPorts`; :239 `isValidHttpProxyPort` | Dart | reserved set / validator | Dart settings |
| — | core_pro_settings.dart:79 `TorHttpPortOrigin`, :121 `resolveStoredTorHttpPort`, :170 `localFrontPortIssue`, :900 toJson, :1005 fromJson | Dart | migration + runtime issue | Dart settings |
| 1823/1825/1826 | core_pro_settings.dart kProRanges `httpProxyPort`/`torHttpPort`/`psiphonHttpPort` (1024..65535) | Dart | clamp ranges | Dart settings |
| from settings | lib/connection/platform_engine_adapter.dart:775 (`--http-proxy`), :908 (`--tor-http`), :915 (`--psiphon-http`), :729 `proPortNotices`, :3328 notice log | Dart | what reaches the core | adapter |
| 1819 | platform_engine_adapter.dart:332 `--bind 127.0.0.1:1819`, :1572 `_activePort`, :6536/:6572 defaults | Dart | engine port | adapter |
| 1819/1820/1821/1822 | lib/connection/transport_modes.dart:62–217 `socksEndpoint` | Dart | per-mode endpoints | transport modes |
| 1819/1820/1821/1822 | lib/connection/hybrid_routing.dart:144–165 `HybridTunnel` | Dart | hybrid tunnel ports | hybrid routing |
| 1819/1822 | lib/connection/shadow/shadow_capability.dart:275–276 | Dart | shadow mode | shadow |
| 1819/1820 | lib/connection/tor_exe.dart:20–55 | Dart | Windows tor.exe (doc + ports) | Windows Tor |
| — | lib/features/settings/core_pro_pages.dart:1836 (tor port edit → user origin), :1867 `_HttpPortRow` (notice + Use default) | Dart | UI | settings UI |
| — | lib/features/settings/core_pro_registry.dart:328 (`pro.torHttpPortOrigin` reset path) | Dart | registry | settings UI |
| 1819–1822, 1824 | lib/l10n/app_strings_corepro.dart `pro.errPort`, `pro.errPortFox`, `pro.useDefaultPort` (generated by scripts/gen_pro_strings.py:65–67) | Dart | strings | l10n |
| 1822 | lib/l10n/app_strings.dart:793/1232/1669/2104/2545 `lanternTelegramDesc` | Dart | doc string | l10n |
| 1819 | native/aether/aether/src/lib.rs:123, cli.rs:23, api.rs:470 | Rust | aether `--bind` default | aether |
| 1820 | native/aether/aether/src/tor.rs:43 | Rust | `--tor-bind` default | aether |
| 1821 | native/aether/aether/src/psiphon.rs:14 `DEFAULT_BIND` | Rust | `--psiphon-bind` default | aether |
| (user) | aether `--tor-http` / `--psiphon-http` / `--http-proxy` | Rust | bound only when the app passes them | aether |
| 1822 | native/lanternbridge/bridge.go:91, cmd/lanternsidecar/main.go:54 | Go | Lantern SOCKS default | Lantern |
| 1822 | desktop_shared/lantern_text.h:19 `kDefaultSocksPort`, lantern_windows.h:39 | C++ | Windows Lantern | Windows |
| 1819 / 1822 | windows/runner/engine_channel_windows.cpp:427 / :350 | C++ | channel defaults | Windows |
| 1819 | linux/runner/engine_channel_linux.cc:195 | C++ | channel default | Linux |
| (config) | AETHONE-fox-core internal/socks5/server.go:69 (comment "1823 in production"), README.md:66, docs/CORE-API-2.md:44 | Go/doc | **stale docs**: the core binds whatever `listen_port` the app sends (1824); no default in code | fox-core |
| 1819–1822, 1824 | scripts/device-test/lib.sh:25–26 `FOX_SOCKS_PORT`, `SOCKS_PORTS` | sh | device evidence | device-test |
| 1819–1822 | scripts/device-test/README.md:19–20, collect.sh:37, matrix.sh:6, socks-probe.sh:3 | sh/doc | still say 1819–1822 (lib.sh list includes 1824) | device-test |
| 1819/1822 | scripts/shield_e2e.sh, scripts/shield_e2e_cores.sh | sh | shield e2e | Shield CI |
| 1819 | .github/workflows/native-ci.yml:2596 | yaml | shield e2e step | CI |
| 1443 | (base) desktop_shared/telegram_proxy_text.h:47 `kPreferredPort`, lib/connection/telegram_proxy_client.dart:267 `defaultPort` | C++/Dart | Windows Telegram proxy default | Windows TGP |
| 1024–65535 | (base) telegram_proxy_client.dart:270 `minUserPort`, :274 `parseUser`; telegram_proxy_text.cpp:837 `ChoosePort` (0 = auto: last auto port, 1443, else ephemeral) | Dart/C++ | user port: **no reserved-port check** | Windows TGP |
| 1024–65535 (UDP) | (base) native/tgproxy/aethone_tgproxy.py:897 `_bind_random_port` | Python | transient UDP DNS query sockets on 0.0.0.0 | Windows TGP |
| — | (base) PR #51 MASQUE H3 IPv6 wheel lock | Dart | no port constants | — |

Base scan result: no new constant in 1819–1826 on `ci-bootstrap/v4.4`
@ 1f78fee1 (PRs #47–#51). `core_pro_settings.dart` and `SocksAuth.kt` are
unchanged on base since the merge-base 2fab4b92. The only new listener is
the Windows Telegram proxy (default 1443, no clash); its user-chosen port is
not checked against 1819–1826 (risk, Windows-only, no Fox there).
