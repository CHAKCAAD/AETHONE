"""Tests for the AETHONE tg-ws-proxy launcher (no network needed).

Run from the repo root after fetching the pinned upstream core:
    python native/tgproxy/fetch_upstream.py
    python -m unittest discover -s native/tgproxy/tests -v
(or pytest native/tgproxy/tests). TGPROXY_UPSTREAM overrides the location
of the extracted upstream tree (default native/tgproxy/build/upstream).
"""

from __future__ import annotations

import asyncio
import hashlib
import io
import json
import os
import re
import socket
import struct
import subprocess
import sys
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = os.path.dirname(HERE)
UPSTREAM = os.environ.get("TGPROXY_UPSTREAM", os.path.join(PKG, "build", "upstream"))
LAUNCHER = os.path.join(PKG, "aethone_tgproxy.py")

if not os.path.isfile(os.path.join(UPSTREAM, "proxy", "tg_ws_proxy.py")):
    raise RuntimeError("upstream core missing at %s - run native/tgproxy/fetch_upstream.py first" % UPSTREAM)

for p in (PKG, UPSTREAM):
    if p not in sys.path:
        sys.path.insert(0, p)

import aethone_tgproxy as L  # noqa: E402

SECRET = "0123456789abcdef0123456789ABCDEF"
SECRET_FORMS = (SECRET, SECRET.lower(), SECRET.upper())


def free_port() -> int:
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def events(text: str, ev: str = None):
    out = []
    for line in text.splitlines():
        if line.startswith(L.EVENT_PREFIX):
            obj = json.loads(line[len(L.EVENT_PREFIX):])
            if ev is None or obj["ev"] == ev:
                out.append(obj)
    return out


def assert_no_secret(tc: unittest.TestCase, text: str) -> None:
    for form in SECRET_FORMS:
        tc.assertNotIn(form, text)
    tc.assertNotIn(SECRET.lower(), text.lower())


class CaptureStream(io.BytesIO):
    def text(self) -> str:
        return self.getvalue().decode("utf-8")


def make_client_handshake(secret_hex: str, dc: int, tag: bytes = b"\xdd\xdd\xdd\xdd") -> bytes:
    """A valid obfuscated2 client init, the inverse of upstream _try_handshake."""
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    secret = bytes.fromhex(secret_hex)
    while True:
        rnd = bytearray(os.urandom(64))
        if rnd[0] != 0xEF:
            break
    plain = bytearray(rnd)
    plain[56:60] = tag
    plain[60:62] = struct.pack("<h", dc)
    key = hashlib.sha256(bytes(rnd[8:40]) + secret).digest()
    enc = Cipher(algorithms.AES(key), modes.CTR(bytes(rnd[40:56]))).encryptor()
    encrypted = enc.update(bytes(plain))
    return bytes(rnd[:56]) + encrypted[56:64]


# ---------------------------------------------------------------------------
# argument parsing
# ---------------------------------------------------------------------------

class TestArgs(unittest.TestCase):
    BASE = ["--host", "127.0.0.1", "--port", "1443", "--secret", SECRET,
            "--aethone-control", "stdin"]

    def test_contract_command_line(self):
        args, dcs = L.parse_args(self.BASE + ["--dc-ip", "2:149.154.167.220",
                                              "--dc-ip", "4:149.154.167.91", "--verbose"])
        self.assertEqual(args.port, 1443)
        self.assertEqual(args.secret, SECRET.lower())
        self.assertEqual(args.aethone_control, "stdin")
        self.assertTrue(args.verbose)
        self.assertEqual(dcs, {2: "149.154.167.220", 4: "149.154.167.91"})
        self.assertEqual(args.ifindex, 0)

    def test_defaults_match_upstream(self):
        _, dcs = L.parse_args(["--port", "1", "--secret", SECRET])
        self.assertEqual(dcs, {2: "149.154.167.220", 4: "149.154.167.220"})

    def test_compat_flags_and_ifindex(self):
        args, _ = L.parse_args(self.BASE + ["--no-cfproxy", "--no-h2", "--ifindex", "12",
                                            "--pool-size", "0", "-v"])
        self.assertEqual(args.ifindex, 12)
        self.assertEqual(args.pool_size, 0)

    def test_rejections(self):
        bad = [
            ["--port", "1443"],                                      # no secret
            ["--port", "1443", "--secret", SECRET[:-1]],             # 31 chars
            ["--port", "1443", "--secret", "zz" * 16],               # not hex
            self.BASE[:0] + ["--host", "0.0.0.0", "--port", "1", "--secret", SECRET],
            ["--port", "70000", "--secret", SECRET],
            ["--port", "1", "--secret", SECRET, "--dc-ip", "2:2001:db8::1"],   # IPv6
            ["--port", "1", "--secret", SECRET, "--dc-ip", "foo"],
            ["--port", "1", "--secret", SECRET, "--dc-ip", "2:kws2.web.telegram.org"],
            ["--port", "1", "--secret", SECRET, "--fake-tls-domain", "x.com"],
            ["--port", "1", "--secret", SECRET, "--cfproxy-domain", "x.com"],
            ["--port", "1", "--secret", SECRET, "--log-file", "x"],
            ["--port", "1", "--secret", SECRET, "--aethone-control", "tcp"],
            ["--port", "1", "--secret", SECRET, "--ifindex", "-1"],
            ["--port", "x", "--secret", SECRET],
        ]
        for argv in bad:
            with self.subTest(argv=argv):
                with self.assertRaises(L.BadArgs):
                    L.parse_args(argv)

    def test_bad_args_main_exit_2_and_redacted(self):
        out = CaptureStream()
        code = L.main(["--port", "1", "--secret", SECRET, "--bogus=" + SECRET],
                      output=L.Output(out), install_signals=False)
        self.assertEqual(code, L.EXIT_BAD_ARGS)
        evs = events(out.text(), "error")
        self.assertEqual(evs[0]["code"], "bad-args")
        assert_no_secret(self, out.text())


# ---------------------------------------------------------------------------
# redaction
# ---------------------------------------------------------------------------

class TestRedaction(unittest.TestCase):
    def test_log_lines_and_events(self):
        out = CaptureStream()
        o = L.Output(out)
        o.redact.add_secret(SECRET)
        o.line("secret=dd%s and %s and %s" % (SECRET.lower(), SECRET.upper(), SECRET))
        o.event("error", code="fatal", detail="boom " + SECRET.lower())
        text = out.text()
        assert_no_secret(self, text)
        self.assertIn("dd<secret>", text)
        self.assertEqual(events(text, "error")[0]["detail"], "boom <secret>")

    def test_generic_hex_before_secret_known(self):
        out = CaptureStream()
        o = L.Output(out)
        o.redact.generic_hex = True
        o.line("x " + SECRET + " y")
        self.assertEqual(out.text(), "x <secret> y\n")

    def test_one_line_per_write(self):
        out = CaptureStream()
        o = L.Output(out)
        o.line("a\nb\r\nc")
        self.assertEqual(out.text(), "a\nb \nc\n")

    def test_stderr_stream(self):
        out = CaptureStream()
        o = L.Output(out)
        o.redact.add_secret(SECRET)
        s = L.OutputTextStream(o)
        s.write("Traceback: " + SECRET + "\npartial")
        s.flush()
        self.assertEqual(out.text(), "Traceback: <secret>\npartial\n")


# ---------------------------------------------------------------------------
# pinning
# ---------------------------------------------------------------------------

class TestPinner(unittest.TestCase):
    def test_value_is_network_byte_order(self):
        self.assertEqual(L.Pinner.option_value(7), b"\x00\x00\x00\x07")
        self.assertEqual(L.Pinner.option_value(0x01020304), b"\x01\x02\x03\x04")
        self.assertEqual((L.IPPROTO_IP, L.IP_UNICAST_IF), (0, 31))

    def test_injected_setsockopt(self):
        calls = []
        p = L.Pinner(5, setsockopt=lambda *a: calls.append(a))
        self.assertTrue(p.pin("SOCK"))
        self.assertEqual(calls, [("SOCK", 0, 31, b"\x00\x00\x00\x05")])
        p.set_ifindex(0)
        self.assertFalse(p.pin("SOCK"))
        self.assertEqual(len(calls), 1)

    def test_non_windows_skips_real_setsockopt(self):
        p = L.Pinner(5, platform="linux")
        sock = socket.socket()
        try:
            self.assertFalse(p.pin(sock))       # skipped, no exception
        finally:
            sock.close()
        self.assertEqual(p.unpinned, 1)

    @unittest.skipUnless(sys.platform == "win32", "IP_UNICAST_IF is a Winsock option")
    def test_windows_real_setsockopt_roundtrip(self):
        # The real Winsock call the shipped exe makes: loopback interface 1,
        # value in network byte order, read back with getsockopt.
        p = L.Pinner(1)
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            self.assertTrue(p.pin(sock))
            got = sock.getsockopt(L.IPPROTO_IP, L.IP_UNICAST_IF, 4)
            # Winsock asymmetry (seen on windows-2025 CI): the IPv4 value is
            # SET in network byte order but getsockopt returns the index in
            # HOST order. Reading back 1 (not 0x01000000) proves Winsock took
            # the network-order value as interface 1.
            self.assertEqual(len(got), 4)
            self.assertEqual(struct.unpack("=I", got)[0], 1)
        finally:
            sock.close()

    def test_pin_failure_fails_open(self):
        def boom(*_a):
            raise OSError(10022, "WSAEINVAL")
        p = L.Pinner(5, setsockopt=boom)
        self.assertFalse(p.pin("SOCK"))
        self.assertEqual(p.pin_errors, 1)


class TestDialGuard(unittest.TestCase):
    def setUp(self):
        self.loop = asyncio.new_event_loop()
        self.calls = []
        self.pinner = L.Pinner(42, setsockopt=lambda s, lvl, opt, val: self.calls.append((s.family, lvl, opt, val)))
        self.guard = L.DialGuard(self.loop, self.pinner, {"127.0.0.1"})
        self.guard.install()

    def tearDown(self):
        self.loop.close()

    def test_dial_is_pinned_before_connect(self):
        async def run():
            async def on_conn(r, w):
                w.write(b"hi")
                await w.drain()
                w.close()
            srv = await asyncio.start_server(on_conn, "127.0.0.1", 0)
            port = srv.sockets[0].getsockname()[1]
            r, w = await asyncio.open_connection("127.0.0.1", port)
            data = await r.read(2)
            w.close()
            srv.close()
            await srv.wait_closed()
            return data
        self.assertEqual(self.loop.run_until_complete(run()), b"hi")
        self.assertEqual(self.calls, [(socket.AF_INET, 0, 31, struct.pack("!I", 42))])
        self.assertEqual(self.guard.dials, 1)

    def test_refusals_create_no_socket(self):
        async def dial(host):
            await asyncio.open_connection(host, 443)
        for host in ("localhost", "::1", "10.1.2.3", "kws2.web.telegram.org",
                     "raw.githubusercontent.com", "185.199.109.133"):
            with self.subTest(host=host):
                with self.assertRaises(OSError):
                    self.loop.run_until_complete(dial(host))
        self.assertEqual(self.calls, [])
        self.assertEqual(self.guard.refused, 6)

    def test_listener_port_in_use(self):
        blocker = socket.socket()
        blocker.bind(("127.0.0.1", 0))
        blocker.listen()
        port = blocker.getsockname()[1]
        try:
            async def run():
                await self.loop.create_server(asyncio.Protocol, "127.0.0.1", port)
            with self.assertRaises(L.PortInUse):
                self.loop.run_until_complete(run())
        finally:
            blocker.close()

    def test_listener_loopback_only(self):
        async def run():
            await self.loop.create_server(asyncio.Protocol, "0.0.0.0", 0)
        with self.assertRaises(OSError):
            self.loop.run_until_complete(run())


# ---------------------------------------------------------------------------
# upstream dial-site inventory: an upstream bump must be re-reviewed
# ---------------------------------------------------------------------------

class TestUpstreamDialInventory(unittest.TestCase):
    # Every primitive in the pinned core that can open a network socket.
    # Reviewed for v1.12.0 in UPSTREAM_NOTES.md ("Dial sites"). All asyncio
    # ones reach loop.create_connection (=> DialGuard); the sync ones are on
    # paths the launcher disables.
    EXPECTED = {
        ("bridge.py", "asyncio.open_connection"): 1,       # TCP fallback to DC IP
        ("raw_websocket.py", "asyncio.open_connection"): 1,  # every WSS (pool, CF, worker)
        ("fake_tls.py", "asyncio.open_connection"): 2,     # Fake-TLS probe + masking (off)
        ("h2_transport.py", "asyncio.open_connection"): 1,  # CF H2 (off)
        ("utils.py", "_socket.create_connection"): 1,      # GitHub opener (disabled)
        ("utils.py", "_socket.socket("): 1,                # 0.0.0.0 link probe (disabled)
        ("event_loop.py", "socket.socketpair("): 1,        # local self-pipe (no network)
    }
    PATTERNS = ("asyncio.open_connection", "create_connection", "_socket.create_connection", "_socket.socket(",
                "socket.socket(", "socket.socketpair(", "sock_connect", "urlopen",
                ".connect((", "create_datagram_endpoint", "open_unix_connection",
                "getaddrinfo", "gethostbyname", "httpx.AsyncClient(", "httpx.Client(")

    def test_inventory_unchanged(self):
        found = {}
        pdir = os.path.join(UPSTREAM, "proxy")
        for fn in sorted(os.listdir(pdir)):
            if not fn.endswith(".py"):
                continue
            with open(os.path.join(pdir, fn), encoding="utf-8") as fh:
                src = fh.read()
            for pat in self.PATTERNS:
                n = src.count(pat)
                if pat == "create_connection":
                    n -= src.count("_socket.create_connection")
                if pat == "socket.socket(":
                    n -= src.count("_socket.socket(")
                if n:
                    found[(fn, pat)] = n
        # httpx client in cf_h2 uses H2Transport (=> asyncio.open_connection)
        found.pop(("cf_h2.py", "httpx.AsyncClient("), None)
        # `_s.connect(('8.8.8.8', 80))` sits inside the disabled link probe
        found.pop(("utils.py", ".connect(("), None)
        self.assertEqual(found, self.EXPECTED)


# ---------------------------------------------------------------------------
# in-process run of the real upstream core with an injected setsockopt
# ---------------------------------------------------------------------------

class TestInProcessRun(unittest.TestCase):
    def test_every_upstream_dial_pinned_events_and_shutdown(self):
        from proxy import utils as umod
        port = free_port()
        out = CaptureStream()
        calls = []
        exits = []
        r_fd, w_fd = os.pipe()
        stdin = os.fdopen(r_fd, "rb", buffering=0)
        saved_dc1 = umod.DC_DEFAULT_IPS[1]
        saved_interval = L.STATS_INTERVAL
        umod.DC_DEFAULT_IPS[1] = "127.0.0.1"     # TCP fallback target -> local
        L.STATS_INTERVAL = 0.3
        result = {}

        def run():
            result["code"] = L.main(
                ["--host", "127.0.0.1", "--port", str(port), "--secret", SECRET,
                 "--aethone-control", "stdin", "--dc-ip", "2:127.0.0.1",
                 "--pool-size", "1", "--ifindex", "9", "--verbose"],
                output=L.Output(out), stdin=stdin,
                setsockopt=lambda s, lvl, opt, val: calls.append((lvl, opt, val)),
                hard_exit=exits.append, install_signals=False)

        t = threading.Thread(target=run)
        try:
            t.start()
            deadline = time.time() + 10
            while not events(out.text(), "ready") and time.time() < deadline:
                time.sleep(0.05)
            self.assertTrue(events(out.text(), "ready"), out.text())
            os.write(w_fd, b"IFINDEX 11\r\n")
            time.sleep(0.2)
            c = socket.create_connection(("127.0.0.1", port))
            c.sendall(make_client_handshake(SECRET, 1))     # DC1: not in --dc-ip -> TCP fallback
            time.sleep(1.5)
            c.close()
            time.sleep(0.5)
            os.write(w_fd, b"SHUTDOWN\n")
            t.join(5)
            self.assertFalse(t.is_alive(), "did not stop after SHUTDOWN")
        finally:
            umod.DC_DEFAULT_IPS[1] = saved_dc1
            L.STATS_INTERVAL = saved_interval
            os.close(w_fd)
            t.join(3)
            stdin.close()
        text = out.text()
        self.assertEqual(result.get("code"), 0, text)
        ready = events(text, "ready")[0]
        self.assertEqual(ready, {"ev": "ready", "port": port, "version": L.VERSION})
        # every dial went through IP_UNICAST_IF, first with 9 then with 11
        values = [v for (lvl, opt, v) in calls if (lvl, opt) == (0, 31)]
        self.assertEqual(len(values), len(calls))
        self.assertIn(struct.pack("!I", 9), values)                    # pool warmup
        self.assertIn(struct.pack("!I", 11), values)                   # TCP fallback after IFINDEX
        self.assertIn("TCP fallback to 127.0.0.1:443", text)
        # client + stats events
        self.assertEqual([e["state"] for e in events(text, "client")], ["connected", "idle"])
        st = events(text, "stats")
        self.assertTrue(st, text)
        self.assertEqual(set(st[0]), {"ev", "clients", "ws_active", "up", "down", "errors"})
        # no non-DC network: GitHub refresh never ran, nothing refused
        self.assertIn("refresh from GitHub: disabled", text)
        self.assertNotIn("CF proxy domain pool updated", text)
        self.assertNotIn("refused upstream dial", text)
        self.assertNotIn("cfproxy-domains-refresh", [th.name for th in threading.enumerate()])
        assert_no_secret(self, text)
        self.assertIn("secret=dd<secret>", text)


# ---------------------------------------------------------------------------
# real subprocess: stdin protocol, exit codes
# ---------------------------------------------------------------------------

def spawn(*extra, port=None):
    env = dict(os.environ, PYTHONPATH=UPSTREAM, PYTHONUNBUFFERED="1")
    port = port or free_port()
    argv = [sys.executable, LAUNCHER, "--host", "127.0.0.1", "--port", str(port),
            "--secret", SECRET, "--aethone-control", "stdin",
            "--dc-ip", "2:127.0.0.1", "--pool-size", "0", *extra]
    p = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, env=env)
    return p, port


def reap(p):
    if p.poll() is None:
        p.kill()
        p.wait(5)
    for f in (p.stdin, p.stdout):
        try:
            f.close()
        except (OSError, ValueError):
            pass


def read_until_event(p, ev, timeout=10.0):
    lines = []
    box = {}

    def reader():
        for raw in p.stdout:
            line = raw.decode("utf-8", "replace").rstrip("\n")
            lines.append(line)
            if line.startswith(L.EVENT_PREFIX) and json.loads(line[len(L.EVENT_PREFIX):])["ev"] == ev:
                box["hit"] = True
                return
    th = threading.Thread(target=reader, daemon=True)
    th.start()
    th.join(timeout)
    return lines, box.get("hit", False)


class TestSubprocess(unittest.TestCase):
    def test_ready_connect_shutdown(self):
        p, port = spawn("--verbose")
        try:
            lines, ok = read_until_event(p, "ready")
            self.assertTrue(ok, lines)
            c = socket.create_connection(("127.0.0.1", port), timeout=3)
            c.close()
            t0 = time.monotonic()
            p.stdin.write(b"SHUTDOWN\n")
            p.stdin.flush()
            rc = p.wait(5)
            elapsed = time.monotonic() - t0
            rest = p.stdout.read().decode()
        finally:
            reap(p)
        self.assertEqual(rc, 0)
        self.assertLess(elapsed, 2.0)
        assert_no_secret(self, "\n".join(lines) + rest)

    def test_stdin_eof_exits_0_immediately(self):
        p, _ = spawn()
        try:
            lines, ok = read_until_event(p, "ready")
            self.assertTrue(ok, lines)
            t0 = time.monotonic()
            p.stdin.close()
            rc = p.wait(5)
            elapsed = time.monotonic() - t0
            rest = p.stdout.read().decode()
        finally:
            reap(p)
        self.assertEqual(rc, 0)
        self.assertLess(elapsed, 1.0)
        self.assertIn("stdin closed", rest)

    def test_port_in_use_exit_3(self):
        blocker = socket.socket()
        blocker.bind(("127.0.0.1", 0))
        blocker.listen()
        try:
            p, _ = spawn(port=blocker.getsockname()[1])
            try:
                rc = p.wait(10)               # stdin stays open: no EOF exit
                out = p.stdout.read()
            finally:
                if p.poll() is None:
                    p.kill()
                p.stdin.close()
                p.stdout.close()
        finally:
            blocker.close()
        text = out.decode()
        self.assertEqual(rc, 3, text)
        self.assertEqual(events(text, "error")[0]["code"], "port-in-use")
        self.assertFalse(events(text, "ready"))
        assert_no_secret(self, text)

    def test_bad_args_exit_2(self):
        env = dict(os.environ, PYTHONPATH=UPSTREAM)
        res = subprocess.run([sys.executable, LAUNCHER, "--port", "1", "--secret", SECRET[:30]],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, timeout=10)
        self.assertEqual(res.returncode, 2)
        self.assertEqual(events(res.stdout.decode(), "error")[0]["code"], "bad-args")


if __name__ == "__main__":
    unittest.main()
