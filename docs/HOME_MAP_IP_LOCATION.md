# Home Look 2 map — disconnected-state location (IP-based)

Owner round 25 replaced the device-location (GPS / Android COARSE
location) source with a **public-IP geolocation lookup**.

## What changed
- `ACCESS_COARSE_LOCATION` was removed from `AndroidManifest.xml`; the app
  declares **no location permission** at all.
- `LocationBridge.kt` and the `aethone/location` MethodChannel were deleted,
  with the rationale dialog, the «Allow» action and every permission state.
- `lib/features/home/map/ip_location_provider.dart` holds the seam:
  `IpLocationProvider` (abstract, faked in tests) and
  `GeoJsIpLocationProvider` (production).

## Behaviour
| Connection state | Map shows | Network |
|---|---|---|
| connected | exit point (Cloudflare colo, approximate) or exit country | none (from the in-tunnel trace) |
| reconnecting | last exit, dimmed | none |
| starting / connecting / disconnecting | neutral | none; an in-flight lookup is aborted |
| **disconnected** | approximate IP-based position (pin) | **one** HTTPS GET to GeoJS per entry, unless a < 30 min cached answer exists |
| failed | cached IP position if any, else neutral | none (a tunnel could still be half-up) |

- Timeout 6 s, body capped at 16 KB, HTTPS only; every error → neutral map.
- The lookup is started only in the plain `disconnected` state, so it leaves
  through the normal network, outside the tunnel. It is aborted as soon as
  the state leaves rest, and its late answer is discarded.
- Rounded to 0.1° (~11 km) on arrival, in memory only, never persisted.
- No caption is drawn on the home screen (owner decision); the label
  "Your approximate location (IP-based)" is the map's accessibility label
  and the Appearance setting explains the source.
- Setting: Appearance → Home map → «Show approximate location when
  disconnected» (default on, persisted under the existing key
  `aethone.settings.homeMapDeviceLocation`). Off ⇒ no request at all.

## Service terms (GeoJS)
See `THIRD_PARTY_NOTICES.md` → "GeoJS". Summary: keyless, HTTPS, no
published rate limit but excessive use may be throttled; lawful,
non-abusive use only; as-is. GeoJS says it keeps no access logs.
