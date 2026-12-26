/// Phase 1.2 × IAPE finalization (decision 2) — how the UI tells terminal
/// engine failures apart. The engine reports a string code (with its own
/// message for the details sheet); a few codes are not "the connection
/// failed" at all and must never share the generic failure wording:
///
///  * [vpnConsentLost] — Android no longer lets AETHONE hold the VPN and the
///    automatic operation stopped: `tunnelRevoked` (onRevoke reached us, or
///    the native intent gate refused a step of an intent Android revoked —
///    another VPN app was chosen, Settings › Disconnect, consent withdrawn)
///    and `vpnConsentLost` (establish() returned null: AETHONE is no longer
///    the prepared VPN owner). The engine keeps the two codes apart for
///    diagnostics; to the user it is one state.
///  * [vpnPermissionDenied] — the user declined / cancelled OUR consent
///    dialog (or it timed out): `vpnPermissionDenied`. Not a revocation.
///  * [other] — everything else, including a normal establish() / start
///    error (`tunnelStartFailed`, `start-threw:…`), a dropped tunnel
///    (`tunnelDown`) or an exhausted Auto walk.
library;

enum EngineFailureKind { vpnConsentLost, vpnPermissionDenied, other }

/// The codes that mean "VPN ownership / consent lost" (see the library doc).
const Set<String> vpnOwnershipLossCodes = {'tunnelRevoked', 'vpnConsentLost'};

EngineFailureKind engineFailureKind(String? code) {
  if (code == null) return EngineFailureKind.other;
  if (vpnOwnershipLossCodes.contains(code)) {
    return EngineFailureKind.vpnConsentLost;
  }
  if (code == 'vpnPermissionDenied') return EngineFailureKind.vpnPermissionDenied;
  return EngineFailureKind.other;
}
