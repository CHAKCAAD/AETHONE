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
        It is resolved through the OS resolver, IPv4 only, and only answers
        inside Cloudflare's published IPv4 ranges are dialled (a poisoned
        answer such as 10.10.34.x is refused). TLS SNI stays the hostname.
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
  stdin  : `IFINDEX <n>` | `SHUTDOWN` ; EOF => exit 0 immediately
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
                 resolver: Optional[Callable] = None) -> None:
        self.loop = loop
        self.pinner = pinner
        self.allowed: Set[str] = set(allowed_ips)
        # CF fallback allow-list; None => every hostname is refused.
        self.cf_re = cf_host_pattern(cf_bases)
        # async resolver(host, port) -> [ipv4 str, ...]; default: OS resolver
        self.resolver = resolver or self._os_resolve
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
        """CF-fallback dial: allow-listed hostname -> OS resolver (IPv4) ->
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
                 hard_exit: Callable[[int], None]) -> None:
        self.output = output
        self.pinner = pinner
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
                      on_ready=on_ready, cf_bases=cf_bases, resolver=resolver)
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

    control = Control(output, pinner, request_stop, hard_exit)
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
