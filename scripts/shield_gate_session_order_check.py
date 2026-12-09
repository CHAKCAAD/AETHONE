#!/usr/bin/env python3
"""Family Shield 2.1: Psiphon / Lantern pass no tunnel traffic with the
shield on. Root cause and regression check.

Device log 0ee47b644975 (pid 28978), on every shield-on tunnel connect:

    I/AethoneVpn : zeptun up on socks 127.0.0.1:1821 ... loopback-gate=armed
    I/AethoneGate: loopback gate armed (session secret rotated)   <- AFTER

Root cause (source):
  * lib/connection/platform_engine_adapter.dart, the connect walk: step 1b
    invokes `startVpn` (tunnel mode) BEFORE the walk calls
    `_armLoopbackGate` (in the Lantern branch 2L and before coreStart).
  * AethoneVpnService.startTunnel reads LoopbackSession.current() when it
    builds zeptun's TOML `[handler.socks5] username/password`. At that point
    current() is the PREVIOUS connect's session (or null on the first
    connect), because arm() for this connect has not happened yet.
  * `loopbackGate` -> LoopbackSession.arm() then writes a NEW secret. The
    Psiphon child (aether psiphon.rs build_config: LocalProxyPassword +
    LocalProxyAuthLoopback) and the Lantern sidecar (--socks-auth-file) read
    the NEW secret when they start.
  * zeptun presents the OLD secret: RFC 1929 answers 01 01 (failure) and the
    flow is closed (handler.zig handshakeError AuthFailed -> EACCES). The
    walk's own probe (TunnelProbe) uses the credentials returned by the arm
    call, so the walk still reports Connected.
  * Aether's 1819 (masque/WARP) and 1820 (tor) listeners admit zeptun as an
    own-process socket (loopback_gate.rs decide(): Some(true) -> Own, no RFC
    1929 at all), so they work whatever zeptun presents. The common factor
    of the failing modes is the listener that checks the secret, not
    strict=sequential (that is only the psiphon/lantern handshake style).

The fix arms the gate once, before startVpn (walk step 1a), and passes that
same session's file to the core.

This script (1) replays zeptun's sequential handshake against an RFC 1929
listener holding the session secret, with the stale vs the current secret,
and (2) checks the walk's source order so the regression can not return.
Optional: `--log <logcat>` checks a device log for the bad ordering.
"""

import pathlib
import re
import sys

VER = 0x05
USER = b"aethone"


# ---------------------------------------------------------------- byte model
def zeptun_sequential_client(username: bytes, password: bytes):
    """zeptun (src/handler/socks5.zig + handler.zig, pipeline=false): the
    greeting alone; on method 02 the RFC 1929 message alone; then the
    request alone. Yields the messages it writes, receives replies."""
    greeting = bytes([VER, 2, 0x00, 0x02]) if username else bytes([VER, 1, 0x00])
    method = yield greeting
    if method == bytes([VER, 0x02]):
        auth = bytes([1, len(username)]) + username + bytes([len(password)]) + password
        status = yield auth
        if status[1] != 0x00:
            return "AuthFailed"
    elif method != bytes([VER, 0x00]):
        return "NoAcceptableMethod"
    name = b"example.com"
    reply = yield bytes([VER, 1, 0, 3, len(name)]) + name + bytes([1, 187])
    return "ok" if reply[1] == 0 else "Refused"


class SecretListener:
    """Psiphon child (LocalProxyAuthLoopback) / Lantern mixed inbound with
    Users: every client must pass RFC 1929 with the session secret."""

    def __init__(self, secret: bytes, own_process_admit: bool = False):
        self.secret = secret
        self.own = own_process_admit  # aether loopback_gate.rs: Admit::Own

    def serve(self, client):
        msg = next(client)
        methods = msg[2 : 2 + msg[1]]
        try:
            if self.own:
                msg = client.send(bytes([VER, 0x00]))
            else:
                if 0x02 not in methods:
                    client.send(bytes([VER, 0xFF]))
                    return "refused (no credentials offered)"
                msg = client.send(bytes([VER, 0x02]))
                ul = msg[1]
                user, pl = msg[2 : 2 + ul], msg[2 + ul]
                pw = msg[3 + ul : 3 + ul + pl]
                ok = user == USER and pw == self.secret
                msg = client.send(bytes([1, 0 if ok else 1]))
            client.send(bytes([VER, 0, 0, 1, 0, 0, 0, 0, 0, 0]))
        except StopIteration as done:
            return done.value
        return "?"


def replay() -> list:
    old = b"ab" * 32  # the previous connect's session (what zeptun holds)
    new = b"cd" * 32  # rotated by arm() AFTER zeptun started
    fails = []

    def run(listener, user, pw):
        return listener.serve(zeptun_sequential_client(user, pw))

    # the bug: zeptun on the stale secret, psiphon/lantern on the new one
    r = run(SecretListener(new), USER, old)
    print(f"psiphon/lantern, zeptun holds STALE secret : {r}")
    if r != "AuthFailed":
        fails.append("stale secret must fail RFC 1929")
    r = run(SecretListener(new), b"", b"")
    print(f"psiphon/lantern, zeptun holds NO secret    : {r}")
    if r != "NoAcceptableMethod":
        fails.append("no credentials must be refused")
    # why tor / masque kept working: aether admits zeptun as its own process
    r = run(SecretListener(new, own_process_admit=True), USER, old)
    print(f"aether 1819/1820 (own-process), stale      : {r}")
    if r != "ok":
        fails.append("own-process admission must ignore credentials")
    # the fix: one session, armed before zeptun starts
    r = run(SecretListener(new), USER, new)
    print(f"psiphon/lantern, zeptun holds SAME secret  : {r}")
    if r != "ok":
        fails.append("the current session secret must pass")
    return fails


# ---------------------------------------------------------------- source order
def walk_order(root: pathlib.Path) -> list:
    src = (root / "lib/connection/platform_engine_adapter.dart").read_text()
    fails = []
    calls = [m.start() for m in re.finditer(r"await _armLoopbackGate\(", src)]
    if len(calls) != 1:
        fails.append(f"expected exactly ONE _armLoopbackGate call in the walk, found {len(calls)}")
    vpn = src.find("invokeMethod<void>('startVpn'")
    lantern = src.find("await _startLantern(")
    core = src.find("_jobId = core.coreStart(")
    if min(vpn, lantern, core) < 0:
        fails.append("walk anchors (startVpn / _startLantern / coreStart) not found")
    elif calls and not (calls[0] < vpn < lantern and calls[0] < core):
        fails.append("the loopback gate must be armed BEFORE startVpn (zeptun reads "
                     "LoopbackSession.current() when it starts)")
    print(f"walk order: arm@{calls[:1]} startVpn@{vpn} lantern@{lantern} coreStart@{core}")
    return fails


def log_order(path: pathlib.Path) -> list:
    """Every 'zeptun up ... loopback-gate=armed' must follow its session's
    'loopback gate armed' (no rotation between them)."""
    fails = []
    last = None  # 'arm' | 'up'
    for line in path.read_text(errors="replace").splitlines():
        if "AethoneGate" in line and "loopback gate armed" in line:
            if last == "up":
                fails.append("secret rotated after zeptun started: " + line[:60])
            last = "arm"
        elif "zeptun up on socks" in line and "loopback-gate=armed" in line:
            last = "up"
        elif "tunnel down" in line:
            last = None
    return fails


def main(argv) -> int:
    root = pathlib.Path(__file__).resolve().parent.parent
    fails = replay() + walk_order(root)
    if "--log" in argv:
        lf = log_order(pathlib.Path(argv[argv.index("--log") + 1]))
        print(f"device log: {len(lf)} rotation(s) after zeptun start")
        fails += lf
    for f in fails:
        print("FAIL:", f)
    print("OK" if not fails else f"{len(fails)} failure(s)")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
