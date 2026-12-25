//go:build windows

package main

import (
	"net"
	"os"
	"testing"
)

// S3.10 (item 16) — the Windows owner-pid lookup finds THIS process for an
// in-process loopback client (v4), and the accepted socket passes the gate.
func TestOwnProcessConnWindowsInProcessClient(t *testing.T) {
	if !ownProcessCheckSupported() {
		t.Fatal("GetExtendedTcpTable must exist on Windows")
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	acc := make(chan net.Conn, 1)
	go func() {
		c, err := ln.Accept()
		if err == nil {
			acc <- c
		}
		close(acc)
	}()
	cl, err := net.Dial("tcp", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer cl.Close()
	srv := <-acc
	if srv == nil {
		t.Fatal("accept failed")
	}
	defer srv.Close()
	pid, ok := tcpOwnerPID(srv.RemoteAddr().(*net.TCPAddr), srv.LocalAddr().(*net.TCPAddr))
	if !ok || pid != uint32(os.Getpid()) {
		t.Fatalf("owner pid = %d (found %v), want %d", pid, ok, os.Getpid())
	}
	if !ownProcessConn(srv) {
		t.Fatal("an in-process client must be admitted")
	}
}

func TestOwnProcessConnWindowsUnknownPair(t *testing.T) {
	from := &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 1}
	to := &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 2}
	if _, ok := tcpOwnerPID(from, to); ok {
		t.Fatal("no such connection: the lookup must fail (closed)")
	}
}
