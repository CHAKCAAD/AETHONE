# Connection details (entry IP, port, SNI)

Once a connection is up, the home screen shows a one-line summary under the
status pill, for example `162.159.198.1:443 · www.cloudflare.com`. A tap
opens the **Connection details** sheet:

* **Entry**: one card per hop (MASQUE; Gool's outer hop; both hops of
  MASQUE-in-MASQUE; WireGuard; Psiphon's server), each with the IP, port,
  SNI and carrier/transport (`masque-h3 · UDP`, `masque-h2 · TCP`) when the
  source knows them, plus the obfuscation profile saved with the gateway.
* **Exit**: the exit IP, Cloudflare data centre, country and ping that the
  end-to-end probe measured through the tunnel.
* **Copy details** puts all of it on the clipboard as plain text.

**Settings › General › Support & diagnostics › Show details on connect**
(off by default) opens the sheet automatically each time a connection is
made.

## Where the data comes from

The app reads it once, right after it reports Connected, and retries once
after 2 s if nothing was found
(`PlatformEngineAdapter._harvestConnectionDetails`). Sources, best first
(`ConnectionDetailsParser.resolve`):

1. **The core's `[connection]` line.** `scripts/aether-connection-info.patch`
   makes Aether log one line per MASQUE hop once its data plane answered:

   ```
   [+] [connection] hop=masque carrier=masque-h3 transport=udp peer=162.159.198.1:443 sni=www.cloudflare.com
   ```

   The SNI is the one the handshake really sent (`sni::current()`, the same
   call `establish_masque` uses), which matters when `--masque-sni` lists
   several names. For the inner masque-in-masque hop it names the real
   gateway, not the local forwarder. The format is pinned by tests on both
   sides: the core's `connection_line` unit test and
   `test/connection_details_test.dart`.
2. **`aether/*lastconn.toml`**, which the stock core writes after choosing
   a gateway (`peer`, and for MASQUE `sni`, `carrier`, `profile`). It
   counts only when it was written after this connect started, so a stale
   file from an earlier session is never shown. The core does not write it
   for a forced (`--peer`) gateway, nor in the Gool and masque-in-masque
   modes.
3. **Stock log lines**: `[+] using cloudflare edge <ip:port>` (no SNI) and
   `[+] psiphon reached a server at <ip>` (no port).

The log is read through the existing `readCoreLog` channel. Only the bytes
the capture grew by since the connect began are parsed
(`ConnectionDetailsParser.sessionSlice`). If the capture rotated in
between, the whole tail is read and only the last line of each kind counts.

## Limits

* Tor's entry relay and Lantern's server address are not reported by their
  cores; those sessions show the exit only.
* The details are read once per connect. If the core silently moves to
  another gateway later in the same session (its own reconnect loop, with
  the app staying Connected), the sheet keeps the first gateway.
* Not yet verified on a device. To check on a phone, connect with MASQUE,
  open **Settings › General › Core logs** and look for the `[connection]`
  line, then compare it with the sheet.
