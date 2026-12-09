package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/base64"
	"io"
	"net"
	"strings"
	"testing"
	"time"
)

const testGateUser = "aethone"
const testGateSecret = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

// fakeAuthRadiance demands RFC 1929 with the session secret (as the patched
// Radiance inbound does with --socks-auth-file) and answers "LANTERN:<data>".
func fakeAuthRadiance(t *testing.T) string {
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
				br := bufio.NewReader(c)
				head := make([]byte, 2)
				if _, err := io.ReadFull(br, head); err != nil {
					return
				}
				methods := make([]byte, head[1])
				io.ReadFull(br, methods)
				if bytes.IndexByte(methods, 2) < 0 {
					c.Write([]byte{5, 0xff})
					return
				}
				c.Write([]byte{5, 2})
				ah := make([]byte, 2)
				io.ReadFull(br, ah)
				u := make([]byte, ah[1])
				io.ReadFull(br, u)
				pl, _ := br.ReadByte()
				p := make([]byte, pl)
				io.ReadFull(br, p)
				if string(u) != testGateUser || string(p) != testGateSecret {
					c.Write([]byte{1, 1})
					return
				}
				c.Write([]byte{1, 0})
				req := make([]byte, 4)
				io.ReadFull(br, req)
				if req[3] == 1 {
					io.ReadFull(br, make([]byte, 6))
				} else {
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
	return ln.Addr().String()
}

func startAuthFront(t *testing.T, rules, upstream string) string {
	t.Helper()
	f := newRouteFront(parseRoutesText(rules), upstream)
	f.user, f.pass = testGateUser, testGateSecret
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
			return addr
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("front never listened")
	return ""
}

func TestRouteFrontRequiresSessionAuth(t *testing.T) {
	upstream := fakeAuthRadiance(t)
	direct := echoServer(t, "DIRECT:")
	front := startAuthFront(t, "[direct]\nprivate\n[block]\nblocked.example\n", upstream)

	dial := func() net.Conn {
		c, err := net.Dial("tcp", front)
		if err != nil {
			t.Fatal(err)
		}
		c.SetDeadline(time.Now().Add(5 * time.Second))
		return c
	}

	// no-auth greeting: refused with 0xFF, nothing decided or dialled
	c := dial()
	c.Write([]byte{5, 1, 0})
	ch := make([]byte, 2)
	io.ReadFull(c, ch)
	if !bytes.Equal(ch, []byte{5, 0xff}) {
		t.Fatalf("no-auth must be refused, got %v", ch)
	}
	c.Close()

	// wrong secret: RFC 1929 failure
	c = dial()
	c.Write([]byte{5, 1, 2})
	io.ReadFull(c, ch)
	if !bytes.Equal(ch, []byte{5, 2}) {
		t.Fatalf("want user/pass method, got %v", ch)
	}
	c.Write(append(append([]byte{1, byte(len(testGateUser))}, testGateUser...), append([]byte{3}, "bad"...)...))
	io.ReadFull(c, ch)
	if !bytes.Equal(ch, []byte{1, 1}) {
		t.Fatalf("wrong secret must fail, got %v", ch)
	}
	c.Close()

	authed := func(req []byte, payload string) (byte, string) {
		c := dial()
		defer c.Close()
		c.Write([]byte{5, 1, 2})
		io.ReadFull(c, ch)
		msg := append([]byte{1, byte(len(testGateUser))}, testGateUser...)
		msg = append(msg, byte(len(testGateSecret)))
		msg = append(msg, testGateSecret...)
		c.Write(msg)
		io.ReadFull(c, ch)
		if !bytes.Equal(ch, []byte{1, 0}) {
			t.Fatalf("auth status %v", ch)
		}
		c.Write(req)
		rep := make([]byte, 10)
		if _, err := io.ReadFull(c, rep); err != nil {
			t.Fatalf("reply: %v", err)
		}
		if rep[1] != 0 {
			return rep[1], ""
		}
		c.Write([]byte(payload))
		out, _ := io.ReadAll(c)
		return 0, string(out)
	}
	if code, body := authed(ipv4Request(direct), "hi"); code != 0 || body != "DIRECT:hi" {
		t.Fatalf("direct: %d %q", code, body)
	}
	// proxied: the front authenticates its replay to the gated inbound
	if code, body := authed(nameRequest("example.com", 443), "hi"); code != 0 || body != "LANTERN:hi" {
		t.Fatalf("proxy: %d %q", code, body)
	}
	if code, _ := authed(nameRequest("blocked.example", 443), "hi"); code != 2 {
		t.Fatalf("block: %d", code)
	}
}

func TestRouteFrontHTTPRequiresProxyAuthorization(t *testing.T) {
	upstream := fakeAuthRadiance(t)
	front := startAuthFront(t, "[block]\nblocked.example\n", upstream)
	call := func(head string) string {
		c, err := net.Dial("tcp", front)
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close()
		c.SetDeadline(time.Now().Add(5 * time.Second))
		c.Write([]byte(head))
		out, _ := io.ReadAll(c)
		return string(out)
	}
	if got := call("CONNECT blocked.example:443 HTTP/1.1\r\n\r\n"); !strings.HasPrefix(got, "HTTP/1.1 407") {
		t.Fatalf("missing credentials must get 407 before any decision: %q", got)
	}
	bad := base64.StdEncoding.EncodeToString([]byte(testGateUser + ":nope"))
	if got := call("CONNECT blocked.example:443 HTTP/1.1\r\nProxy-Authorization: Basic " + bad + "\r\n\r\n"); !strings.HasPrefix(got, "HTTP/1.1 407") {
		t.Fatalf("wrong credentials must get 407: %q", got)
	}
	good := base64.StdEncoding.EncodeToString([]byte(testGateUser + ":" + testGateSecret))
	if got := call("CONNECT blocked.example:443 HTTP/1.1\r\nproxy-authorization: basic " + good + "\r\n\r\n"); !strings.HasPrefix(got, "HTTP/1.1 403") {
		t.Fatalf("authorized block must be 403: %q", got)
	}
}
