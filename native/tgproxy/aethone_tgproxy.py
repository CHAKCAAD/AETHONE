"""AETHONE launcher for the pinned Flowseal/tg-ws-proxy core (headless).

This is the ONLY entry point of `aethone-tgproxy.exe`. It never edits the
upstream sources; it imports the pinned `proxy` package and wraps it at a
few well-defined seams (see native/tgproxy/UPSTREAM_NOTES.md, "Seams"):

  * argument parsing is ours (contract flags only; upstream's `main()` is
    never called), so the process protocol is exactly the AETHONE contract;
  * the asyncio loop's `create_connection` is replaced for the whole
    process: every upstream TCP dial goes through `DialGuard`, which opens
    an IPv4 socket itself, pins it with IP_UNICAST_IF before connect, and
    allows exactly two kinds of destination:
      - a literal IPv4 Telegram DC address (upstream tables + --dc-ip);
      - (CF fallback, on unless --no-cfproxy) a hostname `[kwsN[-1].]<base>`
        where <base> is one of upstream's baked CFPROXY_DEFAULT_DOMAINS.
        It is resolved by the launcher itself (CfResolver: the physical
        adapter's DNS over pinned UDP 53, then DoH to 1.1.1.1/1.0.0.1 over a
        pinned TLS socket; the OS resolver only when neither is configured),
        A records only, and only answers inside Cloudflare's published IPv4
        ranges are dialled (a poisoned answer such as 10.10.34.x or a
        fake-ip 198.18/15 is refused). TLS SNI stays the hostname.
    Everything else (other hostnames, IPv6, any other IP) is refused;
  * the loop's `create_server` binds the listener itself (127.0.0.1 only,
    SO_EXCLUSIVEADDRUSE on Windows) so "port in use" is a clean exit 3;
  * the GitHub CF-domain refresh (start + hourly), CF-worker domains, Fake
    TLS and the 0.0.0.0 link-host probe are disabled. The CF proxy fallback
    and its H2 media path are ON by default (they are the only route that
    works where Telegram's IPs are blocked); `--no-cfproxy` / `--no-h2`
    turn them off. The CF domain pool is seeded from the list baked into the
    pinned commit (never refreshed at runtime);
  * all output (logs, JSON events, stray stderr, tracebacks) goes through
    one locked, redacting writer on stdout.

Process protocol (notes/tgproxy-contract.md, "Process protocol"):
  stdin  : `IFINDEX <n>` | `DNS [<ipv4> ...]` | `SHUTDOWN` ; EOF => exit 0 immediately
  stdout : `AETHONE-TGP {json}` events + plain log lines (secret redacted)
  exit   : 0 clean, 2 bad args, 3 port in use, 4 fatal runtime
"""

from __future__ import annotations

import argparse
import asyncio
import contextvars
import errno
import ipaddress
import json
import logging
import os
import re
import signal
import socket
import struct
import sys
import threading
import time
import traceback
from typing import Callable, Dict, Iterable, List, Optional, Set

AETHONE_REVISION = 1
UPSTREAM_VERSION = "1.12.0"
UPSTREAM_COMMIT = "3fc8b9ee984fc36f52d59b2323735dc8d681864d"
VERSION = f"{UPSTREAM_VERSION}+aethone.{AETHONE_REVISION}"

EVENT_PREFIX = "AETHONE-TGP "

EXIT_OK = 0
EXIT_BAD_ARGS = 2
EXIT_PORT_IN_USE = 3
EXIT_FATAL = 4

# winsock: IPPROTO_IP = 0, IP_UNICAST_IF = 31; the IPv4 value is the
# interface index as a 4-byte integer in NETWORK byte order.
IPPROTO_IP = 0
IP_UNICAST_IF = 31

STATS_INTERVAL = 10.0
SHUTDOWN_DEADLINE = 1.8           # contract: exit 0 within 2 s of SHUTDOWN
UPSTREAM_FAIL_THRESHOLD = 3       # consecutive failed dials => "failing"
LISTEN_HOST = "127.0.0.1"

_WSAEADDRINUSE = 10048
_WSAEACCES = 10013
_PORT_IN_USE_ERRNOS = {errno.EADDRINUSE, errno.EACCES, _WSAEADDRINUSE, _WSAEACCES}

_HEX32 = re.compile(r"(?i)(?<![0-9a-f])[0-9a-f]{32}(?![0-9a-f])")
_KWS_RE = re.compile(r"(?i)\bkws(\d+)(?:-1)?\.")

# Cloudflare's published IPv4 ranges (https://www.cloudflare.com/ips-v4,
# fetched 2026-12-26). CF-fallback hostnames are dialled only when the OS
# resolver answers with an address inside one of these; anything else is
# treated as a poisoned / hijacked answer and refused.
CLOUDFLARE_IPV4_RANGES = tuple(ipaddress.ip_network(n) for n in (
    "173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22",
    "141.101.64.0/18", "108.162.192.0/18", "190.93.240.0/20", "188.114.96.0/20",
    "197.234.240.0/22", "198.41.128.0/17", "162.158.0.0/15", "104.16.0.0/13",
    "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22",
))
CF_PORTS = frozenset((80, 443))
# zeptun's fake-ip pool: with the AETHONE VPN (TUN) up, Windows' resolver
# answers every name from it. Such an answer is refused like any non-CF one;
# it only gets its own log reason (CF fallback needs the VPN off).
FAKE_IP_RANGE = ipaddress.ip_network("198.18.0.0/15")   # upstream CF WS uses 443 (TLS) or 80 (no TLS)

# Set while a dial runs inside the RawWebSocket.connect hook, which reports
# the WS handshake outcome itself; DialGuard then does not double-count.
_IN_WS_HOOK: contextvars.ContextVar[bool] = contextvars.ContextVar("aethone_in_ws_hook", default=False)


def is_cloudflare_ipv4(ip) -> bool:
    try:
        ip = ipaddress.ip_address(str(ip))
    except ValueError:
        return False
    return ip.version == 4 and any(ip in net for net in CLOUDFLARE_IPV4_RANGES)


def _answer_reason(addr) -> str:
    try:
        ip = ipaddress.ip_address(str(addr))
    except ValueError:
        return "not an IP address"
    if ip.version != 4:
        return "IPv6 upstream is disabled"
    if ip in FAKE_IP_RANGE:
        return "fake-ip answer (the VPN's TUN DNS is active; CF fallback needs real DNS)"
    return "not inside Cloudflare's IPv4 ranges (poisoned/hijacked DNS?)"


def cf_host_pattern(bases: Iterable[str]) -> Optional[re.Pattern]:
    r"""`^(?:kws\d{1,4}(?:-1)?\.)?(base1|base2|...)$`, case-insensitive."""
    alts = sorted({b.strip().lower().rstrip(".") for b in bases if b and b.strip()})
    if not alts:
        return None
    return re.compile(r"^(?:kws\d{1,4}(?:-1)?\.)?(?:%s)$" % "|".join(re.escape(a) for a in alts),
                      re.IGNORECASE)


def dc_from_host(host: str) -> int:
    m = _KWS_RE.search(host or "")
    return int(m.group(1)) if m else 0

log = logging.getLogger("aethone-tgp")


# --------------------------------------------------------------------------
# Output: one locked, redacting line writer for logs AND events
# --------------------------------------------------------------------------

class Redactor:
    """Replaces every known secret (case-insensitively) by `<secret>`."""

    def __init__(self) -> None:
        self._patterns: List[re.Pattern] = []
        self.generic_hex = False   # before the secret is known: any 32-hex

    def add_secret(self, secret: str) -> None:
        secret = (secret or "").strip()
        if secret:
            self._patterns.append(re.compile(re.escape(secret), re.IGNORECASE))

    def __call__(self, text: str) -> str:
        for pat in self._patterns:
            text = pat.sub("<secret>", text)
        if self.generic_hex:
            text = _HEX32.sub("<secret>", text)
        return text


class Output:
    """Thread-safe UTF-8 line writer; every line is redacted first."""

    def __init__(self, stream=None, redactor: Optional[Redactor] = None) -> None:
        if stream is None:
            stream = getattr(sys.stdout, "buffer", sys.stdout)
        if stream is None:   # no stdout handle at all (should not happen)
            stream = open(os.devnull, "wb")
        self._stream = stream
        self._lock = threading.Lock()
        self.redact = redactor or Redactor()
        self._binary = not hasattr(stream, "encoding")

    def line(self, text: str) -> None:
        text = self.redact(str(text)).replace("\r", " ")
        out = "".join(part + "\n" for part in text.split("\n"))
        with self._lock:
            try:
                if self._binary:
                    self._stream.write(out.encode("utf-8", "replace"))
                else:
                    self._stream.write(out)
                self._stream.flush()
            except (OSError, ValueError):
                pass   # parent gone / pipe closed: nothing useful to do

    def event(self, ev: str, **fields) -> None:
        payload = {"ev": ev}
        payload.update(fields)
        self.line(EVENT_PREFIX + json.dumps(payload, separators=(",", ":"),
                                            ensure_ascii=False))

    def flush(self) -> None:
        with self._lock:
            try:
                self._stream.flush()
            except (OSError, ValueError):
                pass


class OutputLogHandler(logging.Handler):
    def __init__(self, output: Output) -> None:
        super().__init__()
        self.output = output

    def emit(self, record: logging.LogRecord) -> None:
        try:
            self.output.line(self.format(record))
        except Exception:  # pragma: no cover - logging must never raise
            self.handleError(record)


class OutputTextStream:
    """File-like object for sys.stderr: stray writes become redacted lines."""

    def __init__(self, output: Output) -> None:
        self.output = output
        self._buf = ""
        self._lock = threading.Lock()
        self.encoding = "utf-8"

    def write(self, s: str) -> int:
        with self._lock:
            self._buf += s
            *lines, self._buf = self._buf.split("\n")
        for ln in lines:
            self.output.line(ln)
        return len(s)

    def flush(self) -> None:
        with self._lock:
            rest, self._buf = self._buf, ""
        if rest:
            self.output.line(rest)

    def isatty(self) -> bool:
        return False


# --------------------------------------------------------------------------
# Arguments
# --------------------------------------------------------------------------

class BadArgs(Exception):
    pass


class _Parser(argparse.ArgumentParser):
    def error(self, message):  # never print/exit from argparse itself
        raise BadArgs(message)

    def exit(self, status=0, message=None):
        if status:
            raise BadArgs(message or "invalid arguments")
        raise SystemExit(status)


def build_parser() -> argparse.ArgumentParser:
    ap = _Parser(prog="aethone-tgproxy", add_help=False,
                 description="AETHONE Telegram proxy (tg-ws-proxy %s core)" % UPSTREAM_VERSION)
    ap.add_argument("--host", default=LISTEN_HOST)
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--secret", required=True)
    ap.add_argument("--aethone-control", choices=("stdin", "none"), default="none")
    ap.add_argument("--dc-ip", action="append", default=None, metavar="DC:IP")
    ap.add_argument("--ifindex", type=int, default=0,
                    help="initial IP_UNICAST_IF index (0 = unpinned); IFINDEX on stdin overrides")
    ap.add_argument("--pool-size", type=int, default=4)
    ap.add_argument("--buf-kb", type=int, default=256)
    ap.add_argument("-v", "--verbose", action="store_true")
    # Real switches: the CF proxy fallback and its H2 media path are ON by
    # default; these turn them off.
    ap.add_argument("--no-cfproxy", action="store_true",
                    help="disable the Cloudflare-fronted fallback (and H2 media)")
    ap.add_argument("--no-h2", action="store_true",
                    help="disable the CF H2 media path (CF WS fallback stays)")
    # CF-fallback DNS: the physical adapter's IPv4 DNS servers (pinned UDP
    # 53), then DoH to 1.1.1.1 / 1.0.0.1 (pinned TLS). DoH is on by default
    # on Windows or when --dns is given; the OS resolver is used only when
    # neither is configured. `DNS <ip> ...` on stdin replaces the servers.
    ap.add_argument("--dns", action="append", default=None, metavar="IPV4",
                    help="physical-interface DNS server (repeatable)")
    doh = ap.add_mutually_exclusive_group()
    doh.add_argument("--doh", dest="doh", action="store_true", default=None,
                     help="force the DoH fallback on")
    doh.add_argument("--no-doh", dest="doh", action="store_false",
                     help="disable the DoH fallback")
    return ap


DEFAULT_DC_IPS = ["2:149.154.167.220", "4:149.154.167.220"]   # upstream default


def parse_args(argv: List[str]):
    """Returns (namespace, dc_redirects). Raises BadArgs."""
    if argv in (["--version"], ["-V"]):
        raise SystemExit(EXIT_OK)
    args = build_parser().parse_args(argv)
    if args.host != LISTEN_HOST:
        raise BadArgs("--host must be %s (loopback only)" % LISTEN_HOST)
    if not 0 <= args.port <= 65535:
        raise BadArgs("--port out of range")
    secret = args.secret.strip()
    if not re.fullmatch(r"[0-9a-fA-F]{32}", secret):
        raise BadArgs("--secret must be exactly 32 hex characters")
    args.secret = secret.lower()
    if not 0 <= args.ifindex <= 0xFFFFFFFF:
        raise BadArgs("--ifindex out of range")
    if not 0 <= args.pool_size <= 16:
        raise BadArgs("--pool-size must be 0..16")
    if not 4 <= args.buf_kb <= 4096:
        raise BadArgs("--buf-kb must be 4..4096")
    dc_redirects: Dict[int, str] = {}
    for entry in (args.dc_ip if args.dc_ip else DEFAULT_DC_IPS):
        dc_s, sep, ip_s = (entry or "").partition(":")
        try:
            if not sep:
                raise ValueError
            dc = int(dc_s)
            ip = ipaddress.ip_address(ip_s)
        except ValueError:
            raise BadArgs("invalid --dc-ip %r (expected DC:IPv4)" % entry) from None
        if ip.version != 4 or not 1 <= dc <= 1000:
            raise BadArgs("invalid --dc-ip %r (IPv4 upstream only)" % entry)
        dc_redirects[dc] = str(ip)
    try:
        args.dns = filter_dns_servers(args.dns or ())
    except ValueError:
        raise BadArgs("invalid --dns (expected dotted IPv4)") from None
    if args.doh is None:
        args.doh = sys.platform == "win32" or bool(args.dns)
    return args, dc_redirects


# --------------------------------------------------------------------------
# Interface pinning (IP_UNICAST_IF)
# --------------------------------------------------------------------------

def _default_setsockopt(sock, level, opt, value) -> None:
    sock.setsockopt(level, opt, value)


class Pinner:
    """Holds the current interface index and pins sockets with it.

    On Windows the option is really applied. Elsewhere the setsockopt is
    skipped (Linux has no IP_UNICAST_IF; optname 31 means something else),
    unless a fake `setsockopt` is injected — that is how the tests prove
    every dial goes through `pin()` with the right bytes.
    """

    def __init__(self, ifindex: int = 0,
                 setsockopt: Optional[Callable] = None,
                 platform: str = sys.platform) -> None:
        self.ifindex = ifindex
        self._setsockopt = setsockopt
        self._platform = platform
        self.pinned = 0
        self.unpinned = 0
        self.pin_errors = 0
        self._lock = threading.Lock()

    def set_ifindex(self, idx: int) -> None:
        with self._lock:
            self.ifindex = idx

    @staticmethod
    def option_value(idx: int) -> bytes:
        return struct.pack("!I", idx)

    def pin(self, sock) -> bool:
        idx = self.ifindex
        if idx == 0:
            self.unpinned += 1
            return False
        fn = self._setsockopt
        if fn is None:
            if self._platform != "win32":
                self.unpinned += 1
                return False
            fn = _default_setsockopt
        try:
            fn(sock, IPPROTO_IP, IP_UNICAST_IF, self.option_value(idx))
        except OSError as exc:
            # Fail open: an unpinned flow is still caught by the native
            # forced-direct safety net. The parent re-sends IFINDEX on change.
            self.pin_errors += 1
            log.warning("IP_UNICAST_IF(%d) failed: %r; dialling unpinned", idx, exc)
            return False
        self.pinned += 1
        return True


# --------------------------------------------------------------------------
# Upstream / client state -> events
# --------------------------------------------------------------------------

class UpstreamMonitor:
    def __init__(self, output: Output, threshold: int = UPSTREAM_FAIL_THRESHOLD) -> None:
        self.output = output
        self.threshold = threshold
        self.state: Optional[str] = None
        self.consecutive_failures = 0
        self.failures = 0

    def success(self, dc: int, detail: str) -> None:
        self.consecutive_failures = 0
        if self.state != "ok":
            self.state = "ok"
            self.output.event("upstream", state="ok", dc=dc, detail=detail)

    def failure(self, dc: int, detail: str) -> None:
        self.failures += 1
        self.consecutive_failures += 1
        if self.state != "failing" and self.consecutive_failures >= self.threshold:
            self.state = "failing"
            self.output.event("upstream", state="failing", dc=dc, detail=detail)


class ClientTracker:
    def __init__(self, output: Output) -> None:
        self.output = output
        self.active = 0

    def opened(self) -> None:
        self.active += 1
        if self.active == 1:
            self.output.event("client", state="connected")

    def closed(self) -> None:
        self.active = max(0, self.active - 1)
        if self.active == 0:
            self.output.event("client", state="idle")


# --------------------------------------------------------------------------
# CF-fallback name resolution (pinned; never the OS resolver on Windows)
# --------------------------------------------------------------------------
#
# With the AETHONE VPN up, Windows' resolver answers every name from
# zeptun's fake-ip pool (198.18/15), and during a Kill Switch hold
# Dnscache's own queries are blocked. So the launcher resolves the CF
# allow-listed names itself, on sockets pinned to the physical interface
# (same Pinner / IP_UNICAST_IF as the dials), in this order:
#   (a) the physical adapter's IPv4 DNS servers (--dns / `DNS` on stdin),
#       plain UDP 53 (TCP 53 retry on truncation), all servers in parallel;
#   (b) DNS-over-HTTPS (RFC 8484 GET, wire format, A only) to the literal
#       IPs 1.1.1.1 / 1.0.0.1 on 443, SNI cloudflare-dns.com, certificate
#       verified against certifi's bundle;
#   (c) the OS resolver ONLY when neither (a) nor (b) is configured (Linux
#       tests / smoke without flags).
# A source whose answers hold no Cloudflare IPv4 (poisoned: 10.10.34.x,
# fake-ip, ...) counts as failed and the next one is tried. DialGuard still
# filters every answer against the Cloudflare ranges.

DNS_UDP_TIMEOUT = 2.0           # per UDP/TCP-53 round (all servers in parallel)
DOH_TIMEOUT = 5.0               # per DoH endpoint (TCP + TLS + one request)
DNS_CACHE_MIN_TTL = 60
DNS_CACHE_MAX_TTL = 3600
DNS_UDP_PENALTY = 30.0          # every physical server timed out: skip UDP this long
MAX_DNS_SERVERS = 8
DOH_HOST = "cloudflare-dns.com"
DOH_PORT = 443
DOH_IPS = ("1.1.1.1", "1.0.0.1")
# The only literal non-DC destinations the process may open, and only from
# the resolver's own DoH path (DialGuard.create_connection still refuses them).
DOH_ENDPOINTS = frozenset((ip, DOH_PORT) for ip in DOH_IPS)
_DOH_MAX_RESPONSE = 64 * 1024

_QTYPE_A = 1
_QTYPE_CNAME = 5
_QCLASS_IN = 1

_LINK_LOCAL_V4 = ipaddress.ip_network("169.254.0.0/16")


class DnsError(OSError):
    """A name could not be resolved (an OSError, like socket.gaierror, so
    upstream treats it as a failed dial)."""


class DnsTruncated(DnsError):
    pass


class DnsIdMismatch(DnsError):
    pass


def dns_server_reason(ip_s: str) -> Optional[str]:
    """None when `ip_s` is usable as a physical DNS server, else why not.
    Raises ValueError when it is not a dotted IPv4 address at all."""
    ip = ipaddress.ip_address(ip_s)        # ValueError on garbage
    if ip.version != 4 or str(ip) != ip_s:
        raise ValueError(ip_s)
    if ip.is_unspecified or ip.packed[0] == 0:
        return "unspecified"
    if ip.is_loopback:
        return "loopback"
    if ip in FAKE_IP_RANGE:
        return "fake-ip (the VPN's TUN DNS)"
    if ip in _LINK_LOCAL_V4:
        return "link-local"
    if ip.is_multicast or ip == ipaddress.IPv4Address("255.255.255.255") or ip.is_reserved:
        return "not unicast"
    return None


def filter_dns_servers(tokens: Iterable[str], strict: bool = False) -> List[str]:
    """Usable servers, in order, de-duplicated, at most MAX_DNS_SERVERS.
    strict: a token that is not a dotted IPv4 raises ValueError; otherwise
    excluded / extra ones are dropped with a warning."""
    out: List[str] = []
    for t in tokens:
        t = (t or "").strip()
        why = dns_server_reason(t)          # ValueError propagates
        if why is not None:
            log.warning("DNS server %s ignored: %s", t, why)
            continue
        if t in out:
            continue
        if len(out) >= MAX_DNS_SERVERS:
            log.warning("DNS server %s ignored: more than %d servers", t, MAX_DNS_SERVERS)
            continue
        out.append(t)
    return out


def encode_qname(name: str) -> bytes:
    name = (name or "").rstrip(".")
    try:
        raw = name.encode("ascii")
    except UnicodeEncodeError:
        raise DnsError(errno.EINVAL, "non-ASCII name") from None
    if not raw or len(raw) > 253:
        raise DnsError(errno.EINVAL, "bad name length")
    out = bytearray()
    for label in raw.split(b"."):
        if not 1 <= len(label) <= 63:
            raise DnsError(errno.EINVAL, "bad label")
        out.append(len(label))
        out += label
    out.append(0)
    return bytes(out)


def build_query(name: str, qid: int) -> bytes:
    """A standard recursive query (RD) for `name` IN A."""
    return struct.pack("!HHHHHH", qid & 0xFFFF, 0x0100, 1, 0, 0, 0) + \
        encode_qname(name) + struct.pack("!HH", _QTYPE_A, _QCLASS_IN)


def _read_name(msg: bytes, off: int):
    """(lowercase dotted name, offset after it in the original position)."""
    labels: List[str] = []
    end = None
    jumps = 0
    while True:
        if off >= len(msg):
            raise DnsError(errno.EPROTO, "name runs past the message")
        n = msg[off]
        if n & 0xC0 == 0xC0:
            if off + 1 >= len(msg):
                raise DnsError(errno.EPROTO, "truncated pointer")
            if end is None:
                end = off + 2
            jumps += 1
            if jumps > 64:
                raise DnsError(errno.EPROTO, "compression loop")
            off = ((n & 0x3F) << 8) | msg[off + 1]
            continue
        if n & 0xC0:
            raise DnsError(errno.EPROTO, "bad label type")
        off += 1
        if n == 0:
            break
        if off + n > len(msg):
            raise DnsError(errno.EPROTO, "label runs past the message")
        labels.append(msg[off:off + n].decode("ascii", "replace").lower())
        off += n
        if sum(len(x) + 1 for x in labels) > 255:
            raise DnsError(errno.EPROTO, "name too long")
    return ".".join(labels), (end if end is not None else off)


def parse_response(msg: bytes, qid: int, name: str):
    """Validates a response to build_query(name, qid) and returns
    (ipv4 list in answer order, min TTL). Raises DnsIdMismatch (not ours:
    keep waiting), DnsTruncated (TC set: retry over TCP) or DnsError."""
    if len(msg) < 12:
        raise DnsError(errno.EPROTO, "short DNS message")
    rid, flags, qd, an, _ns, _ar = struct.unpack_from("!HHHHHH", msg, 0)
    if rid != (qid & 0xFFFF):
        raise DnsIdMismatch(errno.EPROTO, "DNS id mismatch")
    if not flags & 0x8000:
        raise DnsError(errno.EPROTO, "not a DNS response (QR=0)")
    if (flags >> 11) & 0xF:
        raise DnsError(errno.EPROTO, "unexpected DNS opcode")
    if flags & 0x0200:
        raise DnsTruncated(errno.EMSGSIZE, "DNS response truncated")
    rcode = flags & 0xF
    if rcode:
        raise DnsError(errno.EPROTO, "DNS rcode %d%s" % (rcode, " (NXDOMAIN)" if rcode == 3 else ""))
    if qd != 1:
        raise DnsError(errno.EPROTO, "DNS response has %d questions" % qd)
    want = (name or "").rstrip(".").lower()
    qname, off = _read_name(msg, 12)
    if off + 4 > len(msg):
        raise DnsError(errno.EPROTO, "truncated question")
    qtype, qclass = struct.unpack_from("!HH", msg, off)
    off += 4
    if qname != want or qtype != _QTYPE_A or qclass != _QCLASS_IN:
        raise DnsError(errno.EPROTO, "DNS question does not match the query")
    names = {want}
    ips: List[str] = []
    ttl: Optional[int] = None
    for _ in range(an):
        owner, off = _read_name(msg, off)
        if off + 10 > len(msg):
            raise DnsError(errno.EPROTO, "truncated resource record")
        rtype, rclass, rttl, rdlen = struct.unpack_from("!HHIH", msg, off)
        off += 10
        if off + rdlen > len(msg):
            raise DnsError(errno.EPROTO, "resource data runs past the message")
        rdata_off = off
        off += rdlen
        if rclass != _QCLASS_IN or owner not in names:
            continue
        if rtype == _QTYPE_CNAME:
            target, _ = _read_name(msg, rdata_off)
            names.add(target)
        elif rtype == _QTYPE_A and rdlen == 4:
            ip = socket.inet_ntoa(msg[rdata_off:rdata_off + 4])
            if ip not in ips:
                ips.append(ip)
            rttl &= 0x7FFFFFFF
            ttl = rttl if ttl is None else min(ttl, rttl)
    return ips, (ttl if ttl is not None else 0)


def _doh_ssl_context():
    import ssl
    ctx = ssl.create_default_context(ssl.Purpose.SERVER_AUTH)
    try:
        import certifi
        ctx.load_verify_locations(cafile=certifi.where())
    except Exception as exc:  # noqa: BLE001 - keep the system store, still verified
        log.warning("DoH: certifi bundle unavailable (%r); using the system store", exc)
    ctx.check_hostname = True
    ctx.verify_mode = ssl.CERT_REQUIRED
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    return ctx


def _b64url(data: bytes) -> str:
    import base64
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def parse_http_response(raw: bytes) -> bytes:
    """The body of a complete HTTP/1.1 200 application/dns-message response."""
    head, sep, body = raw.partition(b"\r\n\r\n")
    if not sep:
        raise DnsError(errno.EPROTO, "DoH: incomplete HTTP response")
    lines = head.decode("latin-1").split("\r\n")
    parts = lines[0].split(" ", 2)
    if len(parts) < 2 or not parts[0].startswith("HTTP/1."):
        raise DnsError(errno.EPROTO, "DoH: bad status line")
    if parts[1] != "200":
        raise DnsError(errno.EPROTO, "DoH: HTTP %s" % parts[1][:3])
    hdrs: Dict[str, str] = {}
    for ln in lines[1:]:
        k, _, v = ln.partition(":")
        hdrs[k.strip().lower()] = v.strip()
    if not hdrs.get("content-type", "").lower().startswith("application/dns-message"):
        raise DnsError(errno.EPROTO, "DoH: unexpected content type")
    if "chunked" in hdrs.get("transfer-encoding", "").lower():
        out = bytearray()
        rest = body
        while True:
            size_line, sep, rest = rest.partition(b"\r\n")
            if not sep:
                raise DnsError(errno.EPROTO, "DoH: incomplete chunked body")
            try:
                n = int(size_line.split(b";")[0].strip(), 16)
            except ValueError:
                raise DnsError(errno.EPROTO, "DoH: bad chunk size") from None
            if n == 0:
                return bytes(out)
            if len(rest) < n + 2:
                raise DnsError(errno.EPROTO, "DoH: incomplete chunk")
            out += rest[:n]
            rest = rest[n + 2:]
    if "content-length" in hdrs:
        try:
            n = int(hdrs["content-length"])
        except ValueError:
            raise DnsError(errno.EPROTO, "DoH: bad content-length") from None
        if n < 0 or len(body) < n:
            raise DnsError(errno.EPROTO, "DoH: incomplete body")
        return body[:n]
    return body


def _http_complete(raw: bytes) -> bool:
    head, sep, body = raw.partition(b"\r\n\r\n")
    if not sep:
        return False
    low = head.lower()
    m = re.search(rb"\r\ncontent-length:\s*(\d+)", low)
    if m:
        return len(body) >= int(m.group(1))
    if b"chunked" in low:
        return body.endswith(b"0\r\n\r\n")
    return False


class CfResolver:
    """Resolves the CF allow-listed names (A only) for DialGuard. See the
    section comment for the order. Results are cached by TTL (clamped to
    60 s .. 1 h); only answers holding a Cloudflare IPv4 are cached."""

    def __init__(self, loop, pinner: Pinner, *, servers: Iterable[str] = (),
                 doh: bool = False, create_connection: Optional[Callable] = None,
                 os_resolve: Optional[Callable] = None,
                 ssl_context_factory: Callable = _doh_ssl_context,
                 doh_ips: Iterable[str] = DOH_IPS,
                 udp_timeout: float = DNS_UDP_TIMEOUT, doh_timeout: float = DOH_TIMEOUT,
                 clock: Callable[[], float] = time.monotonic,
                 randbits: Optional[Callable[[int], int]] = None) -> None:
        import secrets
        self.loop = loop
        self.pinner = pinner
        self.servers: List[str] = list(servers)
        self.doh = bool(doh)
        self._create_connection = create_connection
        self._os_resolve = os_resolve
        self._ssl_factory = ssl_context_factory
        self._ssl_ctx = None
        self.doh_ips = tuple(doh_ips)
        self.udp_timeout = udp_timeout
        self.doh_timeout = doh_timeout
        self.clock = clock
        self.randbits = randbits or secrets.randbits
        self._cache: Dict[str, tuple] = {}
        self._inflight: Dict[str, asyncio.Future] = {}
        self._udp_skip_until = 0.0
        self.counts = {"udp": 0, "tcp53": 0, "doh": 0, "os": 0, "cache": 0}
        self.last_source = ""

    # ---- configuration ----
    def configured(self) -> bool:
        return bool(self.servers) or self.doh

    def set_servers(self, servers: Iterable[str]) -> None:
        new = list(servers)
        if new != self.servers:
            log.info("CF DNS: physical DNS servers = %s", ", ".join(new) or "(none; DoH only)"
                     if self.doh or new else "(none)")
        self.servers = new
        self._udp_skip_until = 0.0

    def mode(self) -> str:
        if not self.configured():
            return "OS resolver"
        parts = []
        if self.servers:
            parts.append("physical DNS %s" % ",".join(self.servers))
        if self.doh:
            parts.append("DoH %s" % "/".join(self.doh_ips))
        return " -> ".join(parts)

    # ---- resolution ----
    async def resolve(self, host: str, port: int) -> List[str]:
        key = host.rstrip(".").lower()
        hit = self._cache.get(key)
        if hit is not None:
            if hit[0] > self.clock():
                self.counts["cache"] += 1
                return list(hit[1])
            del self._cache[key]
        if not self.configured():
            self.counts["os"] += 1
            self.last_source = "os"
            return await self._os_resolve(host, port)
        fut = self._inflight.get(key)
        if fut is not None:
            return list(await asyncio.shield(fut))
        fut = self.loop.create_future()
        self._inflight[key] = fut
        try:
            ips = await self._resolve_uncached(key)
        except BaseException as exc:
            if not fut.done():
                if isinstance(exc, asyncio.CancelledError):
                    fut.cancel()
                else:
                    fut.set_exception(exc)
                    fut.exception()     # retrieved: no "never retrieved" noise
            raise
        else:
            if not fut.done():
                fut.set_result(ips)
            return list(ips)
        finally:
            self._inflight.pop(key, None)

    def _store(self, key: str, ips: List[str], ttl: int) -> None:
        ttl = max(DNS_CACHE_MIN_TTL, min(DNS_CACHE_MAX_TTL, int(ttl)))
        self._cache[key] = (self.clock() + ttl, list(ips))
        log.debug("CF DNS %s -> %s via %s (cached %ds)", key, ", ".join(ips), self.last_source, ttl)

    async def _resolve_uncached(self, host: str) -> List[str]:
        rejected: List[str] = []
        errors: List[str] = []
        if self.servers and self.clock() >= self._udp_skip_until:
            got = await self._first_cf(
                [(s, self._udp_query(s, host)) for s in self.servers], rejected, errors)
            if got is not None:
                src, (ips, ttl) = got
                self.last_source = src
                self._store(host, ips, ttl)
                return ips
            if errors and all(e.endswith("timeout") for e in errors) and not rejected:
                self._udp_skip_until = self.clock() + DNS_UDP_PENALTY
                log.warning("CF DNS: every physical DNS server timed out (blocked?); "
                            "using DoH only for %ds", int(DNS_UDP_PENALTY))
        if self.doh:
            for ip in self.doh_ips:
                try:
                    ips, ttl = await asyncio.wait_for(self._doh_query(ip, host), self.doh_timeout)
                except asyncio.TimeoutError:
                    errors.append("doh %s: timeout" % ip)
                    continue
                except (OSError, ValueError) as exc:
                    errors.append("doh %s: %s" % (ip, exc))
                    continue
                if any(is_cloudflare_ipv4(a) for a in ips):
                    self.last_source = "doh %s" % ip
                    self._store(host, ips, ttl)
                    return ips
                rejected.extend(a for a in ips if a not in rejected)
                errors.append("doh %s: no Cloudflare address" % ip)
        if rejected:
            # hand the non-CF answers to DialGuard: it refuses and logs them
            log.warning("CF DNS %s: no source gave a Cloudflare address (%s)", host, "; ".join(errors))
            return rejected
        raise DnsError(errno.EHOSTUNREACH, "CF DNS %s failed: %s" % (host, "; ".join(errors) or "no source"))

    async def _first_cf(self, jobs, rejected: List[str], errors: List[str]):
        """Runs the jobs in parallel; (source, result) of the first whose
        answers include a Cloudflare IPv4, else None."""
        tasks = {asyncio.ensure_future(coro): src for src, coro in jobs}
        try:
            pending = set(tasks)
            while pending:
                done, pending = await asyncio.wait(pending, return_when=asyncio.FIRST_COMPLETED)
                for t in done:
                    src = tasks[t]
                    exc = t.exception()
                    if exc is not None:
                        errors.append("%s: %s" % (src, "timeout" if isinstance(exc, asyncio.TimeoutError)
                                                  else exc))
                        continue
                    ips, ttl = t.result()
                    if any(is_cloudflare_ipv4(a) for a in ips):
                        return "udp %s" % src, (ips, ttl)
                    rejected.extend(a for a in ips if a not in rejected)
                    errors.append("%s: no Cloudflare address (%s)" % (src, ", ".join(ips) or "empty"))
            return None
        finally:
            for t in tasks:
                if not t.done():
                    t.cancel()
            # let cancelled tasks unwind (their sockets close in finally)
            await asyncio.gather(*tasks, return_exceptions=True)

    def _new_socket(self, kind) -> socket.socket:
        s = socket.socket(socket.AF_INET, kind)
        try:
            s.setblocking(False)
            self.pinner.pin(s)
        except BaseException:
            s.close()
            raise
        return s

    def _bind_random_port(self, s: socket.socket) -> None:
        for _ in range(8):
            port = 1024 + self.randbits(16) % (65536 - 1024)
            try:
                s.bind(("0.0.0.0", port))
                return
            except OSError:
                continue
        s.bind(("0.0.0.0", 0))

    async def _udp_query(self, server: str, host: str):
        return await asyncio.wait_for(self._udp_exchange(server, host), self.udp_timeout)

    async def _udp_exchange(self, server: str, host: str):
        qid = self.randbits(16)
        q = build_query(host, qid)
        s = self._new_socket(socket.SOCK_DGRAM)
        try:
            self._bind_random_port(s)
            await self.loop.sock_connect(s, (server, 53))
            await self.loop.sock_sendall(s, q)
            self.counts["udp"] += 1
            while True:
                data = await self.loop.sock_recv(s, 4096)
                try:
                    return parse_response(data, qid, host)
                except DnsIdMismatch:
                    continue                    # stray / spoofed: keep waiting
                except DnsTruncated:
                    break
        finally:
            s.close()
        return await self._tcp53_exchange(server, host)

    async def _recv_exact(self, s, n: int) -> bytes:
        buf = b""
        while len(buf) < n:
            chunk = await self.loop.sock_recv(s, n - len(buf))
            if not chunk:
                raise DnsError(errno.ECONNRESET, "DNS TCP connection closed")
            buf += chunk
        return buf

    async def _tcp53_exchange(self, server: str, host: str):
        qid = self.randbits(16)
        q = build_query(host, qid)
        s = self._new_socket(socket.SOCK_STREAM)
        try:
            await self.loop.sock_connect(s, (server, 53))
            await self.loop.sock_sendall(s, struct.pack("!H", len(q)) + q)
            self.counts["tcp53"] += 1
            n = struct.unpack("!H", await self._recv_exact(s, 2))[0]
            return parse_response(await self._recv_exact(s, n), qid, host)
        finally:
            s.close()

    async def _doh_query(self, ip: str, host: str):
        if (ip, DOH_PORT) not in DOH_ENDPOINTS:
            raise DialRefused(errno.EACCES, "AETHONE: %s is not a DoH endpoint" % ip)
        if self._ssl_ctx is None:
            self._ssl_ctx = self._ssl_factory()
        qid = self.randbits(16)
        q = build_query(host, qid)
        s = self._new_socket(socket.SOCK_STREAM)
        transport = None
        try:
            await self.loop.sock_connect(s, (ip, DOH_PORT))
            reader = asyncio.StreamReader(limit=_DOH_MAX_RESPONSE)
            protocol = asyncio.StreamReaderProtocol(reader)
            transport, _ = await self._create_connection(
                lambda: protocol, sock=s, ssl=self._ssl_ctx, server_hostname=DOH_HOST)
            req = ("GET /dns-query?dns=%s HTTP/1.1\r\nHost: %s\r\n"
                   "Accept: application/dns-message\r\nConnection: close\r\n\r\n"
                   % (_b64url(q), DOH_HOST)).encode("ascii")
            transport.write(req)
            self.counts["doh"] += 1
            raw = b""
            while not _http_complete(raw):
                try:
                    chunk = await reader.read(_DOH_MAX_RESPONSE)
                except (ConnectionError, OSError):
                    break
                if not chunk:
                    break
                raw += chunk
                if len(raw) > _DOH_MAX_RESPONSE:
                    raise DnsError(errno.EMSGSIZE, "DoH response too large")
            return parse_response(parse_http_response(raw), qid, host)
        finally:
            if transport is not None:
                transport.abort()
            else:
                s.close()


# --------------------------------------------------------------------------
# Loop-level dial / listen guards
# --------------------------------------------------------------------------

class DialRefused(OSError):
    pass


class PortInUse(Exception):
    pass


class DialGuard:
    """Replaces loop.create_connection / loop.create_server for the process."""

    def __init__(self, loop, pinner: Pinner, allowed_ips: Iterable[str],
                 monitor: Optional[UpstreamMonitor] = None,
                 ip_to_dc: Optional[Dict[str, int]] = None,
                 on_ready: Optional[Callable[[int], None]] = None,
                 platform: str = sys.platform,
                 cf_bases: Iterable[str] = (),
                 resolver: Optional[Callable] = None,
                 dns_servers: Iterable[str] = (),
                 doh: bool = False) -> None:
        self.loop = loop
        self.pinner = pinner
        self.allowed: Set[str] = set(allowed_ips)
        # CF fallback allow-list; None => every hostname is refused.
        self.cf_re = cf_host_pattern(cf_bases)
        # async resolver(host, port) -> [ipv4 str, ...]. Default: CfResolver
        # (physical DNS -> DoH, pinned); the OS resolver only when neither
        # is configured.
        self.cf_resolver: Optional[CfResolver] = None
        if resolver is None:
            self.cf_resolver = CfResolver(
                loop, pinner, servers=dns_servers, doh=doh,
                create_connection=lambda *a, **k: self._orig_create_connection(*a, **k),
                os_resolve=self._os_resolve)
            resolver = self.cf_resolver.resolve
        self.resolver = resolver
        self.cf_dials = 0
        self.cf_rejected_answers = 0
        self.monitor = monitor
        self.ip_to_dc = ip_to_dc or {}
        self.on_ready = on_ready
        self.platform = platform
        self.dials = 0
        self.refused = 0
        self.ready_sent = False
        self._orig_create_connection = loop.create_connection
        self._orig_create_server = loop.create_server

    def install(self) -> None:
        self.loop.create_connection = self.create_connection
        self.loop.create_server = self.create_server

    def _refuse(self, host, why: str):
        self.refused += 1
        log.warning("refused upstream dial to %s: %s", host, why)
        raise DialRefused(errno.EACCES, "AETHONE: %s" % why)

    async def _os_resolve(self, host: str, port: int) -> List[str]:
        infos = await self.loop.getaddrinfo(host, port, family=socket.AF_INET,
                                            type=socket.SOCK_STREAM)
        out: List[str] = []
        for _fam, _type, _proto, _canon, sa in infos:
            if sa and sa[0] not in out:
                out.append(sa[0])
        return out

    async def create_connection(self, protocol_factory, host=None, port=None, *,
                                ssl=None, family=0, proto=0, flags=0, sock=None,
                                local_addr=None, server_hostname=None, **kwargs):
        if sock is not None or host is None:
            self._refuse(host, "pre-made sockets are not allowed")
        if local_addr is not None:
            self._refuse(host, "local_addr is not allowed")
        for k in ("happy_eyeballs_delay", "interleave", "all_errors"):
            kwargs.pop(k, None)
        try:
            ip = ipaddress.ip_address(str(host))
        except ValueError:
            ip = None
        if ip is None:
            return await self._connect_cf_host(protocol_factory, str(host), port, ssl,
                                               server_hostname, kwargs)
        if ip.version != 4:
            self._refuse(host, "IPv6 upstream is disabled")
        if str(ip) not in self.allowed:
            self._refuse(host, "not a Telegram DC address")

        s = self._pinned_socket()
        try:
            await self.loop.sock_connect(s, (str(ip), int(port)))
            if ssl is not None and server_hostname is None:
                server_hostname = str(ip)
            if ssl is None:
                server_hostname = None
            result = await self._orig_create_connection(
                protocol_factory, sock=s, ssl=ssl,
                server_hostname=server_hostname, **kwargs)
        except BaseException as exc:
            s.close()
            if ssl is None and self.monitor is not None and not isinstance(exc, asyncio.CancelledError):
                self.monitor.failure(self.ip_to_dc.get(str(ip), 0), "tcp %s: %r" % (ip, exc))
            raise
        if ssl is None and self.monitor is not None:
            self.monitor.success(self.ip_to_dc.get(str(ip), 0), "tcp %s" % ip)
        return result

    def _pinned_socket(self) -> socket.socket:
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            s.setblocking(False)
            self.pinner.pin(s)
        except BaseException:
            s.close()
            raise
        self.dials += 1
        return s

    async def _connect_cf_host(self, protocol_factory, host: str, port, ssl,
                               server_hostname, kwargs):
        """CF-fallback dial: allow-listed hostname -> resolver (CfResolver: pinned
        physical DNS, then DoH; IPv4 A only) ->
        Cloudflare-range filter -> pinned socket per candidate IP, in order.
        TLS SNI is the hostname, never the IP."""
        if self.cf_re is None:
            self._refuse(host, "not a literal IP (CF fallback is off; DNS is disabled)")
        if not self.cf_re.fullmatch(host):
            self._refuse(host, "hostname is not on the CF fallback allow-list")
        try:
            port = int(port)
        except (TypeError, ValueError):
            self._refuse(host, "bad port")
        if port not in CF_PORTS:
            self._refuse(host, "port %d is not allowed for CF fallback" % port)
        dc = dc_from_host(host)
        count = self.monitor is not None and not _IN_WS_HOOK.get()
        try:
            answers = await self.resolver(host, port)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            if count:
                self.monitor.failure(dc, "cf %s: resolve: %r" % (host, exc))
            raise
        candidates: List[str] = []
        for a in answers or ():
            if not is_cloudflare_ipv4(a):
                self.cf_rejected_answers += 1
                log.warning("refused CF answer %s for %s: %s", a, host, _answer_reason(a))
                continue
            if a not in candidates:
                candidates.append(a)
        if not candidates:
            if count:
                self.monitor.failure(dc, "cf %s: no Cloudflare address" % host)
            self._refuse(host, "resolver returned no Cloudflare IPv4 address (%s)"
                         % (", ".join(map(str, answers or ())) or "empty"))
        if ssl is None:
            server_hostname = None
        elif server_hostname is None:
            server_hostname = host
        last_exc: Optional[BaseException] = None
        for addr in candidates:
            s = self._pinned_socket()
            self.cf_dials += 1
            try:
                await self.loop.sock_connect(s, (addr, port))
            except asyncio.CancelledError:
                s.close()
                raise
            except OSError as exc:
                s.close()
                last_exc = exc
                log.debug("CF dial %s (%s:%d) failed: %r", host, addr, port, exc)
                continue
            try:
                result = await self._orig_create_connection(
                    protocol_factory, sock=s, ssl=ssl,
                    server_hostname=server_hostname, **kwargs)
            except BaseException as exc:
                s.close()
                if count and not isinstance(exc, asyncio.CancelledError):
                    self.monitor.failure(dc, "cf %s via %s: %r" % (host, addr, exc))
                raise
            if count:
                self.monitor.success(dc, "cf %s via %s" % (host, addr))
            return result
        if count:
            self.monitor.failure(dc, "cf %s: %r" % (host, last_exc))
        assert last_exc is not None
        raise last_exc

    def _bind_listener(self, host: str, port: int) -> socket.socket:
        if host != LISTEN_HOST:
            raise OSError(errno.EADDRNOTAVAIL, "listener must be %s" % LISTEN_HOST)
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            if self.platform == "win32":
                excl = getattr(socket, "SO_EXCLUSIVEADDRUSE", None)
                if excl is not None:
                    s.setsockopt(socket.SOL_SOCKET, excl, 1)
            else:
                s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            s.bind((host, port))
        except BaseException:
            s.close()
            raise
        s.setblocking(False)
        return s

    async def create_server(self, protocol_factory, host=None, port=None, **kwargs):
        try:
            s = self._bind_listener(host, port)
        except OSError as exc:
            code = getattr(exc, "winerror", None) or exc.errno
            if not self.ready_sent and code in _PORT_IN_USE_ERRNOS:
                raise PortInUse("%s:%s: %s" % (host, port, exc.strerror or exc)) from exc
            raise
        for k in ("reuse_address", "reuse_port", "family", "flags"):
            kwargs.pop(k, None)
        server = await self._orig_create_server(protocol_factory, sock=s, **kwargs)
        if not self.ready_sent:
            self.ready_sent = True
            if self.on_ready is not None:
                self.on_ready(s.getsockname()[1])
        return server


# --------------------------------------------------------------------------
# Upstream seams
# --------------------------------------------------------------------------

def seed_cf_domains(config_mod, balancer_obj) -> List[str]:
    """Seeds upstream's balancer with the CF domain list baked into the
    pinned commit (upstream's start_cfproxy_domain_refresh would do this
    before its GitHub loop; we kill that function, so we do it ourselves)."""
    domains = list(config_mod.CFPROXY_DEFAULT_DOMAINS)
    balancer_obj.update_domains_list(domains)
    return domains


def disable_non_dc_network(tgp, config_mod, utils_mod, balancer_obj=None) -> None:
    """Kill every non-Telegram network path of upstream v1.12.0 that AETHONE
    does not use: GitHub domain refresh (start + hourly), update checks and
    the link-host probe. The CF fallback itself is governed by proxy_config
    and DialGuard; when it is on, _run()'s refresh call re-seeds the
    balancer from the baked list instead of touching GitHub."""

    def _no_refresh(*_a, **_k):
        log.info("CF domain list refresh from GitHub: disabled (AETHONE)")
        if balancer_obj is not None and config_mod.proxy_config.fallback_cfproxy:
            n = len(seed_cf_domains(config_mod, balancer_obj))
            log.info("CF domain pool: %d domains baked into upstream %s (no runtime refresh)",
                     n, UPSTREAM_COMMIT[:12])

    def _no_github(*_a, **_k):
        raise DialRefused(errno.EACCES, "AETHONE: GitHub access is disabled")

    config_mod.start_cfproxy_domain_refresh = _no_refresh
    config_mod.refresh_cfproxy_domains = lambda *a, **k: None
    config_mod._fetch_cfproxy_domain_list = lambda *a, **k: []
    config_mod.build_github_opener = _no_github
    utils_mod.build_github_opener = _no_github
    tgp.start_cfproxy_domain_refresh = _no_refresh
    # 0.0.0.0 link-host probe (UDP "connect" to 8.8.8.8): host is fixed anyway.
    utils_mod.get_link_host = lambda host: host
    tgp.get_link_host = lambda host: host


def configure_proxy(proxy_config, args, dc_redirects) -> None:
    proxy_config.host = LISTEN_HOST
    proxy_config.port = args.port
    proxy_config.secret = args.secret
    proxy_config.dc_redirects = dict(dc_redirects)
    proxy_config.buffer_size = max(4, args.buf_kb) * 1024
    proxy_config.pool_size = max(0, args.pool_size)
    proxy_config.fallback_cfproxy = not args.no_cfproxy   # CF fallback: default ON
    proxy_config.cfproxy_user_domains = []     # never user domains (=> baked list)
    proxy_config.cfproxy_worker_domains = []   # CF workers stay off
    proxy_config.cfproxy_h2_media = not args.no_h2         # H2 media: default ON
    proxy_config.disable_secure = False
    proxy_config.fake_tls_domain = ""
    proxy_config.proxy_protocol = False
    proxy_config.force_test_dc = False


_ORIGINALS: Dict[tuple, object] = {}


def _original(obj, name: str):
    """First-seen original of obj.name, so re-installing never double-wraps."""
    key = (id(obj), name)
    if key not in _ORIGINALS:
        _ORIGINALS[key] = getattr(obj, name)
    return _ORIGINALS[key]


class Hooks:
    """Wraps upstream functions to feed the event stream."""

    def __init__(self, monitor: UpstreamMonitor, clients: ClientTracker) -> None:
        self.monitor = monitor
        self.clients = clients
        self.ws_active = 0

    def install(self, tgp, bridge_mod, raw_ws_mod) -> None:
        orig_connect = _original(raw_ws_mod.RawWebSocket, "connect")
        monitor = self.monitor

        async def ws_connect(host, domain, *args, **kwargs):
            dc = dc_from_host(domain)
            token = _IN_WS_HOOK.set(True)
            try:
                ws = await orig_connect(host, domain, *args, **kwargs)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                monitor.failure(dc, "wss %s via %s: %r" % (domain, host, exc))
                raise
            finally:
                _IN_WS_HOOK.reset(token)
            monitor.success(dc, "wss %s via %s" % (domain, host))
            return ws

        raw_ws_mod.RawWebSocket.connect = staticmethod(ws_connect)

        orig_bridge = _original(bridge_mod, "bridge_ws_reencrypt")
        _original(tgp, "bridge_ws_reencrypt")
        hooks = self

        async def bridge_ws(*args, **kwargs):
            hooks.ws_active += 1
            try:
                return await orig_bridge(*args, **kwargs)
            finally:
                hooks.ws_active -= 1

        bridge_mod.bridge_ws_reencrypt = bridge_ws
        tgp.bridge_ws_reencrypt = bridge_ws

        orig_handle = _original(tgp, "_handle_client")
        clients = self.clients

        async def handle_client(*args, **kwargs):
            clients.opened()
            try:
                return await orig_handle(*args, **kwargs)
            finally:
                clients.closed()

        tgp._handle_client = handle_client


# --------------------------------------------------------------------------
# stdin control
# --------------------------------------------------------------------------

class Control:
    def __init__(self, output: Output, pinner: Pinner,
                 request_stop: Callable[[], None],
                 hard_exit: Callable[[int], None],
                 set_dns: Optional[Callable[[List[str]], None]] = None) -> None:
        self.output = output
        self.pinner = pinner
        self.set_dns = set_dns
        self.request_stop = request_stop
        self.hard_exit = hard_exit
        self.shutting_down = False

    def handle_line(self, raw: bytes) -> None:
        line = raw.decode("utf-8", "replace").strip()
        if not line:
            return
        cmd, _, rest = line.partition(" ")
        cmd = cmd.upper()
        if cmd == "IFINDEX":
            try:
                idx = int(rest.strip())
                if not 0 <= idx <= 0xFFFFFFFF:
                    raise ValueError
            except ValueError:
                log.warning("control: bad IFINDEX %r ignored", rest.strip()[:32])
                return
            if idx != self.pinner.ifindex:
                self.pinner.set_ifindex(idx)
                log.info("control: interface index for new upstream dials = %d%s",
                         idx, " (unpinned)" if idx == 0 else "")
        elif cmd == "DNS":
            # DNS [<ipv4> ...]: the physical adapter's DNS servers for the CF
            # fallback (replaces the list; none = DoH only). A token that is
            # not a dotted IPv4 voids the whole line; excluded ranges
            # (loopback, fake-ip, link-local, ...) are dropped one by one.
            try:
                servers = filter_dns_servers(rest.split())
            except ValueError:
                log.warning("control: bad DNS line %r ignored", rest.strip()[:64])
                return
            if self.set_dns is not None:
                self.set_dns(servers)
        elif cmd == "SHUTDOWN":
            if self.shutting_down:
                return
            self.shutting_down = True
            log.info("control: SHUTDOWN")
            self.request_stop()
            t = threading.Timer(SHUTDOWN_DEADLINE, self.hard_exit, args=(EXIT_OK,))
            t.daemon = True
            t.start()
        else:
            log.warning("control: unknown command %r ignored", cmd[:32])

    def on_eof(self) -> None:
        self.output.line(_fmt_plain("INFO", "control: stdin closed (parent gone) - exiting"))
        self.hard_exit(EXIT_OK)

    def run_reader(self, stream, dispatch: Callable[[Callable, bytes], None]) -> None:
        """Blocking reader; call in a daemon thread."""
        try:
            while True:
                raw = stream.readline(4096)
                if not raw:
                    break
                dispatch(self.handle_line, raw)
        except Exception:  # noqa: BLE001 - a broken/absent stdin == parent gone
            pass
        self.on_eof()


def _fmt_plain(level: str, msg: str) -> str:
    return "%s  %-5s  %s" % (time.strftime("%Y-%m-%d %H:%M:%S"), level, msg)


# --------------------------------------------------------------------------
# main
# --------------------------------------------------------------------------

def _hard_exit_factory(output: Output):
    def _hard_exit(code: int) -> None:
        output.flush()
        os._exit(code)
    return _hard_exit


def _setup_logging(output: Output, verbose: bool, censor_filter=None) -> None:
    root = logging.getLogger()
    for h in list(root.handlers):
        root.removeHandler(h)
    handler = OutputLogHandler(output)
    handler.setFormatter(logging.Formatter("%(asctime)s  %(levelname)-5s  %(message)s",
                                           datefmt="%Y-%m-%d %H:%M:%S"))
    if censor_filter is not None:
        handler.addFilter(censor_filter)
    root.addHandler(handler)
    root.setLevel(logging.DEBUG if verbose else logging.INFO)
    for name in ("asyncio", "httpx", "httpcore", "hpack", "h2"):
        logging.getLogger(name).setLevel(logging.WARNING)


def main(argv: Optional[List[str]] = None, *, output: Optional[Output] = None,
         stdin=None, setsockopt: Optional[Callable] = None,
         hard_exit: Optional[Callable[[int], None]] = None,
         install_signals: bool = True,
         resolver: Optional[Callable] = None) -> int:
    """Runs the proxy; returns the exit code (the frozen exe os._exit()s it)."""
    if argv is None:
        argv = sys.argv[1:]
    redactor = Redactor()
    redactor.generic_hex = True          # until the secret is parsed
    output = output or Output(redactor=redactor)
    if output.redact is not redactor:
        redactor = output.redact
        redactor.generic_hex = True
    hard_exit = hard_exit or _hard_exit_factory(output)

    saved = (sys.stderr, sys.excepthook, threading.excepthook)
    sys.stderr = OutputTextStream(output)
    try:
        return _main(argv, output, redactor, stdin, setsockopt, hard_exit, install_signals,
                     resolver)
    finally:
        try:
            sys.stderr.flush()
        except Exception:
            pass
        sys.stderr, sys.excepthook, threading.excepthook = saved


def _main(argv, output, redactor, stdin, setsockopt, hard_exit, install_signals,
          resolver=None) -> int:
    try:
        args, dc_redirects = parse_args(argv)
    except SystemExit:
        output.line("aethone-tgproxy %s (tg-ws-proxy %s @ %s)" % (VERSION, UPSTREAM_VERSION, UPSTREAM_COMMIT))
        return EXIT_OK
    except BadArgs as exc:
        output.event("error", code="bad-args", detail=str(exc))
        return EXIT_BAD_ARGS

    redactor.add_secret(args.secret)
    redactor.generic_hex = False

    # Upstream import happens only now, after stderr is redirected.
    try:
        import proxy as proxy_pkg
        from proxy import tg_ws_proxy as tgp
        from proxy import config as config_mod, utils as utils_mod
        from proxy import bridge as bridge_mod, raw_websocket as raw_ws_mod
        from proxy.balancer import balancer as balancer_obj
        from proxy.stats import stats
    except Exception as exc:
        output.event("error", code="fatal", detail="cannot load proxy core: %r" % exc)
        return EXIT_FATAL

    _setup_logging(output, args.verbose, utils_mod.DomainCensorFilter())

    def _excepthook(tp, val, tb):
        log.error("uncaught: %s", "".join(traceback.format_exception(tp, val, tb)).rstrip())
    sys.excepthook = _excepthook
    threading.excepthook = lambda a: _excepthook(a.exc_type, a.exc_value, a.exc_traceback)

    configure_proxy(config_mod.proxy_config, args, dc_redirects)
    disable_non_dc_network(tgp, config_mod, utils_mod, balancer_obj)
    cf_on = bool(config_mod.proxy_config.fallback_cfproxy)
    cf_bases: List[str] = seed_cf_domains(config_mod, balancer_obj) if cf_on else []

    monitor = UpstreamMonitor(output)
    clients = ClientTracker(output)
    hooks = Hooks(monitor, clients)
    hooks.install(tgp, bridge_mod, raw_ws_mod)

    allowed = set(utils_mod.DC_DEFAULT_IPS.values()) | set(utils_mod.DC_TEST_IPS.values()) \
        | set(dc_redirects.values())
    ip_to_dc: Dict[str, int] = {}
    for table in (utils_mod.DC_TEST_IPS, utils_mod.DC_DEFAULT_IPS, dc_redirects):
        for dc, ip in table.items():
            ip_to_dc[ip] = dc

    pinner = Pinner(args.ifindex, setsockopt=setsockopt)
    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)
    stop_event = asyncio.Event()
    stopping = {"requested": False}

    def request_stop() -> None:
        stopping["requested"] = True
        loop.call_soon_threadsafe(stop_event.set)

    def on_ready(port: int) -> None:
        output.event("ready", port=port, version=VERSION)

    guard = DialGuard(loop, pinner, allowed, monitor=monitor, ip_to_dc=ip_to_dc,
                      on_ready=on_ready, cf_bases=cf_bases, resolver=resolver,
                      dns_servers=args.dns, doh=args.doh)
    guard.install()

    log.info("aethone-tgproxy %s (tg-ws-proxy %s @ %s), python %s, pid %d",
             VERSION, getattr(proxy_pkg, "__version__", "?"), UPSTREAM_COMMIT[:12],
             sys.version.split()[0], os.getpid())
    log.info("hardening: worker/fake-tls off, GitHub refresh off, IPv4 only; "
             "dials = DC literals%s; listener %s, ifindex %d",
             (" + CF fallback (%d baked domains, Cloudflare IPv4 ranges only, h2 media %s)"
              % (len(cf_bases), "on" if config_mod.proxy_config.h2_enabled else "off"))
             if cf_on else " only (CF fallback off)",
             LISTEN_HOST, pinner.ifindex)
    if cf_on:
        r = guard.cf_resolver
        log.info("CF DNS: %s; answers outside Cloudflare's ranges refused",
                 "injected resolver" if r is None else
                 ("%s (own client, pinned sockets)" % r.mode()) if r.configured() else
                 "OS resolver (no --dns / DoH configured)")

    set_dns = guard.cf_resolver.set_servers if guard.cf_resolver is not None else None
    control = Control(output, pinner, request_stop, hard_exit, set_dns=set_dns)
    if args.aethone_control == "stdin":
        src = stdin if stdin is not None else getattr(sys.stdin, "buffer", sys.stdin)

        def dispatch(fn, raw):
            try:
                loop.call_soon_threadsafe(fn, raw)
            except RuntimeError:   # loop closed
                pass

        threading.Thread(target=control.run_reader, args=(src, dispatch),
                         name="aethone-control", daemon=True).start()

    if install_signals:
        for signame in ("SIGINT", "SIGTERM", "SIGBREAK"):
            sig = getattr(signal, signame, None)
            if sig is None:
                continue
            try:
                signal.signal(sig, lambda *_: request_stop())
            except (ValueError, OSError):
                pass

    async def stats_loop():
        while True:
            await asyncio.sleep(STATS_INTERVAL)
            output.event("stats", clients=stats.connections_active,
                         ws_active=hooks.ws_active, up=stats.bytes_up,
                         down=stats.bytes_down,
                         errors=stats.ws_errors + monitor.failures + guard.refused)

    async def runner() -> int:
        st = asyncio.ensure_future(stats_loop())
        try:
            await tgp._run(stop_event)
        finally:
            st.cancel()
        if stopping["requested"]:
            log.info("Shutting down. Final stats: %s", stats.summary())
            return EXIT_OK
        output.event("error", code="fatal", detail="listener lost and could not be restored")
        return EXIT_FATAL

    try:
        code = loop.run_until_complete(runner())
    except PortInUse as exc:
        output.event("error", code="port-in-use", detail=str(exc))
        code = EXIT_PORT_IN_USE
    except KeyboardInterrupt:
        code = EXIT_OK
    except BaseException as exc:  # noqa: BLE001 - last line of defence
        log.error("fatal: %s", "".join(traceback.format_exception(type(exc), exc, exc.__traceback__)).rstrip())
        output.event("error", code="fatal", detail=repr(exc)[:300])
        code = EXIT_FATAL
    finally:
        try:
            loop.close()
        except Exception:
            pass
    return code


def entry() -> None:  # pragma: no cover - exercised by the live smoke
    code = main()
    try:
        sys.stdout.flush()
    except Exception:
        pass
    # os._exit: never block interpreter shutdown on the daemon stdin reader.
    os._exit(code)


if __name__ == "__main__":  # pragma: no cover
    entry()
