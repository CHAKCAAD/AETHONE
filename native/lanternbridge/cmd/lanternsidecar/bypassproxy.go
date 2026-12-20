// AETHONE round 32 (Lantern on Windows) — the sidecar's own TUN bypass.
//
// Android keeps the sidecar's dials out of the VpnService by uid (the app
// uid is excluded), Linux by exclude_uid. Windows has no per-process route:
// zeptun's TUN owns 0.0.0.0/1 + 128.0.0.0/1, so every socket lantern.exe
// opens would enter the TUN, reach zeptun, come back to lantern.exe's own
// SOCKS listener and loop. Two roads cover everything Radiance dials:
//
//  1. sing-box (the proxy data path and its DoH resolvers): Radiance sets
//     route.auto_detect_interface, and sing-box's Windows interface monitor
//     follows the 0.0.0.0/0 default route — the PHYSICAL uplink, because the
//     TUN only adds the two /1 halves — and binds every outbound there.
//  2. Radiance's own HTTP stacks (kindling: the config fetch, domain
//     fronting, the smart dialer, the DNS tunnel; the server manager) dial
//     through radiance/bypass, which first tries a SOCKS5 "bypass proxy" on
//     127.0.0.1:14985 (the Lantern desktop VPN serves it) and only dials
//     directly when nothing listens there. With --bypass-physical the
//     sidecar serves that port itself (this file): CONNECT and UDP
//     ASSOCIATE, every outbound socket pinned to the physical interface
//     (IP_UNICAST_IF, physical_windows.go) and every name resolved over
//     the physical interface's own DNS servers, never the TUN's fake-ip
//     resolver.
//
// The routed front's [direct] dials (routefront.go) use the same pinned
// dialer. Loopback destinations are never pinned.
package main

import (
	"bufio"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"log"
	"net"
	"strconv"
	"sync"
	"time"
)

// radianceBypassAddress is radiance/bypass.ProxyPort on loopback (the
// pinned Radiance revision: bypass/bypass.go `ProxyPort = 14985`).
const radianceBypassAddress = "127.0.0.1:14985"

const (
	bypassDialTimeout = 30 * time.Second
	bypassUDPIdle     = 2 * time.Minute
)

// directDial is every non-Lantern dial the sidecar makes itself (the routed
// front's [direct] leg, the bypass proxy). Plain by default; Windows'
// --bypass-physical swaps in the physical-interface dialer.
var directDial = (&net.Dialer{Timeout: frontDialTimeout, KeepAlive: 30 * time.Second}).DialContext

// directListenPacket opens the bypass proxy's outbound UDP socket.
var directListenPacket = func(ctx context.Context, network, address string) (net.PacketConn, error) {
	var lc net.ListenConfig
	return lc.ListenPacket(ctx, network, address)
}

// directResolve resolves a name for a UDP datagram's destination.
var directResolve = func(ctx context.Context, host string) ([]net.IP, error) {
	addrs, err := net.DefaultResolver.LookupIPAddr(ctx, host)
	if err != nil {
		return nil, err
	}
	out := make([]net.IP, 0, len(addrs))
	for _, a := range addrs {
		out = append(out, a.IP)
	}
	return out, nil
}

// bypassProxy is the loopback SOCKS5 server radiance/bypass dials.
type bypassProxy struct {
	ln  net.Listener
	wg  sync.WaitGroup
	cfg bypassConfig
}

// bypassConfig — AETHONE «Lantern over WARP» (upstream.go): with an
// upstream every CONNECT is relayed through it and UDP ASSOCIATE is
// refused; admit (when set) decides per accepted connection, before any
// byte is read (the chain admits only this process's own sockets).
type bypassConfig struct {
	upstream *upstreamSOCKS
	admit    func(net.Conn) bool
}

// startBypassProxy listens on address (loopback only). A busy port is not
// fatal: Radiance then dials directly (or through whoever owns the port).
func startBypassProxy(ctx context.Context, address string) (*bypassProxy, error) {
	return startBypassProxyWith(ctx, address, bypassConfig{})
}

func startBypassProxyWith(ctx context.Context, address string, cfg bypassConfig) (*bypassProxy, error) {
	if !isLoopbackAddress(address) {
		return nil, errors.New("the bypass proxy must bind to loopback only")
	}
	ln, err := net.Listen("tcp", address)
	if err != nil {
		return nil, err
	}
	p := &bypassProxy{ln: ln, cfg: cfg}
	go func() {
		<-ctx.Done()
		_ = ln.Close()
	}()
	p.wg.Add(1)
	go func() {
		defer p.wg.Done()
		for {
			c, err := ln.Accept()
			if err != nil {
				var ne net.Error
				if errors.As(err, &ne) && ne.Timeout() {
					continue
				}
				return
			}
			go p.handle(ctx, c)
		}
	}()
	return p, nil
}

func (p *bypassProxy) close() {
	if p == nil {
		return
	}
	_ = p.ln.Close()
	p.wg.Wait()
}

func (p *bypassProxy) handle(ctx context.Context, c net.Conn) {
	defer c.Close()
	if p.cfg.admit != nil && !p.cfg.admit(c) {
		log.Printf("LANTERN_CHAIN bypass relay refused %s: not a socket of this process", c.RemoteAddr())
		return
	}
	_ = c.SetDeadline(time.Now().Add(frontHandshakeTimeout))
	br := bufio.NewReader(c)
	req, err := readSOCKSRequest(br, c)
	if err != nil {
		return
	}
	switch req.cmd {
	case 0x01: // CONNECT
		dctx, cancel := context.WithTimeout(ctx, bypassDialTimeout)
		var up net.Conn
		var err error
		if p.cfg.upstream != nil {
			// the chain: through the upstream, the name resolved behind it
			up, err = p.cfg.upstream.dial(dctx, req.host, req.port)
		} else {
			up, err = directDial(dctx, "tcp", net.JoinHostPort(req.host, strconv.Itoa(int(req.port))))
		}
		cancel()
		if err != nil {
			socksReply(c, 0x05) // connection refused / unreachable
			return
		}
		socksReply(c, 0x00)
		_ = c.SetDeadline(time.Time{})
		relayPair(c, br, up)
	case 0x03: // UDP ASSOCIATE
		if p.cfg.upstream != nil {
			// the chain never opens a direct UDP socket; the transport that
			// asked fails instead of leaving around the upstream
			socksReply(c, 0x07)
			return
		}
		p.associate(ctx, c)
	default:
		socksReply(c, 0x07) // command not supported
	}
}

// associate relays one SOCKS5 UDP association: the client's datagrams
// (RFC 1928 §7 header) go out of a pinned socket to their destination, the
// answers come back wrapped. The association lives as long as the control
// connection.
func (p *bypassProxy) associate(ctx context.Context, ctrl net.Conn) {
	local, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		socksReply(ctrl, 0x01)
		return
	}
	defer local.Close()
	out, err := directListenPacket(ctx, "udp4", "0.0.0.0:0")
	if err != nil {
		socksReply(ctrl, 0x01)
		return
	}
	defer out.Close()
	la := local.LocalAddr().(*net.UDPAddr)
	reply := []byte{0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0}
	binary.BigEndian.PutUint16(reply[8:], uint16(la.Port))
	if _, err := ctrl.Write(reply); err != nil {
		return
	}
	_ = ctrl.SetDeadline(time.Time{})

	var (
		mu     sync.Mutex
		client *net.UDPAddr
	)
	done := make(chan struct{})
	var once sync.Once
	stop := func() { once.Do(func() { close(done); _ = local.Close(); _ = out.Close() }) }
	defer stop()

	// The control connection ending ends the association.
	go func() {
		_, _ = io.Copy(io.Discard, ctrl)
		stop()
	}()
	// client -> destination
	go func() {
		defer stop()
		buf := make([]byte, 64*1024)
		for {
			_ = local.SetReadDeadline(time.Now().Add(bypassUDPIdle))
			n, from, err := local.ReadFrom(buf)
			if err != nil {
				return
			}
			fu, ok := from.(*net.UDPAddr)
			if !ok || !fu.IP.IsLoopback() {
				continue // loopback clients only
			}
			mu.Lock()
			client = fu
			mu.Unlock()
			host, port, payload, ok := parseSOCKSUDP(buf[:n])
			if !ok {
				continue
			}
			ip := net.ParseIP(host)
			if ip == nil {
				rctx, cancel := context.WithTimeout(ctx, 5*time.Second)
				ips, err := directResolve(rctx, host)
				cancel()
				if err != nil {
					continue
				}
				for _, cand := range ips {
					if cand.To4() != nil {
						ip = cand
						break
					}
				}
				if ip == nil {
					continue
				}
			}
			if ip.To4() == nil {
				continue // the pinned socket is IPv4 (the TUN is IPv4-only too)
			}
			_, _ = out.WriteTo(payload, &net.UDPAddr{IP: ip, Port: int(port)})
		}
	}()
	// destination -> client
	go func() {
		defer stop()
		buf := make([]byte, 64*1024)
		for {
			_ = out.SetReadDeadline(time.Now().Add(bypassUDPIdle))
			n, from, err := out.ReadFrom(buf)
			if err != nil {
				return
			}
			fu, ok := from.(*net.UDPAddr)
			if !ok {
				continue
			}
			mu.Lock()
			to := client
			mu.Unlock()
			if to == nil {
				continue
			}
			_, _ = local.WriteTo(buildSOCKSUDP(fu.IP, uint16(fu.Port), buf[:n]), to)
		}
	}()
	<-done
}

// parseSOCKSUDP splits an RFC 1928 §7 UDP request header off its payload.
// Fragmented datagrams (FRAG != 0) are dropped, as most servers do.
func parseSOCKSUDP(b []byte) (host string, port uint16, payload []byte, ok bool) {
	if len(b) < 4 || b[0] != 0 || b[1] != 0 || b[2] != 0 {
		return "", 0, nil, false
	}
	i := 4
	switch b[3] {
	case 0x01:
		if len(b) < i+4+2 {
			return "", 0, nil, false
		}
		host = net.IP(b[i : i+4]).String()
		i += 4
	case 0x04:
		if len(b) < i+16+2 {
			return "", 0, nil, false
		}
		host = net.IP(b[i : i+16]).String()
		i += 16
	case 0x03:
		if len(b) < i+1 {
			return "", 0, nil, false
		}
		l := int(b[i])
		i++
		if l == 0 || len(b) < i+l+2 {
			return "", 0, nil, false
		}
		host = string(b[i : i+l])
		i += l
	default:
		return "", 0, nil, false
	}
	port = binary.BigEndian.Uint16(b[i : i+2])
	return host, port, b[i+2:], true
}

// buildSOCKSUDP wraps an answer for the client (IPv4 or IPv6 source).
func buildSOCKSUDP(ip net.IP, port uint16, payload []byte) []byte {
	var out []byte
	if v4 := ip.To4(); v4 != nil {
		out = make([]byte, 0, 10+len(payload))
		out = append(out, 0, 0, 0, 0x01)
		out = append(out, v4...)
	} else {
		out = make([]byte, 0, 22+len(payload))
		out = append(out, 0, 0, 0, 0x04)
		out = append(out, ip.To16()...)
	}
	out = binary.BigEndian.AppendUint16(out, port)
	return append(out, payload...)
}

// enableBypass wires the physical-interface dialers (Windows) and serves
// radiance/bypass's port. Returns the running proxy (nil when the port is
// taken or the platform has no pinning).
func enableBypass(ctx context.Context) *bypassProxy {
	if err := enablePhysicalBypass(); err != nil {
		log.Printf("LANTERN_BYPASS off: %v", err)
		return nil
	}
	p, err := startBypassProxy(ctx, radianceBypassAddress)
	if err != nil {
		log.Printf("LANTERN_BYPASS proxy not served (%v); Radiance dials pinned-direct only through sing-box", err)
		return nil
	}
	log.Printf("LANTERN_BYPASS on: %s, outbound sockets pinned to the physical interface", radianceBypassAddress)
	return p
}
