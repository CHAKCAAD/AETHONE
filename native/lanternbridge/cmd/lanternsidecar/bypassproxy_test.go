package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"testing"
	"time"
)

func TestSOCKSUDPHeaderRoundTrip(t *testing.T) {
	pkt := buildSOCKSUDP(net.IPv4(1, 2, 3, 4), 53, []byte("hello"))
	host, port, payload, ok := parseSOCKSUDP(pkt)
	if !ok || host != "1.2.3.4" || port != 53 || string(payload) != "hello" {
		t.Fatalf("v4 round trip: %v %q %d %q", ok, host, port, payload)
	}
	dom := append([]byte{0, 0, 0, 0x03, 11}, []byte("example.org")...)
	dom = binary.BigEndian.AppendUint16(dom, 443)
	dom = append(dom, 'x')
	host, port, payload, ok = parseSOCKSUDP(dom)
	if !ok || host != "example.org" || port != 443 || string(payload) != "x" {
		t.Fatalf("domain: %v %q %d %q", ok, host, port, payload)
	}
	for name, bad := range map[string][]byte{
		"short":    {0, 0},
		"fragment": {0, 0, 1, 0x01, 1, 2, 3, 4, 0, 53},
		"atyp":     {0, 0, 0, 0x09, 1, 2, 3, 4, 0, 53},
		"trunc4":   {0, 0, 0, 0x01, 1, 2},
		"empty-dn": {0, 0, 0, 0x03, 0, 0, 53},
	} {
		if _, _, _, ok := parseSOCKSUDP(bad); ok {
			t.Fatalf("%s accepted", name)
		}
	}
}

func TestBypassProxyRefusesNonLoopback(t *testing.T) {
	if _, err := startBypassProxy(context.Background(), "0.0.0.0:0"); err == nil {
		t.Fatal("non-loopback bind accepted")
	}
}

func startTestBypass(t *testing.T) (*bypassProxy, string, context.CancelFunc) {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	p, err := startBypassProxy(ctx, "127.0.0.1:0")
	if err != nil {
		cancel()
		t.Fatal(err)
	}
	return p, p.ln.Addr().String(), cancel
}

func socksGreet(t *testing.T, c net.Conn, cmd byte, host net.IP, port uint16) []byte {
	t.Helper()
	if _, err := c.Write([]byte{5, 1, 0}); err != nil {
		t.Fatal(err)
	}
	var g [2]byte
	if _, err := io.ReadFull(c, g[:]); err != nil || g != [2]byte{5, 0} {
		t.Fatalf("greeting %v %v", g, err)
	}
	req := []byte{5, cmd, 0, 1}
	req = append(req, host.To4()...)
	req = binary.BigEndian.AppendUint16(req, port)
	if _, err := c.Write(req); err != nil {
		t.Fatal(err)
	}
	rep := make([]byte, 10)
	if _, err := io.ReadFull(c, rep); err != nil {
		t.Fatal(err)
	}
	return rep
}

func TestBypassProxyConnect(t *testing.T) {
	echo, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer echo.Close()
	go func() {
		c, err := echo.Accept()
		if err == nil {
			_, _ = io.Copy(c, c)
			c.Close()
		}
	}()
	p, addr, cancel := startTestBypass(t)
	defer func() { cancel(); p.close() }()
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(5 * time.Second))
	ep := echo.Addr().(*net.TCPAddr)
	if rep := socksGreet(t, c, 0x01, ep.IP, uint16(ep.Port)); rep[1] != 0 {
		t.Fatalf("connect reply %v", rep)
	}
	if _, err := c.Write([]byte("ping")); err != nil {
		t.Fatal(err)
	}
	got := make([]byte, 4)
	if _, err := io.ReadFull(c, got); err != nil || string(got) != "ping" {
		t.Fatalf("echo %q %v", got, err)
	}
}

func TestBypassProxyConnectFailureIsNotSuccess(t *testing.T) {
	// a closed port: the reply must be a failure, never 0x00 (Radiance's
	// bypass client treats a failure as final instead of looping the TUN).
	l, _ := net.Listen("tcp", "127.0.0.1:0")
	dead := l.Addr().(*net.TCPAddr)
	l.Close()
	p, addr, cancel := startTestBypass(t)
	defer func() { cancel(); p.close() }()
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(5 * time.Second))
	if rep := socksGreet(t, c, 0x01, dead.IP, uint16(dead.Port)); rep[1] == 0 {
		t.Fatalf("dead target reported success: %v", rep)
	}
}

func TestBypassProxyUDPAssociate(t *testing.T) {
	// directListenPacket opens udp4 0.0.0.0:0 — fine on the host.
	echo, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer echo.Close()
	go func() {
		buf := make([]byte, 2048)
		for {
			n, from, err := echo.ReadFrom(buf)
			if err != nil {
				return
			}
			_, _ = echo.WriteTo(bytes.ToUpper(buf[:n]), from)
		}
	}()
	p, addr, cancel := startTestBypass(t)
	defer func() { cancel(); p.close() }()
	ctrl, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer ctrl.Close()
	_ = ctrl.SetDeadline(time.Now().Add(5 * time.Second))
	rep := socksGreet(t, ctrl, 0x03, net.IPv4zero, 0)
	if rep[1] != 0 {
		t.Fatalf("associate reply %v", rep)
	}
	relay := &net.UDPAddr{IP: net.IP(rep[4:8]), Port: int(binary.BigEndian.Uint16(rep[8:10]))}
	u, err := net.DialUDP("udp4", nil, relay)
	if err != nil {
		t.Fatal(err)
	}
	defer u.Close()
	_ = u.SetDeadline(time.Now().Add(5 * time.Second))
	ea := echo.LocalAddr().(*net.UDPAddr)
	if _, err := u.Write(buildSOCKSUDP(ea.IP, uint16(ea.Port), []byte("dns?"))); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 2048)
	n, err := u.Read(buf)
	if err != nil {
		t.Fatal(err)
	}
	host, port, payload, ok := parseSOCKSUDP(buf[:n])
	if !ok || host != "127.0.0.1" || int(port) != ea.Port || string(payload) != "DNS?" {
		t.Fatalf("udp answer %v %q %d %q", ok, host, port, payload)
	}
}

func TestShutdownRequestIsIdempotent(t *testing.T) {
	requestShutdown()
	requestShutdown()
	select {
	case <-shutdownRequested:
	default:
		t.Fatal("shutdown channel not closed")
	}
}
