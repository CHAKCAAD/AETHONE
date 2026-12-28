package com.chakcaad.aethone.shield

import java.security.SecureRandom

/// Family Shield — bypass path (A): the local SOCKS5 listeners.
///
/// Every tunnel core serves a SOCKS5 listener on 127.0.0.1 (1819–1822, and
/// Fox on 1824 = FoxPorts.FOX_SOCKS; 1823 is the user HTTP proxy default).
/// Loopback traffic never crosses the TUN, so ANY app on the phone can dial
/// such a listener directly and reach the internet without passing the
/// shield. The fix is per-session random SOCKS username/password: zeptun's
/// client already speaks RFC 1929 (`[handler.socks5] username/password`),
/// but the LISTENER must enforce it. Audit of the pinned cores, updated for
/// phase 2.1 (2026-11-28, source reading + patches in scripts/ — NOT device
/// tested; emulator e2e `scripts/shield_e2e_cores.sh` pending in CI):
///
/// | port | served by | guard in phase 2.1 | evidence |
/// |------|-----------|--------------------|----------|
/// | 1819 | Aether core socks server | own-process accept gate + per-session secret (`--loopback-gate <file>`, scripts/aether-loopback-gate.patch → `loopback_gate.rs`) | unpatched `socks.rs handshake()` always answers `[5, 0x00]`; the gate runs before any byte is served. Aether crate tests pass in CI; emulator proof pending |
/// | 1820 | Tor mode listener (aether `tor.rs` → `socks::bind_listener`) | own-process accept gate (same `loopback_gate.rs`) | as 1819; emulator proof pending |
/// | 1821 + Psiphon child port | psiphon-tunnel-core local SOCKS/HTTP proxy | RFC 1929 secret with `LocalProxyAuthLoopback` (scripts/psiphon-local-proxy-auth.patch removes the loopback exemption) | psiphon fork tests (incl. localProxyAuth_test.go) pass in CI; emulator proof pending |
/// | 1822 | Lantern sidecar (Radiance mixed inbound) | RFC 1929 secret via `--socks-auth-file` (scripts/radiance-socks-auth.patch); TCP-only (no UDP ASSOCIATE through it) | sidecar builds pass in CI; the core never got a real tunnel in CI so far — UNPROVEN |
/// | 1824 | Fox core (libfoxcore.so in :fox, FoxPorts.FOX_SOCKS) | tcp4 127.0.0.1 only + RFC 1929 mandatory in the core (per-session FoxSession credentials; no-auth never offered); TCP-only (UDP rejected). M4.3: runtime guard record fox.FoxPortGuard ("fox-core-auth") armed only while a Fox session holds the port, released on stop / unbind / :fox death | fox-core socks5 + host tests; FoxPortGuardTest (JVM, real ServerSocket); fox-r8 emulator job (minified APK, foreign no-auth probe) — not wired into the tunnel yet (feature flag off), UNPROVEN on a phone |
///
/// This table is documentation only. Family Shield never trusts it: a
/// listener counts as guarded only from runtime evidence
/// (LoopbackSession.guarded — a guard in force AND a refused probe from
/// another process), so [Listener.authCapable] stays false for every port
/// and [unprotected] is not consulted by the status.
object SocksAuth {
    enum class Listener(val port: Int, val tunnel: String, val authCapable: Boolean) {
        AETHER(1819, "aether", false),
        TOR(1820, "tor", false),
        PSIPHON(1821, "psiphon", false),
        LANTERN(1822, "lantern", false),
        FOX(com.chakcaad.aethone.fox.FoxPorts.FOX_SOCKS, "fox", false),
        ;

        companion object {
            fun byPort(port: Int): Listener? = entries.firstOrNull { it.port == port }
        }
    }

    data class Credentials(val username: String, val password: String)

    private const val ALPHABET = "abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"

    fun newCredentials(random: SecureRandom = SecureRandom()): Credentials {
        fun token(n: Int) = String(CharArray(n) { ALPHABET[random.nextInt(ALPHABET.length)] })
        return Credentials("ae" + token(14), token(32))
    }

    /// Ports the current tunnel exposes that can not enforce auth (the
    /// bypass stays open there).
    fun unprotected(ports: Collection<Int>): List<Int> =
        ports.filter { Listener.byPort(it)?.authCapable != true }.distinct().sorted()

    /// The `[handler.socks5]` lines zeptun needs when a listener enforces
    /// auth (RFC 1929, zeptun config `username` / `password`). Empty when
    /// [c] is null — the unchanged no-auth handshake.
    fun tomlLines(c: Credentials?): String {
        if (c == null) return ""
        require(c.username.all { it.isLetterOrDigit() } && c.password.all { it.isLetterOrDigit() })
        require(c.username.length in 1..255 && c.password.length in 1..255)
        return "username = \"${c.username}\"\npassword = \"${c.password}\""
    }
}
