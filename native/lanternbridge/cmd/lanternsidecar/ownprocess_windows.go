//go:build windows

package main

// AETHONE S3.10 (item 16) — «Lantern over WARP» on Windows: the chained
// bypass relay admits only sockets of THIS process, the same identity rule
// as ownprocess_linux.go. Windows has no /proc/self/fd; the kernel's TCP
// table with owner pids (GetExtendedTcpTable, TCP_TABLE_OWNER_PID_CONNECTIONS)
// names the process of the CLIENT end of an accepted loopback connection:
// the row whose local address is the accepted peer and whose remote address
// is the listener. Its owning pid must be this process. Another app (any
// user, any integrity level) owns a different pid. Any failure refuses
// (fail closed).

import (
	"encoding/binary"
	"net"
	"os"
	"unsafe"

	"golang.org/x/sys/windows"
)

const (
	afInet                      = 2
	afInet6                     = 23
	tcpTableOwnerPIDConnections = 4 // TCP_TABLE_OWNER_PID_CONNECTIONS
)

var procGetExtendedTcpTable = windows.NewLazySystemDLL("iphlpapi.dll").NewProc("GetExtendedTcpTable")

func ownProcessCheckSupported() bool {
	return procGetExtendedTcpTable.Find() == nil
}

func ownProcessConn(c net.Conn) bool {
	peer, ok1 := c.RemoteAddr().(*net.TCPAddr)
	local, ok2 := c.LocalAddr().(*net.TCPAddr)
	if !ok1 || !ok2 || !peer.IP.IsLoopback() {
		return false
	}
	pid, ok := tcpOwnerPID(peer, local)
	return ok && pid == uint32(os.Getpid())
}

// tcpOwnerPID: the owning pid of the TCP connection from -> to.
func tcpOwnerPID(from, to *net.TCPAddr) (uint32, bool) {
	v4 := from.IP.To4() != nil && to.IP.To4() != nil
	family := uint32(afInet6)
	if v4 {
		family = afInet
	}
	table, ok := extendedTCPTable(family)
	if !ok || len(table) < 4 {
		return 0, false
	}
	n := int(binary.LittleEndian.Uint32(table[0:4]))
	if v4 {
		// MIB_TCPROW_OWNER_PID: state, localAddr, localPort, remoteAddr,
		// remotePort, owningPid (6 DWORDs); addresses in network order,
		// ports in network order in the low 16 bits.
		const rowSize = 24
		for i := 0; i < n; i++ {
			off := 4 + i*rowSize
			if off+rowSize > len(table) {
				return 0, false
			}
			r := table[off : off+rowSize]
			if net.IP(r[4:8]).Equal(from.IP) && port(r[8:12]) == from.Port &&
				net.IP(r[12:16]).Equal(to.IP) && port(r[16:20]) == to.Port {
				return binary.LittleEndian.Uint32(r[20:24]), true
			}
		}
		return 0, false
	}
	// MIB_TCP6ROW_OWNER_PID: localAddr[16], localScope, localPort,
	// remoteAddr[16], remoteScope, remotePort, state, owningPid.
	const rowSize = 56
	for i := 0; i < n; i++ {
		off := 4 + i*rowSize
		if off+rowSize > len(table) {
			return 0, false
		}
		r := table[off : off+rowSize]
		if net.IP(r[0:16]).Equal(from.IP) && port(r[20:24]) == from.Port &&
			net.IP(r[24:40]).Equal(to.IP) && port(r[44:48]) == to.Port {
			return binary.LittleEndian.Uint32(r[52:56]), true
		}
	}
	return 0, false
}

// port: a DWORD whose first two bytes (in memory) are the port in network
// order.
func port(b []byte) int { return int(b[0])<<8 | int(b[1]) }

func extendedTCPTable(family uint32) ([]byte, bool) {
	var size uint32
	for attempt := 0; attempt < 4; attempt++ {
		var buf []byte
		var r uintptr
		if size > 0 {
			buf = make([]byte, size)
			r, _, _ = procGetExtendedTcpTable.Call(uintptr(unsafe.Pointer(&buf[0])),
				uintptr(unsafe.Pointer(&size)), 0, uintptr(family), tcpTableOwnerPIDConnections, 0)
		} else {
			r, _, _ = procGetExtendedTcpTable.Call(0, uintptr(unsafe.Pointer(&size)), 0,
				uintptr(family), tcpTableOwnerPIDConnections, 0)
		}
		switch windows.Errno(r) {
		case 0:
			if buf == nil {
				continue
			}
			return buf[:size], true
		case windows.ERROR_INSUFFICIENT_BUFFER:
			size += 4096 // the table can grow between the two calls
			continue
		default:
			return nil, false
		}
	}
	return nil, false
}
