//go:build linux || android

package main

// AETHONE «Lantern over WARP» — the chained bypass relay admits only
// sockets of THIS process (the same identity rule as the Aether core's
// loopback gate, scripts/aether-loopback-gate.patch own_socket): the
// client end of an accepted loopback connection is looked up among this
// process's own descriptors (/proc/self/fd — always readable by the process
// itself, unlike /proc/net/tcp, which Android 10+ denies to apps): a stream
// socket whose local address is the accepted peer and whose peer is the
// listener. Another app, or another process of the same uid, can not own a
// socket of this process. Any failure refuses (fail closed).

import (
	"net"
	"os"
	"strconv"
	"syscall"
)

func ownProcessCheckSupported() bool { return true }

func ownProcessConn(c net.Conn) bool {
	peer, ok1 := c.RemoteAddr().(*net.TCPAddr)
	local, ok2 := c.LocalAddr().(*net.TCPAddr)
	if !ok1 || !ok2 || !peer.IP.IsLoopback() {
		return false
	}
	skip := -1
	if tc, ok := c.(*net.TCPConn); ok {
		if raw, err := tc.SyscallConn(); err == nil {
			_ = raw.Control(func(fd uintptr) { skip = int(fd) })
		}
	}
	return ownStreamSocket(peer, local, skip)
}

// ownStreamSocket: is there a TCP socket in this process bound to from and
// connected to to (skip = the accepted socket's own descriptor)?
func ownStreamSocket(from, to *net.TCPAddr, skip int) bool {
	entries, err := os.ReadDir("/proc/self/fd")
	if err != nil {
		return false
	}
	for _, e := range entries {
		fd, err := strconv.Atoi(e.Name())
		if err != nil || fd == skip {
			continue
		}
		typ, err := syscall.GetsockoptInt(fd, syscall.SOL_SOCKET, syscall.SO_TYPE)
		if err != nil || typ != syscall.SOCK_STREAM {
			continue
		}
		sa, err := syscall.Getsockname(fd)
		if err != nil || !sameAddr(sa, from) {
			continue
		}
		pa, err := syscall.Getpeername(fd)
		if err != nil || !sameAddr(pa, to) {
			continue
		}
		return true
	}
	return false
}

func sameAddr(sa syscall.Sockaddr, a *net.TCPAddr) bool {
	switch s := sa.(type) {
	case *syscall.SockaddrInet4:
		return s.Port == a.Port && net.IP(s.Addr[:]).Equal(a.IP)
	case *syscall.SockaddrInet6:
		return s.Port == a.Port && net.IP(s.Addr[:]).Equal(a.IP)
	}
	return false
}
