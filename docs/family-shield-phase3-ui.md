# Family Shield — phase 3 (Flutter UI)

Branch `feature/family-shield-phase3-ui` (from `feature/family-shield-phase2`
f6e4dbf). No merge, PR, release or version bump.

## Layers

| Layer | File | Role |
|---|---|---|
| Channel client | `lib/shield/shield_client.dart` | 1:1 calls of the real `aethone/family_shield` dispatcher (ShieldChannel.kt → ShieldAdmin.kt / FamilyShield.kt). Off Android every call answers `unsupported`; a channel failure answers `channel-failed`. No mock in lib/. |
| Models | `lib/shield/shield_models.dart` | Parses native answers. `ShieldStatusView.fromNative` is the ONLY state mapping. |
| Controller | `lib/shield/shield_controller.dart` | Holds the views, the parent session (token + expiry) and the gated-call protocol. |
| Pages | `lib/features/shield/*.dart` | Dashboard, onboarding, age profile, categories, app restrictions, domain rules, parent PIN, activity report, protection settings. |
| Strings | `lib/l10n/app_strings_shield*.dart` | Parts of `AppStrings`; the fa/en/ru/zh/tk tables are merged into the existing table (generated from one five-language source). |

Entry: Settings › categories › «Family Shield» — shown only on Android
(`ShieldClient().supported`); hidden on desktop / web.

## Status mapping

* **Protected** only when native `status.state == "protected"` AND the
  `reasons` list is present and empty. The `enabled` flag is never read for
  the state.
* `protected` with reasons / without a reasons list → **Degraded**
  (`inconsistent-state`).
* `degraded` / `inactive` / `validation_failed` → their own state; every
  native reason code is shown localized with its detail
  (`local-socks-exposed:1819,1822`, `ipv6-not-captured`,
  `per-app-exclusions:N`, `private-dns-strict`,
  `shield-snapshot-rejected:rc=…`, …). Unknown future codes render as
  «Other reason: <code>».
* status call failed / threw / unknown state → **Security Validation
  Failed** (`status-unavailable` / `unknown-state`).
* not Android → **Inactive** (`unsupported-platform`).

## Rule priority (display + semantics)

1 malware/phishing (mandatory) › 2 parent locked blocklist › 3 app
restrictions › 4 age categories › 5 parent allowlist (overrides categories
only) › 6 unknown-domain policy. Shown on the dashboard, highlighted on the
categories (4), apps (3) and domain-rules (2) pages.

## Design (synced with the default branch's settings redesign)

The shield pages are built only from the default branch's settings design
system (`ci-bootstrap/v4.4`, the blue-identity / r25–r30 settings redesign):
`SubPageFrame` (login-style header with the hero icon box flying from the
settings row), `SubSectionHeading` (accent-container chip + title + one-line
subtitle), `SubSectionCard` (elevated card tier + hairline, no shadow),
`SettingRowLayout` / `SettingsMetrics` rows, `AethSwitch`, `SettingSegmented`
pills, `SettingActionButton`, the reset dialog's look (`shieldConfirm`) and the
accent tokens (`accentContainer`, `accentInk`, `accentBorder`, `onAccent`) —
so light / night, the user's accent colour, RTL / LTR and the motion style all
follow the rest of the settings automatically.

## Parent lock and session

* The parent lock is a **pattern** (`pattern_lock.dart`): a 3×3 grid drawn
  like the phone's lock (dots 1..9 row-major, never mirrored in RTL; a stroke
  over an unvisited dot picks it up). Created by drawing it twice (step pills
  «1 of 2 / 2 of 2», «Start over»); a wrong drawing paints the path red,
  shakes the grid (the motion recipe's `shakeAmpRef`; none when animations
  are off) and gives the failure haptic. «Hide the pattern while drawing» is
  an option in Shield settings.
* No default: until `pinSetup`, the dashboard shows the setup entry and
  every gated call is refused natively (`pin-not-set` / `session-required`).
* `pinVerify` (pattern, or a legacy PIN) / `pinRecover` / `bioUnlock` open a
  5-minute native session; the token is passed on every gated call
  (ShieldAdmin.GATED, mirrored verbatim and checked by a test against the
  Kotlin source).
* Legacy installs (a numeric PIN set before the pattern lock): unlock asks
  that PIN, with a hint; Shield settings offers «Switch to a pattern lock».
* Session expiry: a locally expired token or a native `session-required`
  drops the session, shows «session expired» on the lock page, and the call
  is retried once after unlock.
* Backoff: `wrong-pin` → attempts left; `locked` / `lockedUntil` → countdown,
  grid / field disabled, no further native attempts.
* Recovery code shown once after setup / change; recovery → forced new
  pattern.
* Biometric unlock: optional, OFF by default, only on Android 11+ with a
  class-3 sensor; enabling shows the child-phone warning, then needs the
  pattern and the system prompt. The unlock page offers «Use fingerprint or
  face» next to the grid (the prompt opens by itself once). See
  family-shield-security.md §2.1.

## Activity report

Only the native aggregated `events` rows (gated) for 24 h / 7 d / 30 d, plus
the engine counters from `status` on the dashboard. No rows → empty state;
no session → locked note. No sample data in lib/.

## Not in this phase

* Profile change history (`history`) is wired in the client but has no
  screen.
* The channel is exercised on CI through widget tests against a Dart fake of
  the dispatcher (plus a source check that every Dart method is dispatched
  by the Kotlin side). The shield e2e (emulator) drives native through
  ShieldTestReceiver broadcasts, not through Dart; an `integration_test`
  run on the emulator was not added (it needs a second instrumented build in
  the e2e job).
