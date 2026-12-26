package main

import (
	"bufio"
	"context"
	"encoding/binary"
	"io"
	"net"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeWARP is a minimal SOCKS5 server standing in for the Aether core's
// gated 1819 listener: RFC 1929 with one user, CONNECT only. It records
// every target it was asked for, so a test can prove a dial went THROUGH it.
type fakeWARP struct {
	ln      net.Listener
	user    string
	pass    string
	mu      sync.Mutex
	targets []string
}

func newFakeWARP(t *testing.T, user, pass string) *fakeWARP {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeWARP{ln: ln, user: user, pass: pass}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go f.serve(c)
		}
	}()
	t.Cleanup(func() { ln.Close() })
	return f
}

func (f *fakeWARP) addr() string { return f.ln.Addr().String() }

func (f *fakeWARP) seen() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.targets...)
}

func (f *fakeWARP) serve(c net.Conn) {
	defer c.Close()
	br := bufio.NewReader(c)
	var head [2]byte
	if _, err := io.ReadFull(br, head[:]); err != nil {
		return
	}
	methods := make([]byte, head[1])
	io.ReadFull(br, methods)
	want := byte(0x00)
	if f.user != "" {
		want = 0x02
	}
	if !strings.Contains(string(methods), string([]byte{want})) {
		c.Write([]byte{0x05, 0xff})
		return
	}
	c.Write([]byte{0x05, want})
	if want == 0x02 {
		ver, _ := br.ReadByte()
		ul, _ := br.ReadByte()
		u := make([]byte, ul)
		io.ReadFull(br, u)
		pl, _ := br.ReadByte()
		p := make([]byte, pl)
		io.ReadFull(br, p)
		if ver != 0x01 || string(u) != f.user || string(p) != f.pass {
			c.Write([]byte{0x01, 0x01})
			return
		}
		c.Write([]byte{0x01, 0x00})
	}
	var req [4]byte
	if _, err := io.ReadFull(br, req[:]); err != nil {
		return
	}
	var host string
	switch req[3] {
	case 0x01:
		b := make([]byte, 4)
		io.ReadFull(br, b)
		host = net.IP(b).String()
	case 0x03:
		l, _ := br.ReadByte()
		b := make([]byte, l)
		io.ReadFull(br, b)
		host = string(b)
	default:
		return
	}
	var pb [2]byte
	io.ReadFull(br, pb[:])
	port := binary.BigEndian.Uint16(pb[:])
	f.mu.Lock()
	f.targets = append(f.targets, net.JoinHostPort(host, strconv.Itoa(int(port))))
	f.mu.Unlock()
	if req[1] != 0x01 {
		c.Write([]byte{0x05, 0x07, 0, 1, 0, 0, 0, 0, 0, 0})
		return
	}
	// the test's "internet": a name resolves to loopback here
	dst := host
	if net.ParseIP(host) == nil {
		dst = "127.0.0.1"
	}
	up, err := net.Dial("tcp", net.JoinHostPort(dst, strconv.Itoa(int(port))))
	if err != nil {
		c.Write([]byte{0x05, 0x05, 0, 1, 0, 0, 0, 0, 0, 0})
		return
	}
	defer up.Close()
	c.Write([]byte{0x05, 0x00, 0, 1, 127, 0, 0, 1, 0, 0})
	go io.Copy(up, br)
	io.Copy(c, up)
}

func upEchoServer(t *testing.T) *net.TCPAddr {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() { defer c.Close(); io.Copy(c, c) }()
		}
	}()
	t.Cleanup(func() { ln.Close() })
	return ln.Addr().(*net.TCPAddr)
}

func TestNewUpstreamValidation(t *testing.T) {
	for _, bad := range []string{"0.0.0.0:1819", "192.168.1.2:1819", "localhost:1819", "127.0.0.1", "127.0.0.1:0", "127.0.0.1:70000"} {
		if _, err := newUpstream(bad, "", ""); err == nil {
			t.Fatalf("%q accepted", bad)
		}
	}
	if _, err := newUpstream("127.0.0.1:1819", "aethone", ""); err == nil {
		t.Fatal("half a credential accepted")
	}
	u, err := newUpstream("127.0.0.1:1819", "aethone", strings.Repeat("ab", 32))
	if err != nil || u.addr != "127.0.0.1:1819" {
		t.Fatalf("good upstream: %v %+v", err, u)
	}
}

func TestUpstreamEnvAndClear(t *testing.T) {
	u, _ := newUpstream("127.0.0.1:1819", "aethone", "secret")
	u.env()
	if os.Getenv("AETHONE_UPSTREAM_SOCKS") != "127.0.0.1:1819" || os.Getenv("AETHONE_UPSTREAM_PASSWORD") != "secret" {
		t.Fatal("chain env not published")
	}
	clearUpstreamEnv()
	for _, k := range []string{"AETHONE_UPSTREAM_SOCKS", "AETHONE_UPSTREAM_USERNAME", "AETHONE_UPSTREAM_PASSWORD"} {
		if os.Getenv(k) != "" {
			t.Fatalf("%s survived clearUpstreamEnv", k)
		}
	}
}

func TestUpstreamCheckAndDialThroughWARP(t *testing.T) {
	warp := newFakeWARP(t, "aethone", "s3cret")
	echo := upEchoServer(t)
	ctx := context.Background()

	good, _ := newUpstream(warp.addr(), "aethone", "s3cret")
	if err := good.check(ctx); err != nil {
		t.Fatalf("check with the session secret: %v", err)
	}
	bad, _ := newUpstream(warp.addr(), "aethone", "wrong")
	if err := bad.check(ctx); err == nil {
		t.Fatal("a wrong secret passed the upstream check")
	}
	none, _ := newUpstream(warp.addr(), "", "")
	if err := none.check(ctx); err == nil {
		t.Fatal("no credentials passed a gated upstream")
	}

	c, err := good.dial(ctx, "config.example", uint16(echo.Port))
	if err != nil {
		t.Fatalf("dial through upstream: %v", err)
	}
	defer c.Close()
	c.Write([]byte("ping"))
	buf := make([]byte, 4)
	c.SetDeadline(time.Now().Add(3 * time.Second))
	if _, err := io.ReadFull(c, buf); err != nil || string(buf) != "ping" {
		t.Fatalf("echo through upstream: %q %v", buf, err)
	}
	got := warp.seen()
	if len(got) != 1 || got[0] != net.JoinHostPort("config.example", strconv.Itoa(echo.Port)) {
		t.Fatalf("the name must reach the upstream unresolved: %v", got)
	}

	dead, _ := newUpstream("127.0.0.1:1", "", "")
	if err := dead.check(ctx); err == nil {
		t.Fatal("a dead upstream passed the check")
	}
}

func socks5Connect(t *testing.T, addr, host string, port int) (net.Conn, byte) {
	t.Helper()
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	c.SetDeadline(time.Now().Add(5 * time.Second))
	c.Write([]byte{0x05, 0x01, 0x00})
	var sel [2]byte
	if _, err := io.ReadFull(c, sel[:]); err != nil {
		return c, 0xff
	}
	req := []byte{0x05, 0x01, 0x00, 0x03, byte(len(host))}
	req = append(req, host...)
	req = binary.BigEndian.AppendUint16(req, uint16(port))
	c.Write(req)
	var rep [10]byte
	if _, err := io.ReadFull(c, rep[:]); err != nil {
		return c, 0xff
	}
	return c, rep[1]
}

func freeLoopback(t *testing.T) string {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	a := ln.Addr().String()
	ln.Close()
	return a
}

func TestChainedBypassRelaysOwnProcessThroughUpstream(t *testing.T) {
	if !ownProcessCheckSupported() {
		t.Skip("own-process check is Linux/Android only")
	}
	warp := newFakeWARP(t, "aethone", "s3cret")
	echo := upEchoServer(t)
	up, _ := newUpstream(warp.addr(), "aethone", "s3cret")
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	addr := freeLoopback(t)
	p, err := startChainedBypass(ctx, addr, up)
	if err != nil {
		t.Fatal(err)
	}
	defer p.close()

	c, code := socks5Connect(t, addr, "kindling.example", echo.Port)
	defer c.Close()
	if code != 0x00 {
		t.Fatalf("own-process CONNECT refused: %#x", code)
	}
	c.Write([]byte("abcd"))
	buf := make([]byte, 4)
	if _, err := io.ReadFull(c, buf); err != nil || string(buf) != "abcd" {
		t.Fatalf("relay: %q %v", buf, err)
	}
	if got := warp.seen(); len(got) != 1 || !strings.HasPrefix(got[0], "kindling.example:") {
		t.Fatalf("the relay must go through the upstream: %v", got)
	}

	// UDP ASSOCIATE is refused in chain mode (no direct UDP socket ever).
	u, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer u.Close()
	u.SetDeadline(time.Now().Add(5 * time.Second))
	u.Write([]byte{0x05, 0x01, 0x00})
	var sel [2]byte
	io.ReadFull(u, sel[:])
	u.Write([]byte{0x05, 0x03, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
	var rep [10]byte
	if _, err := io.ReadFull(u, rep[:]); err != nil || rep[1] != 0x07 {
		t.Fatalf("UDP ASSOCIATE must be refused (0x07), got %#x %v", rep[1], err)
	}
}

func TestChainedBypassRefusesAnotherProcess(t *testing.T) {
	if !ownProcessCheckSupported() {
		t.Skip("own-process check is Linux/Android only")
	}
	py, err := exec.LookPath("python3")
	if err != nil {
		t.Skip("python3 not available for the foreign-process client")
	}
	warp := newFakeWARP(t, "", "")
	up, _ := newUpstream(warp.addr(), "", "")
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	addr := freeLoopback(t)
	p, err := startChainedBypass(ctx, addr, up)
	if err != nil {
		t.Fatal(err)
	}
	defer p.close()
	host, port, _ := net.SplitHostPort(addr)
	script := `
import socket,sys
s=socket.create_connection((sys.argv[1],int(sys.argv[2])),timeout=5)
s.sendall(b"\x05\x01\x00")
try:
    d=s.recv(2)
except Exception:
    d=b""
print("GOT" if d==b"\x05\x00" else "REFUSED")
`
	out, err := exec.Command(py, "-c", script, host, port).CombinedOutput()
	if err != nil {
		t.Fatalf("python client: %v %s", err, out)
	}
	if strings.TrimSpace(string(out)) != "REFUSED" {
		t.Fatalf("a foreign process was served by the chained relay: %s", out)
	}
	if len(warp.seen()) != 0 {
		t.Fatal("a foreign process reached the upstream")
	}
}

func TestChainedBypassFailsClosedOnBusyPort(t *testing.T) {
	if !ownProcessCheckSupported() {
		t.Skip("own-process check is Linux/Android only")
	}
	busy, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer busy.Close()
	up, _ := newUpstream("127.0.0.1:1819", "", "")
	if _, err := startChainedBypass(context.Background(), busy.Addr().String(), up); err == nil {
		t.Fatal("a busy radiance/bypass port must fail the chain, not leave Radiance dialling around it")
	}
}

func TestStandaloneBypassUnchangedWithoutUpstream(t *testing.T) {
	// The Windows physical bypass keeps its direct dial (no upstream, no admit).
	echo := upEchoServer(t)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	addr := freeLoopback(t)
	p, err := startBypassProxy(ctx, addr)
	if err != nil {
		t.Fatal(err)
	}
	defer p.close()
	if p.cfg.upstream != nil || p.cfg.admit != nil {
		t.Fatal("the standalone bypass must not carry chain settings")
	}
	c, code := socks5Connect(t, addr, "127.0.0.1", echo.Port)
	defer c.Close()
	if code != 0x00 {
		t.Fatalf("standalone bypass CONNECT: %#x", code)
	}
}
