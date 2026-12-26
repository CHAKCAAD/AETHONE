// AETHONE «Lantern over WARP» — the sidecar half of the chain.
//
// With --upstream-socks <loopback host:port> (the Aether core's WARP SOCKS5
// listener, 127.0.0.1:1819) EVERY network road Radiance has is chained
// through that listener; nothing the sidecar starts dials the internet on
// its own:
//
//  1. sing-box (every Lantern server protocol, the proxyless outbound, the
//     "direct" outbound and the DoH resolvers): the patched Radiance
//     (scripts/radiance-upstream-chain.patch, vpn/aethone_upstream.go) reads
//     AETHONE_UPSTREAM_SOCKS[/_USERNAME/_PASSWORD], set here before
//     lanternbridge.Init, and detours every dialer through a SOCKS5 outbound
//     to the upstream. A malformed setting fails the box build (fail closed).
//  2. Radiance's own HTTP stacks (kindling: the config fetch, domain
//     fronting, the smart dialer, the DNS tunnel; the server manager) dial
//     through radiance/bypass, which uses the SOCKS5 proxy on
//     127.0.0.1:14985 whenever something listens there and dials directly
//     ONLY when nothing does (bypass.go DialContext: a reachable proxy's
//     error is returned, never retried directly). The sidecar therefore
//     serves that port itself, relaying CONNECT through the upstream, and
//     REFUSES to start when it cannot bind it (fail closed — otherwise
//     Radiance would dial around the chain, or through a stranger's
//     listener). UDP ASSOCIATE is refused on it: the upstream's UDP relay
//     is not offered to the relay's clients (a refused association fails the
//     transport that wanted it; it never falls back to a direct socket).
//     The relay admits only sockets of THIS process (own-process check over
//     /proc/self/fd, ownprocess_linux.go): another app on the device must
//     not borrow the chained, authenticated road into WARP.
//
// Credentials: under the Family Shield loopback gate the Aether core admits
// another process on its socks5 listener only with RFC 1929 user "aethone"
// and the session secret — the SAME secret file the sidecar already gets as
// --socks-auth-file, so no new secret exists and none reaches argv.
package main

import (
	"bufio"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"strconv"
	"time"
)

const upstreamHandshakeTimeout = 10 * time.Second

// upstreamSOCKS is the chained upstream (the WARP listener).
type upstreamSOCKS struct {
	addr string
	user string
	pass string
}

// newUpstream validates the flag value: a loopback IP literal with a port.
func newUpstream(addr, user, pass string) (*upstreamSOCKS, error) {
	host, port, err := net.SplitHostPort(addr)
	if err != nil {
		return nil, fmt.Errorf("upstream %q: %w", addr, err)
	}
	ip := net.ParseIP(host)
	if ip == nil || !ip.IsLoopback() {
		return nil, fmt.Errorf("upstream %q must be a loopback IP address", addr)
	}
	if p, err := strconv.Atoi(port); err != nil || p <= 0 || p > 65535 {
		return nil, fmt.Errorf("upstream %q: bad port", addr)
	}
	if (user == "") != (pass == "") {
		return nil, errors.New("upstream credentials need both user and password")
	}
	return &upstreamSOCKS{addr: net.JoinHostPort(ip.String(), port), user: user, pass: pass}, nil
}

// env publishes the chain to the patched Radiance (before Init).
func (u *upstreamSOCKS) env() {
	_ = os.Setenv("AETHONE_UPSTREAM_SOCKS", u.addr)
	if u.user != "" {
		_ = os.Setenv("AETHONE_UPSTREAM_USERNAME", u.user)
		_ = os.Setenv("AETHONE_UPSTREAM_PASSWORD", u.pass)
	} else {
		_ = os.Unsetenv("AETHONE_UPSTREAM_USERNAME")
		_ = os.Unsetenv("AETHONE_UPSTREAM_PASSWORD")
	}
}

// clearUpstreamEnv: standalone Lantern never inherits a chain setting.
func clearUpstreamEnv() {
	_ = os.Unsetenv("AETHONE_UPSTREAM_SOCKS")
	_ = os.Unsetenv("AETHONE_UPSTREAM_USERNAME")
	_ = os.Unsetenv("AETHONE_UPSTREAM_PASSWORD")
}

// greet opens a connection and completes the SOCKS5 greeting (and RFC 1929
// when credentials are set). The returned conn is ready for a request.
func (u *upstreamSOCKS) greet(ctx context.Context) (net.Conn, *bufio.Reader, error) {
	d := net.Dialer{Timeout: upstreamHandshakeTimeout}
	c, err := d.DialContext(ctx, "tcp", u.addr)
	if err != nil {
		return nil, nil, fmt.Errorf("upstream %s unreachable: %w", u.addr, err)
	}
	_ = c.SetDeadline(time.Now().Add(upstreamHandshakeTimeout))
	method := byte(0x00)
	if u.user != "" {
		method = 0x02
	}
	if _, err := c.Write([]byte{0x05, 0x01, method}); err != nil {
		c.Close()
		return nil, nil, err
	}
	br := bufio.NewReader(c)
	var sel [2]byte
	if _, err := io.ReadFull(br, sel[:]); err != nil {
		c.Close()
		return nil, nil, fmt.Errorf("upstream %s greeting: %w", u.addr, err)
	}
	if sel[0] != 0x05 || sel[1] != method {
		c.Close()
		return nil, nil, fmt.Errorf("upstream %s refused the greeting (method %#x)", u.addr, sel[1])
	}
	if method == 0x02 {
		req := []byte{0x01, byte(len(u.user))}
		req = append(req, u.user...)
		req = append(req, byte(len(u.pass)))
		req = append(req, u.pass...)
		if _, err := c.Write(req); err != nil {
			c.Close()
			return nil, nil, err
		}
		var st [2]byte
		if _, err := io.ReadFull(br, st[:]); err != nil || st[1] != 0x00 {
			c.Close()
			return nil, nil, fmt.Errorf("upstream %s refused the session credentials", u.addr)
		}
	}
	return c, br, nil
}

// check proves the upstream answers SOCKS5 (with the credentials) before
// Radiance is pointed at it. The Dart walk already proved WARP's data path
// end to end; this catches a dead or foreign listener at the sidecar's own
// start.
func (u *upstreamSOCKS) check(ctx context.Context) error {
	c, _, err := u.greet(ctx)
	if err != nil {
		return err
	}
	return c.Close()
}

// dial opens a TCP stream to host:port through the upstream. A name is
// passed as a name (ATYP 3): it is resolved behind the upstream (in WARP),
// never on this device.
func (u *upstreamSOCKS) dial(ctx context.Context, host string, port uint16) (net.Conn, error) {
	c, br, err := u.greet(ctx)
	if err != nil {
		return nil, err
	}
	req := []byte{0x05, 0x01, 0x00}
	if ip := net.ParseIP(host); ip != nil {
		if v4 := ip.To4(); v4 != nil {
			req = append(req, 0x01)
			req = append(req, v4...)
		} else {
			req = append(req, 0x04)
			req = append(req, ip.To16()...)
		}
	} else {
		if len(host) == 0 || len(host) > 255 {
			c.Close()
			return nil, errors.New("bad host name")
		}
		req = append(req, 0x03, byte(len(host)))
		req = append(req, host...)
	}
	req = binary.BigEndian.AppendUint16(req, port)
	if _, err := c.Write(req); err != nil {
		c.Close()
		return nil, err
	}
	var head [4]byte
	if _, err := io.ReadFull(br, head[:]); err != nil {
		c.Close()
		return nil, err
	}
	if head[1] != 0x00 {
		c.Close()
		return nil, fmt.Errorf("upstream refused %s:%d (reply %#x)", host, port, head[1])
	}
	var skip int
	switch head[3] {
	case 0x01:
		skip = 4 + 2
	case 0x04:
		skip = 16 + 2
	case 0x03:
		l, err := br.ReadByte()
		if err != nil {
			c.Close()
			return nil, err
		}
		skip = int(l) + 2
	default:
		c.Close()
		return nil, errors.New("upstream sent a bad reply address")
	}
	if _, err := io.CopyN(io.Discard, br, int64(skip)); err != nil {
		c.Close()
		return nil, err
	}
	_ = c.SetDeadline(time.Time{})
	if br.Buffered() > 0 {
		return &bufferedConn{Conn: c, r: br}, nil
	}
	return c, nil
}

type bufferedConn struct {
	net.Conn
	r *bufio.Reader
}

func (b *bufferedConn) Read(p []byte) (int, error) { return b.r.Read(p) }

func (b *bufferedConn) CloseWrite() error {
	if cw, ok := b.Conn.(closeWriter); ok {
		return cw.CloseWrite()
	}
	return nil
}

// startChainedBypass serves radiance/bypass's port for the chain. Unlike
// the Windows physical bypass, failing to bind it is FATAL: Radiance would
// otherwise dial its config/fronting traffic around the chain.
func startChainedBypass(ctx context.Context, address string, up *upstreamSOCKS) (*bypassProxy, error) {
	if !ownProcessCheckSupported() {
		return nil, errors.New("the chained bypass relay needs the own-process check (Linux/Android/Windows only)")
	}
	p, err := startBypassProxyWith(ctx, address, bypassConfig{upstream: up, admit: ownProcessConn})
	if err != nil {
		return nil, fmt.Errorf("serve radiance/bypass on %s for the chain: %w", address, err)
	}
	log.Printf("LANTERN_CHAIN bypass relay on %s -> upstream %s (own-process clients only)", address, up.addr)
	return p, nil
}
