package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// The rule language must read exactly like the aether core's (routing.rs
// tests), so one routes file means the same thing in every mode.
func TestRouteSetMirrorsAetherRuleLanguage(t *testing.T) {
	set := parseRoutesText(`
# comment
[direct]
private
ir
xn--mgba3a4fra
digikala.com
full:exact.example
keyword:shaparak
regexp:^bank[0-9]+\.example$
5.160.0.0/14
2a01:5ec0::/29
port:6000-6010
[block]
ads.example
[other]
ignored.example
`)
	cases := []struct {
		host string
		port uint16
		want routeAction
	}{
		{"www.digikala.com", 443, routeDirect},
		{"digikala.com", 443, routeDirect},
		{"notdigikala.com", 443, routeProxy},
		{"news.ir", 443, routeDirect},
		{"NEWS.IR.", 443, routeDirect},
		{"site.xn--mgba3a4fra", 443, routeDirect},
		{"exact.example", 443, routeDirect},
		{"sub.exact.example", 443, routeProxy},
		{"pay.shaparak.example", 443, routeDirect},
		{"bank12.example", 443, routeDirect},
		{"bankx.example", 443, routeProxy},
		{"5.161.2.3", 443, routeDirect},
		{"5.164.0.1", 443, routeProxy},
		{"2a01:5ec0::1", 443, routeDirect},
		{"[2a01:5ec0::1]", 443, routeDirect},
		{"192.168.1.10", 80, routeDirect},
		{"100.64.0.1", 80, routeDirect},
		{"10.0.0.1", 80, routeDirect},
		{"fe80::1", 80, routeDirect},
		{"localhost", 80, routeDirect},
		{"8.8.8.8", 6005, routeDirect},
		{"8.8.8.8", 443, routeProxy},
		{"google.com", 443, routeProxy},
		{"x.ads.example", 443, routeBlock},
		{"ignored.example", 443, routeProxy},
	}
	for _, c := range cases {
		if got := set.decide(c.host, c.port); got != c.want {
			t.Errorf("decide(%q, %d) = %v, want %v", c.host, c.port, got, c.want)
		}
	}
	// block wins over direct
	both := parseRoutesText("[direct]\nexample.com\n[block]\nexample.com\n")
	if got := both.decide("example.com", 443); got != routeBlock {
		t.Errorf("block must win over direct, got %v", got)
	}
	// lists accept commas and semicolons like the core's
	listed := parseRoutesText("[direct]\na.example, b.example; c.example\n")
	if len(listed.direct) != 3 {
		t.Errorf("want 3 direct rules, got %d", len(listed.direct))
	}
	if !parseRoutesText("# nothing\n").empty() || !parseRoutesText("ir\n").empty() {
		t.Error("entries outside a section must be ignored")
	}
	var nilSet *routeSet
	if nilSet.decide("news.ir", 443) != routeProxy || !nilSet.empty() {
		t.Error("a nil rule set proxies everything")
	}
}

// The shipped country profiles parse and route their own country directly.
func TestShippedCountryProfiles(t *testing.T) {
	dir := filepath.Join("..", "..", "..", "..", "assets", "routing")
	cases := map[string][]string{
		"ir": {"www.digikala.com", "shaparak.ir", "aparat.com", "api.snapp.taxi", "5.52.0.1"},
		"ru": {"yandex.ru"},
		"cn": {"baidu.cn"},
		"tm": {"site.tm"},
	}
	for cc, direct := range cases {
		path := filepath.Join(dir, "direct-"+cc+".txt")
		set, err := loadRoutesFile(path)
		if os.IsNotExist(err) {
			t.Skipf("%s not present", path)
		}
		if err != nil {
			t.Fatalf("%s: %v", path, err)
		}
		if set.empty() {
			t.Fatalf("%s: no rules", path)
		}
		for _, host := range direct {
			if got := set.decide(host, 443); got != routeDirect {
				t.Errorf("%s: %s = %v, want direct", cc, host, got)
			}
		}
		if got := set.decide("www.google.com", 443); got != routeProxy {
			t.Errorf("%s: google.com = %v, want proxy", cc, got)
		}
	}
	ir, err := loadRoutesFile(filepath.Join(dir, "direct-ir.txt"))
	if err == nil {
		// the first IPv4 prefix of the Iranian space is direct
		var first string
		for _, line := range strings.Split(mustRead(t, filepath.Join(dir, "direct-ir.txt")), "\n") {
			if strings.Contains(line, "/") && !strings.HasPrefix(strings.TrimSpace(line), "#") {
				first = strings.TrimSpace(line)
				break
			}
		}
		ip, _, perr := net.ParseCIDR(first)
		if perr != nil {
			t.Fatalf("no CIDR in direct-ir.txt (%q)", first)
		}
		if got := ir.decide(ip.String(), 443); got != routeDirect {
			t.Errorf("ir: %s = %v, want direct", ip, got)
		}
	}
}

func mustRead(t *testing.T, path string) string {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// fakeRadiance is a strict SOCKS5 server (it refuses a request pipelined
// behind the greeting) that answers every CONNECT and echoes "LANTERN:" plus
// what it receives; a non-SOCKS client gets "LANTERN-HTTP:" plus its head.
func fakeRadiance(t *testing.T) (string, *atomic.Int32) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	var conns atomic.Int32
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			conns.Add(1)
			go func(c net.Conn) {
				defer c.Close()
				br := bufio.NewReader(c)
				first, err := br.Peek(1)
				if err != nil {
					return
				}
				if first[0] != 5 {
					line, _ := br.ReadString('\n')
					c.Write([]byte("LANTERN-HTTP:" + line))
					return
				}
				g := make([]byte, 3)
				if _, err := io.ReadFull(br, g); err != nil {
					return
				}
				time.Sleep(30 * time.Millisecond)
				if br.Buffered() > 0 {
					return // pipelined: refuse like goptlib-style strict servers
				}
				c.Write([]byte{5, 0})
				h := make([]byte, 4)
				io.ReadFull(br, h)
				switch h[3] {
				case 1:
					io.ReadFull(br, make([]byte, 6))
				case 4:
					io.ReadFull(br, make([]byte, 18))
				case 3:
					l, _ := br.ReadByte()
					io.ReadFull(br, make([]byte, int(l)+2))
				}
				c.Write([]byte{5, 0, 0, 1, 0, 0, 0, 0, 0, 0})
				buf := make([]byte, 64)
				n, _ := br.Read(buf)
				c.Write(append([]byte("LANTERN:"), buf[:n]...))
			}(c)
		}
	}()
	return ln.Addr().String(), &conns
}

func echoServer(t *testing.T, prefix string) string {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				defer c.Close()
				buf := make([]byte, 64)
				n, _ := c.Read(buf)
				c.Write(append([]byte(prefix), buf[:n]...))
			}(c)
		}
	}()
	return ln.Addr().String()
}

func startFront(t *testing.T, rules string, upstream string) (string, *atomic.Int32) {
	t.Helper()
	f := newRouteFront(parseRoutesText(rules), upstream)
	var directs atomic.Int32
	inner := f.dial
	f.dial = func(ctx context.Context, network, address string) (net.Conn, error) {
		if address != upstream {
			directs.Add(1)
		}
		return inner(ctx, network, address)
	}
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	addr, err := freeLoopbackAddress()
	if err != nil {
		t.Fatal(err)
	}
	go f.run(ctx, addr)
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if c, err := net.Dial("tcp", addr); err == nil {
			c.Close()
			return addr, &directs
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("front never listened")
	return "", nil
}

func socksConnect(t *testing.T, front string, req []byte, payload string) (byte, string) {
	t.Helper()
	c, err := net.Dial("tcp", front)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(5 * time.Second))
	c.Write([]byte{5, 1, 0})
	ch := make([]byte, 2)
	if _, err := io.ReadFull(c, ch); err != nil || !bytes.Equal(ch, []byte{5, 0}) {
		t.Fatalf("greeting reply %v %v", ch, err)
	}
	c.Write(req)
	rep := make([]byte, 10)
	if _, err := io.ReadFull(c, rep); err != nil {
		t.Fatalf("request reply: %v", err)
	}
	if rep[1] != 0 {
		return rep[1], ""
	}
	c.Write([]byte(payload))
	out, _ := io.ReadAll(c)
	return 0, string(out)
}

func ipv4Request(addr string) []byte {
	host, port, _ := net.SplitHostPort(addr)
	p := make([]byte, 2)
	var n int
	for _, ch := range port {
		n = n*10 + int(ch-'0')
	}
	binary.BigEndian.PutUint16(p, uint16(n))
	return append(append([]byte{5, 1, 0, 1}, net.ParseIP(host).To4()...), p...)
}

func nameRequest(name string, port uint16) []byte {
	p := make([]byte, 2)
	binary.BigEndian.PutUint16(p, port)
	return append(append([]byte{5, 1, 0, 3, byte(len(name))}, name...), p...)
}

func TestRouteFrontSOCKS(t *testing.T) {
	upstream, upConns := fakeRadiance(t)
	direct := echoServer(t, "DIRECT:")
	front, directs := startFront(t, "[direct]\nprivate\nir\n[block]\nblocked.example\n", upstream)

	// 127.0.0.1 is private → direct, never reaching Lantern
	before := upConns.Load()
	code, body := socksConnect(t, front, ipv4Request(direct), "hi")
	if code != 0 || body != "DIRECT:hi" {
		t.Fatalf("direct: code %d body %q", code, body)
	}
	if directs.Load() != 1 {
		t.Fatalf("want 1 direct dial, got %d", directs.Load())
	}
	// (the readiness probe in run() may have dialled the upstream once)
	_ = before

	// a name that matches nothing → Lantern, with a strictly sequential replay
	code, body = socksConnect(t, front, nameRequest("example.com", 443), "hi")
	if code != 0 || body != "LANTERN:hi" {
		t.Fatalf("proxy: code %d body %q", code, body)
	}

	// block → not allowed, nothing dialled
	code, _ = socksConnect(t, front, nameRequest("x.blocked.example", 443), "hi")
	if code != 0x02 {
		t.Fatalf("block: code %d", code)
	}
	if directs.Load() != 1 {
		t.Fatalf("block must not dial, directs=%d", directs.Load())
	}

	// a direct name that cannot be dialled fails with a general failure
	code, _ = socksConnect(t, front, nameRequest("unreachable.invalid.ir", 443), "hi")
	if code != 0x01 {
		t.Fatalf("failed direct dial: code %d", code)
	}
}

func TestRouteFrontHTTP(t *testing.T) {
	upstream, _ := fakeRadiance(t)
	direct := echoServer(t, "DIRECT:")
	front, directs := startFront(t, "[direct]\n127.0.0.1\n[block]\nblocked.example\n", upstream)

	httpCall := func(head string, payload string) string {
		c, err := net.Dial("tcp", front)
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close()
		c.SetDeadline(time.Now().Add(5 * time.Second))
		c.Write([]byte(head))
		if payload != "" {
			br := bufio.NewReader(c)
			status, _ := br.ReadString('\n')
			br.ReadString('\n')
			c.Write([]byte(payload))
			rest, _ := io.ReadAll(br)
			return status + string(rest)
		}
		out, _ := io.ReadAll(c)
		return string(out)
	}

	got := httpCall("CONNECT "+direct+" HTTP/1.1\r\nHost: "+direct+"\r\n\r\n", "hi")
	if !strings.HasPrefix(got, "HTTP/1.1 200") || !strings.HasSuffix(got, "DIRECT:hi") {
		t.Fatalf("http connect direct: %q", got)
	}
	if directs.Load() != 1 {
		t.Fatalf("want 1 direct dial, got %d", directs.Load())
	}
	got = httpCall("CONNECT blocked.example:443 HTTP/1.1\r\n\r\n", "")
	if !strings.HasPrefix(got, "HTTP/1.1 403") {
		t.Fatalf("http connect block: %q", got)
	}
	got = httpCall("GET http://example.com/ HTTP/1.1\r\nHost: example.com\r\n\r\n", "")
	if !strings.HasPrefix(got, "LANTERN-HTTP:GET http://example.com/") {
		t.Fatalf("plain http must pass through to Lantern: %q", got)
	}
}

// The front binds the user-facing address only once Lantern's inbound
// answers, keeping "listener up = Lantern connected".
func TestRouteFrontWaitsForLantern(t *testing.T) {
	upstream, err := freeLoopbackAddress()
	if err != nil {
		t.Fatal(err)
	}
	f := newRouteFront(parseRoutesText("[direct]\nir\n"), upstream)
	addr, _ := freeLoopbackAddress()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go f.run(ctx, addr)
	time.Sleep(400 * time.Millisecond)
	if c, err := net.Dial("tcp", addr); err == nil {
		c.Close()
		t.Fatal("front listened before Lantern was up")
	}
	ln, err := net.Listen("tcp", upstream)
	if err != nil {
		t.Skipf("could not take the upstream port back: %v", err)
	}
	defer ln.Close()
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			c.Close()
		}
	}()
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if c, err := net.Dial("tcp", addr); err == nil {
			c.Close()
			cancel()
			return
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatal("front never came up after Lantern did")
}

// Round 33 — the indexed lists decide exactly like the plain scan.
func TestRouteIndexMatchesPlainScan(t *testing.T) {
	var b strings.Builder
	b.WriteString("[block]\nads.site7.com\n[direct]\nprivate\nir\naparat.com\nfull:only.example\n" +
		"keyword:bank\n2.144.0.0/14\n2.176.0.0/12\n5.52.0.0/16\n5.53.0.0/16\n2a01:5ec0::/29\n192.0.2.7\n")
	for i := 0; i < 60000; i++ {
		fmt.Fprintf(&b, "site%d.com\n", i)
	}
	indexed := parseRoutesText(b.String())
	plain := &routeSet{block: indexed.block, direct: indexed.direct}
	hosts := []string{
		"ipmyp.ir", "IR", "www.aparat.com", "notaparat.com", "aparat.com.evil",
		"only.example", "x.only.example", "mybank.example", "cdn.site59999.com",
		"site60000.com", "ads.site7.com", "www.site7.com", "2.144.0.0",
		"2.147.255.255", "2.143.255.255", "5.53.255.255", "5.54.0.0", "192.0.2.7",
		"192.0.2.8", "2a01:5ec0::1", "2a01:5ec7:ffff::1", "2a01:5ec8::1",
		"[2a01:5ec0::2]", "10.1.2.3", "8.8.8.8", "localhost", "google.com",
	}
	for _, h := range hosts {
		if got, want := indexed.decide(h, 443), plain.decide(h, 443); got != want {
			t.Errorf("%s: indexed %v, plain %v", h, got, want)
		}
	}
	if got := indexed.decide("cdn.site59999.com", 443); got != routeDirect {
		t.Errorf("cdn.site59999.com = %v, want direct", got)
	}
	if got := indexed.decide("ads.site7.com", 443); got != routeBlock {
		t.Errorf("ads.site7.com = %v, want block", got)
	}
	merged := mergeRanges([]ipRange{
		mustRange(t, "10.0.0.0/24"), mustRange(t, "10.0.1.0/24"), mustRange(t, "10.0.0.128/25"),
	})
	if len(merged) != 1 {
		t.Errorf("adjacent ranges not merged: %d", len(merged))
	}
}

func mustRange(t *testing.T, cidr string) ipRange {
	t.Helper()
	r, ok := netRange(parseNet(cidr))
	if !ok {
		t.Fatalf("bad range %s", cidr)
	}
	return r
}
