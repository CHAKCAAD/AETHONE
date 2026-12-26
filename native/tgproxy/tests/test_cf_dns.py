"""Tests for the launcher's own CF-fallback DNS client (CfResolver): wire
encode/decode and validation, the physical-DNS -> DoH -> OS order, pinning,
truncation (TCP retry), TTL cache, the `DNS` stdin command and --dns.

No network: the "physical DNS server" and the "DoH endpoint" are local
UDP/TCP/TLS servers; the resolver's (server, 53) / (1.1.1.1, 443) dials are
redirected to them at loop.sock_connect, after the socket was pinned.
"""

from __future__ import annotations

import asyncio
import base64
import io
import datetime
import os
import socket
import ssl
import struct
import sys
import tempfile
import threading
import time
import unittest
from urllib.parse import parse_qs, urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = os.path.dirname(HERE)
UPSTREAM = os.environ.get("TGPROXY_UPSTREAM", os.path.join(PKG, "build", "upstream"))
for p in (PKG, UPSTREAM):
    if p not in sys.path:
        sys.path.insert(0, p)

import aethone_tgproxy as L  # noqa: E402

SECRET = "0123456789abcdef0123456789ABCDEF"
HOST = "kws2.pclead.co.uk"


# ---------------------------------------------------------------------------
# DNS message helpers (the server side)
# ---------------------------------------------------------------------------

def qname_wire(name):
    out = b""
    for lab in name.rstrip(".").split("."):
        out += bytes([len(lab)]) + lab.encode()
    return out + b"\0"


def make_response(query, ips=(), ttl=300, rcode=0, tc=False, qid=None, qr=True,
                  qname=None, cname=None, extra_other=False):
    rid = struct.unpack("!H", query[:2])[0] if qid is None else qid
    # question as sent (offset 12 .. end), unless overridden
    question = query[12:] if qname is None else qname_wire(qname) + struct.pack("!HH", 1, 1)
    flags = (0x8000 if qr else 0) | 0x0100 | 0x0080 | (0x0200 if tc else 0) | rcode
    answers = b""
    n = 0
    owner = b"\xc0\x0c"                     # pointer to the question name
    if cname:
        target = qname_wire(cname)
        answers += owner + struct.pack("!HHIH", 5, 1, ttl, len(target)) + target
        n += 1
        owner = qname_wire(cname)
    if extra_other:                          # an A for an unrelated owner: ignored
        answers += qname_wire("evil.example") + struct.pack("!HHIH", 1, 1, ttl, 4) + \
            socket.inet_aton("104.16.9.9")
        n += 1
    for i, ip in enumerate(ips):
        answers += owner + struct.pack("!HHIH", 1, 1, ttl + i, 4) + socket.inet_aton(ip)
        n += 1
    return struct.pack("!HHHHHH", rid, flags, 1, n, 0, 0) + question + answers


class UdpServer:
    """Blocking UDP 'DNS server' in a thread; handler(query) -> [bytes...]."""

    def __init__(self, handler):
        self.handler = handler
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.settimeout(0.2)
        self.port = self.sock.getsockname()[1]
        self.queries = []
        self.peers = []
        self._stop = False
        self.t = threading.Thread(target=self._run, daemon=True)
        self.t.start()

    def _run(self):
        while not self._stop:
            try:
                q, peer = self.sock.recvfrom(4096)
            except socket.timeout:
                continue
            except OSError:
                return
            self.queries.append(q)
            self.peers.append(peer)
            for r in self.handler(q) or ():
                self.sock.sendto(r, peer)

    def close(self):
        self._stop = True
        self.t.join(2)
        self.sock.close()


class TcpServer:
    """TCP DNS (2-byte length prefix) in a thread."""

    def __init__(self, handler):
        self.handler = handler
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(4)
        self.sock.settimeout(0.2)
        self.port = self.sock.getsockname()[1]
        self.queries = []
        self._stop = False
        self.t = threading.Thread(target=self._run, daemon=True)
        self.t.start()

    def _run(self):
        while not self._stop:
            try:
                c, _ = self.sock.accept()
            except socket.timeout:
                continue
            except OSError:
                return
            with c:
                c.settimeout(2)
                n = struct.unpack("!H", c.recv(2))[0]
                q = b""
                while len(q) < n:
                    q += c.recv(n - len(q))
                self.queries.append(q)
                r = self.handler(q)
                c.sendall(struct.pack("!H", len(r)) + r)

    def close(self):
        self._stop = True
        self.t.join(2)
        self.sock.close()


def make_cert(cn):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.x509.oid import NameOID
    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, cn)])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name)
            .public_key(key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(now - datetime.timedelta(days=1))
            .not_valid_after(now + datetime.timedelta(days=1))
            .add_extension(x509.SubjectAlternativeName([x509.DNSName(cn)]), critical=False)
            .add_extension(x509.BasicConstraints(ca=True, path_length=None), critical=True)
            .sign(key, hashes.SHA256()))
    d = tempfile.mkdtemp()
    cp, kp = os.path.join(d, "c.pem"), os.path.join(d, "k.pem")
    with open(cp, "wb") as f:
        f.write(cert.public_bytes(serialization.Encoding.PEM))
    with open(kp, "wb") as f:
        f.write(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                  serialization.NoEncryption()))
    return cp, kp


class DohServer:
    """A TLS HTTP/1.1 server answering GET /dns-query?dns=... in a thread."""

    def __init__(self, handler, cn="cloudflare-dns.com", chunked=False):
        self.handler = handler
        self.cert, self.key = make_cert(cn)
        self.ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self.ctx.load_cert_chain(self.cert, self.key)
        self.snis = []
        self.ctx.sni_callback = lambda s, name, c: self.snis.append(name)
        self.chunked = chunked
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(4)
        self.sock.settimeout(0.2)
        self.port = self.sock.getsockname()[1]
        self.requests = []
        self._stop = False
        self.t = threading.Thread(target=self._run, daemon=True)
        self.t.start()

    def _run(self):
        while not self._stop:
            try:
                raw, _ = self.sock.accept()
            except socket.timeout:
                continue
            except OSError:
                return
            raw.settimeout(3)
            try:
                c = self.ctx.wrap_socket(raw, server_side=True)
            except (ssl.SSLError, OSError):
                raw.close()
                continue
            with c:
                req = b""
                try:
                    while b"\r\n\r\n" not in req:
                        d = c.recv(4096)
                        if not d:
                            break
                        req += d
                except OSError:
                    continue
                self.requests.append(req)
                line = req.split(b"\r\n", 1)[0].decode()
                path = line.split(" ")[1]
                b64 = parse_qs(urlparse(path).query)["dns"][0]
                q = base64.urlsafe_b64decode(b64 + "=" * (-len(b64) % 4))
                body = self.handler(q)
                if self.chunked:
                    payload = b"%x\r\n" % len(body) + body + b"\r\n0\r\n\r\n"
                    hdr = b"Transfer-Encoding: chunked\r\n"
                else:
                    payload = body
                    hdr = b"Content-Length: %d\r\n" % len(body)
                try:
                    c.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/dns-message\r\n" + hdr +
                              b"Connection: close\r\n\r\n" + payload)
                except OSError:
                    pass

    def trusting_context(self):
        ctx = ssl.create_default_context(cafile=self.cert)
        return ctx

    def close(self):
        self._stop = True
        self.t.join(2)
        self.sock.close()


# ---------------------------------------------------------------------------

class TestDnsWire(unittest.TestCase):
    def test_build_query_exact(self):
        q = L.build_query(HOST, 0xBEEF)
        self.assertEqual(q[:12], struct.pack("!HHHHHH", 0xBEEF, 0x0100, 1, 0, 0, 0))
        self.assertEqual(q[12:], qname_wire(HOST) + b"\x00\x01\x00\x01")

    def test_bad_names_rejected(self):
        for name in ("", ".", "a" * 64 + ".co.uk", "x." * 130 + "uk", "a..b", "kws2.p\u00e9.uk"):
            with self.subTest(name=name):
                with self.assertRaises(L.DnsError):
                    L.build_query(name, 1)

    def test_parse_a_records_ttl_and_order(self):
        q = L.build_query(HOST, 77)
        ips, ttl = L.parse_response(make_response(q, ["104.16.1.1", "172.67.2.2"], ttl=120), 77, HOST)
        self.assertEqual(ips, ["104.16.1.1", "172.67.2.2"])
        self.assertEqual(ttl, 120)

    def test_case_insensitive_question_and_trailing_dot(self):
        q = L.build_query(HOST.upper(), 5)
        ips, _ = L.parse_response(make_response(q, ["104.16.1.1"]), 5, HOST + ".")
        self.assertEqual(ips, ["104.16.1.1"])

    def test_cname_chain_followed_unrelated_owner_ignored(self):
        q = L.build_query(HOST, 9)
        r = make_response(q, ["172.64.3.3"], cname="edge.pclead.co.uk", extra_other=True)
        ips, _ = L.parse_response(r, 9, HOST)
        self.assertEqual(ips, ["172.64.3.3"])

    def test_bad_id_rejected(self):
        q = L.build_query(HOST, 100)
        with self.assertRaises(L.DnsIdMismatch):
            L.parse_response(make_response(q, ["104.16.1.1"], qid=101), 100, HOST)

    def test_bad_rcode_rejected(self):
        q = L.build_query(HOST, 3)
        for rc in (1, 2, 3, 5):
            with self.subTest(rcode=rc):
                with self.assertRaises(L.DnsError) as cm:
                    L.parse_response(make_response(q, [], rcode=rc), 3, HOST)
                self.assertNotIsInstance(cm.exception, L.DnsTruncated)
                self.assertIn("rcode %d" % rc, str(cm.exception))

    def test_qr_zero_and_question_mismatch_rejected(self):
        q = L.build_query(HOST, 3)
        with self.assertRaises(L.DnsError):
            L.parse_response(make_response(q, ["104.16.1.1"], qr=False), 3, HOST)
        with self.assertRaises(L.DnsError):
            L.parse_response(make_response(q, ["104.16.1.1"], qname="evil.example"), 3, HOST)

    def test_truncated_flag(self):
        q = L.build_query(HOST, 3)
        with self.assertRaises(L.DnsTruncated):
            L.parse_response(make_response(q, [], tc=True), 3, HOST)

    def test_malformed_messages(self):
        q = L.build_query(HOST, 3)
        good = make_response(q, ["104.16.1.1"])
        for bad in (b"", good[:11], good[:-2], good[:12] + b"\xc0\x0c" + good[14:],   # pointer loop
                    good[:12] + b"\x40" + good[13:]):
            with self.subTest(n=len(bad)):
                with self.assertRaises(L.DnsError):
                    L.parse_response(bad, 3, HOST)

    def test_fake_ip_answer_parses_but_is_not_cloudflare(self):
        q = L.build_query(HOST, 3)
        ips, _ = L.parse_response(make_response(q, ["198.18.0.9"]), 3, HOST)
        self.assertEqual(ips, ["198.18.0.9"])
        self.assertFalse(L.is_cloudflare_ipv4(ips[0]))

    def test_http_parse(self):
        body = b"\x01\x02"
        self.assertEqual(L.parse_http_response(
            b"HTTP/1.1 200 OK\r\nContent-Type: application/dns-message\r\nContent-Length: 2\r\n\r\n" + body),
            body)
        self.assertEqual(L.parse_http_response(
            b"HTTP/1.1 200 OK\r\ncontent-type: application/dns-message\r\nTransfer-Encoding: chunked\r\n\r\n"
            b"2\r\n\x01\x02\r\n0\r\n\r\n"), body)
        for bad in (b"HTTP/1.1 403 Forbidden\r\nContent-Type: application/dns-message\r\n\r\n",
                    b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n<html>",
                    b"HTTP/1.1 200 OK\r\nContent-Type: application/dns-message\r\nContent-Length: 9\r\n\r\nab",
                    b"garbage"):
            with self.assertRaises(L.DnsError):
                L.parse_http_response(bad)


class TestDnsServerArgs(unittest.TestCase):
    BASE = ["--host", "127.0.0.1", "--port", "1443", "--secret", SECRET]

    def test_filter(self):
        self.assertEqual(L.filter_dns_servers(["192.168.1.1", "8.8.8.8", "192.168.1.1"]),
                         ["192.168.1.1", "8.8.8.8"])
        for bad in ("127.0.0.1", "198.18.0.2", "198.19.255.1", "169.254.1.1", "0.0.0.0",
                    "224.0.0.251", "255.255.255.255", "240.0.0.1"):
            with self.subTest(ip=bad):
                self.assertEqual(L.filter_dns_servers([bad]), [])
        many = ["10.0.0.%d" % i for i in range(1, 12)]
        self.assertEqual(L.filter_dns_servers(many), many[:L.MAX_DNS_SERVERS])
        for garbage in ("dns.google", "1.2.3", "::1", "2001:4860::8888", "01.2.3.4", ""):
            with self.subTest(g=garbage):
                with self.assertRaises(ValueError):
                    L.filter_dns_servers([garbage])

    def test_argv_dns_and_doh_defaults(self):
        a, _ = L.parse_args(self.BASE + ["--dns", "192.168.1.1", "--dns", "198.18.0.2", "--dns", "8.8.4.4"])
        self.assertEqual(a.dns, ["192.168.1.1", "8.8.4.4"])
        self.assertTrue(a.doh)                                  # --dns => DoH fallback on
        a, _ = L.parse_args(self.BASE + ["--dns", "1.1.1.1", "--no-doh"])
        self.assertFalse(a.doh)
        a, _ = L.parse_args(self.BASE + ["--doh"])
        self.assertEqual(a.dns, [])
        self.assertTrue(a.doh)
        a, _ = L.parse_args(self.BASE)
        self.assertEqual(a.dns, [])
        self.assertEqual(a.doh, sys.platform == "win32")        # Windows: DoH on even without --dns
        with self.assertRaises(L.BadArgs):
            L.parse_args(self.BASE + ["--dns", "resolver.local"])
        with self.assertRaises(L.BadArgs):
            L.parse_args(self.BASE + ["--doh", "--no-doh"])


class TestDnsControlCommand(unittest.TestCase):
    def setUp(self):
        self.got = []
        self.c = L.Control(L.Output(io.BytesIO()), L.Pinner(0), lambda: None, lambda c: None,
                           set_dns=self.got.append)

    def test_dns_lines(self):
        self.c.handle_line(b"DNS 192.168.1.1 8.8.8.8\n")
        self.c.handle_line(b"dns  10.0.0.1\r\n")
        self.c.handle_line(b"DNS\n")                                     # none => DoH only
        self.c.handle_line(b"DNS 127.0.0.1 198.18.0.2 192.168.0.1\n")    # excluded dropped
        self.assertEqual(self.got, [["192.168.1.1", "8.8.8.8"], ["10.0.0.1"], [],
                                    ["192.168.0.1"]])

    def test_bad_dns_line_ignored(self):
        with self.assertLogs("aethone-tgp", "WARNING"):
            self.c.handle_line(b"DNS 192.168.1.1 not-an-ip\n")
        self.assertEqual(self.got, [])

    def test_ifindex_still_works(self):
        self.c.handle_line(b"IFINDEX 12\n")
        self.assertEqual(self.c.pinner.ifindex, 12)


class ResolverHarness(unittest.TestCase):
    """A loop + CfResolver whose (x, 53) / (DoH ip, 443) dials go to local
    servers; every socket's pin is recorded with its type."""

    def setUp(self):
        self.loop = asyncio.new_event_loop()
        self.pins = []
        self.dials = []
        self.udp_map = {}
        self.tcp_map = {}
        self.os_calls = []
        self.servers = []
        self.pinner = L.Pinner(42, setsockopt=lambda s, lvl, opt, val: self.pins.append((s.type, lvl, opt, val)))
        real = self.loop.sock_connect

        async def redirect(sock, addr):
            kind = "udp" if sock.type == socket.SOCK_DGRAM else "tcp"
            self.dials.append((kind, addr))
            m = self.udp_map if kind == "udp" else self.tcp_map
            if addr not in m:
                raise ConnectionRefusedError(111, "no test server for %s" % (addr,))
            await real(sock, ("127.0.0.1", m[addr]))
        self.loop.sock_connect = redirect

    def tearDown(self):
        for s in self.servers:
            s.close()
        self.loop.close()

    async def _os(self, host, port):
        self.os_calls.append(host)
        raise socket.gaierror(-2, "OS resolver must not be used")

    def resolver(self, servers=(), doh=False, doh_server=None, **kw):
        ctx_factory = doh_server.trusting_context if doh_server else L._doh_ssl_context
        r = L.CfResolver(self.loop, self.pinner, servers=servers, doh=doh,
                         create_connection=self.loop.create_connection,
                         os_resolve=self._os, ssl_context_factory=ctx_factory, **kw)
        return r

    def go(self, coro):
        return self.loop.run_until_complete(asyncio.wait_for(coro, 15))

    def udp(self, handler, ip="192.168.1.1"):
        s = UdpServer(handler)
        self.servers.append(s)
        self.udp_map[(ip, 53)] = s.port
        return s

    def doh(self, handler, ip="1.1.1.1", **kw):
        s = DohServer(handler, **kw)
        self.servers.append(s)
        self.tcp_map[(ip, 443)] = s.port
        return s


class TestCfResolver(ResolverHarness):
    def test_physical_dns_used_before_os_resolver_and_pinned(self):
        srv = self.udp(lambda q: [make_response(q, ["104.16.7.7"], ttl=300)])
        r = self.resolver(servers=["192.168.1.1"], doh=True)
        self.assertEqual(self.go(r.resolve(HOST, 443)), ["104.16.7.7"])
        self.assertEqual(self.os_calls, [])
        self.assertEqual(r.last_source, "udp 192.168.1.1")
        self.assertEqual(self.dials, [("udp", ("192.168.1.1", 53))])      # no DoH needed
        self.assertEqual(self.pins, [(socket.SOCK_DGRAM, 0, 31, struct.pack("!I", 42))])
        # random ID / source port: the query carried a non-fixed id; the
        # source port is the one the resolver bound (not the server's)
        self.assertEqual(len(srv.queries), 1)
        self.assertEqual(srv.queries[0][2:], L.build_query(HOST, 0)[2:])

    def test_random_ids_and_ports_differ(self):
        srv = self.udp(lambda q: [make_response(q, ["104.16.7.7"], ttl=1)])
        clock = [0.0]
        r = self.resolver(servers=["192.168.1.1"], clock=lambda: clock[0])
        for i in range(6):
            clock[0] += 1000                                        # expire the cache
            self.go(r.resolve(HOST, 443))
        ids = {struct.unpack("!H", q[:2])[0] for q in srv.queries}
        ports = {p[1] for p in srv.peers}
        self.assertGreater(len(ids), 1)
        self.assertGreater(len(ports), 1)
        self.assertTrue(all(p >= 1024 for p in ports))

    def test_stray_wrong_id_ignored_then_real_answer(self):
        def h(q):
            return [make_response(q, ["104.16.6.6"], qid=(struct.unpack("!H", q[:2])[0] ^ 1)),
                    make_response(q, ["104.16.7.7"])]
        self.udp(h)
        r = self.resolver(servers=["192.168.1.1"])
        self.assertEqual(self.go(r.resolve(HOST, 443)), ["104.16.7.7"])

    def test_bad_rcode_server_skipped_next_server_used(self):
        self.udp(lambda q: [make_response(q, [], rcode=2)], ip="192.168.1.1")
        self.udp(lambda q: [make_response(q, ["172.67.1.1"])], ip="192.168.1.2")
        r = self.resolver(servers=["192.168.1.1", "192.168.1.2"])
        self.assertEqual(self.go(r.resolve(HOST, 443)), ["172.67.1.1"])
        self.assertEqual(r.last_source, "udp 192.168.1.2")

    def test_fake_ip_and_poisoned_udp_answers_go_to_doh(self):
        self.udp(lambda q: [make_response(q, ["198.18.0.5"])], ip="192.168.1.1")
        self.udp(lambda q: [make_response(q, ["10.10.34.35"])], ip="192.168.1.2")
        d = self.doh(lambda q: make_response(q, ["104.16.8.8"], ttl=200))
        r = self.resolver(servers=["192.168.1.1", "192.168.1.2"], doh=True, doh_server=d)
        self.assertEqual(self.go(r.resolve(HOST, 443)), ["104.16.8.8"])
        self.assertEqual(r.last_source, "doh 1.1.1.1")
        self.assertEqual(self.os_calls, [])

    def test_poisoned_everywhere_returns_answers_for_guard_to_refuse(self):
        self.udp(lambda q: [make_response(q, ["198.18.0.5"])])
        r = self.resolver(servers=["192.168.1.1"], doh=False)
        self.assertEqual(self.go(r.resolve(HOST, 443)), ["198.18.0.5"])
        self.assertNotIn(HOST, r._cache)                         # never cached

    def test_doh_fallback_when_udp_times_out(self):
        self.udp(lambda q: [])                                   # silent (blocked)
        d = self.doh(lambda q: make_response(q, ["104.16.8.8"], ttl=200))
        r = self.resolver(servers=["192.168.1.1"], doh=True, doh_server=d, udp_timeout=0.3)
        t0 = time.monotonic()
        self.assertEqual(self.go(r.resolve(HOST, 443)), ["104.16.8.8"])
        self.assertLess(time.monotonic() - t0, 5)
        self.assertEqual(r.last_source, "doh 1.1.1.1")
        self.assertEqual(d.snis, ["cloudflare-dns.com"])
        req = d.requests[0].decode()
        self.assertTrue(req.startswith("GET /dns-query?dns="), req)
        self.assertIn("\r\nHost: cloudflare-dns.com\r\n", req)
        self.assertIn("\r\nAccept: application/dns-message\r\n", req)
        # both sockets pinned: UDP then the DoH TCP socket
        self.assertEqual([p[0] for p in self.pins], [socket.SOCK_DGRAM, socket.SOCK_STREAM])
        self.assertTrue(all(p[1:] == (0, 31, struct.pack("!I", 42)) for p in self.pins))
        self.assertEqual(self.dials, [("udp", ("192.168.1.1", 53)), ("tcp", ("1.1.1.1", 443))])
        # every server timed out => UDP is skipped for a while (straight to DoH)
        self.dials.clear()
        self.go(r.resolve("kws4.pclead.co.uk", 443))
        self.assertEqual(self.dials, [("tcp", ("1.1.1.1", 443))])
        # a new DNS list (network change) clears the penalty
        r.set_servers(["192.168.1.1"])
        self.dials.clear()
        self.go(r.resolve("kws5.pclead.co.uk", 443))
        self.assertEqual(self.dials[0], ("udp", ("192.168.1.1", 53)))

    def test_doh_second_endpoint_and_chunked(self):
        d = self.doh(lambda q: make_response(q, ["172.64.1.1"]), ip="1.0.0.1", chunked=True)
        r = self.resolver(doh=True, doh_server=d)                # 1.1.1.1 has no server: refused
        self.assertEqual(self.go(r.resolve(HOST, 443)), ["172.64.1.1"])
        self.assertEqual(r.last_source, "doh 1.0.0.1")
        self.assertEqual([a for k, a in self.dials], [("1.1.1.1", 443), ("1.0.0.1", 443)])

    def test_doh_certificate_is_verified(self):
        # default context (certifi bundle): a self-signed cloudflare-dns.com is refused
        self.doh(lambda q: make_response(q, ["104.16.8.8"]))
        r = self.resolver(doh=True, doh_ips=("1.1.1.1",))
        with self.assertRaises(L.DnsError) as cm:
            self.go(r.resolve(HOST, 443))
        self.assertIn("CERTIFICATE_VERIFY_FAILED", str(cm.exception))
        # a cert for another name is refused even when trusted
        d2 = DohServer(lambda q: make_response(q, ["104.16.8.8"]), cn="evil.example")
        self.servers.append(d2)
        self.tcp_map[("1.1.1.1", 443)] = d2.port
        r2 = self.resolver(doh=True, doh_server=d2, doh_ips=("1.1.1.1",))
        with self.assertRaises(L.DnsError):
            self.go(r2.resolve(HOST, 443))
        self.assertEqual(self.os_calls, [])

    def test_doh_only_literal_endpoints(self):
        r = self.resolver(doh=True, doh_ips=("8.8.8.8",))
        with self.assertRaises(L.DnsError) as cm:
            self.go(r.resolve(HOST, 443))
        self.assertIn("not a DoH endpoint", str(cm.exception))
        self.assertEqual(self.dials, [])
        self.assertEqual(L.DOH_ENDPOINTS, {("1.1.1.1", 443), ("1.0.0.1", 443)})

    def test_truncated_udp_retried_over_tcp(self):
        self.udp(lambda q: [make_response(q, [], tc=True)])
        tcp = TcpServer(lambda q: make_response(q, ["104.16.4.4"]))
        self.servers.append(tcp)
        self.tcp_map[("192.168.1.1", 53)] = tcp.port
        r = self.resolver(servers=["192.168.1.1"])
        self.assertEqual(self.go(r.resolve(HOST, 443)), ["104.16.4.4"])
        self.assertEqual(self.dials, [("udp", ("192.168.1.1", 53)), ("tcp", ("192.168.1.1", 53))])
        self.assertEqual([p[0] for p in self.pins], [socket.SOCK_DGRAM, socket.SOCK_STREAM])

    def test_cache_ttl_clamped(self):
        ttl = [10]
        srv = self.udp(lambda q: [make_response(q, ["104.16.7.7"], ttl=ttl[0])])
        clock = [100.0]
        r = self.resolver(servers=["192.168.1.1"], clock=lambda: clock[0])
        self.go(r.resolve(HOST, 443))
        clock[0] += 59                                           # TTL 10 => kept 60 s
        self.go(r.resolve(HOST.upper(), 443))
        self.assertEqual(len(srv.queries), 1)
        clock[0] += 2
        ttl[0] = 999999
        self.go(r.resolve(HOST, 443))
        self.assertEqual(len(srv.queries), 2)
        clock[0] += 3599                                         # huge TTL => 1 h
        self.go(r.resolve(HOST, 443))
        self.assertEqual(len(srv.queries), 2)
        clock[0] += 2
        self.go(r.resolve(HOST, 443))
        self.assertEqual(len(srv.queries), 3)
        self.assertEqual(r.counts["cache"], 2)

    def test_concurrent_lookups_coalesced(self):
        srv = self.udp(lambda q: (time.sleep(0.2), [make_response(q, ["104.16.7.7"])])[1])
        r = self.resolver(servers=["192.168.1.1"])

        async def both():
            return await asyncio.gather(r.resolve(HOST, 443), r.resolve(HOST, 443))
        self.assertEqual(self.go(both()), [["104.16.7.7"], ["104.16.7.7"]])
        self.assertEqual(len(srv.queries), 1)

    def test_os_resolver_only_when_nothing_configured(self):
        r = self.resolver()
        with self.assertRaises(socket.gaierror):
            self.go(r.resolve(HOST, 443))
        self.assertEqual(self.os_calls, [HOST])
        # configured but everything failing: an error, never the OS resolver
        self.os_calls.clear()
        self.udp(lambda q: [])
        r2 = self.resolver(servers=["192.168.1.1"], doh=False, udp_timeout=0.2)
        with self.assertRaises(L.DnsError):
            self.go(r2.resolve(HOST, 443))
        self.assertEqual(self.os_calls, [])


class TestDialGuardWithCfResolver(ResolverHarness):
    def test_guard_uses_physical_dns_and_still_refuses_doh_ips_for_upstream(self):
        self.udp(lambda q: [make_response(q, ["104.16.7.7"])])
        g = L.DialGuard(self.loop, self.pinner, {"149.154.167.220"}, cf_bases=["pclead.co.uk"],
                        dns_servers=["192.168.1.1"], doh=True)
        g.install()
        g._os_resolve = self._os
        g.cf_resolver._os_resolve = self._os
        tls = []

        async def fake_orig(pf, *, sock=None, ssl=None, server_hostname=None, **kw):
            tls.append(server_hostname)
            sock.close()
            return ("t", "p")
        g._orig_create_connection = fake_orig

        async def connect_ok(sock, addr):
            self.dials.append(("tcp" if sock.type == socket.SOCK_STREAM else "udp", addr))
            if sock.type == socket.SOCK_DGRAM:
                return await real_redirect(sock, addr)
        real_redirect = self.loop.sock_connect
        self.loop.sock_connect = connect_ok
        import ssl as ssl_mod
        res = self.go(self.loop.create_connection(asyncio.Protocol, HOST, 443,
                                                  ssl=ssl_mod.create_default_context()))
        self.assertEqual(res, ("t", "p"))
        self.assertEqual(tls, [HOST])
        self.assertEqual(self.os_calls, [])
        self.assertEqual([d[1] for d in self.dials if d[0] == "tcp"], [("104.16.7.7", 443)])
        # the DoH IPs are NOT dialable by upstream code
        for ip in ("1.1.1.1", "1.0.0.1"):
            with self.assertRaises(L.DialRefused):
                self.go(self.loop.create_connection(asyncio.Protocol, ip, 443))

    def test_guard_refuses_fake_ip_from_physical_dns(self):
        self.udp(lambda q: [make_response(q, ["198.18.3.4"])])
        g = L.DialGuard(self.loop, self.pinner, set(), cf_bases=["pclead.co.uk"],
                        dns_servers=["192.168.1.1"], doh=False)
        g.install()
        with self.assertLogs("aethone-tgp", "WARNING") as cm:
            with self.assertRaises(L.DialRefused):
                self.go(self.loop.create_connection(asyncio.Protocol, HOST, 443))
        self.assertTrue(any("fake-ip answer" in m for m in cm.output), cm.output)
        self.assertFalse(any(d[0] == "tcp" for d in self.dials))

    def test_dns_command_reaches_resolver(self):
        g = L.DialGuard(self.loop, self.pinner, set(), cf_bases=["pclead.co.uk"], doh=True)
        c = L.Control(L.Output(io.BytesIO()), self.pinner, lambda: None, lambda x: None,
                      set_dns=g.cf_resolver.set_servers)
        c.handle_line(b"DNS 192.168.7.1\n")
        self.assertEqual(g.cf_resolver.servers, ["192.168.7.1"])
        self.assertIn("physical DNS 192.168.7.1", g.cf_resolver.mode())


if __name__ == "__main__":
    unittest.main()
